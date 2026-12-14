import Foundation
import Testing
@testable import KeyskiKit

@Suite("iCloud sync")
struct CloudSyncTests {
    let shortcut = Rule(trigger: KeyCombo(keyCode: 40, modifiers: .command), action: .disable)
    let windowRule = Rule(trigger: KeyCombo(keyCode: 123, modifiers: [.control, .option]), action: .window(.leftHalf))

    @Test func pauseNeverSyncs() {
        let local = KeyskiDocument(isPaused: true, rules: [shortcut])
        let out = CloudSync.outgoing(local: local, cloud: nil, includeSnapping: true)
        #expect(out.isPaused == false)
        let otherMac = KeyskiDocument(isPaused: false, rules: [windowRule])
        let pausedHere = CloudSync.incoming(local: local, cloud: otherMac, includeSnapping: true)
        #expect(pausedHere.isPaused == true)
        #expect(pausedHere.rules == [windowRule])
    }

    @Test func snappingStaysLocalWhenNotSynced() {
        var local = KeyskiDocument(rules: [shortcut])
        local.snapping.isEnabled = false
        var cloud = KeyskiDocument(rules: [windowRule])
        cloud.snapping.zones[.bottom] = .bottomHalf

        // Writing keeps iCloud's snapping for the Macs that do sync it.
        let out = CloudSync.outgoing(local: local, cloud: cloud, includeSnapping: false)
        #expect(out.snapping == cloud.snapping)
        #expect(out.rules == [shortcut])
        // Reading keeps this Mac's snapping.
        let back = CloudSync.incoming(local: local, cloud: cloud, includeSnapping: false)
        #expect(back.snapping == local.snapping)
        #expect(back.rules == [windowRule])
        // With snapping synced, both directions carry it.
        #expect(CloudSync.outgoing(local: local, cloud: cloud, includeSnapping: true).snapping == local.snapping)
        #expect(CloudSync.incoming(local: local, cloud: cloud, includeSnapping: true).snapping == cloud.snapping)
    }

    @Test func sameContentIgnoresWhatDoesntSync() {
        var a = KeyskiDocument(isPaused: true, rules: [shortcut], apps: ["com.apple.Safari": "Safari"])
        var b = KeyskiDocument(isPaused: false, rules: [shortcut], apps: ["com.apple.Safari": "Safari"])
        a.snapping.isEnabled = false
        #expect(CloudSync.sameSyncedContent(a, b, includeSnapping: false))
        #expect(!CloudSync.sameSyncedContent(a, b, includeSnapping: true))
        b.rules.append(windowRule)
        #expect(!CloudSync.sameSyncedContent(a, b, includeSnapping: false))
    }

    @Test func cloudFileLivesInICloudDrive() {
        #expect(CloudSync.defaultCloudURL.path.hasSuffix("Library/Mobile Documents/com~apple~CloudDocs/Keyski/rules.json"))
    }

    // MARK: Decisions

    private func data(_ doc: KeyskiDocument) throws -> Data { try RuleStore.encode(doc) }

    @Test func classifyingReads() throws {
        #expect(CloudRead.classify(data: nil, fileExists: false, placeholderExists: false) == .missing)
        #expect(CloudRead.classify(data: nil, fileExists: false, placeholderExists: true) == .downloading)
        guard case .unreadable = CloudRead.classify(data: Data("garbage".utf8), fileExists: true, placeholderExists: false) else {
            Issue.record("garbage should be unreadable"); return
        }
        guard case .unreadable(let why) = CloudRead.classify(data: Data(#"{"version":99}"#.utf8), fileExists: true, placeholderExists: false) else {
            Issue.record("a newer file should be unreadable"); return
        }
        #expect(why.contains("newer"))
        let doc = KeyskiDocument(rules: [shortcut])
        #expect(CloudRead.classify(data: try data(doc), fileExists: true, placeholderExists: false) == .ok(doc, try data(doc)))
    }

    /// G03: an iCloud copy Keyski can't read, or one still downloading, is never written over.
    @Test func neverPushesOverAnUnreadableOrDownloadingCopy() {
        let local = KeyskiDocument(rules: [shortcut])
        for cloud in [CloudRead.unreadable("It looks damaged."), .downloading] {
            guard case .hold = CloudSync.planPush(local: local, cloud: cloud, base: nil, includeSnapping: true) else {
                Issue.record("\(cloud) must hold"); continue
            }
        }
        #expect(CloudSync.planPush(local: local, cloud: .missing, base: nil, includeSnapping: true) == .write(local))
    }

    @Test func pushIsUpToDateWhenICloudMatches() throws {
        let local = KeyskiDocument(isPaused: true, rules: [shortcut])
        var cloud = local
        cloud.isPaused = false
        #expect(CloudSync.planPush(local: local, cloud: .ok(cloud, try data(cloud)), base: cloud, includeSnapping: true) == .upToDate)
    }

    /// Another Mac's change since this Mac last looked is merged, not overwritten.
    @Test func pushMergesAChangeFromAnotherMac() throws {
        let base = KeyskiDocument(rules: [shortcut])
        var ours = base
        ours.rules.append(windowRule)  // Added here.
        let added = Rule(trigger: KeyCombo(keyCode: 0, modifiers: .command), action: .disable)
        var theirs = base
        theirs.rules.append(added)  // Added on the other Mac.
        guard case .merge(let merged) = CloudSync.planPush(local: ours, cloud: .ok(theirs, try data(theirs)), base: base, includeSnapping: true) else {
            Issue.record("expected a merge"); return
        }
        #expect(merged.rules == [shortcut, windowRule, added])
    }

    @Test func threeWayMerge() {
        let a = Rule(trigger: KeyCombo(keyCode: 0), action: .disable)
        let b = Rule(trigger: KeyCombo(keyCode: 1), action: .disable)
        let c = Rule(trigger: KeyCombo(keyCode: 2), action: .disable)
        let base = KeyskiDocument(rules: [a, b, c])
        var aHere = a; aHere.note = "edited here"
        var bThere = b; bThere.note = "edited there"
        var cHere = c; cHere.note = "edited here"
        // Here: a edited, c edited. There: b edited, c deleted, a untouched.
        let ours = KeyskiDocument(rules: [aHere, b, cHere])
        let theirs = KeyskiDocument(rules: [a, bThere])
        let merged = CloudSync.merge(base: base, ours: ours, theirs: theirs, includeSnapping: true)
        // a: ours; b: theirs; c: changed here, so it survives their delete.
        #expect(merged.rules == [aHere, bThere, cHere])
        // A rule deleted there and untouched here goes.
        let gone = CloudSync.merge(base: base, ours: base, theirs: KeyskiDocument(rules: [a, b]), includeSnapping: true)
        #expect(gone.rules == [a, b])
        // Both changed the same rule: this Mac wins.
        var aThere = a; aThere.note = "edited there"
        let clash = CloudSync.merge(base: base, ours: ours, theirs: KeyskiDocument(rules: [aThere, b, c]), includeSnapping: true)
        #expect(clash.rules.first == aHere)
    }

    @Test func pullDecisions() throws {
        let local = KeyskiDocument(isPaused: true, rules: [shortcut])
        let cloud = KeyskiDocument(rules: [windowRule])
        let bytes = try data(cloud)
        #expect(CloudSync.planPull(local: local, cloud: .ok(cloud, bytes), lastSeen: bytes, includeSnapping: true) == .nothing)
        guard case .adopt(let next) = CloudSync.planPull(local: local, cloud: .ok(cloud, bytes), lastSeen: nil, base: local, includeSnapping: true) else {
            Issue.record("expected adopt"); return
        }
        #expect(next.rules == [windowRule])
        #expect(next.isPaused)  // Pause stays this Mac's.
        #expect(CloudSync.planPull(local: local, cloud: .missing, lastSeen: nil, includeSnapping: true) == .pushOurs)
        #expect(CloudSync.planPull(local: local, cloud: .downloading, lastSeen: nil, includeSnapping: true) == .wait)
        guard case .problem = CloudSync.planPull(local: local, cloud: .unreadable("x"), lastSeen: nil, includeSnapping: true) else {
            Issue.record("expected problem"); return
        }
    }

    /// After an unreadable local file is set aside (empty local set) and the base is forgotten, a pull restores
    /// every iCloud shortcut instead of the empty set being pushed as deletions.
    @Test func pullAfterLocalResetRestoresICloudShortcuts() throws {
        let cloud = KeyskiDocument(rules: [Rule(trigger: KeyCombo(keyCode: 0), action: .disable),
                                           Rule(trigger: KeyCombo(keyCode: 1), action: .disable)])
        let step = CloudSync.planPull(local: KeyskiDocument(), cloud: .ok(cloud, try data(cloud)), lastSeen: nil,
                                      base: nil, includeSnapping: true)
        switch step {
        case .merge(let doc), .adopt(let doc): #expect(doc.rules == cloud.rules)
        default: Issue.record("expected the iCloud shortcuts to be restored, got \(step)")
        }
    }

    @Test func pullMergesWhenThisMacHasUnsentChanges() throws {
        let a = Rule(trigger: KeyCombo(keyCode: 0), action: .disable)
        let b = Rule(trigger: KeyCombo(keyCode: 1), action: .disable)
        let base = KeyskiDocument(rules: [a])
        var aHere = a; aHere.note = "edited here"
        let local = KeyskiDocument(rules: [aHere])            // edited here, not pushed yet
        let cloud = KeyskiDocument(rules: [a, b])             // another Mac added b
        let bytes = try data(cloud)
        guard case .merge(let merged) = CloudSync.planPull(local: local, cloud: .ok(cloud, bytes), lastSeen: nil,
                                                           base: base, includeSnapping: true) else {
            Issue.record("expected merge"); return
        }
        #expect(merged.rules == [aHere, b])
        // Nothing unsent here: take theirs as is.
        guard case .adopt(let next) = CloudSync.planPull(local: base, cloud: .ok(cloud, bytes), lastSeen: nil,
                                                         base: base, includeSnapping: true) else {
            Issue.record("expected adopt"); return
        }
        #expect(next.rules == [a, b])
        // No base yet: keep every rule from both sides.
        guard case .merge(let union) = CloudSync.planPull(local: local, cloud: .ok(cloud, bytes), lastSeen: nil,
                                                          includeSnapping: true) else {
            Issue.record("expected merge without base"); return
        }
        #expect(union.rules == [aHere, b])
    }

    @Test func aMacThatWasOffTakesOtherMacsEditsAndDeletions() throws {
        // This Mac's base (kept on disk across launches) is what it last saw; another Mac then edited a and deleted b.
        let a = Rule(trigger: KeyCombo(keyCode: 0), action: .disable)
        let b = Rule(trigger: KeyCombo(keyCode: 1), action: .disable)
        let base = KeyskiDocument(rules: [a, b])
        var aThere = a; aThere.note = "edited there"
        let cloud = KeyskiDocument(rules: [aThere])
        guard case .adopt(let next) = CloudSync.planPull(local: base, cloud: .ok(cloud, try data(cloud)), lastSeen: try data(base),
                                                         base: base, includeSnapping: true) else {
            Issue.record("expected adopt"); return
        }
        #expect(next.rules == [aThere])
    }

    @Test func changeCountCountsEditsAndRemovals() {
        var edited = shortcut
        edited.note = "new"
        let old = KeyskiDocument(rules: [shortcut, windowRule])
        #expect(CloudSync.changeCount(from: old, to: KeyskiDocument(rules: [edited])) == 2)
        #expect(CloudSync.changeCount(from: old, to: old) == 0)
    }

    @Test func pruneKeepsTheNewestBackups() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keyski-prune-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for day in 1...7 { FileManager.default.createFile(atPath: folder.appendingPathComponent("rules.json.before-icloud-2026-12-0\(day)").path, contents: nil) }
        FileManager.default.createFile(atPath: folder.appendingPathComponent("rules.json.unreadable-2026-12-01").path, contents: nil)
        RuleStore.pruneBackups(in: folder, prefix: "rules.json.before-icloud-", keep: 5)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(left.count == 6)
        #expect(left.contains("rules.json.unreadable-2026-12-01"))
        #expect(!left.contains("rules.json.before-icloud-2026-12-01"))
        #expect(left.contains("rules.json.before-icloud-2026-12-07"))
    }
}
