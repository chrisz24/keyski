import AppKit
import KeyskiKit
import Observation
import ServiceManagement
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
    case allApps
    case windows
    case app(String)
}

/// Which recorder field is listening for a key press.
struct RecordingTarget: Equatable {
    enum Field { case trigger, action }
    var ruleID: UUID
    var field: Field
}

enum EngineStatus: Equatable {
    case running, paused, needsPermission
}

/// Where the model keeps per-Mac settings and its iCloud copy. `demo` (for `--demo` and `--capture`) keeps
/// everything in a throwaway preferences domain and temporary folder, and never starts the event tap.
@MainActor
struct AppEnvironment {
    var defaults: UserDefaults
    var cloudURL: URL
    var iCloudDriveURL: URL
    var isDemo: Bool

    static let live = AppEnvironment(defaults: .standard, cloudURL: CloudSync.defaultCloudURL,
                                     iCloudDriveURL: CloudSync.iCloudDriveURL, isDemo: false)

    static func demo() -> AppEnvironment {
        let suite = "com.zikopoulos.keyski.demo"
        UserDefaults().removePersistentDomain(forName: suite)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keyski-demo-\(UUID().uuidString)")
        let drive = folder.appendingPathComponent("iCloud Drive")
        try? FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        return AppEnvironment(defaults: UserDefaults(suiteName: suite) ?? .standard,
                              cloudURL: drive.appendingPathComponent("Keyski/rules.json"), iCloudDriveURL: drive, isDemo: true)
    }
}

@MainActor @Observable
final class AppModel {
    private(set) var document: KeyskiDocument
    private(set) var notes: [UUID: RuleNotes] = [:]
    var replacements: [TextReplacement] {
        didSet {
            defaults.set(try? JSONEncoder().encode(replacements), forKey: "textReplacements")
            updateReplacements()
        }
    }

    private func updateReplacements() {
        engine.setReplacements(document.isPaused ? [] : replacements)
    }

    var selection: SidebarItem? = .allApps
    private(set) var recording: RecordingTarget?
    private(set) var accessibilityGranted = Permission.accessibility.isGranted
    private(set) var inputMonitoringGranted = Permission.inputMonitoring.isGranted
    private(set) var engineRunning = false
    /// Set when Accessibility is on but the tap still can't be created (then Input Monitoring is needed).
    private(set) var tapFailed = false
    var errorMessage: String?
    /// The last thing the engine did with a key (a matched shortcut), for the menu bar menu.
    private(set) var lastActivity: EventEngine.Activity?
    /// The app holding Secure Input (a password field, Terminal's Secure Keyboard Entry…): while it's on,
    /// macOS sends no keys to any event tap, so no shortcut works. Nil when it's off.
    private(set) var secureInputHolder: SecureInput.Holder?
    /// Set when the shortcuts file is from a newer Keyski: nothing is saved over it.
    private(set) var saveBlocked: String?
    /// Set when the local shortcuts file couldn't be read and was set aside: iCloud sync then forgets its merge
    /// base, so the next pull restores the iCloud shortcuts instead of pushing the empty set as deletions.
    @ObservationIgnored private var localFileReset = false
    var showOnboarding = false
    /// These windows are owned by the app delegate.
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var openIssueReport: () -> Void = {}
    /// The rule whose editor sheet is open.
    var editingRuleID: UUID?

    let store: RuleStore
    let environment: AppEnvironment
    private var defaults: UserDefaults { environment.defaults }
    private let engine = EventEngine()
    @ObservationIgnored private let windowManager = WindowManager()
    @ObservationIgnored private lazy var snapper = SnapController(windows: windowManager)
    @ObservationIgnored private var permissionTimer: Timer?
    @ObservationIgnored private var localMonitor: Any?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var syncTick = 0

    init(store: RuleStore = RuleStore(url: RuleStore.defaultURL), environment: AppEnvironment = .live) {
        self.store = store
        self.environment = environment
        resizeWindowsOnMove = environment.defaults.object(forKey: DefaultsKey.resizeWindowsOnMove) as? Bool ?? true
        scaleBetweenDisplays = environment.defaults.object(forKey: DefaultsKey.scaleBetweenDisplays) as? Bool ?? true
        restoreSizeOnDrag = environment.defaults.object(forKey: DefaultsKey.restoreSizeOnDrag) as? Bool ?? true
        replacements = environment.defaults.data(forKey: "textReplacements").flatMap {
            try? JSONDecoder().decode([TextReplacement].self, from: $0)
        } ?? [TextReplacement(trigger: "date", kind: .date, isEnabled: false)]
        remoteSettings = Self.loadRemoteSettings(environment.defaults)
        do {
            document = try store.load()
        } catch let error as KeyskiDocumentError {
            // A newer Keyski's file (a higher format, or an action this build doesn't know): leave it untouched
            // (opening it in that version again loses nothing) and don't save over it from this one.
            Log.record(.loadFailed, error: error)
            document = KeyskiDocument()
            saveBlocked = "Your shortcuts were saved by a newer version of Keyski. This version can't read them "
                + "(\(error.localizedDescription)), so it won't save any changes. Install the newer Keyski to use them."
            errorMessage = saveBlocked
        } catch {
            Log.record(.loadFailed, error: error)
            document = KeyskiDocument()
            localFileReset = true
            let moved = try? store.quarantine()
            errorMessage = "Keyski couldn't read its saved shortcuts (\(error.localizedDescription)). "
                + "It started with none\(moved.map { " and kept the old file as \($0.lastPathComponent)" } ?? "")."
        }
        notes = RuleNotes.compute(for: document.rules)
    }

    // MARK: - Lifecycle

    func start() {
        if environment.isDemo { startDemo(); return }
        windowManager.resizeOnMove = resizeWindowsOnMove
        windowManager.scaleBetweenDisplays = scaleBetweenDisplays
        snapper.restoreSizeOnDrag = restoreSizeOnDrag
        let windows = windowManager
        engine.setMenuHandler { path, app in AppMenus.run(path, bundleID: app) }
        engine.setWindowHandler { action in windows.perform(action) }
        engine.setActivityHandler { [weak self] activity in self?.lastActivity = activity }
        engine.update(index: RuleIndex(document))
        updateReplacements()
        engine.setFrontmost(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        engine.setLayout(KeyboardLayout.current())
        engine.setRemoteSettings(remoteSettings)
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [engine] _ in
            engine.forgetSources()
        })
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [engine] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            engine.setFrontmost(app?.bundleIdentifier)
        })
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"), object: nil, queue: .main) { [engine] _ in
            KeyNames.refreshCurrent()
            MainActor.assumeIsolated { engine.setLayout(KeyboardLayout.current()) }
        })
        refreshPermissions()
        if !accessibilityGranted { showOnboarding = true }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                refreshPermissions()
                syncTick += 1
                if syncTick % 3 == 0 { sync.pull() }
            }
        }
        permissionTimer?.tolerance = 0.3
        if localFileReset { sync.forgetBase() }
        if saveBlocked != nil { sync.suspended = "Paused: this Mac's shortcuts are from a newer Keyski." }
        sync.pull()
    }

    func stop() {
        if pendingSave != nil { saveNow() }
        sync.flush()
        engine.stop()
        permissionTimer?.invalidate()
    }

    /// `--demo`: everything but the event tap, window moves and the menu bar's permission polling.
    private func startDemo() {
        simulateEngine(running: true)
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.sync.pull() }
        }
    }

    /// For `--demo` and `--capture`: show the app as if the tap were (or weren't) running, without starting it.
    func simulateEngine(running: Bool) {
        accessibilityGranted = running
        inputMonitoringGranted = running
        engineRunning = running
    }

    #if KEYSKI_DEV
    /// For `--capture` only: Remote Desktop settings for the screenshots, never saved.
    func simulateRemoteSettings(_ settings: RemoteSettings) { remoteSettings = settings }

    /// For `--capture` only: Secure Input held by an app and macOS tiling on, as the screens would show them.
    func simulateSecureInput(_ holder: SecureInput.Holder?) { secureInputHolder = holder }
    func simulateSystemTiling(_ on: Bool) { systemTilingOn = on }
    #endif

    /// Polled every second: starts the tap as soon as permission arrives, and stops it if it's revoked.
    func refreshPermissions() {
        guard !environment.isDemo else { return }
        // Assign only on change: every assignment to an observed property re-renders the views reading it.
        let accessibility = Permission.accessibility.isGranted
        if accessibility != accessibilityGranted { accessibilityGranted = accessibility }
        let inputMonitoring = Permission.inputMonitoring.isGranted
        if inputMonitoring != inputMonitoringGranted { inputMonitoringGranted = inputMonitoring }
        if accessibilityGranted {
            if !engine.isRunning {
                engine.stop()
                tapFailed = !engine.start()
            }
        } else if engine.isRunning || tapFailed {
            engine.stop()
            tapFailed = false
        }
        if engine.isRunning != engineRunning {
            Log.engine.notice("engine \(self.engine.isRunning ? "running" : "stopped", privacy: .public) (accessibility \(self.accessibilityGranted), input monitoring \(self.inputMonitoringGranted))")
        }
        if engine.isRunning != engineRunning { engineRunning = engine.isRunning }
        updateSnapper()
        let holder = SecureInput.current()
        if holder != secureInputHolder { secureInputHolder = holder; engine.resetText() }
    }

    private func updateSnapper() {
        snapper.update(settings: document.snapping, active: accessibilityGranted && !document.isPaused)
    }

    var status: EngineStatus {
        if !engineRunning { return .needsPermission }
        return document.isPaused ? .paused : .running
    }

    var isPaused: Bool {
        get { document.isPaused }
        set {
            Log.record(newValue ? .paused : .resumed)
            mutate { $0.isPaused = newValue }
        }
    }

    // MARK: - Editing

    /// Every change goes through here: saves the file, updates the engine and (unless the change came from
    /// iCloud) sends it to iCloud.
    /// Typing a note changes the document on every keystroke; the file is written once the edits pause.
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Writes rules.json now (also on quit, imports, deletes and changes from iCloud).
    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        if let saveBlocked {
            errorMessage = saveBlocked
            return
        }
        do {
            try store.save(document)
        } catch {
            errorMessage = "Keyski couldn't save your shortcuts: \(error.localizedDescription)"
            Log.failure(.saveFailed, error: error, logger: Log.store)
        }
    }

    private func mutate(fromCloud: Bool = false, saveAtOnce: Bool = false, _ change: (inout KeyskiDocument) -> Void) {
        var doc = document
        change(&doc)
        guard doc != document else { return }
        let pauseChanged = document.isPaused != doc.isPaused
        document = doc
        if pauseChanged { updateReplacements() }
        notes = RuleNotes.compute(for: doc.rules)
        engine.update(index: RuleIndex(doc))
        updateSnapper()
        if fromCloud || saveAtOnce { saveNow() } else { scheduleSave() }
        if saveBlocked != nil { return }
        if !fromCloud { sync.schedulePush() }
    }

    func rules(for item: SidebarItem) -> [Rule] {
        switch item {
        // Window shortcuts live on the Windows page only.
        case .allApps: document.allAppsRules.filter { $0.action?.windowAction == nil }
        case .windows: document.windowRules
        case .app(let id): document.rules(forApp: id)
        }
    }

    /// All-apps rules that are active in `bundleID` (shown greyed under an app).
    func inheritedRules(for bundleID: String) -> [Rule] {
        rules(for: .allApps).filter { $0.scope.includes(bundleID) }
    }

    func rule(_ id: UUID) -> Rule? { document.rules.first { $0.id == id } }

    func update(_ id: UUID, _ change: (inout Rule) -> Void) {
        mutate { doc in
            guard let i = doc.rules.firstIndex(where: { $0.id == id }) else { return }
            change(&doc.rules[i])
        }
    }

    func replace(_ rule: Rule) { update(rule.id) { $0 = rule } }

    /// Adds an empty rule to the selected scope and starts recording its trigger.
    func addRule(to item: SidebarItem, menuPath: [String]? = nil) {
        let scope: RuleScope = switch item {
        case .allApps, .windows: .everywhere
        case .app(let id): .apps(bundleIDs: [id])
        }
        let rule = Rule(action: item == .windows ? .window(.maximize) : menuPath.map(RuleAction.menu), scope: scope)
        mutate { $0.rules.append(rule) }
        startRecording(RecordingTarget(ruleID: rule.id, field: .trigger))
    }

    func delete(_ ids: Set<UUID>, undoManager: UndoManager?) {
        let removed = document.rules.enumerated().filter { ids.contains($0.element.id) }
        guard !removed.isEmpty else { return }
        if let recording, ids.contains(recording.ruleID) { stopRecording() }
        mutate(saveAtOnce: true) { $0.rules.removeAll { ids.contains($0.id) } }
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.mutate { doc in
                    for (offset, rule) in removed { doc.rules.insert(rule, at: min(offset, doc.rules.count)) }
                }
            }
        }
        undoManager?.setActionName(removed.count == 1 ? "Delete Shortcut" : "Delete Shortcuts")
    }

    func duplicate(_ id: UUID) {
        guard let i = document.rules.firstIndex(where: { $0.id == id }) else { return }
        var copy = document.rules[i]
        copy.id = UUID()
        mutate { $0.rules.insert(copy, at: i + 1) }
    }

    /// Reorders within one sidebar list. Order matters only between rules with the same trigger.
    func move(in item: SidebarItem, from source: IndexSet, to destination: Int) {
        let visible = rules(for: item).map(\.id)
        var reordered = visible
        reordered.move(fromOffsets: source, toOffset: destination)
        mutate { doc in
            let slots = doc.rules.indices.filter { visible.contains(doc.rules[$0].id) }
            let byID = Dictionary(doc.rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (slot, id) in zip(slots, reordered) { if let rule = byID[id] { doc.rules[slot] = rule } }
        }
    }

    /// Turns an all-apps rule off in one app (adds it to the rule's exceptions).
    func exclude(_ id: UUID, from bundleID: String) {
        update(id) { rule in
            if case .allApps(var except) = rule.scope, !except.contains(bundleID) {
                except.append(bundleID)
                rule.scope = .allApps(except: except)
            }
        }
    }

    /// Copies an All Apps shortcut into one app with the same keys, then records what it does there.
    func override(_ id: UUID, in bundleID: String) {
        guard let source = rule(id) else { return }
        let copy = Rule(trigger: source.trigger, action: source.action, scope: .apps(bundleIDs: [bundleID]))
        mutate { $0.rules.append(copy) }
        if source.action?.windowAction == nil {
            startRecording(RecordingTarget(ruleID: copy.id, field: .action))
        }
    }

    // MARK: - Apps

    var sidebarApps: [String] {
        var ids = Set(document.apps.keys)
        for rule in document.rules { if case .apps(let list) = rule.scope { ids.formUnion(list) } }
        return ids.sorted { AppCatalog.name(for: $0, in: document).localizedStandardCompare(AppCatalog.name(for: $1, in: document)) == .orderedAscending }
    }

    func addApp(_ app: AppInfo, select: Bool = true) {
        mutate { $0.apps[app.bundleID] = app.name }
        if select { selection = .app(app.bundleID) }
    }

    /// Removes an app from the sidebar: deletes rules that only target it and drops it from every other rule.
    func removeApp(_ bundleID: String) {
        if selection == .app(bundleID) { selection = .allApps }
        mutate { doc in
            doc.apps[bundleID] = nil
            doc.rules = doc.rules.compactMap { rule in
                var rule = rule
                switch rule.scope {
                case .apps(let ids):
                    let rest = ids.filter { $0 != bundleID }
                    if rest.isEmpty { return nil }
                    rule.scope = .apps(bundleIDs: rest)
                case .allApps(let except):
                    rule.scope = .allApps(except: except.filter { $0 != bundleID })
                }
                return rule
            }
        }
    }

    func rememberName(of app: AppInfo) {
        if document.apps[app.bundleID] == nil { mutate { $0.apps[app.bundleID] = app.name } }
    }

    // MARK: - Windows

    /// macOS's own "drag windows to screen edges to tile" (Desktop & Dock), which fights drag-to-snap.
    private(set) var systemTilingOn = AppModel.readSystemTiling()

    var resizeWindowsOnMove: Bool {
        didSet {
            defaults.set(resizeWindowsOnMove, forKey: DefaultsKey.resizeWindowsOnMove)
            windowManager.resizeOnMove = resizeWindowsOnMove
        }
    }

    var scaleBetweenDisplays: Bool {
        didSet {
            defaults.set(scaleBetweenDisplays, forKey: DefaultsKey.scaleBetweenDisplays)
            windowManager.scaleBetweenDisplays = scaleBetweenDisplays
            updateSnapper()
        }
    }

    var restoreSizeOnDrag: Bool {
        didSet {
            defaults.set(restoreSizeOnDrag, forKey: DefaultsKey.restoreSizeOnDrag)
            snapper.restoreSizeOnDrag = restoreSizeOnDrag
        }
    }

    var snapping: SnapSettings { document.snapping }

    func setSnappingEnabled(_ on: Bool) { mutate { $0.snapping.isEnabled = on } }

    func setSnapZone(_ zone: SnapZone, to action: WindowAction?) { mutate { $0.snapping.zones[zone] = action } }

    func resetSnapZones() { mutate { $0.snapping.zones = SnapSettings.defaultZones } }

    /// Adds the recommended window shortcuts that don't clash with existing ones; returns how many.
    @discardableResult
    func addRecommendedWindowShortcuts() -> Int {
        var added = 0
        mutate { added = $0.addRecommendedWindowShortcuts() }
        return added
    }

    func setWindowAction(_ id: UUID, _ action: WindowAction) {
        stopRecording()
        update(id) { $0.action = .window(action) }
    }

    private static func readSystemTiling() -> Bool {
        let value = CFPreferencesCopyAppValue("EnableTilingByEdgeDrag" as CFString, "com.apple.WindowManager" as CFString)
        return (value as? Bool) ?? true
    }

    /// Turns off macOS's own drag-to-edge tiling (Desktop & Dock › "Drag windows to screen edges to tile",
    /// and its top-edge fill), so only Keyski acts when a window is dragged to an edge. Only on a click.
    func turnOffSystemTiling() {
        let domain = "com.apple.WindowManager" as CFString
        for key in ["EnableTilingByEdgeDrag", "EnableTopTilingByEdgeDrag"] {
            CFPreferencesSetAppValue(key as CFString, kCFBooleanFalse, domain)
        }
        CFPreferencesAppSynchronize(domain)
        systemTilingOn = Self.readSystemTiling()
        Log.store.info("Turned off macOS edge tiling at the user's request")
    }

    /// macOS's tiling setting, read when the Windows page appears or Keyski comes to the front (not every tick).
    func refreshSystemTiling() {
        let on = Self.readSystemTiling()
        if on != systemTilingOn { systemTilingOn = on }
    }

    func openDesktopSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    // MARK: - Recording

    func startRecording(_ target: RecordingTarget) {
        let previous = recording
        stopRecording()
        if let previous, previous.ruleID != target.ruleID { discardIfEmpty(previous.ruleID) }
        recording = target
        let viaTap = engine.record { [weak self] combo in self?.finishRecording(target, combo) }
        if !viaTap {
            // No tap (no permission yet): record from the app's own key events. System shortcuts like
            // ⌘Space won't reach the app this way, but everything else does.
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let mods = Modifiers(eventFlags: UInt64(event.modifierFlags.rawValue))
                let combo: KeyCombo? = (event.keyCode == KeyNames.escape && mods.isEmpty) ? nil : KeyCombo(keyCode: event.keyCode, modifiers: mods)
                MainActor.assumeIsolated { self?.finishRecording(target, combo) }
                return nil
            }
        }
    }

    /// Esc, click-away or closing the editor: stops recording, and drops a just-added row that never got
    /// any keys (an empty row does nothing and would otherwise linger as "Unfinished").
    func cancelRecording() {
        let target = recording
        stopRecording()
        if let target { discardIfEmpty(target.ruleID) }
    }

    private func discardIfEmpty(_ id: UUID) {
        guard let rule = rule(id), rule.trigger == nil, rule.action == nil else { return }
        mutate { $0.rules.removeAll { $0.id == id } }
    }

    /// For the editor switching what a rule becomes: the row stays even while it's still empty.
    func stopRecordingKeepingRow() { stopRecording() }

    private func stopRecording() {
        engine.cancelRecording()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        recording = nil
    }

    private func finishRecording(_ target: RecordingTarget, _ combo: KeyCombo?) {
        guard recording == target else { return }
        stopRecording()
        guard let combo else { return }
        var nextTarget: RecordingTarget?
        update(target.ruleID) { rule in
            switch target.field {
            case .trigger:
                rule.trigger = combo
                if rule.action == nil { nextTarget = RecordingTarget(ruleID: rule.id, field: .action) }
            case .action:
                rule.action = .remap(combo)
            }
        }
        if let nextTarget { startRecording(nextTarget) }
    }

    /// Adds or removes one modifier on a rule's trigger or remapped keys (does nothing if no key is set).
    func toggleModifier(_ modifier: Modifiers, field: RecordingTarget.Field, ruleID: UUID) {
        stopRecording()
        update(ruleID) { rule in
            switch field {
            case .trigger:
                rule.trigger?.modifiers.formSymmetricDifference(modifier)
            case .action:
                if case .remap(var combo) = rule.action {
                    combo.modifiers.formSymmetricDifference(modifier)
                    rule.action = .remap(combo)
                }
            }
        }
    }

    // MARK: - Remote desktop

    /// Per Mac (UserDefaults): which remote-desktop services and changes are on.
    private(set) var remoteSettings: RemoteSettings

    func updateRemoteSettings(_ change: (inout RemoteSettings) -> Void) {
        change(&remoteSettings)
        if let data = try? JSONEncoder().encode(remoteSettings) { defaults.set(data, forKey: DefaultsKey.remoteSettings) }
        engine.setRemoteSettings(remoteSettings)
    }

    private static func loadRemoteSettings(_ defaults: UserDefaults) -> RemoteSettings {
        if let data = defaults.data(forKey: DefaultsKey.remoteSettings), let settings = try? JSONDecoder().decode(RemoteSettings.self, from: data) {
            return settings
        }
        var settings = RemoteSettings()
        // The earlier single switch for the Jump fix.
        if let old = defaults.object(forKey: DefaultsKey.fixRemoteKeys) as? Bool { settings.set(.jumpShiftOptionNumbers, for: .jumpDesktop, on: old) }
        return settings
    }

    /// Whether a service's Mac-side helper is on this Mac.
    func isInstalled(_ service: RemoteService) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: service.helperBundleID) != nil
    }

    // MARK: - iCloud sync

    /// iCloud sync's state and file work (CloudSyncController); the views use these.
    @ObservationIgnored private(set) lazy var sync: CloudSyncController = {
        let sync = CloudSyncController(environment: environment, localURL: store.url)
        sync.currentDocument = { [unowned self] in document }
        sync.apply = { [unowned self] doc in mutate(fromCloud: true) { $0 = doc } }
        return sync
    }()

    var syncEnabled: Bool { sync.isEnabled }
    var syncSnapping: Bool { sync.includesSnapping }
    var syncStatus: CloudSyncController.Status { sync.status }
    var cloudURL: URL { sync.cloudURL }
    var iCloudDriveAvailable: Bool { sync.driveAvailable }

    func enableSync(_ start: CloudSyncController.Start, cloud: CloudRead, replaceUnreadable: Bool = false) {
        if saveBlocked != nil {
            errorMessage = "iCloud sync can't be turned on while this Mac's shortcuts are from a newer Keyski. Install the newer Keyski first."
            return
        }
        if let problem = sync.enable(start, cloud: cloud, replaceUnreadable: replaceUnreadable) { errorMessage = problem }
    }

    func disableSync() { sync.disable() }
    func setSyncSnapping(_ on: Bool) { sync.setIncludesSnapping(on) }
    func syncNow() { sync.syncNow() }

    // MARK: - Import / export

    func exportRules(to url: URL) {
        do {
            try RuleStore.encode(document).write(to: url, options: .atomic)
        } catch {
            errorMessage = "Couldn't export: \(error.localizedDescription)"
        }
    }

    func readImport(from url: URL) -> KeyskiDocument? {
        do {
            return try RuleStore.decode(Data(contentsOf: url))
        } catch {
            errorMessage = "\(url.lastPathComponent) isn't a Keyski shortcuts file: \(error.localizedDescription)"
            return nil
        }
    }

    func applyImport(_ imported: KeyskiDocument, replace: Bool) {
        stopRecording()
        if replace { backUpLocalFile(reason: "before-import") }
        mutate(saveAtOnce: true) { doc in
            if replace {
                let paused = doc.isPaused
                doc = imported
                doc.isPaused = paused
            } else {
                doc = doc.merging(imported)
            }
        }
        selection = .allApps
    }

    /// Copies the shortcuts file aside (newest five kept) before something replaces its contents.
    private func backUpLocalFile(reason: String) {
        guard FileManager.default.fileExists(atPath: store.url.path) else { return }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let folder = store.url.deletingLastPathComponent()
        try? FileManager.default.copyItem(at: store.url, to: folder.appendingPathComponent("rules.json.\(reason)-\(stamp)"))
        RuleStore.pruneBackups(in: folder, prefix: "rules.json.\(reason)-", keep: 5)
    }

    // MARK: - Launch at login

    var launchAtLogin: Bool {
        get { environment.isDemo ? defaults.bool(forKey: DefaultsKey.demoLaunchAtLogin) : SMAppService.mainApp.status == .enabled }
        set {
            if environment.isDemo { defaults.set(newValue, forKey: DefaultsKey.demoLaunchAtLogin); return }
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                errorMessage = "Couldn't change Open at Login: \(error.localizedDescription)"
            }
        }
    }

    var launchAtLoginNeedsApproval: Bool { !environment.isDemo && SMAppService.mainApp.status == .requiresApproval }
}

/// An app as shown in the sidebar and app pickers.
struct AppInfo: Identifiable, Hashable {
    var bundleID: String
    var name: String
    var id: String { bundleID }

    init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }

    init?(url: URL) {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        bundleID = id
        name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

@MainActor
enum AppCatalog {
    private static var icons: [String: NSImage] = [:]

    static func name(for bundleID: String, in document: KeyskiDocument) -> String {
        if let name = document.apps[bundleID] { return name }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID), let info = AppInfo(url: url) { return info.name }
        return bundleID
    }

    static func icon(for bundleID: String) -> NSImage {
        if let cached = icons[bundleID] { return cached }
        let icon: NSImage = if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.icon(forFile: url.path)
        } else {
            NSWorkspace.shared.icon(for: .application)
        }
        icons[bundleID] = icon
        return icon
    }

    /// Regular (Dock) apps running now, by name, without Keyski itself.
    static func runningApps() -> [AppInfo] {
        let own = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> AppInfo? in
                guard let id = app.bundleIdentifier, id != own, seen.insert(id).inserted else { return nil }
                return AppInfo(bundleID: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Lets the user pick any app from /Applications.
    static func chooseApp() -> AppInfo? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.prompt = "Add App"
        panel.message = "Choose an app to give its own shortcuts."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return AppInfo(url: url)
    }
}
