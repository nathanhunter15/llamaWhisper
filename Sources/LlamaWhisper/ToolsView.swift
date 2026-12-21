import SwiftUI
import LlamaCore

struct ToolsView: View {
    @Bindable var studio: Studio
    @State var selection: Page
    @Environment(\.dismiss) var dismiss
    @State private var removing: SpeechModel?
    @State private var forgetting: Voice?
    @State private var rename: Voice?
    @State private var newName = ""
    @State private var enrolling = false
    @State private var showTimings = false
    var body: some View {
        Group {
            if enrolling {
                VoiceEnrollmentView(studio: studio) { enrolling = false }
            } else {
                settings
            }
        }.frame(width: 580, height: 500)
        .sheet(isPresented: $showTimings) { DictationTimingsView(studio: studio) }
    }

    private var settings: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Settings", selection: $selection) {
                    Text("Settings").tag(Page.preferences)
                    Text("Permissions").tag(Page.permissions)
                    Text("Dictionary").tag(Page.dictionary)
                    Text("People").tag(Page.people)
                    Text("Models").tag(Page.models)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 462)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.return, modifiers: .command)
            }.padding(.horizontal, 22).frame(height: 60)
            Divider()
            switch selection {
            case .preferences: preferences
            case .dictionary: DictionaryView(studio: studio)
            case .permissions: PermissionChecklist(studio: studio, firstRun: false)
            case .models: models
            case .people: people
            }
        }
        .alert("Remove this model?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { model in
            Button("Remove", role: .destructive) { studio.removeModel(model) }
            Button("Cancel", role: .cancel) {}
        } message: { model in Text("This frees up \(model.sizeLabel). Your recordings and transcripts won’t change.") }
        .alert("Forget this voice?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), presenting: forgetting) { voice in
            Button("Forget", role: .destructive) { _ = studio.saveVoiceList(studio.voices.filter { $0.id != voice.id }) }
            Button("Cancel", role: .cancel) {}
        } message: { voice in Text("llamaWhisper will stop suggesting \(voice.name) in new recordings. Existing speaker labels will stay.") }
        .alert("Rename voice", isPresented: Binding(get: { rename != nil }, set: { if !$0 { rename = nil } }), presenting: rename) { person in
            TextField("Name", text: $newName)
            Button("Save") {
                var list = studio.voices
                if let i = list.firstIndex(where: { $0.id == person.id }) {
                    list[i].name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    _ = studio.saveVoiceList(list)
                }
            }.disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
    }

    var preferences: some View {
        Form {
            Section("Dictation") {
                Picker("Shortcut", selection: $studio.shortcut) {
                    ForEach(DictationKey.allCases) { key in Text(key.label).tag(key) }
                }.disabled(studio.live)
                if studio.shortcut != .off {
                    Picker("How to record", selection: $studio.hold) {
                        Text("Press to start and stop").tag(false)
                        Text("Hold to talk").tag(true)
                    }.disabled(studio.live)
                    if studio.shortcut == .fn {
                        Text("Set “Press Globe key to” to “Do Nothing” in Keyboard settings. If MacWhisper uses Fn, turn off its shortcut first.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if !studio.trusted {
                        Button("Set up access for dictation…") { selection = .permissions }
                    }
                }
                Toggle("Copy to the clipboard instead of pasting", isOn: $studio.clipboardOnly)
                Toggle("Paste the last dictation with ⌃⌥⌘V", isOn: $studio.repeatEnabled)
                if studio.shortcutConflict { Text("Another app is using ⌃⌥⌘V.").foregroundStyle(.secondary) }
                modelPicker("Dictation model", choice: $studio.dictationModel)
                if [.parakeet, .english].contains(studio.dictationModel) {
                    Toggle("Transcribe long dictations while I speak", isOn: $studio.backgroundDictation)
                }
                Toggle("Use Dictionary for dictation", isOn: $studio.dictationDictionary)
                Button("Dictation timing…") { showTimings = true }
            }
            Section("Recordings") {
                LabeledContent("Microphone") { MicrophoneMenu(studio: studio, maxWidth: 255) }
                Picker("Audio source", selection: $studio.source) {
                    ForEach(CaptureSource.allCases) { input in Text(input.label).tag(input) }
                }.disabled(studio.live)
                modelPicker("Transcription model", choice: $studio.model)
                if studio.installed.contains(.speakers) {
                    Toggle("Separate speakers", isOn: $studio.separate)
                } else {
                    Button("Get speaker recognition…") { selection = .models }
                }
                if studio.source == .both {
                    Text("Use headphones to keep Mac audio out of the microphone. Both tracks and the mix are saved.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                Button("Open Dictionary…") { selection = .dictionary }
            }
            Section {
                Button("Show library in Finder") { NSWorkspace.shared.open(studio.library.recordings) }
                Button("Show licences") {
                    if let folder = Bundle.main.resourceURL?.appendingPathComponent("Licences") { NSWorkspace.shared.open(folder) }
                }
            }
        }.formStyle(.grouped)
    }
    @ViewBuilder func modelPicker(_ name: String, choice: Binding<SpeechModel>) -> some View {
        let choices = SpeechModel.transcribers.filter(studio.installed.contains)
        if choices.isEmpty { Button("Download a model…") { selection = .models } }
        else {
            Picker(name, selection: choice) {
                ForEach(choices) { model in Text(model.name).tag(model) }
            }
        }
    }

    var models: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(SpeechModel.allCases) { model in
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                Text(model.name).fontWeight(.medium)
                                Text(model.sizeLabel).font(.callout).foregroundStyle(.secondary)
                            }
                            Text(model.detail).font(.callout).foregroundStyle(.secondary)
                            if let error = studio.downloadProblems[model] {
                                Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                            }
                        }
                        Spacer()
                        if let progress = studio.downloads[model] {
                            ProgressView(value: progress).frame(width: 94)
                            Glyph("xmark.circle", "Cancel download") { studio.downloadTasks[model]?.cancel() }
                        } else if studio.installed.contains(model) {
                            Menu {
                                if model != .speakers {
                                    Button("Use for dictation") { studio.dictationModel = model }
                                    Button("Use for recordings") { studio.model = model }
                                }
                                Link("Model details", destination: model.source)
                                Divider()
                                Button("Remove…", role: .destructive) { removing = model }
                                    .disabled(studio.live || studio.currentJob != nil || studio.quickJob != nil)
                            } label: {
                                Label("Installed", systemImage: "checkmark")
                            }.fixedSize().menuStyle(.borderlessButton).foregroundStyle(.secondary)
                        } else {
                            Button("Download") { studio.download(model) }
                                .help("Download \(model.name) from Hugging Face")
                        }
                    }.padding(.vertical, 14)
                    Divider()
                }
                Text("Models download from Hugging Face. Recordings stay on this Mac.")
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 16)
            }.padding(.horizontal, 26)
        }
    }
    @ViewBuilder private var addPerson: some View {
        if studio.installed.contains(.speakers) {
            Button { enrolling = true } label: {
                Label("Add person", systemImage: "person.badge.plus")
            }.buttonStyle(SolidButton()).disabled(studio.live || studio.sampling || studio.voiceFileDamaged)
        } else if let progress = studio.downloads[.speakers] {
            ProgressView(value: progress).frame(width: 145)
        } else {
            Button("Get speaker recognition…") { selection = .models }
        }
    }

    @ViewBuilder var people: some View {
        if studio.voices.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "person.wave.2").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
                Text("Recognise a voice").font(.title2.weight(.semibold))
                Text("Record a short sample or choose Add to People beside a speaker in a transcript.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 325)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                addPerson
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                HStack {
                    Text("Saved voices").font(.title3.weight(.medium))
                    Spacer()
                    addPerson
                }.padding(.horizontal, 22).padding(.vertical, 13)
                List {
                    ForEach(studio.voices) { voice in
                        HStack {
                            Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                            Text(voice.name).fontWeight(.medium)
                            Spacer()
                            Menu {
                                Button("Rename…") { newName = voice.name; rename = voice }
                                Button("Forget voice…", role: .destructive) { forgetting = voice }
                            } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                        }.padding(.vertical, 8)
                    }
                }
                if studio.installed.contains(.speakers) {
                    Toggle("Match voices in new recordings and imports", isOn: $studio.separate)
                        .font(.callout).padding(14)
                }
            }
        }
    }
}

struct IdentifyVoice: View {
    let studio: Studio
    let docID: UUID
    let id: String
    var adding = false
    @State private var name = ""
    @State private var remember = false
    @State private var known: UUID?
    @Environment(\.dismiss) private var dismiss
    private var doc: Document? { studio.documents.first { $0.id == docID } }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let person = doc?.participant(id) {
                Text(adding ? "Add to People" : "Who’s speaking?").font(.title2.weight(.semibold))
                if !adding && !studio.voices.isEmpty {
                    Picker("Saved voice", selection: $known) {
                        Text("Enter a name").tag(nil as UUID?)
                        ForEach(studio.voices) { voice in Text(voice.name).tag(Optional(voice.id)) }
                    }.onChange(of: known) { _, new in
                        if let saved = studio.voices.first(where: { $0.id == new }) { name = saved.name }
                    }
                }
                TextField("Name", text: $name).disabled(known != nil)
                let duplicate = (adding || remember) && known == nil && studio.voices.contains {
                    $0.name.localizedCaseInsensitiveCompare(name.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
                }
                if duplicate {
                    Text("That name is already in People. Choose a different name or select the existing voice from the speaker label.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !person.vector.isEmpty {
                    if !adding {
                        Toggle(known == nil ? "Add to People" : "Add this sample to the saved voice", isOn: $remember)
                    }
                    if adding || remember {
                        Text("Only save a voice with permission. Its profile stays on this Mac until you remove it in People.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    if !adding, let doc, doc.participants.count > 1 {
                        Menu("Merge with") {
                            ForEach(doc.participants.filter { $0.id != id }) { other in
                                Button(other.label) {
                                    studio.edit(docID) { $0.mergeSpeaker(id, into: other.id) }
                                    dismiss()
                                }
                            }
                        }.fixedSize()
                    }
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(adding ? "Add to People" : "Save") {
                        studio.identify(docID, person: person, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                        remember: adding || remember, known: known)
                        dismiss()
                    }.disabled(duplicate || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction)
                }
                .onAppear {
                    if adding { name = person.named ? person.label : ""; return }
                    let saved = studio.voices.first { $0.id == person.profileID } ?? person.suggestion(in: studio.voices)
                    known = saved?.id
                    name = saved?.name ?? (person.named ? person.label : "")
                }
            }
        }.padding(26).frame(width: 400)
    }
}

struct RenamePart: View {
    let studio: Studio
    let job: Job
    @State private var title = ""
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Section title").font(.headline)
            TextField("Title", text: $title)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { studio.editPart(job) { $0.title = title }; dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 360).onAppear { title = studio.find(job)?.title ?? "" }
    }
}
