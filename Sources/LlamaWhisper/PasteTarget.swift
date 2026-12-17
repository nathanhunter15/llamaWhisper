import AppKit
import ApplicationServices
import Carbon.HIToolbox

// Accessibility uses global coordinates measured down from the primary display.
private extension AXUIElement {
    func value(_ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &result) == .success else { return nil }
        return result
    }

    func element(_ name: String) -> AXUIElement? {
        guard let item = value(name), CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
        return (item as! AXUIElement)
    }

    private func read<T>(_ item: CFTypeRef?, as type: AXValueType, into output: inout T) -> Bool {
        guard let item, CFGetTypeID(item) == AXValueGetTypeID() else { return false }
        let value = item as! AXValue
        guard AXValueGetType(value) == type else { return false }
        return withUnsafeMutablePointer(to: &output) { AXValueGetValue(value, type, $0) }
    }

    var cursorBounds: CGRect? {
        var selection = CFRange()
        guard read(value(kAXSelectedTextRangeAttribute), as: .cfRange, into: &selection),
              selection.location >= 0 else { return nil }
        selection.length = 0
        guard let range = AXValueCreate(.cfRange, &selection) else { return nil }
        var result: CFTypeRef?
        var rect = CGRect.zero
        guard AXUIElementCopyParameterizedAttributeValue(self, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                        range, &result) == .success,
              read(result, as: .cgRect, into: &rect), rect.height > 0, rect.height < 128 else { return nil }
        return rect
    }

    var fieldBounds: CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard read(value(kAXPositionAttribute), as: .cgPoint, into: &origin),
              read(value(kAXSizeAttribute), as: .cgSize, into: &size),
              size.width > 0, size.height > 0, size.height < 320 else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

@MainActor
struct PasteTarget {
    let pid: pid_t
    private let window: AXUIElement?
    private let field: AXUIElement?
    private let secure: Bool

    init?(prepareEditor: Bool = false) {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        pid = front.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        if prepareEditor && AXIsProcessTrusted(),
           let frameworks = front.bundleURL?.appendingPathComponent("Contents/Frameworks"),
           FileManager.default.fileExists(atPath: frameworks.appendingPathComponent("Electron Framework.framework").path) {
            // Ask Electron to expose its editable controls before looking for a caret.
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        let focusedWindow = app.element(kAXFocusedWindowAttribute)
        field = app.element(kAXFocusedUIElementAttribute) ?? focusedWindow?.element(kAXFocusedUIElementAttribute)
        if let field { AXUIElementSetMessagingTimeout(field, 0.12) }
        window = focusedWindow ?? field?.element(kAXWindowAttribute)
        secure = IsSecureEventInputEnabled() || field?.value(kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
    }

    var indicatorAnchor: NSRect? {
        guard !secure, let field, let top = NSScreen.screens.first?.frame.maxY,
              let rect = field.cursorBounds ?? field.fieldBounds else { return nil }
        return NSRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
    }

    static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    // Web editors sometimes expose only a window or create the AX field lazily.
    // Accept missing field data only when the same window is still in front.
    static func matches(sameApp: Bool, secure: Bool, sameWindow: Bool?, sameField: Bool?) -> Bool {
        guard sameApp, !secure, sameWindow != false, sameField != false else { return false }
        return sameField == true || sameWindow == true
    }

    private func stillFocused() -> Bool {
        guard let current = Self() else { return false }
        func same(_ old: AXUIElement?, _ new: AXUIElement?) -> Bool? {
            guard let old, let new else { return nil }
            return CFEqual(old, new)
        }
        return Self.matches(sameApp: current.pid == pid, secure: secure || current.secure,
                            sameWindow: same(window, current.window), sameField: same(field, current.field))
    }

    enum Result { case pasted, changedFocus, needsAccess, failed }

    func paste(_ text: String) -> Result {
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else { return .needsAccess }
        guard !secure, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return .changedFocus }
        // Use the editor's normal Paste action so web apps run their input handlers
        // and native apps preserve selection replacement and Undo.
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return .failed }
        down.flags = .maskCommand
        up.flags = .maskCommand
        // Reading promised clipboard types can take time. Recheck focus after
        // the snapshot, before putting the transcript on the system clipboard.
        let sent = Self.clipboard.withText(text, validate: stillFocused) {
            down.postToPid(pid)
            up.postToPid(pid)
            return true
        }
        return sent ? .pasted : .failed
    }

    private static let clipboard = PasteClipboard(board: .general)
}

@MainActor
final class PasteClipboard {
    private let board: NSPasteboard
    private var saved: [[(NSPasteboard.PasteboardType, Data)]] = []
    private var generation: Int?
    private var pending: Task<Void, Never>?

    init(board: NSPasteboard) { self.board = board }

    func withText(_ text: String, validate: () -> Bool = { true }, perform: () -> Bool) -> Bool {
        let before = board.changeCount
        if before != generation {
            saved = board.pasteboardItems?.map { item in
                item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
            } ?? []
        }
        guard validate(), board.changeCount == before else {
            if generation != board.changeCount { saved = [] }
            return false
        }
        pending?.cancel()
        board.clearContents()
        let written = board.setString(text, forType: .string)
        generation = board.changeCount
        guard written, perform() else { restore(); return false }
        pending = Task {
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            restore()
        }
        return true
    }

    func restore() {
        defer { saved = []; generation = nil }
        guard board.changeCount == generation else { return }
        let items = saved.map { fields in
            let item = NSPasteboardItem()
            for (type, data) in fields { item.setData(data, forType: type) }
            return item
        }
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }
}
