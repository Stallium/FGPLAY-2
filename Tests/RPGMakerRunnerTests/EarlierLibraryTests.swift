import XCTest
@testable import CompatibilityKit
@testable import FGplay
@testable import PlayerCore

/// Games and saves copied from the data folder of another FGplay.
@MainActor
final class EarlierLibraryTests: XCTestCase {
    private var directory: URL!
    private var earlier: AppPaths!
    private var paths: AppPaths!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fgplay-earlier-\(UUID().uuidString)", isDirectory: true)
        earlier = try AppPaths(applicationSupportRoot: directory.appendingPathComponent("Antes/FGplay2"))
        paths = try AppPaths(applicationSupportRoot: directory.appendingPathComponent("Tienda/FGplay2"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testBringsGamesSavesAndSettingsAndLeavesTheOtherFolderAlone() async throws {
        let imported = try await earlierGame("Faro", mode: .imported)
        let linked = try await earlierGame("Puerto", mode: .external)
        try write("global", to: "RTP/Standard/Graphics/uno.png")
        let before = try contents(of: earlier.rootURL)

        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        // Either the folder itself or the one around it.
        let result = try await coordinator.copyLibrary(from: earlier.rootURL.deletingLastPathComponent())
        XCTAssertEqual(result.added, ["Faro"])
        XCTAssertEqual(result.linked, ["Puerto"])
        XCTAssertEqual(result.failed, [])
        XCTAssertEqual(try contents(of: earlier.rootURL), before)

        let games = try await coordinator.loadGames()
        XCTAssertEqual(games.map(\.id), [imported.id])
        let game = try XCTUnwrap(games.first)
        XCTAssertEqual(game.importedURL?.standardizedFileURL.path,
                       paths.rootURL.appendingPathComponent("ImportedGames/\(imported.id.uuidString)").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(game.importedURL).appendingPathComponent("Game.ini").path))
        if let icon = game.iconURL { XCTAssertTrue(icon.path.hasPrefix(paths.rootURL.path), icon.path) }
        XCTAssertEqual(try read("Saves/\(imported.id.uuidString)/Save1.rvdata2"), "partida de Faro")
        XCTAssertEqual(try read("Settings/Games/\(imported.id.uuidString).json"), "{}")
        XCTAssertEqual(try read("RTP/Standard/Graphics/uno.png"), "global")
        let left = try FileManager.default.subpathsOfDirectory(atPath: paths.rootURL.path)
        XCTAssertFalse(left.contains { $0.contains(".copia-") })

        // The linked game, added again, goes on with its saves.
        let again = try await coordinator.addGame(from: try XCTUnwrap(linked.sourceURL), mode: .external)
        XCTAssertEqual(again.id, linked.id)
        XCTAssertEqual(try read("Saves/\(again.id.uuidString)/Save1.rvdata2"), "partida de Puerto")
    }

    /// The way the button goes: through the model the app creates.
    func testTheAppBringsTheGamesAndShowsThem() async throws {
        let game = try await earlierGame("Faro", mode: .imported)
        let paths = try XCTUnwrap(paths)
        let model = LibraryViewModel(coordinatorFactory: { try GameLibraryCoordinator(appPaths: paths) })
        let result = try await model.copyLibrary(from: earlier.rootURL) { _ in }
        XCTAssertEqual(result.added, ["Faro"])
        XCTAssertEqual(model.games.map(\.id), [game.id])
    }

    func testCopyingAgainChangesNothingThatIsAlreadyHere() async throws {
        let game = try await earlierGame("Faro", mode: .imported)
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        _ = try await coordinator.copyLibrary(from: earlier.rootURL)
        let save = "Saves/\(game.id.uuidString)/Save1.rvdata2"
        try Data("partida nueva".utf8).write(to: paths.rootURL.appendingPathComponent(save))

        let result = try await coordinator.copyLibrary(from: earlier.rootURL)
        XCTAssertEqual(result.alreadyHere, ["Faro"])
        XCTAssertEqual(result.added, [])
        XCTAssertEqual(try read(save), "partida nueva")
        let count = try await coordinator.loadCachedGames().count
        XCTAssertEqual(count, 1)
    }

    func testRefusesAFolderWithoutALibraryAndItsOwn() async throws {
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        try Data("[]".utf8).write(to: paths.libraryFileURL)
        for folder in [directory!, paths.rootURL] {
            do {
                _ = try await coordinator.copyLibrary(from: folder)
                XCTFail("\(folder.path) is not another library")
            } catch { XCTAssertTrue(error is EarlierLibraryError, "\(error)") }
        }
    }

    func testTellsWhatCameAndWhatHasToBeLinkedAgain() {
        var result = CopiedLibrary()
        XCTAssertEqual(MacEarlierLibraryPage.summary(of: result), ["Esa biblioteca no tiene juegos."])
        result.alreadyHere = ["Molino"]
        XCTAssertEqual(
            MacEarlierLibraryPage.summary(of: result),
            ["No había juegos nuevos que copiar: los de esa biblioteca ya están aquí."]
        )
        result.added = ["Faro", "Isla"]
        result.linked = ["Puerto", "Sendero"]
        let lines = MacEarlierLibraryPage.summary(of: result)
        XCTAssertEqual(lines.first, "He traído 2 juegos, con sus partidas.")
        XCTAssertTrue(try XCTUnwrap(lines.last).hasSuffix("Puerto y Sendero."))
        XCTAssertFalse(MacEarlierLibrary.isOffered, "Only the App Store build has a library of its own")
        XCTAssertTrue(MacEarlierLibrary.folder.path.hasSuffix("/Library/Application Support/FGplay2"))
    }

    // MARK: - Support

    /// A small VX Ace game in the other library, with a save and settings.
    private func earlierGame(_ title: String, mode: GameSourceMode) async throws -> GameRecord {
        let folder = directory.appendingPathComponent("Juegos/\(title)", isDirectory: true)
        let files = ["Game.ini": "[Game]\nLibrary=System\\RGSS301.dll\nScripts=Data\\Scripts.rvdata2\nTitle=\(title)\n",
                     "Data/Scripts.rvdata2": "\(title)", "Game.exe": "MZ"]
        for (name, text) in files {
            let url = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let record = try await GameLibraryCoordinator(appPaths: earlier).addGame(from: folder, mode: mode)
        try write("partida de \(title)", to: "Saves/\(record.id.uuidString)/Save1.rvdata2")
        try write("{}", to: "Settings/Games/\(record.id.uuidString).json")
        return record
    }

    private func write(_ text: String, to path: String) throws {
        let url = earlier.rootURL.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ path: String) throws -> String {
        String(decoding: try Data(contentsOf: paths.rootURL.appendingPathComponent(path)), as: UTF8.self)
    }

    private func contents(of folder: URL) throws -> [String: Data] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path).reduce(into: [:]) { files, path in
            files[path] = (try? Data(contentsOf: folder.appendingPathComponent(path))) ?? Data()
        }
    }
}
