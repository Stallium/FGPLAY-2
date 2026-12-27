@testable import CompatibilityKit
@testable import FGplay
import Foundation
@testable import PlayerCore
import XCTest

/// Saves in the Mac library through a game's whole life: played, removed, added again,
/// updated, and next to another game with the same title.
final class MacGameSaveKeepingTests: XCTestCase {
    private var root: URL!
    private var paths: AppPaths!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacGameSaveKeeping-\(UUID().uuidString)", isDirectory: true)
        paths = try AppPaths(applicationSupportRoot: root.appendingPathComponent("App", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testRemovingAGameMakerGameKeepsTheSavesInItsFolderAndAddingItAgainFindsThem() async throws {
        let source = try gameMakerGame()
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: source, mode: .imported)
        // Up to build 37 the game saved inside its own folder.
        let imported = try XCTUnwrap(game.importedURL)
        try write("40 horas", to: "Saves/slot1.sav", in: imported)

        try await coordinator.remove(gameID: game.id, keepingSaves: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: imported.path))
        XCTAssertEqual(try text("Saves/slot1.sav", in: saves(of: game.id)), "40 horas")

        // The copy that comes back has a save of its own.
        try write("la del autor", to: "Saves/slot1.sav", in: source)
        let again = try await coordinator.addGame(from: source, mode: .imported)
        XCTAssertEqual(again.id, game.id)
        let context = try await coordinator.resolveLaunchContext(for: again)
        XCTAssertEqual(context.request.saveLocation.url.standardizedFileURL, saves(of: game.id).standardizedFileURL)
        XCTAssertEqual(try text("Saves/slot1.sav", in: saves(of: game.id)), "40 horas")
    }

    func testAGameStaysWhenItsSavesCannotBeTakenOut() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: gameMakerGame(), mode: .imported)
        let imported = try XCTUnwrap(game.importedURL)
        try write("40 horas", to: "Saves/slot1.sav", in: imported)
        try write("estorbo", to: "Saves", in: saves(of: game.id))  // a file where the folder has to be

        do {
            try await coordinator.remove(gameID: game.id, keepingSaves: true)
            XCTFail("The only copy of the saves is in that folder")
        } catch {}
        XCTAssertEqual(try text("Saves/slot1.sav", in: imported), "40 horas")
        let games = try await coordinator.loadGames()
        XCTAssertEqual(games.map(\.id), [game.id])
    }

    func testAGameMakerGameHasCopiesThatCanBeRestored() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: gameMakerGame(), mode: .imported)
        try write("buena", to: "Saves/slot1.sav", in: XCTUnwrap(game.importedURL))
        try await coordinator.bringSavesTogether(for: game)
        let first = try await coordinator.copySavesIfNeeded(for: game)
        XCTAssertTrue(first)
        let repeated = try await coordinator.copySavesIfNeeded(for: game)
        XCTAssertFalse(repeated, "A copy already holds these saves")

        try write("estropeada", to: "Saves/slot1.sav", in: saves(of: game.id))
        let store = try SaveBackupStore(appPaths: paths)
        let copies = try await store.listBackups(for: game.id)
        try await store.restoreBackup(
            gameID: game.id, backupID: XCTUnwrap(copies.first).id,
            expectedGameFingerprint: StableGameFingerprint.compute(record: game, rootURL: XCTUnwrap(game.importedURL)),
            gameTitle: game.title, engine: game.engine, saveRoot: saves(of: game.id), isGameRunning: false
        )
        try await coordinator.bringSavesTogether(for: game)
        XCTAssertEqual(try text("Saves/slot1.sav", in: saves(of: game.id)), "buena")
    }

    func testCopiesAreMadeOnVolumesThatOnlyTellTheirFreeSpace() {
        XCTAssertEqual(SaveBackupStore.availableBytes(forImportantUsage: 0, now: 112_713_728), 112_713_728)
        XCTAssertEqual(SaveBackupStore.availableBytes(forImportantUsage: 0, now: 4096), 4096, "A full one is still full")
        XCTAssertEqual(SaveBackupStore.availableBytes(forImportantUsage: 900, now: 100), 900)
        XCTAssertNil(SaveBackupStore.availableBytes(forImportantUsage: nil, now: nil))
    }

    func testAGameMakerGameFindsItsSavesWhateverItsFolderIsCalled() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(
            from: gameMakerGame(in: "Descargas 1.2", executable: "Aventura Pixel 1.2.exe"), mode: .imported)
        try write("40 horas", to: "Saves/slot1.sav", in: saves(of: game.id))
        try await coordinator.remove(gameID: game.id, keepingSaves: true)

        let other = try await coordinator.addGame(from: gameMakerGame(in: "otra/Descargas 1.2"), mode: .imported)
        XCTAssertNotEqual(other.id, game.id, "\"Juego.exe\" could be any game")
        let updated = try await coordinator.addGame(
            from: gameMakerGame(in: "aventura", executable: "Aventura Pixel v1.3.1.exe"), mode: .imported)
        XCTAssertEqual(updated.id, game.id)
        XCTAssertEqual(try text("Saves/slot1.sav", in: saves(of: updated.id)), "40 horas")
    }

    func testKeyBindingsLeftBesideTheSaveFolderGoInsideAndAreNotASavedGame() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: xpGame("a", title: "Aventura Pixel"), mode: .imported)
        let folder = saves(of: game.id), parent = folder.deletingLastPathComponent()
        try write("teclas", to: "\(folder.lastPathComponent)keybindings.mkxp1", in: parent)
        try await coordinator.bringSavesTogether(for: game)
        XCTAssertEqual(try text("keybindings.mkxp1", in: folder), "teclas")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: parent.path), [folder.lastPathComponent])
        XCTAssertNil(KeptSaves.lastSaved(in: folder))

        // The ones changed since then stay.
        try write("teclas viejas", to: "\(folder.lastPathComponent)keybindings.mkxp1", in: parent)
        try await coordinator.bringSavesTogether(for: game)
        XCTAssertEqual(try text("keybindings.mkxp1", in: folder), "teclas")
    }

    func testRPGMakerSavesLeftInTheGameFolderGoToItsSaveFolder() async throws {
        let source = try xpGame("a", title: "Aventura Pixel")
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: source, mode: .imported)
        // Up to build 37 the game saved them with names of its own folder.
        let imported = try XCTUnwrap(game.importedURL)
        let left = ["Save01.rxdata": "Save01.rxdata", "Save02.rvdata2": "Save02.rvdata2", "Save03.rxdata.bak": "Save03.rxdata.bak",
                    "Save/Save04.rxdata": "Save04.rxdata", "Save/ajustes.dat": "ajustes.dat"]
        for path in left.keys { try write("40 horas en \(path)", to: path, in: imported) }
        try write("no es una partida", to: "Leeme.txt", in: imported)

        try await coordinator.bringSavesTogether(for: game)
        for (path, place) in left {
            XCTAssertEqual(try text(place, in: saves(of: game.id)), "40 horas en \(path)")
            XCTAssertEqual(try text(path, in: imported), "40 horas en \(path)", "The original stays")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: saves(of: game.id).path).sorted(), left.values.sorted())
        let copied = try await coordinator.copySavesIfNeeded(for: game)
        XCTAssertTrue(copied, "Now they have automatic copies")

        // The one in the save folder goes on; the old one never comes back.
        try write("41 horas", to: "Save01.rxdata", in: saves(of: game.id))
        try await coordinator.bringSavesTogether(for: game)
        XCTAssertEqual(try text("Save01.rxdata", in: saves(of: game.id)), "41 horas")

        // Removed keeping its saves, and added again from a copy with a save of its own.
        try await coordinator.remove(gameID: game.id, keepingSaves: true)
        XCTAssertEqual(try text("Save01.rxdata", in: saves(of: game.id)), "41 horas")
        try write("la del autor", to: "Save01.rxdata", in: source)
        let again = try await coordinator.addGame(from: source, mode: .imported)
        XCTAssertEqual(again.id, game.id)
        _ = try await coordinator.resolveLaunchContext(for: again)
        XCTAssertEqual(try text("Save01.rxdata", in: saves(of: game.id)), "41 horas")
    }

    func testTheSaveInsideANewCopyDoesNotTakeThePlaceOfThePlayers() async throws {
        let source = try xpGame("a", title: "Aventura Pixel")
        try write("la del autor", to: "Game.rxdata", in: source)
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: source, mode: .imported)
        _ = try await coordinator.resolveLaunchContext(for: game)
        // The game names it "Game.rxdata", in its own folder.
        var inGame = try XCTUnwrap(game.importedURL)
        XCTAssertEqual(try text("Game.rxdata", in: inGame), "la del autor")
        try write("40 horas", to: "Game.rxdata", in: saves(of: game.id))
        XCTAssertEqual(try text("Game.rxdata", in: inGame), "40 horas")

        try await coordinator.remove(gameID: game.id, keepingSaves: true)
        let again = try await coordinator.addGame(from: source, mode: .imported)
        XCTAssertEqual(again.id, game.id)
        _ = try await coordinator.resolveLaunchContext(for: again)
        inGame = try XCTUnwrap(again.importedURL)
        XCTAssertEqual(try text("Game.rxdata", in: inGame), "40 horas")
        XCTAssertEqual(try text("Game.rxdata", in: saves(of: game.id)), "40 horas")
        let putAway = paths.rootURL.appendingPathComponent("LegacySaves/\(game.id.uuidString)/BundledImportedSaves")
        XCTAssertEqual(try text("Game.rxdata", in: putAway), "la del autor")

        // One the player puts there later does.
        try FileManager.default.removeItem(at: inGame.appendingPathComponent("Game.rxdata"))
        try write("traída del ordenador", to: "Game.rxdata", in: inGame)
        _ = try await coordinator.resolveLaunchContext(for: again)
        XCTAssertEqual(try text("Game.rxdata", in: inGame), "traída del ordenador")
        XCTAssertEqual(try text("Game.rxdata", in: saves(of: game.id)), "traída del ordenador")
    }

    func testRemovingAnRPGMakerGameRightAwayKeepsTheSavesInItsFolder() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: xpGame("a", title: "Aventura Pixel"), mode: .imported)
        try write("40 horas", to: "Save01.rvdata2", in: XCTUnwrap(game.importedURL))
        try await coordinator.remove(gameID: game.id, keepingSaves: true)
        XCTAssertEqual(try text("Save01.rvdata2", in: saves(of: game.id)), "40 horas")
    }

    func testASaveBroughtFromAComputerToALinkedGameIsUsedAndTheOtherOneIsKept() async throws {
        let folder = try xpGame("enlazado", title: "Aventura Pixel")
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: folder, mode: .external)
        try write("de aquí", to: "Save01.rxdata", in: folder)
        try await coordinator.bringSavesTogether(for: game)
        try write("jugada aquí", to: "Save01.rxdata", in: saves(of: game.id))
        try write("traída del ordenador", to: "Save01.rxdata", in: folder)

        try await coordinator.bringSavesTogether(for: game)
        XCTAssertEqual(try text("Save01.rxdata", in: saves(of: game.id)), "traída del ordenador")
        let replaced = paths.rootURL.appendingPathComponent("SaveRecords/\(game.id.uuidString)/Replaced", isDirectory: true)
        let kept = try FileManager.default.contentsOfDirectory(atPath: replaced.path)
        XCTAssertEqual(try kept.map { try text("\($0)/Save01.rxdata", in: replaced) }, ["jugada aquí"])
    }

    func testAPlayersOwnSaveIsNeverTakenForAnotherGames() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: xpGame("a", title: "Aventura Pixel"), mode: .imported)
        try write("Un viajero habla de Pokémon Z", to: "Game.rxdata", in: saves(of: game.id))
        try write("Capítulo de Pokémon Titán", to: "Save01.rxdata", in: saves(of: game.id))
        try write("Has visto un Pokémon Zorua", to: "Game_2.rxdata", in: XCTUnwrap(game.importedURL))

        _ = try await coordinator.resolveLaunchContext(for: game)
        XCTAssertEqual(try text("Game.rxdata", in: saves(of: game.id)), "Un viajero habla de Pokémon Z")
        XCTAssertEqual(try text("Save01.rxdata", in: saves(of: game.id)), "Capítulo de Pokémon Titán")
        XCTAssertEqual(try text("Game_2.rxdata", in: saves(of: game.id)), "Has visto un Pokémon Zorua")
    }

    func testANewVersionOfARemovedGameContinuesItsSaves() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: xpGame("v1", title: "Aventura Pixel"), mode: .imported)
        try write("medalla 8", to: "Game.rxdata", in: saves(of: game.id))
        try await coordinator.remove(gameID: game.id, keepingSaves: true)

        let other = try await coordinator.addGame(from: xpGame("otra", title: "Otra Aventura"), mode: .imported)
        XCTAssertNotEqual(other.id, game.id)
        let updated = try await coordinator.addGame(from: xpGame("v2", title: "Aventura Pixel"), mode: .imported)
        XCTAssertEqual(updated.id, game.id)
        XCTAssertEqual(try text("Game.rxdata", in: saves(of: updated.id)), "medalla 8")
    }

    func testTwoGamesWithTheSameTitleNeverShareSaves() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let first = try await coordinator.addGame(from: xpGame("a", title: "Aventura Pixel"), mode: .imported)
        try write("de la primera", to: "Game.rxdata", in: saves(of: first.id))
        let second = try await coordinator.addGame(from: xpGame("b", title: "Aventura Pixel"), mode: .imported)
        XCTAssertNotEqual(first.id, second.id)
        try write("de la segunda", to: "Game.rxdata", in: saves(of: second.id))

        try await coordinator.remove(gameID: first.id, keepingSaves: true)
        try await coordinator.remove(gameID: second.id, keepingSaves: true)
        // Each copy goes back to its own, whichever was played last.
        let again = try await coordinator.addGame(from: xpGame("a", title: "Aventura Pixel"), mode: .imported)
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(try text("Game.rxdata", in: saves(of: again.id)), "de la primera")
    }

    func testEveryGameWithATitleHasANameInICloud() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let unknown = try await coordinator.addGame(from: xpGame("a", title: "Aventura Pixel"), mode: .imported)
        let gameMaker = try await coordinator.addGame(from: gameMakerGame(), mode: .imported)
        let xp = try await coordinator.saveUploadSource(for: unknown)
        let gm8 = try await coordinator.saveUploadSource(for: gameMaker)
        XCTAssertEqual(try XCTUnwrap(xp).savesDirectory.standardizedFileURL, saves(of: unknown.id).standardizedFileURL)
        XCTAssertNotEqual(try XCTUnwrap(xp).identity, try XCTUnwrap(gm8).identity)
    }

    /// Games that are in no list of known ones were skipped.
    @MainActor
    func testTheLibraryUploadsAnUnknownGameThatWasPlayedBeforeTheAppWasClosed() async throws {
        let suite = "MacGameSaveKeeping-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: xpGame("a", title: "Aventura Pixel"), mode: .imported)
        try write("partida", to: "Game.rxdata", in: saves(of: game.id))
        let ledger = SaveUploadLedger(defaults: defaults)
        ledger.sessionStarted(gameID: game.id)

        let model = LibraryViewModel(coordinator: coordinator, saveUploadLedger: ledger)
        await model.load()
        await model.saveUpkeep.catchUp().value
        let copies = try await SaveBackupStore(appPaths: paths).listBackups(for: game.id)
        XCTAssertEqual(copies.map(\.kind), [.automatic], "Opening the library copies what the last session could not")
        XCTAssertTrue(ledger.mayNeedUpload(gameID: game.id), "Tests have no iCloud: it stays pending")
    }

    // MARK: - Helpers

    private func saves(of gameID: UUID) -> URL {
        paths.rootURL.appendingPathComponent("Saves/\(gameID.uuidString)", isDirectory: true)
    }

    private func write(_ text: String, to path: String, in folder: URL) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func text(_ path: String, in folder: URL) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8)
    }

    private func xpGame(_ name: String, title: String) throws -> URL {
        let folder = root.appendingPathComponent("Sources/\(name)", isDirectory: true)
        try write("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=\(title)\n", to: "Game.ini", in: folder)
        try write("scripts \(name)", to: "Data/Scripts.rxdata", in: folder)
        return folder
    }

    /// A synthetic executable carrying only the GameMaker 8 header FGplay checks.
    private func gameMakerGame(in name: String = "Juego GM8", executable: String = "Juego.exe") throws -> URL {
        let folder = root.appendingPathComponent("Sources/\(name)", isDirectory: true)
        try write("es", to: "data/lan.txt", in: folder)
        var bytes = Data(count: 2_000_016)
        bytes.replaceSubrange(0..<2, with: [0x4d, 0x5a])
        withUnsafeBytes(of: UInt32(1_234_321).littleEndian) { bytes.replaceSubrange(2_000_000..<2_000_004, with: $0) }
        withUnsafeBytes(of: UInt32(800).littleEndian) { bytes.replaceSubrange(2_000_004..<2_000_008, with: $0) }
        bytes.append(Data(executable.utf8))
        try bytes.write(to: folder.appendingPathComponent(executable))
        return folder
    }
}
