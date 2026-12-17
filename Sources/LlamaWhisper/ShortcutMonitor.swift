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
