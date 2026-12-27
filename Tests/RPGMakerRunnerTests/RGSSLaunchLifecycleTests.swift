import CompatibilityKit
import Foundation
@testable import RGSSRuntimeKit
import XCTest

#if os(macOS)
import Darwin

@MainActor
final class RGSSLaunchLifecycleTests: XCTestCase {
    func testConcurrentStopRequestsAreIdempotentBeforeSystemProcessExists() async throws {
        let fixture = try makeLifecycleFixture(arguments: [])
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }

        let session = RGSSLaunchSession(
            request: fixture.request,
            prepareOperation: { _ in fixture.prepared },
            processStartStrategy: { _, _ in 42_424 },
            diagnosticsStore: DiagnosticsStore(directoryURL: fixture.diagnosticsURL)
        )
        await session.startIfNeeded()

        async let first: Void = session.stop(reason: .gameSelectionChanged)
        async let second: Void = session.stop(reason: .applicationTermination)
        _ = await (first, second)

        XCTAssertFalse(session.isSessionActive)
        XCTAssertFalse(session.logSummary.processAlive)
        guard case .exited = session.state else {
            return XCTFail("La parada idempotente debe dejar la sesion finalizada: \(session.state)")
        }
    }

    func testUnresponsiveHelperAndChildAreKilledWithinTenSecondContract() async throws {
        let fixture = try makeLifecycleFixture(
            arguments: ["-c", "trap '' TERM; while :; do /bin/sleep 30; done"]
        )
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }

        let session = RGSSLaunchSession(
            request: fixture.request,
            prepareOperation: { _ in fixture.prepared },
            diagnosticsStore: DiagnosticsStore(directoryURL: fixture.diagnosticsURL)
        )
        await session.startIfNeeded()

        let helperPID: pid_t
        guard case .running(let pid) = session.state else {
            return XCTFail("El proceso de prueba no llego a running: \(session.state)")
        }
        helperPID = pid
        // The shell ignores the signal by the time it has a child.
        var childPIDs = childProcessIdentifiers(of: helperPID)
        for _ in 0..<200 where childPIDs.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
            childPIDs = childProcessIdentifiers(of: helperPID)
        }
        XCTAssertFalse(childPIDs.isEmpty)

        let clock = ContinuousClock()
        let startedAt = clock.now
        await session.stop(reason: .applicationTermination)
        let elapsed = startedAt.duration(to: clock.now)

        XCTAssertLessThan(elapsed, .seconds(11))
        XCTAssertEqual(kill(helperPID, 0), -1)
        XCTAssertEqual(errno, ESRCH)
        for childPID in childPIDs {
            XCTAssertEqual(kill(childPID, 0), -1, "El descendiente \(childPID) sigue vivo.")
            XCTAssertEqual(errno, ESRCH)
        }
        XCTAssertFalse(session.isSessionActive)
        XCTAssertFalse(session.logSummary.processAlive)
        XCTAssertTrue(session.shutdownProgress.wasForced)
        XCTAssertEqual(session.shutdownProgress.stage, .completed)
    }

    func testTerminationWaitsForEOFAndPreservesFinalUnterminatedChunk() async throws {
        let fixture = try makeLifecycleFixture(arguments: ["-c", "printf final-unterminated-tail"])
        defer { try? FileManager.default.removeItem(at: fixture.rootURL) }

        let session = RGSSLaunchSession(
            request: fixture.request,
            prepareOperation: { _ in fixture.prepared },
            diagnosticsStore: DiagnosticsStore(directoryURL: fixture.diagnosticsURL)
        )
        await session.startIfNeeded()

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        while session.isSessionActive, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertFalse(session.isSessionActive)
        XCTAssertTrue(session.diagnostics.contains(where: { $0.message == "final-unterminated-tail" }))
        XCTAssertFalse(session.diagnostics.contains(where: { $0.source == "runtime_stream_eof_timeout" }))
    }

    private func makeLifecycleFixture(arguments: [String]) throws -> LifecycleFixture {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("rgss-lifecycle-\(UUID().uuidString)", isDirectory: true)
        let diagnosticsURL = rootURL.appendingPathComponent("Diagnostics", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: diagnosticsURL, withIntermediateDirectories: true)
        let gameID = UUID()
        let request = LaunchRequest(
            gameID: gameID,
            gameTitle: "Lifecycle Fixture",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: rootURL,
            entrypointURL: nil,
            runtimeProfile: .default(for: .rgssXP),
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: .ruby18,
            runtimeRecommendationReason: nil,
            compatibilityProfile: .default(pokemonEssentialsLikely: false),
            rtpURL: nil,
            saveLocation: .sandbox(rootURL.appendingPathComponent("Saves", isDirectory: true)),
            nativeXPDescriptor: nil
        )
        let prepared = PreparedRGSSLaunch(
            id: UUID(),
            gameTitle: request.gameTitle,
            workingDirectory: rootURL,
            configURL: rootURL.appendingPathComponent("mkxp.json"),
            generatedConfigURL: rootURL.appendingPathComponent("generated-mkxp.json"),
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
            launchArguments: arguments,
            summary: [],
            preflightDiagnostics: [],
            embeddedRunnerURL: nil,
            requestedRunnerVariant: .ruby18,
            selectedRunnerVariant: .ruby18,
            selectionReason: nil,
            runnerBundleURL: nil,
            runnerExecutableURL: URL(fileURLWithPath: "/bin/sh"),
            fallbackReason: nil,
            environment: [:],
            currentDirectoryURL: rootURL,
            turboRuntimeConfigurationFingerprint:
                String(repeating: "1", count: 64),
            runtimeConfigurationFileSHA256:
                String(repeating: "2", count: 64)
        )
        return LifecycleFixture(
            rootURL: rootURL,
            diagnosticsURL: diagnosticsURL,
            request: request,
            prepared: prepared
        )
    }

    private func childProcessIdentifiers(of parentPID: pid_t) -> [pid_t] {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-P", "\(parentPID)"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .compactMap { pid_t(String($0)) }
    }
}

private struct LifecycleFixture: Sendable {
    let rootURL: URL
    let diagnosticsURL: URL
    let request: LaunchRequest
    let prepared: PreparedRGSSLaunch
}
#endif
