import AppKit
import CoreGraphics
import KeyskiKit
import Synchronization

/// The keyboard event tap. It runs on its own thread (so a busy UI can never make macOS time the tap out),
/// swallows triggers and posts the mapped events.
///
/// Feedback loops: events Keyski posts carry `EventEngine.tag` in their source user data. They're posted at
/// the HID level (some apps, Chrome among them, ignore shortcuts posted at the session level), so they pass
/// through this tap again, and the tag lets them straight through: remaps never chain (A→B plus B→C
/// sends B for A).
/// `@unchecked Sendable`: every mutable property is behind a `Mutex`; `source` and `tag` never change.
final class EventEngine: @unchecked Sendable {
    /// Marks events Keyski posted ("KEYSKI" in ASCII).
    static let tag: Int64 = 0x4B45_5953_4B49

    /// One thing Keyski did with a key (for "Last action" in the menu bar). Only matched shortcuts produce
    /// one, never plain typing, and it's kept in memory only.
    struct Activity: Sendable, Equatable {
        var trigger: KeyCombo
        var result: RuleAction?
        var app: String?
        var service: RemoteService?
        var date: Date
    }

    private struct State {
        var policy = TapPolicy()
        var matcher = TextMatcher()
        var frontmost: String?
        var recorder: (@MainActor @Sendable (KeyCombo?) -> Void)?
        var menuHandler: (@MainActor @Sendable ([String], String) -> Void)?
        var windowHandler: (@MainActor @Sendable (WindowAction) -> Void)?
        var activityHandler: (@MainActor @Sendable (Activity) -> Void)?
        /// For the text of posted events (snapshotted on the main thread, used on the tap thread).
        var layout: KeyboardLayout?
        /// How keys from remote-desktop services are treated (see `RemoteSettings`).
        var remote = RemoteSettings()
        /// Source process ID → the remote-desktop service it belongs to (nil: none), looked up once per process.
        /// Cleared when it grows past `maxSources`, so a reused process ID is looked up again.
        var sources: [Int64: RemoteService?] = [:]
        var timeouts = 0
    }

    /// The tap and its thread's run loop. CF types aren't Sendable; these are created once in `start()` and
    /// only read (to enable, disable and stop) afterwards, always under `tapRef`'s lock.
    private struct TapRef: @unchecked Sendable {
        let port: CFMachPort
        let runLoop: CFRunLoop?
    }

    private static let maxSources = 64
    private let state = Mutex(State())
    private let tapRef = Mutex<TapRef?>(nil)
    private let debugLog = DebugLog.openIfEnabled()
    private let source = CGEventSource(stateID: .privateState)

    var isRunning: Bool { tapRef.withLock { $0.map { CGEvent.tapIsEnabled(tap: $0.port) } ?? false } }

    /// Creates and starts the tap. Fails (returns false) when Keyski doesn't have Accessibility permission.
    @discardableResult
    func start() -> Bool {
        if tapRef.withLock({ $0 != nil }) { return true }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: eventTapCallback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Log.record(.tapFailed)
            Log.engine.error("event tap couldn't be created (Accessibility or Input Monitoring missing)")
            return false
        }
        nonisolated(unsafe) let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var threadRunLoop: CFRunLoop?
        let thread = Thread {
            threadRunLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Keyski event tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        let ref = TapRef(port: port, runLoop: threadRunLoop)
        tapRef.withLock { $0 = ref }
        CGEvent.tapEnable(tap: port, enable: true)
        Log.record(.tapStarted)
        Log.engine.notice("event tap started")
        return true
    }

    func stop() {
        resetText()
        guard let ref = tapRef.withLock({ ref in defer { ref = nil }; return ref }) else { return }
        CGEvent.tapEnable(tap: ref.port, enable: false)
        CFMachPortInvalidate(ref.port)
        if let loop = ref.runLoop { CFRunLoopStop(loop) }
        Log.record(.tapStopped)
        Log.engine.notice("event tap stopped")
    }

    func update(index: RuleIndex) { state.withLock { $0.policy.remapper.index = index } }
    func setReplacements(_ rules: [TextReplacement]) {
        let matcher = TextMatcher(rules)
        state.withLock { $0.matcher = matcher }
    }

    func resetText() { state.withLock { $0.matcher.reset() } }

    func setFrontmost(_ bundleID: String?) { state.withLock { $0.frontmost = bundleID; $0.matcher.reset() } }
    func setLayout(_ layout: KeyboardLayout?) { state.withLock { $0.layout = layout; $0.matcher.reset() } }
    func setRemoteSettings(_ settings: RemoteSettings) { state.withLock { $0.remote = settings } }
    func setMenuHandler(_ handler: @escaping @MainActor @Sendable ([String], String) -> Void) {
        state.withLock { $0.menuHandler = handler }
    }
    func setWindowHandler(_ handler: @escaping @MainActor @Sendable (WindowAction) -> Void) { state.withLock { $0.windowHandler = handler } }
    func setActivityHandler(_ handler: @escaping @MainActor @Sendable (Activity) -> Void) { state.withLock { $0.activityHandler = handler } }

    /// Forgets which remote-desktop service each process belongs to (when apps quit, process IDs get reused).
    func forgetSources() { state.withLock { $0.sources.removeAll() } }

    /// Captures the next key press (with modifiers) and hands it to `handler` on the main thread; Escape
    /// without modifiers cancels (nil). Returns false when the tap isn't running.
    func record(_ handler: @escaping @MainActor @Sendable (KeyCombo?) -> Void) -> Bool {
        guard isRunning else { return false }
        state.withLock { $0.recorder = handler; $0.policy.isRecording = true }
        return true
    }

    func cancelRecording() { state.withLock { $0.recorder = nil; $0.policy.isRecording = false } }

    // MARK: - Tap callback (event-tap thread)

    fileprivate func handle(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            resetText()
            let count = state.withLock { s in s.timeouts += 1; return s.timeouts }
            if let ref = tapRef.withLock({ $0 }) { CGEvent.tapEnable(tap: ref.port, enable: true) }
            Log.record(type == .tapDisabledByTimeout ? .tapTimeout : .tapDisabled)
            Log.engine.error("event tap was disabled by macOS (\(type == .tapDisabledByTimeout ? "timeout" : "user input", privacy: .public), #\(count)); re-enabled")
            return Unmanaged.passUnretained(event)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            resetText()
            return Unmanaged.passUnretained(event)
        case .keyDown, .keyUp:
            break
        default:
            // flagsChanged: modifier-only remaps aren't supported, so modifiers always pass through.
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.tag { return Unmanaged.passUnretained(event) }

        let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let modifiers = Modifiers(eventFlags: event.flags.rawValue)
        let combo = KeyCombo(keyCode: keyCode, modifiers: modifiers)
        let keyEvent = KeyEvent(type == .keyDown ? .down : .up, keyCode: keyCode, modifiers: modifiers,
                                isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        let firstDown = keyEvent.phase == .down && !keyEvent.isRepeat

        let (service, leaveAlone, alternate) = firstDown ? remoteTreatment(of: combo, pid: event.getIntegerValueField(.eventSourceUnixProcessID))
                                                         : (nil, false, nil)
        let app = firstDown ? effectiveApp(for: combo, alternate: alternate) : state.withLock { $0.frontmost }

        let (outcome, recorder, layout, replacement) = state.withLock { s in
            let outcome = s.policy.handle(keyEvent, frontmostApp: app, alternate: alternate, leaveAlone: leaveAlone)
            var match: TextReplacement?
            if type == .keyDown && s.matcher.active {
                if firstDown, !leaveAlone, outcome.decision == .passThrough, combo.isPlainTyping,
                   s.frontmost != nil, s.frontmost != Bundle.main.bundleIdentifier,
                   ![36, 48, 51, 76].contains(keyCode) {
                    let input = Self.character(event, combo: combo, layout: s.layout)
                    match = s.matcher.accept(input, at: ProcessInfo.processInfo.systemUptime)
                } else {
                    s.matcher.reset()
                }
            }
            return (outcome, s.recorder, s.layout, match)
        }
        if let replacement {
            for edit in replacementEvents(replacement) { edit.tapPostEvent(proxy) }
        }
        if let recorded = outcome.recorded {
            state.withLock { $0.recorder = nil }
            if let recorder { DispatchQueue.main.async { recorder(recorded) } }
        }
        if firstDown, outcome.recorded == nil, outcome.decision != .passThrough { report(combo, outcome.decision, app: app, service: service) }
        debugLog?.write(combo: combo, keyEvent: keyEvent, app: app, service: service, decision: outcome.decision)

        switch outcome.decision {
        case .passThrough:
            return Unmanaged.passUnretained(event)
        case .swallow:
            return nil
        case .menu(let path):
            if let app, let handler = state.withLock({ $0.menuHandler }) {
                DispatchQueue.main.async { handler(path, app) }
            }
            return nil
        case .window(let action):
            if let handler = state.withLock({ $0.windowHandler }) { DispatchQueue.main.async { handler(action) } }
            return nil
        case .post(let out):
            return post(out, layout: layout) ? nil : Unmanaged.passUnretained(event)
        }
    }

    private static func character(_ event: CGEvent, combo: KeyCombo, layout: KeyboardLayout?) -> String {
        if combo.keyCode == 49 { return " " }
        var units = [UniChar](repeating: 0, count: 8)
        var length = 0
        event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length, unicodeString: &units)
        if length > 0 { return String(decoding: units.prefix(length), as: UTF16.self) }
        let text = layout?.text(for: combo.keyCode, modifiers: combo.modifiers) ?? ""
        return event.flags.contains(.maskAlphaShift) ? text.uppercased() : text
    }

    /// Queue the entire edit before returning the original Space. Posting at this
    /// tap keeps the edit ahead of fast typing and bypasses our own remapper.
    func replacementEvents(_ rule: TextReplacement) -> [CGEvent] {
        var events: [CGEvent] = []
        func append(_ key: UInt16, _ units: [UInt16] = []) -> Bool {
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { return false }
                event.flags = []
                event.setIntegerValueField(.eventSourceUserData, value: Self.tag)
                if !units.isEmpty {
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                }
                events.append(event)
            }
            return true
        }
        for _ in rule.trigger {
            guard append(KeyCode.delete, [0x7F]) else { return [] }
        }
        // Quartz keyboard events carry at most 20 UTF-16 units. Keep scalar pairs intact.
        var chunk: [UInt16] = []
        for scalar in rule.expanded().unicodeScalars {
            if chunk.count + scalar.utf16.count > 20 {
                guard append(0, chunk) else { return [] }
                chunk.removeAll(keepingCapacity: true)
            }
            chunk.append(contentsOf: scalar.utf16)
        }
        guard !chunk.isEmpty, append(0, chunk) else { return [] }
        return events
    }

    /// How a key from a remote-desktop service is read (Settings › Remote Desktop Support).
    private func remoteTreatment(of combo: KeyCombo, pid: Int64) -> (RemoteService?, Bool, KeyCombo?) {
        let (settings, cached) = state.withLock { ($0.remote, $0.sources[pid]) }
        let service: RemoteService?
        if let cached {
            service = cached
        } else {
            service = Self.remoteService(pid: pid)
            state.withLock { s in
                if s.sources.count >= Self.maxSources { s.sources.removeAll() }
                s.sources[pid] = .some(service)
            }
        }
        guard let service else { return (nil, false, nil) }
        let (leaveAlone, alternate) = settings.treatment(of: combo, from: service)
        return (service, leaveAlone, alternate)
    }

    /// The app a rule is matched against. A Chromium browser in front may really be one of its installed web
    /// apps (Google Chat, …); that's only looked up when a rule for this key depends on the app.
    private func effectiveApp(for combo: KeyCombo, alternate: KeyCombo?) -> String? {
        let (front, needsApp) = state.withLock { s in
            (s.frontmost, !s.policy.isRecording
                && (s.policy.remapper.index.dependsOnApp(combo) || alternate.map(s.policy.remapper.index.dependsOnApp) == true))
        }
        guard needsApp, let front, WebApps.hosts.contains(front) else { return front }
        return WebApps.effectiveApp(frontmost: front, frontWindowOwner: Self.frontWindowOwner())
    }

    private func report(_ combo: KeyCombo, _ decision: RemapDecision, app: String?, service: RemoteService?) {
        guard let handler = state.withLock({ $0.activityHandler }) else { return }
        let result: RuleAction? = switch decision {
        case .post(let out): .remap(KeyCombo(keyCode: out.keyCode, modifiers: out.modifiers))
        case .menu(let path): .menu(path)
        case .window(let action): .window(action)
        case .swallow: .disable
        case .passThrough: nil
        }
        let activity = Activity(trigger: combo, result: result, app: app, service: service, date: Date())
        DispatchQueue.main.async { handler(activity) }
    }

    /// Posts a mapped key. Returns false if the event couldn't be made (the original then goes through).
    private func post(_ out: KeyEvent, layout: KeyboardLayout?) -> Bool {
        guard let mapped = CGEvent(keyboardEventSource: source, virtualKey: out.keyCode, keyDown: out.phase == .down) else { return false }
        mapped.flags = CGEventFlags(rawValue: out.modifiers.rawValue | Self.implicitFlags(for: out.keyCode))
        mapped.setIntegerValueField(.keyboardEventAutorepeat, value: out.isRepeat ? 1 : 0)
        mapped.setIntegerValueField(.eventSourceUserData, value: Self.tag)
        // For typing (no ⌘ or ⌃), set the text from the keyboard layout with the new modifiers: the window
        // server doesn't reliably fill it in for a synthesized key-down (⇧K types "K", ⌥E is a dead key).
        // Shortcuts keep the text CGEvent gave them, which apps match key equivalents against; the
        // timestamp is left as "now" (the original's can come from a remote-desktop app's clock).
        if out.modifiers.isDisjoint(with: [.command, .control]) {
            if let text = layout?.text(for: out.keyCode, modifiers: out.modifiers) {
                let utf16 = Array(text.utf16)
                mapped.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
            } else {
                mapped.keyboardSetUnicodeString(stringLength: 0, unicodeString: nil)
            }
        }
        // Posted at the HID level, like a real keyboard: Chrome and its web apps ignore key equivalents
        // like ⌘H posted at the session level. The event comes back through this tap, which lets it pass
        // because of the tag.
        mapped.post(tap: .cghidEventTap)
        return true
    }

    /// The remote-desktop service a key-posting process belongs to, from its executable path.
    static func remoteService(pid: Int64) -> RemoteService? {
        guard pid > 0, pid != Int64(getpid()) else { return nil }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid_t(pid), &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return RemoteService.service(forExecutablePath: String(decoding: buffer.prefix(Int(length)), as: UTF8.self))
    }

    /// Bundle ID of the app owning the frontmost normal window (window lists run front to back).
    static func frontWindowOwner() -> String? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let top = list.first(where: { ($0[kCGWindowLayer as String] as? Int) == 0 }),
              let pid = top[kCGWindowOwnerPID as String] as? pid_t else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    /// Flags a real keyboard sets on its own for some keys (arrows carry Fn + numeric pad, F-keys and the
    /// navigation keys carry Fn, keypad keys carry numeric pad). Some apps check them.
    static func implicitFlags(for keyCode: UInt16) -> UInt64 {
        let fn = CGEventFlags.maskSecondaryFn.rawValue, pad = CGEventFlags.maskNumericPad.rawValue
        switch keyCode {
        case 123, 124, 125, 126: return fn | pad
        case 115, 116, 117, 119, 121, 114, 122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90:
            return fn
        case 65, 67, 69, 71, 75, 76, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92: return pad
        default: return 0
        }
    }
}

private func eventTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                              refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<EventEngine>.fromOpaque(refcon).takeUnretainedValue().handle(proxy: proxy, type: type, event: event)
}
