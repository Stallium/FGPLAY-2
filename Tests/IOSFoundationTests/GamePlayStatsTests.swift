import PlayerCore
import XCTest

@MainActor
final class GamePlayStatsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "FGplay-PlayStats-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testSessionsAccumulateAndPersist() {
        let gameID = UUID()
        let store = GamePlayStatsStore(defaults: defaults)
        store.recordSession(gameID: gameID, seconds: 90)
        store.recordSession(gameID: gameID, seconds: 0.4)   // ignored
        store.recordSession(gameID: gameID, seconds: 3_600)
        XCTAssertEqual(store.stats(for: gameID).totalPlaySeconds, 3_690)
        XCTAssertEqual(store.stats(for: gameID).sessionCount, 2)

        let reloaded = GamePlayStatsStore(defaults: defaults)
        XCTAssertEqual(reloaded.stats(for: gameID).totalPlaySeconds, 3_690)
    }

    func testOneSessionIsCappedAgainstClockJumps() {
        let gameID = UUID()
        let store = GamePlayStatsStore(defaults: defaults)
        store.recordSession(gameID: gameID, seconds: 3 * 24 * 3_600)
        XCTAssertEqual(store.stats(for: gameID).totalPlaySeconds, GamePlayStatsStore.maximumSessionSeconds)
    }

    func testFavouritesToggleAndForget() {
        let gameID = UUID()
        let store = GamePlayStatsStore(defaults: defaults)
        XCTAssertFalse(store.isFavorite(gameID))
        store.toggleFavorite(gameID: gameID)
        XCTAssertTrue(GamePlayStatsStore(defaults: defaults).isFavorite(gameID))
        store.forget(gameID: gameID)
        XCTAssertFalse(GamePlayStatsStore(defaults: defaults).isFavorite(gameID))
    }

    func testPlayTimeFormatting() {
        XCTAssertNil(GamePlayStatsStore.formattedPlayTime(0))
        XCTAssertEqual(GamePlayStatsStore.formattedPlayTime(20), "menos de 1 min")
        XCTAssertEqual(GamePlayStatsStore.formattedPlayTime(12 * 60 + 30), "12 min")
        XCTAssertEqual(GamePlayStatsStore.formattedPlayTime(3 * 3_600 + 5 * 60), "3 h 05 min")
    }

    func testSessionClockCountsOnlyRunningTime() {
        var clock = GamePlaySessionClock()
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        clock.setRunning(true, at: start)
        clock.setRunning(false, at: start.addingTimeInterval(60))     // paused
        clock.setRunning(true, at: start.addingTimeInterval(600))     // resumed
        clock.setRunning(true, at: start.addingTimeInterval(610))     // idempotent
        XCTAssertEqual(clock.finish(at: start.addingTimeInterval(630)), 90)
        XCTAssertEqual(clock.finish(at: start.addingTimeInterval(700)), 0)
    }

    func testUntouchedLegacyAppearanceAdoptsTheFGplayPalette() {
        var legacy = AppAppearancePreferences.default
        legacy.accent = .emerald
        legacy.background = .system
        legacy.backgroundColor = AppRGBAColor(red: 0.035, green: 0.055, blue: 0.05)
        let upgraded = legacy.adoptingBrandDefaultsIfUntouched()
        XCTAssertEqual(upgraded.accent, .fgplay)
        XCTAssertEqual(upgraded.background, .scene)
        XCTAssertEqual(upgraded.mode, .system)

        var chosen = legacy
        chosen.accent = .rose
        XCTAssertEqual(chosen.adoptingBrandDefaultsIfUntouched(), chosen)
        XCTAssertEqual(AppAppearancePreferences.default.resolvedAccent, .fgplaySky)
        XCTAssertEqual(AppAppearancePreferences.default.background, .scene)
    }

    func testFirstFGplayLookMovesToThePixelWorld() {
        var firstLook = AppAppearancePreferences.default
        firstLook.mode = .dark
        firstLook.background = .softGradient
        firstLook.backgroundColor = .fgplayNight
        let upgraded = firstLook.adoptingBrandDefaultsIfUntouched()
        XCTAssertEqual(upgraded.background, .scene)
        XCTAssertEqual(upgraded.mode, .system)

        var chosenDark = firstLook
        chosenDark.background = .solid
        XCTAssertEqual(chosenDark.adoptingBrandDefaultsIfUntouched(), chosenDark)
    }

    func testEverySavedLookMovesToThePixelWorldOnceKeepingModeAndHUD() throws {
        // A look customised before FGplay: dark mode, blue accent, plain
        // background and a tuned HUD (as found on a real device).
        var customised = AppAppearancePreferences.default
        customised.schemaVersion = 1
        customised.mode = .dark
        customised.accent = .blue
        customised.background = .system
        customised.backgroundColor = AppRGBAColor(red: 0.035, green: 0.055, blue: 0.05)
        customised.hudOpacity = 0.6
        customised.touchControlOpacity = 0.5
        let key = "appearance"
        defaults.set(try JSONEncoder().encode(customised), forKey: key)

        let store = AppAppearancePreferencesStore(defaults: defaults, storageKey: key)
        XCTAssertEqual(store.preferences.background, .scene)
        XCTAssertEqual(store.preferences.accent, .fgplay)
        XCTAssertEqual(store.preferences.mode, .dark)
        XCTAssertEqual(store.preferences.hudOpacity, 0.6)
        XCTAssertEqual(store.preferences.touchControlOpacity, 0.5)
        XCTAssertEqual(store.preferences.schemaVersion, AppAppearancePreferences.schemaVersion)

        // Saved right away, and a later choice is never undone.
        store.preferences.background = .solid
        let reloaded = AppAppearancePreferencesStore(defaults: defaults, storageKey: key)
        XCTAssertEqual(reloaded.preferences.background, .solid)
        XCTAssertEqual(reloaded.preferences.mode, .dark)
    }

    func testLogoIsRememberedAndNeverResetsTheRestOfTheLook() throws {
        XCTAssertEqual(AppAppearancePreferences.default.logo, .hero)

        let store = AppAppearancePreferencesStore(defaults: defaults, storageKey: "appearance")
        store.preferences.theme = .pocketGreen
        store.preferences.logo = .grass
        let reloaded = AppAppearancePreferencesStore(defaults: defaults, storageKey: "appearance").preferences
        XCTAssertEqual(reloaded.logo, .grass)

        // A look saved before the logos, or by a later FGplay with one more.
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(reloaded)
        ) as? [String: Any])
        for logo in [nil, "future"] as [String?] {
            saved["logo"] = logo
            let decoded = try JSONDecoder().decode(
                AppAppearancePreferences.self,
                from: JSONSerialization.data(withJSONObject: saved)
            )
            XCTAssertEqual(decoded.logo, .hero)
            XCTAssertEqual(decoded.theme, .pocketGreen)
        }
    }

    func testLooksSavedBeforeThemesKeepEveryChoiceAndGetThemeDefaults() throws {
        // A look saved by build 108: no theme, scene, cartridge or skin keys.
        let saved = Data("""
        {"accent":"rose","background":"solid","backgroundColor":{"alpha":1,"blue":0.2,"green":0.1,"red":0.3},
         "contrast":"high","customAccent":{"alpha":1,"blue":0.8,"green":0.44,"red":0.09},
         "hudColor":{"alpha":1,"blue":1,"green":1,"red":1},"hudFillColor":{"alpha":1,"blue":0,"green":0,"red":0},
         "hudOpacity":0.6,"mode":"dark","schemaVersion":2,
         "touchControlColor":{"alpha":1,"blue":1,"green":1,"red":1},
         "touchControlFillColor":{"alpha":1,"blue":0,"green":0,"red":0},"touchControlOpacity":0.5}
        """.utf8)
        defaults.set(saved, forKey: "appearance")
        let store = AppAppearancePreferencesStore(defaults: defaults, storageKey: "appearance")
        XCTAssertEqual(store.preferences.accent, .rose)
        XCTAssertEqual(store.preferences.background, .solid)
        XCTAssertEqual(store.preferences.mode, .dark)
        XCTAssertEqual(store.preferences.contrast, .high)
        XCTAssertEqual(store.preferences.hudOpacity, 0.6)
        XCTAssertEqual(store.preferences.touchControlOpacity, 0.5)
        XCTAssertEqual(store.preferences.theme, .fgplay)
        XCTAssertEqual(store.preferences.sceneID, AppAppearancePreferences.pixelWorldSceneID)
        XCTAssertEqual(store.preferences.cartridgeStyle, .classic)
        XCTAssertEqual(store.preferences.controlSkin, .fgplay)
        XCTAssertEqual(store.preferences.gameBackdrop, .console)

        // New choices survive a reload, and an unknown value only resets itself.
        store.preferences.theme = .pocketGreen
        store.preferences.cartridgeStyle = .cassette
        XCTAssertEqual(AppAppearancePreferencesStore(defaults: defaults, storageKey: "appearance").preferences.theme, .pocketGreen)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: defaults.data(forKey: "appearance")!) as? [String: Any])
        json["controlSkin"] = "fromTheFuture"
        defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: "appearance")
        let reloaded = AppAppearancePreferencesStore(defaults: defaults, storageKey: "appearance").preferences
        XCTAssertEqual(reloaded.controlSkin, .fgplay)
        XCTAssertEqual(reloaded.cartridgeStyle, .cassette)
        XCTAssertEqual(reloaded.accent, .rose)
    }

    func testBlackEdgesBecomeTheConsoleOnceAndAnyOtherChoiceStays() throws {
        // Black was the default edge before the console existed.
        for (saved, expected) in [(AppGameBackdrop.black, AppGameBackdrop.console), (.scene, .scene), (.custom, .custom)] {
            var look = AppAppearancePreferences.default
            look.schemaVersion = 2
            look.gameBackdrop = saved
            look.accent = .rose
            look.background = .solid
            defaults.set(try JSONEncoder().encode(look), forKey: "appearance")
            let store = AppAppearancePreferencesStore(defaults: defaults, storageKey: "appearance")
            XCTAssertEqual(store.preferences.gameBackdrop, expected)
            XCTAssertEqual(store.preferences.accent, .rose)
            XCTAssertEqual(store.preferences.background, .solid)

            // Going back to black afterwards is the player's choice.
            store.preferences.gameBackdrop = .black
            XCTAssertEqual(AppAppearancePreferencesStore(defaults: defaults, storageKey: "appearance").preferences.gameBackdrop, .black)
        }
    }

    func testPixelTextRendersCrispOutlinedGlyphs() throws {
        let style = PixelTextRenderer.Style(size: 13, fill: .white, outline: .ink)
        let image = try XCTUnwrap(PixelTextRenderer.image("FGplay", style: style))
        XCTAssertGreaterThan(image.width, 30)
        XCTAssertLessThan(image.height, 30)
        // Cached: the same text and style return the same image.
        XCTAssertTrue(PixelTextRenderer.image("FGplay", style: style) === image)
        XCTAssertNil(PixelTextRenderer.image("", style: style))
    }
}
