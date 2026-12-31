import IOSRuntimeKit
import PlayerCore
import SwiftUI
import UIKit
import XCTest

/// Every screen FGplay tells apart, and a small iPhone both ways up.
enum IOSTestScreen {
    static var all: [(name: String, variant: IOSControlLayoutVariant, context: IOSControlArrangementContext)] {
        var screens = IOSControlLayoutVariant.allCases.map { ($0.rawValue, $0, IOSControlArrangementContext.nominal(for: $0)) }
        for (variant, size) in [(IOSControlLayoutVariant.phoneLandscape, CGSize(width: 667, height: 375)), (.phonePortrait, CGSize(width: 375, height: 667))] {
            var small = IOSControlArrangementContext.nominal(for: variant)
            small.container = size
            small.safeArea = EdgeInsets(top: size.width < size.height ? 20 : 0, leading: 0, bottom: 0, trailing: 0)
            screens.append(("small \(variant.rawValue)", variant, small))
        }
        return screens.map { screen in
            var screen = screen
            screen.2.framesGame = true
            return screen
        }
    }
}

/// The D-pad and the joystick under a real thumb: it tilts, it slides off the
/// drawing, another finger rests beside it and iOS takes the touch away.
@MainActor
final class IOSMovementTouchTests: XCTestCase {
    private let size = CGSize(width: 124, height: 124)

    /// Where a thumb lands at some degrees from the right, clockwise.
    private func thumb(_ degrees: Double, reach: CGFloat = 0.8) -> CGPoint {
        CGPoint(x: size.width / 2 * (1 + reach * cos(degrees * .pi / 180)),
                y: size.height / 2 * (1 + reach * sin(degrees * .pi / 180)))
    }

    private func keys(_ degrees: Double, reach: CGFloat = 0.8, holding held: Set<IOSInputKey> = [], eightWay: Bool = true) -> Set<IOSInputKey> {
        IOSDigitalDirectionResolver.keys(location: thumb(degrees, reach: reach), size: size, deadZoneFraction: 0.12,
                                         eightWay: eightWay, holding: held)
    }

    private func router() -> (router: IOSVirtualInputRouter, events: () -> [String]) {
        final class Log { var lines: [String] = [] }
        let log = Log(), router = IOSVirtualInputRouter()
        router.hapticsEnabled = false
        router.keyEventHandler = { log.lines.append("\($0.phase == .pressed ? "+" : "-")\($0.key.rawValue)") }
        return (router, { defer { log.lines = [] }; return log.lines })
    }

    // MARK: Directions

    func testATiltedThumbKeepsWalkingStraight() {
        // A game that moves in four directions turns towards the newest of
        // two arrows, so a tilt must not press the second one.
        for (straight, key) in [(0.0, IOSInputKey.right), (90, .down), (180, .left), (270, .up)] {
            for tilt in stride(from: -28.0, through: 28, by: 4) {
                XCTAssertEqual(keys(straight + tilt), [key], "\(tilt)° from \(key)")
            }
        }
    }

    func testDiagonalsStayEasyInGamesOfEightDirections() {
        for (middle, wanted) in [(45.0, Set<IOSInputKey>([.right, .down])), (135, [.left, .down]), (225, [.left, .up]), (315, [.right, .up])] {
            for tilt in stride(from: -13.0, through: 13, by: 1) {
                XCTAssertEqual(keys(middle + tilt), wanted, "\(tilt)° from \(middle)°")
            }
        }
    }

    func testAThumbTremblingOnABorderDoesNotFlickerBetweenDirections() {
        for eightWay in [true, false] {
            for border in 0..<360 {
                var held: Set<IOSInputKey> = keys(Double(border), eightWay: eightWay)
                var changes = 0
                for tremble in [1.5, -1.5, 1.5, -1.5, 1.5, -1.5] {
                    let next = keys(Double(border) + tremble, holding: held, eightWay: eightWay)
                    if next != held { changes += 1 }
                    held = next
                }
                XCTAssertLessThanOrEqual(changes, 1, "\(border)°, eight ways: \(eightWay)")
            }
        }
    }

    func testTurningGoesThroughEveryDirectionWithoutSticking() {
        var held: Set<IOSInputKey> = []
        var seen: [Set<IOSInputKey>] = []
        for degrees in 0..<360 {
            held = keys(Double(degrees), holding: held)
            if seen.last != held { seen.append(held) }
        }
        XCTAssertEqual(seen, [[.right], [.right, .down], [.down], [.down, .left], [.left], [.left, .up], [.up], [.up, .right], [.right]])
    }

    // MARK: Nothing left down, nothing lost

    func testANewPressReachesTheGameAfterEverythingWasReleased() {
        let (router, events) = router()
        var pad = IOSHeldDirections()
        pad.hold([.right], through: router, source: "pad")
        XCTAssertEqual(events(), ["+right"])
        // Pause, settings or the background let every key go while iOS keeps
        // the touch to itself: the control never hears that it ended.
        router.releaseAll()
        XCTAssertEqual(events(), ["-right"])
        pad.hold([.right], through: router, source: "pad")
        XCTAssertEqual(events(), ["+right"], "the next press on the same arrow")
        pad.hold([], through: router, source: "pad")
        XCTAssertEqual(events(), ["-right"])
        XCTAssertTrue(router.pressedKeys.isEmpty)
    }

    /// A finger the test puts where it wants.
    private final class Finger: UITouch {
        var point: CGPoint
        init(_ x: CGFloat, _ y: CGFloat) { point = CGPoint(x: x, y: y); super.init() }
        override func location(in view: UIView?) -> CGPoint { point }
    }

    /// The pad as the game sees it: what its surface hears goes to the router.
    private func pad() -> (surface: IOSTouchSurfaceView, router: IOSVirtualInputRouter, events: () -> [String]) {
        final class Held { var keys = IOSHeldDirections() }
        let (router, events) = router(), held = Held(), surface = IOSTouchSurfaceView()
        surface.margin = 10
        surface.frame = CGRect(x: 0, y: 0, width: 144, height: 144)
        surface.onEvent = { event in
            held.keys.hold(event.phase == .up ? [] : IOSDigitalDirectionResolver.keys(
                location: event.location, size: CGSize(width: 124, height: 124), deadZoneFraction: 0.12, eightWay: true,
                holding: held.keys.keys), through: router, source: "pad")
        }
        return (surface, router, events)
    }

    func testATouchTakenAwayByIOSLetsTheArrowGoAndTheNextOneWorks() {
        let (surface, router, events) = pad()
        for _ in 0..<3 {
            let finger = Finger(120, 72)
            surface.touchesBegan([finger], with: nil)
            XCTAssertEqual(events(), ["+right"])
            surface.touchesCancelled([finger], with: nil)
            XCTAssertEqual(events(), ["-right"])
        }
        XCTAssertTrue(router.pressedKeys.isEmpty)
    }

    func testTwoFingersOnThePadStillWalk() {
        let (surface, router, events) = pad()
        let thumb = Finger(120, 72), other = Finger(72, 130)
        surface.touchesBegan([thumb], with: nil)
        XCTAssertEqual(events(), ["+right"])
        // The last to land leads; when it lifts, the thumb does again.
        surface.touchesBegan([other], with: nil)
        XCTAssertEqual(events(), ["-right", "+down"])
        surface.touchesEnded([other], with: nil)
        XCTAssertEqual(events(), ["-down", "+right"])
        surface.touchesEnded([thumb], with: nil)
        XCTAssertEqual(events(), ["-right"])
        // Both at the same instant.
        surface.touchesBegan([Finger(120, 72), Finger(118, 74)], with: nil)
        XCTAssertEqual(events(), ["+right"])
        XCTAssertEqual(router.pressedKeys, [.right])
    }

    func testAFingerHeldThroughAPauseWalksAgainWhenItMoves() {
        let (surface, router, events) = pad()
        let finger = Finger(120, 72)
        surface.touchesBegan([finger], with: nil)
        router.releaseAll()
        surface.isEnabled = false
        XCTAssertEqual(events(), ["+right", "-right"])
        finger.point.y = 120
        surface.touchesMoved([finger], with: nil)
        XCTAssertEqual(events(), [], "nothing reaches a paused game")
        surface.isEnabled = true
        finger.point.y = 73
        surface.touchesMoved([finger], with: nil)
        XCTAssertEqual(events(), ["+right"])
        surface.touchesEnded([finger], with: nil)
        XCTAssertEqual(events(), ["-right"])
        // Lifted during the pause: nothing is left down.
        surface.touchesBegan([finger], with: nil)
        router.releaseAll()
        surface.isEnabled = false
        surface.touchesEnded([finger], with: nil)
        surface.isEnabled = true
        _ = events()
        surface.touchesBegan([Finger(120, 72)], with: nil)
        XCTAssertEqual(events(), ["+right"])
    }

    func testARoundButtonLeavesItsCornersAlone() {
        let surface = IOSTouchSurfaceView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        XCTAssertTrue(surface.point(inside: CGPoint(x: 2, y: 2), with: nil))
        surface.isRound = true
        XCTAssertFalse(surface.point(inside: CGPoint(x: 2, y: 2), with: nil))
        XCTAssertTrue(surface.point(inside: CGPoint(x: 30, y: 1), with: nil))
        XCTAssertTrue(surface.isMultipleTouchEnabled)
    }

    // MARK: Around the drawing

    private func frame(_ element: IOSControlElement, _ scene: IOSControlScene) -> CGRect {
        IOSControlPlacementResolver.frame(for: element, in: scene.container)
    }

    func testTheThumbMayMissTheDrawingByABitAndNeverTakesANeighboursTouch() throws {
        for (name, variant, context) in IOSTestScreen.all {
            for mode in IOSMovementControlMode.allCases {
                for isAutomatic in [true, false] {
                    var layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: variant, includeHostTurbo: true)
                    for kind in IOSControlElementKind.hostButtons { layout.setHostButton(kind, visible: true) }
                    layout.setMovementMode(mode)
                    if !isAutomatic { layout.arrangement = .custom }
                    let scene = IOSControlScene.make(layout: layout, context: context, pauseName: "Pausa", fastForwardName: "×2")
                    let movement = scene.elements.filter(\.kind.isMovement)
                    XCTAssertEqual(movement.count, mode == .both ? 2 : 1)
                    for element in movement {
                        let margin = scene.touchMargin(of: element)
                        let what = "\(name) \(mode) automatic: \(isAutomatic) margin \(margin)"
                        if isAutomatic, mode != .both { XCTAssertGreaterThanOrEqual(margin, 4, what) }
                        XCTAssertLessThanOrEqual(margin, 16, what)
                        guard margin > 0 else { continue }
                        let area = frame(element, scene).insetBy(dx: 0.5 - margin, dy: 0.5 - margin)
                        for other in scene.elements where other.id != element.id {
                            let taken = other.kind.isMovement ? scene.touchMargin(of: other) : 0
                            XCTAssertFalse(area.intersects(frame(other, scene).insetBy(dx: -taken, dy: -taken)), "\(what) over \(other.label)")
                        }
                        for button in [scene.pause] + scene.hostButtonFrames { XCTAssertFalse(area.intersects(button), what) }
                    }
                }
            }
        }
    }

    func testJoystickAndPadTogetherHaveAPlaceEachWhicheverComesFirst() {
        for (name, variant, context) in IOSTestScreen.all {
            for isReversed in [false, true] {
                var layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: variant, includeHostTurbo: true)
                    for kind in IOSControlElementKind.hostButtons { layout.setHostButton(kind, visible: true) }
                layout.setMovementMode(.both)
                if isReversed { layout.elements.reverse() }
                let scene = IOSControlScene.make(layout: layout, context: context, pauseName: "Pausa", fastForwardName: "×2")
                let frames = scene.elements.filter(\.kind.isMovement).map { frame($0, scene) }
                XCTAssertEqual(frames.count, 2)
                XCTAssertFalse(frames[0].insetBy(dx: 0.5, dy: 0.5).intersects(frames[1]), "\(name) reversed: \(isReversed) \(frames)")
            }
        }
    }

    func testTheGameIsToldTheSameAreaThatTakesTheTouch() throws {
        final class Box { var regions: [String: CGRect] = [:] }
        let box = Box()
        func show(_ margin: CGFloat, _ isActive: Bool) -> some View {
            Color.clear.frame(width: 100, height: 100)
                .modifier(IOSControlRegionReporter(id: "pad", isActive: isActive, margin: margin, report: { box.regions[$0] = $1 }))
        }
        let host = UIHostingController(rootView: show(0, true))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        func settle() { window.layoutIfNeeded(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
        settle()
        let drawn = try XCTUnwrap(box.regions["pad"])
        XCTAssertEqual(drawn.width, 100)
        host.rootView = show(12, true)
        settle()
        XCTAssertEqual(box.regions["pad"], drawn.insetBy(dx: -12, dy: -12))
        host.rootView = show(12, false)
        settle()
        XCTAssertNil(box.regions["pad"])
    }
}
