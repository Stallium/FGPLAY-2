import XCTest

@MainActor
final class IPhoneLibraryParityUITests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        guard try IOSUITestRunnerFamily.current() == .phone else {
            throw XCTSkip(
                "Esta suite valida exclusivamente la composición de biblioteca de iPhone."
            )
        }
    }

    func testPhoneLibraryOpensDetailAndKeepsPlayReachable() {
        let app = launchApp(libraryCount: 8)
        let firstCard = cards(in: app).firstMatch

        XCTAssertTrue(firstCard.waitForExistence(timeout: 5))
        firstCard.tap()

        let playButton = app.buttons["ipad.game.play"]
        XCTAssertTrue(playButton.waitForExistence(timeout: 3))
        XCTAssertTrue(playButton.isEnabled)
        XCTAssertTrue(playButton.isHittable)
    }

    func testPhoneSearchRemainsInteractiveWithSixtyGames() {
        let app = launchApp(libraryCount: 60)
        XCTAssertTrue(cards(in: app).firstMatch.waitForExistence(timeout: 5))
        let search = app.librarySearchField()
        search.tap()
        search.typeText("Juego de prueba 59")
        XCTAssertTrue(
            waitForCardCount(1, in: app, timeout: 3),
            "La biblioteca debe publicar una única tarjeta cuando termina de aplicar el filtro."
        )
        XCTAssertTrue(cards(in: app).firstMatch.isHittable)
    }

    private func launchApp(libraryCount: Int) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["RPGMR_IOS_AUTOMATION_LIBRARY_COUNT"] = String(libraryCount)
        app.launchEnvironment["RPGMR_IOS_AUTOMATION_LIBRARY_PLAYER_STUB"] = "1"
        app.launchEnvironment["RPGMR_IOS_IMPORTED_GAMES_ROOT"] =
            FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "RPGMR-iPhone-UI-\(UUID().uuidString)",
                    isDirectory: true
                )
                .path
        app.launch()
        return app
    }

    private func cards(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any)
            .matching(identifier: "ipad.game.card")
    }

    private func waitForCardCount(
        _ expectedCount: Int,
        in app: XCUIApplication,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if cards(in: app).count == expectedCount {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        } while Date() < deadline
        return cards(in: app).count == expectedCount
    }
}
