import AppKit
import KeyskiKit
import SwiftUI

/// Drag-to-snap: while a window is dragged by its title bar, touching a screen edge or corner shows where
/// it will go, and letting go puts it there. Dragging a snapped window away gives it back its old size.
///
/// It watches mouse events with a passive global monitor (it never blocks or changes them) and reads the
/// window under the pointer through Accessibility when a drag starts.
@MainActor
final class SnapController {
    var restoreSizeOnDrag = true
    private let windows: WindowManager
    private var settings = SnapSettings()
    private var monitor: Any?
    private let overlay = SnapOverlay()

    /// The drag in progress.
    private struct Drag {
        let window: AXUIElement
        let startFrame: CGRect
        let source: WindowDisplay
        /// The frame Restore should go back to: where the drag started, or the size it had before Keyski
        /// snapped it (if dragging it away gave that size back).
        var before: CGRect
        /// False until the window is seen moving (it may be a click, a resize or a drag inside the window).
        var isMoving = false
        var checks = 0
        var zone: SnapZone?
    }

    private var drag: Drag?
    private var pressedAt: CGPoint?

    init(windows: WindowManager) { self.windows = windows }

    private var snapping: Bool { settings.isEnabled && !settings.zones.isEmpty }

    /// Turns snapping on or off and updates its zones. Only runs while Keyski has Accessibility permission.
    func update(settings: SnapSettings, active: Bool) {
        self.settings = settings
        let shouldRun = active && (snapping || (windows.scaleBetweenDisplays && NSScreen.screens.count > 1))
        if shouldRun, monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event.type) }
            }
        } else if !shouldRun, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            cancel()
        }
    }

    private func handle(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDown:
            // No Accessibility calls on a plain click: the window is looked up once the mouse actually moves.
            cancel()
            pressedAt = WindowManager.mouseLocation
        case .leftMouseDragged:
            if drag == nil, let start = pressedAt {
                let p = WindowManager.mouseLocation
                guard hypot(p.x - start.x, p.y - start.y) >= 3 else { return }
                pressedAt = nil
                if let window = WindowManager.window(at: start), let frame = WindowManager.frame(of: window),
                   // Only a press in the top strip of the window (its title bar or toolbar) can start a move.
                   start.y < frame.minY + 60, let source = WindowManager.screen(containing: start) {
                    // Compared against later frames: a window that's being moved keeps changing origin from here.
                    drag = Drag(window: window, startFrame: frame, source: source, before: frame)
                } else {
                    return
                }
            }
            dragged()
        case .leftMouseUp:
            released()
        default:
            break
        }
    }

    private func dragged() {
        guard var d = drag else { return }
        if !d.isMoving {
            d.checks += 1
            guard let frame = WindowManager.frame(of: d.window) else { cancel(); return }
            if frame.size != d.startFrame.size {
                drag = nil  // A resize, not a move.
                return
            }
            if frame.origin == d.startFrame.origin {
                // Not moving yet. Give up after a while (a drag inside the window, like selecting text).
                drag = d.checks > 30 ? nil : d
                return
            }
            d.isMoving = true
            if snapping, let original = restoreSizeIfSnapped(d.window, frame: frame, start: d.startFrame) { d.before = original }
        }
        let p = WindowManager.mouseLocation
        if snapping, let screen = WindowManager.screen(containing: p), let zone = SnapZone.zone(at: p, in: screen.full),
           let action = settings.zones[zone], let target = action.frame(current: d.before, visible: screen.visible, cycle: false) {
            if d.zone != zone { overlay.show(WindowManager.flip(target)) }
            d.zone = zone
        } else {
            if d.zone != nil { overlay.hide() }
            d.zone = nil
        }
        drag = d
    }

    private func released() {
        pressedAt = nil
        overlay.hide()
        guard let d = drag else { return }
        drag = nil
        guard d.isMoving else { return }
        finishDrop(d.window, start: d.startFrame, from: d.source, before: d.before, at: WindowManager.mouseLocation)
    }

    /// Resolve the destination at mouse-up. The pointer may have moved on by the time the drag settles.
    func finishDrop(_ window: AXUIElement, start: CGRect, from source: WindowDisplay, before: CGRect, at p: CGPoint) {
        guard let screen = WindowManager.screen(containing: p) else { return }
        let zone = snapping ? SnapZone.zone(at: p, in: screen.full) : nil
        let snap = zone.flatMap { settings.zones[$0] }?.frame(current: before, visible: screen.visible, cycle: false)
        guard snap != nil || (windows.scaleBetweenDisplays && screen.full != source.full) else { return }
        // Let the window server finish the drag first, or it puts the window back where the pointer left it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [windows] in
            if let snap {
                windows.place(window, at: snap, before: before)
            } else if windows.scaleBetweenDisplays, let frame = WindowManager.frame(of: window),
                      let target = WindowAction.scaledDrop(start: start, from: source, to: screen,
                                                           dropped: frame, pointer: p) {
                // A free drop isn't a snap. Dragging away again should keep the scaled size.
                windows.setFrame(target, of: window, from: start)
            }
        }
    }

    /// A window Keyski snapped gets its old size back as soon as it's dragged away, keeping the pointer at
    /// the same spot along its title bar.
    private func restoreSizeIfSnapped(_ window: AXUIElement, frame: CGRect, start: CGRect) -> CGRect? {
        guard let original = windows.restoreFrame(for: window, current: start) else { return nil }
        windows.forget(window)
        guard restoreSizeOnDrag else { return nil }
        let p = WindowManager.mouseLocation
        let ratio = frame.width > 0 ? (p.x - frame.minX) / frame.width : 0.5
        WindowManager.setSize(original.size, of: window)
        WindowManager.setPosition(CGPoint(x: p.x - ratio * original.width, y: frame.minY), of: window)
        return original
    }

    private func cancel() {
        drag = nil
        pressedAt = nil
        overlay.hide()
    }
}

/// The translucent rectangle that previews where a dragged window will snap.
@MainActor
private final class SnapOverlay {
    private var panel: NSPanel?

    func show(_ frame: CGRect) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let inset = frame.insetBy(dx: 6, dy: 6)
        if panel.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().setFrame(inset, display: true)
            }
        } else {
            panel.setFrame(inset, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: SnapPreview())
        return panel
    }
}

private struct SnapPreview: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.accentColor.opacity(0.18))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 2))
    }
}
