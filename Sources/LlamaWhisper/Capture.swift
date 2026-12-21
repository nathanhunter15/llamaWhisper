import Foundation
import AppKit
import LlamaCore

protocol CaptureDriver: AnyObject {
    var document: UUID { get }
    func start(_ chapter: UUID) async throws
    func pause(_ value: Bool)
    func checkpoint(_ next: UUID) throws -> Double
    func stop() async throws -> Double
}
extension Recorder: CaptureDriver {}

extension Studio {
    func beginDictation() {
        guard !live, !sampling, !loading, quickJob == nil else { return }
        guard installed.contains(dictationModel) else {
            hud.message("Download a model first")
            onOpen?(); dialog = .tools(.models)
            return
        }
        target = PasteTarget(prepareEditor: true)
        begin(.dictation)
    }
    func begin(_ kind: LibraryKind, input override: CaptureSource? = nil, speakers: Bool? = nil, title requestedTitle: String = "") {
        guard !live, !sampling, !loading, quickJob == nil else { return }
        let dictation = kind == .dictation
        player.stop()
        let fromHome = atHome
        let input = dictation ? CaptureSource.mic : (override ?? source)
        let pendingDraft = draft
        let title = dictation ? "Dictation" : requestedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        microphones.refresh()
        let mic = input == .system ? nil : microphones.current
        if input != .system && mic == nil && customDriver == nil {
            issue("Microphone unavailable. Choose another microphone and try again.")
            target = nil
            return
        }
        var doc = Document(title: title, kind: kind, source: input)
        doc.microphoneName = mic?.name
        let part = Chapter(model: dictation ? dictationModel : model, separate: !dictation && (speakers ?? separate))
        doc.chapters = [part]
        let job = Job(doc: doc.id, part: part.id)
        do { try library.save(doc, beforeCapture: true) } catch { issue(error.localizedDescription); return }
        documents.insert(doc, at: 0)
        levels.reset()
        completedDuration = 0
        paused = false
        starting = true
        pendingStop = false
        cancelling = false
        if dictation {
            quickJob = job
            dictationSession = DictationSession(engine: quick, url: library.audio(job.doc, job.part),
                options: SpeechOptions(model: part.model, spellings: dictationDictionary ? spellings : []),
                background: backgroundDictation, after: draining)
            draining = nil
            if fromHome && target == nil { selectDoc(doc) }
            else { hud.show(levels, beside: target?.indicatorAnchor) }
        } else {
            selectDoc(doc)
            if !installed.contains(model) { download(model) }
        }
        let device = Recorder(library: library, document: doc.id, source: input, microphoneID: mic?.id) { [weak self] time, peak in
            Task { @MainActor in
                guard let self, self.recorder?.document == job.doc, !self.paused else { return }
                self.levels.append(time, peak)
                if dictation { self.dictationSession?.advance(seconds: time) }
            }
        } failure: { [weak self] error in
            Task { @MainActor in
                guard let self, self.recorder?.document == job.doc else { return }
                self.finish()
                self.issue("Recording stopped. \(error)")
            }
        }
        let capture: any CaptureDriver = customDriver?(device) ?? device
        recorder = capture
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Recording audio")
        Task {
            do {
                try await capture.start(part.id)
                starting = false
                if pendingStop { finish(cancel: cancelling) }
            } catch {
                let captured = try? await capture.stop()
                recorder = nil
                starting = false
                endActivity()
                if dictation { endDictation(); hud.close() }
                // A device can fail after delivering the first buffers. Only
                // discard a failed memo when the sink confirmed it was empty.
                if !dictation && captured != 0 {
                    finalise(job, source: input, repair: true)
                } else {
                    discard(job.doc)
                    if fromHome { goHome() }
                    if let pendingDraft, !dictation { draft = pendingDraft }
                }
                onOpen?()
                issue(error.localizedDescription)
            }
        }
    }
    private func discard(_ id: UUID) {
        // Used only for an explicitly cancelled dictation or a failed capture start.
        saves.removeValue(forKey: id)?.cancel()
        do {
            try library.trash(id)
            documents.removeAll { $0.id == id }
            if selected == id { show(visible.first?.id) }
        } catch { issue(error.localizedDescription) }
    }
    func pause() {
        guard let recorder, !starting, !stopping else { return }
        paused.toggle()
        recorder.pause(paused)
    }
    func checkpoint() {
        guard let recorder, !starting, !stopping, !isDictating, levels.seconds > 0.15,
              let doc = documents.first(where: { $0.id == recorder.document }), let old = doc.chapters.last else { return }
        let next = Chapter(model: old.model, separate: old.separate)
        do {
            // Journal the new ID before switching files, so recovery knows where to look.
            var journal = doc
            journal.chapters.append(next)
            try library.save(journal, beforeCapture: true)
            let length = try recorder.checkpoint(next.id)
            seenIntro = true
            completedDuration += length
            levels.reset()
            edit(doc.id) { updated in
                updated.chapters[updated.chapters.count - 1].duration = length
                updated.chapters[updated.chapters.count - 1].state = .queued
                updated.chapters.append(next)
            }
            finalise(Job(doc: doc.id, part: old.id), source: doc.source)
        } catch {
            save(doc.id)
            issue(error.localizedDescription)
            finish()
        }
    }
    private func endActivity() {
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
    }
    func finish(cancel: Bool = false) {
        guard let capture = recorder, !stopping else { return }
        // The second tap chooses the destination. Do this before the audio and
        // model work, including when the microphone is still starting up.
        if isDictating { dictationSession?.markStop() }
        if isDictating, target != nil, !pendingStop, !cancel { target = PasteTarget() }
        if starting { pendingStop = true; cancelling = cancel; return }
        guard let doc = documents.first(where: { $0.id == capture.document }), let part = doc.chapters.last else { return }
        let job = Job(doc: doc.id, part: part.id)
        let dictation = isDictating
        stopping = true
        if dictation { if cancel { hud.close() } else { hud.processing() } }
        Task {
            defer {
                stopping = false; recorder = nil; paused = false; levels.reset()
                if !dictation { endActivity() }
            }
            do {
                let length = try await capture.stop()
                if cancel && dictation {
                    endDictation(); discard(doc.id)
                } else if length == 0 && doc.chapters.count > 1 {
                    edit(doc.id) { $0.chapters.removeLast() }
                } else {
                    editPart(job) { $0.duration = length; $0.state = .queued }
                    finalise(job, source: doc.source, dictation: dictation)
                }
            } catch {
                if dictation {
                    fail(job, error)
                    endDictation(failed: job); hud.message("Check Dictations")
                } else {
                    finalise(job, source: doc.source, repair: true)
                    issue(error.localizedDescription)
                }
            }
        }
    }
    func endDictation(failed: Job? = nil) {
        if let failed, let session = dictationSession {
            let timing = session.complete(.failed)
            edit(failed.doc) { $0.dictationTiming = timing }
        }
        draining = dictationSession?.cancel()
        dictationSession = nil
        quickTask = nil
        quickJob = nil
        target = nil
        endActivity()
    }

    private func finalise(_ job: Job, source: CaptureSource?, dictation: Bool = false, repair: Bool = false) {
        Task {
            do {
                let summary = try await Task.detached(priority: .userInitiated) { [library] in
                    try library.finalise(job.doc, job.part, source: source, repair: repair)
                }.value
                if dictation { transcribeDictation(job, details: summary) }
                else { enqueue(job, details: summary) }
            } catch {
                fail(job, error)
                if dictation { endDictation(failed: job); hud.message(error.localizedDescription) }
            }
        }
    }
}
