import Foundation
import Testing
@testable import KeyskiKit

@Suite("App menu shortcuts")
struct MenuTests {
    let path = ["Format", "Font", "Show Fonts…"]
    let key = KeyCombo(keyCode: 40, modifiers: .command)
    let scope = RuleScope.apps(bundleIDs: ["editor"])

    @Test func firesOnceAndOnlyInSelectedApp() {
        let rules = [Rule(trigger: key, action: .disable),
                     Rule(trigger: key, action: .menu(path), scope: scope)]
        var remapper = Remapper(index: RuleIndex(rules: rules))
        let down = KeyEvent(.down, keyCode: 40, modifiers: .command)
        #expect(remapper.handle(down, frontmostApp: "editor") == .menu(path))
        #expect(remapper.handle(KeyEvent(.down, keyCode: 40, isRepeat: true), frontmostApp: "other") == .swallow)
        #expect(remapper.handle(KeyEvent(.up, keyCode: 40), frontmostApp: "other") == .swallow)
        #expect(remapper.handle(down, frontmostApp: "other") == .swallow)
        #expect(RuleIndex(KeyskiDocument(isPaused: true, rules: rules)).isEmpty)
    }

    @Test func ignoresIncompleteOrGlobalCommands() {
        for bad in [[], ["File"], ["File", " "]] {
            #expect(!Rule(trigger: key, action: .menu(bad), scope: scope).isComplete)
        }
        #expect(RuleIndex(rules: [Rule(trigger: key, action: .menu(path))]).isEmpty)
    }

    @Test func versionFollowsMenuRules() throws {
        var doc = try RuleStore.decode(Data(#"{"version":1,"rules":[]}"#.utf8))
        doc.rules.append(Rule(trigger: key, action: .menu(path), scope: scope))
        let data = try RuleStore.encode(doc)
        #expect((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["version"] as? Int == 2)
        #expect(try RuleStore.decode(data) == doc)
        doc.rules.removeAll()
        #expect(doc.version == 1)
    }
}
