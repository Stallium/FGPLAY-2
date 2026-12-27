@testable import PlayerCore
import XCTest

final class GameUpdateFilesTests: XCTestCase {
    private var workspace: URL!
    private var installed: URL { workspace.appendingPathComponent("instalado", isDirectory: true) }
    private var updated: URL { workspace.appendingPathComponent("nuevo", isDirectory: true) }
    private let imported = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplay-Update-\(UUID().uuidString)", isDirectory: true)
        for root in [installed, updated] {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workspace)
    }

    /// Writes a file dated before or after the import.
    private func write(_ text: String, _ path: String, in root: URL, byGame: Bool = false) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: imported.addingTimeInterval(byGame ? 3_600 : -60)], ofItemAtPath: url.path)
    }

    private func read(_ path: String) -> String? {
        try? String(contentsOf: updated.appendingPathComponent(path), encoding: .utf8)
    }

    func testGameMakerSavesNextToTheProgramSurviveAnUpdate() throws {
        try write("v1", "Juego.exe", in: installed)
        try write("partida", "save1.sav", in: installed, byGame: true)
        try write("ajustes del jugador", "options.ini", in: installed, byGame: true)
        try write("viejo", "data/mapa.txt", in: installed)
        try write("de la primera version", "Slots/slot.dat", in: installed)
        try write("v2", "Juego v2.exe", in: updated)
        try write("de fábrica", "Options.ini", in: updated)
        try write("nuevo", "data/mapa.txt", in: updated)
        try write("", "slots/leeme.txt", in: updated)

        let kept = try GameUpdateFiles.carryOver(
            from: installed, to: updated, engine: .gameMaker8, importedAt: imported)

        XCTAssertEqual(kept, ["Options.ini", "save1.sav", "slots/slot.dat"])
        XCTAssertEqual(read("save1.sav"), "partida")
        XCTAssertEqual(read("Options.ini"), "ajustes del jugador")
        XCTAssertEqual(read("data/mapa.txt"), "nuevo")
        XCTAssertNil(read("Juego.exe"), "The old program would be picked instead of the new one")
    }

    func testRPGMakerKeepsWhatTheGameWroteAndNothingElse() throws {
        try write("v1", "Data/Scripts.rvdata2", in: installed)
        try write("tocado", "Data/Map001.rvdata2", in: installed, byGame: true)
        try write("mapa retirado", "Data/Map999.rvdata2", in: installed)
        try write("partida", "Save01.rvdata2", in: installed, byGame: true)
        try write("ajustes", "Config/ajustes.txt", in: installed, byGame: true)
        try write("partida traída del PC", "Saves/Aventura.rvdata2", in: installed)
        try write("contenido viejo", "Extras/Mundo.rvdata2", in: installed)
        try write("partida traída del PC", "Guardar/Ranura 1.rvdata2", in: installed)
        try write("partida del autor", "Guardar/Ranura 1.rvdata2", in: updated)
        try write("v2", "Data/Scripts.rvdata2", in: updated)
        try write("v2", "Data/Map001.rvdata2", in: updated)
        try write("partida del autor", "Saves/Aventura.rvdata2", in: updated)
        try write("contenido nuevo", "Extras/Mundo.rvdata2", in: updated)
        try write("partida del autor", "Save01.rvdata2", in: updated)

        let kept = try GameUpdateFiles.carryOver(
            from: installed, to: updated, engine: .rgssVXAce, importedAt: imported)

        XCTAssertEqual(
            kept, ["Config/ajustes.txt", "Guardar/Ranura 1.rvdata2", "Save01.rvdata2", "Saves/Aventura.rvdata2"])
        XCTAssertEqual(read("Save01.rvdata2"), "partida")
        XCTAssertEqual(read("Saves/Aventura.rvdata2"), "partida traída del PC")
        XCTAssertEqual(read("Extras/Mundo.rvdata2"), "contenido nuevo")
        XCTAssertEqual(read("Data/Map001.rvdata2"), "v2", "The game's own data belongs to the new version")
        XCTAssertNil(read("Data/Map999.rvdata2"), "What the new version drops stays dropped")
    }

    func testWhatAnUpdateKeptIsKeptAgainByTheNextOne() throws {
        try write("partida", "Save01.rvdata2", in: installed, byGame: true)
        try write("ajustes", "Config/ajustes.txt", in: installed, byGame: true)
        try write("v2", "Data/Scripts.rvdata2", in: updated)
        try GameUpdateFiles.carryOver(from: installed, to: updated, engine: .rgssVXAce, importedAt: imported)

        let third = workspace.appendingPathComponent("tercera", isDirectory: true)
        try write("v3", "Data/Scripts.rvdata2", in: third)
        let kept = try GameUpdateFiles.carryOver(
            from: updated, to: third, engine: .rgssVXAce, importedAt: imported.addingTimeInterval(86_400))

        XCTAssertEqual(kept, ["Config/ajustes.txt", "Save01.rvdata2"])
        let values = try third.appendingPathComponent("Save01.rvdata2")
            .resourceValues(forKeys: [.contentModificationDateKey])
        XCTAssertEqual(values.contentModificationDate, imported.addingTimeInterval(3_600), "Games sort saves by date")
    }

    func testLinksAreNotFollowed() throws {
        let outside = workspace.appendingPathComponent("fuera.txt")
        try Data("secreto".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: installed.appendingPathComponent("enlace.sav"), withDestinationURL: outside)
        XCTAssertEqual(
            try GameUpdateFiles.carryOver(from: installed, to: updated, engine: .gameMaker8, importedAt: nil), [])
    }

    func testRecognisesPatches() {
        typealias Signature = GameContentIdentity.InventorySignature
        let game = Signature(fileCount: 3_000, totalBytes: 800_000_000)
        XCTAssertTrue(GameUpdateFiles.looksLikePatch(
            installed: game, updated: Signature(fileCount: 40, totalBytes: 9_000_000)))
        XCTAssertFalse(GameUpdateFiles.looksLikePatch(
            installed: game, updated: Signature(fileCount: 2_900, totalBytes: 780_000_000)))
        XCTAssertFalse(GameUpdateFiles.looksLikePatch(
            installed: game, updated: Signature(fileCount: 5_000, totalBytes: 1_200_000_000)))
    }
}
