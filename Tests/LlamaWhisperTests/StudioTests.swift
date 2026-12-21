import AVFoundation
import Foundation
import Testing
@testable import LlamaCore
@testable import LlamaWhisper

// Only swap out device access. Each buffer still goes through the production
// converter, queue, live meter, checkpoint writer and transcription code.
private final class FileInput: CaptureDriver {
    let recorder: Recorder
    var document: UUID { recorder.document }
    init(_ recorder: Recorder) { self.recorder = recorder }
    func start(_ chapter: UUID) async throws { try recorder.openSink(chapter) }
    func pause(_ value: Bool) { recorder.pause(value) }
    func stop() async throws -> Double { try await recorder.stop() }
    func checkpoint(_ next: UUID) throws -> Double { try recorder.checkpoint(next) }
    func play(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try #require(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 2, AVSampleRateKey: 48000,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: true
        ]
        let source = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.add(source)
        guard reader.startReading() else { throw AppError("Test media couldn’t be read.") }
        while let buffer = source.copyNextSampleBuffer() {
            recorder.receive(buffer, system: false)
        }
        if let error = reader.error { throw error }
    }
}

@MainActor
private func waitFor(_ timeout: Int = 10, _ test: () -> Bool) async throws {
    let start = ContinuousClock.now
    while !test() {
        if start.duration(to: .now) > .seconds(timeout) { throw AppError("Timed out waiting for app state.") }
        try await Task.sleep(for: .milliseconds(40))
    }
}

private func makeAudio(_ root: URL) throws -> URL {
    let url = root.appendingPathComponent("source.wav")
    let output = try WaveWriter(url)
    try output.append((0..<16000).map { Int16(1000 * sin(Double($0) * 0.06)) })
    try output.close()
    return url
}

@Test @MainActor func importDoesNotOverwriteOriginalOrPersistTestFiles() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let studio = Studio(root: root, defaults: defaults)
    studio.launch()
    try await waitFor { !studio.loading }
    let url = try makeAudio(root)
    let bytes = try Data(contentsOf: url)
    studio.importFiles([url, url])
    try await waitFor { studio.documents.count == 2 && studio.documents.allSatisfy { $0.chapters[0].state != .importing } }
    #expect(try Data(contentsOf: url) == bytes)
    #expect(studio.documents[0].id != studio.documents[1].id)
    #expect(studio.queue.count == 2)
    #expect(studio.documents[0].chapters[0].duration == 1)
    let job = try #require(studio.queue.first)
    studio.cancelJob(job)
    #expect(studio.find(job)?.state == .failed)
    #expect(studio.queue.count == 1)
}

@Test @MainActor func recordPauseCheckpointFinishAndRestore() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = ProcessInfo.processInfo.environment["LLAMA_AUDIO_FIXTURE"]
    let models = fixture == nil ? nil : ModelStore()
    let studio = Studio(root: root, defaults: defaults, modelStore: models)
    // A stalled download lets the offline test exercise queuing without network access.
    if fixture == nil { studio.downloadTasks[.parakeet] = Task {} }
    studio.launch()
    try await waitFor { !studio.loading }
    let file = try fixture.map { URL(fileURLWithPath: $0) } ?? makeAudio(root)
    let duration = try await AVURLAsset(url: file).load(.duration).seconds
    studio.customDriver = { FileInput($0) }
    studio.begin(.recording)
    try await waitFor { !studio.starting }
    let input = try #require(studio.recorder as? FileInput)
    let doc = input.document
    try await input.play(file)
    try await Task.sleep(for: .milliseconds(80))
    try await input.play(file)
    try await waitFor { studio.levels.seconds > 0.15 }
    studio.pause()
    try await input.play(file)
    studio.pause()
    studio.checkpoint()
    try await waitFor { studio.documents.first?.chapters.count == 2 }
    if fixture != nil {
        try await waitFor(180) { studio.documents[0].chapters[0].state == .ready }
        #expect(studio.live)
        #expect(!studio.documents[0].text.isEmpty)
        studio.edit(doc) { $0.chapters[0].revisions[0].passages[0].text = "An edit during recording" }
    }
    try await input.play(file)
    studio.finish()
    try await waitFor(180) {
        !studio.live && (fixture == nil ? studio.queue.count == 2 : !studio.documents[0].busy)
    }
    studio.flush()
    let recovered = try #require(try studio.library.load().documents.first)
    #expect(recovered.chapters.count == 2)
    #expect(abs(recovered.duration - duration * 3) < 0.08)
    #expect(abs(recovered.chapters[0].duration - duration * 2) < 0.04)
    #expect(studio.problem == nil)
    if fixture != nil {
        #expect(recovered.text.hasPrefix("An edit during recording"))
        #expect(recovered.chapters[1].revision?.text.isEmpty == false)
        #expect(recovered.participants.count == 2)
        #expect(recovered.rendered(selection: [recovered.chapters[1].id]).contains("An edit during recording") == false)
    }
}

@Test @MainActor func launchesAtHomeWithExistingLibrary() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let studio = Studio(root: root, defaults: defaults)
    let doc = Document(title: "Test memo", kind: .recording)
    try studio.library.save(doc)
    studio.launch()
    try await waitFor { !studio.loading }
    #expect(studio.atHome)
    #expect(studio.selectedDoc == nil)
    studio.navigate(.recording)
    #expect(!studio.atHome)
    #expect(studio.selectedDoc?.id == doc.id)
    studio.query = "missing"
    studio.edit(doc.id, deferred: true) { $0.title = "Updated" }
    studio.goHome()
    #expect(studio.atHome && studio.selectedDoc == nil && studio.query.isEmpty)
    #expect(try studio.library.load().documents.first?.title == "Updated")
    studio.navigate(.dictation)
    #expect(!studio.atHome && studio.selectedDoc == nil)
    studio.goHome()
    studio.selectDoc(doc)
    #expect(!studio.atHome && studio.selectedDoc?.id == doc.id)
}

@Test @MainActor func voiceMemoUsesMicWithoutChangingRecordingDefaults() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let studio = Studio(root: root, defaults: defaults)
    studio.source = .both
    studio.separate = true
    studio.downloadTasks[.parakeet] = Task {}
    studio.customDriver = { FileInput($0) }
    studio.launch()
    try await waitFor { !studio.loading }
    let audio = try makeAudio(root)
    studio.prepareRecording(memo: true)
    #expect(!studio.live && studio.documents.isEmpty)
    #expect(studio.draft?.input == .mic && studio.draft?.separate == false)
    studio.draft?.title = "Unused"
    studio.back()
    #expect(studio.atHome && studio.draft == nil && studio.documents.isEmpty)
    studio.prepareRecording(memo: true)
    studio.draft?.title = "  Meeting notes  "
    studio.startDraft()
    #expect(studio.draft == nil && studio.selectedDoc?.title == "Meeting notes")
    try await waitFor { !studio.starting }
    let input = try #require(studio.recorder as? FileInput)
    #expect(studio.selectedDoc?.source == .mic)
    #expect(studio.selectedDoc?.chapters.first?.separate == false)
    #expect(studio.source == .both && studio.separate)
    try await input.play(audio)
    studio.goHome()
    #expect(studio.atHome && studio.recordingID == input.document)
    studio.finish()
    try await waitFor { !studio.live && studio.queue.count == 1 }
    #expect(studio.atHome && studio.selectedDoc == nil)
    #expect(studio.documents.first?.duration ?? 0 > 0.9)
}

@Test @MainActor func offlineDictationLogsAndRecoversWithoutPasting() async throws {
    guard let path = ProcessInfo.processInfo.environment["LLAMA_AUDIO_FIXTURE"] else { return }
    let suite = UUID().uuidString
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let studio = Studio(root: root, defaults: defaults, modelStore: ModelStore())
    studio.loading = false
    studio.customDriver = { FileInput($0) }
    studio.spellings = [Spelling("Parakeet")]
    studio.dictationDictionary = false
    studio.begin(.dictation)
    try await waitFor { !studio.starting }
    let first = try #require(studio.dictationSession)
    studio.finish(cancel: true)
    try await waitFor { !studio.live }
    #expect(studio.quickJob == nil && studio.dictationSession == nil && studio.activity == nil)
    #expect(first.stopped != nil)
    studio.begin(.dictation)
    try await waitFor { !studio.starting }
    let input = try #require(studio.recorder as? FileInput)
    let session = try #require(studio.dictationSession)
    await session.waitForCurrentWork()
    try await input.play(URL(fileURLWithPath: path))
    studio.finish()
    try await waitFor(180) { !studio.live && studio.quickJob == nil }
    #expect(studio.activity == nil)
    let saved = try studio.library.load().documents
    #expect(saved.count == 1)
    let doc = try #require(saved.first)
    #expect(doc.kind == .dictation && !doc.text.isEmpty)
    let timing = try #require(doc.dictationTiming)
    #expect(timing.model == .parakeet && timing.dictionaryCount == 0)
    #expect(timing.afterStop > 0 && timing.transcription > 0)
    #expect(timing.outcome == .saved)
}
