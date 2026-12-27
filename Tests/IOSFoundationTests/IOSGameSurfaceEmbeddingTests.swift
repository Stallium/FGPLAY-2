@testable import IOSRuntimeKit
import UIKit
import XCTest

/// SDL opens a window of its own in front of the app. The game has to end up
/// inside the app's window however long it takes to prepare, and SDL's window
/// must never be left showing: it would cover the controls, the menu and every
/// notice.
@MainActor
final class IOSGameSurfaceEmbeddingTests: XCTestCase {
    private var hostWindow: UIWindow!
    private var gameWindow: UIWindow!
    private var gameView: UIView { gameWindow.rootViewController!.view }

    override func setUp() async throws {
        hostWindow = makeWindow()
        gameWindow = makeWindow()
        gameWindow.isHidden = false
        // The view belongs to SDL's controller for as long as the window lives.
        _ = gameView
    }

    override func tearDown() async throws {
        hostWindow.isHidden = true
        gameWindow.isHidden = true
        hostWindow = nil
        gameWindow = nil
    }

    private func makeWindow() -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        window.rootViewController = UIViewController()
        window.rootViewController?.loadViewIfNeeded()
        return window
    }

    private func connectHost(to surface: IOSGameSurfaceHandle) -> IOSGameSurfaceHostView {
        let host = IOSGameSurfaceHostView(frame: hostWindow.bounds)
        hostWindow.rootViewController!.view.addSubview(host)
        surface.connect(to: host)
        return host
    }

    private func waitUntil(_ limit: TimeInterval = 2, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(limit)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func testAGameThatTakesLongToPrepareStillEndsUpInsideTheApp() async {
        let surface = IOSGameSurfaceHandle()
        var isEngineReady = false
        surface.installSDLWindowProvider { [gameWindow] in isEngineReady ? gameWindow : nil }
        let host = connectHost(to: surface)

        // Longer than the two seconds after which the app used to give up.
        try? await Task.sleep(for: .milliseconds(2_400))
        XCTAssertFalse(gameView.isDescendant(of: host))
        isEngineReady = true

        await waitUntil { gameView.isDescendant(of: host) }
        XCTAssertTrue(gameView.isDescendant(of: host))
        XCTAssertTrue(gameWindow.isHidden)
    }

    func testTheGameFollowsAHostThatSwiftUIRebuilds() async {
        let surface = IOSGameSurfaceHandle()
        surface.installSDLWindowProvider { [gameWindow] in gameWindow }
        let first = connectHost(to: surface)
        await waitUntil { gameView.isDescendant(of: first) }
        XCTAssertTrue(gameView.isDescendant(of: first))

        // SwiftUI makes the new view before it takes the old one down.
        let second = connectHost(to: surface)
        surface.disconnect(from: first)
        await waitUntil { gameView.isDescendant(of: second) }
        XCTAssertTrue(gameView.isDescendant(of: second))
        XCTAssertTrue(gameWindow.isHidden)
    }

    func testTakingTheGameDownNeverUncoversSDLsWindow() async {
        let surface = IOSGameSurfaceHandle()
        surface.installSDLWindowProvider { [gameWindow] in gameWindow }
        let host = connectHost(to: surface)
        await waitUntil { gameView.isDescendant(of: host) }

        surface.disconnect(from: host)
        XCTAssertFalse(gameView.isDescendant(of: host))
        XCTAssertTrue(gameWindow.isHidden)

        let next = connectHost(to: surface)
        await waitUntil { gameView.isDescendant(of: next) }
        surface.clearSDLWindowProvider()
        XCTAssertTrue(gameWindow.isHidden)
    }

    func testTheEngineCreatesItsWindowBehindTheApp() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        func source(_ name: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent("ThirdParty/mkxp-z-apple-mobile/src/\(name)"),
                       encoding: .utf8)
        }
        XCTAssertTrue(try source("main.cpp").contains("SDL_Window *win = mkxp_createWindowBehindHost("))
        let helper = try source("angle_native_layer.mm")
        let hide = try XCTUnwrap(helper.range(of: "info.info.uikit.window.hidden = YES;"))
        let key = try XCTUnwrap(helper.range(of: "[hostWindow makeKeyWindow];"))
        XCTAssertLessThan(hide.lowerBound, key.lowerBound)
    }
}
