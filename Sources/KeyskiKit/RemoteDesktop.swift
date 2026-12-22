import Foundation

/// Remote-desktop apps type on the Mac by posting key events from a helper process. Keyski can tell which
/// service sent a key (from the event's source process) and adjust how it treats it.
public enum RemoteService: String, CaseIterable, Identifiable, Hashable, Sendable {
    case jumpDesktop, screenSharing, chromeRemoteDesktop

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .jumpDesktop: "Jump Desktop"
        case .screenSharing: "Screen Sharing"
        case .chromeRemoteDesktop: "Chrome Remote Desktop"
        }
    }

    public var summary: String {
        switch self {
        case .jumpDesktop: "Keys typed in a Jump Desktop session, through Jump Desktop Connect on this Mac."
        case .screenSharing: "macOS Screen Sharing and the apps that use it, such as Screens and other VNC viewers."
        case .chromeRemoteDesktop: "Keys typed in a Chrome Remote Desktop session."
        }
    }

    /// The Mac-side helper's bundle ID, for its icon and to say whether it's installed.
    public var helperBundleID: String {
        switch self {
        case .jumpDesktop: "com.p5sys.jump.connect"
        case .screenSharing: "com.apple.ScreenSharing"
        case .chromeRemoteDesktop: "com.google.chromeremotedesktop.me2me-host"
        }
    }

    /// The changes Keyski can make for this service, in display order.
    public var changes: [RemoteChange] {
        switch self {
        case .jumpDesktop: [.jumpShiftOptionNumbers, .jumpControlOptionArrows, .leaveKeysAlone]
        case .screenSharing, .chromeRemoteDesktop: [.leaveKeysAlone]
        }
    }

    /// Which service a key-posting process belongs to, from its executable path.
    public static func service(forExecutablePath path: String) -> RemoteService? {
        if path.contains("/Jump Desktop Connect.app/") { return .jumpDesktop }
        if path.contains("/RemoteManagement/screensharingd.bundle/") || path.contains("/RemoteManagement/ScreensharingAgent.bundle/") {
            return .screenSharing
        }
        if path.contains("ChromeRemoteDesktopHost.app/") || path.contains("remoting_me2me_host") { return .chromeRemoteDesktop }
        return nil
    }
}

/// One adjustment for keys from a remote-desktop service.
public enum RemoteChange: String, CaseIterable, Identifiable, Hashable, Sendable {
    /// Jump's iPhone/iPad apps send ⇧⌥1…0 as F1…F10.
    case jumpShiftOptionNumbers
    /// Jump’s Mac profile can send ⌃⌥←/→ as ⌃←/→ to switch Spaces.
    case jumpControlOptionArrows
    /// Let keys from the service through untouched, ignoring every shortcut.
    case leaveKeysAlone

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .jumpShiftOptionNumbers: "Read ⇧⌥ + number as typed"
        case .jumpControlOptionArrows: "Read ⌃← and ⌃→ as ⌃⌥← and ⌃⌥→"
        case .leaveKeysAlone: "Don't remap keys from this service"
        }
    }

    /// For the service list: what's in effect, in a few words.
    public var shortTitle: String {
        switch self {
        case .jumpShiftOptionNumbers: "⇧⌥ + number fix"
        case .jumpControlOptionArrows: "⌃⌥ arrow fix"
        case .leaveKeysAlone: "keys left alone"
        }
    }

    public var details: String {
        switch self {
        case .jumpShiftOptionNumbers:
            "Jump's iPhone and iPad apps send ⇧⌥1 … ⇧⌥0 as F1 … F10, because those keyboards have no function keys. "
                + "With this on, a shortcut that uses ⇧⌥ + a number works from Jump, and recording one from Jump records what you pressed. "
                + "Keys that no shortcut uses still arrive as F-keys."
        case .jumpControlOptionArrows:
            "Jump on Mac can drop Option from Control–Option–Left and Right. Turn this on to use and record those shortcuts. "
                + "A matching Control–Arrow shortcut takes priority. Otherwise, pressing Control–Left or Right in Jump can also trigger "
                + "your Control–Option shortcut instead of switching Spaces."
        case .leaveKeysAlone:
            "Keys typed in a remote session reach apps exactly as sent, and none of your shortcuts apply to them. "
                + "Your shortcuts still work on this Mac's own keyboard."
        }
    }

    public var defaultOn: Bool {
        switch self {
        case .jumpShiftOptionNumbers: true
        case .jumpControlOptionArrows, .leaveKeysAlone: false
        }
    }

    /// Jump Desktop: the combo really pressed for an unmodified F1–F10, if it is one.
    public static func jumpOriginal(for combo: KeyCombo) -> KeyCombo? {
        guard combo.modifiers.isEmpty, let digit = fKeyToDigit[combo.keyCode] else { return nil }
        return KeyCombo(keyCode: digit, modifiers: [.shift, .option])
    }

    /// F1…F10 key codes → 1…0 key codes.
    static let fKeyToDigit: [UInt16: UInt16] = [
        KeyCode.f1: KeyCode.one, KeyCode.f2: KeyCode.two, KeyCode.f3: KeyCode.three, KeyCode.f4: KeyCode.four,
        KeyCode.f5: KeyCode.five, KeyCode.f6: KeyCode.six, KeyCode.f7: KeyCode.seven, KeyCode.f8: KeyCode.eight,
        KeyCode.f9: KeyCode.nine, KeyCode.f10: KeyCode.zero,
    ]
}

/// Which services and changes are on. Stored per Mac (a remote-desktop setup belongs to a machine), so
/// it isn't part of the synced rules file. Anything not stored uses its default: services on, each change
/// at its `defaultOn`.
public struct RemoteSettings: Codable, Hashable, Sendable {
    public var services: [String: Bool] = [:]
    /// "service.change" → on/off.
    public var changes: [String: Bool] = [:]

    public init() {}

    public func isOn(_ service: RemoteService) -> Bool { services[service.rawValue] ?? true }

    public func isOn(_ change: RemoteChange, for service: RemoteService) -> Bool {
        changes["\(service.rawValue).\(change.rawValue)"] ?? change.defaultOn
    }

    /// Whether a change is in effect: its service is on and the change itself is on. "Don't remap keys"
    /// overrides every other change, so while it's on the others aren't in effect.
    public func isActive(_ change: RemoteChange, for service: RemoteService) -> Bool {
        guard isOn(service), service.changes.contains(change), isOn(change, for: service) else { return false }
        return change == .leaveKeysAlone || !isOverridden(change, for: service)
    }

    /// Whether `change` is switched on but has no effect because "Don't remap keys" is on for its service.
    public func isOverridden(_ change: RemoteChange, for service: RemoteService) -> Bool {
        change != .leaveKeysAlone && isOn(service) && service.changes.contains(.leaveKeysAlone)
            && isOn(.leaveKeysAlone, for: service)
    }

    public mutating func set(_ service: RemoteService, on: Bool) { services[service.rawValue] = on }

    public mutating func set(_ change: RemoteChange, for service: RemoteService, on: Bool) {
        changes["\(service.rawValue).\(change.rawValue)"] = on
    }

    /// How a key from `service` should be read. `leaveAlone` true: let it through untouched, no rule applies.
    /// Otherwise `alternate` is another combo to try when the key's own combo has no rule (nil: none).
    public func treatment(of combo: KeyCombo, from service: RemoteService?) -> (leaveAlone: Bool, alternate: KeyCombo?) {
        guard let service else { return (false, nil) }
        if isActive(.leaveKeysAlone, for: service) { return (true, nil) }
        guard service == .jumpDesktop else { return (false, nil) }
        if combo.modifiers == .control,
           combo.keyCode == KeyCode.leftArrow || combo.keyCode == KeyCode.rightArrow,
           isActive(.jumpControlOptionArrows, for: service) {
            return (false, KeyCombo(keyCode: combo.keyCode, modifiers: [.control, .option]))
        }
        if combo.modifiers.isEmpty, isActive(.jumpShiftOptionNumbers, for: service) {
            return (false, RemoteChange.jumpOriginal(for: combo))
        }
        return (false, nil)
    }
}
