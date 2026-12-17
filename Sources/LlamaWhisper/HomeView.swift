import SwiftUI
import LlamaCore

struct HomeSidebar: View {
    let studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                Text("llamaWhisper").font(.system(size: 16, weight: .semibold))
            }.padding(.leading, 6).padding(.bottom, 22)
            HomeLink("Home", "house.fill", active: studio.draft == nil) { studio.goHome() }
            HomeLink("Recordings", "waveform") { studio.navigate(.recording) }
            HomeLink("Dictations", "keyboard") { studio.navigate(.dictation) }
            Divider().padding(.vertical, 12).padding(.horizontal, 10)
            HomeLink("People", "person.2") { studio.dialog = .tools(.people) }
            HomeLink("Models", "square.stack.3d.up") { studio.dialog = .tools(.models) }
            Spacer()
            HomeLink("Settings", "gearshape") { studio.dialog = .tools(.preferences) }
        }
        .padding(.horizontal, 12).padding(.top, 52).padding(.bottom, 16)
    }
}

private struct HomeLink: View {
    let name: String
    let icon: String
    let active: Bool
    let action: () -> Void
    @State private var hover = false
    init(_ name: String, _ icon: String, active: Bool = false, action: @escaping () -> Void) {
        self.name = name; self.icon = icon; self.active = active; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(active ? Color.coral : Color.secondary).frame(width: 20)
                Text(name).font(.system(size: 13.5, weight: active ? .medium : .regular))
                Spacer()
            }.padding(.horizontal, 12).frame(height: 35).contentShape(Rectangle())
                .background(Color.primary.opacity(active ? 0.075 : hover ? 0.04 : 0), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct HomeView: View {
    let studio: Studio
    @Binding var confirm: Document?
    @State private var meeting = false
    @State private var search = ""
    @FocusState private var focused: Bool
    private var recent: [Document] {
        Array(studio.documents.lazy.filter { $0.contains(search) }.prefix(search.isEmpty ? 5 : 50))
    }
    private var configure: Bool { studio.shortcut == .off || !studio.trusted }
    private var dictationHint: String {
        if studio.shortcut == .off { return "Choose a shortcut" }
        if !studio.trusted { return "Set up access" }
        return (studio.hold ? "Hold " : "Press ") + studio.shortcut.label
    }
    private var busy: Bool { studio.live || studio.quickJob != nil }
    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 700
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Home").font(.system(size: 28, weight: .semibold))
                        Spacer()
                        RecordingMenus(studio: studio)
                    }.padding(.bottom, 24)
                    if !studio.installed.contains(studio.model) { downloadRow }
                    Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                        GridRow {
                            HomeCard(.memo, "Voice memo", "Record your microphone", compact: compact) {
                                studio.prepareRecording(memo: true)
                            }.disabled(busy)
                            HomeCard(.meeting, "Meeting", "Choose audio sources", compact: compact) {
                                meeting = true
                            }.disabled(busy)
                            .popover(isPresented: $meeting, arrowEdge: .bottom) {
                                MeetingSetup(studio: studio, showing: $meeting)
                            }
                        }
                        GridRow {
                            HomeCard(.files, "Transcribe files", "Drop audio or video here", compact: compact) {
                                studio.chooseFiles()
                            }
                            HomeCard(.dictation, "Dictation", dictationHint, compact: compact) {
                                if configure { studio.dialog = .tools(studio.shortcut == .off ? .preferences : .permissions) }
                                else if !studio.installed.contains(studio.dictationModel) { studio.dialog = .tools(.models) }
                                else { studio.begin(.dictation) }
                            }.disabled(busy)
                        }
                    }
                    if !studio.documents.isEmpty {
                        HStack {
                            Text("Recent").font(.system(size: 17, weight: .semibold))
                            Spacer()
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                                TextField("Search library", text: $search).textFieldStyle(.plain).focused($focused)
                                    .onSubmit { if let doc = recent.first { studio.selectDoc(doc) } }
                                if !search.isEmpty {
                                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                                }
                            }.font(.callout).padding(.horizontal, 9).frame(width: 166, height: 28)
                                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                                .background(Button("") { focused = true }.keyboardShortcut("f").hidden())
                        }.padding(.top, 34).padding(.bottom, 10)
                        ForEach(recent) { doc in
                            RecentRow(doc: doc, studio: studio, confirm: $confirm)
                        }
                        if recent.isEmpty { Text("No matches").foregroundStyle(.secondary).padding(.top, 16) }
                    }
                }.frame(maxWidth: 800).padding(.horizontal, compact ? 28 : 48)
                    .padding(.top, studio.documents.isEmpty ? max(42, geometry.size.height * 0.2) : 48)
                    .padding(.bottom, 40).frame(maxWidth: .infinity)
            }
        }
    }
    var downloadRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let progress = studio.downloads[studio.model] {
                ProgressView(value: progress) { Text("Downloading \(studio.model.name)…") }
            } else {
                Button("Download \(studio.model.name) to transcribe (\(studio.model.sizeLabel))") { studio.download(studio.model) }
                    .buttonStyle(.link)
                if let error = studio.downloadProblems[studio.model] { Text(error).foregroundStyle(.secondary) }
            }
        }.padding(.bottom, 18)
    }
}

private struct MeetingSetup: View {
    let studio: Studio
    @Binding var showing: Bool
    @State private var source: CaptureSource = .both
    @State private var separate = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Record a meeting").font(.headline)
            Picker("Audio", selection: $source) {
                ForEach(CaptureSource.allCases) { item in Text(item.label).tag(item) }
            }.pickerStyle(.radioGroup).labelsHidden()
            if source != .system { MicrophoneMenu(studio: studio, maxWidth: 206) }
            if studio.installed.contains(.speakers) {
                Toggle("Separate speakers", isOn: $separate)
            } else {
                Button("Get speaker recognition…") { showing = false; studio.dialog = .tools(.models) }.buttonStyle(.link)
            }
            if source == .both {
                Text("Use headphones so the mic doesn’t pick up the call twice.").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Start recording") {
                showing = false
                studio.begin(.recording, input: source, speakers: separate)
            }.buttonStyle(SolidButton(recording: true)).keyboardShortcut(.defaultAction)
        }.padding(20).frame(width: 268)
            .onAppear { separate = studio.separate && studio.installed.contains(.speakers) }
    }
}

private struct RecentRow: View {
    let doc: Document
    let studio: Studio
    @Binding var confirm: Document?
    @State private var hover = false
    var icon: String {
        if doc.kind == .dictation { return "keyboard" }
        if doc.source == nil { return "doc" }
        return doc.source == .both ? "person.2" : "waveform"
    }
    var status: String {
        if studio.recorder?.document == doc.id { return studio.paused ? "Paused" : "Recording" }
        if doc.chapters.contains(where: { $0.state == .failed }) { return "Check audio" }
        if doc.chapters.contains(where: { $0.state == .importing }) { return "Importing…" }
        if doc.chapters.contains(where: { $0.state == .working }) { return "Transcribing…" }
        return doc.busy ? "Waiting" : clockText(doc.duration)
    }
    var body: some View {
        Button { studio.selectDoc(doc) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
                Text(doc.displayName).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                Spacer()
                Text(status).monospacedDigit().foregroundStyle(.secondary).font(.callout).fixedSize()
                Text(doc.created.formatted(date: Calendar.current.isDateInToday(doc.created) ? .omitted : .abbreviated,
                                           time: Calendar.current.isDateInToday(doc.created) ? .shortened : .omitted))
                    .font(.callout).foregroundStyle(.secondary).frame(width: 96, alignment: .trailing)
            }.padding(.horizontal, 9).frame(height: 46).contentShape(Rectangle())
                .background(Color.primary.opacity(hover ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).onHover { hover = $0 }
            .contextMenu {
                Button("Copy transcript") { studio.copy(doc) }.disabled(doc.text.isEmpty)
                Button("Export…") { studio.dialog = .share(doc.id, []) }
                Button("Show in Finder") { NSWorkspace.shared.open(studio.library.directory(doc.id)) }
                Divider()
                Button("Move to Trash", role: .destructive) { confirm = doc }.disabled(doc.busy)
            }
        Divider()
    }
}

struct RecordingModelMenu: View {
    let studio: Studio
    var body: some View {
        Menu {
            Picker("Recording model", selection: Bindable(studio).model) {
                ForEach(SpeechModel.transcribers.filter(studio.installed.contains)) { item in
                    Text(item.name).tag(item)
                }
            }.pickerStyle(.inline)
            Divider()
            Button("Manage models…") { studio.dialog = .tools(.models) }
        } label: {
            Label(studio.model.name, systemImage: "waveform")
        }.menuStyle(.borderlessButton).fixedSize().tint(.secondary).help("Model for recordings and imports")
    }
}
