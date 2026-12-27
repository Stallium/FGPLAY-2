@testable import CompatibilityKit
import Foundation
import PlayerCore
import XCTest

final class GameCertificationReportAssemblerTests: XCTestCase {
    func testCompleteGameFingerprintIncludesArchivesAlternateINIAndUnlistedCode() throws {
        let root = fm.temporaryDirectory.appendingPathComponent("CompleteCertification-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("Data"), withIntermediateDirectories: true)
        try Data("scripts".utf8).write(to: root.appendingPathComponent("Data/Scripts.rxdata"))
        try Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\n".utf8).write(to: root.appendingPathComponent("Uranium.ini"))
        XCTAssertEqual(GameCertificationArtifactHasher.gameFingerprintAlgorithm, GameContentIdentity.algorithm)
        XCTAssertEqual(try GameCertificationArtifactHasher.game(rootURL: root),
                       try GameContentIdentity.compute(engine: .rgssXP, rootURL: root).digest)
        for path in ["Uranium.rgssad", "Uranium.ini", "preload.rb", "CustomCode/plugin.rb", "Save/plugin.rb", ".rpgmr-script.rb", "Game.rxdata"] {
            let file = root.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("alpha".utf8).write(to: file)
            let before = try GameCertificationArtifactHasher.game(rootURL: root, engine: .rgssXP)
            try Data("bravo".utf8).write(to: file)
            XCTAssertNotEqual(before, try GameCertificationArtifactHasher.game(rootURL: root, engine: .rgssXP), path)
        }
    }

    func testCompleteGameFingerprintExcludesOnlyKnownRootSavesAndOSMetadata() throws {
        let root = fm.temporaryDirectory.appendingPathComponent("CertificationExclusions-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("scripts".utf8).write(to: root.appendingPathComponent("preload.rb"))
        // An explicit engine is required when a deliberately minimal fixture
        // has no detectable descriptor; production does not invent a fallback.
        let baseline = try GameCertificationArtifactHasher.game(rootURL: root, engine: .rgssXP)
        XCTAssertThrowsError(try GameCertificationArtifactHasher.game(rootURL: root))
        for path in ["Save01.rxdata", ".DS_Store", "Thumbs.db"] {
            try Data("mutable".utf8).write(to: root.appendingPathComponent(path))
            XCTAssertEqual(baseline, try GameCertificationArtifactHasher.game(rootURL: root, engine: .rgssXP), path)
        }
        try fm.createDirectory(at: root.appendingPathComponent("Save"), withIntermediateDirectories: true)
        try Data("code".utf8).write(to: root.appendingPathComponent("Save/preload.rb"))
        XCTAssertNotEqual(baseline, try GameCertificationArtifactHasher.game(rootURL: root, engine: .rgssXP))
    }

    func testAdmissionRequiresUniqueCompletePassedCategories() throws {
        let passed = GameAdmissionCategory.allCases.map { GameAdmissionCheck(category: $0, state: .passed, summary: "fixture") }
        let valid = GameAdmissionReport(profileIdentifier: "fixture", checks: passed)
        XCTAssertEqual(valid.state, .certified)
        XCTAssertEqual(try JSONDecoder().decode(GameAdmissionReport.self, from: JSONEncoder().encode(valid)), valid)
        let duplicates = Array(repeating: passed[0], count: passed.count)
        let invalid = GameAdmissionReport(profileIdentifier: "fixture", checks: duplicates)
        XCTAssertEqual(invalid.state, .blocked)
        XCTAssertFalse(invalid.missingCategories.isEmpty)
        XCTAssertEqual(GameAdmissionReport(profileIdentifier: "fixture", checks: Array(passed.dropLast())).state, .candidate)
        XCTAssertEqual(GameAdmissionReport(schemaVersion: 999, profileIdentifier: "fixture", checks: passed).state, .blocked)
    }

    func testAdmissionDecoderRecomputesUntrustedStateAndRejectsFutureSchema() throws {
        let passed = GameAdmissionCategory.allCases.map { GameAdmissionCheck(category: $0, state: .passed, summary: "fixture") }
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for checks in [Array(passed.dropLast()), Array(repeating: passed[0], count: passed.count),
                       [GameAdmissionCheck(category: .saves, state: .failed, summary: "failure")]] {
            let report = GameAdmissionReport(profileIdentifier: "fixture", checks: checks)
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(report)) as? [String: Any])
            object["state"] = "certified"
            let decoded = try decoder.decode(GameAdmissionReport.self, from: JSONSerialization.data(withJSONObject: object))
            XCTAssertEqual(decoded.state, report.state)
            XCTAssertNotEqual(decoded.state, .certified)
        }
        let valid = GameAdmissionReport(profileIdentifier: "fixture", checks: passed)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(valid)) as? [String: Any])
        object["schemaVersion"] = 999
        XCTAssertThrowsError(try decoder.decode(GameAdmissionReport.self, from: JSONSerialization.data(withJSONObject: object)))
    }

    private static let anilGameID = UUID(uuidString: "987C702A-313C-4771-BD13-638CF31B35D3")!
    private static let iberiaGameID = UUID(uuidString: "12331747-D3AB-450A-882B-5A2E03C45834")!
    private static let titanGameID = UUID(uuidString: "A6561B99-0CFE-4E66-ABBE-723A123E9F73")!
    private static let opaloGameID = UUID(uuidString: "6D22C85B-3132-4BDD-A5E5-289C2DD74F89")!
    private static let zGameID = UUID(uuidString: "580E7623-7994-41B1-9F2A-67411B3EAE8C")!

    func testCanonicalProfilePayloadMatchesFileAndLiveRecordFingerprints() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("CertificationProfilePayloadTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.rubyVersion = .ruby18
        runtimeProfile.rgssFramePacingMode = .custom
        runtimeProfile.customFixedFramerate = 40
        let record = GameRecord(
            title: "Pokemon Fixture",
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: root,
            importedURL: nil,
            iconURL: nil,
            version: "1",
            runtimeProfile: runtimeProfile,
            runtimeBackend: .nativeMKXP,
            certificationState: .candidate,
            recommendedRubyVersion: .ruby18,
            compatibilityProfile: .default(pokemonEssentialsLikely: true)
        )
        let payload = try GameCertificationArtifactHasher.profilePayload(record: record)
        let payloadURL = root.appendingPathComponent("profile-payload.json", isDirectory: false)
        try payload.write(to: payloadURL)

        XCTAssertEqual(
            try GameCertificationArtifactHasher.profile(record: record),
            try GameCertificationArtifactHasher.profile(payloadURL: payloadURL)
        )
    }

    private let fm = FileManager.default

    func testAssemblerProducesPassingReportOnlyFromMatchingArtifacts() throws {
        let fixture = try makeFixture()
        defer { try? fm.removeItem(at: fixture.root) }

        let report = try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)

        XCTAssertEqual(report.result, .passed)
        XCTAssertEqual(report.fingerprint, fixture.fingerprint)
        XCTAssertEqual(report.evidence.coldLaunchesPassed, 3)
        XCTAssertEqual(report.metrics.stableGameplaySeconds, 600)
        XCTAssertEqual(report.artifactAudit?.automatedLaunchIDs.count, 3)
        XCTAssertTrue(report.authorizesCertification(currentFingerprint: fixture.fingerprint))
    }

    func testAssemblerAcceptsExpectedSmokeContractForEverySupportedGame() throws {
        let contracts: [(UUID, Double, Bool)] = [
            (Self.anilGameID, 60, false),
            (Self.iberiaGameID, 40, true),
            (Self.titanGameID, 40, true),
            (Self.opaloGameID, 40, true),
            (Self.zGameID, 60, false)
        ]

        for (gameID, targetFPS, requiresContinuousScrollEvidence) in contracts {
            let fixture = try makeFixture(gameID: gameID)
            defer { try? fm.removeItem(at: fixture.root) }

            let report = try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)

            XCTAssertEqual(report.result, .passed, gameID.uuidString)
            XCTAssertEqual(report.metrics.targetFPS, targetFPS, gameID.uuidString)
            XCTAssertEqual(
                requiresContinuousScrollEvidence,
                [Self.iberiaGameID, Self.titanGameID, Self.opaloGameID].contains(gameID),
                gameID.uuidString
            )
        }
    }

    func testPokemonZRejectsSchema12OrMissingBehaviorParityEvidence() throws {
        let legacySchema = try makeFixture(gameID: Self.zGameID, smokeSchemaVersion: 12)
        let missingParity = try makeFixture(gameID: Self.zGameID, includePokemonZParity: false)
        defer {
            try? fm.removeItem(at: legacySchema.root)
            try? fm.removeItem(at: missingParity.root)
        }

        for fixture in [legacySchema, missingParity] {
            XCTAssertThrowsError(
                try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)
            ) { error in
                guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
            }
        }
    }

    func testAssemblerRejectsMissingArtifact() throws {
        let fixture = try makeFixture()
        defer { try? fm.removeItem(at: fixture.root) }
        try fm.removeItem(at: fixture.root.appendingPathComponent("smoke-2.json"))

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.missingArtifact = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsFalsifiedHash() throws {
        let fixture = try makeFixture(smokeHashOverride: String(repeating: "0", count: 64))
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.hashMismatch = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsFalsifiedScreenshotHash() throws {
        let fixture = try makeFixture(screenshotHashOverride: String(repeating: "f", count: 64))
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.hashMismatch = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsLessThanTenContinuousAutomatedMinutes() throws {
        let fixture = try makeFixture(longestAutomatedSeconds: 599)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsAutomatedDurationNotBackedBySmokeTimestamps() throws {
        let fixture = try makeFixture(longestAutomatedSeconds: 600, observedLongestAutomatedSeconds: 599)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsLessThanTwentyManualMinutes() throws {
        let fixture = try makeFixture(manualSeconds: 1_199)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientManualEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsFingerprintNotDerivedFromCurrentArtifacts() throws {
        let fixture = try makeFixture(fingerprintOverride: GameCertificationFingerprint(
            game: String(repeating: "1", count: 64),
            profile: String(repeating: "2", count: 64),
            helper: String(repeating: "3", count: 64),
            app: String(repeating: "4", count: 64)
        ))
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.invalidManifest = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsMetricsBelowStrictThresholds() throws {
        let fixture = try makeFixture(effectiveFPS: 39.1)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientMetrics = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsGameplayReportThatDidNotCompleteSaveReloadRoute() throws {
        let fixture = try makeFixture(gameplayPassed: false)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsGameplayReportWithoutRequiredAudioTelemetry() throws {
        let fixture = try makeFixture(audioTelemetryAvailable: false)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsLegacyGameplaySchemaOne() throws {
        let fixture = try makeFixture(gameplaySchemaVersion: 1)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.invalidManifest = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsGameplayFingerprintFromDifferentCampaign() throws {
        let mismatched = GameCertificationFingerprint(
            game: String(repeating: "1", count: 64),
            profile: String(repeating: "2", count: 64),
            helper: String(repeating: "3", count: 64),
            app: String(repeating: "4", count: 64)
        )
        let fixture = try makeFixture(gameplayFingerprintOverride: mismatched)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsGameplayBindingThatChangedBetweenLaunches() throws {
        let fixture = try makeFixture(gameplayBindingConsistent: false)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsGameplayFromDifferentCampaign() throws {
        let fixture = try makeFixture(gameplayCampaignIDOverride: UUID())
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsSmokeBindingFromDifferentCampaign() throws {
        let fixture = try makeFixture(smokeBindingCampaignIDOverride: UUID())
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsManualSchemaOne() throws {
        let fixture = try makeFixture(manualSchemaVersion: 1)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL))
    }

    func testAssemblerRejectsManualFromDifferentCampaign() throws {
        let fixture = try makeFixture(manualCampaignIDOverride: UUID())
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.invalidManifest = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsSmokeBindingLaunchMismatch() throws {
        let fixture = try makeFixture(smokeBindingLaunchIDOverride: "another-launch")
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsSmokeMeasurementBeforeCampaign() throws {
        let fixture = try makeFixture(smokeMeasurementStartsBeforeCampaign: true)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsScreenshotOutsideDiagnosticLaunch() throws {
        let fixture = try makeFixture(screenshotOutsideManualLaunch: true)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientManualEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsCampaignSeedChangedAfterManifest() throws {
        let fixture = try makeFixture()
        defer { try? fm.removeItem(at: fixture.root) }
        let seedURL = fixture.root.appendingPathComponent("certification-seed.json")
        let handle = try FileHandle(forWritingTo: seedURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n".utf8))
        try handle.close()

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.hashMismatch = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsSmokeBindingChangedAfterManifest() throws {
        let fixture = try makeFixture()
        defer { try? fm.removeItem(at: fixture.root) }
        let bindingURL = fixture.root.appendingPathComponent("smoke-1-binding.json")
        let handle = try FileHandle(forWritingTo: bindingURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n".utf8))
        try handle.close()

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.hashMismatch = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsManualDurationNotDerivedFromDiagnostics() throws {
        let fixture = try makeFixture(manualDiagnosticSeconds: 1_199)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientManualEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsManualDiagnosticsChangedAfterManifest() throws {
        let fixture = try makeFixture()
        defer { try? fm.removeItem(at: fixture.root) }
        let diagnosticsURL = fixture.root.appendingPathComponent("manual-diagnostics.ndjson")
        let handle = try FileHandle(forWritingTo: diagnosticsURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{}\n".utf8))
        try handle.close()

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.hashMismatch = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsSeedAppIdentityDifferentFromBundle() throws {
        let fixture = try makeFixture(seedAppVersion: "2.0")
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.invalidManifest = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsQualityValuesNotDerivedFromLongSmoke() throws {
        let fixture = try makeFixture(declaredFramesOver33: 3)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientMetrics = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsLegacySchemaElevenSmokeReports() throws {
        let fixture = try makeFixture(smokeSchemaVersion: 11)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsIncompleteOrRegressedProducerClockEvidence() throws {
        let fixtures = try [
            makeFixture(smokeProducerClockEvidenceComplete: false),
            makeFixture(smokeProducerClockMonotonic: false),
            makeFixture(smokeUnexpectedGameplayClockGapCount: 1),
            makeFixture(smokeProducerDurationMicroseconds: 599_999_999),
            makeFixture(smokeFrameClockResetCount: 1),
            makeFixture(smokeFrameClockResetEvidenceComplete: false)
        ]
        defer { fixtures.forEach { try? fm.removeItem(at: $0.root) } }

        for fixture in fixtures {
            XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
                guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
            }
        }
    }

    func testAssemblerRejectsProducerBoundsChangedInSmokeBinding() throws {
        let fixture = try makeFixture(smokeBindingProducerStartOffset: 1)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsIncompleteContinuousScrollEvidenceForLegacyProfile() throws {
        let fixture = try makeFixture(continuousScrollEvidenceComplete: false)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsIncompleteFinalInputVisualEvidenceForLegacyProfile() throws {
        let fixture = try makeFixture(strictFinalInputVisualProgressionComplete: false)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsSingleSignatureAroundFinalInputForLegacyProfile() throws {
        let fixture = try makeFixture(strictFinalInputVisualSignatureCount: 1)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsMissingFinalInputVisualRequirementForLegacyProfile() throws {
        let fixture = try makeFixture(strictFinalInputVisualProgressionRequired: false)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsUnexpectedContinuousScrollRequirementForAnil() throws {
        let fixture = try makeFixture(
            gameID: Self.anilGameID,
            continuousScrollEvidenceRequired: true
        )
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsIncompleteWalkEvidenceForLegacyProfile() throws {
        let fixture = try makeFixture(strictWalkProbeVisibleAckCount: 39)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsAcknowledgedWalksWithoutMovementForLegacyProfile() throws {
        let fixture = try makeFixture(walkMovementPairCount: 1, walkMovementDirectionMatchCount: 1)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsIncompleteDashEvidenceForLegacyProfile() throws {
        let fixture = try makeFixture(strictDashProbeVisibleAckCount: 39)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsLostWalkOrDashVisibleAcknowledgements() throws {
        let fixture = try makeFixture(strictDashProbeAttemptCount: 51, strictDashProbeVisibleAckCount: 50)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRequiresExactContractualWalkAndDashCountsForLegacyProfiles() throws {
        let fixtures = try [
            makeFixture(strictWalkProbeAttemptCount: 59, strictWalkProbeVisibleAckCount: 59),
            makeFixture(strictWalkProbeAttemptCount: 61, strictWalkProbeVisibleAckCount: 61),
            makeFixture(strictDashProbeAttemptCount: 39, strictDashProbeVisibleAckCount: 39),
            makeFixture(strictDashProbeAttemptCount: 41, strictDashProbeVisibleAckCount: 41)
        ]
        defer {
            for fixture in fixtures {
                try? fm.removeItem(at: fixture.root)
            }
        }

        for fixture in fixtures {
            XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
                guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
            }
        }
    }

    func testAssemblerRejectsDashInputActiveCountMismatchForLegacyProfile() throws {
        let fixture = try makeFixture(dashInputActiveProbeCount: 49)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsDashEffectiveCountMismatchForLegacyProfile() throws {
        let fixture = try makeFixture(dashEffectiveProbeCount: 49)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsDashMovementPairCountMismatchForLegacyProfile() throws {
        let fixture = try makeFixture(dashMovementPairCount: 49)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsIncompleteDashStateEvidenceForLegacyProfile() throws {
        let fixture = try makeFixture(dashStateEvidenceComplete: false)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testAssemblerRejectsIncompleteDashCorrelationCountersForLegacyProfile() throws {
        let fixtures = try [
            makeFixture(dashTemporalMatchCount: 49),
            makeFixture(dashVisibleAckCorrelationCount: 49),
            makeFixture(dashFastReleaseCount: 49),
            makeFixture(dashDirectionMatchCount: 49),
            makeFixture(dashSpeedTransitionCount: 49),
            makeFixture(dashUnmatchedStateProbeCount: 1)
        ]
        defer {
            for fixture in fixtures {
                try? fm.removeItem(at: fixture.root)
            }
        }

        for fixture in fixtures {
            XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
                guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
            }
        }
    }

    func testAssemblerRejectsDashCorrelationCountersForAnilAndZSparseRoutes() throws {
        for gameID in [Self.anilGameID, Self.zGameID] {
            let fixture = try makeFixture(gameID: gameID, dashSpeedTransitionCount: 1)
            defer { try? fm.removeItem(at: fixture.root) }

            XCTAssertThrowsError(
                try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL),
                gameID.uuidString
            ) { error in
                guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                    return XCTFail("Unexpected error for \(gameID): \(error)")
                }
            }
        }
    }

    func testAssemblerRejectsIncorrectDashStateRequirementFlag() throws {
        for gameID in [Self.iberiaGameID, Self.anilGameID] {
            let fixture = try makeFixture(
                gameID: gameID,
                dashStateEvidenceRequired: gameID == Self.anilGameID
            )
            defer { try? fm.removeItem(at: fixture.root) }

            XCTAssertThrowsError(
                try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL),
                gameID.uuidString
            ) { error in
                guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                    return XCTFail("Unexpected error for \(gameID): \(error)")
                }
            }
        }
    }

    func testAssemblerRejectsDashCountersForAnilAndZSparseRoutes() throws {
        for gameID in [Self.anilGameID, Self.zGameID] {
            let fixture = try makeFixture(
                gameID: gameID,
                strictDashProbeAttemptCount: 1,
                strictDashProbeVisibleAckCount: 1
            )
            defer { try? fm.removeItem(at: fixture.root) }

            XCTAssertThrowsError(
                try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL),
                gameID.uuidString
            ) { error in
                guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                    return XCTFail("Unexpected error for \(gameID): \(error)")
                }
            }
        }
    }

    func testAssemblerRejectsIncorrectTargetFPSForCertifiedGame() throws {
        let fixture = try makeFixture(gameID: Self.anilGameID, smokeTargetFPS: 40)
        defer { try? fm.removeItem(at: fixture.root) }

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            guard case GameCertificationAssemblyError.insufficientAutomatedEvidence = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testLegacyBooleanOnlyReportCannotAuthorizeCertification() {
        let digest = String(repeating: "a", count: 64)
        let fingerprint = GameCertificationFingerprint(game: digest, profile: digest, helper: digest, app: digest)
        let report = GameCertificationReport(
            gameID: UUID(),
            gameTitle: "Legacy",
            fingerprint: fingerprint,
            evidence: .init(
                coldLaunchesPassed: 3,
                automatedSmokePassed: true,
                manualPassed: true,
                manualGameplaySeconds: 1_200,
                manualCheckpoints: GameCertificationEvidence.requiredManualCheckpoints,
                screenshotNames: ["title", "map", "menu", "battle"]
            ),
            metrics: .init(
                targetFPS: 40,
                effectiveFPS: 40,
                p50FrameTimeMilliseconds: 25,
                p95FrameTimeMilliseconds: 25,
                p99FrameTimeMilliseconds: 26,
                framesOver33Milliseconds: 0,
                framesOver50Milliseconds: 0,
                framesOver100Milliseconds: 0,
                inputLatencyP95Frames: 1,
                stableGameplaySeconds: 600,
                sustainedMemoryGrowth: false,
                busyWaitRegression: false
            ),
            result: .passed
        )

        XCTAssertFalse(report.authorizesCertification(currentFingerprint: fingerprint))
    }

    func testLegacyReportStillDecodesButCannotAuthorizeCertification() throws {
        let digest = String(repeating: "a", count: 64)
        let fingerprint = GameCertificationFingerprint(game: digest, profile: digest, helper: digest, app: digest)
        let report = GameCertificationReport(
            gameID: UUID(),
            gameTitle: "Legacy persisted",
            fingerprint: fingerprint,
            evidence: .init(
                coldLaunchesPassed: 3,
                automatedSmokePassed: true,
                manualPassed: true,
                manualGameplaySeconds: 1_200,
                manualCheckpoints: GameCertificationEvidence.requiredManualCheckpoints,
                screenshotNames: ["title", "map", "menu", "battle"]
            ),
            metrics: .init(
                targetFPS: 40, effectiveFPS: 40,
                p50FrameTimeMilliseconds: 25, p95FrameTimeMilliseconds: 25,
                p99FrameTimeMilliseconds: 26, framesOver33Milliseconds: 0,
                framesOver50Milliseconds: 0, framesOver100Milliseconds: 0,
                inputLatencyP95Frames: 1, stableGameplaySeconds: 600,
                sustainedMemoryGrowth: false, busyWaitRegression: false
            ),
            result: .passed
        )
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any]
        )
        object.removeValue(forKey: "campaignID")
        object.removeValue(forKey: "createdAt")
        object.removeValue(forKey: "appVersion")
        object.removeValue(forKey: "appBuild")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(GameCertificationReport.self, from: legacyData)

        XCTAssertNil(decoded.campaignID)
        XCTAssertFalse(decoded.authorizesCertification(currentFingerprint: fingerprint))
    }

    func testGameFingerprintTracksRelevantAssetContentsWithoutRelyingOnSizeOrModificationDate() throws {
        let fixture = try makeFixture()
        defer { try? fm.removeItem(at: fixture.root) }
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

        for directory in ["Data", "Graphics/Pictures", "Audio/BGM", "PBS"] {
            let directoryURL = fixture.gameRoot.appendingPathComponent(directory, isDirectory: true)
            try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let assetURL = directoryURL.appendingPathComponent("fingerprint.dat")
            try Data("alpha".utf8).write(to: assetURL)
            try fm.setAttributes([.modificationDate: fixedDate], ofItemAtPath: assetURL.path)
            let before = try GameCertificationArtifactHasher.game(rootURL: fixture.gameRoot)

            try Data("bravo".utf8).write(to: assetURL)
            try fm.setAttributes([.modificationDate: fixedDate], ofItemAtPath: assetURL.path)
            let after = try GameCertificationArtifactHasher.game(rootURL: fixture.gameRoot)

            XCTAssertNotEqual(before, after, "El contenido de \(directory) debe invalidar la huella aunque tamaño y mtime coincidan")
            try fm.removeItem(at: assetURL)
        }
    }

    func testHelperFingerprintTracksDylibsSoundFontConfigPreloadsMetadataAndSignature() throws {
        let fixture = try makeFixture()
        defer { try? fm.removeItem(at: fixture.root) }
        let relativePaths = [
            "mkxp-z.app/Contents/Frameworks/libfixture.dylib",
            "mkxp-z.app/Contents/Game/soundfont.sf2",
            "mkxp-z.app/Contents/Game/mkxp.json",
            "mkxp-z.app/Contents/Game/preloads/compat.rb",
            "mkxp-z.app/Contents/_CodeSignature/CodeResources"
        ]
        for relativePath in relativePaths {
            let url = fixture.helperRoot.appendingPathComponent(relativePath)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("AAAA".utf8).write(to: url)
            let before = try GameCertificationArtifactHasher.helper(variantRootURL: fixture.helperRoot)
            try Data("BBBB".utf8).write(to: url)
            let after = try GameCertificationArtifactHasher.helper(variantRootURL: fixture.helperRoot)
            XCTAssertNotEqual(before, after, "El componente \(relativePath) debe invalidar la huella")
            try fm.removeItem(at: url)
        }

        let metadataURL = fixture.helperRoot.appendingPathComponent("metadata.json")
        let beforeMetadata = try GameCertificationArtifactHasher.helper(variantRootURL: fixture.helperRoot)
        try writeJSON(
            ["actualExecutable": "mkxp-z-arm64", "sourceStamp": "fixture-source-v2"],
            to: metadataURL
        )
        XCTAssertNotEqual(
            beforeMetadata,
            try GameCertificationArtifactHasher.helper(variantRootURL: fixture.helperRoot)
        )
    }

    func testAssemblerRejectsHelperComponentChangedAfterManifestWasCreated() throws {
        let fixture = try makeFixture()
        defer { try? fm.removeItem(at: fixture.root) }
        let soundFontURL = fixture.helperRoot.appendingPathComponent("mkxp-z.app/Contents/Game/soundfont.sf2")
        try fm.createDirectory(at: soundFontURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("changed soundfont".utf8).write(to: soundFontURL)

        XCTAssertThrowsError(try GameCertificationReportAssembler().assemble(manifestURL: fixture.manifestURL)) { error in
            XCTAssertEqual(error as? GameCertificationAssemblyError, .fingerprintMismatch)
        }
    }

    func testCoordinatorProductImportPersistsOnlyFullyAssembledMatchingReport() async throws {
        let fixture = try makeFixture()
        defer { try? fm.removeItem(at: fixture.root) }
        let supportRoot = fixture.root.appendingPathComponent("Support", isDirectory: true)
        let appPaths = try AppPaths(applicationSupportRoot: supportRoot)
        let libraryStore = try GameLibraryStore(fileURL: appPaths.libraryFileURL)
        let record = GameRecord(
            id: fixture.gameID,
            title: fixture.gameTitle,
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: fixture.gameRoot,
            importedURL: nil,
            iconURL: nil,
            version: "1",
            runtimeProfile: .default(for: .rgssXP),
            runtimeBackend: .nativeMKXP,
            certificationState: .candidate,
            recommendedRubyVersion: .ruby18,
            compatibilityProfile: .default(pokemonEssentialsLikely: true)
        )
        _ = try await libraryStore.upsert(record)
        let coordinator = try GameLibraryCoordinator(
            libraryStore: libraryStore,
            appPaths: appPaths,
            certificationFingerprintProvider: { _, _ in fixture.fingerprint }
        )

        let imported = try await coordinator.importCertificationManifest(
            at: fixture.manifestURL,
            for: fixture.gameID
        )

        XCTAssertEqual(imported.certificationState, .certified)
        let persistedReport = try await coordinator.certificationReport(for: fixture.gameID)
        XCTAssertEqual(persistedReport?.result, .passed)
    }

    func testCoordinatorProductImportRejectsManifestForDifferentSelectedGameWithoutPersistence() async throws {
        let fixture = try makeFixture()
        defer { try? fm.removeItem(at: fixture.root) }
        let supportRoot = fixture.root.appendingPathComponent("Support", isDirectory: true)
        let appPaths = try AppPaths(applicationSupportRoot: supportRoot)
        let coordinator = try GameLibraryCoordinator(
            appPaths: appPaths,
            certificationFingerprintProvider: { _, _ in fixture.fingerprint }
        )

        do {
            _ = try await coordinator.importCertificationManifest(
                at: fixture.manifestURL,
                for: UUID()
            )
            XCTFail("Un manifiesto de otro juego nunca debe persistirse")
        } catch {
            guard case GameCertificationAssemblyError.invalidManifest = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        let persistedReport = try await coordinator.certificationReport(for: fixture.gameID)
        XCTAssertNil(persistedReport)
    }

    private struct Fixture {
        let root: URL
        let manifestURL: URL
        let fingerprint: GameCertificationFingerprint
        let gameRoot: URL
        let helperRoot: URL
        let gameID: UUID
        let gameTitle: String
    }

    private func makeFixture(
        gameID: UUID = GameCertificationReportAssemblerTests.iberiaGameID,
        smokeHashOverride: String? = nil,
        screenshotHashOverride: String? = nil,
        longestAutomatedSeconds: TimeInterval = 600,
        observedLongestAutomatedSeconds: TimeInterval? = nil,
        manualSeconds: TimeInterval = 1_200,
        effectiveFPS: Double? = nil,
        fingerprintOverride: GameCertificationFingerprint? = nil,
        declaredFramesOver33: Int = 2,
        smokeSchemaVersion: Int? = nil,
        smokeTargetFPS: Double? = nil,
        smokeFrameClockResetCount: Int = 0,
        smokeFrameClockResetEvidenceComplete: Bool = true,
        smokeProducerClockEvidenceComplete: Bool = true,
        smokeProducerClockMonotonic: Bool = true,
        smokeUnexpectedGameplayClockGapCount: Int = 0,
        smokeProducerDurationMicroseconds: UInt64 = 600_000_000,
        smokeBindingProducerStartOffset: UInt64 = 0,
        continuousScrollEvidenceRequired: Bool? = nil,
        continuousScrollEvidenceComplete: Bool = true,
        strictFinalInputVisualProgressionRequired: Bool? = nil,
        strictFinalInputVisualProgressionComplete: Bool = true,
        strictFinalInputAckSerial: Int? = nil,
        strictFinalInputVisualProbeCount: Int? = nil,
        strictFinalInputVisualSignatureCount: Int? = nil,
        strictWalkProbeAttemptCount: Int? = nil,
        strictWalkProbeVisibleAckCount: Int? = nil,
        strictInputMeasurementBaselinePresent: Bool = true,
        walkMovementVisibleAckCorrelationCount: Int? = nil,
        walkMovementTemporalMatchCount: Int? = nil,
        walkMovementPairCount: Int? = nil,
        walkMovementDirectionMatchCount: Int? = nil,
        walkMovementUnmatchedProbeCount: Int = 0,
        walkMovementEvidenceRequired: Bool? = nil,
        walkMovementEvidenceComplete: Bool = true,
        strictDashProbeAttemptCount: Int? = nil,
        strictDashProbeVisibleAckCount: Int? = nil,
        dashInputActiveProbeCount: Int? = nil,
        dashEffectiveProbeCount: Int? = nil,
        dashMovementPairCount: Int? = nil,
        dashTemporalMatchCount: Int? = nil,
        dashVisibleAckCorrelationCount: Int? = nil,
        dashFastReleaseCount: Int? = nil,
        dashDirectionMatchCount: Int? = nil,
        dashSpeedTransitionCount: Int? = nil,
        dashUnmatchedStateProbeCount: Int = 0,
        dashStateEvidenceRequired: Bool? = nil,
        dashStateEvidenceComplete: Bool = true,
        gameplayPassed: Bool = true,
        audioTelemetryAvailable: Bool = true,
        gameplaySchemaVersion: Int = 2,
        gameplayFingerprintOverride: GameCertificationFingerprint? = nil,
        gameplayBindingConsistent: Bool = true,
        gameplayCampaignIDOverride: UUID? = nil,
        smokeBindingCampaignIDOverride: UUID? = nil,
        smokeBindingLaunchIDOverride: String? = nil,
        smokeMeasurementStartsBeforeCampaign: Bool = false,
        manualDiagnosticSeconds: TimeInterval? = nil,
        manualSchemaVersion: Int = GameCertificationManualManifest.currentSchemaVersion,
        manualCampaignIDOverride: UUID? = nil,
        screenshotOutsideManualLaunch: Bool = false,
        seedAppVersion: String = "1.0",
        includePokemonZParity: Bool = true
    ) throws -> Fixture {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("CertificationAssemblerTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let campaignID = UUID()
        let gameTitle = "Pokemon Fixture"
        let gameRoot = root.appendingPathComponent("Game", isDirectory: true)
        try fm.createDirectory(at: gameRoot.appendingPathComponent("Data", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: gameRoot.appendingPathComponent("Graphics/Titles", isDirectory: true), withIntermediateDirectories: true)
        try Data("[Game]\nTitle=Fixture\n".utf8).write(to: gameRoot.appendingPathComponent("Game.ini"))
        try Data("scripts".utf8).write(to: gameRoot.appendingPathComponent("Data/Scripts.rxdata"))
        try Data("title pixels".utf8).write(to: gameRoot.appendingPathComponent("Graphics/Titles/title.png"))

        let profileURL = root.appendingPathComponent("profile.json")
        try Data("{\"profile\":\"fixture-v1\"}".utf8).write(to: profileURL)

        let helperRoot = root.appendingPathComponent("ruby18", isDirectory: true)
        let helperExecutable = helperRoot.appendingPathComponent("mkxp-z.app/Contents/MacOS/mkxp-z-arm64")
        try fm.createDirectory(at: helperExecutable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("arm64 helper".utf8).write(to: helperExecutable)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperExecutable.path(percentEncoded: false))
        try writeJSON(
            ["actualExecutable": "mkxp-z-arm64", "sourceStamp": "fixture-source-v1"],
            to: helperRoot.appendingPathComponent("metadata.json")
        )

        let appRoot = root.appendingPathComponent("Fixture.app", isDirectory: true)
        let appExecutable = appRoot.appendingPathComponent("Contents/MacOS/Fixture")
        try fm.createDirectory(at: appExecutable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("arm64 app".utf8).write(to: appExecutable)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: appExecutable.path(percentEncoded: false))
        let info: [String: Any] = [
            "CFBundleExecutable": "Fixture",
            "CFBundleIdentifier": "com.codex.fixture",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1"
        ]
        let infoData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try infoData.write(to: appRoot.appendingPathComponent("Contents/Info.plist"))

        let fingerprint = GameCertificationFingerprint(
            game: try GameCertificationArtifactHasher.game(rootURL: gameRoot),
            profile: try GameCertificationArtifactHasher.profile(payloadURL: profileURL),
            helper: try GameCertificationArtifactHasher.helper(variantRootURL: helperRoot),
            app: try GameCertificationArtifactHasher.app(bundleURL: appRoot)
        )
        let expectedTargetFPS = [Self.anilGameID, Self.zGameID].contains(gameID) ? 60.0 : 40.0
        let resolvedTargetFPS = smokeTargetFPS ?? expectedTargetFPS
        let resolvedSmokeSchemaVersion = smokeSchemaVersion ?? (gameID == Self.zGameID ? 13 : 12)
        let resolvedEffectiveFPS = effectiveFPS ?? (resolvedTargetFPS == 60 ? 59.8 : 39.8)
        let expectedContinuousScrollEvidence = [Self.iberiaGameID, Self.titanGameID, Self.opaloGameID].contains(gameID)
        let resolvedContinuousScrollEvidenceRequired = continuousScrollEvidenceRequired ?? expectedContinuousScrollEvidence
        let resolvedFinalInputVisualRequired = strictFinalInputVisualProgressionRequired ?? expectedContinuousScrollEvidence
        let resolvedFinalInputAckSerial = strictFinalInputAckSerial ?? (expectedContinuousScrollEvidence ? 145 : nil)
        let resolvedFinalInputVisualProbeCount = strictFinalInputVisualProbeCount ?? (expectedContinuousScrollEvidence ? 2 : 0)
        let resolvedFinalInputVisualSignatureCount = strictFinalInputVisualSignatureCount ?? (expectedContinuousScrollEvidence ? 2 : 0)
        let resolvedWalkProbeAttemptCount = strictWalkProbeAttemptCount ?? (expectedContinuousScrollEvidence ? 60 : 7)
        let resolvedWalkProbeVisibleAckCount = strictWalkProbeVisibleAckCount ?? resolvedWalkProbeAttemptCount
        let resolvedWalkMovementVisibleAckCorrelationCount = walkMovementVisibleAckCorrelationCount ?? (expectedContinuousScrollEvidence ? 60 : 0)
        let resolvedWalkMovementTemporalMatchCount = walkMovementTemporalMatchCount ?? (expectedContinuousScrollEvidence ? 60 : 0)
        let resolvedWalkMovementPairCount = walkMovementPairCount ?? (expectedContinuousScrollEvidence ? 60 : 0)
        let resolvedWalkMovementDirectionMatchCount = walkMovementDirectionMatchCount ?? (expectedContinuousScrollEvidence ? 60 : 0)
        let resolvedWalkMovementEvidenceRequired = walkMovementEvidenceRequired ?? expectedContinuousScrollEvidence
        let resolvedDashProbeAttemptCount = strictDashProbeAttemptCount ?? (expectedContinuousScrollEvidence ? 40 : 0)
        let resolvedDashProbeVisibleAckCount = strictDashProbeVisibleAckCount ?? resolvedDashProbeAttemptCount
        let resolvedDashInputActiveProbeCount = dashInputActiveProbeCount ?? resolvedDashProbeAttemptCount
        let resolvedDashEffectiveProbeCount = dashEffectiveProbeCount ?? resolvedDashProbeAttemptCount
        let resolvedDashMovementPairCount = dashMovementPairCount ?? resolvedDashProbeAttemptCount
        let resolvedDashTemporalMatchCount = dashTemporalMatchCount ?? resolvedDashProbeAttemptCount
        let resolvedDashVisibleAckCorrelationCount = dashVisibleAckCorrelationCount ?? resolvedDashProbeAttemptCount
        let resolvedDashFastReleaseCount = dashFastReleaseCount ?? resolvedDashProbeAttemptCount
        let resolvedDashDirectionMatchCount = dashDirectionMatchCount ?? resolvedDashProbeAttemptCount
        let resolvedDashSpeedTransitionCount = dashSpeedTransitionCount ?? resolvedDashProbeAttemptCount
        let resolvedDashStateEvidenceRequired = dashStateEvidenceRequired ?? expectedContinuousScrollEvidence
        let framePercentiles = resolvedTargetFPS == 60
            ? (p50: 16.67, p95: 18.0, p99: 19.0)
            : (p50: 25.0, p95: 26.0, p99: 28.0)

        let startedAt = Date(timeIntervalSince1970: 2_000_000_000)
        let campaignCreatedAt = startedAt.addingTimeInterval(-3_000)
        let endedAt = startedAt.addingTimeInterval(manualSeconds)
        let manualLaunchID = "manual-launch-1"
        let seed = GameCertificationCampaignSeed(
            campaignID: campaignID,
            createdAt: campaignCreatedAt,
            appVersion: seedAppVersion,
            appBuild: "1",
            gameID: gameID,
            gameTitle: gameTitle,
            expectedFingerprint: fingerprint,
            artifacts: .init(
                gameRootPath: gameRoot.path(percentEncoded: false),
                profilePayloadPath: profileURL.path(percentEncoded: false),
                helperVariantPath: helperRoot.path(percentEncoded: false),
                appBundlePath: appRoot.path(percentEncoded: false)
            )
        )
        let seedURL = root.appendingPathComponent("certification-seed.json")
        try writeEncodable(seed, to: seedURL)
        let seedSHA256 = try GameCertificationArtifactHasher.sha256(fileURL: seedURL)

        let manualDiagnosticsURL = root.appendingPathComponent("manual-diagnostics.ndjson")
        let manualDiagnosticEvents: [[String: Any]] = [
            ["timestamp": iso8601(startedAt), "launchID": manualLaunchID, "source": "manual-start"],
            [
                "timestamp": iso8601(startedAt.addingTimeInterval(manualDiagnosticSeconds ?? manualSeconds)),
                "launchID": manualLaunchID,
                "source": "manual-end"
            ]
        ]
        let manualDiagnosticData = try manualDiagnosticEvents
            .map { try JSONSerialization.data(withJSONObject: $0) }
            .reduce(into: Data()) { result, line in
                result.append(line)
                result.append(0x0A)
            }
        try manualDiagnosticData.write(to: manualDiagnosticsURL)
        var screenshots: [CertificationManualScreenshot] = []
        for (index, checkpoint) in ["title", "map", "menu", "battle_or_event"].enumerated() {
            let name = "\(checkpoint).png"
            let url = root.appendingPathComponent(name)
            try Data("pixels-\(checkpoint)".utf8).write(to: url)
            let actualScreenshotHash = try GameCertificationArtifactHasher.sha256(fileURL: url)
            screenshots.append(.init(
                checkpoint: checkpoint,
                path: name,
                sha256: index == 0
                    ? (screenshotHashOverride ?? actualScreenshotHash)
                    : actualScreenshotHash,
                launchID: manualLaunchID,
                capturedAt: screenshotOutsideManualLaunch
                    ? endedAt.addingTimeInterval(1)
                    : startedAt.addingTimeInterval(Double(index + 1) * 60)
            ))
        }
        let manual = GameCertificationManualManifest(
            schemaVersion: manualSchemaVersion,
            campaignID: manualCampaignIDOverride ?? campaignID,
            campaignSeedSHA256: seedSHA256,
            expectedFingerprint: fingerprint,
            gameID: gameID,
            gameTitle: gameTitle,
            passed: true,
            startedAt: startedAt,
            endedAt: endedAt,
            gameplaySeconds: manualSeconds,
            launchIDs: [manualLaunchID],
            checkpoints: GameCertificationEvidence.requiredManualCheckpoints,
            screenshots: screenshots,
            diagnostics: [.init(
                path: manualDiagnosticsURL.lastPathComponent,
                sha256: try GameCertificationArtifactHasher.sha256(fileURL: manualDiagnosticsURL),
                launchIDs: [manualLaunchID]
            )],
            notes: "fixture"
        )
        let manualURL = root.appendingPathComponent("manual.json")
        try writeEncodable(manual, to: manualURL)

        var smokeArtifacts: [CertificationSmokeArtifact] = []
        for run in 1 ... 3 {
            let runStableSeconds = run == 1 ? longestAutomatedSeconds : 600
            let observedRunSeconds = run == 1
                ? (observedLongestAutomatedSeconds ?? longestAutomatedSeconds)
                : 600
            let measurementStartedAt = smokeMeasurementStartsBeforeCampaign
                ? campaignCreatedAt.addingTimeInterval(-700 - Double(run))
                : campaignCreatedAt.addingTimeInterval(Double(run) * 700)
            let measurementEndedAt = measurementStartedAt.addingTimeInterval(observedRunSeconds)
            let automatedLaunchID = "automated-launch-\(run)"
            let smokeURL = root.appendingPathComponent("smoke-\(run).json")
            var smokePayload: [String: Any] = [
                "schemaVersion": resolvedSmokeSchemaVersion,
                "gameID": gameID.uuidString,
                "gameTitle": gameTitle,
                "run": run,
                "launchID": automatedLaunchID,
                "passed": true,
                "failureReasons": [],
                "firstFramePresented": true,
                "visualContentVerified": true,
                "visualProgressionVerified": true,
                "targetFPS": resolvedTargetFPS,
                "effectiveFPS": resolvedEffectiveFPS,
                "pacingWindowCount": 24,
                "stablePacingDurationSeconds": run == 1
                    ? (observedLongestAutomatedSeconds ?? longestAutomatedSeconds)
                    : 600,
                "stableGameplaySceneSeconds": run == 1
                    ? (observedLongestAutomatedSeconds ?? longestAutomatedSeconds)
                    : 600,
                "measurementWindowStartedAt": iso8601(measurementStartedAt),
                "measurementWindowEndedAt": iso8601(measurementEndedAt),
                "p50FrameTimeMilliseconds": framePercentiles.p50,
                "p95FrameTimeMilliseconds": framePercentiles.p95,
                "p99FrameTimeMilliseconds": framePercentiles.p99,
                "hitch33": run == 1 ? 2 : 0,
                "hitch50": 0,
                "hitch100": 0,
                "frameClockResetCount": smokeFrameClockResetCount,
                "frameClockResetEvidenceComplete": smokeFrameClockResetEvidenceComplete,
                "producerClockEvidenceComplete": smokeProducerClockEvidenceComplete,
                "producerClockMonotonic": smokeProducerClockMonotonic,
                "unexpectedGameplayClockGapCount": smokeUnexpectedGameplayClockGapCount,
                "measurementProducerStartedMicroseconds": 1_000_000_000_000,
                "measurementProducerEndedMicroseconds": 1_000_000_000_000 + smokeProducerDurationMicroseconds,
                "inputLatencyP95Frames": run == 1 ? 1.0 as Any : NSNull(),
                "sustainedMemoryGrowth": run == 1 ? false as Any : NSNull(),
                "busyWaitRegression": false,
                "automatedQualityComplete": run == 1,
                "continuousScrollEvidenceRequired": resolvedContinuousScrollEvidenceRequired,
                "continuousScrollEvidenceComplete": continuousScrollEvidenceComplete,
                "strictFinalInputVisualProgressionRequired": resolvedFinalInputVisualRequired,
                "strictFinalInputVisualProgressionComplete": strictFinalInputVisualProgressionComplete,
                "strictFinalInputAckSerial": (resolvedFinalInputAckSerial as Any?) ?? NSNull(),
                "strictFinalInputVisualProbeCount": resolvedFinalInputVisualProbeCount,
                "strictFinalInputVisualSignatureCount": resolvedFinalInputVisualSignatureCount,
                "strictWalkProbeAttemptCount": resolvedWalkProbeAttemptCount,
                "strictWalkProbeVisibleAckCount": resolvedWalkProbeVisibleAckCount,
                "strictInputMeasurementBaselineSerial": 5,
                "strictInputMeasurementBaselinePresent": strictInputMeasurementBaselinePresent,
                "walkMovementVisibleAckCorrelationCount": resolvedWalkMovementVisibleAckCorrelationCount,
                "walkMovementTemporalMatchCount": resolvedWalkMovementTemporalMatchCount,
                "walkMovementPairCount": resolvedWalkMovementPairCount,
                "walkMovementDirectionMatchCount": resolvedWalkMovementDirectionMatchCount,
                "walkMovementUnmatchedProbeCount": walkMovementUnmatchedProbeCount,
                "walkMovementEvidenceRequired": resolvedWalkMovementEvidenceRequired,
                "walkMovementEvidenceComplete": walkMovementEvidenceComplete,
                "strictDashProbeAttemptCount": resolvedDashProbeAttemptCount,
                "strictDashProbeVisibleAckCount": resolvedDashProbeVisibleAckCount,
                "dashInputActiveProbeCount": resolvedDashInputActiveProbeCount,
                "dashEffectiveProbeCount": resolvedDashEffectiveProbeCount,
                "dashMovementPairCount": resolvedDashMovementPairCount,
                "dashTemporalMatchCount": resolvedDashTemporalMatchCount,
                "dashVisibleAckCorrelationCount": resolvedDashVisibleAckCorrelationCount,
                "dashFastReleaseCount": resolvedDashFastReleaseCount,
                "dashDirectionMatchCount": resolvedDashDirectionMatchCount,
                "dashSpeedTransitionCount": resolvedDashSpeedTransitionCount,
                "dashUnmatchedStateProbeCount": dashUnmatchedStateProbeCount,
                "dashStateEvidenceRequired": resolvedDashStateEvidenceRequired,
                "dashStateEvidenceComplete": dashStateEvidenceComplete
            ]
            if gameID == Self.zGameID, includePokemonZParity {
                let makeParity: (BehaviorParityMetrics.ReferencePlatform, Double, Double) throws -> Any = {
                    platform, refreshRate, temporalScale in
                    let metrics = BehaviorParityMetrics(
                        gameID: gameID,
                        capturedAt: measurementStartedAt,
                        platform: platform,
                        displayRefreshRate: refreshRate,
                        targetFramesPerSecond: 60,
                        effectiveFramesPerSecond: 59.8,
                        frameTimeP95Milliseconds: 18,
                        maximumFrameTimeMilliseconds: 90,
                        logicTickP95Milliseconds: 18,
                        walkingTileMilliseconds: 1_000 * temporalScale,
                        runningTileMilliseconds: 700 * temporalScale,
                        timerRate: temporalScale,
                        transitionDurationMilliseconds: 500 * temporalScale,
                        audioDurationMilliseconds: 1_000 * temporalScale,
                        inputLatencyP95Milliseconds: 20,
                        sampleDurationSeconds: 600,
                        sampleCount: 36_000,
                        profileFingerprint: fingerprint.profile
                    )
                    return try JSONSerialization.jsonObject(with: JSONEncoder().encode(metrics))
                }
                smokePayload["behaviorParity"] = try [
                    makeParity(.iOS, 60, 1.0),
                    makeParity(.standaloneMac, 60, 1.01),
                    makeParity(.runnerMac, run == 2 ? 120 : 60, 1.005)
                ]
            }
            try writeJSON(smokePayload, to: smokeURL)
            let actualHash = try GameCertificationArtifactHasher.sha256(fileURL: smokeURL)
            let runSeedURL = root.appendingPathComponent("smoke-\(run)-seed.json")
            let runProfileURL = root.appendingPathComponent("smoke-\(run)-profile.json")
            try fm.copyItem(at: profileURL, to: runProfileURL)
            let runSeed = GameCertificationCampaignSeed(
                campaignID: campaignID,
                createdAt: campaignCreatedAt,
                appVersion: seedAppVersion,
                appBuild: "1",
                gameID: gameID,
                gameTitle: gameTitle,
                expectedFingerprint: fingerprint,
                artifacts: .init(
                    gameRootPath: gameRoot.path(percentEncoded: false),
                    profilePayloadPath: runProfileURL.path(percentEncoded: false),
                    helperVariantPath: helperRoot.path(percentEncoded: false),
                    appBundlePath: appRoot.path(percentEncoded: false)
                )
            )
            try writeEncodable(runSeed, to: runSeedURL)
            let runSeedSHA256 = try GameCertificationArtifactHasher.sha256(fileURL: runSeedURL)
            let bindingURL = root.appendingPathComponent("smoke-\(run)-binding.json")
            let launchStartedAt = measurementStartedAt.addingTimeInterval(-30)
            try writeJSON([
                "schemaVersion": 2,
                "campaignID": (smokeBindingCampaignIDOverride ?? campaignID).uuidString,
                "campaignCreatedAt": iso8601(campaignCreatedAt),
                "gameID": gameID.uuidString,
                "gameTitle": gameTitle,
                "gameRootPath": gameRoot.path(percentEncoded: false),
                "launchStartedEpoch": launchStartedAt.timeIntervalSince1970,
                "seedMtimeEpoch": launchStartedAt.timeIntervalSince1970 + 1,
                "profileMtimeEpoch": launchStartedAt.timeIntervalSince1970 + 1,
                "seedSHA256": runSeedSHA256,
                "profileSHA256": fingerprint.profile,
                "expectedFingerprint": try JSONSerialization.jsonObject(with: JSONEncoder().encode(fingerprint)),
                "launchID": smokeBindingLaunchIDOverride ?? automatedLaunchID,
                "measurementStartedAt": iso8601(measurementStartedAt),
                "measurementEndedAt": iso8601(measurementEndedAt),
                "measurementProducerStartedMicroseconds": 1_000_000_000_000 + smokeBindingProducerStartOffset,
                "measurementProducerEndedMicroseconds": 1_000_000_000_000 + smokeProducerDurationMicroseconds,
                "smokeReportSHA256": actualHash,
                "passed": true
            ], to: bindingURL)
            smokeArtifacts.append(.init(
                path: smokeURL.lastPathComponent,
                sha256: run == 1 ? (smokeHashOverride ?? actualHash) : actualHash,
                stableGameplaySeconds: runStableSeconds,
                bindingValidation: .init(
                    path: bindingURL.lastPathComponent,
                    sha256: try GameCertificationArtifactHasher.sha256(fileURL: bindingURL)
                ),
                campaignSeed: .init(path: runSeedURL.lastPathComponent, sha256: runSeedSHA256),
                profilePayload: .init(path: runProfileURL.lastPathComponent, sha256: fingerprint.profile)
            ))
        }

        let gameplayURL = root.appendingPathComponent("gameplay-report.json")
        try writeJSON([
            "schemaVersion": gameplaySchemaVersion,
            "reportKind": "nativeMKXP-gameplay-harness",
            "certificationClaim": false,
            "gameID": gameID.uuidString,
            "gameTitle": gameTitle,
            "fingerprint": gameplaySchemaVersion >= 2
                ? try JSONSerialization.jsonObject(with: JSONEncoder().encode(gameplayFingerprintOverride ?? fingerprint))
                : NSNull(),
            "campaignBinding": gameplaySchemaVersion >= 2
                ? [
                    "campaignID": (gameplayCampaignIDOverride ?? campaignID).uuidString,
                    "campaignCreatedAt": iso8601(campaignCreatedAt),
                    "seedSHA256": seedSHA256,
                    "profilePayloadSHA256": (gameplayFingerprintOverride ?? fingerprint).profile,
                    "saveLaunchDigest": "\(seedSHA256):\((gameplayFingerprintOverride ?? fingerprint).profile)",
                    "reloadLaunchDigest": "\(seedSHA256):\((gameplayFingerprintOverride ?? fingerprint).profile)",
                    "consistent": gameplayBindingConsistent
                ]
                : NSNull(),
            "passed": gameplayPassed,
            "failureReasons": gameplayPassed ? [] : ["save_missing_after_reload"],
            "launches": [
                ["phase": "save", "launchID": "gameplay-save"],
                ["phase": "reload", "launchID": "gameplay-reload"]
            ],
            "input": ["injectedKeyEvents": 8, "failedKeyEvents": 0],
            "checkpoints": [
                "save": ["new_or_load_requested", "movement_requested", "menu_requested", "save_requested"],
                "reload": ["reload_requested"]
            ],
            "expectations": [
                ["phase": "save", "kind": "scene", "expected": "Scene_Map", "policy": "required", "telemetryAvailable": true, "passed": true],
                ["phase": "save", "kind": "audio", "expected": "bgm", "policy": "required", "telemetryAvailable": audioTelemetryAvailable, "passed": audioTelemetryAvailable],
                ["phase": "save", "kind": "audio", "expected": "se", "policy": "required", "telemetryAvailable": audioTelemetryAvailable, "passed": audioTelemetryAvailable],
                ["phase": "reload", "kind": "scene", "expected": "Scene_Map", "policy": "required", "telemetryAvailable": true, "passed": true],
                ["phase": "reload", "kind": "audio", "expected": "bgm", "policy": "required", "telemetryAvailable": audioTelemetryAvailable, "passed": audioTelemetryAvailable]
            ],
            "saves": [
                "createdOrChangedAfterSavePhase": true,
                "persistedBeforeReload": true,
                "presentAfterReload": true
            ],
            "shutdown": [
                "save": ["normalShutdown": true, "appExitObserved": true, "orphanCount": 0],
                "reload": ["normalShutdown": true, "appExitObserved": true, "orphanCount": 0]
            ],
            "externalState": ["unchanged": true],
            "fatalDiagnostics": []
        ], to: gameplayURL)
        let gameplayArtifact = CertificationHashedArtifact(
            path: gameplayURL.lastPathComponent,
            sha256: try GameCertificationArtifactHasher.sha256(fileURL: gameplayURL)
        )

        let manifest = GameCertificationAssemblyManifest(
            gameID: gameID,
            gameTitle: gameTitle,
            expectedFingerprint: fingerprintOverride ?? fingerprint,
            campaignSeed: .init(path: seedURL.lastPathComponent, sha256: seedSHA256),
            artifacts: .init(
                gameRootPath: gameRoot.lastPathComponent,
                profilePayloadPath: profileURL.lastPathComponent,
                helperVariantPath: helperRoot.lastPathComponent,
                appBundlePath: appRoot.lastPathComponent
            ),
            automation: .init(
                smokeReports: smokeArtifacts,
                gameplayReport: gameplayArtifact,
                quality: .init(
                    framesOver33Milliseconds: declaredFramesOver33,
                    framesOver50Milliseconds: 0,
                    framesOver100Milliseconds: 0,
                    inputLatencyP95Frames: 1,
                    sustainedMemoryGrowth: false,
                    busyWaitRegression: false
                )
            ),
            manualManifestPath: manualURL.lastPathComponent
        )
        let manifestURL = root.appendingPathComponent("assembly.json")
        try writeEncodable(manifest, to: manifestURL)
        return Fixture(
            root: root,
            manifestURL: manifestURL,
            fingerprint: fingerprint,
            gameRoot: gameRoot,
            helperRoot: helperRoot,
            gameID: gameID,
            gameTitle: gameTitle
        )
    }

    private func writeEncodable<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url)
    }

    private func writeJSON(_ object: Any, to url: URL) throws {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    }

    private func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
