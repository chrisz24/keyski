import Foundation

/// What a trigger turns into. In JSON: `{"keyCode": 40, "modifiers": ["command"]}`, `"disable"` or
/// `{"window": "leftHalf"}`.
public enum RuleAction: Hashable, Sendable, Codable {
    /// Send this key combo instead.
    case remap(KeyCombo)
    /// Swallow the trigger: the shortcut does nothing (e.g. turn off ⌘Q in one app).
    case disable
    /// Move or resize the frontmost window.
    case window(WindowAction)
    /// Exact, localized titles from the top menu down to its command.
    case menu([String])

    public var menuPath: [String]? {
        if case .menu(let path) = self { return path }
        return nil
    }

    private struct MenuKey: Codable { var menu: [String] }

    public var windowAction: WindowAction? {
        if case .window(let action) = self { return action }
        return nil
    }

    private struct WindowKey: Codable { var window: WindowAction }
    private struct WindowName: Decodable { var window: String }

    /// An action word or window name this build doesn't know throws `KeyskiDocumentError.unknownContent`, not a
    /// decoding error: it most likely comes from a newer Keyski, so the file is left alone rather than set aside.
    public init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if let word = try? single.decode(String.self) {
            guard word == "disable" else { throw KeyskiDocumentError.unknownContent("action \"\(word)\"") }
            self = .disable
        } else if let item = try? single.decode(MenuKey.self) {
            self = .menu(item.menu)
        } else if let window = try? single.decode(WindowName.self) {
            guard let action = WindowAction(rawValue: window.window) else {
                throw KeyskiDocumentError.unknownContent("window action \"\(window.window)\"")
            }
            self = .window(action)
        } else {
            self = .remap(try single.decode(KeyCombo.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var single = encoder.singleValueContainer()
        switch self {
        case .remap(let combo): try single.encode(combo)
        case .menu(let path): try single.encode(MenuKey(menu: path))
        case .disable: try single.encode("disable")
        case .window(let action): try single.encode(WindowKey(window: action))
        }
    }
}

/// Where a rule applies. App-specific rules win over all-apps rules with the same trigger.
/// In JSON: `{"allApps": true, "except": ["com.apple.finder"]}` or `{"apps": ["com.apple.Safari"]}`.
public enum RuleScope: Hashable, Sendable, Codable {
    /// Every app, except the listed bundle IDs.
    case allApps(except: [String])
    /// Only while one of these apps (by bundle ID) is frontmost.
    case apps(bundleIDs: [String])

    public static let everywhere = RuleScope.allApps(except: [])

    private enum CodingKeys: String, CodingKey { case allApps, except, apps }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let apps = try c.decodeIfPresent([String].self, forKey: .apps) {
            self = .apps(bundleIDs: apps)
        } else {
            self = .allApps(except: try c.decodeIfPresent([String].self, forKey: .except) ?? [])
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .allApps(let except):
            try c.encode(true, forKey: .allApps)
            try c.encode(except, forKey: .except)
        case .apps(let ids):
            try c.encode(ids, forKey: .apps)
        }
    }

    public var isAllApps: Bool {
        if case .allApps = self { return true }
        return false
    }

    /// Whether the rule is in effect while `bundleID` is the frontmost app (nil: unknown app).
    public func includes(_ bundleID: String?) -> Bool {
        switch self {
        case .allApps(let except): return bundleID.map { !except.contains($0) } ?? true
        case .apps(let ids): return bundleID.map { ids.contains($0) } ?? false
        }
    }

    /// Every bundle ID the scope names (the apps it targets, or the apps it excludes).
    public var bundleIDs: [String] {
        switch self {
        case .allApps(let except): return except
        case .apps(let ids): return ids
        }
    }
}

public struct Rule: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var trigger: KeyCombo?
    public var action: RuleAction?
    public var scope: RuleScope
    public var isEnabled: Bool
    /// Optional note shown under the shortcut ("Close tab like Chrome").
    public var note: String

    public init(id: UUID = UUID(), trigger: KeyCombo? = nil, action: RuleAction? = nil,
                scope: RuleScope = .everywhere, isEnabled: Bool = true, note: String = "") {
        self.id = id
        self.trigger = trigger
        self.action = action
        self.scope = scope
        self.isEnabled = isEnabled
        self.note = note
    }

    /// A rule takes part in matching only once both sides are recorded, and it isn't a no-op.
    public var isComplete: Bool {
        guard let trigger, let action else { return false }
        if case .menu(let path) = action {
            return !scope.isAllApps && !scope.bundleIDs.isEmpty && (2...12).contains(path.count)
                && path.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        return action != .remap(trigger)
    }

    private enum CodingKeys: String, CodingKey { case id, trigger, action, scope, isEnabled, note }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        trigger = try c.decodeIfPresent(KeyCombo.self, forKey: .trigger)
        action = try c.decodeIfPresent(RuleAction.self, forKey: .action)
        scope = try c.decodeIfPresent(RuleScope.self, forKey: .scope) ?? .everywhere
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}

/// Everything Keyski saves: the rules, the global pause and the display names of the apps in the sidebar.
public struct KeyskiDocument: Hashable, Sendable, Codable {
    /// The rules-file format. Bump it whenever a field, action word, `WindowAction`, `SnapZone` or modifier name
    /// (`Modifiers.names`) is added, so an older
    /// Keyski refuses to save over the file instead of misreading it. Format 1 is frozen by
    /// `Tests/KeyskiKitTests/Fixtures/rules-v1.json`.
    public static let currentVersion = 2

    // Keep non-menu documents compatible with older Macs, including after a sync merge.
    public var version: Int { rules.contains { $0.action?.menuPath != nil } ? Self.currentVersion : 1 }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(isPaused, forKey: .isPaused)
        try c.encode(rules, forKey: .rules)
        try c.encode(apps, forKey: .apps)
        try c.encode(snapping, forKey: .snapping)
    }
    public var isPaused: Bool
    public var rules: [Rule]
    /// Apps shown in the sidebar, bundle ID → display name (kept so an uninstalled app still has a name).
    public var apps: [String: String]
    /// Dragging windows to the screen's edges and corners.
    public var snapping: SnapSettings

    public init(isPaused: Bool = false, rules: [Rule] = [], apps: [String: String] = [:], snapping: SnapSettings = SnapSettings()) {
        self.isPaused = isPaused
        self.rules = rules
        self.apps = apps
        self.snapping = snapping
    }

    private enum CodingKeys: String, CodingKey { case version, isPaused, rules, apps, snapping }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        guard version <= Self.currentVersion else { throw KeyskiDocumentError.newerVersion(version) }
        isPaused = try c.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false
        rules = try c.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        apps = try c.decodeIfPresent([String: String].self, forKey: .apps) ?? [:]
        snapping = try c.decodeIfPresent(SnapSettings.self, forKey: .snapping) ?? SnapSettings()
        normalize()
    }

    /// Cleans up what a hand-edited or merged file can contain: rules sharing an ID get fresh ones (the UI
    /// tells rules apart by ID), modifier keys on their own are dropped as triggers or targets (they can't be
    /// recorded), and repeated bundle IDs in a scope are removed.
    public mutating func normalize() {
        var seen = Set<UUID>()
        for i in rules.indices {
            if !seen.insert(rules[i].id).inserted { rules[i].id = UUID(); seen.insert(rules[i].id) }
            if rules[i].trigger?.isModifierKey == true { rules[i].trigger = nil }
            if case .remap(let target) = rules[i].action, target.isModifierKey { rules[i].action = nil }
            switch rules[i].scope {
            case .apps(let ids): rules[i].scope = .apps(bundleIDs: ids.uniqued())
            case .allApps(let except): rules[i].scope = .allApps(except: except.uniqued())
            }
        }
        apps = apps.filter { !$0.key.isEmpty }
    }

    /// Rules shown under one app in the sidebar (app-specific rules that name it).
    public func rules(forApp bundleID: String) -> [Rule] {
        rules.filter { if case .apps(let ids) = $0.scope { ids.contains(bundleID) } else { false } }
    }

    public var allAppsRules: [Rule] { rules.filter(\.scope.isAllApps) }

    /// Rules that move windows, in any scope (the Windows page lists them).
    public var windowRules: [Rule] { rules.filter { $0.action?.windowAction != nil } }

    /// Adds the recommended window shortcuts whose keys no all-apps rule uses yet. Returns how many it added.
    @discardableResult
    public mutating func addRecommendedWindowShortcuts() -> Int {
        let taken = Set(rules.filter(\.scope.isAllApps).compactMap(\.trigger))
        let new = RecommendedWindowShortcuts.all.filter { !taken.contains($0.0) }
        rules += new.map { Rule(trigger: $0.0, action: .window($0.1)) }
        return new.count
    }

    /// Adds `other`'s rules and apps; rules already present (same trigger, action and scope) are skipped.
    /// A rule whose ID is already taken gets a fresh one.
    public func merging(_ other: KeyskiDocument) -> KeyskiDocument {
        var result = self
        for rule in other.rules {
            let duplicate = result.rules.contains { $0.trigger == rule.trigger && $0.action == rule.action && $0.scope == rule.scope }
            guard !duplicate else { continue }
            var copy = rule
            if result.rules.contains(where: { $0.id == copy.id }) { copy.id = UUID() }
            result.rules.append(copy)
        }
        result.apps.merge(other.apps) { mine, _ in mine }
        return result
    }
}

public enum KeyskiDocumentError: Error, LocalizedError, Equatable {
    case newerVersion(Int)
    /// Something this build doesn't know, such as a window action added by a later Keyski.
    case unknownContent(String)

    public var errorDescription: String? {
        switch self {
        case .newerVersion(let v): "These rules were saved by a newer version of Keyski (format \(v)). Update Keyski to open them."
        case .unknownContent(let what): "These rules use a \(what) this version of Keyski doesn't know, probably from a newer Keyski. Update Keyski to open them."
        }
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
