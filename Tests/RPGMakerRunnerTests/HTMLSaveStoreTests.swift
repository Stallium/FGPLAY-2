import Foundation
@testable import HTMLRuntimeKit
import XCTest

final class HTMLSaveStoreTests: XCTestCase {
    func testMVWebKeysUseTheNamesOfMVsSaveFiles() {
        let names = [
            "RPG Config": "config.rpgsave",
            "RPG Global": "global.rpgsave",
            "RPG File1": "file1.rpgsave",
            "RPG File20": "file20.rpgsave",
            "RPG File1bak": "file1.rpgsave.bak"
        ]
        for (key, fileName) in names {
            XCTAssertEqual(HTMLSaveStore.mvSaveFileName(forKey: key), fileName, key)
            XCTAssertEqual(HTMLSaveStore.mvKey(forFileName: fileName), key, fileName)
        }
        for key in ["RPG File0", "RPG File01", "RPG File", "rpg file1", "RPG File1bakbak", "RPG File-1", "Other"] {
            XCTAssertNil(HTMLSaveStore.mvSaveFileName(forKey: key), key)
        }
        for fileName in ["File1.rpgsave", "file01.rpgsave", "file1.rpgsave.bak.bak", "save1.rvdata2"] {
            XCTAssertNil(HTMLSaveStore.mvKey(forFileName: fileName), fileName)
        }
    }

    func testMZKeysUseMZsSaveFileNamesOnlyForThisGamesID() {
        let store = HTMLSaveStore(directoryURL: URL(fileURLWithPath: "/unused"), mzGameID: "87654321")
        XCTAssertEqual(store.mzSaveFileName(forKey: "rmmzsave.87654321.file1"), "file1.rmmzsave")
        XCTAssertEqual(store.mzSaveFileName(forKey: "rmmzsave.87654321.global"), "global.rmmzsave")
        XCTAssertEqual(store.mzKey(forFileName: "config.rmmzsave"), "rmmzsave.87654321.config")
        XCTAssertNil(store.mzSaveFileName(forKey: "rmmzsave.11111111.file1"))
        XCTAssertNil(store.mzSaveFileName(forKey: "rmmzsave.87654321.File1"))
        XCTAssertNil(store.mzSaveFileName(forKey: "rmmzsave.87654321.a/b"))

        let unknownGame = HTMLSaveStore(directoryURL: URL(fileURLWithPath: "/unused"), mzGameID: nil)
        XCTAssertNil(unknownGame.mzSaveFileName(forKey: "rmmzsave.87654321.file1"))
        XCTAssertNil(unknownGame.mzKey(forFileName: "file1.rmmzsave"))
    }

    func testEveryKeyRoundTripsThroughItsOwnFile() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HTMLSaveStore(directoryURL: root, mzGameID: "42")
        let longKey = String(repeating: "Ñandú/../", count: 40)
        let values: [(HTMLSaveStore.Namespace, String, String)] = [
            (.localStorage, "RPG File1", "N4IgdghgtgpiBcIBiBXA"),
            (.localStorage, "RPG Global", "[null]"),
            (.localStorage, "Yanfly.Options", "{\"x\":1}"),
            (.localStorage, "yanfly.options", "lowercase twin"),
            (.localStorage, longKey, "long"),
            (.localforage, "rmmzsave.42.file1", "zip\u{00FF}\u{0001}\u{0000}end"),
            (.localforage, "rmmzsave.7.file1", "another game's slot"),
            (.localforage, "PluginData", "__fgplay_lf__:{\"a\":1}"),
            (.nwjsAPI, "My Key", "api value")
        ]
        for (namespace, key, value) in values {
            try store.setValue(value, forKey: key, in: namespace)
        }

        let snapshot = try store.snapshot()
        for (namespace, key, value) in values {
            XCTAssertEqual(snapshot.entries(in: namespace)[key], value, key)
        }
        XCTAssertEqual(snapshot.entries.values.reduce(0) { $0 + $1.count }, values.count)
        XCTAssertFalse(snapshot.hasImportedLegacyStorage)

        // Save slots are plain files, byte for byte what the game wrote.
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("file1.rpgsave"), encoding: .utf8), "N4IgdghgtgpiBcIBiBXA")
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("file1.rmmzsave")), Data("zip\u{00FF}\u{0001}\u{0000}end".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("My%20Key.json").path))
        let generic = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("web/localStorage").path)
        XCTAssertEqual(generic.count, 3, "the two keys that differ only in case need two files")
        XCTAssertTrue(generic.allSatisfy { $0.utf8.count < 100 && !$0.hasPrefix(".") }, "\(generic)")

        try store.removeValue(forKey: "RPG File1", in: .localStorage)
        try store.removeAll(in: .localforage)
        let after = try store.snapshot()
        XCTAssertNil(after.entries(in: .localStorage)["RPG File1"])
        XCTAssertEqual(after.entries(in: .localStorage).count, 4)
        XCTAssertTrue(after.entries(in: .localforage).isEmpty)
        XCTAssertEqual(after.entries(in: .nwjsAPI), ["My Key": "api value"])
    }

    func testImportingTheSharedStorageNeverReplacesAKeyTheGameAlreadyHas() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HTMLSaveStore(directoryURL: root, mzGameID: nil)
        try store.setValue("newer", forKey: "RPG File1", in: .localStorage)

        let imported = try store.importLegacy(["RPG File1": "older", "RPG File2": "only copy"], into: .localStorage)
        XCTAssertEqual(imported, ["RPG File2"])
        XCTAssertFalse(try store.snapshot().hasImportedLegacyStorage)
        try store.markLegacyImportComplete()

        let snapshot = try store.snapshot()
        XCTAssertEqual(snapshot.entries(in: .localStorage), ["RPG File1": "newer", "RPG File2": "only copy"])
        XCTAssertTrue(snapshot.hasImportedLegacyStorage)
    }

    func testMZGameIDComesFromSystemJSONAsMZWritesIt() throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let data = root.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let system = data.appendingPathComponent("System.json")

        try Data(#"{"advanced":{"gameId":87654321}}"#.utf8).write(to: system)
        XCTAssertEqual(HTMLSaveStore.mzGameID(inGameFolder: root), "87654321")
        try Data(#"{"advanced":{"gameId":"abc"}}"#.utf8).write(to: system)
        XCTAssertEqual(HTMLSaveStore.mzGameID(inGameFolder: root), "abc")
        try Data(#"{"gameTitle":"An MV game"}"#.utf8).write(to: system)
        XCTAssertNil(HTMLSaveStore.mzGameID(inGameFolder: root))
        try FileManager.default.removeItem(at: system)
        XCTAssertNil(HTMLSaveStore.mzGameID(inGameFolder: root))
    }

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("HTMLSaveStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
