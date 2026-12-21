import Foundation
import AppKit
import UniformTypeIdentifiers
import LlamaCore

extension Studio {
    func download(_ model: SpeechModel) {
        guard downloadTasks[model] == nil else { return }
        downloadProblems[model] = nil
        downloads[model] = 0
        let gate = ProgressGate()
        downloadTasks[model] = Task {
            defer { downloads[model] = nil; downloadTasks[model] = nil }
            do {
                try await store.install(model) { [weak self] fraction in
                    if gate.accept(fraction) {
                        Task { @MainActor in
                            if self?.downloads[model] != nil { self?.downloads[model] = fraction }
                        }
                    }
                }
                installed.insert(model)
                if model == .speakers { separate = true }
                else {
                    if !installed.contains(self.model) { self.model = model }
                    if !installed.contains(dictationModel) { dictationModel = model }
                }
                nextJob()
            } catch {
                if !Task.isCancelled { downloadProblems[model] = error.localizedDescription }
            }
        }
    }
    func removeModel(_ m: SpeechModel) {
        guard !live, quickJob == nil, currentJob == nil, downloads[m] == nil else { return }
        do {
            try store.remove(m)
            installed.remove(m)
            if m == .speakers { separate = false }
            let replacement = SpeechModel.transcribers.first(where: installed.contains) ?? .parakeet
            if model == m { model = replacement }
            if dictationModel == m { dictationModel = replacement }
            Task { await primary.unload(); await quick.unload() }
        } catch { issue(error.localizedDescription) }
    }
    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .movie, .audiovisualContent]
        panel.prompt = "Import"
        let accept: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .OK { self?.importFiles(panel.urls) }
        }
        if let window = NSApp.mainWindow { panel.beginSheetModal(for: window, completionHandler: accept) }
        else { panel.begin(completionHandler: accept) }
    }
    func importFiles(_ files: [URL]) {
        if loading { pendingFiles += files; return }
        var first: Document?
        var requests: [(Job, URL)] = []
        for file in files where file.isFileURL {
            var doc = Document(title: file.deletingPathExtension().lastPathComponent, kind: .recording)
            let part = Chapter(model: model, separate: separate, state: .importing)
            doc.chapters = [part]
            do { try library.save(doc) } catch { issue(error.localizedDescription); continue }
            documents.insert(doc, at: 0)
            if first == nil { first = doc }
            requests.append((Job(doc: doc.id, part: part.id), file))
        }
        if let first { selectDoc(first) }
        Task {
            for (job, file) in requests {
                let destination = library.audio(job.doc, job.part)
                let access = file.startAccessingSecurityScopedResource()
                defer { if access { file.stopAccessingSecurityScopedResource() } }
                do {
                    let result = try await AudioFiles.convert(file, to: destination)
                    enqueue(job, details: result)
                } catch { fail(job, error) }
            }
        }
    }

    func fail(_ job: Job, _ error: Error) {
        editPart(job) {
            $0.state = .failed
            $0.error = error is CancellationError ? "Transcription stopped." : error.localizedDescription
        }
    }
    func enqueue(_ job: Job, details: AudioSummary? = nil, model: SpeechModel? = nil, separate: Bool? = nil) {
        guard job != currentJob, !queue.contains(job) else { return }
        editPart(job) {
            if let details { $0.duration = details.duration; $0.peaks = details.peaks }
            if let model { $0.model = model }
            if let separate { $0.separate = separate }
            $0.state = .queued; $0.error = nil
        }
        queue.append(job)
        nextJob()
    }
    func nextJob() {
        guard currentJob == nil, !queue.isEmpty else { return }
        guard let index = queue.firstIndex(where: { job in
            guard let part = find(job) else { return true }
            return installed.contains(part.model)
        }) else { return }
        let job = queue.remove(at: index)
        guard let part = find(job) else { nextJob(); return }
        releaseModels?.cancel()
        currentJob = job
        editPart(job) { $0.state = .working }
        progress[job.part] = 0
        let options = SpeechOptions(model: part.model, separate: part.separate, spellings: spellings, speakerCount: part.speakerCount, voices: voices)
        let file = library.audio(job.doc, job.part)
        jobTask = Task {
            defer {
                progress[job.part] = nil; currentJob = nil; jobTask = nil
                releaseModels = Task {
                    do { try await Task.sleep(for: .seconds(90)) } catch { return }
                    await primary.unload()
                }
                nextJob()
            }
            do {
                let output = try await primary.transcribe(file, options: options) { [weak self] value in
                    Task { @MainActor in
                        if self?.currentJob == job { self?.progress[job.part] = value }
                    }
                }
                try Task.checkCancellation()
                edit(job.doc) { $0.integrate(output, chapterID: job.part) }
            } catch { fail(job, error) }
        }
    }
    func find(_ job: Job) -> Chapter? {
        documents.first { $0.id == job.doc }?.chapters.first { $0.id == job.part }
    }
    func cancelJob(_ job: Job) {
        if job == currentJob { jobTask?.cancel() }
        else if let index = queue.firstIndex(of: job) {
            queue.remove(at: index)
            fail(job, CancellationError())
        }
    }

    func transcribeDictation(_ job: Job, details: AudioSummary) {
        guard let session = dictationSession, find(job) != nil else {
            endDictation(failed: job)
            hud.close()
            return
        }
        editPart(job) { $0.duration = details.duration; $0.peaks = details.peaks; $0.state = .working }
        quickTask = Task(priority: .userInitiated) {
            do {
                let output = try await session.finish(duration: details.duration)
                edit(job.doc) { $0.integrate(output, chapterID: job.part) }
                let text = output.revision.passages.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                let start = ProcessInfo.processInfo.systemUptime
                let outcome = deliverDictation(text)
                let timing = session.complete(outcome, deliveryStart: start)
                edit(job.doc) { $0.dictationTiming = timing }
                endDictation()
            } catch {
                fail(job, error)
                endDictation(failed: job)
                hud.message("Check Dictations")
            }
        }
    }

    private func deliverDictation(_ text: String) -> DictationTiming.Outcome {
        if cancelling { hud.close(); return .saved }
        if text.isEmpty { hud.message("No speech detected"); return .empty }
        if clipboardOnly {
            PasteTarget.copy(text)
            hud.message("Copied")
            return .copied
        }
        switch target?.paste(text) {
        case .pasted: hud.close(); return .pasted
        case .needsAccess:
            trusted = false
            hud.message("Allow Accessibility to paste")
        case .changedFocus, .failed: hud.message("Saved in Dictations")
        case nil: hud.close()
        }
        return .saved
    }

    func pasteLast() {
        guard let doc = documents.first(where: { $0.kind == .dictation && !$0.text.isEmpty }) else { return }
        let text = doc.text.replacingOccurrences(of: "\n", with: " ")
        if clipboardOnly || PasteTarget()?.paste(text) != .pasted { PasteTarget.copy(text); hud.message("Copied") }
    }
}

private final class ProgressGate: @unchecked Sendable {
    private var previous = -1.0
    private let lock = NSLock()
    func accept(_ value: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if value - previous < 0.003 { return false }
        previous = value
        return true
    }
}
