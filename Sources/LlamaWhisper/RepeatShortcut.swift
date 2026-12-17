import AppKit
import Carbon.HIToolbox

/// Register a single chord so the foreground app won't also act on it.
@MainActor
final class RepeatShortcut {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: (() -> Void)?
    private static let signature: OSType = 0x4c574850

    func bind(enabled: Bool, action: @escaping () -> Void) -> Bool {
        if let reference { UnregisterEventHotKey(reference); self.reference = nil }
        self.action = nil
        guard enabled else { return true }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                               nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard result == noErr, key.signature == 0x4c574850, key.id == 1 else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<RepeatShortcut>.fromOpaque(context).takeUnretainedValue()
                Task { @MainActor in owner.action?() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { return false }
        }
        let key = EventHotKeyID(signature: Self.signature, id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(cmdKey | controlKey | optionKey),
                                         key, GetApplicationEventTarget(), 0, &reference)
        guard status == noErr else { return false }
        self.action = action
        return true
    }

    deinit {
        if let reference { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }
}
