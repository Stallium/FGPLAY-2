import Foundation
@testable import IOSRuntimeKit
import PlayerCore
import XCTest

/// Saves on iPhone and iPad through a game's whole life: played, renamed, removed, imported
/// again, updated, restored, and next to another game with the same title.
@MainActor
final class IOSGameSaveKeepingTests: XCTestCase {
    private var root: URL!
    private var imported: URL { root.appendingPathComponent("ImportedGames", isDirectory: true) }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-GameSaveKeeping-\(UUID())", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - GameMaker

    func testRemovingAGameMakerGameKeepsTheSavesInItsFolderAndImportingItAgainFindsThem() async throws {
        let source = try gameMakerGame()
        let library = makeLibrary()
        let game = try await library.importGame(from: source)
        // Up to build 37 the game saved inside its own folder.
        try write("40 horas", to: "Saves/slot1.sav", in: game.gameDirectoryURL)

        await library.removeGame(gameID: game.id, deletingSaves: false)
        XCTAssertNil(library.lastErrorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: game.rootURL.path))
        XCTAssertEqual(try text("Saves/slot1.sav", in: userData(game.id)), "40 horas")

        // The copy that comes back has a save of its own.
        try write("la del autor", to: "Saves/slot1.sav", in: source)
        let again = try await library.importGame(from: source)
        XCTAssertEqual(again.id, game.id)
        try library.saves(of: again).bringTogether()
        XCTAssertEqual(try text("Saves/slot1.sav", in: userData(game.id)), "40 horas")
    }

    func testAGameMakerGameFindsItsSavesWhateverItsFolderIsCalled() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(
            from: gameMakerGame(in: "Descargas 1.2", executable: "Aventura Pixel 1.2.exe"))
        try library.saves(of: game).bringTogether()
        try write("40 horas", to: "Saves/slot1.sav", in: userData(game.id))
        await library.removeGame(gameID: game.id, deletingSaves: false)

        let other = try await library.importGame(from: gameMakerGame(in: "otra/Descargas 1.2"))
        XCTAssertNotEqual(other.id, game.id, "\"Juego.exe\" could be any game")
        let updated = try await library.importGame(
            from: gameMakerGame(in: "aventura", executable: "Aventura Pixel v1.3.1.exe"))
        XCTAssertEqual(updated.id, game.id)
        XCTAssertEqual(try text("Saves/slot1.sav", in: userData(game.id)), "40 horas")
    }

    func testAGameStaysWhenItsSavesCannotBeTakenOut() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: gameMakerGame())
        try write("40 horas", to: "Saves/slot1.sav", in: game.gameDirectoryURL)
        try write("estorbo", to: "Saves", in: userData(game.id))  // a file where the folder has to be

        await library.removeGame(gameID: game.id, deletingSaves: false)
        XCTAssertNotNil(library.lastErrorMessage)
        XCTAssertEqual(library.games.map(\.id), [game.id])
        XCTAssertEqual(try text("Saves/slot1.sav", in: game.gameDirectoryURL), "40 horas")
    }

    func testAGameMakerGameHasCopiesThatCanBeRestored() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: gameMakerGame())
        try write("buena", to: "Saves/slot1.sav", in: game.gameDirectoryURL)
        let saves = library.saves(of: game)
        try saves.bringTogether()
        let store = saves.backupStore()
        let made = try await store.createAutomaticIfNeeded()
        let copy = try XCTUnwrap(made)
        let repeated = try await store.createAutomaticIfNeeded()
        XCTAssertNil(repeated, "A copy already holds these saves")

        try write("estropeada", to: "Saves/slot1.sav", in: userData(game.id))
        _ = try await store.restore(id: copy.id)
        XCTAssertEqual(try text("Saves/slot1.sav", in: userData(game.id)), "buena")
        try saves.bringTogether()
        XCTAssertEqual(try text("Saves/slot1.sav", in: userData(game.id)), "buena")
        XCTAssertNotNil(saves.owner.cloudIdentity)
    }

    // MARK: - RPG Maker

    func testANewVersionOfARemovedGameContinuesItsSaves() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("v1", title: "Aventura Pixel"))
        try library.saves(of: game).bringTogether()
        try write("medalla 8", to: "Game.rxdata", in: userData(game.id))
        await library.removeGame(gameID: game.id, deletingSaves: false)

        let other = try await library.importGame(from: xpGame("otra", title: "Otra Aventura"))
        XCTAssertNotEqual(other.id, game.id)
        let source = try xpGame("v2", title: "Aventura Pixel")
        try write("la del autor", to: "Game.rxdata", in: source)
        let updated = try await library.importGame(from: source)
        XCTAssertEqual(updated.id, game.id)
        try library.saves(of: updated).bringTogether()
        XCTAssertEqual(try text("Game.rxdata", in: userData(game.id)), "medalla 8")
    }

    func testTwoGamesWithTheSameTitleNeverShareSaves() async throws {
        let library = makeLibrary()
        let first = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        let second = try await library.importGame(from: xpGame("b", title: "Aventura Pixel"))
        XCTAssertNotEqual(first.id, second.id)
        for (game, save) in [(first, "de la primera"), (second, "de la segunda")] {
            try library.saves(of: game).bringTogether()
            try write(save, to: "Game.rxdata", in: userData(game.id))
        }
        await library.removeGame(gameID: first.id, deletingSaves: false)
        await library.removeGame(gameID: second.id, deletingSaves: false)
        // Each copy goes back to its own, whichever was played last.
        let again = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(try text("Game.rxdata", in: userData(again.id)), "de la primera")
    }

    func testDeletingSavesLeavesNothingToComeBack() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        try library.saves(of: game).bringTogether()
        try write("partida", to: "Game.rxdata", in: userData(game.id))
        await library.removeGame(gameID: game.id, deletingSaves: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: userData(game.id).path))
        let again = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        XCTAssertNotEqual(again.id, game.id)
    }

    func testAFolderRenamedInFilesKeepsItsSaves() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        try library.saves(of: game).bringTogether()
        try write("partida", to: "Game.rxdata", in: userData(game.id))
        try FileManager.default.moveItem(at: game.rootURL, to: imported.appendingPathComponent("Otro nombre"))

        let reopened = makeLibrary()
        await reopened.refresh()
        XCTAssertEqual(reopened.games.map(\.id), [game.id])
    }

    func testAnotherGameUnderTheSameFolderNameDoesNotGetTheSaves() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        try library.saves(of: game).bringTogether()
        try write("40 horas", to: "Game.rxdata", in: userData(game.id))
        // In the Files app: the folder gets another name and an unrelated game takes the old one.
        try FileManager.default.moveItem(at: game.rootURL, to: imported.appendingPathComponent("Zeta"))
        try FileManager.default.copyItem(at: xpGame("b", title: "Otra Historia"), to: game.rootURL)

        let reopened = makeLibrary()
        await reopened.refresh()
        let first = try XCTUnwrap(reopened.games.first { $0.title == "Aventura Pixel" })
        let other = try XCTUnwrap(reopened.games.first { $0.title == "Otra Historia" })
        XCTAssertEqual(first.id, game.id)
        XCTAssertEqual(first.rootURL.lastPathComponent, "Zeta")
        XCTAssertNotEqual(other.id, game.id)
        await reopened.removeGame(gameID: other.id, deletingSaves: true)
        XCTAssertEqual(try text("Game.rxdata", in: userData(game.id)), "40 horas")
        await reopened.refresh()
        XCTAssertEqual(reopened.games.map(\.id), [game.id])
    }

    func testSavesWaitWhenTheirFolderHoldsAnotherGame() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        try library.saves(of: game).bringTogether()
        try write("40 horas", to: "Game.rxdata", in: userData(game.id))
        try FileManager.default.removeItem(at: game.rootURL)
        try FileManager.default.copyItem(at: xpGame("b", title: "Otra Historia"), to: game.rootURL)
        let reopened = makeLibrary()
        await reopened.refresh()
        XCTAssertEqual(reopened.games.map(\.title), ["Otra Historia"])
        XCTAssertNotEqual(reopened.games.map(\.id), [game.id])

        let again = try await reopened.importGame(from: xpGame("a2", title: "Aventura Pixel"))
        XCTAssertEqual(again.id, game.id)
        XCTAssertEqual(try text("Game.rxdata", in: userData(game.id)), "40 horas")
    }

    func testTheSameGameKeepsItsSavesEvenIfItsTitleIsReadDifferently() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        try library.saves(of: game).bringTogether()
        try write("40 horas", to: "Game.rxdata", in: userData(game.id))
        // An earlier version of the app read another title from the very same files.
        let record = userData(game.id).deletingLastPathComponent().appendingPathComponent(SaveOwner.fileName)
        let read = try String(contentsOf: record, encoding: .utf8)
        XCTAssertTrue(read.contains("Aventura Pixel"))
        try Data(read.replacingOccurrences(of: "Aventura Pixel", with: "RGSS Player").utf8).write(to: record)
        let reopened = makeLibrary()
        await reopened.refresh()
        XCTAssertEqual(reopened.games.map(\.id), [game.id])
    }

    func testANewVersionCopiedOverTheOldOneKeepsItsSaves() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel 1.2"))
        try library.saves(of: game).bringTogether()
        try write("40 horas", to: "Game.rxdata", in: userData(game.id))
        for title in ["Aventura Pixel 1.3", "Aventura Pixel Definitiva"] {
            try FileManager.default.removeItem(at: game.rootURL)
            try FileManager.default.copyItem(at: xpGame(title, title: title), to: game.rootURL)
            let reopened = makeLibrary()
            await reopened.refresh()
            XCTAssertEqual(reopened.games.map(\.id), [game.id])
            XCTAssertEqual(reopened.games.map(\.title), [title])
        }
    }

    func testRenamingAGameDoesNotChangeItsNameInICloud() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        defer { GameDisplayNameStore.setCustomName(nil, for: game.id) }
        let identity = try XCTUnwrap(library.saves(of: game).owner.cloudIdentity)
        await library.renameGame(gameID: game.id, to: "Mi partida randomlocke")
        let renamed = try XCTUnwrap(library.games.first)
        XCTAssertEqual(renamed.title, "Mi partida randomlocke")
        XCTAssertEqual(library.saves(of: renamed).owner.cloudIdentity, identity)

        let reopened = makeLibrary()
        await reopened.refresh()
        XCTAssertEqual(reopened.saves(of: try XCTUnwrap(reopened.games.first)).owner.cloudIdentity, identity)
    }

    // MARK: - Files saved beside UserData up to build 37

    func testSavesWrittenBesideUserDataAreBroughtInside() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        let saves = library.saves(of: game)
        try saves.bringTogether()
        let folder = userData(game.id).deletingLastPathComponent()
        try write("40 horas", to: "UserDataGame.rxdata", in: folder)
        try write("teclas", to: "UserDatakeybindings.mkxp1", in: folder)
        try write("foto", to: "UserDataCapturas/1.png", in: folder)
        // The player's own, made in Files.
        try write("copia a mano", to: "UserData 2/Game.rxdata", in: folder)
        try write("zip", to: "UserData.zip", in: folder)
        try write("vieja", to: "UserData-vieja/Game.rxdata", in: folder)

        try saves.bringTogether()
        XCTAssertEqual(try text("Game.rxdata", in: userData(game.id)), "40 horas")
        XCTAssertEqual(try text("keybindings.mkxp1", in: userData(game.id)), "teclas")
        XCTAssertEqual(try text("Capturas/1.png", in: userData(game.id)), "foto")
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("UserData") }
        XCTAssertEqual(left.sorted(), ["UserData", "UserData 2", "UserData-vieja", "UserData.zip"])
        XCTAssertEqual(try text("UserData 2/Game.rxdata", in: folder), "copia a mano")

        let made = try await saves.backupStore().createAutomaticIfNeeded()
        XCTAssertNotNil(made, "The save now has copies")
    }

    func testTheNewerOfTwoSavesStaysAndTheOtherOneIsKept() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        let saves = library.saves(of: game)
        try saves.bringTogether()
        let folder = userData(game.id).deletingLastPathComponent()
        for (path, content, age) in [
            ("UserDataGame.rxdata", "nueva", 0), ("UserData/Game.rxdata", "antigua", 100),
            ("UserDataSlot2.rxdata", "vieja", 100), ("UserData/Slot2.rxdata", "actual", 0),
            ("UserDataSame.rxdata", "igual", 0), ("UserData/Same.rxdata", "igual", 100)
        ] {
            try write(content, to: path, in: folder)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: Double(-age))],
                ofItemAtPath: folder.appendingPathComponent(path).path)
        }
        try saves.bringTogether()
        XCTAssertEqual(try text("Game.rxdata", in: userData(game.id)), "nueva")
        XCTAssertEqual(try text("Slot2.rxdata", in: userData(game.id)), "actual")
        XCTAssertEqual(try text("Same.rxdata", in: userData(game.id)), "igual")
        let backups = folder.appendingPathComponent("LegacyReconciliationBackups")
        let kept = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: backups.path).first)
        XCTAssertEqual(try text("\(kept)/Game.rxdata", in: backups), "antigua")
        XCTAssertEqual(try text("\(kept)/Slot2.rxdata", in: backups), "vieja")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("UserData") }, ["UserData"])
        // Nothing is left to do the next time.
        try saves.bringTogether()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backups.path), [kept])
    }

    func testASaveBesideUserDataIsFoundEvenIfUserDataIsMissing() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        let folder = userData(game.id).deletingLastPathComponent()
        try write("40 horas", to: "UserDataGame.rxdata", in: folder)
        try library.saves(of: game).bringTogether()
        XCTAssertEqual(try text("Game.rxdata", in: userData(game.id)), "40 horas")
    }

    // MARK: - Interruptions

    /// Up to build 37 a restore moved the saves aside before putting the copy in their place.
    func testSavesMovedAsideByAnInterruptedRestoreComeBack() async throws {
        let library = makeLibrary()
        let game = try await library.importGame(from: xpGame("a", title: "Aventura Pixel"))
        let saves = library.saves(of: game)
        try saves.bringTogether()
        try write("40 horas", to: "Game.rxdata", in: userData(game.id))
        try FileManager.default.moveItem(
            at: userData(game.id),
            to: userData(game.id).deletingLastPathComponent().appendingPathComponent(".rollback-\(UUID())")
        )
        try saves.bringTogether()
        XCTAssertEqual(try text("Game.rxdata", in: userData(game.id)), "40 horas")
    }

    // MARK: - Helpers

    private func makeLibrary() -> IOSImportedGameLibrary {
        IOSImportedGameLibrary(
            importedGamesRootURL: imported,
            artworkStorageRootURL: root.appendingPathComponent("Artwork"),
            environment: [:],
            gameStorageDocumentsURL: root.appendingPathComponent("Documents"),
            gameStorageApplicationSupportURL: root.appendingPathComponent("Support")
        )
    }

    private func userData(_ gameID: UUID) -> URL {
        root.appendingPathComponent("Documents/GameData/\(gameID.uuidString.lowercased())/UserData", isDirectory: true)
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
