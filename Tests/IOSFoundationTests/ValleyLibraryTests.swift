import PlayerCore
import XCTest

@MainActor
final class ValleyLibraryTests: XCTestCase {
    private var defaults: UserDefaults!
    private var stats: GamePlayStatsStore!
    private let suite = "ValleyLibraryTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        stats = GamePlayStatsStore(defaults: defaults)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Shelves

    func testGamesGoToTheirShelfUntilThePlayerSaysOtherwise() {
        let new = game("Nuevo"), started = game("Empezado", lastPlayedAt: Date()), done = game("Acabado")
        stats.setShelf(.finished, gameID: done.id)
        let shelves = shelves([new, started, done]).shelves(matching: "")
        XCTAssertEqual(shelves.map(\.title), ["Jugando", "Sin empezar", "Terminados"])
        XCTAssertEqual(shelves.map { $0.games.map(\.title) }, [["Empezado"], ["Nuevo"], ["Acabado"]])
        XCTAssertEqual(shelves[1].games[0].badge, .new)
        XCTAssertEqual(shelves[2].games[0].badge, .finished)

        // Empty shelves are not drawn.
        XCTAssertEqual(self.shelves([new]).shelves(matching: "").map(\.title), ["Sin empezar"])
    }

    func testFavouritesLeadAndTheOrderIsTheChosenOne() {
        let day: TimeInterval = 86_400
        let a = game("Añil", lastPlayedAt: Date(timeIntervalSince1970: day))
        let b = game("Bizarre", lastPlayedAt: Date(timeIntervalSince1970: 3 * day))
        let z = game("Zafiro", lastPlayedAt: Date(timeIntervalSince1970: 2 * day))
        XCTAssertEqual(shelves([a, b, z]).sortedGames.map(\.title), ["Bizarre", "Zafiro", "Añil"])
        XCTAssertEqual(shelves([z, b, a], order: .title).sortedGames.map(\.title), ["Añil", "Bizarre", "Zafiro"])
        stats.setFavorite(true, gameID: z.id)
        XCTAssertEqual(shelves([a, b, z], order: .title).sortedGames.map(\.title), ["Zafiro", "Añil", "Bizarre"])
    }

    func testSearchIgnoresAccentsAndSaysWhenNothingIsFound() {
        let library = shelves([game("Pokémon Añil"), game("Realidea")])
        let found = library.shelves(matching: " pokemon anil ")
        XCTAssertEqual(found.map(\.title), ["Resultados"])
        XCTAssertEqual(found.first?.games.map(\.title), ["Pokémon Añil"])
        XCTAssertTrue(library.shelves(matching: "zzz").isEmpty)
    }

    func testStatsSavedBeforeTheShelvesAreKept() throws {
        let id = UUID()
        defaults.set(Data("""
        {"\(id.uuidString)":{"totalPlaySeconds":7200,"sessionCount":3,"isFavorite":true}}
        """.utf8), forKey: GamePlayStatsStore.storageKey)
        let store = GamePlayStatsStore(defaults: defaults)
        XCTAssertEqual(store.stats(for: id).totalPlaySeconds, 7200)
        XCTAssertTrue(store.isFavorite(id))
        XCTAssertEqual(store.shelf(for: id, hasBeenPlayed: true), .playing)

        store.setShelf(.finished, gameID: id)
        let reloaded = GamePlayStatsStore(defaults: defaults)
        XCTAssertEqual(reloaded.shelf(for: id, hasBeenPlayed: true), .finished)
        XCTAssertEqual(reloaded.stats(for: id).totalPlaySeconds, 7200)
    }

    // MARK: Landscape

    func testLandscapeFollowsTheHourUnlessItIsFixed() throws {
        let madrid = try calendar()
        let hours: [(Int, AppLandscape)] = [(3, .night), (7, .day), (18, .day), (19, .dusk), (21, .night)]
        for (hour, expected) in hours {
            let date = try date("2026-12-26 \(hour):00")
            XCTAssertEqual(AppLandscape.automatic.resolved(at: date, calendar: madrid), expected)
            XCTAssertEqual(AppLandscape.dusk.resolved(at: date, calendar: madrid), .dusk)
        }
    }

    func testLooksSavedBeforeTheLandscapeFollowTheHour() throws {
        var look = AppAppearancePreferences.default
        look.theme = .pocketGreen
        look.landscape = .night
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(look)) as? [String: Any])
        XCTAssertEqual(saved["landscape"] as? String, "night")
        for landscape in [nil, "future"] as [String?] {
            saved["landscape"] = landscape
            let decoded = try JSONDecoder().decode(
                AppAppearancePreferences.self, from: JSONSerialization.data(withJSONObject: saved)
            )
            XCTAssertEqual(decoded.landscape, .automatic)
            XCTAssertEqual(decoded.theme, .pocketGreen)
        }
    }

    // MARK: Words

    func testDatesReadLikeAPersonWouldSayThem() throws {
        let madrid = try calendar(), now = try date("2026-12-26 18:00")
        func text(_ day: String, inSentence: Bool = false) throws -> String {
            FGWhen.text(try date(day), inSentence: inSentence, now: now, calendar: madrid)
        }
        XCTAssertEqual(try text("2026-12-26 09:05"), "Hoy, 9:05")
        XCTAssertEqual(try text("2026-12-25 22:40"), "Ayer, 22:40")
        XCTAssertEqual(try text("2026-12-25 22:40", inSentence: true), "ayer, 22:40")
        XCTAssertEqual(try text("2026-10-14 10:00"), "14 oct")
        XCTAssertEqual(try text("2025-10-14 10:00"), "14 oct 2025")
    }

    func testTheHeroOnlySaysWhatIsTrue() throws {
        let madrid = try calendar(), now = try date("2026-12-26 08:00")
        func text(_ day: String?) throws -> String {
            FGContinueMessage.text(lastPlayedAt: try day.map(date), now: now, calendar: madrid)
        }
        XCTAssertEqual(try text(nil), "Aún no lo has probado. ¿Empezamos?")
        XCTAssertEqual(try text("2026-12-26 00:30"), "¡Seguimos! Has jugado hoy.")
        // Less than a day ago, but it was yesterday.
        XCTAssertEqual(try text("2026-12-25 23:50"), "¡Seguimos! Lo dejaste ayer.")
        XCTAssertEqual(try text("2026-12-20 12:00"), "Llevas 6 días sin entrar. ¿Seguimos?")
        XCTAssertEqual(try text("2026-10-01 12:00"), "¡Cuánto tiempo! ¿Volvemos a esta aventura?")

        var summary = FGValleyGameSummary(
            title: "Juego", plastic: .red, facts: [], cloud: nil, shelf: .pending, isFavorite: true, hasBeenPlayed: false
        )
        XCTAssertEqual(summary.remark, "¿Lo estrenamos?")
        summary.hasBeenPlayed = true
        XCTAssertEqual(summary.remark, "¡Uno de tus favoritos!")
        summary.shelf = .finished
        XCTAssertEqual(summary.remark, "¡Lo terminaste!")
    }

    func testLastSaveIsTheNewestSaveFileAndNothingElse() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("saves-\(UUID().uuidString)")
        let nested = folder.appendingPathComponent("Partida", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(IOSGameSaveSummary.lastSave(in: folder))
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for (name, offset) in [("Save1.rxdata", 0.0), ("Partida/Game.rvdata2", 500), ("error.log", 9_000)] {
            let file = folder.appendingPathComponent(name)
            try Data([1]).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: start.addingTimeInterval(offset)], ofItemAtPath: file.path)
        }
        XCTAssertEqual(IOSGameSaveSummary.lastSave(in: folder), start.addingTimeInterval(500))
    }

    // MARK: Drawing

    func testEveryDrawingAndTheFontAreInTheApp() {
        for sprite in FGSprite.allCases {
            XCTAssertNotNil(UIImage(named: sprite.rawValue, in: Bundle(for: Self.self), with: nil), sprite.rawValue)
        }
        for name in [FGFont.regular, FGFont.bold] {
            XCTAssertNotNil(Bundle(for: Self.self).url(forResource: name, withExtension: "ttf"), name)
        }
    }

    // MARK: Helpers

    private func shelves(_ games: [IOSImportedGame], order: IOSLibrarySortOrder = .recentlyPlayed) -> IOSLibraryShelves {
        IOSLibraryShelves(games: games, stats: stats, preferences: .default, sortOrder: order)
    }

    private func game(_ title: String, lastPlayedAt: Date? = nil) -> IOSImportedGame {
        IOSImportedGame(
            title: title,
            rootURL: FileManager.default.temporaryDirectory,
            profile: GameRuntimeRecipe.allCases[0],
            engine: .rgssXP,
            version: nil,
            lastPlayedAt: lastPlayedAt
        )
    }

    private func calendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Madrid"))
        return calendar
    }

    private func date(_ text: String) throws -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Madrid")
        formatter.dateFormat = "yyyy-MM-dd H:mm"
        return try XCTUnwrap(formatter.date(from: text))
    }
}
