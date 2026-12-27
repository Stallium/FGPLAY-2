import CompatibilityKit
import PlayerCore
import XCTest

final class GameMakerDetectionTests: XCTestCase {
    func testGameMaker8ExecutableIsDetectedAndPreparedForTheNativeRuntime() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FGplay-GM8-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("data"), withIntermediateDirectories: true)
        let executable = root.appendingPathComponent("Fangame.exe")
        try syntheticExecutable(version: 800).write(to: executable)

        let detected = try EngineDetector.detectGame(at: root)
        XCTAssertEqual(detected.engine, .gameMaker8)
        XCTAssertEqual(detected.runtimeKind, .gm8)
        XCTAssertEqual(detected.entrypointURL?.standardizedFileURL, executable.standardizedFileURL)
        XCTAssertEqual(try GamePreparationResolver.resolve(detected: detected, rootURL: root), .gameMaker8)
        XCTAssertEqual(EngineKind.gameMaker8.displayName, "GameMaker 8")

        XCTAssertEqual(RuntimeBackend.default(for: .gameMaker8, runtimeKind: .gm8), .nativeGM8)
        XCTAssertEqual(RuntimeBackend.nativeGM8.normalized(for: .gameMaker8, runtimeKind: .gm8), .nativeGM8)
        // A stale GameMaker backend never leaks into an RPG Maker record.
        XCTAssertEqual(RuntimeBackend.nativeGM8.normalized(for: .rgssXP, runtimeKind: .rgss), .nativeMKXP)
    }

    func testRPGMakerDataStillWinsOverAGameMakerExecutable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FGplay-GM8-XP-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Data"), withIntermediateDirectories: true)
        try syntheticExecutable(version: 800).write(to: root.appendingPathComponent("Launcher.exe"))
        try Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=XP\n".utf8)
            .write(to: root.appendingPathComponent("Game.ini"))
        try Data("synthetic".utf8).write(to: root.appendingPathComponent("Data/Scripts.rxdata"))
        XCTAssertEqual(try EngineDetector.detectGame(at: root).engine, .rgssXP)
    }

    private func syntheticExecutable(version: UInt32) -> Data {
        var bytes = [UInt8](repeating: 0, count: 2_000_016)
        bytes[0] = 0x4d
        bytes[1] = 0x5a
        withUnsafeBytes(of: UInt32(1_234_321).littleEndian) { bytes.replaceSubrange(2_000_000..<2_000_004, with: $0) }
        withUnsafeBytes(of: version.littleEndian) { bytes.replaceSubrange(2_000_004..<2_000_008, with: $0) }
        return Data(bytes)
    }
}
