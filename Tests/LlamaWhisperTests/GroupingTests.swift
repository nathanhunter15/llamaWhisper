import AppKit
import Testing
@testable import LlamaCore
@testable import LlamaWhisper

@MainActor
private func history(_ count: Int, in root: URL) throws -> Studio {
    let studio = Studio(root: root, defaults: UserDefaults(suiteName: UUID().uuidString)!)
    for index in 0..<count {
        var doc = Document(title: "Dictation", kind: .dictation, source: .mic)
        doc.created = Date(timeIntervalSince1970: Double(index) * 86400)
        var part = Chapter(model: .parakeet, separate: false)
        part.duration = 1
        part.finish(Revision(model: .parakeet, passages: [Passage("Take \(index)", start: 0, end: 1)]))
        doc.chapters = [part]
        try studio.library.save(doc)
        let writer = try WaveWriter(studio.library.audio(doc.id, part.id))
        try writer.append([Int16](repeating: Int16(index), count: WaveWriter.rate))
        try writer.close()
        studio.documents.insert(doc, at: 0)
    }
    studio.navigate(.dictation)
    return studio
}

@Test @MainActor func commandTogglesAndShiftFollowsVisibleRows() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let studio = try history(6, in: root)
    let id = studio.documents.map(\.id)
    studio.clickHistory(id[1], modifiers: [])
    studio.clickHistory(id[4], modifiers: .command)
    #expect(studio.historyIDs == [id[1], id[4]])
    studio.clickHistory(id[2], modifiers: [.shift, .command])
    #expect(studio.historyIDs == Set(id[1...4]))
    studio.clickHistory(id[5], modifiers: .shift)
    #expect(studio.historyIDs == [id[4], id[5]])
    studio.clickHistory(id[4], modifiers: .command)
    #expect(studio.selectedDoc?.id == id[5])
    studio.clickHistory(id[5], modifiers: .command)
    #expect(studio.historyIDs.isEmpty)
    studio.documents[1].title = "Match"
    studio.documents[4].title = "Match"
    studio.query = "Match"
    studio.clickHistory(id[4], modifiers: [])
    studio.clickHistory(id[1], modifiers: .shift)
    #expect(studio.pickedDictations.map(\.id) == [id[4], id[1]])
    studio.query = ""
    #expect(studio.historyIDs == [id[1]])
    studio.navigate(.recording)
    #expect(studio.historyIDs.isEmpty)
}

@Test @MainActor func groupedRecordingSurvivesRemovalOfOriginals() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let studio = try history(3, in: root)
    let docs = studio.documents
    studio.edit(docs[0].id, deferred: true) {
        $0.chapters[0].finish(Revision(model: .parakeet, passages: [Passage("Edited", start: 0, end: 1)]))
    }
    studio.clickHistory(docs[2].id, modifiers: .command)
    await studio.groupSelection()
    let result = try #require(studio.selectedDoc)
    #expect(result.kind == .recording)
    #expect(result.text == "Take 0\n\nEdited")
    #expect(result.chapters.count == 2)
    #expect(result.duration == 2)
    #expect(result.chapters.last?.revisions.count == 2)
    #expect(studio.historyIDs == [result.id])
    let library = studio.library
    #expect(try library.load().documents.count == 4)
    for (original, copy) in zip([docs[2], docs[0]], result.chapters) {
        #expect(original.chapters[0].id != copy.id)
        let audio = try Data(contentsOf: library.audio(original.id, original.chapters[0].id))
        try FileManager.default.removeItem(at: library.directory(original.id))
        #expect(try Data(contentsOf: library.audio(result.id, copy.id)) == audio)
    }
    #expect(try library.load().documents.first == result)
}

@Test @MainActor func incompleteSelectionDoesNotCreatePartialRecording() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let studio = try history(2, in: root)
    let first = studio.documents[0]
    studio.clickHistory(studio.documents[1].id, modifiers: .shift)
    studio.documents[0].chapters[0].state = .working
    #expect(!studio.canGroup && !studio.canTrashSelection)
    studio.moveToTrash(studio.historyIDs)
    #expect(studio.documents.count == 2)
    studio.documents[0] = first
    studio.problem = nil
    try FileManager.default.removeItem(at: studio.library.audio(first.id, first.chapters[0].id))
    await studio.groupSelection()
    #expect(studio.problem != nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: studio.library.recordings.path).count == 2)
    #expect(studio.historyIDs.count == 2)
}
