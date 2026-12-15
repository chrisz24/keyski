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
    enum TurnOn: Equatable {
        /// Nothing to choose: no iCloud copy yet, or it already matches, or this Mac has nothing to lose.
        case ready
        /// iCloud has different shortcuts: which should win?
        case choose(KeyskiDocument)
        /// iCloud's copy can't be read; replacing it needs a yes.
        case unreadable(String)
    }

    enum Start { case useCloud, useThisMac, combine }

    private(set) var isEnabled: Bool
    private(set) var includesSnapping: Bool
    private(set) var status: Status = .off
    let cloudURL: URL
    private var activity: String?
    var progress: String? {
        if let activity { return activity }
        if case .waiting(let message) = status { return message }
        return nil
    }
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var needsPush = false
    @ObservationIgnored private let writes = DispatchQueue(label: "Keyski.iCloud.writes")
    @ObservationIgnored private var writeID: UUID?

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

    /// Keep the UI responsive while Drive materializes the file. Re-evaluate the local
    /// shortcuts only after the download, since the user can keep editing meanwhile.
    func prepareToEnable(_ ready: @escaping (TurnOn, CloudRead) -> Void, failed: @escaping (String) -> Void) {
        guard !isEnabled, operation == nil else { return }
        activity = "Checking iCloud…"
        operation = Task {
            guard let cloud = await downloadedCopy() else {
                if !Task.isCancelled {
                    finish()
                    failed("iCloud hasn’t downloaded the shortcuts yet. Check your connection and try again.")
                }
                return
            }
            ready(turnOnCheck(cloud), cloud)
            finish()
        }
    }

    func cancelSetup() {
        guard !isEnabled else { return }
        operation?.cancel()
        finish()
    }

    private func finish() {
        activity = nil
        operation = nil
        if needsPush { pushNow() }
    }

    private func downloadedCopy() async -> CloudRead? {
        let url = cloudURL
        let deadline = ContinuousClock.now + .seconds(120)
        var requested = false
        while !Task.isCancelled {
            let result = await Task.detached { Self.read(url) }.value
            guard !Task.isCancelled else { return nil }
            guard result == .downloading else { return result }
            activity = "Downloading shortcuts from iCloud…"
            if !requested {
                requested = true
                await Task.detached { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }.value
            }
            guard ContinuousClock.now < deadline else { return nil }
            try? await Task.sleep(for: .milliseconds(600))
        }
        return nil
    }

    private func turnOnCheck(_ cloud: CloudRead) -> TurnOn {
        switch cloud {
        case .missing: return .ready
        case .downloading: preconditionFailure("Download still in progress")
        case .unreadable(let why): return .unreadable(why)
        case .ok(let cloud, _):
            let local = currentDocument()
            if CloudSync.sameSyncedContent(cloud, local, includeSnapping: includesSnapping) || local.rules.isEmpty { return .ready }
            return .choose(cloud)
        }
    }

    /// Turns sync on. `replaceUnreadable` is the user's yes to setting aside an iCloud copy Keyski can't read.
    func enable(_ start: Start, cloud: CloudRead, replaceUnreadable: Bool = false) -> String? {
        guard driveAvailable else {
            return "iCloud Drive is off on this Mac. Turn it on in System Settings › your name › iCloud › iCloud Drive."
        }
        // A decision dialog may have been open while another Mac changed the file.
        if turnOnCheck(cloud) != .ready, Self.read(cloudURL) != cloud {
            return "The iCloud copy changed while you were choosing. Turn on sync again to review it."
        }
        switch cloud {
        case .downloading:
            return "Keyski's iCloud copy is still downloading. Try again in a moment."
        case .unreadable:
            guard replaceUnreadable else { return "The iCloud copy can't be read, so sync stayed off." }
            guard setAside(cloudURL, reason: "unreadable") else {
                return "Couldn't move the unreadable iCloud copy aside, so sync stayed off and it wasn't replaced."
            }
        case .ok(let doc, let data):
            remember(doc, data)
            switch start {
            case .useCloud:
                backUpLocalFile(reason: "before-icloud")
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
            // If another Mac creates the file before our first push, merge its shortcuts.
            lastDocument = KeyskiDocument(rules: [])
        }
        isEnabled = true
        defaults.set(true, forKey: DefaultsKey.syncEnabled)
        if case .ok(let doc, _) = cloud, start == .useCloud,
           CloudSync.sameSyncedContent(currentDocument(), doc, includeSnapping: includesSnapping) {
            status = .synced(Date())
        } else {
            needsPush = true
        }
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
        operation?.cancel()
        writeID = nil
        operation = nil
        activity = nil
        needsPush = false
        pendingPush?.cancel()
        pendingPush = nil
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
        runSync(manual: true)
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

    /// At quit, drain the file queue and send any outstanding edits before the process exits.
    func flush() {
        operation?.cancel()
        writes.sync {}
        guard (pendingPush != nil || needsPush), isEnabled, suspended == nil, driveAvailable else { return }
        pendingPush?.cancel()
        push(Self.read(cloudURL), quitting: true)
    }

    private func pushNow() {
        pendingPush?.cancel()
        pendingPush = nil
        needsPush = true
        runSync()
    }

    func pull() { runSync() }

    private func runSync(manual: Bool = false) {
        guard isEnabled, suspended == nil, operation == nil else { return }
        guard driveAvailable else { status = .problem("iCloud Drive is off on this Mac."); return }
        let modified = (try? cloudURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if !manual, !needsPush, modified == lastModified, lastData != nil, updateUploadStatus() { return }
        if !manual, !needsPush, let modified, modified == lastModified, lastData != nil,
           case .synced = status { return }
        if manual { activity = "Checking iCloud…" }
        operation = Task {
            let delayed = Task {
                try await Task.sleep(for: .milliseconds(350))
                if isEnabled, operation != nil, progress == nil { activity = "Checking iCloud…" }
            }
            defer { delayed.cancel() }
            let cloud = await downloadedCopy()
            guard !Task.isCancelled else { return }
            guard let cloud else {
                status = .problem("Waiting for iCloud to download shortcuts. Keyski will retry automatically.")
                activity = nil
                operation = nil
                return
            }
            if needsPush {
                needsPush = false
                push(cloud)
            } else {
                applyPull(cloud, modified: modified)
                if manual, case .synced = status, writeID == nil { push(cloud) }
            }
            if writeID == nil {
                if case .synced = status { updateUploadStatus() }
                finish()
            }
        }
    }

    private func push(_ cloud: CloudRead, quitting: Bool = false) {
        switch CloudSync.planPush(local: currentDocument(), cloud: cloud, base: lastDocument, includeSnapping: includesSnapping) {
        case .upToDate:
            if case .ok(let doc, let data) = cloud { remember(doc, data) }
            status = .synced(Date())
        case .write(let doc):
            write(doc, quitting: quitting)
        case .merge(let merged):
            backUpLocalFile(reason: "before-icloud")
            apply(merged)
            write(CloudSync.outgoing(local: merged, cloud: cloudDocument(cloud), includeSnapping: includesSnapping), quitting: quitting)
        case .hold(let why):
            status = .problem(why)
        }
    }

    private func applyPull(_ cloud: CloudRead, modified: Date?) {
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
            let note = count == 0 ? nil : "\(count) shortcut\(count == 1 ? "" : "s") merged from another Mac"
            write(CloudSync.outgoing(local: merged, cloud: cloudDocument(cloud), includeSnapping: includesSnapping), note: note)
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

    private nonisolated static func read(_ cloudURL: URL) -> CloudRead {
        let fm = FileManager.default
        let placeholder = cloudURL.deletingLastPathComponent().appendingPathComponent(".rules.json.icloud")
        let exists = fm.fileExists(atPath: cloudURL.path)
        var data: Data?
        if exists {
            let values = try? cloudURL.resourceValues(forKeys: [.fileSizeKey, .ubiquitousItemDownloadingStatusKey])
            if values?.ubiquitousItemDownloadingStatus == .notDownloaded { return .downloading }
            let size = values?.fileSize ?? 0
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

    private func write(_ doc: KeyskiDocument, note: String? = nil, quitting: Bool = false) {
        let url = cloudURL
        let save: @Sendable () throws -> Data = {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try RuleStore.encode(doc)
            try Self.coordinatedWrite(data, to: url)
            return data
        }
        if quitting {
            didWrite(Result(catching: save), doc: doc, note: note)
            return
        }
        let id = UUID()
        writeID = id
        // Avoid flashing a banner on every quick, debounced local edit.
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            if writeID == id { activity = "Saving shortcuts to iCloud Drive…" }
        }
        writes.async {
            let result = Result(catching: save)
            Task { @MainActor in
                guard self.writeID == id else { return }
                self.writeID = nil
                self.didWrite(result, doc: doc, note: note)
                self.finish()
            }
        }
    }

    /// A coordinated save can finish before iCloud Drive sends the bytes to Apple.
    /// The existing three-second poll rechecks pending uploads without blocking edits.
    @discardableResult
    private func updateUploadStatus() -> Bool {
        let values = try? URL(fileURLWithPath: cloudURL.path).resourceValues(forKeys: [
            .isUbiquitousItemKey, .ubiquitousItemIsUploadedKey,
            .ubiquitousItemIsUploadingKey, .ubiquitousItemUploadingErrorKey
        ])
        if let error = values?.ubiquitousItemUploadingError {
            status = .problem("Couldn't upload shortcuts: \(error.localizedDescription)")
            return true
        }
        if values?.isUbiquitousItem == true, values?.ubiquitousItemIsUploaded == false {
            let message = values?.ubiquitousItemIsUploading == true
                ? "Uploading shortcuts to iCloud…" : "Waiting for iCloud to upload shortcuts…"
            if status != .waiting(message) { status = .waiting(message) }
            return true
        }
        return false
    }

    private func didWrite(_ result: Result<Data, Error>, doc: KeyskiDocument, note: String?) {
        switch result {
        case .success(let data):
            remember(doc, data)
            lastModified = nil
            if !updateUploadStatus() { status = .synced(Date(), note: note) }
        case .failure(let error):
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
    private nonisolated static func coordinatedRead(_ url: URL) -> Data? {
        var data: Data?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { data = try? Data(contentsOf: $0) }
        if let error { Log.sync.error("iCloud read failed: \(error.localizedDescription, privacy: .public)") }
        return data
    }

    private nonisolated static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do { try data.write(to: target, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }
}
