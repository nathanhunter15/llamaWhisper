import Foundation
import AVFoundation
import ScreenCaptureKit

// All access happens on the capture queue. Writing directly to disk keeps the
// memory cost of a meeting independent of its length.
final class ClipSink {
    let source: CaptureSource
    let first: WaveWriter
    let second: WaveWriter?
    private var anchor: Double?
    private var baseCount = 0
    var paused = false {
        didSet {
            if oldValue && !paused {
                anchor = nil
                baseCount = max(first.count, second?.count ?? 0)
            }
        }
    }
    var duration: Double { max(first.duration, second?.duration ?? 0) }

    init(library: Library, document: UUID, chapter: UUID, source: CaptureSource) throws {
        self.source = source
        if source == .both {
            first = try WaveWriter(library.audio(document, chapter, track: .mic), live: true)
            second = try WaveWriter(library.audio(document, chapter, track: .system), live: true)
        } else {
            first = try WaveWriter(library.audio(document, chapter), live: true)
            second = nil
        }
    }
    func receive(_ samples: [Int16], system: Bool, time: Double) throws {
        guard !paused, !samples.isEmpty else { return }
        let out = system ? second ?? first : first
        if source == .both, time.isFinite {
            if anchor == nil { anchor = time }
            let elapsed = time - anchor!
            // Tolerate delivery jitter. Pad real gaps, e.g. when a remote
            // participant starts speaking after a period of silence.
            if elapsed >= 0 && elapsed < 40 * 3600 {
                let gap = baseCount + Int(elapsed * Double(WaveWriter.rate)) - out.count
                if gap > 800 && gap < max(first.count, second?.count ?? 0) + WaveWriter.rate * 2 {
                    var n = gap
                    while n > 0 {
                        let frames = min(n, WaveWriter.rate)
                        try out.append([Int16](repeating: 0, count: frames))
                        n -= frames
                    }
                }
            }
        }
        try out.append(samples)
    }
    func close() throws {
        try first.close()
        try second?.close()
    }
}

final class Resampler {
    let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    var converter: AVAudioConverter?

    func convert(_ sample: CMSampleBuffer) throws -> [Int16] {
        guard let description = CMSampleBufferGetFormatDescription(sample),
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: stream), format.sampleRate > 0
        else { throw AppError("The audio device returned an unreadable format.") }
        let count = CMSampleBufferGetNumSamples(sample)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))
        else { return [] }
        if converter?.inputFormat != format {
            converter = AVAudioConverter(from: format, to: target)
            converter?.primeMethod = .none
            if format.channelCount > 1 { converter?.downmix = true }
        }
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: target,
                    frameCapacity: AVAudioFrameCount(ceil(Double(count) * 16000 / format.sampleRate)) + 64)
        else { throw AppError("Couldn’t convert the microphone’s sample rate.") }
        // The converter may ask for only part of a capture buffer. For PCM
        // each requested packet is one frame. Feed it the rest on later calls.
        var offset = 0
        var copyStatus: OSStatus = noErr
        var failure: NSError?
        let status = converter.convert(to: output, error: &failure) { requested, state in
            let frames = min(Int(requested), count - offset)
            guard frames > 0 else { state.pointee = .noDataNow; return nil }
            buffer.frameLength = AVAudioFrameCount(frames)
            copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: Int32(offset),
                frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
            guard copyStatus == noErr else { state.pointee = .noDataNow; return nil }
            offset += frames
            state.pointee = .haveData
            return buffer
        }
        guard copyStatus == noErr, offset == count else {
            throw AppError("Couldn’t read the entire audio buffer from this device.")
        }
        if let failure { throw failure }
        guard status != .error, let data = output.int16ChannelData else {
            throw AppError("Couldn’t convert the captured audio.")
        }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }
}

public final class Recorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public typealias Meter = @Sendable (Double, Float) -> Void
    private let queue = DispatchQueue(label: "llamaWhisper.samples", qos: .userInitiated)
    private let mic = Resampler()
    private let system = Resampler()
    private var sink: ClipSink?
    private var capture: AVCaptureSession?
    private var stream: SCStream?
    private var lastTick = 0.0
    private var peak: Float = 0
    private var failed = false
    private var observers: [NSObjectProtocol] = []
    private let library: Library
    public let document: UUID
    public let source: CaptureSource
    public let microphoneID: String?
    private let meter: Meter
    private let failure: @Sendable (String) -> Void

    public init(library: Library, document: UUID, source: CaptureSource, microphoneID: String? = nil, meter: @escaping Meter,
                failure: @escaping @Sendable (String) -> Void) {
        self.library = library; self.document = document; self.source = source
        self.microphoneID = microphoneID
        self.meter = meter; self.failure = failure
        super.init()
    }

    func openSink(_ chapter: UUID) throws {
        let writer = try ClipSink(library: library, document: document, chapter: chapter, source: source)
        queue.sync { sink = writer }
    }

    func receive(_ buffer: CMSampleBuffer, system: Bool) {
        queue.sync { consume(buffer, isSystem: system) }
    }

    public func start(_ chapter: UUID) async throws {
        if source != .system {
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                throw AppError("Allow microphone access for llamaWhisper in System Settings → Privacy & Security → Microphone.")
            }
        }
        try openSink(chapter)
        if source == .mic {
            let device = try AudioInput.resolve(microphoneID)
            let session = AVCaptureSession()
            let input = try AVCaptureDeviceInput(device: device)
            let output = AVCaptureAudioDataOutput()
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddInput(input) else { throw AppError("The microphone isn’t available.") }
            session.addInput(input)
            guard session.canAddOutput(output) else { throw AppError("Couldn’t open the microphone.") }
            session.addOutput(output)
            capture = session
            let center = NotificationCenter.default
            for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
                let observer = center.addObserver(forName: name, object: session, queue: nil) { [weak self] note in
                    let message = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription
                        ?? "Microphone capture was interrupted."
                    self?.report(message)
                }
                observers.append(observer)
            }
            session.startRunning()
            guard session.isRunning else { throw AppError("The microphone didn’t start.") }
        } else {
            let content: SCShareableContent
            do { content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) }
            catch { throw AppError("Allow Screen & System Audio Recording for llamaWhisper in Privacy & Security, then reopen the app.") }
            guard let display = content.displays.first else { throw AppError("No display is available for Mac audio capture.") }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.width = 2; config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            config.capturesAudio = true
            config.captureMicrophone = source == .both
            if source == .both { config.microphoneCaptureDeviceID = try AudioInput.resolve(microphoneID).uniqueID }
            config.excludesCurrentProcessAudio = true
            config.channelCount = 1; config.sampleRate = 48000
            // Register audio sinks only. Never read, store or forward screen frames.
            let s = SCStream(filter: filter, configuration: config, delegate: self)
            try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            if source == .both { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
            stream = s
            try await s.startCapture()
        }
    }
    public func pause(_ value: Bool) { queue.sync { sink?.paused = value } }

    public func checkpoint(_ next: UUID) throws -> Double {
        let replacement = try ClipSink(library: library, document: document, chapter: next, source: source)
        return try queue.sync {
            guard let current = sink else { throw AppError("Recording has stopped.") }
            replacement.paused = current.paused
            try current.close()
            sink = replacement
            return current.duration
        }
    }
    public func stop() async throws -> Double {
        let current = queue.sync { () -> ClipSink? in
            let current = sink
            sink = nil
            return current
        }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        capture?.stopRunning()
        capture = nil
        if let stream { try? await stream.stopCapture(); self.stream = nil }
        try current?.close()
        return current?.duration ?? 0
    }
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        consume(sampleBuffer, isSystem: false)
    }
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio || type == .microphone { consume(sampleBuffer, isSystem: type == .audio) }
    }
    public func stream(_ stream: SCStream, didStopWithError error: Error) { report(error.localizedDescription) }
    private func report(_ message: String) {
        queue.async { [weak self] in
            guard let self, self.sink != nil, !self.failed else { return }
            self.failed = true
            self.failure(message)
        }
    }
    private func consume(_ sample: CMSampleBuffer, isSystem: Bool) {
        guard !failed, let sink, !sink.paused, sample.isValid, sample.dataReadiness == .ready else { return }
        do {
            let samples = try (isSystem ? system : mic).convert(sample)
            try sink.receive(samples, system: isSystem, time: sample.presentationTimeStamp.seconds)
            for value in samples { peak = max(peak, abs(Float(value)) / 32768) }
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastTick >= 0.045 {
                meter(sink.duration, peak)
                lastTick = now
                peak = 0
            }
        } catch { report(error.localizedDescription) }
    }
}
