import Foundation
import PlayerCore
import XCTest
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// File fixtures only: no MetricKit subscriber, app host, engine or user data.
final class DiagnosticArchiveStoreTests: XCTestCase {
    private var roots: [URL] = []
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func tearDownWithError() throws {
        for root in roots {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try FileManager.default.removeItem(at: root)
        }
        roots.removeAll()
        try super.tearDownWithError()
    }

    func testByteQuotaDropsNewMetricWhenIncidentHoldsRemainingSpace() throws {
        let root = try makeRoot()
        let store = DiagnosticArchiveStore(directory: root, policy: policy(bytes: 13, count: 10, payload: 8))
        let incident = try store.append(Data(repeating: 0x61, count: 8), category: .diagnostic, now: now)
        let metric = try store.append(Data(repeating: 0x62, count: 6), category: .metric, now: now)
        XCTAssertTrue(incident.retained)
        XCTAssertFalse(metric.retained)
        XCTAssertEqual(metric.retention.retainedBytes, 8)
        XCTAssertEqual(metric.retention.retainedFiles, 1)
        XCTAssertEqual(metric.retention.removedFiles, 1)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(incident.filename)), Data(repeating: 0x61, count: 8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [incident.filename])
    }

    func testCountQuotaKeepsNewestIncidentsEvenWhenMetricsAreNewer() throws {
        let root = try makeRoot()
        let store = DiagnosticArchiveStore(directory: root, policy: policy(bytes: 100, count: 2))
        let first = try store.append(Data("old incident".utf8), category: .diagnostic, now: now.addingTimeInterval(-10))
        let second = try store.append(Data("new incident".utf8), category: .diagnostic, now: now.addingTimeInterval(-5))
        let metric = try store.append(Data("newest metric".utf8), category: .metric, now: now)
        XCTAssertFalse(metric.retained)
        let third = try store.append(Data("latest incident".utf8), category: .diagnostic, now: now.addingTimeInterval(1))
        XCTAssertEqual(third.retention.retainedFiles, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(first.filename).path))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)), [second.filename, third.filename])
    }

    func testExactByteQuotaAndExactPayloadLimitAreRetained() throws {
        let root = try makeRoot()
        let store = DiagnosticArchiveStore(directory: root, policy: policy(bytes: 13, count: 2, payload: 8))
        let incident = try store.append(Data(repeating: 1, count: 8), category: .diagnostic, now: now)
        let metric = try store.append(Data(repeating: 2, count: 5), category: .metric, now: now)
        XCTAssertTrue(incident.retained)
        XCTAssertTrue(metric.retained)
        XCTAssertEqual(metric.retention.retainedBytes, 13)
        XCTAssertEqual(metric.retention.retainedFiles, 2)
        XCTAssertEqual(metric.retention.removedFiles, 0)
    }

    func testOversizedPayloadIsRejectedBeforePruningExistingEvidence() throws {
        let root = try makeRoot()
        let old = try writeLegacy(root: root, category: .diagnostic, date: now.addingTimeInterval(-100), index: 1, data: Data("keep me".utf8))
        let store = DiagnosticArchiveStore(directory: root, policy: policy(bytes: 10, payload: 4, metricAge: 0, incidentAge: 0))
        XCTAssertThrowsError(try store.append(Data(repeating: 7, count: 5), category: .metric, now: now)) {
            guard case DiagnosticArchiveStore.ArchiveError.oversizedPayload(actual: 5, maximum: 4) = $0 else {
                return XCTFail("Unexpected error: \($0)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: old), Data("keep me".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [old.lastPathComponent])
    }

    func testProductionAgeBoundariesAreThirtyAndNinetyDays() throws {
        let root = try makeRoot()
        let day: TimeInterval = 86_400
        let metricBoundary = try writeLegacy(root: root, category: .metric, date: now.addingTimeInterval(-30 * day), index: 1)
        let metricExpired = try writeLegacy(root: root, category: .metric, date: now.addingTimeInterval(-30 * day - 1), index: 2)
        let incidentBoundary = try writeLegacy(root: root, category: .diagnostic, date: now.addingTimeInterval(-90 * day), index: 3)
        let incidentExpired = try writeLegacy(root: root, category: .diagnostic, date: now.addingTimeInterval(-90 * day - 1), index: 4)
        let result = try DiagnosticArchiveStore(directory: root).prune(now: now)
        XCTAssertEqual(result.removedFiles, 2)
        XCTAssertEqual(result.retainedFiles, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: metricBoundary.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: incidentBoundary.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: metricExpired.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: incidentExpired.path))
    }

    func testCategoryLifetimesCanBeConfiguredIndependently() throws {
        let root = try makeRoot()
        let metric = try writeLegacy(root: root, category: .metric, date: now.addingTimeInterval(-6), index: 1)
        let incident = try writeLegacy(root: root, category: .diagnostic, date: now.addingTimeInterval(-6), index: 2)
        let result = try DiagnosticArchiveStore(directory: root, policy: policy(metricAge: 5, incidentAge: 7)).prune(now: now)
        XCTAssertEqual(result.retainedFiles, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: metric.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: incident.path))
    }

    func testLegacyOversizeIsRemovedButUnknownNamesAndSubdirectoriesArePreserved() throws {
        let root = try makeRoot()
        let oversized = try writeLegacy(root: root, category: .diagnostic, date: now, index: 9, data: Data(repeating: 1, count: 21))
        let owned = try writeLegacy(root: root, category: .metric, date: now, index: 10, data: Data("{}".utf8))
        let names = ["settings.json", "metric-not-a-date-1.json", "metric-1800000000000-bad.json", "metric-12345678901234567-1.json", ".private.json"]
        for name in names { try Data(repeating: 2, count: 30).write(to: root.appendingPathComponent(name)) }
        let subdir = root.appendingPathComponent("diagnostic-1800000000000-99.json", isDirectory: true)
        try FileManager.default.createDirectory(at: subdir, withIntermediateDirectories: false)
        let sentinel = subdir.appendingPathComponent("sentinel")
        try Data("foreign folder".utf8).write(to: sentinel)
        let store = DiagnosticArchiveStore(directory: root, policy: policy(bytes: 20, payload: 10))
        let result = try store.prune(now: now)
        XCTAssertEqual(result.retainedBytes, 2)
        XCTAssertEqual(result.retainedFiles, 1)
        XCTAssertEqual(result.removedFiles, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oversized.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: owned.path))
        for name in names { XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(name)), Data(repeating: 2, count: 30)) }
        XCTAssertEqual(try Data(contentsOf: sentinel), Data("foreign folder".utf8))
        XCTAssertEqual(try payloads(store.exportReport(now: now)).count, 1)
    }

    func testSameTimestampAppendsNeverCollideAndLegacyNamesRemainExportable() throws {
        let root = try makeRoot()
        _ = try writeLegacy(root: root, category: .metric, date: now, index: 0)
        let store = DiagnosticArchiveStore(directory: root, policy: policy(count: 32))
        var names = Set<String>()
        for index in 0..<20 {
            let result = try store.append(Data("{\"index\":\(index)}".utf8), category: .metric, now: now)
            XCTAssertTrue(result.retained)
            XCTAssertTrue(names.insert(result.filename).inserted)
        }
        XCTAssertEqual(try payloads(store.exportReport(now: now)).count, 21)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 21)
    }

    func testExportKeepsJSONReadableAndOpaqueBytesLosslesslyBase64Encoded() throws {
        let root = try makeRoot()
        let store = DiagnosticArchiveStore(directory: root, policy: policy())
        let readable = try store.append(Data("{\"reason\":\"hang\",\"count\":3}".utf8), category: .diagnostic, now: now)
        let bytes = Data([0xff, 0x00, 0x80, 0x0a])
        let opaque = try store.append(bytes, category: .metric, now: now)
        let data = try store.exportReport(context: ["build": "synthetic"], now: now)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(report["schema"] as? Int, 1)
        XCTAssertEqual(report["context"] as? [String: String], ["build": "synthetic"])
        let entries = try payloads(data)
        let json = try XCTUnwrap(entries.first { $0["filename"] as? String == readable.filename }?["payload"] as? [String: Any])
        XCTAssertEqual(json["reason"] as? String, "hang")
        XCTAssertEqual(json["count"] as? Int, 3)
        let damaged = try XCTUnwrap(entries.first { $0["filename"] as? String == opaque.filename })
        XCTAssertEqual(damaged["encoding"] as? String, "base64")
        XCTAssertNil(damaged["payload"])
        XCTAssertEqual(Data(base64Encoded: try XCTUnwrap(damaged["payloadBase64"] as? String)), bytes)
    }

    func testFailedWriteDoesNotPruneOlderEvidence() throws {
        guard geteuid() != 0 else { throw XCTSkip("chmod fixture requires a non-root process") }
        let root = try makeRoot()
        let original = Data("preserve before failed write".utf8)
        let old = try writeLegacy(root: root, category: .diagnostic, date: now.addingTimeInterval(-100), index: 1, data: original)
        let store = DiagnosticArchiveStore(directory: root, policy: policy(metricAge: 1, incidentAge: 1))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        XCTAssertThrowsError(try store.append(Data("{}".utf8), category: .metric, now: now))
        XCTAssertEqual(try Data(contentsOf: old), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [old.lastPathComponent])
    }

    func testOwnedFilenameSymlinkIsNeverReadExportedOrRemoved() throws {
        let root = try makeRoot()
        let foreign = try makeRoot()
        let target = foreign.appendingPathComponent("evidence")
        let bytes = Data("outside sentinel".utf8)
        try bytes.write(to: target)
        let link = root.appendingPathComponent("diagnostic-1000-1.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let store = DiagnosticArchiveStore(directory: root, policy: policy(bytes: 1, metricAge: 0, incidentAge: 0))
        XCTAssertEqual(try store.prune(now: now).removedFiles, 0)
        XCTAssertTrue(try payloads(store.exportReport(now: now)).isEmpty)
        XCTAssertEqual(try Data(contentsOf: target), bytes)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path)
    }

    func testExportReadFailureThrowsAndLeavesEvidenceIntact() throws {
        guard geteuid() != 0 else { throw XCTSkip("chmod fixture requires a non-root process") }
        let root = try makeRoot()
        let original = Data("{\"incident\":true}".utf8)
        let unreadable = try writeLegacy(root: root, category: .diagnostic, date: now, index: 1, data: original)
        let store = DiagnosticArchiveStore(directory: root, policy: policy())
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadable.path) }
        XCTAssertThrowsError(try store.exportReport(now: now))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadable.path)
        XCTAssertEqual(try Data(contentsOf: unreadable), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [unreadable.lastPathComponent])
    }

    func testSymlinkDirectoryAndSymlinkAncestorRejectWithoutTouchingForeignFiles() throws {
        let root = try makeRoot()
        let foreign = try makeRoot()
        let sentinel = try writeLegacy(root: foreign, category: .diagnostic, date: now.addingTimeInterval(-100), index: 1)
        let bytes = try Data(contentsOf: sentinel)
        let link = root.appendingPathComponent("redirected", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: foreign)
        for directory in [link, link.appendingPathComponent("not-created", isDirectory: true)] {
            let store = DiagnosticArchiveStore(directory: directory, policy: policy(metricAge: 0, incidentAge: 0))
            assertUnsafe { _ = try store.prune(now: now) }
            assertUnsafe { _ = try store.exportReport(now: now) }
            assertUnsafe { _ = try store.append(Data("{}".utf8), category: .metric, now: now) }
        }
        XCTAssertEqual(try Data(contentsOf: sentinel), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: foreign.path), [sentinel.lastPathComponent])
        XCTAssertFalse(FileManager.default.fileExists(atPath: foreign.appendingPathComponent("not-created").path))
    }

    func testVerifiedOperatingSystemVarAliasRemainsUsable() throws {
        let root = try makeRoot()
        guard root.path.hasPrefix("/private/var/") else {
            throw XCTSkip("This fixture checks the macOS /var alias")
        }
        let alias = URL(fileURLWithPath: String(root.path.dropFirst("/private".count)), isDirectory: true)
        XCTAssertTrue(alias.path.hasPrefix("/var/"))
        let store = DiagnosticArchiveStore(directory: alias, policy: policy())
        let result = try store.append(Data("{\"alias\":true}".utf8), category: .diagnostic, now: now)
        XCTAssertTrue(result.retained)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(result.filename)), Data("{\"alias\":true}".utf8))
        XCTAssertEqual(try payloads(store.exportReport(now: now)).count, 1)
        XCTAssertEqual(try store.prune(now: now).retainedFiles, 1)
    }

    func testInvalidDatesAreRejectedWithoutPruningOrWriting() throws {
        let root = try makeRoot()
        let sentinel = try writeLegacy(root: root, category: .diagnostic, date: now, index: 1)
        let before = try Data(contentsOf: sentinel)
        let store = DiagnosticArchiveStore(directory: root, policy: policy())
        for interval in [Double.nan, Double.infinity, -Double.infinity] {
            let date = Date(timeIntervalSince1970: interval)
            assertInvalidDate { _ = try store.append(Data("{}".utf8), category: .metric, now: date) }
            assertInvalidDate { _ = try store.prune(now: date) }
            assertInvalidDate { _ = try store.exportReport(now: date) }
        }
        for interval in [-1.0, 1e13] {
            assertInvalidDate { _ = try store.append(Data("{}".utf8), category: .metric, now: Date(timeIntervalSince1970: interval)) }
        }
        XCTAssertEqual(try Data(contentsOf: sentinel), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [sentinel.lastPathComponent])
    }

    func testConcurrentAppendAndExportRemainValidWithinStrictQuotas() async throws {
        let root = try makeRoot()
        let date = now
        let store = DiagnosticArchiveStore(directory: root, policy: policy(bytes: 160, count: 8, payload: 40))
        let reports = try await withThrowingTaskGroup(of: Data?.self, returning: [Data].self) { group in
            for index in 0..<80 {
                group.addTask {
                    _ = try store.append(Data("{\"index\":\(index)}".utf8), category: index.isMultiple(of: 3) ? .diagnostic : .metric, now: date)
                    return index.isMultiple(of: 4) ? try store.exportReport(now: date) : nil
                }
            }
            var reports: [Data] = []
            for try await report in group { if let report { reports.append(report) } }
            return reports
        }
        XCTAssertEqual(reports.count, 20)
        for report in reports + [try store.exportReport(now: now)] {
            let entries = try payloads(report)
            XCTAssertLessThanOrEqual(entries.count, 8)
            XCTAssertLessThanOrEqual(entries.reduce(0) { $0 + ($1["bytes"] as? Int ?? 0) }, 160)
            XCTAssertEqual(Set(entries.compactMap { $0["filename"] as? String }).count, entries.count)
            for entry in entries { XCTAssertNotNil((entry["payload"] as? [String: Any])?["index"] as? Int) }
        }
        let retained = try store.prune(now: now)
        XCTAssertLessThanOrEqual(retained.retainedBytes, 160)
        XCTAssertLessThanOrEqual(retained.retainedFiles, 8)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, retained.retainedFiles)
    }

    private func makeRoot() throws -> URL {
        // /var is an OS symlink on macOS; resolve it before exercising the store's
        // intentional rejection of *fixture-created* symlink components.
        guard let canonical = realpath(FileManager.default.temporaryDirectory.path, nil) else {
            throw POSIXError(.ENOENT)
        }
        defer { free(canonical) }
        let root = URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
            .appendingPathComponent("RPGMR-DiagnosticArchive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        roots.append(root)
        return root
    }

    private func policy(bytes: Int = 65_536, count: Int = 64, payload: Int = 65_536,
                        metricAge: TimeInterval = 1_000, incidentAge: TimeInterval = 1_000) -> DiagnosticArchiveStore.Policy {
        .init(maximumBytes: bytes, maximumFiles: count, maximumPayloadBytes: payload,
              metricLifetime: metricAge, diagnosticLifetime: incidentAge)
    }

    @discardableResult
    private func writeLegacy(root: URL, category: DiagnosticArchiveStore.Category, date: Date,
                             index: Int, data: Data = Data("{}".utf8)) throws -> URL {
        let url = root.appendingPathComponent("\(category.rawValue)-\(Int64(date.timeIntervalSince1970 * 1_000))-\(index).json")
        try data.write(to: url)
        return url
    }

    private func payloads(_ data: Data) throws -> [[String: Any]] {
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(report["payloads"] as? [[String: Any]])
    }

    private func assertUnsafe(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try body(), file: file, line: line) {
            guard case DiagnosticArchiveStore.ArchiveError.unsafeDirectory = $0 else {
                return XCTFail("Unexpected error: \($0)", file: file, line: line)
            }
        }
    }

    private func assertInvalidDate(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try body(), file: file, line: line) {
            guard case DiagnosticArchiveStore.ArchiveError.invalidDate = $0 else {
                return XCTFail("Unexpected error: \($0)", file: file, line: line)
            }
        }
    }
}
