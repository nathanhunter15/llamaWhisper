import AppKit
import SwiftUI

@MainActor
final class DictationHUD {
    nonisolated static let size = CGSize(width: 34, height: 22)
    private var panel: NSPanel?
    private var anchor: CGRect?
    private var closing: Task<Void, Never>?

    static func frame(beside anchor: CGRect, size: CGSize, visible: CGRect) -> CGRect {
        let bounds = visible.insetBy(dx: 5, dy: 5)
        let right = anchor.maxX + 9
        let left = anchor.minX - 9 - size.width
        var x = right
        var y = anchor.midY - size.height / 2
        if right + size.width > bounds.maxX {
            if left >= bounds.minX { x = left }
            else {
                x = anchor.maxX - size.width
                y = anchor.minY - 6 - size.height
                if y < bounds.minY { y = anchor.maxY + 6 }
            }
        }
        return CGRect(x: max(bounds.minX, min(x, bounds.maxX - size.width)).rounded(),
                      y: max(bounds.minY, min(y, bounds.maxY - size.height)).rounded(),
                      width: size.width, height: size.height)
    }

    private func present<V: View>(_ view: V, size: CGSize = DictationHUD.size) {
        closing?.cancel()
        let mouse = NSEvent.mouseLocation
        let near = anchor ?? CGRect(x: mouse.x, y: mouse.y - 12, width: 6, height: 1)
        let center = CGPoint(x: near.midX, y: near.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
                ?? NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let rect = Self.frame(beside: near, size: size, visible: screen.visibleFrame)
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
        anchor = rect ?? CGRect(origin: NSEvent.mouseLocation, size: .zero).offsetBy(dx: 6, dy: -12)
        present(HUDMeter(levels: levels))
    }
    func processing() {
        present(ProgressView().controlSize(.mini).colorScheme(.dark).accessibilityLabel("Transcribing"))
    }
    func close() {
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
