import CoreGraphics
import Foundation
import Testing
@testable import KeyskiKit

@Suite("Window layouts")
struct WindowLayoutTests {
    /// A 1440×900 screen with a 25 pt menu bar.
    let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)
    let somewhere = CGRect(x: 300, y: 200, width: 800, height: 500)

    @Test func halvesAndQuarters() {
        #expect(WindowAction.leftHalf.frame(current: somewhere, visible: visible) == CGRect(x: 0, y: 25, width: 720, height: 875))
        #expect(WindowAction.rightHalf.frame(current: somewhere, visible: visible) == CGRect(x: 720, y: 25, width: 720, height: 875))
        #expect(WindowAction.bottomHalf.frame(current: somewhere, visible: visible) == CGRect(x: 0, y: 463, width: 1440, height: 437))
        #expect(WindowAction.bottomRight.frame(current: somewhere, visible: visible) == CGRect(x: 720, y: 463, width: 720, height: 437))
    }

    @Test func thirdsTileTheScreenWithoutGaps() {
        let a = WindowAction.firstThird.frame(current: somewhere, visible: visible)!
        let b = WindowAction.centerThird.frame(current: somewhere, visible: visible)!
        let c = WindowAction.lastThird.frame(current: somewhere, visible: visible)!
        #expect(a.maxX == b.minX && b.maxX == c.minX && c.maxX == visible.maxX)
        #expect(WindowAction.lastTwoThirds.frame(current: somewhere, visible: visible) == CGRect(x: 480, y: 25, width: 960, height: 875))
    }

    @Test func repeatedHalfStaysAtHalfOnOneDisplay() {
        let screen = WindowDisplay(full: visible, visible: visible)
        for action in [WindowAction.leftHalf, .rightHalf, .topHalf, .bottomHalf] {
            let half = action.frame(current: somewhere, visible: visible)!
            #expect(action.frame(current: half, visible: visible) == half)
            #expect(action.shortcutFrame(current: half, on: screen, displays: [screen]) == half)
        }
    }

    @Test func terminalRoundingStillAllowsCrossingFromAHalf() {
        let source = WindowDisplay(full: visible, visible: visible)
        let left = visible.offsetBy(dx: -visible.width, dy: 0)
        let other = WindowDisplay(full: left, visible: left)
        let rounded = CGRect(x: 0, y: 25, width: 713, height: 864)
        #expect(WindowAction.leftHalf.shortcutFrame(current: rounded, on: source, displays: [source, other]) ==
                CGRect(x: -720, y: 25, width: 720, height: 875))
    }

    @Test func repeatedHalfCrossesSharedEdgesInAllDirections() {
        let source = WindowDisplay(full: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: visible)
        let cases: [(WindowAction, WindowAction, CGFloat, CGFloat)] = [
            (.leftHalf, .rightHalf, -1920, -100), (.rightHalf, .leftHalf, 1440, 100),
            (.topHalf, .bottomHalf, -200, -1080), (.bottomHalf, .topHalf, 200, 900)
        ]
        for (action, landing, x, y) in cases {
            let full = CGRect(x: x, y: y, width: 1920, height: 1080)
            let other = WindowDisplay(full: full, visible: CGRect(x: x + 60, y: y + 30, width: 1860, height: 1050))
            let displays = [source, other]
            let half = action.frame(current: somewhere, visible: visible)!
            #expect(action.shortcutFrame(current: somewhere, on: source, displays: displays) == half)
            let moved = action.shortcutFrame(current: half, on: source, displays: displays)!
            #expect(moved == landing.frame(current: half, visible: other.visible))
            #expect(landing.shortcutFrame(current: moved, on: other, displays: displays) == half)
        }
    }

    @Test func repeatedHalfWalksThreeDisplaysAndWrapsInBothAxes() {
        let source = WindowDisplay(full: visible, visible: visible)
        let cases: [(WindowAction, WindowAction, CGFloat, CGFloat)] = [
            (.rightHalf, .leftHalf, visible.width, 0), (.leftHalf, .rightHalf, -visible.width, 0),
            (.bottomHalf, .topHalf, 0, visible.height), (.topHalf, .bottomHalf, 0, -visible.height)
        ]
        for (action, landing, dx, dy) in cases {
            func display(_ step: CGFloat) -> WindowDisplay {
                let rect = visible.offsetBy(dx: step * dx, dy: step * dy)
                return WindowDisplay(full: rect, visible: rect)
            }
            let middle = display(1), last = display(2)
            let displays = [last, source, middle]
            var current = somewhere
            for (screen, next) in [(source, middle), (middle, last), (last, source)] {
                let edge = action.shortcutFrame(current: current, on: screen, displays: displays)!
                #expect(edge == action.frame(current: somewhere, visible: screen.visible))
                current = action.shortcutFrame(current: edge, on: screen, displays: displays)!
                #expect(current == landing.frame(current: somewhere, visible: next.visible))
            }
        }
    }

    @Test func repeatedHalfIgnoresDisplaysOnTheOtherAxis() {
        let source = WindowDisplay(full: visible, visible: visible)
        let above = visible.offsetBy(dx: 0, dy: -visible.height)
        let displays = [source, WindowDisplay(full: above, visible: above)]
        let right = WindowAction.rightHalf.frame(current: somewhere, visible: visible)!
        #expect(WindowAction.rightHalf.shortcutFrame(current: right, on: source, displays: displays) == right)
    }

    @Test func repeatedHalfPrefersLongestEdgeAndIgnoresCorners() {
        let source = WindowDisplay(full: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: visible)
        func right(_ y: CGFloat) -> WindowDisplay {
            let rect = CGRect(x: 1440, y: y, width: 1000, height: 800)
            return WindowDisplay(full: rect, visible: rect)
        }
        let half = WindowAction.rightHalf.frame(current: somewhere, visible: visible)!
        let action = WindowAction.rightHalf
        let corner = right(900)
        #expect(action.shortcutFrame(current: half, on: source, displays: [source, corner]) ==
                action.frame(current: half, visible: visible))
        #expect(action.shortcutFrame(current: half, on: source, displays: [source, right(-600), right(200)]) ==
                CGRect(x: 1440, y: 200, width: 500, height: 800))
    }

    @Test func moveOnlyAlignsWithoutCyclingOrResizing() {
        let screen = WindowDisplay(full: visible, visible: visible)
        func move(_ action: WindowAction, _ current: CGRect) -> CGRect {
            action.shortcutFrame(current: current, on: screen, displays: [screen], resize: false)!
        }
        let right = move(.rightHalf, somewhere)
        #expect(right == CGRect(x: 640, y: 200, width: 800, height: 500))
        #expect(move(.rightHalf, right) == right)
        #expect(move(.bottomLeft, somewhere) == CGRect(x: 0, y: 400, width: 800, height: 500))
        #expect(move(.centerThird, somewhere) == CGRect(x: 320, y: 200, width: 800, height: 500))
        #expect(move(.maximize, somewhere) == visible)
    }

    @Test func moveOnlyCrossesToNearEdgeAndKeepsSize() {
        let screen = WindowDisplay(full: visible, visible: visible)
        let large = CGRect(x: 1440, y: -100, width: 2400, height: 1250)
        let other = WindowDisplay(full: large, visible: large)
        let edge = CGRect(x: 640, y: 400, width: 800, height: 500)
        let moved = WindowAction.rightHalf.shortcutFrame(current: edge, on: screen,
                                                         displays: [screen, other], resize: false, scaleBetweenDisplays: false)
        #expect(moved == CGRect(x: 1440, y: 650, width: 800, height: 500))
        #expect(WindowAction.move(edge, from: visible, to: large, resize: false) ==
                CGRect(x: 3040, y: 650, width: 800, height: 500))
        let small = CGRect(x: -600, y: 0, width: 600, height: 400)
        #expect(WindowAction.move(edge, from: visible, to: small, resize: false) ==
                CGRect(origin: small.origin, size: edge.size))
    }

    @Test func moveOnlyScalesAtTheSharedEdgeInBothDirections() {
        let source = WindowDisplay(full: visible, visible: visible)
        let large = CGRect(x: 1440, y: -100, width: 2400, height: 1400)
        let other = WindowDisplay(full: large, visible: large)
        let displays = [source, other]
        let aligned = WindowAction.rightHalf.shortcutFrame(current: somewhere, on: source, displays: displays, resize: false)!
        #expect(aligned.size == somewhere.size)
        let moved = WindowAction.rightHalf.shortcutFrame(current: aligned, on: source, displays: displays, resize: false)!
        #expect(moved == CGRect(x: 1440, y: 180, width: 1333, height: 800))
        #expect(WindowAction.leftHalf.shortcutFrame(current: moved, on: other, displays: displays, resize: false) == aligned)
    }

    @Test func crossDisplaySizingCanBeDisabledIndependently() {
        let source = WindowDisplay(full: visible, visible: visible)
        let large = CGRect(x: 1440, y: 0, width: 2400, height: 1400)
        let other = WindowDisplay(full: large, visible: large)
        let half = WindowAction.rightHalf.frame(current: somewhere, visible: visible)!
        let moved = WindowAction.rightHalf.shortcutFrame(current: half, on: source, displays: [source, other],
                                                         resize: true, scaleBetweenDisplays: false)!
        #expect(moved.size == half.size)
        #expect(moved.minX == large.minX)
    }

    @Test func freeDropScalesAroundGrabPointAndFitsUsableArea() {
        let source = WindowDisplay(full: visible, visible: visible)
        let other = WindowDisplay(full: CGRect(x: -3000, y: -300, width: 3000, height: 1800),
                                  visible: CGRect(x: -2940, y: -270, width: 2880, height: 1750))
        let dropped = CGRect(x: -2000, y: -100, width: 800, height: 500)
        let pointer = CGPoint(x: -1800, y: -80)
        let scaled = WindowAction.scaledDrop(start: somewhere, from: source, to: other, dropped: dropped, pointer: pointer)
        #expect(scaled == CGRect(x: -2200, y: -100, width: 1600, height: 1000))
        #expect(WindowAction.scaledDrop(start: somewhere, from: source, to: source, dropped: somewhere, pointer: pointer) == nil)
        let back = WindowAction.scaledDrop(start: scaled!, from: other, to: source,
                                           dropped: CGRect(x: 800, y: 600, width: 1600, height: 1000),
                                           pointer: CGPoint(x: 1200, y: 620))
        #expect(back == CGRect(x: 640, y: 400, width: 800, height: 500))
    }

    @Test func centerKeepsSizeAndFitsTheScreen() {
        #expect(WindowAction.center.frame(current: somewhere, visible: visible) == CGRect(x: 320, y: 213, width: 800, height: 500))
        let huge = CGRect(x: 0, y: 0, width: 3000, height: 2000)
        #expect(WindowAction.center.frame(current: huge, visible: visible) == visible)
    }

    @Test func fullHeightKeepsColumn() {
        #expect(WindowAction.maximizeHeight.frame(current: somewhere, visible: visible) == CGRect(x: 300, y: 25, width: 800, height: 875))
    }

    @Test func multiScreenActionsNeedTheApp() {
        #expect(WindowAction.restore.frame(current: somewhere, visible: visible) == nil)
        #expect(WindowAction.nextDisplay.frame(current: somewhere, visible: visible) == nil)
    }

    @Test func movingToAnotherScreenKeepsRelativePlace() {
        let big = CGRect(x: 1440, y: 0, width: 2560, height: 1440)
        let moved = WindowAction.move(CGRect(x: 0, y: 25, width: 720, height: 875), from: visible, to: big)
        #expect(moved == CGRect(x: 1440, y: 0, width: 1280, height: 1440))
    }
}

@Suite("Snap zones")
struct SnapZoneTests {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func edgesAndCorners() {
        #expect(SnapZone.zone(at: CGPoint(x: 0, y: 450), in: screen) == .left)
        #expect(SnapZone.zone(at: CGPoint(x: 1439, y: 450), in: screen) == .right)
        #expect(SnapZone.zone(at: CGPoint(x: 700, y: 0), in: screen) == .top)
        #expect(SnapZone.zone(at: CGPoint(x: 700, y: 899), in: screen) == .bottom)
        #expect(SnapZone.zone(at: CGPoint(x: 0, y: 10), in: screen) == .topLeft)
        #expect(SnapZone.zone(at: CGPoint(x: 20, y: 0), in: screen) == .topLeft)
        #expect(SnapZone.zone(at: CGPoint(x: 1439, y: 890), in: screen) == .bottomRight)
        #expect(SnapZone.zone(at: CGPoint(x: 700, y: 450), in: screen) == nil)
    }

    @Test func secondScreenUsesItsOwnEdges() {
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        #expect(SnapZone.zone(at: CGPoint(x: 1441, y: 500), in: right) == .left)
        #expect(SnapZone.zone(at: CGPoint(x: 100, y: 500), in: right) == nil)
    }
}

@Suite("Window rules")
struct WindowRuleTests {
    @Test func windowActionJSONRoundTrips() throws {
        let rule = Rule(trigger: KeyCombo(keyCode: 123, modifiers: [.control, .option]), action: .window(.leftHalf))
        var doc = KeyskiDocument(rules: [rule])
        doc.snapping.zones[.bottom] = .bottomHalf
        doc.snapping.zones[.top] = nil
        let data = try RuleStore.encode(doc)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"window\" : \"leftHalf\""))
        let back = try RuleStore.decode(data)
        #expect(back == doc)
        #expect(back.snapping.zones[.top] == nil)
    }

    @Test func olderFilesGetDefaultSnapping() throws {
        let back = try RuleStore.decode(Data(#"{"version":1,"rules":[]}"#.utf8))
        #expect(back.snapping == SnapSettings())
        #expect(back.snapping.zones[.left] == .leftHalf)
    }

    /// An unknown zone or action comes from a newer Keyski: the file is left alone (never saved over without it).
    @Test func unknownZoneNamesLeaveTheFileAlone() {
        let json = #"{"version":1,"snapping":{"enabled":false,"zones":{"left":"rightHalf","middle":"x"}}}"#
        #expect(throws: KeyskiDocumentError.self) { try RuleStore.decode(Data(json.utf8)) }
        let known = try? RuleStore.decode(Data(#"{"version":1,"snapping":{"enabled":false,"zones":{"left":"rightHalf"}}}"#.utf8))
        #expect(known?.snapping == SnapSettings(isEnabled: false, zones: [.left: .rightHalf]))
    }

    @Test func windowShortcutFiresOncePerPress() {
        let trigger = KeyCombo(keyCode: 123, modifiers: [.control, .option])
        var remapper = Remapper(index: RuleIndex(rules: [Rule(trigger: trigger, action: .window(.leftHalf))]))
        #expect(remapper.handle(KeyEvent(.down, keyCode: 123, modifiers: [.control, .option]), frontmostApp: nil) == .window(.leftHalf))
        #expect(remapper.handle(KeyEvent(.down, keyCode: 123, modifiers: [.control, .option], isRepeat: true), frontmostApp: nil) == .swallow)
        #expect(remapper.handle(KeyEvent(.up, keyCode: 123, modifiers: []), frontmostApp: nil) == .swallow)
    }

    @Test func recommendedShortcutsSkipKeysInUse() {
        var doc = KeyskiDocument(rules: [Rule(trigger: KeyCombo(keyCode: 123, modifiers: [.control, .option]), action: .disable)])
        let added = doc.addRecommendedWindowShortcuts()
        #expect(added == RecommendedWindowShortcuts.all.count - 1)
        #expect(doc.windowRules.count == added)
        #expect(doc.addRecommendedWindowShortcuts() == 0)
        #expect(Set(RecommendedWindowShortcuts.all.map(\.0)).count == RecommendedWindowShortcuts.all.count)
    }
}
