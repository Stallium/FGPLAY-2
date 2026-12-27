import CompatibilityKit
import Foundation
import XCTest
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

final class DiagnosticsRetentionTests: XCTestCase {
    func testRetentionKeepsOnlyNewestLaunchSessions() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = DiagnosticsStore(
            retentionPolicy: .init(
                maximumBytesPerGame: 1_000_000,
                maximumLaunchSessionsPerGame: 3
            ),
            directoryURL: root
        )
        let gameID = UUID()
        let launchIDs = (0..<5).map { _ in UUID() }

        for (index, launchID) in launchIDs.enumerated() {
            try await store.append(
                RuntimeDiagnostics(
                    phase: .runtime,
                    severity: .info,
                    message: "launch-\(index)",
                    source: "retention-test",
                    launchID: launchID,
                    timestamp: Date(timeIntervalSince1970: TimeInterval(1_800_000_000 + index))
                ),
                for: gameID
            )
        }

        let retained = try await store.load(for: gameID)
        XCTAssertEqual(retained.compactMap(\.launchID), Array(launchIDs.suffix(3)))
    }

    func testRetentionBoundsDiagnosticsFileSize() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let maximumBytes = 4 * 1024
        let store = DiagnosticsStore(
            retentionPolicy: .init(
                maximumBytesPerGame: maximumBytes,
                maximumLaunchSessionsPerGame: 20
            ),
            directoryURL: root
        )
        let gameID = UUID()
        let launchID = UUID()
        let payload = String(repeating: "telemetry-", count: 40)
        let diagnostics = (0..<80).map { index in
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .info,
                message: "\(index)-\(payload)",
                source: "retention-test",
                launchID: launchID,
                timestamp: Date(timeIntervalSince1970: TimeInterval(1_810_000_000 + index))
            )
        }

        try await store.appendBatch(diagnostics, for: gameID)

        let fileURL = root.appendingPathComponent("\(gameID.uuidString).ndjson")
        let fileSize = try XCTUnwrap(
            fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
        )
        XCTAssertLessThanOrEqual(fileSize, maximumBytes)
        let retainedDiagnostics = try await store.load(for: gameID)
        XCTAssertFalse(retainedDiagnostics.isEmpty)
    }

    func testSingleGiantErrorFitsFourKiBAndPreservesDiagnosticIdentity() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = boundedStore(root: root)
        let gameID = UUID()
        let original = diagnostic(message: String(repeating: "failure context ", count: 10_000))
        try await store.append(original, for: gameID)
        let data = try Data(contentsOf: ndjson(root: root, gameID: gameID))
        XCTAssertLessThanOrEqual(data.count, 4 * 1024)
        let loaded = try await store.load(for: gameID)
        let retained = try XCTUnwrap(loaded.first)
        XCTAssertEqual(loaded.count, 1)
        assertIdentity(retained, equals: original)
        XCTAssertTrue(retained.message.contains("recortado"))
        XCTAssertTrue(original.message.hasPrefix(String(retained.message.prefix(100))))
    }

    func testHugeEscapedUnicodeMessageAndSourceRemainValidSingleLineJSON() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = boundedStore(root: root)
        let gameID = UUID()
        let unit = "\"\\😀\r\n\t\u{0}\u{1f} العربية e\u{301}"
        let original = diagnostic(message: String(repeating: unit, count: 10_000),
                                  source: String(repeating: unit, count: 10_000))
        try await store.append(original, for: gameID)
        let data = try Data(contentsOf: ndjson(root: root, gameID: gameID))
        XCTAssertLessThanOrEqual(data.count, 4 * 1024)
        XCTAssertNotNil(String(data: data, encoding: .utf8))
        XCTAssertEqual(data.split(separator: 0x0A, omittingEmptySubsequences: true).count, 1)
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: data))
        let loaded = try await store.load(for: gameID)
        let retained = try XCTUnwrap(loaded.first)
        assertIdentity(retained, equals: original)
        for text in [retained.message, retained.source] {
            XCTAssertTrue(text.contains("😀"))
            XCTAssertFalse(text.contains("�"))
            XCTAssertTrue(text.contains("recortado"))
            XCTAssertFalse(text.contains("\n"))
            XCTAssertFalse(text.contains("\r"))
            XCTAssertFalse(text.contains("\t"))
            XCTAssertFalse(text.contains("\u{0}"))
        }
        let issues = try await store.readIssues(for: gameID)
        XCTAssertTrue(issues.isEmpty)
    }

    func testBoundarySizedMessagesAlwaysFitAndShortDiagnosticIsUnchanged() async throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = boundedStore(root: root)
        for size in [0, 1, 3_500, 4_095, 4_096, 4_097, 8_192] {
            let gameID = UUID()
            let original = diagnostic(message: String(repeating: "x", count: size), source: "short-source")
            try await store.append(original, for: gameID)
            let data = try Data(contentsOf: ndjson(root: root, gameID: gameID))
            XCTAssertLessThanOrEqual(data.count, 4 * 1024, "input \(size)")
            let loaded = try await store.load(for: gameID)
            let retained = try XCTUnwrap(loaded.first)
            assertIdentity(retained, equals: original)
            if size <= 1 { XCTAssertEqual(retained, original) }
        }
        let gameID = UUID()
        let short = diagnostic(message: "short \"quoted\" \\ diagnostic 😀", source: "unit test")
        try await store.append(short, for: gameID)
        let shortLoaded = try await store.load(for: gameID)
        XCTAssertEqual(shortLoaded, [short])
    }

    func testLoadMigratesLegacyIntoBoundedFileAndKeepsOnlyTwentyLaunches() async throws {
        let root = temporaryDirectory()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let gameID = UUID()
        let originals = (0..<25).map { index in
            RuntimeDiagnostics(phase: .runtime, severity: .error, message: "launch \(index)",
                               source: "migration", launchID: UUID(),
                               timestamp: Date(timeIntervalSince1970: Double(1_800_000_000 + index)))
        }
        let legacy = try writeLegacy(originals, root: root, gameID: gameID)
        let store = DiagnosticsStore(retentionPolicy: .init(maximumBytesPerGame: 100_000, maximumLaunchSessionsPerGame: 20), directoryURL: root)
        let migrated = try await store.load(for: gameID)
        XCTAssertEqual(migrated, Array(originals.suffix(20)))
        XCTAssertLessThanOrEqual(try Data(contentsOf: ndjson(root: root, gameID: gameID)).count, 100_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [ndjson(root: root, gameID: gameID).lastPathComponent])
    }

    func testLoadMigratesSingleLegacyGiantErrorWithoutLosingItsIdentity() async throws {
        let root = temporaryDirectory()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let gameID = UUID()
        let original = diagnostic(message: String(repeating: "legacy 😀 ", count: 10_000))
        let legacy = try writeLegacy([original], root: root, gameID: gameID)
        let migrated = try await boundedStore(root: root).load(for: gameID)
        XCTAssertEqual(migrated.count, 1)
        let retained = try XCTUnwrap(migrated.first)
        assertIdentity(retained, equals: original)
        XCTAssertTrue(retained.message.contains("recortado"))
        XCTAssertLessThanOrEqual(try Data(contentsOf: ndjson(root: root, gameID: gameID)).count, 4 * 1024)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
    }

    func testLoadBoundsAlreadyExistingOversizeNDJSONWithoutAnAppend() async throws {
        let root = temporaryDirectory()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let gameID = UUID()
        // Old-format row stays below the bounded-reader window, so it can be
        // decoded; this does not promise metadata recovery from arbitrary files.
        let original = diagnostic(message: String(repeating: "old row ", count: 1_000))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(original)
        data.append(0x0A)
        XCTAssertGreaterThan(data.count, 4 * 1024)
        XCTAssertLessThan(data.count, 64 * 1024)
        try data.write(to: ndjson(root: root, gameID: gameID))
        let loaded = try await boundedStore(root: root).load(for: gameID)
        let retained = try XCTUnwrap(loaded.first)
        assertIdentity(retained, equals: original)
        XCTAssertTrue(retained.message.contains("recortado"))
        XCTAssertLessThanOrEqual(try Data(contentsOf: ndjson(root: root, gameID: gameID)).count, 4 * 1024)
    }

    func testFailedMigrationPreservesLegacyAndNeverPublishesPartialNDJSON() async throws {
        guard geteuid() != 0 else { throw XCTSkip("Permission fixture requires a non-root process") }
        let root = temporaryDirectory()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        let gameID = UUID()
        let legacy = try writeLegacy([diagnostic(message: "original incident")], root: root, gameID: gameID)
        let bytes = try Data(contentsOf: legacy)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        let store = boundedStore(root: root)
        do {
            _ = try await store.load(for: gameID)
            XCTFail("Migration should fail when its staging directory cannot be written")
        } catch {
            // The failed operation must preserve the original and leave no
            // published replacement, regardless of Foundation's error wrapper.
        }
        XCTAssertEqual(try Data(contentsOf: legacy), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ndjson(root: root, gameID: gameID).path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [legacy.lastPathComponent])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let retried = try await store.load(for: gameID)
        XCTAssertEqual(retried.count, 1, "Failed migration remains retryable")
    }

    private func boundedStore(root: URL) -> DiagnosticsStore {
        DiagnosticsStore(retentionPolicy: .init(maximumBytesPerGame: 4 * 1024, maximumLaunchSessionsPerGame: 20), directoryURL: root)
    }

    private func diagnostic(message: String, source: String = "retention-test") -> RuntimeDiagnostics {
        RuntimeDiagnostics(id: UUID(), phase: .preparingLaunch, severity: .error,
                           message: message, source: source, launchID: UUID(),
                           timestamp: Date(timeIntervalSince1970: 1_800_000_020), occurrences: 23,
                           firstTimestamp: Date(timeIntervalSince1970: 1_800_000_000),
                           lastTimestamp: Date(timeIntervalSince1970: 1_800_000_020))
    }

    private func assertIdentity(_ actual: RuntimeDiagnostics, equals expected: RuntimeDiagnostics,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.id, expected.id, file: file, line: line)
        XCTAssertEqual(actual.phase, expected.phase, file: file, line: line)
        XCTAssertEqual(actual.severity, expected.severity, file: file, line: line)
        XCTAssertEqual(actual.launchID, expected.launchID, file: file, line: line)
        XCTAssertEqual(actual.timestamp, expected.timestamp, file: file, line: line)
        XCTAssertEqual(actual.firstTimestamp, expected.firstTimestamp, file: file, line: line)
        XCTAssertEqual(actual.lastTimestamp, expected.lastTimestamp, file: file, line: line)
        XCTAssertEqual(actual.occurrences, expected.occurrences, file: file, line: line)
    }

    private func ndjson(root: URL, gameID: UUID) -> URL {
        root.appendingPathComponent("\(gameID.uuidString).ndjson")
    }

    @discardableResult
    private func writeLegacy(_ diagnostics: [RuntimeDiagnostics], root: URL, gameID: UUID) throws -> URL {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let url = root.appendingPathComponent("\(gameID.uuidString).json")
        try encoder.encode(diagnostics).write(to: url)
        return url
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMakerRunner-DiagnosticsRetention-\(UUID().uuidString)", isDirectory: true)
    }
}
