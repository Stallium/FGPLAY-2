import Foundation
import IOSRuntimeKit
import PlayerCore
import XCTest

/// GameMaker 8 games are recognized from the bounded header of their Windows
/// executable and prepared for FGplay's native GameMaker runtime.
@MainActor
final class IOSGameMakerImportTests: XCTestCase {
    func testGameMaker8FolderImportsWithAutomaticPreparationAndRelaunches() async throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Synthetic GameMaker Game")
        try makeGameMaker8(source, executable: "Synthetic Game.exe")
        // Helper tools inside data/ must never be chosen as the game.
        try makeGameMaker8(source.appendingPathComponent("data/tools"), executable: "Tool.exe")
        let readme = source.appendingPathComponent("Leeme.txt")
        try Data("sentinel".utf8).write(to: readme)

        let detected = try EngineDetector.detectGame(in: source)
        XCTAssertEqual(detected.engine, .gameMaker8)
        XCTAssertEqual(detected.runtimeKind, .gm8)
        XCTAssertEqual(detected.entrypointURL?.lastPathComponent, "Synthetic Game.exe")

        let imported = root.appendingPathComponent("ImportedGames")
        let library = makeLibrary(imported, sandbox: root)
        let game = try await library.importGame(from: source)
        XCTAssertEqual(game.engine, .gameMaker8)
        XCTAssertEqual(game.profile, .gameMaker8)
        XCTAssertTrue(game.profile.isGameMaker8)
        XCTAssertNotNil(game.preparationRecord, "Import must record the automatic preparation")
        XCTAssertEqual(game.preparationRecord?.recipeIdentifier, GameRuntimeRecipe.gameMaker8.identifier)
        XCTAssertEqual(try Data(contentsOf: game.gameDirectoryURL.appendingPathComponent("Leeme.txt")), Data("sentinel".utf8))

        let reloaded = makeLibrary(imported, sandbox: root)
        await reloaded.refresh()
        XCTAssertTrue(reloaded.scanIssues.isEmpty, "\(reloaded.scanIssues)")
        XCTAssertEqual(reloaded.games.first?.id, game.id)
        XCTAssertEqual(reloaded.games.first?.profile, .gameMaker8)
        XCTAssertEqual(reloaded.games.first?.engine, .gameMaker8)
    }

    func testOtherGameMakerVersionsAreNotPlayedAsGameMaker8() throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        try makeGameMaker8(root, executable: "Game.exe", version: 810)
        XCTAssertNil(GameMakerExecutable.playableExecutable(in: root))
        XCTAssertThrowsError(try EngineDetector.detectGame(at: root))
        // A truncated file never reaches the header.
        let short = root.appendingPathComponent("Short.exe")
        try Data([0x4d, 0x5a] + [UInt8](repeating: 0, count: 1024)).write(to: short)
        XCTAssertFalse(GameMakerExecutable.gameMaker80Header(at: short))
    }

    func testGameMakerRecipeRoundTripsAndNeedsNoRubyEngine() throws {
        let recipe = try XCTUnwrap(GameRuntimeRecipe(rawValue: "gamemaker8_classic_v1"))
        XCTAssertEqual(recipe, .gameMaker8)
        XCTAssertTrue(recipe.isGameMaker8)
        XCTAssertEqual(recipe.runtimeKind, .gm8)
        XCTAssertTrue(recipe.requiredIOSNativeCapabilities.isEmpty)
        XCTAssertEqual(recipe.cloudSaveIdentifier(gameTitle: "Proyecto Reloaded"), "auto:proyectoreloaded")
        let encoded = try JSONEncoder().encode(recipe)
        XCTAssertEqual(try JSONDecoder().decode(GameRuntimeRecipe.self, from: encoded), .gameMaker8)
        XCTAssertFalse(GameRuntimeRecipe(genericXP: .ruby18).isGameMaker8)
    }

    func testGameMakerControlsUseZAndXInsteadOfEnterAndEscape() {
        for variant in IOSControlLayoutVariant.allCases {
            let layout = IOSControlLayout.preset(for: .gameMaker8, variant: variant)
            let keys = Dictionary(layout.elements.compactMap { element in
                element.key.map { (element.label, $0) }
            }, uniquingKeysWith: { first, _ in first })
            XCTAssertEqual(keys["OK"], .z, variant.rawValue)
            XCTAssertEqual(keys["Atrás"], .x, variant.rawValue)
            XCTAssertEqual(keys["Enter"], .returnKey, variant.rawValue)
            XCTAssertEqual(keys["Espacio"], .space, variant.rawValue)
            XCTAssertFalse(layout.elements.contains { $0.key == .escape },
                           "Escape often quits GameMaker games; it is not on screen")
        }
        let rgss = IOSControlLayout.preset(for: GameRuntimeRecipe(genericXP: .ruby18), variant: .phoneLandscape)
        XCTAssertTrue(rgss.elements.contains { $0.label == "OK" && $0.key == .returnKey })
    }

    func testControllersSendGameMakerKeysAndOpenTheMenuWithStart() {
        let gm8 = EngineKind.gameMaker8
        XCTAssertEqual(IOSGameControllerManager.key(for: .rgssC, engine: gm8), .z)
        XCTAssertEqual(IOSGameControllerManager.key(for: .rgssB, engine: gm8), .x)
        XCTAssertEqual(IOSGameControllerManager.key(for: .rgssZ, engine: gm8), .returnKey)
        XCTAssertEqual(IOSGameControllerManager.key(for: .rgssY, engine: gm8), .space)
        XCTAssertEqual(IOSGameControllerManager.key(for: .up, engine: gm8), .up)
        for action in GameInputAction.actions(for: gm8) {
            XCTAssertNotEqual(IOSGameControllerManager.key(for: action, engine: gm8), .escape, action.rawValue)
        }
        // RPG Maker keeps its own mapping.
        XCTAssertEqual(IOSGameControllerManager.key(for: .rgssB, engine: .rgssXP), .escape)
        XCTAssertEqual(IOSGameControllerManager.actionTitle(.rgssC, engine: gm8), "Aceptar (Z)")

        let profile = ControllerProfile.default(for: gm8)
        XCTAssertEqual(profile.sources(for: .action(.rgssZ)), [.button(index: 6)], "Start/Menu opens the menu")
        XCTAssertTrue(profile.missingEssentialActions(for: gm8).isEmpty)
        XCTAssertEqual(ControllerProfile.default(for: .rgssXP).sources(for: .action(.rgssZ)), [.button(index: 5)])
    }

    private func sandbox() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("RPGMR-GM8-\(UUID())", isDirectory: true)
    }

    private func makeLibrary(_ imported: URL, sandbox: URL) -> IOSImportedGameLibrary {
        IOSImportedGameLibrary(importedGamesRootURL: imported, artworkStorageRootURL: sandbox.appendingPathComponent("Artwork"),
            environment: [:], gameStorageDocumentsURL: sandbox.appendingPathComponent("Documents"),
            gameStorageApplicationSupportURL: sandbox.appendingPathComponent("Support"))
    }

    /// A synthetic executable carrying only the GameMaker 8 header FGplay checks.
    private func makeGameMaker8(_ root: URL, executable: String, version: UInt32 = 800) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("data/text"), withIntermediateDirectories: true)
        var bytes = [UInt8](repeating: 0, count: 2_000_016)
        bytes[0] = 0x4d
        bytes[1] = 0x5a
        withUnsafeBytes(of: UInt32(1_234_321).littleEndian) { bytes.replaceSubrange(2_000_000..<2_000_004, with: $0) }
        withUnsafeBytes(of: version.littleEndian) { bytes.replaceSubrange(2_000_004..<2_000_008, with: $0) }
        try Data(bytes).write(to: root.appendingPathComponent(executable))
        try Data("es Español\r\n".utf8).write(to: root.appendingPathComponent("data/text/lan.txt"))
    }
}
