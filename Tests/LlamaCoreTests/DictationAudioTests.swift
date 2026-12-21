import Foundation
import Testing
@testable import LlamaCore

@Test func liveCutsAvoidBriefDipsAndKeepAllFrames() async throws {
    let rate = WaveWriter.rate
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try WaveWriter(url, live: true)
    let signal = [Int16](repeating: 1_500, count: 111 * rate)
    try writer.append(signal)
    try writer.append([Int16](repeating: 0, count: rate / 10))
    try writer.append([Int16](repeating: 2_000, count: 6 * rate))
    let early = try await AudioFiles.dictationCut(url, from: 0, available: writer.count)
    #expect(early == nil)
    let silence = writer.count
    try writer.append([Int16](repeating: 0, count: rate))
    try writer.append([Int16](repeating: 2_500, count: 4 * rate))
    let boundary = try await AudioFiles.dictationCut(url, from: 0, available: writer.count)
    let cut = try #require(boundary)
    #expect((silence..<silence + rate).contains(cut))
    var samples = [Float]()
    try await AudioFiles.windows(url, seconds: 120, frames: 0..<cut) { chunk, offset, _ in
        #expect(offset == 0)
        samples += chunk
    }
    try writer.append([1, 2, 3])
    try writer.close()
    try await AudioFiles.windows(url, seconds: 120, frames: cut..<writer.count) { chunk, offset, _ in
        #expect(offset == Double(cut) / Double(rate))
        samples += chunk
    }
    try await AudioFiles.windows(url, seconds: 120) { full, _, _ in
        #expect(samples.prefix(full.count).elementsEqual(full))
        samples.removeFirst(full.count)
    }
    #expect(samples.isEmpty)
    await #expect(throws: AppError.self) {
        try await AudioFiles.windows(url, seconds: 120, frames: 0..<(writer.count + 1)) { _, _, _ in }
    }
}

@Test func continuousSpeechKeepsOfflineBoundary() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try WaveWriter(url)
    try writer.append([Int16](repeating: 1_000, count: 123 * WaveWriter.rate))
    try writer.close()
    let cut = try await AudioFiles.dictationCut(url, from: 0, available: writer.count)
    var offsets = [Int]()
    try await AudioFiles.windows(url, seconds: 120) { _, offset, _ in
        offsets.append(Int((offset * Double(WaveWriter.rate)).rounded()))
    }
    #expect(cut != nil)
    #expect(offsets.last == cut)
}
