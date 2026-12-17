import AVFoundation
import Foundation

public struct AudioInput: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public init(_ device: AVCaptureDevice) {
        id = device.uniqueID
        name = device.localizedName
    }
    static func resolve(_ id: String?) throws -> AVCaptureDevice {
        let device: AVCaptureDevice?
        if let id { device = AVCaptureDevice(uniqueID: id) }
        else { device = AVCaptureDevice.default(for: .audio) }
        guard let device, device.isConnected, device.hasMediaType(.audio) else {
            throw AppError("Microphone unavailable. Choose another microphone and try again.")
        }
        return device
    }
}

// Buffers and stop requests are isolated to the delegate queue. The complete
// sample is kept only in memory, for the duration of voice enrollment.
public final class VoiceSampler: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    public static let seconds = 15
    private let queue = DispatchQueue(label: "llamaWhisper.voiceSample", qos: .userInitiated)
    private let converter = Resampler()
    private var samples: [Float] = []
    private var done = false
    private var failure: Error?
    private let meter: Recorder.Meter
    private var lastTick = 0.0

    public init(meter: @escaping Recorder.Meter) { self.meter = meter }
    public func finish() { queue.sync { done = true } }

    public func record(microphoneID: String?) async throws -> [Float] {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw AppError("Allow microphone access in Settings → Permissions.")
        }
        try Task.checkCancellation()
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: AudioInput.resolve(microphoneID))
        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input) else { throw AppError("Microphone unavailable.") }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw AppError("Couldn’t start the microphone.") }
        session.addOutput(output)
        session.startRunning()
        defer {
            output.setSampleBufferDelegate(nil, queue: nil)
            session.stopRunning()
            queue.sync { samples.removeAll() }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(Self.seconds + 5))
        while !queue.sync(execute: { done }) {
            guard session.isRunning, ContinuousClock.now < deadline else {
                throw AppError("No audio from this microphone. Try a different input.")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        return try queue.sync {
            if let failure { throw failure }
            return samples
        }
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !done else { return }
        do {
            let limit = Self.seconds * WaveWriter.rate
            let chunk = try converter.convert(buffer).prefix(limit - samples.count).map { Float($0) / 32768 }
            samples.append(contentsOf: chunk)
            done = samples.count == limit
            let now = ProcessInfo.processInfo.systemUptime
            if done || now - lastTick > 0.04 {
                meter(Double(samples.count) / Double(WaveWriter.rate), chunk.reduce(0) { max($0, abs($1)) })
                lastTick = now
            }
        } catch { failure = error; done = true }
    }
}
