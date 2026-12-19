import Foundation
import Testing
@testable import LlamaCore
@testable import LlamaWhisper

@Test func dictionaryWholeWordsAndPhrases() {
    let rules = PersonalDictionary([
        Spelling("ChatGPT", variants: ["chat gpt", "chat g b t"]),
        Spelling("Chat", variants: []), Spelling("C++", variants: ["see plus plus"]),
        Spelling("Résumé", variants: ["resume"])
    ])
    #expect(rules.correct("chat gPt, CHAT   G B T! chat.") == "ChatGPT, ChatGPT! Chat.")
    #expect(rules.correct("chatter, superchat, chat_2, chat4, échats") == "chatter, superchat, chat_2, chat4, échats")
    #expect(rules.correct("“RESUME” in see plus plus.") == "“Résumé” in C++.")
    #expect(PersonalDictionary([]).correct("  foo\n") == "  foo\n")
    let many = (1...150).map { Spelling("Term\($0)", variants: ["term \($0)"]) }
    #expect(PersonalDictionary(many).correct("term 150") == "Term150")
}

@Test func dictionaryPreservesEarlierEditsAndSelectedChapters() {
    let rules = PersonalDictionary([Spelling("macOS", variants: ["mac os"])])
    var doc = Document(title: "", kind: .recording)
    var chapter = Chapter(model: .parakeet, separate: true)
    let original = Revision(model: .parakeet, passages: [Passage("Use mac os.", start: 2, end: 4, speaker: "a")])
    chapter.finish(original)
    doc.chapters = [chapter, chapter]
    doc.chapters[1].id = UUID()
    #expect(rules.apply(to: &doc, parts: [chapter.id]) == 1)
    #expect(doc.chapters[1].revisions == [original])
    #expect(doc.chapters[0].revisions.first == original)
    #expect(doc.chapters[0].revision?.id != original.id)
    var expected = original.passages
    expected[0].text = "Use macOS."
    #expect(doc.chapters[0].revision?.passages == expected)
    #expect(rules.apply(to: &doc) == 1)
    #expect(rules.apply(to: &doc) == 0)
}

@Test @MainActor func dictionaryMigratesAndPersists() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    defaults.set(" Parakeet\n\nmacOS \nMACOS", forKey: "vocabulary")
    let studio = Studio(root: root, defaults: defaults)
    #expect(studio.spellings.map(\.preferred) == ["Parakeet", "macOS"])
    studio.spellings.append(Spelling("SwiftUI", variants: ["swift ui", "Swift UI", "swiftUI"]))
    #expect(studio.spellings.last?.variants == ["swift ui"])
    #expect(Studio(root: root, defaults: defaults).spellings == studio.spellings)
    studio.spellings = []
    #expect(Studio(root: root, defaults: defaults).spellings.isEmpty)
}

@Test func dictionaryRunsOnParakeetOutput() async throws {
    guard let path = ProcessInfo.processInfo.environment["LLAMA_DICTATION_FIXTURE"] else { return }
    let engine = SpeechEngine()
    let file = URL(fileURLWithPath: path)
    let raw = try await engine.transcribe(file, options: .init(model: .parakeet))
    let word = try #require(raw.revision.text.split(whereSeparator: { !$0.isLetter }).first)
    let entry = Spelling("✓", variants: [String(word)])
    let corrected = try await engine.transcribe(file, options: .init(model: .parakeet, spellings: [entry]))
    #expect(corrected.revision.text.contains("✓"))
    #expect(corrected.revision.text == PersonalDictionary([entry]).correct(raw.revision.text))
}
