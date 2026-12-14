import Carbon.HIToolbox
import Foundation
import Synchronization

/// Names for virtual key codes. Special keys (arrows, F-keys, Return…) have fixed symbols; character keys
/// are named by the current keyboard layout when possible (so a French AZERTY user sees "A" on the key
/// that types A), falling back to the US layout.
public struct KeyNames: Sendable {
    private let characters: [UInt16: String]

    public init(characters: [UInt16: String]) { self.characters = characters }

    public func name(for keyCode: UInt16) -> String {
        if let special = Self.special[keyCode] { return special }
        if let c = characters[keyCode] { return c }
        if let c = Self.ansiCharacters[keyCode] { return c }
        return "Key \(keyCode)"
    }

    /// US (ANSI) layout names: stable, used in the JSON file and in tests.
    public static let ansi = KeyNames(characters: ansiCharacters)

    private static let cache = Mutex<KeyNames?>(nil)

    /// Names from the keyboard layout selected right now (cached; call `refreshCurrent()` when it changes).
    public static var current: KeyNames {
        cache.withLock { cached in
            if let cached { return cached }
            let fresh = KeyNames(characters: layoutCharacters())
            cached = fresh
            return fresh
        }
    }

    public static func refreshCurrent() { cache.withLock { $0 = nil } }

    // MARK: - Tables

    /// The Escape key, which cancels recording.
    public static let escape: UInt16 = KeyCode.escape

    public static let modifierKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    static let special: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦", 76: "⌤", 71: "⌧", 114: "Help",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17",
        79: "F18", 80: "F19", 90: "F20",
        65: "Keypad .", 67: "Keypad *", 69: "Keypad +", 75: "Keypad /", 78: "Keypad -", 81: "Keypad =",
        82: "Keypad 0", 83: "Keypad 1", 84: "Keypad 2", 85: "Keypad 3", 86: "Keypad 4", 87: "Keypad 5",
        88: "Keypad 6", 89: "Keypad 7", 91: "Keypad 8", 92: "Keypad 9",
        54: "Right ⌘", 55: "⌘", 56: "⇧", 57: "⇪", 58: "⌥", 59: "⌃", 60: "Right ⇧", 61: "Right ⌥", 62: "Right ⌃", 63: "fn",
    ]

    static let ansiCharacters: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 10: "§", 11: "B",
        12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[",
        34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
        46: "M", 47: ".", 50: "`",
    ]

    /// Keys that produce text: every character key plus Space, Return, Tab, Delete and the keypad digits.
    static let typingKeyCodes: Set<UInt16> = Set(ansiCharacters.keys).union([36, 48, 49, 51, 76])
        .union([65, 67, 69, 75, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92])

    /// Asks the current keyboard layout which character each character key types (no modifiers).
    private static func layoutCharacters() -> [UInt16: String] {
        guard let layout = KeyboardLayout.current() else { return [:] }
        var result: [UInt16: String] = [:]
        for keyCode in ansiCharacters.keys {
            let s = (layout.text(for: keyCode, modifiers: []) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { result[keyCode] = s.uppercased() }
        }
        return result
    }
}

/// A snapshot of the keyboard layout's key → character table. Taking the snapshot must happen on the main
/// thread (Text Input Sources are main-thread-only); translating with it is safe on any thread, which the
/// event tap needs to give the events it posts the text they type.
public struct KeyboardLayout: Sendable {
    private let data: Data

    /// The layout selected right now. Call on the main thread.
    public static func current() -> KeyboardLayout? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return KeyboardLayout(data: Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data)
    }

    /// The text `keyCode` types with `modifiers` held (no dead-key composition), or nil if none.
    public func text(for keyCode: UInt16, modifiers: Modifiers) -> String? {
        var carbon: UInt32 = 0
        if modifiers.contains(.command) { carbon |= UInt32(cmdKey) }
        if modifiers.contains(.shift) { carbon |= UInt32(shiftKey) }
        if modifiers.contains(.option) { carbon |= UInt32(optionKey) }
        if modifiers.contains(.control) { carbon |= UInt32(controlKey) }
        return data.withUnsafeBytes { buffer -> String? in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeys: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 8)
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDown), (carbon >> 8) & 0xFF, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: chars, count: length)
        }
    }
}

/// macOS virtual key codes (key positions, ANSI layout names) used by name in code.
public enum KeyCode {
    public static let a: UInt16 = 0, s: UInt16 = 1, d: UInt16 = 2, f: UInt16 = 3, g: UInt16 = 5, c: UInt16 = 8
    public static let e: UInt16 = 14, t: UInt16 = 17, u: UInt16 = 32, i: UInt16 = 34, j: UInt16 = 38, k: UInt16 = 40
    public static let one: UInt16 = 18, two: UInt16 = 19, three: UInt16 = 20, four: UInt16 = 21, five: UInt16 = 23
    public static let six: UInt16 = 22, seven: UInt16 = 26, eight: UInt16 = 28, nine: UInt16 = 25, zero: UInt16 = 29
    public static let returnKey: UInt16 = 36, delete: UInt16 = 51, escape: UInt16 = 53
    public static let leftArrow: UInt16 = 123, rightArrow: UInt16 = 124, downArrow: UInt16 = 125, upArrow: UInt16 = 126
    public static let f1: UInt16 = 122, f2: UInt16 = 120, f3: UInt16 = 99, f4: UInt16 = 118, f5: UInt16 = 96
    public static let f6: UInt16 = 97, f7: UInt16 = 98, f8: UInt16 = 100, f9: UInt16 = 101, f10: UInt16 = 109
}
