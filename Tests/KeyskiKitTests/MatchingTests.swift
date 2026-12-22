import Foundation
import Testing
@testable import KeyskiKit

let J: UInt16 = 38, K: UInt16 = 40, W: UInt16 = 13, Q: UInt16 = 12, F5: UInt16 = 96, A: UInt16 = 0
let cmd = Modifiers.command, ctrl = Modifiers.control, opt = Modifiers.option, shift = Modifiers.shift
let safari = "com.apple.Safari", xcode = "com.apple.dt.Xcode", notes = "com.apple.Notes"

func combo(_ key: UInt16, _ mods: Modifiers = []) -> KeyCombo { KeyCombo(keyCode: key, modifiers: mods) }
func remap(_ from: KeyCombo, _ to: KeyCombo, _ scope: RuleScope = .everywhere, enabled: Bool = true) -> Rule {
    Rule(trigger: from, action: .remap(to), scope: scope, isEnabled: enabled)
}

@Suite("Matching and priority")
struct MatchingTests {
    @Test func globalRuleAppliesInEveryApp() {
        let index = RuleIndex(rules: [remap(combo(J, cmd), combo(K, ctrl))])
        #expect(index.action(for: combo(J, cmd), in: safari) == .remap(combo(K, ctrl)))
        #expect(index.action(for: combo(J, cmd), in: nil) == .remap(combo(K, ctrl)))
    }

    @Test func modifiersMustMatchExactly() {
        let index = RuleIndex(rules: [remap(combo(J, cmd), combo(K))])
        #expect(index.action(for: combo(J), in: safari) == nil)
        #expect(index.action(for: combo(J, [cmd, shift]), in: safari) == nil)
        #expect(index.action(for: combo(K, cmd), in: safari) == nil)
    }

    @Test func appRuleOnlyAppliesInItsApps() {
        let index = RuleIndex(rules: [remap(combo(J, cmd), combo(K), .apps(bundleIDs: [safari, xcode]))])
        #expect(index.action(for: combo(J, cmd), in: safari) == .remap(combo(K)))
        #expect(index.action(for: combo(J, cmd), in: xcode) == .remap(combo(K)))
        #expect(index.action(for: combo(J, cmd), in: notes) == nil)
        #expect(index.action(for: combo(J, cmd), in: nil) == nil)
    }

    @Test func appRuleBeatsGlobalRuleRegardlessOfOrder() {
        let global = remap(combo(J, cmd), combo(K))
        let app = remap(combo(J, cmd), combo(W), .apps(bundleIDs: [safari]))
        for rules in [[global, app], [app, global]] {
            let index = RuleIndex(rules: rules)
            #expect(index.action(for: combo(J, cmd), in: safari) == .remap(combo(W)))
            #expect(index.action(for: combo(J, cmd), in: notes) == .remap(combo(K)))
        }
    }

    @Test func firstRuleWinsWithinALevel() {
        let index = RuleIndex(rules: [
            remap(combo(J, cmd), combo(K)), remap(combo(J, cmd), combo(W)),
            remap(combo(Q, cmd), combo(A), .apps(bundleIDs: [safari])), remap(combo(Q, cmd), combo(W), .apps(bundleIDs: [safari])),
        ])
        #expect(index.action(for: combo(J, cmd), in: notes) == .remap(combo(K)))
        #expect(index.action(for: combo(Q, cmd), in: safari) == .remap(combo(A)))
    }

    @Test func exceptionsFallThroughToTheNextGlobalRule() {
        let index = RuleIndex(rules: [
            remap(combo(J, cmd), combo(K), .allApps(except: [safari])),
            remap(combo(J, cmd), combo(W)),
        ])
        #expect(index.action(for: combo(J, cmd), in: notes) == .remap(combo(K)))
        #expect(index.action(for: combo(J, cmd), in: safari) == .remap(combo(W)))
    }

    @Test func excludedAppGetsTheOriginalKey() {
        let index = RuleIndex(rules: [remap(combo(J, cmd), combo(K), .allApps(except: [safari]))])
        #expect(index.action(for: combo(J, cmd), in: safari) == nil)
    }

    @Test func disabledIncompleteAndNoOpRulesAreIgnored() {
        let index = RuleIndex(rules: [
            remap(combo(J, cmd), combo(K), enabled: false),
            Rule(trigger: combo(Q, cmd), action: nil),
            Rule(trigger: nil, action: .disable),
            remap(combo(W, cmd), combo(W, cmd)),
        ])
        #expect(index.isEmpty)
    }

    @Test func disabledAppRuleLetsTheGlobalRuleThrough() {
        let index = RuleIndex(rules: [
            remap(combo(J, cmd), combo(W), .apps(bundleIDs: [safari]), enabled: false),
            remap(combo(J, cmd), combo(K)),
        ])
        #expect(index.action(for: combo(J, cmd), in: safari) == .remap(combo(K)))
    }

    @Test func pausedDocumentMatchesNothing() {
        let doc = KeyskiDocument(isPaused: true, rules: [remap(combo(J, cmd), combo(K))])
        #expect(RuleIndex(doc).isEmpty)
        #expect(!RuleIndex(KeyskiDocument(rules: doc.rules)).isEmpty)
    }

    @Test func disableActionMatches() {
        let index = RuleIndex(rules: [Rule(trigger: combo(Q, cmd), action: .disable, scope: .apps(bundleIDs: [safari]))])
        #expect(index.action(for: combo(Q, cmd), in: safari) == .disable)
    }
}

@Suite("Rule notes")
struct RuleNotesTests {
    @Test func laterDuplicateIsShadowed() {
        let a = remap(combo(J, cmd), combo(K)), b = remap(combo(J, cmd), combo(W))
        let notes = RuleNotes.compute(for: [a, b])
        #expect(notes[b.id]?.shadowedBy == a.id)
        #expect(notes[a.id] == nil)
    }

    @Test func globalWithFewerExceptionsShadowsOneWithMore() {
        let a = remap(combo(J, cmd), combo(K)), b = remap(combo(J, cmd), combo(W), .allApps(except: [safari]))
        #expect(RuleNotes.compute(for: [a, b])[b.id]?.shadowedBy == a.id)
        // The other way round, b still runs in Safari, so it isn't shadowed.
        #expect(RuleNotes.compute(for: [b, a])[a.id]?.shadowedBy == nil)
    }

    @Test func appRuleIsShadowedOnlyWhenAllItsAppsAreCovered() {
        let a = remap(combo(J, cmd), combo(K), .apps(bundleIDs: [safari]))
        let b = remap(combo(J, cmd), combo(W), .apps(bundleIDs: [safari, xcode]))
        let c = remap(combo(J, cmd), combo(Q), .apps(bundleIDs: [safari]))
        let notes = RuleNotes.compute(for: [a, b, c])
        #expect(notes[b.id]?.shadowedBy == nil)
        #expect(notes[c.id]?.shadowedBy == a.id)
    }

    @Test func overridesAreReportedBothWays() {
        let global = remap(combo(J, cmd), combo(K), .allApps(except: [notes]))
        let app = remap(combo(J, cmd), combo(W), .apps(bundleIDs: [safari, notes]))
        let result = RuleNotes.compute(for: [global, app])
        #expect(result[global.id]?.overriddenIn == [safari])
        #expect(result[app.id]?.overrides == true)
    }

    @Test func disabledRulesDontCreateNotes() {
        let a = remap(combo(J, cmd), combo(K), enabled: false), b = remap(combo(J, cmd), combo(W))
        #expect(RuleNotes.compute(for: [a, b]).isEmpty)
    }
}

@Suite("Key combos")
struct KeyComboTests {
    @Test func displayOrderIsControlOptionShiftCommand() {
        #expect(combo(K, [cmd, shift, opt, ctrl]).description == "⌃⌥⇧⌘K")
        #expect(combo(123).description == "←")
        #expect(combo(F5, cmd).description == "⌘F5")
    }

    @Test func modifiersIgnoreCapsLockAndFn() {
        let flags: UInt64 = 0x0010_0000 | 0x0001_0000 /* caps lock */ | 0x0080_0000 /* fn */ | 0x0020_0000 /* numpad */
        #expect(Modifiers(eventFlags: flags) == .command)
    }

    @Test func plainTypingDetection() {
        #expect(combo(A).isPlainTyping)
        #expect(combo(A, shift).isPlainTyping)
        #expect(combo(49).isPlainTyping) // space
        #expect(!combo(A, cmd).isPlainTyping)
        #expect(!combo(F5).isPlainTyping)
        #expect(!combo(123).isPlainTyping)
    }

    @Test func modifierKeysAreDetected() {
        #expect(combo(55).isModifierKey)
        #expect(combo(57).isModifierKey)
        #expect(!combo(A).isModifierKey)
    }

    @Test func unknownKeyCodesStillHaveAName() {
        #expect(KeyNames.ansi.name(for: 200) == "Key 200")
    }
}

@Suite("Browser web apps")
struct WebAppTests {
    let chat = "com.google.Chrome.app.pommaclcbfghclhalboakcipcmmndhcj"

    @Test func chromeWebAppWindowCountsAsTheWebApp() {
        #expect(WebApps.effectiveApp(frontmost: "com.google.Chrome", frontWindowOwner: chat) == chat)
        #expect(WebApps.effectiveApp(frontmost: "com.google.Chrome", frontWindowOwner: "com.google.Chrome") == "com.google.Chrome")
        // Another app's window on top, or a non-browser in front: unchanged.
        #expect(WebApps.effectiveApp(frontmost: "com.google.Chrome", frontWindowOwner: "com.apple.finder") == "com.google.Chrome")
        #expect(WebApps.effectiveApp(frontmost: "com.apple.Safari", frontWindowOwner: chat) == "com.apple.Safari")
        #expect(WebApps.effectiveApp(frontmost: nil, frontWindowOwner: chat) == nil)
    }

    @Test func indexKnowsWhichCombosDependOnTheApp() {
        let cmdW = KeyCombo(keyCode: 13, modifiers: .command), cmdK = KeyCombo(keyCode: 40, modifiers: .command)
        let cmdJ = KeyCombo(keyCode: 38, modifiers: .command), cmdL = KeyCombo(keyCode: 37, modifiers: .command)
        let index = RuleIndex(rules: [
            Rule(trigger: cmdW, action: .remap(KeyCombo(keyCode: 4, modifiers: .command)), scope: .apps(bundleIDs: [chat])),
            Rule(trigger: cmdK, action: .disable),
            Rule(trigger: cmdJ, action: .disable, scope: .allApps(except: [chat])),
        ])
        #expect(index.dependsOnApp(cmdW))
        #expect(!index.dependsOnApp(cmdK))
        #expect(index.dependsOnApp(cmdJ))
        #expect(!index.dependsOnApp(cmdL))
        #expect(index.action(for: cmdW, in: chat) == .remap(KeyCombo(keyCode: 4, modifiers: .command)))
    }
}

@Suite("Remote desktop support")
struct RemoteDesktopTests {
    let optShift4 = KeyCombo(keyCode: 21, modifiers: [.option, .shift])
    let f4 = KeyCombo(keyCode: 118)

    @Test func jumpFKeysMapBackToShiftOptionDigits() {
        #expect(RemoteChange.jumpOriginal(for: f4) == optShift4)
        #expect(RemoteChange.jumpOriginal(for: KeyCombo(keyCode: 122)) == KeyCombo(keyCode: 18, modifiers: [.option, .shift]))
        #expect(RemoteChange.jumpOriginal(for: KeyCombo(keyCode: 109)) == KeyCombo(keyCode: 29, modifiers: [.option, .shift]))
        #expect(RemoteChange.jumpOriginal(for: KeyCombo(keyCode: 118, modifiers: .command)) == nil)
        #expect(RemoteChange.jumpOriginal(for: KeyCombo(keyCode: 0)) == nil)
    }

    @Test func jumpArrowSettingIsOptInAndLimitedToConvertedKeys() throws {
        var settings = RemoteSettings()
        let left = KeyCombo(keyCode: KeyCode.leftArrow, modifiers: .control)
        #expect(settings.treatment(of: left, from: .jumpDesktop).alternate == nil)
        settings.set(.jumpControlOptionArrows, for: .jumpDesktop, on: true)
        settings = try JSONDecoder().decode(RemoteSettings.self, from: JSONEncoder().encode(settings))
        #expect(settings.treatment(of: f4, from: .jumpDesktop).alternate == optShift4)
        for service in [nil, .screenSharing, .chromeRemoteDesktop] as [RemoteService?] {
            #expect(settings.treatment(of: left, from: service).alternate == nil)
        }
        for code in [KeyCode.upArrow, KeyCode.downArrow, KeyCode.returnKey] {
            #expect(settings.treatment(of: KeyCombo(keyCode: code, modifiers: .control), from: .jumpDesktop).alternate == nil)
        }
        for mods in [[], .option, [.control, .shift], [.control, .option], [.control, .command]] as [Modifiers] {
            #expect(settings.treatment(of: KeyCombo(keyCode: left.keyCode, modifiers: mods), from: .jumpDesktop).alternate == nil)
        }
        settings.set(.jumpDesktop, on: false)
        #expect(settings.treatment(of: left, from: .jumpDesktop) == (false, nil))
        settings.set(.jumpDesktop, on: true)
        settings.set(.leaveKeysAlone, for: .jumpDesktop, on: true)
        #expect(settings.treatment(of: left, from: .jumpDesktop) == (true, nil))
    }

    @Test func jumpArrowsUseWindowRulesAndRespectDirectMatches() {
        var settings = RemoteSettings()
        settings.set(.jumpShiftOptionNumbers, for: .jumpDesktop, on: false)
        settings.set(.jumpControlOptionArrows, for: .jumpDesktop, on: true)
        for (code, action) in [(KeyCode.leftArrow, WindowAction.leftHalf), (KeyCode.rightArrow, .rightHalf)] {
            let received = KeyCombo(keyCode: code, modifiers: .control)
            let intended = KeyCombo(keyCode: code, modifiers: [.control, .option])
            let alternate = settings.treatment(of: received, from: .jumpDesktop).alternate
            let down = KeyEvent(.down, keyCode: code, modifiers: .control)
            var tap = TapPolicy()
            #expect(tap.handle(down, frontmostApp: nil, alternate: alternate).decision == .passThrough)
            let rule = Rule(trigger: intended, action: .window(action))
            tap.remapper.index = RuleIndex(rules: [rule])
            #expect(tap.handle(down, frontmostApp: nil, alternate: alternate).decision == .window(action))
            #expect(tap.handle(KeyEvent(.down, keyCode: code, modifiers: .control, isRepeat: true), frontmostApp: nil).decision == .swallow)
            #expect(tap.handle(KeyEvent(.up, keyCode: code), frontmostApp: nil).decision == .swallow)
            tap.remapper.index = RuleIndex(rules: [rule, Rule(trigger: received, action: .disable)])
            #expect(tap.handle(down, frontmostApp: nil, alternate: alternate).decision == .swallow)
            tap.isRecording = true
            #expect(tap.handle(down, frontmostApp: nil, alternate: alternate).recorded == .some(intended))
        }
    }

    @Test func servicesAreRecognizedByHelperPath() {
        #expect(RemoteService.service(forExecutablePath: "/Applications/Jump Desktop Connect.app/Contents/MacOS/JumpConnect") == .jumpDesktop)
        #expect(RemoteService.service(forExecutablePath:
            "/System/Library/CoreServices/RemoteManagement/ScreensharingAgent.bundle/Contents/MacOS/ScreensharingAgent") == .screenSharing)
        #expect(RemoteService.service(forExecutablePath: "/Applications/Safari.app/Contents/MacOS/Safari") == nil)
    }

    @Test func defaultsAndSwitches() {
        var settings = RemoteSettings()
        #expect(settings.treatment(of: f4, from: .jumpDesktop) == (false, optShift4))
        #expect(settings.treatment(of: f4, from: .screenSharing) == (false, nil))
        #expect(settings.treatment(of: f4, from: nil) == (false, nil))
        // Turning the change off, or the whole service off, stops it.
        settings.set(.jumpShiftOptionNumbers, for: .jumpDesktop, on: false)
        #expect(settings.treatment(of: f4, from: .jumpDesktop) == (false, nil))
        settings.set(.jumpShiftOptionNumbers, for: .jumpDesktop, on: true)
        settings.set(.jumpDesktop, on: false)
        #expect(settings.treatment(of: f4, from: .jumpDesktop) == (false, nil))
        #expect(!settings.isActive(.jumpShiftOptionNumbers, for: .jumpDesktop))
        // Leaving keys alone wins over translating, and only for its service.
        settings.set(.jumpDesktop, on: true)
        settings.set(.leaveKeysAlone, for: .jumpDesktop, on: true)
        #expect(settings.treatment(of: f4, from: .jumpDesktop) == (true, nil))
        #expect(settings.treatment(of: f4, from: .screenSharing) == (false, nil))
        // …so the translation shows as overridden (faded in Settings), not active, though its own switch stays on.
        #expect(settings.isOn(.jumpShiftOptionNumbers, for: .jumpDesktop))
        #expect(settings.isOverridden(.jumpShiftOptionNumbers, for: .jumpDesktop))
        #expect(!settings.isActive(.jumpShiftOptionNumbers, for: .jumpDesktop))
        #expect(!settings.isOverridden(.leaveKeysAlone, for: .jumpDesktop))
        settings.set(.leaveKeysAlone, for: .jumpDesktop, on: false)
        #expect(!settings.isOverridden(.jumpShiftOptionNumbers, for: .jumpDesktop))
        #expect(settings.isActive(.jumpShiftOptionNumbers, for: .jumpDesktop))
        // A change a service doesn't offer is never active.
        #expect(!settings.isActive(.jumpShiftOptionNumbers, for: .screenSharing))
    }

    @Test func settingsRoundTrip() throws {
        var settings = RemoteSettings()
        settings.set(.screenSharing, on: false)
        settings.set(.leaveKeysAlone, for: .jumpDesktop, on: true)
        let back = try JSONDecoder().decode(RemoteSettings.self, from: JSONEncoder().encode(settings))
        #expect(back == settings)
    }

    @Test func alternateIsUsedOnlyWhenTheKeyItselfHasNoRule() {
        let screenshot = RuleAction.remap(KeyCombo(keyCode: 21, modifiers: [.shift, .command]))
        var remapper = Remapper(index: RuleIndex(rules: [Rule(trigger: optShift4, action: screenshot)]))
        #expect(remapper.handle(KeyEvent(.down, keyCode: 118), frontmostApp: nil, alternate: optShift4)
            == .post(KeyEvent(.down, keyCode: 21, modifiers: [.shift, .command])))
        #expect(remapper.handle(KeyEvent(.up, keyCode: 118), frontmostApp: nil)
            == .post(KeyEvent(.up, keyCode: 21, modifiers: [.shift, .command])))
        var plain = Remapper(index: .empty)
        #expect(plain.handle(KeyEvent(.down, keyCode: 118), frontmostApp: nil, alternate: optShift4) == .passThrough)
        var both = Remapper(index: RuleIndex(rules: [Rule(trigger: optShift4, action: screenshot), Rule(trigger: f4, action: .disable)]))
        #expect(both.handle(KeyEvent(.down, keyCode: 118), frontmostApp: nil, alternate: optShift4) == .swallow)
    }
}
