import Foundation
import IOSRuntimeKit
import XCTest

final class IOSFrameIncidentRetentionTests: XCTestCase {
    func testKeepsThreeNewestReportsPerGameByModificationDateAndIsIdempotent() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try runtime(in: root)
        let second = try runtime(in: root)
        var removed: [URL] = []
        var retained: [URL] = []
        for (directory, count) in [(first, 5), (second, 4)] {
            for index in 0..<count {
                // Reverse the filename order to ensure recency uses mtime.
                let file = try report(in: directory, name: "\(9 - index)", bytes: 16, date: index)
                if index < count - 3 { removed.append(file) } else { retained.append(file) }
            }
        }

        let result = await IOSFrameIncidentRetention.shared.prune(gameDataRoot: root)
        XCTAssertEqual(result.removedReportCount, 3)
        XCTAssertEqual(result.removedBytes, 48)
        XCTAssertEqual(result.remainingReportCount, 6)
        XCTAssertEqual(result.remainingBytes, 96)
        XCTAssertTrue(result.errors.isEmpty)
        for file in removed { XCTAssertFalse(FileManager.default.fileExists(atPath: file.path)) }
        for file in retained { XCTAssertEqual(try Data(contentsOf: file).count, 16) }

        let repeated = await IOSFrameIncidentRetention.shared.prune(gameDataRoot: root)
        XCTAssertEqual(repeated.removedReportCount, 0)
        XCTAssertEqual(repeated.remainingReportCount, 6)
        XCTAssertTrue(repeated.errors.isEmpty)
    }

    func testGlobalLimitRemovesOldestWholeReportsAcrossGames() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try runtime(in: root)
        let second = try runtime(in: root)
        let size = 40 * 1024 * 1024
        let oldest = try report(in: first, name: "oldest", bytes: size, date: 0)
        let next = try report(in: second, name: "next", bytes: size, date: 1)
        let recent = try report(in: first, name: "recent", bytes: size, date: 2)
        let newest = try report(in: second, name: "newest", bytes: size, date: 3)

        let result = await IOSFrameIncidentRetention.shared.prune(gameDataRoot: root)
        XCTAssertEqual(result.removedReportCount, 2)
        XCTAssertEqual(result.removedBytes, Int64(2 * size))
        XCTAssertEqual(result.remainingBytes, Int64(2 * size))
        XCTAssertLessThanOrEqual(result.remainingBytes, IOSFrameIncidentRetention.maximumTotalBytes)
        XCTAssertTrue(result.errors.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldest.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: next.path))
        for file in [recent, newest] {
            XCTAssertEqual(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size)
        }
    }

    func testOversizedSingleReportIsRemovedRatherThanTruncated() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = try runtime(in: root)
        let size = Int(IOSFrameIncidentRetention.maximumTotalBytes) + 1
        let oversized = try report(in: directory, name: "oversized", bytes: size, date: 1)
        let result = await IOSFrameIncidentRetention.shared.prune(gameDataRoot: root)
        XCTAssertEqual(result.removedReportCount, 1)
        XCTAssertEqual(result.removedBytes, Int64(size))
        XCTAssertEqual(result.remainingBytes, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oversized.path))
        XCTAssertTrue(result.errors.isEmpty)
    }

    func testPartialsSavesLogsAndUnrelatedDirectoriesRemainUntouched() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = try runtime(in: root)
        let unrelated = root.appendingPathComponent("other-data/Runtime", isDirectory: true)
        let nested = directory.appendingPathComponent(UUID().uuidString + "/Runtime", isDirectory: true)
        for path in [unrelated, nested] {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        }
        var witnesses: [URL: Data] = [:]
        for (parent, name) in [
            (directory, "frame-incidents-open.jsonl.partial"),
            (directory, "frame-incidents-open.partial.jsonl"),
            (directory, "native-runtime.log"),
            (directory, "Game.rxdata"),
            (directory, "frame-incidents-.jsonl"),
            (root, "frame-incidents-root.jsonl"),
            (unrelated, "frame-incidents-foreign.jsonl"),
            (nested, "frame-incidents-nested.jsonl"),
        ] {
            let file = parent.appendingPathComponent(name)
            let data = Data("preserve-\(name)".utf8)
            try data.write(to: file)
            witnesses[file] = data
        }
        // A directory with an eligible-looking name is never traversed.
        let reportDirectory = directory.appendingPathComponent("frame-incidents-folder.jsonl")
        try FileManager.default.createDirectory(at: reportDirectory, withIntermediateDirectories: true)
        for index in 0..<4 { _ = try report(in: directory, name: "complete-\(index)", bytes: 8, date: index) }

        let result = await IOSFrameIncidentRetention.shared.prune(gameDataRoot: root)
        XCTAssertEqual(result.removedReportCount, 1)
        XCTAssertEqual(result.remainingReportCount, 3)
        XCTAssertTrue(result.errors.isEmpty)
        for (file, data) in witnesses { XCTAssertEqual(try Data(contentsOf: file), data) }
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: reportDirectory.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testSymlinksAtEveryTreeLevelNeverDeleteExternalReports() async throws {
        let workspace = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let root = workspace.appendingPathComponent("GameData")
        let outside = workspace.appendingPathComponent("Outside")
        for path in [root, outside] {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        }
        let externalRuntime = try runtime(in: outside)
        var external: [URL] = []
        for index in 0..<5 {
            external.append(try report(in: externalRuntime, name: "outside-\(index)", bytes: 12, date: index))
        }
        let directory = try runtime(in: root)
        let fileLink = directory.appendingPathComponent("frame-incidents-linked.jsonl")
        try FileManager.default.createSymbolicLink(at: fileLink, withDestinationURL: external[0])
        let gameLink = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: gameLink, withDestinationURL: externalRuntime.deletingLastPathComponent())
        let otherGame = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: otherGame, withIntermediateDirectories: true)
        let runtimeLink = otherGame.appendingPathComponent("Runtime")
        try FileManager.default.createSymbolicLink(at: runtimeLink, withDestinationURL: externalRuntime)

        let result = await IOSFrameIncidentRetention.shared.prune(gameDataRoot: root)
        XCTAssertEqual(result.removedReportCount, 0)
        XCTAssertEqual(result.remainingReportCount, 0)
        XCTAssertTrue(result.errors.isEmpty)
        for file in external { XCTAssertEqual(try Data(contentsOf: file).count, 12) }
        for link in [fileLink, gameLink, runtimeLink] {
            XCTAssertTrue(try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
        }
        let rootLink = workspace.appendingPathComponent("GameDataLink")
        try FileManager.default.createSymbolicLink(at: rootLink, withDestinationURL: outside)
        let rejected = await IOSFrameIncidentRetention.shared.prune(gameDataRoot: rootLink)
        XCTAssertEqual(rejected.removedReportCount, 0)
        XCTAssertFalse(rejected.errors.isEmpty)
        for file in external { XCTAssertEqual(try Data(contentsOf: file).count, 12) }
    }

    func testConcurrentPrunesCountEachRemovedReportOnce() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = try runtime(in: root)
        for index in 0..<7 { _ = try report(in: directory, name: "\(index)", bytes: 8, date: index) }
        async let first = IOSFrameIncidentRetention.shared.prune(gameDataRoot: root)
        async let second = IOSFrameIncidentRetention.shared.prune(gameDataRoot: root)
        let results = await [first, second]
        XCTAssertEqual(results.reduce(0) { $0 + $1.removedReportCount }, 4)
        XCTAssertEqual(results.reduce(Int64(0)) { $0 + $1.removedBytes }, 32)
        for result in results {
            XCTAssertEqual(result.remainingReportCount, 3)
            XCTAssertTrue(result.errors.isEmpty)
        }
    }

    func testMissingRootIsEmptyAndInvalidRootReturnsError() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let missing = await IOSFrameIncidentRetention.shared.prune(gameDataRoot: root.appendingPathComponent("Missing"))
        XCTAssertEqual(missing.remainingReportCount, 0)
        XCTAssertTrue(missing.errors.isEmpty)
        let file = root.appendingPathComponent("NotADirectory")
        try Data("preserve".utf8).write(to: file)
        let invalid = await IOSFrameIncidentRetention.shared.prune(gameDataRoot: file)
        XCTAssertEqual(invalid.removedReportCount, 0)
        XCTAssertEqual(invalid.errors.count, 1)
        XCTAssertEqual(try Data(contentsOf: file), Data("preserve".utf8))
    }

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RPGMR-FrameRetention-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func runtime(in root: URL) throws -> URL {
        let directory = root.appendingPathComponent(UUID().uuidString).appendingPathComponent("Runtime")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func report(in directory: URL, name: String, bytes: Int, date: Int) throws -> URL {
        let file = directory.appendingPathComponent("frame-incidents-\(name).jsonl")
        // Sparse files exercise the 100 MiB policy without large test allocations.
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data()))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(bytes))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(1_800_000_000 + date))], ofItemAtPath: file.path)
        return file
    }
}
