import Foundation

/// iCloud sync through a file in iCloud Drive (`iCloud Drive/Keyski/rules.json`). Every Mac keeps its own
/// local file as the one the engine uses, writes its changes to the iCloud copy and picks up changes other
/// Macs make there. This type holds the rules for what crosses over; the app does the file work.
///
/// What syncs: the shortcuts and app names, and (if turned on) the drag-to-snap settings. The global pause
/// never syncs: pausing on one Mac shouldn't pause the others.
public enum CloudSync {
    /// `~/Library/Mobile Documents/com~apple~CloudDocs`, which is what Finder shows as iCloud Drive.
    public static var iCloudDriveURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }

    public static var defaultCloudURL: URL {
        iCloudDriveURL.appendingPathComponent("Keyski", isDirectory: true).appendingPathComponent("rules.json")
    }

    /// The document to write to iCloud. When snapping doesn't sync from this Mac, the iCloud copy keeps the
    /// snapping settings it already has (another Mac may sync them).
    public static func outgoing(local: KeyskiDocument, cloud: KeyskiDocument?, includeSnapping: Bool) -> KeyskiDocument {
        var doc = local
        doc.isPaused = false
        if !includeSnapping { doc.snapping = cloud?.snapping ?? local.snapping }
        return doc
    }

    /// This Mac's document after taking the iCloud copy: its rules and app names, its snapping settings if
    /// they sync, and this Mac's own pause state.
    public static func incoming(local: KeyskiDocument, cloud: KeyskiDocument, includeSnapping: Bool) -> KeyskiDocument {
        var doc = local
        doc.rules = cloud.rules
        doc.apps = cloud.apps
        if includeSnapping { doc.snapping = cloud.snapping }
        return doc
    }

    /// Whether two documents agree on everything that syncs.
    public static func sameSyncedContent(_ a: KeyskiDocument, _ b: KeyskiDocument, includeSnapping: Bool) -> Bool {
        a.rules == b.rules && a.apps == b.apps && (!includeSnapping || a.snapping == b.snapping)
    }
}

// MARK: - Decisions

/// What's in iCloud Drive at the moment of a read.
public enum CloudRead: Equatable, Sendable {
    /// No file and no placeholder: no Mac has synced yet, or the file was deleted.
    case missing
    /// Only iCloud's `.rules.json.icloud` placeholder ("Optimize Mac Storage"): the file is still downloading.
    case downloading
    /// A file this Keyski can't use. It must never be overwritten without asking.
    case unreadable(String)
    /// A readable copy and its exact bytes.
    case ok(KeyskiDocument, Data)

    /// Classifies a read. `data` is nil when the file isn't there or couldn't be read.
    public static func classify(data: Data?, fileExists: Bool, placeholderExists: Bool) -> CloudRead {
        guard fileExists else { return placeholderExists ? .downloading : .missing }
        guard let data else { return .unreadable("iCloud Drive wouldn't hand over the file.") }
        do {
            return .ok(try RuleStore.decode(data), data)
        } catch is KeyskiDocumentError {
            return .unreadable("It was saved by a newer version of Keyski.")
        } catch {
            return .unreadable("It looks damaged.")
        }
    }
}

extension CloudSync {
    /// The largest iCloud file Keyski will read (a real one is a few kilobytes).
    public static let maxFileSize = 1_000_000

    /// What to do after a local change.
    public enum PushStep: Equatable, Sendable {
        /// Write this document to iCloud.
        case write(KeyskiDocument)
        /// Another Mac changed the iCloud copy since this Mac last saw it: take this merged document locally,
        /// then write it.
        case merge(KeyskiDocument)
        /// iCloud already holds this Mac's shortcuts.
        case upToDate
        /// Don't write: the iCloud copy can't be read, or is still downloading.
        case hold(String)
    }

    /// Decides how to send `local` to iCloud. `base` is the iCloud copy as this Mac last saw it (nil when it
    /// hasn't seen one), so a change another Mac made in the meantime is merged instead of overwritten.
    public static func planPush(local: KeyskiDocument, cloud: CloudRead, base: KeyskiDocument?,
                                includeSnapping: Bool) -> PushStep {
        switch cloud {
        case .unreadable(let why):
            return .hold("The iCloud copy can't be read: \(why) Keyski won't replace it.")
        case .downloading:
            return .hold("Downloading from iCloud…")
        case .missing:
            return .write(outgoing(local: local, cloud: nil, includeSnapping: includeSnapping))
        case .ok(let theirs, _):
            let out = outgoing(local: local, cloud: theirs, includeSnapping: includeSnapping)
            if sameSyncedContent(theirs, out, includeSnapping: true) { return .upToDate }
            if let base, !sameSyncedContent(theirs, base, includeSnapping: true) {
                let merged = merge(base: base, ours: local, theirs: theirs, includeSnapping: includeSnapping)
                return .merge(merged)
            }
            return .write(out)
        }
    }

    /// What to do when the iCloud copy is checked for news.
    public enum PullStep: Equatable, Sendable {
        /// Nothing new.
        case nothing
        /// Another Mac changed it and this Mac has nothing unsent: this is this Mac's document from now on.
        case adopt(KeyskiDocument)
        /// Both changed it: use this merged document here and write it back to iCloud.
        case merge(KeyskiDocument)
        /// No copy in iCloud: write this Mac's.
        case pushOurs
        /// The file is coming down from iCloud.
        case wait
        /// It can't be used; this Mac keeps its own shortcuts and leaves the file alone.
        case problem(String)
    }

    /// `base` is the document last read from or written to iCloud (nil when nothing has been yet this launch).
    public static func planPull(local: KeyskiDocument, cloud: CloudRead, lastSeen: Data?, base: KeyskiDocument? = nil,
                                includeSnapping: Bool) -> PullStep {
        switch cloud {
        case .missing: return .pushOurs
        case .downloading: return .wait
        case .unreadable(let why):
            return .problem("The iCloud copy can't be read: \(why) This Mac keeps its own shortcuts.")
        case .ok(let theirs, let data):
            if data == lastSeen { return .nothing }
            let next = incoming(local: local, cloud: theirs, includeSnapping: includeSnapping)
            if next == local { return .nothing }
            // This Mac has changes it hasn't sent (or there's no base to tell): merge instead of overwriting them.
            // With no base, every rule on either side is kept (nothing is treated as deleted).
            if let base, sameSyncedContent(local, base, includeSnapping: includeSnapping) { return .adopt(next) }
            let merged = merge(base: base ?? KeyskiDocument(rules: []), ours: local, theirs: theirs, includeSnapping: includeSnapping)
            return merged == local ? .nothing : .merge(merged)
        }
    }

    /// A three-way merge by rule ID: changes on either side since `base` are kept; when both sides changed
    /// the same rule, this Mac's version wins. The result keeps this Mac's order, with rules the other Mac
    /// added at the end.
    public static func merge(base: KeyskiDocument, ours: KeyskiDocument, theirs: KeyskiDocument,
                             includeSnapping: Bool) -> KeyskiDocument {
        let baseByID = Dictionary(base.rules.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let theirsByID = Dictionary(theirs.rules.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let oursIDs = Set(ours.rules.map(\.id))
        var rules: [Rule] = []
        for rule in ours.rules {
            let old = baseByID[rule.id]
            if let other = theirsByID[rule.id] {
                // Unchanged here but changed there: take theirs.
                rules.append(old == rule && other != rule ? other : rule)
            } else if old == nil || old != rule {
                rules.append(rule)  // New here, or changed here (even if they deleted it).
            }
            // Otherwise they deleted a rule this Mac didn't touch: leave it out.
        }
        for rule in theirs.rules where !oursIDs.contains(rule.id) && baseByID[rule.id] == nil {
            rules.append(rule)  // Added on the other Mac.
        }
        var result = ours
        result.rules = rules
        result.apps = theirs.apps.merging(ours.apps) { _, mine in mine }
        if includeSnapping, ours.snapping == base.snapping { result.snapping = theirs.snapping }
        return result
    }

    /// What changed between two documents' rules, for the note shown after a pull.
    public static func changeCount(from old: KeyskiDocument, to new: KeyskiDocument) -> Int {
        let oldByID = Dictionary(old.rules.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newIDs = Set(new.rules.map(\.id))
        let changed = new.rules.filter { oldByID[$0.id] != $0 }.count
        let removed = old.rules.filter { !newIDs.contains($0.id) }.count
        return changed + removed
    }
}
