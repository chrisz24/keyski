import AppKit
import KeyskiKit
import SwiftUI

/// AppKit shell: a menu bar item that's always there, and one main window. Keyski is a menu bar app
/// (LSUIElement); it shows in the Dock only while its window is open.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let model: AppModel
    private var window: NSWindow?
    private var settingsWindow: NSWindow?
    private var reportWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var launchedAtLogin = false

    init(model: AppModel) {
        self.model = model
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Opened by "Open at Login": start quietly in the menu bar.
        if let event = NSAppleEventManager.shared().currentAppleEvent {
            launchedAtLogin = event.eventID == kAEOpenApplication
                && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !model.environment.isDemo { AppUpdater.shared.start() }
        NSApp.mainMenu = makeMainMenu()
        if !model.environment.isDemo { setUpStatusItem() }  // One menu bar icon, the real app's.
        model.openSettings = { [weak self] in self?.showSettings() }
        model.openIssueReport = { [weak self] in self?.showIssueReport() }
        model.start()
        observeModel()
        if !launchedAtLogin || !model.accessibilityGranted || model.tapFailed { showWindow() }
    }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - Window

    @objc func showWindow() {
        if window == nil {
            let hosting = NSHostingController(rootView: MainView(model: model))
            hosting.sceneBridgingOptions = [.toolbars, .title]
            let window = NSWindow(contentViewController: hosting)
            window.title = model.environment.isDemo ? "Keyski (Demo)" : "Keyski"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.setContentSize(NSSize(width: 860, height: 560))
            window.contentMinSize = NSSize(width: 720, height: 420)
            window.setFrameAutosaveName(model.environment.isDemo ? "KeyskiDemo" : "KeyskiMain")
            window.isReleasedWhenClosed = false
            window.delegate = self
            if !window.setFrameUsingName(window.frameAutosaveName) { window.center() }
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        model.cancelRecording()
        // Back to a menu-bar-only app once all windows are closed, so no stray Dock icon lingers.
        let closing = notification.object as? NSWindow
        if closing === reportWindow { reportWindow = nil }
        let stillOpen = [window, settingsWindow, reportWindow].contains { $0 != nil && $0 !== closing && $0!.isVisible }
        if !stillOpen { NSApp.setActivationPolicy(.accessory) }
    }

    @objc private func showIssueReport() {
        model.cancelRecording()
        if reportWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: IssueReportView(model: model)))
            window.title = "Request Support"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 560, height: 560))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            reportWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        reportWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: model))
            hosting.sceneBridgingOptions = [.toolbars, .title]
            let window = NSWindow(contentViewController: hosting)
            window.title = "Keyski Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.setContentSize(NSSize(width: 700, height: 540))
            window.contentMinSize = NSSize(width: 660, height: 460)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// A recorder must never capture keys typed into another app.
    func applicationDidResignActive(_ notification: Notification) { model.cancelRecording() }

    // MARK: - Menu bar item

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        let symbol = switch model.status {
        case .running: "keyboard"
        case .paused, .needsPermission: "keyboard.badge.ellipsis"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Keyski")
        image?.isTemplate = true
        statusItem?.button?.image = image
        statusItem?.button?.appearsDisabled = model.status != .running
        let state = switch model.status {
        case .running: "Keyski: on"
        case .paused: "Keyski: paused"
        case .needsPermission: "Keyski: needs permission"
        }
        if case .problem = model.syncStatus { statusItem?.button?.toolTip = state + " · iCloud sync problem" }
        else { statusItem?.button?.toolTip = state }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let title = switch model.status {
        case .running: "Keyski is on"
        case .paused: "Keyski is paused"
        case .needsPermission: "Keyski needs permission"
        }
        let status = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if model.status == .needsPermission {
            menu.addItem(withTitle: "Set Up Permissions…", action: #selector(showOnboarding), keyEquivalent: "").target = self
        } else {
            let toggle = NSMenuItem(title: "Active", action: #selector(togglePause), keyEquivalent: "")
            toggle.state = model.isPaused ? .off : .on
            toggle.target = self
            menu.addItem(toggle)
        }
        if let holder = model.secureInputHolder, model.status == .running {
            let warning = NSMenuItem(title: "Shortcuts paused: \(holder.name) has Secure Input on", action: nil, keyEquivalent: "")
            warning.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Secure Input")
            warning.toolTip = "macOS sends keys to no other app while a password field or secure typing is active. Keyski works again once it's off."
            warning.isEnabled = false
            menu.addItem(warning)
        }
        if case .problem(let why) = model.syncStatus {
            let problem = NSMenuItem(title: "iCloud sync: \(why)", action: nil, keyEquivalent: "")
            problem.image = NSImage(systemSymbolName: "exclamationmark.icloud", accessibilityDescription: "iCloud sync problem")
            problem.isEnabled = false
            menu.addItem(problem)
            menu.addItem(withTitle: "Open iCloud Settings…", action: #selector(showSettings), keyEquivalent: "").target = self
        } else if case .synced(_, let note?) = model.syncStatus {
            let item = NSMenuItem(title: "iCloud: \(note)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        if let activity = model.lastActivity {
            let item = NSMenuItem(title: "Last: \(describe(activity))", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())
        // The app in front while the menu is open is the one the user was just in.
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != Bundle.main.bundleIdentifier,
           let url = front.bundleURL, let app = AppInfo(url: url) {
            let item = NSMenuItem(title: "New Shortcut in \(app.name)…", action: #selector(newShortcutInApp(_:)), keyEquivalent: "")
            item.representedObject = app.bundleID
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Open Keyski…", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(submenu(makeHelpMenu(), title: "Help"))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Keyski", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    /// "⌥⇧4 → ⇧⌘4 in Jump Desktop, 2 min ago"
    private func describe(_ activity: EventEngine.Activity) -> String {
        let result = switch activity.result {
        case .remap(let combo): combo.description
        case .menu(let path): path.joined(separator: " › ")
        case .window(let action): action.title
        case .disable: "nothing"
        case nil: "passed through"
        }
        var text = "\(activity.trigger.description) → \(result)"
        if let service = activity.service { text += " from \(service.name)" }
        else if let app = activity.app { text += " in \(AppCatalog.name(for: app, in: model.document))" }
        let ago = RelativeDateTimeFormatter().localizedString(for: activity.date, relativeTo: Date())
        return "\(text), \(ago)"
    }

    @objc private func togglePause() { model.isPaused.toggle() }

    @objc private func showOnboarding() {
        showWindow()
        model.showOnboarding = true
    }

    @objc private func newShortcutInApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), let app = AppInfo(url: url) else { return }
        showWindow()
        if model.document.apps[id] == nil { model.addApp(app) } else { model.selection = .app(id) }
        model.addRule(to: .app(id))
    }

    @objc private func newShortcut() {
        showWindow()
        model.addRule(to: model.selection ?? .allApps)
    }

    @objc private func importRules() {
        showWindow()
        FileActions.importRules(model)
    }

    @objc private func exportRules() { FileActions.exportRules(model) }

    /// Keeps the menu bar icon in step with the model.
    private func observeModel() {
        withObservationTracking {
            _ = model.status
            _ = model.syncStatus
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.updateStatusIcon()
                self?.observeModel()
            }
        }
    }

    // MARK: - Main menu

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Keyski", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        AppUpdater.shared.addCheckItem(to: appMenu)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Keyski", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Keyski", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenu(appMenu, title: "Keyski"))

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "New Shortcut", action: #selector(newShortcut), keyEquivalent: "n").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "Import Shortcuts…", action: #selector(importRules), keyEquivalent: "o").target = self
        file.addItem(withTitle: "Export Shortcuts…", action: #selector(exportRules), keyEquivalent: "e").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(submenu(file, title: "File"))

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(submenu(edit, title: "Edit"))

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        main.addItem(submenu(windowMenu, title: "Window"))
        NSApp.windowsMenu = windowMenu

        let help = makeHelpMenu()
        main.addItem(submenu(help, title: "Help"))
        NSApp.helpMenu = help
        return main
    }

    /// Each parent needs its own menu instance. Only the main one gets macOS Help search.
    private func makeHelpMenu() -> NSMenu {
        let help = NSMenu(title: "Help")
        help.addItem(withTitle: "About Keyski", action: #selector(showAbout), keyEquivalent: "").target = self
        AppUpdater.shared.addCheckItem(to: help)
        help.addItem(withTitle: "Request Support…", action: #selector(showIssueReport), keyEquivalent: "").target = self
        return help
    }

    @objc private func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    private func submenu(_ menu: NSMenu, title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}
