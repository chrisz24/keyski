import Foundation

/// Everything the event tap decides for one key event, without CoreGraphics, so it's tested directly:
/// recording a shortcut (and swallowing the recorded key's key-up), leaving a remote-desktop service's keys
/// alone, and otherwise the `Remapper`.
public struct TapPolicy: Sendable {
    public var remapper = Remapper()
    /// While true, the next key press is captured for a shortcut recorder instead of being remapped.
    public var isRecording = false
    /// Key-ups to swallow after a recorded key-down, so the recorded key never reaches an app.
    public private(set) var swallowUps: Set<UInt16> = []

    public init() {}

    /// The result of one event: what to do with it, and, when a recording finished, what was recorded
    /// (`.some(nil)` means Escape cancelled it).
    public struct Outcome: Equatable, Sendable {
        public var decision: RemapDecision
        public var recorded: KeyCombo??

        public init(_ decision: RemapDecision, recorded: KeyCombo?? = .none) {
            self.decision = decision
            self.recorded = recorded
        }
    }

    /// `alternate` is another reading of the press (Jump Desktop's F4 for ⇧⌥4); `leaveAlone` means its
    /// remote-desktop service is set to "Don't remap keys". Both only matter on a first key-down.
    public mutating func handle(_ event: KeyEvent, frontmostApp: String?, alternate: KeyCombo? = nil,
                                leaveAlone: Bool = false) -> Outcome {
        if isRecording {
            guard event.phase == .down else {
                return Outcome(swallowUps.remove(event.keyCode) != nil ? .swallow : .passThrough)
            }
            guard !event.isRepeat else { return Outcome(.swallow) }
            isRecording = false
            swallowUps.insert(event.keyCode)
            let cancelled = event.keyCode == KeyNames.escape && event.modifiers.isEmpty
            let combo = cancelled ? nil : alternate ?? KeyCombo(keyCode: event.keyCode, modifiers: event.modifiers)
            return Outcome(.swallow, recorded: .some(combo))
        }
        if event.phase == .up, swallowUps.remove(event.keyCode) != nil { return Outcome(.swallow) }
        if leaveAlone, event.phase == .down, !event.isRepeat { return Outcome(.passThrough) }
        return Outcome(remapper.handle(event, frontmostApp: frontmostApp, alternate: leaveAlone ? nil : alternate))
    }
}
