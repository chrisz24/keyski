import Testing
@testable import KeyskiKit

@Suite("Remapper state machine")
struct RemapperTests {
    func remapper(_ rules: [Rule]) -> Remapper { Remapper(index: RuleIndex(rules: rules)) }

    @Test func remapsDownRepeatAndUp() {
        var r = remapper([remap(combo(J, cmd), combo(K, ctrl))])
        #expect(r.handle(KeyEvent(.down, keyCode: J, modifiers: cmd), frontmostApp: safari) == .post(KeyEvent(.down, keyCode: K, modifiers: ctrl)))
        #expect(r.handle(KeyEvent(.down, keyCode: J, modifiers: cmd, isRepeat: true), frontmostApp: safari)
            == .post(KeyEvent(.down, keyCode: K, modifiers: ctrl, isRepeat: true)))
        #expect(r.handle(KeyEvent(.up, keyCode: J, modifiers: cmd), frontmostApp: safari) == .post(KeyEvent(.up, keyCode: K, modifiers: ctrl)))
        #expect(r.held.isEmpty)
    }

    @Test func unmatchedKeysPassThrough() {
        var r = remapper([remap(combo(J, cmd), combo(K))])
        #expect(r.handle(KeyEvent(.down, keyCode: J), frontmostApp: safari) == .passThrough)
        #expect(r.handle(KeyEvent(.down, keyCode: J, isRepeat: true), frontmostApp: safari) == .passThrough)
        #expect(r.handle(KeyEvent(.up, keyCode: J), frontmostApp: safari) == .passThrough)
    }

    @Test func keyUpMatchesEvenAfterModifierReleased() {
        var r = remapper([remap(combo(J, cmd), combo(K))])
        _ = r.handle(KeyEvent(.down, keyCode: J, modifiers: cmd), frontmostApp: safari)
        // ⌘ released before J: the up arrives without ⌘ but must still lift K.
        #expect(r.handle(KeyEvent(.up, keyCode: J), frontmostApp: safari) == .post(KeyEvent(.up, keyCode: K)))
    }

    @Test func keyUpMatchesAfterAppSwitchOrPause() {
        var r = remapper([remap(combo(J, cmd), combo(K), .apps(bundleIDs: [safari]))])
        _ = r.handle(KeyEvent(.down, keyCode: J, modifiers: cmd), frontmostApp: safari)
        r.index = .empty // paused / rules edited while the key is held
        #expect(r.handle(KeyEvent(.down, keyCode: J, modifiers: cmd, isRepeat: true), frontmostApp: notes)
            == .post(KeyEvent(.down, keyCode: K, isRepeat: true)))
        #expect(r.handle(KeyEvent(.up, keyCode: J, modifiers: cmd), frontmostApp: notes) == .post(KeyEvent(.up, keyCode: K)))
        // The next press uses the new (empty) rules.
        #expect(r.handle(KeyEvent(.down, keyCode: J, modifiers: cmd), frontmostApp: safari) == .passThrough)
    }

    @Test func disableSwallowsAllPhases() {
        var r = remapper([Rule(trigger: combo(Q, cmd), action: .disable)])
        #expect(r.handle(KeyEvent(.down, keyCode: Q, modifiers: cmd), frontmostApp: nil) == .swallow)
        #expect(r.handle(KeyEvent(.down, keyCode: Q, modifiers: cmd, isRepeat: true), frontmostApp: nil) == .swallow)
        #expect(r.handle(KeyEvent(.up, keyCode: Q, modifiers: cmd), frontmostApp: nil) == .swallow)
    }

    @Test func frontmostAppDecidesAtKeyDown() {
        var r = remapper([
            remap(combo(J, cmd), combo(W), .apps(bundleIDs: [safari])),
            remap(combo(J, cmd), combo(K)),
        ])
        #expect(r.handle(KeyEvent(.down, keyCode: J, modifiers: cmd), frontmostApp: safari) == .post(KeyEvent(.down, keyCode: W)))
        #expect(r.handle(KeyEvent(.up, keyCode: J, modifiers: cmd), frontmostApp: notes) == .post(KeyEvent(.up, keyCode: W)))
        #expect(r.handle(KeyEvent(.down, keyCode: J, modifiers: cmd), frontmostApp: notes) == .post(KeyEvent(.down, keyCode: K)))
    }

    @Test func twoHeldKeysAreTrackedSeparately() {
        var r = remapper([remap(combo(J), combo(K)), remap(combo(F5), combo(W, cmd))])
        _ = r.handle(KeyEvent(.down, keyCode: J), frontmostApp: nil)
        _ = r.handle(KeyEvent(.down, keyCode: F5), frontmostApp: nil)
        #expect(r.handle(KeyEvent(.up, keyCode: J), frontmostApp: nil) == .post(KeyEvent(.up, keyCode: K)))
        #expect(r.handle(KeyEvent(.up, keyCode: F5), frontmostApp: nil) == .post(KeyEvent(.up, keyCode: W, modifiers: cmd)))
    }

    @Test func remapsAreNotChained() {
        // A→B and B→C: pressing A sends B (the tap never re-processes what it posts), not C.
        var r = remapper([remap(combo(J), combo(K)), remap(combo(K), combo(W))])
        #expect(r.handle(KeyEvent(.down, keyCode: J), frontmostApp: nil) == .post(KeyEvent(.down, keyCode: K)))
    }
}
