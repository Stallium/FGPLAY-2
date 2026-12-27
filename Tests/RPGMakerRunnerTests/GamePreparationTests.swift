import Foundation
import PlayerCore
import XCTest

/// Static synthetic projects only. No Ruby, game, native helper or user library runs.
final class GamePreparationTests: XCTestCase {
    private var roots: [URL] = []

    override func tearDownWithError() throws {
        for root in roots { try FileManager.default.removeItem(at: root) }
        roots.removeAll()
        try super.tearDownWithError()
    }

    func testKnownRecipeRawAndCodablePreserveEveryLegacyProfileIdentifier() throws {
        XCTAssertEqual(GameRuntimeRecipe.allCases.count, CertifiedXPGameProfile.allCases.count)
        for profile in CertifiedXPGameProfile.allCases {
            let recipe = try XCTUnwrap(GameRuntimeRecipe(rawValue: profile.rawValue))
            XCTAssertEqual(recipe.knownProfile, profile)
            XCTAssertEqual(recipe.rawValue, profile.rawValue)
            XCTAssertEqual(try JSONEncoder().encode(recipe), try JSONEncoder().encode(profile.rawValue))
            XCTAssertEqual(try JSONDecoder().decode(GameRuntimeRecipe.self, from: JSONEncoder().encode(profile.rawValue)), recipe)
        }
    }

    func testUnknownXPUsesExplicitGenericDefaultsWithoutBorrowingKnownProfile() throws {
        let root = try makeProject(folder: "Unknown XP", title: "Unknown XP")
        let recipe = try GamePreparationResolver.resolve(detected: detected(root, title: "Unknown XP"), rootURL: root)
        XCTAssertNil(recipe.knownProfile)
        XCTAssertEqual(recipe.rubyVersion, .ruby18)
        XCTAssertEqual(recipe.screenSize, ScreenSize(width: 640, height: 480))
        XCTAssertEqual(recipe.targetFramesPerSecond, 40)
        XCTAssertNil(recipe.customFixedFramerate)
        XCTAssertFalse(recipe.displayName.lowercased().contains("certific"))
        XCTAssertFalse(CertifiedXPGameProfile.allCases.contains { $0.rawValue == recipe.rawValue })
    }

    func testSaveCompatibilityIdentifierKeepsLegacyKnownBytesAndExcludesEveryGenericRuby() throws {
        for profile in CertifiedXPGameProfile.allCases {
            let recipe = GameRuntimeRecipe(profile)
            let identifier = try XCTUnwrap(recipe.saveCompatibilityIdentifier)
            XCTAssertEqual(identifier, "certified:\(profile.identifier)")
            XCTAssertEqual(
                try GameContentIdentity.saveCompatibilityIdentity(engine: .rgssXP, stableGameIdentifier: identifier),
                try GameContentIdentity.saveCompatibilityIdentity(engine: .rgssXP, stableGameIdentifier: "certified:\(profile.identifier)")
            )
        }
        for ruby in RGSSRubyVersion.allCases {
            XCTAssertNil(GameRuntimeRecipe(genericXP: ruby).saveCompatibilityIdentifier,
                         "A runtime recipe shared by unrelated games is never a cloud save identity")
        }
    }

    func testUnknownXPRespectsRecommendedRubyAndGenericRecipesRoundTripSeparately() throws {
        let root = try makeProject(folder: "Unknown Ruby", title: "Unknown Ruby")
        var identifiers: Set<String> = []
        for ruby in RGSSRubyVersion.allCases {
            let recipe = try GamePreparationResolver.resolve(detected: detected(root, title: "Unknown Ruby", recommendedRuby: ruby), rootURL: root)
            XCTAssertNil(recipe.knownProfile)
            XCTAssertEqual(recipe.rubyVersion, ruby)
            identifiers.insert(recipe.rawValue)
            XCTAssertEqual(try JSONDecoder().decode(GameRuntimeRecipe.self, from: JSONEncoder().encode(recipe)), recipe)
            XCTAssertEqual(GameRuntimeRecipe(rawValue: recipe.rawValue), recipe)
        }
        XCTAssertEqual(identifiers.count, RGSSRubyVersion.allCases.count)
    }

    func testUnknownRecipeRawValuesDoNotBecomeARecognizedDefault() throws {
        XCTAssertNil(GameRuntimeRecipe(rawValue: "pokemon_unknown"))
        XCTAssertNil(GameRuntimeRecipe(rawValue: "generic_xp_future_schema_999"))
        XCTAssertThrowsError(try JSONDecoder().decode(GameRuntimeRecipe.self, from: Data("\"pokemon_unknown\"".utf8)))
    }

    func testPreparationReceiptRejectsIdentityRecipeAndSchemaDrift() throws {
        let recipe = GameRuntimeRecipe(genericXP: .ruby18)
        let identity = GameContentIdentity(engine: .rgssXP, digest: String(repeating: "a", count: 64))
        let record = GamePreparationRecord(recipe: recipe, contentIdentity: identity, createdAt: Date(timeIntervalSince1970: 123))
        XCTAssertTrue(record.isApplicable(to: recipe, identity: identity))
        XCTAssertEqual(try JSONDecoder().decode(GamePreparationRecord.self, from: JSONEncoder().encode(record)), record)
        let changedIdentity = GameContentIdentity(engine: .rgssXP, digest: String(repeating: "b", count: 64))
        XCTAssertFalse(record.isApplicable(to: recipe, identity: changedIdentity))
        XCTAssertFalse(record.isApplicable(to: GameRuntimeRecipe(genericXP: .ruby19), identity: identity))
        let oldAlgorithm = GameContentIdentity(schemaVersion: 1, algorithm: GameContentIdentity.legacyAlgorithm, engine: .rgssXP, digest: identity.digest)
        XCTAssertFalse(record.isApplicable(to: recipe, identity: oldAlgorithm))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        object["schemaVersion"] = 999
        let future = try JSONDecoder().decode(GamePreparationRecord.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(future.isApplicable(to: recipe, identity: identity))
        object["schemaVersion"] = GamePreparationRecord.currentSchemaVersion
        object["recipeFingerprint"] = String(repeating: "0", count: 64)
        let alteredRecipe = try JSONDecoder().decode(GamePreparationRecord.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(alteredRecipe.isApplicable(to: recipe, identity: identity))
    }

    func testKnownZAndOpaloResolveTheirOwnRecipeWithTheSameAssetLayout() throws {
        for (title, profile) in [("Pokemon Z", CertifiedXPGameProfile.pokemonZ), ("Pokemon Opalo", .pokemonOpalo)] {
            let root = try makeProject(folder: title, title: title, titleAssets: true)
            let result = try GamePreparationResolver.resolve(detected: EngineDetector.detectGame(at: root), rootURL: root)
            XCTAssertEqual(result.knownProfile, profile)
            XCTAssertEqual(result.rubyVersion, profile.rubyVersion)
            XCTAssertEqual(result.screenSize, profile.screenSize)
        }
    }

    func testFolderAndDescriptorMatchingDifferentProfilesIsPreparedGenerically() throws {
        let root = try makeProject(folder: "Pokemon Z", title: "Pokemon Opalo", titleAssets: true)
        let game = try EngineDetector.detectGame(at: root)
        XCTAssertTrue(CertifiedXPGameProfile.pokemonZ.matches(detected: game, rootURL: root))
        XCTAssertTrue(CertifiedXPGameProfile.pokemonOpalo.matches(detected: game, rootURL: root))
        // Neither game's shims are installed; the game is prepared from its content.
        XCTAssertNil(try GamePreparationResolver.resolve(detected: game, rootURL: root).knownProfile)
    }

    func testTwoIdentityNeedlesInTitleDoNotSelectByEnumOrder() throws {
        let root = try makeProject(folder: "Mixed", title: "Pokemon Z Pokemon Opalo", titleAssets: true)
        let game = try EngineDetector.detectGame(at: root)
        XCTAssertTrue(CertifiedXPGameProfile.pokemonZ.matches(detected: game, rootURL: root))
        XCTAssertTrue(CertifiedXPGameProfile.pokemonOpalo.matches(detected: game, rootURL: root))
        XCTAssertNil(try GamePreparationResolver.resolve(detected: game, rootURL: root).knownProfile)
    }

    func testRecognizedTitleWithMissingRecipeAssetsStaysGeneric() throws {
        let root = try makeProject(folder: "Pokemon Z", title: "Pokemon Z")
        let recipe = try GamePreparationResolver.resolve(detected: EngineDetector.detectGame(at: root), rootURL: root)
        XCTAssertNil(recipe.knownProfile)
    }

    func testReminiscenciaShapeWithDifferentDistributionBytesStaysGeneric() throws {
        let root = try makeProject(folder: "ReminiscenciaV2_3", title: "Reminiscencia")
        for path in CertifiedXPGameProfile.pokemonReminiscencia.compatibilityPreset.requiredFiles {
            try write(Data("synthetic distribution; never a game".utf8), at: root.appendingPathComponent(path))
        }
        let recipe = try GamePreparationResolver.resolve(detected: detected(root, title: "Reminiscencia", recommendedRuby: .ruby30), rootURL: root)
        XCTAssertNil(recipe.knownProfile)
        XCTAssertEqual(recipe.rubyVersion, .ruby30)
    }

    func testNonXPEnginesCannotBorrowXPRecipeEvenWhenAssetsAndNameMatch() throws {
        let root = try makeProject(folder: "Pokemon Z", title: "Pokemon Z", titleAssets: true)
        for engine in EngineKind.allCases where engine != .rgssXP {
            let game = detected(root, title: "Pokemon Z", engine: engine)
            if [.rgssVX, .rgssVXAce].contains(engine), game.runtimeKind == .rgss {
                // VX and VX Ace are prepared generically, never as an XP game.
                XCTAssertNil(try GamePreparationResolver.resolve(detected: game, rootURL: root).knownProfile,
                             engine.rawValue)
            } else {
                XCTAssertThrowsError(try GamePreparationResolver.resolve(detected: game, rootURL: root), engine.rawValue)
            }
        }
    }

    func testPreparationDoesNotChangeSourceFilesOrCreateRuntimeAndSaveArtifacts() throws {
        let root = try makeProject(folder: "Unknown Immutable", title: "Unknown Immutable")
        try write(Data("original preload sentinel".utf8), at: root.appendingPathComponent("preload.rb"))
        let before = try fileSnapshot(root)
        _ = try GamePreparationResolver.resolve(detected: EngineDetector.detectGame(at: root), rootURL: root)
        XCTAssertEqual(try fileSnapshot(root), before)
    }

    private func makeProject(folder: String, title: String, titleAssets: Bool = false) throws -> URL {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("GamePreparation-\(UUID())", isDirectory: true)
        roots.append(parent)
        let root = parent.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try write(Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=\(title)\n".utf8), at: root.appendingPathComponent("Game.ini"))
        // Matches the existing EngineDetector fixtures: presence is deliberately
        // sufficient for detection, never evidence of executable Ruby validity.
        try write(Data(), at: root.appendingPathComponent("Data/Scripts.rxdata"))
        if titleAssets {
            for path in ["Graphics/Titles/custom_background.png", "Graphics/Titles/custom_pokelogo.png", "Graphics/Titles/pokestart.png", "Audio/BGM/Titulo.ogg"] {
                try write(Data("synthetic asset".utf8), at: root.appendingPathComponent(path))
            }
        }
        return root
    }

    private func detected(_ root: URL, title: String, engine: EngineKind = .rgssXP, recommendedRuby: RGSSRubyVersion? = nil) -> DetectedGame {
        DetectedGame(title: title, engine: engine, runtimeKind: .rgss, rootURL: root, entrypointURL: root.appendingPathComponent("Data/Scripts.rxdata"), version: nil, iconURL: nil, pokemonEssentialsLikely: false, bundledRubyVersion: nil, bundledRubyLibraryURL: nil, recommendedRubyVersion: recommendedRuby, runtimeRecommendationReason: nil)
    }

    private func write(_ bytes: Data, at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
    }

    private func fileSnapshot(_ root: URL) throws -> [String: Data] {
        let entries = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]))
        var result: [String: Data] = [:]
        for case let file as URL in entries where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            result[String(file.path.dropFirst(root.path.count + 1))] = try Data(contentsOf: file)
        }
        return result
    }
}
