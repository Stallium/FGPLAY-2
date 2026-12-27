import CloudKit
import CryptoKit
import Foundation
import PlayerCore
import XCTest

final class SaveSyncFoundationTests: XCTestCase {
    private let identity = GameContentIdentity(
        algorithm: GameContentIdentity.saveCompatibilityAlgorithm,
        engine: .rgssXP,
        digest: String(repeating: "a", count: 64)
    )

    func testSaveCompatibilityIdentitySurvivesGameUpdatesAndSeparatesProfiles() throws {
        let before = try GameContentIdentity.saveCompatibilityIdentity(
            engine: .rgssXP,
            stableGameIdentifier: "certified:pokemon-anil"
        )
        let after = try GameContentIdentity.saveCompatibilityIdentity(
            engine: .rgssXP,
            stableGameIdentifier: "CERTIFIED:POKEMON-ANIL"
        )
        let other = try GameContentIdentity.saveCompatibilityIdentity(
            engine: .rgssXP,
            stableGameIdentifier: "certified:pokemon-uranium"
        )
        XCTAssertEqual(before, after)
        XCTAssertNotEqual(before, other)
        XCTAssertEqual(before.algorithm, GameContentIdentity.saveCompatibilityAlgorithm)
    }

    func testRestorerRejectsEmptyCloudSnapshot() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let destination = workspace.appendingPathComponent("Saves", isDirectory: true)
        let empty = SaveSyncDecodedSnapshot(
            manifest: SaveSyncSnapshotManifest(
                gameIdentity: identity,
                files: [],
                totalByteCount: 0
            ),
            files: [:]
        )

        XCTAssertThrowsError(
            try SaveSyncSnapshotRestorer().restore(
                empty,
                toSavesDirectory: destination,
                sourceState: .runtimeStopped
            )
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .malformedPackage)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testCloudSyncStatusPersistsPendingFailureAndClearsAfterSuccess() throws {
        let suite = "SaveSyncFoundationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let failedAt = Date(timeIntervalSince1970: 1_800_000_100)
        let succeededAt = Date(timeIntervalSince1970: 1_800_000_200)

        CloudSaveSyncStatusStore.recordFailure(
            SaveSyncError.cloudAccountUnavailable,
            for: identity,
            at: failedAt,
            defaults: defaults
        )
        let pending = try XCTUnwrap(
            CloudSaveSyncStatusStore.status(for: identity, defaults: defaults)
        )
        XCTAssertEqual(pending.pendingSince, failedAt)
        XCTAssertTrue(pending.isPending)
        XCTAssertNotNil(pending.lastErrorMessage)

        CloudSaveSyncStatusStore.recordSuccess(
            for: identity,
            at: succeededAt,
            defaults: defaults
        )
        let completed = try XCTUnwrap(
            CloudSaveSyncStatusStore.status(for: identity, defaults: defaults)
        )
        XCTAssertEqual(completed.lastSuccessfulUploadAt, succeededAt)
        XCTAssertNil(completed.pendingSince)
        XCTAssertNil(completed.lastErrorMessage)
    }

    func testCloudErrorPresenterFindsNestedKeychainAndIntegrityFailures() {
        let nestedKeychain = NSError(
            domain: "SaveSyncFoundationTests",
            code: 1,
            userInfo: [NSUnderlyingErrorKey: SaveSyncError.cloudKeyNotSynchronized]
        )
        XCTAssertTrue(
            CloudSaveSyncErrorPresenter.localizedDescription(for: nestedKeychain)
                .contains("todavía no ha llegado")
        )

        let nestedIntegrity = NSError(
            domain: "SaveSyncFoundationTests",
            code: 2,
            userInfo: [NSUnderlyingErrorKey: SaveSyncError.authenticationFailed]
        )
        XCTAssertTrue(
            CloudSaveSyncErrorPresenter.localizedDescription(for: nestedIntegrity)
                .contains("dañado")
        )
        XCTAssertEqual(
            CloudSaveSyncErrorPresenter.diagnosticCode(for: nestedIntegrity),
            "SaveSyncError.authenticationFailed"
        )
        XCTAssertFalse(CloudSaveSyncErrorPresenter.isRetryable(nestedKeychain))
        XCTAssertFalse(CloudSaveSyncErrorPresenter.isRetryable(nestedIntegrity))
        XCTAssertTrue(
            CloudSaveSyncErrorPresenter.isRetryable(SaveSyncError.operationTimedOut)
        )
        XCTAssertTrue(
            CloudSaveSyncErrorPresenter.isRetryable(
                CKError(.networkFailure)
            )
        )
    }

    func testCloudOperationExecutorTimesOutWithoutPublishingAResult() async {
        do {
            _ = try await CloudSaveOperationExecutor.run(
                policy: CloudSaveRetryPolicy(
                    maximumAttempts: 1,
                    timeoutPerAttempt: 0.01,
                    baseRetryDelay: 0
                )
            ) {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                return "late"
            }
            XCTFail("The operation should time out")
        } catch {
            XCTAssertEqual(error as? SaveSyncError, .operationTimedOut)
        }
    }

    func testCloudOperationExecutorMapsCancellationToSafeError() async {
        let task = Task {
            try await CloudSaveOperationExecutor.run(
                policy: CloudSaveRetryPolicy(
                    maximumAttempts: 3,
                    timeoutPerAttempt: 1,
                    baseRetryDelay: 0
                )
            ) {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                return true
            }
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("The operation should be cancelled")
        } catch {
            XCTAssertEqual(error as? SaveSyncError, .operationCancelled)
        }
    }

    func testCloudOperationExecutorRetriesTimeoutThreeTimesButNotKeyFailure() async {
        let timeoutCounter = SaveSyncInvocationCounter()
        do {
            _ = try await CloudSaveOperationExecutor.run(
                policy: CloudSaveRetryPolicy(
                    maximumAttempts: 3,
                    timeoutPerAttempt: 0.01,
                    baseRetryDelay: 0
                )
            ) {
                await timeoutCounter.increment()
                try await Task.sleep(nanoseconds: 2_000_000_000)
                return true
            }
            XCTFail("The operation should exhaust its retries")
        } catch {
            XCTAssertEqual(error as? SaveSyncError, .operationTimedOut)
        }
        let timeoutInvocationCount = await timeoutCounter.value
        XCTAssertEqual(timeoutInvocationCount, 3)

        let keyCounter = SaveSyncInvocationCounter()
        do {
            let _: Bool = try await CloudSaveOperationExecutor.run(
                policy: CloudSaveRetryPolicy(
                    maximumAttempts: 3,
                    timeoutPerAttempt: 1,
                    baseRetryDelay: 0
                )
            ) {
                await keyCounter.increment()
                throw SaveSyncError.cloudKeyNotSynchronized
            }
            XCTFail("Key synchronization errors must not retry")
        } catch {
            XCTAssertEqual(error as? SaveSyncError, .cloudKeyNotSynchronized)
        }
        let keyInvocationCount = await keyCounter.value
        XCTAssertEqual(keyInvocationCount, 1)
    }

    func testCloudRetentionKeepsEightNewestSnapshotsAndNeverPrunesAnotherGame() throws {
        let records = (0..<10).map { index in
            CloudKitSaveSyncRecord(
                id: UUID(),
                createdAt: Date(timeIntervalSince1970: TimeInterval(index)),
                byteCount: 1_024 + index,
                sha256: String(repeating: "a", count: 64),
                gameIdentity: identity
            )
        }
        let otherIdentity = GameContentIdentity(
            algorithm: GameContentIdentity.saveCompatibilityAlgorithm,
            engine: .rgssXP,
            digest: String(repeating: "b", count: 64)
        )
        let otherGameRecord = CloudKitSaveSyncRecord(
            id: UUID(),
            createdAt: .distantPast,
            byteCount: 2_048,
            sha256: String(repeating: "b", count: 64),
            gameIdentity: otherIdentity
        )

        let deletionIDs = CloudKitSaveSyncClient.snapshotIDsExceedingRetentionLimit(
            in: records + [otherGameRecord],
            matching: identity
        )

        XCTAssertEqual(CloudKitSaveSyncClient.maximumSnapshotsPerGame, 8)
        XCTAssertEqual(deletionIDs, [records[1].id, records[0].id])
        XCTAssertFalse(deletionIDs.contains(otherGameRecord.id))
    }

    func testCloudRetentionPreservesJustUploadedSnapshotAcrossClockSkew() {
        let records = (0..<10).map { index in
            CloudKitSaveSyncRecord(
                id: UUID(),
                createdAt: Date(timeIntervalSince1970: TimeInterval(index)),
                byteCount: 1_024,
                sha256: String(repeating: "a", count: 64),
                gameIdentity: identity
            )
        }

        let deletionIDs = CloudKitSaveSyncClient.snapshotIDsExceedingRetentionLimit(
            in: records,
            matching: identity,
            preserving: records[0].id
        )

        XCTAssertEqual(deletionIDs, [records[2].id, records[1].id])
        XCTAssertFalse(deletionIDs.contains(records[0].id))
    }

    func testCloudRetentionConflictRetryKeepsBothDeviceUploadsDespiteClockSkew() {
        let original = (0..<8).map { index in
            CloudKitSaveSyncRecord(
                id: UUID(),
                createdAt: Date(timeIntervalSince1970: TimeInterval(100 + index)),
                byteCount: 1_024,
                sha256: String(repeating: "a", count: 64),
                gameIdentity: identity
            )
        }
        let originalOrder = original.sorted { $0.createdAt > $1.createdAt }.map(\.id)
        let macUpload = CloudKitSaveSyncRecord(
            id: UUID(),
            createdAt: .distantPast,
            byteCount: 1_024,
            sha256: String(repeating: "b", count: 64),
            gameIdentity: identity
        )
        let macPlan = CloudKitSaveSyncClient.retentionPlan(
            in: original,
            matching: identity,
            existingOrder: originalOrder,
            inserting: macUpload.id
        )

        // The iPhone's first write would lose the index change-tag race. Its
        // retry sees the Mac's committed order, not either device's clock.
        let iphoneUpload = CloudKitSaveSyncRecord(
            id: UUID(),
            createdAt: .distantFuture,
            byteCount: 1_024,
            sha256: String(repeating: "c", count: 64),
            gameIdentity: identity
        )
        let iphonePlan = CloudKitSaveSyncClient.retentionPlan(
            in: original + [macUpload],
            matching: identity,
            existingOrder: macPlan.retainedIDs,
            inserting: iphoneUpload.id
        )

        XCTAssertEqual(iphonePlan.retainedIDs.count, 8)
        XCTAssertEqual(Array(iphonePlan.retainedIDs.prefix(2)), [iphoneUpload.id, macUpload.id])
        XCTAssertFalse(iphonePlan.deletedIDs.contains(macUpload.id))
        XCTAssertFalse(iphonePlan.deletedIDs.contains(iphoneUpload.id))
    }

    func testCloudRetentionTrustsServerIndexWhenZoneChangesLagBehind() {
        let indexedUploadID = UUID()
        let incomingUploadID = UUID()
        let visibleRecords = (0..<7).map { index in
            CloudKitSaveSyncRecord(
                id: UUID(),
                createdAt: Date(timeIntervalSince1970: TimeInterval(index)),
                byteCount: 1_024,
                sha256: String(repeating: "a", count: 64),
                gameIdentity: identity
            )
        }

        let plan = CloudKitSaveSyncClient.retentionPlan(
            in: visibleRecords,
            matching: identity,
            existingOrder: [indexedUploadID] + visibleRecords.reversed().map(\.id),
            inserting: incomingUploadID
        )

        XCTAssertEqual(plan.retainedIDs.count, 8)
        XCTAssertEqual(Array(plan.retainedIDs.prefix(2)), [incomingUploadID, indexedUploadID])
        XCTAssertEqual(plan.deletedIDs, [visibleRecords[0].id])
    }

    func testCloudRetentionIndexRemovalDoesNotDeleteAnExtraSnapshotOnNextUpload() {
        let snapshots = (0..<8).map { index in
            CloudKitSaveSyncRecord(
                id: UUID(),
                createdAt: Date(timeIntervalSince1970: TimeInterval(100 - index)),
                byteCount: 1_024,
                sha256: String(repeating: "a", count: 64),
                gameIdentity: identity
            )
        }
        let deletedID = snapshots[0].id
        let remaining = Array(snapshots.dropFirst())
        let indexAfterDelete = CloudKitSaveSyncClient.retentionPlan(
            in: remaining,
            matching: identity,
            existingOrder: snapshots.map(\.id).filter { $0 != deletedID },
            inserting: nil
        )
        let nextUploadID = UUID()
        let planAfterUpload = CloudKitSaveSyncClient.retentionPlan(
            in: remaining,
            matching: identity,
            existingOrder: indexAfterDelete.retainedIDs,
            inserting: nextUploadID
        )

        XCTAssertEqual(indexAfterDelete.retainedIDs, remaining.map(\.id))
        XCTAssertEqual(planAfterUpload.retainedIDs, [nextUploadID] + remaining.map(\.id))
        XCTAssertTrue(planAfterUpload.deletedIDs.isEmpty)
    }

    func testCloudRetentionDoesNotReintroduceDeletedIDFromLaggingChangeStream() {
        let snapshots = (0..<8).map { index in
            CloudKitSaveSyncRecord(
                id: UUID(),
                createdAt: Date(timeIntervalSince1970: TimeInterval(100 - index)),
                byteCount: 1_024,
                sha256: String(repeating: "a", count: 64),
                gameIdentity: identity
            )
        }
        let deletedID = snapshots[0].id
        let retainedAfterDelete = snapshots.dropFirst().map(\.id)
        let incomingID = UUID()

        let plan = CloudKitSaveSyncClient.retentionPlan(
            in: snapshots, // The zone stream has not delivered the tombstone yet.
            matching: identity,
            existingOrder: retainedAfterDelete,
            inserting: incomingID,
            includesUnindexedRecords: false
        )

        XCTAssertEqual(plan.retainedIDs, [incomingID] + retainedAfterDelete)
        XCTAssertFalse(plan.retainedIDs.contains(deletedID))
        XCTAssertTrue(plan.deletedIDs.isEmpty)
    }

    func testCloudRetentionDeletesIndexedOverflowMissingFromChangeStream() {
        let indexedIDs = (0..<8).map { _ in UUID() }
        let visibleRecords = indexedIDs.dropLast().enumerated().map { index, id in
            CloudKitSaveSyncRecord(
                id: id,
                createdAt: Date(timeIntervalSince1970: TimeInterval(100 - index)),
                byteCount: 1_024,
                sha256: String(repeating: "a", count: 64),
                gameIdentity: identity
            )
        }
        let incomingID = UUID()

        let plan = CloudKitSaveSyncClient.retentionPlan(
            in: visibleRecords,
            matching: identity,
            existingOrder: indexedIDs,
            inserting: incomingID,
            includesUnindexedRecords: false
        )

        XCTAssertEqual(plan.retainedIDs, [incomingID] + Array(indexedIDs.dropLast()))
        XCTAssertEqual(plan.deletedIDs, [indexedIDs.last!])
    }

    func testCloudRetentionReconcilesLegacyUploadAndMissingIndexedOverflow() {
        let indexedIDs = (0..<8).map { _ in UUID() }
        let visibleIndexedRecords = indexedIDs.dropLast().enumerated().map { index, id in
            CloudKitSaveSyncRecord(
                id: id,
                createdAt: Date(timeIntervalSince1970: TimeInterval(100 - index)),
                byteCount: 1_024,
                sha256: String(repeating: "a", count: 64),
                gameIdentity: identity
            )
        }
        let legacyUpload = CloudKitSaveSyncRecord(
            id: UUID(),
            createdAt: .distantFuture,
            byteCount: 1_024,
            sha256: String(repeating: "b", count: 64),
            gameIdentity: identity
        )
        let incomingID = UUID()

        // A legacy client wrote `legacyUpload` without updating the index,
        // while its change stream has not delivered the indexed overflow ID.
        // The next modern writer must converge the physical set back to eight.
        let plan = CloudKitSaveSyncClient.retentionPlan(
            in: visibleIndexedRecords + [legacyUpload],
            matching: identity,
            existingOrder: indexedIDs,
            inserting: incomingID,
            includesUnindexedRecords: true
        )

        XCTAssertEqual(plan.retainedIDs, [incomingID] + Array(indexedIDs.dropLast()))
        XCTAssertEqual(Set(plan.deletedIDs), Set([legacyUpload.id, indexedIDs.last!]))
        XCTAssertEqual(plan.deletedIDs.count, 2)
    }

    func testCloudRetentionDeleteMigrationPrunesLegacyOverflow() {
        let remainingLegacyRecords = (0..<9).map { index in
            CloudKitSaveSyncRecord(
                id: UUID(),
                createdAt: Date(timeIntervalSince1970: TimeInterval(index)),
                byteCount: 1_024,
                sha256: String(repeating: "a", count: 64),
                gameIdentity: identity
            )
        }

        let plan = CloudKitSaveSyncClient.retentionPlan(
            in: remainingLegacyRecords,
            matching: identity,
            existingOrder: [],
            inserting: nil,
            includesUnindexedRecords: true
        )

        XCTAssertEqual(plan.retainedIDs.count, 8)
        XCTAssertEqual(plan.deletedIDs, [remainingLegacyRecords[0].id])
    }

    func testEncryptedRoundTripReadsOnlyExplicitSaveDirectoryAndUsesLocalTransport() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let gameRoot = workspace.appendingPathComponent("Example Game", isDirectory: true)
        let saves = gameRoot.appendingPathComponent("Saves", isDirectory: true)
        let nested = saves.appendingPathComponent("profiles", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("game configuration".utf8).write(
            to: gameRoot.appendingPathComponent("Game.ini")
        )
        let saveOne = Data([0, 1, 2, 3, 4, 5])
        let saveTwo = Data("settings".utf8)
        try saveOne.write(to: saves.appendingPathComponent("Save01.rxdata"))
        try saveTwo.write(to: nested.appendingPathComponent("config.json"))
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: timestamp],
            ofItemAtPath: saves.appendingPathComponent("Save01.rxdata").path
        )

        let codec = try SaveSyncPackageCodec(key: encryptionKey())
        let encoded = try codec.encodeSnapshot(
            fromSavesDirectory: saves,
            gameIdentity: identity,
            sourceState: .runtimeStopped,
            conflictStrategy: .keepBoth,
            snapshotID: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
            createdAt: timestamp
        )
        let decoded = try codec.decodePackage(encoded.data, expectedGameIdentity: identity)

        XCTAssertEqual(decoded.manifest.schemaVersion, SaveSyncSnapshotManifest.schemaVersion)
        XCTAssertEqual(decoded.manifest.conflictStrategy, .keepBoth)
        XCTAssertEqual(decoded.manifest.files.map(\.relativePath), ["Save01.rxdata", "profiles/config.json"])
        XCTAssertEqual(decoded.manifest.totalByteCount, Int64(saveOne.count + saveTwo.count))
        XCTAssertEqual(decoded.files["Save01.rxdata"], saveOne)
        XCTAssertEqual(decoded.files["profiles/config.json"], saveTwo)
        XCTAssertNil(decoded.files["Game.ini"], "Files outside the explicit Saves directory must never be packaged")

        let transportRoot = workspace.appendingPathComponent("transport", isDirectory: true)
        let transport = try LocalFolderSaveSyncTransport(rootDirectory: transportRoot)
        try transport.store(package: encoded.data, id: encoded.manifest.id)
        try transport.store(package: encoded.data, id: encoded.manifest.id)
        XCTAssertEqual(try transport.listPackageIDs(), [encoded.manifest.id])
        XCTAssertEqual(try transport.load(id: encoded.manifest.id), encoded.data)
    }

    func testCapturedSnapshotIsImmutableBeforeCloudKeyResolution() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let saves = workspace.appendingPathComponent("Saves", isDirectory: true)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        let saveURL = saves.appendingPathComponent("Save01.rxdata")
        let stoppedRuntimeBytes = Data("stopped-runtime-save".utf8)
        try stoppedRuntimeBytes.write(to: saveURL)

        let captured = try SaveSyncPackageCodec.captureSnapshot(
            fromSavesDirectory: saves,
            gameIdentity: identity,
            sourceState: .runtimeStopped
        )

        // Models a relaunch while Keychain/CloudKit is still resolving. The
        // package must use only the already captured immutable bytes.
        try Data("new-active-runtime-save".utf8).write(to: saveURL)
        let codec = try SaveSyncPackageCodec(key: encryptionKey())
        let encoded = try codec.encodeSnapshot(captured)
        let decoded = try codec.decodePackage(encoded.data, expectedGameIdentity: identity)

        XCTAssertEqual(decoded.files["Save01.rxdata"], stoppedRuntimeBytes)
        XCTAssertEqual(decoded.manifest, captured.manifest)
    }

    func testAuthenticatedPackageRejectsCiphertextTampering() throws {
        let fixture = try makePackage()
        var outer = try jsonObject(fixture.package)
        var combined = try XCTUnwrap(Data(base64Encoded: try string(outer, "sealedBox")))
        combined[combined.index(combined.startIndex, offsetBy: combined.count / 2)] ^= 0x80
        outer["sealedBox"] = combined.base64EncodedString()
        let tampered = try JSONSerialization.data(withJSONObject: outer, options: [.sortedKeys])

        XCTAssertThrowsError(
            try fixture.codec.decodePackage(tampered, expectedGameIdentity: identity)
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .authenticationFailed)
        }
    }

    func testDecoderRejectsTraversalEvenWhenPackageIsAuthenticated() throws {
        let fixture = try makePackage()
        let forged = try resign(fixture.package, key: encryptionKey()) { envelope in
            var manifest = try Self.dictionary(envelope, "manifest")
            var files = try Self.arrayOfDictionaries(manifest, "files")
            files[0]["relativePath"] = "../escaped.rxdata"
            manifest["files"] = files
            envelope["manifest"] = manifest

            var payloads = try Self.arrayOfDictionaries(envelope, "payloads")
            payloads[0]["relativePath"] = "../escaped.rxdata"
            envelope["payloads"] = payloads
        }

        XCTAssertThrowsError(
            try fixture.codec.decodePackage(forged, expectedGameIdentity: identity)
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .invalidRelativePath("../escaped.rxdata"))
        }
    }

    func testDecoderRejectsHashAndSizeMismatches() throws {
        let fixture = try makePackage()
        let badHash = try resign(fixture.package, key: encryptionKey()) { envelope in
            var payloads = try Self.arrayOfDictionaries(envelope, "payloads")
            payloads[0]["data"] = Data("changed".utf8).base64EncodedString()
            envelope["payloads"] = payloads
        }
        XCTAssertThrowsError(
            try fixture.codec.decodePackage(badHash, expectedGameIdentity: identity)
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .metadataMismatch("Save01.rxdata"))
        }

        let badSize = try resign(fixture.package, key: encryptionKey()) { envelope in
            var manifest = try Self.dictionary(envelope, "manifest")
            var files = try Self.arrayOfDictionaries(manifest, "files")
            files[0]["byteCount"] = 9_999
            manifest["files"] = files
            envelope["manifest"] = manifest
        }
        XCTAssertThrowsError(
            try fixture.codec.decodePackage(badSize, expectedGameIdentity: identity)
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .metadataMismatch("Save01.rxdata"))
        }
    }

    func testDecoderRejectsFutureVersionAndDifferentGameIdentity() throws {
        let fixture = try makePackage()
        var outer = try jsonObject(fixture.package)
        outer["schemaVersion"] = SaveSyncPackageCodec.schemaVersion + 1
        let futurePackage = try JSONSerialization.data(withJSONObject: outer, options: [.sortedKeys])

        XCTAssertThrowsError(
            try fixture.codec.decodePackage(futurePackage, expectedGameIdentity: identity)
        ) { error in
            XCTAssertEqual(
                error as? SaveSyncError,
                .unsupportedPackageVersion(SaveSyncPackageCodec.schemaVersion + 1)
            )
        }

        let otherIdentity = GameContentIdentity(
            algorithm: GameContentIdentity.saveCompatibilityAlgorithm,
            engine: .rgssXP,
            digest: String(repeating: "b", count: 64)
        )
        XCTAssertThrowsError(
            try fixture.codec.decodePackage(fixture.package, expectedGameIdentity: otherIdentity)
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .identityMismatch)
        }
    }

    func testEncoderRejectsGameRootAndSymbolicLinks() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let gameRoot = workspace.appendingPathComponent("Game", isDirectory: true)
        try FileManager.default.createDirectory(at: gameRoot, withIntermediateDirectories: true)
        try Data("marker".utf8).write(to: gameRoot.appendingPathComponent("Game.ini"))
        let codec = try SaveSyncPackageCodec(key: encryptionKey())

        XCTAssertThrowsError(
            try codec.encodeSnapshot(
                fromSavesDirectory: gameRoot,
                gameIdentity: identity,
                sourceState: .runtimeStopped
            )
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .gameDirectoryRejected("Game.ini"))
        }

        let saves = workspace.appendingPathComponent("Saves", isDirectory: true)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: saves.appendingPathComponent("outside.rxdata"),
            withDestinationURL: gameRoot.appendingPathComponent("Game.ini")
        )
        XCTAssertThrowsError(
            try codec.encodeSnapshot(
                fromSavesDirectory: saves,
                gameIdentity: identity,
                sourceState: .runtimeStopped
            )
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .symbolicLinkRejected("outside.rxdata"))
        }
    }

    func testConflictResolutionIsExplicitNonDestructiveAndDeterministic() throws {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let local = manifest(
            id: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!,
            strategy: .manualReview,
            entries: [
                entry("same.rxdata", hash: "1", date: baseDate),
                entry("newer.rxdata", hash: "2", date: baseDate.addingTimeInterval(10)),
                entry("tie.rxdata", hash: "3", date: baseDate),
                entry("local-only.rxdata", hash: "4", date: baseDate),
            ]
        )
        let incoming = manifest(
            id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
            strategy: .newestWins,
            entries: [
                entry("same.rxdata", hash: "1", date: baseDate.addingTimeInterval(100)),
                entry("newer.rxdata", hash: "5", date: baseDate),
                entry("tie.rxdata", hash: "6", date: baseDate),
                entry("incoming-only.rxdata", hash: "7", date: baseDate),
            ]
        )

        let manual = try SaveSyncConflictResolver.decisions(local: local, incoming: incoming)
        XCTAssertEqual(resolution(for: "same.rxdata", in: manual), .identical)
        XCTAssertEqual(resolution(for: "newer.rxdata", in: manual), .manualReview)
        XCTAssertEqual(resolution(for: "tie.rxdata", in: manual), .manualReview)
        XCTAssertEqual(resolution(for: "local-only.rxdata", in: manual), .useLocal)
        XCTAssertEqual(resolution(for: "incoming-only.rxdata", in: manual), .useIncoming)

        let newest = try SaveSyncConflictResolver.decisions(
            local: local,
            incoming: incoming,
            strategy: .newestWins
        )
        XCTAssertEqual(resolution(for: "newer.rxdata", in: newest), .useLocal)

        let keepBoth = try SaveSyncConflictResolver.decisions(
            local: local,
            incoming: incoming,
            strategy: .keepBoth
        )
        XCTAssertEqual(
            resolution(for: "tie.rxdata", in: keepBoth),
            .keepBoth(incomingRelativePath: "tie-sync-11111111.rxdata")
        )
    }

    func testIncomingManifestCannotSelectOverwritePolicy() throws {
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        let local = manifest(
            id: UUID(),
            strategy: .manualReview,
            entries: [entry("Save01.rxdata", hash: "a", date: timestamp)]
        )
        let incoming = manifest(
            id: UUID(),
            strategy: .preferIncoming,
            entries: [entry("Save01.rxdata", hash: "b", date: timestamp.addingTimeInterval(100))]
        )

        let defaultDecisions = try SaveSyncConflictResolver.decisions(
            local: local,
            incoming: incoming
        )
        XCTAssertEqual(
            resolution(for: "Save01.rxdata", in: defaultDecisions),
            .manualReview,
            "An incoming manifest must never choose an overwrite policy"
        )

        let explicitlyLocalPolicy = try SaveSyncConflictResolver.decisions(
            local: local,
            incoming: incoming,
            strategy: .preferLocal
        )
        XCTAssertEqual(
            resolution(for: "Save01.rxdata", in: explicitlyLocalPolicy),
            .useLocal
        )
    }

    func testMobileSafeDefaultsAndPackageExpansionPreflight() throws {
        let defaults = SaveSyncPackageLimits()
        XCTAssertEqual(defaults.maximumFileByteCount, 16 * 1_024 * 1_024)
        XCTAssertEqual(defaults.maximumSnapshotByteCount, 16 * 1_024 * 1_024)
        XCTAssertEqual(defaults.maximumPackageByteCount, 32 * 1_024 * 1_024)
        XCTAssertEqual(defaults.maximumDirectoryDepth, 16)
        XCTAssertEqual(defaults.maximumNodeCount, 4_096)

        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        try Data(repeating: 0x55, count: 20 * 1_024).write(
            to: workspace.appendingPathComponent("Save01.rxdata")
        )
        let constrainedLimits = SaveSyncPackageLimits(
            maximumFileCount: 4,
            maximumNodeCount: 8,
            maximumDirectoryDepth: 4,
            maximumFileByteCount: 32 * 1_024,
            maximumSnapshotByteCount: 32 * 1_024,
            maximumPackageByteCount: 80 * 1_024,
            maximumRelativePathByteCount: 128
        )
        let codec = try SaveSyncPackageCodec(key: encryptionKey(), limits: constrainedLimits)

        XCTAssertThrowsError(
            try codec.encodeSnapshot(
                fromSavesDirectory: workspace,
                gameIdentity: identity,
                sourceState: .runtimeStopped
            )
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .packageTooLarge)
        }
    }

    func testEncoderBoundsDirectoryDepthAndTotalNodes() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let first = workspace.appendingPathComponent("first", isDirectory: true)
        let second = first.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)

        let shallowLimits = SaveSyncPackageLimits(
            maximumFileCount: 1,
            maximumNodeCount: 4,
            maximumDirectoryDepth: 1,
            maximumFileByteCount: 1_024,
            maximumSnapshotByteCount: 1_024,
            maximumPackageByteCount: 128 * 1_024,
            maximumRelativePathByteCount: 128
        )
        let shallowCodec = try SaveSyncPackageCodec(key: encryptionKey(), limits: shallowLimits)
        XCTAssertThrowsError(
            try shallowCodec.encodeSnapshot(
                fromSavesDirectory: workspace,
                gameIdentity: identity,
                sourceState: .runtimeStopped
            )
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .directoryTooDeep("first/second"))
        }

        try FileManager.default.removeItem(at: first)
        for index in 0 ..< 3 {
            try FileManager.default.createDirectory(
                at: workspace.appendingPathComponent("empty-\(index)", isDirectory: true),
                withIntermediateDirectories: false
            )
        }
        let nodeLimits = SaveSyncPackageLimits(
            maximumFileCount: 1,
            maximumNodeCount: 2,
            maximumDirectoryDepth: 4,
            maximumFileByteCount: 1_024,
            maximumSnapshotByteCount: 1_024,
            maximumPackageByteCount: 128 * 1_024,
            maximumRelativePathByteCount: 128
        )
        let nodeCodec = try SaveSyncPackageCodec(key: encryptionKey(), limits: nodeLimits)
        XCTAssertThrowsError(
            try nodeCodec.encodeSnapshot(
                fromSavesDirectory: workspace,
                gameIdentity: identity,
                sourceState: .runtimeStopped
            )
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .tooManyNodes)
        }
    }

    func testLocalTransportRejectsSymlinkAndOversizedObjectsBeforeReading() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let transportRoot = workspace.appendingPathComponent("transport", isDirectory: true)
        let transport = try LocalFolderSaveSyncTransport(
            rootDirectory: transportRoot,
            maximumPackageByteCount: 64
        )
        let symlinkID = UUID(uuidString: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")!
        let external = workspace.appendingPathComponent("external")
        try Data("external".utf8).write(to: external)
        try FileManager.default.createSymbolicLink(
            at: transportRoot.appendingPathComponent("\(symlinkID.uuidString.lowercased()).rpgmrsync"),
            withDestinationURL: external
        )
        XCTAssertThrowsError(try transport.load(id: symlinkID)) { error in
            XCTAssertEqual(error as? SaveSyncError, .transportObjectMissing(symlinkID))
        }

        let oversizedID = UUID(uuidString: "11111111-aaaa-bbbb-cccc-222222222222")!
        try Data(repeating: 0x42, count: 65).write(
            to: transportRoot.appendingPathComponent(
                "\(oversizedID.uuidString.lowercased()).rpgmrsync"
            )
        )
        XCTAssertThrowsError(try transport.load(id: oversizedID)) { error in
            XCTAssertEqual(error as? SaveSyncError, .packageTooLarge)
        }
    }

    func testRestorerAtomicallyPublishesDecodedSnapshotAndCleansTransientRecovery() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let source = workspace.appendingPathComponent("Incoming", isDirectory: true)
        let destination = workspace.appendingPathComponent("UserData", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("new-save".utf8).write(to: source.appendingPathComponent("Save01.rxdata"))
        try FileManager.default.createDirectory(
            at: source.appendingPathComponent("profiles", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("new-config".utf8).write(
            to: source.appendingPathComponent("profiles/config.json")
        )
        try Data("old-save".utf8).write(to: destination.appendingPathComponent("Save01.rxdata"))

        let codec = try SaveSyncPackageCodec(key: encryptionKey())
        let encoded = try codec.encodeSnapshot(
            fromSavesDirectory: source,
            gameIdentity: identity,
            sourceState: .runtimeStopped
        )
        let decoded = try codec.decodePackage(encoded.data, expectedGameIdentity: identity)
        let result = try SaveSyncSnapshotRestorer().restore(
            decoded,
            toSavesDirectory: destination,
            sourceState: .runtimeStopped
        )

        XCTAssertEqual(result.restoredFileCount, 2)
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent("Save01.rxdata")),
            Data("new-save".utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent("profiles/config.json")),
            Data("new-config".utf8)
        )
        XCTAssertNil(result.recoveryDirectoryURL)
        let leakedRecoveryDirectories = try FileManager.default.contentsOfDirectory(
            at: workspace,
            includingPropertiesForKeys: nil
        ).filter {
            $0.lastPathComponent.hasPrefix(".rpgmr-sync-recovery-") ||
                $0.lastPathComponent.hasPrefix(".rpgmr-sync-staging-")
        }
        XCTAssertTrue(leakedRecoveryDirectories.isEmpty)
    }

    func testASaveWrittenAfterTheBackupIsNeverReplaced() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let source = workspace.appendingPathComponent("Incoming"), saves = workspace.appendingPathComponent("UserData")
        for folder in [source, saves] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("de iCloud".utf8).write(to: source.appendingPathComponent("Save01.rxdata"))
        let save = saves.appendingPathComponent("Save01.rxdata")
        try Data("la de la copia".utf8).write(to: save)
        let codec = try SaveSyncPackageCodec(key: encryptionKey())
        let package = try codec.encodeSnapshot(fromSavesDirectory: source, gameIdentity: identity, sourceState: .runtimeStopped)
        let decoded = try codec.decodePackage(package.data, expectedGameIdentity: identity)

        let backedUp = try SaveFolderSignature.quick(of: saves)
        try Data("guardada después".utf8).write(to: save)
        XCTAssertThrowsError(try SaveSyncSnapshotRestorer().restore(
            decoded, toSavesDirectory: saves, sourceState: .runtimeStopped, backedUpAs: backedUp
        )) { XCTAssertEqual($0 as? SaveSyncError, .savesChangedBeforeRestore) }
        XCTAssertEqual(try String(contentsOf: save, encoding: .utf8), "guardada después")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: workspace.path).sorted(), ["Incoming", "UserData"])

        _ = try SaveSyncSnapshotRestorer().restore(
            decoded, toSavesDirectory: saves, sourceState: .runtimeStopped,
            backedUpAs: SaveFolderSignature.quick(of: saves)
        )
        XCTAssertEqual(try String(contentsOf: save, encoding: .utf8), "de iCloud")
    }

    func testHiddenSaveFilesRoundTripToFreshEmptyAndExistingDestinations() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let source = workspace.appendingPathComponent("Incoming")
        let payloads = [".settings": Data("settings".utf8),
                        ".config/slot": Data("hidden-slot".utf8),
                        ".DS_Store": Data("metadata".utf8)]
        for (path, bytes) in payloads {
            let url = source.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url)
        }
        let codec = try SaveSyncPackageCodec(key: encryptionKey())
        let package = try codec.encodeSnapshot(fromSavesDirectory: source, gameIdentity: identity, sourceState: .runtimeStopped)
        let decoded = try codec.decodePackage(package.data, expectedGameIdentity: identity)
        XCTAssertEqual(decoded.manifest.files.count, payloads.count)
        for mode in 0..<3 {
            let destination = workspace.appendingPathComponent("Destination-\(mode)")
            if mode > 0 { try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true) }
            if mode == 2 { try Data("old".utf8).write(to: destination.appendingPathComponent("old-save")) }
            let result = try SaveSyncSnapshotRestorer().restore(decoded, toSavesDirectory: destination, sourceState: .runtimeStopped)
            XCTAssertEqual(result.restoredFileCount, payloads.count)
            for (path, bytes) in payloads { XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent(path)), bytes) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("old-save").path))
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: workspace.path).allSatisfy { !$0.hasPrefix(".rpgmr-sync-") })
    }

    func testRestorerRevalidatesPublicDecodedSnapshotBeforeWriting() throws {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let destination = workspace.appendingPathComponent("UserData", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let payload = Data("escape".utf8)
        let entry = SaveSyncFileEntry(
            relativePath: "../escaped.rxdata",
            byteCount: Int64(payload.count),
            modificationDate: Date(),
            sha256: SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        )
        let manifest = SaveSyncSnapshotManifest(
            gameIdentity: identity,
            files: [entry],
            totalByteCount: Int64(payload.count)
        )
        let forged = SaveSyncDecodedSnapshot(
            manifest: manifest,
            files: [entry.relativePath: payload]
        )

        XCTAssertThrowsError(
            try SaveSyncSnapshotRestorer().restore(
                forged,
                toSavesDirectory: destination,
                sourceState: .runtimeStopped
            )
        ) { error in
            XCTAssertEqual(error as? SaveSyncError, .invalidRelativePath("../escaped.rxdata"))
        }
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: workspace.appendingPathComponent("escaped.rxdata").path
            )
        )
    }

    private func makePackage() throws -> (codec: SaveSyncPackageCodec, package: Data) {
        let workspace = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        try Data("save data".utf8).write(to: workspace.appendingPathComponent("Save01.rxdata"))
        let codec = try SaveSyncPackageCodec(key: encryptionKey())
        let encoded = try codec.encodeSnapshot(
            fromSavesDirectory: workspace,
            gameIdentity: identity,
            sourceState: .runtimeStopped,
            snapshotID: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        return (codec, encoded.data)
    }

    private func encryptionKey() -> SymmetricKey {
        SymmetricKey(data: Data(repeating: 0x42, count: 32))
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SaveSyncFoundationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func resign(
        _ package: Data,
        key: SymmetricKey,
        mutate: (inout [String: Any]) throws -> Void
    ) throws -> Data {
        var outer = try jsonObject(package)
        let combined = try XCTUnwrap(Data(base64Encoded: try string(outer, "sealedBox")))
        let box = try AES.GCM.SealedBox(combined: combined)
        let authenticationData = Data(SaveSyncPackageCodec.authenticatedFormatIdentifier.utf8)
        let plaintext = try AES.GCM.open(box, using: key, authenticating: authenticationData)
        var envelope = try jsonObject(plaintext)
        try mutate(&envelope)
        let changedPlaintext = try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
        let changedBox = try AES.GCM.seal(changedPlaintext, using: key, authenticating: authenticationData)
        outer["sealedBox"] = try XCTUnwrap(changedBox.combined).base64EncodedString()
        return try JSONSerialization.data(withJSONObject: outer, options: [.sortedKeys])
    }

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func string(_ dictionary: [String: Any], _ key: String) throws -> String {
        try XCTUnwrap(dictionary[key] as? String)
    }

    private static func dictionary(_ dictionary: [String: Any], _ key: String) throws -> [String: Any] {
        try XCTUnwrap(dictionary[key] as? [String: Any])
    }

    private static func arrayOfDictionaries(
        _ dictionary: [String: Any],
        _ key: String
    ) throws -> [[String: Any]] {
        try XCTUnwrap(dictionary[key] as? [[String: Any]])
    }

    private func entry(_ path: String, hash seed: String, date: Date) -> SaveSyncFileEntry {
        SaveSyncFileEntry(
            relativePath: path,
            byteCount: 1,
            modificationDate: date,
            sha256: String(repeating: seed, count: 64)
        )
    }

    private func manifest(
        id: UUID,
        strategy: SaveSyncConflictStrategy,
        entries: [SaveSyncFileEntry]
    ) -> SaveSyncSnapshotManifest {
        SaveSyncSnapshotManifest(
            id: id,
            gameIdentity: identity,
            conflictStrategy: strategy,
            files: entries,
            totalByteCount: Int64(entries.count)
        )
    }

    private func resolution(
        for path: String,
        in decisions: [SaveSyncConflictDecision]
    ) -> SaveSyncConflictResolution? {
        decisions.first(where: { $0.relativePath == path })?.resolution
    }
}

private actor SaveSyncInvocationCounter {
    private(set) var value = 0

    func increment() {
        value += 1
    }
}
