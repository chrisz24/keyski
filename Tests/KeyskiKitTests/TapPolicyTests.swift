import Testing
@testable import KeyskiKit

@Suite("Event tap decisions")
struct TapPolicyTests {
    let f4: UInt16 = 118
    let four = KeyCombo(keyCode: 21, modifiers: [.shift, .option])
    let screenshot = KeyCombo(keyCode: 21, modifiers: [.shift, .command])

    @Test func recordingSwallowsTheKeyAndOnlyItsKeyUp() {
        var policy = TapPolicy()
        policy.isRecording = true
        let down = policy.handle(KeyEvent(.down, keyCode: 0, modifiers: .command), frontmostApp: nil)
        #expect(down == .init(.swallow, recorded: .some(KeyCombo(keyCode: 0, modifiers: .command))))
        #expect(!policy.isRecording)
        // Another key's key-up still goes through; the recorded key's key-up is swallowed once.
        #expect(policy.handle(KeyEvent(.up, keyCode: 1), frontmostApp: nil).decision == .passThrough)
        #expect(policy.handle(KeyEvent(.up, keyCode: 0), frontmostApp: nil).decision == .swallow)
        #expect(policy.handle(KeyEvent(.up, keyCode: 0), frontmostApp: nil).decision == .passThrough)
    }

    @Test func escapeCancelsAndRepeatsAreSwallowed() {
        var policy = TapPolicy()
        policy.isRecording = true
        #expect(policy.handle(KeyEvent(.down, keyCode: 0, isRepeat: true), frontmostApp: nil) == .init(.swallow))
        #expect(policy.isRecording)
        #expect(policy.handle(KeyEvent(.down, keyCode: KeyNames.escape), frontmostApp: nil) == .init(.swallow, recorded: .some(nil)))
        // ⇧Esc is a real shortcut, not a cancel.
        policy.isRecording = true
        let shiftEsc = KeyCombo(keyCode: KeyNames.escape, modifiers: .shift)
        #expect(policy.handle(KeyEvent(.down, keyCode: KeyNames.escape, modifiers: .shift), frontmostApp: nil).recorded == .some(shiftEsc))
    }

    @Test func recordingFromJumpRecordsWhatWasTyped() {
        var policy = TapPolicy()
        policy.isRecording = true
        #expect(policy.handle(KeyEvent(.down, keyCode: f4), frontmostApp: nil, alternate: four).recorded == .some(four))
    }

    @Test func leavingKeysAloneWinsOverARule() {
        var policy = TapPolicy()
        policy.remapper.index = RuleIndex(rules: [Rule(trigger: four, action: .remap(screenshot))])
        let down = KeyEvent(.down, keyCode: 21, modifiers: [.shift, .option])
        #expect(policy.handle(down, frontmostApp: nil, leaveAlone: true).decision == .passThrough)
        #expect(policy.handle(KeyEvent(.up, keyCode: 21), frontmostApp: nil).decision == .passThrough)
        // The same key from this Mac's keyboard is remapped.
        #expect(policy.handle(down, frontmostApp: nil).decision == .post(KeyEvent(.down, keyCode: 21, modifiers: [.shift, .command])))
    }
}
