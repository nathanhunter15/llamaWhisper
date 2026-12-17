import AppKit
import SwiftUI

@MainActor
final class DictationHUD {
    nonisolated static let size = CGSize(width: 34, height: 22)
    private var panel: NSPanel?
    private var anchor: CGRect?
    private var closing: Task<Void, Never>?
    private var tracking: Task<Void, Never>?

    static func frame(beside anchor: CGRect, size: CGSize, visible: CGRect) -> CGRect {
        let bounds = visible.insetBy(dx: 5, dy: 5)
        var x = anchor.minX - 5 - size.width
        var y = anchor.midY - size.height / 2
        // At the edge of a display keep the meter near the start of the line.
        // Jumping to the far side of a wide editor can put it a screen away.
        if x < bounds.minX {
            x = anchor.minX
            y = anchor.minY - 4 - size.height
            if y < bounds.minY { y = anchor.maxY + 4 }
        }
        return CGRect(x: max(bounds.minX, min(x, bounds.maxX - size.width)).rounded(),
                      y: max(bounds.minY, min(y, bounds.maxY - size.height)).rounded(),
                      width: size.width, height: size.height)
    }

    private func placement(_ size: CGSize) -> CGRect? {
        if let anchor {
            let leading = CGPoint(x: anchor.minX, y: anchor.midY)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(leading) }) {
                return Self.frame(beside: anchor, size: size, visible: screen.visibleFrame)
            }
        }
        // A few editors report no text geometry. Keep a fixed fallback rather
        // than following an unrelated mouse pointer.
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return nil }
        let visible = screen.visibleFrame
        return CGRect(x: visible.minX + 18, y: visible.minY + 18, width: size.width, height: size.height)
    }

    private func present<V: View>(_ view: V, size: CGSize = DictationHUD.size) {
        closing?.cancel()
        tracking?.cancel()
        tracking = nil
        guard let rect = placement(size) else { return }
        let window = panel ?? NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        window.isFloatingPanel = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false; window.backgroundColor = .clear
        window.ignoresMouseEvents = true; window.hidesOnDeactivate = false
        window.hasShadow = true; window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.foregroundStyle(.white)
            .frame(width: size.width, height: size.height)
            .background(Color(white: 0.10).opacity(0.96), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.75)))
        window.setFrame(rect, display: true)
        window.orderFrontRegardless()
        panel = window
    }

    func show(_ levels: Levels, beside rect: CGRect?) {
        anchor = rect
        present(HUDMeter(levels: levels))
        // A web editor may expose its caret shortly after it gains focus.
        // Also follow keyboard navigation, scrolling and clicks during capture.
        tracking = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                      let location = await PasteTarget.readIndicatorBounds(pid: pid),
                      !Task.isCancelled, let self,
                      pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { continue }
                self.anchor = PasteTarget.screenRect(location)
                if let frame = self.placement(Self.size), frame != self.panel?.frame {
                    self.panel?.setFrame(frame, display: true)
                }
            }
        }
    }
    func processing() {
        present(ProgressView().controlSize(.mini).colorScheme(.dark).accessibilityLabel("Transcribing"))
    }
    func close() {
        tracking?.cancel()
        tracking = nil
        closing?.cancel()
        anchor = nil
        panel?.orderOut(nil)
    }
    func message(_ text: String) {
        let width = min(226, ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width) + 28)
        let size = CGSize(width: width, height: width >= 226 ? 42 : 28)
        present(Text(text).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.center)
            .padding(.horizontal, 10), size: size)
        closing = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            close()
        }
    }
}

struct HUDMeter: View {
    let levels: Levels
    static func heights(_ samples: [Float]) -> [CGFloat] {
        // 45 ms per sample. Keep a short history so even a syllable is visible.
        let peaks = Array(samples.suffix(5))
        return (0..<5).map { i in
            let index = i + peaks.count - 5
            let peak = index >= 0 ? CGFloat(peaks[index]) : 0
            let strength = min(1, sqrt(max(0, peak - 0.003) * 4))
            return 3 + strength * (12 - 2 * CGFloat(abs(i - 2)))
        }
    }
    var body: some View {
        let bars = Self.heights(levels.samples)
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                Capsule().fill(Color(red: 1, green: 0.47, blue: 0.38))
                    .frame(width: 2.5, height: bars[i])
            }
        }
        .animation(.easeOut(duration: 0.065), value: bars)
        .accessibilityElement(children: .ignore).accessibilityLabel("Listening")
    }
}
