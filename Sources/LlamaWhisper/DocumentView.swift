import SwiftUI
import LlamaCore

struct DocumentView: View {
    @Bindable var studio: Studio
    let doc: Document
    @Binding var confirm: Document?
    @FocusState var titleFocused: Bool
    private var multi: Bool { doc.chapters.count > 1 }
    private var hasText: Bool { doc.chapters.contains { !($0.revision?.text.isEmpty ?? true) } }
    private var title: Binding<String> {
        Binding(get: { doc.title }, set: { text in studio.edit(doc.id, deferred: true) { $0.title = text } })
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if doc.kind == .recording {
                        TextField(doc.displayName, text: title, axis: .vertical)
                            .font(.system(size: 27, weight: .semibold)).textFieldStyle(.plain)
                            .lineLimit(1...4).focused($titleFocused)
                            .onSubmit { titleFocused = false }
                            .padding(.bottom, 7)
                    }
                    HStack(spacing: 8) {
                        Text(doc.created.formatted(date: .abbreviated, time: .shortened))
                        if !multi, let part = doc.chapters.first {
                            Text("·")
                            if part.state == .recording {
                                Text(part.model.name)
                            } else {
                                ChapterView(studio: studio, doc: doc, part: part, index: 0, multi: false).options
                            }
                        } else if let model = doc.chapters.first?.revision?.model ?? doc.chapters.first?.model,
                                  doc.chapters.allSatisfy({ ($0.revision?.model ?? $0.model) == model }) {
                            Text("·"); Text(model.name)
                        }
                        if let mic = doc.microphoneName {
                            Text("·")
                            Label(mic, systemImage: "mic").lineLimit(1).help("Recorded with " + mic)
                        }
                    }.font(.system(size: 12)).foregroundStyle(.secondary)
                        .padding(.bottom, 30)
                    ForEach(Array(doc.chapters.enumerated()), id: \.element.id) { index, part in
                        ChapterView(studio: studio, doc: doc, part: part, index: index, multi: multi)
                        if index + 1 < doc.chapters.count { Divider().padding(.vertical, 24) }
                    }
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, 46).padding(.top, 24).padding(.bottom, 64)
                .frame(maxWidth: .infinity)
            }
        }
    }
    var header: some View {
        HStack(spacing: 11) {
            if studio.selecting {
                Button("Done") { studio.selecting = false; studio.selectedParts = [] }
                    .buttonStyle(.plain).fontWeight(.medium)
                Button("Select all") { studio.selectedParts = Set(doc.chapters.filter { $0.revision != nil }.map(\.id)) }
                    .buttonStyle(.link)
            } else if !studio.live {
                Button { studio.prepareRecording() } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Color.coral).frame(width: 11, height: 11)
                        Text("Record").fontWeight(.medium)
                    }.padding(.horizontal, 11).frame(height: 28).background(Color.primary.opacity(0.055), in: Capsule())
                }.buttonStyle(.plain).help("New recording (⌘N)")
                MicrophoneMenu(studio: studio, maxWidth: 142)
            } else {
                MicrophoneMenu(studio: studio)
            }
            Spacer(minLength: 0)
            if multi && !studio.selecting {
                Button("Select") { studio.selecting = true }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Button { studio.copy(doc, parts: studio.selectedParts) } label: {
                Label(studio.selecting ? "Copy (\(studio.selectedParts.count))" : "Copy", systemImage: "doc.on.doc")
            }.buttonStyle(.plain).disabled(!hasText || (studio.selecting && studio.selectedParts.isEmpty))
                .help("Copy transcript (⇧⌘C)")
            Glyph("square.and.arrow.up", "Export (⇧⌘E)") {
                studio.dialog = .share(doc.id, studio.selectedParts)
            }.disabled(studio.selecting && studio.selectedParts.isEmpty)
            Menu {
                if doc.kind == .recording { Button("Rename") { titleFocused = true } }
                Button("Apply Dictionary") {
                    let rules = PersonalDictionary(studio.spellings)
                    let parts = studio.selecting ? studio.selectedParts : []
                    var count = 0
                    studio.edit(doc.id) { count = rules.apply(to: &$0, parts: parts) }
                    studio.flash(count == 0 ? "No changes" : "Saved a new transcript version")
                }.disabled(!hasText || doc.busy || studio.spellings.isEmpty || (studio.selecting && studio.selectedParts.isEmpty))
                Button("Open Dictionary…") { studio.dialog = .tools(.dictionary) }
                Divider()
                Button("Copy without names") { studio.copy(doc, parts: studio.selectedParts, names: false) }
                    .disabled(!hasText || (studio.selecting && studio.selectedParts.isEmpty))
                if multi {
                    Menu("Transcribe all again") {
                        ForEach(SpeechModel.transcribers.filter(studio.installed.contains)) { model in
                            Button(model.name) {
                                for part in doc.chapters {
                                    studio.enqueue(Job(doc: doc.id, part: part.id), model: model, separate: studio.separate)
                                }
                            }
                        }
                    }.disabled(doc.busy || doc.chapters.contains { $0.duration <= 0 })
                }
                Button("Show in Finder") { NSWorkspace.shared.open(studio.library.directory(doc.id)) }
                Divider()
                Button("Move to Trash", role: .destructive) { confirm = doc }.disabled(doc.busy)
            } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle()) }
            .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().help("More").accessibilityLabel("More")
        }.frame(height: 54).padding(.horizontal, 24).tint(.primary)
    }
}

struct ChapterView: View {
    @Bindable var studio: Studio
    let doc: Document
    let part: Chapter
    let index: Int
    let multi: Bool
    private var job: Job { Job(doc: doc.id, part: part.id) }
    private var offset: Double { doc.offset(of: part.id) }
    private var isLive: Bool { part.state == .recording }
    private var selected: Bool { studio.selectedParts.contains(part.id) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if multi || !part.title.isEmpty || isLive || part.revisions.count > 1 {
                HStack(spacing: 10) {
                    if studio.selecting {
                        Toggle("Select part \(index + 1)", isOn: Binding(get: { selected }, set: { on in
                            if on { studio.selectedParts.insert(part.id) } else { studio.selectedParts.remove(part.id) }
                        })).toggleStyle(.checkbox).labelsHidden().disabled(part.revision == nil)
                    }
                    if multi || !part.title.isEmpty {
                        Button(part.title.isEmpty ? "Part \(index + 1)" : part.title) {
                            studio.dialog = .rename(doc.id, part.id)
                        }.font(.system(size: 16, weight: .semibold)).buttonStyle(.plain).lineLimit(1).help("Rename section")
                        Text(clockText(offset)).monospacedDigit().font(.callout).foregroundStyle(.secondary)
                    }
                    if isLive {
                        if !studio.starting && !studio.stopping {
                            Text(studio.paused ? "Paused" : doc.kind == .recording ? "Recording to disk…" : "Recording…").foregroundStyle(.secondary)
                        }
                    } else if part.revisions.count > 1 {
                        Menu {
                            ForEach(Array(part.revisions.enumerated()), id: \.element.id) { n, revision in
                                Button { studio.editPart(job) { $0.current = n } } label: {
                                    let text = "\(revision.model.name) · \(revision.created.formatted(date: .abbreviated, time: .standard))"
                                    if n == part.current { Label(text, systemImage: "checkmark") } else { Text(text) }
                                }
                            }
                        } label: { Label(part.revision?.model.name ?? "Versions", systemImage: "clock.arrow.circlepath").lineLimit(1) }
                        .fixedSize().menuStyle(.borderlessButton).font(.callout).foregroundStyle(.secondary).help("Transcript versions")
                    }
                    Spacer(minLength: 0)
                    if !isLive {
                        if multi, part.revision != nil {
                            Glyph("doc.on.doc", "Copy this section", size: 13) { studio.copy(doc, parts: [part.id]) }
                        }
                        if multi && (part.duration > 0 || part.revision != nil) { options }
                    }
                }.frame(minHeight: 22)
            }
            status
            if let revision = part.revision {
                if let warning = revision.note { Text(warning).foregroundStyle(.secondary).font(.callout) }
                if revision.passages.isEmpty {
                    Text("No speech detected.").foregroundStyle(.secondary)
                } else {
                    ForEach(revision.passages) { row in
                        PassageView(studio: studio, doc: doc, job: job, row: row, revision: revision.id, offset: offset)
                    }
                }
            }
        }
    }
    @ViewBuilder var status: some View {
        switch part.state {
        case .importing: waiting("Importing…")
        case .working:
            if let value = studio.progress[part.id], value > 0 && value < 1 {
                HStack {
                    ProgressView(value: value) { Text("Transcribing…") }.controlSize(.small)
                    Button("Stop") { studio.cancelJob(job) }.buttonStyle(.link)
                }
            } else if studio.progress[part.id] == 0 { waiting("Preparing \(part.model.name)…") }
            else { waiting("Transcribing…") }
        case .queued:
            if !studio.installed.contains(part.model) {
                if let value = studio.downloads[part.model] {
                    ProgressView(value: value) { Text("Downloading \(part.model.name)…") }
                } else {
                    Button("Download \(part.model.name) to transcribe") { studio.download(part.model) }.buttonStyle(.link)
                    if let error = studio.downloadProblems[part.model] { Text(error).font(.callout).foregroundStyle(.secondary) }
                    if let other = SpeechModel.transcribers.first(where: studio.installed.contains) {
                        Button("Use \(other.name)") {
                            studio.editPart(job) { $0.model = other }; studio.nextJob()
                        }
                    }
                }
                if studio.queue.contains(job) {
                    Button("Stop waiting") { studio.cancelJob(job) }.buttonStyle(.link)
                }
            } else { waiting("Waiting to transcribe…") }
        case .failed:
            Text(part.error ?? "Couldn’t transcribe this audio.").foregroundStyle(.secondary).textSelection(.enabled)
            if part.duration > 0 {
                Button("Try again") { studio.enqueue(job) }.buttonStyle(.link)
            }
        case .recording:
            if !multi && !studio.isDictating && !studio.seenIntro {
                HStack {
                    Text("Click Checkpoint to transcribe this section while you keep recording.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Glyph("xmark", "Dismiss", size: 10) { studio.seenIntro = true }
                }
            }
        case .ready: EmptyView()
        }
    }

    func waiting(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
            if job == studio.currentJob || studio.queue.contains(job) {
                Button("Stop") { studio.cancelJob(job) }.buttonStyle(.link)
            }
        }
    }

    var options: some View {
        Menu {
            Button("Rename section…") { studio.dialog = .rename(doc.id, part.id) }
            if multi { Button("Export section…") { studio.dialog = .share(doc.id, [part.id]) } }
            if !studio.live && part.duration > 0 {
                Button("Play from here") { studio.player.seek(offset, in: doc, library: studio.library, play: true) }
            }
            Divider()
            if part.revision != nil {
                Button("Compare models…") { studio.dialog = .compare(job) }.disabled(part.busy)
            }
            Menu("Transcribe again") {
                ForEach(SpeechModel.transcribers.filter(studio.installed.contains)) { model in
                    Button(model.name) { studio.enqueue(job, model: model, separate: doc.kind == .recording && studio.separate) }
                }
                Divider()
                Button("Manage models…") { studio.dialog = .tools(.models) }
            }.disabled(part.busy || part.duration == 0)
            if doc.kind == .recording && studio.installed.contains(.speakers) {
                Menu("Transcribe by speaker") {
                    Button("Detect automatically") { run(count: nil) }
                    ForEach(2...10, id: \.self) { n in
                        Button("\(n) speakers") { run(count: n) }
                    }
                    Divider()
                    Button("No speaker labels") { studio.enqueue(job, separate: false) }
                }.disabled(part.busy || part.duration == 0)
            }
            Button("Show audio in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([studio.library.audio(doc.id, part.id)])
            }
        } label: {
            if multi { Image(systemName: "ellipsis").frame(width: 22, height: 24).contentShape(Rectangle()) }
            else { Text(part.revision?.model.name ?? part.model.name).font(.callout) }
        }.menuIndicator(multi ? .hidden : .visible).menuStyle(.borderlessButton).fixedSize()
            .tint(.secondary).foregroundStyle(.secondary).help("Transcription options").accessibilityLabel("Transcription options")
    }

    func run(count: Int?) {
        studio.editPart(job) { $0.speakerCount = count }
        studio.enqueue(job, model: part.revision?.model ?? part.model, separate: true)
    }
}

struct PassageView: View {
    let studio: Studio
    let doc: Document
    let job: Job
    let row: Passage
    let revision: UUID
    let offset: Double
    @State private var hover = false
    @State private var selection: TextSelection?
    @State private var highlighted = ""
    @FocusState private var editing: Bool
    private var binding: Binding<String> {
        Binding(get: { row.text }, set: { text in
            studio.editPart(job, deferred: true) { part in
                guard let r = part.revisions.firstIndex(where: { $0.id == revision }),
                      let p = part.revisions[r].passages.firstIndex(where: { $0.id == row.id }) else { return }
                part.revisions[r].passages[p].text = text
            }
        })
    }
    private var timestamp: Double { offset + row.start }
    private var active: Bool {
        studio.player.chapter == job.part && studio.player.position >= timestamp && studio.player.position < row.end + offset
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button { studio.player.seek(timestamp, in: doc, library: studio.library, play: true) } label: {
                Text(clockText(timestamp)).font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(active ? Color.coral : Color.secondary)
            }.buttonStyle(.plain).disabled(studio.live)
                .frame(width: doc.duration >= 3600 ? 56 : 37, alignment: .leading)
                .help("Play from \(clockText(timestamp))")
            VStack(alignment: .leading, spacing: 5) {
                if let speaker = doc.participant(row.speaker) {
                    HStack(spacing: 8) {
                        Button(speaker.label) { studio.dialog = .voice(doc.id, speaker.id) }
                            .font(.system(size: 12.5, weight: .semibold)).buttonStyle(.plain)
                            .foregroundStyle(speakerColor(speaker)).help("Name or remember this speaker")
                        if let match = speaker.suggestion(in: studio.voices) {
                            Button("Is this \(match.name)?") { studio.dialog = .voice(doc.id, speaker.id) }
                                .buttonStyle(.link).font(.callout)
                        } else if speaker.profileID == nil, !speaker.vector.isEmpty,
                                  revisionFirstAppearance(speaker.id) {
                            Button("Add to People") { studio.dialog = .voice(doc.id, speaker.id, adding: true) }
                                .buttonStyle(.link).font(.callout)
                        }
                    }
                }
                TextField("Transcript", text: binding, selection: $selection, axis: .vertical)
                    .onChange(of: selection) { _, newValue in
                        if case .selection(let range) = newValue?.indices, !range.isEmpty,
                           let safe = Range(NSRange(range, in: row.text), in: row.text) {
                            highlighted = String(row.text[safe])
                        } else { highlighted = "" }
                    }
                    .contextMenu {
                        Button("Add to Dictionary…") { studio.dialog = .spelling(highlighted) }
                        Button("Copy") { PasteTarget.copy(highlighted.isEmpty ? row.text : highlighted) }
                    }
                    .textFieldStyle(.plain).font(.system(size: 15)).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true).focused($editing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onSubmit { editing = false }
                    .onChange(of: editing) { _, value in if !value { studio.save(doc.id) } }
            }
            if editing && !highlighted.isEmpty {
                Glyph("book", "Add selection to Dictionary", size: 13) {
                    studio.dialog = .spelling(highlighted)
                }
            }
            Menu {
                Button("Add to Dictionary…") { studio.dialog = .spelling(highlighted) }
                Button("Copy passage") { PasteTarget.copy(row.text); studio.flash("Copied") }
                Button("Edit") { editing = true }
                if doc.kind == .recording {
                    Menu("Assign speaker") {
                        ForEach(doc.participants) { person in
                            Button(person.label) { assign(person.id) }
                        }
                        Button("New speaker…") {
                            let person = Participant(label: "Speaker \(doc.participants.count + 1)")
                            studio.edit(doc.id) { $0.participants.append(person) }
                            assign(person.id)
                            studio.dialog = .voice(doc.id, person.id)
                        }
                        Button("Remove label") { assign(nil) }
                    }
                }
            } label: { Image(systemName: "ellipsis").frame(width: 20) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.secondary).opacity(hover || editing ? 1 : 0)
            .accessibilityLabel("Passage options")
        }
        .padding(.vertical, 4).contentShape(Rectangle()).onHover { hover = $0 }
    }

    private func revisionFirstAppearance(_ id: String) -> Bool {
        doc.chapters.first { $0.id == job.part }?.revision?.passages.first { $0.speaker == id }?.id == row.id
    }

    private func speakerColor(_ speaker: Participant) -> Color {
        let colors = [Color(red: 0.16, green: 0.53, blue: 0.48), Color.coral, Color.indigo, Color.purple, Color.orange]
        return colors[(doc.participants.firstIndex(where: { $0.id == speaker.id }) ?? 0) % colors.count]
    }
    private func assign(_ id: String?) {
        studio.editPart(job) { part in
            guard let i = part.revisions[part.current].passages.firstIndex(where: { $0.id == row.id }) else { return }
            part.revisions[part.current].passages[i].speaker = id
        }
    }
}
