import Foundation
import Testing
@testable import LlamaCore

private func sandbox() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("llama-tests-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func line(_ text: String, duration: Double = 3) -> Chapter {
    var c = Chapter(model: .parakeet, separate: false)
    c.duration = duration
    c.finish(Revision(model: .parakeet, passages: [Passage(text, start: 0, end: duration)]))
    return c
}

@Test func checkpointAudioKeepsExactSamples() throws {
    let root = try sandbox()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let id = UUID()
    var files: [URL] = []
    var expected = Data()
    for index in 0..<24 {
        let part = UUID()
        let sink = try ClipSink(library: library, document: id, chapter: part, source: .mic)
        let samples = (0..<2031).map { Int16(truncatingIfNeeded: $0 + index * 2031) }
        try sink.receive(samples, system: false, time: 0)
        sink.paused = true
        try sink.receive([1, 2, 3], system: false, time: 0.2)
        sink.paused = false
        try sink.close()
        expected.append(samples.withUnsafeBytes { Data($0) })
        files.append(library.audio(id, part))
    }
    let joined = root.appendingPathComponent("joined.wav")
    try AudioFiles.concatenate(files, to: joined)
    let data = try Data(contentsOf: joined)
    #expect(data.dropFirst(44) == expected)
    #expect(try AudioFiles.summary(joined).peaks.count == 320)
}

@Test func mixedTrackHandlesClippingAndGaps() throws {
    let root = try sandbox()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let id = UUID(), part = UUID()
    let sink = try ClipSink(library: library, document: id, chapter: part, source: .both)
    try sink.receive(Array(repeating: 25000, count: 16000), system: false, time: 50)
    try sink.receive(Array(repeating: 25000, count: 8000), system: true, time: 50.5)
    try sink.close()
    let summary = try library.finalise(id, part, source: .both)
    #expect(summary.duration == 1)
    let data = try Data(contentsOf: library.audio(id, part))
    let samples = data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
    #expect(samples.count == 16000)
    #expect(samples[7999] == 25000)
    #expect(samples[8000] == Int16.max)
}

@Test func recoverRecordingAndDamagedManifestIndependently() throws {
    let root = try sandbox()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    var doc = Document(title: "Notes", kind: .recording, source: .mic)
    let part = Chapter(model: .parakeet, separate: false)
    doc.chapters = [line("Keep this edit"), part]
    try library.save(doc)
    let url = library.audio(doc.id, part.id)
    var bytes = WaveWriter.header(0)
    bytes.append(Data(repeating: 1, count: 32001))
    try bytes.write(to: url)
    let damaged = library.directory(UUID())
    try FileManager.default.createDirectory(at: damaged, withIntermediateDirectories: true)
    let result = try library.load()
    #expect(result.unreadable.count == 1)
    let recovered = try #require(result.documents.first)
    #expect(recovered.text == "Keep this edit")
    #expect(recovered.chapters[1].duration == 1)
    #expect(recovered.chapters[1].state == .queued)
    let repaired = try Data(contentsOf: url)
    #expect(repaired.prefix(44) == WaveWriter.header(16000))
    #expect(repaired.count == 32044)
}

@Test func subtitleAndCopySelectionFollowTimeline() {
    var doc = Document(title: "Interview", kind: .recording)
    doc.chapters = [line("First", duration: 1.5), line("Second", duration: 2.5), line("Third", duration: 4.01)]
    let selection: Set<UUID> = [doc.chapters[2].id, doc.chapters[0].id]
    #expect(doc.rendered(selection: selection) == "First\n\nThird")
    #expect(doc.rendered(.srt, selection: selection) == "1\n00:00:00,000 --> 00:00:01,500\nFirst\n\n2\n00:00:01,500 --> 00:00:05,510\nThird")
    #expect(doc.rendered(.vtt).hasPrefix("WEBVTT\n\n1\n00:00:00.000"))
    #expect(doc.rendered(.md).contains("## Part 2"))
    #expect(clockText(3667.9) == "1:01:07")
}

@Test func labelsSurviveCheckpointsAndRetranscription() throws {
    var doc = Document(title: "Recording", kind: .recording)
    let first = Chapter(model: .parakeet, separate: true)
    let second = Chapter(model: .qwen, separate: true)
    doc.chapters = [first, second]
    func output(_ key: String, _ text: String, _ model: SpeechModel) -> SpeechOutput {
        SpeechOutput(Revision(model: model, passages: [Passage(text, start: 0, end: 1, speaker: key)]),
                     embeddings: [key: [0.99, 0.01]])
    }
    doc.integrate(output("S1", "Before", .parakeet), chapterID: first.id)
    doc.participants[0].label = "Host"
    doc.participants[0].named = true
    doc.chapters[0].revisions[0].passages[0].text = "Edited"
    doc.integrate(output("S2", "Next", .qwen), chapterID: second.id)
    doc.integrate(output("S1", "Alternate", .turbo), chapterID: first.id)
    #expect(doc.participants.count == 1)
    #expect(doc.rendered() == "Host: Alternate\n\nHost: Next")
    doc.chapters[0].current = 0
    #expect(doc.rendered(names: false) == "Edited\n\nNext")
    #expect(doc.contains("edited"))
    #expect(doc.contains("HOST"))
}

@Test func profilesAreOptionalAndAmbiguityDoesNotSuggest() throws {
    let root = try sandbox()
    defer { try? FileManager.default.removeItem(at: root) }
    let lib = Library(root: root)
    var a = Voice(name: "Host", vector: [0, 1])
    a.learn([0.1, 0.9])
    let b = Voice(name: "Guest", vector: [0, 1])
    let participant = Participant(label: "Speaker 1", vector: [0.1, 0.98])
    #expect(participant.suggestion(in: []) == nil)
    #expect(participant.suggestion(in: [a])?.id == a.id)
    #expect(participant.suggestion(in: [a, b]) == nil)
    try lib.saveVoices([a])
    #expect(try lib.loadVoices() == [a])
    try lib.saveVoices([])
    #expect(try lib.loadVoices().isEmpty)
}

@Test func speechSegmentationAndSpeakerBoundaries() {
    let t = SpeakerTimeline(turns: [Turn(id: "a", start: 0, end: 3), Turn(id: "b", start: 3, end: 6)])
    let rows = t.passages([TimedText(start: 0, end: 0.2, text: "First"),
                           TimedText(start: 0.3, end: 0.7, text: "sentence."),
                           TimedText(start: 2.99, end: 3.6, text: "Next")])
    #expect(rows.map(\.speaker) == ["a", "b"])
    #expect(rows.first?.text == "First sentence.")
    #expect(t.boundaries(from: 0, to: 6) == [0, 3, 6])
}

@Test func shortcutIgnoresRepeatsAndChords() {
    var key = ShortcutState()
    #expect(key.modifier(pressed: true, hold: false, hasOtherModifiers: false) == nil)
    #expect(key.modifier(pressed: true, hold: false, hasOtherModifiers: false) == nil)
    #expect(key.modifier(pressed: false, hold: false, hasOtherModifiers: false) == .toggle)
    _ = key.modifier(pressed: true, hold: false, hasOtherModifiers: false)
    _ = key.otherKey(escape: false, hold: false)
    #expect(key.modifier(pressed: false, hold: false, hasOtherModifiers: false) == nil)
    #expect(key.modifier(pressed: true, hold: true, hasOtherModifiers: false) == .start)
    #expect(key.modifier(pressed: false, hold: true, hasOtherModifiers: false) == .stop)
    #expect(key.otherKey(escape: true, hold: false) == .cancel)
}

@Test func modelDownloadsArePinnedAndVerified() throws {
    let temp = try sandbox()
    defer { try? FileManager.default.removeItem(at: temp) }
    for m in SpeechModel.allCases {
        #expect(!m.assets.isEmpty)
        #expect(Set(m.assets.map(\.path)).count == m.assets.count)
        for asset in m.assets {
            #expect([40, 64].contains(asset.digest.count))
            #expect(asset.remote.contains("/resolve/"))
            #expect(!asset.remote.contains("/main/"))
            #expect(!asset.path.contains(".."))
            #expect(asset.remote.hasPrefix("https://huggingface.co/"))
        }
        #expect(!ModelStore(root: temp).installed(m))
    }
    let data = Data("abc".utf8)
    let file = temp.appendingPathComponent("example")
    try data.write(to: file)
    let metadata = ModelFile("", "", 3, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(try metadata.matches(file))
    try Data("bad".utf8).write(to: file)
    #expect(try !metadata.matches(file))
}

@Test func liveAudioIsVisibleBeforeCloseAndRecoversUnflushedTail() throws {
    let root = try sandbox()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let chapter = Chapter(model: .parakeet, separate: false)
    var doc = Document(title: "Memo", kind: .recording, source: .mic)
    doc.chapters = [chapter]
    try library.save(doc, beforeCapture: true)
    let url = library.audio(doc.id, chapter.id)
    let sink = try ClipSink(library: library, document: doc.id, chapter: chapter.id, source: .mic)
    try sink.receive([Int16](repeating: 1, count: 160), system: false, time: 0)
    #expect(try Data(contentsOf: url).count == 44 + 320)
    try sink.receive([Int16](repeating: 2, count: 15840), system: false, time: 0.01)
    try sink.receive([Int16](repeating: 3, count: 8000), system: false, time: 1)
    let interrupted = try Data(contentsOf: url)
    #expect(interrupted.prefix(44) == WaveWriter.header(16000))
    #expect(interrupted.count == 44 + 48000)
    // Reopen a snapshot taken before the sink was closed.
    let copy = Library(root: root.appendingPathComponent("snapshot"))
    try FileManager.default.createDirectory(at: copy.recordings, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: library.directory(doc.id), to: copy.directory(doc.id))
    try sink.close()
    let recovered = try #require(copy.load().documents.first?.chapters.first)
    #expect(recovered.state == .queued)
    #expect(recovered.duration == 1.5)
    let bytes = try Data(contentsOf: copy.audio(doc.id, chapter.id))
    #expect(bytes.prefix(44) == WaveWriter.header(24000))
    #expect(bytes.dropFirst(44) == interrupted.dropFirst(44))
}

@Test func shortReplyBoundariesPreserveWordsAndUseWindowOffsets() {
    let words = [
        TimedText(start: 120.1, end: 121, text: "Ready?"),
        TimedText(start: 121, end: 121.5, text: "Yes."),
        TimedText(start: 121.6, end: 122, text: "Let's"),
        TimedText(start: 122, end: 122.5, text: "begin.")
    ]
    let phrases = VoiceMatching.phrases(words, offset: 120, duration: 2.5)
    #expect(phrases.map(\.words) == [0..<1, 1..<2, 2..<4])
    #expect(phrases[1].time == 1..<1.5)
    var timeline = SpeakerTimeline(turns: [Turn(id: "a", start: 120, end: 123)])
    #expect(timeline.passages(words).count == 1)
    timeline.wordSpeakers = [1: "b"]
    let passages = timeline.passages(words)
    #expect(passages.map(\.speaker) == ["a", "b", "a"])
    #expect(passages.map(\.text) == ["Ready?", "Yes.", "Let's begin."])
}

@Test func matchingRejectsAmbiguousOrUnrelatedSpeech() {
    let voices = [Voice(name: "Host", vector: [1, 0, 0]), Voice(name: "Guest", vector: [0, 1, 0])]
    #expect(VoiceMatching.match([1, 1, 0], voices: voices, minimum: 0.52, margin: 0.12) == nil)
    #expect(VoiceMatching.match([0, 0, 1], voices: voices, minimum: 0.52, margin: 0.12) == nil)
    #expect(VoiceMatching.match([0, 1, 0], voices: voices, minimum: 0.52, margin: 0.12) == voices.last?.id)
}

@Test func newPassUsesCleanerVoiceWithoutChangingSavedNamesOrPreviousText() throws {
    let a = Voice(name: "Host", vector: [1, 0]), b = Voice(name: "Guest", vector: [0, 1])
    var doc = Document(title: "", kind: .recording)
    doc.chapters = [line("Original")]
    let prior = doc.chapters[0].revision
    doc.participants = [Participant(label: "Speaker 1", vector: [1,1])]
    let revision = Revision(model: .parakeet, passages: [
        Passage("First", start: 0, end: 1, speaker: "one"),
        Passage("Second", start: 1, end: 3, speaker: "two")
    ])
    let result = SpeechOutput(revision, embeddings: ["one": a.vector, "two": b.vector],
                              matchedVoices: ["one": a.id, "two": b.id])
    doc.integrate(result, chapterID: doc.chapters[0].id)
    #expect(doc.chapters[0].revisions.first == prior)
    #expect(doc.participants.count == 2)
    #expect(doc.participants.compactMap { $0.suggestion(in: [a,b])?.id } == [a.id,b.id])
    #expect(doc.participants.allSatisfy { !$0.named && $0.profileID == nil })
}
