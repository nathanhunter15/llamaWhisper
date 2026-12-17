import Foundation
import Testing
@testable import LlamaCore
@testable import LlamaWhisper

@Test func voiceEnrollmentMatchesMeetingAudio() async throws {
    let engine = SpeechEngine()
    await #expect(throws: AppError.self) { _ = try await engine.voiceSample([]) }
    guard let directory = ProcessInfo.processInfo.environment["LLAMA_VOICE_FIXTURES"] else { return }
    let dir = URL(fileURLWithPath: directory)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let lib = Library(root: root)
    var voices: [Voice] = []
    for stem in ["first", "second"] {
        let url = root.appendingPathComponent(stem + ".wav")
        _ = try await AudioFiles.convert(dir.appendingPathComponent(stem + ".aiff"), to: url)
        let pcm = try Data(contentsOf: url).dropFirst(44)
        let signal = pcm.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
        let vector = try await engine.voiceSample(signal)
        voices.append(Voice(name: stem, vector: vector))
    }
    try lib.saveVoices(voices)
    let restored = try lib.loadVoices()
    let meeting = root.appendingPathComponent("meeting.wav")
    _ = try await AudioFiles.convert(dir.appendingPathComponent("long.wav"), to: meeting)
    let result = try await engine.transcribe(meeting, options: .init(model: .parakeet, separate: true))
    let matches = result.embeddings.values.compactMap { Participant(label: "", vector: $0).suggestion(in: restored)?.name }
    #expect(Set(matches) == ["first", "second"])
    let suggestions = result.revision.passages.compactMap { line -> String? in
        guard let key = line.speaker, let vector = result.embeddings[key] else { return nil }
        return Participant(label: "", vector: vector).suggestion(in: restored)?.name
    }
    #expect(suggestions.first == "first")
    #expect(suggestions.last == "second")
}

@Test @MainActor func enrollmentIsExplicitAndNeverCreatesARecording() throws {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let studio = Studio(root: root, defaults: defaults)
    #expect(!studio.enroll(name: " ", vector: [1, 0]))
    #expect(!studio.enroll(name: "Speaker", vector: [0, 0]))
    #expect(!studio.enroll(name: "Speaker", vector: [Float.nan, 0]))
    #expect(studio.enroll(name: "Speaker", vector: [1, 0]))
    #expect(studio.enroll(name: "  speaker ", vector: [0.95, 0.05]))
    let saved = try studio.library.loadVoices()
    #expect(saved.count == 1 && saved.first?.samples == 2)
    #expect(Participant(label: "", vector: [1, 0]).suggestion(in: saved)?.name == "Speaker")
    #expect(try studio.library.load().documents.isEmpty)
    #expect(studio.saveVoiceList([]))
    #expect(try studio.library.loadVoices().isEmpty)
}
