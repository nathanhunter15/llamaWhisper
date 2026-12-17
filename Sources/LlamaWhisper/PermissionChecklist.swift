import AppKit
import AVFoundation
import SwiftUI

enum MacPermission: CaseIterable {
    case microphone, accessibility, macAudio

    var title: String {
        switch self {
        case .microphone: "Microphone"
        case .accessibility: "Dictation in other apps"
        case .macAudio: "Mac audio"
        }
    }
    var explanation: String {
        switch self {
        case .microphone: "Record your voice for memos, meetings and dictation."
        case .accessibility: "Use your shortcut and paste text where you’re typing."
        case .macAudio: "Include other people’s voices on calls. No video is saved."
        }
    }
    var icon: String {
        switch self {
        case .microphone: "mic"
        case .accessibility: "keyboard"
        case .macAudio: "speaker.wave.2"
        }
    }
    var pane: String {
        switch self {
        case .microphone: return "Microphone"
        case .accessibility:
            let version = ProcessInfo.processInfo.operatingSystemVersion
            return version.majorVersion == 27 && version.minorVersion < 3
                ? "Device Control and Data Access" : "Accessibility"
        case .macAudio: return "Screen & System Audio Recording"
        }
    }
    var settingsURL: URL {
        let section: String
        switch self {
        case .microphone: section = "Privacy_Microphone"
        case .accessibility: section = "Privacy_Accessibility"
        case .macAudio:
            if #available(macOS 26, *) { section = "Privacy_AudioCapture" }
            else { section = "Privacy_ScreenCapture" }
        }
        return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" + section)!
    }
    @MainActor var allowed: Bool {
        switch self {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .accessibility: ShortcutMonitor.access
        case .macAudio: CGPreflightScreenCaptureAccess()
        }
    }
}

struct FirstRunSetup: View {
    let studio: Studio
    var body: some View {
        VStack(spacing: 0) {
            PermissionChecklist(studio: studio, firstRun: true)
            Divider()
            HStack {
                Text("You can change these in Settings → Permissions.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Continue") { studio.finishSetup() }
                    .keyboardShortcut(.defaultAction).controlSize(.large)
            }.padding(.horizontal, 26).frame(height: 64)
        }.frame(width: 568, height: 500)
            .onExitCommand { studio.finishSetup() }
    }
}

struct PermissionChecklist: View {
    let studio: Studio
    let firstRun: Bool
    @State private var allowed = Set<MacPermission>()
    @State private var opened: MacPermission?
    @State private var requesting: MacPermission?
    @State private var failedToOpen = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    if firstRun {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 54, height: 54)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(firstRun ? "Set up llamaWhisper" : "Permissions")
                            .font(.system(size: 23, weight: .semibold))
                        Text("You can skip these permissions if you only import files.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(.bottom, 18)
                ForEach(MacPermission.allCases, id: \.self) { item in
                    Divider()
                    row(item)
                }
                Divider()
                if let opened, !allowed.contains(opened) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("In Privacy & Security → \(opened.pane), turn on llamaWhisper.")
                        if opened == .accessibility {
                            HStack {
                                Text("Already on? Remove it with − and add this copy with +.")
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                                    .buttonStyle(.link)
                            }
                        } else if opened == .macAudio {
                            Text("If macOS asks you to reopen llamaWhisper, finish any recording first.")
                        }
                    }.font(.callout).foregroundStyle(.secondary).padding(.top, 12)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.horizontal, 28).padding(.vertical, 23).frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            while !Task.isCancelled {
                refresh()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .onChange(of: phase) { _, state in if state == .active { refresh() } }
        .alert("Couldn’t open System Settings", isPresented: $failedToOpen) {
            Button("OK") {}
        } message: { Text("Open Privacy & Security, then choose \(opened?.pane ?? "the permission").") }
    }

    private func row(_ item: MacPermission) -> some View {
        let active = allowed.contains(item)
        let ask = item == .microphone && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        return HStack(spacing: 13) {
            Image(systemName: item.icon).font(.system(size: 18))
                .foregroundStyle(Color.secondary).frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.system(size: 14, weight: .semibold))
                Text(item.explanation).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if active {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Allowed")
                    Button { open(item) } label: { Image(systemName: "arrow.up.right") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel("Open \(item.pane) settings").help("Open \(item.pane) settings")
                }
            } else {
                Button(ask ? "Allow…" : "Open Settings") { request(item) }
                    .controlSize(.regular).disabled(requesting != nil)
                    .help("Open \(item.pane) in Privacy & Security")
                    .accessibilityHint(item.title)
            }
        }.frame(minHeight: 80)
    }

    private func refresh() {
        studio.foreground()
        allowed = Set(MacPermission.allCases.filter(\.allowed))
        if let opened, allowed.contains(opened) { self.opened = nil }
    }

    private func request(_ item: MacPermission) {
        guard !item.allowed else { refresh(); return }
        requesting = item
        Task {
            defer { requesting = nil; refresh() }
            switch item {
            case .microphone:
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    if await AVCaptureDevice.requestAccess(for: .audio) { return }
                }
            case .accessibility:
                // Register this app with macOS so it can appear in the system list.
                ShortcutMonitor.requestAccess()
            case .macAudio:
                if !studio.defaults.bool(forKey: "requestedMacAudio") {
                    studio.defaults.set(true, forKey: "requestedMacAudio")
                    if CGRequestScreenCaptureAccess() { return }
                }
            }
            if !item.allowed { open(item) }
        }
    }

    private func open(_ item: MacPermission) {
        opened = item
        failedToOpen = !NSWorkspace.shared.open(item.settingsURL)
    }
}
