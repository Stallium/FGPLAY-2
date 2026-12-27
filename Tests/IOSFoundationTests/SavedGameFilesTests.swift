import XCTest
@testable import PlayerCore

/// What FGplay says about the saved game after an error has to be true.
final class SavedGameFilesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    func testTheFolderOfTheSavesIsKnownByTheNamesGamesGiveIt() {
        for name in ["Save", "SaveData", "Save Data", "Guardar", "guardado", "Partidas", "Partidas Guardadas", "Saves",
                     "Saved Games", "savegame", "Save_Files", "Sauvegardes", "Salvataggi"] {
            XCTAssertTrue(SaveFolderName.matches(name), name)
        }
        for name in ["Data", "Guardarropa", "Saveur", "Partidazo", "Graphics", "", "Save/Data"] {
            XCTAssertFalse(SaveFolderName.matches(name), name)
        }
    }

    func testAFolderWithoutSavedGamesIsEmpty() throws {
        try write("errorlog.txt", "x")
        try write("GlobalSettings.rxdata", "x")
        try write("Game.rxdata", "")
        XCTAssertTrue(SavedGameFiles(in: folder).isEmpty)
    }

    func testTheErrorLogOfAGameDoesNotCountAsAChange() throws {
        try write("Partida 1.rxdata", "partida")
        let before = SavedGameFiles(in: folder)
        try write("errorlog.txt", "error")
        let after = SavedGameFiles(in: folder)
        XCTAssertFalse(after.isEmpty)
        XCTAssertEqual(after, before)
    }

    func testAChangedOrMissingSavedGameIsNoticed() throws {
        try write("Game.rxdata", "partida")
        try write("Game1.rxdata", "otra")
        let before = SavedGameFiles(in: folder)
        try write("Game.rxdata", "part")
        XCTAssertNotEqual(SavedGameFiles(in: folder), before)
        try write("Game.rxdata", "partida")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Game1.rxdata"))
        XCTAssertNotEqual(SavedGameFiles(in: folder), before)
    }
}
