import AppKit
import AVFoundation
import Observation
import LlamaCore
import UniformTypeIdentifiers

enum Page: String, Identifiable { case dictionary, people, models, preferences, permissions; var id: Self { self } }
enum Dialog: Identifiable {
    case setup
    case spelling(String)
    case voice(UUID, String, adding: Bool = false), rename(UUID, UUID), share(UUID, Set<UUID>), tools(Page), compare(Job)
    var id: String {
        switch self {
        case .spelling: return "spelling"
        case .setup: return "setup"
        case .voice(_, let key, let adding): return adding ? "add-" + key : key
        case .rename(_, let chapter): return chapter.uuidString
        case .share(let doc, _): return doc.uuidString
        case .tools(let page): return page.rawValue
        case .compare(let job): return "compare-" + job.part.uuidString
        }
    }
}

@MainActor @Observable
final class Levels {
    var seconds: Double = 0
    var samples: [Float] = []
    func append(_ time: Double, _ peak: Float) {
        seconds = time
        samples.append(peak)
        if samples.count > 160 { samples.removeFirst(samples.count - 160) }
    }
    func reset() { seconds = 0; samples = [] }
}

struct Job: Hashable {
    let doc: UUID
    let part: UUID
}

@MainActor @Observable
final class Studio {
    let library: Library
    let store: ModelStore
    let primary: SpeechEngine
    let quick: SpeechEngine
    let microphones: Microphones
    var draft: RecordingDraft?
    var sampling = false
    let monitor = ShortcutMonitor()
    let repeatShortcut = RepeatShortcut()
    var shortcutConflict = false
    var repeatEnabled: Bool { didSet { defaults.set(repeatEnabled, forKey: "repeatEnabled"); updateRepeat() } }
    let player = Player()
    let levels = Levels()
    let hud = DictationHUD()
    let defaults: UserDefaults
    var documents: [Document] = []
    var voices: [Voice] = []
    private(set) var atHome = true
    var selected: UUID?
    var tab: LibraryKind = .recording
    var query = "" {
        didSet { if query != oldValue { resetHistorySelection() } }
    }
    var historyIDs: Set<UUID> = []
    var rangeAnchor: UUID?
    var groupingIDs: Set<UUID> = []
    var confirmingTrash: Set<UUID> = []
    var dialog: Dialog?
    var problem: String?
    var notice: String?
    var loading = true
    var voiceFileDamaged = false
    var installed: Set<SpeechModel> = []
    var downloads: [SpeechModel: Double] = [:]
    var downloadProblems: [SpeechModel: String] = [:]
    var source: CaptureSource { didSet { defaults.set(source.rawValue, forKey: "source") } }
    var model: SpeechModel { didSet { defaults.set(model.rawValue, forKey: "model") } }
    var dictationModel: SpeechModel { didSet { defaults.set(dictationModel.rawValue, forKey: "dictationModel") } }
    var separate: Bool { didSet { defaults.set(separate, forKey: "separate") } }
    var shortcut: DictationKey { didSet { defaults.set(shortcut.rawValue, forKey: "shortcut"); updateShortcut() } }
    var hold: Bool { didSet { defaults.set(hold, forKey: "hold"); updateShortcut() } }
    var spellings: [Spelling] {
        didSet {
            if let data = try? JSONEncoder().encode(spellings) {
                defaults.set(data, forKey: "personalDictionary")
                defaults.removeObject(forKey: "vocabulary")
            }
        }
    }
    var backgroundDictation: Bool { didSet { defaults.set(backgroundDictation, forKey: "backgroundDictation") } }
    var dictationDictionary: Bool { didSet { defaults.set(dictationDictionary, forKey: "dictationDictionary") } }
    var clipboardOnly: Bool { didSet { defaults.set(clipboardOnly, forKey: "clipboardOnly") } }
    var trusted = ShortcutMonitor.access
    var seenIntro: Bool { didSet { defaults.set(seenIntro, forKey: "seenIntro") } }
    var recorder: (any CaptureDriver)?
    @ObservationIgnored var customDriver: ((Recorder) -> any CaptureDriver)?
    var paused = false
    var starting = false
    var stopping = false
    var pendingStop = false
    var cancelling = false
    var quickJob: Job?
    var currentJob: Job?
    var queue: [Job] = []
    var progress: [UUID: Double] = [:]
    var completedDuration = 0.0
    var selectedParts: Set<UUID> = []
    var selecting = false
    @ObservationIgnored var releaseModels: Task<Void, Never>?
    @ObservationIgnored var dictationSession: DictationSession?
    @ObservationIgnored var draining: Task<Void, Never>?
    @ObservationIgnored var quickTask: Task<Void, Never>?
    @ObservationIgnored var jobTask: Task<Void, Never>?
    @ObservationIgnored var downloadTasks: [SpeechModel: Task<Void, Never>] = [:]
    @ObservationIgnored var saves: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var messageTimer: Task<Void, Never>?
    @ObservationIgnored var target: PasteTarget?
    @ObservationIgnored var onOpen: (() -> Void)?
    @ObservationIgnored var launched = false
    @ObservationIgnored var pendingFiles: [URL] = []
    @ObservationIgnored var activity: NSObjectProtocol?
    @ObservationIgnored var loadTask: Task<Void, Never>?
    var isDictating: Bool { recorder != nil && recorder?.document == quickJob?.doc }
    var recordingID: UUID? { isDictating ? nil : recorder?.document }
    var live: Bool { recorder != nil || starting || stopping }
    var selectedDoc: Document? { historyIDs.count > 1 ? nil : documents.first { $0.id == selected } }
    var visible: [Document] { documents.filter { $0.kind == tab && $0.contains(query) } }
    init(root: URL = ModelStore.home, defaults: UserDefaults = .standard, modelStore: ModelStore? = nil) {
        library = Library(root: root)
        let storage = modelStore ?? ModelStore(root: root.appendingPathComponent("Models"))
        store = storage
        primary = SpeechEngine(store: storage)
        quick = SpeechEngine(store: storage)
        self.defaults = defaults
        microphones = Microphones(defaults: defaults)
        source = CaptureSource(rawValue: defaults.string(forKey: "source") ?? "") ?? .mic
        model = SpeechModel(rawValue: defaults.string(forKey: "model") ?? "") ?? .parakeet
        dictationModel = SpeechModel(rawValue: defaults.string(forKey: "dictationModel") ?? "") ?? .parakeet
        separate = defaults.object(forKey: "separate") as? Bool ?? storage.installed(.speakers)
        shortcut = DictationKey(rawValue: defaults.string(forKey: "shortcut") ?? "") ?? .off
        hold = defaults.bool(forKey: "hold")
        repeatEnabled = defaults.bool(forKey: "repeatEnabled")
        backgroundDictation = defaults.object(forKey: "backgroundDictation") as? Bool ?? true
        dictationDictionary = defaults.object(forKey: "dictationDictionary") as? Bool ?? true
        clipboardOnly = defaults.bool(forKey: "clipboardOnly")
        if let data = defaults.data(forKey: "personalDictionary"),
           let saved = try? JSONDecoder().decode([Spelling].self, from: data) {
            spellings = saved
        } else {
            var seen = Set<String>()
            spellings = (defaults.string(forKey: "vocabulary") ?? "").components(separatedBy: .newlines)
                .map { Spelling($0) }.filter { !$0.preferred.isEmpty && seen.insert($0.preferred.lowercased()).inserted }
        }
        seenIntro = defaults.bool(forKey: "seenIntro")
        installed = Set(SpeechModel.allCases.filter(storage.installed))
    }

    func launch() {
        guard !launched else { return }
        launched = true
        loadTask = Task {
            defer { loading = false }
            do {
                let result = try await Task.detached { [library] in try library.load() }.value
                documents = result.documents
                if !result.unreadable.isEmpty { problem = "Some recordings couldn’t be opened. Their folders are still in the library." }
                do { voices = try library.loadVoices() }
                catch { voiceFileDamaged = true; problem = "Couldn’t read the saved voices. Voices.json hasn’t been changed." }
                if !installed.contains(model), let other = SpeechModel.transcribers.first(where: installed.contains) { model = other }
                if !installed.contains(dictationModel), installed.contains(model) { dictationModel = model }
                for doc in documents.reversed() {
                    for part in doc.chapters where part.state == .queued { queue.append(Job(doc: doc.id, part: part.id)) }
                }
                nextJob()
                updateShortcut()
                updateRepeat()
                loading = false
                if !pendingFiles.isEmpty { let files = pendingFiles; pendingFiles = []; importFiles(files) }
            } catch { problem = error.localizedDescription }
        }
    }

    func offerSetup() {
        guard !loading, atHome, !live, dialog == nil, problem == nil,
              !defaults.bool(forKey: "hasSeenPermissionSetup") else { return }
        dialog = .setup
    }
    func finishSetup() {
        defaults.set(true, forKey: "hasSeenPermissionSetup")
        dialog = nil
    }
    func foreground() {
        microphones.refresh()
        let now = ShortcutMonitor.access
        if trusted != now { trusted = now; updateShortcut() }
    }
    func updateRepeat() {
        shortcutConflict = !repeatShortcut.bind(enabled: repeatEnabled) { [weak self] in self?.pasteLast() }
    }
    func updateShortcut() {
        // Without global access a local Fn tap can start a recording that
        // the next tap in another app cannot stop.
        monitor.configure(key: trusted ? shortcut : .off, hold: hold) { [weak self] action in
            guard let self, !self.loading else { return }
            switch action {
            case .start: self.beginDictation()
            case .cancel:
                if self.isDictating && !self.stopping { self.finish(cancel: true) }
                else if self.quickJob != nil {
                    self.cancelling = true
                    self.target = nil
                    self.hud.close()
                }
            case .toggle: if self.isDictating { self.finish() } else { self.beginDictation() }
            case .stop: if self.isDictating { self.finish() }
            }
        }
    }
    func prepareRecording(memo: Bool = false) {
        guard !live, !loading, !sampling, quickJob == nil, draft == nil else { return }
        flush()
        player.stop()
        draft = RecordingDraft(memo: memo, input: memo ? .mic : source, separate: separate && installed.contains(.speakers))
    }
    func startDraft() {
        guard let draft else { return }
        begin(.recording, input: draft.input, speakers: draft.separate, title: draft.title)
    }
    func back() {
        if draft != nil { draft = nil } else { goHome() }
    }
    func goHome() {
        flush()
        show(nil)
        query = ""
        atHome = true
    }
    func show(_ id: UUID?) {
        focusHistory(id)
        resetHistorySelection()
    }
    func focusHistory(_ id: UUID?) {
        draft = nil
        atHome = false
        if selected != id {
            player.stop()
            selectedParts = []
            selecting = false
        }
        selected = id
    }
    func navigate(_ tab: LibraryKind) {
        self.tab = tab; query = ""
        show(visible.first?.id)
    }
    func selectDoc(_ doc: Document) { tab = doc.kind; query = ""; show(doc.id) }
    func flash(_ text: String) {
        messageTimer?.cancel()
        notice = text
        messageTimer = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            notice = nil
        }
    }
    func issue(_ text: String) { problem = text }
    func save(_ id: UUID) {
        saves.removeValue(forKey: id)?.cancel()
        guard let doc = documents.first(where: { $0.id == id }) else { return }
        do { try library.save(doc) } catch { issue("Couldn’t save \(doc.displayName). \(error.localizedDescription)") }
    }
    func scheduleSave(_ id: UUID) {
        saves[id]?.cancel()
        saves[id] = Task {
            do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
            save(id)
        }
    }
    func flush() { for id in Array(saves.keys) { save(id) } }
    func edit(_ id: UUID, deferred: Bool = false, _ body: (inout Document) -> Void) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        body(&documents[i])
        if deferred { scheduleSave(id) } else { save(id) }
    }
    func editPart(_ job: Job, deferred: Bool = false, _ body: (inout Chapter) -> Void) {
        edit(job.doc, deferred: deferred) { doc in
            guard let j = doc.chapters.firstIndex(where: { $0.id == job.part }) else { return }
            body(&doc.chapters[j])
        }
    }
    func copy(_ doc: Document, parts: Set<UUID> = [], names: Bool = true) {
        let text = doc.rendered(selection: parts, names: names)
        guard !text.isEmpty else { return }
        PasteTarget.copy(text)
        flash("Copied")
    }
    func saveVoiceList(_ list: [Voice]) -> Bool {
        guard !voiceFileDamaged else { issue("The saved voices couldn’t be read."); return false }
        do { try library.saveVoices(list); voices = list; return true }
        catch { issue(error.localizedDescription); return false }
    }
    func identify(_ docID: UUID, person: Participant, name: String, remember: Bool, known: UUID?) {
        var voiceID = known
        if remember && !person.vector.isEmpty {
            var list = voices
            if let i = list.firstIndex(where: { $0.id == known || $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                list[i].learn(person.vector)
                voiceID = list[i].id
            } else {
                let voice = Voice(name: name, vector: person.vector)
                list.append(voice)
                voiceID = voice.id
            }
            guard saveVoiceList(list) else { return }
        }
        edit(docID) { doc in
            guard let i = doc.participants.firstIndex(where: { $0.id == person.id }) else { return }
            doc.participants[i].label = name
            doc.participants[i].named = true
            doc.participants[i].profileID = voiceID
        }
    }
}
