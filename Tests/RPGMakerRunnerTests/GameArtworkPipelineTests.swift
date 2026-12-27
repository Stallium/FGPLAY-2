import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import PlayerCore
import UniformTypeIdentifiers
import XCTest

@MainActor
final class GameArtworkPipelineTests: XCTestCase {
    func testXPCompositeIs1024By768UsesGameSpecificAssetsAndLeavesSourceUntouched() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }

        let pictures = try fixture.directory("Graphics/Pictures")
        let titles = try fixture.directory("Graphics/Titles")
        try writePNG(
            to: pictures.appendingPathComponent("introbg.png"),
            width: 512,
            height: 384,
            fill: RGBA(24, 92, 184, 255)
        )
        try writePNG(
            to: titles.appendingPathComponent("pokelogo.png"),
            width: 360,
            height: 180,
            fill: RGBA(244, 52, 72, 255),
            transparentMargin: 28
        )
        try writePNG(
            to: titles.appendingPathComponent("custom_background.png"),
            width: 512,
            height: 384,
            fill: RGBA(122, 122, 122, 255)
        )
        try writePNG(
            to: titles.appendingPathComponent("custom_pokelogo.png"),
            width: 360,
            height: 180,
            fill: RGBA(2, 2, 2, 255),
            transparentMargin: 28
        )
        let before = try sourceSnapshot(at: fixture.gameURL)

        let store = GameArtworkStore(storageRootURL: fixture.cacheURL)
        let generated = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let result = try XCTUnwrap(generated)

        XCTAssertEqual(result.record.selection, .automatic)
        XCTAssertEqual(
            result.record.sourceRelativePaths,
            ["Graphics/Pictures/introbg.png", "Graphics/Titles/pokelogo.png"]
        )
        let dimensions = try imageDimensions(at: result.coverURL)
        XCTAssertEqual(dimensions.width, 1_024)
        XCTAssertEqual(dimensions.height, 768)
        XCTAssertTrue(result.coverURL.path.hasPrefix(fixture.cacheURL.path + "/"))
        XCTAssertFalse(result.coverURL.path.hasPrefix(fixture.gameURL.path + "/"))
        XCTAssertEqual(try sourceSnapshot(at: fixture.gameURL), before)
    }

    /// The professor's empty backdrop comes with almost every fan game. It won
    /// over the real title screen, and the library showed a plain gradient.
    func testTheTitleScreenWinsOverAnEmptyBackdrop() async throws {
        let sources = try await coverSources([
            "Graphics/Pictures/introbg.png": .plain(RGBA(224, 240, 232, 255)),
            "Graphics/UI/Load/bg.png": .plain(RGBA(200, 200, 200, 255)),
            "Graphics/Titles/title.png": .scene,
            "Graphics/Titles/splash1.png": .plain(RGBA(0, 0, 0, 255))
        ])
        XCTAssertEqual(sources, ["Graphics/Titles/title.png"])
    }

    func testOlderGamesKeepTheirTitleScreenUnderSplash() async throws {
        let sources = try await coverSources([
            "Graphics/Pictures/introbg.png": .plain(RGBA(224, 240, 232, 255)),
            "Graphics/Titles/intro1.png": .plain(RGBA(0, 0, 0, 255)),
            "Graphics/Titles/splash.png": .scene
        ])
        XCTAssertEqual(sources, ["Graphics/Titles/splash.png"])
    }

    func testColourfulArtInTitlesWinsOverAPictureOfAnInnerMenu() async throws {
        let sources = try await coverSources([
            "Graphics/Pictures/tradebackground.png": .plain(RGBA(60, 60, 64, 255)),
            "Graphics/Titles/intro1.png": .plain(RGBA(0, 0, 0, 255)),
            "Graphics/Titles/sp.png": .scene
        ])
        XCTAssertEqual(sources, ["Graphics/Titles/sp.png"])
    }

    func testABackdropIsStillBetterThanNoCover() async throws {
        let sources = try await coverSources([
            "Graphics/Pictures/introbg.png": .plain(RGBA(40, 120, 220, 255))
        ])
        XCTAssertEqual(sources, ["Graphics/Pictures/introbg.png"])
    }

    /// The same picture every new project starts with, with any version number.
    func testTheStockTitleNeverGoesBehindTheGamesOwnLogo() async throws {
        let sources = try await coverSources([
            "Graphics/Pictures/introbg.png": .plain(RGBA(40, 120, 220, 255)),
            "Graphics/Titles/title.png": .stockTitle,
            "Graphics/Titles/logo1.png": .logo
        ])
        XCTAssertEqual(sources, ["Graphics/Pictures/introbg.png", "Graphics/Titles/logo1.png"])
    }

    func testTheLogoIsNotDrawnTwiceWhenTheTitleAlreadyHasIt() async throws {
        let withLogo = try await coverSources([
            "Graphics/Titles/title.png": .sceneWithLogo,
            "Graphics/Titles/logo1.png": .logo
        ])
        XCTAssertEqual(withLogo, ["Graphics/Titles/title.png"])
        let withoutLogo = try await coverSources([
            "Graphics/Titles/title.png": .scene,
            "Graphics/Titles/logo1.png": .logo
        ])
        XCTAssertEqual(withoutLogo, ["Graphics/Titles/title.png", "Graphics/Titles/logo1.png"])
    }

    func testALogoSavedInTwoLayersIsDrawnWhole() async throws {
        let halves = try await coverSources([
            "Graphics/Pictures/introbg.png": .plain(RGBA(40, 120, 220, 255)),
            "Graphics/Titles/pokelogo.png": .band(top: true),
            "Graphics/Titles/pokelogo2.png": .band(top: false)
        ])
        XCTAssertEqual(halves, [
            "Graphics/Pictures/introbg.png", "Graphics/Titles/pokelogo.png", "Graphics/Titles/pokelogo2.png"
        ])
        // Another version of the same logo is not a second half.
        let versions = try await coverSources([
            "Graphics/Pictures/introbg.png": .plain(RGBA(40, 120, 220, 255)),
            "Graphics/Titles/pokelogo.png": .band(top: true),
            "Graphics/Titles/pokelogo2.png": .band(top: true)
        ])
        XCTAssertEqual(versions, ["Graphics/Pictures/introbg.png", "Graphics/Titles/pokelogo.png"])
    }

    private func coverSources(_ files: [String: ArtworkSample]) async throws -> [String] {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for (path, sample) in files {
            let url = fixture.gameURL.appendingPathComponent(path)
            _ = try makeDirectory(url.deletingLastPathComponent())
            try sample.write(to: url)
        }
        let store = GameArtworkStore(storageRootURL: fixture.cacheURL)
        let result = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        return try XCTUnwrap(result).record.sourceRelativePaths
    }

    func testMVAndMZUseSystemJSONTitleNamesAtRootAndWWWLayouts() async throws {
        for (engine, prefix) in [(EngineKind.rmmv, ""), (.rmmz, "www")] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let base = prefix.isEmpty ? fixture.gameURL : try fixture.directory(prefix)
            let dataDirectory = try makeDirectory(base.appendingPathComponent("data", isDirectory: true))
            let titles1 = try makeDirectory(base.appendingPathComponent("img/titles1", isDirectory: true))
            let titles2 = try makeDirectory(base.appendingPathComponent("img/titles2", isDirectory: true))
            try Data(#"{"title1Name":"Aurora","title2Name":"Crest"}"#.utf8)
                .write(to: dataDirectory.appendingPathComponent("System.json"), options: .atomic)
            if !prefix.isEmpty {
                // A stale root-level manifest must not mask the packaged www
                // manifest that contains the actual title asset names.
                let staleRootData = try fixture.directory("data")
                try Data(#"{"title1Name":"","title2Name":""}"#.utf8)
                    .write(to: staleRootData.appendingPathComponent("System.json"), options: .atomic)
            }
            try writePNG(
                to: titles1.appendingPathComponent("Aurora.png"),
                width: 816,
                height: 624,
                fill: RGBA(20, 88, 152, 255)
            )
            try writePNG(
                to: titles1.appendingPathComponent("background.png"),
                width: 816,
                height: 624,
                fill: RGBA(90, 90, 90, 255)
            )
            try writePNG(
                to: titles2.appendingPathComponent("Crest.png"),
                width: 420,
                height: 180,
                fill: RGBA(238, 172, 28, 255),
                transparentMargin: 24
            )
            try writePNG(
                to: titles2.appendingPathComponent("logo-decoy.png"),
                width: 420,
                height: 180,
                fill: RGBA(3, 3, 3, 255),
                transparentMargin: 24
            )

            let generated = try await GameArtworkStore(
                storageRootURL: fixture.cacheURL
            ).ensureAutomaticArtwork(
                gameID: fixture.gameID,
                engine: engine,
                gameRootURL: fixture.gameURL
            )
            let result = try XCTUnwrap(generated)
            let expectedPrefix = prefix.isEmpty ? "" : "www/"
            XCTAssertEqual(result.record.sourceRelativePaths, [
                "\(expectedPrefix)img/titles1/Aurora.png",
                "\(expectedPrefix)img/titles2/Crest.png"
            ])
        }
    }

    func testUnchangedCacheDoesNotRewriteAndChangedBytesInvalidateIt() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let titles = try fixture.directory("Graphics/Titles")
        let sourceURL = titles.appendingPathComponent("armaTitulo.png")
        try writePNG(to: sourceURL, width: 512, height: 384, fill: RGBA(30, 90, 180, 255))
        let store = GameArtworkStore(storageRootURL: fixture.cacheURL)

        let firstGeneration = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let first = try XCTUnwrap(firstGeneration)
        XCTAssertNotNil(first.record.discoveryFingerprint)
        let firstSourcesAreCurrent = try await store.selectedAutomaticArtworkSourcesAreCurrent(
            record: first.record,
            gameRootURL: fixture.gameURL
        )
        XCTAssertTrue(firstSourcesAreCurrent)
        let firstCoverDate = try first.coverURL.resourceValues(
            forKeys: [.contentModificationDateKey]
        ).contentModificationDate
        let manifestURL = first.coverURL.deletingLastPathComponent().appendingPathComponent("manifest.json")
        let firstManifestData = try Data(contentsOf: manifestURL)

        let secondGeneration = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let second = try XCTUnwrap(secondGeneration)
        XCTAssertFalse(second.didRegenerate)
        XCTAssertEqual(second.record, first.record)
        XCTAssertEqual(
            try second.coverURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
            firstCoverDate
        )
        XCTAssertEqual(try Data(contentsOf: manifestURL), firstManifestData)

        try writePNG(to: sourceURL, width: 512, height: 384, fill: RGBA(190, 42, 74, 255))
        let changedSourcesAreCurrent = try await store.selectedAutomaticArtworkSourcesAreCurrent(
            record: first.record,
            gameRootURL: fixture.gameURL
        )
        XCTAssertFalse(changedSourcesAreCurrent)
        let thirdGeneration = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let third = try XCTUnwrap(thirdGeneration)
        XCTAssertTrue(third.didRegenerate)
        XCTAssertNotEqual(third.record.sourceFingerprint, first.record.sourceFingerprint)
        XCTAssertNotEqual(third.coverURL, first.coverURL)
    }

    func testManualArtworkPersistsWithoutSourceAndRestoreIsTransactional() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let titleURL = try fixture.directory("Graphics/Titles")
            .appendingPathComponent("armaTitulo.png")
        try writePNG(to: titleURL, width: 512, height: 384, fill: RGBA(24, 80, 150, 255))
        let manualURL = fixture.rootURL.appendingPathComponent("my-cover.png")
        try writePNG(to: manualURL, width: 900, height: 600, fill: RGBA(36, 188, 92, 255))
        let store = GameArtworkStore(storageRootURL: fixture.cacheURL)

        _ = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let manual = try await store.setManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: manualURL
        )
        try FileManager.default.removeItem(at: manualURL)
        XCTAssertEqual(manual.record.selection, .manual)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manual.coverURL.path))
        let preservedGeneration = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let preserved = try XCTUnwrap(preservedGeneration)
        XCTAssertEqual(preserved.record.selection, .manual)
        XCTAssertFalse(preserved.didRegenerate)
        let forcedRescan = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            force: true
        )
        XCTAssertEqual(forcedRescan?.record.selection, .manual)
        XCTAssertEqual(forcedRescan?.record.sourceFingerprint, manual.record.sourceFingerprint)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manual.coverURL.path))

        let restoredGeneration = try await store.restoreAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let restored = try XCTUnwrap(restoredGeneration)
        XCTAssertEqual(restored.record.selection, .automatic)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manual.coverURL.path))

        let emptyFixture = try Fixture()
        defer { emptyFixture.remove() }
        let secondManualURL = emptyFixture.rootURL.appendingPathComponent("manual.png")
        try writePNG(to: secondManualURL, width: 640, height: 480, fill: RGBA(170, 40, 120, 255))
        let emptyStore = GameArtworkStore(storageRootURL: emptyFixture.cacheURL)
        let onlyManual = try await emptyStore.setManualArtwork(
            gameID: emptyFixture.gameID,
            engine: .rgssXP,
            gameRootURL: emptyFixture.gameURL,
            sourceURL: secondManualURL
        )
        let noReplacement = try await emptyStore.restoreAutomaticArtwork(
            gameID: emptyFixture.gameID,
            engine: .rgssXP,
            gameRootURL: emptyFixture.gameURL
        )
        XCTAssertNil(noReplacement)
        let stillCached = try await emptyStore.cachedArtwork(gameID: emptyFixture.gameID)
        XCTAssertEqual(stillCached?.record.selection, .manual)
        XCTAssertTrue(FileManager.default.fileExists(atPath: onlyManual.coverURL.path))
    }

    func testPreparedAutomaticRestoreKeepsManualUntilCommitAndRollbackRestoresIt() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let titleURL = try fixture.directory("Graphics/Titles")
            .appendingPathComponent("armaTitulo.png")
        try writePNG(to: titleURL, width: 512, height: 384, fill: RGBA(28, 76, 154, 255))
        let manualURL = fixture.rootURL.appendingPathComponent("manual.png")
        try writePNG(to: manualURL, width: 700, height: 700, fill: RGBA(178, 42, 118, 255))
        let store = GameArtworkStore(storageRootURL: fixture.cacheURL)
        let manual = try await store.setManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: manualURL
        )

        let firstPreparedValue = try await store.prepareAutomaticArtworkRestoration(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            previousRecord: manual.record
        )
        let firstPrepared = try XCTUnwrap(firstPreparedValue)
        XCTAssertEqual(firstPrepared.result.record.selection, .automatic)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manual.coverURL.path))
        let cachedBeforeRollback = try await store.cachedArtwork(gameID: fixture.gameID)
        XCTAssertEqual(
            cachedBeforeRollback?.record,
            manual.record,
            "prepare must not publish the internal manifest"
        )
        try await store.rollbackPreparedArtworkChange(firstPrepared)

        let rolledBackValue = try await store.cachedArtwork(gameID: fixture.gameID)
        let rolledBack = try XCTUnwrap(rolledBackValue)
        XCTAssertEqual(rolledBack.record, manual.record)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manual.coverURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstPrepared.result.coverURL.path))

        let committedValue = try await store.prepareAutomaticArtworkRestoration(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            previousRecord: manual.record
        )
        let committed = try XCTUnwrap(committedValue)
        let didCommit = try await store.commitPreparedArtworkChange(committed)
        XCTAssertTrue(didCommit)
        let committedCache = try await store.cachedArtwork(gameID: fixture.gameID)
        XCTAssertEqual(committedCache?.record.selection, .automatic)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manual.coverURL.path))
    }

    func testStalePreparedManualCannotCommitOrDeleteTheWinningChange() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let initialURL = fixture.rootURL.appendingPathComponent("initial.png")
        let firstURL = fixture.rootURL.appendingPathComponent("first.png")
        let secondURL = fixture.rootURL.appendingPathComponent("second.png")
        try writePNG(to: initialURL, width: 640, height: 480, fill: RGBA(36, 86, 180, 255))
        try writePNG(to: firstURL, width: 640, height: 480, fill: RGBA(210, 58, 80, 255))
        try writePNG(to: secondURL, width: 640, height: 480, fill: RGBA(42, 186, 94, 255))
        let store = GameArtworkStore(storageRootURL: fixture.cacheURL)
        let initial = try await store.setManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: initialURL
        )
        let first = try await store.prepareManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: firstURL,
            previousRecord: initial.record
        )
        let second = try await store.prepareManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: secondURL,
            previousRecord: initial.record
        )

        let staleDidCommit = try await store.commitPreparedArtworkChange(first)
        XCTAssertFalse(staleDidCommit)
        try await store.rollbackPreparedArtworkChange(first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: initial.coverURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.result.coverURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.result.coverURL.path))
        let cacheBeforeWinningCommit = try await store.cachedArtwork(gameID: fixture.gameID)
        XCTAssertEqual(cacheBeforeWinningCommit?.record, initial.record)

        let winnerDidCommit = try await store.commitPreparedArtworkChange(second)
        XCTAssertTrue(winnerDidCommit)
        let cacheAfterWinningCommit = try await store.cachedArtwork(gameID: fixture.gameID)
        XCTAssertEqual(cacheAfterWinningCommit?.record, second.result.record)
        XCTAssertFalse(FileManager.default.fileExists(atPath: initial.coverURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.result.coverURL.path))
    }

    func testRollbackReconcilesCrashDivergenceToAuthoritativePreviousRecord() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let titleURL = try fixture.directory("Graphics/Titles")
            .appendingPathComponent("armaTitulo.png")
        let manualURL = fixture.rootURL.appendingPathComponent("manual.png")
        let nextURL = fixture.rootURL.appendingPathComponent("next.png")
        try writePNG(to: titleURL, width: 512, height: 384, fill: RGBA(30, 80, 170, 255))
        try writePNG(to: manualURL, width: 640, height: 480, fill: RGBA(190, 54, 120, 255))
        try writePNG(to: nextURL, width: 640, height: 480, fill: RGBA(48, 176, 118, 255))
        let firstProcess = GameArtworkStore(storageRootURL: fixture.cacheURL)
        let manual = try await firstProcess.setManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: manualURL
        )
        let manualBytes = try Data(contentsOf: manual.coverURL)
        let crashedValue = try await firstProcess.prepareAutomaticArtworkRestoration(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            previousRecord: manual.record
        )
        let crashed = try XCTUnwrap(crashedValue)
        // Simulate a process dying after an older implementation persisted its
        // cache manifest but before the library record was durably updated.
        try writeArtworkManifest(
            crashed.result.record,
            at: crashed.result.coverURL.deletingLastPathComponent()
        )

        let secondProcess = GameArtworkStore(storageRootURL: fixture.cacheURL)
        let divergentCache = try await secondProcess.cachedArtwork(gameID: fixture.gameID)
        XCTAssertEqual(
            divergentCache?.record,
            crashed.result.record
        )
        let secondPrepared = try await secondProcess.prepareManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: nextURL,
            previousRecord: manual.record
        )
        try await secondProcess.rollbackPreparedArtworkChange(secondPrepared)

        let reconciledCache = try await secondProcess.cachedArtwork(gameID: fixture.gameID)
        XCTAssertEqual(reconciledCache?.record, manual.record)
        XCTAssertEqual(try Data(contentsOf: manual.coverURL), manualBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondPrepared.result.coverURL.path))
    }

    func testAuthoritativeReconciliationRepairsBothCrashDirectionsAndPrunesLoser() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let titleURL = try fixture.directory("Graphics/Titles")
            .appendingPathComponent("armaTitulo.png")
        let manualSourceURL = fixture.rootURL.appendingPathComponent("manual.png")
        try writePNG(to: titleURL, width: 512, height: 384, fill: RGBA(32, 82, 166, 255))
        try writePNG(to: manualSourceURL, width: 640, height: 480, fill: RGBA(184, 48, 104, 255))
        let store = GameArtworkStore(storageRootURL: fixture.cacheURL)
        let automaticValue = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let automatic = try XCTUnwrap(automaticValue)

        // Durable library: automatic. Crashed core manifest: manual.
        let stagedManual = try await store.prepareManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: manualSourceURL,
            previousRecord: automatic.record
        )
        try writeArtworkManifest(
            stagedManual.result.record,
            at: stagedManual.result.coverURL.deletingLastPathComponent()
        )
        let repairedAutomatic = try await store.reconcileAuthoritativeArtwork(
            gameID: fixture.gameID,
            record: automatic.record
        )
        XCTAssertEqual(repairedAutomatic.record, automatic.record)
        let automaticCache = try await store.cachedArtwork(gameID: fixture.gameID)
        XCTAssertEqual(automaticCache?.record, automatic.record)
        XCTAssertTrue(FileManager.default.fileExists(atPath: automatic.coverURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagedManual.result.coverURL.path))

        let manual = try await store.setManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: manualSourceURL
        )
        // Durable library: manual. Crashed core manifest: automatic.
        let stagedAutomaticValue = try await store.prepareAutomaticArtworkRestoration(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            previousRecord: manual.record
        )
        let stagedAutomatic = try XCTUnwrap(stagedAutomaticValue)
        try writeArtworkManifest(
            stagedAutomatic.result.record,
            at: stagedAutomatic.result.coverURL.deletingLastPathComponent()
        )
        let repairedManual = try await store.reconcileAuthoritativeArtwork(
            gameID: fixture.gameID,
            record: manual.record
        )
        XCTAssertEqual(repairedManual.record, manual.record)
        let manualCache = try await store.cachedArtwork(gameID: fixture.gameID)
        XCTAssertEqual(manualCache?.record, manual.record)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manual.coverURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagedAutomatic.result.coverURL.path))

        let manifestURL = manual.coverURL.deletingLastPathComponent()
            .appendingPathComponent("manifest.json")
        let manifestBeforeRepeat = try Data(contentsOf: manifestURL)
        _ = try await store.reconcileAuthoritativeArtwork(
            gameID: fixture.gameID,
            record: manual.record
        )
        XCTAssertEqual(try Data(contentsOf: manifestURL), manifestBeforeRepeat)

        var externalTraversal = manual.record
        externalTraversal.coverFileName = "../outside.png"
        do {
            _ = try await store.reconcileAuthoritativeArtwork(
                gameID: fixture.gameID,
                record: externalTraversal
            )
            XCTFail("An authoritative record cannot escape the app-owned game cache")
        } catch let error as GameArtworkError {
            XCTAssertEqual(error, .cacheCorrupted)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: manual.coverURL.path))
    }

    func testWinningCommitPrunesUnrolledBackPreparedOrphans() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let initialURL = fixture.rootURL.appendingPathComponent("initial.png")
        let orphanURL = fixture.rootURL.appendingPathComponent("orphan.png")
        let winnerURL = fixture.rootURL.appendingPathComponent("winner.png")
        try writePNG(to: initialURL, width: 640, height: 480, fill: RGBA(46, 76, 166, 255))
        try writePNG(to: orphanURL, width: 640, height: 480, fill: RGBA(208, 76, 44, 255))
        try writePNG(to: winnerURL, width: 640, height: 480, fill: RGBA(52, 184, 106, 255))
        let store = GameArtworkStore(storageRootURL: fixture.cacheURL)
        let initial = try await store.setManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: initialURL
        )
        let orphan = try await store.prepareManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: orphanURL,
            previousRecord: initial.record
        )
        let winner = try await store.prepareManualArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL,
            sourceURL: winnerURL,
            previousRecord: initial.record
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: orphan.result.coverURL.path))

        let winnerDidCommit = try await store.commitPreparedArtworkChange(winner)
        XCTAssertTrue(winnerDidCommit)
        XCTAssertFalse(FileManager.default.fileExists(atPath: initial.coverURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.result.coverURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: winner.result.coverURL.path))
    }

    func testGeneratedPaletteMeetsWCAGTextAndAccentContrast() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sourceURL = try fixture.directory("Graphics/Titles")
            .appendingPathComponent("armaTitulo.png")
        try writePNG(to: sourceURL, width: 512, height: 384, fill: RGBA(116, 120, 124, 255))

        let generated = try await GameArtworkStore(
            storageRootURL: fixture.cacheURL
        ).ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let palette = try XCTUnwrap(generated).record.palette

        XCTAssertGreaterThanOrEqual(
            GameArtworkPalette.contrastRatio(palette.onBackground, palette.background),
            4.5
        )
        XCTAssertGreaterThanOrEqual(
            GameArtworkPalette.contrastRatio(palette.onSurface, palette.surface),
            4.5
        )
        XCTAssertGreaterThanOrEqual(
            GameArtworkPalette.contrastRatio(palette.onAccent, palette.accent),
            4.5
        )
        XCTAssertGreaterThanOrEqual(
            GameArtworkPalette.contrastRatio(palette.accent, palette.surface),
            3.0
        )
    }

    func testSymlinksOversizeCorruptAndUnrelatedImagesAreRejected() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let pictures = try fixture.directory("Graphics/Pictures")
        let outsideURL = fixture.rootURL.appendingPathComponent("outside.png")
        try writePNG(to: outsideURL, width: 512, height: 384, fill: RGBA(220, 40, 40, 255))
        try FileManager.default.createSymbolicLink(
            at: pictures.appendingPathComponent("introbg.png"),
            withDestinationURL: outsideURL
        )
        try Data(repeating: 7, count: 2_048)
            .write(to: pictures.appendingPathComponent("cover.png"))
        try Data("not an image".utf8)
            .write(to: pictures.appendingPathComponent("title.png"))
        try writePNG(
            to: pictures.appendingPathComponent("monster.png"),
            width: 512,
            height: 384,
            fill: RGBA(20, 180, 80, 255)
        )
        let store = GameArtworkStore(
            storageRootURL: fixture.cacheURL,
            limits: GameArtworkLimits(maximumFileBytes: 1_024)
        )
        let rejected = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        XCTAssertNil(rejected)

        let rootSymlink = fixture.rootURL.appendingPathComponent("linked-game", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: rootSymlink, withDestinationURL: fixture.gameURL)
        do {
            _ = try await store.ensureAutomaticArtwork(
                gameID: UUID(),
                engine: .rgssXP,
                gameRootURL: rootSymlink
            )
            XCTFail("A symlinked game root must be rejected")
        } catch let error as GameArtworkError {
            guard case .unsafeSource = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testCorruptSameNamedCachedCoverIsReplacedAndGameCacheSymlinkIsRejected() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sourceURL = try fixture.directory("Graphics/Titles")
            .appendingPathComponent("armaTitulo.png")
        try writePNG(to: sourceURL, width: 512, height: 384, fill: RGBA(20, 86, 164, 255))
        let store = GameArtworkStore(storageRootURL: fixture.cacheURL)
        let firstGeneration = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let first = try XCTUnwrap(firstGeneration)
        try Data("corrupt".utf8).write(to: first.coverURL, options: .atomic)
        let repairedGeneration = try await store.ensureAutomaticArtwork(
            gameID: fixture.gameID,
            engine: .rgssXP,
            gameRootURL: fixture.gameURL
        )
        let repaired = try XCTUnwrap(repairedGeneration)
        XCTAssertTrue(repaired.didRegenerate)
        _ = try imageDimensions(at: repaired.coverURL)

        let symlinkFixture = try Fixture()
        defer { symlinkFixture.remove() }
        let symlinkTitle = try symlinkFixture.directory("Graphics/Titles")
            .appendingPathComponent("armaTitulo.png")
        try writePNG(to: symlinkTitle, width: 512, height: 384, fill: RGBA(80, 40, 180, 255))
        try makeDirectory(symlinkFixture.cacheURL)
        let externalCache = try symlinkFixture.directory("external-cache")
        try FileManager.default.createSymbolicLink(
            at: symlinkFixture.cacheURL.appendingPathComponent(symlinkFixture.gameID.uuidString),
            withDestinationURL: externalCache
        )
        do {
            _ = try await GameArtworkStore(storageRootURL: symlinkFixture.cacheURL)
                .ensureAutomaticArtwork(
                    gameID: symlinkFixture.gameID,
                    engine: .rgssXP,
                    gameRootURL: symlinkFixture.gameURL
                )
            XCTFail("A symlinked per-game cache directory must be rejected")
        } catch let error as GameArtworkError {
            XCTAssertEqual(error, .invalidStorageRoot)
        }
    }
}

private struct Fixture {
    let rootURL: URL
    let gameURL: URL
    let cacheURL: URL
    let gameID = UUID()

    init() throws {
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-ArtworkTests-\(UUID().uuidString)", isDirectory: true)
        gameURL = rootURL.appendingPathComponent("Game", isDirectory: true)
        cacheURL = rootURL.appendingPathComponent("Artwork", isDirectory: true)
        try makeDirectory(gameURL)
    }

    func directory(_ relativePath: String) throws -> URL {
        try makeDirectory(gameURL.appendingPathComponent(relativePath, isDirectory: true))
    }

    func remove() {
        try? FileManager.default.removeItem(at: rootURL)
    }
}

private struct RGBA {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
    let alpha: CGFloat

    init(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8) {
        self.red = CGFloat(red) / 255
        self.green = CGFloat(green) / 255
        self.blue = CGFloat(blue) / 255
        self.alpha = CGFloat(alpha) / 255
    }
}

@discardableResult
private func makeDirectory(_ url: URL) throws -> URL {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func writePNG(
    to url: URL,
    width: Int,
    height: Int,
    fill: RGBA,
    transparentMargin: Int = 0
) throws {
    try makeDirectory(url.deletingLastPathComponent())
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "GameArtworkPipelineTests", code: 1)
    }
    context.clear(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(
        red: fill.red,
        green: fill.green,
        blue: fill.blue,
        alpha: fill.alpha
    ))
    let margin = min(transparentMargin, min(width, height) / 3)
    context.fill(CGRect(
        x: margin,
        y: margin,
        width: width - margin * 2,
        height: height - margin * 2
    ))
    guard let image = context.makeImage() else {
        throw NSError(domain: "GameArtworkPipelineTests", code: 2)
    }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        throw NSError(domain: "GameArtworkPipelineTests", code: 3)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "GameArtworkPipelineTests", code: 4)
    }
    try (data as Data).write(to: url, options: .atomic)
}

private func imageDimensions(at url: URL) throws -> (width: Int, height: Int) {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int else {
        throw NSError(domain: "GameArtworkPipelineTests", code: 5)
    }
    return (width, height)
}

/// Small pictures that look like the files of a real game, painted by the test.
private enum ArtworkSample {
    case plain(RGBA)
    case scene
    case sceneWithLogo
    case logo
    case band(top: Bool)
    case stockTitle

    /// The 8×8 average colours of the picture new projects start with.
    private static let stockTitleColours = "54065176186376475264154002723898688777898758805813a03a35949babbaabadd18c14a15b29c8ccbccdddcee29d"
        + "24a25a18c7b9cc8eeecee2ad23924916b6ca9cabee8ee29c000000000000000000000000431431430650650650650650"

    func write(to url: URL) throws {
        let size: (width: Int, height: Int) = switch self {
        case .logo: (320, 160)
        case .band: (512, 224)
        default: (512, 384)
        }
        guard let context = CGContext(
            data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw NSError(domain: "GameArtworkPipelineTests", code: 2) }
        // Drawn from the top, like the pictures themselves.
        func paint(_ color: RGBA, _ x: Int, _ y: Int, _ width: Int, _ height: Int) {
            context.setFillColor(CGColor(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha))
            context.fill(CGRect(x: x, y: size.height - y - height, width: width, height: height))
        }
        func paintLogo(x: Int, y: Int, scale: Double) {
            let part = { (value: Double) in Int((value * scale).rounded()) }
            for (index, color) in [
                RGBA(250, 210, 40, 255), RGBA(40, 70, 190, 255), RGBA(230, 60, 60, 255), RGBA(250, 250, 250, 255)
            ].enumerated() {
                paint(color, x + part(Double(index) * 80), y + part(Double(index % 2) * 30), part(80), part(120))
            }
        }
        switch self {
        case .plain(let color):
            paint(color, 0, 0, size.width, size.height)
        case .scene, .sceneWithLogo:
            paint(RGBA(90, 170, 240, 255), 0, 0, 512, 200)
            paint(RGBA(60, 150, 70, 255), 0, 200, 512, 184)
            paint(RGBA(240, 180, 60, 255), 380, 30, 70, 70)
            paint(RGBA(120, 70, 40, 255), 60, 220, 90, 120)
            if case .sceneWithLogo = self { paintLogo(x: 130, y: 40, scale: 0.75) }
        case .logo:
            paintLogo(x: 0, y: 0, scale: 1)
        case .band(let top):
            paint(top ? RGBA(250, 210, 40, 255) : RGBA(120, 220, 250, 255), 80, top ? 10 : 120, 350, 90)
        case .stockTitle:
            let grid = Self.stockTitleColours.compactMap(\.hexDigitValue)
            for cell in 0..<64 {
                let color = grid[(cell * 3)..<(cell * 3 + 3)].map { UInt8($0 * 16 + 8) }
                paint(RGBA(color[0], color[1], color[2], 255), cell % 8 * 64, cell / 8 * 48, 64, 48)
            }
        }
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(
                  url as CFURL, UTType.png.identifier as CFString, 1, nil
              ) else { throw NSError(domain: "GameArtworkPipelineTests", code: 3) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "GameArtworkPipelineTests", code: 4)
        }
    }
}

private func writeArtworkManifest(
    _ record: GameArtworkRecord,
    at directoryURL: URL
) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(record).write(
        to: directoryURL.appendingPathComponent("manifest.json"),
        options: .atomic
    )
}

private struct SourceSnapshot: Equatable {
    let paths: [String]
    let fileDigests: [String: String]
}

private func sourceSnapshot(at rootURL: URL) throws -> SourceSnapshot {
    let paths = try FileManager.default.subpathsOfDirectory(atPath: rootURL.path).sorted()
    var digests: [String: String] = [:]
    for path in paths {
        let url = rootURL.appendingPathComponent(path)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
        let digest = SHA256.hash(data: try Data(contentsOf: url))
        digests[path] = digest.map { String(format: "%02x", $0) }.joined()
    }
    return SourceSnapshot(paths: paths, fileDigests: digests)
}
