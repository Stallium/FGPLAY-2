import CompatibilityKit
import PlayerCore
import XCTest
@testable import FGplay

/// The rules behind the valley on a Mac: what the keyboard and a controller
/// reach, what each shelf holds and what the hero can say.
@MainActor
final class MacValleyTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var folder: URL!

    override func setUp() async throws {
        suiteName = "FGplayMacValleyTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplayMacValley-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Shelves

    func testArrowsWalkTheShelvesLikeReading() {
        let rows = [["a", "b", "c"], ["d", "e", "f"], ["g"]]

        XCTAssertEqual(FGShelfCursor.next(from: nil, .down, in: rows), "a", "The first key shows the cursor")
        XCTAssertEqual(FGShelfCursor.next(from: "gone", .left, in: rows), "a")
        XCTAssertEqual(FGShelfCursor.next(from: "c", .right, in: rows), "d")
        XCTAssertEqual(FGShelfCursor.next(from: "d", .left, in: rows), "c")
        XCTAssertEqual(FGShelfCursor.next(from: "b", .down, in: rows), "e")
        XCTAssertEqual(FGShelfCursor.next(from: "f", .down, in: rows), "g", "A short shelf stops at its last game")
        XCTAssertEqual(FGShelfCursor.next(from: "a", .up, in: rows), "a")
        XCTAssertEqual(FGShelfCursor.next(from: "g", .right, in: rows), "g")
        XCTAssertNil(FGShelfCursor.next(from: nil, .down, in: [[String]]()))
    }

    func testEachSectionHoldsItsOwnGames() {
        let stats = GamePlayStatsStore(defaults: defaults)
        let new = game("Nuevo")
        var started = game("Empezado")
        started.lastPlayedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let done = game("Terminado")
        stats.setShelf(.finished, gameID: done.id)
        stats.toggleFavorite(gameID: new.id)
        let shelves = MacValleyShelves(
            games: [new, started, done], stats: stats, preferences: .default, sortOrder: .title
        )

        XCTAssertEqual(shelves.games(in: .library).count, 3)
        XCTAssertEqual(shelves.games(in: .playing).map(\.id), [started.id])
        XCTAssertEqual(shelves.games(in: .pending).map(\.id), [new.id])
        XCTAssertEqual(shelves.games(in: .finished).map(\.id), [done.id])
        XCTAssertEqual(shelves.games(in: .favorites).map(\.id), [new.id])
        XCTAssertTrue(shelves.shelves(in: .finished, matching: "").first?.games.first?.badge == .finished)
    }

    func testSearchLooksAtEveryGameAndIgnoresAccentsAndCase() {
        let stats = GamePlayStatsStore(defaults: defaults)
        let opal = game("Pokémon Ópalo")
        let other = game("Reborn")
        let shelves = MacValleyShelves(
            games: [opal, other], stats: stats, preferences: .default, sortOrder: .title
        )

        let found = shelves.shelves(in: .finished, matching: " pokemon opa ")
        XCTAssertEqual(found.map(\.title), ["Resultados"])
        XCTAssertEqual(found.first?.games.map(\.id), [opal.id])
        XCTAssertTrue(shelves.shelves(in: .library, matching: "zafiro").isEmpty)
        XCTAssertTrue(shelves.shelves(in: .finished, matching: "  ").isEmpty, "Spaces are not a search")
    }

    func testSavedChoicesKeepTheirNames() {
        // Stored in the player's preferences: a new name would lose the choice.
        XCTAssertEqual(MacGameCatalogSortOrder.storageKey, "fgplay.library.sortOrder")
        XCTAssertEqual(MacGameCatalogSortOrder.allCases.map(\.rawValue), ["recentlyPlayed", "title"])
    }

    // MARK: What the hero says

    func testSidebarRemarkSaysWhatIsHappening() {
        var facts = MacSidebarFacts(gameCount: 27)
        XCTAssertEqual(facts.remark, FGSidebarRemark(first: "27 juegos", second: "en total"), "No iCloud, no word about it")
        facts.isCloudAvailable = true
        XCTAssertEqual(facts.remark.second, "listo", "Nothing uploaded yet")
        facts.cloud.uploaded = 2
        XCTAssertEqual(facts.remark.second, "al día")
        facts.cloud.pending = 1
        XCTAssertEqual(facts.remark, FGSidebarRemark(first: "iCloud", second: "por subir", tone: .wrong))
        facts.uploadsAutomatically = false
        XCTAssertEqual(facts.remark.second, "apagado")
        facts.isPlaying = true
        XCTAssertEqual(facts.remark.first, "¡Dale!")
        facts.isImporting = true
        XCTAssertEqual(facts.remark.first, "Copiando")
        XCTAssertEqual(MacSidebarFacts(gameCount: 1).remark.first, "1 juego")
        XCTAssertEqual(MacSidebarFacts(isCloudAvailable: true).remark.first, "¡Hola!")
    }

    func testThePageNamesTheKeyThatPausesEachEngine() {
        XCTAssertEqual(MacValleyGameScreen.pauseHint(for: .rgss)?.contains("F1"), true)
        XCTAssertEqual(MacValleyGameScreen.pauseHint(for: .gm8)?.contains("F1"), true)
        XCTAssertNil(MacValleyGameScreen.pauseHint(for: .html))
    }

    func testCloudSummaryCountsTheReceiptOfEachGame() {
        let uploaded = Data(#"{"lastSuccessfulUploadAt":800000000}"#.utf8)
        let waiting = Data(#"{"lastSuccessfulUploadAt":800000000,"pendingSince":800000100}"#.utf8)
        defaults.set(uploaded, forKey: "saveSync.status.v1.a")
        defaults.set(waiting, forKey: "saveSync.status.v1.b")
        defaults.set(Data("{}".utf8), forKey: "saveSync.status.v1.c")
        defaults.set("not a receipt", forKey: "saveSync.status.v1.d")
        defaults.set(uploaded, forKey: "something.else")

        XCTAssertEqual(MacCloudSummary.read(from: defaults), MacCloudSummary(uploaded: 1, pending: 1))
    }

    func testPauseTellsHowOldTheLastSaveIs() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func text(_ seconds: TimeInterval) -> String {
            MacPauseMessage.rest(lastSavedAt: now.addingTimeInterval(-seconds), now: now).text
        }
        XCTAssertEqual(MacPauseMessage.rest(lastSavedAt: nil, now: now).text, "Guarda dentro del juego antes de salir.")
        XCTAssertTrue(text(20).contains("de hace un momento"))
        XCTAssertTrue(text(12 * 60).contains("de hace 12 min"))
        XCTAssertTrue(text(3 * 3_600).contains("de hace 3 h"))
        XCTAssertTrue(text(35 * 86_400).contains("mes"), "Minutes and months must not look alike")
        XCTAssertTrue(
            MacPauseMessage.savedPhoto(width: 1920, height: 1080).text.contains("1920×1080"), "No thousands separator"
        )
    }

    // MARK: The pause menu

    func testPauseCursorGoesRoundAndSpeedStopsAtTheEnds() {
        let rows: [MacPauseRow] = [.resume, .photo, .exit, .speed]
        XCTAssertEqual(MacPauseRow.next(from: .resume, by: 1, in: rows), .photo)
        XCTAssertEqual(MacPauseRow.next(from: .resume, by: -1, in: rows), .speed)
        XCTAssertEqual(MacPauseRow.next(from: .speed, by: 1, in: rows), .resume)
        XCTAssertEqual(MacPauseRow.next(from: .backup, by: 1, in: rows), .resume, "A row that is not there")

        let speeds = [1000, 2000, 3000, 4000]
        XCTAssertEqual(MacPauseSpeed.next(from: 1000, by: 1, in: speeds), 2000)
        XCTAssertEqual(MacPauseSpeed.next(from: 1000, by: -1, in: speeds), 1000)
        XCTAssertEqual(MacPauseSpeed.next(from: 4000, by: 1, in: speeds), 4000)
        XCTAssertEqual(MacPauseSpeed.title(3000), "×3")
    }

    func testPauseMenuFitsEveryWindow() {
        // The window of an RPG Maker XP game, a big one and a tiny one.
        let original = MacPauseLayout(size: CGSize(width: 512, height: 384))
        XCTAssertEqual(original.scale, 1)
        XCTAssertTrue(original.isCompact)
        XCTAssertFalse(original.showsPortrait)

        let large = MacPauseLayout(size: CGSize(width: 2560, height: 1440))
        XCTAssertEqual(large.scale, 3)
        XCTAssertTrue(large.showsPortrait)

        for size in [CGSize(width: 240, height: 160), CGSize(width: 320, height: 240), CGSize(width: 1184, height: 716)] {
            let layout = MacPauseLayout(size: size)
            XCTAssertEqual((layout.scale * 2).rounded() / 2, layout.scale, accuracy: layout.scale < 1 ? 1 : 0.001)
            XCTAssertGreaterThanOrEqual(size.width / layout.scale, 479, "\(size)")
            XCTAssertGreaterThanOrEqual(size.height / layout.scale, 319, "\(size)")
        }
    }

    func testMenuGamepadTakesOneInputAtATime() {
        XCTAssertEqual(MacMenuGamepad.input(for: ["up", "a"]), .up, "A diagonal never chooses")
        XCTAssertEqual(MacMenuGamepad.input(for: ["left"]), .left)
        XCTAssertEqual(MacMenuGamepad.input(for: ["right"]), .right)
        XCTAssertEqual(MacMenuGamepad.input(for: ["a"]), .select)
        XCTAssertEqual(MacMenuGamepad.input(for: ["menu"]), .back)
        XCTAssertNil(MacMenuGamepad.input(for: []))
    }

    // MARK: Settings, saves and photos

    func testBackButtonOfTheSettingsPages() {
        XCTAssertNil(MacSettingsPage.home.parent)
        XCTAssertEqual(MacSettingsPage.appearance.parent, .home)
        XCTAssertEqual(MacSettingsPage.license.parent, .legal)
        XCTAssertEqual(MacSettingsPage.libraries.parent, .legal)
        XCTAssertEqual(MacSettingsPage.privacy.parent, .home)
        XCTAssertEqual(MacSettingsPage.scenery.parent, .home)
    }

    func testEveryPlaceIsDrawnInTheMacWindow() throws {
        let television = FGSceneBox(x: 60, y: 40, width: 220, height: 202), column = FGSceneBox(x: 340, y: 44, width: 300, height: 90)
        for scenery in AppScenery.places {
            for hour in [AppLandscape.day, .dusk, .night] {
                XCTAssertNotNil(scenery.look(hour).boards.image, "\(scenery)")
                guard let place = scenery.place else { continue }
                let frame = FGSceneFrame(kind: .library, width: 700, height: 290, television: television, column: column)
                let canvas = FGPixelCanvas(width: frame.width, height: frame.height)
                place.init(frame: frame, hour: hour).paint(on: canvas)
                let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(canvas.image))
                for x in stride(from: 0, to: frame.width, by: 9) {
                    for y in stride(from: 0, to: frame.height, by: 7) {
                        XCTAssertEqual(bitmap.colorAt(x: x, y: y)?.alphaComponent, 1, "\(scenery) \(hour) \(x),\(y)")
                    }
                }
            }
        }
    }

    func testLastSaveIsTheNewestSaveOfTheGame() throws {
        let old = Date(timeIntervalSince1970: 1_700_000_000), new = Date(timeIntervalSince1970: 1_750_000_000)
        try write("Profile/Game.rxdata", date: old)
        try write("Profile/Game_2.rxdata", date: new)
        try write("Profile/log.txt", date: Date(timeIntervalSince1970: 1_790_000_000))

        XCTAssertEqual(MacGameSaveSummary.lastSave(in: folder), new)
        XCTAssertNil(MacGameSaveSummary.lastSave(in: folder.appendingPathComponent("Nothing")))
    }

    func testAlbumShowsTheNewestPhotoFirst() throws {
        try write("a.png", date: Date(timeIntervalSince1970: 1_700_000_000))
        try write("b.PNG", date: Date(timeIntervalSince1970: 1_750_000_000))
        try write("notes.txt", date: Date(timeIntervalSince1970: 1_790_000_000))

        XCTAssertEqual(MacGamePhotos.photos(in: folder).map(\.url.lastPathComponent), ["b.PNG", "a.png"])
        XCTAssertTrue(MacGamePhotos.photos(in: folder.appendingPathComponent("Nothing")).isEmpty)
    }

    // MARK: Helpers

    private func write(_ path: String, date: Date) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: url)
        try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
    }

    private func game(_ title: String) -> GameRecord {
        GameRecord(
            id: UUID(), title: title, engine: .rgssXP, runtimeKind: .rgss, sourceMode: .external,
            sourceURL: folder, importedURL: nil, iconURL: nil, version: "1.0",
            runtimeProfile: .default(for: .rgssXP), runtimeSelectionMode: .automatic, runtimeBackend: .nativeMKXP,
            normalizationStatus: .notRequired, certificationState: .uncertified, detectedBundledRubyVersion: nil,
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
    }
}
