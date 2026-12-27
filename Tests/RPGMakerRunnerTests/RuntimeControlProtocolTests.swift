import CompatibilityKit
import CryptoKit
import Foundation
import PlayerCore
@testable import RGSSRuntimeKit
import XCTest

final class RuntimeControlProtocolTests: XCTestCase {
    func testRuntimeTimeScaleUsesExactCertifiedMilliscales() throws {
        XCTAssertEqual(
            GameTimeScale.allCases.map(\.rawValue),
            [1_000, 1_250, 1_500, 2_000, 3_000, 4_000]
        )
        XCTAssertEqual(GameTimeScale.x125.multiplier, 1.25)
        XCTAssertNil(GameTimeScale(rawValue: 1_750))

        let message = RuntimeControlMessage(
            sequence: 1,
            gameID: UUID(),
            type: .applyTimeScale,
            payload: ["milliscale": .number(1_500)]
        )
        let encoded = try RuntimeControlCodec.encodeLine(message)
        XCTAssertEqual(
            try RuntimeControlCodec.decodeLine(Data(encoded.dropLast())),
            message
        )
    }

    func testCodecRoundTripsAndRejectsVersionSequenceAndOversize() throws {
        let gameID = UUID()
        let message = RuntimeControlMessage(
            sequence: 1,
            gameID: gameID,
            type: .applyPresentation,
            payload: ["mode": .string("fill"), "fullScreen": .bool(true)]
        )
        let line = try RuntimeControlCodec.encodeLine(message)
        let decoded = try RuntimeControlCodec.decodeLine(Data(line.dropLast()))
        XCTAssertEqual(try decoded.validated(after: nil), message)

        XCTAssertThrowsError(try RuntimeControlMessage(
            version: 999,
            sequence: 1,
            gameID: gameID,
            type: .pause
        ).validated(after: nil))
        XCTAssertThrowsError(try RuntimeControlMessage(
            sequence: 8,
            gameID: gameID,
            type: .pause
        ).validated(after: 2))
        XCTAssertThrowsError(try RuntimeControlCodec.decodeLine(
            Data(repeating: 0x78, count: RuntimeControlMessage.maximumEncodedBytes + 1)
        ))
    }

    @MainActor
    func testControlEventsAreSeparatedFromIntegrityProtectedTelemetry() async throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let event = RuntimeControlMessage(
            sequence: 1,
            gameID: request.gameID,
            type: .metrics,
            payload: ["fps": .number(60)]
        )
        let data = try RuntimeControlCodec.encodeLine(event)
        session.consumeRuntimeOutput(
            "[[RPGMR_CONTROL]] \(String(decoding: data.dropLast(), as: UTF8.self))",
            source: "mkxp-z.stdout"
        )

        XCTAssertEqual(session.lastControlEvent, event)
        XCTAssertFalse(session.diagnostics.contains(where: { $0.source == "telemetry_sequence_integrity" }))
        XCTAssertTrue(session.diagnostics.contains(where: { $0.source == "runtime_control" }))
    }

    @MainActor
    func testOutOfOrderControlEventIsRejectedWithoutReplacingLastValidEvent() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        for sequence in [1, 3] as [UInt64] {
            let event = RuntimeControlMessage(
                sequence: sequence,
                gameID: request.gameID,
                type: .state
            )
            let data = try RuntimeControlCodec.encodeLine(event)
            session.consumeRuntimeOutput(
                "[[RPGMR_CONTROL]] \(String(decoding: data.dropLast(), as: UTF8.self))",
                source: "mkxp-z.stdout"
            )
        }
        XCTAssertEqual(session.lastControlEvent?.sequence, 1)
        XCTAssertTrue(session.diagnostics.contains(where: {
            $0.source == "runtime_control" && $0.message.contains("fuera de orden")
        }))
    }

    @MainActor
    func testTimeScaleReadbackAndSafetyResetAreReflectedBySession() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        session.primeTimeScaleCommandForTesting(
            sequence: 4,
            scale: .x150
        )

        let applied = RuntimeControlMessage(
            sequence: 1,
            gameID: request.gameID,
            type: .state,
            payload: [
                "requestedTimeScaleMilliscale": .number(1_500),
                "effectiveTimeScaleMilliscale": .number(1_500),
                "timeScaleActive": .bool(true),
                "timeScaleApplied": .bool(true),
                "commandSequence": .number(4),
                "generation": .number(9)
            ]
        )
        session.consumeRuntimeOutput(controlLine(applied), source: "mkxp-z.stdout")
        XCTAssertEqual(session.requestedRuntimeTimeScale, .x150)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .x150)
        XCTAssertNil(session.runtimeTimeScaleRejectionReason)

        let acknowledged = RuntimeControlMessage(
            sequence: 2,
            gameID: request.gameID,
            type: .acknowledged,
            payload: [
                "command": .string(RuntimeControlMessageType.applyTimeScale.rawValue),
                "commandSequence": .number(4),
                "generation": .number(9),
                "requestedMilliscale": .number(1_500),
                "effectiveMilliscale": .number(1_500),
                "timeScaleApplied": .bool(true)
            ]
        )
        session.consumeRuntimeOutput(controlLine(acknowledged), source: "mkxp-z.stdout")
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)

        let focusReset = RuntimeControlMessage(
            sequence: 3,
            gameID: request.gameID,
            type: .state,
            payload: [
                "requestedTimeScaleMilliscale": .number(1_000),
                "effectiveTimeScaleMilliscale": .number(1_000),
                "timeScaleActive": .bool(false),
                "timeScaleApplied": .bool(true),
                "commandSequence": .number(0),
                "generation": .number(10),
                "timeScaleResetReason": .string("focus_lost")
            ]
        )
        session.consumeRuntimeOutput(controlLine(focusReset), source: "mkxp-z.stdout")
        XCTAssertEqual(session.requestedRuntimeTimeScale, .normal)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        XCTAssertEqual(session.runtimeTimeScaleRejectionReason, "focus_lost")
        XCTAssertTrue(session.diagnostics.contains(where: {
            $0.source == "runtime_control" &&
                $0.message ==
                    "time_scale_safety_reset reason=focus_lost generation=10"
        }))
    }

    @MainActor
    func testMalformedTimeScaleReadbackFailsClosed() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        session.primeTimeScaleCommandForTesting(
            sequence: 7,
            scale: .x200
        )
        let malformed = RuntimeControlMessage(
            sequence: 1,
            gameID: request.gameID,
            type: .state,
            payload: [
                "requestedTimeScaleMilliscale": .number(1_750),
                "effectiveTimeScaleMilliscale": .number(1_750),
                "timeScaleApplied": .bool(true),
                "commandSequence": .number(7),
                "generation": .number(3)
            ]
        )
        session.consumeRuntimeOutput(controlLine(malformed), source: "mkxp-z.stdout")

        XCTAssertEqual(session.requestedRuntimeTimeScale, .normal)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        XCTAssertEqual(
            session.runtimeTimeScaleRejectionReason,
            "malformed_time_scale_state"
        )
        XCTAssertTrue(session.diagnostics.contains(where: {
            $0.message.contains("time_scale_readback_rejected")
        }))
    }

    @MainActor
    func testUnsolicitedTimeScaleAcknowledgementCannotEnableTurbo() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let unsolicited = RuntimeControlMessage(
            sequence: 1,
            gameID: request.gameID,
            type: .acknowledged,
            payload: [
                "command":
                    .string(
                        RuntimeControlMessageType.applyTimeScale.rawValue
                    ),
                "commandSequence": .number(999),
                "requestedMilliscale": .number(2_000),
                "effectiveMilliscale": .number(2_000)
            ]
        )

        session.consumeRuntimeOutput(
            controlLine(unsolicited),
            source: "mkxp-z.stdout"
        )

        XCTAssertEqual(session.requestedRuntimeTimeScale, .normal)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
    }

    @MainActor
    func testTransportACKCannotCompleteBeforeGraphicsAppliedState() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        session.primeTimeScaleCommandForTesting(
            sequence: 12,
            scale: .x125
        )
        let transportOnlyACK = RuntimeControlMessage(
            sequence: 1,
            gameID: request.gameID,
            type: .acknowledged,
            payload: [
                "command":
                    .string(
                        RuntimeControlMessageType.applyTimeScale.rawValue
                    ),
                "commandSequence": .number(12),
                "requestedMilliscale": .number(1_250),
                "effectiveMilliscale": .number(1_250)
            ]
        )

        session.consumeRuntimeOutput(
            controlLine(transportOnlyACK),
            source: "mkxp-z.stdout"
        )

        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(
            session.runtimeTimeScaleRejectionReason,
            "unconfirmed_time_scale_ack"
        )
    }

    @MainActor
    func testNativeRuntimeConfigAttestationAcceptsCanonicalStartupAndDerivesCertificateIdentity() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let canonical = try runtimeConfigAttestationFixture(
            marker: "startup"
        )
        let nativeFingerprint = sha256(canonical)
        let challenge = String(repeating: "a", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 41,
            challenge: challenge,
            purpose: "startup"
        )

        _ = feedRuntimeConfigAttestation(
            canonical,
            generation: 1,
            purpose: "startup",
            commandSequence: 41,
            challenge: challenge,
            firstEventSequence: 1,
            into: session
        )

        XCTAssertEqual(
            session
                .validatedRuntimeConfigAttestationFingerprintForTesting,
            nativeFingerprint
        )
        XCTAssertEqual(
            session
                .validatedRuntimeConfigAttestationCertificationFingerprintForTesting,
            TurboRuntimeConfigurationIdentity.fingerprint(fields: [
                "nativeAttestationSchemaVersion": "1",
                "nativeCanonicalRepresentation":
                    String(decoding: canonical, as: UTF8.self)
            ])
        )
        XCTAssertFalse(
            session.runtimeConfigAttestationRevokedForTesting
        )
    }

    @MainActor
    func testUniversalRouteCompletesOnlyAfterExactNativePreflight()
        throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let canonical = try runtimeConfigAttestationFixture(
            marker: "universal-live-baseline"
        )
        let fingerprint = sha256(canonical)
        let startupChallenge = String(repeating: "4", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 90,
            challenge: startupChallenge,
            purpose: "startup"
        )
        var eventSequence = feedRuntimeConfigAttestation(
            canonical,
            generation: 1,
            purpose: "startup",
            commandSequence: 90,
            challenge: startupChallenge,
            firstEventSequence: 1,
            into: session
        )

        let route = MacHostTurboAdmissionRoute.universal
        XCTAssertTrue(
            route.requiresRuntimeConfigurationAttestation
        )
        let preflightChallenge = String(repeating: "5", count: 64)
        session.primeTimeScaleCommandForTesting(
            sequence: 91,
            scale: .x200,
            requiresRuntimeConfigAttestation:
                route.requiresRuntimeConfigurationAttestation
        )
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 91,
            challenge: preflightChallenge,
            purpose: "preflight",
            expectedFingerprint: fingerprint
        )
        eventSequence = feedRuntimeConfigAttestation(
            canonical,
            generation: 2,
            purpose: "preflight",
            commandSequence: 91,
            challenge: preflightChallenge,
            firstEventSequence: eventSequence,
            into: session
        )

        let applied = RuntimeControlMessage(
            sequence: eventSequence,
            gameID: request.gameID,
            type: .state,
            payload: [
                "requestedTimeScaleMilliscale": .number(2_000),
                "effectiveTimeScaleMilliscale": .number(2_000),
                "timeScaleActive": .bool(true),
                "timeScaleApplied": .bool(true),
                "commandSequence": .number(91),
                "generation": .number(12),
                "rcag": .number(2),
                "rcah": .string(fingerprint)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(applied),
            source: "mkxp-z.stdout"
        )
        eventSequence += 1
        let acknowledged = RuntimeControlMessage(
            sequence: eventSequence,
            gameID: request.gameID,
            type: .acknowledged,
            payload: [
                "command":
                    .string(
                        RuntimeControlMessageType
                            .applyTimeScale.rawValue
                    ),
                "commandSequence": .number(91),
                "generation": .number(12),
                "requestedMilliscale": .number(2_000),
                "effectiveMilliscale": .number(2_000),
                "timeScaleApplied": .bool(true),
                "rcag": .number(2),
                "rcah": .string(fingerprint)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(acknowledged),
            source: "mkxp-z.stdout"
        )

        XCTAssertFalse(session.runtimeConfigAttestationRevokedForTesting)
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .x200)
    }

    @MainActor
    func testStartupRuntimeConfigAttestationDoesNotExpireBeforeNativeControlIsReady() async throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            runtimeConfigAttestationIdleTimeoutNanoseconds:
                20_000_000
        )
        let canonical = try runtimeConfigAttestationFixture(
            marker: "cold-start"
        )
        let challenge = String(repeating: "9", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 41,
            challenge: challenge,
            purpose: "startup"
        )

        try await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertFalse(
            session.runtimeConfigAttestationRevokedForTesting
        )
        _ = feedRuntimeConfigAttestation(
            canonical,
            generation: 1,
            purpose: "startup",
            commandSequence: 41,
            challenge: challenge,
            firstEventSequence: 1,
            into: session
        )
        XCTAssertNotNil(
            session
                .validatedRuntimeConfigAttestationFingerprintForTesting
        )
        XCTAssertFalse(
            session.runtimeConfigAttestationRevokedForTesting
        )
    }

    @MainActor
    func testStartupRuntimeConfigAttestationExpiresAfterNativeControlIsReady() async throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            runtimeConfigAttestationIdleTimeoutNanoseconds:
                20_000_000
        )
        let challenge = String(repeating: "8", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 41,
            challenge: challenge,
            purpose: "startup"
        )
        let nativeReady = RuntimeControlMessage(
            sequence: 1,
            gameID: request.gameID,
            type: .controllerInventory,
            payload: [
                "devices": .array([]),
                "usedFallback": .bool(false)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(nativeReady),
            source: "mkxp-z.stdout"
        )

        try await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertTrue(
            session.runtimeConfigAttestationRevokedForTesting
        )
        XCTAssertTrue(session.diagnostics.contains(where: {
            $0.message.contains(
                "runtime_config_attestation_timeout"
            )
        }))
    }

    @MainActor
    func testNativeRuntimeConfigAttestationRejectsDuplicateGeneration() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let canonical = try runtimeConfigAttestationFixture()
        let startupChallenge = String(repeating: "b", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 7,
            challenge: startupChallenge,
            purpose: "startup"
        )
        let nextSequence = feedRuntimeConfigAttestation(
            canonical,
            generation: 1,
            purpose: "startup",
            commandSequence: 7,
            challenge: startupChallenge,
            firstEventSequence: 1,
            into: session
        )

        let preflightChallenge = String(repeating: "c", count: 64)
        session.primeTimeScaleCommandForTesting(
            sequence: 8,
            scale: .x150,
            requiresRuntimeConfigAttestation: true
        )
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 8,
            challenge: preflightChallenge,
            purpose: "preflight",
            expectedFingerprint: sha256(canonical)
        )
        let duplicateBegin = runtimeConfigAttestationBegin(
            canonical,
            generation: 1,
            purpose: "preflight",
            commandSequence: 8,
            challenge: preflightChallenge,
            eventSequence: nextSequence,
            gameID: request.gameID
        )
        session.consumeRuntimeOutput(
            controlLine(duplicateBegin),
            source: "mkxp-z.stdout"
        )

        XCTAssertTrue(
            session.runtimeConfigAttestationRevokedForTesting
        )
        XCTAssertNil(
            session
                .validatedRuntimeConfigAttestationFingerprintForTesting
        )
        XCTAssertEqual(
            session.runtimeTimeScaleRejectionReason,
            "runtime_config_attestation_malformed_begin"
        )
    }

    @MainActor
    func testNativeRuntimeConfigAttestationRejectsOutOfOrderChunk() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let canonical = try runtimeConfigAttestationFixture()
        let challenge = String(repeating: "d", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 9,
            challenge: challenge,
            purpose: "startup"
        )
        session.consumeRuntimeOutput(
            controlLine(runtimeConfigAttestationBegin(
                canonical,
                generation: 1,
                purpose: "startup",
                commandSequence: 9,
                challenge: challenge,
                eventSequence: 1,
                gameID: request.gameID
            )),
            source: "mkxp-z.stdout"
        )
        let invalidChunk = RuntimeControlMessage(
            sequence: 2,
            gameID: request.gameID,
            type: .state,
            payload: [
                "runtimeConfigAttestation": .string("chunk"),
                "g": .number(1),
                "i": .number(1),
                "d": .string(canonical.base64EncodedString())
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(invalidChunk),
            source: "mkxp-z.stdout"
        )

        XCTAssertTrue(
            session.runtimeConfigAttestationRevokedForTesting
        )
        XCTAssertTrue(session.diagnostics.contains(where: {
            $0.message.contains(
                "runtime_config_attestation_out_of_order_chunk"
            )
        }))
    }

    @MainActor
    func testNativeRuntimeConfigAttestationMutationBetweenStartupAndPreflightForcesNormalSpeed() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let startup = try runtimeConfigAttestationFixture(
            marker: "startup"
        )
        let startupChallenge = String(repeating: "e", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 10,
            challenge: startupChallenge,
            purpose: "startup"
        )
        let nextSequence = feedRuntimeConfigAttestation(
            startup,
            generation: 1,
            purpose: "startup",
            commandSequence: 10,
            challenge: startupChallenge,
            firstEventSequence: 1,
            into: session
        )

        let preflightChallenge = String(repeating: "f", count: 64)
        session.primeTimeScaleCommandForTesting(
            sequence: 11,
            scale: .x200,
            requiresRuntimeConfigAttestation: true
        )
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 11,
            challenge: preflightChallenge,
            purpose: "preflight",
            expectedFingerprint: sha256(startup)
        )
        let changed = try runtimeConfigAttestationFixture(
            marker: "changed-after-startup"
        )
        _ = feedRuntimeConfigAttestation(
            changed,
            generation: 2,
            purpose: "preflight",
            commandSequence: 11,
            challenge: preflightChallenge,
            firstEventSequence: nextSequence,
            into: session
        )

        XCTAssertTrue(
            session.runtimeConfigAttestationRevokedForTesting
        )
        XCTAssertEqual(session.requestedRuntimeTimeScale, .normal)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        XCTAssertEqual(
            session.runtimeTimeScaleRejectionReason,
            "runtime_config_attestation_preflight_changed"
        )
    }

    @MainActor
    func testNormalResetAbsorbsOnlyItsSupersededPreflightAndRejectsLateTurboCompletion() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let canonical = try runtimeConfigAttestationFixture(
            marker: "quick-release"
        )
        let nativeFingerprint = sha256(canonical)
        let startupChallenge = String(repeating: "4", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 40,
            challenge: startupChallenge,
            purpose: "startup"
        )
        let preflightFirstEventSequence =
            feedRuntimeConfigAttestation(
                canonical,
                generation: 1,
                purpose: "startup",
                commandSequence: 40,
                challenge: startupChallenge,
                firstEventSequence: 1,
                into: session
            )

        let preflightSequence: UInt64 = 41
        let resetSequence: UInt64 = 42
        let preflightChallenge = String(repeating: "5", count: 64)
        session.primeTimeScaleCommandForTesting(
            sequence: preflightSequence,
            scale: .x150,
            requiresRuntimeConfigAttestation: true
        )
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: preflightSequence,
            challenge: preflightChallenge,
            purpose: "preflight",
            expectedFingerprint: nativeFingerprint
        )
        session.supersedePendingPreflightWithNormalResetForTesting(
            resetCommandSequence: resetSequence
        )

        var eventSequence = feedRuntimeConfigAttestation(
            canonical,
            generation: 2,
            purpose: "preflight",
            commandSequence: preflightSequence,
            challenge: preflightChallenge,
            firstEventSequence: preflightFirstEventSequence,
            into: session
        )

        XCTAssertFalse(
            session.runtimeConfigAttestationRevokedForTesting
        )
        XCTAssertEqual(
            session
                .validatedRuntimeConfigAttestationFingerprintForTesting,
            nativeFingerprint
        )
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.requestedRuntimeTimeScale, .normal)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)

        let obsoleteTurboState = RuntimeControlMessage(
            sequence: eventSequence,
            gameID: request.gameID,
            type: .state,
            payload: [
                "requestedTimeScaleMilliscale": .number(1_500),
                "effectiveTimeScaleMilliscale": .number(1_500),
                "timeScaleActive": .bool(true),
                "timeScaleApplied": .bool(true),
                "commandSequence":
                    .number(Double(preflightSequence)),
                "generation": .number(9),
                "rcag": .number(2),
                "rcah": .string(nativeFingerprint)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(obsoleteTurboState),
            source: "mkxp-z.stdout"
        )
        eventSequence += 1

        // The host reports the helper's observed state truthfully, but the
        // obsolete sequence cannot complete or replace the pending x1 reset.
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .x150)
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)

        let obsoleteTurboACK = RuntimeControlMessage(
            sequence: eventSequence,
            gameID: request.gameID,
            type: .acknowledged,
            payload: [
                "command":
                    .string(
                        RuntimeControlMessageType.applyTimeScale.rawValue
                    ),
                "commandSequence":
                    .number(Double(preflightSequence)),
                "generation": .number(9),
                "requestedMilliscale": .number(1_500),
                "effectiveMilliscale": .number(1_500),
                "timeScaleApplied": .bool(true),
                "rcag": .number(2),
                "rcah": .string(nativeFingerprint)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(obsoleteTurboACK),
            source: "mkxp-z.stdout"
        )
        eventSequence += 1

        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .x150)

        let resetState = RuntimeControlMessage(
            sequence: eventSequence,
            gameID: request.gameID,
            type: .state,
            payload: [
                "requestedTimeScaleMilliscale": .number(1_000),
                "effectiveTimeScaleMilliscale": .number(1_000),
                "timeScaleActive": .bool(false),
                "timeScaleApplied": .bool(true),
                "commandSequence": .number(Double(resetSequence)),
                "generation": .number(10)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(resetState),
            source: "mkxp-z.stdout"
        )
        eventSequence += 1

        let resetACK = RuntimeControlMessage(
            sequence: eventSequence,
            gameID: request.gameID,
            type: .acknowledged,
            payload: [
                "command":
                    .string(
                        RuntimeControlMessageType.applyTimeScale.rawValue
                    ),
                "commandSequence": .number(Double(resetSequence)),
                "generation": .number(10),
                "requestedMilliscale": .number(1_000),
                "effectiveMilliscale": .number(1_000),
                "timeScaleApplied": .bool(true)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(resetACK),
            source: "mkxp-z.stdout"
        )

        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.requestedRuntimeTimeScale, .normal)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        XCTAssertNil(session.runtimeTimeScaleRejectionReason)
        XCTAssertFalse(
            session.runtimeConfigAttestationRevokedForTesting
        )
    }

    @MainActor
    func testNormalResetCannotHideMutationInSupersededPreflight() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let canonical = try runtimeConfigAttestationFixture(
            marker: "before-quick-release"
        )
        let startupChallenge = String(repeating: "6", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 50,
            challenge: startupChallenge,
            purpose: "startup"
        )
        let preflightFirstEventSequence =
            feedRuntimeConfigAttestation(
                canonical,
                generation: 1,
                purpose: "startup",
                commandSequence: 50,
                challenge: startupChallenge,
                firstEventSequence: 1,
                into: session
            )

        let preflightChallenge = String(repeating: "7", count: 64)
        session.primeTimeScaleCommandForTesting(
            sequence: 51,
            scale: .x200,
            requiresRuntimeConfigAttestation: true
        )
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 51,
            challenge: preflightChallenge,
            purpose: "preflight",
            expectedFingerprint: sha256(canonical)
        )
        session.supersedePendingPreflightWithNormalResetForTesting(
            resetCommandSequence: 52
        )

        let changed = try runtimeConfigAttestationFixture(
            marker: "mutated-during-quick-release"
        )
        _ = feedRuntimeConfigAttestation(
            changed,
            generation: 2,
            purpose: "preflight",
            commandSequence: 51,
            challenge: preflightChallenge,
            firstEventSequence: preflightFirstEventSequence,
            into: session
        )

        XCTAssertTrue(
            session.runtimeConfigAttestationRevokedForTesting
        )
        XCTAssertNil(
            session
                .validatedRuntimeConfigAttestationFingerprintForTesting
        )
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.requestedRuntimeTimeScale, .normal)
        XCTAssertEqual(
            session.runtimeTimeScaleRejectionReason,
            "runtime_config_attestation_preflight_changed"
        )
    }

    @MainActor
    func testAcknowledgedNormalResetCanPrecedeExactSupersededPreflightEnd() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let canonical = try runtimeConfigAttestationFixture(
            marker: "defensive-reordering"
        )
        let startupChallenge = String(repeating: "8", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 70,
            challenge: startupChallenge,
            purpose: "startup"
        )
        var eventSequence = feedRuntimeConfigAttestation(
            canonical,
            generation: 1,
            purpose: "startup",
            commandSequence: 70,
            challenge: startupChallenge,
            firstEventSequence: 1,
            into: session
        )

        let preflightChallenge = String(repeating: "9", count: 64)
        session.primeTimeScaleCommandForTesting(
            sequence: 71,
            scale: .x125,
            requiresRuntimeConfigAttestation: true
        )
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 71,
            challenge: preflightChallenge,
            purpose: "preflight",
            expectedFingerprint: sha256(canonical)
        )
        session.supersedePendingPreflightWithNormalResetForTesting(
            resetCommandSequence: 72
        )

        let resetState = RuntimeControlMessage(
            sequence: eventSequence,
            gameID: request.gameID,
            type: .state,
            payload: [
                "requestedTimeScaleMilliscale": .number(1_000),
                "effectiveTimeScaleMilliscale": .number(1_000),
                "timeScaleActive": .bool(false),
                "timeScaleApplied": .bool(true),
                "commandSequence": .number(72),
                "generation": .number(11)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(resetState),
            source: "mkxp-z.stdout"
        )
        eventSequence += 1

        let resetACK = RuntimeControlMessage(
            sequence: eventSequence,
            gameID: request.gameID,
            type: .acknowledged,
            payload: [
                "command":
                    .string(
                        RuntimeControlMessageType.applyTimeScale.rawValue
                    ),
                "commandSequence": .number(72),
                "generation": .number(11),
                "requestedMilliscale": .number(1_000),
                "effectiveMilliscale": .number(1_000),
                "timeScaleApplied": .bool(true)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(resetACK),
            source: "mkxp-z.stdout"
        )
        eventSequence += 1

        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        XCTAssertFalse(
            session.runtimeConfigAttestationRevokedForTesting
        )
        // The old turbo preflight is still in flight, so this x1 does not
        // make later resets lenient.
        XCTAssertTrue(
            session.helperMayHaveLeftNormalTimeScaleForTesting
        )

        _ = feedRuntimeConfigAttestation(
            canonical,
            generation: 2,
            purpose: "preflight",
            commandSequence: 71,
            challenge: preflightChallenge,
            firstEventSequence: eventSequence,
            into: session
        )

        XCTAssertFalse(
            session.runtimeConfigAttestationRevokedForTesting
        )
        XCTAssertEqual(
            session
                .validatedRuntimeConfigAttestationFingerprintForTesting,
            sha256(canonical)
        )
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.requestedRuntimeTimeScale, .normal)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
    }

    @MainActor
    func testRepeatedNormalResetKeepsOriginalCorrelationAndIgnoresObsoleteACK() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        session.primeTimeScaleCommandForTesting(
            sequence: 81,
            scale: .x150,
            requiresRuntimeConfigAttestation: true
        )
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 81,
            challenge: String(repeating: "a", count: 64),
            purpose: "preflight",
            expectedFingerprint: String(repeating: "b", count: 64)
        )
        session.supersedePendingPreflightWithNormalResetForTesting(
            resetCommandSequence: 82
        )

        session.deactivateCertifiedTimeScale()
        session.deactivateCertifiedTimeScale()

        XCTAssertEqual(
            session.pendingTimeScaleCommandSequenceForTesting,
            82
        )
        XCTAssertEqual(
            session.supersededRuntimeConfigResetSequenceForTesting,
            82
        )
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)

        let obsoleteTurboACK = RuntimeControlMessage(
            sequence: 1,
            gameID: request.gameID,
            type: .acknowledged,
            payload: [
                "command":
                    .string(
                        RuntimeControlMessageType.applyTimeScale.rawValue
                    ),
                "commandSequence": .number(81),
                "generation": .number(12),
                "requestedMilliscale": .number(1_500),
                "effectiveMilliscale": .number(1_500),
                "timeScaleApplied": .bool(true)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(obsoleteTurboACK),
            source: "mkxp-z.stdout"
        )

        XCTAssertEqual(
            session.pendingTimeScaleCommandSequenceForTesting,
            82
        )
        XCTAssertEqual(
            session.supersededRuntimeConfigResetSequenceForTesting,
            82
        )
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        XCTAssertNil(session.runtimeTimeScaleRejectionReason)
        XCTAssertFalse(
            session.runtimeConfigAttestationRevokedForTesting
        )
    }

    @MainActor
    func testLifecycleBoundarySendsOneCorrelatedResetEvenWhenHostLooksNormal() {
        let request = makeRequest()
        var sentMessages: [RuntimeControlMessage] = []
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            controlWriteStrategy: { message, _ in
                sentMessages.append(message)
            }
        )

        XCTAssertEqual(session.requestedRuntimeTimeScale, .normal)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        session.deactivateHostTimeScale()
        session.deactivateHostTimeScale()

        XCTAssertEqual(sentMessages.count, 1)
        XCTAssertEqual(sentMessages.first?.type, .applyTimeScale)
        XCTAssertEqual(
            sentMessages.first?.payload["milliscale"],
            .number(1_000)
        )
        XCTAssertEqual(
            session.pendingTimeScaleCommandSequenceForTesting,
            sentMessages.first?.sequence
        )
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
    }

    /// mkxp-z only confirms a time-scale command inside Graphics.update, so a
    /// game that takes seconds to draw its first frame used to be closed by
    /// the launch-time x1 reset's one-second deadline.
    @MainActor
    func testLaunchTimeResetDeadlineWaitsForFirstFrame() async throws {
        let recorder = ControlWriteRecorder()
        let session = try await startSessionWithFakeHelper(
            recorder: recorder
        )
        let resetSequence = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )

        // A slow boot: several deadlines pass before the first frame.
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        assertRunning(session, pid: 42)
        XCTAssertFalse(session.diagnostics.contains(where: {
            $0.message.contains("time_scale_reset_timeout")
        }))
        try await waitForDiagnostic(
            "time_scale_reset_deadline_deferred reason=awaiting_first_frame sequence=\(resetSequence)",
            in: session
        )

        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] first_frame_presented",
            source: "mkxp-z.stdout"
        )

        // From the first frame on the deadline runs, but on a helper that
        // never left ×1 it only reports: the reset stays pending (turbo
        // closed) and the game keeps running.
        try await waitForDiagnostic(
            "time_scale_reset_deadline_started reason=first_frame_presented sequence=\(resetSequence)",
            in: session
        )
        try await waitForDiagnostic(
            "time_scale_reset_slow reason=unconfirmed_after_deadline action=keep_helper helper=never_left_normal sequence=\(resetSequence)",
            in: session
        )
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        assertRunning(session, pid: 42)
        XCTAssertFalse(session.diagnostics.contains(where: {
            $0.message.contains("time_scale_reset_unconfirmed")
        }))
        await session.stop(reason: .userClosedGame)
    }

    @MainActor
    func testLaunchTimeResetConfirmedDuringSlowBootKeepsHelperRunning()
        async throws {
        let recorder = ControlWriteRecorder()
        let session = try await startSessionWithFakeHelper(
            recorder: recorder
        )
        let resetSequence = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        try await Task.sleep(nanoseconds: 100_000_000)

        // The helper sends its readback and ACK from the first
        // Graphics.update, before the first-frame milestone line.
        _ = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: resetSequence,
            generation: 1,
            firstEventSequence: 1,
            into: session
        )
        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] first_frame_presented",
            source: "mkxp-z.stdout"
        )
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        XCTAssertNil(session.runtimeTimeScaleRejectionReason)
        XCTAssertTrue(session.isRuntimeReadyForHostTimeScale)
        assertRunning(session, pid: 42)
        XCTAssertFalse(session.diagnostics.contains(where: {
            $0.message.contains("time_scale_readback_rejected") ||
                $0.message.contains("time_scale_reset_unconfirmed")
        }))
        await session.stop(reason: .userClosedGame)
    }

    @MainActor
    func testTurboCommandDuringPlayKeepsFailClosedDeadline() async throws {
        let recorder = ControlWriteRecorder()
        let session = try await startSessionWithFakeHelper(
            recorder: recorder
        )
        let resetSequence = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        _ = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: resetSequence,
            generation: 1,
            firstEventSequence: 1,
            into: session
        )
        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] first_frame_presented",
            source: "mkxp-z.stdout"
        )
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)

        session.primeTimeScaleCommandForTesting(
            sequence: 90,
            scale: .x150,
            armWatchdog: true
        )
        let sentBeforeTimeout = recorder.messages.count

        try await waitForDiagnostic(
            "time_scale_readback_rejected reason=time_scale_ack_timeout",
            in: session
        )
        let emergencyReset = try XCTUnwrap(
            recorder.messages.dropFirst(sentBeforeTimeout).first
        )
        XCTAssertEqual(emergencyReset.type, .applyTimeScale)
        XCTAssertEqual(emergencyReset.payload["milliscale"], .number(1_000))
        try await waitForDiagnostic(
            "time_scale_reset_unconfirmed reason=time_scale_reset_timeout action=terminate_helper",
            in: session
        )
        await session.stop(reason: .userClosedGame)
    }

    /// The deferral covers only a helper that is still on its start-up ×1
    /// clock: once any other factor was sent, an x1 reset keeps its deadline
    /// even before the first frame.
    @MainActor
    func testResetAfterTurboCommandIsNotDeferredBeforeFirstFrame()
        async throws {
        let recorder = ControlWriteRecorder()
        let session = try await startSessionWithFakeHelper(
            recorder: recorder
        )
        session.primeTimeScaleCommandForTesting(
            sequence: 90,
            scale: .x150,
            armWatchdog: true
        )

        try await waitForDiagnostic(
            "time_scale_readback_rejected reason=time_scale_ack_timeout",
            in: session
        )
        try await waitForDiagnostic(
            "time_scale_reset_unconfirmed reason=time_scale_reset_timeout action=terminate_helper",
            in: session
        )
        XCTAssertNil(session.logSummary.firstFramePresentedAt)
        await session.stop(reason: .userClosedGame)
    }

    /// Focus loss sends a fresh x1 reset during play. A game that is busy in
    /// Ruby (map load, save, Essentials compile) does not reach
    /// Graphics.update for seconds, so mkxp-z cannot confirm it. A helper
    /// that was never sent another factor is still on ×1: it must not be
    /// closed, and turbo stays blocked until the late confirmation arrives.
    @MainActor
    func testResetDuringBlockedPlayKeepsHelperThatNeverLeftNormal()
        async throws {
        let recorder = ControlWriteRecorder()
        let session = try await startSessionWithFakeHelper(
            recorder: recorder
        )
        let launchReset = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        var nextEvent = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: launchReset,
            generation: 1,
            firstEventSequence: 1,
            into: session
        )
        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] first_frame_presented",
            source: "mkxp-z.stdout"
        )
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)

        session.deactivateHostTimeScale()
        let midPlayReset = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        XCTAssertNotEqual(midPlayReset, launchReset)
        XCTAssertEqual(recorder.messages.last?.type, .applyTimeScale)
        XCTAssertEqual(
            recorder.messages.last?.payload["milliscale"],
            .number(1_000)
        )

        // Several deadlines pass while the game's Ruby thread is busy.
        try await waitForDiagnostic(
            "time_scale_reset_slow reason=unconfirmed_after_deadline action=keep_helper helper=never_left_normal sequence=\(midPlayReset)",
            in: session
        )
        try await Task.sleep(nanoseconds: 100_000_000)
        assertRunning(session, pid: 42)
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        XCTAssertFalse(session.diagnostics.contains(where: {
            $0.message.contains("time_scale_reset_unconfirmed") ||
                $0.message.contains("time_scale_readback_rejected")
        }))

        // Turbo stays closed while the reset is unconfirmed.
        let sentBeforeTurbo = recorder.messages.count
        let activated = await session.activateCertifiedTimeScale(.x150)
        XCTAssertFalse(activated)
        XCTAssertEqual(recorder.messages.count, sentBeforeTurbo)
        XCTAssertEqual(
            session.pendingTimeScaleCommandSequenceForTesting,
            midPlayReset
        )

        // The game reaches Graphics.update again and confirms ×1.
        nextEvent = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: midPlayReset,
            generation: 2,
            firstEventSequence: nextEvent,
            into: session
        )
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        XCTAssertNil(session.runtimeTimeScaleRejectionReason)
        assertRunning(session, pid: 42)
        await session.stop(reason: .userClosedGame)
    }

    /// Opening the settings sends x1 and pause together; neither may close a
    /// game that is busy in Ruby while the helper never left ×1.
    @MainActor
    func testSettingsPauseDuringBlockedPlayKeepsHelperThatNeverLeftNormal()
        async throws {
        let recorder = ControlWriteRecorder()
        let session = try await startSessionWithFakeHelper(
            recorder: recorder
        )
        let launchReset = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        let nextEvent = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: launchReset,
            generation: 1,
            firstEventSequence: 1,
            into: session
        )
        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] first_frame_presented",
            source: "mkxp-z.stdout"
        )
        let sentBeforeSettings = recorder.messages.count

        session.pauseRuntimeForSettings()
        XCTAssertEqual(
            recorder.messages.dropFirst(sentBeforeSettings).map(\.type),
            [.applyTimeScale, .pause]
        )
        let settingsReset = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )

        try await Task.sleep(nanoseconds: 150_000_000)
        assertRunning(session, pid: 42)
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        XCTAssertFalse(session.diagnostics.contains(where: {
            $0.message.contains("time_scale_reset_unconfirmed")
        }))

        _ = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: settingsReset,
            generation: 2,
            firstEventSequence: nextEvent,
            into: session
        )
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        assertRunning(session, pid: 42)
        await session.stop(reason: .userClosedGame)
    }

    /// Turbo ON and OFF, both confirmed, leave the helper on ×1 again. A
    /// later reset that a game busy in Ruby cannot confirm must not close it:
    /// it only reports, and turbo stays blocked until the late ACK. Sending
    /// turbo again brings the fail-closed deadline back.
    @MainActor
    func testResetDuringBlockedPlayAfterConfirmedTurboOffKeepsHelper()
        async throws {
        let recorder = ControlWriteRecorder()
        let session = try await startSessionWithFakeHelper(
            recorder: recorder
        )
        let launchReset = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        var nextEvent = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: launchReset,
            generation: 1,
            firstEventSequence: 1,
            into: session
        )
        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] first_frame_presented",
            source: "mkxp-z.stdout"
        )
        // The launch reset of a helper that never left ×1 changes nothing.
        XCTAssertFalse(session.diagnostics.contains(where: {
            $0.message.hasPrefix("time_scale_normal_confirmed")
        }))
        session.primeTimeScaleCommandForTesting(
            sequence: 90,
            scale: .x150,
            armWatchdog: true
        )
        nextEvent = feedAppliedTimeScale(
            milliscale: 1_500,
            commandSequence: 90,
            generation: 2,
            firstEventSequence: nextEvent,
            into: session
        )
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .x150)
        XCTAssertTrue(
            session.helperMayHaveLeftNormalTimeScaleForTesting
        )

        // Turbo OFF, confirmed: the helper is back on ×1.
        session.deactivateHostTimeScale()
        let turboOff = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        nextEvent = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: turboOff,
            generation: 3,
            firstEventSequence: nextEvent,
            into: session
        )
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertFalse(
            session.helperMayHaveLeftNormalTimeScaleForTesting
        )
        XCTAssertTrue(session.diagnostics.contains(where: {
            $0.message ==
                "time_scale_normal_confirmed action=lenient_reset_deadline sequence=\(turboOff)"
        }))

        // A later focus-loss reset lands while the game is busy in Ruby.
        session.deactivateHostTimeScale()
        let blockedReset = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        XCTAssertNotEqual(blockedReset, turboOff)
        try await waitForDiagnostic(
            "time_scale_reset_slow reason=unconfirmed_after_deadline action=keep_helper helper=confirmed_normal sequence=\(blockedReset)",
            in: session
        )
        try await Task.sleep(nanoseconds: 100_000_000)
        assertRunning(session, pid: 42)
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        XCTAssertFalse(session.diagnostics.contains(where: {
            $0.message.contains("time_scale_reset_unconfirmed") ||
                $0.message.contains("time_scale_readback_rejected")
        }))

        // Turbo stays closed while the reset is unconfirmed.
        let sentBeforeTurbo = recorder.messages.count
        let activated = await session.activateCertifiedTimeScale(.x150)
        XCTAssertFalse(activated)
        XCTAssertEqual(recorder.messages.count, sentBeforeTurbo)

        // The game reaches Graphics.update again and confirms ×1.
        nextEvent = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: blockedReset,
            generation: 4,
            firstEventSequence: nextEvent,
            into: session
        )
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        assertRunning(session, pid: 42)

        // Turbo ON again: the next unconfirmed reset fails closed.
        session.primeTimeScaleCommandForTesting(
            sequence: 95,
            scale: .x150,
            armWatchdog: true
        )
        _ = feedAppliedTimeScale(
            milliscale: 1_500,
            commandSequence: 95,
            generation: 5,
            firstEventSequence: nextEvent,
            into: session
        )
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .x150)
        session.deactivateHostTimeScale()
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        try await waitForDiagnostic(
            "time_scale_reset_unconfirmed reason=time_scale_reset_timeout action=terminate_helper",
            in: session
        )
        await session.stop(reason: .userClosedGame)
    }

    /// A reset sent while a confirmed turbo is active may be hiding that
    /// turbo, so it keeps its fail-closed deadline.
    @MainActor
    func testResetDuringPlayWhileTurboIsActiveKeepsFailClosedDeadline()
        async throws {
        let recorder = ControlWriteRecorder()
        let session = try await startSessionWithFakeHelper(
            recorder: recorder
        )
        let launchReset = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        let nextEvent = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: launchReset,
            generation: 1,
            firstEventSequence: 1,
            into: session
        )
        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] first_frame_presented",
            source: "mkxp-z.stdout"
        )
        session.primeTimeScaleCommandForTesting(
            sequence: 90,
            scale: .x150,
            armWatchdog: true
        )
        _ = feedAppliedTimeScale(
            milliscale: 1_500,
            commandSequence: 90,
            generation: 2,
            firstEventSequence: nextEvent,
            into: session
        )
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .x150)
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)

        // A focus-loss reset that nobody confirms closes it.
        session.deactivateHostTimeScale()
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        try await waitForDiagnostic(
            "time_scale_reset_unconfirmed reason=time_scale_reset_timeout action=terminate_helper",
            in: session
        )
        XCTAssertFalse(session.diagnostics.contains(where: {
            $0.message.hasPrefix("time_scale_reset_slow")
        }))
        await session.stop(reason: .userClosedGame)
    }

    /// After the host rejected the helper's readback, a confirmed emergency
    /// reset does not bring the lenient deadline back: later resets that
    /// nobody confirms still close the game.
    @MainActor
    func testConfirmedEmergencyResetKeepsLaterResetsFailClosed()
        async throws {
        let recorder = ControlWriteRecorder()
        let session = try await startSessionWithFakeHelper(
            recorder: recorder
        )
        let launchReset = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        var nextEvent = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: launchReset,
            generation: 1,
            firstEventSequence: 1,
            into: session
        )
        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] first_frame_presented",
            source: "mkxp-z.stdout"
        )
        session.primeTimeScaleCommandForTesting(
            sequence: 90,
            scale: .x150
        )
        // The helper reports a factor nobody asked for.
        nextEvent = feedAppliedTimeScale(
            milliscale: 1_250,
            commandSequence: 90,
            generation: 2,
            firstEventSequence: nextEvent,
            into: session
        )
        XCTAssertTrue(session.diagnostics.contains(where: {
            $0.message ==
                "time_scale_readback_rejected reason=mismatched_time_scale_state"
        }))
        let emergencyReset = try XCTUnwrap(
            session.pendingTimeScaleCommandSequenceForTesting
        )
        XCTAssertNotEqual(emergencyReset, 90)
        XCTAssertEqual(recorder.messages.last?.type, .applyTimeScale)
        XCTAssertEqual(
            recorder.messages.last?.payload["milliscale"],
            .number(1_000)
        )

        nextEvent = feedAppliedTimeScale(
            milliscale: 1_000,
            commandSequence: emergencyReset,
            generation: 3,
            firstEventSequence: nextEvent,
            into: session
        )
        XCTAssertFalse(session.isRuntimeTimeScaleCommandPending)
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .normal)
        XCTAssertTrue(
            session.helperMayHaveLeftNormalTimeScaleForTesting
        )
        XCTAssertFalse(session.diagnostics.contains(where: {
            $0.message.hasPrefix("time_scale_normal_confirmed")
        }))
        assertRunning(session, pid: 42)

        session.deactivateHostTimeScale()
        XCTAssertTrue(session.isRuntimeTimeScaleCommandPending)
        try await waitForDiagnostic(
            "time_scale_reset_unconfirmed reason=time_scale_reset_timeout action=terminate_helper",
            in: session
        )
        XCTAssertFalse(session.diagnostics.contains(where: {
            $0.message.hasPrefix("time_scale_reset_slow")
        }))
        await session.stop(reason: .userClosedGame)
    }

    @MainActor
    func testNetworkConsentWaitsForThePlayerAndRemembersTheAnswer() async {
        let request = makeRequest()
        let store = GameInternetPermissionStore()
        store.setPermission(nil, for: request.gameID)
        defer { store.setPermission(nil, for: request.gameID) }
        var sentMessages: [RuntimeControlMessage] = []
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            controlWriteStrategy: { message, _ in
                sentMessages.append(message)
            }
        )
        let asked = expectation(forNotification: .rgssNetworkConsentRequested, object: session)

        session.consumeRuntimeOutput(
            controlLine(RuntimeControlMessage(
                sequence: 1,
                gameID: request.gameID,
                type: .networkConsentRequested,
                payload: ["destination": .string("pastebin.com")]
            )),
            source: "mkxp-z.stdout"
        )
        await fulfillment(of: [asked], timeout: 1)
        XCTAssertEqual(session.pendingNetworkConsentDestination, "pastebin.com")
        XCTAssertTrue(sentMessages.isEmpty)

        session.answerNetworkConsent(allowed: true)
        XCTAssertNil(session.pendingNetworkConsentDestination)
        XCTAssertEqual(sentMessages.map(\.type), [.answerNetworkConsent])
        XCTAssertEqual(sentMessages.first?.payload["allowed"], .bool(true))
        XCTAssertEqual(store.permission(for: request.gameID), .allowed)
    }

    @MainActor
    func testUniversalAdmissionPauseRequiresExactStateAndACK() async {
        let request = makeRequest()
        var sentMessages: [RuntimeControlMessage] = []
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            controlWriteStrategy: { message, _ in
                sentMessages.append(message)
            },
            runtimePauseConfirmationTimeoutNanoseconds:
                250_000_000
        )

        let confirmation = Task { @MainActor in
            await session
                .confirmRuntimePausedForUniversalTurboAdmission()
        }
        for _ in 0..<100
        where session.pendingRuntimePauseCommandSequenceForTesting ==
            nil {
            await Task.yield()
        }
        guard let pauseSequence =
                session.pendingRuntimePauseCommandSequenceForTesting
        else {
            XCTFail("The pause command was not published")
            confirmation.cancel()
            return
        }
        XCTAssertEqual(
            sentMessages.map(\.type),
            [.applyTimeScale, .pause]
        )

        session.consumeRuntimeOutput(
            controlLine(RuntimeControlMessage(
                sequence: 1,
                gameID: request.gameID,
                type: .state,
                payload: [
                    "paused": .bool(true),
                    "commandSequence":
                        .number(Double(pauseSequence))
                ]
            )),
            source: "mkxp-z.stdout"
        )
        XCTAssertFalse(session.runtimePausedForSettingsForTesting)

        session.consumeRuntimeOutput(
            controlLine(RuntimeControlMessage(
                sequence: 2,
                gameID: request.gameID,
                type: .acknowledged,
                payload: [
                    "command": .string(
                        RuntimeControlMessageType.pause.rawValue
                    ),
                    "commandSequence":
                        .number(Double(pauseSequence))
                ]
            )),
            source: "mkxp-z.stdout"
        )

        let didConfirm = await confirmation.value
        XCTAssertTrue(didConfirm)
        XCTAssertTrue(session.runtimePausedForSettingsForTesting)
        XCTAssertNil(
            session.pendingRuntimePauseCommandSequenceForTesting
        )
    }

    @MainActor
    func testStalePausedStateCannotAuthorizeUniversalBackup() async {
        let request = makeRequest()
        var sentMessages: [RuntimeControlMessage] = []
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            controlWriteStrategy: { message, _ in
                sentMessages.append(message)
            },
            runtimePauseConfirmationTimeoutNanoseconds:
                30_000_000
        )

        let confirmation = Task { @MainActor in
            await session
                .confirmRuntimePausedForUniversalTurboAdmission()
        }
        for _ in 0..<100
        where session.pendingRuntimePauseCommandSequenceForTesting ==
            nil {
            await Task.yield()
        }
        guard let pauseSequence =
                session.pendingRuntimePauseCommandSequenceForTesting
        else {
            XCTFail("The pause command was not published")
            confirmation.cancel()
            return
        }

        session.consumeRuntimeOutput(
            controlLine(RuntimeControlMessage(
                sequence: 1,
                gameID: request.gameID,
                type: .state,
                payload: [
                    "paused": .bool(true),
                    "commandSequence":
                        .number(Double(pauseSequence - 1))
                ]
            )),
            source: "mkxp-z.stdout"
        )
        session.consumeRuntimeOutput(
            controlLine(RuntimeControlMessage(
                sequence: 2,
                gameID: request.gameID,
                type: .acknowledged,
                payload: [
                    "command": .string(
                        RuntimeControlMessageType.pause.rawValue
                    ),
                    "commandSequence":
                        .number(Double(pauseSequence))
                ]
            )),
            source: "mkxp-z.stdout"
        )

        let didConfirm = await confirmation.value
        XCTAssertFalse(didConfirm)
        XCTAssertFalse(session.runtimePausedForSettingsForTesting)
        XCTAssertEqual(
            session
                .runtimePauseConfirmationFailureReasonForTesting,
            "runtime_pause_confirmation_timeout"
        )
        XCTAssertEqual(sentMessages.last?.type, .resume)
    }

    @MainActor
    func testPausedStateWithoutACKTimesOutFailClosed() async {
        let request = makeRequest()
        var sentMessages: [RuntimeControlMessage] = []
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            controlWriteStrategy: { message, _ in
                sentMessages.append(message)
            },
            runtimePauseConfirmationTimeoutNanoseconds:
                30_000_000
        )

        let confirmation = Task { @MainActor in
            await session
                .confirmRuntimePausedForUniversalTurboAdmission()
        }
        for _ in 0..<100
        where session.pendingRuntimePauseCommandSequenceForTesting ==
            nil {
            await Task.yield()
        }
        guard let pauseSequence =
                session.pendingRuntimePauseCommandSequenceForTesting
        else {
            XCTFail("The pause command was not published")
            confirmation.cancel()
            return
        }
        session.consumeRuntimeOutput(
            controlLine(RuntimeControlMessage(
                sequence: 1,
                gameID: request.gameID,
                type: .state,
                payload: [
                    "paused": .bool(true),
                    "commandSequence":
                        .number(Double(pauseSequence))
                ]
            )),
            source: "mkxp-z.stdout"
        )

        let didConfirm = await confirmation.value
        XCTAssertFalse(didConfirm)
        XCTAssertFalse(session.runtimePausedForSettingsForTesting)
        XCTAssertEqual(
            session
                .runtimePauseConfirmationFailureReasonForTesting,
            "runtime_pause_confirmation_timeout"
        )
        XCTAssertEqual(sentMessages.last?.type, .resume)
    }

    @MainActor
    func testResumeInvalidatesPendingPauseConfirmation() async {
        let request = makeRequest()
        var sentMessages: [RuntimeControlMessage] = []
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            controlWriteStrategy: { message, _ in
                sentMessages.append(message)
            },
            runtimePauseConfirmationTimeoutNanoseconds:
                250_000_000
        )

        let confirmation = Task { @MainActor in
            await session
                .confirmRuntimePausedForUniversalTurboAdmission()
        }
        for _ in 0..<100
        where session.pendingRuntimePauseCommandSequenceForTesting ==
            nil {
            await Task.yield()
        }
        XCTAssertNotNil(
            session.pendingRuntimePauseCommandSequenceForTesting
        )

        session.resumeRuntimeAfterSettings()

        let didConfirm = await confirmation.value
        XCTAssertFalse(didConfirm)
        XCTAssertNil(
            session.pendingRuntimePauseCommandSequenceForTesting
        )
        XCTAssertFalse(session.runtimePausedForSettingsForTesting)
        XCTAssertEqual(sentMessages.last?.type, .resume)
    }

    @MainActor
    func testCancellationInvalidatesPendingPauseConfirmation() async {
        let request = makeRequest()
        var sentMessages: [RuntimeControlMessage] = []
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            controlWriteStrategy: { message, _ in
                sentMessages.append(message)
            },
            runtimePauseConfirmationTimeoutNanoseconds:
                250_000_000
        )

        let confirmation = Task { @MainActor in
            await session
                .confirmRuntimePausedForUniversalTurboAdmission()
        }
        for _ in 0..<100
        where session.pendingRuntimePauseCommandSequenceForTesting ==
            nil {
            await Task.yield()
        }
        XCTAssertNotNil(
            session.pendingRuntimePauseCommandSequenceForTesting
        )

        confirmation.cancel()

        let didConfirm = await confirmation.value
        XCTAssertFalse(didConfirm)
        XCTAssertNil(
            session.pendingRuntimePauseCommandSequenceForTesting
        )
        XCTAssertFalse(session.runtimePausedForSettingsForTesting)
        XCTAssertEqual(
            session
                .runtimePauseConfirmationFailureReasonForTesting,
            "runtime_pause_confirmation_cancelled"
        )
        XCTAssertEqual(sentMessages.last?.type, .resume)
    }

    @MainActor
    func testStopInvalidatesPendingPauseConfirmation() async {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            controlWriteStrategy: { _, _ in },
            runtimePauseConfirmationTimeoutNanoseconds:
                250_000_000
        )

        let confirmation = Task { @MainActor in
            await session
                .confirmRuntimePausedForUniversalTurboAdmission()
        }
        for _ in 0..<100
        where session.pendingRuntimePauseCommandSequenceForTesting ==
            nil {
            await Task.yield()
        }
        XCTAssertNotNil(
            session.pendingRuntimePauseCommandSequenceForTesting
        )

        await session.stop(reason: .userClosedGame)

        let didConfirm = await confirmation.value
        XCTAssertFalse(didConfirm)
        XCTAssertNil(
            session.pendingRuntimePauseCommandSequenceForTesting
        )
        XCTAssertFalse(session.runtimePausedForSettingsForTesting)
    }

    @MainActor
    func testTurboReadbackBeforeNativePreflightAttestationFailsClosed() throws {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 }
        )
        let canonical = try runtimeConfigAttestationFixture()
        let startupChallenge = String(repeating: "1", count: 64)
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 20,
            challenge: startupChallenge,
            purpose: "startup"
        )
        let nextSequence = feedRuntimeConfigAttestation(
            canonical,
            generation: 1,
            purpose: "startup",
            commandSequence: 20,
            challenge: startupChallenge,
            firstEventSequence: 1,
            into: session
        )
        session.primeTimeScaleCommandForTesting(
            sequence: 21,
            scale: .x125,
            requiresRuntimeConfigAttestation: true
        )
        session.primeRuntimeConfigAttestationForTesting(
            commandSequence: 21,
            challenge: String(repeating: "2", count: 64),
            purpose: "preflight",
            expectedFingerprint: sha256(canonical)
        )
        let prematureState = RuntimeControlMessage(
            sequence: nextSequence,
            gameID: request.gameID,
            type: .state,
            payload: [
                "requestedTimeScaleMilliscale": .number(1_250),
                "effectiveTimeScaleMilliscale": .number(1_250),
                "timeScaleActive": .bool(true),
                "timeScaleApplied": .bool(true),
                "commandSequence": .number(21),
                "generation": .number(1)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(prematureState),
            source: "mkxp-z.stdout"
        )

        XCTAssertEqual(session.requestedRuntimeTimeScale, .normal)
        // Do not lie about a helper that already reported turbo: the host
        // requests an emergency x1 reset (or terminates it) while retaining
        // the last observed effective value until that reset is confirmed.
        XCTAssertEqual(session.effectiveRuntimeTimeScale, .x125)
        XCTAssertEqual(
            session.runtimeTimeScaleRejectionReason,
            "time_scale_state_before_native_attestation"
        )
    }

    @MainActor
    func testPokemonAnilHostUpdateEventRequiresPreparedCertifiedProfile() async throws {
        let probe = NotificationIDProbe()
        let token = NotificationCenter.default.addObserver(
            forName: .pokemonAnilUpdateRequested,
            object: nil,
            queue: nil
        ) { notification in
            if let gameID = notification.object as? UUID {
                probe.append(gameID)
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let event = "RGSS Ruby telemetry: host_update_request game=pokemon_anil"

        let otherRequest = makeRequest()
        let otherPrepared = makePreparedLaunch(
            for: otherRequest,
            certifiedProfile: "pokemon_z"
        )
        let otherSession = RGSSLaunchSession(
            request: otherRequest,
            prepareOperation: { _ in otherPrepared },
            processStartStrategy: { _, _ in 1 }
        )
        try await otherSession.prepareIfNeeded()
        otherSession.consumeRuntimeOutput(event)

        XCTAssertTrue(probe.values.isEmpty)
        XCTAssertTrue(otherSession.diagnostics.contains(where: {
            $0.source == "native_updater_bridge_rejected"
        }))

        let anilRequest = makeRequest()
        let anilPrepared = makePreparedLaunch(
            for: anilRequest,
            certifiedProfile: "pokemon_anil"
        )
        let anilSession = RGSSLaunchSession(
            request: anilRequest,
            prepareOperation: { _ in anilPrepared },
            processStartStrategy: { _, _ in 1 }
        )
        try await anilSession.prepareIfNeeded()
        anilSession.consumeRuntimeOutput("warning: \(event) was mentioned but not emitted")
        XCTAssertTrue(probe.values.isEmpty)
        anilSession.consumeRuntimeOutput(event)

        XCTAssertEqual(probe.values, [anilRequest.gameID])
        XCTAssertTrue(anilSession.diagnostics.contains(where: {
            $0.source == "native_updater_bridge"
        }))
    }

    func testSaveSignatureIsStableAndChangesWithRealFileContent() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let save = root.appendingPathComponent("Game.rxdata")
        try Data("first".utf8).write(to: save)
        let first = try RGSSLaunchSession.saveContentSignature(at: root)
        let repeated = try RGSSLaunchSession.saveContentSignature(at: root)
        XCTAssertEqual(first, repeated)

        try Data("second".utf8).write(to: save)
        XCTAssertNotEqual(first, try RGSSLaunchSession.saveContentSignature(at: root))
    }

    private func makeRequest() -> LaunchRequest {
        let root = FileManager.default.temporaryDirectory
        return LaunchRequest(
            gameID: UUID(),
            gameTitle: "Control Fixture",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: root,
            entrypointURL: nil,
            runtimeProfile: .default(for: .rgssXP),
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: .ruby18,
            runtimeRecommendationReason: nil,
            compatibilityProfile: .default(pokemonEssentialsLikely: false),
            rtpURL: nil,
            saveLocation: .sandbox(root.appendingPathComponent(UUID().uuidString, isDirectory: true))
        )
    }

    private func controlLine(_ message: RuntimeControlMessage) -> String {
        let data = try! RuntimeControlCodec.encodeLine(message)
        return "[[RPGMR_CONTROL]] \(String(decoding: data.dropLast(), as: UTF8.self))"
    }

    private func runtimeConfigAttestationFixture(
        marker: String = "baseline"
    ) throws -> Data {
        try JSONSerialization.data(
            withJSONObject: [
                "schemaVersion": 1,
                "fingerprintAlgorithm":
                    "rpgmr-native-runtime-config-v1",
                "rawConfig": [
                    "fixedFramerate": 40,
                    "fixtureMarker": marker
                ],
                "effective": [
                    "rgss": ["version": 1],
                    "pacing": ["fixedFramerate": 40]
                ],
                "dependencies": [
                    [
                        "kind": "gameRoot",
                        "sealed": true,
                        "identity": String(repeating: "3", count: 64)
                    ]
                ],
                "allExternalDependenciesSealed": true,
                "unsealedExternalDependencies": []
            ],
            options: [.sortedKeys]
        )
    }

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private func runtimeConfigAttestationBegin(
        _ canonical: Data,
        generation: UInt64,
        purpose: String,
        commandSequence: UInt64,
        challenge: String,
        eventSequence: UInt64,
        gameID: UUID
    ) -> RuntimeControlMessage {
        let chunkCount = (
            canonical.count +
                180 - 1
        ) / 180
        return RuntimeControlMessage(
            sequence: eventSequence,
            gameID: gameID,
            type: .state,
            payload: [
                "runtimeConfigAttestation": .string("begin"),
                "s": .number(1),
                "g": .number(Double(generation)),
                "p": .string(purpose),
                "q": .number(Double(commandSequence)),
                "c": .string(challenge),
                "n": .number(Double(canonical.count)),
                "k": .number(Double(chunkCount)),
                "a": .string("rpgmr-native-runtime-config-v1"),
                "h": .string(sha256(canonical)),
                "z": .bool(true),
                "u": .number(0)
            ]
        )
    }

    @MainActor
    @discardableResult
    private func feedRuntimeConfigAttestation(
        _ canonical: Data,
        generation: UInt64,
        purpose: String,
        commandSequence: UInt64,
        challenge: String,
        firstEventSequence: UInt64,
        into session: RGSSLaunchSession
    ) -> UInt64 {
        var eventSequence = firstEventSequence
        session.consumeRuntimeOutput(
            controlLine(runtimeConfigAttestationBegin(
                canonical,
                generation: generation,
                purpose: purpose,
                commandSequence: commandSequence,
                challenge: challenge,
                eventSequence: eventSequence,
                gameID: session.request.gameID
            )),
            source: "mkxp-z.stdout"
        )
        eventSequence += 1

        var offset = 0
        var chunkIndex = 0
        while offset < canonical.count {
            let end = min(offset + 180, canonical.count)
            let chunk = canonical.subdata(in: offset..<end)
            let event = RuntimeControlMessage(
                sequence: eventSequence,
                gameID: session.request.gameID,
                type: .state,
                payload: [
                    "runtimeConfigAttestation": .string("chunk"),
                    "g": .number(Double(generation)),
                    "i": .number(Double(chunkIndex)),
                    "d": .string(chunk.base64EncodedString())
                ]
            )
            session.consumeRuntimeOutput(
                controlLine(event),
                source: "mkxp-z.stdout"
            )
            eventSequence += 1
            offset = end
            chunkIndex += 1
        }

        let end = RuntimeControlMessage(
            sequence: eventSequence,
            gameID: session.request.gameID,
            type: .state,
            payload: [
                "runtimeConfigAttestation": .string("end"),
                "g": .number(Double(generation)),
                "k": .number(Double(chunkIndex)),
                "h": .string(sha256(canonical))
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(end),
            source: "mkxp-z.stdout"
        )
        return eventSequence + 1
    }

    private func makePreparedLaunch(
        for request: LaunchRequest,
        certifiedProfile: String
    ) -> PreparedRGSSLaunch {
        let runtimeRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(request.gameID.uuidString, isDirectory: true)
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
            environment: [
                "MKXPZ_CERTIFIED_RUNTIME_PROFILE": certifiedProfile,
            ],
            currentDirectoryURL: runtimeRoot,
            turboRuntimeConfigurationFingerprint:
                String(repeating: "1", count: 64),
            runtimeConfigurationFileSHA256:
                String(repeating: "2", count: 64)
        )
    }

    /// Starts a session whose "helper" is the fake PID 42 (the stop path
    /// never signals it: there is no Process object) with a 20 ms
    /// time-scale deadline, and returns it with exactly one launch-time x1
    /// reset pending.
    @MainActor
    private func startSessionWithFakeHelper(
        recorder: ControlWriteRecorder
    ) async throws -> RGSSLaunchSession {
        let request = makeRequest()
        let prepared = makePreparedLaunch(
            for: request,
            certifiedProfile: ""
        )
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 42 },
            controlWriteStrategy: { message, _ in
                recorder.messages.append(message)
            },
            timeScaleCommandTimeoutNanoseconds: 20_000_000
        )
        _ = try await session.prepareIfNeeded()
        await session.startIfNeeded()
        // startIfNeeded sends the reset through applyExperience; this is a
        // no-op then, and sends it when the settings store is unavailable.
        session.deactivateHostTimeScale()

        let resets = recorder.messages.filter {
            $0.type == .applyTimeScale
        }
        XCTAssertEqual(resets.count, 1)
        XCTAssertEqual(resets.first?.payload["milliscale"], .number(1_000))
        XCTAssertEqual(
            session.pendingTimeScaleCommandSequenceForTesting,
            resets.first?.sequence
        )
        assertRunning(session, pid: 42)
        return session
    }

    /// Feeds the readback state and ACK that mkxp-z emits once its render
    /// thread has applied a time-scale command.
    @MainActor
    private func feedAppliedTimeScale(
        milliscale: Int,
        commandSequence: UInt64,
        generation: UInt64,
        firstEventSequence: UInt64,
        into session: RGSSLaunchSession
    ) -> UInt64 {
        let state = RuntimeControlMessage(
            sequence: firstEventSequence,
            gameID: session.request.gameID,
            type: .state,
            payload: [
                "requestedTimeScaleMilliscale": .number(Double(milliscale)),
                "effectiveTimeScaleMilliscale": .number(Double(milliscale)),
                "timeScaleActive": .bool(milliscale != 1_000),
                "timeScaleApplied": .bool(true),
                "commandSequence": .number(Double(commandSequence)),
                "generation": .number(Double(generation))
            ]
        )
        let acknowledged = RuntimeControlMessage(
            sequence: firstEventSequence + 1,
            gameID: session.request.gameID,
            type: .acknowledged,
            payload: [
                "command": .string(
                    RuntimeControlMessageType.applyTimeScale.rawValue
                ),
                "commandSequence": .number(Double(commandSequence)),
                "generation": .number(Double(generation)),
                "requestedMilliscale": .number(Double(milliscale)),
                "effectiveMilliscale": .number(Double(milliscale)),
                "timeScaleApplied": .bool(true)
            ]
        )
        session.consumeRuntimeOutput(
            controlLine(state),
            source: "mkxp-z.stdout"
        )
        session.consumeRuntimeOutput(
            controlLine(acknowledged),
            source: "mkxp-z.stdout"
        )
        return firstEventSequence + 2
    }

    @MainActor
    private func waitForDiagnostic(
        _ message: String,
        in session: RGSSLaunchSession,
        timeoutNanoseconds: UInt64 = 2_000_000_000,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        var waited: UInt64 = 0
        while !session.diagnostics.contains(where: { $0.message == message }) {
            guard waited < timeoutNanoseconds else {
                XCTFail("missing diagnostic: \(message)", file: file, line: line)
                return
            }
            try await Task.sleep(nanoseconds: 10_000_000)
            waited += 10_000_000
        }
    }

    @MainActor
    private func assertRunning(
        _ session: RGSSLaunchSession,
        pid expected: Int32,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case let .running(pid) = session.state else {
            XCTFail("expected running, got \(session.state)", file: file, line: line)
            return
        }
        XCTAssertEqual(pid, expected, file: file, line: line)
    }
}

@MainActor
private final class ControlWriteRecorder {
    var messages: [RuntimeControlMessage] = []
}

final class MacUniversalTurboRuntimeTests: XCTestCase {
    func testExplicitUniversalRoutePrecedesCertifiedAndEXP() {
        XCTAssertEqual(
            MacHostTurboAdmissionRoute.resolve(
                hasUniversalAdmission: true,
                hasCertifiedAdmission: true,
                hasExperimentalAdmission: true
            ),
            .universal
        )
        XCTAssertEqual(
            MacHostTurboAdmissionRoute.resolve(
                hasUniversalAdmission: false,
                hasCertifiedAdmission: true,
                hasExperimentalAdmission: true
            ),
            .certified
        )
        XCTAssertEqual(
            MacHostTurboAdmissionRoute.resolve(
                hasUniversalAdmission: false,
                hasCertifiedAdmission: false,
                hasExperimentalAdmission: true
            ),
            .experimental
        )
        XCTAssertTrue(
            MacHostTurboAdmissionRoute.universal
                .requiresRuntimeConfigurationAttestation
        )
        XCTAssertTrue(
            MacHostTurboAdmissionRoute.certified
                .requiresRuntimeConfigurationAttestation
        )
        XCTAssertTrue(
            MacHostTurboAdmissionRoute.experimental
                .requiresRuntimeConfigurationAttestation
        )
        XCTAssertFalse(
            MacHostTurboAdmissionRoute.unavailable
                .requiresRuntimeConfigurationAttestation
        )
    }

    func testUniversalAdmissionStoreCreatesAndReverifiesMandatoryBackup()
        async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "RPGMR-UniversalTurbo-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: root) }
        let gameRoot = root.appendingPathComponent(
            "Game",
            isDirectory: true
        )
        let dataRoot = gameRoot.appendingPathComponent(
            "Data",
            isDirectory: true
        )
        let saveRoot = root.appendingPathComponent(
            "Saves",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: dataRoot,
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: saveRoot,
            withIntermediateDirectories: true
        )
        try Data(
            """
            [Game]
            Library=RGSS102E.dll
            Scripts=Data/Scripts.rxdata
            Title=Universal Turbo
            """.utf8
        ).write(to: gameRoot.appendingPathComponent("Game.ini"))
        try Data("scripts".utf8).write(
            to: dataRoot.appendingPathComponent("Scripts.rxdata")
        )
        try Data("save-before-turbo".utf8).write(
            to: saveRoot.appendingPathComponent("Save01.rxdata")
        )
        let appPaths = try AppPaths(
            applicationSupportRoot:
                root.appendingPathComponent(
                    "ApplicationSupport",
                    isDirectory: true
                )
        )
        let backupStore = try SaveBackupStore(appPaths: appPaths)
        let store = try MacUniversalTurboAdmissionStore(
            backupStore: backupStore
        )
        let request = LaunchRequest(
            gameID: UUID(),
            gameTitle: "Universal Turbo",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: gameRoot,
            entrypointURL: nil,
            runtimeProfile: .default(for: .rgssXP),
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: .ruby18,
            runtimeRecommendationReason: nil,
            compatibilityProfile:
                .default(pokemonEssentialsLikely: false),
            rtpURL: nil,
            saveLocation: .sandbox(saveRoot)
        )

        let backup = try await store.createVerifiedBackup(
            for: request,
            selectedScale: .x200
        )
        XCTAssertEqual(backup.kind, .universalTurboSafety)
        XCTAssertEqual(
            backup.displayName,
            "Antes de Turbo universal"
        )
        XCTAssertNotNil(backup.integrityVerifiedAt)
        XCTAssertEqual(backup.manifest.files.count, 1)
        let reverified = try await backupStore.verifyBackup(
            gameID: request.gameID,
            backupID: backup.id
        )
        XCTAssertEqual(
            reverified.manifest,
            backup.manifest
        )

        do {
            _ = try await store.createVerifiedBackup(
                for: request,
                selectedScale: .normal
            )
            XCTFail("×1 must not arm Universal Turbo")
        } catch MacUniversalTurboAdmissionError.invalidScale {
            // Expected.
        }
    }

    @MainActor
    func testPauseConfirmationTimeoutCreatesNoUniversalBackup()
        async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "RPGMR-UniversalPauseGate-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: root) }
        let gameRoot = root.appendingPathComponent(
            "Game",
            isDirectory: true
        )
        let saveRoot = root.appendingPathComponent(
            "Saves",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: gameRoot,
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: saveRoot,
            withIntermediateDirectories: true
        )
        try Data("must-not-be-backed-up".utf8).write(
            to: saveRoot.appendingPathComponent("Save01.rxdata")
        )
        let request = LaunchRequest(
            gameID: UUID(),
            gameTitle: "Universal Pause Gate",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: gameRoot,
            entrypointURL: nil,
            runtimeProfile: .default(for: .rgssXP),
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: .ruby18,
            runtimeRecommendationReason: nil,
            compatibilityProfile:
                .default(pokemonEssentialsLikely: false),
            rtpURL: nil,
            saveLocation: .sandbox(saveRoot)
        )
        let prepared = PreparedRGSSLaunch(
            id: request.gameID,
            gameTitle: request.gameTitle,
            workingDirectory: gameRoot,
            configURL:
                gameRoot.appendingPathComponent("mkxp.json"),
            generatedConfigURL:
                gameRoot.appendingPathComponent("mkxp.json"),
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
            environment: [:],
            currentDirectoryURL: gameRoot,
            turboRuntimeConfigurationFingerprint:
                String(repeating: "1", count: 64),
            runtimeConfigurationFileSHA256:
                String(repeating: "2", count: 64)
        )
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 42 },
            controlWriteStrategy: { _, _ in },
            runtimePauseConfirmationTimeoutNanoseconds:
                20_000_000
        )
        _ = try await session.prepareIfNeeded()
        await session.startIfNeeded()
        session.consumeRuntimeOutput(
            "[[MKXPZ_MILESTONE]] first_frame_presented",
            source: "mkxp-z.stdout"
        )
        XCTAssertTrue(session.isRuntimeReadyForHostTimeScale)

        let appPaths = try AppPaths(
            applicationSupportRoot:
                root.appendingPathComponent(
                    "ApplicationSupport",
                    isDirectory: true
                )
        )
        let backupStore = try SaveBackupStore(appPaths: appPaths)
        let admissionStore = try MacUniversalTurboAdmissionStore(
            backupStore: backupStore
        )

        let admitted = await session.authorizeUniversalTurbo(
            selectedScale: .x200,
            admissionStore: admissionStore
        )

        XCTAssertFalse(admitted)
        let backups = try await backupStore.listBackups(
            for: request.gameID
        )
        XCTAssertTrue(backups.isEmpty)
        XCTAssertTrue(
            session.universalTurboStatusMessage.contains(
                "no se ha creado ningún backup"
            )
        )
        await session.stop(reason: .userClosedGame)
    }
}

private final class NotificationIDProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UUID] = []

    var values: [UUID] {
        lock.withLock { storage }
    }

    func append(_ value: UUID) {
        lock.withLock { storage.append(value) }
    }
}
