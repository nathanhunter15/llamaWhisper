import SwiftUI
import LlamaCore

struct Sidebar: View {
    @Bindable var studio: Studio
    @Binding var confirm: Document?
    @FocusState var focus: Bool
    private var groups: [Day] {
        var result: [Day] = []
        let calendar = Calendar.current
        for doc in studio.visible {
            let day = calendar.startOfDay(for: doc.created)
            if result.last?.date != day { result.append(Day(date: day)) }
            result[result.count - 1].items.append(doc)
        }
        return result
    }
    private struct Day: Identifiable {
        let date: Date
        var items: [Document] = []
        var id: Date { date }
        var label: String {
            if Calendar.current.isDateInToday(date) { return "Today" }
            if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
            return date.formatted(date: .abbreviated, time: .omitted)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Spacer()
                BackButton { studio.back() }
                Glyph("square.and.arrow.down", "Import audio or video (⌘O)", size: 15) { studio.chooseFiles() }
                Glyph("square.and.pencil", "New recording (⌘N)", size: 15) { studio.prepareRecording() }
                    .disabled(studio.live || studio.loading)
            }.padding(.horizontal, 13).frame(height: 52)
            Picker("Library", selection: Binding(get: { studio.tab }, set: { studio.navigate($0) })) {
                ForEach(LibraryKind.allCases, id: \.self) { tab in Text(tab.label).tag(tab) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 15)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                TextField("Search", text: $studio.query).textFieldStyle(.plain).focused($focus)
                    .onSubmit { studio.show(studio.visible.first?.id); focus = false }
                if !studio.query.isEmpty {
                    Button { studio.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(.horizontal, 9).frame(height: 30)
                .background(Color.primary.opacity(0.047), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focus ? Color.coral.opacity(0.5) : .clear))
                .padding(.horizontal, 16).padding(.vertical, 13)
                .background(Button("") { focus = true }.keyboardShortcut("f").hidden())
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3, pinnedViews: []) {
                        ForEach(groups) { day in
                            Text(day.label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 11)
                                .padding(.top, 7).padding(.bottom, 4)
                            ForEach(day.items) { doc in
                                HistoryRow(doc: doc, studio: studio, confirm: $confirm).id(doc.id)
                            }
                        }
                        if !studio.query.isEmpty && studio.visible.isEmpty {
                            Text("No matches").foregroundStyle(.secondary).padding(16)
                        }
                    }.padding(.horizontal, 9).padding(.bottom, 14)
                }
                .onChange(of: studio.selected) { _, id in if let id, studio.historyIDs.count <= 1 { proxy.scrollTo(id) } }
            }
            Divider().padding(.horizontal, 14)
            HStack(spacing: 12) {
                Button { studio.dialog = .tools(.people) } label: { Label("People", systemImage: "person.2") }
                    .buttonStyle(.plain)
                Button { studio.dialog = .tools(.models) } label: {
                    if let value = studio.downloads.values.first {
                        ProgressView(value: value).progressViewStyle(.circular).controlSize(.small)
                    } else { Label("Models", systemImage: "square.stack.3d.up") }
                }.buttonStyle(.plain).accessibilityLabel("Models")
                Spacer()
                Glyph("gearshape", "Settings (⌘,)") { studio.dialog = .tools(.preferences) }
            }.foregroundStyle(.secondary).font(.system(size: 12, weight: .medium))
                .padding(.leading, 19).padding(.trailing, 13).frame(height: 51)
        }
    }
}

struct HistoryRow: View {
    let doc: Document
    let studio: Studio
    @Binding var confirm: Document?
    @State private var hover = false
    private var active: Bool { studio.historyIDs.contains(doc.id) }
    private var inBatch: Bool { active && studio.historyIDs.count > 1 }
    private var status: String {
        if studio.recorder?.document == doc.id { return studio.paused ? "Paused" : "Recording" }
        if doc.chapters.contains(where: { $0.state == .importing }) { return "Importing…" }
        if doc.chapters.contains(where: { $0.state == .working }) { return "Transcribing…" }
        if doc.chapters.contains(where: { $0.state == .queued }) { return "Waiting" }
        if doc.chapters.contains(where: { $0.state == .failed }) { return "Needs attention" }
        return clockText(doc.duration)
    }
    var body: some View {
        Button { studio.clickHistory(doc.id, modifiers: NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if studio.recorder?.document == doc.id { Circle().fill(Color.coral).frame(width: 7, height: 7) }
                    Text(doc.displayName).lineLimit(doc.kind == .dictation ? 2 : 1)
                        .font(.system(size: 13, weight: doc.kind == .dictation ? .regular : .medium))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    if inBatch { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.coral) }
                    Text(doc.created.formatted(date: .omitted, time: .shortened))
                    Spacer()
                    Text(status).monospacedDigit()
                }.font(.system(size: 11.5)).foregroundStyle(.secondary)
            }.padding(.horizontal, 11).padding(.vertical, 10)
                .background(inBatch ? Color.coral.opacity(0.11) : Color.primary.opacity(active ? 0.086 : hover ? 0.04 : 0), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }
            .accessibilityAddTraits(active ? .isSelected : [])
            .contextMenu {
                if inBatch {
                    Button("Group as Recording") { Task { await studio.groupSelection() } }
                        .disabled(!studio.canGroup)
                    Button("Move Selected Dictations to Trash", role: .destructive) {
                        studio.confirmingTrash = studio.historyIDs
                    }.disabled(!studio.canTrashSelection)
                } else {
                    Button("Copy transcript") { studio.copy(doc) }.disabled(doc.text.isEmpty)
                    Button("Export…") { studio.dialog = .share(doc.id, []) }
                    Button("Show in Finder") { NSWorkspace.shared.open(studio.library.directory(doc.id)) }
                    Divider()
                    Button("Move to Trash", role: .destructive) { confirm = doc }.disabled(!studio.available(doc))
                }
            }
    }
}

struct Welcome: View {
    let studio: Studio
    var body: some View {
        VStack(spacing: 18) {
            if studio.tab == .dictation {
                Image(systemName: "keyboard").font(.system(size: 38, weight: .light)).foregroundStyle(.secondary)
                if studio.shortcut == .off {
                    Text("Dictate into any app").font(.title2.weight(.semibold))
                    Button("Choose a shortcut") { studio.dialog = .tools(.preferences) }.buttonStyle(SolidButton())
                } else {
                    Text(studio.hold ? "Hold \(studio.shortcut.label) to dictate" : "Press \(studio.shortcut.label) to start and stop dictation")
                        .font(.title3.weight(.medium))
                    if !studio.trusted {
                        Button("Set up access") { studio.dialog = .tools(.permissions) }.buttonStyle(SolidButton())
                    }
                }
            } else {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 92, height: 92)
                if !studio.installed.contains(studio.model) {
                    Text("Download a transcription model").font(.title2.weight(.semibold))
                    if let progress = studio.downloads[studio.model] {
                        ProgressView(value: progress).frame(width: 230)
                        Text("Downloading \(studio.model.name)…").foregroundStyle(.secondary)
                    } else {
                        Button("Get \(studio.model.name) (\(studio.model.sizeLabel))") { studio.download(studio.model) }
                            .buttonStyle(SolidButton())
                        Button("Choose another model") { studio.dialog = .tools(.models) }.buttonStyle(.link)
                        if let problem = studio.downloadProblems[studio.model] {
                            Text(problem).foregroundStyle(.secondary).frame(maxWidth: 360)
                        }
                    }
                } else {
                    HStack(spacing: 13) {
                        Button { studio.prepareRecording() } label: {
                            Label("Record", systemImage: "record.circle")
                        }.buttonStyle(SolidButton(recording: true)).disabled(studio.live)
                        Button { studio.chooseFiles() } label: {
                            Label("Import", systemImage: "square.and.arrow.down")
                                .font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).frame(height: 34)
                                .background(Color.primary.opacity(0.065), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                    Text("Or drop an audio or video file here").foregroundStyle(.secondary)
                    RecordingMenus(studio: studio).padding(.top, 8)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
