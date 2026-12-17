import SwiftUI
import AppKit
import LlamaCore

extension Color {
    static let coral = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 1.0, green: 0.425, blue: 0.34, alpha: 1)
            : NSColor(srgbRed: 0.83, green: 0.205, blue: 0.14, alpha: 1)
    })
    static let paper = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 0.115, alpha: 1) : NSColor(white: 1, alpha: 1)
    })
    static let sidebar = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 0.145, alpha: 1) : NSColor(srgbRed: 0.965, green: 0.964, blue: 0.958, alpha: 1)
    })
    static let hairline = Color.primary.opacity(0.085)
}

struct Glyph: View {
    let icon: String
    let name: String
    var size: CGFloat = 14
    let action: () -> Void
    @State private var hover = false
    init(_ icon: String, _ name: String, size: CGFloat = 14, action: @escaping () -> Void) {
        self.icon = icon; self.name = name; self.action = action; self.size = size
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: .medium)).frame(width: 28, height: 28)
                .contentShape(Rectangle()).background(hover ? Color.primary.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).onHover { hover = $0 }.help(name).accessibilityLabel(name)
    }
}

struct SolidButton: ButtonStyle {
    var recording = false
    @Environment(\.isEnabled) var enabled
    @Environment(\.colorScheme) var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16).frame(height: 34)
            .foregroundStyle(recording || scheme == .light ? Color.white : Color.black)
            .background(recording ? Color(red: 0.82, green: 0.20, blue: 0.14) : Color.primary, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.4)
    }
}

struct SourceMenu: View {
    @Bindable var studio: Studio
    var body: some View {
        Menu {
            Picker("Source", selection: $studio.source) {
                ForEach(CaptureSource.allCases) { option in Label(option.label, systemImage: option.icon).tag(option) }
            }.pickerStyle(.inline)
            Divider()
            Toggle("Separate speakers", isOn: $studio.separate)
                .disabled(!studio.installed.contains(.speakers))
            if !studio.installed.contains(.speakers) {
                Button("Get speaker recognition…") { studio.dialog = .tools(.models) }
            }
        } label: {
            Label(studio.source.label, systemImage: studio.source.icon).font(.callout)
        }.menuStyle(.borderlessButton).fixedSize().tint(.secondary).foregroundStyle(.secondary).disabled(studio.live)
    }
}

@MainActor
final class DictationHUD {
    private var panel: NSPanel?
    private var closing: Task<Void, Never>?
    private func present<V: View>(_ view: V, width: CGFloat = 160) {
        closing?.cancel()
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let screen else { return }
        let rect = NSRect(x: screen.visibleFrame.midX - width / 2, y: screen.visibleFrame.minY + 34, width: width, height: 48)
        let window = panel ?? NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        window.isFloatingPanel = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false; window.backgroundColor = .clear
        window.ignoresMouseEvents = true; window.hidesOnDeactivate = false
        window.hasShadow = true; window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.foregroundStyle(.white)
            .frame(width: width, height: 48).background(Color(white: 0.11).opacity(0.96), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.15))))
        window.setFrame(rect, display: true)
        window.orderFrontRegardless()
        panel = window
    }
    func show(_ levels: Levels) { present(HUDMeter(levels: levels), width: 192) }
    func processing() {
        present(HStack { ProgressView().controlSize(.small).colorScheme(.dark); Text("Transcribing…") })
    }
    func close() { closing?.cancel(); panel?.orderOut(nil) }
    func message(_ text: String) {
        present(Text(text).lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 12), width: 212)
        closing = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            panel?.orderOut(nil)
        }
    }
}

struct HUDMeter: View {
    let levels: Levels
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(.red).frame(width: 8, height: 8)
            Waveform(peaks: levels.samples, live: true).frame(width: 86, height: 24)
            Text(clockText(levels.seconds)).font(.callout.monospacedDigit())
        }
    }
}

struct RecordingBar: View {
    let studio: Studio
    var body: some View {
        HStack(spacing: 12) {
            if studio.starting || studio.stopping {
                ProgressView().controlSize(.small)
                Text(studio.starting ? "Starting…" : "Saving…").foregroundStyle(.secondary)
                Spacer()
            } else {
                Button { if let id = studio.recordingID { studio.navigate(.recording); studio.show(id) } } label: {
                    HStack(spacing: 8) {
                        Circle().fill(studio.paused ? Color.secondary : .coral).frame(width: 9, height: 9)
                        Text(clockText(studio.completedDuration + studio.levels.seconds)).font(.body.monospacedDigit().weight(.medium))
                    }
                }.buttonStyle(.plain).help("Show recording")
                if studio.paused { Text("Paused").foregroundStyle(.secondary); Spacer() }
                else { Waveform(peaks: studio.levels.samples, live: true).frame(height: 30) }
                Glyph(studio.paused ? "play.fill" : "pause.fill", studio.paused ? "Resume" : "Pause") { studio.pause() }
                if !studio.isDictating {
                    Button { studio.checkpoint() } label: { Label("Checkpoint", systemImage: "flag") }
                        .buttonStyle(SolidButton()).disabled(studio.levels.seconds < 0.15)
                        .help("Transcribe this section and keep recording (⌘K)")
                }
                Button("Finish") { studio.finish() }.buttonStyle(SolidButton(recording: true))
            }
        }.padding(.horizontal, 24).frame(height: 70)
    }
}
