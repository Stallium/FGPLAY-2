import XCTest

/// Runs only against an isolated synthetic library and the player transition
/// stub. It never imports user games, starts RGSS, enables Turbo or writes saves.
@MainActor
final class IOSLibraryDesignUITests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    func testIPhonePortraitLibraryDetailSettingsAndStubPlayer() throws {
        try requireFamily(.phone)
        XCUIDevice.shared.orientation = .portrait
        let app = launchSyntheticLibrary()
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 8))
        XCTAssertLessThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
        verifyLibraryAndDetail(in: app, attachmentPrefix: "iPhone-portrait")
        returnToLibrary(in: app)
        verifyAppSettings(in: app, attachmentPrefix: "iPhone-portrait")
        openFirstSyntheticGame(in: app)
        verifyStubPlayerAndReturn(in: app, attachmentPrefix: "iPhone-portrait")
    }

    func testIPadLandscapeLibraryDetailSettingsAndStubPlayer() throws {
        try requireFamily(.pad)
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchSyntheticLibrary()
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
        verifyLibraryAndDetail(in: app, attachmentPrefix: "iPad-landscape")
        returnToLibrary(in: app)
        verifyAppSettings(in: app, attachmentPrefix: "iPad-landscape")
        openFirstSyntheticGame(in: app)
        verifyStubPlayerAndReturn(in: app, attachmentPrefix: "iPad-landscape")
    }

    func testIPadPortraitLibraryDetailAndAppSettings() throws {
        try requireFamily(.pad)
        XCUIDevice.shared.orientation = .portrait
        let app = launchSyntheticLibrary()
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 8))
        XCTAssertLessThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
        verifyLibraryAndDetail(in: app, attachmentPrefix: "iPad-portrait")
        turn(app, to: .landscapeLeft)
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
        assertDetailActionsFitWindow(in: app)
        capture(app, named: "iPad-portrait-03b-detail-rotated-landscape")
        turn(app, to: .portrait)
        XCTAssertLessThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
        assertDetailActionsFitWindow(in: app)
        capture(app, named: "iPad-portrait-03c-detail-rotated-back")
        returnToLibrary(in: app)
        verifyAppSettings(in: app, attachmentPrefix: "iPad-portrait")
        capture(app, named: "iPad-portrait-05-library-after-return")
    }

    func testAccessibilityDynamicTypeLibraryAndDetailSnapshots() throws {
        let family = try IOSUITestRunnerFamily.current()
        XCUIDevice.shared.orientation = family == .pad ? .landscapeLeft : .portrait
        let app = launchSyntheticLibrary(accessibilityText: true)
        let prefix = "\(family.rawValue)-accessibility-XXXL"

        let firstCard = cards(in: app).firstMatch
        XCTAssertTrue(firstCard.waitForExistence(timeout: 8))
        capture(app, named: "\(prefix)-01-library")
        // The shelves are below the valley.
        scrollToHittable(firstCard, in: app)
        XCTAssertTrue(firstCard.isHittable)
        if family == .pad {
            app.scrollViews.firstMatch.swipeUp()
            waitUntilStill(firstCard)
            scrollToHittable(firstCard, in: app)
            XCTAssertTrue(firstCard.isHittable)
            capture(app, named: "\(prefix)-01b-library-scrolled")
            // Restore the initial position before exercising the independent
            // detail flow; card frames during scroll settling can be stale.
            app.scrollViews.firstMatch.swipeDown()
            waitUntilStill(firstCard)
        }
        openFirstSyntheticGame(in: app)
        capture(app, named: "\(prefix)-02-detail-top")
        let play = app.buttons["ipad.game.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        scrollToHittable(play, in: app)
        XCTAssertTrue(play.isEnabled)
        XCTAssertTrue(play.isHittable)
        capture(app, named: "\(prefix)-03-detail-play-reachable")
        for name in ["Fotos", "Archivos"] {
            let action = app.buttons[name].firstMatch
            XCTAssertTrue(action.exists)
            scrollToHittable(action, in: app)
            XCTAssertTrue(action.isHittable)
            capture(app, named: "\(prefix)-04-artwork-\(name.lowercased())")
            XCTAssertGreaterThan(
                action.frame.width,
                action.frame.height,
                "\(name) debe tener espacio para su etiqueta, sin una cápsula de letras verticales."
            )
        }
        assertNoPrelaunchTurbo(in: app)
        returnToLibrary(in: app)
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 5))
    }

    private func verifyLibraryAndDetail(
        in app: XCUIApplication,
        attachmentPrefix: String
    ) {
        let firstCard = cards(in: app).firstMatch
        XCTAssertTrue(firstCard.waitForExistence(timeout: 8))
        capture(app, named: "\(attachmentPrefix)-01-library")
        scrollToHittable(firstCard, in: app)
        XCTAssertTrue(firstCard.isHittable)
        XCTAssertTrue(firstCard.label.contains("Juego de prueba"))
        capture(app, named: "\(attachmentPrefix)-01b-shelves")

        openFirstSyntheticGame(in: app)
        let play = app.buttons["ipad.game.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertTrue(play.isEnabled)
        XCTAssertTrue(play.isHittable, "Jugar debe ser alcanzable sin desplazarse con el tamaño de texto estándar.")
        XCTAssertGreaterThanOrEqual(play.frame.minX, app.windows.firstMatch.frame.minX)
        XCTAssertLessThanOrEqual(
            play.frame.maxX,
            app.windows.firstMatch.frame.maxX,
            "Jugar debe caber completo dentro de la ventana, también en iPad vertical."
        )
        assertPlayPrecedesMetadata(play, in: app)
        assertNoPrelaunchTurbo(in: app)
        let moreOptions = app.buttons["Gestionar juego"].firstMatch
        XCTAssertTrue(moreOptions.exists)
        XCTAssertTrue(moreOptions.isHittable)
        XCTAssertGreaterThanOrEqual(moreOptions.frame.width, 44, "El menú del juego necesita un área táctil de al menos 44 puntos.")
        XCTAssertGreaterThanOrEqual(moreOptions.frame.height, 44, "El menú del juego necesita un área táctil de al menos 44 puntos.")
        capture(app, named: "\(attachmentPrefix)-02-detail")

        let photos = app.buttons["Fotos"].firstMatch
        let files = app.buttons["Archivos"].firstMatch
        XCTAssertTrue(photos.exists, "La elección de carátula debe nombrar Fotos.")
        XCTAssertTrue(files.exists, "La elección de carátula debe nombrar Archivos.")
        scrollToHittable(photos, in: app)
        XCTAssertTrue(photos.isHittable)
        scrollToHittable(files, in: app)
        XCTAssertTrue(files.isHittable)
        assertDetailActionsFitWindow(in: app)
        capture(app, named: "\(attachmentPrefix)-03-artwork-actions")
        // Do not open system pickers: this suite verifies the local flow.
    }

    private func assertDetailActionsFitWindow(in app: XCUIApplication) {
        let bounds = app.windows.firstMatch.frame
        for name in ["ipad.game.play", "Fotos", "Archivos"] {
            let action = app.buttons[name].firstMatch
            XCTAssertTrue(action.exists)
            waitUntilStill(action)
            scrollToHittable(action, in: app)
            XCTAssertTrue(action.isHittable)
            XCTAssertGreaterThanOrEqual(action.frame.minX, bounds.minX)
            XCTAssertLessThanOrEqual(action.frame.maxX, bounds.maxX)
        }
    }

    private func assertPlayPrecedesMetadata(
        _ play: XCUIElement,
        in app: XCUIApplication
    ) {
        let candidates = [
            app.descendants(matching: .any)["ios-game-information"].firstMatch,
            app.buttons["Información del juego"].firstMatch,
            app.staticTexts["Motor"].firstMatch,
        ]
        guard let metadata = candidates.first(where: { $0.exists && !$0.frame.isEmpty }) else {
            // Metadata may be hidden inside a native disclosure. The primary
            // Play assertion above still proves it is reachable on first entry.
            return
        }
        XCTAssertLessThanOrEqual(
            play.frame.maxY,
            metadata.frame.minY + 1,
            "La acción Jugar debe preceder a la información técnica."
        )
    }

    private func assertNoPrelaunchTurbo(in app: XCUIApplication) {
        XCTAssertFalse(app.buttons["ios-turbo-experimental-enable"].exists)
        XCTAssertFalse(app.buttons["ios-turbo-experimental-disable"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["ios-game-advanced-options"].exists)
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Turbo EXP"))
                .firstMatch.exists,
            "El permiso y la velocidad deben configurarse durante la partida."
        )
    }

    private func verifyAppSettings(
        in app: XCUIApplication,
        attachmentPrefix: String
    ) {
        let settings = app.buttons["library.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        scrollToHittable(settings, in: app, direction: .down)
        XCTAssertTrue(settings.isHittable)
        settings.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Rendimiento"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Apariencia"].firstMatch.exists)
        capture(app, named: "\(attachmentPrefix)-04-app-settings")
        let done = app.buttons["Hecho"].firstMatch
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 5))
    }

    private func verifyStubPlayerAndReturn(
        in app: XCUIApplication,
        attachmentPrefix: String
    ) {
        XCTAssertEqual(app.launchEnvironment["RPGMR_IOS_AUTOMATION_LIBRARY_PLAYER_STUB"], "1")
        XCTAssertEqual(app.launchEnvironment["RPGMR_IOS_AUTOMATION_LIBRARY_COUNT"], "8")
        let play = app.buttons["ipad.game.play"]
        scrollToHittable(play, in: app, direction: .down)
        XCTAssertTrue(play.isHittable)
        play.tap()

        let exit = app.buttons["ios-game-exit"]
        XCTAssertTrue(exit.waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.descendants(matching: .any)["ios-game-runtime-rendering"].exists,
            "El jugador simulado no debe presentar un frame del motor real."
        )
        capture(app, named: "\(attachmentPrefix)-05-stub-player")
        // The game's settings live in the pause menu, which needs a running
        // engine: without one the button leaves at once.
        XCTAssertTrue(exit.isHittable)
        exit.tap()
        XCTAssertTrue(app.buttons["ipad.game.play"].waitForExistence(timeout: 5))
        returnToLibrary(in: app)
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 5))
        scrollToHittable(cards(in: app).firstMatch, in: app)
        XCTAssertTrue(cards(in: app).firstMatch.isHittable)
        capture(app, named: "\(attachmentPrefix)-06-library-after-stub-exit")
    }

    private func openFirstSyntheticGame(in app: XCUIApplication) {
        let firstCard = cards(in: app).firstMatch
        XCTAssertTrue(firstCard.waitForExistence(timeout: 5))
        XCTAssertTrue(firstCard.label.contains("Juego de prueba"), "Solo se permite abrir una ficha sintética.")
        scrollToHittable(firstCard, in: app)
        XCTAssertTrue(firstCard.isHittable)
        firstCard.tap()
        XCTAssertTrue(app.buttons["ipad.game.play"].waitForExistence(timeout: 5))
    }

    private func returnToLibrary(in app: XCUIApplication) {
        let back = app.buttons["Biblioteca"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        scrollToHittable(back, in: app, direction: .down)
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 5))
    }

    /// Turns the device and waits for the window to follow.
    private func turn(_ app: XCUIApplication, to orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let size = app.windows.firstMatch.frame.size
            if (size.width > size.height) == orientation.isLandscape { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }

    private enum ScrollDirection { case up, down }

    private func scrollToHittable(
        _ element: XCUIElement,
        in app: XCUIApplication,
        direction: ScrollDirection = .up
    ) {
        for _ in 0..<6 {
            guard !element.isHittable else { return }
            // It may already have gone past the top.
            let isAbove = element.exists && element.frame.midY < app.windows.firstMatch.frame.midY
            if direction == .up, !isAbove { app.swipeUp() } else { app.swipeDown() }
            waitUntilStill(element)
        }
    }

    /// A touch on a list that is still gliding only stops it.
    private func waitUntilStill(_ element: XCUIElement) {
        var last = element.frame
        for _ in 0..<20 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            let frame = element.frame
            if frame == last { return }
            last = frame
        }
    }

    private func cards(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "ipad.game.card")
    }

    private func requireFamily(_ expected: IOSUITestRunnerFamily) throws {
        guard try IOSUITestRunnerFamily.current() == expected else {
            throw XCTSkip("Esta captura requiere un destino \(expected.rawValue).")
        }
    }

    private func launchSyntheticLibrary(accessibilityText: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["RPGMR_IOS_AUTOMATION_LIBRARY_COUNT"] = "8"
        app.launchEnvironment["RPGMR_IOS_AUTOMATION_LIBRARY_PLAYER_STUB"] = "1"
        let libraryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-Design-UI-\(UUID().uuidString)", isDirectory: true)
        app.launchEnvironment["RPGMR_IOS_IMPORTED_GAMES_ROOT"] = libraryRoot.path
        prepareOptionalCovers(in: libraryRoot)
        app.launchArguments = ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        if accessibilityText {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ]
        }
        app.launch()
        return app
    }

    private func prepareOptionalCovers(in libraryRoot: URL) {
        let manager = FileManager.default
        let sourceRoot = URL(fileURLWithPath:
            ProcessInfo.processInfo.environment["RPGMR_DESIGN_COVER_FIXTURES_ROOT"]
                ?? "/private/tmp/rpgmr-design-cover-fixtures/Covers",
            isDirectory: true
        )
        let destinationRoot = libraryRoot.appendingPathComponent("Covers", isDirectory: true)
        var copiedCount = 0
        do {
            for index in 1...8 {
                let filename = "\(index).png"
                let source = sourceRoot.appendingPathComponent(filename)
                guard manager.fileExists(atPath: source.path) else { continue }
                try manager.createDirectory(at: destinationRoot, withIntermediateDirectories: true)
                try manager.copyItem(at: source, to: destinationRoot.appendingPathComponent(filename))
                copiedCount += 1
            }
        } catch {
            XCTFail("No se han podido copiar las carátulas opcionales al root aislado: \(error)")
        }
        let receipt = XCTAttachment(string:
            "Synthetic library root: \(libraryRoot.path)\nOptional covers copied: \(copiedCount)/8\nPlayer: automation stub\n"
        )
        receipt.name = "isolated-library-fixture-receipt"
        receipt.lifetime = .keepAlways
        add(receipt)
    }

    private func capture(_ app: XCUIApplication, named name: String) {
        // Element screenshots crop landscape iPad captures using stale
        // portrait backing coordinates on this iOS simulator. Preserve the
        // entire screen and its native orientation for visual review.
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "\(name)-accessibility-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }
}
