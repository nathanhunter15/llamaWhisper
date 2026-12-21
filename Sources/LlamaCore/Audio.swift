import Foundation
import AVFoundation

public struct AudioSummary: Sendable {
    public let duration: Double
    public let peaks: [Float]
}

/// All library media uses the same 16 kHz, mono, signed 16-bit format. The current
/// file can be repaired from its byte count even if the process stops mid-write.
public final class WaveWriter {
    public static let rate = 16_000
    private let handle: FileHandle
    public private(set) var count = 0
    private let live: Bool
    private var lastHeader = 0
    private var closed = false
    public var duration: Double { Double(count) / Double(Self.rate) }

    public init(_ url: URL, live: Bool = false) throws {
        self.live = live
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.header(0).write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }
    deinit { try? close() }

    static func header(_ count: Int) -> Data {
        var data = Data()
        func ascii(_ s: String) { data.append(contentsOf: s.utf8) }
        func number<T: FixedWidthInteger>(_ n: T) {
            withUnsafeBytes(of: n.littleEndian) { data.append(contentsOf: $0) }
        }
        ascii("RIFF"); number(UInt32(count * 2 + 36)); ascii("WAVEfmt ")
        number(UInt32(16)); number(UInt16(1)); number(UInt16(1)); number(UInt32(rate))
        number(UInt32(rate * 2)); number(UInt16(2)); number(UInt16(16))
        ascii("data"); number(UInt32(count * 2))
        return data
    }
    public func append(_ samples: [Int16]) throws {
        try samples.withUnsafeBytes { try append(Data($0)) }
    }
    func append(_ bytes: Data) throws {
        guard !closed, bytes.count % 2 == 0 else { throw AppError("The audio file is closed or incomplete.") }
        guard (count * 2 + 36 + bytes.count) <= Int(UInt32.max) else {
            throw AppError("This section has reached the WAV size limit.")
        }
        try handle.write(contentsOf: bytes)
        count += bytes.count / 2
        if count - lastHeader >= Self.rate * (live ? 1 : 2) {
            try update()
            if live { try handle.synchronize() }
        }
    }
    func update() throws {
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Self.header(count))
        try handle.seekToEnd()
        lastHeader = count
    }
    public func close() throws {
        guard !closed else { return }
        try update()
        try handle.synchronize()
        try handle.close()
        closed = true
    }
    public static func repair(_ url: URL) throws {
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        guard length >= 44, length - 8 <= UInt32.max else { throw AppError("The audio file is incomplete.") }
        try file.seek(toOffset: 0)
        guard try file.read(upToCount: 4) == Data("RIFF".utf8) else { throw AppError("Unexpected audio format.") }
        try file.truncate(atOffset: length - length % 2)
        try file.seek(toOffset: 0)
        try file.write(contentsOf: header((Int(length) - 44) / 2))
        try file.synchronize()
    }
}

public enum AudioFiles {
    public static let rate = WaveWriter.rate

    /// Decode once so playback, export and all engines use identical samples.
    public static func convert(_ input: URL, to output: URL) async throws -> AudioSummary {
        let asset = AVURLAsset(url: input)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw AppError("This file has no readable audio track.") }
        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ]
        let stream = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: outputSettings)
        guard reader.canAdd(stream) else { throw AppError("This Mac can’t decode the audio in this file.") }
        reader.add(stream)
        guard reader.startReading() else { throw reader.error ?? AppError("Couldn’t read the audio.") }
        let writer = try WaveWriter(output)
        defer { if reader.status == .reading { reader.cancelReading() } }
        while let sample = stream.copyNextSampleBuffer() {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let data = CMSampleBufferGetDataBuffer(sample) else { throw AppError("The audio track is empty.") }
                let n = CMBlockBufferGetDataLength(data)
                guard n > 0 else { return }
                var bytes = Data(count: n)
                try bytes.withUnsafeMutableBytes { ptr in
                    guard CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: n, destination: ptr.baseAddress!) == noErr
                    else { throw AppError("Couldn’t read an audio sample.") }
                }
                try writer.append(bytes)
            }
        }
        guard reader.status == .completed, writer.count > 0 else {
            throw reader.error ?? AppError("The file ended before the audio could be read.")
        }
        try writer.close()
        return try summary(output)
    }

    static func open(_ url: URL) throws -> FileHandle {
        let f = try FileHandle(forReadingFrom: url)
        guard let header = try f.read(upToCount: 44), header.count == 44,
              header[0..<4] == Data("RIFF".utf8), header[8..<40] == WaveWriter.header(0)[8..<40]
        else { throw AppError("The recording has an unexpected audio format.") }
        return f
    }

    public static func summary(_ url: URL, bins: Int = 320) throws -> AudioSummary {
        let file = try open(url)
        defer { try? file.close() }
        let count = (Int(try file.seekToEnd()) - 44) / 2
        guard count > 0 else { throw AppError("No audio was recorded.") }
        try file.seek(toOffset: 44)
        var peaks = [Float](repeating: 0, count: min(count, max(1, bins)))
        var offset = 0
        while let bytes = try file.read(upToCount: 65536), !bytes.isEmpty {
            try Task.checkCancellation()
            bytes.withUnsafeBytes { raw in
                for sample in raw.bindMemory(to: Int16.self) {
                    let i = min(peaks.count - 1, offset * peaks.count / count)
                    peaks[i] = max(peaks[i], abs(Float(sample)) / 32768)
                    offset += 1
                }
            }
        }
        return AudioSummary(duration: Double(count) / Double(rate), peaks: peaks)
    }
    public static func mix(mic: URL, system: URL, to destination: URL) throws {
        let micFile = try open(mic), systemFile = try open(system)
        defer { try? micFile.close(); try? systemFile.close() }
        let temp = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mix")
        defer { try? FileManager.default.removeItem(at: temp) }
        let output = try WaveWriter(temp)
        while true {
            try Task.checkCancellation()
            let a = try micFile.read(upToCount: 65536) ?? Data()
            let b = try systemFile.read(upToCount: 65536) ?? Data()
            if a.isEmpty && b.isEmpty { break }
            let values: [Int16] = a.withUnsafeBytes { ma in
                b.withUnsafeBytes { mb in
                    let x = ma.bindMemory(to: Int16.self), y = mb.bindMemory(to: Int16.self)
                    return (0..<max(x.count, y.count)).map { i in
                        let left = i < x.count ? Int(x[i]) : 0
                        let right = i < y.count ? Int(y[i]) : 0
                        return Int16(clamping: left + right)
                    }
                }
            }
            try output.append(values)
        }
        try output.close()
        try FileManager.default.moveItem(at: temp, to: destination)
    }
    public static func concatenate(_ urls: [URL], to destination: URL) throws {
        let writer = try WaveWriter(destination)
        for url in urls {
            let input = try open(url)
            defer { try? input.close() }
            while let bytes = try input.read(upToCount: 128 * 1024), !bytes.isEmpty {
                try Task.checkCancellation()
                try writer.append(bytes)
            }
        }
        try writer.close()
    }

    public static let parakeetWindowSeconds = 120

    // Always search the same final four seconds for a quiet cut. Keep one
    // preceding sample because the segmenter cannot return a zero index.
    static func windowCut(_ samples: [Float]) -> Int {
        samples.withUnsafeBufferPointer {
            QwenSegmenter.boundary(in: $0, target: samples.count - 2 * rate, search: 2 * rate)
        }
    }

    /// Given a growing WAV, find the exact split that windows() will use
    /// after stop. Read only completed frames without touching the writer.
    public static func dictationCut(_ url: URL, from start: Int, available: Int) async throws -> Int? {
        let end = start + parakeetWindowSeconds * rate
        guard start >= 0, available > end else { return nil }
        let lower = end - 4 * rate - 1
        let file = try open(url)
        defer { try? file.close() }
        try file.seek(toOffset: UInt64(44 + lower * 2))
        let bytes = (end - lower) * 2
        guard let data = try file.read(upToCount: bytes), data.count == bytes else {
            throw AppError("The recording ended unexpectedly.")
        }
        let audio = data.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
        return lower + windowCut(audio)
    }

    /// Bounded windows cut near quiet points, so multi-hour files need no giant sample array.
    static func windows(_ url: URL, seconds: Int, frames: Range<Int>? = nil, process: ([Float], Double, Double) async throws -> Void) async throws {
        let file = try open(url)
        defer { try? file.close() }
        let length = (Int(try file.seekToEnd()) - 44) / 2
        let total = frames?.upperBound ?? length
        var at = frames?.lowerBound ?? 0
        guard at >= 0, total <= length, total > at else { throw AppError("No audio was recorded.") }
        while at < total {
            try Task.checkCancellation()
            try file.seek(toOffset: UInt64(at * 2 + 44))
            let request = min(total - at, rate * seconds)
            guard let data = try file.read(upToCount: request * 2), data.count == request * 2 else {
                throw AppError("The recording ended unexpectedly.")
            }
            var samples = data.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
            if at + request < total {
                let cut = windowCut(samples)
                samples.removeSubrange(cut...)
            }
            try await process(samples, Double(at) / Double(rate), Double(at + samples.count) / Double(total))
            at += samples.count
        }
    }
}
