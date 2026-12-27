import Foundation
import os
import PlayerCore
import XCTest

/// What players leave in ImportedGames with the Files app: no archive may be
/// lost and no folder name may stop the library from opening.
@MainActor
final class IOSLibraryFolderTests: XCTestCase {
    private var root: URL!
    private var imported: URL { root.appendingPathComponent("ImportedGames", isDirectory: true) }
    private var holding: URL { root.appendingPathComponent("Support/FGplayDroppedImports", isDirectory: true) }
    private var previouslyFailed: [String]?

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplay-LibraryFolder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: imported, withIntermediateDirectories: true)
        let key = IOSImportedGameLibrary.failedDroppedZIPsDefaultsKey
        previouslyFailed = UserDefaults.standard.stringArray(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
    }

    override func tearDown() async throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: imported.path)
        try? FileManager.default.removeItem(at: root)
        UserDefaults.standard.set(previouslyFailed, forKey: IOSImportedGameLibrary.failedDroppedZIPsDefaultsKey)
    }

    // MARK: - Archives waiting to be imported

    func testAnArchiveWhosePlaceWasTakenComesBackUnderAnotherName() async throws {
        for name in ["Juego.zip", "Juego.rar", "Juego.7z"] {
            try hold(Data("el del jugador".utf8), as: name)
            try Data("otro".utf8).write(to: imported.appendingPathComponent(name))
        }

        await makeLibrary().adoptDroppedGames()

        for (name, restored) in [
            ("Juego.zip", "Juego 2.zip"), ("Juego.rar", "Juego 2.rar"), ("Juego.7z", "Juego 2.7z"),
        ] {
            XCTAssertEqual(try text(imported.appendingPathComponent(name)), "otro")
            XCTAssertEqual(try text(imported.appendingPathComponent(restored)), "el del jugador")
        }
        XCTAssertEqual(try heldFiles(), [], "The empty holding folders go away")
    }

    func testAnArchiveThatCannotComeBackYetIsKept() async throws {
        try hold(Data("el del jugador".utf8), as: "Juego.zip")
        let library = makeLibrary()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: imported.path)

        await library.adoptDroppedGames()
        XCTAssertEqual(try heldFiles(), ["Juego.zip"])

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: imported.path)
        await library.adoptDroppedGames()
        XCTAssertEqual(try text(imported.appendingPathComponent("Juego.zip")), "el del jugador")
        XCTAssertEqual(try heldFiles(), [])
    }

    func testAFailedImportDoesNotLoseTheArchiveWhenItsPlaceIsTaken() async throws {
        let original = try ArchiveFixture.game(in: "Aventura/", title: "Aventura").data(.zip)
        let place = imported.appendingPathComponent("Aventura.zip")
        try original.write(to: place)
        let library = makeLibrary()
        let attempts = OSAllocatedUnfairLock(initialState: 0)
        library.importPrecommitTestHook = { _, _ in
            attempts.withLock { $0 += 1 }
            try Data("otro".utf8).write(to: place)
            throw CocoaError(.fileWriteUnknown)
        }

        await library.adoptDroppedGames()

        XCTAssertEqual(try text(place), "otro")
        XCTAssertEqual(try Data(contentsOf: imported.appendingPathComponent("Aventura 2.zip")), original)
        XCTAssertEqual(try heldFiles(), [])
        await library.adoptDroppedGames()
        XCTAssertEqual(attempts.withLock { $0 }, 1, "An archive that failed is not tried again on its own")
    }

    // MARK: - Folder names

    func testFoldersThatDifferByAnAccentAreTwoGames() async throws {
        try makeGame("Axon")
        try makeGame("Axón")
        let library = makeLibrary()
        await library.refresh()
        XCTAssertNil(library.lastErrorMessage)
        let identifiers = Set(library.games.map(\.id))
        XCTAssertEqual(identifiers.count, 2)

        let reopened = makeLibrary()
        XCTAssertNil(reopened.lastErrorMessage)
        XCTAssertEqual(Set(reopened.games.map(\.id)), identifiers)
        await reopened.refresh()
        XCTAssertNil(reopened.lastErrorMessage)
        XCTAssertEqual(Set(reopened.games.map(\.id)), identifiers)
    }

    func testALibraryThatStoppedOpeningOverSimilarNamesOpensWithItsIdentifiers() async throws {
        // Written by an earlier version: these games' saves hang from their identifiers.
        let saved = ["Axon": UUID(), "Axón": UUID(), "Sol\\Luna": UUID()]
        for name in saved.keys { try makeGame(name) }
        try writeManifest(saved)

        let library = makeLibrary()
        XCTAssertNil(library.lastErrorMessage)
        XCTAssertEqual(library.games.count, 3)
        await library.refresh()

        XCTAssertNil(library.lastErrorMessage)
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: library.games.map { ($0.rootURL.lastPathComponent, $0.id) }), saved)
    }

    func testNoFolderNameLeavesALibraryThatCannotBeReadAgain() async throws {
        let names = ["Sol\\Luna", "¿Qué?", "Ñandú", " espacios ", "a:b", "~", "%2F", "日本語", "e\u{301}"]
        for name in names { try makeGame(name) }
        let library = makeLibrary()
        await library.refresh()
        XCTAssertNil(library.lastErrorMessage)
        XCTAssertEqual(library.games.count, names.count)

        let reopened = makeLibrary()
        XCTAssertNil(reopened.lastErrorMessage)
        XCTAssertEqual(reopened.games.count, names.count)
    }

    func testDownloadsNamedAfterADotBecomeVisibleGames() async throws {
        let library = makeLibrary()
        for name in [".hack.zip", "..hack.zip", "Sol\\Luna.zip"] {
            let archive = root.appendingPathComponent(name)
            try ArchiveFixture.game(in: "Juego/", title: name).data(.zip).write(to: archive)
            let game = try await library.importGame(from: archive)
            XCTAssertFalse(game.rootURL.lastPathComponent.hasPrefix("."), name)
            XCTAssertEqual(game.rootURL.deletingLastPathComponent().standardizedFileURL.path,
                           imported.standardizedFileURL.path, name)
        }
        XCTAssertEqual(makeLibrary().games.count, 3)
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

    /// An archive as an import interrupted by closing the app leaves it.
    private func hold(_ data: Data, as name: String) throws {
        let batch = holding.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        try data.write(to: batch.appendingPathComponent(name))
    }

    /// Everything left in the holding folder, its folders included.
    private func heldFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: holding, includingPropertiesForKeys: nil).flatMap { batch in
            let files = try FileManager.default.contentsOfDirectory(atPath: batch.path)
            return files.isEmpty ? [batch.lastPathComponent] : files
        }
    }

    private func makeGame(_ folder: String) throws {
        let game = imported.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(
            at: game.appendingPathComponent("Data"), withIntermediateDirectories: true)
        try Data("[Game]\r\nLibrary=RGSS104E.dll\r\nScripts=Data\\Scripts.rxdata\r\nTitle=\(folder)\r\n".utf8)
            .write(to: game.appendingPathComponent("Game.ini"))
        try Data(folder.utf8).write(to: game.appendingPathComponent("Data/Scripts.rxdata"))
    }

    private func writeManifest(_ identifiers: [String: UUID]) throws {
        let entries = identifiers.map { name, id in
            ["id": id.uuidString, "folderName": name, "title": name,
             "profile": CertifiedXPGameProfile.pokemonZ.rawValue, "engine": EngineKind.rgssXP.rawValue]
        }
        try JSONSerialization.data(withJSONObject: ["schemaVersion": 2, "entries": entries])
            .write(to: imported.appendingPathComponent(".rpgmr-library.json"))
    }

    private func text(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }
}
