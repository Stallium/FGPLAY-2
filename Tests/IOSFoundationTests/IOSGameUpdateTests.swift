import Foundation
import IOSRuntimeKit
import PlayerCore
import XCTest

/// Compressed games in the iOS library: importing them and updating a game
/// that is already there without losing its saves.
@MainActor
final class IOSGameUpdateTests: XCTestCase {
    private var root: URL!
    private var imported: URL { root.appendingPathComponent("ImportedGames", isDirectory: true) }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplay-GameUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testUpdatingFromAnArchiveKeepsTheGameItsNameItsHistoryAndItsSaves() async throws {
        let library = makeLibrary()
        let first = try await library.importGame(from: writeArchive("Aventura v1.0.zip", scripts: "v1"))
        await library.renameGame(gameID: first.id, to: "Mi aventura")
        let played = Date(timeIntervalSince1970: 1_820_000_000)
        await library.recordSuccessfulLaunch(gameID: first.id, at: played)
        let roots = try storageRoots(first)
        try FileManager.default.createDirectory(at: roots.userDataURL, withIntermediateDirectories: true)
        let save = roots.userDataURL.appendingPathComponent("Game.rxdata")
        try Data("partida".utf8).write(to: save)
        // Something the game wrote in its own folder while playing.
        let ownFile = first.gameDirectoryURL.appendingPathComponent("capturas/uno.txt")
        try write("escrito por el juego", to: ownFile, modified: Date().addingTimeInterval(60))

        let archive = try writeArchive(
            "Aventura v1.1.zip", folder: "Aventura nueva/", scripts: "v2", extra: ["Game.rxdata": "partida del autor"])
        let updated = try await library.importGame(from: archive, replacingGameID: first.id)

        XCTAssertEqual(updated.id, first.id)
        XCTAssertEqual(updated.title, "Mi aventura")
        XCTAssertEqual(updated.lastPlayedAt, played)
        XCTAssertEqual(updated.rootURL.path, first.rootURL.path)
        XCTAssertEqual(try text(updated, "Data/Scripts.rxdata"), "v2")
        XCTAssertEqual(try text(updated, "capturas/uno.txt"), "escrito por el juego")
        XCTAssertEqual(try String(contentsOf: save, encoding: .utf8), "partida")
        XCTAssertNil(try? text(updated, "Game.rxdata"), "The author's save must not reach the player's")
        let backups = try await IOSSaveBackupStore(
            userDataURL: roots.userDataURL, backupsRootURL: roots.backupsURL).list()
        XCTAssertEqual(backups.count, 1, "The saves are copied aside before the change")

        let reloaded = makeLibrary()
        await reloaded.refresh()
        XCTAssertEqual(reloaded.games.map(\.id), [first.id])
        XCTAssertEqual(try visibleAndHiddenFolders(), [first.rootURL.lastPathComponent], "No leftovers")
    }

    func testTheAuthorsSaveNeverReplacesThePlayersOnTheNextLaunch() async throws {
        // Some games name their save after themselves, and some downloads
        // bring the author's. Just unpacked, it looks newer than the player's.
        let library = makeLibrary()
        let first = try await library.importGame(from: writeArchive("Aventura v1.zip", scripts: "v1"))
        let userData = try storageRoots(first).userDataURL
        let lastWeek = Date().addingTimeInterval(-7 * 86_400)
        try write("partida del jugador", to: userData.appendingPathComponent("Aventura.rxdata"), modified: lastWeek)

        let updated = try await library.importGame(
            from: writeArchive("Aventura v2.zip", scripts: "v2", extra: [
                "Aventura.rxdata": "partida del autor", "Ajustes.rxdata": "ajustes de fábrica",
            ]),
            replacingGameID: first.id)
        // What every launch does.
        try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: updated.gameDirectoryURL, into: userData, policy: .preferNewerSource)

        XCTAssertEqual(
            try String(contentsOf: userData.appendingPathComponent("Aventura.rxdata"), encoding: .utf8),
            "partida del jugador")
        XCTAssertEqual(
            try String(contentsOf: userData.appendingPathComponent("Ajustes.rxdata"), encoding: .utf8),
            "ajustes de fábrica", "What the player does not have yet arrives as in a new game")
    }

    func testAGameMakerGameKeepsTheSavesOfItsOwnFolder() async throws {
        let library = makeLibrary()
        let source = root.appendingPathComponent("Reloaded")
        try makeGameMaker8(source, executable: "Reloaded.exe")
        let first = try await library.importGame(from: source)
        try write("partida", to: first.gameDirectoryURL.appendingPathComponent("slot1.sav"), modified: Date())

        let newer = root.appendingPathComponent("Reloaded 2")
        try makeGameMaker8(newer, executable: "Reloaded 2.exe")
        let updated = try await library.importGame(from: newer, replacingGameID: first.id)

        XCTAssertEqual(updated.id, first.id)
        XCTAssertEqual(try text(updated, "slot1.sav"), "partida")
        XCTAssertEqual(
            GameMakerExecutable.playableExecutable(in: updated.gameDirectoryURL)?.lastPathComponent, "Reloaded 2.exe")
    }

    func testAGameMakerSaveIsStillThePlayersAfterUpdating() async throws {
        let library = makeLibrary()
        let source = root.appendingPathComponent("Reloaded")
        try makeGameMaker8(source, executable: "Reloaded.exe")
        let first = try await library.importGame(from: source)
        // Saved before saves had their own folder, and never opened since.
        let started = Date()
        try write("40 horas", to: first.gameDirectoryURL.appendingPathComponent("slot1.sav"), modified: started)

        let newer = root.appendingPathComponent("Reloaded 2")
        try makeGameMaker8(newer, executable: "Reloaded.exe")
        try write("del autor", to: newer.appendingPathComponent("slot1.sav"), modified: started.addingTimeInterval(900))
        try write("del autor", to: newer.appendingPathComponent("slot2.sav"), modified: started.addingTimeInterval(900))
        let updated = try await library.importGame(from: newer, replacingGameID: first.id)

        // Every launch gathers the saves first.
        for _ in 1...2 {
            let userData = try library.saves(of: updated).bringTogether().userDataURL
            XCTAssertEqual(
                try String(contentsOf: userData.appendingPathComponent("slot1.sav"), encoding: .utf8), "40 horas")
        }
    }

    func testRefusedUpdatesChangeNothing() async throws {
        let library = makeLibrary()
        let first = try await library.importGame(
            from: writeArchive("Aventura.zip", scripts: String(repeating: "v1", count: 5_000)))
        let before = try FileManager.default.subpathsOfDirectory(atPath: imported.path).sorted()

        await assertFails(library, try writeArchive("Parche.zip", scripts: "parche"), updating: first.id, says: "parche")
        let otherEngine = root.appendingPathComponent("Otro")
        try makeGameMaker8(otherEngine, executable: "Otro.exe")
        await assertFails(library, otherEngine, updating: first.id, says: "otro motor")
        await assertFails(
            library, try writeArchive("Aventura 2.zip", scripts: String(repeating: "v2", count: 5_000)),
            updating: UUID(), says: "ya no está")

        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: imported.path).sorted(), before)
        XCTAssertTrue(try text(first, "Data/Scripts.rxdata").hasPrefix("v1"))
    }

    func testWhatIsNotAGameIsExplainedBeforeUnpacking() async throws {
        let library = makeLibrary()
        var installer = ArchiveFixture()
        installer.add("Setup.exe", "MZ")
        await assertFails(library, try write(installer, "Juego.zip"), updating: nil, says: "instalador")
        var packed = ArchiveFixture()
        packed.add("Juego.rar", "Rar!")
        await assertFails(library, try write(packed, "Doble.zip"), updating: nil, says: "otro archivo comprimido")
        var console = ArchiveFixture()
        console.add("Aventura.nds", "x")
        await assertFails(library, try write(console, "Aventura.zip"), updating: nil, says: "Nintendo DS")
        let alone = root.appendingPathComponent("Aventura.gba")
        try Data("x".utf8).write(to: alone)
        await assertFails(library, alone, updating: nil, says: "Es un juego de Game Boy Advance")
        // Only unpacking tells that the program is not a game either.
        console.add("Emulador.exe", "MZ")
        await assertFails(library, try write(console, "Con programa.zip"), updating: nil, says: "Nintendo DS")
        var mv = ArchiveFixture()
        mv.add("Mi MV/www/js/rpg_core.js", "//")
        mv.add("Mi MV/index.html", "<html>")
        await assertFails(library, try write(mv, "MV.zip"), updating: nil, says: "RPG Maker MV")
        XCTAssertTrue(library.games.isEmpty)
        XCTAssertEqual(try visibleAndHiddenFolders(), [])
    }

    func testImportsOldAndNewRARs() async throws {
        for (kind, name) in [(ArchiveFixture.Kind.rar4, "Viejo"), (.rar5, "Nuevo")] {
            let library = makeLibrary()
            let url = root.appendingPathComponent("\(name).rar")
            try ArchiveFixture.game(in: "\(name)/", title: name).data(kind).write(to: url)
            guard GameArchiveExtractor.canExtract(.rar) else {
                await assertFails(library, url, updating: nil, says: "todavía no abre archivos .rar")
                continue
            }
            let game = try await library.importGame(from: url)
            XCTAssertEqual(game.title, name)
            XCTAssertEqual(game.engine, .rgssXP)
        }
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

    private func storageRoots(_ game: IOSImportedGame) throws -> IOSGameStorageRoots {
        try IOSGameStorageCoordinator.prepare(
            gameID: game.id, profile: game.profile,
            documentsURL: root.appendingPathComponent("Documents"),
            applicationSupportURL: root.appendingPathComponent("Support"))
    }

    private func assertFails(
        _ library: IOSImportedGameLibrary, _ url: URL, updating gameID: UUID?, says expected: String,
        line: UInt = #line
    ) async {
        do {
            _ = try await library.importGame(from: url, replacingGameID: gameID)
            XCTFail("\(url.lastPathComponent) should have been refused", line: line)
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(expected), error.localizedDescription, line: line)
        }
    }

    private func writeArchive(
        _ name: String, folder: String = "Aventura/", scripts: String, extra: [String: String] = [:]
    ) throws -> URL {
        var fixture = ArchiveFixture()
        fixture.add(folder + "Game.ini", "[Game]\r\nLibrary=RGSS104E.dll\r\nScripts=Data\\Scripts.rxdata\r\nTitle=Aventura\r\n")
        fixture.add(folder + "Data/Scripts.rxdata", scripts)
        for (path, content) in extra { fixture.add(folder + path, content) }
        return try write(fixture, name)
    }

    private func write(_ fixture: ArchiveFixture, _ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try fixture.data(.zip).write(to: url)
        return url
    }

    private func write(_ text: String, to url: URL, modified: Date) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    private func text(_ game: IOSImportedGame, _ path: String) throws -> String {
        try String(contentsOf: game.gameDirectoryURL.appendingPathComponent(path), encoding: .utf8)
    }

    private func visibleAndHiddenFolders() throws -> [String] {
        try FileManager.default.contentsOfDirectory(
            at: imported, includingPropertiesForKeys: [.isDirectoryKey]
        ).filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
            .map(\.lastPathComponent)
    }

    private func makeGameMaker8(_ folder: URL, executable: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var bytes = [UInt8](repeating: 0, count: 2_000_016)
        bytes[0] = 0x4d
        bytes[1] = 0x5a
        withUnsafeBytes(of: UInt32(1_234_321).littleEndian) { bytes.replaceSubrange(2_000_000..<2_000_004, with: $0) }
        withUnsafeBytes(of: UInt32(800).littleEndian) { bytes.replaceSubrange(2_000_004..<2_000_008, with: $0) }
        bytes.append(contentsOf: Array(executable.utf8))
        try Data(bytes).write(to: folder.appendingPathComponent(executable))
    }
}
