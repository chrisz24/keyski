import CoreGraphics
import Foundation

/// Display geometry in Accessibility coordinates. The Dock and menu bar affect placement,
/// but only the physical display edges determine which displays are neighbors.
package struct WindowDisplay: Equatable, Sendable {
    package let full: CGRect
    package let visible: CGRect

    package init(full: CGRect, visible: CGRect) {
        self.full = full
        self.visible = visible
    }
}

/// Something a shortcut or a drag can do to the frontmost window. Geometry is worked out here, in
/// screen coordinates with the origin at the top left and y growing down (the Accessibility API's system).
public enum WindowAction: String, CaseIterable, Hashable, Sendable, Codable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centerThird, lastThird, firstTwoThirds, lastTwoThirds
    case maximize, almostMaximize, maximizeHeight, center
    case restore, nextDisplay, previousDisplay

    public var title: String {
        switch self {
        case .leftHalf: "Left Half"
        case .rightHalf: "Right Half"
        case .topHalf: "Top Half"
        case .bottomHalf: "Bottom Half"
        case .topLeft: "Top Left Quarter"
        case .topRight: "Top Right Quarter"
        case .bottomLeft: "Bottom Left Quarter"
        case .bottomRight: "Bottom Right Quarter"
        case .firstThird: "Left Third"
        case .centerThird: "Center Third"
        case .lastThird: "Right Third"
        case .firstTwoThirds: "Left Two Thirds"
        case .lastTwoThirds: "Right Two Thirds"
        case .maximize: "Fill Screen"
        case .almostMaximize: "Almost Fill Screen"
        case .maximizeHeight: "Full Height"
        case .center: "Center"
        case .restore: "Restore Previous Size"
        case .nextDisplay: "Next Display"
        case .previousDisplay: "Previous Display"
        }
    }

    /// A shorter name for tight spots (the snap zone diagram).
    public var shortTitle: String {
        switch self {
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        case .firstTwoThirds: "Left ⅔"
        case .lastTwoThirds: "Right ⅔"
        case .almostMaximize: "Almost Fill"
        case .restore: "Restore"
        default: title
        }
    }

    /// Menu sections, in order.
    public static let groups: [(String, [WindowAction])] = [
        ("Halves", [.leftHalf, .rightHalf, .topHalf, .bottomHalf]),
        ("Quarters", [.topLeft, .topRight, .bottomLeft, .bottomRight]),
        ("Thirds", [.firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds]),
        ("Size", [.maximize, .almostMaximize, .maximizeHeight, .center]),
        ("Other", [.restore, .nextDisplay, .previousDisplay]),
    ]

    /// Where the window goes as a fraction of the screen (0…1, top-left origin), for actions with a fixed
    /// layout. Center and Full Height use a typical shape here; it's what the icon shows.
    public var unitRect: CGRect? {
        let third = 1.0 / 3
        switch self {
        case .leftHalf: return CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topHalf: return CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: return CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeft: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .firstThird: return CGRect(x: 0, y: 0, width: third, height: 1)
        case .centerThird: return CGRect(x: third, y: 0, width: third, height: 1)
        case .lastThird: return CGRect(x: 2 * third, y: 0, width: third, height: 1)
        case .firstTwoThirds: return CGRect(x: 0, y: 0, width: 2 * third, height: 1)
        case .lastTwoThirds: return CGRect(x: third, y: 0, width: 2 * third, height: 1)
        case .maximize: return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .almostMaximize: return CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        case .maximizeHeight: return CGRect(x: third, y: 0, width: third, height: 1)
        case .center: return CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        case .restore, .nextDisplay, .previousDisplay: return nil
        }
    }

    /// The window's new frame on a screen whose usable area (without menu bar and Dock) is `visible`.
    /// Nil for actions that need more than one screen's geometry (restore, displays).
    ///
    /// With `cycle`, pressing a half again cycles its size: ½ → ⅔ → ⅓ → ½. Drag-to-snap turns it off.
    public func frame(current: CGRect, visible: CGRect, cycle: Bool = true) -> CGRect? {
        switch self {
        case .restore, .nextDisplay, .previousDisplay:
            return nil
        case .center:
            let size = CGSize(width: min(current.width, visible.width), height: min(current.height, visible.height))
            return CGRect(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded(),
                          width: size.width, height: size.height)
        case .maximizeHeight:
            let width = min(current.width, visible.width)
            let x = min(max(current.minX, visible.minX), visible.maxX - width)
            return CGRect(x: x.rounded(), y: visible.minY, width: width, height: visible.height)
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf:
            let fraction = cycle ? Self.nextFraction(after: halfFraction(of: current, in: visible)) : Self.cycle[0]
            return halfFrame(fraction: fraction, visible: visible)
        default:
            return unitRect.map { Self.place($0, in: visible) }
        }
    }

    /// Repeating a half toward a shared edge crosses to the near half of the adjacent display.
    /// If multiple displays touch that edge, prefer the longest shared segment.
    package func shortcutFrame(current: CGRect, on source: WindowDisplay, displays: [WindowDisplay],
                                resize: Bool = true, scaleBetweenDisplays: Bool = true) -> CGRect? {
        let local = resize ? frame(current: current, visible: source.visible)
                           : moveOnly(current, in: source.visible)
        let landing: WindowAction
        switch self {
        case .leftHalf: landing = .rightHalf
        case .rightHalf: landing = .leftHalf
        case .topHalf: landing = .bottomHalf
        case .bottomHalf: landing = .topHalf
        default: return local
        }

        let atEdge = resize ? halfFraction(of: current, in: source.visible) == 0.5
                            : local?.origin == current.origin
        if atEdge {
            let a = source.full
            var bestOverlap: CGFloat = 0
            var neighbor: WindowDisplay?
            for display in displays {
                let b = display.full
                let overlap: CGFloat
                switch self {
                case .leftHalf where a.minX == b.maxX, .rightHalf where a.maxX == b.minX:
                    overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                case .topHalf where a.minY == b.maxY, .bottomHalf where a.maxY == b.minY:
                    overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                default: continue
                }
                if overlap > bestOverlap {
                    neighbor = display
                    bestOverlap = overlap
                }
            }
            if let neighbor {
                if resize && scaleBetweenDisplays {
                    return landing.frame(current: current, visible: neighbor.visible, cycle: false)
                }
                let moved = Self.move(current, from: source.visible, to: neighbor.visible, resize: scaleBetweenDisplays)
                return landing.moveOnly(moved, in: neighbor.visible)
            }
        }
        return local
    }

    /// Align the window with the requested edges, leaving the other axis alone.
    private func moveOnly(_ current: CGRect, in v: CGRect) -> CGRect? {
        switch self {
        case .maximize, .almostMaximize, .maximizeHeight, .restore, .nextDisplay, .previousDisplay:
            return frame(current: current, visible: v)
        default: break
        }
        guard let unit = unitRect else { return nil }
        func align(_ start: CGFloat, _ length: CGFloat, _ origin: CGFloat, _ available: CGFloat,
                   _ offset: CGFloat, _ fraction: CGFloat) -> CGFloat {
            let travel = max(0, available - length)
            if fraction == 1 { return min(max(start, origin), origin + travel) }
            return (origin + travel * offset / (1 - fraction)).rounded()
        }
        return CGRect(x: align(current.minX, current.width, v.minX, v.width, unit.minX, unit.width),
                      y: align(current.minY, current.height, v.minY, v.height, unit.minY, unit.height),
                      width: current.width, height: current.height)
    }

    /// Fractions a half cycles through.
    static let cycle: [CGFloat] = [1.0 / 2, 2.0 / 3, 1.0 / 3]

    static func nextFraction(after current: CGFloat?) -> CGFloat {
        guard let current, let i = cycle.firstIndex(where: { abs($0 - current) < 0.001 }) else { return cycle[0] }
        return cycle[(i + 1) % cycle.count]
    }

    private func halfFrame(fraction: CGFloat, visible v: CGRect) -> CGRect {
        let unit: CGRect = switch self {
        case .leftHalf: CGRect(x: 0, y: 0, width: fraction, height: 1)
        case .rightHalf: CGRect(x: 1 - fraction, y: 0, width: fraction, height: 1)
        case .topHalf: CGRect(x: 0, y: 0, width: 1, height: fraction)
        default: CGRect(x: 0, y: 1 - fraction, width: 1, height: fraction)
        }
        return Self.place(unit, in: v)
    }

    /// Which step of the cycle the window is already at for this half, if any. Allows some slack, since
    /// apps like terminals round their size to whole rows and columns.
    private func halfFraction(of w: CGRect, in v: CGRect) -> CGFloat? {
        let slack: CGFloat = 24
        for fraction in Self.cycle {
            let target = halfFrame(fraction: fraction, visible: v)
            if abs(target.minX - w.minX) <= slack, abs(target.minY - w.minY) <= slack,
               abs(target.width - w.width) <= slack, abs(target.height - w.height) <= slack {
                return fraction
            }
        }
        return nil
    }

    /// Scales a unit rect into `visible`, rounded to whole points.
    public static func place(_ unit: CGRect, in v: CGRect) -> CGRect {
        let minX = (v.minX + unit.minX * v.width).rounded(), maxX = (v.minX + unit.maxX * v.width).rounded()
        let minY = (v.minY + unit.minY * v.height).rounded(), maxY = (v.minY + unit.maxY * v.height).rounded()
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Scale a free drop around the grab point on the title bar, keeping the window inside the usable area.
    package static func scaledDrop(start: CGRect, from source: WindowDisplay, to target: WindowDisplay,
                                   dropped: CGRect, pointer: CGPoint) -> CGRect? {
        guard source.full != target.full, dropped.width > 0 else { return nil }
        let v = target.visible
        let size = move(start, from: source.visible, to: v).size
        guard size != dropped.size else { return nil }
        let grab = min(1, max(0, (pointer.x - dropped.minX) / dropped.width))
        let x = min(max((pointer.x - grab * size.width).rounded(), v.minX), v.maxX - size.width)
        let y = min(max(dropped.minY, v.minY), v.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Moves `frame` from one screen to another, keeping its relative position and size (shrunk to fit).
    public static func move(_ frame: CGRect, from source: CGRect, to target: CGRect, resize: Bool = true) -> CGRect {
        if !resize {
            // Preserve the fraction of available travel so edge-aligned windows stay aligned.
            func map(_ offset: CGFloat, _ length: CGFloat, _ old: CGFloat, _ new: CGFloat) -> CGFloat {
                let progress = old > length ? min(1, max(0, offset / (old - length))) : 0.5
                return (progress * max(0, new - length)).rounded()
            }
            return CGRect(x: target.minX + map(frame.minX - source.minX, frame.width, source.width, target.width),
                          y: target.minY + map(frame.minY - source.minY, frame.height, source.height, target.height),
                          width: frame.width, height: frame.height)
        }
        let width = min(frame.width / source.width * target.width, target.width)
        let height = min(frame.height / source.height * target.height, target.height)
        var x = target.minX + (frame.minX - source.minX) / source.width * target.width
        var y = target.minY + (frame.minY - source.minY) / source.height * target.height
        x = min(max(x, target.minX), target.maxX - width)
        y = min(max(y, target.minY), target.maxY - height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
    }
}

/// An edge or corner of the screen a window can be dragged to.
public enum SnapZone: String, CaseIterable, Hashable, Sendable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight

    public var title: String {
        switch self {
        case .topLeft: "Top left corner"
        case .top: "Top edge"
        case .topRight: "Top right corner"
        case .left: "Left edge"
        case .right: "Right edge"
        case .bottomLeft: "Bottom left corner"
        case .bottom: "Bottom edge"
        case .bottomRight: "Bottom right corner"
        }
    }

    /// The zone under the pointer, if it's at an edge of `screen` (the screen's full frame, top-left origin).
    /// `edge` is how close counts as touching; `corner` is how far along an edge a corner reaches.
    public static func zone(at p: CGPoint, in screen: CGRect, edge: CGFloat = 5, corner: CGFloat = 40) -> SnapZone? {
        guard screen.insetBy(dx: -1, dy: -1).contains(p) else { return nil }
        let left = p.x <= screen.minX + edge, right = p.x >= screen.maxX - edge - 1
        let top = p.y <= screen.minY + edge, bottom = p.y >= screen.maxY - edge - 1
        let nearTop = p.y <= screen.minY + corner, nearBottom = p.y >= screen.maxY - corner
        let nearLeft = p.x <= screen.minX + corner, nearRight = p.x >= screen.maxX - corner
        if left { return nearTop ? .topLeft : nearBottom ? .bottomLeft : .left }
        if right { return nearTop ? .topRight : nearBottom ? .bottomRight : .right }
        if top { return nearLeft ? .topLeft : nearRight ? .topRight : .top }
        if bottom { return nearLeft ? .bottomLeft : nearRight ? .bottomRight : .bottom }
        return nil
    }
}

/// Drag-to-snap settings. In JSON: `{"enabled": true, "zones": {"left": "leftHalf", ...}}`; a zone that
/// isn't listed does nothing.
public struct SnapSettings: Hashable, Sendable, Codable {
    public var isEnabled: Bool
    public var zones: [SnapZone: WindowAction]

    public static let defaultZones: [SnapZone: WindowAction] = [
        .left: .leftHalf, .right: .rightHalf, .top: .maximize,
        .topLeft: .topLeft, .topRight: .topRight, .bottomLeft: .bottomLeft, .bottomRight: .bottomRight,
    ]

    public init(isEnabled: Bool = true, zones: [SnapZone: WindowAction] = SnapSettings.defaultZones) {
        self.isEnabled = isEnabled
        self.zones = zones
    }

    private enum CodingKeys: String, CodingKey { case enabled, zones }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        if let raw = try c.decodeIfPresent([String: String].self, forKey: .zones) {
            // An unknown name comes from a newer Keyski: leave the file alone rather than drop it on the next save.
            zones = try raw.reduce(into: [:]) { result, pair in
                guard let zone = SnapZone(rawValue: pair.key) else { throw KeyskiDocumentError.unknownContent("snap zone \"\(pair.key)\"") }
                guard let action = WindowAction(rawValue: pair.value) else {
                    throw KeyskiDocumentError.unknownContent("window action \"\(pair.value)\"")
                }
                result[zone] = action
            }
        } else {
            zones = Self.defaultZones
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isEnabled, forKey: .enabled)
        try c.encode(Dictionary(uniqueKeysWithValues: zones.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: .zones)
    }
}

/// Window shortcuts in the style most window managers ship with (⌃⌥ plus arrows and letters), offered as
/// a one-click starting point.
public enum RecommendedWindowShortcuts {
    public static let all: [(KeyCombo, WindowAction)] = {
        let co: Modifiers = [.control, .option]
        return [
            (KeyCombo(keyCode: KeyCode.leftArrow, modifiers: co), .leftHalf),
            (KeyCombo(keyCode: KeyCode.rightArrow, modifiers: co), .rightHalf),
            (KeyCombo(keyCode: KeyCode.upArrow, modifiers: co), .topHalf),
            (KeyCombo(keyCode: KeyCode.downArrow, modifiers: co), .bottomHalf),
            (KeyCombo(keyCode: KeyCode.u, modifiers: co), .topLeft),
            (KeyCombo(keyCode: KeyCode.i, modifiers: co), .topRight),
            (KeyCombo(keyCode: KeyCode.j, modifiers: co), .bottomLeft),
            (KeyCombo(keyCode: KeyCode.k, modifiers: co), .bottomRight),
            (KeyCombo(keyCode: KeyCode.d, modifiers: co), .firstThird),
            (KeyCombo(keyCode: KeyCode.f, modifiers: co), .centerThird),
            (KeyCombo(keyCode: KeyCode.g, modifiers: co), .lastThird),
            (KeyCombo(keyCode: KeyCode.e, modifiers: co), .firstTwoThirds),
            (KeyCombo(keyCode: KeyCode.t, modifiers: co), .lastTwoThirds),
            (KeyCombo(keyCode: KeyCode.returnKey, modifiers: co), .maximize),
            (KeyCombo(keyCode: KeyCode.upArrow, modifiers: co.union(.shift)), .maximizeHeight),
            (KeyCombo(keyCode: KeyCode.c, modifiers: co), .center),
            (KeyCombo(keyCode: KeyCode.delete, modifiers: co), .restore),
            (KeyCombo(keyCode: KeyCode.rightArrow, modifiers: co.union(.command)), .nextDisplay),
            (KeyCombo(keyCode: KeyCode.leftArrow, modifiers: co.union(.command)), .previousDisplay),
        ]
    }()
}
