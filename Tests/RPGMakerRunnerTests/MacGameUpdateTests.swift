@testable import CompatibilityKit
@testable import FGplay
import Foundation
import PlayerCore
import XCTest

/// Updating a game of the Mac library with a newer download of it.
final class MacGameUpdateTests: XCTestCase {
    private var root: URL!
    private var paths: AppPaths!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacGameUpdateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        paths = try AppPaths(applicationSupportRoot: root.appendingPathComponent("App", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testAnUpdateKeepsTheGameItsSettingsAndItsSaves() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        var first = try await coordinator.addGame(from: writeGame("Aventura 1.0", scripts: "v1"), mode: .imported)
        first.lastPlayedAt = Date(timeIntervalSince1970: 1_820_000_000)
        try await coordinator.update(first)
        let saves = try paths.savesDirectoryURL.appendingPathComponent(first.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        try Data("partida".utf8).write(to: saves.appendingPathComponent("Game.rxdata"))
        let installed = try XCTUnwrap(first.importedURL)
        try write("escrito por el juego", to: installed.appendingPathComponent("capturas/uno.txt"),
                  modified: Date().addingTimeInterval(60))

        // Where a played game had its save there is a link to it.
        try write("última", to: saves.appendingPathComponent("LastSave.dat"), modified: Date())
        try FileManager.default.createSymbolicLink(
            at: installed.appendingPathComponent("LastSave.dat"),
            withDestinationURL: saves.appendingPathComponent("LastSave.dat")
        )

        let newer = try writeGame("Aventura 1.1/JUEGO", scripts: "v2")
        try write("partida del autor", to: newer.appendingPathComponent("Game.rxdata"), modified: Date())
        let updated = try await coordinator.updateGame(
            gameID: first.id, from: newer.deletingLastPathComponent(), progress: nil)

        XCTAssertEqual(updated.id, first.id)
        XCTAssertEqual(updated.importedURL, first.importedURL)
        XCTAssertEqual(updated.lastPlayedAt, first.lastPlayedAt)
        XCTAssertEqual(updated.runtimeProfile, first.runtimeProfile)
        XCTAssertEqual(try text(installed, "Data/Scripts.rxdata"), "v2")
        XCTAssertEqual(try text(installed, "capturas/uno.txt"), "escrito por el juego")
        XCTAssertNil(try? text(installed, "Game.rxdata"), "The author's save must not reach the player's")
        XCTAssertEqual(try text(saves, "Game.rxdata"), "partida")
        XCTAssertEqual(try text(saves, "LastSave.dat"), "última")
        let backups = try await SaveBackupStore(appPaths: paths).listBackups(for: first.id)
        XCTAssertEqual(backups.map(\.displayName), ["Antes de actualizar"])
        let games = try await coordinator.loadGames()
        XCTAssertEqual(games.map(\.id), [first.id])
        XCTAssertEqual(try importedFolders(), [first.id.uuidString], "No leftovers")

        // The certified fingerprint follows the new files.
        let again = try writeGame("Otra copia", scripts: "v2")
        do {
            _ = try await coordinator.addGame(from: again, mode: .imported)
        } catch let error as GameLibraryAdmissionError {
            XCTAssertEqual(error, .duplicateContent(existingTitle: first.title))
        }
    }

    func testRefusedUpdatesChangeNothing() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(
            from: writeGame("Aventura", scripts: String(repeating: "v1", count: 5_000)), mode: .imported)
        let installed = try XCTUnwrap(game.importedURL)
        let before = try FileManager.default.subpathsOfDirectory(atPath: installed.path).sorted()

        await assertFails(.looksLikePatch(installedTitle: game.title)) {
            try await coordinator.updateGame(
                gameID: game.id, from: self.writeGame("Parche", scripts: "parche"), progress: nil)
        }
        let ace = root.appendingPathComponent("Ace", isDirectory: true)
        try write("[Game]\nLibrary=System\\RGSS301.dll\nTitle=Ace\n", to: ace.appendingPathComponent("Game.ini"), modified: Date())
        try write("ace", to: ace.appendingPathComponent("Data/Scripts.rvdata2"), modified: Date())
        await assertFails(.anotherEngine(installedTitle: game.title)) {
            try await coordinator.updateGame(gameID: game.id, from: ace, progress: nil)
        }
        await assertFails(.gameMissing) {
            try await coordinator.updateGame(gameID: UUID(), from: ace, progress: nil)
        }
        let linkedSource = try writeGame("Vinculado", scripts: "enlazado")
        let linked = try await coordinator.addGame(from: linkedSource, mode: .external)
        await assertFails(.gameMissing) {
            try await coordinator.updateGame(gameID: linked.id, from: ace, progress: nil)
        }

        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: installed.path).sorted(), before)
        XCTAssertTrue(try text(installed, "Data/Scripts.rxdata").hasPrefix("v1"))
        XCTAssertEqual(try importedFolders(), [game.id.uuidString])
    }

    @MainActor
    func testTheWindowUpdatesFromAnArchiveAndReportsWhatIsNotAGame() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let model = LibraryViewModel(
            // As the app does: through the coordinator that survives a failed start.
            coordinator: RecoverableLibraryCoordinator { coordinator },
            displayNameDefaults: try XCTUnwrap(UserDefaults(suiteName: "MacGameUpdateTests-\(UUID().uuidString)")),
            archiveExtractionRoot: root
        )
        model.addGame(from: try writeArchive("Aventura v1.zip", scripts: "v1"), mode: .imported)
        try await finishImport(model)
        let game = try XCTUnwrap(model.games.first)

        model.addGames(
            from: [try writeArchive("Aventura v2.zip", scripts: "v2")], mode: .imported, replacing: game.id)
        XCTAssertEqual(model.updatingGameID, game.id)
        XCTAssertNotNil(model.longWork, "macOS must not slow the copy down")
        model.removeGame(game)
        try await finishImport(model)
        XCTAssertNil(model.longWork)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.games.map(\.id), [game.id], "A game being updated cannot be removed")
        XCTAssertEqual(try text(XCTUnwrap(game.importedURL), "Data/Scripts.rxdata"), "v2")

        var installer = ArchiveFixture()
        installer.add("Setup.exe", "MZ")
        let notAGame = root.appendingPathComponent("Juego.zip")
        try installer.data(.zip).write(to: notAGame)
        model.addGame(from: notAGame, mode: .imported)
        try await finishImport(model)
        XCTAssertTrue(try XCTUnwrap(model.errorMessage).contains("instalador"), model.errorMessage ?? "")

        // Several dropped at once, one of them for a console.
        model.errorMessage = nil
        let console = root.appendingPathComponent("Aventura.nds")
        try Data("x".utf8).write(to: console)
        model.addGames(from: [console, notAGame], mode: .imported)
        try await finishImport(model)
        XCTAssertTrue(try XCTUnwrap(model.errorMessage).contains("Aventura.nds: Es un juego de Nintendo DS"), model.errorMessage ?? "")
        XCTAssertEqual(model.games.map(\.id), [game.id])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix(MacGameArchiveImport.temporaryFolderPrefix) }, [])
    }

    // MARK: - Helpers

    private func writeGame(_ name: String, scripts: String) throws -> URL {
        let folder = root.appendingPathComponent("Sources/\(name)", isDirectory: true)
        try write("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=Aventura\n",
                  to: folder.appendingPathComponent("Game.ini"), modified: Date())
        try write(scripts, to: folder.appendingPathComponent("Data/Scripts.rxdata"), modified: Date())
        return folder
    }

    private func writeArchive(_ name: String, scripts: String) throws -> URL {
        var fixture = ArchiveFixture()
        fixture.add("Aventura/Game.ini", "[Game]\r\nLibrary=RGSS104E.dll\r\nScripts=Data\\Scripts.rxdata\r\nTitle=Aventura\r\n")
        fixture.add("Aventura/Data/Scripts.rxdata", scripts)
        let url = root.appendingPathComponent(name)
        try fixture.data(.zip).write(to: url)
        return url
    }

    private func write(_ text: String, to url: URL, modified: Date) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    private func text(_ folder: URL, _ path: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8)
    }

    /// Every game folder, plus whatever an import left in its working folder.
    private func importedFolders() throws -> [String] {
        let imports = try paths.importsDirectoryURL
        let staging = imports.appendingPathComponent(".staging").path
        return try FileManager.default.contentsOfDirectory(atPath: imports.path).filter { $0 != ".staging" }
            + (FileManager.default.fileExists(atPath: staging)
                ? FileManager.default.contentsOfDirectory(atPath: staging) : [])
    }

    @MainActor
    private func finishImport(_ model: LibraryViewModel) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while model.isGameImportInProgress, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(model.isGameImportInProgress, "The import did not finish in time")
    }

    private func assertFails(
        _ expected: GameUpdateError, line: UInt = #line, _ update: () async throws -> GameRecord
    ) async {
        do {
            _ = try await update()
            XCTFail("The update should have been refused", line: line)
        } catch {
            XCTAssertEqual(error as? GameUpdateError, expected, "\(error)", line: line)
        }
    }
}
