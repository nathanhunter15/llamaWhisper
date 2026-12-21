import Foundation
import Testing
import LlamaCore
@testable import LlamaWhisper

@Test @MainActor func metricsFollowDictationWithoutExportingText() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var doc = Document(title: "private title", kind: .dictation)
    var chapter = Chapter(model: .parakeet, separate: false)
    chapter.duration = 100
    chapter.finish(Revision(model: .parakeet, passages: [Passage("private words", start: 0, end: 1)]))
    doc.chapters = [chapter]
    let library = Library(root: root)
    try library.save(doc)
    #expect(try library.load().documents.first?.dictationTiming == nil)
    var timing = DictationTiming(model: .parakeet, dictionaryCount: 7, backgroundEnabled: true)
    timing.afterStop = 0.5
    timing.backgroundWork = 1
    timing.finalWork = 0.25
    timing.outcome = .pasted
    doc.dictationTiming = timing
    try library.save(doc)
    let restored = try #require(try library.load().documents.first)
    #expect(restored.dictationTiming == timing)
    let csv = DictationTimingsView.csv([try #require(DictationTimingsView.Row(restored))])
    #expect(csv.contains(",parakeet,100.0000,0.5000,1.2500,"))
    #expect(!csv.contains("private"))
    #expect(!csv.contains(doc.id.uuidString))
    #expect(csv.hasSuffix(",pasted"))
}

@Test @MainActor func dictationPreparesAndStreamsFile() async throws {
    guard let path = ProcessInfo.processInfo.environment["LLAMA_LATENCY_FIXTURE"] else { return }
    let url = URL(fileURLWithPath: path)
    let duration = try AudioFiles.summary(url).duration
    let engine = SpeechEngine()
    let options = SpeechOptions(model: .parakeet)
    let cancelled = DictationSession(engine: engine, url: url, options: options, background: true)
    let run = DictationSession(engine: engine, url: url, options: options, background: true, after: cancelled.cancel())
    await run.waitForCurrentWork()
    for second in stride(from: 32, to: Int(duration), by: 6) {
        run.advance(seconds: Double(second))
        await run.waitForCurrentWork()
    }
    #expect(run.through > 0)
    #expect(run.timing.backgroundAudio > 0)
    let split = Double(run.through) / 16_000
    run.advance(seconds: duration - 0.05)
    await run.waitForCurrentWork()
    run.markStop()
    let output = try await run.finish(duration: duration)
    let stats = run.complete(.saved)
    #expect(!stats.fallback && !output.revision.text.isEmpty)
    #expect(stats.backgroundWork > 0 && stats.finalWork > 0)
    #expect(stats.afterStop >= stats.finalWork)
    #expect(output.revision.passages.contains { $0.start < split })
    #expect(output.revision.passages.contains { $0.start >= split })
    #expect(output.revision.passages.allSatisfy { $0.start >= 0 && $0.end <= duration + 0.001 })

    let disabled = DictationSession(engine: engine, url: url, options: options, background: false)
    await disabled.waitForCurrentWork()
    disabled.advance(seconds: duration)
    await disabled.waitForCurrentWork()
    #expect(disabled.timing.alreadyLoaded && disabled.through == 0)
    let all = try await disabled.finish(duration: duration)
    #expect(!all.revision.text.isEmpty)
    #expect(all.revision.text == output.revision.text)
    #expect(all.revision.passages.map(\.start) == output.revision.passages.map(\.start))
    #expect(all.revision.passages.map(\.end) == output.revision.passages.map(\.end))
}
