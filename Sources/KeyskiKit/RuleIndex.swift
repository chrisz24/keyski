import Foundation

/// A lookup table built from the rules: which action a key combo has in a given frontmost app.
///
/// Priority, highest first:
/// 1. An enabled app-specific rule that names the frontmost app.
/// 2. An enabled all-apps rule that doesn't exclude the frontmost app.
/// Within one level the rule higher in the list wins. Disabled and half-recorded rules are ignored, and a
/// paused document matches nothing.
public struct RuleIndex: Sendable, Equatable {
    struct Global: Sendable, Equatable {
        var action: RuleAction
        var except: Set<String>
    }

    private var perApp: [String: [KeyCombo: RuleAction]] = [:]
    private var global: [KeyCombo: [Global]] = [:]

    public static let empty = RuleIndex()

    public init() {}

    public init(_ document: KeyskiDocument) {
        self.init(rules: document.isPaused ? [] : document.rules)
    }

    public init(rules: [Rule]) {
        for rule in rules where rule.isEnabled && rule.isComplete {
            guard let trigger = rule.trigger, let action = rule.action else { continue }
            switch rule.scope {
            case .apps(let ids):
                for id in ids where perApp[id]?[trigger] == nil {
                    perApp[id, default: [:]][trigger] = action
                }
            case .allApps(let except):
                global[trigger, default: []].append(Global(action: action, except: Set(except)))
            }
        }
    }

    public var isEmpty: Bool { perApp.isEmpty && global.isEmpty }

    /// Whether the answer for `combo` can depend on which app is in front (an app-specific rule uses it, or
    /// an all-apps rule has exceptions). When it can't, the engine skips working out the exact app.
    public func dependsOnApp(_ combo: KeyCombo) -> Bool {
        if global[combo]?.contains(where: { !$0.except.isEmpty }) == true { return true }
        return perApp.values.contains { $0[combo] != nil }
    }

    /// The action for `combo` while `bundleID` is frontmost, or nil to let the key through untouched.
    public func action(for combo: KeyCombo, in bundleID: String?) -> RuleAction? {
        if let bundleID, let action = perApp[bundleID]?[combo] { return action }
        guard let candidates = global[combo] else { return nil }
        return candidates.first { entry in bundleID.map { !entry.except.contains($0) } ?? true }?.action
    }
}

/// Installed web apps of Chromium browsers (Chrome, Edge, Brave… "Install page as app") have their own
/// bundle ID, like `com.google.Chrome.app.<id>`, and own their windows, but macOS reports the browser as
/// the frontmost app while one is in use. The owner of the front window tells them apart.
public enum WebApps {
    public static let hosts: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev",
        "com.brave.Browser", "com.vivaldi.Vivaldi", "org.chromium.Chromium", "com.operasoftware.Opera",
    ]

    /// The app whose rules apply: the web app when the browser is frontmost and the front window is one of
    /// its web apps, otherwise the frontmost app.
    public static func effectiveApp(frontmost: String?, frontWindowOwner: String?) -> String? {
        guard let frontmost, hosts.contains(frontmost), let owner = frontWindowOwner,
              owner.hasPrefix(frontmost + ".app.") else { return frontmost }
        return owner
    }
}

/// Facts about a rule the UI shows next to it.
public struct RuleNotes: Equatable, Sendable {
    /// Another rule higher in the same list has the same trigger everywhere this one applies, so this one never runs.
    public var shadowedBy: UUID?
    /// Apps where an app-specific rule replaces this all-apps rule.
    public var overriddenIn: [String] = []
    /// Apps where this app-specific rule replaces an all-apps rule.
    public var overrides: Bool = false

    public init(shadowedBy: UUID? = nil, overriddenIn: [String] = [], overrides: Bool = false) {
        self.shadowedBy = shadowedBy
        self.overriddenIn = overriddenIn
        self.overrides = overrides
    }

    public static func compute(for rules: [Rule]) -> [UUID: RuleNotes] {
        let live = rules.filter { $0.isEnabled && $0.trigger != nil && $0.action != nil }
        var notes: [UUID: RuleNotes] = [:]
        for (i, rule) in live.enumerated() {
            guard let trigger = rule.trigger else { continue }
            let earlier = live[..<i].filter { $0.trigger == trigger }
            var note = RuleNotes()
            switch rule.scope {
            case .apps(let ids):
                // Shadowed when every app it names already has an earlier app rule for this trigger.
                let covered = ids.allSatisfy { id in earlier.contains { $0.scope.isAppSpecific(containing: id) } }
                if !ids.isEmpty, covered {
                    note.shadowedBy = earlier.first { e in ids.contains { e.scope.isAppSpecific(containing: $0) } }?.id
                }
                note.overrides = live.contains { $0.trigger == trigger && $0.scope.isAllApps && ids.contains(where: $0.scope.includes) }
            case .allApps(let except):
                note.shadowedBy = earlier.first { e in
                    if case .allApps(let earlierExcept) = e.scope { return Set(earlierExcept).isSubset(of: Set(except)) }
                    return false
                }?.id
                let overriding = live.filter { $0.trigger == trigger && !$0.scope.isAllApps }.flatMap(\.scope.bundleIDs)
                var seen = Set<String>()
                note.overriddenIn = overriding.filter { !except.contains($0) && seen.insert($0).inserted }
            }
            if note != RuleNotes() { notes[rule.id] = note }
        }
        return notes
    }
}

extension RuleScope {
    func isAppSpecific(containing bundleID: String) -> Bool {
        if case .apps(let ids) = self { return ids.contains(bundleID) }
        return false
    }
}
