import AppKit
import ApplicationServices
import LlamaCore

@MainActor
final class ShortcutMonitor {
    private var tokens: [Any] = []
    private var state = ShortcutState()
    func configure(key: DictationKey, hold: Bool, handler: @escaping (ShortcutState.Action) -> Void) {
        tokens.forEach { NSEvent.removeMonitor($0) }
        tokens.removeAll()
        state = ShortcutState()
        guard let code = key.code else { return }
        let flag: NSEvent.ModifierFlags = key == .fn ? .function : key == .control ? .control : .option
        let listen: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            let result: ShortcutState.Action?
            if event.type == .flagsChanged && event.keyCode == code {
                let other: NSEvent.ModifierFlags = [.command, .shift, .option, .control, .function]
                result = self.state.modifier(pressed: event.modifierFlags.contains(flag), hold: hold,
                    hasOtherModifiers: !event.modifierFlags.intersection(other.subtracting(flag)).isEmpty)
            } else {
                result = self.state.otherKey(escape: event.keyCode == 53, hold: hold)
            }
            if let result { handler(result) }
        }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let token = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: listen) { tokens.append(token) }
        if let token = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in listen(event); return event }) {
            tokens.append(token)
        }
    }

    static var access: Bool { AXIsProcessTrusted() }
    static func requestAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

@MainActor
struct PasteTarget {
    let pid: pid_t
    private let focus: AXUIElement?
    init?() {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        pid = front.processIdentifier
        focus = Self.focused(pid)
    }
    private static func focused(_ pid: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &result) == .success,
              let element = result, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        return (element as! AXUIElement)
    }
    static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    // Never reactivate an app that has lost focus or type into a different field.
    func paste(_ text: String) -> Bool {
        guard AXIsProcessTrusted(), pid == NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let focus, let current = Self.focused(pid), CFEqual(focus, current) else { return false }
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(current, kAXSubroleAttribute as CFString, &subrole)
        if subrole as? String == kAXSecureTextFieldSubrole { return false }
        var writable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(current, kAXSelectedTextAttribute as CFString, &writable) == .success,
           writable.boolValue, AXUIElementSetAttributeValue(current, kAXSelectedTextAttribute as CFString, text as CFString) == .success {
            return true
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false) else { return false }
        let board = NSPasteboard.general
        let original = board.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        Self.copy(text)
        let generation = board.changeCount
        down.flags = .maskCommand; up.flags = .maskCommand
        down.postToPid(pid); up.postToPid(pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            guard board.changeCount == generation else { return }
            board.clearContents()
            let restored = original.map { fields in
                let item = NSPasteboardItem()
                for (type, data) in fields { item.setData(data, forType: type) }
                return item
            }
            if !restored.isEmpty { board.writeObjects(restored) }
        }
        return true
    }
}
