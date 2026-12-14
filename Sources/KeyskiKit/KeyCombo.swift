import Foundation

/// The four modifiers a shortcut can use. Raw values are the matching `CGEventFlags` bits, so converting
/// to and from event flags is a mask. Caps Lock and Fn are ignored when matching (Fn is set by macOS on
/// arrows and F-keys on its own, so including it would make shortcuts fail unpredictably).
public struct Modifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue & 0x001E_0000 }

    public static let shift = Modifiers(rawValue: 0x0002_0000)
    public static let control = Modifiers(rawValue: 0x0004_0000)
    public static let option = Modifiers(rawValue: 0x0008_0000)
    public static let command = Modifiers(rawValue: 0x0010_0000)
    public static let all = Modifiers(rawValue: 0x001E_0000)

    /// Keeps only the modifier bits of a raw `CGEventFlags` / `NSEvent.ModifierFlags` value.
    public init(eventFlags: UInt64) { self.init(rawValue: eventFlags) }

    /// Apple's display order: ⌃ ⌥ ⇧ ⌘.
    static let ordered: [(Modifiers, String, String)] = [
        (.control, "⌃", "control"), (.option, "⌥", "option"), (.shift, "⇧", "shift"), (.command, "⌘", "command"),
    ]

    public var symbols: [String] { Self.ordered.filter { contains($0.0) }.map(\.1) }
    var names: [String] { Self.ordered.filter { contains($0.0) }.map(\.2) }

    init(names: [String]) throws {
        var m = Modifiers()
        for name in names {
            guard let entry = Self.ordered.first(where: { $0.2 == name }) else {
                // Most likely a modifier a newer Keyski added: leave the file alone rather than set it aside.
                throw KeyskiDocumentError.unknownContent("modifier \"\(name)\"")
            }
            m.insert(entry.0)
        }
        self = m
    }
}

/// A physical key plus the modifiers held with it. `keyCode` is the macOS virtual key code, which names a
/// key position (not a character), so a rule keeps working when the keyboard layout changes.
public struct KeyCombo: Hashable, Sendable, Codable, CustomStringConvertible {
    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers = []) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Modifier keys on their own (⌘, ⇧, Caps Lock, Fn…) can't be a trigger or an action in v1.
    public var isModifierKey: Bool { KeyNames.modifierKeyCodes.contains(keyCode) }

    /// True when the combo is something people type as text (a letter, digit, punctuation, space, return…
    /// with at most Shift). Remapping it changes ordinary typing, which the UI warns about.
    public var isPlainTyping: Bool {
        modifiers.subtracting(.shift).isEmpty && KeyNames.typingKeyCodes.contains(keyCode)
    }

    /// Modifier symbols followed by the key name, e.g. ["⌘", "⇧", "K"]. Uses the current keyboard layout
    /// for character keys when one is available.
    public func parts(using names: KeyNames = .current) -> [String] {
        modifiers.symbols + [names.name(for: keyCode)]
    }

    public var description: String { parts(using: .ansi).joined() }

    private enum CodingKeys: String, CodingKey { case keyCode, modifiers, display }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try c.decode(UInt16.self, forKey: .keyCode)
        modifiers = try Modifiers(names: c.decodeIfPresent([String].self, forKey: .modifiers) ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(keyCode, forKey: .keyCode)
        try c.encode(modifiers.names, forKey: .modifiers)
        // Human-readable only (US layout); ignored when reading, so editing it by hand changes nothing.
        try c.encode(description, forKey: .display)
    }
}
