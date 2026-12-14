import Foundation

/// One keyboard event, reduced to what matching needs.
public struct KeyEvent: Equatable, Sendable {
    public enum Phase: Sendable { case down, up }
    public var phase: Phase
    public var keyCode: UInt16
    public var modifiers: Modifiers
    public var isRepeat: Bool

    public init(_ phase: Phase, keyCode: UInt16, modifiers: Modifiers = [], isRepeat: Bool = false) {
        self.phase = phase
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isRepeat = isRepeat
    }
}

/// What the event tap should do with an event.
public enum RemapDecision: Equatable, Sendable {
    /// Let the original event through untouched.
    case passThrough
    /// Drop it.
    case swallow
    /// Drop it and post this event instead.
    case post(KeyEvent)
    /// Drop it and move the frontmost window (only on the first key-down, not on repeats).
    case window(WindowAction)
    case menu([String])
}

/// The remapping state machine the event tap runs. Pure (no CoreGraphics), so it's tested directly.
///
/// The decision for a key is made on its first key-down and remembered until its key-up, keyed by the
/// physical key. That way auto-repeat keeps sending the mapped key, and the key-up always matches the
/// key-down that was sent, even if the modifiers were released first, the frontmost app changed, the rules
/// were edited or remapping was paused while the key was held. Without this an app could see a mapped
/// key go down and never come up (a stuck key).
public struct Remapper: Sendable {
    public var index: RuleIndex
    /// Physical key code → what its current press was turned into.
    public private(set) var held: [UInt16: RuleAction] = [:]

    public init(index: RuleIndex = .empty) { self.index = index }

    /// `alternate` is another reading of the same key press (a remote-desktop app may send ⇧⌥4 as F4):
    /// it's used when the event's own combo has no rule.
    public mutating func handle(_ event: KeyEvent, frontmostApp: String?, alternate: KeyCombo? = nil) -> RemapDecision {
        switch event.phase {
        case .down:
            if event.isRepeat {
                guard let action = held[event.keyCode] else { return .passThrough }
                return decision(for: action, event)
            }
            let combo = KeyCombo(keyCode: event.keyCode, modifiers: event.modifiers)
            guard let action = index.action(for: combo, in: frontmostApp)
                    ?? alternate.flatMap({ index.action(for: $0, in: frontmostApp) }) else {
                held[event.keyCode] = nil
                return .passThrough
            }
            held[event.keyCode] = action
            return decision(for: action, event)
        case .up:
            guard let action = held.removeValue(forKey: event.keyCode) else { return .passThrough }
            return decision(for: action, event)
        }
    }

    private func decision(for action: RuleAction, _ event: KeyEvent) -> RemapDecision {
        switch action {
        case .disable:
            return .swallow
        case .menu(let path):
            return event.phase == .down && !event.isRepeat ? .menu(path) : .swallow
        case .window(let action):
            return event.phase == .down && !event.isRepeat ? .window(action) : .swallow
        case .remap(let target):
            return .post(KeyEvent(event.phase, keyCode: target.keyCode, modifiers: target.modifiers, isRepeat: event.isRepeat))
        }
    }
}
