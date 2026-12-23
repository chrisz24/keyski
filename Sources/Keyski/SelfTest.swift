#if KEYSKI_DEV  // Development builds only (see main.swift).
import AppKit
import CoreGraphics
import KeyskiKit
import Synchronization

/// `Keyski --selftest`: an end-to-end check of the real event tap. It installs the engine with test rules
/// on keys nobody uses (F13–F20), posts synthetic key events into the system's event stream, and watches
/// what comes out the other side with a second, listen-only tap. Needs Accessibility for the process that
/// runs it. Prints PASS/FAIL per check and exits non-zero on any failure.
@MainActor
enum SelfTest {
    struct Seen: Equatable, CustomStringConvertible {
        var keyCode: UInt16
        var down: Bool
        var modifiers: Modifiers
        var isRepeat: Bool
        var tagged: Bool
        /// The text the event types (only compared when the expectation sets it).
        var text: String? = nil
        var description: String {
            "\(KeyCombo(keyCode: keyCode, modifiers: modifiers)) \(down ? "down" : "up")\(isRepeat ? " (repeat)" : "")\(tagged ? " [keyski]" : "")\(text.map { " \"\($0)\"" } ?? "")"
        }
    }

    nonisolated static let seen = Mutex<[Seen]>([])
    nonisolated static let testKeys: Set<UInt16> = [40, 64, 79, 80, 90, 105, 106, 107, 113]
    /// Key codes whose typed text is captured too.
    nonisolated static let textKeys: Set<UInt16> = [40]

    static func run() -> Int32 {
        guard AXIsProcessTrusted() else {
            report(["FAIL: this process has no Accessibility permission, so it can't install an event tap."])
            return 2
        }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown.app"
        let F13: UInt16 = 105, F14: UInt16 = 107, F15: UInt16 = 113, F16: UInt16 = 106, F17: UInt16 = 64
        let F18: UInt16 = 79, F19: UInt16 = 80, F20: UInt16 = 90
        let rules = [
            Rule(trigger: KeyCombo(keyCode: F19), action: .remap(KeyCombo(keyCode: F18, modifiers: .option))),
            Rule(trigger: KeyCombo(keyCode: F17), action: .remap(KeyCombo(keyCode: F16)), scope: .apps(bundleIDs: ["invalid.keyski.selftest"])),
            Rule(trigger: KeyCombo(keyCode: F20), action: .remap(KeyCombo(keyCode: F13)), scope: .apps(bundleIDs: [front])),
            Rule(trigger: KeyCombo(keyCode: F20), action: .remap(KeyCombo(keyCode: F16))), // loses to the app rule
            Rule(trigger: KeyCombo(keyCode: F14), action: .disable),
            Rule(trigger: KeyCombo(keyCode: F15, modifiers: .command), action: .remap(KeyCombo(keyCode: F16, modifiers: .control))),
            Rule(trigger: KeyCombo(keyCode: F19, modifiers: [.control, .option]), action: .remap(KeyCombo(keyCode: 40, modifiers: .shift))),
            Rule(trigger: KeyCombo(keyCode: F17, modifiers: .option), action: .window(.leftHalf)),
        ]

        let engine = EventEngine()
        // Window actions are recorded, not run: the frontmost window belongs to whoever runs the test.
        let windowActions = Mutex<[WindowAction]>([])
        engine.setWindowHandler { action in windowActions.withLock { $0.append(action) } }
        engine.update(index: RuleIndex(rules: rules))
        engine.setFrontmost(front)
        engine.setLayout(KeyboardLayout.current())
        guard engine.start() else {
            report(["FAIL: couldn't create the event tap (Input Monitoring may be off)."])
            return 2
        }
        defer { engine.stop() }

        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        // The observer swallows the test keys, so nothing it sees reaches the frontmost app.
        guard let observer = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                               eventsOfInterest: mask, callback: observe, userInfo: nil) else {
            report(["FAIL: couldn't create the observer tap."])
            return 2
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, observer, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: observer, enable: true)
        defer { CGEvent.tapEnable(tap: observer, enable: false); CFMachPortInvalidate(observer) }

        let poster = CGEventSource(stateID: .privateState)
        func post(_ key: UInt16, _ down: Bool, _ mods: Modifiers = [], repeating: Bool = false) {
            guard let e = CGEvent(keyboardEventSource: poster, virtualKey: key, keyDown: down) else { return }
            e.flags = CGEventFlags(rawValue: mods.rawValue)
            if repeating { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
            e.post(tap: .cghidEventTap)
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }

        var results: [(String, Bool, String)] = []
        func check(_ name: String, _ send: () -> Void, expect: [Seen]) {
            seen.withLock { $0 = [] }
            send()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let got = seen.withLock { $0 }
            results.append((name, got == expect, got.map(\.description).joined(separator: ", ")))
        }

        check("All-apps remap F19 → ⌥F18, with key repeat", {
            post(F19, true); post(F19, true, repeating: true); post(F19, false)
        }, expect: [Seen(keyCode: F18, down: true, modifiers: .option, isRepeat: false, tagged: true),
                    Seen(keyCode: F18, down: true, modifiers: .option, isRepeat: true, tagged: true),
                    Seen(keyCode: F18, down: false, modifiers: .option, isRepeat: false, tagged: true)])
        check("Rule for another app leaves F17 alone", { post(F17, true); post(F17, false) },
              expect: [Seen(keyCode: F17, down: true, modifiers: [], isRepeat: false, tagged: false),
                       Seen(keyCode: F17, down: false, modifiers: [], isRepeat: false, tagged: false)])
        check("Rule for the frontmost app (\(front)) beats the all-apps rule: F20 → F13", { post(F20, true); post(F20, false) },
              expect: [Seen(keyCode: F13, down: true, modifiers: [], isRepeat: false, tagged: true),
                       Seen(keyCode: F13, down: false, modifiers: [], isRepeat: false, tagged: true)])
        check("Disabled shortcut F14 is swallowed", { post(F14, true); post(F14, false) }, expect: [])
        check("Combo ⌘F15 → ⌃F16, key-up after ⌘ is released", { post(F15, true, .command); post(F15, false) },
              expect: [Seen(keyCode: F16, down: true, modifiers: .control, isRepeat: false, tagged: true),
                       Seen(keyCode: F16, down: false, modifiers: .control, isRepeat: false, tagged: true)])
        check("Plain F15 (no ⌘) passes through", { post(F15, true); post(F15, false) },
              expect: [Seen(keyCode: F15, down: true, modifiers: [], isRepeat: false, tagged: false),
                       Seen(keyCode: F15, down: false, modifiers: [], isRepeat: false, tagged: false)])

        check("Remap to a letter types the right character: ⌃⌥F19 → ⇧K", { post(F19, true, [.control, .option]); post(F19, false, [.control, .option]) },
              expect: [Seen(keyCode: 40, down: true, modifiers: .shift, isRepeat: false, tagged: true, text: "K"),
                       Seen(keyCode: 40, down: false, modifiers: .shift, isRepeat: false, tagged: true, text: "K")])

        windowActions.withLock { $0 = [] }
        check("Window shortcut ⌥F17 runs Left Half once per press, keys swallowed", {
            post(F17, true, .option); post(F17, true, .option, repeating: true); post(F17, false, .option)
        }, expect: [])
        let ran = windowActions.withLock { $0 }
        if ran != [.leftHalf] { results[results.count - 1] = (results.last!.0, false, "window actions run: \(ran)") }

        let path = ["Format", "Font", "Test Command"]
        let menuCalls = Mutex<[[String]]>([])
        engine.setMenuHandler { titles, bundleID in
            if bundleID == front { menuCalls.withLock { $0.append(titles) } }
        }
        engine.update(index: RuleIndex(rules: [
            Rule(trigger: KeyCombo(keyCode: F14), action: .menu(path), scope: .apps(bundleIDs: [front]))
        ]))
        check("Menu shortcut runs once and swallows repeat and release", {
            post(F14, true); post(F14, true, repeating: true); post(F14, false)
        }, expect: [])
        if menuCalls.withLock({ $0 }) != [path] { results[results.count - 1].1 = false }
        engine.update(index: .empty)
        check("Paused (empty rules): F19 passes through", { post(F19, true); post(F19, false) },
              expect: [Seen(keyCode: F19, down: true, modifiers: [], isRepeat: false, tagged: false),
                       Seen(keyCode: F19, down: false, modifiers: [], isRepeat: false, tagged: false)])

        // Interpret the actual edit in a private text view. Never post deletion or text to the active app.
        let snippet = TextReplacement(trigger: ";hi", text: "Hello from Keyski! 🌎 Café")
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 100))
        view.string = "Before ;hi"
        view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        for event in engine.replacementEvents(snippet) where event.type == .keyDown {
            if let key = NSEvent(cgEvent: event) { view.interpretKeyEvents([key]) }
        }
        results.append(("Text replacement preserves surrounding text and Unicode", view.string == "Before " + snippet.text, view.string))

        results += windowChecks()
        results += syncChecks()

        var lines = results.map { name, ok, got in "\(ok ? "PASS" : "FAIL"): \(name)\(ok ? "" : "  — saw: [\(got)]")" }
        let failed = results.filter { !$0.1 }.count
        lines.append(failed == 0 ? "selftest: all \(results.count) checks passed" : "selftest: \(failed) of \(results.count) checks failed")
        report(lines)
        return failed == 0 ? 0 : 1
    }

    /// Exercise the controller against a delayed placeholder in a disposable Drive.
    static func syncChecks() -> [(String, Bool, String)] {
        let env = AppEnvironment.demo()
        let root = env.iCloudDriveURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }
        let sync = CloudSyncController(environment: env, localURL: root.appendingPathComponent("local.json"))
        let folder = env.cloudURL.deletingLastPathComponent()
        let placeholder = folder.appendingPathComponent(".rules.json.icloud")
        func wait(_ done: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(3)
            while !done(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.03)) }
            return done()
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: placeholder)
            var local = KeyskiDocument(rules: [])
            let cloud = KeyskiDocument(rules: [Rule(trigger: KeyCombo(keyCode: 105), action: .disable)])
            sync.currentDocument = { local }
            sync.apply = { local = $0 }
            var error: String?
            func start() {
                sync.prepareToEnable { _, copy in
                    error = sync.enable(.useCloud, cloud: copy)
                } failed: { error = $0 }
            }
            start()
            let visible = wait { sync.progress?.contains("Downloading") == true }
            sync.cancelSetup()
            let cancelled = sync.progress == nil && !sync.isEnabled
            start()
            let resumed = wait { sync.progress?.contains("Downloading") == true }
            try RuleStore.encode(cloud).write(to: env.cloudURL)
            try FileManager.default.removeItem(at: placeholder)
            let applied = wait { sync.isEnabled && sync.progress == nil } && local == cloud
            sync.syncNow()
            let manual = sync.progress != nil && wait { sync.progress == nil }
            local.rules = []
            sync.schedulePush()
            let saved = wait {
                guard let data = try? Data(contentsOf: env.cloudURL) else { return false }
                return (try? RuleStore.decode(data)) == local && sync.progress == nil
            }
            sync.disable()
            return [("iCloud download shows progress and cancels", visible && cancelled, error ?? ""),
                    ("iCloud setup resumes when the file arrives", resumed && applied, error ?? ""),
                    ("Sync Now clears progress", manual, error ?? ""),
                    ("iCloud saves local edits", saved, error ?? "")]
        } catch {
            return [("iCloud sync progress", false, error.localizedDescription)]
        }
    }

    /// Moves a window of a helper process (this binary with `--selftest-window`) through the Accessibility
    /// API and checks where it lands. Never touches anyone else's windows.
    static func windowChecks() -> [(String, Bool, String)] {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        helper.arguments = ["--selftest-window"]
        do { try helper.run() } catch { return [("Window moves", false, "couldn't start the helper: \(error)")] }
        defer { helper.terminate() }

        let app = AXUIElementCreateApplication(helper.processIdentifier)
        var window: AXUIElement?
        for _ in 0..<50 where window == nil {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
               let list = value as? [AXUIElement] { window = list.first }
        }
        guard let window, let start = WindowManager.frame(of: window),
              let screen = WindowManager.screen(for: start, in: WindowManager.screens()) else {
            return [("Window moves", false, "the helper's window never appeared")]
        }

        let manager = WindowManager()
        var results: [(String, Bool, String)] = []
        func verifyFrame(_ name: String, expect: CGRect) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            let got = WindowManager.frame(of: window) ?? .zero
            // Apps and macOS may trim a point or two (a window can't overlap the Dock by even one row).
            let close = abs(got.minX - expect.minX) <= 2 && abs(got.minY - expect.minY) <= 2
                && abs(got.width - expect.width) <= 2 && abs(got.height - expect.height) <= 2
            results.append(("Window: \(name)", close, "expected \(expect), got \(got)"))
        }
        func check(_ action: WindowAction, expect: CGRect) {
            let before = WindowManager.frame(of: window) ?? .zero
            manager.apply(action, to: window, current: before)
            verifyFrame(action.title, expect: expect)
        }
        let v = screen.visible
        manager.resizeOnMove = false
        check(.topLeft, expect: CGRect(origin: v.origin, size: start.size))
        check(.restore, expect: start)
        let displays = WindowManager.screens()
        if displays.count > 1, let i = displays.firstIndex(of: screen) {
            let other = displays[(i + 1) % displays.count]
            let moved = WindowAction.move(start, from: v, to: other.visible)
            check(.nextDisplay, expect: moved)
            check(.previousDisplay, expect: start)
            check(.restore, expect: start)

            check(.maximize, expect: v)
            check(.nextDisplay, expect: other.visible)
            check(.previousDisplay, expect: v)
            check(.restore, expect: start)

            // Simulate a title-bar drop on the other display without moving the user's pointer.
            let snapper = SnapController(windows: manager)
            let drop = CGPoint(x: other.visible.midX, y: other.visible.minY + 80)
            let origin = CGPoint(x: drop.x - start.width / 2, y: drop.y - 10)
            WindowManager.setPosition(origin, of: window)
            snapper.finishDrop(window, start: start, from: screen, before: start, at: drop)
            verifyFrame("Scale on drop", expect: CGRect(x: drop.x - moved.width / 2, y: origin.y,
                                                        width: moved.width, height: moved.height))
            manager.setFrame(start, of: window, from: moved)
            verifyFrame("Return after drop", expect: start)
        }
        manager.resizeOnMove = true
        let half = WindowAction.place(CGRect(x: 0, y: 0, width: 0.5, height: 1), in: v)
        check(.leftHalf, expect: half)
        if displays.count == 1 {
            check(.leftHalf, expect: half)
            let right = WindowAction.place(CGRect(x: 0.5, y: 0, width: 0.5, height: 1), in: v)
            check(.rightHalf, expect: right)
            check(.rightHalf, expect: right)
        } else if let repeated = WindowAction.leftHalf.shortcutFrame(current: half, on: screen, displays: displays) {
            check(.leftHalf, expect: repeated)
        }
        // Continue on the original display even if the second press crossed to a neighbor.
        check(.restore, expect: start)
        check(.bottomRight, expect: WindowAction.place(CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5), in: v))
        check(.lastThird, expect: WindowAction.place(CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1), in: v))
        check(.maximize, expect: v)
        check(.restore, expect: start)
        let pid = helper.processIdentifier
        let path = ["Format", "Font", "Test Command"]
        let found = AppMenus.paths(pid: pid).contains(path)
        let skipped = !AppMenus.press(path, pid: pid, canPress: { false })
        let pressed = AppMenus.press(path, pid: pid, canPress: { true })
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
        results.append(("Read and invoke a nested menu in the helper", found && skipped && pressed && title as? String == "Invoked 1",
                        "found=\(found), pressed=\(pressed), title=\(title as? String ?? "-")"))
        return results
    }

    @MainActor private final class MenuTarget: NSObject {
        var count = 0
        @objc func invoke() {
            count += 1
            NSApp.windows.first { $0.title == "Keyski self-test" || $0.title.hasPrefix("Invoked") }?.title = "Invoked \(count)"
        }
    }

    /// The helper side: one ordinary, resizable window, shown without taking focus.
    static func showTestWindow() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 520, height: 320),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.title = "Keyski self-test"
        let bar = NSMenu()
        bar.addItem(withTitle: "Keyski", action: nil, keyEquivalent: "").submenu = NSMenu(title: "Keyski")
        let format = NSMenu(title: "Format")
        bar.addItem(withTitle: "Format", action: nil, keyEquivalent: "").submenu = format
        let font = NSMenu(title: "Font")
        format.addItem(withTitle: "Font", action: nil, keyEquivalent: "").submenu = font
        let target = MenuTarget()
        font.addItem(withTitle: "Test Command", action: #selector(MenuTarget.invoke), keyEquivalent: "").target = target
        app.mainMenu = bar
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { exit(0) }
        withExtendedLifetime(target) { app.run() }
        exit(0)
    }

    /// Prints, and also writes to `--selftest-out PATH` when given (for runs started with `open`, which
    /// have no terminal; that's how the installed app tests its own Accessibility grant).
    static func report(_ lines: [String]) {
        let text = lines.joined(separator: "\n") + "\n"
        print(text, terminator: "")
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--selftest-out"), args.count > i + 1 {
            try? text.write(toFile: args[i + 1], atomically: true, encoding: .utf8)
        }
    }
}

private func observe(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
    guard type == .keyDown || type == .keyUp, SelfTest.testKeys.contains(keyCode) else { return Unmanaged.passUnretained(event) }
    let s = SelfTest.Seen(keyCode: keyCode, down: type == .keyDown, modifiers: Modifiers(eventFlags: event.flags.rawValue),
                          isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                          tagged: event.getIntegerValueField(.eventSourceUserData) == EventEngine.tag,
                          text: SelfTest.textKeys.contains(keyCode) ? typedText(event) : nil)
    SelfTest.seen.withLock { $0.append(s) }
    return nil
}

private func typedText(_ event: CGEvent) -> String {
    var length = 0
    var chars = [UniChar](repeating: 0, count: 8)
    event.keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &length, unicodeString: &chars)
    return String(utf16CodeUnits: chars, count: length)
}
#endif
