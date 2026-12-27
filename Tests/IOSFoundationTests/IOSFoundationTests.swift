import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
@testable import IOSRuntimeKit
import PlayerCore
import UniformTypeIdentifiers
import XCTest

final class IOSFoundationTests: XCTestCase {
    @MainActor
    func testCloudRestoreCoordinatorPublishesVerifiedSaveWithoutBlockingMainActor() async throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-CloudRestoreWorker-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: workspace) }
        let destination = workspace.appendingPathComponent("UserData", isDirectory: true)
        try FileManager.default.createDirectory(
            at: destination,
            withIntermediateDirectories: true
        )
        try Data("old".utf8).write(to: destination.appendingPathComponent("Game.rxdata"))
        let payload = Data(repeating: 0x5a, count: 9_400_000)
        let path = "Game.rxdata"
        let entry = SaveSyncFileEntry(
            relativePath: path,
            byteCount: Int64(payload.count),
            modificationDate: Date(timeIntervalSince1970: 1_800_000_000),
            sha256: SHA256.hash(data: payload)
                .map { String(format: "%02x", $0) }
                .joined()
        )
        let identity = GameContentIdentity(
            algorithm: GameContentIdentity.saveCompatibilityAlgorithm,
            engine: .rgssXP,
            digest: String(repeating: "a", count: 64)
        )
        let snapshot = SaveSyncDecodedSnapshot(
            manifest: SaveSyncSnapshotManifest(
                gameIdentity: identity,
                files: [entry],
                totalByteCount: Int64(payload.count)
            ),
            files: [path: payload]
        )
        let coordinator = IOSCloudSaveRestoreCoordinator()

        let restore = Task {
            try await coordinator.publish(snapshot, toSavesDirectory: destination)
        }
        await Task.yield()
        XCTAssertTrue(Thread.isMainThread)
        let result = try await restore.value

        XCTAssertEqual(result.restoredFileCount, 1)
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent(path)),
            payload
        )
    }

    @MainActor
    func testLibraryActivityPhaseOnlyPermitsAutomaticArtworkWhileVisible() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-LibraryPhase-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let library = IOSImportedGameLibrary(importedGamesRootURL: root, environment: [:])

        XCTAssertEqual(library.activityPhase, .libraryVisible)
        XCTAssertTrue(library.activityPhase.permitsAutomaticArtworkWork)
        for phase in [
            IOSLibraryActivityPhase.detailVisible,
            .launching,
            .gameplay,
            .background,
        ] {
            library.setActivityPhase(phase)
            XCTAssertEqual(library.activityPhase, phase)
            XCTAssertFalse(phase.permitsAutomaticArtworkWork)
        }

        library.setActivityPhase(.libraryVisible)
        XCTAssertTrue(library.activityPhase.permitsAutomaticArtworkWork)
    }

    @MainActor
    func testLeavingLibraryCancelsRefreshWithoutPublishingAnError() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-LibraryRefreshCancellation-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: root,
            environment: [:],
            refreshCommitDelay: .seconds(1)
        )

        let refresh = Task { await library.refresh() }
        for _ in 0..<100 where !library.isRefreshing {
            await Task.yield()
        }
        XCTAssertTrue(library.isRefreshing)
        library.setActivityPhase(.detailVisible)
        await refresh.value

        XCTAssertFalse(library.isRefreshing)
        XCTAssertNil(library.lastErrorMessage)
        XCTAssertTrue(library.games.isEmpty)
        XCTAssertEqual(library.activityPhase, .detailVisible)
    }

    func testTwelveCompatibleXPProfilesAreSharedWithIOS() {
        XCTAssertEqual(CertifiedXPGameProfile.allCases.count, 12)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonAnil.rubyVersion, .ruby30)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonIberia.rubyVersion, .ruby18)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonZ.targetFramesPerSecond, 60)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonTitan.targetFramesPerSecond, 40)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonAfricanvs.rubyVersion, .ruby18)
        XCTAssertEqual(
            CertifiedXPGameProfile.pokemonAfricanvs.screenSize,
            ScreenSize(width: 512, height: 384)
        )
        XCTAssertNil(CertifiedXPGameProfile.pokemonAfricanvs.customFixedFramerate)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonUranium.rubyVersion, .ruby18)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonRejuvenation.rubyVersion, .ruby30)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonNova.screenSize, ScreenSize(width: 960, height: 540))
        XCTAssertEqual(CertifiedXPGameProfile.pokemonRealidea.targetFramesPerSecond, 40)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonReminiscencia.rubyVersion, .ruby30)
        XCTAssertEqual(
            CertifiedXPGameProfile.pokemonReminiscencia.screenSize,
            ScreenSize(width: 640, height: 480)
        )
        XCTAssertNil(CertifiedXPGameProfile.pokemonReminiscencia.customFixedFramerate)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonReminiscencia.targetFramesPerSecond, 60)
        XCTAssertEqual(
            CertifiedXPGameProfile.pokemonReminiscencia.textInputPolicy,
            .nativeUIKitLegacy
        )
        XCTAssertTrue(CertifiedXPGameProfile.pokemonReminiscencia.restoresNativeAudio)
        XCTAssertEqual(CertifiedXPGameProfile.pokemonRelict.screenSize, ScreenSize(width: 640, height: 480))
    }

    func testEveryProfileHasCompleteAdmissionAndTextInputContracts() {
        for profile in CertifiedXPGameProfile.allCases {
            XCTAssertNotEqual(profile.textInputPolicy, .unsupported, profile.identifier)
            XCTAssertFalse(profile.requiredIOSNativeCapabilities.isEmpty, profile.identifier)
            XCTAssertFalse(
                profile.compatibilityPreset.admissionFixtureIdentifier.isEmpty,
                profile.identifier
            )
            let report = GameAdmissionContract.report(for: profile)
            XCTAssertEqual(report.checks.count, GameAdmissionCategory.allCases.count)
            XCTAssertTrue(report.missingCategories.isEmpty)
            XCTAssertEqual(report.state, .candidate)
            XCTAssertTrue(
                profile.requiredIOSNativeCapabilities
                    .contains(.iosTextInputSessionV3),
                profile.identifier
            )
            XCTAssertTrue(
                profile.requiredIOSNativeCapabilities
                    .contains(.coordinatedEngineShutdownV1),
                profile.identifier
            )
            XCTAssertTrue(
                profile.requiredIOSNativeCapabilities
                    .contains(.iosDirectPointerSemanticV2),
                profile.identifier
            )
        }
        XCTAssertEqual(
            CertifiedXPGameProfile.pokemonUranium.textInputPolicy,
            .nativeUIKitLegacy
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonUranium.requiredIOSNativeCapabilities
                .contains(.uraniumStringInputConstructorV1)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonUranium.requiredIOSNativeCapabilities
                .contains(.uraniumNativeSnapshotV1)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonUranium.requiredIOSNativeCapabilities
                .contains(.uraniumUserDataSaveRootV1)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonRealidea.requiredIOSNativeCapabilities
                .contains(.realideaAudioUtilitiesByteIndexV1)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonRealidea.requiredIOSNativeCapabilities
                .contains(.realideaAudioUtilitiesByteReadV2)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonRealidea.requiredIOSNativeCapabilities
                .contains(.realideaGraphicsDirectoryProbeV2)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonRealidea.requiredIOSNativeCapabilities
                .contains(.realideaModularMenuProcReturnV1)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonRealidea.requiredIOSNativeCapabilities
                .contains(.realideaLegacyProcReturnDispatchV1)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonRealidea.requiredIOSNativeCapabilities
                .contains(.realideaOptionalAttributeRescueV1)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonRealidea.requiredIOSNativeCapabilities
                .contains(.realideaFileMixinByteReadersV1)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonRealidea.requiredIOSNativeCapabilities
                .contains(.realideaInitialFramebuffer512x384V1)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonRejuvenation.requiredIOSNativeCapabilities
                .contains(.saveDirectoryConstructorRemapV1)
        )
        XCTAssertTrue(
            CertifiedXPGameProfile.pokemonOpalo.requiredIOSNativeCapabilities
                .contains(.pokemonOpaloNativeTilemapScrollV1)
        )
    }

    func testTextInputSessionCoordinatorDeduplicatesNativeCallbacks() {
        var coordinator = TextInputSessionCoordinator()
        XCTAssertTrue(coordinator.requestPresentation())
        coordinator.markPresenting()
        XCTAssertTrue(coordinator.observeNativeMode(isActive: true))
        XCTAssertFalse(coordinator.observeNativeMode(isActive: true))
        XCTAssertEqual(coordinator.generation, 1)
        XCTAssertFalse(coordinator.observeNativeMode(isActive: false))
        XCTAssertTrue(coordinator.observeNativeMode(isActive: true))
        XCTAssertEqual(coordinator.generation, 2)
    }

    func testTextInputGenerationTracksRapidWindowReplacementWithoutAFrameBoundary() {
        var coordinator = TextInputSessionCoordinator()
        XCTAssertFalse(coordinator.observeNativeMode(isActive: false))
        XCTAssertEqual(coordinator.generation, 0)
        XCTAssertTrue(coordinator.observeNativeMode(isActive: true))
        let firstWindowGeneration = coordinator.generation

        // Dispose the first owner and activate its successor synchronously.
        // The retry token must change even if SwiftUI observes only final true.
        XCTAssertFalse(coordinator.observeNativeMode(isActive: false))
        XCTAssertEqual(coordinator.state, .inactive)
        XCTAssertEqual(coordinator.generation, firstWindowGeneration)
        XCTAssertTrue(coordinator.observeNativeMode(isActive: true))
        XCTAssertEqual(coordinator.state, .active)
        XCTAssertEqual(coordinator.generation, firstWindowGeneration + 1)
        XCTAssertNotEqual(coordinator.generation, firstWindowGeneration)

        XCTAssertFalse(coordinator.observeNativeMode(isActive: false))
        XCTAssertTrue(coordinator.observeNativeMode(isActive: true))
        XCTAssertEqual(coordinator.generation, firstWindowGeneration + 2)
    }

    func testTextInputGenerationDeduplicatesRepeatedFalseAndTrueCallbacks() {
        var coordinator = TextInputSessionCoordinator()
        XCTAssertTrue(coordinator.requestPresentation())
        XCTAssertFalse(coordinator.requestPresentation())
        coordinator.markPresenting()
        XCTAssertEqual(coordinator.generation, 0)
        XCTAssertTrue(coordinator.observeNativeMode(isActive: true))
        for _ in 0..<8 {
            XCTAssertFalse(coordinator.observeNativeMode(isActive: true))
            XCTAssertEqual(coordinator.generation, 1)
        }
        for _ in 0..<8 {
            XCTAssertFalse(coordinator.observeNativeMode(isActive: false))
            XCTAssertEqual(coordinator.state, .inactive)
            XCTAssertEqual(coordinator.generation, 1)
        }
        XCTAssertTrue(coordinator.observeNativeMode(isActive: true))
        XCTAssertEqual(coordinator.generation, 2)
    }

    func testTextInputGenerationDoesNotReuseAClosedOrResetSessionToken() {
        var coordinator = TextInputSessionCoordinator()
        XCTAssertTrue(coordinator.observeNativeMode(isActive: true))
        let dismissedGeneration = coordinator.generation
        coordinator.beginClosing()
        XCTAssertEqual(coordinator.state, .closing)
        XCTAssertEqual(coordinator.generation, dismissedGeneration)
        XCTAssertFalse(coordinator.observeNativeMode(isActive: false))
        coordinator.reset()
        XCTAssertEqual(coordinator.state, .inactive)
        XCTAssertEqual(coordinator.generation, dismissedGeneration)
        XCTAssertTrue(coordinator.requestPresentation())
        coordinator.markPresenting()
        XCTAssertEqual(coordinator.generation, dismissedGeneration)
        XCTAssertTrue(coordinator.observeNativeMode(isActive: true))
        XCTAssertEqual(coordinator.generation, dismissedGeneration + 1)
        XCTAssertNotEqual(coordinator.generation, dismissedGeneration)
    }

    func testUraniumCannotStartWithoutItsCompiledNormalizerCapability() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.buildManifest = NativeEngineBuildManifest(
            platform: "test",
            rubyVersion: .ruby18,
            engineCommit: "test-revision",
            sourceFingerprint: "stale-binding",
            capabilities: Set(NativeEngineCapability.allCases).subtracting([
                .uraniumStringInputConstructorV1
            ])
        )
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-UraniumCapabilities-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonUranium
        ))

        do {
            try await session.start()
            XCTFail("Uranium no debe iniciar con un binding antiguo")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(
                NativeEngineCapability.uraniumStringInputConstructorV1.rawValue
            ))
        }
    }

    func testUraniumCannotStartWithoutItsNativeSnapshotCapability() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.buildManifest = NativeEngineBuildManifest(
            platform: "test",
            rubyVersion: .ruby18,
            engineCommit: "test-revision",
            sourceFingerprint: "stale-binding",
            capabilities: Set(NativeEngineCapability.allCases).subtracting([
                .uraniumNativeSnapshotV1
            ])
        )
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-UraniumSnapshotCapabilities-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonUranium
        ))

        do {
            try await session.start()
            XCTFail("Uranium no debe iniciar sin captura nativa")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(
                NativeEngineCapability.uraniumNativeSnapshotV1.rawValue
            ))
        }
    }

    func testUraniumCannotStartWithoutItsUserDataSaveRootCapability() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.buildManifest = NativeEngineBuildManifest(
            platform: "test",
            rubyVersion: .ruby18,
            engineCommit: "test-revision",
            sourceFingerprint: "stale-binding",
            capabilities: Set(NativeEngineCapability.allCases).subtracting([
                .uraniumUserDataSaveRootV1
            ])
        )
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-UraniumSaveRootCapabilities-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonUranium
        ))

        do {
            try await session.start()
            XCTFail("Uranium no debe iniciar con una ruta de saves divergente")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(
                NativeEngineCapability.uraniumUserDataSaveRootV1.rawValue
            ))
        }
    }

    func testRealideaCannotStartWithoutItsAudioUtilitiesNormalizerCapability() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.buildManifest = NativeEngineBuildManifest(
            platform: "test",
            rubyVersion: .ruby30,
            engineCommit: "test-revision",
            sourceFingerprint: "stale-binding",
            capabilities: Set(NativeEngineCapability.allCases).subtracting([
                .realideaAudioUtilitiesByteReadV2
            ])
        )
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-RealideaCapabilities-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonRealidea
        ))

        do {
            try await session.start()
            XCTFail("Realidea no debe iniciar con un normalizador antiguo")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(
                NativeEngineCapability.realideaAudioUtilitiesByteReadV2.rawValue
            ))
        }
    }

    func testRealideaCannotStartWithoutItsGraphicsDirectoryProbeCapability() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.buildManifest = NativeEngineBuildManifest(
            platform: "test",
            rubyVersion: .ruby30,
            engineCommit: "test-revision",
            sourceFingerprint: "stale-binding",
            capabilities: Set(NativeEngineCapability.allCases).subtracting([
                .realideaGraphicsDirectoryProbeV2
            ])
        )
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-RealideaDirectoryProbeCapabilities-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonRealidea
        ))

        do {
            try await session.start()
            XCTFail("Realidea no debe iniciar sin el guard de directorios")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(
                NativeEngineCapability.realideaGraphicsDirectoryProbeV2.rawValue
            ))
        }
    }

    func testRealideaCannotStartWithoutItsModularMenuNormalizerCapability() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.buildManifest = NativeEngineBuildManifest(
            platform: "test",
            rubyVersion: .ruby30,
            engineCommit: "test-revision",
            sourceFingerprint: "stale-binding",
            capabilities: Set(NativeEngineCapability.allCases).subtracting([
                .realideaModularMenuProcReturnV1
            ])
        )
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-RealideaMenuCapabilities-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonRealidea
        ))

        do {
            try await session.start()
            XCTFail("Realidea no debe iniciar con el menú sin normalizar")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(
                NativeEngineCapability.realideaModularMenuProcReturnV1.rawValue
            ))
        }
    }

    func testRealideaCannotStartWithoutItsOptionalAttributeNormalizerCapability() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.buildManifest = NativeEngineBuildManifest(
            platform: "test",
            rubyVersion: .ruby30,
            engineCommit: "test-revision",
            sourceFingerprint: "stale-binding",
            capabilities: Set(NativeEngineCapability.allCases).subtracting([
                .realideaOptionalAttributeRescueV1
            ])
        )
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-RealideaOptionalAttributes-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonRealidea
        ))

        do {
            try await session.start()
            XCTFail("Realidea no debe iniciar con sprites opcionales sin normalizar")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(
                NativeEngineCapability.realideaOptionalAttributeRescueV1.rawValue
            ))
        }
    }

    func testRealideaCannotStartWithoutItsBinaryReaderNormalizerCapability() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.buildManifest = NativeEngineBuildManifest(
            platform: "test",
            rubyVersion: .ruby30,
            engineCommit: "test-revision",
            sourceFingerprint: "stale-binary-reader",
            capabilities: Set(NativeEngineCapability.allCases).subtracting([
                .realideaFileMixinByteReadersV1
            ])
        )
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-RealideaBinaryReaders-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonRealidea
        ))

        do {
            try await session.start()
            XCTFail("Realidea no debe iniciar con lectores binarios Ruby 1.8 sin normalizar")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(
                NativeEngineCapability.realideaFileMixinByteReadersV1.rawValue
            ))
        }
    }

    func testEveryCertifiedProfileRejectsTextInputSessionV2WithoutV3() async throws {
        for profile in CertifiedXPGameProfile.allCases {
            let bridge = LinkedNativeEngineStub()
            bridge.buildManifest = NativeEngineBuildManifest(
                platform: "test",
                rubyVersion: profile.rubyVersion,
                engineCommit: "test-revision",
                sourceFingerprint: "stale-keyboard",
                capabilities: Set(NativeEngineCapability.allCases).subtracting([
                    .iosTextInputSessionV3
                ])
            )
            let session = IOSRuntimeSession(nativeBridge: bridge)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                "RPGMR-KeyboardV3-\(profile.identifier)-\(UUID().uuidString)",
                isDirectory: true
            )
            defer { try? FileManager.default.removeItem(at: root) }
            try await session.prepare(.init(
                gameID: UUID(),
                gameRootURL: root.appendingPathComponent("Game"),
                saveRootURL: root.appendingPathComponent("Saves"),
                runtimeRootURL: root.appendingPathComponent("Runtime"),
                profile: GameRuntimeRecipe(profile)
            ))

            do {
                try await session.start()
                XCTFail("\(profile.identifier) no debe iniciar sin teclado v3")
            } catch {
                XCTAssertTrue(
                    error.localizedDescription.contains(
                        NativeEngineCapability.iosTextInputSessionV3.rawValue
                    ),
                    profile.identifier
                )
            }
        }
    }

    func testRealideaCannotStartWithoutItsCertifiedInitialFramebuffer() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.buildManifest = NativeEngineBuildManifest(
            platform: "test",
            rubyVersion: .ruby30,
            engineCommit: "test-revision",
            sourceFingerprint: "stale-binding",
            capabilities: Set(NativeEngineCapability.allCases).subtracting([
                .realideaInitialFramebuffer512x384V1
            ])
        )
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-RealideaInitialFramebuffer-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonRealidea
        ))

        do {
            try await session.start()
            XCTFail("Realidea no debe iniciar con un framebuffer no certificado")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(
                NativeEngineCapability
                    .realideaInitialFramebuffer512x384V1.rawValue
            ))
        }
    }

    func testRuntimeBuildIdentityResolvesOnlyAnExactlyMatchingNativeManifest() throws {
        let metadata = IOSRuntimeBuildMetadata(
            appVersion: "0.1.0",
            buildNumber: "17",
            rootCommit: String(repeating: "a", count: 40),
            rootSourceFingerprint: String(repeating: "b", count: 64),
            rootSourceState: "clean",
            mobileEngineCommit: String(repeating: "c", count: 40),
            bindingSourceFingerprint: String(repeating: "d", count: 64),
            linkedNativeArtifactSetFingerprint: String(repeating: "e", count: 64),
            nativeCapabilities: Set(NativeEngineCapability.allCases)
        )
        let expectation = IOSRuntimeBuildIdentityExpectation(
            metadata: metadata,
            installedAppVersion: "0.1.0",
            installedBuildNumber: "17"
        )
        let manifest = NativeEngineBuildManifest(
            platform: "ios-runtime",
            rubyVersion: .ruby30,
            engineCommit: metadata.mobileEngineCommit,
            sourceFingerprint: metadata.bindingSourceFingerprint,
            capabilities: Set(NativeEngineCapability.allCases)
        )

        let identity = try expectation.resolve(nativeManifest: manifest)

        XCTAssertEqual(identity.appVersion, "0.1.0")
        XCTAssertEqual(identity.buildNumber, "17")
        XCTAssertEqual(identity.rootCommit, metadata.rootCommit)
        XCTAssertTrue(identity.shortDescription.contains("motor ccccccc"))
        XCTAssertTrue(identity.diagnosticReport.contains(
            NativeEngineCapability.realideaAudioUtilitiesByteReadV2.rawValue
        ))
        XCTAssertTrue(identity.diagnosticReport.contains(
            metadata.linkedNativeArtifactSetFingerprint
        ))
        XCTAssertTrue(identity.appending(to: "fallo").hasPrefix("fallo\n\nApp 0.1.0"))

        let invalidArtifactMetadata = IOSRuntimeBuildMetadata(
            appVersion: metadata.appVersion,
            buildNumber: metadata.buildNumber,
            rootCommit: metadata.rootCommit,
            rootSourceFingerprint: metadata.rootSourceFingerprint,
            rootSourceState: metadata.rootSourceState,
            mobileEngineCommit: metadata.mobileEngineCommit,
            bindingSourceFingerprint: metadata.bindingSourceFingerprint,
            linkedNativeArtifactSetFingerprint: "not-a-sha256",
            nativeCapabilities: metadata.nativeCapabilities
        )
        XCTAssertThrowsError(
            try IOSRuntimeBuildIdentityExpectation(
                metadata: invalidArtifactMetadata,
                installedAppVersion: metadata.appVersion,
                installedBuildNumber: metadata.buildNumber
            ).resolve(nativeManifest: manifest)
        ) { error in
            guard case IOSRuntimeBuildIdentityError.linkedArtifactFingerprintInvalid = error else {
                return XCTFail("Se esperaba rechazo por artefacto inválido: \(error)")
            }
        }

        let incompleteMetadata = IOSRuntimeBuildMetadata(
            appVersion: metadata.appVersion,
            buildNumber: metadata.buildNumber,
            rootCommit: metadata.rootCommit,
            rootSourceFingerprint: metadata.rootSourceFingerprint,
            rootSourceState: metadata.rootSourceState,
            mobileEngineCommit: metadata.mobileEngineCommit,
            bindingSourceFingerprint: metadata.bindingSourceFingerprint,
            linkedNativeArtifactSetFingerprint: metadata.linkedNativeArtifactSetFingerprint,
            nativeCapabilities: metadata.nativeCapabilities.subtracting([
                .realideaAudioUtilitiesByteReadV2
            ])
        )
        let incompleteExpectation = IOSRuntimeBuildIdentityExpectation(
            metadata: incompleteMetadata,
            installedAppVersion: "0.1.0",
            installedBuildNumber: "17"
        )
        XCTAssertThrowsError(try incompleteExpectation.resolve(
            nativeManifest: manifest
        )) { error in
            guard case IOSRuntimeBuildIdentityError.capabilitiesMismatch = error else {
                return XCTFail("Se esperaba rechazo por capacidades distintas: \(error)")
            }
        }
    }

    func testRuntimeSessionFailsClosedBeforeSelectingGameWhenBuildIdentityDoesNotMatch() async throws {
        let bridge = LinkedNativeEngineStub()
        let manifest = try XCTUnwrap(bridge.buildManifest)
        let metadata = IOSRuntimeBuildMetadata(
            appVersion: "0.1.0",
            buildNumber: "18",
            rootCommit: String(repeating: "a", count: 40),
            rootSourceFingerprint: String(repeating: "b", count: 64),
            rootSourceState: "clean",
            mobileEngineCommit: "another-engine-revision",
            bindingSourceFingerprint: manifest.sourceFingerprint,
            linkedNativeArtifactSetFingerprint: String(repeating: "e", count: 64),
            nativeCapabilities: manifest.capabilities
        )
        let session = IOSRuntimeSession(
            nativeBridge: bridge,
            buildIdentityExpectation: .init(
                metadata: metadata,
                installedAppVersion: "0.1.0",
                installedBuildNumber: "18"
            ),
            requiresBuildIdentity: true
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-BuildIdentityMismatch-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonZ
        ))

        do {
            try await session.start()
            XCTFail("Una instalación incoherente no debe entregar el juego al motor")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(
                "no coincide con el motor esperado"
            ))
            XCTAssertTrue(error.localizedDescription.contains("App 0.1.0 (18)"))
        }
        XCTAssertNil(bridge.selectedGameURL)
        let rejectedIdentity = await session.buildIdentity
        XCTAssertNil(rejectedIdentity)
    }

    func testRuntimeSessionPublishesVerifiedBuildIdentity() async throws {
        let bridge = LinkedNativeEngineStub()
        let manifest = try XCTUnwrap(bridge.buildManifest)
        let metadata = IOSRuntimeBuildMetadata(
            appVersion: "0.1.0",
            buildNumber: "19",
            rootCommit: String(repeating: "a", count: 40),
            rootSourceFingerprint: String(repeating: "b", count: 64),
            rootSourceState: "dirty",
            mobileEngineCommit: manifest.engineCommit,
            bindingSourceFingerprint: manifest.sourceFingerprint,
            linkedNativeArtifactSetFingerprint: String(repeating: "e", count: 64),
            nativeCapabilities: manifest.capabilities
        )
        let session = IOSRuntimeSession(
            nativeBridge: bridge,
            buildIdentityExpectation: .init(
                metadata: metadata,
                installedAppVersion: "0.1.0",
                installedBuildNumber: "19"
            ),
            requiresBuildIdentity: true
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-BuildIdentitySuccess-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(.init(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonZ
        ))

        try await session.start()

        let verifiedIdentity = await session.buildIdentity
        XCTAssertEqual(verifiedIdentity?.buildNumber, "19")
        XCTAssertNotNil(bridge.selectedGameURL)
    }

    func testAfricanvsProfileRequiresItsDistinctiveAssets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Pokemon Africanvs Definitive Edition-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        for relativePath in [
            "Data/Scripts.rxdata",
            "Graphics/Titles/intro1.png",
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png",
            "Graphics/Pictures/introMarill.gif",
        ] {
            let url = root.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data("fixture".utf8).write(to: url)
        }
        try """
        [Game]
        Library=RGSS104E.dll
        Scripts=Data\\Scripts.rxdata
        Title=Pokemon Africanvs
        """.write(to: root.appendingPathComponent("Game.ini"), atomically: true, encoding: .utf8)

        let detected = try EngineDetector.detectGame(at: root)
        XCTAssertTrue(CertifiedXPGameProfile.pokemonAfricanvs.matches(detected: detected, rootURL: root))

        try FileManager.default.removeItem(at: root.appendingPathComponent("Graphics/Pictures/introMarill.gif"))
        XCTAssertFalse(CertifiedXPGameProfile.pokemonAfricanvs.matches(detected: detected, rootURL: root))
    }

    func testRuntimeFoundationEnforcesSingleSessionLifecycle() async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory
        let configuration = IOSSessionConfiguration(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonZ,
            gameContentFingerprint: String(repeating: "a", count: 64)
        )

        try await session.prepare(configuration)
        let preparedState = await session.state
        XCTAssertEqual(preparedState, .prepared)

        try await session.start()
        XCTAssertEqual(bridge.configuration?.rubyVersion, .ruby31)
        XCTAssertEqual(bridge.configuration?.syntaxTransformMode, .legacy)
        XCTAssertEqual(bridge.configuration?.fixedFramesPerSecond, 0)
        XCTAssertEqual(
            bridge.configuration?.gameContentFingerprint,
            String(repeating: "a", count: 64)
        )
        let turboConfigurationFingerprint =
            await session.turboRuntimeConfigurationFingerprint
        XCTAssertEqual(turboConfigurationFingerprint?.count, 64)
        XCTAssertNotEqual(
            turboConfigurationFingerprint,
            String(repeating: "0", count: 64)
        )
        try await session.pause()
        try await session.resume()
        try await session.stop()
        let stoppedState = await session.state
        XCTAssertEqual(stoppedState, .requiresRelaunch)
    }

    func testRuntimeSessionReconcilesLifecycleImmediatelyAfterNativeReset()
        async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "RPGMR-NativeResetReconciliation-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(IOSSessionConfiguration(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonRealidea
        ))

        try await session.start(onNativeSessionReset: {
            bridge.recordOperation("lifecycle-reconciled")
        })

        XCTAssertEqual(
            Array(bridge.operations.prefix(4)),
            ["reset", "lifecycle-reconciled", "configure", "select-game"]
        )
    }

    func testTurboFingerprintWaitsForReadyNativeAttestation() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.setRuntimeConfigurationAttestation(nil)
        let session = IOSRuntimeSession(
            nativeBridge: bridge,
            buildIdentityExpectation: nil,
            requiresBuildIdentity: false,
            runtimeAttestationTimeout: .milliseconds(20)
        )
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "RPGMR-AttestationNotReady-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: root) }

        try await session.prepare(IOSSessionConfiguration(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonZ
        ))
        let beforeReady =
            await session.turboRuntimeConfigurationFingerprint
        XCTAssertNil(beforeReady)

        try await session.start()

        let runningState = await session.state
        let afterTimeout =
            await session.turboRuntimeConfigurationFingerprint
        XCTAssertEqual(runningState, .running)
        XCTAssertNil(
            afterTimeout,
            "No native readiness means no certifiable turbo identity."
        )
    }

    func testEffectiveNativeConfigurationChangesTurboFingerprint() async throws {
        func fingerprint(fixedFramerate: Int) async throws -> String {
            let bridge = LinkedNativeEngineStub()
            bridge.setRuntimeConfigurationAttestation(
                NativeRuntimeConfigurationAttestation(
                    schemaVersion:
                        NativeRuntimeConfigurationAttestation
                            .supportedSchemaVersion,
                    generation: 1,
                    isCertificationEligible: true,
                    canonicalRepresentation: """
                    {"attestationSchemaVersion":1,"certificationEligible":true,"effectiveConfig":{"fixedFramerate":\(fixedFramerate),"rawConfigurationJSON":"{\\"fixedFramerate\\":\(fixedFramerate)}"},"host":{},"platform":"ios","rejectionReasons":[]}
                    """
                )
            )
            let session = IOSRuntimeSession(nativeBridge: bridge)
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "RPGMR-EffectiveConfig-\(UUID().uuidString)",
                    isDirectory: true
                )
            defer { try? FileManager.default.removeItem(at: root) }
            try await session.prepare(IOSSessionConfiguration(
                gameID: UUID(),
                gameRootURL: root.appendingPathComponent("Game"),
                saveRootURL: root.appendingPathComponent("Saves"),
                runtimeRootURL: root.appendingPathComponent("Runtime"),
                profile: .pokemonZ
            ))
            try await session.start()
            let fingerprint =
                await session.turboRuntimeConfigurationFingerprint
            return try XCTUnwrap(fingerprint)
        }

        let forty = try await fingerprint(fixedFramerate: 40)
        let sixty = try await fingerprint(fixedFramerate: 60)
        XCTAssertNotEqual(forty, sixty)
    }

    func testOrdinaryRuntimePublishesUniversalFingerprintWithoutCertification() async throws {
        let fingerprints = try await runtimeFingerprintsAfterStart(
            certificationEligible: false
        )

        let universal = try XCTUnwrap(fingerprints.universal)
        XCTAssertEqual(universal.count, 64)
        XCTAssertNil(
            fingerprints.certified,
            "La identidad universal no puede convertir una ejecución ordinaria en certificada."
        )
    }

    func testCertifiedRuntimePublishesBothConfigurationFingerprints() async throws {
        let fingerprints = try await runtimeFingerprintsAfterStart(
            certificationEligible: true
        )

        let universal = try XCTUnwrap(fingerprints.universal)
        let certified = try XCTUnwrap(fingerprints.certified)
        XCTAssertEqual(universal.count, 64)
        XCTAssertEqual(universal, certified)
    }

    func testBothRuntimeFingerprintsRejectStaleOrInconsistentAttestation() async throws {
        for eligible in [false, true] {
            for generation in [UInt64(0), UInt64(2)] {
                let stale = try await runtimeFingerprintsAfterStart(
                    certificationEligible: eligible,
                    generation: generation
                )
                XCTAssertNil(stale.universal, "Generación obsoleta \(generation), certificable=\(eligible)")
                XCTAssertNil(stale.certified, "Generación obsoleta \(generation), certificable=\(eligible)")
            }
            let inconsistent = try await runtimeFingerprintsAfterStart(
                certificationEligible: eligible,
                representedEligibility: !eligible
            )
            XCTAssertNil(inconsistent.universal, "La representación y la elegibilidad nativa deben coincidir.")
            XCTAssertNil(inconsistent.certified, "La representación y la elegibilidad nativa deben coincidir.")
        }
    }

    private func runtimeFingerprintsAfterStart(
        certificationEligible: Bool,
        generation: UInt64 = 1,
        representedEligibility: Bool? = nil
    ) async throws -> (universal: String?, certified: String?) {
        let bridge = LinkedNativeEngineStub()
        let representationEligibility = representedEligibility ?? certificationEligible
        bridge.setRuntimeConfigurationAttestation(
            NativeRuntimeConfigurationAttestation(
                schemaVersion: NativeRuntimeConfigurationAttestation.supportedSchemaVersion,
                generation: generation,
                isCertificationEligible: certificationEligible,
                canonicalRepresentation: """
                {"attestationSchemaVersion":1,"certificationEligible":\(representationEligibility),"effectiveConfig":{"rawConfigurationJSON":"{}"},"host":{},"platform":"ios","rejectionReasons":[]}
                """
            )
        )
        let session = IOSRuntimeSession(
            nativeBridge: bridge,
            buildIdentityExpectation: nil,
            requiresBuildIdentity: false,
            runtimeAttestationTimeout: .milliseconds(20)
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-UniversalRuntimeFingerprint-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(IOSSessionConfiguration(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: GameRuntimeRecipe(genericXP: .ruby18)
        ))
        let beforeStartUniversal = await session.universalRuntimeConfigurationFingerprint
        let beforeStartCertified = await session.turboRuntimeConfigurationFingerprint
        XCTAssertNil(beforeStartUniversal)
        XCTAssertNil(beforeStartCertified)

        try await session.start()
        let state = await session.state
        XCTAssertEqual(state, .running)
        let result = (
            universal: await session.universalRuntimeConfigurationFingerprint,
            certified: await session.turboRuntimeConfigurationFingerprint
        )
        try await session.stop()
        return result
    }

    func testStopDuringOffMainPreparationCancelsIdleSessionWithoutStartingEngine() async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)

        try await session.stopAndAwaitTeardown(timeout: .milliseconds(10))

        let stoppedState = await session.state
        XCTAssertEqual(stoppedState, .stopped)
        XCTAssertEqual(bridge.terminationRequestCount, 0)
        XCTAssertNil(bridge.configuration)
    }

    func testCancelledPreparedSessionCanPrepareAnotherGame() async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-PreflightRetry-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func configuration(_ name: String) -> IOSSessionConfiguration {
            IOSSessionConfiguration(
                gameID: UUID(), gameRootURL: root.appendingPathComponent(name),
                saveRootURL: root.appendingPathComponent("Saves/\(name)"),
                runtimeRootURL: root.appendingPathComponent("Runtime/\(name)"),
                profile: .pokemonZ
            )
        }
        try await session.prepare(configuration("Cancelled"))
        try await session.stopAndAwaitTeardown()
        let handedOff = await session.hasHandedGameToNativeEngine
        XCTAssertFalse(handedOff)
        try await session.prepare(configuration("Next"))
        try await session.start()
        XCTAssertEqual(bridge.selectedGameURL?.lastPathComponent, "Next")
        XCTAssertEqual(bridge.terminationRequestCount, 0)
        try await session.stopAndAwaitTeardown()
        let finalState = await session.state
        XCTAssertEqual(finalState, .requiresRelaunch)
    }

    func testStopDuringResetCallbackCannotReviveCancelledLaunch() async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-ResetCancellation-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(IOSSessionConfiguration(
            gameID: UUID(), gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"), profile: .pokemonZ
        ))
        do {
            try await session.start(onNativeSessionReset: {
                try? await session.stopAndAwaitTeardown()
            })
            XCTFail("A stopped preparation must not select a game")
        } catch is CancellationError {
            // Expected: stop re-entered the actor at the host callback boundary.
        }
        let state = await session.state
        XCTAssertEqual(state, .stopped)
        XCTAssertNil(bridge.selectedGameURL)
        XCTAssertNil(bridge.configuration)
        XCTAssertEqual(bridge.terminationRequestCount, 0)
    }

    func testObsoleteResetCannotOverwriteNextGamePreparation() async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-ObsoleteReset-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = IOSSessionConfiguration(
            gameID: UUID(), gameRootURL: root.appendingPathComponent("First"),
            saveRootURL: root.appendingPathComponent("Saves/First"),
            runtimeRootURL: root.appendingPathComponent("Runtime/First"), profile: .pokemonZ
        )
        let next = IOSSessionConfiguration(
            gameID: UUID(), gameRootURL: root.appendingPathComponent("Next"),
            saveRootURL: root.appendingPathComponent("Saves/Next"),
            runtimeRootURL: root.appendingPathComponent("Runtime/Next"), profile: .pokemonZ
        )
        try await session.prepare(first)
        do {
            try await session.start(onNativeSessionReset: {
                do {
                    try await session.start()
                    XCTFail("Two starts cannot consume the same preparation")
                } catch {}
                try? await session.stopAndAwaitTeardown()
                try? await session.prepare(next)
            })
            XCTFail("The obsolete start should be cancelled")
        } catch is CancellationError {} catch { throw error }
        let state = await session.state
        XCTAssertEqual(state, .prepared)
        XCTAssertNil(bridge.selectedGameURL)
        try await session.start()
        XCTAssertEqual(bridge.selectedGameURL?.lastPathComponent, "Next")
        XCTAssertEqual(bridge.operations.filter { $0 == "select-game" }.count, 1)
    }

    func testNativeHandoffCannotBeMadeReusableByCaller() async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-IrreversibleHandoff-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let configuration = IOSSessionConfiguration(
            gameID: UUID(), gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"), profile: .pokemonZ
        )
        try await session.prepare(configuration)
        try await session.start()
        try await session.stopAndAwaitTeardown(requiresRelaunch: false)
        let state = await session.state
        XCTAssertEqual(state, .requiresRelaunch)
        XCTAssertEqual(bridge.terminationRequestCount, 1)
        do {
            try await session.prepare(configuration)
            XCTFail("A consumed native VM cannot be reused through a caller flag")
        } catch {}
    }

    func testFailureAfterNativeHandoffStillWaitsForTeardown() async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-PostHandoffFailure-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try await session.prepare(IOSSessionConfiguration(
            gameID: UUID(), gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"), profile: .pokemonZ
        ))
        try await session.start()
        await session.fail("Fixture error after launch")
        try await session.stopAndAwaitTeardown()
        XCTAssertEqual(bridge.terminationRequestCount, 1)
        let state = await session.state
        XCTAssertEqual(state, .requiresRelaunch)
    }

    func testConcurrentStopsRequestTerminationOnceAndWaitForTeardown() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.configureTeardown(result: true, delay: .milliseconds(120))
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-StopLifecycle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        try await session.prepare(IOSSessionConfiguration(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonZ
        ))
        try await session.start()

        async let firstStop: Void = session.stopAndAwaitTeardown(timeout: .seconds(1))
        try await Task.sleep(for: .milliseconds(20))
        let stoppingState = await session.state
        XCTAssertEqual(stoppingState, .stopping)
        async let secondStop: Void = session.stopAndAwaitTeardown(timeout: .seconds(1))
        _ = try await (firstStop, secondStop)

        XCTAssertEqual(bridge.terminationRequestCount, 1)
        let stoppedState = await session.state
        XCTAssertEqual(stoppedState, .requiresRelaunch)
    }

    func testTeardownPollingKeepsWaitingWithoutSecondTerminationRequest() async throws {
        let bridge = LinkedNativeEngineStub()
        bridge.configureTeardown(result: false)
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-StopTimeout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        try await session.prepare(IOSSessionConfiguration(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonZ
        ))
        try await session.start()

        let stopTask = Task {
            try await session.stopAndAwaitTeardown(timeout: .milliseconds(1))
        }
        try await Task.sleep(for: .milliseconds(30))
        let waitingState = await session.state
        XCTAssertEqual(waitingState, .stopping)
        XCTAssertEqual(bridge.terminationRequestCount, 1)

        bridge.configureTeardown(result: true)
        try await stopTask.value
        XCTAssertEqual(bridge.terminationRequestCount, 1)
        let stoppedState = await session.state
        XCTAssertEqual(stoppedState, .requiresRelaunch)
    }

    func testLaunchHandsTheGameOnlinePolicyToTheEngine() async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-OnlineRuntime-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }

        try await session.prepare(IOSSessionConfiguration(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Game"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: root.appendingPathComponent("Runtime"),
            profile: .pokemonAnil,
            networkPolicy: .gameOnline
        ))
        try await session.start()

        XCTAssertEqual(bridge.configuration?.networkPolicy, .gameOnline)
    }

    func testPokemonAnilUsesStrictRuby31AtSixtyFramesPerSecond() async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-AnilRuntime-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let runtimeRoot = root.appendingPathComponent("PokemonAnilRuntime")

        try await session.prepare(IOSSessionConfiguration(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("PokemonAnil"),
            saveRootURL: root.appendingPathComponent("PokemonAnilSaves"),
            runtimeRootURL: runtimeRoot,
            profile: .pokemonAnil
        ))
        try await session.start()

        XCTAssertEqual(bridge.configuration?.rubyVersion, .ruby31)
        XCTAssertEqual(bridge.configuration?.syntaxTransformMode, .disabled)
        XCTAssertEqual(bridge.configuration?.fixedFramesPerSecond, 60)
        XCTAssertEqual(bridge.configuration?.usesInGameKeyboard, false)
        XCTAssertEqual(bridge.configuration?.compatibilityEngineVersion, "2.4.2/d13f35c")
        XCTAssertEqual(bridge.configuration?.networkPolicy, .certifiedOffline)
        let anilTurboConfigurationFingerprint =
            await session.turboRuntimeConfigurationFingerprint
        XCTAssertEqual(
            anilTurboConfigurationFingerprint?.count,
            64
        )
        XCTAssertEqual(
            try String(
                contentsOf: runtimeRoot.appendingPathComponent(".certified-profile"),
                encoding: .utf8
            ),
            "pokemon_anil"
        )
    }

    func testPokemonAfricanvsUsesRuby18AndGameOwnedFrameRate() async throws {
        let bridge = LinkedNativeEngineStub()
        let session = IOSRuntimeSession(nativeBridge: bridge)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-AfricanvsRuntime-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let runtimeRoot = root.appendingPathComponent("Runtime", isDirectory: true)

        try await session.prepare(IOSSessionConfiguration(
            gameID: UUID(),
            gameRootURL: root.appendingPathComponent("Pokemon Africanvs"),
            saveRootURL: root.appendingPathComponent("Saves"),
            runtimeRootURL: runtimeRoot,
            profile: .pokemonAfricanvs
        ))
        try await session.start()

        XCTAssertEqual(bridge.configuration?.rubyVersion, .ruby18)
        XCTAssertEqual(bridge.configuration?.syntaxTransformMode, .disabled)
        XCTAssertEqual(bridge.configuration?.fixedFramesPerSecond, 0)
        XCTAssertEqual(bridge.configuration?.networkPolicy, .certifiedOffline)
        XCTAssertEqual(
            try String(
                contentsOf: runtimeRoot.appendingPathComponent(".certified-profile"),
                encoding: .utf8
            ),
            "pokemon_africanvs"
        )
    }

    func testCoordinatedDirectoryCopyRecreatesWritableDirectoryTree() throws {
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-CoordinatedCopy-\(UUID().uuidString)",
            isDirectory: true
        )
        let sourceURL = temporaryRoot.appendingPathComponent("ReadOnlyGame", isDirectory: true)
        let nestedURL = sourceURL.appendingPathComponent("Data", isDirectory: true)
        let sourceFileURL = nestedURL.appendingPathComponent("Game.rxdata")
        let destinationURL = temporaryRoot.appendingPathComponent("ImportedGame", isDirectory: true)
        defer {
            try? fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o755)],
                ofItemAtPath: sourceURL.path
            )
            try? fileManager.removeItem(at: temporaryRoot)
        }

        try fileManager.createDirectory(at: nestedURL, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: sourceFileURL)
        try fileManager.setAttributes(
            [.posixPermissions: NSNumber(value: 0o555)],
            ofItemAtPath: sourceURL.path
        )

        try IOSCoordinatedDirectoryCopy.copy(from: sourceURL, to: destinationURL)

        let copiedFileURL = destinationURL
            .appendingPathComponent("Data", isDirectory: true)
            .appendingPathComponent("Game.rxdata")
        XCTAssertEqual(try Data(contentsOf: copiedFileURL), Data("fixture".utf8))
        let attributes = try fileManager.attributesOfItem(atPath: destinationURL.path)
        let permissions = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber)
        XCTAssertNotEqual(permissions.intValue & 0o200, 0)
    }

    func testCoordinatedDirectoryCopyReportsDeterministicProgress() throws {
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-CoordinatedProgress-\(UUID().uuidString)",
            isDirectory: true
        )
        let sourceURL = temporaryRoot.appendingPathComponent("Source", isDirectory: true)
        let destinationURL = temporaryRoot.appendingPathComponent("Destination", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryRoot) }
        try fileManager.createDirectory(
            at: sourceURL.appendingPathComponent("Data", isDirectory: true),
            withIntermediateDirectories: true
        )
        let payload = Data(repeating: 0x2A, count: 32 * 1_024)
        try payload.write(to: sourceURL.appendingPathComponent("Data/payload.bin"))
        let recorder = IOSCopyProgressRecorder()

        try IOSCoordinatedDirectoryCopy.copy(
            from: sourceURL,
            to: destinationURL,
            progress: { recorder.append($0) }
        )

        let updates = recorder.snapshot()
        XCTAssertEqual(updates.first?.completedItems, 0)
        XCTAssertEqual(updates.first?.completedBytes, 0)
        XCTAssertEqual(updates.last?.completedItems, updates.last?.totalItems)
        XCTAssertEqual(updates.last?.completedBytes, Int64(payload.count))
        XCTAssertEqual(updates.last?.completedBytes, updates.last?.totalBytes)
    }

    @MainActor
    func testDirectScancodesAndMultitouchReferenceCounting() {
        let router = IOSVirtualInputRouter()
        var events: [IOSKeyInputEvent] = []
        router.keyEventHandler = { events.append($0) }

        XCTAssertEqual(IOSInputKey.a.scancode, .a)
        XCTAssertEqual(IOSInputKey.s.scancode, .s)
        XCTAssertEqual(IOSInputKey.d.scancode, .d)
        XCTAssertEqual(IOSInputKey.returnKey.scancode, .returnKey)
        XCTAssertEqual(IOSInputKey.escape.scancode, .escape)
        XCTAssertEqual(IOSInputKey.shift.scancode, .leftShift)
        XCTAssertEqual(IOSInputKey.f1.scancode, .f1)
        XCTAssertEqual(IOSInputKey.up.scancode, .up)

        router.setPressed(true, key: .s, sourceID: "left-finger")
        router.setPressed(true, key: .s, sourceID: "right-finger")
        router.setPressed(false, key: .s, sourceID: "left-finger")
        XCTAssertEqual(router.pressedKeys, [.s])
        router.setPressed(false, key: .s, sourceID: "right-finger")

        XCTAssertEqual(events, [
            IOSKeyInputEvent(key: .s, phase: .pressed),
            IOSKeyInputEvent(key: .s, phase: .released),
        ])
    }

    @MainActor
    func testPhysicalControllerSemanticActionsUseTheTouchKeyboardPipeline() {
        XCTAssertEqual(IOSGameControllerManager.key(for: .up), .up)
        XCTAssertEqual(IOSGameControllerManager.key(for: .rgssC), .returnKey)
        XCTAssertEqual(IOSGameControllerManager.key(for: .rgssB), .escape)
        XCTAssertEqual(IOSGameControllerManager.key(for: .rgssA), .z)
        XCTAssertEqual(IOSGameControllerManager.key(for: .rgssL), .q)
        XCTAssertEqual(IOSGameControllerManager.key(for: .rgssR), .w)

        let profile = ControllerProfile.default(for: .rgssXP)
        XCTAssertTrue(profile.baseBindings.contains {
            $0.action == .rgssC && $0.sources == [.button(index: 0)]
        })
        XCTAssertTrue(profile.baseBindings.contains {
            $0.action == .up && $0.sources.contains(
                .hat(index: 1, direction: .negative)
            )
        })
    }

    func testControllerHostActionSurvivesPhysicalReleaseUntilLifecycleCancellation() {
        var lifecycle = IOSControllerHostActionLifecycle()

        XCTAssertEqual(lifecycle.recordPress(.appTurbo), .pressed)
        XCTAssertEqual(lifecycle.recordRelease(.appTurbo), .released)
        XCTAssertEqual(
            lifecycle.actionsRequiringCancellation,
            [.appTurbo],
            "Soltar el botón físico no debe olvidar un toggle activado por el mando."
        )

        XCTAssertEqual(
            lifecycle.takeActionsRequiringCancellation(),
            [.appTurbo],
            "Desconectar, reseleccionar o releaseAll debe cancelar el toggle latente."
        )
        XCTAssertTrue(
            lifecycle.takeActionsRequiringCancellation().isEmpty,
            "La cancelación de lifecycle debe ser idempotente."
        )
    }

    @MainActor
    func testFastForwardHoldEndsOnlyWhenEveryHoldingSourceLetsGo() {
        let engine = IOSFastForwardEngineStub()
        let controller = IOSFastForwardController(bridge: engine)
        controller.canRun = { true }

        controller.press(.touch)
        XCTAssertEqual(controller.effectiveSpeed, .x2)
        controller.release(.controller)
        XCTAssertEqual(
            controller.effectiveSpeed,
            .x2,
            "Soltar un botón que no estaba pulsado no detiene el avance."
        )
        controller.press(.controller)
        controller.release(.touch)
        XCTAssertEqual(controller.effectiveSpeed, .x2)
        controller.release(.controller)
        XCTAssertNil(controller.effectiveSpeed)
        XCTAssertEqual(engine.runtimeTimeScaleMillis, 1000)
        XCTAssertEqual(engine.writes, [2000, 1000])
        controller.shutDown()
    }

    @MainActor
    func testFastForwardToggleSurvivesAPauseAndComesBackWhenTheGameRuns() {
        let engine = IOSFastForwardEngineStub()
        let controller = IOSFastForwardController(bridge: engine)
        var canRun = true
        controller.canRun = { canRun }

        controller.toggle()
        XCTAssertTrue(controller.isLatched)
        XCTAssertEqual(controller.effectiveSpeed, .x2)

        // The pause menu covers the game; the platform also forces x1.
        canRun = false
        engine.runtimeTimeScaleMillis = 1000
        controller.releaseHeldInput()
        controller.reconcile()
        XCTAssertTrue(controller.isLatched)
        XCTAssertNil(controller.effectiveSpeed)

        canRun = true
        controller.reconcile()
        XCTAssertEqual(controller.effectiveSpeed, .x2)
        XCTAssertEqual(engine.runtimeTimeScaleMillis, 2000)

        controller.toggle()
        XCTAssertFalse(controller.isLatched)
        XCTAssertNil(controller.effectiveSpeed)
        XCTAssertEqual(engine.runtimeTimeScaleMillis, 1000)
        controller.shutDown()
    }

    @MainActor
    func testFastForwardPauseMenuChoiceWaitsForTheGameToResume() {
        let engine = IOSFastForwardEngineStub()
        let controller = IOSFastForwardController(bridge: engine)
        var canRun = false
        controller.canRun = { canRun }

        controller.setLatched(true)
        XCTAssertTrue(controller.isLatched)
        XCTAssertTrue(engine.writes.isEmpty, "Nada cambia mientras el juego está en pausa.")
        canRun = true
        controller.reconcile()
        XCTAssertEqual(controller.effectiveSpeed, .x2)
        controller.setLatched(false)
        XCTAssertNil(controller.effectiveSpeed)
        controller.shutDown()
    }

    @MainActor
    func testFastForwardOffersX2X3X4AndFollowsTheChosenSpeed() {
        XCTAssertEqual(
            IOSFastForwardSpeed.allCases.map(\.rawValue),
            [2000, 3000, 4000]
        )
        XCTAssertEqual(
            IOSFastForwardSpeed.allCases.map(\.title),
            ["×2", "×3", "×4"]
        )
        let engine = IOSFastForwardEngineStub()
        let controller = IOSFastForwardController(bridge: engine)
        controller.canRun = { true }
        controller.toggle()
        controller.speed = .x3
        XCTAssertEqual(controller.effectiveSpeed, .x3)
        controller.speed = .x4
        XCTAssertEqual(controller.effectiveSpeed, .x4)
        XCTAssertEqual(engine.writes, [2000, 3000, 4000])
        controller.shutDown()
        XCTAssertEqual(engine.runtimeTimeScaleMillis, 1000)
    }

    @MainActor
    func testFastForwardTrustsOnlyTheEngineAndGivesUpAfterRepeatedRefusals() {
        let engine = IOSFastForwardEngineStub()
        engine.acceptsFastSpeeds = false
        let controller = IOSFastForwardController(bridge: engine)
        controller.canRun = { true }
        var messages: [String] = []
        controller.onUnavailable = { messages.append($0) }

        controller.toggle()
        XCTAssertNil(controller.effectiveSpeed, "Sin lectura confirmada no hay avance.")
        XCTAssertTrue(controller.isLatched)
        controller.reconcile()
        XCTAssertTrue(messages.isEmpty)
        controller.reconcile()
        XCTAssertEqual(messages.count, 1)
        XCTAssertFalse(controller.isLatched)
        XCTAssertNil(controller.effectiveSpeed)
        XCTAssertEqual(engine.runtimeTimeScaleMillis, 1000)
        XCTAssertEqual(
            engine.writes,
            [2000, 1000, 2000, 1000, 2000, 1000]
        )
        controller.shutDown()
    }

    @MainActor
    func testFastForwardSurvivesASetterErrorWhenTheEngineStillConfirms() {
        let engine = IOSFastForwardEngineStub()
        engine.throwsAfterApplying = true
        let controller = IOSFastForwardController(bridge: engine)
        controller.canRun = { true }

        controller.press(.touch)
        XCTAssertEqual(controller.effectiveSpeed, .x2)
        controller.release(.touch)
        XCTAssertNil(controller.effectiveSpeed)
        XCTAssertEqual(engine.runtimeTimeScaleMillis, 1000)
        controller.shutDown()
    }

    @MainActor
    func testFastForwardWatchdogReappliesTheSpeedAfterTheEngineDropsIt()
        async throws {
        let engine = IOSFastForwardEngineStub()
        let controller = IOSFastForwardController(bridge: engine)
        controller.canRun = { true }
        controller.toggle()
        XCTAssertEqual(controller.effectiveSpeed, .x2)

        engine.runtimeTimeScaleMillis = 1000
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(engine.runtimeTimeScaleMillis, 2000)
        XCTAssertEqual(controller.effectiveSpeed, .x2)
        XCTAssertEqual(engine.writes, [2000, 2000])

        controller.shutDown()
        let writesAfterShutDown = engine.writes
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(engine.writes, writesAfterShutDown, "Cerrar el juego detiene la vigilancia.")
        XCTAssertEqual(engine.runtimeTimeScaleMillis, 1000)
    }

    @MainActor
    func testFastForwardWatchdogReturnsAnUnexpectedSpeedToNormal()
        async throws {
        let engine = IOSFastForwardEngineStub()
        let controller = IOSFastForwardController(bridge: engine)
        controller.canRun = { false }
        engine.runtimeTimeScaleMillis = 2000

        controller.reconcile()
        XCTAssertEqual(engine.runtimeTimeScaleMillis, 1000)
        XCTAssertNil(controller.effectiveSpeed)
        XCTAssertEqual(engine.writes, [1000])
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(engine.writes, [1000], "A x1 confirmado no hay nada que vigilar.")
        controller.shutDown()
    }

    @MainActor
    func testControllerFastForwardDefaultsToR2WithoutOverridingChoices() {
        let r2 = IOSGameControllerManager.defaultFastForwardSource
        XCTAssertEqual(r2, .axis(
            index: 5, direction: .positive, deadZone: 0.2,
            threshold: 0.5, inverted: false
        ))

        let plain = IOSGameControllerManager.addingDefaultFastForward(
            to: .default(for: .rgssXP)
        )
        XCTAssertEqual(plain.sources(for: .host(.appTurbo)), [r2])
        XCTAssertEqual(
            IOSGameControllerManager.addingDefaultFastForward(to: plain),
            plain,
            "Aplicar el valor por defecto dos veces no cambia nada."
        )

        var cleared = ControllerProfile.default(for: .rgssXP)
        cleared.baseHostBindings = [
            ControllerHostBinding(action: .appTurbo, sources: [])
        ]
        XCTAssertEqual(
            IOSGameControllerManager.addingDefaultFastForward(to: cleared),
            cleared,
            "Un botón que el jugador dejó vacío sigue vacío."
        )

        let relict = ControllerProfile.default(
            for: .rgssXP,
            gameProfile: .pokemonRelict
        )
        XCTAssertTrue(relict.baseBindings.contains { $0.sources.contains(r2) })
        XCTAssertTrue(
            IOSGameControllerManager.addingDefaultFastForward(to: relict)
                .sources(for: .host(.appTurbo)).isEmpty,
            "R2 sigue siendo del juego cuando su preset lo usa."
        )

        var withDevice = ControllerProfile.default(for: .rgssXP)
        withDevice.deviceOverrides = [ControllerDeviceOverride(
            deviceGUID: "pad",
            modelName: "Mando",
            family: .generic,
            bindings: withDevice.baseBindings,
            keyBindings: withDevice.baseKeyBindings,
            hostBindings: []
        )]
        XCTAssertEqual(
            IOSGameControllerManager.addingDefaultFastForward(to: withDevice)
                .sources(for: .host(.appTurbo), deviceGUID: "pad"),
            [r2]
        )
    }

    @MainActor
    func testGameplayReadinessWaitsForSlowFirstFrameBeforePausing()
        async throws {
        XCTAssertEqual(IOSGameplayReadinessBarrier.defaultTimeout, .seconds(60))
        var readiness = IOSGameplayRuntimeReadiness.waitingForFirstFrame
        var didPause = false

        let pause = Task { @MainActor in
            let ready = try await IOSGameplayReadinessBarrier.waitUntilReady(
                timeout: .seconds(1),
                pollInterval: .milliseconds(2)
            ) {
                readiness
            }
            didPause = ready
        }

        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(didPause)
        readiness = .ready
        try await pause.value
        XCTAssertTrue(didPause)
    }

    @MainActor
    func testGameplayReadinessGivesUpOnTimeoutOrWhenTheGameCannotRender()
        async throws {
        let timedOut = try await IOSGameplayReadinessBarrier.waitUntilReady(
            timeout: .milliseconds(20),
            pollInterval: .milliseconds(2)
        ) {
            .waitingForFirstFrame
        }
        XCTAssertFalse(timedOut)

        let unavailable = try await IOSGameplayReadinessBarrier.waitUntilReady(
            timeout: .seconds(1),
            pollInterval: .milliseconds(2)
        ) {
            .unavailable
        }
        XCTAssertFalse(unavailable)
    }

    func testContinuousDirectionResolverChangesWithoutLiftingFinger() {
        let size = CGSize(width: 160, height: 160)
        XCTAssertEqual(
            IOSDigitalDirectionResolver.keys(
                location: CGPoint(x: 80, y: 8),
                size: size,
                deadZoneFraction: 0.2,
                eightWay: false
            ),
            [.up]
        )
        XCTAssertEqual(
            IOSDigitalDirectionResolver.keys(
                location: CGPoint(x: 80, y: 152),
                size: size,
                deadZoneFraction: 0.2,
                eightWay: false
            ),
            [.down]
        )
        XCTAssertEqual(
            IOSDigitalDirectionResolver.keys(
                location: CGPoint(x: 82, y: 78),
                size: size,
                deadZoneFraction: 0.2,
                eightWay: true
            ),
            []
        )
        XCTAssertEqual(
            IOSDigitalDirectionResolver.keys(
                location: CGPoint(x: 145, y: 15),
                size: size,
                deadZoneFraction: 0.2,
                eightWay: true
            ),
            [.up, .right]
        )
    }

    func testSaveBackupsCreateRenameRestoreAndRecovery() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-SaveBackup-\(UUID().uuidString)",
            isDirectory: true
        )
        let userData = root.appendingPathComponent("UserData", isDirectory: true)
        let backups = root.appendingPathComponent("Backups", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: userData, withIntermediateDirectories: true)
        let saveFile = userData.appendingPathComponent("Game.rxdata")
        let settingsFile = userData.appendingPathComponent("Settings.dat")
        try Data("first-save".utf8).write(to: saveFile)
        try Data("companion".utf8).write(to: settingsFile)

        let store = IOSSaveBackupStore(userDataURL: userData, backupsRootURL: backups)
        let backup = try await store.create(kind: .manual, name: "Antes del gimnasio")
        XCTAssertEqual(backup.fileCount, 2)
        try Data("new-save".utf8).write(to: saveFile)

        let renamed = try await store.rename(id: backup.id, to: "  Medalla roca  ")
        XCTAssertEqual(renamed.name, "Medalla roca")
        let recovery = try await store.restore(id: backup.id)
        XCTAssertEqual(recovery?.kind, .recovery)
        XCTAssertEqual(try Data(contentsOf: saveFile), Data("first-save".utf8))
        XCTAssertEqual(try Data(contentsOf: settingsFile), Data("companion".utf8))
        let restoredList = try await store.list()
        XCTAssertEqual(restoredList.filter { $0.kind == .recovery }.count, 1)

        try await store.delete(id: backup.id)
        let listAfterDelete = try await store.list()
        XCTAssertFalse(listAfterDelete.contains { $0.id == backup.id })
    }

    func testSaveRestoreIntoMissingOrEmptyUserDataNeedsNoRecovery() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-FreshRestore-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let userData = root.appendingPathComponent("UserData")
        try fm.createDirectory(at: userData, withIntermediateDirectories: true)
        let save = userData.appendingPathComponent("Game.rxdata")
        let bytes = Data("verified-save".utf8)
        try bytes.write(to: save)
        let store = IOSSaveBackupStore(userDataURL: userData, backupsRootURL: root.appendingPathComponent("Backups"))
        let backup = try await store.create(kind: .manual)

        for emptyDirectory in [false, true] {
            try fm.removeItem(at: userData)
            if emptyDirectory { try fm.createDirectory(at: userData, withIntermediateDirectories: true) }
            let cloudRecovery = try await store.createRecoveryIfNeeded(name: "Before cloud restore")
            XCTAssertNil(cloudRecovery)
            let recovery = try await store.restore(id: backup.id)
            XCTAssertNil(recovery)
            XCTAssertEqual(try Data(contentsOf: save), bytes)
        }
        let backups = try await store.list()
        XCTAssertFalse(backups.contains { $0.kind == .recovery })
    }

    func testSaveBackupHashesHiddenFilesAndRejectsHiddenCorruption() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-HiddenSave-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let userData = root.appendingPathComponent("UserData")
        let hidden = userData.appendingPathComponent(".config/settings")
        try fm.createDirectory(at: hidden.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("hidden-settings".utf8).write(to: hidden)
        try Data("os-metadata".utf8).write(to: userData.appendingPathComponent(".DS_Store"))
        let backups = root.appendingPathComponent("Backups")
        let store = IOSSaveBackupStore(userDataURL: userData, backupsRootURL: backups)
        let backup = try await store.create(kind: .manual)
        XCTAssertEqual(backup.fileCount, 2)
        try fm.removeItem(at: userData)
        _ = try await store.restore(id: backup.id)
        XCTAssertEqual(try Data(contentsOf: hidden), Data("hidden-settings".utf8))

        let storedHidden = backups.appendingPathComponent(backup.id.uuidString.lowercased())
            .appendingPathComponent("UserData/.config/settings")
        try Data("tampered".utf8).write(to: storedHidden)
        do {
            _ = try await store.restore(id: backup.id)
            XCTFail("Hidden corruption must block restoration")
        } catch let error as IOSSaveBackupError {
            XCTAssertEqual(error, .hashMismatch(".config/settings"))
        }
        XCTAssertEqual(try Data(contentsOf: hidden), Data("hidden-settings".utf8))
    }

    func testSaveRestoreRecoveryFailurePreservesLocalBytes() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-RecoveryFailure-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let userData = root.appendingPathComponent("UserData")
        let backups = root.appendingPathComponent("Backups")
        try fm.createDirectory(at: userData, withIntermediateDirectories: true)
        let save = userData.appendingPathComponent("Game.rxdata")
        try Data("old".utf8).write(to: save)
        let store = IOSSaveBackupStore(userDataURL: userData, backupsRootURL: backups)
        let backup = try await store.create(kind: .manual)
        let current = Data("current".utf8)
        try current.write(to: save)
        // Deterministic recovery failure without modifying permissions or real saves.
        try fm.createSymbolicLink(at: userData.appendingPathComponent(".unsafe"), withDestinationURL: save)
        do {
            _ = try await store.restore(id: backup.id)
            XCTFail("Failure to protect existing bytes must block publication")
        } catch let error as IOSCoordinatedDirectoryCopyError {
            XCTAssertEqual(error, .symbolicLinkNotSupported(".unsafe"))
        }
        XCTAssertEqual(try Data(contentsOf: save), current)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).allSatisfy { !$0.hasPrefix(".restore-") })
    }

    func testAutomaticSaveBackupRetentionKeepsLatestTen() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-SaveRetention-\(UUID().uuidString)",
            isDirectory: true
        )
        let userData = root.appendingPathComponent("UserData", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: userData, withIntermediateDirectories: true)
        let saveFile = userData.appendingPathComponent("Game.rxdata")
        let store = IOSSaveBackupStore(
            userDataURL: userData,
            backupsRootURL: root.appendingPathComponent("Backups", isDirectory: true)
        )
        for index in 0..<12 {
            try Data("save-\(index)".utf8).write(to: saveFile)
            _ = try await store.create(kind: .automatic)
        }
        let retained = try await store.list()
        XCTAssertEqual(retained.filter { $0.kind == .automatic }.count, 10)
    }

    func testExperimentalTurboSafetyBackupRetentionKeepsLatestFive() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-TurboSafetyRetention-\(UUID().uuidString)",
            isDirectory: true
        )
        let userData = root.appendingPathComponent(
            "UserData",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(
            at: userData,
            withIntermediateDirectories: true
        )
        let saveFile = userData.appendingPathComponent("Game.rxdata")
        let store = IOSSaveBackupStore(
            userDataURL: userData,
            backupsRootURL: root.appendingPathComponent(
                "Backups",
                isDirectory: true
            )
        )
        for index in 0..<7 {
            try Data("save-\(index)".utf8).write(to: saveFile)
            _ = try await store.create(kind: .experimentalTurboSafety)
        }

        let retained = try await store.list()
        XCTAssertEqual(
            retained.filter {
                $0.kind == .experimentalTurboSafety
            }.count,
            IOSSaveBackupStore.experimentalTurboRetentionLimit
        )
    }

    func testUniversalTurboSafetyBackupRetentionKeepsLatestFive() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-UniversalTurboSafetyRetention-\(UUID().uuidString)",
            isDirectory: true
        )
        let userData = root.appendingPathComponent(
            "UserData",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(
            at: userData,
            withIntermediateDirectories: true
        )
        let saveFile = userData.appendingPathComponent("Game.rxdata")
        let store = IOSSaveBackupStore(
            userDataURL: userData,
            backupsRootURL: root.appendingPathComponent(
                "Backups",
                isDirectory: true
            )
        )
        for index in 0..<7 {
            try Data("save-\(index)".utf8).write(to: saveFile)
            _ = try await store.create(kind: .universalTurboSafety)
        }

        let retained = try await store.list()
        XCTAssertEqual(
            retained.filter {
                $0.kind == .universalTurboSafety
            }.count,
            IOSSaveBackupStore.universalTurboRetentionLimit
        )
        XCTAssertTrue(
            retained
                .filter { $0.kind == .universalTurboSafety }
                .allSatisfy { $0.name == "Antes de Turbo universal" }
        )
    }

    func testSaveBackupRejectsSymbolicLinks() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-SaveSymlink-\(UUID().uuidString)",
            isDirectory: true
        )
        let userData = root.appendingPathComponent("UserData", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: userData, withIntermediateDirectories: true)
        let outsideFile = root.appendingPathComponent("outside.dat")
        try Data("private".utf8).write(to: outsideFile)
        try fileManager.createSymbolicLink(
            at: userData.appendingPathComponent("escaped.dat"),
            withDestinationURL: outsideFile
        )
        let store = IOSSaveBackupStore(
            userDataURL: userData,
            backupsRootURL: root.appendingPathComponent("Backups", isDirectory: true)
        )

        do {
            _ = try await store.create(kind: .manual)
            XCTFail("La copia debería rechazar enlaces simbólicos")
        } catch let error as IOSCoordinatedDirectoryCopyError {
            guard case .symbolicLinkNotSupported("escaped.dat") = error else {
                return XCTFail("Error inesperado: \(error)")
            }
        }
    }

    func testLegacySaveMigrationPreservesSafetyCopyAndStableUUIDPath() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-SaveMigration-\(UUID().uuidString)",
            isDirectory: true
        )
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let support = root.appendingPathComponent("ApplicationSupport", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        let legacy = documents
            .appendingPathComponent("GameData/pokemon_z/UserData", isDirectory: true)
        try fileManager.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("legacy".utf8).write(to: legacy.appendingPathComponent("Game.rxdata"))
        let gameID = UUID()

        let roots = try IOSGameStorageCoordinator.prepare(
            gameID: gameID,
            profile: .pokemonZ,
            documentsURL: documents,
            applicationSupportURL: support
        )

        XCTAssertFalse(roots.isUsingLegacyUserData)
        XCTAssertTrue(roots.userDataURL.path.contains(gameID.uuidString.lowercased()))
        XCTAssertEqual(
            try Data(contentsOf: roots.userDataURL.appendingPathComponent("Game.rxdata")),
            Data("legacy".utf8)
        )
        let migrationRoot = roots.backupsURL
            .deletingLastPathComponent()
            .appendingPathComponent("MigrationBackups", isDirectory: true)
        XCTAssertFalse(try fileManager.contentsOfDirectory(atPath: migrationRoot.path).isEmpty)
        XCTAssertTrue(fileManager.fileExists(atPath: legacy.path))
    }

    func testLegacyImportedGameSavesAreReconciledWithoutOverwritingCanonicalData() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-ImportedSaveReconciliation-\(UUID().uuidString)",
            isDirectory: true
        )
        let gameRoot = root.appendingPathComponent("ImportedGame", isDirectory: true)
        let saveDirectory = gameRoot.appendingPathComponent("Save", isDirectory: true)
        let dataDirectory = gameRoot.appendingPathComponent("Data", isDirectory: true)
        let userData = root.appendingPathComponent("UserData", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: saveDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: userData, withIntermediateDirectories: true)

        let legacyRootSave = gameRoot.appendingPathComponent("Game.rxdata")
        let legacySlotSave = saveDirectory.appendingPathComponent("Partida 2.rxdata")
        try Data("legacy-root".utf8).write(to: legacyRootSave)
        try Data("legacy-slot".utf8).write(to: legacySlotSave)
        try Data("map-resource".utf8).write(to: dataDirectory.appendingPathComponent("Map001.rxdata"))
        try Data("canonical".utf8).write(to: userData.appendingPathComponent("Game.rxdata"))

        let imported = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData
        )

        XCTAssertEqual(imported.map(\.lastPathComponent), ["Partida 2.rxdata"])
        XCTAssertEqual(
            try Data(contentsOf: userData.appendingPathComponent("Game.rxdata")),
            Data("canonical".utf8)
        )
        XCTAssertEqual(
            try Data(contentsOf: userData.appendingPathComponent("Partida 2.rxdata")),
            Data("legacy-slot".utf8)
        )
        XCTAssertFalse(fileManager.fileExists(atPath: userData.appendingPathComponent("Map001.rxdata").path))
        XCTAssertTrue(fileManager.fileExists(atPath: legacyRootSave.path))
        XCTAssertTrue(fileManager.fileExists(atPath: legacySlotSave.path))
    }

    /// Up to build 41 a game with a save folder of its own ("Guardar") kept its saves beside
    /// its files: without copies and without iCloud.
    func testSavesLeftInAFolderWithTheGamesOwnNameReachUserData() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("FGplay-OwnSaveFolder-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        for name in ["Guardar", "Partidas", "Saved Games"] {
            let gameRoot = root.appendingPathComponent(name).appendingPathComponent("Juego", isDirectory: true)
            let userData = root.appendingPathComponent(name).appendingPathComponent("UserData", isDirectory: true)
            for folder in [name, "Graphics"] {
                try fileManager.createDirectory(
                    at: gameRoot.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            let save = gameRoot.appendingPathComponent(name).appendingPathComponent("Partida1.rxdata")
            try Data("40 horas".utf8).write(to: save)
            try Data("x".utf8).write(to: gameRoot.appendingPathComponent("Graphics/Otra.rxdata"))

            try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
                from: gameRoot, into: userData, policy: .preferNewerSource)

            XCTAssertEqual(
                try? Data(contentsOf: userData.appendingPathComponent("Partida1.rxdata")), Data("40 horas".utf8), name)
            XCTAssertFalse(fileManager.fileExists(atPath: userData.appendingPathComponent("Otra.rxdata").path))
            XCTAssertTrue(fileManager.fileExists(atPath: save.path), "The original stays where it was")
        }
    }

    func testStoppedRuntimeReconciliationPromotesNewerSidecarBeforeCloudCapture() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-NewerSidecarReconciliation-\(UUID().uuidString)",
            isDirectory: true
        )
        let gameRoot = root.appendingPathComponent("ImportedGame", isDirectory: true)
        let userData = root.appendingPathComponent("GameData/UserData", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: gameRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: userData, withIntermediateDirectories: true)

        let sidecar = gameRoot.appendingPathComponent("Game.rxdata")
        let canonical = userData.appendingPathComponent("Game.rxdata")
        let olderBytes = Data("six-minute-save".utf8)
        let newerBytes = Data("nine-minute-save".utf8)
        try olderBytes.write(to: canonical)
        try newerBytes.write(to: sidecar)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000)],
            ofItemAtPath: canonical.path
        )
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 2_000)],
            ofItemAtPath: sidecar.path
        )

        let reconciled = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        )

        XCTAssertEqual(reconciled, [canonical])
        XCTAssertEqual(try Data(contentsOf: canonical), newerBytes)
        XCTAssertEqual(try Data(contentsOf: sidecar), newerBytes)

        let recoveryRoot = userData.deletingLastPathComponent()
            .appendingPathComponent("LegacyReconciliationBackups", isDirectory: true)
        let recoveredGameFiles = try XCTUnwrap(fileManager.enumerator(at: recoveryRoot, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.lastPathComponent == "Game.rxdata" }
        XCTAssertEqual(recoveredGameFiles.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(recoveredGameFiles.first)), olderBytes)

        let identity = try GameContentIdentity.saveCompatibilityIdentity(
            engine: .rgssXP,
            stableGameIdentifier: "certified:pokemon-africanvs"
        )
        let cloudCapture = try SaveSyncPackageCodec.captureSnapshot(
            fromSavesDirectory: userData,
            gameIdentity: identity,
            sourceState: .runtimeStopped
        )
        XCTAssertEqual(cloudCapture.files["Game.rxdata"], newerBytes)
    }

    func testUpdateStagingRemovesSaveSidecarsWithoutTouchingGameData() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-UpdateSidecarRemoval-\(UUID().uuidString)",
            isDirectory: true
        )
        let saveDirectory = root.appendingPathComponent("Save", isDirectory: true)
        let dataDirectory = root.appendingPathComponent("Data", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }

        try fileManager.createDirectory(at: saveDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try Data("root-save".utf8).write(
            to: root.appendingPathComponent("Game.rxdata")
        )
        try Data("second-slot".utf8).write(to: root.appendingPathComponent("Game_2.rxdata"))
        try Data("autosave".utf8).write(to: root.appendingPathComponent("Game_autosave.rxdata.bak"))
        try Data("slot-save".utf8).write(
            to: saveDirectory.appendingPathComponent("Partida 2.rxdata")
        )
        let mapURL = dataDirectory.appendingPathComponent("Map001.rxdata")
        let rootAssetURL = root.appendingPathComponent("Database.rxdata")
        let readmeURL = saveDirectory.appendingPathComponent("README.txt")
        try Data("map-resource".utf8).write(to: mapURL)
        try Data("root-game-resource".utf8).write(to: rootAssetURL)
        try Data("instructions".utf8).write(to: readmeURL)

        let removed = try IOSGameStorageCoordinator.removeLegacySaveSidecars(
            from: root
        )

        XCTAssertEqual(
            removed, ["Game.rxdata", "Game_2.rxdata", "Game_autosave.rxdata.bak", "Save/Partida 2.rxdata"]
        )
        XCTAssertFalse(fileManager.fileExists(
            atPath: root.appendingPathComponent("Game.rxdata").path
        ))
        XCTAssertFalse(fileManager.fileExists(
            atPath: saveDirectory.appendingPathComponent("Partida 2.rxdata").path
        ))
        XCTAssertEqual(try Data(contentsOf: mapURL), Data("map-resource".utf8))
        XCTAssertEqual(
            try Data(contentsOf: rootAssetURL),
            Data("root-game-resource".utf8)
        )
        XCTAssertEqual(try Data(contentsOf: readmeURL), Data("instructions".utf8))
    }

    func testStoppedRuntimeReconciliationNeverDowngradesNewerCanonicalSave() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-OlderSidecarReconciliation-\(UUID().uuidString)",
            isDirectory: true
        )
        let gameRoot = root.appendingPathComponent("ImportedGame", isDirectory: true)
        let userData = root.appendingPathComponent("GameData/UserData", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: gameRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: userData, withIntermediateDirectories: true)

        let sidecar = gameRoot.appendingPathComponent("Game.rxdata")
        let canonical = userData.appendingPathComponent("Game.rxdata")
        let olderBytes = Data("old-sidecar".utf8)
        let newerBytes = Data("new-canonical".utf8)
        try olderBytes.write(to: sidecar)
        try newerBytes.write(to: canonical)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000)],
            ofItemAtPath: sidecar.path
        )
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 2_000)],
            ofItemAtPath: canonical.path
        )

        let reconciled = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        )

        XCTAssertTrue(reconciled.isEmpty)
        XCTAssertEqual(try Data(contentsOf: canonical), newerBytes)
        XCTAssertEqual(try Data(contentsOf: sidecar), olderBytes)
        XCTAssertFalse(fileManager.fileExists(
            atPath: userData.deletingLastPathComponent()
                .appendingPathComponent("LegacyReconciliationBackups", isDirectory: true).path
        ))
    }

    func testStoppedRuntimeReconciliationSkipsIdenticalNewerSidecar() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IdenticalSidecarReconciliation-\(UUID().uuidString)",
            isDirectory: true
        )
        let gameRoot = root.appendingPathComponent("ImportedGame", isDirectory: true)
        let userData = root.appendingPathComponent("GameData/UserData", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: gameRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: userData, withIntermediateDirectories: true)

        let sidecar = gameRoot.appendingPathComponent("Game.rxdata")
        let canonical = userData.appendingPathComponent("Game.rxdata")
        let identicalBytes = Data("same-progress".utf8)
        try identicalBytes.write(to: canonical)
        try identicalBytes.write(to: sidecar)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000)],
            ofItemAtPath: canonical.path
        )
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 2_000)],
            ofItemAtPath: sidecar.path
        )

        let reconciled = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        )

        XCTAssertTrue(reconciled.isEmpty)
        XCTAssertEqual(try Data(contentsOf: canonical), identicalBytes)
        XCTAssertFalse(fileManager.fileExists(
            atPath: userData.deletingLastPathComponent()
                .appendingPathComponent("LegacyReconciliationBackups", isDirectory: true).path
        ))

        let restoredBytes = Data("older-intentional-restore".utf8)
        try restoredBytes.write(to: canonical, options: .atomic)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_500)],
            ofItemAtPath: canonical.path
        )
        let replayAttempt = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        )
        XCTAssertTrue(replayAttempt.isEmpty)
        XCTAssertEqual(try Data(contentsOf: canonical), restoredBytes)
    }

    func testStoppedRuntimeReconciliationRejectsSaveSymlinks() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-SymlinkSidecarReconciliation-\(UUID().uuidString)",
            isDirectory: true
        )
        let sourceGameRoot = root.appendingPathComponent("SourceGame", isDirectory: true)
        let destinationGameRoot = root.appendingPathComponent("DestinationGame", isDirectory: true)
        let sourceUserData = root.appendingPathComponent("SourceData/UserData", isDirectory: true)
        let destinationUserData = root.appendingPathComponent("DestinationData/UserData", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        for directory in [sourceGameRoot, destinationGameRoot, sourceUserData, destinationUserData] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let externalSource = root.appendingPathComponent("ExternalSource.rxdata")
        let sourceCanonical = sourceUserData.appendingPathComponent("Game.rxdata")
        try Data("external-source".utf8).write(to: externalSource)
        try Data("canonical-source".utf8).write(to: sourceCanonical)
        try fileManager.createSymbolicLink(
            at: sourceGameRoot.appendingPathComponent("Game.rxdata"),
            withDestinationURL: externalSource
        )

        let sourceResult = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: sourceGameRoot,
            into: sourceUserData,
            policy: .preferNewerSource
        )
        XCTAssertTrue(sourceResult.isEmpty)
        XCTAssertEqual(try Data(contentsOf: sourceCanonical), Data("canonical-source".utf8))

        let externalDestination = root.appendingPathComponent("ExternalDestination.rxdata")
        let destinationSidecar = destinationGameRoot.appendingPathComponent("Game.rxdata")
        let destinationCanonical = destinationUserData.appendingPathComponent("Game.rxdata")
        try Data("external-destination".utf8).write(to: externalDestination)
        try Data("new-sidecar".utf8).write(to: destinationSidecar)
        try fileManager.createSymbolicLink(
            at: destinationCanonical,
            withDestinationURL: externalDestination
        )
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 2_000)],
            ofItemAtPath: destinationSidecar.path
        )
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000)],
            ofItemAtPath: externalDestination.path
        )

        let destinationResult = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: destinationGameRoot,
            into: destinationUserData,
            policy: .preferNewerSource
        )
        XCTAssertTrue(destinationResult.isEmpty)
        XCTAssertEqual(try Data(contentsOf: externalDestination), Data("external-destination".utf8))
    }

    func testConsumedSidecarDoesNotUndoAnIntentionalRestore() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-ConsumedSidecarReceipt-\(UUID().uuidString)",
            isDirectory: true
        )
        let gameRoot = root.appendingPathComponent("ImportedGame", isDirectory: true)
        let userData = root.appendingPathComponent("GameData/UserData", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: gameRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: userData, withIntermediateDirectories: true)

        let sidecar = gameRoot.appendingPathComponent("Game.rxdata")
        let canonical = userData.appendingPathComponent("Game.rxdata")
        let restoredBytes = Data("intentional-restore-v1".utf8)
        let consumedBytes = Data("sidecar-v2".utf8)
        let futureBytes = Data("sidecar-v3".utf8)
        try restoredBytes.write(to: canonical)
        try consumedBytes.write(to: sidecar)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000)],
            ofItemAtPath: canonical.path
        )
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 2_000)],
            ofItemAtPath: sidecar.path
        )

        _ = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        )
        XCTAssertEqual(try Data(contentsOf: canonical), consumedBytes)

        // Both local and Cloud restorers preserve historical mtimes. The
        // consumed v2 receipt must prevent the old sidecar from replaying.
        try restoredBytes.write(to: canonical, options: .atomic)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_500)],
            ofItemAtPath: canonical.path
        )
        let replayAttempt = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        )
        XCTAssertTrue(replayAttempt.isEmpty)
        XCTAssertEqual(try Data(contentsOf: canonical), restoredBytes)

        // A genuine later write has a different fingerprint and is recovered.
        try futureBytes.write(to: sidecar, options: .atomic)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 3_000)],
            ofItemAtPath: sidecar.path
        )
        let futurePromotion = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        )
        XCTAssertEqual(futurePromotion, [canonical])
        XCTAssertEqual(try Data(contentsOf: canonical), futureBytes)
    }

    func testNewestCollidingLegacyLocationWinsOneAtomicReconciliationPass() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-CollidingSidecars-\(UUID().uuidString)",
            isDirectory: true
        )
        let gameRoot = root.appendingPathComponent("ImportedGame", isDirectory: true)
        let saveRoot = gameRoot.appendingPathComponent("Save", isDirectory: true)
        let userData = root.appendingPathComponent("GameData/UserData", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: saveRoot, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: userData, withIntermediateDirectories: true)

        let canonical = userData.appendingPathComponent("Game.rxdata")
        let rootSidecar = gameRoot.appendingPathComponent("Game.rxdata")
        let nestedSidecar = saveRoot.appendingPathComponent("Game.rxdata")
        try Data("canonical-v1".utf8).write(to: canonical)
        try Data("root-v2".utf8).write(to: rootSidecar)
        try Data("nested-v3".utf8).write(to: nestedSidecar)
        for (url, timestamp) in [(canonical, 1_000.0), (rootSidecar, 2_000.0), (nestedSidecar, 3_000.0)] {
            try fileManager.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: timestamp)],
                ofItemAtPath: url.path
            )
        }

        let reconciled = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        )

        XCTAssertEqual(reconciled, [canonical])
        XCTAssertEqual(try Data(contentsOf: canonical), Data("nested-v3".utf8))

        let restoredBytes = Data("intentional-restore".utf8)
        try restoredBytes.write(to: canonical, options: .atomic)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_500)],
            ofItemAtPath: canonical.path
        )
        let replayAttempt = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        )
        XCTAssertTrue(replayAttempt.isEmpty)
        XCTAssertEqual(try Data(contentsOf: canonical), restoredBytes)

        try Data("root-v4".utf8).write(to: rootSidecar, options: .atomic)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 4_000)],
            ofItemAtPath: rootSidecar.path
        )
        let laterPromotion = try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        )
        XCTAssertEqual(laterPromotion, [canonical])
        XCTAssertEqual(try Data(contentsOf: canonical), Data("root-v4".utf8))
    }

    func testSymlinkedRecoveryRootAbortsBeforeCanonicalPublication() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-SymlinkRecoveryRoot-\(UUID().uuidString)",
            isDirectory: true
        )
        let gameRoot = root.appendingPathComponent("ImportedGame", isDirectory: true)
        let gameDataRoot = root.appendingPathComponent("GameData", isDirectory: true)
        let userData = gameDataRoot.appendingPathComponent("UserData", isDirectory: true)
        let external = root.appendingPathComponent("ExternalRecovery", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        for directory in [gameRoot, userData, external] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try fileManager.createSymbolicLink(
            at: gameDataRoot.appendingPathComponent("LegacyReconciliationBackups"),
            withDestinationURL: external
        )

        let sidecar = gameRoot.appendingPathComponent("Game.rxdata")
        let canonical = userData.appendingPathComponent("Game.rxdata")
        let oldBytes = Data("canonical-safe".utf8)
        try oldBytes.write(to: canonical)
        try Data("sidecar-new".utf8).write(to: sidecar)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000)],
            ofItemAtPath: canonical.path
        )
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 2_000)],
            ofItemAtPath: sidecar.path
        )

        XCTAssertThrowsError(try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: gameRoot,
            into: userData,
            policy: .preferNewerSource
        ))
        XCTAssertEqual(try Data(contentsOf: canonical), oldBytes)
        XCTAssertTrue(try fileManager.contentsOfDirectory(atPath: external.path).isEmpty)
    }

    @MainActor
    func testControlLayoutsPersistPerGameDeviceAndOrientation() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-ControlLayouts-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        let gameID = UUID()
        let phoneStore = IOSControlLayoutStore(
            gameID: gameID,
            profile: .pokemonZ,
            variant: .phoneLandscape,
            rootURL: root
        )
        var phoneLayout = phoneStore.layout
        phoneLayout.elements.append(IOSControlElement(
            kind: .button,
            label: "Viajar",
            key: .s,
            center: .init(x: 0.43, y: 0.71),
            size: 74,
            opacity: 0.61
        ))
        try phoneStore.save(phoneLayout)

        let reloadedPhone = IOSControlLayoutStore(
            gameID: gameID,
            profile: .pokemonZ,
            variant: .phoneLandscape,
            rootURL: root
        )
        let custom = try XCTUnwrap(reloadedPhone.layout.elements.first { $0.label == "Viajar" })
        XCTAssertEqual(custom.key, .s)
        XCTAssertEqual(custom.center, .init(x: 0.43, y: 0.71))
        XCTAssertEqual(custom.opacity, 0.61)

        reloadedPhone.switchVariant(to: .padPortrait)
        XCTAssertEqual(reloadedPhone.variant, .padPortrait)
        XCTAssertNil(reloadedPhone.layout.elements.first { $0.label == "Viajar" })
        XCTAssertEqual(reloadedPhone.layout.variant, .padPortrait)
    }

    @MainActor
    func testEveryCertifiedGameHasAnExplicitPlayableTouchPreset() {
        let common: Set<IOSInputKey> = [.returnKey, .escape]
        let classic = common.union([.shift, .f5, .q, .w])
        let expected: [CertifiedXPGameProfile: Set<IOSInputKey>] = [
            .pokemonZ: classic,
            .pokemonAnil: common.union([.a, .s, .d, .q, .w]),
            .pokemonIberia: classic,
            .pokemonOpalo: classic.union([.a, .s, .d]),
            .pokemonTitan: classic,
            .pokemonAfricanvs: classic,
            .pokemonUranium: classic,
            .pokemonRejuvenation: common.union([.shift, .a, .s, .d, .q, .w, .tab]),
            .pokemonNova: common.union([.z, .a, .s]),
            .pokemonRealidea: common.union([
                .shift, .a, .s, .d, .q, .w, .m, .f, .v, .control, .alt,
                .f5, .f6, .f7, .numpadMinus, .numpadPlus
            ]),
            .pokemonReminiscencia: classic,
            .pokemonRelict: common.union([.shift, .a, .s, .d, .q, .w, .alt]),
        ]

        XCTAssertEqual(expected.count, CertifiedXPGameProfile.allCases.count)
        for profile in CertifiedXPGameProfile.allCases {
            let layout = IOSControlLayout.preset(for: GameRuntimeRecipe(profile), variant: .phoneLandscape)
            let keys = Set(layout.elements.compactMap { element in
                element.kind == .button ? element.key : nil
            })
            XCTAssertEqual(keys, expected[profile], "Preset incompleto para \(profile.displayName)")
            XCTAssertEqual(keys.count, layout.elements.count(where: { $0.kind == .button }))
            XCTAssertTrue(layout.elements.contains(where: { $0.kind == .directionalPad }))
        }
    }

    @MainActor
    func testEditableHostTurboUsesTheSameGeometryResolverAsRealideaCommands() throws {
        let size = CGSize(width: 1_920, height: 900)
        var layout = IOSControlLayout.preset(for: .pokemonRealidea, variant: .phoneLandscape,
                                             includeHostTurbo: true)
        let index = try XCTUnwrap(layout.elements.firstIndex { $0.kind == .hostTurbo })
        layout.elements[index].label = "Avance personalizado"
        layout.elements[index].center = .init(x: 0.93, y: 0.10)
        layout.elements[index].size = 80
        let stored = layout.visibleElements
        let resolved = IOSControlPlacementResolver.elements(from: stored, in: size)
        let host = try XCTUnwrap(resolved.first { $0.kind == .hostTurbo })
        let hostFrame = IOSControlPlacementResolver.frame(for: host, in: size)
        XCTAssertEqual(host.id, stored.first { $0.kind == .hostTurbo }?.id)
        XCTAssertEqual(host.label, "Avance personalizado")
        XCTAssertEqual(host.size, 80)
        XCTAssertNil(host.key)
        XCTAssertGreaterThanOrEqual(hostFrame.minY, 76)
        for gameControl in resolved where gameControl.kind != .hostTurbo {
            XCTAssertFalse(hostFrame.intersects(IOSControlPlacementResolver.frame(for: gameControl, in: size)), gameControl.label)
        }
        XCTAssertEqual(resolved.map(\.key), stored.map(\.key))
        XCTAssertEqual(layout.visibleElements, stored)
    }

    @MainActor
    func testEditableHostTurboPreservesEveryPresetKeyOnPhoneAndPad() throws {
        let fixtures: [(IOSControlLayoutVariant, CGSize)] = [
            (.phonePortrait, CGSize(width: 393, height: 852)),
            (.phoneLandscape, CGSize(width: 852, height: 393)),
            (.padPortrait, CGSize(width: 1_024, height: 1_366)),
            (.padLandscape, CGSize(width: 1_366, height: 1_024)),
        ]
        for profile in CertifiedXPGameProfile.allCases {
            for (variant, size) in fixtures {
                let stored = IOSControlLayout.preset(for: GameRuntimeRecipe(profile), variant: variant,
                                                      includeHostTurbo: true).visibleElements
                let resolved = IOSControlPlacementResolver.elements(from: stored, in: size)
                XCTAssertEqual(resolved.map(\.id), stored.map(\.id))
                XCTAssertEqual(resolved.map(\.key), stored.map(\.key))
                let host = try XCTUnwrap(resolved.first { $0.kind == .hostTurbo })
                XCTAssertNil(host.key)
                XCTAssertEqual(resolved.filter { $0.kind == .hostTurbo }.count, 1)
                let frame = IOSControlPlacementResolver.frame(for: host, in: size)
                XCTAssertGreaterThanOrEqual(frame.minY, 75.999, profile.identifier)
                XCTAssertLessThanOrEqual(frame.maxY, size.height - 7.999, profile.identifier)
                XCTAssertGreaterThanOrEqual(frame.minX, 7.999, profile.identifier)
                XCTAssertLessThanOrEqual(frame.maxX, size.width - 7.999, profile.identifier)
                for control in resolved where control.kind != .hostTurbo {
                    XCTAssertFalse(frame.intersects(IOSControlPlacementResolver.frame(for: control, in: size)),
                                   "\(profile.identifier) Turbo / \(control.label) en \(variant.displayName)")
                }
            }
        }
    }

    @MainActor
    func testSchemaTwoUniversalButtonsMigrateWithoutOverwritingCustomLayouts() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-ControlLayoutV2Migration-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }

        func legacyUniversalLayout() -> IOSControlLayout {
            IOSControlLayout(
                schemaVersion: 2,
                variant: .phoneLandscape,
                usesEightWayMovement: true,
                movementMode: .joystick,
                elements: [
                    IOSControlElement(
                        kind: .joystick, label: "Movimiento",
                        center: .init(x: 0.23, y: 0.70), size: 162, opacity: 0.63
                    ),
                    IOSControlElement(
                        kind: .button, label: "OK", key: .returnKey,
                        center: .init(x: 0.89, y: 0.76), size: 58, opacity: 0.86
                    ),
                    IOSControlElement(
                        kind: .button, label: "Atrás", key: .escape,
                        center: .init(x: 0.78, y: 0.82), size: 52, opacity: 0.72
                    ),
                    IOSControlElement(
                        kind: .button, label: "A", key: .a,
                        center: .init(x: 0.79, y: 0.61), size: 50
                    ),
                    IOSControlElement(
                        kind: .button, label: "S", key: .s,
                        center: .init(x: 0.88, y: 0.53), size: 50
                    ),
                    IOSControlElement(
                        kind: .button, label: "D", key: .d,
                        center: .init(x: 0.94, y: 0.63), size: 50
                    ),
                    IOSControlElement(
                        kind: .button, label: "L/Q", key: .q,
                        center: .init(x: 0.79, y: 0.16), size: 50
                    ),
                    IOSControlElement(
                        kind: .button, label: "R/W", key: .w,
                        center: .init(x: 0.93, y: 0.16), size: 50
                    ),
                ]
            )
        }

        let automaticRoot = root.appendingPathComponent("Automatic", isDirectory: true)
        try fileManager.createDirectory(at: automaticRoot, withIntermediateDirectories: true)
        let automaticSource = try JSONEncoder().encode(legacyUniversalLayout())
        try automaticSource.write(
            to: automaticRoot.appendingPathComponent("phoneLandscape.json")
        )
        let automatic = IOSControlLayoutStore(
            gameID: UUID(),
            profile: .pokemonRejuvenation,
            variant: .phoneLandscape,
            rootURL: automaticRoot
        )
        let automaticKeys = Set(automatic.layout.elements.compactMap(\.key))
        XCTAssertEqual(automatic.layout.schemaVersion, IOSControlLayout.currentSchemaVersion)
        XCTAssertTrue(automaticKeys.contains(.shift))
        XCTAssertTrue(automaticKeys.contains(.tab))
        XCTAssertFalse(automaticKeys.contains(.f5))
        XCTAssertEqual(
            automatic.layout.elements.first(where: { $0.kind == .joystick })?.center,
            .init(x: 0.23, y: 0.70)
        )
        XCTAssertEqual(
            try Data(contentsOf: automaticRoot.appendingPathComponent("phoneLandscape.v2-backup.json")),
            automaticSource
        )

        let customRoot = root.appendingPathComponent("Custom", isDirectory: true)
        try fileManager.createDirectory(at: customRoot, withIntermediateDirectories: true)
        var customLayout = legacyUniversalLayout()
        customLayout.elements.append(IOSControlElement(
            kind: .button,
            label: "Mi tecla",
            key: .f2,
            center: .init(x: 0.52, y: 0.50),
            size: 62
        ))
        try JSONEncoder().encode(customLayout).write(
            to: customRoot.appendingPathComponent("phoneLandscape.json")
        )
        let custom = IOSControlLayoutStore(
            gameID: UUID(),
            profile: .pokemonRejuvenation,
            variant: .phoneLandscape,
            rootURL: customRoot
        )
        XCTAssertEqual(custom.layout.elements.first(where: { $0.label == "Mi tecla" })?.key, .f2)
        XCTAssertFalse(custom.layout.elements.compactMap(\.key).contains(.tab))
        XCTAssertNotNil(custom.lastErrorMessage)
    }

    @MainActor
    func testFutureControlLayoutFallsBackWithoutDeletingDamagedFile() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-CorruptLayout-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let damagedURL = root.appendingPathComponent("phoneLandscape.json")
        try Data("{\"schemaVersion\":999,\"future\":true}".utf8).write(to: damagedURL)

        let store = IOSControlLayoutStore(
            gameID: UUID(),
            profile: .pokemonZ,
            variant: .phoneLandscape,
            rootURL: root
        )
        XCTAssertNotNil(store.lastErrorMessage)
        XCTAssertFalse(store.layout.elements.isEmpty)
        try store.save(store.layout)

        let preserved = try fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("phoneLandscape.invalid-") }
        XCTAssertEqual(preserved.count, 1)
        XCTAssertTrue(fileManager.fileExists(atPath: damagedURL.path))
    }

    @MainActor
    func testSchemaOneControlLayoutRepairsDuplicateMovementAndKeepsBackup() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-ControlLayoutMigration-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        var legacy = IOSControlLayout.preset(for: .pokemonAnil, variant: .phoneLandscape)
        legacy.schemaVersion = 1
        legacy.elements.append(IOSControlElement(
            kind: .joystick,
            label: "Joystick duplicado",
            center: .init(x: 0.4, y: 0.6),
            size: 96
        ))
        legacy.elements.append(IOSControlElement(
            kind: .directionalPad,
            label: "Cruceta duplicada",
            center: .init(x: 0.3, y: 0.7),
            size: 110
        ))
        legacy.elements.append(IOSControlElement(
            kind: .button,
            label: "Personalizado",
            key: .f2,
            center: .init(x: 0.5, y: 0.5),
            size: 58
        ))
        let sourceData = try JSONEncoder().encode(legacy)
        let sourceURL = root.appendingPathComponent("phoneLandscape.json")
        try sourceData.write(to: sourceURL)

        let store = IOSControlLayoutStore(
            gameID: UUID(),
            profile: .pokemonAnil,
            variant: .phoneLandscape,
            rootURL: root
        )

        XCTAssertEqual(store.layout.schemaVersion, IOSControlLayout.currentSchemaVersion)
        XCTAssertEqual(store.layout.movementMode, .joystick)
        XCTAssertEqual(store.layout.elements.count(where: { $0.kind == .joystick }), 1)
        XCTAssertEqual(store.layout.elements.count(where: { $0.kind == .directionalPad }), 0)
        XCTAssertEqual(store.layout.elements.first(where: { $0.label == "Personalizado" })?.key, .f2)
        XCTAssertNotNil(store.lastErrorMessage)
        XCTAssertEqual(
            try Data(contentsOf: root.appendingPathComponent("phoneLandscape.v1-backup.json")),
            sourceData
        )
    }

    @MainActor
    func testMovementModeReconciliationPreservesExistingControlIdentity() {
        var layout = IOSControlLayout.preset(for: .pokemonZ, variant: .phoneLandscape)
        let padID = layout.elements.first(where: { $0.kind == .directionalPad })?.id
        XCTAssertNotNil(padID)

        layout.setMovementMode(.joystick)
        XCTAssertEqual(layout.visibleElements.count(where: { $0.kind == .joystick }), 1)
        XCTAssertEqual(layout.visibleElements.count(where: { $0.kind == .directionalPad }), 0)

        layout.setMovementMode(.both)
        layout.setMovementMode(.directionalPad)
        XCTAssertEqual(layout.elements.count(where: { $0.kind == .joystick }), 1)
        XCTAssertEqual(layout.elements.count(where: { $0.kind == .directionalPad }), 1)
        XCTAssertEqual(
            layout.visibleElements.first(where: { $0.kind == .directionalPad })?.id,
            padID
        )
    }

    func testStorageCoordinatorSkipsRepeatedDirectoryAndIdenticalWrite() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-IdempotentStorage-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appendingPathComponent("settings.json")
        let payload = Data("{\"enabled\":true}".utf8)

        XCTAssertTrue(try IOSStorageCoordinator.ensureDirectory(at: root))
        XCTAssertFalse(try IOSStorageCoordinator.ensureDirectory(at: root))
        XCTAssertTrue(try IOSStorageCoordinator.writeIfChanged(payload, to: fileURL))
        let firstAttributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        XCTAssertFalse(try IOSStorageCoordinator.writeIfChanged(payload, to: fileURL))
        let secondAttributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        XCTAssertEqual(
            firstAttributes[.modificationDate] as? Date,
            secondAttributes[.modificationDate] as? Date
        )
    }

    func testNativeRuntimeDiagnosticLogKeepsOnlyCurrentAndPreviousSession()
        throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-NativeLogRotation-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        let current = root.appendingPathComponent(
            IOSRuntimeDiagnosticLogStore.currentFilename
        )
        let previous = root.appendingPathComponent(
            IOSRuntimeDiagnosticLogStore.previousFilename
        )
        try Data("sesion-anterior".utf8).write(to: current)
        try Data("sesion-muy-antigua".utf8).write(to: previous)

        let first = try IOSRuntimeDiagnosticLogStore.rotateAndPrepare(
            in: root,
            fileManager: fileManager
        )

        XCTAssertEqual(first.current, current)
        XCTAssertEqual(first.previous, previous)
        XCTAssertEqual(try Data(contentsOf: current), Data())
        XCTAssertEqual(
            try Data(contentsOf: previous),
            Data("sesion-anterior".utf8)
        )

        try Data("sesion-nueva".utf8).write(to: current)
        _ = try IOSRuntimeDiagnosticLogStore.rotateAndPrepare(
            in: root,
            fileManager: fileManager
        )

        XCTAssertEqual(try Data(contentsOf: current), Data())
        XCTAssertEqual(
            try Data(contentsOf: previous),
            Data("sesion-nueva".utf8)
        )
        XCTAssertEqual(
            try fileManager.contentsOfDirectory(atPath: root.path).sorted(),
            [
                IOSRuntimeDiagnosticLogStore.currentFilename,
                IOSRuntimeDiagnosticLogStore.previousFilename,
            ].sorted()
        )
    }

    @MainActor
    func testRefreshingEmptyLibraryDoesNotCreateImportedGamesDirectory() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-MissingLibrary-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let library = IOSImportedGameLibrary(importedGamesRootURL: root, environment: [:])

        await library.refresh()

        XCTAssertTrue(library.games.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    @MainActor
    func testCorruptImportedGameManifestIsReportedAndPreservedByteForByte() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-CorruptLibraryManifest-\(UUID().uuidString)",
            isDirectory: true
        )
        let manifestURL = root.appendingPathComponent(".rpgmr-library.json")
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let originalData = Data("{\"schemaVersion\":1,\"entries\":[".utf8)
        try originalData.write(to: manifestURL)

        let library = IOSImportedGameLibrary(importedGamesRootURL: root, environment: [:])
        XCTAssertTrue(library.games.isEmpty)
        XCTAssertNotNil(library.lastErrorMessage)

        await library.refresh()

        XCTAssertTrue(library.games.isEmpty)
        XCTAssertNotNil(library.lastErrorMessage)
        XCTAssertEqual(try Data(contentsOf: manifestURL), originalData)
    }

    @MainActor
    func testFutureImportedGameManifestKeepsSafeCachedIDAndIsNotRewritten() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-FutureLibraryManifest-\(UUID().uuidString)",
            isDirectory: true
        )
        let manifestURL = root.appendingPathComponent(".rpgmr-library.json")
        let cachedID = UUID()
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let originalData = try makeImportedGameManifestData(
            schemaVersion: 3,
            entries: [
                importedGameManifestEntry(id: cachedID, folderName: "Pokemon Z V2.18")
            ]
        )
        try originalData.write(to: manifestURL)

        let library = IOSImportedGameLibrary(importedGamesRootURL: root, environment: [:])
        XCTAssertEqual(library.games.map(\.id), [cachedID])
        XCTAssertNotNil(library.lastErrorMessage)

        await library.refresh()

        XCTAssertEqual(library.games.map(\.id), [cachedID])
        XCTAssertNotNil(library.lastErrorMessage)
        XCTAssertEqual(try Data(contentsOf: manifestURL), originalData)
    }

    @MainActor
    func testDuplicateFolderNamesInvalidateManifestWithoutRegeneratingIDs() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-DuplicateLibraryManifest-\(UUID().uuidString)",
            isDirectory: true
        )
        let manifestURL = root.appendingPathComponent(".rpgmr-library.json")
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let originalData = try makeImportedGameManifestData(
            schemaVersion: 1,
            entries: [
                importedGameManifestEntry(id: UUID(), folderName: "Pokemon Z V2.18"),
                importedGameManifestEntry(id: UUID(), folderName: "Pokemon Z V2.18"),
            ]
        )
        try originalData.write(to: manifestURL)

        let defaults = UserDefaults.standard
        let previousDeveloperMode = defaults.object(forKey: FGplayDeveloperMode.storageKey)
        defaults.set(false, forKey: FGplayDeveloperMode.storageKey)
        defer { defaults.set(previousDeveloperMode, forKey: FGplayDeveloperMode.storageKey) }

        let library = IOSImportedGameLibrary(importedGamesRootURL: root, environment: [:])
        XCTAssertTrue(library.games.isEmpty)
        // Players get the plain sentence; the field name is a developer detail.
        XCTAssertTrue(library.lastErrorMessage?.contains("índice de juegos no es válido") == true)
        XCTAssertFalse(library.lastErrorMessage?.contains("folderName") == true)

        defaults.set(true, forKey: FGplayDeveloperMode.storageKey)
        await library.refresh()

        XCTAssertTrue(library.games.isEmpty)
        XCTAssertTrue(library.lastErrorMessage?.contains("folderName duplicado") == true)
        XCTAssertEqual(try Data(contentsOf: manifestURL), originalData)
    }

    func testArtworkCacheCoalescesConcurrentConsumers() async throws {
        let gate = IOSArtworkDecodeGate()
        let cache = IOSGameArtworkCache(
            maximumConcurrentDecodes: 2,
            decodeOperation: gate.decode
        )
        let url = URL(fileURLWithPath: "/tmp/rpgmr-artwork-coalescing.png")

        let first = Task { await cache.image(at: url, maximumPixelSize: 640) }
        let second = Task { await cache.image(at: url, maximumPixelSize: 640) }
        XCTAssertTrue(gate.waitUntilStarted(1), "The first decode did not start")

        for _ in 0..<500 {
            if await cache.consumerCountForTesting(at: url, maximumPixelSize: 640) == 2 {
                break
            }
            await Task.yield()
        }
        let coalescedConsumerCount = await cache.consumerCountForTesting(
            at: url,
            maximumPixelSize: 640
        )
        XCTAssertEqual(coalescedConsumerCount, 2)
        XCTAssertEqual(gate.startedCount, 1)

        gate.release(1)
        let firstImage = await first.value
        let secondImage = await second.value

        XCTAssertNotNil(firstImage)
        XCTAssertNotNil(secondImage)
        XCTAssertEqual(gate.startedCount, 1)
        let cachedAfterCoalescing = await cache.cachedImageCountForTesting()
        XCTAssertEqual(cachedAfterCoalescing, 1)
    }

    func testArtworkCacheOldCompletionCannotRemoveNewGenerationRequest() async throws {
        let gate = IOSArtworkDecodeGate()
        let cache = IOSGameArtworkCache(
            maximumConcurrentDecodes: 2,
            decodeOperation: gate.decode
        )
        let url = URL(fileURLWithPath: "/tmp/rpgmr-artwork-generation.png")

        let oldRequest = Task { await cache.image(at: url, maximumPixelSize: 640) }
        XCTAssertTrue(gate.waitUntilStarted(1), "The old decode did not start")
        let reachedIdleWithinBudget = await cache.suspendForGameplay(
            maximumWait: .milliseconds(20)
        )
        XCTAssertFalse(reachedIdleWithinBudget)
        let activeDecodeCount = await cache.activeDecodeCountForTesting()
        XCTAssertEqual(activeDecodeCount, 1)
        gate.release(1)
        let oldImage = await oldRequest.value
        XCTAssertNil(oldImage)
        await cache.removeAll()
        let activeAfterPurge = await cache.activeDecodeCountForTesting()
        XCTAssertEqual(activeAfterPurge, 0)

        let newRequest = Task { await cache.image(at: url, maximumPixelSize: 640) }
        XCTAssertTrue(gate.waitUntilStarted(2), "The new decode did not start")

        let coalescedRequest = Task { await cache.image(at: url, maximumPixelSize: 640) }
        for _ in 0..<500 {
            let consumers = await cache.consumerCountForTesting(
                at: url,
                maximumPixelSize: 640
            )
            if consumers == 2 || gate.startedCount > 2 {
                break
            }
            await Task.yield()
        }

        let consumersBeforeRelease = await cache.consumerCountForTesting(
            at: url,
            maximumPixelSize: 640
        )
        let decodesBeforeRelease = gate.startedCount
        gate.release(2)
        gate.release(3)

        XCTAssertEqual(consumersBeforeRelease, 2)
        XCTAssertEqual(decodesBeforeRelease, 2)
        let newImage = await newRequest.value
        let coalescedImage = await coalescedRequest.value
        XCTAssertNotNil(newImage)
        XCTAssertNotNil(coalescedImage)
        XCTAssertEqual(gate.startedCount, 2)
        let cachedAfterGenerationChange = await cache.cachedImageCountForTesting()
        XCTAssertEqual(cachedAfterGenerationChange, 1)
    }

    func testArtworkCacheCancelledSuspendWaitsForPurgeBeforeRetryingCover() async throws {
        let gate = IOSArtworkDecodeGate()
        let cache = IOSGameArtworkCache(
            maximumConcurrentDecodes: 1,
            decodeOperation: gate.decode
        )
        let url = URL(fileURLWithPath: "/tmp/rpgmr-artwork-cancelled-suspend.png")

        let oldRequest = Task { await cache.image(at: url, maximumPixelSize: 640) }
        XCTAssertTrue(gate.waitUntilStarted(1), "The decode did not start")

        let suspension = Task {
            await cache.suspendForGameplay(maximumWait: .seconds(1))
        }
        for _ in 0..<500 {
            if await cache.isPurgingForTesting() { break }
            await Task.yield()
        }
        let isPurging = await cache.isPurgingForTesting()
        XCTAssertTrue(isPurging)

        suspension.cancel()
        let suspensionResult = await suspension.value
        XCTAssertFalse(suspensionResult)
        let imageDuringPurge = await cache.image(at: url, maximumPixelSize: 640)
        XCTAssertNil(
            imageDuringPurge,
            "A request made while the cancelled launch is still purging must not become stable."
        )

        let readiness = Task { await cache.waitUntilReady() }
        gate.release(1)
        let oldImage = await oldRequest.value
        XCTAssertNil(oldImage)
        await readiness.value
        let isPurgingAfterWait = await cache.isPurgingForTesting()
        XCTAssertFalse(isPurgingAfterWait)

        let retriedRequest = Task { await cache.image(at: url, maximumPixelSize: 640) }
        XCTAssertTrue(gate.waitUntilStarted(2), "The cover was not retried after purge completion")
        gate.release(2)
        let retriedImage = await retriedRequest.value
        XCTAssertNotNil(retriedImage)
    }

    func testArtworkCacheReconfigurationWaitsForOldLimiterWithoutDroppingCover() async {
        let gate = IOSArtworkDecodeGate()
        let cache = IOSGameArtworkCache(
            maximumConcurrentDecodes: 2,
            decodeOperation: gate.decode
        )
        let firstURL = URL(fileURLWithPath: "/tmp/rpgmr-artwork-reconfigure-a.png")
        let secondURL = URL(fileURLWithPath: "/tmp/rpgmr-artwork-reconfigure-b.png")

        let first = Task { await cache.image(at: firstURL, maximumPixelSize: 640) }
        XCTAssertTrue(gate.waitUntilStarted(1))
        await cache.configure(
            maximumConcurrentDecodes: 1,
            maximumCount: 8,
            maximumCost: 12 * 1_024 * 1_024
        )
        let second = Task { await cache.image(at: secondURL, maximumPixelSize: 640) }
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(gate.startedCount, 1, "No new decode may enter the retiring limiter")

        gate.release(1)
        let firstImage = await first.value
        XCTAssertNotNil(firstImage)
        XCTAssertTrue(gate.waitUntilStarted(2))
        gate.release(2)
        let secondImage = await second.value
        XCTAssertNotNil(secondImage)
        let cachedImageCount = await cache.cachedImageCountForTesting()
        XCTAssertEqual(cachedImageCount, 2)
        XCTAssertEqual(IOSPerformanceTrace.totalActiveWork(), 0)
    }

    func testArtworkCacheDownsamples8KAndRejectsCorruptOrMissingFixtures() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-8KArtworkFixture-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let oversizedURL = root.appendingPathComponent("oversized-8k.png")
        let corruptURL = root.appendingPathComponent("corrupt.png")
        let missingURL = root.appendingPathComponent("missing.png")
        try writeArtworkPNG(
            to: oversizedURL,
            width: 8_192,
            height: 8_192,
            primary: (22, 92, 148),
            secondary: (242, 184, 48)
        )
        try Data("not an image".utf8).write(to: corruptURL)
        let cache = IOSGameArtworkCache(
            maximumConcurrentDecodes: 1,
            maximumCount: 8,
            maximumCost: 12 * 1_024 * 1_024
        )

        let downsampled = await cache.image(at: oversizedURL, maximumPixelSize: 384)
        XCTAssertNotNil(downsampled)
        XCTAssertLessThanOrEqual(downsampled?.width ?? Int.max, 384)
        XCTAssertLessThanOrEqual(downsampled?.height ?? Int.max, 384)
        let corrupt = await cache.image(at: corruptURL, maximumPixelSize: 384)
        let missing = await cache.image(at: missingURL, maximumPixelSize: 384)
        XCTAssertNil(corrupt)
        XCTAssertNil(missing)
        await cache.removeAll()
        XCTAssertEqual(IOSPerformanceTrace.totalActiveWork(), 0)
    }

    func testArtworkCacheCancelsDecodeAfterLastConsumerLeaves() async throws {
        let gate = IOSArtworkDecodeGate()
        let cache = IOSGameArtworkCache(
            maximumConcurrentDecodes: 1,
            decodeOperation: gate.decode
        )
        let url = URL(fileURLWithPath: "/tmp/rpgmr-artwork-cancellation.png")

        let abandonedRequest = Task { await cache.image(at: url, maximumPixelSize: 640) }
        XCTAssertTrue(gate.waitUntilStarted(1), "The abandoned decode did not start")
        abandonedRequest.cancel()
        // Release immediately: completion may beat the asynchronous onCancel
        // actor hop, but the synchronous Task.isCancelled check must still
        // prevent this decoded image from entering the cache.
        gate.release(1)
        let abandonedImage = await abandonedRequest.value
        XCTAssertNil(abandonedImage)
        let cachedAfterCancellation = await cache.cachedImageCountForTesting()
        XCTAssertEqual(cachedAfterCancellation, 0)

        for _ in 0..<500 {
            if await cache.consumerCountForTesting(at: url, maximumPixelSize: 640) == 0 {
                break
            }
            await Task.yield()
        }
        let consumersAfterCancellation = await cache.consumerCountForTesting(
            at: url,
            maximumPixelSize: 640
        )
        XCTAssertEqual(consumersAfterCancellation, 0)

        let replacementRequest = Task { await cache.image(at: url, maximumPixelSize: 640) }
        XCTAssertTrue(gate.waitUntilStarted(2), "The replacement decode did not start")
        gate.release(2)

        let replacementImage = await replacementRequest.value
        XCTAssertNotNil(replacementImage)
        XCTAssertEqual(gate.startedCount, 2)
        let cachedAfterReplacement = await cache.cachedImageCountForTesting()
        XCTAssertEqual(cachedAfterReplacement, 1)
    }

    @MainActor
    func testAutomationFixtureRemainsDistinctFromMatchingImportedGame() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-DuplicateAutomationFixture-\(UUID().uuidString)",
            isDirectory: true
        )
        let gameURL = root.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }

        for relativePath in [
            "Data/Scripts.rxdata",
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png",
            "Audio/BGM/Intro.ogg",
        ] {
            let fileURL = gameURL.appendingPathComponent(relativePath)
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data("fixture".utf8).write(to: fileURL)
        }

        let library = IOSImportedGameLibrary(
            importedGamesRootURL: root,
            environment: [
                IOSImportedGameLibrary.fixtureGamePathEnvironmentKey: gameURL.path,
                IOSImportedGameLibrary.fixtureProfileEnvironmentKey:
                    CertifiedXPGameProfile.pokemonZ.rawValue,
            ]
        )
        await library.refresh()

        XCTAssertEqual(library.games.count, 2)
        XCTAssertEqual(library.games.filter(\.isAutomationFixture).count, 1)
        XCTAssertEqual(library.games.filter { !$0.isAutomationFixture }.count, 1)
        XCTAssertEqual(Set(library.games.map(\.rootURL)), [gameURL.standardizedFileURL])
    }

    @MainActor
    func testAutomationFixtureAutoLaunchCanBeDisabledOnlyByExplicitHarnessFlag() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-FixtureAutoLaunch-\(UUID().uuidString)",
            isDirectory: true
        )
        let fixturePath = root.appendingPathComponent(
            "Fixture",
            isDirectory: true
        ).path

        let defaultLibrary = IOSImportedGameLibrary(
            importedGamesRootURL: root,
            environment: [
                IOSImportedGameLibrary.fixtureGamePathEnvironmentKey:
                    fixturePath,
            ]
        )
        XCTAssertTrue(defaultLibrary.shouldAutoLaunchRuntimeFixture)

        let explicitlyManualLibrary = IOSImportedGameLibrary(
            importedGamesRootURL: root,
            environment: [
                IOSImportedGameLibrary.fixtureGamePathEnvironmentKey:
                    fixturePath,
                IOSImportedGameLibrary.fixtureAutoLaunchEnvironmentKey: "0",
            ]
        )
#if DEBUG
        XCTAssertFalse(explicitlyManualLibrary.shouldAutoLaunchRuntimeFixture)
#else
        XCTAssertTrue(explicitlyManualLibrary.shouldAutoLaunchRuntimeFixture)
#endif

        let explicitlyAutomaticLibrary = IOSImportedGameLibrary(
            importedGamesRootURL: root,
            environment: [
                IOSImportedGameLibrary.fixtureGamePathEnvironmentKey:
                    fixturePath,
                IOSImportedGameLibrary.fixtureAutoLaunchEnvironmentKey: "1",
            ]
        )
        XCTAssertTrue(explicitlyAutomaticLibrary.shouldAutoLaunchRuntimeFixture)
    }

    @MainActor
    func testImportedGameLibraryImportsReadOnlyCertifiedFolder() async throws {
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-LibraryImport-\(UUID().uuidString)",
            isDirectory: true
        )
        let sourceURL = temporaryRoot.appendingPathComponent(
            "Pokemon Z V2.18",
            isDirectory: true
        )
        let libraryURL = temporaryRoot.appendingPathComponent("Library", isDirectory: true)
        defer {
            try? fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o755)],
                ofItemAtPath: sourceURL.path
            )
            try? fileManager.removeItem(at: temporaryRoot)
        }

        let requiredFiles = [
            "Data/Scripts.rxdata",
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png",
            "Audio/BGM/Intro.ogg",
        ]
        for relativePath in requiredFiles {
            let fileURL = sourceURL.appendingPathComponent(relativePath)
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data("fixture".utf8).write(to: fileURL)
        }
        try fileManager.setAttributes(
            [.posixPermissions: NSNumber(value: 0o555)],
            ofItemAtPath: sourceURL.path
        )

        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            environment: [:]
        )
        let importedGame = try await library.importGame(from: sourceURL)

        XCTAssertEqual(importedGame.profile, .pokemonZ)
        XCTAssertEqual(library.games.map(\.profile), [.pokemonZ])
        XCTAssertTrue(fileManager.fileExists(
            atPath: importedGame.rootURL.appendingPathComponent("Data/Scripts.rxdata").path
        ))
        let hiddenImports = try fileManager.contentsOfDirectory(
            at: libraryURL,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".import-") }
        XCTAssertTrue(hiddenImports.isEmpty)

        let relaunchedLibrary = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            environment: [:]
        )
        XCTAssertEqual(relaunchedLibrary.games.first?.id, importedGame.id)
        XCTAssertEqual(relaunchedLibrary.games.first?.title, importedGame.title)
    }

    @MainActor
    func testUnknownXPImportRefreshPreservesGenericRecipeUUIDAndOriginalAssets() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-UnknownXP-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Unrecognized XP Project")
        let libraryRoot = root.appendingPathComponent("ImportedGames")
        let files: [String: Data] = [
            "Game.ini": Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=Unrecognized XP Project\n".utf8),
            "Data/Scripts.rxdata": Data(),
            "preload.rb": Data("# synthetic source sentinel; never evaluated\n".utf8),
            "Graphics/source-sentinel.txt": Data("original asset".utf8),
        ]
        for (relative, bytes) in files {
            let target = source.appendingPathComponent(relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: target)
        }
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryRoot,
            artworkStorageRootURL: root.appendingPathComponent("Artwork"),
            environment: [:],
            gameStorageDocumentsURL: root.appendingPathComponent("Documents"),
            gameStorageApplicationSupportURL: root.appendingPathComponent("Support")
        )
        let imported = try await library.importGame(from: source)
        XCTAssertNil(imported.profile.knownProfile)
        XCTAssertTrue(imported.profile.isGeneric)
        XCTAssertNil(imported.profile.saveCompatibilityIdentifier)
        XCTAssertFalse(imported.profile.displayName.lowercased().contains("certific"))
        let preparation = try XCTUnwrap(imported.preparationRecord)
        let identity = try GameContentIdentity.compute(engine: .rgssXP, rootURL: source)
        XCTAssertTrue(preparation.isApplicable(to: imported.profile, identity: identity))
        await library.refresh()
        XCTAssertEqual(library.games.first?.id, imported.id)
        XCTAssertEqual(library.games.first?.profile, imported.profile)
        XCTAssertNil(library.games.first?.profile.saveCompatibilityIdentifier)
        XCTAssertEqual(library.games.first?.preparationRecord, preparation)

        let reloaded = IOSImportedGameLibrary(
            importedGamesRootURL: libraryRoot,
            artworkStorageRootURL: root.appendingPathComponent("Artwork"),
            environment: [:],
            gameStorageDocumentsURL: root.appendingPathComponent("Documents"),
            gameStorageApplicationSupportURL: root.appendingPathComponent("Support")
        )
        await reloaded.refresh()
        XCTAssertEqual(reloaded.games.count, 1)
        XCTAssertEqual(reloaded.games.first?.id, imported.id)
        XCTAssertEqual(reloaded.games.first?.profile, imported.profile)
        XCTAssertNil(reloaded.games.first?.profile.saveCompatibilityIdentifier)
        XCTAssertEqual(reloaded.games.first?.preparationRecord, preparation)
        for (relative, bytes) in files {
            XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent(relative)), bytes, relative)
            XCTAssertEqual(try Data(contentsOf: imported.rootURL.appendingPathComponent(relative)), bytes, relative)
        }
        XCTAssertFalse(fm.fileExists(atPath: imported.rootURL.appendingPathComponent(".certified-profile").path))
    }

    @MainActor
    func testRecipeRedetectionPreservesHistoricalReceiptUUIDAndCanonicalSave() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-HistoricalRecipe-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Unknown XP Project")
        let libraryRoot = root.appendingPathComponent("ImportedGames")
        let documents = root.appendingPathComponent("Documents")
        let support = root.appendingPathComponent("Support")
        let files: [String: Data] = [
            "Game.ini": Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=Unknown XP Project\n".utf8),
            "Data/Scripts.rxdata": Data(),
            "Graphics/source-sentinel.txt": Data("synthetic asset, never executed".utf8),
        ]
        for (relative, bytes) in files {
            let target = source.appendingPathComponent(relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: target)
        }
        func makeLibrary() -> IOSImportedGameLibrary {
            IOSImportedGameLibrary(
                importedGamesRootURL: libraryRoot,
                artworkStorageRootURL: root.appendingPathComponent("Artwork"),
                environment: [:],
                gameStorageDocumentsURL: documents,
                gameStorageApplicationSupportURL: support
            )
        }
        let library = makeLibrary()
        let imported = try await library.importGame(from: source)
        XCTAssertEqual(imported.profile, GameRuntimeRecipe(genericXP: .ruby18))
        let originalReceipt = try XCTUnwrap(imported.preparationRecord)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let originalReceiptBytes = try encoder.encode(originalReceipt)
        let originalIdentity = try GameContentIdentity.compute(engine: .rgssXP, rootURL: imported.rootURL)
        XCTAssertTrue(originalReceipt.isApplicable(to: imported.profile, identity: originalIdentity))
        let originalRoots = try IOSGameStorageCoordinator.prepare(
            gameID: imported.id, profile: imported.profile,
            documentsURL: documents, applicationSupportURL: support
        )
        try fm.createDirectory(at: originalRoots.userDataURL, withIntermediateDirectories: true)
        let saveBytes = Data("UUID-owned canonical save sentinel; never evaluated".utf8)
        let saveURL = originalRoots.userDataURL.appendingPathComponent("Save01.rxdata")
        try saveBytes.write(to: saveURL)

        // Change only the imported copy. The detector must choose Ruby 1.9,
        // while the receipt remains the historical evidence of import 1.8.
        let hintURL = imported.rootURL.appendingPathComponent("Ruby Library 1.9.3")
        try fm.createDirectory(at: hintURL, withIntermediateDirectories: true)
        let hintBytes = Data("synthetic Ruby library metadata; never executed".utf8)
        try hintBytes.write(to: hintURL.appendingPathComponent("sentinel.txt"))
        let currentIdentity = try GameContentIdentity.compute(engine: .rgssXP, rootURL: imported.rootURL)
        XCTAssertNotEqual(currentIdentity, originalIdentity)
        await library.refresh()
        XCTAssertTrue(library.scanIssues.isEmpty)
        let redetected = try XCTUnwrap(library.games.first)
        XCTAssertEqual(redetected.profile, GameRuntimeRecipe(genericXP: .ruby19))
        XCTAssertEqual(redetected.id, imported.id)
        XCTAssertEqual(redetected.preparationRecord, originalReceipt)

        // Reconstruct from the durable manifest, not the prior model's cache.
        let relaunched = makeLibrary()
        await relaunched.refresh()
        XCTAssertEqual(relaunched.games.count, 1)
        XCTAssertTrue(relaunched.scanIssues.isEmpty)
        let restored = try XCTUnwrap(relaunched.games.first)
        XCTAssertEqual(restored.id, imported.id)
        XCTAssertEqual(restored.rootURL, imported.rootURL)
        XCTAssertEqual(restored.profile, GameRuntimeRecipe(genericXP: .ruby19))
        XCTAssertNil(restored.profile.saveCompatibilityIdentifier)
        let restoredReceipt = try XCTUnwrap(restored.preparationRecord)
        XCTAssertEqual(try encoder.encode(restoredReceipt), originalReceiptBytes)
        XCTAssertFalse(restoredReceipt.isApplicable(to: restored.profile, identity: currentIdentity))
        let restoredRoots = try IOSGameStorageCoordinator.prepare(
            gameID: restored.id, profile: restored.profile,
            documentsURL: documents, applicationSupportURL: support
        )
        XCTAssertEqual(restoredRoots, originalRoots, "Redetection must not change UUID-owned save/runtime/backup namespaces")
        XCTAssertEqual(try Data(contentsOf: saveURL), saveBytes)
        for (relative, bytes) in files {
            XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent(relative)), bytes, relative)
            XCTAssertEqual(try Data(contentsOf: imported.rootURL.appendingPathComponent(relative)), bytes, relative)
        }
        XCTAssertFalse(fm.fileExists(atPath: source.appendingPathComponent("Ruby Library 1.9.3").path))
        XCTAssertEqual(try Data(contentsOf: hintURL.appendingPathComponent("sentinel.txt")), hintBytes)
    }

    @MainActor
    func testAmbiguousRefreshPreservesDurableUUIDAndCanonicalSaveUntilProjectIsRepaired() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-AmbiguousRefreshIdentity-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Unknown XP Project")
        let libraryRoot = root.appendingPathComponent("ImportedGames")
        let documents = root.appendingPathComponent("Documents")
        let support = root.appendingPathComponent("Support")
        let originalINI = Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=Unknown XP Project\n".utf8)
        let files: [String: Data] = [
            "Game.ini": originalINI,
            "Data/Scripts.rxdata": Data(),
            "Graphics/Titles/custom_background.png": Data("synthetic background".utf8),
            "Graphics/Titles/custom_pokelogo.png": Data("synthetic logo".utf8),
            "Graphics/Titles/pokestart.png": Data("synthetic title".utf8),
            "Audio/BGM/Titulo.ogg": Data("synthetic audio".utf8),
        ]
        for (relative, bytes) in files {
            let target = source.appendingPathComponent(relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: target)
        }
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryRoot,
            artworkStorageRootURL: root.appendingPathComponent("Artwork"),
            environment: [:],
            gameStorageDocumentsURL: documents,
            gameStorageApplicationSupportURL: support
        )
        let imported = try await library.importGame(from: source)
        XCTAssertTrue(imported.profile.isGeneric)
        let originalRoots = try IOSGameStorageCoordinator.prepare(
            gameID: imported.id, profile: imported.profile,
            documentsURL: documents, applicationSupportURL: support
        )
        try fm.createDirectory(at: originalRoots.userDataURL, withIntermediateDirectories: true)
        let saveBytes = Data("canonical UUID-owned save sentinel; never evaluated".utf8)
        let saveURL = originalRoots.userDataURL.appendingPathComponent("Save01.rxdata")
        try saveBytes.write(to: saveURL)
        let changedINI = Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=Pokemon Z Pokemon Opalo\n".utf8)
        try changedINI.write(to: imported.rootURL.appendingPathComponent("Game.ini"), options: .atomic)

        let ambiguous = try EngineDetector.detectGame(at: imported.rootURL)
        XCTAssertTrue(CertifiedXPGameProfile.pokemonZ.matches(detected: ambiguous, rootURL: imported.rootURL))
        XCTAssertTrue(CertifiedXPGameProfile.pokemonOpalo.matches(detected: ambiguous, rootURL: imported.rootURL))
        // A folder that resembles several known games is prepared from its own
        // content instead of being refused: it stays playable under its UUID.
        let ambiguousRecipe = try GamePreparationResolver.resolve(detected: ambiguous, rootURL: imported.rootURL)
        XCTAssertTrue(ambiguousRecipe.isGeneric)
        await library.refresh()
        XCTAssertEqual(library.games.map(\.id), [imported.id])
        XCTAssertEqual(library.games.first?.profile.isGeneric, true)
        XCTAssertTrue(library.scanIssues.isEmpty)
        let manifestData = try Data(contentsOf: libraryRoot.appendingPathComponent(".rpgmr-library.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        let entries = try XCTUnwrap(manifest["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 1, "The durable owner is retained")
        XCTAssertEqual((entries.first?["id"] as? String)?.lowercased(), imported.id.uuidString.lowercased())
        XCTAssertEqual(try Data(contentsOf: saveURL), saveBytes)

        // Repair before constructing a new model: recovering identity must use
        // durable state, not an in-memory fallback from the previous model.
        try originalINI.write(to: imported.rootURL.appendingPathComponent("Game.ini"), options: .atomic)
        let relaunched = IOSImportedGameLibrary(
            importedGamesRootURL: libraryRoot,
            artworkStorageRootURL: root.appendingPathComponent("Artwork"),
            environment: [:],
            gameStorageDocumentsURL: documents,
            gameStorageApplicationSupportURL: support
        )
        await relaunched.refresh()
        XCTAssertEqual(relaunched.games.count, 1)
        let repaired = try XCTUnwrap(relaunched.games.first)
        XCTAssertEqual(repaired.id, imported.id)
        XCTAssertEqual(repaired.profile, imported.profile)
        XCTAssertTrue(relaunched.scanIssues.isEmpty)
        let repairedRoots = try IOSGameStorageCoordinator.prepare(
            gameID: repaired.id, profile: repaired.profile,
            documentsURL: documents, applicationSupportURL: support
        )
        XCTAssertEqual(repairedRoots.userDataURL, originalRoots.userDataURL)
        XCTAssertEqual(try Data(contentsOf: repairedRoots.userDataURL.appendingPathComponent("Save01.rxdata")), saveBytes)
        for (relative, bytes) in files {
            XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent(relative)), bytes, relative)
        }
    }

    func testUnknownXPPreparationUsesActualBundledRubyHintsWithoutInventingUnsupportedVersions() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-ActualRubyRecipeHints-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let cases: [(name: String, directory: Bool, bundled: String?, recommendation: RGSSRubyVersion?, recipe: RGSSRubyVersion)] = [
            ("Ruby Library 1.9.1", true, "1.9.1", .ruby19, .ruby19),
            ("msvcrt-ruby191.dll", false, "1.9.1", .ruby19, .ruby19),
            ("Ruby Library 1.8.7", true, "1.8.7", .ruby18, .ruby18),
            ("msvcrt-ruby187.dll", false, "1.8.7", .ruby18, .ruby18),
            ("Ruby Library 1.7.3", true, "1.7.3", nil, .ruby18),
            ("msvcrt-ruby173.dll", false, nil, nil, .ruby18),
            ("Ruby Library 3.3.0", true, "3.3.0", .ruby30, .ruby30),
            ("x64-msvcrt-ruby310.dll", false, "3.1", .ruby30, .ruby30),
        ]
        for (index, fixture) in cases.enumerated() {
            let project = root.appendingPathComponent("Unknown XP \(index)")
            try fm.createDirectory(at: project.appendingPathComponent("Data"), withIntermediateDirectories: true)
            try Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=Unknown XP Project\n".utf8)
                .write(to: project.appendingPathComponent("Game.ini"))
            try Data().write(to: project.appendingPathComponent("Data/Scripts.rxdata"))
            let hint = project.appendingPathComponent(fixture.name)
            if fixture.directory {
                try fm.createDirectory(at: hint, withIntermediateDirectories: true)
            } else {
                try Data("synthetic DLL name sentinel; never loaded".utf8).write(to: hint)
            }
            let detected = try EngineDetector.detectGame(at: project)
            XCTAssertEqual(detected.bundledRubyVersion, fixture.bundled, fixture.name)
            XCTAssertEqual(detected.recommendedRubyVersion, fixture.recommendation, fixture.name)
            let recipe = try GamePreparationResolver.resolve(detected: detected, rootURL: project)
            XCTAssertNil(recipe.knownProfile, fixture.name)
            XCTAssertEqual(recipe.rubyVersion, fixture.recipe, fixture.name)
            XCTAssertEqual(recipe, GameRuntimeRecipe(genericXP: fixture.recipe), fixture.name)
            XCTAssertNil(recipe.saveCompatibilityIdentifier, fixture.name)
        }
    }

    func testGenericXPSaveStorageUsesUUIDAndDoesNotConsumeAnotherGamesLegacyRoot() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-GenericSaveIsolation-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let documents = root.appendingPathComponent("Documents")
        let support = root.appendingPathComponent("Support")
        let recipe = GameRuntimeRecipe(genericXP: .ruby18)
        XCTAssertNil(recipe.saveCompatibilityIdentifier)
        let legacy = documents.appendingPathComponent("GameData/\(recipe.rawValue)/UserData")
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        let sentinel = Data("never migrate a shared generic folder".utf8)
        try sentinel.write(to: legacy.appendingPathComponent("Save01.rxdata"))
        let firstID = UUID()
        let secondID = UUID()
        let first = try IOSGameStorageCoordinator.prepare(gameID: firstID, profile: recipe, documentsURL: documents, applicationSupportURL: support)
        let second = try IOSGameStorageCoordinator.prepare(gameID: secondID, profile: recipe, documentsURL: documents, applicationSupportURL: support)
        XCTAssertNotEqual(first.userDataURL, second.userDataURL)
        XCTAssertTrue(first.userDataURL.path.contains(firstID.uuidString.lowercased()))
        XCTAssertTrue(second.userDataURL.path.contains(secondID.uuidString.lowercased()))
        XCTAssertFalse(fm.fileExists(atPath: first.userDataURL.appendingPathComponent("Save01.rxdata").path))
        XCTAssertFalse(fm.fileExists(atPath: second.userDataURL.appendingPathComponent("Save01.rxdata").path))
        XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("Save01.rxdata")), sentinel)
    }

    @MainActor
    func testImportPublishesWhileDedicatedImportSectionSuspendsAutomaticWork() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-HiddenImportPublication-\(UUID().uuidString)",
            isDirectory: true
        )
        let sourceURL = root.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let libraryURL = root.appendingPathComponent("Library", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: sourceURL, scriptsPayload: "hidden-import")

        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            environment: [:]
        )
        library.setActivityPhase(.detailVisible)

        let imported = try await library.importGame(from: sourceURL)

        XCTAssertEqual(library.activityPhase, .detailVisible)
        XCTAssertEqual(library.games.map(\.id), [imported.id])
        XCTAssertEqual(library.games.first?.rootURL, imported.rootURL)
        XCTAssertNil(library.lastErrorMessage)
        XCTAssertEqual(IOSPerformanceTrace.totalActiveWork(), 0)
    }

    @MainActor
    func testNewImportCommitsDefinitiveUUIDBeforePostPublicationRefresh() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-DurableImport-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Pokemon Z V2.18")
        let catalog = root.appendingPathComponent("Library")
        try makeCertifiedPokemonZGame(at: source, scriptsPayload: "durable-uuid")
        let library = IOSImportedGameLibrary(importedGamesRootURL: catalog, environment: [:], refreshCommitDelay: .milliseconds(300))
        library.setActivityPhase(.detailVisible)
        let importing = Task { try await library.importGame(from: source) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !library.isRefreshing {
            guard ContinuousClock.now < deadline else {
                throw NSError(domain: "IOSImportCommitTests", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "No llegó al refresco posterior en cinco segundos."])
            }
            await Task.yield()
        }
        let data = try Data(contentsOf: catalog.appendingPathComponent(".rpgmr-library.json"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try XCTUnwrap(object["entries"] as? [[String: Any]])
        let durableID = try XCTUnwrap(entries.first?["id"] as? String).lowercased()
        let relaunched = IOSImportedGameLibrary(importedGamesRootURL: catalog, environment: [:])
        XCTAssertEqual(relaunched.games.first?.id.uuidString.lowercased(), durableID)
        let imported = try await importing.value
        XCTAssertEqual(imported.id.uuidString.lowercased(), durableID)
        XCTAssertEqual(library.games.map(\.id), [imported.id])
    }

    @MainActor
    func testNewImportPrecommitFailureAndCancellationPreserveQuarantinedPayload() async throws {
        let fm = FileManager.default
        for cancellation in [false, true] {
            let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-ImportQuarantine-\(UUID())")
            defer { try? fm.removeItem(at: root) }
            let source = root.appendingPathComponent("Pokemon Z V2.18")
            let catalog = root.appendingPathComponent("Library")
            try makeCertifiedPokemonZGame(at: source, scriptsPayload: "protected-payload")
            let library = IOSImportedGameLibrary(importedGamesRootURL: catalog, environment: [:])
            library.setActivityPhase(.detailVisible)
            library.importPrecommitTestHook = { _, _ in
                if cancellation { throw CancellationError() }
                throw CocoaError(.fileWriteOutOfSpace)
            }
            do {
                _ = try await library.importGame(from: source)
                XCTFail("Uncommitted imports must not return success")
            } catch let error as IOSImportedGameLibraryError {
                guard case let .importPublicationFailed(recoveryURL, _) = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
                // The internal recovery path is a developer-mode detail.
                XCTAssertFalse(error.message(showingTechnicalDetails: false).contains(recoveryURL.path))
                XCTAssertTrue(error.message(showingTechnicalDetails: true).contains(recoveryURL.path))
                XCTAssertTrue(recoveryURL.lastPathComponent.hasPrefix(".rpgmr-import-recovery-"))
                XCTAssertEqual(try Data(contentsOf: recoveryURL.appendingPathComponent("Data/Scripts.rxdata")), Data("protected-payload".utf8))
            }
            XCTAssertTrue(library.games.isEmpty)
            XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent("Data/Scripts.rxdata")), Data("protected-payload".utf8))
            let visible = try fm.contentsOfDirectory(at: catalog, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            XCTAssertTrue(visible.isEmpty)
            XCTAssertTrue(try fm.contentsOfDirectory(atPath: catalog.path).allSatisfy { !$0.hasPrefix(".import-") })
            XCTAssertTrue(IOSImportedGameLibrary(importedGamesRootURL: catalog, environment: [:]).games.isEmpty)
        }
    }

    @MainActor
    func testNewImportCASFailurePreservesLaterWriterManifest() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-ImportCAS-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Pokemon Z V2.18")
        let catalog = root.appendingPathComponent("Library")
        try makeCertifiedPokemonZGame(at: source, scriptsPayload: "cas-payload")
        let manifestURL = catalog.appendingPathComponent(".rpgmr-library.json")
        let laterWriter = Data("{\"schemaVersion\":2,\"entries\":[],\"writer\":\"later\"}".utf8)
        let library = IOSImportedGameLibrary(importedGamesRootURL: catalog, environment: [:])
        library.setActivityPhase(.detailVisible)
        library.importPrecommitTestHook = { _, _ in try laterWriter.write(to: manifestURL, options: .atomic) }
        do {
            _ = try await library.importGame(from: source)
            XCTFail("A changed manifest must not be overwritten")
        } catch let error as IOSImportedGameLibraryError {
            guard case let .importPublicationFailed(recoveryURL, _) = error else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertTrue(fm.fileExists(atPath: recoveryURL.appendingPathComponent("Data/Scripts.rxdata").path))
        }
        XCTAssertEqual(try Data(contentsOf: manifestURL), laterWriter)
        XCTAssertTrue(library.games.isEmpty)
    }

    @MainActor
    func testNewImportInodeMismatchLeavesReplacementDirectoryUntouched() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-ImportInode-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Pokemon Z V2.18")
        let catalog = root.appendingPathComponent("Library")
        let retained = root.appendingPathComponent("OriginalPublishedPayload")
        try makeCertifiedPokemonZGame(at: source, scriptsPayload: "owned-payload")
        let library = IOSImportedGameLibrary(importedGamesRootURL: catalog, environment: [:])
        library.setActivityPhase(.detailVisible)
        library.importPrecommitTestHook = { published, _ in
            try FileManager.default.moveItem(at: published, to: retained)
            try FileManager.default.createDirectory(at: published, withIntermediateDirectories: true)
            try Data("another-owner".utf8).write(to: published.appendingPathComponent("foreign-file"))
        }
        do {
            _ = try await library.importGame(from: source)
            XCTFail("A replacement directory must not be published or quarantined")
        } catch let error as IOSImportedGameLibraryError {
            guard case let .importPublicationRecoveryFailed(published) = error else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertEqual(try Data(contentsOf: published.appendingPathComponent("foreign-file")), Data("another-owner".utf8))
            XCTAssertFalse(error.message(showingTechnicalDetails: false).contains(published.path))
            XCTAssertTrue(error.message(showingTechnicalDetails: false).contains(published.lastPathComponent))
            XCTAssertTrue(error.message(showingTechnicalDetails: true).contains(published.path))
        }
        XCTAssertEqual(try Data(contentsOf: retained.appendingPathComponent("Data/Scripts.rxdata")), Data("owned-payload".utf8))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: catalog.path).allSatisfy { !$0.hasPrefix(".rpgmr-import-recovery-") })
        XCTAssertTrue(library.games.isEmpty)
    }

    @MainActor
    func testNewImportPostcommitRefreshFailureKeepsDurableUUIDAndPayload() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RPGMR-ImportRefreshFailure-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Pokemon Z V2.18")
        let catalog = root.appendingPathComponent("Library")
        try makeCertifiedPokemonZGame(at: source, scriptsPayload: "committed-payload")
        let library = IOSImportedGameLibrary(importedGamesRootURL: catalog, environment: [:], refreshCommitDelay: .milliseconds(300))
        library.setActivityPhase(.detailVisible)
        let importing = Task { try await library.importGame(from: source) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !library.isRefreshing {
            guard ContinuousClock.now < deadline else {
                throw NSError(domain: "IOSImportCommitTests", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "No llegó al refresco posterior en cinco segundos."])
            }
            await Task.yield()
        }
        let manifestURL = catalog.appendingPathComponent(".rpgmr-library.json")
        let durable = try Data(contentsOf: manifestURL)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: durable) as? [String: Any])
        let entries = try XCTUnwrap(object["entries"] as? [[String: Any]])
        let id = try XCTUnwrap(entries.first?["id"] as? String)
        let laterWriter = Data("later writer invalid manifest".utf8)
        try laterWriter.write(to: manifestURL, options: .atomic)
        do {
            _ = try await importing.value
            XCTFail("A failed visible refresh must not return a fallback success")
        } catch let error as IOSImportedGameLibraryError {
            guard case let .importRefreshFailed(published) = error else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertEqual(try Data(contentsOf: published.appendingPathComponent("Data/Scripts.rxdata")), Data("committed-payload".utf8))
        }
        XCTAssertEqual(try Data(contentsOf: manifestURL), laterWriter)
        // Explicit fixture repair models a later successful refresh. The
        // import itself never rewrites the later writer during error handling.
        try durable.write(to: manifestURL, options: .atomic)
        let relaunched = IOSImportedGameLibrary(importedGamesRootURL: catalog, environment: [:])
        XCTAssertEqual(relaunched.games.first?.id.uuidString.lowercased(), id.lowercased())
    }

    func testGameImportWorkerUsesUtilityQoSForFileProviderCoordination() {
        XCTAssertEqual(
            IOSImportedGameLibrary.gameImportWorkerPriority,
            TaskPriority.utility
        )
    }

    @MainActor
    func testImportDuringRefreshWaitsForPostPublicationRescanAndPreservesID() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-ConcurrentRefreshImport-\(UUID().uuidString)",
            isDirectory: true
        )
        let sourceURL = root.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let libraryURL = root.appendingPathComponent("Library", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: sourceURL, scriptsPayload: "concurrent-import")
        try fileManager.createDirectory(at: libraryURL, withIntermediateDirectories: true)

        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            environment: [:],
            refreshCommitDelay: .seconds(1)
        )
        let firstRefresh = Task { @MainActor in
            await library.refresh()
        }
        while !library.isRefreshing {
            await Task.yield()
        }
        try await Task.sleep(for: .milliseconds(50))

        let imported = try await library.importGame(from: sourceURL)
        await firstRefresh.value

        XCTAssertEqual(library.games.count, 1)
        XCTAssertEqual(library.games.first?.id, imported.id)
        XCTAssertEqual(library.games.first?.rootURL, imported.rootURL)
        let relaunched = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            environment: [:]
        )
        XCTAssertEqual(relaunched.games.first?.id, imported.id)
        XCTAssertEqual(relaunched.games.first?.rootURL, imported.rootURL)
    }

    @MainActor
    func testSuccessfulLaunchHistoryPersistsAcrossLibraryRelaunch() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSLaunchHistory-\(UUID().uuidString)",
            isDirectory: true
        )
        let sourceURL = root.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let libraryURL = root.appendingPathComponent("Library", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: sourceURL, scriptsPayload: "history")
        let library = IOSImportedGameLibrary(importedGamesRootURL: libraryURL, environment: [:])
        let imported = try await library.importGame(from: sourceURL)
        let launchDate = Date(timeIntervalSince1970: 1_800_000_000)

        await library.recordSuccessfulLaunch(gameID: imported.id, at: launchDate)

        XCTAssertEqual(library.games.first?.lastPlayedAt, launchDate)
        XCTAssertNil(library.lastErrorMessage)
        let relaunched = IOSImportedGameLibrary(importedGamesRootURL: libraryURL, environment: [:])
        XCTAssertEqual(relaunched.games.first?.id, imported.id)
        XCTAssertEqual(relaunched.games.first?.lastPlayedAt, launchDate)
    }

    @MainActor
    func testVersionOneLibraryManifestMigratesArtworkSchemaWithoutChangingIdentityOrHistory() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSArtworkManifestMigration-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkURL = root.appendingPathComponent("Artwork", isDirectory: true)
        let gameURL = libraryURL.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let manifestURL = libraryURL.appendingPathComponent(".rpgmr-library.json")
        let gameID = UUID()
        let launchDate = Date(timeIntervalSinceReferenceDate: 735_123_456)
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: gameURL, scriptsPayload: "manifest-migration")
        var entry = importedGameManifestEntry(id: gameID, folderName: gameURL.lastPathComponent)
        entry["lastPlayedAt"] = launchDate.timeIntervalSinceReferenceDate
        let originalData = try makeImportedGameManifestData(schemaVersion: 1, entries: [entry])
        try originalData.write(to: manifestURL)

        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        XCTAssertEqual(library.games.first?.id, gameID)
        XCTAssertEqual(library.games.first?.lastPlayedAt, launchDate)

        await library.refresh()
        await library.waitForAutomaticArtworkRefresh()

        XCTAssertEqual(library.games.first?.id, gameID)
        XCTAssertEqual(library.games.first?.lastPlayedAt, launchDate)
        let migratedObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        )
        XCTAssertEqual(migratedObject["schemaVersion"] as? Int, 2)
    }

    @MainActor
    func testRefreshGeneratesAppOwnedAutomaticArtworkForExistingGameAndCachesPalette() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSAutomaticArtwork-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkRootURL = root.appendingPathComponent("Artwork", isDirectory: true)
        let gameURL = libraryURL.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: gameURL, scriptsPayload: "automatic-artwork")
        try writeArtworkPNG(
            to: gameURL.appendingPathComponent("Graphics/Titles/title.png"),
            width: 512,
            height: 384,
            primary: (28, 76, 142),
            secondary: (238, 177, 49)
        )

        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        await library.refresh()
        await library.waitForAutomaticArtworkRefresh()

        let game = try XCTUnwrap(library.games.first)
        let artwork = try XCTUnwrap(game.artwork)
        let renderedURL = try XCTUnwrap(game.artworkURL)
        XCTAssertEqual(artwork.selection, .automatic)
        XCTAssertTrue(renderedURL.path.hasPrefix(artworkRootURL.standardizedFileURL.path + "/"))
        XCTAssertFalse(renderedURL.path.hasPrefix(gameURL.standardizedFileURL.path + "/"))
        XCTAssertTrue(fileManager.isReadableFile(atPath: renderedURL.path))
        XCTAssertGreaterThanOrEqual(
            GameArtworkPalette.contrastRatio(artwork.palette.onBackground, artwork.palette.background),
            4.5
        )

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(renderedURL as CFURL, nil))
        let properties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 320)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 240)

        let relaunched = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        XCTAssertEqual(relaunched.games.first?.id, game.id)
        XCTAssertEqual(relaunched.games.first?.artwork, artwork)
        XCTAssertEqual(relaunched.games.first?.artworkURL, renderedURL)
    }

    @MainActor
    func testRefreshRegeneratesMissingAndNonEmptyCorruptAutomaticArtwork() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSInvalidAutomaticRecovery-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkRootURL = root.appendingPathComponent("Artwork", isDirectory: true)
        let gameURL = libraryURL.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: gameURL, scriptsPayload: "invalid-automatic-recovery")
        try writeArtworkPNG(
            to: gameURL.appendingPathComponent("Graphics/Titles/title.png"),
            width: 512,
            height: 384,
            primary: (30, 82, 160),
            secondary: (239, 191, 59)
        )
        let initial = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        await initial.refresh()
        await initial.waitForAutomaticArtworkRefresh()
        let initialGame = try XCTUnwrap(initial.games.first)
        let firstCoverURL = try XCTUnwrap(initialGame.artworkURL)
        try fileManager.removeItem(at: firstCoverURL)

        let missingRelaunch = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        await missingRelaunch.refresh()
        await missingRelaunch.waitForAutomaticArtworkRefresh()
        let afterMissing = try XCTUnwrap(missingRelaunch.games.first)
        let regeneratedMissingURL = try XCTUnwrap(afterMissing.artworkURL)
        XCTAssertEqual(afterMissing.artwork?.selection, .automatic)
        XCTAssertNotEqual(regeneratedMissingURL, firstCoverURL)
        XCTAssertNotNil(CGImageSourceCreateWithURL(regeneratedMissingURL as CFURL, nil))

        try Data("non-empty corrupt automatic png".utf8).write(
            to: regeneratedMissingURL,
            options: .atomic
        )
        let corruptRelaunch = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        await corruptRelaunch.refresh()
        await corruptRelaunch.waitForAutomaticArtworkRefresh()
        let afterCorrupt = try XCTUnwrap(corruptRelaunch.games.first)
        let regeneratedCorruptURL = try XCTUnwrap(afterCorrupt.artworkURL)
        XCTAssertEqual(afterCorrupt.artwork?.selection, .automatic)
        XCTAssertNotEqual(regeneratedCorruptURL, regeneratedMissingURL)
        XCTAssertNotNil(CGImageSourceCreateWithURL(regeneratedCorruptURL as CFURL, nil))
        XCTAssertFalse(fileManager.fileExists(atPath: regeneratedMissingURL.path))
    }

    @MainActor
    func testManualArtworkSurvivesRefreshAndHistoryThenRestoresAutomaticWithoutMutatingSource() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSManualArtwork-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkRootURL = root.appendingPathComponent("Artwork", isDirectory: true)
        let gameURL = libraryURL.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let automaticSourceURL = gameURL.appendingPathComponent("Graphics/Titles/title.png")
        let manualSourceURL = root.appendingPathComponent("My Cover.png")
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: gameURL, scriptsPayload: "manual-artwork")
        try writeArtworkPNG(
            to: automaticSourceURL,
            width: 512,
            height: 384,
            primary: (35, 91, 162),
            secondary: (229, 190, 65)
        )
        try writeArtworkPNG(
            to: manualSourceURL,
            width: 640,
            height: 640,
            primary: (135, 35, 83),
            secondary: (245, 216, 222)
        )
        let automaticSourceBytes = try Data(contentsOf: automaticSourceURL)
        let manualSourceBytes = try Data(contentsOf: manualSourceURL)
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        await library.refresh()
        await library.waitForAutomaticArtworkRefresh()
        let gameID = try XCTUnwrap(library.games.first?.id)
        let automaticFingerprint = try XCTUnwrap(library.games.first?.artwork?.sourceFingerprint)

        await library.setManualArtwork(gameID: gameID, from: manualSourceURL)
        let manualRecord = try XCTUnwrap(library.games.first?.artwork)
        let renderedManualURL = try XCTUnwrap(library.games.first?.artworkURL)
        XCTAssertEqual(manualRecord.selection, .manual)
        XCTAssertNotEqual(manualRecord.sourceFingerprint, automaticFingerprint)
        XCTAssertNil(library.artworkOperationState(for: gameID))

        await library.rescanArtwork(gameID: gameID, force: true)
        XCTAssertEqual(library.games.first?.artwork, manualRecord)
        let launchDate = Date(timeIntervalSince1970: 1_810_000_000)
        await library.recordSuccessfulLaunch(gameID: gameID, at: launchDate)

        let relaunched = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        XCTAssertEqual(relaunched.games.first?.id, gameID)
        XCTAssertEqual(relaunched.games.first?.artwork, manualRecord)
        XCTAssertEqual(relaunched.games.first?.lastPlayedAt, launchDate)
        XCTAssertEqual(try Data(contentsOf: automaticSourceURL), automaticSourceBytes)
        XCTAssertEqual(try Data(contentsOf: manualSourceURL), manualSourceBytes)

        try Data("corrupt manual cover".utf8).write(to: renderedManualURL, options: .atomic)
        await library.refresh()
        await library.waitForAutomaticArtworkRefresh()
        XCTAssertEqual(library.games.first?.artwork, manualRecord)

        try fileManager.removeItem(at: renderedManualURL)
        await library.refresh()
        await library.waitForAutomaticArtworkRefresh()
        XCTAssertEqual(library.games.first?.artwork, manualRecord)
        let missingCoverRelaunch = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        XCTAssertEqual(missingCoverRelaunch.games.first?.artwork, manualRecord)

        await library.restoreAutomaticArtwork(gameID: gameID)
        let restored = try XCTUnwrap(library.games.first?.artwork)
        XCTAssertEqual(restored.selection, .automatic)
        XCTAssertEqual(restored.sourceFingerprint, automaticFingerprint)
        XCTAssertTrue(restored.sourceRelativePaths.contains("Graphics/Titles/title.png"))
    }

    @MainActor
    func testLatestOverlappingManualArtworkOperationWinsManifestCommit() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSArtworkCommitCAS-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkRootURL = root.appendingPathComponent("Artwork", isDirectory: true)
        let gameURL = libraryURL.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let automaticURL = gameURL.appendingPathComponent("Graphics/Titles/title.png")
        let firstSourceURL = root.appendingPathComponent("Cover A.png")
        let secondSourceURL = root.appendingPathComponent("Cover B.png")
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: gameURL, scriptsPayload: "artwork-cas")
        try writeArtworkPNG(
            to: automaticURL,
            width: 512,
            height: 384,
            primary: (22, 74, 146),
            secondary: (236, 185, 54)
        )
        try writeArtworkPNG(
            to: firstSourceURL,
            width: 480,
            height: 480,
            primary: (155, 42, 68),
            secondary: (245, 204, 210)
        )
        try writeArtworkPNG(
            to: secondSourceURL,
            width: 480,
            height: 480,
            primary: (36, 142, 92),
            secondary: (205, 244, 222)
        )
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkPrecommitDelay: .seconds(1),
            artworkLimits: compactArtworkLimits
        )
        await library.refresh()
        await library.waitForAutomaticArtworkRefresh()
        let gameID = try XCTUnwrap(library.games.first?.id)

        let first = Task { @MainActor in
            await library.setManualArtwork(gameID: gameID, from: firstSourceURL)
        }
        let gameArtworkDirectory = artworkRootURL.appendingPathComponent(
            gameID.uuidString,
            isDirectory: true
        )
        for _ in 0..<200 {
            let hasManualCover = ((try? fileManager.contentsOfDirectory(
                at: gameArtworkDirectory,
                includingPropertiesForKeys: nil
            )) ?? []).contains { $0.lastPathComponent.hasPrefix("manual-") }
            if hasManualCover { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(100))
        let second = Task { @MainActor in
            await library.setManualArtwork(gameID: gameID, from: secondSourceURL)
        }
        await first.value
        await second.value

        XCTAssertEqual(library.games.first?.artwork?.selection, .manual)
        XCTAssertEqual(library.games.first?.artwork?.sourceRelativePaths, ["Cover B.png"])
        let relaunched = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        XCTAssertEqual(relaunched.games.first?.artwork?.sourceRelativePaths, ["Cover B.png"])
        let survivingCovers = try fileManager.contentsOfDirectory(
            at: gameArtworkDirectory,
            includingPropertiesForKeys: nil
        ).filter {
            ($0.lastPathComponent.hasPrefix("automatic-") || $0.lastPathComponent.hasPrefix("manual-"))
                && $0.pathExtension == "png"
        }
        XCTAssertEqual(survivingCovers, [try XCTUnwrap(library.games.first?.artworkURL)])
    }

    @MainActor
    func testPickerFailureInvalidatesStagedManualWithoutChangingPreviousBytesOrRecord() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSArtworkPickerFailureCAS-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkRootURL = root.appendingPathComponent("Artwork", isDirectory: true)
        let gameURL = libraryURL.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let automaticURL = gameURL.appendingPathComponent("Graphics/Titles/title.png")
        let manualURL = root.appendingPathComponent("Cancelled Cover.png")
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: gameURL, scriptsPayload: "artwork-picker-failure")
        try writeArtworkPNG(
            to: automaticURL,
            width: 512,
            height: 384,
            primary: (26, 78, 154),
            secondary: (238, 188, 52)
        )
        try writeArtworkPNG(
            to: manualURL,
            width: 480,
            height: 480,
            primary: (174, 45, 91),
            secondary: (247, 210, 221)
        )
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkPrecommitDelay: .seconds(1),
            artworkLimits: compactArtworkLimits
        )
        await library.refresh()
        await library.waitForAutomaticArtworkRefresh()
        let game = try XCTUnwrap(library.games.first)
        let previousRecord = try XCTUnwrap(game.artwork)
        let previousCoverURL = try XCTUnwrap(game.artworkURL)
        let previousBytes = try Data(contentsOf: previousCoverURL)
        let gameArtworkDirectory = artworkRootURL.appendingPathComponent(
            game.id.uuidString,
            isDirectory: true
        )

        let operation = Task { @MainActor in
            await library.setManualArtwork(gameID: game.id, from: manualURL)
        }
        var foundStagedCover = false
        for _ in 0..<200 {
            foundStagedCover = ((try? fileManager.contentsOfDirectory(
                at: gameArtworkDirectory,
                includingPropertiesForKeys: nil
            )) ?? []).contains { $0.lastPathComponent.hasPrefix("manual-") }
            if foundStagedCover { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(foundStagedCover)
        await library.reportArtworkPickerFailure(
            gameID: game.id,
            error: NSError(
                domain: "IOSFoundationTests",
                code: 91,
                userInfo: [NSLocalizedDescriptionKey: "Selección cancelada"]
            )
        )
        await operation.value

        XCTAssertEqual(library.games.first?.artwork, previousRecord)
        XCTAssertEqual(library.games.first?.artworkURL, previousCoverURL)
        XCTAssertEqual(try Data(contentsOf: previousCoverURL), previousBytes)
        XCTAssertNotNil(library.artworkOperationState(for: game.id))
        let remainingManualCovers = try fileManager.contentsOfDirectory(
            at: gameArtworkDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("manual-") }
        XCTAssertTrue(remainingManualCovers.isEmpty)
        let cache = try await GameArtworkStore(
            storageRootURL: artworkRootURL,
            limits: compactArtworkLimits
        ).cachedArtwork(gameID: game.id)
        XCTAssertEqual(cache?.record, previousRecord)
    }

    @MainActor
    func testManualArtworkPersistenceFailureRollsBackStagedCacheAndKeepsPreviousLibrary() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSArtworkPersistenceFailure-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkRootURL = root.appendingPathComponent("Artwork", isDirectory: true)
        let gameURL = libraryURL.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let automaticURL = gameURL.appendingPathComponent("Graphics/Titles/title.png")
        let manualURL = root.appendingPathComponent("Failed Cover.png")
        let manifestURL = libraryURL.appendingPathComponent(".rpgmr-library.json")
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: gameURL, scriptsPayload: "artwork-persistence-failure")
        try writeArtworkPNG(
            to: automaticURL,
            width: 512,
            height: 384,
            primary: (34, 82, 158),
            secondary: (240, 191, 61)
        )
        try writeArtworkPNG(
            to: manualURL,
            width: 480,
            height: 480,
            primary: (166, 48, 96),
            secondary: (247, 215, 226)
        )
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkPrecommitDelay: .seconds(1),
            artworkLimits: compactArtworkLimits
        )
        await library.refresh()
        await library.waitForAutomaticArtworkRefresh()
        let game = try XCTUnwrap(library.games.first)
        let previousRecord = try XCTUnwrap(game.artwork)
        let previousCoverURL = try XCTUnwrap(game.artworkURL)
        let previousBytes = try Data(contentsOf: previousCoverURL)
        let validManifestBytes = try Data(contentsOf: manifestURL)
        let gameArtworkDirectory = artworkRootURL.appendingPathComponent(
            game.id.uuidString,
            isDirectory: true
        )

        let operation = Task { @MainActor in
            await library.setManualArtwork(gameID: game.id, from: manualURL)
        }
        var foundStagedCover = false
        for _ in 0..<200 {
            foundStagedCover = ((try? fileManager.contentsOfDirectory(
                at: gameArtworkDirectory,
                includingPropertiesForKeys: nil
            )) ?? []).contains { $0.lastPathComponent.hasPrefix("manual-") }
            if foundStagedCover { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(foundStagedCover)
        try Data("invalid manifest during artwork commit".utf8).write(
            to: manifestURL,
            options: .atomic
        )
        await operation.value

        XCTAssertEqual(library.games.first?.artwork, previousRecord)
        XCTAssertEqual(try Data(contentsOf: previousCoverURL), previousBytes)
        XCTAssertNotNil(library.artworkOperationState(for: game.id))
        let remainingManualCovers = try fileManager.contentsOfDirectory(
            at: gameArtworkDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("manual-") }
        XCTAssertTrue(remainingManualCovers.isEmpty)
        let cache = try await GameArtworkStore(
            storageRootURL: artworkRootURL,
            limits: compactArtworkLimits
        ).cachedArtwork(gameID: game.id)
        XCTAssertEqual(cache?.record, previousRecord)

        try validManifestBytes.write(to: manifestURL, options: .atomic)
        let relaunched = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        XCTAssertEqual(relaunched.games.first?.artwork, previousRecord)
        XCTAssertEqual(relaunched.games.first?.artworkURL, previousCoverURL)
    }

    @MainActor
    func testAutomaticArtworkPersistenceFailureKeepsPreviousRecordAndBytes() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSAutomaticPersistenceFailure-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkRootURL = root.appendingPathComponent("Artwork", isDirectory: true)
        let gameURL = libraryURL.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let automaticURL = gameURL.appendingPathComponent("Graphics/Titles/title.png")
        let manifestURL = libraryURL.appendingPathComponent(".rpgmr-library.json")
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: gameURL, scriptsPayload: "automatic-persistence-failure")
        try writeArtworkPNG(
            to: automaticURL,
            width: 512,
            height: 384,
            primary: (30, 82, 160),
            secondary: (238, 190, 58)
        )
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkPrecommitDelay: .seconds(1),
            artworkLimits: compactArtworkLimits
        )
        await library.refresh()
        await library.waitForAutomaticArtworkRefresh()
        let game = try XCTUnwrap(library.games.first)
        let previousRecord = try XCTUnwrap(game.artwork)
        let previousCoverURL = try XCTUnwrap(game.artworkURL)
        let previousBytes = try Data(contentsOf: previousCoverURL)
        let validManifestBytes = try Data(contentsOf: manifestURL)
        try writeArtworkPNG(
            to: automaticURL,
            width: 512,
            height: 384,
            primary: (178, 48, 94),
            secondary: (248, 215, 225)
        )

        let operation = Task { @MainActor in
            await library.rescanArtwork(gameID: game.id, force: true)
        }
        let gameArtworkDirectory = artworkRootURL.appendingPathComponent(
            game.id.uuidString,
            isDirectory: true
        )
        var foundPreparedCover = false
        for _ in 0..<200 {
            foundPreparedCover = ((try? fileManager.contentsOfDirectory(
                at: gameArtworkDirectory,
                includingPropertiesForKeys: nil
            )) ?? []).contains {
                $0.lastPathComponent.hasPrefix("automatic-")
                    && $0.lastPathComponent.contains("-prepared-")
            }
            if foundPreparedCover { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(foundPreparedCover)
        try Data("invalid manifest during automatic commit".utf8).write(
            to: manifestURL,
            options: .atomic
        )
        await operation.value

        XCTAssertEqual(library.games.first?.artwork, previousRecord)
        XCTAssertEqual(library.games.first?.artworkURL, previousCoverURL)
        XCTAssertEqual(try Data(contentsOf: previousCoverURL), previousBytes)
        XCTAssertNotNil(library.artworkOperationState(for: game.id))
        let cache = try await GameArtworkStore(
            storageRootURL: artworkRootURL,
            limits: compactArtworkLimits
        ).cachedArtwork(gameID: game.id)
        XCTAssertEqual(cache?.record, previousRecord)
        let remainingCovers = try fileManager.contentsOfDirectory(
            at: gameArtworkDirectory,
            includingPropertiesForKeys: nil
        ).filter {
            ($0.lastPathComponent.hasPrefix("automatic-") || $0.lastPathComponent.hasPrefix("manual-"))
                && $0.pathExtension == "png"
        }
        XCTAssertEqual(remainingCovers.count, 1)
        XCTAssertEqual(remainingCovers.first, previousCoverURL)

        try validManifestBytes.write(to: manifestURL, options: .atomic)
        let relaunched = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        XCTAssertEqual(relaunched.games.first?.artwork, previousRecord)
        XCTAssertEqual(relaunched.games.first?.artworkURL, previousCoverURL)
    }

    @MainActor
    func testRefreshReconcilesBothCrashDirectionsFromAuthoritativeLibrary() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSArtworkCrashRecovery-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkRootURL = root.appendingPathComponent("Artwork", isDirectory: true)
        let gameURL = libraryURL.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let automaticURL = gameURL.appendingPathComponent("Graphics/Titles/title.png")
        let manualURL = root.appendingPathComponent("Manual Recovery.png")
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: gameURL, scriptsPayload: "artwork-crash-recovery")
        try writeArtworkPNG(
            to: automaticURL,
            width: 512,
            height: 384,
            primary: (28, 80, 158),
            secondary: (239, 191, 60)
        )
        try writeArtworkPNG(
            to: manualURL,
            width: 480,
            height: 480,
            primary: (176, 46, 96),
            secondary: (248, 214, 226)
        )
        let initial = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        await initial.refresh()
        await initial.waitForAutomaticArtworkRefresh()
        let automaticGame = try XCTUnwrap(initial.games.first)
        let automaticRecord = try XCTUnwrap(automaticGame.artwork)
        let core = GameArtworkStore(
            storageRootURL: artworkRootURL,
            limits: compactArtworkLimits
        )

        let stagedManual = try await core.prepareManualArtwork(
            gameID: automaticGame.id,
            engine: automaticGame.engine,
            gameRootURL: automaticGame.rootURL,
            sourceURL: manualURL,
            previousRecord: automaticRecord
        )
        try writeCoreArtworkManifest(
            stagedManual.result.record,
            directoryURL: stagedManual.result.coverURL.deletingLastPathComponent()
        )
        let automaticRelaunch = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        await automaticRelaunch.refresh()
        await automaticRelaunch.waitForAutomaticArtworkRefresh()
        XCTAssertEqual(automaticRelaunch.games.first?.artwork, automaticRecord)
        let repairedAutomaticCache = try await core.cachedArtwork(gameID: automaticGame.id)
        XCTAssertEqual(repairedAutomaticCache?.record, automaticRecord)
        XCTAssertFalse(fileManager.fileExists(atPath: stagedManual.result.coverURL.path))

        await automaticRelaunch.setManualArtwork(gameID: automaticGame.id, from: manualURL)
        let manualGame = try XCTUnwrap(automaticRelaunch.games.first)
        let manualRecord = try XCTUnwrap(manualGame.artwork)
        let stagedAutomaticValue = try await core.prepareAutomaticArtworkRestoration(
            gameID: manualGame.id,
            engine: manualGame.engine,
            gameRootURL: manualGame.rootURL,
            previousRecord: manualRecord
        )
        let stagedAutomatic = try XCTUnwrap(stagedAutomaticValue)
        try writeCoreArtworkManifest(
            stagedAutomatic.result.record,
            directoryURL: stagedAutomatic.result.coverURL.deletingLastPathComponent()
        )
        let manualRelaunch = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        await manualRelaunch.refresh()
        await manualRelaunch.waitForAutomaticArtworkRefresh()
        XCTAssertEqual(manualRelaunch.games.first?.artwork, manualRecord)
        let repairedManualCache = try await core.cachedArtwork(gameID: manualGame.id)
        XCTAssertEqual(repairedManualCache?.record, manualRecord)
        XCTAssertFalse(fileManager.fileExists(atPath: stagedAutomatic.result.coverURL.path))
    }

    @MainActor
    func testArtworkAndGameSymlinksAreNotUsedByLibraryScanOrFirstPaint() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSArtworkSymlink-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkRootURL = root.appendingPathComponent("Artwork", isDirectory: true)
        let gameURL = libraryURL.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let externalCoverURL = root.appendingPathComponent("external-cover.png")
        let externalGameURL = root.appendingPathComponent("External Game", isDirectory: true)
        let gameID = UUID()
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: gameURL, scriptsPayload: "artwork-symlink")
        try makeCertifiedPokemonZGame(at: externalGameURL, scriptsPayload: "game-symlink")
        try writeArtworkPNG(
            to: externalCoverURL,
            width: 320,
            height: 240,
            primary: (82, 44, 158),
            secondary: (224, 207, 248)
        )
        let record = GameArtworkRecord(
            selection: .manual,
            coverFileName: "manual-linked.png",
            sourceFingerprint: "linked",
            sourceRelativePaths: ["outside.png"],
            palette: .fallback
        )
        let gameArtworkURL = artworkRootURL.appendingPathComponent(
            gameID.uuidString,
            isDirectory: true
        )
        try fileManager.createDirectory(at: gameArtworkURL, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(
            at: gameArtworkURL.appendingPathComponent(record.coverFileName),
            withDestinationURL: externalCoverURL
        )
        var entry = importedGameManifestEntry(id: gameID, folderName: gameURL.lastPathComponent)
        entry["artwork"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record))
        try makeImportedGameManifestData(schemaVersion: 2, entries: [entry]).write(
            to: libraryURL.appendingPathComponent(".rpgmr-library.json"),
            options: .atomic
        )

        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        XCTAssertEqual(library.games.first?.artwork, record)
        XCTAssertNotEqual(library.games.first?.artworkURL, externalCoverURL)
        await library.refresh()
        await library.waitForAutomaticArtworkRefresh()
        XCTAssertEqual(library.games.first?.artwork, record)

        let linkedGameURL = libraryURL.appendingPathComponent("Linked Game", isDirectory: true)
        try fileManager.createSymbolicLink(at: linkedGameURL, withDestinationURL: externalGameURL)
        await library.refresh()
        XCTAssertFalse(library.games.contains { $0.rootURL == linkedGameURL })
    }

    @MainActor
    func testSymlinkedAndOversizedLibraryManifestsAreRejectedWithoutReadingThem() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSUnsafeManifest-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        let symlinkLibraryURL = root.appendingPathComponent("SymlinkLibrary", isDirectory: true)
        let externalManifestURL = root.appendingPathComponent("external.json")
        try fileManager.createDirectory(at: symlinkLibraryURL, withIntermediateDirectories: true)
        let validData = try makeImportedGameManifestData(schemaVersion: 2, entries: [])
        try validData.write(to: externalManifestURL)
        try fileManager.createSymbolicLink(
            at: symlinkLibraryURL.appendingPathComponent(".rpgmr-library.json"),
            withDestinationURL: externalManifestURL
        )
        let symlinkLibrary = IOSImportedGameLibrary(
            importedGamesRootURL: symlinkLibraryURL,
            environment: [:]
        )
        XCTAssertTrue(symlinkLibrary.games.isEmpty)
        XCTAssertNotNil(symlinkLibrary.lastErrorMessage)

        let oversizedLibraryURL = root.appendingPathComponent("OversizedLibrary", isDirectory: true)
        try fileManager.createDirectory(at: oversizedLibraryURL, withIntermediateDirectories: true)
        let oversizedManifestURL = oversizedLibraryURL.appendingPathComponent(".rpgmr-library.json")
        let oversizedData = Data(repeating: 0x20, count: 4 * 1_024 * 1_024 + 1)
        try oversizedData.write(to: oversizedManifestURL)
        let oversizedLibrary = IOSImportedGameLibrary(
            importedGamesRootURL: oversizedLibraryURL,
            environment: [:]
        )
        XCTAssertTrue(oversizedLibrary.games.isEmpty)
        XCTAssertNotNil(oversizedLibrary.lastErrorMessage)
        XCTAssertEqual(try Data(contentsOf: oversizedManifestURL), oversizedData)
    }

    @MainActor
    func testImportedGameLibraryRejectsExactDuplicateCleansStagingAndAcceptsNewVersion() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSDuplicateImport-\(UUID().uuidString)",
            isDirectory: true
        )
        let sourceURL = root.appendingPathComponent("Pokemon Z V2.18", isDirectory: true)
        let libraryURL = root.appendingPathComponent("Library", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonZGame(at: sourceURL, scriptsPayload: "version-one")
        let library = IOSImportedGameLibrary(importedGamesRootURL: libraryURL, environment: [:])

        let first = try await library.importGame(from: sourceURL)
        do {
            _ = try await library.importGame(from: sourceURL)
            XCTFail("Expected exact duplicate rejection")
        } catch let error as IOSImportedGameLibraryError {
            XCTAssertEqual(error, .duplicateGame(first.title))
        }

        XCTAssertEqual(library.games.count, 1)
        let afterDuplicate = try fileManager.contentsOfDirectory(
            at: libraryURL,
            includingPropertiesForKeys: [.isDirectoryKey]
        )
        XCTAssertTrue(afterDuplicate.allSatisfy { !$0.lastPathComponent.hasPrefix(".import-") })
        let publishedAfterDuplicate = afterDuplicate.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        XCTAssertEqual(publishedAfterDuplicate.map(\.lastPathComponent), [first.rootURL.lastPathComponent])

        try Data("version-two".utf8).write(
            to: sourceURL.appendingPathComponent("Data/Scripts.rxdata"),
            options: .atomic
        )
        let second = try await library.importGame(from: sourceURL)

        XCTAssertNotEqual(second.rootURL, first.rootURL)
        XCTAssertEqual(library.games.count, 2)
    }

    @MainActor
    func testPokemonAnilUpdatePreservesManagedIdentityArtworkHistoryAndSaves() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSAnilManagedUpdate-\(UUID().uuidString)",
            isDirectory: true
        )
        let sourceURL = root.appendingPathComponent(
            "Pokemon Anil 4.0",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent(
            "ImportedGames",
            isDirectory: true
        )
        let artworkRootURL = root.appendingPathComponent(
            "Artwork",
            isDirectory: true
        )
        let documentsURL = root.appendingPathComponent(
            "Documents",
            isDirectory: true
        )
        let supportURL = root.appendingPathComponent(
            "Support",
            isDirectory: true
        )
        let manualArtworkURL = root.appendingPathComponent(
            "Anil Manual.png",
            isDirectory: false
        )
        defer { try? fileManager.removeItem(at: root) }

        try makeCertifiedPokemonAnilGame(
            at: sourceURL,
            scriptsPayload: "anil-version-one",
            version: "4.0.0"
        )
        try writeArtworkPNG(
            to: manualArtworkURL,
            width: 640,
            height: 640,
            primary: (41, 98, 166),
            secondary: (244, 204, 64)
        )
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits,
            gameStorageDocumentsURL: documentsURL,
            gameStorageApplicationSupportURL: supportURL
        )

        let first = try await library.importGame(from: sourceURL)
        await library.waitForAutomaticArtworkRefresh()
        await library.setManualArtwork(
            gameID: first.id,
            from: manualArtworkURL
        )
        let launchDate = Date(timeIntervalSince1970: 1_820_000_000)
        await library.recordSuccessfulLaunch(gameID: first.id, at: launchDate)
        let beforeUpdate = try XCTUnwrap(
            library.games.first(where: { $0.id == first.id })
        )
        let originalPreparation = try XCTUnwrap(beforeUpdate.preparationRecord)
        XCTAssertTrue(originalPreparation.isApplicable(
            to: beforeUpdate.profile,
            identity: try GameContentIdentity.compute(engine: beforeUpdate.engine, rootURL: beforeUpdate.rootURL)
        ))
        let manualRecord = try XCTUnwrap(beforeUpdate.artwork)
        let manualCoverURL = try XCTUnwrap(beforeUpdate.artworkURL)
        let manualCoverBytes = try Data(contentsOf: manualCoverURL)
        let storageRoots = try IOSGameStorageCoordinator.prepare(
            gameID: first.id,
            profile: .pokemonAnil,
            documentsURL: documentsURL,
            applicationSupportURL: supportURL
        )
        let saveURL = storageRoots.userDataURL.appendingPathComponent(
            "Game.rxdata"
        )
        try fileManager.createDirectory(
            at: storageRoots.userDataURL,
            withIntermediateDirectories: true
        )
        try Data("save-sentinel".utf8).write(to: saveURL)
        let otherSaves = ["Game_2.rxdata", "Game_autosave.rxdata", "Entrenador 3.rxdata"]
        for name in otherSaves {
            try Data("save-sentinel \(name)".utf8).write(to: storageRoots.userDataURL.appendingPathComponent(name))
        }

        try makeCertifiedPokemonAnilGame(
            at: sourceURL,
            scriptsPayload: "anil-version-two",
            version: "4.0.1"
        )
        let downloadedSidecar = sourceURL.appendingPathComponent("Game.rxdata")
        try Data("stale-packaged-save".utf8).write(to: downloadedSidecar)
        try fileManager.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_900_000_000)],
            ofItemAtPath: downloadedSidecar.path
        )
        for name in otherSaves {
            let packaged = sourceURL.appendingPathComponent(name)
            try Data("stale-packaged-save".utf8).write(to: packaged)
            try fileManager.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_900_000_000)], ofItemAtPath: packaged.path
            )
        }
        let updated = try await library.importGame(
            from: sourceURL,
            preferredUpdateGameID: first.id
        )

        // As when the updated game starts.
        XCTAssertEqual(try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: updated.rootURL, into: storageRoots.userDataURL, policy: .preferNewerSource
        ), [])
        for name in otherSaves {
            XCTAssertEqual(
                try String(contentsOf: storageRoots.userDataURL.appendingPathComponent(name), encoding: .utf8),
                "save-sentinel \(name)"
            )
        }
        XCTAssertEqual(updated.id, first.id)
        XCTAssertEqual(updated.rootURL, first.rootURL)
        XCTAssertEqual(updated.preparationRecord, originalPreparation)
        let currentIdentity = try GameContentIdentity.compute(engine: updated.engine, rootURL: updated.rootURL)
        XCTAssertNotEqual(currentIdentity, originalPreparation.contentIdentity)
        XCTAssertFalse(originalPreparation.isApplicable(to: updated.profile, identity: currentIdentity),
                       "The initial historical receipt must not attest changed update content")
        XCTAssertEqual(library.games.count, 1)
        XCTAssertEqual(updated.artwork, manualRecord)
        XCTAssertEqual(updated.artworkURL, manualCoverURL)
        XCTAssertEqual(updated.lastPlayedAt, launchDate)
        XCTAssertEqual(try Data(contentsOf: manualCoverURL), manualCoverBytes)
        XCTAssertEqual(
            try String(
                contentsOf: updated.rootURL.appendingPathComponent(
                    "Data/Scripts.rxdata"
                ),
                encoding: .utf8
            ),
            "anil-version-two"
        )
        XCTAssertEqual(
            try String(contentsOf: saveURL, encoding: .utf8),
            "save-sentinel"
        )
        XCTAssertFalse(fileManager.fileExists(
            atPath: updated.rootURL.appendingPathComponent("Game.rxdata").path
        ))
        let hiddenRecoveryItems = try fileManager.contentsOfDirectory(
            at: libraryURL,
            includingPropertiesForKeys: nil,
            options: []
        ).filter { $0.lastPathComponent.hasPrefix(".rpgmr-anil-import-backup-") }
        XCTAssertTrue(hiddenRecoveryItems.isEmpty)

        let relaunched = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        XCTAssertEqual(relaunched.games.count, 1)
        XCTAssertEqual(relaunched.games.first?.id, first.id)
        XCTAssertEqual(relaunched.games.first?.rootURL, first.rootURL)
        XCTAssertEqual(relaunched.games.first?.preparationRecord, originalPreparation)
        XCTAssertEqual(relaunched.games.first?.artwork, manualRecord)
        XCTAssertEqual(relaunched.games.first?.lastPlayedAt, launchDate)

        let interruptedBackupURL = libraryURL.appendingPathComponent(
            ".rpgmr-anil-import-backup-\(first.id.uuidString)-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.copyItem(at: updated.rootURL, to: interruptedBackupURL)
        await relaunched.refresh()
        XCTAssertFalse(fileManager.fileExists(atPath: interruptedBackupURL.path))
    }

    @MainActor
    func testPokemonAnilUpdateRescansAutomaticArtworkForNewTitleAssets() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSAnilArtworkUpdate-\(UUID().uuidString)",
            isDirectory: true
        )
        let sourceURL = root.appendingPathComponent("Pokemon Anil 4.0", isDirectory: true)
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let artworkRootURL = root.appendingPathComponent("Artwork", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }

        try makeCertifiedPokemonAnilGame(
            at: sourceURL,
            scriptsPayload: "anil-artwork-v1",
            version: "4.0.0"
        )
        let originalTitleURL = sourceURL.appendingPathComponent("Graphics/Titles/title.png")
        try writeArtworkPNG(
            to: originalTitleURL,
            width: 512,
            height: 384,
            primary: (28, 82, 162),
            secondary: (238, 190, 58)
        )
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            artworkStorageRootURL: artworkRootURL,
            environment: [:],
            artworkLimits: compactArtworkLimits
        )
        let first = try await library.importGame(from: sourceURL)
        await library.waitForAutomaticArtworkRefresh()
        let firstRecord = try XCTUnwrap(library.games.first?.artwork)
        XCTAssertEqual(firstRecord.selection, .automatic)

        try makeCertifiedPokemonAnilGame(
            at: sourceURL,
            scriptsPayload: "anil-artwork-v2",
            version: "4.0.1"
        )
        try writeArtworkPNG(
            to: originalTitleURL,
            width: 512,
            height: 384,
            primary: (28, 82, 162),
            secondary: (238, 190, 58)
        )
        let newTitleURL = sourceURL.appendingPathComponent(
            "Graphics/Titles/armaTitulo.png"
        )
        try writeArtworkPNG(
            to: newTitleURL,
            width: 512,
            height: 384,
            primary: (172, 42, 92),
            secondary: (249, 218, 228)
        )

        let updated = try await library.importGame(
            from: sourceURL,
            preferredUpdateGameID: first.id
        )

        XCTAssertEqual(updated.id, first.id)
        let updatedRecord = try XCTUnwrap(updated.artwork)
        XCTAssertEqual(updatedRecord.selection, .automatic)
        XCTAssertNotEqual(updatedRecord.sourceFingerprint, firstRecord.sourceFingerprint)
        XCTAssertTrue(updatedRecord.sourceRelativePaths.contains("Graphics/Titles/armaTitulo.png"))
    }

    @MainActor
    func testPokemonAnilUpdateDiscoversUnmanifestedInstallationInsidePublicationGate() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSAnilUnmanifestedUpdate-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent("ImportedGames", isDirectory: true)
        let installedURL = libraryURL.appendingPathComponent(
            "Pokemon Anil Installed",
            isDirectory: true
        )
        let sourceURL = root.appendingPathComponent(
            "Pokemon Anil Update",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }

        try makeCertifiedPokemonAnilGame(
            at: installedURL,
            scriptsPayload: "unmanifested-old",
            version: "4.0.0"
        )
        try makeCertifiedPokemonAnilGame(
            at: sourceURL,
            scriptsPayload: "unmanifested-new",
            version: "4.0.1"
        )
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            environment: [:],
            gameStorageDocumentsURL: root.appendingPathComponent("Documents"),
            gameStorageApplicationSupportURL: root.appendingPathComponent("Support")
        )
        XCTAssertTrue(library.games.isEmpty)

        let updated = try await library.importGame(from: sourceURL)

        XCTAssertEqual(updated.rootURL, installedURL)
        XCTAssertEqual(library.games.count, 1)
        XCTAssertEqual(library.games.first?.id, updated.id)
        XCTAssertEqual(
            try String(
                contentsOf: installedURL.appendingPathComponent("Data/Scripts.rxdata"),
                encoding: .utf8
            ),
            "unmanifested-new"
        )
        let visibleDirectories = try fileManager.contentsOfDirectory(
            at: libraryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ).filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        XCTAssertEqual(visibleDirectories, [installedURL])
    }

    @MainActor
    func testPokemonAnilAmbiguousUpdateRequiresAndHonorsPreferredGameID() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSAnilAmbiguousUpdate-\(UUID().uuidString)",
            isDirectory: true
        )
        let libraryURL = root.appendingPathComponent(
            "ImportedGames",
            isDirectory: true
        )
        let firstURL = libraryURL.appendingPathComponent(
            "Pokemon Anil A",
            isDirectory: true
        )
        let secondURL = libraryURL.appendingPathComponent(
            "Pokemon Anil B",
            isDirectory: true
        )
        let sourceURL = root.appendingPathComponent(
            "Pokemon Anil New",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        try makeCertifiedPokemonAnilGame(
            at: firstURL,
            scriptsPayload: "first-installation",
            version: "4.0.0"
        )
        try makeCertifiedPokemonAnilGame(
            at: secondURL,
            scriptsPayload: "second-installation",
            version: "4.0.1"
        )
        try makeCertifiedPokemonAnilGame(
            at: sourceURL,
            scriptsPayload: "preferred-update",
            version: "4.0.2"
        )
        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            environment: [:]
        )
        await library.refresh()
        XCTAssertEqual(library.games.count, 2)

        do {
            _ = try await library.importGame(from: sourceURL)
            XCTFail("Expected an ambiguous Pokémon Añil update to stop safely")
        } catch let error as IOSImportedGameLibraryError {
            XCTAssertEqual(error, .ambiguousPokemonAnilUpdate)
        }
        XCTAssertEqual(
            try String(
                contentsOf: firstURL.appendingPathComponent("Data/Scripts.rxdata"),
                encoding: .utf8
            ),
            "first-installation"
        )
        XCTAssertEqual(
            try String(
                contentsOf: secondURL.appendingPathComponent("Data/Scripts.rxdata"),
                encoding: .utf8
            ),
            "second-installation"
        )

        let preferred = try XCTUnwrap(
            library.games.first(where: { $0.rootURL == firstURL })
        )
        let untouched = try XCTUnwrap(
            library.games.first(where: { $0.rootURL == secondURL })
        )
        let updated = try await library.importGame(
            from: sourceURL,
            preferredUpdateGameID: preferred.id
        )

        XCTAssertEqual(updated.id, preferred.id)
        XCTAssertEqual(updated.rootURL, firstURL)
        XCTAssertEqual(library.games.count, 2)
        XCTAssertTrue(library.games.contains(where: { $0.id == untouched.id }))
        XCTAssertEqual(
            try String(
                contentsOf: firstURL.appendingPathComponent("Data/Scripts.rxdata"),
                encoding: .utf8
            ),
            "preferred-update"
        )
        XCTAssertEqual(
            try String(
                contentsOf: secondURL.appendingPathComponent("Data/Scripts.rxdata"),
                encoding: .utf8
            ),
            "second-installation"
        )
    }

    @MainActor
    func testImportedGameLibraryAcceptsPokemonAfricanvsProfile() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-AfricanvsImport-\(UUID().uuidString)",
            isDirectory: true
        )
        let source = root.appendingPathComponent("Pokemon Africanvs Definitive Edition", isDirectory: true)
        let libraryURL = root.appendingPathComponent("Library", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }

        for relativePath in [
            "Data/Scripts.rxdata",
            "Graphics/Titles/intro1.png",
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png",
            "Graphics/Pictures/introMarill.gif",
        ] {
            let url = source.appendingPathComponent(relativePath)
            try fileManager.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data("fixture".utf8).write(to: url)
        }
        try """
        [Game]
        Library=RGSS104E.dll
        Scripts=Data\\Scripts.rxdata
        Title=Pokemon Africanvs
        """.write(to: source.appendingPathComponent("Game.ini"), atomically: true, encoding: .utf8)

        let library = IOSImportedGameLibrary(
            importedGamesRootURL: libraryURL,
            environment: [:]
        )
        let imported = try await library.importGame(from: source)

        XCTAssertEqual(imported.profile, .pokemonAfricanvs)
        XCTAssertEqual(imported.engine, .rgssXP)
        XCTAssertEqual(imported.title, "Pokemon Africanvs")
        XCTAssertEqual(imported.rootURL.lastPathComponent, "Pokemon Africanvs Definitive Edition")
        XCTAssertEqual(library.games.map(\.profile), [.pokemonAfricanvs])
    }

    private func makeCertifiedPokemonAnilGame(
        at rootURL: URL,
        scriptsPayload: String,
        version: String
    ) throws {
        for relativePath in [
            "Graphics/Titles/title.png",
            "Graphics/Titles/start.png",
            "Graphics/Titles/logo1.png",
        ] {
            let fileURL = rootURL.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data("fixture".utf8).write(to: fileURL)
        }
        let scriptsURL = rootURL.appendingPathComponent("Data/Scripts.rxdata")
        try FileManager.default.createDirectory(
            at: scriptsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(scriptsPayload.utf8).write(to: scriptsURL, options: .atomic)
        try """
        [Game]
        Library=RGSS104E.dll
        Scripts=Data/Scripts.rxdata
        Title=Pokemon Anil
        """.write(
            to: rootURL.appendingPathComponent("Game.ini"),
            atomically: true,
            encoding: .utf8
        )
        try "CURRENT_GAME_VERSION=\(version)\n".write(
            to: rootURL.appendingPathComponent("pu_config"),
            atomically: true,
            encoding: .utf8
        )
    }

    private func makeCertifiedPokemonZGame(at rootURL: URL, scriptsPayload: String) throws {
        for relativePath in [
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png",
            "Audio/BGM/Intro.ogg",
        ] {
            let fileURL = rootURL.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data("fixture".utf8).write(to: fileURL)
        }
        let scriptsURL = rootURL.appendingPathComponent("Data/Scripts.rxdata")
        try FileManager.default.createDirectory(
            at: scriptsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(scriptsPayload.utf8).write(to: scriptsURL)
    }

    private var compactArtworkLimits: GameArtworkLimits {
        GameArtworkLimits(
            maximumCandidates: 24,
            maximumFileBytes: 4 * 1_024 * 1_024,
            maximumDimension: 2_048,
            maximumPixelCount: 4_000_000,
            outputWidth: 320,
            outputHeight: 240
        )
    }

    private func writeCoreArtworkManifest(
        _ record: GameArtworkRecord,
        directoryURL: URL
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(
            to: directoryURL.appendingPathComponent("manifest.json"),
            options: .atomic
        )
    }

    private func writeArtworkPNG(
        to url: URL,
        width: Int,
        height: Int,
        primary: (UInt8, UInt8, UInt8),
        secondary: (UInt8, UInt8, UInt8)
    ) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Could not create artwork fixture context")
            return
        }
        context.setFillColor(CGColor(
            red: CGFloat(primary.0) / 255,
            green: CGFloat(primary.1) / 255,
            blue: CGFloat(primary.2) / 255,
            alpha: 1
        ))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(
            red: CGFloat(secondary.0) / 255,
            green: CGFloat(secondary.1) / 255,
            blue: CGFloat(secondary.2) / 255,
            alpha: 1
        ))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height / 3))
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.png.identifier as CFString,
                1,
                nil
              ) else {
            XCTFail("Could not create artwork fixture image")
            return
        }
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func importedGameManifestEntry(id: UUID, folderName: String) -> [String: Any] {
        [
            "id": id.uuidString,
            "folderName": folderName,
            "title": "Pokemon Z",
            "profile": CertifiedXPGameProfile.pokemonZ.rawValue,
            "engine": EngineKind.rgssXP.rawValue,
        ]
    }

    private func makeImportedGameManifestData(
        schemaVersion: Int,
        entries: [[String: Any]]
    ) throws -> Data {
        try JSONSerialization.data(
            withJSONObject: [
                "schemaVersion": schemaVersion,
                "entries": entries,
            ],
            options: [.prettyPrinted, .sortedKeys]
        )
    }
}

private final class IOSArtworkDecodeGate: @unchecked Sendable {
    private let condition = NSCondition()
    private let image: CGImage
    private var started = 0
    private var released: Set<Int> = []

    init() {
        let pixels = Data([0x18, 0xA7, 0x72, 0xFF])
        let provider = CGDataProvider(data: pixels as CFData)!
        image = CGImage(
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    var startedCount: Int {
        condition.lock()
        defer { condition.unlock() }
        return started
    }

    func decode(url _: URL, maximumPixelSize _: Int) -> CGImage? {
        condition.lock()
        started += 1
        let invocation = started
        condition.broadcast()
        while !released.contains(invocation) {
            condition.wait()
        }
        condition.unlock()
        return image
    }

    func waitUntilStarted(_ count: Int, timeout: TimeInterval = 2) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        defer { condition.unlock() }
        while started < count {
            guard condition.wait(until: deadline) else { return false }
        }
        return true
    }

    func release(_ invocation: Int) {
        condition.lock()
        released.insert(invocation)
        condition.broadcast()
        condition.unlock()
    }
}

private final class IOSCopyProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var updates: [IOSDirectoryCopyProgress] = []

    func append(_ update: IOSDirectoryCopyProgress) {
        lock.lock()
        updates.append(update)
        lock.unlock()
    }

    func snapshot() -> [IOSDirectoryCopyProgress] {
        lock.lock()
        defer { lock.unlock() }
        return updates
    }
}

private enum IOSFastForwardEngineStubError: Error {
    case rejectedWrite
}

/// Mimics the engine's time-scale bridge: an accepted write is visible in the
/// readback; a refused one leaves the previous value in place.
private final class IOSFastForwardEngineStub: IOSRuntimeTimeScaleControlling {
    var acceptsFastSpeeds = true
    var throwsAfterApplying = false
    var runtimeTimeScaleMillis: Int32 = 1000
    private(set) var writes: [Int32] = []

    func setRuntimeTimeScaleMillis(_ value: Int32) throws {
        writes.append(value)
        if acceptsFastSpeeds || value == 1000 {
            runtimeTimeScaleMillis = value
        }
        if throwsAfterApplying {
            throw IOSFastForwardEngineStubError.rejectedWrite
        }
    }
}

private final class LinkedNativeEngineStub: IOSNativeEngineControlling, @unchecked Sendable {
    let linkStatus: NativeEngineLinkStatus = .linked(contractVersion: 1)
    var buildManifest: NativeEngineBuildManifest? = NativeEngineBuildManifest(
        platform: "test",
        rubyVersion: .ruby30,
        engineCommit: "test-revision",
        sourceFingerprint: "test-binding",
        capabilities: Set(NativeEngineCapability.allCases)
    )
    private(set) var configuration: NativeEngineSessionConfiguration?
    private(set) var selectedGameURL: URL?
    private let lock = NSLock()
    private var teardownResult = true
    private var teardownDelay: Duration = .milliseconds(0)
    private var storedTerminationRequestCount = 0
    private var storedOperations: [String] = []
    private var storedRuntimeConfigurationAttestation:
        NativeRuntimeConfigurationAttestation? =
            NativeRuntimeConfigurationAttestation(
                schemaVersion:
                    NativeRuntimeConfigurationAttestation
                        .supportedSchemaVersion,
                generation: 1,
                isCertificationEligible: true,
                canonicalRepresentation: """
                {"attestationSchemaVersion":1,"certificationEligible":true,"effectiveConfig":{"rawConfigurationJSON":"{}"},"host":{},"platform":"ios","rejectionReasons":[]}
                """
            )

    var terminationRequestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedTerminationRequestCount
    }

    var operations: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storedOperations
    }

    func recordOperation(_ operation: String) {
        lock.lock()
        storedOperations.append(operation)
        lock.unlock()
    }

    func resetSession() throws {
        lock.lock()
        selectedGameURL = nil
        storedOperations.append("reset")
        lock.unlock()
    }
    func configure(_ configuration: NativeEngineSessionConfiguration) throws {
        recordOperation("configure")
        self.configuration = configuration
    }
    func selectGame(at gameURL: URL) throws {
        lock.lock()
        storedOperations.append("select-game")
        selectedGameURL = gameURL
        lock.unlock()
    }
    func runtimeConfigurationAttestation()
        -> NativeRuntimeConfigurationAttestation? {
        lock.lock()
        defer { lock.unlock() }
        guard selectedGameURL != nil else { return nil }
        return storedRuntimeConfigurationAttestation
    }
    func requestPause() throws {}
    func requestResume() throws {}
    func requestTermination() throws {
        lock.lock()
        storedTerminationRequestCount += 1
        lock.unlock()
    }

    func waitForEngineTeardown(timeout: Duration) async -> Bool {
        let (result, delay) = lock.withLock {
            (teardownResult, teardownDelay)
        }
        try? await Task.sleep(for: delay)
        return result
    }

    func configureTeardown(
        result: Bool,
        delay: Duration = .milliseconds(0)
    ) {
        lock.lock()
        teardownResult = result
        teardownDelay = delay
        lock.unlock()
    }

    func setRuntimeConfigurationAttestation(
        _ attestation: NativeRuntimeConfigurationAttestation?
    ) {
        lock.lock()
        storedRuntimeConfigurationAttestation = attestation
        lock.unlock()
    }
}
