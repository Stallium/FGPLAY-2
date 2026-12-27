@testable import CompatibilityKit
import CoreGraphics
import Foundation
import ImageIO
import PlayerCore
@testable import RGSSRuntimeKit
import UniformTypeIdentifiers
import XCTest

final class GameLibraryCoordinatorTests: XCTestCase {
    func testAddGameAssignsPokemonZCertifiedHelperProfile() async {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        } catch {
            XCTFail("create temporary root failed: \(error)")
            return
        }
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Z V2", isDirectory: true)
        do {
            try makePokemonZCertifiedProject(at: sourceURL)
        } catch {
            XCTFail("makePokemonZCertifiedProject failed: \(error)")
            return
        }

        let libraryStore: GameLibraryStore
        let bookmarkStore: SecurityScopedBookmarkStore
        do {
            libraryStore = try GameLibraryStore(fileURL: temporaryRoot.appendingPathComponent("library.json", isDirectory: false))
            bookmarkStore = try SecurityScopedBookmarkStore(fileURL: temporaryRoot.appendingPathComponent("bookmarks.json", isDirectory: false))
        } catch {
            XCTFail("store setup failed: \(error)")
            return
        }
        let diagnosticsStore = DiagnosticsStore()
        let coordinator: GameLibraryCoordinator
        do {
            coordinator = try GameLibraryCoordinator(
                libraryStore: libraryStore,
                bookmarkStore: bookmarkStore,
                diagnosticsStore: diagnosticsStore
            )
        } catch {
            XCTFail("coordinator init failed: \(error)")
            return
        }

        let record: GameRecord
        do {
            record = try await coordinator.addGame(from: sourceURL, mode: .imported)
        } catch {
            XCTFail("addGame failed: \(error)")
            return
        }
        defer {
            if let importedURL = record.importedURL {
                try? fm.removeItem(at: importedURL)
            }
        }

        XCTAssertEqual(record.runtimeBackend, .nativeMKXP)
        XCTAssertEqual(record.normalizationStatus, .notRequired)
        XCTAssertEqual(record.certificationState, .candidate)
        XCTAssertEqual(record.runtimeProfile.rubyVersion, .ruby30)
        XCTAssertEqual(record.runtimeProfile.screenSize, ScreenSize(width: 512, height: 384))
        XCTAssertFalse(record.runtimeProfile.preferMetalRenderer)
        XCTAssertEqual(record.runtimeProfile.rgssFramePacingMode, .engineDefault)
        XCTAssertNil(record.runtimeProfile.customFixedFramerate)
        XCTAssertFalse(record.compatibilityProfile.pokemonEssentialsFixes)
        XCTAssertFalse(record.compatibilityProfile.pokemonEssentialsParityOverlay)
        XCTAssertFalse(record.compatibilityProfile.pokemonInputOverride)
        XCTAssertFalse(record.compatibilityProfile.inoriTilemapFix)
        XCTAssertTrue(record.runtimeRecommendationReason?.contains("Pokemon Z candidato") == true)

        do {
            let payloadData = try GameCertificationArtifactHasher.profilePayload(record: record)
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: payloadData) as? [String: Any])
            let persistedRuntimeProfile = try XCTUnwrap(payload["runtimeProfile"] as? [String: Any])
            XCTAssertEqual(persistedRuntimeProfile["preferMetalRenderer"] as? Bool, false)
            XCTAssertEqual(persistedRuntimeProfile["rgssFramePacingMode"] as? String, "engineDefault")
        } catch {
            XCTFail("canonical profile payload failed: \(error)")
        }

        let diagnostics: [RuntimeDiagnostics]
        do {
            diagnostics = try await coordinator.diagnostics(for: record.id)
        } catch {
            XCTFail("diagnostics load failed: \(error)")
            return
        }
        XCTAssertNotNil(diagnostics.first(where: { $0.source == "pokemon_z_candidate_runtime_selected" }))
    }

    func testResolveLaunchContextReclassifiesExistingPokemonZNativeXPRecordToCertifiedHelper() async {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        } catch {
            XCTFail("create temporary root failed: \(error)")
            return
        }
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Z V2", isDirectory: true)
        do {
            try makePokemonZCertifiedProject(at: sourceURL)
        } catch {
            XCTFail("makePokemonZCertifiedProject failed: \(error)")
            return
        }

        let libraryStore: GameLibraryStore
        let bookmarkStore: SecurityScopedBookmarkStore
        do {
            libraryStore = try GameLibraryStore(fileURL: temporaryRoot.appendingPathComponent("library.json", isDirectory: false))
            bookmarkStore = try SecurityScopedBookmarkStore(fileURL: temporaryRoot.appendingPathComponent("bookmarks.json", isDirectory: false))
        } catch {
            XCTFail("store setup failed: \(error)")
            return
        }
        let diagnosticsStore = DiagnosticsStore()
        let coordinator: GameLibraryCoordinator
        do {
            coordinator = try GameLibraryCoordinator(
                libraryStore: libraryStore,
                bookmarkStore: bookmarkStore,
                diagnosticsStore: diagnosticsStore
            )
        } catch {
            XCTFail("coordinator init failed: \(error)")
            return
        }

        var staleRecord = GameRecord(
            title: "Pokemon Z V2",
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: sourceURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rgssXP),
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeXP,
            normalizationStatus: .normalized,
            certificationState: .candidate,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: nil,
            runtimeRecommendationReason: nil,
            compatibilityProfile: .default(pokemonEssentialsLikely: true)
        )
        staleRecord.runtimeProfile.screenSize = ScreenSize(width: 640, height: 480)

        do {
            try await libraryStore.save([staleRecord])
        } catch {
            XCTFail("store save failed: \(error)")
            return
        }

        let context: (record: GameRecord, request: LaunchRequest)
        do {
            context = try await coordinator.resolveLaunchContext(for: staleRecord)
        } catch {
            XCTFail("resolveLaunchContext failed: \(error)")
            return
        }

        XCTAssertEqual(context.record.runtimeBackend, .nativeMKXP)
        XCTAssertEqual(context.record.normalizationStatus, .notRequired)
        XCTAssertEqual(context.record.certificationState, .candidate)
        XCTAssertEqual(context.record.runtimeProfile.screenSize, ScreenSize(width: 512, height: 384))
        XCTAssertFalse(context.record.runtimeProfile.preferMetalRenderer)
        XCTAssertEqual(context.record.runtimeProfile.rgssFramePacingMode, .engineDefault)
        XCTAssertEqual(context.request.runtimeBackend, .nativeMKXP)
        XCTAssertFalse(context.request.runtimeProfile.preferMetalRenderer)
        XCTAssertEqual(context.request.runtimeProfile.rgssFramePacingMode, .engineDefault)
        XCTAssertNil(context.request.nativeXPDescriptor)
        let expectedSaveURL = try! AppPaths.savesDirectory.appendingPathComponent(staleRecord.id.uuidString, isDirectory: true)
        XCTAssertEqual(context.request.saveLocation.url.standardizedFileURL, expectedSaveURL.standardizedFileURL)
        let legacySaveURL = try! AppPaths.applicationSupportDirectory.appendingPathComponent(staleRecord.id.uuidString, isDirectory: true)
        let legacySavePath = legacySaveURL.path(percentEncoded: false).hasSuffix("/")
            ? String(legacySaveURL.path(percentEncoded: false).dropLast())
            : legacySaveURL.path(percentEncoded: false)
        let symlinkDestination = try! fm.destinationOfSymbolicLink(atPath: legacySavePath)
        let resolvedSymlink = URL(fileURLWithPath: symlinkDestination, relativeTo: legacySaveURL.deletingLastPathComponent()).standardizedFileURL
        XCTAssertEqual(resolvedSymlink, expectedSaveURL.standardizedFileURL)
    }

    func testAddGameAssignsCertifiedHelperProfilesForRemainingPokemonGames() async throws {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporaryRoot) }

        let libraryStore = try GameLibraryStore(fileURL: temporaryRoot.appendingPathComponent("library.json", isDirectory: false))
        let bookmarkStore = try SecurityScopedBookmarkStore(fileURL: temporaryRoot.appendingPathComponent("bookmarks.json", isDirectory: false))
        let diagnosticsStore = DiagnosticsStore()
        let coordinator = try GameLibraryCoordinator(
            libraryStore: libraryStore,
            bookmarkStore: bookmarkStore,
            diagnosticsStore: diagnosticsStore
        )

        struct Fixture {
            let folder: String
            let expectedRuby: RGSSRubyVersion
            let expectedScreenSize: ScreenSize
            let expectedFixedFramerate: Int?
            let expectedReason: String
            let makeProject: (URL) throws -> Void
        }

        let fixtures: [Fixture] = [
            Fixture(
                folder: "Pokemon Anil",
                expectedRuby: .ruby30,
                expectedScreenSize: ScreenSize(width: 512, height: 384),
                expectedFixedFramerate: 60,
                expectedReason: "Pokemon Añil certificado",
                makeProject: { try self.makePokemonAnilCertifiedProject(at: $0) }
            ),
            Fixture(
                folder: "Pokemon Iberia V2",
                expectedRuby: .ruby18,
                expectedScreenSize: ScreenSize(width: 640, height: 480),
                expectedFixedFramerate: 40,
                expectedReason: "Pokemon Iberia certificado",
                makeProject: { try self.makePokemonLukaCertifiedProject(at: $0, title: "Pokemon Iberia") }
            ),
            Fixture(
                folder: "Pokemon Opalo V2",
                expectedRuby: .ruby18,
                expectedScreenSize: ScreenSize(width: 640, height: 480),
                expectedFixedFramerate: 40,
                expectedReason: "Pokemon Opalo certificado",
                makeProject: { try self.makePokemonLukaCertifiedProject(at: $0, title: "Pokemon Opalo") }
            ),
            Fixture(
                folder: "POKEMON TITAN V2",
                expectedRuby: .ruby18,
                expectedScreenSize: ScreenSize(width: 640, height: 480),
                expectedFixedFramerate: 40,
                expectedReason: "Pokemon Titan certificado",
                makeProject: { try self.makePokemonLukaCertifiedProject(at: $0, title: "Pokemon Titan") }
            )
        ]

        var importedURLs: [URL] = []
        defer {
            for importedURL in importedURLs {
                try? fm.removeItem(at: importedURL)
            }
        }

        for fixture in fixtures {
            let sourceURL = temporaryRoot.appendingPathComponent(fixture.folder, isDirectory: true)
            try fixture.makeProject(sourceURL)

            let record = try await coordinator.addGame(from: sourceURL, mode: .imported)
            if let importedURL = record.importedURL {
                importedURLs.append(importedURL)
            }

            XCTAssertEqual(record.runtimeBackend, .nativeMKXP)
            XCTAssertEqual(record.normalizationStatus, .notRequired)
            XCTAssertEqual(record.certificationState, .candidate)
            XCTAssertEqual(record.runtimeProfile.rubyVersion, fixture.expectedRuby)
            XCTAssertEqual(record.recommendedRubyVersion, fixture.expectedRuby)
            XCTAssertEqual(record.runtimeProfile.screenSize, fixture.expectedScreenSize)
            XCTAssertFalse(record.runtimeProfile.useDownscale)
            XCTAssertTrue(record.runtimeProfile.preferMetalRenderer)
            XCTAssertTrue(record.runtimeProfile.fixedAspectRatio)
            XCTAssertEqual(record.runtimeProfile.rgssFramePacingMode, .custom)
            XCTAssertEqual(record.runtimeProfile.customFixedFramerate, fixture.expectedFixedFramerate)
            XCTAssertFalse(record.runtimeProfile.customSyncToRefreshrate)
            XCTAssertFalse(record.runtimeProfile.customVSync)
            XCTAssertFalse(record.runtimeProfile.customFrameSkip)
            XCTAssertTrue(record.compatibilityProfile.pokemonEssentialsFixes)
            XCTAssertTrue(record.compatibilityProfile.pokemonEssentialsParityOverlay)
            XCTAssertTrue(record.compatibilityProfile.pokemonInputOverride)
            XCTAssertTrue(record.compatibilityProfile.inoriTilemapFix)
            XCTAssertTrue(record.runtimeRecommendationReason?.contains(fixture.expectedReason.replacingOccurrences(of: "certificado", with: "candidato")) == true)

            let diagnostics = try await coordinator.diagnostics(for: record.id)
            XCTAssertNotNil(diagnostics.first(where: { $0.source == "pokemon_candidate_runtime_selected" }))
        }
    }

    func testPokemonZCertifiedLaunchPreparesReferenceRuntimeChain() async throws {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Z V2", isDirectory: true)
        try makePokemonZCertifiedProject(at: sourceURL)
        let gameID = UUID()
        let saveURL = temporaryRoot.appendingPathComponent("Saves", isDirectory: true)
        var runtimeProfile = RuntimeProfile.default(for: .rgssXP)
        runtimeProfile.screenSize = ScreenSize(width: 512, height: 384)
        runtimeProfile.preferMetalRenderer = false

        let request = LaunchRequest(
            gameID: gameID,
            gameTitle: "Pokemon Z",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: sourceURL,
            entrypointURL: nil,
            runtimeProfile: runtimeProfile,
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: .ruby18,
            runtimeRecommendationReason: "Pokemon Z certificado: runtime compatible macOS.",
            compatibilityProfile: .default(pokemonEssentialsLikely: true),
            rtpURL: nil,
            saveLocation: .sandbox(saveURL),
            nativeXPDescriptor: nil
        )

        let prepared = try await RGSSRuntimeSession().prepareLaunch(
            for: request,
            processEnvironment: [:]
        )
        let preloadNames = prepared.effectivePreloadScriptURLs.map(\.lastPathComponent)
        let postloadNames = prepared.effectivePostloadScriptURLs.map(\.lastPathComponent)
        let configData = try Data(contentsOf: prepared.configURL)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: configData) as? [String: Any])

        XCTAssertTrue(preloadNames.contains("ruby_classic_wrap.rb"))
        XCTAssertTrue(preloadNames.contains("mkxp_wrap.rb"))
        XCTAssertTrue(preloadNames.contains("win32_wrap.rb"))
        XCTAssertTrue(preloadNames.contains("pokemon_z_runtime_shims.rb"))
        XCTAssertTrue(preloadNames.contains("preload.rb"))
        XCTAssertEqual(postloadNames, [
            "pokemon_z_legacy_proc_return_postload.rb",
            "pokemon_z_native_tilemap_postload.rb",
            "pokemon_synchronized_static_autotile_sync_postload.rb"
        ])
        XCTAssertEqual(prepared.selectedRunnerVariant, .ruby30)
        XCTAssertEqual(prepared.environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"], "pokemon_z_standalone_parity")
        XCTAssertEqual(prepared.environment["MKXPZ_COMPAT_RUNTIME_FLAVOR"], "standalone_parity")
        XCTAssertEqual(config["defScreenW"] as? Int, 512)
        XCTAssertEqual(config["defScreenH"] as? Int, 384)
        XCTAssertEqual(config["gameScreenW"] as? Int, 512)
        XCTAssertEqual(config["gameScreenH"] as? Int, 384)
        XCTAssertEqual(config["fixedAspectRatio"] as? Bool, true)
        XCTAssertEqual(config["smoothScaling"] as? Int, 0)
        XCTAssertNil(config["preferMetalRenderer"])
        XCTAssertNil(config["fixedFramerate"])
        XCTAssertNil(config["frameSkip"])
        XCTAssertEqual((config["postloadScript"] as? [String])?.map {
            URL(fileURLWithPath: $0).lastPathComponent
        }, postloadNames)
        XCTAssertEqual(config["gameFolder"] as? String, sourceURL.path(percentEncoded: false))
        XCTAssertEqual(prepared.environment["MKXPZ_MACOS_METAL"], "0")
        XCTAssertEqual(prepared.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_PROFILE"], "standaloneParity")
        XCTAssertEqual(prepared.environment["MKXPZ_SAVE_ROOT"], saveURL.path(percentEncoded: false))
        XCTAssertEqual(prepared.environment["RPGMR_SAVE_ROOT"], saveURL.path(percentEncoded: false))
        XCTAssertEqual(prepared.environment["MKXPZ_SAVE_NAMESPACE"], gameID.uuidString)
        XCTAssertTrue(prepared.preflightDiagnostics.contains(where: {
            $0.source == "pokemon_z_candidate_runtime_selected"
        }))
        XCTAssertTrue(prepared.preflightDiagnostics.contains(where: {
            $0.source == "save_namespace_selected" &&
            $0.message.contains(gameID.uuidString)
        }))
        XCTAssertTrue(prepared.preflightDiagnostics.contains(where: {
            $0.source == "legacy_helper_config_isolated"
        }))
    }

    func testLoadGamesKeepsLegacySaveSymlinkDirectoryWithoutFailingRefresh() async {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        } catch {
            XCTFail("create temporary root failed: \(error)")
            return
        }
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Legacy Save Symlink Test", isDirectory: true)
        do {
            try makeXPProject(at: sourceURL, title: "Pokemon Legacy Save Symlink Test")
        } catch {
            XCTFail("makeXPProject failed: \(error)")
            return
        }

        let libraryStore: GameLibraryStore
        let bookmarkStore: SecurityScopedBookmarkStore
        do {
            libraryStore = try GameLibraryStore(fileURL: temporaryRoot.appendingPathComponent("library.json", isDirectory: false))
            bookmarkStore = try SecurityScopedBookmarkStore(fileURL: temporaryRoot.appendingPathComponent("bookmarks.json", isDirectory: false))
        } catch {
            XCTFail("store setup failed: \(error)")
            return
        }

        let diagnosticsStore = DiagnosticsStore()
        let coordinator: GameLibraryCoordinator
        do {
            coordinator = try GameLibraryCoordinator(
                libraryStore: libraryStore,
                bookmarkStore: bookmarkStore,
                diagnosticsStore: diagnosticsStore
            )
        } catch {
            XCTFail("coordinator init failed: \(error)")
            return
        }

        let record: GameRecord
        do {
            record = try await coordinator.addGame(from: sourceURL, mode: .imported)
        } catch {
            XCTFail("addGame failed: \(error)")
            return
        }
        defer {
            if let importedURL = record.importedURL {
                try? fm.removeItem(at: importedURL)
            }
        }

        let appSupportURL = try! AppPaths.applicationSupportDirectory
        let savesRootURL = try! AppPaths.savesDirectory
        let legacyURL = appSupportURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
        let canonicalURL = savesRootURL.appendingPathComponent(record.id.uuidString, isDirectory: true)

        try? fm.removeItem(at: legacyURL)
        try? fm.removeItem(at: canonicalURL)
        defer {
            try? fm.removeItem(at: legacyURL)
            try? fm.removeItem(at: canonicalURL)
        }

        do {
            try AppPaths.ensureDirectoryExists(at: canonicalURL)
            try fm.createSymbolicLink(
                atPath: String(legacyURL.path(percentEncoded: false).dropLast()),
                withDestinationPath: canonicalURL.path(percentEncoded: false)
            )
        } catch {
            XCTFail("legacy symlink setup failed: \(error)")
            return
        }

        let loaded: [GameRecord]
        do {
            loaded = try await coordinator.loadGames()
        } catch {
            XCTFail("loadGames failed: \(error)")
            return
        }

        XCTAssertEqual(loaded.count, 1)
        let symlinkDestination: String
        do {
            symlinkDestination = try fm.destinationOfSymbolicLink(atPath: String(legacyURL.path(percentEncoded: false).dropLast()))
        } catch {
            XCTFail("destinationOfSymbolicLink failed: \(error)")
            return
        }
        let resolvedSymlink = URL(fileURLWithPath: symlinkDestination, relativeTo: legacyURL.deletingLastPathComponent()).standardizedFileURL
        XCTAssertEqual(resolvedSymlink, canonicalURL.standardizedFileURL)
    }

    func testResolveLaunchContextQuarantinesLegacyImportedSaveFilesOutsideCanonicalSandbox() async {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        } catch {
            XCTFail("create temporary root failed: \(error)")
            return
        }
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Legacy Save Test", isDirectory: true)
        do {
            try makeXPProject(at: sourceURL, title: "Pokemon Legacy Save Test")
        } catch {
            XCTFail("makeXPProject failed: \(error)")
            return
        }

        let libraryStore: GameLibraryStore
        let bookmarkStore: SecurityScopedBookmarkStore
        do {
            libraryStore = try GameLibraryStore(fileURL: temporaryRoot.appendingPathComponent("library.json", isDirectory: false))
            bookmarkStore = try SecurityScopedBookmarkStore(fileURL: temporaryRoot.appendingPathComponent("bookmarks.json", isDirectory: false))
        } catch {
            XCTFail("store setup failed: \(error)")
            return
        }
        let diagnosticsStore = DiagnosticsStore()
        let coordinator: GameLibraryCoordinator
        do {
            coordinator = try GameLibraryCoordinator(
                libraryStore: libraryStore,
                bookmarkStore: bookmarkStore,
                diagnosticsStore: diagnosticsStore
            )
        } catch {
            XCTFail("coordinator init failed: \(error)")
            return
        }

        let record: GameRecord
        do {
            record = try await coordinator.addGame(from: sourceURL, mode: .imported)
        } catch {
            XCTFail("addGame failed: \(error)")
            return
        }
        defer {
            if let importedURL = record.importedURL {
                try? fm.removeItem(at: importedURL)
            }
        }

        let appSupportURL: URL
        let canonicalBaseURL: URL
        do {
            appSupportURL = try AppPaths.applicationSupportDirectory
            canonicalBaseURL = try AppPaths.savesDirectory
        } catch {
            XCTFail("AppPaths failed: \(error)")
            return
        }
        let legacyURL = appSupportURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
        let canonicalURL = canonicalBaseURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
        let archiveURL = appSupportURL
            .appendingPathComponent("LegacySaves", isDirectory: true)
            .appendingPathComponent(record.id.uuidString, isDirectory: true)

        try? fm.removeItem(at: legacyURL)
        try? fm.removeItem(at: canonicalURL)
        try? fm.removeItem(at: archiveURL)
        defer {
            try? fm.removeItem(at: legacyURL)
            try? fm.removeItem(at: canonicalURL)
            try? fm.removeItem(at: archiveURL)
        }

        do {
            try fm.createDirectory(at: legacyURL, withIntermediateDirectories: true)
            try AppPaths.ensureDirectoryExists(at: canonicalURL)
        } catch {
            XCTFail("save directory setup failed: \(error)")
            return
        }

        let staleSaveURL = legacyURL.appendingPathComponent("Partida 1.rxdata", isDirectory: false)
        let legacyConfigURL = legacyURL.appendingPathComponent("mkxp.conf", isDirectory: false)
        do {
            try Data("legacy-save".utf8).write(to: staleSaveURL, options: .atomic)
            try Data("legacy-config".utf8).write(to: legacyConfigURL, options: .atomic)
        } catch {
            XCTFail("seed save setup failed: \(error)")
            return
        }

        let context: (record: GameRecord, request: LaunchRequest)
        do {
            context = try await coordinator.resolveLaunchContext(for: record)
        } catch {
            XCTFail("resolveLaunchContext failed: \(error)")
            return
        }
        XCTAssertEqual(context.request.saveLocation.url.standardizedFileURL, canonicalURL.standardizedFileURL)

        let symlinkDestination: String
        let legacyFilesystemPath = legacyURL.path(percentEncoded: false).hasSuffix("/")
            ? String(legacyURL.path(percentEncoded: false).dropLast())
            : legacyURL.path(percentEncoded: false)
        do {
            symlinkDestination = try fm.destinationOfSymbolicLink(atPath: legacyFilesystemPath)
        } catch {
            XCTFail("destinationOfSymbolicLink failed: \(error)")
            return
        }
        let resolvedSymlink = URL(fileURLWithPath: symlinkDestination, relativeTo: legacyURL.deletingLastPathComponent()).standardizedFileURL
        XCTAssertEqual(resolvedSymlink, canonicalURL.standardizedFileURL)

        XCTAssertTrue(fm.fileExists(atPath: archiveURL.appendingPathComponent("Partida 1.rxdata", isDirectory: false).path(percentEncoded: false)))
        XCTAssertFalse(fm.fileExists(atPath: canonicalURL.appendingPathComponent("Partida 1.rxdata", isDirectory: false).path(percentEncoded: false)))
        XCTAssertTrue(fm.fileExists(atPath: canonicalURL.appendingPathComponent("mkxp.conf", isDirectory: false).path(percentEncoded: false)))

        let diagnostics: [RuntimeDiagnostics]
        do {
            diagnostics = try await coordinator.diagnostics(for: record.id)
        } catch {
            XCTFail("diagnostics load failed: \(error)")
            return
        }
        XCTAssertNotNil(diagnostics.first(where: {
            $0.source == "legacy_save_quarantined" &&
            $0.message.contains("Partida 1.rxdata")
        }))
    }

    func testResolveLaunchContextRelocatesBundledImportedRootSaveArtifactsIntoCanonicalSandbox() async {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        } catch {
            XCTFail("create temporary root failed: \(error)")
            return
        }
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Bundled Save Test", isDirectory: true)
        do {
            try makeXPProject(at: sourceURL, title: "Pokemon Bundled Save Test")
        } catch {
            XCTFail("makeXPProject failed: \(error)")
            return
        }

        let libraryStore: GameLibraryStore
        let bookmarkStore: SecurityScopedBookmarkStore
        do {
            libraryStore = try GameLibraryStore(fileURL: temporaryRoot.appendingPathComponent("library.json", isDirectory: false))
            bookmarkStore = try SecurityScopedBookmarkStore(fileURL: temporaryRoot.appendingPathComponent("bookmarks.json", isDirectory: false))
        } catch {
            XCTFail("store setup failed: \(error)")
            return
        }
        let diagnosticsStore = DiagnosticsStore()
        let coordinator: GameLibraryCoordinator
        do {
            coordinator = try GameLibraryCoordinator(
                libraryStore: libraryStore,
                bookmarkStore: bookmarkStore,
                diagnosticsStore: diagnosticsStore
            )
        } catch {
            XCTFail("coordinator init failed: \(error)")
            return
        }

        let record: GameRecord
        do {
            record = try await coordinator.addGame(from: sourceURL, mode: .imported)
        } catch {
            XCTFail("addGame failed: \(error)")
            return
        }
        defer {
            if let importedURL = record.importedURL {
                try? fm.removeItem(at: importedURL)
            }
        }

        let importedURL = try! XCTUnwrap(record.importedURL)
        let bundledSaveURL = importedURL.appendingPathComponent("Game.rxdata", isDirectory: false)
        let bundledMarkerURL = importedURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        do {
            try Data("bundled-save".utf8).write(to: bundledSaveURL, options: .atomic)
            try Data("2\nfalse".utf8).write(to: bundledMarkerURL, options: .atomic)
        } catch {
            XCTFail("seed bundled save failed: \(error)")
            return
        }

        let canonicalBaseURL = try! AppPaths.savesDirectory
        let canonicalURL = canonicalBaseURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
        try? fm.removeItem(at: canonicalURL)
        defer { try? fm.removeItem(at: canonicalURL) }

        do {
            _ = try await coordinator.resolveLaunchContext(for: record)
        } catch {
            XCTFail("resolveLaunchContext failed: \(error)")
            return
        }

        let canonicalSaveURL = canonicalURL.appendingPathComponent("Game.rxdata", isDirectory: false)
        let canonicalMarkerURL = canonicalURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        XCTAssertTrue(fm.fileExists(atPath: canonicalSaveURL.path(percentEncoded: false)))
        XCTAssertTrue(fm.fileExists(atPath: canonicalMarkerURL.path(percentEncoded: false)))

        let bundledSaveLinkPath = bundledSaveURL.path(percentEncoded: false)
        let bundledMarkerLinkPath = bundledMarkerURL.path(percentEncoded: false)
        XCTAssertNoThrow(try fm.destinationOfSymbolicLink(atPath: bundledSaveLinkPath))
        XCTAssertNoThrow(try fm.destinationOfSymbolicLink(atPath: bundledMarkerLinkPath))

        let diagnostics: [RuntimeDiagnostics]
        do {
            diagnostics = try await coordinator.diagnostics(for: record.id)
        } catch {
            XCTFail("diagnostics load failed: \(error)")
            return
        }
        XCTAssertNotNil(diagnostics.first(where: {
            $0.source == "bundled_save_payload_relocated" &&
            $0.message.contains("Game.rxdata") &&
            $0.message.contains("LastSave.dat")
        }))
        XCTAssertNotNil(diagnostics.first(where: { $0.source == "save_root_normalized" }))
    }

    func testResolveLaunchContextQuarantinesStaleBundledLastSaveMarkerWithoutPayload() async {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        } catch {
            XCTFail("create temporary root failed: \(error)")
            return
        }
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Bundled Marker Test", isDirectory: true)
        do {
            try makeXPProject(at: sourceURL, title: "Pokemon Bundled Marker Test")
        } catch {
            XCTFail("makeXPProject failed: \(error)")
            return
        }

        let libraryStore: GameLibraryStore
        let bookmarkStore: SecurityScopedBookmarkStore
        do {
            libraryStore = try GameLibraryStore(fileURL: temporaryRoot.appendingPathComponent("library.json", isDirectory: false))
            bookmarkStore = try SecurityScopedBookmarkStore(fileURL: temporaryRoot.appendingPathComponent("bookmarks.json", isDirectory: false))
        } catch {
            XCTFail("store setup failed: \(error)")
            return
        }
        let diagnosticsStore = DiagnosticsStore()
        let coordinator: GameLibraryCoordinator
        do {
            coordinator = try GameLibraryCoordinator(
                libraryStore: libraryStore,
                bookmarkStore: bookmarkStore,
                diagnosticsStore: diagnosticsStore
            )
        } catch {
            XCTFail("coordinator init failed: \(error)")
            return
        }

        let record: GameRecord
        do {
            record = try await coordinator.addGame(from: sourceURL, mode: .imported)
        } catch {
            XCTFail("addGame failed: \(error)")
            return
        }
        defer {
            if let importedURL = record.importedURL {
                try? fm.removeItem(at: importedURL)
            }
        }

        let importedURL = try! XCTUnwrap(record.importedURL)
        let bundledMarkerURL = importedURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        do {
            try Data("3\nfalse".utf8).write(to: bundledMarkerURL, options: .atomic)
        } catch {
            XCTFail("seed stale marker failed: \(error)")
            return
        }

        let appSupportURL = try! AppPaths.applicationSupportDirectory
        let canonicalBaseURL = try! AppPaths.savesDirectory
        let canonicalURL = canonicalBaseURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
        let archiveURL = appSupportURL
            .appendingPathComponent("LegacySaves", isDirectory: true)
            .appendingPathComponent(record.id.uuidString, isDirectory: true)
            .appendingPathComponent("BundledImportedSaves", isDirectory: true)
        try? fm.removeItem(at: canonicalURL)
        defer { try? fm.removeItem(at: canonicalURL) }
        try? fm.removeItem(at: archiveURL)
        defer { try? fm.removeItem(at: archiveURL) }

        do {
            _ = try await coordinator.resolveLaunchContext(for: record)
        } catch {
            XCTFail("resolveLaunchContext failed: \(error)")
            return
        }

        XCTAssertFalse(fm.fileExists(atPath: bundledMarkerURL.path(percentEncoded: false)))
        XCTAssertTrue(fm.fileExists(atPath: archiveURL.appendingPathComponent("LastSave.dat", isDirectory: false).path(percentEncoded: false)))
        XCTAssertThrowsError(try fm.destinationOfSymbolicLink(atPath: bundledMarkerURL.path(percentEncoded: false)))

        let diagnostics: [RuntimeDiagnostics]
        do {
            diagnostics = try await coordinator.diagnostics(for: record.id)
        } catch {
            XCTFail("diagnostics load failed: \(error)")
            return
        }
        XCTAssertNotNil(diagnostics.first(where: {
            $0.source == "bundled_save_marker_archived" &&
            $0.message.contains("LastSave.dat")
        }))
        XCTAssertNotNil(diagnostics.first(where: { $0.source == "save_root_marker_removed" }))
    }

    func testResolveLaunchContextArchivesCanonicalLastSaveMarkerWhenNoPayloadExists() async {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        } catch {
            XCTFail("create temporary root failed: \(error)")
            return
        }
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Canonical Marker Test", isDirectory: true)
        do {
            try makeXPProject(at: sourceURL, title: "Pokemon Canonical Marker Test")
        } catch {
            XCTFail("makeXPProject failed: \(error)")
            return
        }

        let libraryStore: GameLibraryStore
        let bookmarkStore: SecurityScopedBookmarkStore
        do {
            libraryStore = try GameLibraryStore(fileURL: temporaryRoot.appendingPathComponent("library.json", isDirectory: false))
            bookmarkStore = try SecurityScopedBookmarkStore(fileURL: temporaryRoot.appendingPathComponent("bookmarks.json", isDirectory: false))
        } catch {
            XCTFail("store setup failed: \(error)")
            return
        }
        let diagnosticsStore = DiagnosticsStore()
        let coordinator: GameLibraryCoordinator
        do {
            coordinator = try GameLibraryCoordinator(
                libraryStore: libraryStore,
                bookmarkStore: bookmarkStore,
                diagnosticsStore: diagnosticsStore
            )
        } catch {
            XCTFail("coordinator init failed: \(error)")
            return
        }

        let record: GameRecord
        do {
            record = try await coordinator.addGame(from: sourceURL, mode: .imported)
        } catch {
            XCTFail("addGame failed: \(error)")
            return
        }
        defer {
            if let importedURL = record.importedURL {
                try? fm.removeItem(at: importedURL)
            }
        }

        let appSupportURL = try! AppPaths.applicationSupportDirectory
        let canonicalBaseURL = try! AppPaths.savesDirectory
        let canonicalURL = canonicalBaseURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
        let canonicalMarkerURL = canonicalURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        let archiveURL = appSupportURL
            .appendingPathComponent("LegacySaves", isDirectory: true)
            .appendingPathComponent(record.id.uuidString, isDirectory: true)
            .appendingPathComponent("CanonicalSaveMarkers", isDirectory: true)
        try? fm.removeItem(at: canonicalURL)
        try? fm.removeItem(at: archiveURL)
        defer {
            try? fm.removeItem(at: canonicalURL)
            try? fm.removeItem(at: archiveURL)
        }

        do {
            try AppPaths.ensureDirectoryExists(at: canonicalURL)
            try Data("3\nfalse".utf8).write(to: canonicalMarkerURL, options: .atomic)
        } catch {
            XCTFail("seed canonical marker failed: \(error)")
            return
        }

        do {
            _ = try await coordinator.resolveLaunchContext(for: record)
        } catch {
            XCTFail("resolveLaunchContext failed: \(error)")
            return
        }

        XCTAssertFalse(fm.fileExists(atPath: canonicalMarkerURL.path(percentEncoded: false)))
        XCTAssertTrue(fm.fileExists(atPath: archiveURL.appendingPathComponent("LastSave.dat", isDirectory: false).path(percentEncoded: false)))

        let diagnostics: [RuntimeDiagnostics]
        do {
            diagnostics = try await coordinator.diagnostics(for: record.id)
        } catch {
            XCTFail("diagnostics load failed: \(error)")
            return
        }
        XCTAssertNotNil(diagnostics.first(where: {
            $0.source == "sandbox_save_marker_archived" &&
            $0.message.contains("LastSave.dat")
        }))
    }

    func testResolveLaunchContextQuarantinesCrossGameSandboxSavePayload() async {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        } catch {
            XCTFail("create temporary root failed: \(error)")
            return
        }
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Iberia", isDirectory: true)
        do {
            try makeXPProject(at: sourceURL, title: "Pokemon Iberia")
        } catch {
            XCTFail("makeXPProject failed: \(error)")
            return
        }

        let libraryStore: GameLibraryStore
        let bookmarkStore: SecurityScopedBookmarkStore
        do {
            libraryStore = try GameLibraryStore(fileURL: temporaryRoot.appendingPathComponent("library.json", isDirectory: false))
            bookmarkStore = try SecurityScopedBookmarkStore(fileURL: temporaryRoot.appendingPathComponent("bookmarks.json", isDirectory: false))
        } catch {
            XCTFail("store setup failed: \(error)")
            return
        }
        let diagnosticsStore = DiagnosticsStore()
        let coordinator: GameLibraryCoordinator
        do {
            coordinator = try GameLibraryCoordinator(
                libraryStore: libraryStore,
                bookmarkStore: bookmarkStore,
                diagnosticsStore: diagnosticsStore
            )
        } catch {
            XCTFail("coordinator init failed: \(error)")
            return
        }

        let record: GameRecord
        do {
            record = try await coordinator.addGame(from: sourceURL, mode: .imported)
        } catch {
            XCTFail("addGame failed: \(error)")
            return
        }
        defer {
            if let importedURL = record.importedURL {
                try? fm.removeItem(at: importedURL)
            }
        }

        let canonicalBaseURL = try! AppPaths.savesDirectory
        let canonicalURL = canonicalBaseURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
        let suspiciousSaveURL = canonicalURL.appendingPathComponent("Game.rxdata", isDirectory: false)
        let suspiciousMarkerURL = canonicalURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        let quarantineURL = canonicalBaseURL
            .appendingPathComponent("_Quarantine", isDirectory: true)
            .appendingPathComponent(record.id.uuidString, isDirectory: true)
        try? fm.removeItem(at: canonicalURL)
        try? fm.removeItem(at: quarantineURL)
        defer {
            try? fm.removeItem(at: canonicalURL)
            try? fm.removeItem(at: quarantineURL)
        }

        do {
            // Another game's save, inside the folder that was imported.
            let importedURL = try XCTUnwrap(record.importedURL)
            try Data("Pokemon Z save payload".utf8)
                .write(to: importedURL.appendingPathComponent("Game.rxdata"), options: .atomic)
            try Data("1\nfalse".utf8).write(to: importedURL.appendingPathComponent("LastSave.dat"), options: .atomic)
            _ = try await coordinator.resolveLaunchContext(for: record)
        } catch {
            XCTFail("resolveLaunchContext failed: \(error)")
            return
        }

        XCTAssertFalse(fm.fileExists(atPath: suspiciousSaveURL.path(percentEncoded: false)))
        XCTAssertFalse(fm.fileExists(atPath: suspiciousMarkerURL.path(percentEncoded: false)))
        let quarantinedFiles = (fm.enumerator(at: quarantineURL, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }) ?? []
        XCTAssertTrue(quarantinedFiles.contains(where: { $0.lastPathComponent == "Game.rxdata" }))
        XCTAssertTrue(quarantinedFiles.contains(where: { $0.lastPathComponent == "LastSave.dat" }))

        let diagnostics: [RuntimeDiagnostics]
        do {
            diagnostics = try await coordinator.diagnostics(for: record.id)
        } catch {
            XCTFail("diagnostics load failed: \(error)")
            return
        }
        XCTAssertNotNil(diagnostics.first(where: {
            $0.source == "save_cross_game_blocked" &&
            $0.message.contains("Game.rxdata")
        }))
    }

    func testLoadGamesNormalizesImportedLastSaveMarkerIntoSandboxSymlink() async {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("GameLibraryCoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        } catch {
            XCTFail("create temporary root failed: \(error)")
            return
        }
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Load Games Save Test", isDirectory: true)
        do {
            try makeXPProject(at: sourceURL, title: "Pokemon Load Games Save Test")
        } catch {
            XCTFail("makeXPProject failed: \(error)")
            return
        }

        let libraryStore: GameLibraryStore
        let bookmarkStore: SecurityScopedBookmarkStore
        do {
            libraryStore = try GameLibraryStore(fileURL: temporaryRoot.appendingPathComponent("library.json", isDirectory: false))
            bookmarkStore = try SecurityScopedBookmarkStore(fileURL: temporaryRoot.appendingPathComponent("bookmarks.json", isDirectory: false))
        } catch {
            XCTFail("store setup failed: \(error)")
            return
        }
        let diagnosticsStore = DiagnosticsStore()
        let coordinator: GameLibraryCoordinator
        do {
            coordinator = try GameLibraryCoordinator(
                libraryStore: libraryStore,
                bookmarkStore: bookmarkStore,
                diagnosticsStore: diagnosticsStore
            )
        } catch {
            XCTFail("coordinator init failed: \(error)")
            return
        }

        let record: GameRecord
        do {
            record = try await coordinator.addGame(from: sourceURL, mode: .imported)
        } catch {
            XCTFail("addGame failed: \(error)")
            return
        }
        defer {
            if let importedURL = record.importedURL {
                try? fm.removeItem(at: importedURL)
            }
        }

        let importedURL = try! XCTUnwrap(record.importedURL)
        let bundledMarkerURL = importedURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        do {
            try Data("2\nfalse".utf8).write(to: bundledMarkerURL, options: .atomic)
        } catch {
            XCTFail("seed bundled marker failed: \(error)")
            return
        }

        do {
            _ = try await coordinator.loadGames()
        } catch {
            XCTFail("loadGames failed: \(error)")
            return
        }

        XCTAssertFalse(fm.fileExists(atPath: bundledMarkerURL.path(percentEncoded: false)))
        XCTAssertThrowsError(try fm.destinationOfSymbolicLink(atPath: bundledMarkerURL.path(percentEncoded: false)))

        let diagnostics: [RuntimeDiagnostics]
        do {
            diagnostics = try await coordinator.diagnostics(for: record.id)
        } catch {
            XCTFail("diagnostics load failed: \(error)")
            return
        }
        XCTAssertNotNil(diagnostics.first(where: { $0.source == "save_root_marker_removed" }))
    }

    func testRuntimeBackendDecodesLegacyNameAndEncodesNativeMKXPName() throws {
        let decoder = JSONDecoder()
        let legacy = try decoder.decode(RuntimeBackend.self, from: Data(#""legacyRGSSHelper""#.utf8))
        XCTAssertEqual(legacy, .nativeMKXP)

        let encoded = try JSONEncoder().encode(legacy)
        XCTAssertEqual(String(decoding: encoded, as: UTF8.self), #""nativeMKXP""#)
    }

    func testPublicBuildLaunchesStoredNativeXPRecordWithMKXP() async throws {
        XCTAssertFalse(RuntimeBackend.isNativeXPAvailable)
        XCTAssertFalse(RuntimeBackend.nativeXP.usesNativeXPFoundation)
        XCTAssertEqual(RuntimeBackend.nativeXP.normalized(for: .rgssXP, runtimeKind: .rgss), .nativeMKXP)

        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-NativeXPFallback-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Game", isDirectory: true)
        try makeXPProject(at: sourceURL, title: "Lab XP Game")
        let appPaths = try AppPaths(
            applicationSupportRoot: root.appendingPathComponent("ApplicationSupport", isDirectory: true),
            environment: [:]
        )

        // A library saved by a lab build still names the NativeXP backend.
        let labRecord = GameRecord(
            title: "Lab XP Game",
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: sourceURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rgssXP),
            runtimeBackend: .nativeXP,
            normalizationStatus: .normalized,
            certificationState: .candidate,
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        let libraryStore = try GameLibraryStore(fileURL: appPaths.libraryFileURL)
        try await libraryStore.save([labRecord])
        let libraryJSON = try String(contentsOf: appPaths.libraryFileURL, encoding: .utf8)
        XCTAssertTrue(libraryJSON.contains(#""runtimeBackend" : "nativeXP""#))

        let storedRecords = try await libraryStore.load()
        let stored = try XCTUnwrap(storedRecords.first)
        XCTAssertEqual(stored.runtimeBackend, .nativeXP)

        let coordinator = try GameLibraryCoordinator(
            libraryStore: libraryStore,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: appPaths.bookmarksFileURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: appPaths.diagnosticsDirectoryURL),
            appPaths: appPaths
        )
        let context = try await coordinator.resolveLaunchContext(for: stored)

        XCTAssertEqual(context.record.runtimeBackend, .nativeMKXP)
        XCTAssertEqual(context.record.normalizationStatus, .notRequired)
        XCTAssertEqual(context.request.runtimeKind, .rgss)
        XCTAssertEqual(context.request.runtimeBackend, .nativeMKXP)
        XCTAssertNil(context.request.nativeXPDescriptor)
        let persistedRecords = try await libraryStore.load()
        XCTAssertEqual(persistedRecords.first?.runtimeBackend, .nativeMKXP)
    }

    func testAppPathsUsesExplicitAndEnvironmentRootsWithoutTouchingRealApplicationSupport() throws {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("AppPathsTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: temporaryRoot) }

        let explicitRoot = temporaryRoot.appendingPathComponent("explicit", isDirectory: true)
        let explicit = try AppPaths(applicationSupportRoot: explicitRoot)
        XCTAssertEqual(explicit.rootURL, explicitRoot.standardizedFileURL)
        XCTAssertTrue(try explicit.savesDirectoryURL.path.hasPrefix(explicitRoot.path))
        XCTAssertTrue(try explicit.certificationsDirectoryURL.path.hasPrefix(explicitRoot.path))

        let environmentRoot = temporaryRoot.appendingPathComponent("environment", isDirectory: true)
        let environment = try AppPaths(environment: [
            AppPaths.applicationSupportRootEnvironmentKey: environmentRoot.path
        ])
        XCTAssertEqual(environment.rootURL, environmentRoot.standardizedFileURL)
        XCTAssertEqual(environment.libraryFileURL.deletingLastPathComponent(), environmentRoot.standardizedFileURL)
    }

    func testAppPathsDefaultsToProcessTemporarySandboxUnderXCTest() throws {
        let paths = try AppPaths(environment: [
            "XCTestConfigurationFilePath": "/tmp/RPGMakerRunnerTests.xctestconfiguration"
        ])

        let temporaryRoot = FileManager.default.temporaryDirectory.standardizedFileURL.path
        XCTAssertTrue(paths.rootURL.path.hasPrefix(temporaryRoot))
        XCTAssertTrue(paths.rootURL.lastPathComponent.hasPrefix("RPGMakerRunner-XCTest-"))
        XCTAssertFalse(paths.rootURL.path.contains("/Library/Application Support/"))
    }

    func testCertificationRequiresCompleteReportAndInvalidatesWhenFingerprintChanges() async throws {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("CertificationTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Z Candidate", isDirectory: true)
        try makePokemonZCertifiedProject(at: sourceURL)
        let markerURL = sourceURL.appendingPathComponent("certification-marker.txt", isDirectory: false)
        try "game-v1".write(to: markerURL, atomically: true, encoding: .utf8)

        let appPaths = try AppPaths(applicationSupportRoot: temporaryRoot.appendingPathComponent("support", isDirectory: true))
        let coordinator = try GameLibraryCoordinator(
            appPaths: appPaths,
            certificationFingerprintProvider: { record, rootURL in
                let marker = try String(
                    contentsOf: rootURL.appendingPathComponent("certification-marker.txt", isDirectory: false),
                    encoding: .utf8
                )
                return GameCertificationFingerprint(
                    game: marker,
                    profile: record.runtimeProfile.rubyVersion.rawValue,
                    helper: "helper-v1",
                    app: "app-v1"
                )
            }
        )
        let candidate = try await coordinator.addGame(from: sourceURL, mode: .external)
        XCTAssertEqual(candidate.certificationState, .candidate)
        XCTAssertEqual(candidate.runtimeBackend, .nativeMKXP)

        let fingerprint = try await coordinator.currentCertificationFingerprint(for: candidate)
        let report = makePassingCertificationReport(game: candidate, fingerprint: fingerprint)
        let certified = try await coordinator.submitCertificationReport(report)
        XCTAssertEqual(certified.certificationState, .certified)
        let storedPassedReport = try await coordinator.certificationReport(for: candidate.id)
        XCTAssertEqual(storedPassedReport?.result, .passed)

        try "game-v2".write(to: markerURL, atomically: true, encoding: .utf8)
        let refreshed = try await coordinator.loadGames()
        XCTAssertEqual(refreshed.first?.certificationState, .candidate)
        let invalidated = try await coordinator.certificationReport(for: candidate.id)
        XCTAssertEqual(invalidated?.result, .invalidated)
        XCTAssertNotNil(invalidated?.invalidationReason)

        let saveRoot = try appPaths.savesDirectoryURL
        XCTAssertTrue(saveRoot.path.hasPrefix(temporaryRoot.path))
    }

    func testIncompletePassedReportCannotCertifyCandidate() async throws {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("CertificationTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Z Candidate", isDirectory: true)
        try makePokemonZCertifiedProject(at: sourceURL)
        let appPaths = try AppPaths(applicationSupportRoot: temporaryRoot.appendingPathComponent("support", isDirectory: true))
        let stableFingerprint = GameCertificationFingerprint(
            game: "game-v1", profile: "profile-v1", helper: "helper-v1", app: "app-v1"
        )
        let coordinator = try GameLibraryCoordinator(
            appPaths: appPaths,
            certificationFingerprintProvider: { _, _ in stableFingerprint }
        )
        let candidate = try await coordinator.addGame(from: sourceURL, mode: .external)
        var report = makePassingCertificationReport(game: candidate, fingerprint: stableFingerprint)
        report.evidence.manualPassed = false

        let result = try await coordinator.submitCertificationReport(report)
        XCTAssertEqual(result.certificationState, .candidate)
        let storedInvalidReport = try await coordinator.certificationReport(for: candidate.id)
        XCTAssertEqual(storedInvalidReport?.result, .invalidated)
    }

    func testLoadGamesDoesNotFingerprintAnAlreadyInvalidatedReport() async throws {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("InvalidatedCertificationLoad-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Z Candidate", isDirectory: true)
        try makePokemonZCertifiedProject(at: sourceURL)
        let appPaths = try AppPaths(
            applicationSupportRoot: temporaryRoot.appendingPathComponent("support", isDirectory: true)
        )
        let stableFingerprint = GameCertificationFingerprint(
            game: "game-v1",
            profile: "profile-v1",
            helper: "helper-v1",
            app: "app-v1"
        )
        let seedCoordinator = try GameLibraryCoordinator(
            appPaths: appPaths,
            certificationFingerprintProvider: { _, _ in stableFingerprint }
        )
        let candidate = try await seedCoordinator.addGame(from: sourceURL, mode: .external)
        let invalidatedReport = makePassingCertificationReport(
            game: candidate,
            fingerprint: stableFingerprint
        ).invalidated(reason: "invalidated fixture")
        let persisted = try await seedCoordinator.submitCertificationReport(invalidatedReport)
        XCTAssertEqual(persisted.certificationState, .candidate)

        let loadingCoordinator = try GameLibraryCoordinator(
            appPaths: appPaths,
            certificationFingerprintProvider: { _, _ in
                throw UnexpectedCertificationFingerprintError.invoked
            }
        )
        let loaded = try await loadingCoordinator.loadGames()
        let storedReport = try await loadingCoordinator.certificationReport(for: candidate.id)

        XCTAssertEqual(loaded.first?.id, candidate.id)
        XCTAssertEqual(loaded.first?.certificationState, .candidate)
        XCTAssertEqual(storedReport?.result, .invalidated)
    }

    func testSaveMigrationRollsBackAfterMoveAndKeepsTimestampedBackupIsolatedByGameID() async throws {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("SaveMigrationMoveRollback-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Transaction Move", isDirectory: true)
        try makeXPProject(at: sourceURL, title: "Pokemon Transaction Move")
        let appPaths = try AppPaths(
            applicationSupportRoot: temporaryRoot.appendingPathComponent("support", isDirectory: true)
        )
        let coordinator = try GameLibraryCoordinator(
            appPaths: appPaths,
            _testingSaveMigrationFaultInjector: { point in
                if point == .afterMove {
                    throw InjectedSaveMigrationFailure.afterMove
                }
            }
        )
        let record = try await coordinator.addGame(from: sourceURL, mode: .imported)
        let canonicalURL = try appPaths.savesDirectoryURL
            .appendingPathComponent(record.id.uuidString, isDirectory: true)
        let legacyURL = appPaths.rootURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
        try fm.createDirectory(at: canonicalURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: legacyURL, withIntermediateDirectories: true)
        try Data("canonical-before".utf8).write(
            to: canonicalURL.appendingPathComponent("sentinel.txt"),
            options: .atomic
        )
        let legacySaveURL = legacyURL.appendingPathComponent("Partida 1.rxdata")
        try Data("legacy-before".utf8).write(to: legacySaveURL, options: .atomic)

        let otherGameID = UUID()
        let otherGameURL = try appPaths.savesDirectoryURL
            .appendingPathComponent(otherGameID.uuidString, isDirectory: true)
        try fm.createDirectory(at: otherGameURL, withIntermediateDirectories: true)
        let otherSaveURL = otherGameURL.appendingPathComponent("Game.rxdata")
        try Data("other-game".utf8).write(to: otherSaveURL, options: .atomic)

        do {
            _ = try await coordinator.resolveLaunchContext(for: record)
            XCTFail("La inyección después del movimiento debía abortar la migración")
        } catch {
            XCTAssertEqual(error as? InjectedSaveMigrationFailure, .afterMove)
        }

        XCTAssertEqual(try Data(contentsOf: legacySaveURL), Data("legacy-before".utf8))
        XCTAssertEqual(
            try Data(contentsOf: canonicalURL.appendingPathComponent("sentinel.txt")),
            Data("canonical-before".utf8)
        )
        XCTAssertEqual(try Data(contentsOf: otherSaveURL), Data("other-game".utf8))
        XCTAssertThrowsError(try fm.destinationOfSymbolicLink(atPath: legacyURL.path))

        let backupGameURL = appPaths.rootURL
            .appendingPathComponent("SaveMigrationBackups", isDirectory: true)
            .appendingPathComponent(record.id.uuidString, isDirectory: true)
        let backupTransactions = try fm.contentsOfDirectory(at: backupGameURL, includingPropertiesForKeys: nil)
        XCTAssertEqual(backupTransactions.count, 1)
        let manifestData = try Data(
            contentsOf: backupTransactions[0].appendingPathComponent("manifest.json", isDirectory: false)
        )
        let manifest = try XCTUnwrap(try JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        XCTAssertEqual(manifest["state"] as? String, "rolledBack")
        XCTAssertEqual(manifest["gameID"] as? String, record.id.uuidString)
        XCTAssertFalse(
            fm.fileExists(
                atPath: appPaths.rootURL
                    .appendingPathComponent("SaveMigrationBackups", isDirectory: true)
                    .appendingPathComponent(otherGameID.uuidString, isDirectory: true)
                    .path
            )
        )
        let stagingGameURL = appPaths.rootURL
            .appendingPathComponent("SaveMigrationStaging", isDirectory: true)
            .appendingPathComponent(record.id.uuidString, isDirectory: true)
        let activeStaging = (try? fm.contentsOfDirectory(at: stagingGameURL, includingPropertiesForKeys: nil)) ?? []
        XCTAssertTrue(activeStaging.isEmpty)
    }

    func testSaveMigrationRollsBackMovedImportedArtifactsAndAliases() async throws {
        let fm = FileManager.default
        let temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("SaveMigrationAliasRollback-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporaryRoot) }

        let sourceURL = temporaryRoot.appendingPathComponent("Pokemon Transaction Alias", isDirectory: true)
        try makeXPProject(at: sourceURL, title: "Pokemon Transaction Alias")
        let appPaths = try AppPaths(
            applicationSupportRoot: temporaryRoot.appendingPathComponent("support", isDirectory: true)
        )
        let coordinator = try GameLibraryCoordinator(
            appPaths: appPaths,
            _testingSaveMigrationFaultInjector: { point in
                if point == .afterAlias {
                    throw InjectedSaveMigrationFailure.afterAlias
                }
            }
        )
        let record = try await coordinator.addGame(from: sourceURL, mode: .imported)
        let importedURL = try XCTUnwrap(record.importedURL)
        let canonicalURL = try appPaths.savesDirectoryURL
            .appendingPathComponent(record.id.uuidString, isDirectory: true)
        try fm.createDirectory(at: canonicalURL, withIntermediateDirectories: true)
        let legacyURL = appPaths.rootURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
        try fm.createSymbolicLink(at: legacyURL, withDestinationURL: canonicalURL)

        let gameSaveURL = importedURL.appendingPathComponent("Game.rxdata")
        let markerURL = importedURL.appendingPathComponent("LastSave.dat")
        try Data("imported-save-before".utf8).write(to: gameSaveURL, options: .atomic)
        try Data("1\nfalse".utf8).write(to: markerURL, options: .atomic)

        do {
            _ = try await coordinator.resolveLaunchContext(for: record)
            XCTFail("La inyección después del alias debía abortar la migración")
        } catch {
            XCTAssertEqual(error as? InjectedSaveMigrationFailure, .afterAlias)
        }

        XCTAssertEqual(try Data(contentsOf: gameSaveURL), Data("imported-save-before".utf8))
        XCTAssertEqual(try Data(contentsOf: markerURL), Data("1\nfalse".utf8))
        XCTAssertFalse((try gameSaveURL.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink ?? false)
        XCTAssertFalse((try markerURL.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink ?? false)
        // Only the copy made before moving anything.
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: canonicalURL.path), ["Game.rxdata"])
        XCTAssertEqual(
            try Data(contentsOf: canonicalURL.appendingPathComponent("Game.rxdata")), Data("imported-save-before".utf8)
        )

        let backupGameURL = appPaths.rootURL
            .appendingPathComponent("SaveMigrationBackups", isDirectory: true)
            .appendingPathComponent(record.id.uuidString, isDirectory: true)
        let backupTransactions = try fm.contentsOfDirectory(at: backupGameURL, includingPropertiesForKeys: nil)
        XCTAssertEqual(backupTransactions.count, 1)
        let manifestData = try Data(
            contentsOf: backupTransactions[0].appendingPathComponent("manifest.json", isDirectory: false)
        )
        let manifest = try XCTUnwrap(try JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        XCTAssertEqual(manifest["state"] as? String, "rolledBack")
    }

    private enum InjectedSaveMigrationFailure: Error, Equatable {
        case afterMove
        case afterAlias
    }

    private enum UnexpectedCertificationFingerprintError: Error {
        case invoked
    }

    private func makePassingCertificationReport(
        game: GameRecord,
        fingerprint: GameCertificationFingerprint
    ) -> GameCertificationReport {
        let auditDigest = String(repeating: "a", count: 64)
        let auditStartedAt = Date(timeIntervalSince1970: 2_000_000_000)
        let campaignID = UUID()
        let campaignCreatedAt = auditStartedAt.addingTimeInterval(-60)
        let auditRoles = [
            "game", "profile", "helper", "app", "campaign-seed", "manual-manifest",
            "gameplay-report", "manual-diagnostics", "screenshot:title", "screenshot:map",
            "screenshot:menu", "screenshot:battle_or_event"
        ] + Array(repeating: "smoke-report", count: 3) +
            Array(repeating: "smoke-binding", count: 3) +
            Array(repeating: "smoke-seed", count: 3) +
            Array(repeating: "smoke-profile", count: 3)
        return GameCertificationReport(
            campaignID: campaignID,
            createdAt: campaignCreatedAt,
            appVersion: "1.0",
            appBuild: "1",
            gameID: game.id,
            gameTitle: game.title,
            fingerprint: fingerprint,
            evidence: GameCertificationEvidence(
                coldLaunchesPassed: 3,
                automatedSmokePassed: true,
                manualPassed: true,
                manualGameplaySeconds: 20 * 60,
                manualCheckpoints: GameCertificationEvidence.requiredManualCheckpoints,
                screenshotNames: ["title", "map", "menu", "battle"]
            ),
            metrics: GameCertificationMetrics(
                targetFPS: 40,
                effectiveFPS: 39.2,
                p50FrameTimeMilliseconds: 25,
                p95FrameTimeMilliseconds: 31.25,
                p99FrameTimeMilliseconds: 40,
                framesOver33Milliseconds: 2,
                framesOver50Milliseconds: 1,
                framesOver100Milliseconds: 0,
                inputLatencyP95Frames: 2,
                stableGameplaySeconds: 10 * 60,
                sustainedMemoryGrowth: false,
                busyWaitRegression: false
            ),
            result: .passed,
            artifactAudit: GameCertificationArtifactAudit(
                campaignID: campaignID,
                campaignCreatedAt: campaignCreatedAt,
                appVersion: "1.0",
                appBuild: "1",
                campaignSeedSHA256: auditDigest,
                automatedLaunchIDs: ["launch-1", "launch-2", "launch-3"],
                manualLaunchIDs: ["manual-1"],
                longestAutomatedGameplaySeconds: 10 * 60,
                manualStartedAt: auditStartedAt,
                manualEndedAt: auditStartedAt.addingTimeInterval(20 * 60),
                artifacts: auditRoles.map {
                    GameCertificationArtifactDigest(role: $0, name: "fixture", sha256: auditDigest)
                }
            )
        )
    }

    func testResolveLaunchContextPreservesAppOwnedArtworkPresentationURL() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-LaunchArtworkPersistence-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Game", isDirectory: true)
        try makeXPProject(at: sourceURL, title: "Artwork Launch")
        try writeCoordinatorArtworkPNG(
            to: sourceURL.appendingPathComponent("Graphics/Titles/title.png"),
            primary: (28, 88, 166),
            secondary: (244, 198, 62)
        )
        let appPaths = try AppPaths(
            applicationSupportRoot: root.appendingPathComponent("ApplicationSupport", isDirectory: true),
            environment: [:]
        )
        let libraryStore = try GameLibraryStore(fileURL: appPaths.libraryFileURL)
        let record = GameRecord(
            title: "Artwork Launch",
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: sourceURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rgssXP),
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        try await libraryStore.save([record])
        let coordinator = try GameLibraryCoordinator(
            libraryStore: libraryStore,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: appPaths.bookmarksFileURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: appPaths.diagnosticsDirectoryURL),
            appPaths: appPaths
        )

        let withArtwork = try await coordinator.rescanArtwork(gameID: record.id, force: true)
        let expectedArtwork = try XCTUnwrap(withArtwork.artwork)
        let expectedCoverURL = try XCTUnwrap(withArtwork.iconURL)
        XCTAssertTrue(fileManager.fileExists(atPath: expectedCoverURL.path))

        let context = try await coordinator.resolveLaunchContext(for: withArtwork)

        XCTAssertEqual(context.record.artwork, expectedArtwork)
        XCTAssertEqual(
            context.record.iconURL?.standardizedFileURL,
            expectedCoverURL.standardizedFileURL
        )
        let persistedRecords = try await libraryStore.load()
        let persisted = try XCTUnwrap(persistedRecords.first)
        XCTAssertEqual(persisted.artwork, expectedArtwork)
        XCTAssertEqual(persisted.iconURL?.standardizedFileURL, expectedCoverURL.standardizedFileURL)
    }

    func testUpdatingStaleProfileDraftPreservesLatestManualArtwork() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-AtomicArtworkUpdate-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let sourceURL = root.appendingPathComponent("Game", isDirectory: true)
        try makeXPProject(at: sourceURL, title: "Atomic Artwork")
        let appPaths = try AppPaths(
            applicationSupportRoot: root.appendingPathComponent("ApplicationSupport", isDirectory: true),
            environment: [:]
        )
        let libraryStore = try GameLibraryStore(fileURL: appPaths.libraryFileURL)
        let coordinator = try GameLibraryCoordinator(
            libraryStore: libraryStore,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: appPaths.bookmarksFileURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: appPaths.diagnosticsDirectoryURL),
            appPaths: appPaths
        )
        var staleDraft = GameRecord(
            title: "Atomic Artwork",
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: sourceURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rgssXP),
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        try await libraryStore.save([staleDraft])
        let manualSourceURL = root.appendingPathComponent("chosen.png", isDirectory: false)
        let onePixelPNG = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9ZQmcAAAAASUVORK5CYII="
        ))
        try onePixelPNG.write(to: manualSourceURL, options: .atomic)

        staleDraft.runtimeProfile.fontScale = 1.17
        let gameID = staleDraft.id
        let profileDraft = staleDraft
        async let artworkRecord = coordinator.setManualArtwork(
            gameID: gameID,
            sourceURL: manualSourceURL
        )
        async let profileUpdate: Void = coordinator.update(profileDraft)
        _ = try await (artworkRecord, profileUpdate)

        let persistedRecords = try await libraryStore.load()
        let persisted = try XCTUnwrap(persistedRecords.first)
        XCTAssertEqual(persisted.runtimeProfile.fontScale, 1.17)
        XCTAssertEqual(persisted.artwork?.selection, .manual)
        XCTAssertNotNil(persisted.artwork?.sourceFingerprint)
        let artworkRootPath = try appPaths.artworkDirectoryURL.path + "/"
        XCTAssertTrue(persisted.iconURL?.path.hasPrefix(artworkRootPath) == true)
    }

    func testManualArtworkPersistenceFailureKeepsPreviousRecordAndCoverBytes() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-MacArtworkPersistenceFailure-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let sourceURL = root.appendingPathComponent("Game", isDirectory: true)
        try makeXPProject(at: sourceURL, title: "Artwork Rollback")
        let appPaths = try AppPaths(
            applicationSupportRoot: root.appendingPathComponent("ApplicationSupport", isDirectory: true),
            environment: [:]
        )
        let regularStore = try GameLibraryStore(fileURL: appPaths.libraryFileURL)
        let bookmarksURL = appPaths.bookmarksFileURL
        let diagnosticsURL = try appPaths.diagnosticsDirectoryURL
        let initialCoordinator = try GameLibraryCoordinator(
            libraryStore: regularStore,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: bookmarksURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: diagnosticsURL),
            appPaths: appPaths
        )
        let record = GameRecord(
            title: "Artwork Rollback",
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: sourceURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rgssXP),
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        try await regularStore.save([record])
        let firstSourceURL = root.appendingPathComponent("first.png")
        let secondSourceURL = root.appendingPathComponent("second.png")
        let onePixelPNG = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9ZQmcAAAAASUVORK5CYII="
        ))
        try onePixelPNG.write(to: firstSourceURL, options: .atomic)
        try onePixelPNG.write(to: secondSourceURL, options: .atomic)
        let first = try await initialCoordinator.setManualArtwork(
            gameID: record.id,
            sourceURL: firstSourceURL
        )
        let previousRecord = try XCTUnwrap(first.artwork)
        let previousCoverURL = try XCTUnwrap(first.iconURL)
        let previousBytes = try Data(contentsOf: previousCoverURL)

        let failureSentinelURL = root.appendingPathComponent("fail-library-save")
        try Data().write(to: failureSentinelURL)
        let failingStore = GameLibraryStore(
            fileURL: appPaths.libraryFileURL,
            saveFaultInjector: {
                guard FileManager.default.fileExists(atPath: failureSentinelURL.path) else { return }
                throw NSError(
                    domain: "GameLibraryCoordinatorTests",
                    code: 92,
                    userInfo: [NSLocalizedDescriptionKey: "Injected library persistence failure"]
                )
            }
        )
        let failingCoordinator = try GameLibraryCoordinator(
            libraryStore: failingStore,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: bookmarksURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: diagnosticsURL),
            appPaths: appPaths
        )
        do {
            _ = try await failingCoordinator.setManualArtwork(
                gameID: record.id,
                sourceURL: secondSourceURL
            )
            XCTFail("Expected the injected library write failure")
        } catch {
            XCTAssertEqual((error as NSError).domain, "GameLibraryCoordinatorTests")
        }

        let persistedRecords = try await regularStore.load()
        let persisted = try XCTUnwrap(persistedRecords.first)
        XCTAssertEqual(persisted.artwork, previousRecord)
        XCTAssertEqual(persisted.iconURL, previousCoverURL)
        XCTAssertEqual(try Data(contentsOf: previousCoverURL), previousBytes)
        let covers = try fileManager.contentsOfDirectory(
            at: try appPaths.artworkDirectoryURL.appendingPathComponent(record.id.uuidString),
            includingPropertiesForKeys: nil
        ).filter {
            ($0.lastPathComponent.hasPrefix("automatic-") || $0.lastPathComponent.hasPrefix("manual-"))
                && $0.pathExtension == "png"
        }
        XCTAssertEqual(
            covers.map { $0.resolvingSymlinksInPath() },
            [previousCoverURL.resolvingSymlinksInPath()]
        )
    }

    func testAutomaticRescanPersistenceFailureKeepsPreviousRecordAndCoverBytes() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-MacAutomaticArtworkPersistenceFailure-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Game", isDirectory: true)
        try makeXPProject(at: sourceURL, title: "Automatic Artwork Rollback")
        let titleURL = sourceURL.appendingPathComponent("Graphics/Titles/armaTitulo.png")
        try writeCoordinatorArtworkPNG(to: titleURL, primary: (34, 84, 166), secondary: (236, 188, 58))
        let appPaths = try AppPaths(
            applicationSupportRoot: root.appendingPathComponent("ApplicationSupport", isDirectory: true),
            environment: [:]
        )
        let regularStore = try GameLibraryStore(fileURL: appPaths.libraryFileURL)
        let record = GameRecord(
            title: "Automatic Artwork Rollback",
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: sourceURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rgssXP),
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        try await regularStore.save([record])
        let coordinator = try GameLibraryCoordinator(
            libraryStore: regularStore,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: appPaths.bookmarksFileURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: appPaths.diagnosticsDirectoryURL),
            appPaths: appPaths
        )
        let first = try await coordinator.rescanArtwork(gameID: record.id, force: true)
        let previousRecord = try XCTUnwrap(first.artwork)
        let previousCoverURL = try XCTUnwrap(first.iconURL)
        let previousBytes = try Data(contentsOf: previousCoverURL)
        try writeCoordinatorArtworkPNG(to: titleURL, primary: (178, 48, 92), secondary: (248, 216, 224))

        let failureSentinelURL = root.appendingPathComponent("fail-automatic-save")
        try Data().write(to: failureSentinelURL)
        let failingStore = GameLibraryStore(
            fileURL: appPaths.libraryFileURL,
            saveFaultInjector: {
                guard FileManager.default.fileExists(atPath: failureSentinelURL.path) else { return }
                throw NSError(domain: "GameLibraryCoordinatorTests", code: 93)
            }
        )
        let failingCoordinator = try GameLibraryCoordinator(
            libraryStore: failingStore,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: appPaths.bookmarksFileURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: appPaths.diagnosticsDirectoryURL),
            appPaths: appPaths
        )
        do {
            _ = try await failingCoordinator.rescanArtwork(gameID: record.id, force: true)
            XCTFail("Expected the injected automatic artwork persistence failure")
        } catch {
            XCTAssertEqual((error as NSError).domain, "GameLibraryCoordinatorTests")
        }

        let persistedRecords = try await regularStore.load()
        let persisted = try XCTUnwrap(persistedRecords.first)
        XCTAssertEqual(persisted.artwork, previousRecord)
        XCTAssertEqual(try Data(contentsOf: previousCoverURL), previousBytes)
        let cache = try await GameArtworkStore(
            storageRootURL: appPaths.artworkDirectoryURL
        ).cachedArtwork(gameID: record.id)
        XCTAssertEqual(cache?.record, previousRecord)
        let covers = try artworkCoverFiles(
            gameID: record.id,
            artworkRootURL: appPaths.artworkDirectoryURL
        )
        XCTAssertEqual(covers.count, 1)
        XCTAssertEqual(covers.first?.resolvingSymlinksInPath(), previousCoverURL.resolvingSymlinksInPath())
    }

    func testLoadGamesReconcilesBothCrashDirectionsFromAuthoritativeLibrary() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-MacArtworkCrashRecovery-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Game", isDirectory: true)
        try makeXPProject(at: sourceURL, title: "Artwork Crash Recovery")
        try writeCoordinatorArtworkPNG(
            to: sourceURL.appendingPathComponent("Graphics/Titles/armaTitulo.png"),
            primary: (30, 82, 164),
            secondary: (238, 190, 58)
        )
        let manualSourceURL = root.appendingPathComponent("manual.png")
        try writeCoordinatorArtworkPNG(
            to: manualSourceURL,
            primary: (178, 48, 102),
            secondary: (248, 215, 228)
        )
        let appPaths = try AppPaths(
            applicationSupportRoot: root.appendingPathComponent("ApplicationSupport", isDirectory: true),
            environment: [:]
        )
        let libraryStore = try GameLibraryStore(fileURL: appPaths.libraryFileURL)
        let record = GameRecord(
            title: "Artwork Crash Recovery",
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: sourceURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rgssXP),
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        try await libraryStore.save([record])
        let coordinator = try GameLibraryCoordinator(
            libraryStore: libraryStore,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: appPaths.bookmarksFileURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: appPaths.diagnosticsDirectoryURL),
            appPaths: appPaths
        )
        let automaticLibrary = try await coordinator.rescanArtwork(gameID: record.id, force: true)
        let automaticRecord = try XCTUnwrap(automaticLibrary.artwork)
        let artworkRootURL = try appPaths.artworkDirectoryURL
        let core = GameArtworkStore(storageRootURL: artworkRootURL)

        let stagedManual = try await core.prepareManualArtwork(
            gameID: record.id,
            engine: record.engine,
            gameRootURL: sourceURL,
            sourceURL: manualSourceURL,
            previousRecord: automaticRecord
        )
        try writeCoordinatorArtworkManifest(
            stagedManual.result.record,
            directoryURL: stagedManual.result.coverURL.deletingLastPathComponent()
        )
        let firstRelaunch = try GameLibraryCoordinator(
            libraryStore: libraryStore,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: appPaths.bookmarksFileURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: appPaths.diagnosticsDirectoryURL),
            appPaths: appPaths
        )
        let afterAutomaticRecovery = try await firstRelaunch.loadGames().first
        XCTAssertEqual(afterAutomaticRecovery?.artwork, automaticRecord)
        let automaticCache = try await core.cachedArtwork(gameID: record.id)
        XCTAssertEqual(automaticCache?.record, automaticRecord)
        XCTAssertFalse(fileManager.fileExists(atPath: stagedManual.result.coverURL.path))

        let manualLibrary = try await firstRelaunch.setManualArtwork(
            gameID: record.id,
            sourceURL: manualSourceURL
        )
        let manualRecord = try XCTUnwrap(manualLibrary.artwork)
        let stagedAutomaticValue = try await core.prepareAutomaticArtworkRestoration(
            gameID: record.id,
            engine: record.engine,
            gameRootURL: sourceURL,
            previousRecord: manualRecord
        )
        let stagedAutomatic = try XCTUnwrap(stagedAutomaticValue)
        try writeCoordinatorArtworkManifest(
            stagedAutomatic.result.record,
            directoryURL: stagedAutomatic.result.coverURL.deletingLastPathComponent()
        )
        let secondRelaunch = try GameLibraryCoordinator(
            libraryStore: libraryStore,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: appPaths.bookmarksFileURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: appPaths.diagnosticsDirectoryURL),
            appPaths: appPaths
        )
        let afterManualRecovery = try await secondRelaunch.loadGames().first
        XCTAssertEqual(afterManualRecovery?.artwork, manualRecord)
        let manualCache = try await core.cachedArtwork(gameID: record.id)
        XCTAssertEqual(manualCache?.record, manualRecord)
        XCTAssertFalse(fileManager.fileExists(atPath: stagedAutomatic.result.coverURL.path))
    }

    func testLoadGamesThreeWayPersistencePreservesConcurrentProfileUpdate() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-LoadGamesThreeWay-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Game", isDirectory: true)
        try makeXPProject(at: sourceURL, title: "Three Way Refresh")
        try writeCoordinatorArtworkPNG(
            to: sourceURL.appendingPathComponent("Graphics/Titles/armaTitulo.png"),
            primary: (32, 86, 168),
            secondary: (239, 191, 61)
        )
        let appPaths = try AppPaths(
            applicationSupportRoot: root.appendingPathComponent("ApplicationSupport", isDirectory: true),
            environment: [:]
        )
        let store = try GameLibraryStore(fileURL: appPaths.libraryFileURL)
        var record = GameRecord(
            title: "Three Way Refresh",
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: sourceURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rgssXP),
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        try await store.save([record])
        let coordinator = try GameLibraryCoordinator(
            libraryStore: store,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: appPaths.bookmarksFileURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: appPaths.diagnosticsDirectoryURL),
            appPaths: appPaths
        )
        await coordinator.setArtworkPrecommitDelayForTesting(.seconds(1))
        let loading = Task { try await coordinator.loadGames() }
        let artworkRootURL = try appPaths.artworkDirectoryURL
        let artworkDirectory = artworkRootURL.appendingPathComponent(
            record.id.uuidString,
            isDirectory: true
        )
        var foundPreparedCover = false
        for _ in 0..<200 {
            foundPreparedCover = ((try? fileManager.contentsOfDirectory(
                at: artworkDirectory,
                includingPropertiesForKeys: nil
            )) ?? []).contains { $0.lastPathComponent.contains("-prepared-") }
            if foundPreparedCover { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(foundPreparedCover)
        record.runtimeProfile.fontScale = 1.31
        try await coordinator.update(record)
        _ = try await loading.value

        let persistedRecords = try await store.load()
        let persisted = try XCTUnwrap(persistedRecords.first)
        XCTAssertEqual(persisted.runtimeProfile.fontScale, 1.31)
        XCTAssertEqual(persisted.artwork?.selection, .automatic)
    }

    func testLoadGamesRegeneratesInvalidAutomaticButNeverReplacesInvalidManual() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-MacArtworkInvalidRecovery-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Game", isDirectory: true)
        try makeXPProject(at: sourceURL, title: "Invalid Artwork Recovery")
        try writeCoordinatorArtworkPNG(
            to: sourceURL.appendingPathComponent("Graphics/Titles/armaTitulo.png"),
            primary: (32, 84, 166),
            secondary: (239, 190, 58)
        )
        let manualSourceURL = root.appendingPathComponent("manual.png")
        try writeCoordinatorArtworkPNG(
            to: manualSourceURL,
            primary: (180, 48, 104),
            secondary: (248, 215, 228)
        )
        let appPaths = try AppPaths(
            applicationSupportRoot: root.appendingPathComponent("ApplicationSupport", isDirectory: true),
            environment: [:]
        )
        let store = try GameLibraryStore(fileURL: appPaths.libraryFileURL)
        let record = GameRecord(
            title: "Invalid Artwork Recovery",
            engine: .rgssXP,
            runtimeKind: .rgss,
            sourceMode: .external,
            sourceURL: sourceURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rgssXP),
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        try await store.save([record])
        let coordinator = try GameLibraryCoordinator(
            libraryStore: store,
            bookmarkStore: SecurityScopedBookmarkStore(fileURL: appPaths.bookmarksFileURL),
            diagnosticsStore: DiagnosticsStore(directoryURL: appPaths.diagnosticsDirectoryURL),
            appPaths: appPaths
        )
        let initialAutomatic = try await coordinator.rescanArtwork(gameID: record.id, force: true)
        let firstAutomaticURL = try XCTUnwrap(initialAutomatic.iconURL)
        try fileManager.removeItem(at: firstAutomaticURL)

        let afterMissingRecords = try await coordinator.loadGames()
        let afterMissing = try XCTUnwrap(afterMissingRecords.first)
        let regeneratedMissingURL = try XCTUnwrap(afterMissing.iconURL)
        XCTAssertEqual(afterMissing.artwork?.selection, .automatic)
        XCTAssertNotEqual(regeneratedMissingURL, firstAutomaticURL)
        XCTAssertNotNil(CGImageSourceCreateWithURL(regeneratedMissingURL as CFURL, nil))

        try Data("corrupt automatic png with non-zero bytes".utf8).write(
            to: regeneratedMissingURL,
            options: .atomic
        )
        let afterCorruptRecords = try await coordinator.loadGames()
        let afterCorrupt = try XCTUnwrap(afterCorruptRecords.first)
        let regeneratedCorruptURL = try XCTUnwrap(afterCorrupt.iconURL)
        XCTAssertEqual(afterCorrupt.artwork?.selection, .automatic)
        XCTAssertNotEqual(regeneratedCorruptURL, regeneratedMissingURL)
        XCTAssertNotNil(CGImageSourceCreateWithURL(regeneratedCorruptURL as CFURL, nil))
        XCTAssertFalse(fileManager.fileExists(atPath: regeneratedMissingURL.path))

        let manual = try await coordinator.setManualArtwork(
            gameID: record.id,
            sourceURL: manualSourceURL
        )
        let manualRecord = try XCTUnwrap(manual.artwork)
        let manualCoverURL = try XCTUnwrap(manual.iconURL)
        let corruptManualBytes = Data("corrupt manual png with non-zero bytes".utf8)
        try corruptManualBytes.write(to: manualCoverURL, options: .atomic)
        let afterManualCorrupt = try await coordinator.loadGames()
        XCTAssertEqual(afterManualCorrupt.first?.artwork, manualRecord)
        XCTAssertEqual(try Data(contentsOf: manualCoverURL), corruptManualBytes)

        try fileManager.removeItem(at: manualCoverURL)
        let afterManualMissing = try await coordinator.loadGames()
        XCTAssertEqual(afterManualMissing.first?.artwork, manualRecord)
        XCTAssertFalse(fileManager.fileExists(atPath: manualCoverURL.path))
    }

    private func makeXPProject(at directory: URL, title: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Data", isDirectory: true), withIntermediateDirectories: true)
        try """
        [Game]
        Library=RGSS104E.dll
        Scripts=Data\\Scripts.rxdata
        Title=\(title)
        """.write(
            to: directory.appendingPathComponent("Game.ini", isDirectory: false),
            atomically: true,
            encoding: .utf8
        )
        FileManager.default.createFile(
            atPath: directory.appendingPathComponent("Data", isDirectory: true).appendingPathComponent("Scripts.rxdata", isDirectory: false).path(percentEncoded: false),
            contents: Data()
        )
    }

    private func makePokemonZCertifiedProject(at directory: URL) throws {
        try makeXPProject(at: directory, title: "Pokemon Z")
        let fm = FileManager.default
        let titlesURL = directory
            .appendingPathComponent("Graphics", isDirectory: true)
            .appendingPathComponent("Titles", isDirectory: true)
        let bgmURL = directory
            .appendingPathComponent("Audio", isDirectory: true)
            .appendingPathComponent("BGM", isDirectory: true)
        try fm.createDirectory(at: titlesURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: bgmURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: directory.appendingPathComponent("PBS", isDirectory: true), withIntermediateDirectories: true)

        for relativePath in [
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png",
            "Audio/BGM/Titulo.ogg",
            "KleinBitmap.dll",
            "rubyscreen.dll",
            "gif.dll"
        ] {
            let url = directory.appendingPathComponent(relativePath, isDirectory: false)
            fm.createFile(atPath: url.path(percentEncoded: false), contents: Data("fixture".utf8))
        }

        try """
        {
          "fixedAspectRatio": true,
          "smoothScaling": 0,
          "defScreenW": 512,
          "defScreenH": 384,
          "windowTitle": "Pokemon Z"
        }
        """.write(
            to: directory.appendingPathComponent("mkxp.json", isDirectory: false),
            atomically: true,
            encoding: .utf8
        )
        try """
        # Pokemon Z macOS preload fixture
        """.write(
            to: directory.appendingPathComponent("preload.rb", isDirectory: false),
            atomically: true,
            encoding: .utf8
        )
    }

    private func makePokemonAnilCertifiedProject(at directory: URL) throws {
        try makeXPProject(at: directory, title: "Pokemon Anil")
        let fm = FileManager.default
        let titlesURL = directory
            .appendingPathComponent("Graphics", isDirectory: true)
            .appendingPathComponent("Titles", isDirectory: true)
        try fm.createDirectory(at: titlesURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: directory.appendingPathComponent("Ruby Library 3.3.0", isDirectory: true), withIntermediateDirectories: true)

        for relativePath in [
            "Graphics/Titles/title.png",
            "Graphics/Titles/start.png",
            "Graphics/Titles/logo1.png"
        ] {
            let url = directory.appendingPathComponent(relativePath, isDirectory: false)
            fm.createFile(atPath: url.path(percentEncoded: false), contents: Data("fixture".utf8))
        }
    }

    private func makePokemonLukaCertifiedProject(at directory: URL, title: String) throws {
        try makeXPProject(at: directory, title: title)
        let fm = FileManager.default
        let titlesURL = directory
            .appendingPathComponent("Graphics", isDirectory: true)
            .appendingPathComponent("Titles", isDirectory: true)
        try fm.createDirectory(at: titlesURL, withIntermediateDirectories: true)

        for relativePath in [
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png"
        ] {
            let url = directory.appendingPathComponent(relativePath, isDirectory: false)
            fm.createFile(atPath: url.path(percentEncoded: false), contents: Data("fixture".utf8))
        }
    }
}

private func writeCoordinatorArtworkPNG(
    to url: URL,
    primary: (UInt8, UInt8, UInt8),
    secondary: (UInt8, UInt8, UInt8)
) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    let width = 512
    let height = 384
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw NSError(domain: "GameLibraryCoordinatorTests", code: 94) }
    func color(_ rgb: (UInt8, UInt8, UInt8)) -> CGColor {
        CGColor(
            red: CGFloat(rgb.0) / 255,
            green: CGFloat(rgb.1) / 255,
            blue: CGFloat(rgb.2) / 255,
            alpha: 1
        )
    }
    context.setFillColor(color(primary))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(color(secondary))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height / 3))
    guard let image = context.makeImage() else {
        throw NSError(domain: "GameLibraryCoordinatorTests", code: 95)
    }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else { throw NSError(domain: "GameLibraryCoordinatorTests", code: 96) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "GameLibraryCoordinatorTests", code: 97)
    }
    try (data as Data).write(to: url, options: .atomic)
}

private func writeCoordinatorArtworkManifest(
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

private func artworkCoverFiles(gameID: UUID, artworkRootURL: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(
        at: artworkRootURL.appendingPathComponent(gameID.uuidString, isDirectory: true),
        includingPropertiesForKeys: nil
    ).filter {
        ($0.lastPathComponent.hasPrefix("automatic-") || $0.lastPathComponent.hasPrefix("manual-"))
            && $0.pathExtension == "png"
    }
}
