@testable import CompatibilityKit
import CryptoKit
import Darwin
import Foundation
import PlayerCore
import XCTest

final class StagedImportAndLibraryCacheTests: XCTestCase {
    func testLegacyClassicAliasesRemainByteForByteStableDespiteAlternateScripts() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        for engine in [EngineKind.rgssXP, .rgssVX, .rgssVXAce] {
            let root = fixture.root.appendingPathComponent(engine.rawValue)
            try FileManager.default.createDirectory(at: root.appendingPathComponent("Custom"), withIntermediateDirectories: true)
            let iniBytes = Data("[Game]\nScripts=Custom\\Code.rxdata\nTitle=Fixture\n".utf8)
            try iniBytes.write(to: root.appendingPathComponent("Game.ini"))
            try Data("alternate-script-v1".utf8).write(to: root.appendingPathComponent("Custom/Code.rxdata"))
            var material = Data("rpgmr-game-fingerprint-v1\0\(engine.rawValue)\ngame.ini\0".utf8)
            material.append(iniBytes)
            let expected = SHA256.hash(data: material).map { String(format: "%02x", $0) }.joined()
            let before = try GameContentIdentity.computeLegacy(engine: engine, rootURL: root)
            XCTAssertEqual(before.algorithm, GameContentIdentity.legacyAlgorithm)
            XCTAssertEqual(before.digest, expected)
            try Data("alternate-script-v2".utf8).write(to: root.appendingPathComponent("Custom/Code.rxdata"))
            XCTAssertEqual(before, try GameContentIdentity.computeLegacy(engine: engine, rootURL: root),
                           "Legacy backup aliases stay stable; certification uses full v2 instead")
        }
    }

    func testDescriptorLegacyFallbackSupportsUraniumWithoutCreatingClassicFiles() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let first = fixture.root.appendingPathComponent("Uranium-A")
        let second = fixture.root.appendingPathComponent("Uranium-B")
        for root in [first, second] { try makeDescriptorOnlyXP(at: root, scriptBytes: Data("scripts-a".utf8)) }
        let identity = try GameContentIdentity.computeLegacy(engine: .rgssXP, rootURL: first)
        XCTAssertEqual(identity.algorithm, GameContentIdentity.legacyDescriptorAlgorithm)
        XCTAssertEqual(identity, try GameContentIdentity.computeLegacy(engine: .rgssXP, rootURL: second))
        let detected = try EngineDetector.detectGame(at: first)
        XCTAssertEqual(detected.projectDescriptor?.encryptedArchiveURL?.lastPathComponent, "Uranium.rgssad")
        XCTAssertEqual(try GameCertificationArtifactHasher.game(rootURL: first),
                       try GameContentIdentity.compute(engine: .rgssXP, rootURL: first).digest)
        try makeDescriptorOnlyXP(at: second, scriptBytes: Data("scripts-b".utf8))
        XCTAssertNotEqual(identity, try GameContentIdentity.computeLegacy(engine: .rgssXP, rootURL: second))
        try Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=Changed\n".utf8)
            .write(to: first.appendingPathComponent("Uranium.ini"))
        XCTAssertNotEqual(identity, try GameContentIdentity.computeLegacy(engine: .rgssXP, rootURL: first))
        for path in ["Game.ini", "Game.rgssad", "Data/Scripts.rxdata"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: first.appendingPathComponent(path).path))
        }
        XCTAssertThrowsError(try GameContentIdentity.computeLegacy(engine: .rgssVXAce, rootURL: first))
    }

    func testDescriptorLegacyFallbackRejectsSymbolicArchive() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let root = fixture.root.appendingPathComponent("Uranium")
        try makeDescriptorOnlyXP(at: root, scriptBytes: Data("scripts".utf8))
        let archive = root.appendingPathComponent("Uranium.rgssad")
        let outside = fixture.root.appendingPathComponent("outside.rgssad")
        try FileManager.default.moveItem(at: archive, to: outside)
        try FileManager.default.createSymbolicLink(at: archive, withDestinationURL: outside)
        XCTAssertThrowsError(try GameContentIdentity.computeLegacy(engine: .rgssXP, rootURL: root)) { error in
            XCTAssertEqual(error as? GameContentIdentityError, .symbolicLinkRejected("Uranium.rgssad"))
        }
    }

    private func makeDescriptorOnlyXP(at root: URL, scriptBytes: Data) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=Pokemon Uranium\n".utf8)
            .write(to: root.appendingPathComponent("Uranium.ini"))
        var output = Data("RGSSAD\0".utf8)
        output.append(1)
        var key: UInt32 = 0xDEAD_CAFE
        func appendWord(_ value: UInt32) {
            var encrypted = (value ^ key).littleEndian
            output.append(Data(bytes: &encrypted, count: 4))
            key = key &* 7 &+ 3
        }
        let name = Array("Data/Scripts.rxdata".utf8)
        appendWord(UInt32(name.count))
        for byte in name {
            output.append(byte ^ UInt8(truncatingIfNeeded: key))
            key = key &* 7 &+ 3
        }
        appendWord(UInt32(scriptBytes.count))
        output.append(scriptBytes)
        try output.write(to: root.appendingPathComponent("Uranium.rgssad"))
    }

    func testStreamingGameIdentityMatchesLegacyV1DigestByteForByte() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Fingerprint MZ", isDirectory: true)
        try makeMZGame(at: source)

        let identity = try GameContentIdentity.computeLegacy(engine: .rmmz, rootURL: source)

        XCTAssertEqual(identity.algorithm, "rpgmr-game-fingerprint-v1")
        XCTAssertEqual(identity.digest, try legacyMZFingerprint(rootURL: source))
    }

    func testV2IdentityIncludesMapsAndAssetsOutsideLegacyEntrypoints() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let first = fixture.root.appendingPathComponent("Content V1", isDirectory: true)
        let second = fixture.root.appendingPathComponent("Content V2", isDirectory: true)
        try makeMZGame(at: first)
        try makeMZGame(at: second)
        try FileManager.default.createDirectory(
            at: first.appendingPathComponent("data", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: second.appendingPathComponent("data", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("{\"map\":1}".utf8).write(to: first.appendingPathComponent("data/Map001.json"))
        try Data("{\"map\":2}".utf8).write(to: second.appendingPathComponent("data/Map001.json"))

        let firstIdentity = try GameContentIdentity.compute(engine: .rmmz, rootURL: first)
        let secondIdentity = try GameContentIdentity.compute(engine: .rmmz, rootURL: second)

        XCTAssertEqual(firstIdentity.schemaVersion, 2)
        XCTAssertEqual(firstIdentity.algorithm, "rpgmr-game-content-v2")
        XCTAssertNotEqual(firstIdentity, secondIdentity)
    }

    func testV2IdentityOnlyExcludesExactRootSaveFilesAndOSMetadata() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let root = fixture.root.appendingPathComponent(
            "Strict identity exclusions",
            isDirectory: true
        )
        try makeMZGame(at: root)
        let baseline = try GameContentIdentity.compute(
            engine: .rmmz,
            rootURL: root
        )

        let rootSave = root.appendingPathComponent("Save001.rmmzsave")
        try Data("mutable-save-v1".utf8).write(to: rootSave)
        let withRootSave = try GameContentIdentity.compute(
            engine: .rmmz,
            rootURL: root
        )
        XCTAssertEqual(baseline, withRootSave)
        try Data("mutable-save-v2".utf8).write(to: rootSave)
        XCTAssertEqual(
            withRootSave,
            try GameContentIdentity.compute(engine: .rmmz, rootURL: root)
        )

        let ambiguousSave = root.appendingPathComponent("Save.rxdata")
        try Data("not-an-exact-slot-v1".utf8).write(to: ambiguousSave)
        let ambiguousSaveV1 = try GameContentIdentity.compute(
            engine: .rmmz,
            rootURL: root
        )
        try Data("not-an-exact-slot-v2".utf8).write(to: ambiguousSave)
        XCTAssertNotEqual(
            ambiguousSaveV1,
            try GameContentIdentity.compute(engine: .rmmz, rootURL: root)
        )

        let saveDirectory = root.appendingPathComponent(
            "Save",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: saveDirectory,
            withIntermediateDirectories: true
        )
        let plugin = saveDirectory.appendingPathComponent("plugin.rb")
        try Data("PLUGIN_VERSION = 1".utf8).write(to: plugin)
        let withPluginV1 = try GameContentIdentity.compute(
            engine: .rmmz,
            rootURL: root
        )
        try Data("PLUGIN_VERSION = 2".utf8).write(to: plugin)
        XCTAssertNotEqual(
            withPluginV1,
            try GameContentIdentity.compute(engine: .rmmz, rootURL: root)
        )

        let nestedHostLookingFile = root.appendingPathComponent(
            "data/.rpgmr-patch.rb"
        )
        try FileManager.default.createDirectory(
            at: nestedHostLookingFile.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("PATCH_VERSION = 1".utf8).write(
            to: nestedHostLookingFile
        )
        let withPatchV1 = try GameContentIdentity.compute(
            engine: .rmmz,
            rootURL: root
        )
        try Data("PATCH_VERSION = 2".utf8).write(
            to: nestedHostLookingFile
        )
        XCTAssertNotEqual(
            withPatchV1,
            try GameContentIdentity.compute(engine: .rmmz, rootURL: root)
        )

        let dsStore = root.appendingPathComponent(".DS_Store")
        try Data("finder-v1".utf8).write(to: dsStore)
        let withMetadataV1 = try GameContentIdentity.compute(
            engine: .rmmz,
            rootURL: root
        )
        try Data("finder-v2".utf8).write(to: dsStore)
        XCTAssertEqual(
            withMetadataV1,
            try GameContentIdentity.compute(engine: .rmmz, rootURL: root)
        )
    }

    func testExecutionLeaseRunsExactSealedBytesAndIgnoresLaterSourceMutation() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent(
            "Lease Source",
            isDirectory: true
        )
        try makeMZGame(at: source)
        let scriptURL = source.appendingPathComponent("js/rmmz_core.js")
        let originalScript = Data("const VERSION = 1;".utf8)
        try originalScript.write(to: scriptURL)
        try Data("mutable save".utf8).write(
            to: source.appendingPathComponent("Save001.rmmzsave")
        )
        let leaseURL = fixture.root.appendingPathComponent(
            "Lease Runtime/session",
            isDirectory: true
        )

        let lease = try GameContentExecutionLease.materialize(
            engine: .rmmz,
            sourceRootURL: source,
            leaseDirectoryURL: leaseURL
        )
        defer { try? lease.release() }

        XCTAssertTrue(lease.hasIntactSeal())
        XCTAssertEqual(
            lease.identity,
            try GameContentIdentity.compute(
                engine: .rmmz,
                rootURL: lease.gameRootURL
            )
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: lease.gameRootURL
                    .appendingPathComponent("Save001.rmmzsave")
                    .path
            )
        )

        try Data("const VERSION = 2;".utf8).write(to: scriptURL)
        XCTAssertEqual(
            try Data(
                contentsOf: lease.gameRootURL
                    .appendingPathComponent("js/rmmz_core.js")
            ),
            originalScript
        )
        XCTAssertNotEqual(
            lease.identity,
            try GameContentIdentity.compute(engine: .rmmz, rootURL: source)
        )
        XCTAssertThrowsError(
            try Data("tamper".utf8).write(
                to: lease.gameRootURL
                    .appendingPathComponent("js/rmmz_core.js")
            )
        )

        try lease.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: leaseURL.path))
    }

    func testExecutionLeaseRejectsSymlinksAndRefusesUnmarkedRemoval() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent(
            "Lease Symlink Source",
            isDirectory: true
        )
        try makeMZGame(at: source)
        try FileManager.default.createSymbolicLink(
            at: source.appendingPathComponent("data-link"),
            withDestinationURL: source.appendingPathComponent("data")
        )
        let rejectedLeaseURL = fixture.root.appendingPathComponent(
            "Rejected Lease",
            isDirectory: true
        )
        XCTAssertThrowsError(
            try GameContentExecutionLease.materialize(
                engine: .rmmz,
                sourceRootURL: source,
                leaseDirectoryURL: rejectedLeaseURL
            )
        ) { error in
            guard case GameContentIdentityError.symbolicLinkRejected =
                error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: rejectedLeaseURL.path)
        )

        let ordinaryDirectory = fixture.root.appendingPathComponent(
            "Not A Lease",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: ordinaryDirectory,
            withIntermediateDirectories: true
        )
        XCTAssertThrowsError(
            try GameContentExecutionLease.removeMaterializedLease(
                at: ordinaryDirectory
            )
        ) { error in
            XCTAssertEqual(
                error as? GameContentExecutionLeaseError,
                .invalidLeaseMarker
            )
        }
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: ordinaryDirectory.path)
        )
    }

    func testExecutionLeaseStaticAdmissionDetectsSealMutation() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent(
            "Lease Admission Source",
            isDirectory: true
        )
        try makeMZGame(at: source)
        let leaseParent = fixture.root.appendingPathComponent(
            "ContentLeases",
            isDirectory: true
        )
        let leaseURL = leaseParent.appendingPathComponent(
            "admission",
            isDirectory: true
        )
        let lease = try GameContentExecutionLease.materialize(
            engine: .rmmz,
            sourceRootURL: source,
            leaseDirectoryURL: leaseURL
        )
        defer { try? lease.release() }

        XCTAssertTrue(
            GameContentExecutionLease.validateMaterializedLease(
                at: leaseURL,
                trustedParentURL: leaseParent,
                expectedIdentityDigest: lease.identity.digest
            )
        )
        XCTAssertFalse(
            GameContentExecutionLease.validateMaterializedLease(
                at: leaseURL,
                trustedParentURL: leaseParent,
                expectedIdentityDigest: String(repeating: "0", count: 64)
            )
        )

        let script = lease.gameRootURL.appendingPathComponent(
            "js/rmmz_core.js",
            isDirectory: false
        )
        XCTAssertEqual(chflags(script.path, 0), 0)
        XCTAssertEqual(chmod(script.path, 0o600), 0)
        XCTAssertFalse(lease.hasIntactSeal())
        XCTAssertFalse(
            GameContentExecutionLease.validateMaterializedLease(
                at: leaseURL,
                trustedParentURL: leaseParent,
                expectedIdentityDigest: lease.identity.digest
            )
        )
    }

    func testExecutionLeaseScavengerRemovesOnlyOwnedCompletedAndPartialLeases()
        throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent(
            "Lease Scavenger Source",
            isDirectory: true
        )
        try makeMZGame(at: source)
        let leaseParent = fixture.root.appendingPathComponent(
            "ContentLeases",
            isDirectory: true
        )
        let retained = try GameContentExecutionLease.materialize(
            engine: .rmmz,
            sourceRootURL: source,
            leaseDirectoryURL: leaseParent.appendingPathComponent("retained")
        )
        defer { try? retained.release() }
        let abandoned = try GameContentExecutionLease.materialize(
            engine: .rmmz,
            sourceRootURL: source,
            leaseDirectoryURL: leaseParent.appendingPathComponent("abandoned")
        )

        let partialID = UUID()
        let partialName =
            ".interrupted.partial-\(partialID.uuidString.lowercased())"
        let partial = leaseParent.appendingPathComponent(
            partialName,
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: partial.appendingPathComponent("Game", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("partial".utf8).write(
            to: partial.appendingPathComponent("Game/incomplete.bin")
        )
        let buildingMarker: [String: Any] = [
            "schemaVersion": GameContentExecutionLease.schemaVersion,
            "leaseID": partialID.uuidString,
            "finalDirectoryName": "interrupted"
        ]
        try JSONSerialization.data(
            withJSONObject: buildingMarker,
            options: [.sortedKeys]
        ).write(
            to: partial.appendingPathComponent(
                GameContentExecutionLease.buildingMarkerFilename
            )
        )
        let markerlessID = UUID().uuidString.lowercased()
        let markerless = leaseParent.appendingPathComponent(
            ".markerless.partial-\(markerlessID)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: markerless,
            withIntermediateDirectories: false
        )

        let unrelated = leaseParent.appendingPathComponent(
            "ordinary-cache",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: unrelated,
            withIntermediateDirectories: false
        )

        XCTAssertEqual(
            try GameContentExecutionLease.removeAbandonedLeases(
                in: leaseParent,
                excludingLeaseIDs: [retained.leaseID]
            ),
            3
        )
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: retained.leaseDirectoryURL.path
            )
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: abandoned.leaseDirectoryURL.path
            )
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: markerless.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testExecutionLeaseRemovalRejectsSymlinkRootAndMarker() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent(
            "Lease Removal Source",
            isDirectory: true
        )
        try makeMZGame(at: source)
        let leaseParent = fixture.root.appendingPathComponent(
            "ContentLeases",
            isDirectory: true
        )
        let lease = try GameContentExecutionLease.materialize(
            engine: .rmmz,
            sourceRootURL: source,
            leaseDirectoryURL: leaseParent.appendingPathComponent("real")
        )
        defer { try? lease.release() }

        let alias = leaseParent.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(
            at: alias,
            withDestinationURL: lease.leaseDirectoryURL
        )
        XCTAssertThrowsError(
            try GameContentExecutionLease.removeMaterializedLease(
                at: alias,
                trustedParentURL: leaseParent
            )
        )
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: lease.leaseDirectoryURL.path
            )
        )
        try FileManager.default.removeItem(at: alias)

        let marker = lease.leaseDirectoryURL.appendingPathComponent(
            GameContentExecutionLease.markerFilename
        )
        let markerData = try Data(contentsOf: marker)
        let externalMarker = fixture.root.appendingPathComponent(
            "external-marker.json"
        )
        try markerData.write(to: externalMarker)
        try FileManager.default.removeItem(at: marker)
        try FileManager.default.createSymbolicLink(
            at: marker,
            withDestinationURL: externalMarker
        )
        XCTAssertThrowsError(
            try GameContentExecutionLease.removeMaterializedLease(
                at: lease.leaseDirectoryURL,
                trustedParentURL: leaseParent
            )
        )
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: lease.leaseDirectoryURL.path
            )
        )
        try FileManager.default.removeItem(at: marker)
        try markerData.write(to: marker)
    }

    func testAmbiguousXPImportedAdmissionIsPreparedAutomaticallyAndPreservesOriginal() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Ambiguous XP", isDirectory: true)
        let original = try makeAmbiguousXP(at: source)
        // A folder resembling several known games is prepared from its own
        // content instead of being refused.
        let recipe = try GamePreparationResolver.resolve(detected: EngineDetector.detectGame(at: source), rootURL: source)
        XCTAssertTrue(recipe.isGeneric)
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let record = try await coordinator.addGame(from: source, mode: .imported)
        XCTAssertNotEqual(record.certificationState, .candidate, "No known game's shims are installed")
        let cached = try await coordinator.loadCachedGames()
        XCTAssertEqual(cached.map(\.id), [record.id])
        XCTAssertEqual(try sourceFileSnapshot(source), original)
    }

    func testAmbiguousXPExternalAdmissionIsPreparedAutomaticallyAndLeavesOriginalUntouched() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("External ambiguous XP", isDirectory: true)
        let original = try makeAmbiguousXP(at: source)
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let record = try await coordinator.addGame(from: source, mode: .external)
        XCTAssertNotEqual(record.certificationState, .candidate)
        let cached = try await coordinator.loadCachedGames()
        XCTAssertEqual(cached.map(\.id), [record.id])
        XCTAssertEqual(try sourceFileSnapshot(source), original,
                       "Admission must preserve assets, embedded saves, INI and hidden files")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(
            at: fixture.paths.importsDirectoryURL, includingPropertiesForKeys: nil
        ).isEmpty, "A linked folder is never copied")
    }

    func testConflictingXPSourceFolderAndINITitleIsPreparedAutomatically() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Pokemon Z", isDirectory: true)
        let original = try makeAmbiguousXP(at: source, title: "Pokemon Opalo")
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let record = try await coordinator.addGame(from: source, mode: .imported)
        XCTAssertNotEqual(record.certificationState, .candidate,
                          "Conflicting identity evidence must not install either game's shims")
        let cached = try await coordinator.loadCachedGames()
        XCTAssertEqual(cached.map(\.id), [record.id])
        XCTAssertEqual(try sourceFileSnapshot(source), original)
    }

    func testImportedDuplicateIsRejectedAndNewPublicationIsCleaned() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Duplicate MZ", isDirectory: true)
        try makeMZGame(at: source)
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        let first = try await coordinator.addGame(from: source, mode: .imported)
        do {
            _ = try await coordinator.addGame(from: source, mode: .imported)
            XCTFail("Expected duplicate content rejection")
        } catch let error as GameLibraryAdmissionError {
            XCTAssertEqual(error, .duplicateContent(existingTitle: first.title))
        }

        let cachedAfterDuplicate = try await coordinator.loadCachedGames()
        XCTAssertEqual(cachedAfterDuplicate.map(\.id), [first.id])
        let published = try FileManager.default.contentsOfDirectory(
            at: try fixture.paths.importsDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        XCTAssertEqual(published.map(\.lastPathComponent), [first.id.uuidString])
        let manifests = try FileManager.default.contentsOfDirectory(
            at: try fixture.paths.importManifestsDirectoryURL,
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(manifests.map(\.lastPathComponent), ["\(first.id.uuidString).json"])

        let stagingURL = try fixture.paths.importsDirectoryURL
            .appendingPathComponent(".staging", isDirectory: true)
        let failureMarkers = FileManager.default.enumerator(at: stagingURL, includingPropertiesForKeys: nil)?
            .compactMap { ($0 as? URL)?.lastPathComponent }
            .filter { $0 == "failure.json" } ?? []
        XCTAssertTrue(failureMarkers.isEmpty)
    }

    func testLookingForARepeatedGameOnlyReadsGamesOfTheSameSize() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let game = fixture.root.appendingPathComponent("Game", isDirectory: true)
        let copy = fixture.root.appendingPathComponent("Copy", isDirectory: true)
        let bigger = fixture.root.appendingPathComponent("Bigger", isDirectory: true)
        for root in [game, copy, bigger] { try makeMZGame(at: root) }
        try Data("one more map".utf8).write(to: bigger.appendingPathComponent("Map999.json"))
        let identity = try GameContentIdentity.compute(engine: .rmmz, rootURL: game)
        let signature = try GameContentIdentity.inventorySignature(rootURL: game)
        var read: [String] = []
        let compute: (EngineKind, URL, FileManager) throws -> GameContentIdentity = {
            read.append($1.lastPathComponent)
            return try GameContentIdentity.compute(engine: $0, rootURL: $1, fileManager: $2)
        }

        XCTAssertTrue(identity.matchesContent(ofGameAt: copy, signature: signature, compute: compute))
        XCTAssertFalse(identity.matchesContent(ofGameAt: bigger, signature: signature, compute: compute))
        XCTAssertEqual(read, ["Copy"])
        XCTAssertFalse(identity.matchesContent(ofGameAt: bigger, signature: nil, compute: compute))
    }

    func testTheQuickCountLooksAtTheSameFilesAsTheFullReading() throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let root = fixture.root.appendingPathComponent("Game", isDirectory: true)
        let counted = ["Game.ini", "Data/Scripts.rxdata", "Data/Save01.rxdata", "Graphics/Pokémon/ñandú.png"]
        let skipped = ["Save01.rxdata", ".DS_Store", "Graphics/Thumbs.db", "Graphics/Pokémon/.DS_Store"]
        for (index, path) in (counted + skipped).enumerated() {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data(repeating: 1, count: 10 + index).write(to: url)
        }

        let signature = try GameContentIdentity.inventorySignature(rootURL: root)
        XCTAssertEqual(signature.fileCount, counted.count)
        XCTAssertEqual(signature.totalBytes, 10 + 11 + 12 + 13)
        let before = try GameContentIdentity.compute(engine: .rgssXP, rootURL: root)
        for path in skipped { try Data("other".utf8).write(to: root.appendingPathComponent(path)) }
        XCTAssertEqual(try GameContentIdentity.compute(engine: .rgssXP, rootURL: root), before)
        XCTAssertEqual(try GameContentIdentity.inventorySignature(rootURL: root), signature)

        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Data/Link"), withDestinationURL: root.appendingPathComponent("Game.ini")
        )
        XCTAssertEqual(try GameContentIdentity.inventorySignature(rootURL: root), signature)
        XCTAssertThrowsError(try GameContentIdentity.inventorySignature(rootURL: fixture.root.appendingPathComponent("No")))
    }

    func testConcurrentImportedAdmissionsPublishExactlyOneCopy() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Concurrent imported MZ", isDirectory: true)
        try makeMZGame(at: source)
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let requestCount = 5
        let startGate = ConcurrentAdmissionStartGate(expected: requestCount)

        let outcomes = await withTaskGroup(of: ConcurrentAdmissionOutcome.self) { group in
            for _ in 0..<requestCount {
                group.addTask {
                    await startGate.wait()
                    do {
                        return .accepted(try await coordinator.addGame(from: source, mode: .imported))
                    } catch let error as GameLibraryAdmissionError {
                        return .rejected(error)
                    } catch {
                        return .unexpected(error.localizedDescription)
                    }
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }

        let accepted = outcomes.compactMap(\.acceptedRecord)
        XCTAssertEqual(accepted.count, 1, "outcomes=\(outcomes)")
        XCTAssertEqual(outcomes.filter(\.isDuplicateContentRejection).count, requestCount - 1)
        XCTAssertTrue(outcomes.filter(\.isUnexpected).isEmpty, "outcomes=\(outcomes)")
        let cached = try await coordinator.loadCachedGames()
        XCTAssertEqual(cached.map(\.id), accepted.map(\.id))
        let published = try FileManager.default.contentsOfDirectory(
            at: try fixture.paths.importsDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        XCTAssertEqual(published.map(\.lastPathComponent), accepted.map { $0.id.uuidString })
        let manifests = try FileManager.default.contentsOfDirectory(
            at: try fixture.paths.importManifestsDirectoryURL,
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(manifests.map(\.lastPathComponent), accepted.map { "\($0.id.uuidString).json" })
    }

    func testImportedDifferentVersionIsAccepted() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let firstSource = fixture.root.appendingPathComponent("MZ Version 1", isDirectory: true)
        let secondSource = fixture.root.appendingPathComponent("MZ Version 2", isDirectory: true)
        try makeMZGame(at: firstSource, version: "1.0")
        try makeMZGame(at: secondSource, version: "2.0")
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        let first = try await coordinator.addGame(from: firstSource, mode: .imported)
        let second = try await coordinator.addGame(from: secondSource, mode: .imported)

        XCTAssertNotEqual(first.id, second.id)
        let cachedVersions = try await coordinator.loadCachedGames()
        XCTAssertEqual(cachedVersions.count, 2)
    }

    func testImportedDuplicateIgnoresMutableSavesAndOSMetadata() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let firstSource = fixture.root.appendingPathComponent("MZ Mutable V1", isDirectory: true)
        let secondSource = fixture.root.appendingPathComponent("MZ Mutable V2", isDirectory: true)
        try makeMZGame(at: firstSource)
        try makeMZGame(at: secondSource)
        try Data("first save".utf8).write(to: firstSource.appendingPathComponent("Save01.rmmzsave"))
        try Data("second save".utf8).write(to: secondSource.appendingPathComponent("Save01.rmmzsave"))
        try Data("finder-a".utf8).write(to: firstSource.appendingPathComponent(".DS_Store"))
        try Data("finder-b".utf8).write(to: secondSource.appendingPathComponent(".DS_Store"))
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        let first = try await coordinator.addGame(from: firstSource, mode: .imported)
        do {
            _ = try await coordinator.addGame(from: secondSource, mode: .imported)
            XCTFail("Expected canonical duplicate rejection despite mutable-file differences")
        } catch let error as GameLibraryAdmissionError {
            XCTAssertEqual(error, .duplicateContent(existingTitle: first.title))
        }

        let cachedAfterDuplicate = try await coordinator.loadCachedGames()
        XCTAssertEqual(cachedAfterDuplicate.map(\.id), [first.id])
    }

    func testGamesWithSameEntrypointsButDifferentMapsAreBothAccepted() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let firstSource = fixture.root.appendingPathComponent("MZ Map 1", isDirectory: true)
        let secondSource = fixture.root.appendingPathComponent("MZ Map 2", isDirectory: true)
        try makeMZGame(at: firstSource)
        try makeMZGame(at: secondSource)
        for (root, map) in [(firstSource, "one"), (secondSource, "two")] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("data", isDirectory: true),
                withIntermediateDirectories: true
            )
            try Data(map.utf8).write(to: root.appendingPathComponent("data/Map001.json"))
        }
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        _ = try await coordinator.addGame(from: firstSource, mode: .imported)
        _ = try await coordinator.addGame(from: secondSource, mode: .imported)

        let games = try await coordinator.loadCachedGames()
        XCTAssertEqual(games.count, 2)
    }

    func testSameExternalLocationIsRejectedWithoutASecondRecord() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("External MZ", isDirectory: true)
        try makeMZGame(at: source)
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        let first = try await coordinator.addGame(from: source, mode: .external)
        do {
            _ = try await coordinator.addGame(from: source, mode: .external)
            XCTFail("Expected duplicate external location rejection")
        } catch let error as GameLibraryAdmissionError {
            XCTAssertEqual(error, .duplicateExternalLocation(existingTitle: first.title))
        }
        let cachedAfterDuplicate = try await coordinator.loadCachedGames()
        XCTAssertEqual(cachedAfterDuplicate.map(\.id), [first.id])
    }

    func testConcurrentExternalAdmissionsCreateExactlyOneRecord() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Concurrent external MZ", isDirectory: true)
        try makeMZGame(at: source)
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let requestCount = 20
        let startGate = ConcurrentAdmissionStartGate(expected: requestCount)

        let outcomes = await withTaskGroup(of: ConcurrentAdmissionOutcome.self) { group in
            for _ in 0..<requestCount {
                group.addTask {
                    await startGate.wait()
                    do {
                        return .accepted(try await coordinator.addGame(from: source, mode: .external))
                    } catch let error as GameLibraryAdmissionError {
                        return .rejected(error)
                    } catch {
                        return .unexpected(error.localizedDescription)
                    }
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }

        let accepted = outcomes.compactMap(\.acceptedRecord)
        XCTAssertEqual(accepted.count, 1, "outcomes=\(outcomes)")
        XCTAssertEqual(outcomes.filter(\.isDuplicateExternalRejection).count, requestCount - 1)
        XCTAssertTrue(outcomes.filter(\.isUnexpected).isEmpty, "outcomes=\(outcomes)")
        let cached = try await coordinator.loadCachedGames()
        XCTAssertEqual(cached.map(\.id), accepted.map(\.id))
    }

    func testRemovingExternalGameAlsoRemovesItsSecurityScopedBookmark() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("External removal", isDirectory: true)
        try makeMZGame(at: source)
        let bookmarkStore = try SecurityScopedBookmarkStore(fileURL: fixture.paths.bookmarksFileURL)
        let coordinator = try GameLibraryCoordinator(
            bookmarkStore: bookmarkStore,
            appPaths: fixture.paths
        )
        let record = try await coordinator.addGame(from: source, mode: .external)
        let bookmarkBeforeRemoval = try await bookmarkStore.resolveURL(for: record.id)
        XCTAssertNotNil(bookmarkBeforeRemoval)

        try await coordinator.remove(gameID: record.id)

        let bookmarkAfterRemoval = try await bookmarkStore.resolveURL(for: record.id)
        let gamesAfterRemoval = try await coordinator.loadCachedGames()
        XCTAssertNil(bookmarkAfterRemoval)
        XCTAssertTrue(gamesAfterRemoval.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testRemovalRejectsImportedRecordPointingOutsideManagedUUIDDirectory() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Imported removal", isDirectory: true)
        try makeMZGame(at: source)
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        var record = try await coordinator.addGame(from: source, mode: .imported)
        let managedURL = try XCTUnwrap(record.importedURL)
        let outside = fixture.root.appendingPathComponent("must-survive", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("owned by user".utf8).write(to: outside.appendingPathComponent("note.txt"))
        record.importedURL = outside
        let store = try GameLibraryStore(fileURL: fixture.paths.libraryFileURL)
        try await store.save([record])

        do {
            try await coordinator.remove(gameID: record.id)
            XCTFail("Expected unmanaged location rejection")
        } catch let error as GameLibraryRemovalError {
            XCTAssertEqual(error, .unmanagedImportedLocation)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.appendingPathComponent("note.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: managedURL.path))
        let gamesAfterRejection = try await coordinator.loadCachedGames()
        XCTAssertEqual(gamesAfterRejection.map(\.id), [record.id])
    }

    func testManagedRemovalRejectsSymlinkedImportedGamesRootWithoutTouchingExternalSentinel() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Symlinked removal", isDirectory: true)
        try makeMZGame(at: source)
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let record = try await coordinator.addGame(from: source, mode: .imported)
        let importsRoot = try fixture.paths.importsDirectoryURL
        let preservedManagedRoot = fixture.root.appendingPathComponent(
            "PreservedImportedGames",
            isDirectory: true
        )
        let externalRoot = fixture.root.appendingPathComponent("ExternalSentinelRoot", isDirectory: true)
        let externalGame = externalRoot.appendingPathComponent(record.id.uuidString, isDirectory: true)
        let sentinel = externalGame.appendingPathComponent("must-survive.txt", isDirectory: false)
        try FileManager.default.moveItem(at: importsRoot, to: preservedManagedRoot)
        try FileManager.default.createDirectory(at: externalGame, withIntermediateDirectories: true)
        try Data("owned outside the app".utf8).write(to: sentinel)
        try FileManager.default.createSymbolicLink(at: importsRoot, withDestinationURL: externalRoot)

        do {
            try await coordinator.remove(gameID: record.id)
            XCTFail("Expected symlinked managed-root rejection")
        } catch let error as GameLibraryRemovalError {
            XCTAssertEqual(error, .unmanagedImportedLocation)
        }

        XCTAssertEqual(try Data(contentsOf: sentinel), Data("owned outside the app".utf8))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: preservedManagedRoot.appendingPathComponent(record.id.uuidString).path
        ))
        let stored = try await GameLibraryStore(fileURL: fixture.paths.libraryFileURL).load()
        XCTAssertEqual(stored.map(\.id), [record.id])
    }

    func testManagedRemovalRecoveryRefusesSymlinkedImportedGamesRootAndPreservesStaging() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Symlinked recovery", isDirectory: true)
        try makeMZGame(at: source)
        try Data("recover me".utf8).write(to: source.appendingPathComponent("payload.bin"))
        let initialCoordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let record = try await initialCoordinator.addGame(from: source, mode: .imported)
        let crashingCoordinator = try GameLibraryCoordinator(
            appPaths: fixture.paths,
            _testingGameRemovalFaultInjector: { point in
                if point == .afterPayloadStaged { throw SimulatedRemovalCrash() }
            }
        )
        do {
            try await crashingCoordinator.remove(gameID: record.id)
            XCTFail("Expected simulated crash after staging")
        } catch is SimulatedRemovalCrash {
        }
        let stagingBeforeRecovery = try removalStagingEntries(for: fixture)
        XCTAssertEqual(stagingBeforeRecovery.filter { $0.pathExtension == "payload" }.count, 1)
        XCTAssertEqual(stagingBeforeRecovery.filter { $0.pathExtension == "json" }.count, 1)

        let importsRoot = try fixture.paths.importsDirectoryURL
        try FileManager.default.removeItem(at: importsRoot)
        let externalRoot = fixture.root.appendingPathComponent("ExternalRecoveryRoot", isDirectory: true)
        try FileManager.default.createDirectory(at: externalRoot, withIntermediateDirectories: true)
        let sentinel = externalRoot.appendingPathComponent("must-survive.txt", isDirectory: false)
        try Data("owned outside the app".utf8).write(to: sentinel)
        try FileManager.default.createSymbolicLink(at: importsRoot, withDestinationURL: externalRoot)

        let recoveringCoordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        do {
            _ = try await recoveringCoordinator.loadCachedGames()
            XCTFail("Expected recovery to reject the symlinked ImportedGames root")
        } catch let error as GameLibraryRemovalError {
            guard case .rollbackFailed = error else {
                return XCTFail("Unexpected recovery error: \(error)")
            }
        }

        XCTAssertEqual(try Data(contentsOf: sentinel), Data("owned outside the app".utf8))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: externalRoot.appendingPathComponent(record.id.uuidString).path
        ))
        XCTAssertEqual(try removalStagingEntries(for: fixture).count, 2)
        let stored = try await GameLibraryStore(fileURL: fixture.paths.libraryFileURL).load()
        XCTAssertEqual(stored.map(\.id), [record.id])
    }

    func testManagedRemovalRecoveryRestoresWholePayloadWhenRecordWasNotRemoved() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Removal crash before commit", isDirectory: true)
        try makeMZGame(at: source)
        try Data("must survive".utf8).write(to: source.appendingPathComponent("payload.bin"))
        let initialCoordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let record = try await initialCoordinator.addGame(from: source, mode: .imported)
        let expectedURL = try XCTUnwrap(record.importedURL)
        let crashingCoordinator = try GameLibraryCoordinator(
            appPaths: fixture.paths,
            _testingGameRemovalFaultInjector: { point in
                if point == .afterPayloadStaged { throw SimulatedRemovalCrash() }
            }
        )

        do {
            try await crashingCoordinator.remove(gameID: record.id)
            XCTFail("Expected simulated crash after staging")
        } catch is SimulatedRemovalCrash {
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: expectedURL.path))
        XCTAssertFalse(try removalStagingEntries(for: fixture).isEmpty)

        let recoveredCoordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let recoveredRecords = try await recoveredCoordinator.loadCachedGames()

        XCTAssertEqual(recoveredRecords.map(\.id), [record.id])
        XCTAssertEqual(
            try Data(contentsOf: expectedURL.appendingPathComponent("payload.bin")),
            Data("must survive".utf8)
        )
        XCTAssertTrue(try removalStagingEntries(for: fixture).isEmpty)
    }

    func testManagedRemovalRecoveryFinishesCommittedPartialCleanupWithoutRestoring() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Removal crash after commit", isDirectory: true)
        try makeMZGame(at: source)
        try Data("large payload".utf8).write(to: source.appendingPathComponent("payload.bin"))
        let initialCoordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let record = try await initialCoordinator.addGame(from: source, mode: .imported)
        let expectedURL = try XCTUnwrap(record.importedURL)
        let crashingCoordinator = try GameLibraryCoordinator(
            appPaths: fixture.paths,
            _testingGameRemovalFaultInjector: { point in
                if point == .afterRecordRemoved { throw SimulatedRemovalCrash() }
            }
        )

        do {
            try await crashingCoordinator.remove(gameID: record.id)
            XCTFail("Expected simulated crash after record removal")
        } catch is SimulatedRemovalCrash {
        }
        let payloadURL = try XCTUnwrap(
            removalStagingEntries(for: fixture).first(where: { $0.pathExtension == "payload" })
        )
        try FileManager.default.removeItem(at: payloadURL.appendingPathComponent("index.html"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: payloadURL.appendingPathComponent("payload.bin").path))

        let recoveredCoordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let recoveredRecords = try await recoveredCoordinator.loadCachedGames()

        XCTAssertTrue(recoveredRecords.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: expectedURL.path))
        XCTAssertTrue(try removalStagingEntries(for: fixture).isEmpty)
    }

    func testManagedRemovalCleanupFailureIsJournaledAndRecoveredOnNextLaunch() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Removal cleanup failure", isDirectory: true)
        try makeMZGame(at: source)
        let initialCoordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let record = try await initialCoordinator.addGame(from: source, mode: .imported)
        let expectedURL = try XCTUnwrap(record.importedURL)
        let failingCoordinator = try GameLibraryCoordinator(
            appPaths: fixture.paths,
            _testingGameRemovalFaultInjector: { point in
                if point == .beforePayloadCleanup { throw SimulatedRemovalCleanupFailure() }
            }
        )

        do {
            try await failingCoordinator.remove(gameID: record.id)
            XCTFail("Expected cleanup-pending result")
        } catch let error as GameLibraryRemovalError {
            guard case .cleanupPending = error else {
                return XCTFail("Unexpected removal error: \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: expectedURL.path))
        XCTAssertFalse(try removalStagingEntries(for: fixture).isEmpty)

        let recoveredCoordinator = try GameLibraryCoordinator(appPaths: fixture.paths)
        let recoveredRecords = try await recoveredCoordinator.loadCachedGames()
        XCTAssertTrue(recoveredRecords.isEmpty)
        XCTAssertTrue(try removalStagingEntries(for: fixture).isEmpty)
    }

    func testImportedCopyReportsOrderedProgressThroughAtomicPublication() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Progress MZ", isDirectory: true)
        try makeMZGame(at: source)
        try Data(repeating: 0x5A, count: 256 * 1_024).write(
            to: source.appendingPathComponent("payload.bin")
        )
        let recorder = ImportProgressRecorder()
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        _ = try await coordinator.addGame(
            from: source,
            mode: .imported,
            progress: { recorder.append($0) }
        )

        let updates = recorder.snapshot()
        XCTAssertEqual(updates.first?.phase, .inventory)
        XCTAssertTrue(updates.contains(where: { $0.phase == .copying }))
        XCTAssertTrue(updates.contains(where: { $0.phase == .validating }))
        XCTAssertEqual(updates.last?.phase, .publishing)
        let copying = updates.filter { $0.phase == .copying }
        XCTAssertEqual(copying.last?.completedBytes, copying.last?.totalBytes)
        XCTAssertEqual(copying.map(\.completedBytes), copying.map(\.completedBytes).sorted())
    }

    func testImportedGameIsValidatedHashedAndPublishedUnderUUID() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("MZ Source", isDirectory: true)
        try makeMZGame(at: source)
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        let record = try await coordinator.addGame(from: source, mode: .imported)

        let expected = try fixture.paths.importsDirectoryURL
            .appendingPathComponent(record.id.uuidString, isDirectory: true)
        XCTAssertEqual(record.title, "MZ Source")
        XCTAssertEqual(record.importedURL?.standardizedFileURL, expected.standardizedFileURL)
        let launchContext = try await coordinator.resolveLaunchContext(for: record)
        XCTAssertEqual(
            launchContext.request.entrypointURL?.standardizedFileURL,
            expected.appendingPathComponent("index.html").standardizedFileURL
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: expected.appendingPathComponent("index.html").path))
        let manifestURL = try fixture.paths.importManifestsDirectoryURL
            .appendingPathComponent("\(record.id.uuidString).json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(GameImportManifest.self, from: Data(contentsOf: manifestURL))
        XCTAssertEqual(manifest.gameID, record.id)
        XCTAssertEqual(manifest.engine, .rmmz)
        XCTAssertTrue(manifest.files.contains(where: { $0.relativePath == "js/rmmz_core.js" }))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: try fixture.paths.importsDirectoryURL.appendingPathComponent(".staging/\(manifest.transactionID.uuidString)").path
        ))
    }

    func testImportedCopyPreservesEmptyOverlayDirectories() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Overlay MZ", isDirectory: true)
        try makeMZGame(at: source)
        try FileManager.default.createDirectory(
            at: source.appendingPathComponent("patch", isDirectory: true),
            withIntermediateDirectories: true
        )
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        let record = try await coordinator.addGame(from: source, mode: .imported)

        let importedRoot = try XCTUnwrap(record.importedURL)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: importedRoot.appendingPathComponent("patch", isDirectory: true).path,
            isDirectory: &isDirectory
        ))
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testMissingHTMLEntrypointNeverPublishesOrAddsLibraryRow() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Broken MZ", isDirectory: true)
        try FileManager.default.createDirectory(
            at: source.appendingPathComponent("js", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("// core".utf8).write(to: source.appendingPathComponent("js/rmmz_core.js"))
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        do {
            _ = try await coordinator.addGame(from: source, mode: .imported)
            XCTFail("Expected staged entrypoint validation failure")
        } catch GameImportError.invalidEntrypoint {}

        let cachedAfterFailure = try await coordinator.loadCachedGames()
        XCTAssertTrue(cachedAfterFailure.isEmpty)
        let imports = try FileManager.default.contentsOfDirectory(
            at: try fixture.paths.importsDirectoryURL,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent != ".staging" }
        XCTAssertTrue(imports.isEmpty)
    }

    func testEscapingImportSymlinkIsRejectedBeforeCopy() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("Linked MZ", isDirectory: true)
        try makeMZGame(at: source)
        let outside = fixture.root.appendingPathComponent("outside.txt")
        try Data("outside".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: source.appendingPathComponent("escape.txt"),
            withDestinationURL: outside
        )
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        do {
            _ = try await coordinator.addGame(from: source, mode: .imported)
            XCTFail("Expected symbolic-link rejection")
        } catch GameImportError.symbolicLinkEscapesRoot {}
        let cachedAfterFailure = try await coordinator.loadCachedGames()
        XCTAssertTrue(cachedAfterFailure.isEmpty)
    }

    func testExternalHTMLGameUsesSandboxedSaveLocation() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let source = fixture.root.appendingPathComponent("External HTML MZ", isDirectory: true)
        try makeMZGame(at: source)
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        let record = try await coordinator.addGame(from: source, mode: .external)
        let context = try await coordinator.resolveLaunchContext(for: record)
        let expected = try fixture.paths.savesDirectoryURL
            .appendingPathComponent(record.id.uuidString, isDirectory: true)

        XCTAssertEqual(context.request.saveLocation.url.standardizedFileURL, expected.standardizedFileURL)
        XCTAssertNotEqual(context.request.saveLocation.url.standardizedFileURL, source.standardizedFileURL)
    }

    func testCachedLoadReturnsMissingGameBeforeBackgroundVerification() async throws {
        let fixture = try ImportFixture()
        defer { fixture.cleanup() }
        let missing = fixture.root.appendingPathComponent("Missing", isDirectory: true)
        let record = GameRecord(
            title: "Cached row",
            engine: .rmmv,
            runtimeKind: .html,
            sourceMode: .external,
            sourceURL: missing,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rmmv),
            runtimeSelectionMode: .automatic,
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        let store = try GameLibraryStore(fileURL: fixture.paths.libraryFileURL)
        try await store.save([record])
        let coordinator = try GameLibraryCoordinator(appPaths: fixture.paths)

        let cached = try await coordinator.loadCachedGames()
        XCTAssertEqual(cached.map(\.id), [record.id])
        let stream = await coordinator.verificationUpdates(for: cached)
        var states: [LibraryVerificationState] = []
        for await event in stream where event.update.gameID == record.id {
            states.append(event.update.state)
        }
        XCTAssertEqual(states.first, .verifying)
        XCTAssertEqual(states.last, .missing)
    }

    /// Both profiles have their real required shape; the script archive remains
    /// empty just as in detector fixtures. This test never executes Ruby.
    private func makeAmbiguousXP(at root: URL, title: String = "Pokemon Z Pokemon Opalo") throws -> [String: Data] {
        let files: [String: Data] = [
            "Game.ini": Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=\(title)\n".utf8),
            "Data/Scripts.rxdata": Data(),
            "Graphics/Titles/custom_background.png": Data("synthetic background".utf8),
            "Graphics/Titles/custom_pokelogo.png": Data("synthetic logo".utf8),
            "Graphics/Titles/pokestart.png": Data("synthetic title".utf8),
            "Audio/BGM/Titulo.ogg": Data("synthetic audio".utf8),
            "Save01.rxdata": Data("embedded save preservation sentinel".utf8),
            ".source-sentinel": Data("hidden source preservation sentinel".utf8)
        ]
        for (path, bytes) in files {
            let target = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: target)
        }
        return files
    }

    private func sourceFileSnapshot(_ root: URL) throws -> [String: Data] {
        let entries = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]))
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
        var snapshot: [String: Data] = [:]
        for case let file as URL in entries where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            let canonicalFile = file.resolvingSymlinksInPath().standardizedFileURL.path
            guard canonicalFile.hasPrefix(canonicalRoot + "/") else {
                XCTFail("Source snapshot escaped its temporary fixture root")
                continue
            }
            snapshot[String(canonicalFile.dropFirst(canonicalRoot.count + 1))] = try Data(contentsOf: file)
        }
        return snapshot
    }

    private func makeMZGame(at root: URL, version: String = "1.0") throws {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("js", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("<!doctype html>".utf8).write(to: root.appendingPathComponent("index.html"))
        try Data("// rmmz".utf8).write(to: root.appendingPathComponent("js/rmmz_core.js"))
        try Data("{\"name\":\"fixture\",\"version\":\"\(version)\"}".utf8).write(
            to: root.appendingPathComponent("package.json")
        )
    }

    private func legacyMZFingerprint(rootURL: URL) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data("rpgmr-game-fingerprint-v1\0rmmz\n".utf8))
        for relativePath in ["index.html", "js/rmmz_core.js", "package.json"] {
            let url = rootURL.appendingPathComponent(relativePath)
            guard FileManager.default.isReadableFile(atPath: url.path) else { continue }
            hasher.update(data: Data("\(relativePath.lowercased())\0".utf8))
            hasher.update(data: try Data(contentsOf: url, options: .mappedIfSafe))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

private struct SimulatedRemovalCrash: Error {}
private struct SimulatedRemovalCleanupFailure: Error {}

private enum ConcurrentAdmissionOutcome: CustomStringConvertible, Sendable {
    case accepted(GameRecord)
    case rejected(GameLibraryAdmissionError)
    case unexpected(String)

    var acceptedRecord: GameRecord? {
        guard case let .accepted(record) = self else { return nil }
        return record
    }

    var isDuplicateContentRejection: Bool {
        guard case .rejected(.duplicateContent) = self else { return false }
        return true
    }

    var isDuplicateExternalRejection: Bool {
        guard case .rejected(.duplicateExternalLocation) = self else { return false }
        return true
    }

    var isUnexpected: Bool {
        guard case .unexpected = self else { return false }
        return true
    }

    var description: String {
        switch self {
        case let .accepted(record):
            return "accepted(\(record.id.uuidString))"
        case let .rejected(error):
            return "rejected(\(error.localizedDescription))"
        case let .unexpected(message):
            return "unexpected(\(message))"
        }
    }
}

private actor ConcurrentAdmissionStartGate {
    private let expected: Int
    private var arrivals = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(expected: Int) {
        self.expected = expected
    }

    func wait() async {
        arrivals += 1
        if arrivals == expected {
            let pending = waiters
            waiters.removeAll()
            for waiter in pending {
                waiter.resume()
            }
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}

private func removalStagingEntries(for fixture: ImportFixture) throws -> [URL] {
    let root = fixture.paths.rootURL.appendingPathComponent("RemovalStaging", isDirectory: true)
    guard FileManager.default.fileExists(atPath: root.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(
        at: root,
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
    )
}

private final class ImportProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var updates: [GameImportProgress] = []

    func append(_ update: GameImportProgress) {
        lock.lock()
        updates.append(update)
        lock.unlock()
    }

    func snapshot() -> [GameImportProgress] {
        lock.lock()
        defer { lock.unlock() }
        return updates
    }
}

private struct ImportFixture {
    let root: URL
    let paths: AppPaths

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-ImportTests-\(UUID().uuidString)", isDirectory: true)
        paths = try AppPaths(applicationSupportRoot: root.appendingPathComponent("AppSupport", isDirectory: true))
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}
