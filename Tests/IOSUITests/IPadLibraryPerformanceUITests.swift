import CoreImage
import Darwin
import XCTest

enum IOSUITestRunnerFamily: String {
    case phone
    case pad

    static func current() throws -> Self {
        let environment = ProcessInfo.processInfo.environment
        let identifier = environment["SIMULATOR_MODEL_IDENTIFIER"]
            ?? hardwareModelIdentifier()
        if identifier.hasPrefix("iPad") {
            return .pad
        }
        if identifier.hasPrefix("iPhone") {
            return .phone
        }
        throw DetectionError.unsupportedHardware(identifier)
    }

    private static func hardwareModelIdentifier() -> String {
        var byteCount = 0
        guard sysctlbyname(
            "hw.machine",
            nil,
            &byteCount,
            nil,
            0
        ) == 0, byteCount > 1 else {
            return "unknown"
        }
        var bytes = [CChar](repeating: 0, count: byteCount)
        guard sysctlbyname(
            "hw.machine",
            &bytes,
            &byteCount,
            nil,
            0
        ) == 0 else {
            return "unknown"
        }
        return String(
            decoding: bytes
                .prefix { $0 != 0 }
                .map { UInt8(bitPattern: $0) },
            as: UTF8.self
        )
    }

    private enum DetectionError: LocalizedError {
        case unsupportedHardware(String)

        var errorDescription: String? {
            switch self {
            case let .unsupportedHardware(identifier):
                "No se ha podido clasificar el destino UI \(identifier)."
            }
        }
    }
}

extension XCUIApplication {
    /// The library's search field, which a narrow window hides behind "Buscar".
    @MainActor
    func librarySearchField() -> XCUIElement {
        let field = textFields["Buscar en la biblioteca"]
        if !field.exists {
            let search = buttons["Buscar"].firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        return field
    }
}

@MainActor
final class IPadLibraryPerformanceUITests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        guard try IOSUITestRunnerFamily.current() == .pad else {
            throw XCTSkip(
                "Esta suite valida exclusivamente la composición de biblioteca de iPad."
            )
        }
    }

    func testEmptyLibraryHasStableEmptyState() {
        let app = launchApp(libraryCount: 0)

        XCTAssertTrue(catalog(in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["library.empty.import"].waitForExistence(timeout: 5))
        XCTAssertEqual(cards(in: app).count, 0)
    }

    func testDetailUnmountsCatalogAndRestoresSearchState() {
        let app = launchApp(libraryCount: 8)
        let catalog = catalog(in: app)
        let firstCard = cards(in: app).firstMatch

        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
        XCTAssertTrue(firstCard.waitForExistence(timeout: 5))
        let search = app.librarySearchField()
        search.tap()
        search.typeText("Juego de prueba")
        firstCard.tap()

        XCTAssertTrue(app.buttons["ipad.game.play"].waitForExistence(timeout: 3))
        XCTAssertFalse(catalog.exists, "The catalog must be unmounted while detail is visible")
        app.buttons["Biblioteca"].tap()
        XCTAssertTrue(catalog.waitForExistence(timeout: 3))
        XCTAssertEqual(search.value as? String, "Juego de prueba")
    }

    func testStressLibraryStopsAtSixtyCardsAndRemainsInteractive() {
        let app = launchApp(libraryCount: 60)
        let catalog = catalog(in: app)
        let cards = cards(in: app)

        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        catalog.swipeUp(velocity: .fast)
        catalog.swipeDown(velocity: .fast)
        XCTAssertTrue(cards.firstMatch.isHittable)
    }

    func testPlayUnmountsLibraryAndReturnsWithStatePreserved() {
        let app = launchApp(libraryCount: 8)
        let catalog = catalog(in: app)
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 5))
        let search = app.librarySearchField()
        search.tap()
        search.typeText("Juego de prueba 1")
        cards(in: app).firstMatch.tap()
        let playButton = app.buttons["ipad.game.play"]
        XCTAssertTrue(playButton.waitForExistence(timeout: 3))
        XCTAssertTrue(playButton.isEnabled)
        XCTAssertTrue(playButton.isHittable)

        playButton.tap()

        let closeButton = app.buttons["ios-game-exit"]
        XCTAssertTrue(closeButton.waitForExistence(timeout: 3))
        XCTAssertFalse(catalog.exists)
        closeButton.tap()
        XCTAssertTrue(app.buttons["ipad.game.play"].waitForExistence(timeout: 3))
        app.buttons["Biblioteca"].tap()
        XCTAssertTrue(catalog.waitForExistence(timeout: 5))
        XCTAssertEqual(
            app.textFields["Buscar en la biblioteca"].value as? String,
            "Juego de prueba 1"
        )
    }

    func testLeavingDetailCancelsPendingLaunch() {
        let app = launchApp(libraryCount: 8, launchDelayMilliseconds: 3_000)
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 5))
        cards(in: app).firstMatch.tap()
        let playButton = app.buttons["ipad.game.play"]
        XCTAssertTrue(playButton.waitForExistence(timeout: 3))
        playButton.tap()
        XCTAssertTrue(app.buttons["Iniciando…"].waitForExistence(timeout: 1))
        XCTAssertFalse(playButton.isEnabled, "A second Play tap must be blocked immediately")
        app.buttons["Biblioteca"].tap()

        XCTAssertTrue(catalog(in: app).waitForExistence(timeout: 3))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertFalse(app.buttons["ios-game-exit"].exists)
    }

    func testBackgroundCancelsPendingLaunch() {
        let app = launchApp(libraryCount: 8, launchDelayMilliseconds: 3_000)
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 5))
        cards(in: app).firstMatch.tap()
        let playButton = app.buttons["ipad.game.play"]
        XCTAssertTrue(playButton.waitForExistence(timeout: 3))
        playButton.tap()

        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        app.activate()

        XCTAssertTrue(app.buttons["ipad.game.play"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["ios-game-exit"].exists)
    }

    func testInstalledRealideaReachesGameplayWithoutEngineAlert() throws {
        let app = XCUIApplication()
        app.launch()

        let realideaCard = cards(in: app)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Realidea"))
            .firstMatch
        guard realideaCard.waitForExistence(timeout: 5) else {
            if ProcessInfo.processInfo.environment[
                "RPGMR_CERTIFICATION_CANDIDATE"
            ] == "1" {
                XCTFail("Una entrega candidata exige Realidea instalado; no se permite XCTSkip.")
                return
            }
            throw XCTSkip("Requiere una instalación física de Realidea en la biblioteca.")
        }

        realideaCard.tap()
        let playButton = app.buttons["ipad.game.play"]
        XCTAssertTrue(playButton.waitForExistence(timeout: 5))
        playButton.tap()

        XCTAssertTrue(app.buttons["ios-game-exit"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.descendants(matching: .any)["ios-game-runtime-rendering"]
                .waitForExistence(timeout: 15),
            "Realidea debe presentar al menos un frame real, no solo abrir la capa del jugador."
        )
        XCTAssertFalse(app.staticTexts["El motor ha encontrado un problema"].exists)
        XCTAssertFalse(
            app.staticTexts
                .matching(NSPredicate(format: "label CONTAINS[c] %@", "AudioUtilities"))
                .firstMatch
                .exists
        )

        let titleScreenshot = waitForRealideaTitleSurface()
        let titleAttachment = XCTAttachment(screenshot: titleScreenshot)
        titleAttachment.name = "Realidea certified 512x384 title surface"
        titleAttachment.lifetime = .keepAlways
        add(titleAttachment)
        XCTAssertGreaterThan(
            averageLuminance(
                in: titleScreenshot,
                normalizedRect: realideaRightEdgeSampleRect(
                    in: titleScreenshot
                )
            ),
            0.15,
            "Realidea conserva una franja negra dentro del viewport: el framebuffer 512x384 no llena la superficie 4:3."
        )

        let acceptButton = app.descendants(matching: .any)["ios-key-returnKey"]
        XCTAssertTrue(
            acceptButton.waitForExistence(timeout: 5),
            "El control OK debe estar disponible para iniciar una partida real."
        )
        acceptButton.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(3))

        XCTAssertFalse(app.staticTexts["El motor ha encontrado un problema"].exists)
        XCTAssertFalse(
            app.staticTexts
                .matching(NSPredicate(format: "label CONTAINS[c] %@", "EISDIR"))
                .firstMatch
                .exists,
            "Realidea no debe intentar leer Graphics/Characters/ como archivo."
        )
    }

    func testInstalledRealideaDirectTouchCrossesNativeIngress() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launch()

        let realideaCard = cards(in: app)
            .matching(NSPredicate(
                format: "label CONTAINS[c] %@",
                "Realidea"
            ))
            .firstMatch
        // The shelves are built as they come into sight.
        if !realideaCard.waitForExistence(timeout: 4) { app.swipeUp() }
        guard realideaCard.waitForExistence(timeout: 8) else {
            throw XCTSkip(
                "Requiere una instalación física de Realidea en la biblioteca."
            )
        }

        realideaCard.tap()
        let playButton = app.buttons["ipad.game.play"]
        XCTAssertTrue(playButton.waitForExistence(timeout: 5))
        playButton.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)[
                "ios-game-runtime-rendering"
            ].waitForExistence(timeout: 20)
        )
        app.buttons["ios-game-exit"].tap()
        let settingsButton = app.buttons["ios-game-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.tap()

        let directTouchSwitch =
            app.switches["Toque directo en el juego"]
        XCTAssertTrue(
            directTouchSwitch.waitForExistence(timeout: 5)
        )
        if directTouchSwitch.value as? String != "1" {
            directTouchSwitch.tap()
        }
        XCTAssertEqual(directTouchSwitch.value as? String, "1")
        app.buttons["Hecho"].tap()

        let surface =
            app.descendants(matching: .any)["ios-game-surface"]
        XCTAssertTrue(surface.waitForExistence(timeout: 8))
        XCTAssertTrue(
            waitForAccessibilityValue(
                "direct-pointer-ready",
                in: surface,
                timeout: 12
            ),
            "El ajuste se guardó, pero la geometría/lifecycle no abrió la admisión táctil."
        )

        surface.coordinate(
            withNormalizedOffset: CGVector(dx: 0.50, dy: 0.35)
        ).tap()
        XCTAssertTrue(
            waitForAccessibilityValuePrefix(
                "direct-pointer-native-ended-",
                in: surface,
                timeout: 5
            ),
            "El tap físico no cruzó el recognizer, la transformación y el ingress nativo."
        )
        let tapTerminalValue = surface.value as? String

        let dragStart = surface.coordinate(
            withNormalizedOffset: CGVector(dx: 0.44, dy: 0.42)
        )
        let dragEnd = surface.coordinate(
            withNormalizedOffset: CGVector(dx: 0.58, dy: 0.50)
        )
        dragStart.press(
            forDuration: 0.35,
            thenDragTo: dragEnd
        )
        XCTAssertTrue(
            waitForAccessibilityValuePrefix(
                "direct-pointer-native-ended-",
                in: surface,
                timeout: 5,
                excluding: tapTerminalValue
            ),
            "El drag físico no conservó captura hasta el evento terminal."
        )

        // The button pauses into the FGplay menu; leaving asks for confirmation.
        app.buttons["ios-game-exit"].tap()
        XCTAssertTrue(app.buttons["ios-pause-exit"].waitForExistence(timeout: 5))
        app.buttons["ios-pause-exit"].tap()
        XCTAssertTrue(app.buttons["ios-pause-exit-confirm"].waitForExistence(timeout: 5))
        app.buttons["ios-pause-exit-confirm"].tap()
    }

    private func waitForRealideaTitleSurface() -> XCUIScreenshot {
        let deadline = Date().addingTimeInterval(45)
        var screenshot = XCUIScreen.main.screenshot()

        while Date() < deadline {
            if averageLuminance(
                in: screenshot,
                normalizedRect: CGRect(
                    x: 0.25,
                    y: 0.75,
                    width: 0.50,
                    height: 0.10
                )
            ) > 0.20 {
                return screenshot
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            screenshot = XCUIScreen.main.screenshot()
        }

        XCTFail("Realidea no presentó su portada dentro de 45 segundos.")
        return screenshot
    }

    private func realideaRightEdgeSampleRect(
        in screenshot: XCUIScreenshot
    ) -> CGRect {
        guard let image = CIImage(image: screenshot.image),
              image.extent.height > 0
        else {
            XCTFail("No se pudo calcular el viewport físico de Realidea.")
            return .zero
        }

        let screenAspect = image.extent.width / image.extent.height
        let gameAspect = 4.0 / 3.0
        let viewportWidth = min(1, gameAspect / screenAspect)
        let viewportMinX = (1 - viewportWidth) / 2
        return CGRect(
            x: viewportMinX + viewportWidth * 0.86,
            y: 0.35,
            width: viewportWidth * 0.10,
            height: 0.30
        )
    }

    private func waitForAccessibilityValue(
        _ expected: String,
        in element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if element.value as? String == expected {
                return true
            }
            RunLoop.current.run(
                until: Date().addingTimeInterval(0.05)
            )
        } while Date() < deadline
        return element.value as? String == expected
    }

    private func waitForAccessibilityValuePrefix(
        _ expectedPrefix: String,
        in element: XCUIElement,
        timeout: TimeInterval,
        excluding excludedValue: String? = nil
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let value = element.value as? String
            if value?.hasPrefix(expectedPrefix) == true,
               value != excludedValue {
                return true
            }
            RunLoop.current.run(
                until: Date().addingTimeInterval(0.05)
            )
        } while Date() < deadline
        let value = element.value as? String
        return value?.hasPrefix(expectedPrefix) == true &&
            value != excludedValue
    }

    private func averageLuminance(
        in screenshot: XCUIScreenshot,
        normalizedRect: CGRect
    ) -> Double {
        guard let image = CIImage(image: screenshot.image) else {
            XCTFail("No se pudo leer la captura física de Realidea.")
            return 0
        }
        let extent = image.extent
        let sampleRect = CGRect(
            x: extent.minX + extent.width * normalizedRect.minX,
            y: extent.minY + extent.height * normalizedRect.minY,
            width: extent.width * normalizedRect.width,
            height: extent.height * normalizedRect.height
        ).intersection(extent)
        guard !sampleRect.isNull,
              !sampleRect.isEmpty,
              let filter = CIFilter(name: "CIAreaAverage")
        else {
            XCTFail("La región de validación de Realidea no es válida.")
            return 0
        }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: sampleRect), forKey: kCIInputExtentKey)
        guard let average = filter.outputImage else {
            XCTFail("Core Image no pudo calcular la luminancia de Realidea.")
            return 0
        }

        var rgba = [UInt8](repeating: 0, count: 4)
        CIContext().render(
            average,
            toBitmap: &rgba,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return (
            0.2126 * Double(rgba[0]) +
            0.7152 * Double(rgba[1]) +
            0.0722 * Double(rgba[2])
        ) / 255
    }

    func testOneHundredRestoreConfirmationsNeverPresentDeleteAction() {
        let app = launchApp(libraryCount: 1, cloudSnapshotCount: 1)
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 5))
        cards(in: app).firstMatch.tap()

        let backupsButton = app.buttons["ios-game-saves"]
        XCTAssertTrue(backupsButton.waitForExistence(timeout: 3))
        if !backupsButton.isHittable { app.swipeUp() }
        backupsButton.tap()

        let restore = app.buttons.matching(
            identifier: "save.cloud.restore.00000000-0000-0000-0000-000000000001"
        ).firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        for iteration in 0..<100 {
            restore.tap()
            let cancel = app.buttons["Cancelar"]
            XCTAssertTrue(
                cancel.waitForExistence(timeout: 2),
                "No apareció la confirmación de restauración en el ciclo \(iteration)"
            )
            XCTAssertFalse(
                app.buttons["Eliminar definitivamente"].exists,
                "Restaurar abrió la acción de eliminar en el ciclo \(iteration)"
            )
            cancel.tap()
        }
    }

    private func launchApp(
        libraryCount: Int,
        launchDelayMilliseconds: Int? = nil,
        cloudSnapshotCount: Int? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["RPGMR_IOS_AUTOMATION_LIBRARY_COUNT"] = String(libraryCount)
        app.launchEnvironment["RPGMR_IOS_AUTOMATION_LIBRARY_PLAYER_STUB"] = "1"
        app.launchEnvironment["RPGMR_IOS_IMPORTED_GAMES_ROOT"] =
            FileManager.default.temporaryDirectory
                .appendingPathComponent("RPGMR-UI-\(UUID().uuidString)", isDirectory: true)
                .path
        if let launchDelayMilliseconds {
            app.launchEnvironment["RPGMR_IOS_AUTOMATION_LAUNCH_DELAY_MS"] =
                String(launchDelayMilliseconds)
        }
        if let cloudSnapshotCount {
            app.launchEnvironment["RPGMR_IOS_AUTOMATION_CLOUD_SNAPSHOT_COUNT"] =
                String(cloudSnapshotCount)
        }
        app.launch()
        return app
    }

    private func catalog(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(identifier: "ipad.library.catalog")
            .firstMatch
    }

    private func cards(in app: XCUIApplication) -> XCUIElementQuery {
        // SwiftUI can expose a custom Button with a context menu as either a
        // button or another accessibility element depending on the current
        // iPadOS layout. The stable contract is its explicit identifier.
        app.descendants(matching: .any)
            .matching(identifier: "ipad.game.card")
    }

}
