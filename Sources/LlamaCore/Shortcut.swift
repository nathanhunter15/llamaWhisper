import Foundation

public enum DictationKey: String, CaseIterable, Identifiable, Sendable {
    case off, fn, option, control
    public var id: Self { self }
    public var label: String {
        switch self {
        case .off: return "Off"
        case .fn: return "Fn (Globe)"
        case .option: return "Right Option"
        case .control: return "Right Control"
        }
    }
    public var code: UInt16? {
        switch self {
        case .off: return nil
        case .fn: return 63
        case .option: return 61
        case .control: return 62
        }
    }
}

/// A full tap toggles recording. Fn combinations (for example Fn + Left) should
/// leave toggle mode alone. Press-and-hold mode starts on the down edge.
public struct ShortcutState {
    public enum Action: Equatable { case toggle, start, stop, cancel }
    var down = false
    var combined = false
    public init() {}
    public mutating func modifier(pressed: Bool, hold: Bool, hasOtherModifiers: Bool) -> Action? {
        guard down != pressed else { return nil }
        down = pressed
        if pressed {
            combined = hasOtherModifiers
            return hold && !combined ? .start : nil
        }
        defer { combined = false }
        if combined { return nil }
        return hold ? .stop : .toggle
    }
    public mutating func otherKey(escape: Bool, hold: Bool) -> Action? {
        if escape {
            combined = true
            return .cancel
        }
        if down && !hold { combined = true }
        return nil
    }
}
