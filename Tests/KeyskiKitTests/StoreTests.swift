import Foundation
import Testing
@testable import KeyskiKit

@Suite("Persistence")
struct StoreTests {
    func tempStore() -> RuleStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("keyski-tests-\(UUID().uuidString)")
        return RuleStore(url: dir.appendingPathComponent("Keyski/rules.json"))
    }

    let sample: KeyskiDocument = {
        KeyskiDocument(isPaused: true, rules: [
            remap(combo(J, cmd), combo(K, [ctrl, shift])),
            Rule(trigger: combo(Q, cmd), action: .disable, scope: .apps(bundleIDs: [safari]), isEnabled: false, note: "No quitting"),
            remap(combo(F5), combo(W, cmd), .allApps(except: [xcode])),
            Rule(trigger: combo(A, opt)),
        ], apps: [safari: "Safari", xcode: "Xcode"])
    }()

    @Test func missingFileLoadsEmpty() throws {
        #expect(try tempStore().load() == KeyskiDocument())
    }

    @Test func saveThenLoadRoundTrips() throws {
        let store = tempStore()
        try store.save(sample)
        let loaded = try store.load()
        #expect(loaded == sample)
    }

    @Test func fileIsReadableJSON() throws {
        let json = String(decoding: try RuleStore.encode(sample), as: UTF8.self)
        #expect(json.replacingOccurrences(of: " ", with: "").contains("\"modifiers\":[\n\"control\",\n\"shift\"\n]"))
        #expect(json.contains("\"display\" : \"⌘J\""))
        #expect(json.contains("\"version\" : 1"))
    }

    @Test func handWrittenFileWithMissingFieldsLoads() throws {
        let json = #"{"rules":[{"trigger":{"keyCode":38,"modifiers":["command"]},"action":{"keyCode":40}}]}"#
        let doc = try RuleStore.decode(Data(json.utf8))
        #expect(doc.rules.count == 1)
        #expect(doc.rules[0].scope == .everywhere)
        #expect(doc.rules[0].isEnabled)
        #expect(doc.rules[0].action == .remap(combo(K)))
    }

    @Test func actionsAndScopesHaveReadableJSON() throws {
        let json = #"""
        {"rules":[
          {"trigger":{"keyCode":12,"modifiers":["command"]},"action":"disable","scope":{"allApps":true,"except":["com.apple.finder"]}},
          {"trigger":{"keyCode":38},"action":{"keyCode":40,"modifiers":["shift"]},"scope":{"apps":["com.apple.Safari"]}}
        ]}
        """#
        let doc = try RuleStore.decode(Data(json.utf8))
        #expect(doc.rules[0].action == .disable)
        #expect(doc.rules[0].scope == .allApps(except: ["com.apple.finder"]))
        #expect(doc.rules[1].action == .remap(combo(K, shift)))
        #expect(doc.rules[1].scope == .apps(bundleIDs: [safari]))
        // And it writes the same shapes back.
        let out = String(decoding: try RuleStore.encode(doc), as: UTF8.self)
        #expect(out.contains("\"action\" : \"disable\""))
        #expect(out.contains("\"allApps\" : true"))
    }

    @Test func unknownActionIsTreatedAsNewerKeyski() {
        let json = #"{"rules":[{"trigger":{"keyCode":38},"action":"explode"}]}"#
        #expect(throws: KeyskiDocumentError.unknownContent(#"action "explode""#)) { try RuleStore.decode(Data(json.utf8)) }
    }

    /// A window action added by a later Keyski must not make this one set the whole file aside as damaged.
    @Test func unknownWindowActionIsTreatedAsNewerKeyski() {
        let json = #"{"version":1,"rules":[{"trigger":{"keyCode":38},"action":{"window":"futureThing"}}]}"#
        #expect(throws: KeyskiDocumentError.unknownContent(#"window action "futureThing""#)) { try RuleStore.decode(Data(json.utf8)) }
        guard case .unreadable(let why) = CloudRead.classify(data: Data(json.utf8), fileExists: true, placeholderExists: false) else {
            Issue.record("expected unreadable"); return
        }
        #expect(why.contains("newer version"))
    }

    /// Format 1 as 0.1.0 writes it. Never edit the fixture: a new format gets a new fixture.
    @Test func frozenFormat1FileStillLoads() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/rules-v1.json")
        let doc = try RuleStore.decode(Data(contentsOf: url))
        #expect(doc.version == 1)
        #expect(doc.isPaused)
        #expect(doc.apps == ["com.google.Chrome.app.chat": "Google Chat"])
        #expect(doc.rules.count == 4)
        #expect(doc.rules[0].action == .remap(KeyCombo(keyCode: 4, modifiers: .command)))
        #expect(doc.rules[0].scope == .apps(bundleIDs: ["com.google.Chrome.app.chat"]))
        #expect(doc.rules[0].note == "Close → hide in Chat")
        #expect(doc.rules[1].action == .disable)
        #expect(doc.rules[1].scope == .allApps(except: ["com.apple.finder"]))
        #expect(doc.rules[1].isEnabled == false)
        #expect(doc.rules[2].action == .window(.leftHalf))
        #expect(doc.rules[3].trigger == KeyCombo(keyCode: 96))
        #expect(doc.snapping.zones[.left] == .firstThird)
        #expect(doc.snapping.zones[.top] == .maximize)
        #expect(doc.snapping.zones[.bottom] == nil)
        // What this build writes reads back the same, with exactly format 1's keys (a new key needs a new format).
        #expect(try RuleStore.decode(RuleStore.encode(doc)) == doc)
        let frozen = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        let written = try JSONSerialization.jsonObject(with: RuleStore.encode(doc))
        #expect(Self.keyPaths(written) == Self.keyPaths(frozen))
    }

    /// Every dictionary key path in a JSON value ("rules.trigger.keyCode"…), array positions left out.
    static func keyPaths(_ value: Any, _ prefix: String = "") -> Set<String> {
        if let dict = value as? [String: Any] {
            return dict.reduce(into: Set<String>()) { result, pair in
                let path = prefix.isEmpty ? pair.key : prefix + "." + pair.key
                result.insert(path)
                result.formUnion(keyPaths(pair.value, path))
            }
        }
        if let array = value as? [Any] { return array.reduce(into: Set<String>()) { $0.formUnion(keyPaths($1, prefix)) } }
        return []
    }

    @Test func unknownSnapZoneIsTreatedAsNewerKeyski() {
        let json = #"{"rules":[],"snapping":{"enabled":true,"zones":{"middle":"leftHalf"}}}"#
        #expect(throws: KeyskiDocumentError.unknownContent(#"snap zone "middle""#)) { try RuleStore.decode(Data(json.utf8)) }
    }

    @Test func newerFormatIsRefused() {
        #expect(throws: KeyskiDocumentError.newerVersion(3)) { try RuleStore.decode(Data(#"{"version":3,"rules":[]}"#.utf8)) }
    }

    @Test func unknownModifierIsTreatedAsNewerKeyski() {
        let json = #"{"rules":[{"trigger":{"keyCode":38,"modifiers":["hyper"]}}]}"#
        #expect(throws: KeyskiDocumentError.unknownContent(#"modifier "hyper""#)) { try RuleStore.decode(Data(json.utf8)) }
    }

    @Test func quarantineMovesTheFileAside() throws {
        let store = tempStore()
        try store.save(sample)
        let moved = try store.quarantine()
        #expect(!FileManager.default.fileExists(atPath: store.url.path))
        #expect(FileManager.default.fileExists(atPath: moved.path))
        #expect(moved.lastPathComponent.hasPrefix("rules.json.unreadable-"))
    }

    @Test func mergeSkipsDuplicatesAndKeepsExistingNames() {
        var incoming = sample
        incoming.apps[safari] = "Safari (renamed)"
        incoming.apps[notes] = "Notes"
        incoming.rules.append(remap(combo(J), combo(K)))
        let merged = sample.merging(incoming)
        #expect(merged.rules.count == sample.rules.count + 1)
        #expect(merged.apps[safari] == "Safari")
        #expect(merged.apps[notes] == "Notes")
        #expect(Set(merged.rules.map(\.id)).count == merged.rules.count)
        #expect(merged.isPaused == sample.isPaused)
    }

    @Test func mergeGivesClashingIDsNewOnes() {
        let original = remap(combo(J), combo(K))
        var clash = original
        clash.action = .remap(combo(W))
        let merged = KeyskiDocument(rules: [original]).merging(KeyskiDocument(rules: [clash]))
        #expect(merged.rules.count == 2)
        #expect(merged.rules[0].id != merged.rules[1].id)
    }

    @Test func rulesForAppAndAllApps() {
        let doc = sample
        #expect(doc.rules(forApp: safari).count == 1)
        #expect(doc.rules(forApp: xcode).isEmpty) // excluded from an all-apps rule, not targeted
        #expect(doc.allAppsRules.count == 3)
    }

    @Test func duplicateIDsAndModifierKeysAreCleanedUpOnLoad() throws {
        let id = UUID()
        let json = """
        {"version":1,"rules":[
          {"id":"\(id.uuidString)","trigger":{"keyCode":0},"action":"disable","scope":{"apps":["a","a","b"]}},
          {"id":"\(id.uuidString)","trigger":{"keyCode":56},"action":{"keyCode":55}}
        ]}
        """
        let doc = try RuleStore.decode(Data(json.utf8))
        #expect(doc.rules.count == 2)
        #expect(doc.rules[0].id != doc.rules[1].id)
        #expect(doc.rules[0].scope == .apps(bundleIDs: ["a", "b"]))
        #expect(doc.rules[1].trigger == nil)  // Left Shift alone isn't a trigger.
        #expect(doc.rules[1].action == nil)
    }
}
