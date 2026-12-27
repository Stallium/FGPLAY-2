import CompatibilityKit
import Foundation
import PlayerCore
@testable import RGSSRuntimeKit
import XCTest

final class DiagnosticsStoreTests: XCTestCase {
    @MainActor
    func testRuntimeStreamParserPreservesSplitLinesUTF8AndEOFTail() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )

        session.appendStreamData(Data("first-line\nPok".utf8), source: "mkxp-z.stdout")
        session.appendStreamData(Data([0xC3]), source: "mkxp-z.stdout")
        session.appendStreamData(Data([0xA9]) + Data("mon\npartial-tail".utf8), source: "mkxp-z.stdout")
        session.appendStreamData(Data(), source: "mkxp-z.stdout")
        try await Task.sleep(nanoseconds: 350_000_000)

        let messages = session.diagnostics.map(\.message)
        XCTAssertTrue(messages.contains("first-line"))
        XCTAssertTrue(messages.contains("Pokémon"))
        XCTAssertTrue(messages.contains("partial-tail"))
        XCTAssertFalse(messages.contains(where: { $0.contains("�") }))
    }

    @MainActor
    func testRuntimeStreamParserClassifiesSplitDropMarkerAsFatal() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )

        session.appendStreamData(Data("[[MKXPZ_TELEMETRY_".utf8), source: "mkxp-z.stdout")
        session.appendStreamData(
            Data("DROPPED]] telemetry_dropped=1 telemetry_seq=7\n".utf8),
            source: "mkxp-z.stdout"
        )
        try await Task.sleep(nanoseconds: 350_000_000)

        let diagnostic = try XCTUnwrap(session.diagnostics.first(where: { $0.source == "telemetry_dropped" }))
        XCTAssertEqual(diagnostic.severity, .error)
        XCTAssertEqual(session.logSummary.errorEvents, 1)
    }

    @MainActor
    func testRuntimeStreamParserBoundsUnterminatedRemainder() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )

        session.appendStreamData(Data(repeating: 0x78, count: 64 * 1024 + 1), source: "mkxp-z.stdout")
        try await Task.sleep(nanoseconds: 350_000_000)

        let diagnostic = try XCTUnwrap(session.diagnostics.first(where: { $0.source == "runtime_stream_remainder_overflow" }))
        XCTAssertEqual(diagnostic.severity, .error)
        XCTAssertTrue(diagnostic.message.contains("limit_bytes=65536"))
    }

    @MainActor
    func testStructuredStartupMilestoneIgnoresTelemetrySequenceSuffix() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )

        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] scripts_bootstrap_started producer_mono_us=1000000 telemetry_seq=1\n" +
                "[[MKXPZ_TELEMETRY_END]] telemetry_dropped=0 telemetry_seq=1",
            source: "mkxp-z.stdout"
        )
        try await Task.sleep(nanoseconds: 350_000_000)

        XCTAssertTrue(session.logSummary.reachedStartupMilestones.contains(.scriptsBootstrapStarted))
        XCTAssertFalse(session.diagnostics.contains(where: { $0.source == "telemetry_sequence_integrity" }))
    }

    @MainActor
    func testRuntimeStreamConsumerPreservesManyInterleavedChunksBeforeEOF() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )
        session.beginRuntimeStreamConsumption()

        for index in 0..<100 {
            session.yieldRuntimeStreamData(Data("stdout-\(index)".utf8), source: "mkxp-z.stdout")
            session.yieldRuntimeStreamData(Data("stderr-\(index)".utf8), source: "mkxp-z.stderr", severity: .warning)
            session.yieldRuntimeStreamData(Data("\n".utf8), source: "mkxp-z.stdout")
            session.yieldRuntimeStreamData(Data("\n".utf8), source: "mkxp-z.stderr", severity: .warning)
        }
        session.yieldRuntimeStreamData(Data(), source: "mkxp-z.stdout")
        session.yieldRuntimeStreamData(Data(), source: "mkxp-z.stderr", severity: .warning)
        await session.finishRuntimeStreamConsumption()
        try await Task.sleep(nanoseconds: 350_000_000)

        let stdoutMessages = session.diagnostics.map(\.message).filter { $0.hasPrefix("stdout-") }
        let stderrMessages = session.diagnostics.map(\.message).filter { $0.hasPrefix("stderr-") }
        XCTAssertEqual(stdoutMessages, (0..<100).map { "stdout-\($0)" })
        XCTAssertEqual(stderrMessages, (0..<100).map { "stderr-\($0)" })
        XCTAssertFalse(session.diagnostics.contains(where: { $0.source == "runtime_stream_eof_timeout" }))
    }

    @MainActor
    func testTelemetrySequenceGapIsFatalAndCleanEndIsAccepted() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let validSession = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )
        validSession.consumeRuntimeOutput(
            "event=one producer_mono_us=1000000 telemetry_seq=1\n" +
                "event=two producer_mono_us=1000001 telemetry_seq=2\n" +
                "[[MKXPZ_TELEMETRY_END]] telemetry_dropped=0 telemetry_seq=2",
            source: "mkxp-z.stdout"
        )

        let invalidSession = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )
        invalidSession.consumeRuntimeOutput(
            "event=one producer_mono_us=1000000 telemetry_seq=1\n" +
                "event=three producer_mono_us=1000001 telemetry_seq=3\n" +
                "[[MKXPZ_TELEMETRY_END]] telemetry_dropped=0 telemetry_seq=3",
            source: "mkxp-z.stdout"
        )
        try await Task.sleep(nanoseconds: 350_000_000)

        XCTAssertFalse(validSession.diagnostics.contains(where: { $0.source == "telemetry_sequence_integrity" }))
        XCTAssertTrue(validSession.diagnostics.contains(where: { $0.source == "telemetry_end" }))
        let failure = try XCTUnwrap(
            invalidSession.diagnostics.first(where: { $0.source == "telemetry_sequence_integrity" })
        )
        XCTAssertEqual(failure.severity, .error)
        XCTAssertTrue(failure.message.contains("expected=2 actual=3"))
    }

    @MainActor
    func testTelemetryEnvelopeUsesAuthoritativeSuffixAfterSpoofedPayloadFields() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )

        session.consumeRuntimeOutput(
            "[[RPGMR_TELEMETRY_RESERVED_FIELDS]] payload_producer_clock_us=1 " +
                "payload_transport_sequence=1 producer_mono_us = 2 telemetry_seq = 2 " +
                "producer_mono_us=1000000 telemetry_seq=1\n" +
                "event=two producer_mono_us=1000001 telemetry_seq=2\n" +
                "[[MKXPZ_TELEMETRY_END]] telemetry_dropped=0 telemetry_seq=2",
            source: "mkxp-z.stdout"
        )
        try await Task.sleep(nanoseconds: 350_000_000)

        XCTAssertFalse(session.diagnostics.contains(where: { $0.source == "telemetry_sequence_integrity" }))
        XCTAssertTrue(session.diagnostics.contains(where: { $0.source == "telemetry_end" }))
    }

    @MainActor
    func testTelemetryEnvelopeMissingFromStdoutIsFatal() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )

        session.consumeRuntimeOutput(
            "event=missing-envelope\n" +
                "event=malformed producer_mono_us = 1000000 telemetry_seq = 1",
            source: "mkxp-z.stdout"
        )
        try await Task.sleep(nanoseconds: 350_000_000)

        let failures = session.diagnostics.filter { $0.source == "telemetry_sequence_integrity" }
        XCTAssertEqual(failures.reduce(0) { $0 + $1.occurrences }, 2)
        XCTAssertTrue(failures.allSatisfy { $0.severity == .error })
        XCTAssertTrue(failures.allSatisfy { $0.message.contains("telemetry_envelope_missing") })
    }

    @MainActor
    func testTelemetryEndWithDroppedRecordsIsFatal() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )

        session.consumeRuntimeOutput(
            "event=one producer_mono_us=1000000 telemetry_seq=1\n" +
                "[[MKXPZ_TELEMETRY_END]] telemetry_dropped=4 telemetry_seq=1",
            source: "mkxp-z.stdout"
        )
        try await Task.sleep(nanoseconds: 350_000_000)

        let failure = try XCTUnwrap(session.diagnostics.first(where: { $0.source == "telemetry_dropped" }))
        XCTAssertEqual(failure.severity, .error)
        XCTAssertTrue(failure.message.contains("telemetry_dropped=4"))
    }

    func testAppendBatchAggregatesConsecutiveDiagnosticsAndProducesSummary() async throws {
        let gameID = UUID()
        try removeDiagnosticsArtifacts(for: gameID)
        defer { try? removeDiagnosticsArtifacts(for: gameID) }

        let store = DiagnosticsStore()
        let launchID = UUID()
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let repeatedOne = RuntimeDiagnostics(
            phase: .runtime,
            severity: .warning,
            message: "183:Sombras:75: warning: Object#id will be deprecated; use Object#object_id",
            source: "mkxp-z.stderr",
            launchID: launchID,
            timestamp: baseDate
        )
        let repeatedTwo = RuntimeDiagnostics(
            phase: .runtime,
            severity: .warning,
            message: "183:Sombras:75: warning: Object#id will be deprecated; use Object#object_id",
            source: "mkxp-z.stderr",
            launchID: launchID,
            timestamp: baseDate.addingTimeInterval(1)
        )
        let error = RuntimeDiagnostics(
            phase: .runtime,
            severity: .error,
            message: "No se ha podido abrir el archivo Graphics/Characters/Hero",
            source: "mkxp-z.stderr",
            launchID: launchID,
            timestamp: baseDate.addingTimeInterval(2)
        )

        try await store.appendBatch([repeatedOne, repeatedTwo, error], for: gameID)

        let diagnostics = try await store.load(for: gameID)
        XCTAssertEqual(diagnostics.count, 2)
        XCTAssertEqual(diagnostics[0].occurrences, 2)
        XCTAssertEqual(diagnostics[0].message, repeatedOne.message)
        XCTAssertEqual(diagnostics[0].firstTimestamp, baseDate)
        XCTAssertEqual(diagnostics[0].lastTimestamp, baseDate.addingTimeInterval(1))
        XCTAssertEqual(diagnostics[1].occurrences, 1)

        let tail = try await store.tail(for: gameID, limit: 1)
        XCTAssertEqual(tail.count, 1)
        XCTAssertEqual(tail[0].message, error.message)

        let summary = try await store.summary(for: gameID)
        XCTAssertEqual(summary.totalEvents, 3)
        XCTAssertEqual(summary.warningEvents, 2)
        XCTAssertEqual(summary.errorEvents, 1)
        XCTAssertEqual(summary.launchID, launchID)
        XCTAssertEqual(summary.lastTimestamp, baseDate.addingTimeInterval(2))
        XCTAssertEqual(summary.topMessages.first?.message, repeatedOne.message)
        XCTAssertEqual(summary.topMessages.first?.occurrences, 2)
    }

    func testTailReadsRequestedSuffixWithoutLoadingEarlierDiagnostics() async throws {
        let gameID = UUID()
        try removeDiagnosticsArtifacts(for: gameID)
        defer { try? removeDiagnosticsArtifacts(for: gameID) }

        let store = DiagnosticsStore()
        let launchID = UUID()
        let baseDate = Date(timeIntervalSince1970: 1_700_000_500)
        let diagnostics = (0..<600).map { index in
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .info,
                message: "diagnostic-\(index)",
                source: "mkxp-z.stdout",
                launchID: launchID,
                timestamp: baseDate.addingTimeInterval(TimeInterval(index))
            )
        }

        try await store.appendBatch(diagnostics, for: gameID)

        let tail = try await store.tail(for: gameID, limit: 5)
        XCTAssertEqual(tail.map(\.message), [
            "diagnostic-595",
            "diagnostic-596",
            "diagnostic-597",
            "diagnostic-598",
            "diagnostic-599"
        ])
    }

    func testSummaryCoalescesFrameIndexedTelemetryMessages() async throws {
        let gameID = UUID()
        try removeDiagnosticsArtifacts(for: gameID)
        defer { try? removeDiagnosticsArtifacts(for: gameID) }

        let store = DiagnosticsStore()
        let launchID = UUID()
        let baseDate = Date(timeIntervalSince1970: 1_700_001_000)

        try await store.appendBatch([
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .info,
                message: "RGSS Ruby telemetry: raw_snapshot_frame=101 button=C codes=0xd pressed=0",
                source: "raw_snapshot_frame",
                launchID: launchID,
                timestamp: baseDate
            ),
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .info,
                message: "RGSS Ruby telemetry: raw_snapshot_frame=102 button=C codes=0xd pressed=0",
                source: "raw_snapshot_frame",
                launchID: launchID,
                timestamp: baseDate.addingTimeInterval(1)
            )
        ], for: gameID)

        let summary = try await store.summaryLatestSession(for: gameID)
        XCTAssertEqual(summary.totalEvents, 2)
        XCTAssertEqual(summary.topMessages.first?.occurrences, 2)
        XCTAssertEqual(summary.topMessages.first?.source, "raw_snapshot_frame")
    }

    func testMigratesLegacyJSONDiagnosticsToNDJSON() async throws {
        let gameID = UUID()
        try removeDiagnosticsArtifacts(for: gameID)
        defer { try? removeDiagnosticsArtifacts(for: gameID) }

        let diagnosticsDirectory = try AppPaths.diagnosticsDirectory
        let legacyURL = diagnosticsDirectory.appendingPathComponent("\(gameID.uuidString).json")
        let ndjsonURL = diagnosticsDirectory.appendingPathComponent("\(gameID.uuidString).ndjson")
        let baseDate = Date(timeIntervalSince1970: 1_710_000_000)
        let legacyDiagnostics = [
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .warning,
                message: "Warning repetido",
                source: "mkxp-z.stderr",
                timestamp: baseDate
            ),
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .warning,
                message: "Warning repetido",
                source: "mkxp-z.stderr",
                timestamp: baseDate.addingTimeInterval(0.5)
            ),
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .info,
                message: "Otro mensaje",
                source: "mkxp-z",
                timestamp: baseDate.addingTimeInterval(1)
            )
        ]

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(legacyDiagnostics).write(to: legacyURL)

        let store = DiagnosticsStore()
        let migrated = try await store.load(for: gameID)

        XCTAssertEqual(migrated.count, 2)
        XCTAssertEqual(migrated[0].occurrences, 2)
        XCTAssertEqual(migrated[1].message, "Otro mensaje")
        XCTAssertTrue(FileManager.default.fileExists(atPath: ndjsonURL.path(percentEncoded: false)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path(percentEncoded: false)))

        let summary = try await store.summary(for: gameID)
        XCTAssertEqual(summary.totalEvents, 3)
        XCTAssertEqual(summary.topMessages.first?.occurrences, 2)
    }

    func testLatestSessionSummaryAndTailIgnoreOlderLaunches() async throws {
        let gameID = UUID()
        try removeDiagnosticsArtifacts(for: gameID)
        defer { try? removeDiagnosticsArtifacts(for: gameID) }

        let store = DiagnosticsStore()
        let oldLaunchID = UUID()
        let newLaunchID = UUID()
        let baseDate = Date(timeIntervalSince1970: 1_720_000_000)

        try await store.appendBatch([
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .warning,
                message: "Old warning",
                source: "mkxp-z.stderr",
                launchID: oldLaunchID,
                timestamp: baseDate
            ),
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .error,
                message: "New error",
                source: "mkxp-z.stderr",
                launchID: newLaunchID,
                timestamp: baseDate.addingTimeInterval(10)
            ),
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .error,
                message: "New error",
                source: "mkxp-z.stderr",
                launchID: newLaunchID,
                timestamp: baseDate.addingTimeInterval(11)
            )
        ], for: gameID)

        let latestTail = try await store.tailLatestSession(for: gameID, limit: 10)
        XCTAssertEqual(latestTail.count, 1)
        XCTAssertEqual(latestTail[0].launchID, newLaunchID)
        XCTAssertEqual(latestTail[0].occurrences, 2)

        let latestSummary = try await store.summaryLatestSession(for: gameID)
        XCTAssertEqual(latestSummary.launchID, newLaunchID)
        XCTAssertEqual(latestSummary.totalEvents, 2)
        XCTAssertEqual(latestSummary.warningEvents, 0)
        XCTAssertEqual(latestSummary.errorEvents, 2)
        XCTAssertEqual(latestSummary.topMessages.first?.message, "New error")
    }

    func testAppendSanitizesEmbeddedLineBreaksBeforePersistingNDJSON() async throws {
        let gameID = UUID()
        try removeDiagnosticsArtifacts(for: gameID)
        defer { try? removeDiagnosticsArtifacts(for: gameID) }

        let diagnosticsDirectory = try AppPaths.diagnosticsDirectory
        let ndjsonURL = diagnosticsDirectory.appendingPathComponent("\(gameID.uuidString).ndjson")
        let launchID = UUID()
        let baseDate = Date(timeIntervalSince1970: 1_740_000_000)
        let diagnostic = RuntimeDiagnostics(
            phase: .runtime,
            severity: .warning,
            message: "Linea 1\nLinea 2\r\nLinea 3\u{2028}Linea 4",
            source: "mkxp-z\nstderr",
            launchID: launchID,
            timestamp: baseDate
        )

        let store = DiagnosticsStore()
        try await store.append(diagnostic, for: gameID)

        let persistedData = try Data(contentsOf: ndjsonURL)
        XCTAssertEqual(persistedData.filter { $0 == 0x0A }.count, 1)

        let persistedText = String(decoding: persistedData, as: UTF8.self)
        XCTAssertTrue(persistedText.contains(#"Linea 1\\nLinea 2\\nLinea 3\\nLinea 4"#))
        XCTAssertTrue(persistedText.contains(#"mkxp-z\\nstderr"#))

        let loaded = try await store.load(for: gameID)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].message, #"Linea 1\nLinea 2\nLinea 3\nLinea 4"#)
        XCTAssertEqual(loaded[0].source, #"mkxp-z\nstderr"#)
        XCTAssertEqual(loaded[0].launchID, launchID)
    }

    func testMalformedNDJSONLinesAreIgnoredWithoutBlockingLatestSessionViews() async throws {
        let gameID = UUID()
        try removeDiagnosticsArtifacts(for: gameID)
        defer { try? removeDiagnosticsArtifacts(for: gameID) }

        let diagnosticsDirectory = try AppPaths.diagnosticsDirectory
        let ndjsonURL = diagnosticsDirectory.appendingPathComponent("\(gameID.uuidString).ndjson")
        let oldLaunchID = UUID()
        let latestLaunchID = UUID()
        let baseDate = Date(timeIntervalSince1970: 1_730_000_000)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        let validLines = [
            String(decoding: try encoder.encode(
                RuntimeDiagnostics(
                    phase: .runtime,
                    severity: .warning,
                    message: "Old warning",
                    source: "mkxp-z.stderr",
                    launchID: oldLaunchID,
                    timestamp: baseDate
                )
            ), as: UTF8.self),
            #"{"occurrences":1,"launchID":""# + latestLaunchID.uuidString + #"","source":"launch_orchestration","id":"52F3BDE1-F519-4BDB-A748-4C0D4ECC5228","lastTimestamp":"2026-03-12T10:12:17Z","firstTimestamp":"2026-03-12T10:12:17Z","message":"Preparando la sesion de Pokemon Z V2-580E7623-7994-41B1-9F2A-67411B3EAE8C antes de p"#,
            #"esentar la sheet.","severity":"info","timestamp":"2026-03-12T10:12:17Z","phase":"preparingLaunch"}"#,
            String(decoding: try encoder.encode(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Sesion de lanzamiento \(latestLaunchID.uuidString).",
                    source: "launch_orchestration",
                    launchID: latestLaunchID,
                    timestamp: baseDate.addingTimeInterval(10)
                )
            ), as: UTF8.self),
            String(decoding: try encoder.encode(
                RuntimeDiagnostics(
                    phase: .runtime,
                    severity: .error,
                    message: "mkxp-z finalizado por senal SIGILL (4).",
                    source: "mkxp-z",
                    launchID: latestLaunchID,
                    timestamp: baseDate.addingTimeInterval(11)
                )
            ), as: UTF8.self)
        ]

        try validLines.joined(separator: "\n").appending("\n").write(to: ndjsonURL, atomically: true, encoding: .utf8)

        let store = DiagnosticsStore()
        let diagnostics = try await store.load(for: gameID)
        XCTAssertEqual(diagnostics.count, 3)

        let latestTail = try await store.tailLatestSession(for: gameID, limit: 10)
        XCTAssertEqual(latestTail.count, 2)
        XCTAssertTrue(latestTail.allSatisfy { $0.launchID == latestLaunchID })
        XCTAssertEqual(latestTail.last?.message, "mkxp-z finalizado por senal SIGILL (4).")

        let latestSummary = try await store.summaryLatestSession(for: gameID)
        XCTAssertEqual(latestSummary.launchID, latestLaunchID)
        XCTAssertEqual(latestSummary.totalEvents, 2)
        XCTAssertEqual(latestSummary.warningEvents, 0)
        XCTAssertEqual(latestSummary.errorEvents, 1)

        let issues = try await store.readIssues(for: gameID)
        XCTAssertEqual(issues.count, 2)
        XCTAssertEqual(issues.map(\.lineNumber), [2, 3])
        XCTAssertTrue(issues.allSatisfy { !$0.errorDescription.isEmpty })
        XCTAssertTrue(issues.allSatisfy { !$0.linePreview.isEmpty })
    }

    private func removeDiagnosticsArtifacts(for gameID: UUID) throws {
        let diagnosticsDirectory = try AppPaths.diagnosticsDirectory
        let legacyURL = diagnosticsDirectory.appendingPathComponent("\(gameID.uuidString).json")
        let ndjsonURL = diagnosticsDirectory.appendingPathComponent("\(gameID.uuidString).ndjson")
        try? FileManager.default.removeItem(at: legacyURL)
        try? FileManager.default.removeItem(at: ndjsonURL)
    }
}

@MainActor
final class RGSSLaunchSessionTests: XCTestCase {
    func testStartIfNeededIsIdempotent() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        var startCount = 0

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in
                startCount += 1
                return 4242
            },
            startupWatchdogNanoseconds: 100_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        await session.startIfNeeded()

        XCTAssertEqual(startCount, 1)
        guard case .running(let pid) = session.state else {
            return XCTFail("La sesion deberia estar en running tras el arranque.")
        }
        XCTAssertEqual(pid, 4242)
    }

    func testWatchdogMarksSessionAsStalledWhenFirstFrameNeverArrives() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("Backend      : OpenGL\n", source: "mkxp-z.stderr", severity: .info)
        try await Task.sleep(nanoseconds: 150_000_000)

        guard case .stalled(let message) = session.state else {
            return XCTFail("La sesion deberia quedar en stalled si no llega first_frame_presented.")
        }
        XCTAssertTrue(message.contains("first_frame_presented"))
        XCTAssertEqual(session.logSummary.lastStartupMilestone, .rendererReady)
        XCTAssertEqual(session.logSummary.startupStatus, .stalled)
        XCTAssertTrue(session.logSummary.stalledBeforeFirstFrame)
        XCTAssertTrue(session.logSummary.processAlive)
    }

    /// A game may ask to go online before its first picture. The player can
    /// take as long as they like to answer: nothing has stopped responding.
    func testAGameWaitingForThePlayersAnswerIsNotStalled() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let permissions = GameInternetPermissionStore()
        permissions.setPermission(nil, for: request.gameID)
        defer { permissions.setPermission(nil, for: request.gameID) }
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            controlWriteStrategy: { _, _ in },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("Backend      : OpenGL\n", source: "mkxp-z.stderr", severity: .info)
        let question = try RuntimeControlCodec.encodeLine(RuntimeControlMessage(
            sequence: 1, gameID: request.gameID, type: .networkConsentRequested,
            payload: ["destination": .string("example.org")]
        ))
        session.consumeRuntimeOutput(
            "[[RPGMR_CONTROL]] \(String(decoding: question.dropLast(), as: UTF8.self))\n", source: "mkxp-z.stdout"
        )
        XCTAssertEqual(session.pendingNetworkConsentDestination, "example.org")
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertFalse(session.logSummary.stalledBeforeFirstFrame)

        // From the answer on, the game is expected to appear again.
        session.answerNetworkConsent(allowed: false)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(session.logSummary.stalledBeforeFirstFrame)
    }

    func testFramePacingSummaryDoesNotClaimAFirstPresentedFrame() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("Backend      : OpenGL\n", source: "mkxp-z.stderr", severity: .info)
        session.consumeRuntimeOutput(
            "Frame pacing summary: pacingMode= runtime_frame_rate refreshRate= 60 targetFPS= 40 targetFrame= 25.000 ms effectiveFPS= 39.8 frames= 168 presentedFrames= 168 p50= 25.01 ms p95= 30.75 ms p99= 48.20 ms max= 685.844 ms workMax= 44.500 ms oversleepMax= 7.250 ms slow125= 6 slow150= 4 slow200= 2 hitch33= 12 hitch50= 10 hitch100= 2\n",
            source: "mkxp-z.stderr",
            severity: .info
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        guard case .stalled(let message) = session.state else {
            return XCTFail("Frame pacing sin presentacion real debe terminar en stalled.")
        }
        XCTAssertTrue(message.contains("first_frame_presented"))
        XCTAssertEqual(session.logSummary.lastStartupMilestone, .rendererReady)
        XCTAssertEqual(session.logSummary.startupStatus, .stalled)
        XCTAssertNil(session.logSummary.firstFramePresentedAt)
        XCTAssertTrue(session.logSummary.stalledBeforeFirstFrame)
        XCTAssertTrue(session.logSummary.processAlive)
        XCTAssertEqual(session.logSummary.lastFramePacingMode, "runtime_frame_rate")
        XCTAssertEqual(session.logSummary.lastFramePacingTargetFPS, 40)
        XCTAssertEqual(session.logSummary.slow125Count, 6)
        XCTAssertEqual(session.logSummary.slow150Count, 4)
        XCTAssertEqual(session.logSummary.slow200Count, 2)
        XCTAssertEqual(session.logSummary.hitch33Count, 12)
        XCTAssertEqual(session.logSummary.hitch50Count, 10)
        XCTAssertEqual(session.logSummary.hitch100Count, 2)
        XCTAssertEqual(session.logSummary.lastPresentedFrames, 168)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastEffectiveFPS), 39.8, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastFrameP50Milliseconds), 25.01, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastFrameP95Milliseconds), 30.75, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastFrameP99Milliseconds), 48.20, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastFrameWorkMilliseconds), 44.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastFrameOversleepMilliseconds), 7.25, accuracy: 0.001)
    }

    func testNativePresentedFrameMilestoneAvoidsStartupStall() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("Backend      : OpenGL\n", source: "mkxp-z.stderr", severity: .info)
        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] first_frame_presented\n",
            source: "mkxp-z.stderr",
            severity: .info
        )
        session.consumeRuntimeOutput(
            "[[MKXPZ_VISUAL_PROBE]] frame=40 signature=123 samples=2048 nonBlack=800 lumaMin=0 lumaMax=220\n",
            source: "mkxp-z.stderr",
            severity: .info
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        guard case .running(let pid) = session.state else {
            return XCTFail("El milestone emitido despues del swap debe confirmar la presentacion.")
        }
        XCTAssertEqual(pid, 5150)
        XCTAssertEqual(session.logSummary.lastStartupMilestone, .firstFramePresented)
        XCTAssertEqual(session.logSummary.startupStatus, .running)
        XCTAssertNotNil(session.logSummary.firstFramePresentedAt)
        XCTAssertFalse(session.logSummary.stalledBeforeFirstFrame)
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "visual_frame_probe" }))
    }

    func testGameplayMenuTelemetryIsRetainedAsStructuredInfo() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        let marker = "[[RPGMR_GAMEPLAY_MENU]] action=preselect_save index=3 command=Guardar"
        session.consumeRuntimeOutput(
            "\(marker)\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        let diagnostic = try XCTUnwrap(session.diagnostics.first(where: {
            $0.source == "certification_gameplay_menu"
        }))
        XCTAssertEqual(diagnostic.message, marker)
        XCTAssertEqual(diagnostic.severity, .info)
    }

    func testGameplayAudioTelemetryIsRetainedAsStructuredInfo() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        let marker = "[[RPGMR_GAMEPLAY_AUDIO]] kind=bgm action=play accepted=true"
        session.consumeRuntimeOutput(
            "\(marker)\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        let diagnostic = try XCTUnwrap(session.diagnostics.first(where: {
            $0.source == "certification_gameplay_audio"
        }))
        XCTAssertEqual(diagnostic.message, marker)
        XCTAssertEqual(diagnostic.severity, .info)
    }

    func testStableXP40SummaryDoesNotInflateRelativeSlowMetrics() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("Backend      : OpenGL\n", source: "mkxp-z.stderr", severity: .info)
        session.consumeRuntimeOutput(
            "Frame pacing summary: pacingMode= runtime_frame_rate refreshRate= 60 targetFPS= 40 targetFrame= 25.000 ms effectiveFPS= 40.0 frames= 200 presentedFrames= 200 max= 25.000 ms workMax= 18.000 ms oversleepMax= 0.400 ms slow125= 0 slow150= 0 slow200= 0 hitch33= 0 hitch50= 0 hitch100= 0\n",
            source: "mkxp-z.stderr",
            severity: .info
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(session.logSummary.slow125Count, 0)
        XCTAssertEqual(session.logSummary.slow150Count, 0)
        XCTAssertEqual(session.logSummary.slow200Count, 0)
        XCTAssertEqual(session.logSummary.hitch33Count, 0)
        XCTAssertEqual(session.logSummary.hitch50Count, 0)
        XCTAssertEqual(session.logSummary.hitch100Count, 0)
    }

    func testRubyTelemetryLinesAreClassifiedAndSummarized() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput(
            "RGSS Ruby telemetry: inputSnapshotMs=0.125/0.500 inputDispatchMs=0.750/1.250 playerUpdateMs=1.500/2.750 sceneMapMs=2.250/3.500 spritesetMs=0.333/0.666 titleAcceptTrigger=3\n",
            source: "mkxp-z.stdout",
            severity: .info
        )
        session.consumeRuntimeOutput(
            "RGSS Ruby telemetry: compat_dash_state_probe profile=pokemon_opalo scene=Scene_Map map=2 edge_seq=1 edge_unix=2000000000.125000 input=1 effective=1 reported_dash=1 player=31,31,3968,3968 speed=4.8\n",
            source: "mkxp-z.stdout",
            severity: .info
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "rgss_ruby_telemetry" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_dash_state_probe" }))
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastInputSnapshotMilliseconds), 0.125, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.maxInputSnapshotMilliseconds), 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastInputDispatchMilliseconds), 0.75, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.maxInputDispatchMilliseconds), 1.25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastPlayerUpdateMilliseconds), 1.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.maxPlayerUpdateMilliseconds), 2.75, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastSceneMapMilliseconds), 2.25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.maxSceneMapMilliseconds), 3.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.lastSpritesetMilliseconds), 0.333, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(session.logSummary.maxSpritesetMilliseconds), 0.666, accuracy: 0.001)
        XCTAssertEqual(session.logSummary.titleAcceptTriggerCount, 3)
    }

    func testKnownRuntimeInfoAndOptionalBridgeLinesDoNotCountAsWarnings() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(
            for: request,
            environment: ["RPGMR_NETWORK_POLICY": "certified_offline"]
        )

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("Loading configuration from /tmp/mkxp.json\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("[Win32API] [DiscordAPI_XP:Discord_Init] []\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("[unsupported_windows_system_dll] kernel32.dll!GetSystemPowerStatus requires Win32API shim on this platform\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("*** BUG ***\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("In pixman_bool_t pixman_region_union_rect(region_type_t *, const region_type_t *, int, int, unsigned int, unsigned int): Invalid rectangle passed\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("Set a breakpoint on '_pixman_log_error' to debug\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("\tfrom 024:Sprite_Character:103:in `update_or'\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("EventThread termination requested \n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("Using explicit MKXPZ_SAVE_ROOT /tmp/Saves/Game\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("ANGLE Version     : 2.1.20111\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("Installed Apple offline Discord compatibility surface\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("Installed certified-offline Net::HTTP compatibility surface\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("RPGMR_HELPER_CAPABILITY audio_quality_policy_v1\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("OpenAL output limiter: enabled\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("OpenAL effect resampler: 23rd order Sinc (fast)\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("RPGMR_AUDIO_SE rate=22050 channels=2 volume=80 pitch=100 resampler=23rd order Sinc (fast)\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("GAME_TITLE = \"Pokemon Rejuvenation\"\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("Unknown error when getting latest version\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("eval:7:in `start': Network disabled by host policy (IOError)\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("misterio stderr real\n", source: "mkxp-z.stderr", severity: .warning)
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "runtime_info" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "runtime_optional_bridge" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.message == "*** BUG ***" && $0.severity == .info }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.message.contains("pixman_region_union_rect") && $0.severity == .info }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.message.contains("Sprite_Character:103") && $0.severity == .info }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.message.contains("EventThread termination requested") && $0.severity == .info }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.message.contains("Installed Apple offline Discord") && $0.severity == .info }))
        XCTAssertEqual(session.diagnostics.filter { $0.source == "audio_runtime" && $0.severity == .info }.count, 4)
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "runtime_offline_service" && $0.message.contains("Pokemon Rejuvenation") }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "runtime_offline_service" && $0.message.contains("Network disabled by host policy") }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.message == "misterio stderr real" && $0.severity == .warning }))
        XCTAssertEqual(session.logSummary.warningEvents, 1)
    }

    func testKnownLegacyWarningsAreSuppressedByScriptPackProfile() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(
            for: request,
            environment: [
                "MKXPZ_ESSENTIALS_SCRIPT_PACK_PROFILE": "customLegacyControlsPack",
                "MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES": "customControlsConstants,hallOfFameConstantsOverlay"
            ]
        )

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("168:PSystem_Controls:14: warning: already initialized constant DOWN\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("133:PokemonControls:14: warning: already initialized constant DOWN\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("190:OpaloCard:18: warning: already initialized constant F5\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("158:Hall:22: warning: already initialized constant SINGLEROW\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("PBSpecies:2: warning: already initialized constant BULBASAUR\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("PBMoves:2: warning: already initialized constant MEGAHORN\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("PBItems:2: warning: already initialized constant REPEL\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("PBAbilities:2: warning: already initialized constant STENCH\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("PBTypes:2: warning: already initialized constant NORMAL\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("PBTrainers:191: warning: already initialized constant Crono2\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("080:PokeBattle_Battler:1211: warning: found = in conditional, should be ==\n", source: "mkxp-z.stderr", severity: .warning)
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(session.logSummary.warningEvents, 0)
        XCTAssertNil(session.diagnostics.first(where: { $0.source == "suppressed_known_legacy_warning" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_warning_suppressed_summary" }))
    }

    func testKnownLegacyWarningsSuppressUnicodeConstantsAndAnilVersionNoise() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(
            for: request,
            environment: [
                "MKXPZ_ESSENTIALS_SCRIPT_PACK_PROFILE": "customLegacyControlsPack",
                "MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES": "customControlsConstants,hallOfFameConstantsOverlay",
                "MKXPZ_CERTIFIED_RUNTIME_PROFILE": "pokemon_anil_playable"
            ]
        )

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("PBTrainers:191: warning: already initialized constant Líder15\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("PBTrainers:192: warning: already initialized constant Cuñao\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("PBTrainers:193: warning: already initialized constant SanFermín\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("PBItems:20: warning: already initialized constant CAÑA\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("Dir.exists?/File.exists? has been deprecated since Ruby 2.1.0, use Dir.exist?/File.exist? instead.\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("File.exists? has been deprecated since Ruby 2.1.0, use File.exist? instead.\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("WARNING: mkxp-z version 2.4.2/ detected, but this version of Pokémon Essentials was designed for mkxp-z version 2.4.2/d13f35c.\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("WARNING: Pokémon Essentials may not work properly.\n", source: "mkxp-z.stderr", severity: .warning)
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(session.logSummary.warningEvents, 0)
        XCTAssertNil(session.diagnostics.first(where: { $0.source == "suppressed_known_legacy_warning" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_warning_suppressed_summary" }))
    }

    func testCompatibilityPerformanceProbeSourcesAreClassified() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("RGSS Ruby telemetry: compat_frame_gap_probe profile=pokemon_z_playable frame_gap_max_ms=148.5 hitch100=1\n", source: "mkxp-z.stdout", severity: .info)
        session.consumeRuntimeOutput("RGSS Ruby telemetry: compat_ruby_gc_probe profile=pokemon_z_playable count=5 delta=1\n", source: "mkxp-z.stdout", severity: .info)
        session.consumeRuntimeOutput("RGSS Ruby telemetry: compat_asset_io_probe profile=pokemon_z_playable calls=20 total_ms=88.4 max_ms=31.2 misses=2\n", source: "mkxp-z.stdout", severity: .info)
        session.consumeRuntimeOutput("RGSS Ruby telemetry: compat_asset_io_top_probe profile=pokemon_z_playable key=Bitmap.new:Graphics/Characters/player calls=2 total_ms=40.0 max_ms=31.2 misses=0\n", source: "mkxp-z.stdout", severity: .info)
        session.consumeRuntimeOutput("RGSS Ruby telemetry: compat_ruby_hotspot_probe profile=pokemon_z_playable method=Spriteset_Map#update calls=200 total_ms=420.0 max_ms=12.1\n", source: "mkxp-z.stdout", severity: .info)
        session.consumeRuntimeOutput("RGSS Ruby telemetry: compat_tileset_cache_probe map_id=12 tileset_id=44 prewarmed=12 cache_hits=480 cache_misses=18\n", source: "mkxp-z.stdout", severity: .info)
        session.consumeRuntimeOutput("compat_native_frame_probe frame=120 update_ms=2.0 render_ms=1.1 swap_ms=0.0 sleep_ms=21.0 oversleep_ms=0.2 target_fps=40\n", source: "mkxp-z.stderr", severity: .warning)
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_frame_gap_probe" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_ruby_gc_probe" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_asset_io_probe" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_asset_io_top_probe" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_ruby_hotspot_probe" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_tileset_cache_probe" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_native_frame_probe" }))
        XCTAssertEqual(session.logSummary.warningEvents, 0)
    }

    func testNoisyCompatibilityTelemetryIsHiddenUnlessVerboseFlagsAreEnabled() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(
            for: request,
            environment: [
                "MKXPZ_RGSS_TELEMETRY": "1",
                "MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY": "0",
                "MKXPZ_RGSS_VERBOSE_VISUAL_TELEMETRY": "0"
            ]
        )
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("RGSS Ruby telemetry: customLegacyVisual blank_character owner=Sprite_Character class=Game_Event\n", source: "mkxp-z.stdout", severity: .info)
        session.consumeRuntimeOutput("RGSS Ruby telemetry: customLegacyControls key=0xd scene=Scene_Intro\n", source: "mkxp-z.stdout", severity: .info)
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertNil(session.diagnostics.first(where: { $0.message.contains("customLegacyVisual blank_character") }))
        XCTAssertNil(session.diagnostics.first(where: { $0.message.contains("customLegacyControls key=") }))
        XCTAssertEqual(session.logSummary.warningEvents, 0)
    }

    func testRuntimeWarningFilterTelemetryIsClassifiedWithoutInflatingWarnings() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput(
            "RGSS Warning filter: suppressed=pbtrainers_constants count=4\n",
            source: "mkxp-z.stdout",
            severity: .info
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(session.logSummary.warningEvents, 0)
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "compat_warning_suppressed_summary" }))
    }

    func testPokemonZCacheInvalidationAndLegacyConditionalWarningsAreClassifiedAsInfo() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput("Errors found! Invalidating cache...\n", source: "mkxp-z.stderr", severity: .warning)
        session.consumeRuntimeOutput("eval:1336: warning: found `= literal' in conditional, should be ==\n", source: "mkxp-z.stderr", severity: .warning)
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(session.logSummary.warningEvents, 0)
        XCTAssertNotNil(
            session.diagnostics.first {
                $0.message == "Errors found! Invalidating cache..." &&
                    $0.severity == .info
            }
        )
        XCTAssertNotNil(
            session.diagnostics.first {
                $0.source == "compat_warning_suppressed_summary" &&
                    $0.message.contains("category=legacy_conditional_assignment")
            }
        )
    }

    func testRGSSEvalBreadcrumbLinesAreClassifiedWithoutInflatingWarnings() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput(
            "RGSS Eval breadcrumb: origin=game index=42 name=\"Scene_Map\" file=\"042:Scene_Map\" lastOrigin=game lastIndex=41 lastName=\"Main\" lastFile=\"041:Main\"\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        session.consumeRuntimeOutput(
            "RGSS Eval exception: origin=game index=42 name=\"Scene_Map\" file=\"042:Scene_Map\" class=\"SystemStackError\" message=\"stack level too deep\" lastCompleted=\"Main\"\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "rgss_script_breadcrumb" && $0.severity == .info }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "rgss_script_exception" && $0.severity == .error }))
        XCTAssertEqual(session.logSummary.warningEvents, 0)
        XCTAssertEqual(session.logSummary.errorEvents, 1)
    }

    func testRGSSEvalSystemExitLinesAreClassifiedAsInfo() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput(
            "RGSS Eval exception: origin=game index=213 name=\"Main\" file=\"213:Main\" class=\"SystemExit\" message=\" \" lastCompleted=\"startupmilestones_postload.rb\"\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "rgss_script_exit" && $0.severity == .info }))
        XCTAssertEqual(session.logSummary.warningEvents, 0)
        XCTAssertEqual(session.logSummary.errorEvents, 0)
    }

    func testCustomLegacyTelemetryAndInoriSignalsAreClassifiedAsInfo() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput(
            """
            RGSS Ruby telemetry: title_accept_source=base scene=Scene_Intro frame=12
            RGSS Ruby telemetry: text_input_mode=on frame=24
            RGSS Ruby telemetry: raw_snapshot_frame=24 button=C codes=0x0d|0x20 pressed=1
            RGSS Ruby telemetry: inori_tilemap_fix_loaded
            RGSS Ruby telemetry: mega_tileset_patch_applied map_id=12 tileset_id=44
            """,
            source: "mkxp-z.stderr",
            severity: .warning
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "title_accept_source" && $0.severity == .info }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "text_input_mode" && $0.severity == .info }))
        XCTAssertNil(session.diagnostics.first(where: { $0.source == "raw_snapshot_frame" }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "inori_tilemap_fix_loaded" && $0.severity == .info }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "mega_tileset_patch_applied" && $0.severity == .info }))
        XCTAssertEqual(session.logSummary.warningEvents, 0)
    }

    func testProfileScopedCompatibilityPatchStatusFailsClosedWhenUnavailable() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput(
            "pokemon_iberia_native_tilemap_scroll_v1 installed\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        session.consumeRuntimeOutput(
            "pokemon_titan_native_tilemap_scroll_v1 unavailable\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        session.consumeRuntimeOutput(
            "pokemon_synchronized_static_autotile_sync_v2 installed\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        session.consumeRuntimeOutput(
            "pokemon_rejuvenation_native_tts_v1 installed\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        session.consumeRuntimeOutput(
            "pokemon_rejuvenation_offline_version_v1 installed\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        session.consumeRuntimeOutput(
            "pokemon_realidea_thread_critical_v1 installed\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        session.consumeRuntimeOutput(
            "pokemon_reminiscencia_native_apple_compat_v1 installed\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        session.consumeRuntimeOutput(
            "RGSS Script normalization: AudioUtilities realidea_audio_utilities_byte_read_v2\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        session.consumeRuntimeOutput(
            "pokemon_uranium_disposed_mouse_guard_v2 unavailable\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertNotNil(
            session.diagnostics.first {
                $0.source == "compat_patch_installed" &&
                    $0.severity == .info &&
                    $0.message == "pokemon_iberia_native_tilemap_scroll_v1 installed"
            }
        )
        XCTAssertNotNil(
            session.diagnostics.first {
                $0.source == "compat_patch_unavailable" &&
                    $0.severity == .error &&
                $0.message == "pokemon_titan_native_tilemap_scroll_v1 unavailable"
            }
        )
        XCTAssertNotNil(
            session.diagnostics.first {
                $0.source == "compat_patch_installed" &&
                    $0.severity == .info &&
                    $0.message == "pokemon_synchronized_static_autotile_sync_v2 installed"
            }
        )
        XCTAssertNotNil(
            session.diagnostics.first {
                $0.source == "compat_patch_installed" &&
                    $0.severity == .info &&
                    $0.message == "pokemon_rejuvenation_native_tts_v1 installed"
            }
        )
        XCTAssertNotNil(
            session.diagnostics.first {
                $0.source == "compat_patch_installed" &&
                    $0.severity == .info &&
                    $0.message == "pokemon_rejuvenation_offline_version_v1 installed"
            }
        )
        XCTAssertNotNil(
            session.diagnostics.first {
                $0.source == "compat_patch_installed" &&
                    $0.severity == .info &&
                    $0.message == "pokemon_realidea_thread_critical_v1 installed"
            }
        )
        XCTAssertNotNil(
            session.diagnostics.first {
                $0.source == "compat_patch_installed" &&
                    $0.severity == .info &&
                    $0.message == "pokemon_reminiscencia_native_apple_compat_v1 installed"
            }
        )
        XCTAssertNotNil(
            session.diagnostics.first {
                $0.source == "realidea_audio_utilities_byte_read" &&
                    $0.severity == .info
            }
        )
        XCTAssertNotNil(
            session.diagnostics.first {
                $0.source == "compat_patch_unavailable" &&
                    $0.severity == .error &&
                    $0.message == "pokemon_uranium_disposed_mouse_guard_v2 unavailable"
            }
        )
        XCTAssertEqual(session.logSummary.warningEvents, 0)
        XCTAssertEqual(session.logSummary.errorEvents, 2)
    }

    func testSupportedWindowsGameDLLsAreNotReportedAsBlockingErrors() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(
            for: request,
            environment: [
                "MKXPZ_WINDOWS_GAME_DLL_SUPPORT": "KleinBitmap:softStub:Version"
            ]
        )

        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 },
            startupWatchdogNanoseconds: 50_000_000
        )

        try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput(
            "[unsupported_windows_game_dll] KleinBitmap.dll!version is a Windows DLL and cannot be loaded natively on this platform\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        session.consumeRuntimeOutput(
            "[Win32API Stub] [KleinBitmap.dll:load_kbitmap] policy=softStub []\n",
            source: "mkxp-z.stderr",
            severity: .warning
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(session.logSummary.errorEvents, 0)
        XCTAssertEqual(session.logSummary.warningEvents, 2)
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "runtime_optional_bridge" && $0.message.contains("KleinBitmap.dll!version") }))
        XCTAssertNotNil(session.diagnostics.first(where: { $0.source == "runtime_optional_bridge" && $0.message.contains("Win32API Stub") }))
    }

    func testTerminationOutcomeFormatsSignalsAsSignalsInsteadOfExitCodes() {
        let outcome = RGSSLaunchSession.terminationOutcome(
            terminationReason: .uncaughtSignal,
            terminationStatus: 4
        )

        XCTAssertEqual(outcome.severity, .error)
        XCTAssertEqual(outcome.helperMessage, "mkxp-z finalizado por senal SIGILL (4).")
        XCTAssertEqual(outcome.sessionMessage, "La sesion ha terminado por senal SIGILL (4).")
    }

    func testSignalTerminationUsesFailedStateInsteadOfExitedCode() {
        let state = RGSSLaunchSession.finalStateForTermination(
            terminationReason: .uncaughtSignal,
            terminationStatus: 4,
            sessionMessage: "La sesion ha terminado por senal SIGILL (4)."
        )

        switch state {
        case .failed(let message):
            XCTAssertEqual(message, "La sesion ha terminado por senal SIGILL (4).")
        default:
            XCTFail("Las senales deben reflejarse como fallo y no como un codigo de salida normal.")
        }
    }

    func testFatalRubyExceptionOverridesZeroProcessExit() {
        let state = RGSSLaunchSession.finalStateForTermination(
            terminationReason: .exit,
            terminationStatus: 0,
            sessionMessage: "La sesion ha terminado con codigo 0.",
            fatalRuntimeScriptFailure: "RGSS Eval exception: class=\"LoadError\""
        )

        switch state {
        case .failed(let message):
            XCTAssertEqual(message, "El juego se ha detenido.")
        default:
            XCTFail("Una excepción Ruby fatal no puede presentarse como salida correcta.")
        }
    }

    @MainActor
    func testTheEngineTellsWhyAGameStopped() async throws {
        let request = makeTestLaunchRequest()
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 5150 }
        )
        session.appendStreamData(
            Data("RGSS fatal error: Unable to load scripts from 'Data/Scripts.rxdata'\n".utf8),
            source: "mkxp-z.stderr"
        )
        try await Task.sleep(nanoseconds: 350_000_000)

        XCTAssertEqual(session.fatalEngineError, "Unable to load scripts from 'Data/Scripts.rxdata'")
        XCTAssertEqual(session.diagnostics.first(where: { $0.source == "rgss_fatal_error" })?.severity, .error)
    }

    func testAGameThatStopsIsExplainedInTheWordsOfThePlayer() throws {
        let failed = try XCTUnwrap(RGSSLaunchSession.problem(
            engineError: "Script 'Main' line 4: TypeError occurred.  can't convert nil into String",
            closedByItself: true, sessionMessage: ""
        ))
        XCTAssertEqual(failed.title, "El juego se ha detenido")
        XCTAssertTrue(failed.technicalDetail.contains("TypeError"))

        let crashed = try XCTUnwrap(RGSSLaunchSession.problem(
            engineError: nil, closedByItself: false, sessionMessage: "La sesion ha terminado por senal SIGILL (4)."
        ))
        XCTAssertEqual(crashed.title, "El juego se ha cerrado de repente")
        XCTAssertFalse(crashed.message.contains("SIGILL"))

        XCTAssertNil(RGSSLaunchSession.problem(engineError: nil, closedByItself: true, sessionMessage: ""))
    }

    /// The engine only keeps its own English box when no app listens.
    func testTheEngineSkipsItsOwnBoxWhenFGplayExplainsTheError() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let session = try String(contentsOf: root.appendingPathComponent("Sources/RGSSRuntimeKit/RGSSRuntimeSession.swift"), encoding: .utf8)
        let engine = try String(contentsOf: root.appendingPathComponent("ThirdParty/mkxp-z/src/util/host-errors.h"), encoding: .utf8)
        XCTAssertTrue(session.contains("environment[\"MKXPZ_HOST_EXPLAINS_ERRORS\"] = \"1\""))
        XCTAssertTrue(engine.contains("getenv(\"MKXPZ_HOST_EXPLAINS_ERRORS\")"))
        XCTAssertTrue(engine.contains(RGSSLaunchSession.fatalEngineErrorPrefix))
    }
}

private func makeTestLaunchRequest() -> LaunchRequest {
    let gameID = UUID()
    let rootURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(gameID.uuidString, isDirectory: true)
    return LaunchRequest(
        gameID: gameID,
        gameTitle: "Pokemon Test",
        engine: .rgssXP,
        runtimeKind: .rgss,
        resolvedRootURL: rootURL,
        entrypointURL: nil,
        runtimeProfile: .default(for: .rgssXP),
        runtimeSelectionMode: .automatic,
        detectedBundledRubyVersion: nil,
        recommendedRubyVersion: .ruby18,
        runtimeRecommendationReason: nil,
        compatibilityProfile: .default(pokemonEssentialsLikely: true),
        rtpURL: nil,
        saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("saves", isDirectory: true))
    )
}

private func makePreparedLaunch(
    for request: LaunchRequest,
    environment: [String: String] = [:]
) -> PreparedRGSSLaunch {
    let runtimeRoot = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(request.gameID.uuidString, isDirectory: true)
    return PreparedRGSSLaunch(
        id: request.gameID,
        gameTitle: request.gameTitle,
        workingDirectory: runtimeRoot,
        configURL: runtimeRoot.appendingPathComponent("mkxp.json"),
        generatedConfigURL: runtimeRoot.appendingPathComponent("mkxp.json"),
        compatibilityScriptURLs: [],
        compatibilityPreloadScriptURLs: [],
        compatibilityPostloadScriptURLs: [],
        launcherBasePreloadScriptURLs: [],
        gameDeclaredPreloadScriptURLs: [],
        conventionalGamePreloadURL: nil,
        effectivePreloadScriptURLs: [],
        launcherBasePostloadScriptURLs: [],
        gameDeclaredPostloadScriptURLs: [],
        effectivePostloadScriptURLs: [],
        launchArguments: [],
        summary: [],
        preflightDiagnostics: [],
        embeddedRunnerURL: nil,
        requestedRunnerVariant: .ruby18,
        selectedRunnerVariant: .ruby18,
        selectionReason: nil,
        runnerBundleURL: nil,
        runnerExecutableURL: nil,
        fallbackReason: nil,
        environment: environment,
        currentDirectoryURL: runtimeRoot,
        turboRuntimeConfigurationFingerprint:
            String(repeating: "1", count: 64),
        runtimeConfigurationFileSHA256:
            String(repeating: "2", count: 64)
    )
}
