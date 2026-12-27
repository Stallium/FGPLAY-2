import IOSRuntimeKit
import SwiftUI
import UIKit
import XCTest

/// The status bar covers the top of the exit button and takes its touches, so
/// it has to go when a game fills the screen and come back in the library. The
/// system only looks at the answer when it is asked to.
@MainActor
final class IOSRootHostingControllerTests: XCTestCase {
    private final class Controller: IOSRootHostingController<Color> {
        private(set) var lastAnswer: Bool?

        override func setNeedsStatusBarAppearanceUpdate() {
            super.setNeedsStatusBarAppearanceUpdate()
            lastAnswer = prefersStatusBarHidden
        }
    }

    private let portrait = CGRect(x: 0, y: 0, width: 820, height: 1180)
    private let landscape = CGRect(x: 0, y: 0, width: 1180, height: 820)
    private var lifecycle: IOSPlatformLifecycleController!
    private var controller: Controller!

    override func setUp() async throws {
        lifecycle = IOSPlatformLifecycleController()
        controller = Controller(rootView: Color.black, lifecycle: lifecycle)
    }

    func testTheStatusBarHidesWhenAGameOpensOnALandscapeScreen() {
        show(landscape)
        lifecycle.beginGameplay()
        settle()

        XCTAssertEqual(controller.lastAnswer, true)
    }

    func testTheStatusBarHidesOnceTheScreenHasTurnedForTheGame() {
        show(portrait)
        lifecycle.beginGameplay()
        settle()
        show(landscape)
        settle()

        XCTAssertEqual(controller.lastAnswer, true)
    }

    func testTheStatusBarComesBackWithAnUprightGameAndInTheLibrary() {
        show(landscape)
        lifecycle.beginGameplay()
        settle()
        show(portrait)
        settle()
        XCTAssertEqual(controller.lastAnswer, false)

        show(landscape)
        settle()
        XCTAssertEqual(controller.lastAnswer, true)
        lifecycle.beginEngineTeardown()
        lifecycle.completeEngineTeardown(requiresAppRelaunch: false)
        settle()
        XCTAssertEqual(controller.lastAnswer, false)
    }

    /// Measured on an iPad Pro 11: a window has 10 points of its own, a full
    /// screen 32. iPadOS 26 leaves the 10 when a window becomes full screen.
    func testTheAppStartsBelowTheWindowButtonsAndTheStatusBar() {
        func extra(fills: Bool, safeTop: CGFloat, bar: CGFloat) -> CGFloat {
            IOSTopClearance.extra(fillsScreen: fills, safeTop: safeTop, buttonsBottom: 44, statusBarHeight: bar)
        }

        XCTAssertEqual(extra(fills: false, safeTop: 10, bar: 32), 34)
        XCTAssertEqual(extra(fills: true, safeTop: 32, bar: 32), 0)
        XCTAssertEqual(extra(fills: true, safeTop: 10, bar: 32), 22)
        XCTAssertEqual(extra(fills: true, safeTop: 10, bar: 0), 0, "A game without a status bar takes the whole screen.")
    }

    private func show(_ bounds: CGRect) {
        controller.view.frame = bounds
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
    }

    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}
