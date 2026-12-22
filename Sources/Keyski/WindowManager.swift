import AppKit
import ApplicationServices
import KeyskiKit

/// Moves and resizes other apps' windows through the Accessibility API (the same permission the event tap
/// uses). Everything here works in Accessibility coordinates: origin at the top left of the main screen,
/// y growing down.
@MainActor
final class WindowManager {
    /// Frames to go back to with Restore: the frame before Keyski first moved the window, and the frame it
    /// last put it in (if the window has moved since, the user moved it, and the next action saves anew).
    private struct History {
        let window: AXUIElement
        var original: CGRect
        var lastSet: CGRect
    }

    private var history: [History] = []
    var resizeOnMove = true
    var scaleBetweenDisplays = true

    // MARK: - Actions

    /// Runs `action` on the frontmost app's focused window. Beeps if there's no window to move.
    func perform(_ action: WindowAction) {
        guard let window = Self.focusedWindow(), let frame = Self.frame(of: window) else {
            NSSound.beep()
            return
        }
        apply(action, to: window, current: frame)
    }

    func apply(_ action: WindowAction, to window: AXUIElement, current: CGRect) {
        let screens = Self.screens()
        guard let screen = Self.screen(for: current, in: screens) else { return }
        let target: CGRect?
        switch action {
        case .restore:
            guard let i = historyIndex(window) else { NSSound.beep(); return }
            let original = history[i].original
            history.remove(at: i)
            setFrame(original, of: window, from: current)
            return
        case .nextDisplay, .previousDisplay:
            guard screens.count > 1, let i = screens.firstIndex(where: { $0.full == screen.full }) else { NSSound.beep(); return }
            let next = screens[(i + (action == .nextDisplay ? 1 : screens.count - 1)) % screens.count]
            target = WindowAction.move(current, from: screen.visible, to: next.visible, resize: scaleBetweenDisplays)
        default:
            target = action.shortcutFrame(current: current, on: screen, displays: screens,
                                          resize: resizeOnMove, scaleBetweenDisplays: scaleBetweenDisplays)
        }
        guard let target else { return }
        place(window, at: target, before: current, positionOnly: target.size == current.size)
    }

    /// Moves a window to `target`, remembering `before` as the frame Restore goes back to.
    func place(_ window: AXUIElement, at target: CGRect, before: CGRect, positionOnly: Bool = false) {
        remember(window, before: before)
        if positionOnly {
            Self.setPosition(target.origin, of: window)
            if let i = historyIndex(window) { history[i].lastSet = Self.frame(of: window) ?? target }
        } else {
            setFrame(target, of: window, from: before)
        }
    }

    /// AppKit can still enforce the old display's size limit immediately after a move.
    /// Retry once after it switches displays, provided the window hasn't moved again.
    func setFrame(_ target: CGRect, of window: AXUIElement, from before: CGRect) {
        Self.writeFrame(target, of: window)
        let actual = Self.frame(of: window) ?? target
        if let i = historyIndex(window) { history[i].lastSet = actual }
        guard actual.height + 2 < target.height || actual.width + 2 < target.width else { return }
        let screens = Self.screens()
        guard Self.screen(for: before, in: screens) != Self.screen(for: target, in: screens) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, Self.frame(of: window) == actual else { return }
            Self.writeFrame(target, of: window)
            if let i = self.historyIndex(window) { self.history[i].lastSet = Self.frame(of: window) ?? target }
        }
    }

    /// The frame to go back to with Restore, if Keyski moved this window and nobody moved it since.
    func restoreFrame(for window: AXUIElement, current: CGRect) -> CGRect? {
        guard let i = historyIndex(window), Self.close(history[i].lastSet, current) else { return nil }
        return history[i].original
    }

    func forget(_ window: AXUIElement) {
        if let i = historyIndex(window) { history.remove(at: i) }
    }

    private func remember(_ window: AXUIElement, before current: CGRect) {
        if let i = historyIndex(window) {
            if !Self.close(history[i].lastSet, current) { history[i].original = current }
        } else {
            history.append(History(window: window, original: current, lastSet: current))
            if history.count > 100 { history.removeFirst() }
        }
    }

    private func historyIndex(_ window: AXUIElement) -> Int? {
        history.firstIndex { CFEqual($0.window, window) }
    }

    private static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }

    // MARK: - Screens

    typealias Screen = WindowDisplay

    /// Height of the main screen, which Cocoa and Accessibility coordinates flip around.
    static var mainHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Converts between Cocoa (bottom-left origin) and Accessibility (top-left origin) rects. The same
    /// formula works in both directions.
    static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
    }

    /// Screens left to right (then top to bottom), which is the order Next Display walks.
    static func screens() -> [Screen] {
        NSScreen.screens
            .map { Screen(full: flip($0.frame), visible: flip($0.visibleFrame)) }
            .sorted { ($0.full.minX, $0.full.minY) < ($1.full.minX, $1.full.minY) }
    }

    /// The screen holding most of the window (or the one nearest its center).
    static func screen(for frame: CGRect, in screens: [Screen]) -> Screen? {
        let best = screens.max { area($0.full.intersection(frame)) < area($1.full.intersection(frame)) }
        if let best, area(best.full.intersection(frame)) > 0 { return best }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return screens.min { distance($0.full, center) < distance($1.full, center) }
    }

    static func screen(containing p: CGPoint) -> Screen? {
        let displays = screens()
        return displays.first { $0.full.contains(p) } ?? displays.first { $0.full.insetBy(dx: -1, dy: -1).contains(p) }
    }

    private static func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
    private static func distance(_ r: CGRect, _ p: CGPoint) -> CGFloat { hypot(r.midX - p.x, r.midY - p.y) }

    /// The pointer, in Accessibility coordinates.
    static var mouseLocation: CGPoint {
        let p = NSEvent.mouseLocation
        return CGPoint(x: p.x, y: mainHeight - p.y)
    }

    // MARK: - Accessibility

    /// A hung app answers no Accessibility call; without a cap the main thread waits the system's 6 s.
    private static let axTimeout: Float = 0.5

    static func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, axTimeout)
        return copy(element, kAXFocusedWindowAttribute).map { capped($0 as! AXUIElement) }
    }

    /// The timeout is per element, so every window element gets it too, not only the app element.
    private static func capped(_ element: AXUIElement) -> AXUIElement {
        AXUIElementSetMessagingTimeout(element, axTimeout)
        return element
    }

    /// The window under a point (Accessibility coordinates), if it's a normal window that can be moved.
    static func window(at p: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, axTimeout)
        guard AXUIElementCopyElementAtPosition(systemWide, Float(p.x), Float(p.y), &hit) == .success,
              let hit else { return nil }
        var element = capped(hit)
        for _ in 0..<30 {
            if (copy(element, kAXRoleAttribute) as? String) == kAXWindowRole as String { break }
            if let window = copy(element, kAXWindowAttribute) { element = capped(window as! AXUIElement); break }
            guard let parent = copy(element, kAXParentAttribute) else { return nil }
            element = capped(parent as! AXUIElement)
        }
        guard (copy(element, kAXRoleAttribute) as? String) == kAXWindowRole as String,
              (copy(element, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole as String else { return nil }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXPositionAttribute as CFString, &settable) == .success,
              settable.boolValue else { return nil }
        return element
    }

    static func frame(of window: AXUIElement) -> CGRect? {
        guard let posValue = copy(window, kAXPositionAttribute), let sizeValue = copy(window, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(posValue as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    /// Sets size, then position, then size again: an app that refuses a size too big for the screen the
    /// window is still on accepts it once the window has moved.
    private static func writeFrame(_ frame: CGRect, of window: AXUIElement) {
        // With "enhanced user interface" on (VoiceOver and some utilities turn it on), apps animate every
        // change, and a size then position pair comes out wrong. Turn it off for the move.
        // "AXEnhancedUserInterface" is undocumented (Rectangle and others do the same); if an app ignores it,
        // the move still happens, only animated.
        AXUIElementSetMessagingTimeout(window, axTimeout)
        var app: AXUIElement?
        var pid: pid_t = 0
        if AXUIElementGetPid(window, &pid) == .success {
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, axTimeout)
            app = element
        }
        let enhanced = app.flatMap { copy($0, "AXEnhancedUserInterface") as? Bool } ?? false
        if enhanced, let app { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        setSize(frame.size, of: window)
        setPosition(frame.origin, of: window)
        setSize(frame.size, of: window)
        if enhanced, let app { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
    }

    static func setSize(_ size: CGSize, of window: AXUIElement) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value) }
    }

    static func setPosition(_ point: CGPoint, of window: AXUIElement) {
        var point = point
        if let value = AXValueCreate(.cgPoint, &point) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) }
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }
}
