#if KEYSKI_DEV  // Development builds only (see main.swift).
import AppKit
import KeyskiKit
import SwiftUI

/// `--capture DIR`: draws every screen of the app, in light and dark, into `DIR/mac-<screen>-<mode>.png`, then quits.
/// The screens use the demo shortcuts and settings (never the real rules file or preferences), start no event tap, and are drawn in
/// windows ordered behind every other window, so nothing covers what's on screen. Used for design reviews.
@MainActor
enum Capture {
    static func run(into folder: URL) -> Int32 {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.accessory)
        var failures = 0
        for mode in ["light", "dark"] {
            let appearance = NSAppearance(named: mode == "dark" ? .darkAqua : .aqua)
            for screen in screens() {
                let model = demoModel()
                screen.prepare(model)
                let url = folder.appendingPathComponent("mac-\(screen.name)-\(mode).png")
                if !render(screen.view(model), title: screen.title, size: screen.size, appearance: appearance, to: url) {
                    print("capture: couldn't draw \(screen.name) (\(mode))")
                    failures += 1
                }
                model.cancelRecording()
            }
        }
        print("capture: \(screens().count * 2 - failures) screenshots in \(folder.path)")
        return failures == 0 ? 0 : 1
    }

    private struct Screen {
        var name: String
        var size: NSSize
        var title = "Keyski"
        var prepare: (AppModel) -> Void = { _ in }
        var view: (AppModel) -> AnyView
    }

    private static let main = NSSize(width: 860, height: 560)
    private static let settings = NSSize(width: 700, height: 540)
    private static let chat = Demo.chat

    private static func screens() -> [Screen] {
        let mainView: (AppModel) -> AnyView = { AnyView(MainView(model: $0)) }
        func settingsView(_ section: SettingsSection, service: RemoteService? = nil) -> (AppModel) -> AnyView {
            { AnyView(SettingsView(model: $0, section: section, service: service)) }
        }
        func settingsScreen(_ name: String, _ section: SettingsSection, service: RemoteService? = nil) -> Screen {
            Screen(name: name, size: settings, title: service?.name ?? section.title, view: settingsView(section, service: service))
        }
        return [
            Screen(name: "all-apps", size: main, view: mainView),
            Screen(name: "app-google-chat", size: main, prepare: { $0.selection = .app(chat) }, view: mainView),
            Screen(name: "menu-shortcut", size: main, prepare: { $0.selection = .app("com.apple.finder") }, view: mainView),
            Screen(name: "app-empty", size: main, prepare: { $0.selection = .app("com.apple.Safari") }, view: mainView),
            Screen(name: "recording", size: main, prepare: { model in
                if let rule = model.document.allAppsRules.first {
                    model.startRecording(RecordingTarget(ruleID: rule.id, field: .action))
                }
            }, view: mainView),
            Screen(name: "windows", size: main, prepare: { $0.selection = .windows }, view: mainView),
            Screen(name: "paused", size: main, prepare: { $0.isPaused = true }, view: mainView),
            Screen(name: "needs-permission", size: main, prepare: { $0.simulateEngine(running: false) }, view: mainView),
            Screen(name: "narrow", size: NSSize(width: 720, height: 420), view: mainView),
            Screen(name: "unfinished", size: main, prepare: { model in
                model.addRule(to: .allApps)
                model.stopRecordingKeepingRow()
            }, view: mainView),
            Screen(name: "app-unfinished-hidden", size: main, prepare: { model in
                model.addRule(to: .allApps)
                model.stopRecordingKeepingRow()
                model.selection = .app("com.apple.Safari")
            }, view: mainView),
            Screen(name: "secure-input", size: main, prepare: { $0.simulateSecureInput(SecureInput.Holder(pid: nil, name: "1Password")) }, view: mainView),
            Screen(name: "windows-tiling", size: main, prepare: { model in
                model.selection = .windows
                model.simulateSystemTiling(true)
            }, view: mainView),
            Screen(name: "rule-editor", size: NSSize(width: 460, height: 520), title: "Edit Shortcut", view: { model in
                AnyView(RuleEditor(model: model, original: model.document.allAppsRules[1]))
            }),
            Screen(name: "onboarding", size: NSSize(width: 520, height: 460), title: "Welcome to Keyski", prepare: { $0.simulateEngine(running: false) },
                   view: { AnyView(OnboardingView(model: $0)) }),
            settingsScreen("settings-general", .general),
            settingsScreen("settings-permissions", .permissions),
            settingsScreen("settings-remote-desktop", .remoteDesktop),
            settingsScreen("settings-remote-jump", .remoteDesktop, service: .jumpDesktop),
            {
                var screen = settingsScreen("settings-remote-jump-no-remaps", .remoteDesktop, service: .jumpDesktop)
                screen.prepare = { model in
                    var remote = RemoteSettings()
                    remote.set(.leaveKeysAlone, for: .jumpDesktop, on: true)
                    model.simulateRemoteSettings(remote)
                }
                return screen
            }(),
            settingsScreen("settings-icloud", .iCloud),
            settingsScreen("settings-file", .file),
            settingsScreen("settings-about", .about),
            Screen(name: "report-issue", size: NSSize(width: 560, height: 560), title: "Report an Issue",
                   view: { AnyView(IssueReportView(model: $0)) }),
        ]
    }

    private static func demoModel() -> AppModel {
        let model = Demo.model()
        model.simulateRemoteSettings(RemoteSettings())
        return model
    }

    private static func render(_ view: AnyView, title: String, size: NSSize, appearance: NSAppearance?, to url: URL) -> Bool {
        let hosting = NSHostingController(rootView: view)
        hosting.sceneBridgingOptions = [.toolbars, .title]
        let window = CaptureWindow(contentViewController: hosting)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.appearance = appearance
        window.setContentSize(size)
        // On the main display (screencapture can't draw a window that's off every display), but ordered behind
        // every other window, so it never covers anything the person is using.
        if let screen = NSScreen.main { window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40)) }
        window.orderBack(nil)
        let deadline = Date().addingTimeInterval(1.2)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        defer { window.orderOut(nil); window.close() }
        // screencapture draws the window as the window server composites it (materials, vibrancy, accent colours).
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "-o", "-l\(window.windowNumber)", url.path]
        let errors = Pipe()
        shot.standardError = errors
        guard (try? shot.run()) != nil else { return false }
        shot.waitUntilExit()
        if shot.terminationStatus != 0 { FileHandle.standardError.write(errors.fileHandleForReading.readDataToEndOfFile()) }
        return shot.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path)
    }
}


/// Drawn as the active window (blue switches, coloured traffic lights) though it sits behind everything.
private final class CaptureWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// Made-up shortcuts for `--demo` and `--capture`, in a throwaway rules file with the demo environment.
@MainActor
enum Demo {
    static let chat = "com.google.Chrome.app.pommaclcbfghclhalboakcipcmmndhcj"

    static func model() -> AppModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("keyski-demo-\(UUID().uuidString).json")
        let store = RuleStore(url: url)
        try? store.save(document())
        let model = AppModel(store: store, environment: .demo())
        model.simulateEngine(running: true)
        return model
    }

    static func document() -> KeyskiDocument {
        var doc = KeyskiDocument(apps: [chat: "Google Chat", "com.apple.Safari": "Safari", "com.apple.finder": "Finder"])
        func combo(_ key: UInt16, _ mods: Modifiers) -> KeyCombo { KeyCombo(keyCode: key, modifiers: mods) }
        doc.rules = [
            Rule(trigger: combo(21, [.option, .shift]), action: .remap(combo(21, [.command, .shift])), note: "Screenshot from the iPad"),
            Rule(trigger: combo(105, []), action: .remap(combo(49, [.command])), note: "Spotlight on F13"),
            Rule(trigger: combo(115, []), action: .remap(combo(126, [.command]))),
            Rule(trigger: combo(119, []), action: .remap(combo(125, [.command])), isEnabled: false),
            Rule(trigger: combo(13, [.command]), action: .remap(combo(4, [.command])), scope: .apps(bundleIDs: [chat]), note: "Hide instead of close"),
            Rule(trigger: combo(17, [.command, .shift]), action: .remap(combo(45, [.command])), scope: .apps(bundleIDs: [chat])),
            Rule(trigger: combo(40, [.control, .option]), action: .menu(["View", "Sort By", "Date Modified"]),
                 scope: .apps(bundleIDs: ["com.apple.finder"])),
            Rule(trigger: combo(51, [.command]), action: .remap(combo(51, [.command, .option])), scope: .apps(bundleIDs: ["com.apple.finder"])),
        ]
        doc.addRecommendedWindowShortcuts()
        return doc
    }
}
#endif
