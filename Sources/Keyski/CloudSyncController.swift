import Foundation
import KeyskiKit
import Observation

/// iCloud sync's file work: reads and writes `iCloud Drive/Keyski/rules.json` through NSFileCoordinator and
/// carries out the decisions `CloudSync` makes (KeyskiKit, where they're tested). The rules it keeps:
/// - A copy it can't read (damaged, from a newer Keyski, still downloading) is never written over.
/// - A change another Mac made since this Mac last looked is merged, not overwritten.
/// - Before iCloud replaces this Mac's shortcuts, the local file is backed up (the newest five are kept).
@MainActor @Observable
final class CloudSyncController {
    enum Status: Equatable {
        case off
        case synced(Date, note: String? = nil)
        case waiting(String)
        case problem(String)
    }

    /// What turning sync on has to ask first.
    enum TurnOn {
        /// Nothing to choose: no iCloud copy yet, or it already matches, or this Mac has nothing to lose.
        case ready
        /// iCloud has different shortcuts: which should win?
        case choose(KeyskiDocument)
        /// iCloud's copy can't be read; replacing it needs a yes.
        case unreadable(String)
        /// iCloud's copy is still downloading.
        case downloading
    }

    enum Start { case useCloud, useThisMac, combine }

    private(set) var isEnabled: Bool
    private(set) var includesSnapping: Bool
    private(set) var status: Status = .off
    let cloudURL: URL

    @ObservationIgnored private let driveURL: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let localURL: URL
    /// The iCloud copy as this Mac last wrote or read it: its bytes (to spot news) and its contents (the base
    /// for merging a change another Mac made in the meantime).
    @ObservationIgnored private var lastData: Data?
    @ObservationIgnored private var lastDocument: KeyskiDocument?
    @ObservationIgnored private var lastModified: Date?
    @ObservationIgnored private var pendingPush: Task<Void, Never>?

    /// The document this Mac uses now.
    @ObservationIgnored var currentDocument: () -> KeyskiDocument = { KeyskiDocument() }
    /// Replaces this Mac's document with one that came from (or was merged with) iCloud.
    @ObservationIgnored var apply: (KeyskiDocument) -> Void = { _ in }

    init(environment: AppEnvironment, localURL: URL) {
        defaults = environment.defaults
        cloudURL = environment.cloudURL
        driveURL = environment.iCloudDriveURL
        self.localURL = localURL
        isEnabled = defaults.bool(forKey: DefaultsKey.syncEnabled)
        includesSnapping = defaults.object(forKey: DefaultsKey.syncSnapping) as? Bool ?? true
        if isEnabled {
            status = .waiting("Checking iCloud…")
            loadBase()
        }
    }

    // MARK: - Merge base

    /// The iCloud copy last seen, kept on disk so the first pull after a launch still has a base: without it,
    /// a Mac that was off for a while couldn't tell another Mac's edits and deletions from its own old rules.
    private var baseURL: URL { localURL.deletingLastPathComponent().appendingPathComponent("rules.json.icloud-base") }

    private func loadBase() {
        guard let data = try? Data(contentsOf: baseURL), let doc = try? RuleStore.decode(data) else { return }
        lastData = data
        lastDocument = doc
    }

    private func saveBase(_ data: Data) {
        do {
            try data.write(to: baseURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: baseURL.path)
        } catch {
            Log.sync.error("Couldn't keep the iCloud merge base: \(error.localizedDescription, privacy: .public)")
        }
    }

    var driveAvailable: Bool { FileManager.default.fileExists(atPath: driveURL.path) }

    // MARK: - Turning on and off

    func turnOnCheck() -> TurnOn {
        switch read() {
        case .missing: return .ready
        case .downloading:
            try? FileManager.default.startDownloadingUbiquitousItem(at: cloudURL)
            return .downloading
        case .unreadable(let why): return .unreadable(why)
        case .ok(let cloud, _):
            let local = currentDocument()
            if CloudSync.sameSyncedContent(cloud, local, includeSnapping: includesSnapping) || local.rules.isEmpty { return .ready }
            return .choose(cloud)
        }
    }

    /// Turns sync on. `replaceUnreadable` is the user's yes to setting aside an iCloud copy Keyski can't read.
    func enable(_ start: Start, replaceUnreadable: Bool = false) -> String? {
        guard driveAvailable else {
            return "iCloud Drive is off on this Mac. Turn it on in System Settings › your name › iCloud › iCloud Drive."
        }
        let cloud = read()
        switch cloud {
        case .downloading:
            return "Keyski's iCloud copy is still downloading. Try again in a moment."
        case .unreadable:
            guard replaceUnreadable else { return "The iCloud copy can't be read, so sync stayed off." }
            guard setAside(cloudURL, reason: "unreadable") else {
                return "Couldn't move the unreadable iCloud copy aside, so sync stayed off and it wasn't replaced."
            }
        case .ok(let doc, let data):
            switch start {
            case .useCloud:
                backUpLocalFile(reason: "before-icloud")
                remember(doc, data)
                apply(CloudSync.incoming(local: currentDocument(), cloud: doc, includeSnapping: includesSnapping))
            case .combine:
                backUpLocalFile(reason: "before-icloud")
                var local = currentDocument()
                let merged = local.merging(doc)
                local.rules = merged.rules
                local.apps = merged.apps
                apply(local)
            case .useThisMac:
                break
            }
        case .missing:
            break
        }
        isEnabled = true
        defaults.set(true, forKey: DefaultsKey.syncEnabled)
        write(CloudSync.outgoing(local: currentDocument(), cloud: cloudDocument(cloud), includeSnapping: includesSnapping))
        return nil
    }

    /// Drops what this Mac last saw in iCloud (used after the local file was set aside as unreadable). With no
    /// base, the next pull keeps every iCloud shortcut rather than treating the empty local set as deletions.
    func forgetBase() {
        lastData = nil
        lastDocument = nil
        lastModified = nil
        try? FileManager.default.removeItem(at: baseURL)
    }

    func disable() {
        pendingPush?.cancel()
        isEnabled = false
        defaults.set(false, forKey: DefaultsKey.syncEnabled)
        lastData = nil
        lastDocument = nil
        lastModified = nil
        try? FileManager.default.removeItem(at: baseURL)
        status = .off
    }

    func setIncludesSnapping(_ on: Bool) {
        includesSnapping = on
        defaults.set(on, forKey: DefaultsKey.syncSnapping)
        if isEnabled { pushNow() }
    }

    func syncNow() {
        lastModified = nil
        pull()
        pushNow()
    }

    // MARK: - Pushing and pulling

    /// After a local change: writes to iCloud a second later, so typing a note makes one write, not one per key.
    /// Set while this Mac's shortcuts file is from a newer Keyski: nothing is pulled or pushed, so the empty
    /// set this version shows is never merged into iCloud or overwritten by it.
    var suspended: String? {
        didSet { if let suspended, isEnabled { status = .problem(suspended) } }
    }

    func schedulePush() {
        guard isEnabled, suspended == nil else { return }
        pendingPush?.cancel()
        pendingPush = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.pushNow()
        }
    }

    /// Sends any change still waiting for its delay (at quit).
    func flush() {
        guard pendingPush != nil else { return }
        pendingPush?.cancel()
        pendingPush = nil
        pushNow()
    }

    func pushNow() {
        pendingPush = nil
        guard isEnabled, suspended == nil else { return }
        guard driveAvailable else { status = .problem("iCloud Drive is off on this Mac."); return }
        let cloud = read()
        switch CloudSync.planPush(local: currentDocument(), cloud: cloud, base: lastDocument, includeSnapping: includesSnapping) {
        case .upToDate:
            if case .ok(let doc, let data) = cloud { remember(doc, data) }
            status = .synced(Date())
        case .write(let doc):
            write(doc)
        case .merge(let merged):
            backUpLocalFile(reason: "before-icloud")
            apply(merged)
            write(CloudSync.outgoing(local: merged, cloud: cloudDocument(cloud), includeSnapping: includesSnapping))
        case .hold(let why):
            status = .problem(why)
        }
    }

    /// Checks iCloud for changes from other Macs (polled every 3 seconds; skipped while the file is unchanged).
    func pull() {
        guard isEnabled, suspended == nil else { return }
        guard driveAvailable else { status = .problem("iCloud Drive is off on this Mac."); return }
        let modified = (try? cloudURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let modified, modified == lastModified, lastData != nil { return }
        let cloud = read()
        let local = currentDocument()
        switch CloudSync.planPull(local: local, cloud: cloud, lastSeen: lastData, base: lastDocument, includeSnapping: includesSnapping) {
        case .nothing:
            if case .ok(let doc, let data) = cloud { remember(doc, data) }
            lastModified = modified
            if case .synced = status {} else { status = .synced(Date()) }
        case .adopt(let next):
            if case .ok(let doc, let data) = cloud { remember(doc, data) }
            lastModified = modified
            backUpLocalFile(reason: "before-icloud")
            let count = CloudSync.changeCount(from: local, to: next)
            apply(next)
            status = .synced(Date(), note: count == 0 ? nil : "\(count) shortcut\(count == 1 ? "" : "s") updated from another Mac")
        case .merge(let merged):
            lastModified = modified
            backUpLocalFile(reason: "before-icloud")
            let count = CloudSync.changeCount(from: local, to: merged)
            apply(merged)
            write(CloudSync.outgoing(local: merged, cloud: cloudDocument(cloud), includeSnapping: includesSnapping))
            if count > 0 { status = .synced(Date(), note: "\(count) shortcut\(count == 1 ? "" : "s") merged from another Mac") }
        case .pushOurs:
            write(CloudSync.outgoing(local: local, cloud: nil, includeSnapping: includesSnapping))
        case .wait:
            try? FileManager.default.startDownloadingUbiquitousItem(at: cloudURL)
            status = .waiting("Downloading from iCloud…")
        case .problem(let why):
            status = .problem(why)
        }
    }

    // MARK: - Files

    func read() -> CloudRead {
        let fm = FileManager.default
        let placeholder = cloudURL.deletingLastPathComponent().appendingPathComponent(".rules.json.icloud")
        let exists = fm.fileExists(atPath: cloudURL.path)
        var data: Data?
        if exists {
            let size = (try? cloudURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            if size > CloudSync.maxFileSize { return .unreadable("It's far too big to be a Keyski file.") }
            data = coordinatedRead(cloudURL)
        }
        return CloudRead.classify(data: data, fileExists: exists, placeholderExists: fm.fileExists(atPath: placeholder.path))
    }

    private func cloudDocument(_ read: CloudRead) -> KeyskiDocument? {
        if case .ok(let doc, _) = read { return doc }
        return nil
    }

    private func remember(_ doc: KeyskiDocument, _ data: Data) {
        lastDocument = doc
        if data != lastData { saveBase(data) }
        lastData = data
    }

    private func write(_ doc: KeyskiDocument) {
        do {
            try FileManager.default.createDirectory(at: cloudURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try RuleStore.encode(doc)
            try coordinatedWrite(data, to: cloudURL)
            remember(doc, data)
            lastModified = (try? cloudURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            status = .synced(Date())
        } catch {
            status = .problem("Couldn't write to iCloud Drive: \(error.localizedDescription)")
            Log.sync.error("iCloud write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Copies the local file aside before iCloud replaces it; keeps the newest five such copies.
    private func backUpLocalFile(reason: String) {
        guard FileManager.default.fileExists(atPath: localURL.path) else { return }
        let dest = localURL.deletingLastPathComponent().appendingPathComponent("rules.json.\(reason)-\(Self.stamp())")
        try? FileManager.default.copyItem(at: localURL, to: dest)
        RuleStore.pruneBackups(in: localURL.deletingLastPathComponent(), prefix: "rules.json.\(reason)-", keep: 5)
    }

    /// Moves an iCloud copy Keyski can't read out of the way (kept, never deleted) before writing a new one.
    /// Returns false if it couldn't be moved; the caller then writes nothing, so the copy is never lost.
    private func setAside(_ url: URL, reason: String) -> Bool {
        let dest = url.deletingLastPathComponent().appendingPathComponent("rules.json.\(reason)-\(Self.stamp())")
        var coordinationError: NSError?
        var moved = false
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMoving, writingItemAt: dest, options: .forReplacing,
                                       error: &coordinationError) { from, to in
            do {
                try FileManager.default.moveItem(at: from, to: to)
                moved = true
            } catch {
                Log.sync.error("Couldn't set the unreadable iCloud copy aside: \(error.localizedDescription, privacy: .public)")
            }
        }
        if let coordinationError {
            Log.sync.error("Couldn't set the unreadable iCloud copy aside: \(coordinationError.localizedDescription, privacy: .public)")
        }
        return moved && coordinationError == nil
    }

    private static func stamp() -> String {
        ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
    }

    // iCloud Drive files go through NSFileCoordinator, so the sync daemon never sees a half-written file and
    // Keyski never reads one mid-download.
    private func coordinatedRead(_ url: URL) -> Data? {
        var data: Data?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { data = try? Data(contentsOf: $0) }
        if let error { Log.sync.error("iCloud read failed: \(error.localizedDescription, privacy: .public)") }
        return data
    }

    private func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do { try data.write(to: target, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }
}
