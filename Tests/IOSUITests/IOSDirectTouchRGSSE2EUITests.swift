import CoreImage
import XCTest

/// Simulator-only proof that direct touch reaches a real RGSS1 frame on
/// iPhone and iPad.
///
/// The dedicated runner installs `RPGMRDirectTouchFixture` into the target
/// app's simulator container before enabling this suite. Normal UI-test runs
/// skip it so they never depend on mutable user or physical-device data.
@MainActor
final class IOSDirectTouchRGSSE2EUITests: XCTestCase {
    private let fixtureFolderName = "RPGMRDirectTouchFixture"
    private let tapRGSSPoint = CGPoint(x: 320, y: 168)
    private let dragStartRGSSPoint = CGPoint(x: 282, y: 202)
    private let dragEndRGSSPoint = CGPoint(x: 371, y: 298)

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment[
            "RPGMR_RUN_DIRECT_TOUCH_RGSS_E2E"
        ] == "1" else {
            throw XCTSkip(
                "Se ejecuta únicamente mediante run-direct-touch-rgss-e2e.sh."
            )
        }
        let family = try IOSUITestRunnerFamily.current()
        guard family == .pad || family == .phone else {
            throw XCTSkip(
                "La prueba visual exige una interfaz iPhone o iPad."
            )
        }
    }

    func testTapAndDragReachRGSSAtTheTransformedCoordinates() {
        let app = XCUIApplication()
        app.launchEnvironment["RPGMR_IOS_FIXTURE_GAME_PATH"] =
            "/RPGMR-Automation/\(fixtureFolderName)"
        app.launchEnvironment["RPGMR_IOS_FIXTURE_PROFILE"] =
            "pokemon_iberia"
        app.launchEnvironment["RPGMR_IOS_AUTOMATION_FIXTURE_AUTOLAUNCH"] =
            "0"
        app.launchEnvironment["RPGMR_FIXTURE_FRAMES"] = "10000"
        app.launch()

        let fixtureCard = app.descendants(matching: .any)
            .matching(identifier: "ipad.game.card")
            .matching(NSPredicate(
                format: "label CONTAINS[c] %@",
                "RPGMR iOS RGSS1 Smoke"
            ))
            .firstMatch
        XCTAssertTrue(
            fixtureCard.waitForExistence(timeout: 8),
            "El fixture debe registrarse en la biblioteca sin autoarrancarse."
        )

        // The manually hosted SwiftUI scene can be mounted after the first
        // didBecomeActive callback. A real background/foreground cycle gives
        // the lifecycle controller one unambiguous active transition before
        // SDL/ANGLE consume it, matching a human launch from the Library.
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        app.activate()
        XCTAssertTrue(
            waitForForeground(app, timeout: 5),
            "La app no recuperó el estado foreground antes de Play."
        )

        let activeFixtureCard = app.descendants(matching: .any)
            .matching(identifier: "ipad.game.card")
            .matching(NSPredicate(
                format: "label CONTAINS[c] %@",
                "RPGMR iOS RGSS1 Smoke"
            ))
            .firstMatch
        XCTAssertTrue(activeFixtureCard.waitForExistence(timeout: 5))
        activeFixtureCard.tap()
        let playButton = app.buttons["ipad.game.play"]
        XCTAssertTrue(playButton.waitForExistence(timeout: 5))
        XCTAssertTrue(playButton.isEnabled)
        playButton.tap()

        // SDL_main owns the process main thread during a live RGSS session.
        // Querying the target's accessibility tree here makes XCTest wait for
        // the outer UIApplication loop even though SDL is correctly pumping
        // UIKit. Prove readiness from the rendered fixture instead: screen
        // capture remains independent of the target's main-thread snapshot.
        guard let initialEvidence = waitForFixtureGeometry(timeout: 30) else {
            XCTFail("El fixture RGSS real no alcanzó un frame identificable.")
            return
        }
        let geometry = initialEvidence.geometry
        let tapPoint = geometry.screenPoint(forRGSSPoint: tapRGSSPoint)
        let beforeTap = initialEvidence.screenshot
        let beforeTapScore = magentaScore(
            in: beforeTap,
            aroundScreenPoint: tapPoint
        )
        XCTAssertLessThan(
            beforeTapScore,
            0.20,
            "El marcador RGSS no puede existir antes del primer tap."
        )

        let screenRoot = XCUIApplication(
            bundleIdentifier: "com.apple.springboard"
        )
        screenCoordinate(
            in: screenRoot,
            point: tapPoint
        ).tap()
        let tapEvidence = waitForMagentaMarker(
            aroundScreenPoint: tapPoint,
            timeout: 8
        )
        XCTAssertNotNil(
            tapEvidence,
            "RGSS no dibujó el marcador persistente en el punto transformado."
        )
        guard let tapEvidence else { return }
        XCTAssertGreaterThan(tapEvidence.score - beforeTapScore, 0.30)
        attach(
            before: beforeTap,
            after: tapEvidence.screenshot,
            name: "tap",
            geometry: geometry,
            screenPoint: tapPoint,
            expectedRGSSPoint: tapRGSSPoint,
            beforeScore: beforeTapScore,
            afterScore: tapEvidence.score
        )

        let dragStartPoint = geometry.screenPoint(
            forRGSSPoint: dragStartRGSSPoint
        )
        let dragEndPoint = geometry.screenPoint(
            forRGSSPoint: dragEndRGSSPoint
        )
        screenCoordinate(
            in: screenRoot,
            point: dragStartPoint
        ).press(
            forDuration: 0.35,
            thenDragTo: screenCoordinate(
                in: screenRoot,
                point: dragEndPoint
            )
        )
        let dragEvidence = waitForMagentaMarker(
            aroundScreenPoint: dragEndPoint,
            timeout: 8
        )
        XCTAssertNotNil(
            dragEvidence,
            "RGSS no desplazó el marcador hasta el final transformado del drag."
        )
        guard let dragEvidence else { return }
        let oldTapScoreAfterDrag = magentaScore(
            in: dragEvidence.screenshot,
            aroundScreenPoint: tapPoint
        )
        XCTAssertGreaterThan(dragEvidence.score, 0.34)
        XCTAssertGreaterThan(
            dragEvidence.score - oldTapScoreAfterDrag,
            0.25,
            "El marcador debe moverse; no puede quedar en la coordenada del tap."
        )
        attach(
            before: tapEvidence.screenshot,
            after: dragEvidence.screenshot,
            name: "drag",
            geometry: geometry,
            screenPoint: dragEndPoint,
            expectedRGSSPoint: dragEndRGSSPoint,
            beforeScore: oldTapScoreAfterDrag,
            afterScore: dragEvidence.score
        )

        app.terminate()
    }

    private struct FixtureGeometry {
        let innerRGSSRect: CGRect
        let surfaceFrame: CGRect
        let pointsPerRGSSPixel: CGFloat

        func screenPoint(forRGSSPoint point: CGPoint) -> CGPoint {
            CGPoint(
                x: surfaceFrame.minX + point.x * pointsPerRGSSPixel,
                y: surfaceFrame.minY + point.y * pointsPerRGSSPixel
            )
        }
    }

    private func waitForForeground(
        _ app: XCUIApplication,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if app.state == .runningForeground {
                return true
            }
            RunLoop.current.run(
                until: Date().addingTimeInterval(0.05)
            )
        } while Date() < deadline
        return app.state == .runningForeground
    }

    private func waitForFixtureGeometry(
        timeout: TimeInterval
    ) -> (screenshot: XCUIScreenshot, geometry: FixtureGeometry)? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let screenshot = XCUIScreen.main.screenshot()
            if let geometry = fixtureGeometry(in: screenshot) {
                return (screenshot, geometry)
            }
            RunLoop.current.run(
                until: Date().addingTimeInterval(0.20)
            )
        } while Date() < deadline
        return nil
    }

    private func fixtureGeometry(
        in screenshot: XCUIScreenshot
    ) -> FixtureGeometry? {
        guard
            let inputImage = CIImage(image: screenshot.image),
            screenshot.image.size.width > 0,
            screenshot.image.size.height > 0
        else {
            return nil
        }
        let extent = inputImage.extent.integral
        let pixelWidth = Int(extent.width)
        let pixelHeight = Int(extent.height)
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }

        let rowBytes = pixelWidth * 4
        var pixels = [UInt8](
            repeating: 0,
            count: rowBytes * pixelHeight
        )
        CIContext().render(
            inputImage,
            toBitmap: &pixels,
            rowBytes: rowBytes,
            bounds: extent,
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        var minimumX = pixelWidth
        var maximumX = -1
        var minimumScreenY = pixelHeight
        var maximumScreenY = -1
        var matchCount = 0
        // This is a certification path, not a performance-sensitive detector.
        // Scan every pixel so the inferred scale and origin can support the
        // trace gate's ±1 RGSS-pixel coordinate contract. A four-pixel sample
        // grid can bias both edges of a floating iPadOS window enough to move
        // the end of a long drag by two logical rows.
        let stride = 1
        for imageY in Swift.stride(
            from: 0,
            to: pixelHeight,
            by: stride
        ) {
            // `CIContext.render(...toBitmap:)` has already materialized the
            // screenshot's UIImage orientation into top-left row order. A
            // second Core Image style Y inversion here mirrors the recovered
            // surface vertically: the native trace then receives a valid tap,
            // but at a different RGSS row than the one this test intended.
            let screenY = imageY
            for x in Swift.stride(
                from: 0,
                to: pixelWidth,
                by: stride
            ) {
                let offset = imageY * rowBytes + x * 4
                let red = Int(pixels[offset])
                let green = Int(pixels[offset + 1])
                let blue = Int(pixels[offset + 2])
                // The fixture background is the exact RGSS color
                // (33, 46, 77). Keep this range deliberately tight:
                // iPadOS 26 can host the app in a floating landscape window
                // over a blue desktop whose gradient also satisfies a broad
                // "dark blue" predicate. Including that desktop makes the
                // inferred RGSS rectangle span the whole physical display.
                guard
                    red >= 29, red <= 38,
                    green >= 41, green <= 52,
                    blue >= 70, blue <= 86
                else {
                    continue
                }
                minimumX = min(minimumX, x)
                maximumX = max(maximumX, x)
                minimumScreenY = min(minimumScreenY, screenY)
                maximumScreenY = max(maximumScreenY, screenY)
                matchCount += 1
            }
        }
        guard matchCount > 20_000, maximumX >= minimumX,
              maximumScreenY >= minimumScreenY else {
            return nil
        }

        let pointsPerPixelX =
            screenshot.image.size.width / CGFloat(pixelWidth)
        let pointsPerPixelY =
            screenshot.image.size.height / CGFloat(pixelHeight)
        let innerRect = CGRect(
            x: CGFloat(minimumX) * pointsPerPixelX,
            y: CGFloat(minimumScreenY) * pointsPerPixelY,
            width: CGFloat(maximumX - minimumX + stride) *
                pointsPerPixelX,
            height: CGFloat(maximumScreenY - minimumScreenY + stride) *
                pointsPerPixelY
        )

        // The fixture paints this exact logical rectangle at (28, 28).
        // Recovering the full 640×480 surface from pixels proves the same
        // transform that the native pointer ingress is expected to invert.
        let horizontalScale = innerRect.width / 584
        let verticalScale = innerRect.height / 424
        let largestScale = max(horizontalScale, verticalScale)
        guard largestScale > 0,
              abs(horizontalScale - verticalScale) / largestScale < 0.05
        else {
            return nil
        }
        let scale = (horizontalScale + verticalScale) / 2
        let surfaceFrame = CGRect(
            x: innerRect.minX - 28 * scale,
            y: innerRect.minY - 28 * scale,
            width: 640 * scale,
            height: 480 * scale
        )
        let isPortrait =
            screenshot.image.size.height > screenshot.image.size.width
        let occupiesExpectedScreenArea = isPortrait
            ? surfaceFrame.width >= screenshot.image.size.width * 0.75 &&
                surfaceFrame.height >= screenshot.image.size.height * 0.25
            : surfaceFrame.width >= screenshot.image.size.width * 0.55 &&
                surfaceFrame.height >= screenshot.image.size.height * 0.75
        guard
            // A 4:3 game is height-bound on a landscape screen and
            // width-bound in iPhone portrait. These dual bounds reject
            // desktop/background false positives without assuming one idiom.
            occupiesExpectedScreenArea,
            surfaceFrame.minX >= -4,
            surfaceFrame.maxX <= screenshot.image.size.width + 4,
            surfaceFrame.minY >= -4,
            surfaceFrame.maxY <= screenshot.image.size.height + 4
        else {
            return nil
        }
        return FixtureGeometry(
            innerRGSSRect: innerRect,
            surfaceFrame: surfaceFrame,
            pointsPerRGSSPixel: scale
        )
    }

    private func screenCoordinate(
        in screenRoot: XCUIApplication,
        point: CGPoint
    ) -> XCUICoordinate {
        // App-relative coordinates only equal physical-screen coordinates
        // while the app is full screen. Starting with iPadOS 26 the app can
        // remain in a floating landscape window over a portrait desktop.
        // SpringBoard owns the full display, so its normalized coordinate
        // remains aligned with XCUIScreen.main.screenshot() in both modes.
        //
        // Use SpringBoard's real frame rather than the screenshot dimensions:
        // on windowed iPadOS the system scene can exclude a small vertical
        // region. Dividing by the screenshot height alone introduces a
        // position-dependent error of up to several RGSS rows.
        let screenFrame = screenRoot.frame
        XCTAssertGreaterThan(screenFrame.width, 0)
        XCTAssertGreaterThan(screenFrame.height, 0)
        return screenRoot.coordinate(withNormalizedOffset: CGVector(
            dx: (point.x - screenFrame.minX) / screenFrame.width,
            dy: (point.y - screenFrame.minY) / screenFrame.height
        ))
    }

    private func waitForMagentaMarker(
        aroundScreenPoint point: CGPoint,
        timeout: TimeInterval
    ) -> (screenshot: XCUIScreenshot, score: Double)? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let screenshot = XCUIScreen.main.screenshot()
            let score = magentaScore(
                in: screenshot,
                aroundScreenPoint: point
            )
            if score > 0.34 {
                return (screenshot, score)
            }
            RunLoop.current.run(
                until: Date().addingTimeInterval(0.10)
            )
        } while Date() < deadline
        return nil
    }

    private func magentaScore(
        in screenshot: XCUIScreenshot,
        aroundScreenPoint point: CGPoint
    ) -> Double {
        let rgba = averageRGBA(
            in: screenshot,
            screenRect: CGRect(
                x: point.x - 20,
                y: point.y - 20,
                width: 40,
                height: 40
            )
        )
        return max(0, ((rgba.red + rgba.blue) / 2) - rgba.green)
    }

    private func averageRGBA(
        in screenshot: XCUIScreenshot,
        screenRect: CGRect
    ) -> (red: Double, green: Double, blue: Double, alpha: Double) {
        guard let image = CIImage(image: screenshot.image),
              screenshot.image.size.width > 0,
              screenshot.image.size.height > 0
        else {
            XCTFail("No se pudo leer la captura del simulador.")
            return (0, 0, 0, 0)
        }
        let extent = image.extent.integral
        let pixelWidth = Int(extent.width)
        let pixelHeight = Int(extent.height)
        guard pixelWidth > 0, pixelHeight > 0 else {
            XCTFail("La región de evidencia visual está fuera de pantalla.")
            return (0, 0, 0, 0)
        }
        let rowBytes = pixelWidth * 4
        var pixels = [UInt8](
            repeating: 0,
            count: rowBytes * pixelHeight
        )
        CIContext().render(
            image,
            toBitmap: &pixels,
            rowBytes: rowBytes,
            bounds: extent,
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        // Use the same materialized top-left bitmap convention as the fixture
        // geometry detector. Mixing this with Core Image's abstract
        // bottom-left crop coordinates mirrors the evidence window and can
        // miss a marker that the RGSS frame visibly rendered.
        let scaleX = CGFloat(pixelWidth) / screenshot.image.size.width
        let scaleY = CGFloat(pixelHeight) / screenshot.image.size.height
        let minimumX = max(0, Int(floor(screenRect.minX * scaleX)))
        let maximumX = min(
            pixelWidth,
            Int(ceil(screenRect.maxX * scaleX))
        )
        let minimumY = max(0, Int(floor(screenRect.minY * scaleY)))
        let maximumY = min(
            pixelHeight,
            Int(ceil(screenRect.maxY * scaleY))
        )
        guard minimumX < maximumX, minimumY < maximumY else {
            XCTFail("La región de evidencia visual está fuera de pantalla.")
            return (0, 0, 0, 0)
        }

        var red: UInt64 = 0
        var green: UInt64 = 0
        var blue: UInt64 = 0
        var alpha: UInt64 = 0
        var sampleCount: UInt64 = 0
        for y in minimumY..<maximumY {
            for x in minimumX..<maximumX {
                let offset = y * rowBytes + x * 4
                red += UInt64(pixels[offset])
                green += UInt64(pixels[offset + 1])
                blue += UInt64(pixels[offset + 2])
                alpha += UInt64(pixels[offset + 3])
                sampleCount += 1
            }
        }
        guard sampleCount > 0 else {
            XCTFail("La región de evidencia visual no contiene píxeles.")
            return (0, 0, 0, 0)
        }
        let denominator = Double(sampleCount * 255)
        return (
            Double(red) / denominator,
            Double(green) / denominator,
            Double(blue) / denominator,
            Double(alpha) / denominator
        )
    }

    private func attach(
        before: XCUIScreenshot,
        after: XCUIScreenshot,
        name: String,
        geometry: FixtureGeometry,
        screenPoint: CGPoint,
        expectedRGSSPoint: CGPoint,
        beforeScore: Double,
        afterScore: Double
    ) {
        let beforeAttachment = XCTAttachment(screenshot: before)
        beforeAttachment.name = "RGSS direct touch \(name) · before"
        beforeAttachment.lifetime = .keepAlways
        add(beforeAttachment)

        let afterAttachment = XCTAttachment(screenshot: after)
        afterAttachment.name = "RGSS direct touch \(name) · after"
        afterAttachment.lifetime = .keepAlways
        add(afterAttachment)

        let diagnostics = XCTAttachment(string: """
        phase=\(name)
        inferred_inner_rgss_rect=\(geometry.innerRGSSRect)
        inferred_surface_frame=\(geometry.surfaceFrame)
        points_per_rgss_pixel=\(geometry.pointsPerRGSSPixel)
        injected_screen_point=(\(screenPoint.x),\(screenPoint.y))
        expected_rgss=(\(Int(expectedRGSSPoint.x)),\(Int(expectedRGSSPoint.y)))
        magenta_before=\(beforeScore)
        magenta_after=\(afterScore)
        """)
        diagnostics.name = "RGSS direct touch \(name) · coordinates"
        diagnostics.lifetime = .keepAlways
        add(diagnostics)
    }
}
