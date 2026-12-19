import AppKit
import SwiftUI
import LlamaCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let studio = Studio()
    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.studio.launch()
    }
    func applicationDidBecomeActive(_ notification: Notification) { Self.studio.foreground() }
    func application(_ application: NSApplication, open urls: [URL]) {
        Self.studio.onOpen?()
        Self.studio.importFiles(urls)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { Self.studio.onOpen?() }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let studio = Self.studio
        studio.flush()
        if studio.live {
            let alert = NSAlert()
            alert.messageText = "Finish recording before quitting?"
            alert.informativeText = "Your audio will be saved. Transcription will resume when you reopen llamaWhisper."
            alert.addButton(withTitle: "Finish and quit")
            alert.addButton(withTitle: "Keep recording")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            studio.finish()
            Task {
                while studio.live { try? await Task.sleep(for: .milliseconds(50)) }
                studio.flush()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        return .terminateNow
    }
}

@main
struct LlamaWhisperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    private var studio: Studio { AppDelegate.studio }
    var body: some Scene {
        Window("llamaWhisper", id: "library") {
            LibraryWindow(studio: studio)
                .frame(minWidth: 820, minHeight: 540)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1040, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Back") { studio.back() }.keyboardShortcut("[")
                    .disabled((studio.atHome && studio.draft == nil) || studio.dialog != nil)
                Button("Home") { studio.onOpen?(); studio.goHome() }.keyboardShortcut("1")
                Button("Recordings") { studio.onOpen?(); studio.navigate(.recording) }.keyboardShortcut("2")
                Button("Dictations") { studio.onOpen?(); studio.navigate(.dictation) }.keyboardShortcut("3")
                Divider()
                Button("New recording") { studio.onOpen?(); studio.prepareRecording() }
                    .keyboardShortcut("n").disabled(studio.live || studio.loading)
                Button("Import…") { studio.onOpen?(); studio.chooseFiles() }.keyboardShortcut("o")
                Button("Export…") { if let id = studio.selected { studio.dialog = .share(id, studio.selectedParts) } }
                    .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(studio.selectedDoc == nil)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { studio.onOpen?(); studio.dialog = .tools(.preferences) }.keyboardShortcut(",")
            }
            CommandMenu("Recording") {
                Button("Add checkpoint") { studio.checkpoint() }.keyboardShortcut("k")
                    .disabled(studio.recordingID == nil)
                Button(studio.paused ? "Resume" : "Pause") { studio.pause() }
                    .keyboardShortcut("p", modifiers: [.command, .shift]).disabled(studio.recordingID == nil)
                Button("Finish") { studio.finish() }.keyboardShortcut(.return, modifiers: [.command, .shift])
                    .disabled(!studio.live)
                Divider()
                Button("Copy transcript") { if let doc = studio.selectedDoc { studio.copy(doc, parts: studio.selectedParts) } }
                    .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(studio.selectedDoc?.text.isEmpty != false)
                Button("Copy last dictation") {
                    if let last = studio.documents.first(where: { $0.kind == .dictation && !$0.text.isEmpty }) { studio.copy(last) }
                }
            }
        }
        MenuBarExtra {
            StatusMenu(studio: studio)
        } label: {
            Image(systemName: studio.live ? "record.circle.fill" : "waveform")
                .accessibilityLabel(studio.live ? "Recording" : "llamaWhisper")
        }
    }
}

struct StatusMenu: View {
    let studio: Studio
    @Environment(\.openWindow) var openWindow
    private func show() { openWindow(id: "library"); NSApp.activate(ignoringOtherApps: true) }
    var body: some View {
        Button("Open llamaWhisper") { show() }
        Button("Home") { studio.goHome(); show() }
        Divider()
        if studio.live {
            if !studio.isDictating {
                Button("Checkpoint") { studio.checkpoint() }
                Button(studio.paused ? "Resume" : "Pause") { studio.pause() }
            }
            Button("Finish") { studio.finish() }
        } else {
            Button("New recording") { show(); studio.prepareRecording() }
            Button("Start dictation") { studio.beginDictation() }.disabled(studio.quickJob != nil)
        }
        Button("Paste last dictation") { studio.pasteLast() }
            .disabled(!studio.documents.contains { $0.kind == .dictation && !$0.text.isEmpty })
        Divider()
        Button("Settings…") { show(); studio.dialog = .tools(.preferences) }
        Button("Quit llamaWhisper") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

struct LibraryWindow: View {
    @Bindable var studio: Studio
    @Environment(\.openWindow) var openWindow
    @State private var dragging = false
    @State private var confirm: Document?
    var body: some View {
        HStack(spacing: 0) {
            Group {
                if studio.atHome || studio.draft != nil { HomeSidebar(studio: studio) }
                else { Sidebar(studio: studio, confirm: $confirm) }
            }.frame(width: (studio.atHome || studio.draft != nil) ? 206 : 264)
                .background(Color.sidebar)
            Rectangle().fill(Color.hairline).frame(width: 1)
            VStack(spacing: 0) {
                if studio.loading {
                    Spacer(); ProgressView().controlSize(.small); Spacer()
                } else if let draft = studio.draft {
                    RecordingSetup(studio: studio, draft: draft)
                } else if studio.atHome {
                    HomeView(studio: studio, confirm: $confirm)
                } else if studio.historyIDs.count > 1 {
                    DictationPreview(studio: studio)
                } else if let doc = studio.selectedDoc {
                    DocumentView(studio: studio, doc: doc, confirm: $confirm).id(doc.id)
                } else { Welcome(studio: studio) }
                if studio.live {
                    Divider()
                    RecordingBar(studio: studio)
                } else if studio.draft == nil, let doc = studio.selectedDoc, doc.duration > 0 {
                    Divider()
                    Playback(studio: studio, doc: doc).id(doc.id)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.paper)
        }
        .ignoresSafeArea()
        .tint(.coral)
        .overlay(alignment: .bottom) {
            if let notice = studio.notice {
                Text(notice).font(.callout.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 9)
                    .foregroundStyle(Color.paper).background(Color.primary, in: Capsule()).padding(.bottom, 84)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if dragging {
                RoundedRectangle(cornerRadius: 15).fill(Color.paper.opacity(0.95))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.coral, style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
                    .overlay(Label("Drop to transcribe", systemImage: "arrow.down.doc").font(.title2.weight(.medium)))
                    .padding(12).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let local = urls.filter(\.isFileURL)
            guard !local.isEmpty else { return false }
            studio.importFiles(local); return true
        } isTargeted: { dragging = $0 }
        .onAppear {
            studio.onOpen = { openWindow(id: "library"); NSApp.activate(ignoringOtherApps: true) }
            studio.launch()
        }
        .task(id: studio.loading) { studio.offerSetup() }
        .onDisappear { studio.flush(); studio.player.stop(); if !studio.live { studio.goHome() } }
        .sheet(item: $studio.dialog) { dialog in
            Group {
                switch dialog {
                case .setup: FirstRunSetup(studio: studio)
                case .spelling(let text): DictionaryView(studio: studio, selection: text).frame(width: 530, height: 410)
                case .tools(let page): ToolsView(studio: studio, selection: page)
                case .compare(let job): CompareView(studio: studio, job: job)
                case .voice(let docID, let id, let adding): IdentifyVoice(studio: studio, docID: docID, id: id, adding: adding)
                case .rename(let docID, let part): RenamePart(studio: studio, job: Job(doc: docID, part: part))
                case .share(let docID, let ids): ExportView(studio: studio, docID: docID, parts: ids)
                }
            }.tint(.coral)
        }
        .alert("Move this to the Trash?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { doc in
            Button("Move to Trash", role: .destructive) { studio.remove(doc) }
            Button("Cancel", role: .cancel) {}
        } message: { doc in Text("This includes the audio and all transcript versions of “\(doc.displayName)”.") }
        .alert("llamaWhisper", isPresented: Binding(get: { studio.problem != nil || studio.player.problem != nil }, set: { _ in studio.problem = nil; studio.player.problem = nil })) {
            Button("OK") { studio.problem = nil; studio.player.problem = nil }
        } message: { Text(studio.problem ?? studio.player.problem ?? "") }
    }
}
