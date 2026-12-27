import CompatibilityKit
import Foundation
import PlayerCore
@testable import RGSSRuntimeKit
import XCTest

final class GameExperienceTests: XCTestCase {
    func testPerGameOverridesResolveIndependently() async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let store = try GameExperienceSettingsStore(appPaths: fixture.paths)
        let gameID = UUID()
        var defaults = GameExperienceDefaults.default
        defaults.presentation.mode = .fill
        defaults.presentation.aspect = .fourThree
        defaults.performanceHUD.position = .bottomTrailing
        try await store.saveDefaults(defaults)
        try await store.saveOverrides(
            GameExperienceOverrides(
                presentation: GamePresentationOverrides(aspect: .sixteenNine, scale: .two),
                performanceHUD: PerformanceHUDOverrides(isEnabled: true)
            ),
            for: gameID
        )

        let effective = try await store.effectiveExperience(for: gameID)
        XCTAssertEqual(effective.presentation.mode, .fill)
        XCTAssertEqual(effective.presentation.aspect, .sixteenNine)
        XCTAssertEqual(effective.presentation.scale, .two)
        XCTAssertTrue(effective.performanceHUD.isEnabled)
        XCTAssertEqual(effective.performanceHUD.position, .bottomTrailing)
        XCTAssertEqual(effective.turbo, .default)
    }

    func testSchemaOneExperienceMigratesToFailClosedTurboDefaults() throws {
        let legacyDefaults = Data(
            #"{"schemaVersion":1,"presentation":{"schemaVersion":1,"mode":"fit","aspect":"original","scale":"automatic","isFullScreen":false,"lastWindowFrame":null},"performanceHUD":{"isEnabled":false,"mode":"compact","position":"topLeading","opacity":0.82,"interval":1.0,"constrainsViewport":true}}"#.utf8
        )
        let decodedDefaults = try JSONDecoder().decode(
            GameExperienceDefaults.self,
            from: legacyDefaults
        )
        XCTAssertEqual(
            decodedDefaults.schemaVersion,
            GameExperienceDefaults.schemaVersion
        )
        XCTAssertEqual(decodedDefaults.turbo, .default)

        let legacyOverrides = Data(
            #"{"schemaVersion":1,"presentation":{},"performanceHUD":{}}"#.utf8
        )
        let decodedOverrides = try JSONDecoder().decode(
            GameExperienceOverrides.self,
            from: legacyOverrides
        )
        XCTAssertEqual(
            decodedOverrides.schemaVersion,
            GameExperienceOverrides.schemaVersion
        )
        XCTAssertNil(decodedOverrides.turbo)
        XCTAssertEqual(
            decodedOverrides.resolving(over: .default).turbo,
            .default
        )
    }

    func testTurboPreferencesSchemaOnePreservesSelectionAndNewDefaultIsX2() throws {
        let legacy = Data(
            #"{"schemaVersion":1,"selectedScale":1250,"interactionMode":"toggle","audioPolicy":"mutedOutput"}"#.utf8
        )

        let migrated = try JSONDecoder().decode(
            TurboPreferences.self,
            from: legacy
        )

        XCTAssertEqual(migrated.schemaVersion, TurboPreferences.schemaVersion)
        XCTAssertEqual(migrated.selectedScale, .x125)
        XCTAssertEqual(migrated.interactionMode, .toggle)
        XCTAssertEqual(TurboPreferences.default.selectedScale, .x200)
        XCTAssertEqual(TurboPreferences.default.interactionMode, .toggle)

        let encoded = try JSONEncoder().encode(migrated)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        XCTAssertEqual(
            object["schemaVersion"] as? Int,
            TurboPreferences.schemaVersion
        )
        XCTAssertEqual(object["selectedScale"] as? Int, 1250)
    }

    func testTurboCertificationStrictDecoderRejectsSchemaDrift() throws {
        let runtimeConfigurationFingerprint =
            TurboRuntimeConfigurationIdentity.fingerprint(fields: [
                "fixture": "strict-decoder"
            ])
        let certifiedAt = Date(
            timeIntervalSince1970:
                floor(Date().timeIntervalSince1970) - 60
        )
        let policy = TurboCertificationPolicy(
            profileIdentifier: "pokemon_realidea",
            platform: .iOS,
            backend: .linkedMKXP,
            gameContentFingerprint: String(repeating: "1", count: 64),
            engineSourceFingerprint: String(repeating: "2", count: 64),
            hostBuildFingerprint: String(repeating: "3", count: 64),
            runtimeConfigurationFingerprint:
                runtimeConfigurationFingerprint,
            allowedScales: [.x125, .x150],
            nativeControlStrategy: .hostOnly,
            certifiesWholeRuntime: true,
            evidenceSHA256: String(repeating: "4", count: 64),
            certifiedAt: certifiedAt
        )
        let encoder = JSONEncoder()
        let validData = try encoder.encode(policy)
        let decoded = try TurboCertificationPolicy.decodeStrict(
            from: validData
        )
        XCTAssertEqual(decoded, policy)

        let encodedObject = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: validData
            ) as? [String: Any]
        )
        func assertRejected(
            _ mutation: (inout [String: Any]) -> Void,
            file: StaticString = #filePath,
            line: UInt = #line
        ) throws {
            var candidate = encodedObject
            mutation(&candidate)
            XCTAssertThrowsError(
                try TurboCertificationPolicy.decodeStrict(
                    from: JSONSerialization.data(
                        withJSONObject: candidate
                    )
                ),
                file: file,
                line: line
            )
        }

        try assertRejected { $0["selfApproved"] = true }
        try assertRejected { $0.removeValue(forKey: "evidenceSHA256") }
        try assertRejected { $0["allowedScales"] = [1250, 1250] }
        try assertRejected { $0["allowedScales"] = [1000, 1250] }
        try assertRejected { $0["backend"] = "helperMKXP" }
        try assertRejected {
            $0["runtimeConfigurationFingerprint"] =
                String(repeating: "A", count: 64)
        }

        let validText = try XCTUnwrap(
            String(data: validData, encoding: .utf8)
        )
        XCTAssertTrue(validText.hasPrefix("{"))
        let duplicateKeyData = Data(
            (
                #"{"schemaVersion":2,"# +
                String(validText.dropFirst())
            ).utf8
        )
        XCTAssertThrowsError(
            try TurboCertificationPolicy.decodeStrict(
                from: duplicateKeyData
            )
        )
        let escapedDuplicateKeyData = Data(
            (
                #"{"schema\u0056ersion":2,"# +
                String(validText.dropFirst())
            ).utf8
        )
        XCTAssertThrowsError(
            try TurboCertificationPolicy.decodeStrict(
                from: escapedDuplicateKeyData
            )
        )
        var oversizedData = validData
        oversizedData.append(
            Data(
                repeating: 0x20,
                count: 65_537 - validData.count
            )
        )
        XCTAssertEqual(oversizedData.count, 65_537)
        XCTAssertThrowsError(
            try TurboCertificationPolicy.decodeStrict(
                from: oversizedData
            )
        )

        let malformedNormalScale = TurboCertificationPolicy(
            profileIdentifier: "pokemon_realidea",
            platform: .iOS,
            backend: .linkedMKXP,
            gameContentFingerprint: String(repeating: "1", count: 64),
            engineSourceFingerprint: String(repeating: "2", count: 64),
            hostBuildFingerprint: String(repeating: "3", count: 64),
            runtimeConfigurationFingerprint:
                runtimeConfigurationFingerprint,
            allowedScales: [.normal, .x125],
            nativeControlStrategy: .hostOnly,
            certifiesWholeRuntime: true,
            evidenceSHA256: String(repeating: "4", count: 64),
            certifiedAt: certifiedAt
        )
        XCTAssertTrue(
            malformedNormalScale.allowedScales.contains(.normal),
            "The initializer must not silently sanitize malformed evidence."
        )
        XCTAssertFalse(malformedNormalScale.allows(
            .x125,
            profileIdentifier: "pokemon_realidea",
            platform: .iOS,
            backend: .linkedMKXP,
            gameContentFingerprint: String(repeating: "1", count: 64),
            engineSourceFingerprint: String(repeating: "2", count: 64),
            hostBuildFingerprint: String(repeating: "3", count: 64),
            runtimeConfigurationFingerprint:
                runtimeConfigurationFingerprint
        ))
    }

    func testCorruptSettingsArePreservedAndDefaultsRemainUsable() async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let settingsDirectory = try fixture.paths.settingsDirectoryURL
        let settingsURL = settingsDirectory.appendingPathComponent("global.json")
        try Data("not-json".utf8).write(to: settingsURL)
        let store = try GameExperienceSettingsStore(appPaths: fixture.paths)

        let value = try await store.loadDefaults()

        XCTAssertEqual(value, .default)
        let preserved = try FileManager.default.contentsOfDirectory(
            at: settingsDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("global.json.corrupt-") }
        XCTAssertEqual(preserved.count, 1)
        XCTAssertEqual(try Data(contentsOf: preserved[0]), Data("not-json".utf8))
    }

    func testFitFillAndInverseCoordinatesNeverDeformFramebuffer() {
        let logical = PresentationSize(width: 512, height: 384)
        let container = PresentationSize(width: 1_920, height: 1_080)
        let fit = PresentationGeometry.calculate(
            container: container,
            logicalSize: logical,
            preferences: GamePresentationPreferences(mode: .fit, aspect: .sixteenNine)
        )
        let fill = PresentationGeometry.calculate(
            container: container,
            logicalSize: logical,
            preferences: GamePresentationPreferences(mode: .fill, aspect: .sixteenNine)
        )

        XCTAssertEqual(fit.framebuffer.size.width / fit.framebuffer.size.height, 4.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(fill.framebuffer.size.width / fill.framebuffer.size.height, 4.0 / 3.0, accuracy: 0.0001)
        XCTAssertLessThan(fit.framebuffer.size.width, fit.viewport.size.width)
        XCTAssertGreaterThan(fill.framebuffer.size.height, fill.viewport.size.height)
        let center = PresentationPoint(x: 960, y: 540)
        let logicalCenter = fill.logicalPoint(forWindowPoint: center, logicalSize: logical)
        XCTAssertEqual(try XCTUnwrap(logicalCenter).x, 256, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(logicalCenter).y, 192, accuracy: 0.001)
    }

    func testFixedWindowScaleFallsBackWhenItDoesNotFit() {
        let geometry = PresentationGeometry.calculate(
            container: PresentationSize(width: 640, height: 480),
            logicalSize: PresentationSize(width: 512, height: 384),
            preferences: GamePresentationPreferences(scale: .four),
            visibleScreenSize: PresentationSize(width: 1_100, height: 800)
        )
        XCTAssertEqual(geometry.effectiveWindowScale, 2)
    }

    func testControllerProfileReportsConflictsAndMissingEssentials() {
        let shared = ControllerInputSource.button(index: 0)
        let profile = ControllerProfile(baseBindings: [
            ControllerActionBinding(action: .accept, sources: [shared]),
            ControllerActionBinding(action: .cancel, sources: [shared]),
            ControllerActionBinding(action: .up, sources: [.axis(index: 1, direction: .negative, deadZone: 0.2, threshold: 0.5, inverted: false)])
        ])

        XCTAssertEqual(Set(profile.conflicts()[shared.physicalIdentity] ?? []), [.accept, .cancel])
        XCTAssertTrue(profile.missingEssentialActions(for: .rmmz).contains(.menu))
        XCTAssertFalse(profile.missingEssentialActions(for: .rmmz).contains(.up))
    }

    func testControllerProfileCanReplaceAxisSettingsAndRemoveOneSource() {
        let original = ControllerInputSource.axis(
            index: 0,
            direction: .positive,
            deadZone: 0.2,
            threshold: 0.5,
            inverted: false
        )
        let secondary = ControllerInputSource.button(index: 0)
        var profile = ControllerProfile(baseBindings: [
            ControllerActionBinding(action: .right, sources: [original, secondary])
        ])
        let adjusted = ControllerInputSource.axis(
            index: 0,
            direction: .positive,
            deadZone: 0.3,
            threshold: 0.7,
            inverted: true
        )

        profile.assign(adjusted, to: .right)
        XCTAssertEqual(profile.baseBindings[0].sources.count, 2)
        XCTAssertTrue(profile.baseBindings[0].sources.contains(adjusted))
        XCTAssertFalse(profile.baseBindings[0].sources.contains(original))

        profile.remove(secondary, from: .right)
        XCTAssertEqual(profile.baseBindings[0].sources, [adjusted])
    }

    func testControllerSchemaOneMigratesWithoutLosingAssignments() throws {
        let source = ControllerInputSource.button(index: 3)
        let legacy = ControllerProfile(
            schemaVersion: 1,
            selectedDeviceGUID: "legacy-device",
            baseBindings: [ControllerActionBinding(action: .rgssX, sources: [source])],
            deviceOverrides: [ControllerDeviceOverride(
                deviceGUID: "legacy-device",
                modelName: "Legacy Pad",
                family: .generic,
                bindings: [ControllerActionBinding(action: .rgssX, sources: [source])]
            )]
        )
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any]
        )
        object.removeValue(forKey: "baseKeyBindings")
        if var overrides = object["deviceOverrides"] as? [[String: Any]] {
            for index in overrides.indices { overrides[index].removeValue(forKey: "keyBindings") }
            object["deviceOverrides"] = overrides
        }

        let migrated = try JSONDecoder().decode(
            ControllerProfile.self,
            from: JSONSerialization.data(withJSONObject: object)
        )

        XCTAssertEqual(migrated.schemaVersion, 4)
        XCTAssertEqual(migrated.selectedDeviceGUID, "legacy-device")
        XCTAssertEqual(migrated.sources(for: .action(.rgssX)), [source])
        XCTAssertTrue(migrated.baseKeyBindings.isEmpty)
        XCTAssertTrue(migrated.baseHostBindings.isEmpty)
        XCTAssertTrue(migrated.deviceOverrides[0].keyBindings.isEmpty)
        XCTAssertTrue(migrated.deviceOverrides[0].hostBindings.isEmpty)
    }

    func testFutureControllerAndExperienceSchemasFailClosed() throws {
        let futureController = Data(
            #"{"schemaVersion":999,"baseBindings":[]}"#.utf8
        )
        XCTAssertThrowsError(
            try JSONDecoder().decode(
                ControllerProfile.self,
                from: futureController
            )
        )

        let futureDefaults = Data(
            #"{"schemaVersion":999}"#.utf8
        )
        XCTAssertThrowsError(
            try JSONDecoder().decode(
                GameExperienceDefaults.self,
                from: futureDefaults
            )
        )

        let futureOverrides = Data(
            #"{"schemaVersion":999}"#.utf8
        )
        XCTAssertThrowsError(
            try JSONDecoder().decode(
                GameExperienceOverrides.self,
                from: futureOverrides
            )
        )

        let futureNestedTurbo = Data(
            #"{"schemaVersion":2,"presentation":{"schemaVersion":1,"mode":"fit","aspect":"original","scale":"automatic","isFullScreen":false,"lastWindowFrame":null},"performanceHUD":{"isEnabled":false,"mode":"compact","position":"topLeading","opacity":0.82,"interval":1.0,"constrainsViewport":true},"turbo":{"schemaVersion":999,"selectedScale":1500,"interactionMode":"hold","audioPolicy":"mutedOutput"}}"#.utf8
        )
        XCTAssertThrowsError(
            try JSONDecoder().decode(
                GameExperienceDefaults.self,
                from: futureNestedTurbo
            )
        )
    }

    func testTurboRuntimeConfigurationFingerprintIsCanonicalAndSensitive() {
        let first = TurboRuntimeConfigurationIdentity.fingerprint(fields: [
            "vsync": "false",
            "fixedFramerate": "40",
            "renderer": "metal"
        ])
        let reordered =
            TurboRuntimeConfigurationIdentity.fingerprint(fields: [
                "renderer": "metal",
                "fixedFramerate": "40",
                "vsync": "false"
            ])
        let changed =
            TurboRuntimeConfigurationIdentity.fingerprint(fields: [
                "renderer": "metal",
                "fixedFramerate": "60",
                "vsync": "false"
            ])

        XCTAssertEqual(first, reordered)
        XCTAssertEqual(first.count, 64)
        XCTAssertNotEqual(first, changed)
        XCTAssertEqual(
            TurboRuntimeConfigurationIdentity.algorithm,
            "rpgmr-turbo-runtime-config-v1"
        )
    }

    func testDirectKeyAssignmentReplacesSemanticConflict() {
        let source = ControllerInputSource.axis(
            index: 4,
            direction: .positive,
            deadZone: 0.15,
            threshold: 0.55,
            inverted: false
        )
        var profile = ControllerProfile(baseBindings: [
            ControllerActionBinding(action: .rgssA, sources: [source])
        ])

        profile.assign(source, to: .key(.s))

        XCTAssertTrue(profile.sources(for: .action(.rgssA)).isEmpty)
        XCTAssertEqual(profile.sources(for: .key(.s)), [source])
        XCTAssertTrue(profile.targetConflicts().isEmpty)
    }

    func testHostTurboBindingNeverSharesItsPhysicalInputWithTheGame() {
        let source = ControllerInputSource.button(index: 8)
        var profile = ControllerProfile(baseBindings: [
            ControllerActionBinding(action: .rgssZ, sources: [source])
        ])

        profile.assign(source, to: .host(.appTurbo))

        XCTAssertTrue(profile.sources(for: .action(.rgssZ)).isEmpty)
        XCTAssertEqual(
            profile.sources(for: .host(.appTurbo)),
            [source]
        )
        XCTAssertTrue(profile.targetConflicts().isEmpty)

        let roundTrip = try? JSONDecoder().decode(
            ControllerProfile.self,
            from: JSONEncoder().encode(profile)
        )
        XCTAssertEqual(
            roundTrip?.sources(for: .host(.appTurbo)),
            [source]
        )
    }

    func testKeyboardCatalogueUsesStableSDLScancodes() {
        XCTAssertEqual(GameKeyboardKey.s.sdlScancode, 22)
        XCTAssertEqual(GameKeyboardKey.d.sdlScancode, 7)
        XCTAssertEqual(GameKeyboardKey.leftShift.sdlScancode, 225)
        XCTAssertEqual(GameKeyboardKey.f12.sdlScancode, 69)
        XCTAssertEqual(GameKeyboardKey.numpadEnter.sdlScancode, 88)
        XCTAssertEqual(Set(GameKeyboardKey.allCases.map(\.rawValue)).count, GameKeyboardKey.allCases.count)
    }

    func testUraniumAndRejuvenationProfilesExposeRecommendedDirectKeys() {
        let uranium = ControllerProfile.default(for: .rgssXP, gameProfile: .pokemonUranium)
        let rejuvenation = ControllerProfile.default(for: .rgssXP, gameProfile: .pokemonRejuvenation)
        XCTAssertTrue(Set(uranium.baseKeyBindings.map(\.key)).isSuperset(of: [.s, .d, .leftShift, .tab, .m, .f12]))
        XCTAssertTrue(Set(rejuvenation.baseKeyBindings.map(\.key)).isSuperset(of: [.s, .d, .leftShift, .q, .w, .f12]))
    }

    func testNewGameControllerPresetsMatchInspectedGameInputs() {
        let nova = ControllerProfile.default(for: .rgssXP, gameProfile: .pokemonNova)
        XCTAssertEqual(nova.sources(for: .action(.rgssC)), [.button(index: 0)])
        XCTAssertEqual(nova.sources(for: .action(.rgssX)), [.button(index: 9)])
        XCTAssertTrue(Set(nova.baseKeyBindings.map(\.key)).isSuperset(of: [.z, .a, .s]))

        let relict = ControllerProfile.default(for: .rgssXP, gameProfile: .pokemonRelict)
        XCTAssertEqual(relict.sources(for: .action(.rgssZ)), [.button(index: 3)])
        XCTAssertEqual(relict.sources(for: .key(.leftAlt)), [.button(index: 6)])
        XCTAssertTrue(relict.targetConflicts().isEmpty)

        let realidea = ControllerProfile.default(for: .rgssXP, gameProfile: .pokemonRealidea)
        XCTAssertEqual(realidea.sources(for: .key(.m)), [.button(index: 6)])
        XCTAssertEqual(realidea.sources(for: .key(.f)), [.button(index: 7)])
        XCTAssertEqual(realidea.sources(for: .key(.v)), [.button(index: 8)])
        XCTAssertEqual(realidea.sources(for: .action(.rgssX)).first?.physicalIdentity, "axis:4:positive")
        XCTAssertTrue(realidea.targetConflicts().isEmpty)
    }

    func testPresetMigrationOnlyFillsEmptyTargetsAndPreservesCustomization() {
        var old = ControllerProfile.default(for: .rgssXP)
        old.schemaVersion = 2
        old.appliedPresetRevision = nil
        old.baseBindings[old.baseBindings.firstIndex(where: { $0.action == .rgssC })!].sources = [.button(index: 11)]
        old.baseKeyBindings = [ControllerKeyBinding(key: .m, sources: [])]

        let migrated = old.applyingRecommendedPreset(for: .pokemonRealidea)
        XCTAssertEqual(migrated.schemaVersion, ControllerProfile.schemaVersion)
        XCTAssertEqual(migrated.sources(for: .action(.rgssC)), [.button(index: 11)])
        XCTAssertEqual(migrated.sources(for: .key(.m)), [.button(index: 6)])
        XCTAssertEqual(migrated.sources(for: .key(.f)), [.button(index: 7)])
        XCTAssertEqual(migrated.appliedPresetRevision, 1)
    }

    @MainActor
    func testAppearanceAndOnlineConsentPersistPerDeviceAndGame() {
        let suite = "RPGMR-Appearance-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let appearance = AppAppearancePreferencesStore(defaults: defaults, storageKey: "appearance")
        appearance.preferences.mode = .light
        appearance.preferences.accent = .violet
        appearance.preferences.touchControlOpacity = 0.45
        appearance.preferences.logo = .letters
        let reloaded = AppAppearancePreferencesStore(defaults: defaults, storageKey: "appearance")
        XCTAssertEqual(reloaded.preferences.mode, .light)
        XCTAssertEqual(reloaded.preferences.accent, .violet)
        XCTAssertEqual(reloaded.preferences.touchControlOpacity, 0.45)
        XCTAssertEqual(reloaded.preferences.logo, .letters)

        let gameID = UUID()
        let consent = GameOnlineConsentStore(gameID: gameID, defaults: defaults)
        consent.setEnabled(true, service: .rejuvenationVersionCheck)
        let reloadedConsent = GameOnlineConsentStore(gameID: gameID, defaults: defaults)
        XCTAssertTrue(reloadedConsent.isEnabled(.rejuvenationVersionCheck))
        XCTAssertFalse(GameOnlineConsentStore(gameID: UUID(), defaults: defaults)
            .isEnabled(.rejuvenationVersionCheck))
    }

    func testCustomAppearanceAccentAlwaysResolvesOpaqueForReadableControls() {
        var preferences = AppAppearancePreferences.default
        preferences.accent = .custom
        preferences.customAccent = AppRGBAColor(
            red: 0.92,
            green: 0.88,
            blue: 0.18,
            alpha: 0.05
        )

        XCTAssertEqual(preferences.resolvedAccent.alpha, 1)
        XCTAssertEqual(preferences.resolvedAccent.red, 0.92)
        XCTAssertEqual(preferences.resolvedAccent.green, 0.88)
        XCTAssertEqual(preferences.resolvedAccent.blue, 0.18)
    }

    func testOnlineSnapshotManifestRejectsTraversalAndVerifiesHashes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-Online-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("test".utf8).write(to: root.appendingPathComponent("OnlineCore.txt"))
        let unlicensedManifest = UraniumOnlineSnapshotManifest(
            capturedAt: Date(timeIntervalSince1970: 0),
            sourceHost: "pokemonuranium.org",
            redistributionLicenseVerified: false,
            entries: [UraniumOnlineSnapshotEntry(
                name: "OnlineCore.txt",
                url: URL(string: "https://pokemonuranium.org/OnlineScripts/OnlineCore.txt")!,
                sha256: "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08",
                byteCount: 4
            )]
        )
        XCTAssertThrowsError(try unlicensedManifest.verifySnapshot(at: root)) { error in
            XCTAssertEqual(
                error as? GameOnlineServiceError,
                .redistributionLicenseNotVerified
            )
        }
        let manifest = UraniumOnlineSnapshotManifest(
            capturedAt: unlicensedManifest.capturedAt,
            sourceHost: unlicensedManifest.sourceHost,
            redistributionLicenseVerified: true,
            entries: unlicensedManifest.entries
        )
        XCTAssertNoThrow(try manifest.verifySnapshot(at: root))

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoder.encode(manifest)) as? [String: Any]
        )
        var entries = try XCTUnwrap(object["entries"] as? [[String: Any]])
        entries[0]["name"] = "../escape.rb"
        object["entries"] = entries
        XCTAssertThrowsError(try UraniumOnlineSnapshotManifest.decode(
            JSONSerialization.data(withJSONObject: object)
        ))
    }

    func testCertifiedProfilePacingAndAudioPoliciesAreGameSpecific() {
        let expectedFixedRates: [CertifiedXPGameProfile: Int?] = [
            .pokemonZ: nil,
            .pokemonAnil: 60,
            .pokemonIberia: 40,
            .pokemonOpalo: 40,
            .pokemonTitan: 40,
            .pokemonAfricanvs: nil,
            .pokemonUranium: nil,
            .pokemonRejuvenation: nil,
            .pokemonNova: 60,
            .pokemonRealidea: 40,
            .pokemonReminiscencia: nil,
            .pokemonRelict: 60
        ]

        for profile in CertifiedXPGameProfile.allCases {
            XCTAssertEqual(
                profile.customFixedFramerate,
                expectedFixedRates[profile] ?? nil,
                profile.displayName
            )
            XCTAssertFalse(profile.customFrameSkip, profile.displayName)
            XCTAssertTrue(profile.audioPolicy.enablesOutputLimiter, profile.displayName)
            XCTAssertEqual(profile.audioPolicy.preferredEffectResampler, .bsinc24, profile.displayName)
        }
    }

    func testPokemonAnilManifestAndOfficialReleaseValidation() throws {
        let source = """
        GAME_VERSION = "4.1.0"
        FORCE_UPDATE='true'
        DOWNLOAD_URL="https://github.com/Pokemon-Fan-Games/AnilReleases/releases/latest/download/POKEMON_ANIL.zip"
        """
        let descriptor = try GameOnlineServiceCoordinator.parsePokemonAnilManifest(source)
        XCTAssertEqual(descriptor.version, "4.1.0")
        XCTAssertTrue(descriptor.forcesUpdate)
        XCTAssertEqual(
            descriptor.announcedDownloadURL.path,
            "/Pokemon-Fan-Games/AnilReleases/releases/latest/download/POKEMON_ANIL.zip"
        )

        let digest = String(repeating: "a", count: 64)
        let releaseData = Data("""
        {
          "tag_name": "v4.1.0",
          "assets": [{
            "name": "POKEMON_ANIL.zip",
            "size": 631364235,
            "browser_download_url": "https://github.com/Pokemon-Fan-Games/AnilReleases/releases/download/v4.1.0/POKEMON_ANIL.zip",
            "digest": "sha256:\(digest)"
          }]
        }
        """.utf8)
        let checkedAt = Date(timeIntervalSince1970: 123)
        let report = try GameOnlineServiceCoordinator.validatePokemonAnilRelease(
            descriptor: descriptor,
            releaseData: releaseData,
            checkedAt: checkedAt
        )
        XCTAssertEqual(report.latestVersion, "4.1.0")
        XCTAssertEqual(report.asset.byteCount, 631_364_235)
        XCTAssertEqual(report.asset.sha256, digest)
        XCTAssertEqual(report.checkedAt, checkedAt)

        XCTAssertThrowsError(try GameOnlineServiceCoordinator.parsePokemonAnilManifest(
            source.replacingOccurrences(of: "https://github.com", with: "http://example.invalid")
        ))
        XCTAssertThrowsError(try GameOnlineServiceCoordinator.validatePokemonAnilRelease(
            descriptor: descriptor,
            releaseData: Data(String(decoding: releaseData, as: UTF8.self)
                .replacingOccurrences(of: "sha256:\(digest)", with: "sha256:not-a-digest").utf8)
        )) { error in
            XCTAssertEqual(error as? GameOnlineServiceError, .missingReleaseDigest)
        }
    }

    func testPokemonAnilArchiveRejectsTraversalAndDuplicatePaths() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-AnilZip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let safeArchive = root.appendingPathComponent("safe.zip")
        try makeCentralDirectoryOnlyZip(entries: ["Pokemon Anil/Game.ini", "Pokemon Anil/Data/Scripts.rxdata"])
            .write(to: safeArchive)
        XCTAssertNoThrow(try PokemonAnilUpdateCoordinator.validateOfficialArchive(at: safeArchive))

        let traversalArchive = root.appendingPathComponent("traversal.zip")
        try makeCentralDirectoryOnlyZip(entries: ["../escape.txt"]).write(to: traversalArchive)
        XCTAssertThrowsError(try PokemonAnilUpdateCoordinator.validateOfficialArchive(at: traversalArchive))

        let duplicateArchive = root.appendingPathComponent("duplicate.zip")
        try makeCentralDirectoryOnlyZip(entries: ["Data/Game.ini", "data/game.ini"]).write(to: duplicateArchive)
        XCTAssertThrowsError(try PokemonAnilUpdateCoordinator.validateOfficialArchive(at: duplicateArchive))

        var localMismatch = makeCentralDirectoryOnlyZip(entries: ["Pokemon Anil/Game.ini"])
        localMismatch[30] = Character("X").asciiValue!
        let mismatchArchive = root.appendingPathComponent("local-mismatch.zip")
        try localMismatch.write(to: mismatchArchive)
        XCTAssertThrowsError(try PokemonAnilUpdateCoordinator.validateOfficialArchive(at: mismatchArchive))

        var ambiguousEOCD = makeCentralDirectoryOnlyZip(entries: ["Pokemon Anil/Game.ini"])
        let realEOCDOffset = ambiguousEOCD.count - 22
        ambiguousEOCD.replaceLittleEndian(UInt16(22), at: realEOCDOffset + 20)
        var fakeEOCD = Data()
        fakeEOCD.appendLittleEndian(UInt32(0x0605_4b50))
        fakeEOCD.append(Data(repeating: 0, count: 18))
        ambiguousEOCD.append(fakeEOCD)
        let ambiguousArchive = root.appendingPathComponent("ambiguous-eocd.zip")
        try ambiguousEOCD.write(to: ambiguousArchive)
        XCTAssertThrowsError(
            try PokemonAnilUpdateCoordinator.validateOfficialArchive(at: ambiguousArchive)
        )

        var unsupportedFlags = makeCentralDirectoryOnlyZip(entries: ["Pokemon Anil/Game.ini"])
        let centralOffset = 30 + Data("Pokemon Anil/Game.ini".utf8).count + 1
        unsupportedFlags.replaceLittleEndian(UInt16(0x0020), at: 6)
        unsupportedFlags.replaceLittleEndian(UInt16(0x0020), at: centralOffset + 8)
        let unsupportedFlagsArchive = root.appendingPathComponent("unsupported-flags.zip")
        try unsupportedFlags.write(to: unsupportedFlagsArchive)
        XCTAssertThrowsError(
            try PokemonAnilUpdateCoordinator.validateOfficialArchive(at: unsupportedFlagsArchive)
        )
    }

    func testPokemonAnilUpdaterRejectsEqualDowngradeAndMalformedVersions() {
        XCTAssertNoThrow(try PokemonAnilUpdateCoordinator.validateUpgrade(
            currentVersion: "4.0.3",
            requestedVersion: "4.1.1"
        ))
        XCTAssertThrowsError(try PokemonAnilUpdateCoordinator.validateUpgrade(
            currentVersion: "4.1.1",
            requestedVersion: "4.1.1"
        ))
        XCTAssertThrowsError(try PokemonAnilUpdateCoordinator.validateUpgrade(
            currentVersion: "4.1.1",
            requestedVersion: "4.0.3"
        ))
        XCTAssertThrowsError(try PokemonAnilUpdateCoordinator.validateUpgrade(
            currentVersion: "desconocida",
            requestedVersion: "4.1.1"
        ))
    }

    func testPokemonAnilUpdaterBootstrapsVersionFromOfficialConfig() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "PokemonAnilVersion-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(
            "CURRENT_GAME_VERSION=4.0.3\nPASTEBIN_URL=https://pastebin.com/raw/example\n".utf8
        ).write(to: root.appendingPathComponent("pu_config"))
        let gameID = UUID()

        XCTAssertTrue(PokemonAnilUpdateCoordinator.isSupportedManagedImportName(
            gameID.uuidString,
            gameID: gameID
        ))
        XCTAssertTrue(PokemonAnilUpdateCoordinator.isSupportedManagedImportName(
            "Pokemon Anil-\(gameID.uuidString)",
            gameID: gameID
        ))
        XCTAssertFalse(PokemonAnilUpdateCoordinator.isSupportedManagedImportName(
            ".rpgmr-anil-update-\(gameID.uuidString)",
            gameID: gameID
        ))
        XCTAssertFalse(PokemonAnilUpdateCoordinator.isSupportedManagedImportName(
            "Pokemon Anil-\(UUID().uuidString)",
            gameID: gameID
        ))

        XCTAssertEqual(
            try PokemonAnilUpdateCoordinator.detectInstalledVersion(
                at: root,
                gameID: gameID
            ),
            "4.0.3"
        )
        XCTAssertNoThrow(
            try PokemonAnilUpdateCoordinator.validateUpgrade(
                currentVersion: "4.0.3",
                requestedVersion: "4.1.1"
            )
        )

        try Data("CURRENT_GAME_VERSION=4.0.3\nCURRENT_GAME_VERSION=4.1.1\n".utf8)
            .write(to: root.appendingPathComponent("pu_config"), options: .atomic)
        XCTAssertThrowsError(
            try PokemonAnilUpdateCoordinator.detectInstalledVersion(
                at: root,
                gameID: gameID
            )
        ) { error in
            XCTAssertEqual(
                error.localizedDescription,
                PokemonAnilUpdateError.currentVersionUnknown.localizedDescription
            )
        }
    }

    func testPokemonAnilRecoveryQuarantinesCorruptJournalWithoutDeletingPrevious() throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let importsRoot = try fixture.paths.importsDirectoryURL
        let transactionID = UUID()
        let transactionRoot = importsRoot.appendingPathComponent(
            ".rpgmr-anil-update-\(transactionID.uuidString)",
            isDirectory: true
        )
        let previousRoot = transactionRoot.appendingPathComponent("Previous", isDirectory: true)
        try FileManager.default.createDirectory(
            at: previousRoot,
            withIntermediateDirectories: true
        )
        let sentinel = previousRoot.appendingPathComponent("preserved-save.rxdata")
        try Data("must-survive".utf8).write(to: sentinel)
        try Data("{not-valid-json".utf8).write(
            to: transactionRoot.appendingPathComponent("journal.json")
        )

        XCTAssertNoThrow(try PokemonAnilUpdateCoordinator.recoverInterruptedUpdates(
            appPaths: fixture.paths
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: transactionRoot.path))

        let quarantines = try FileManager.default.contentsOfDirectory(
            at: importsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ).filter { $0.lastPathComponent.hasPrefix(".rpgmr-anil-quarantine-") }
        XCTAssertEqual(quarantines.count, 1)
        let quarantinedSentinel = try XCTUnwrap(quarantines.first)
            .appendingPathComponent("Previous/preserved-save.rxdata")
        XCTAssertEqual(try Data(contentsOf: quarantinedSentinel), Data("must-survive".utf8))
    }

    func testOnlineClientRejectsNonHTTPSBeforeNetworkAndRedactsTransportErrors() async {
        let client = GameOnlineServiceCoordinator()
        do {
            _ = try await client.fetch(
                URL(string: "http://www.rebornevo.com/private?token=secret")!,
                allowedHosts: ["www.rebornevo.com"],
                maximumByteCount: 1_024
            )
            XCTFail("Expected disallowed URL")
        } catch {
            XCTAssertEqual(error as? GameOnlineServiceError, .disallowedURL)
        }
        let diagnostic = GameOnlineServiceCoordinator.redactedDiagnostic(
            for: URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLStringErrorKey: "https://host/token-secret"])
        )
        XCTAssertFalse(diagnostic.contains("token-secret"))
        XCTAssertEqual(diagnostic, "online_transport_error=-1004")
    }

    func testBehaviorParityThresholdsMatchPokemonZContract() {
        let reference = parity(platform: .iOS, walk: 1_000, run: 500, timer: 1, transition: 800, audio: 2_000)
        let passing = parity(platform: .runnerMac, walk: 1_029, run: 514, timer: 1.019, transition: 823, audio: 2_059)
        let failing = parity(platform: .runnerMac, walk: 1_031, run: 500, timer: 1, transition: 800, audio: 2_000)
        XCTAssertTrue(passing.temporalDeviation(from: reference).satisfiesPokemonZThresholds)
        XCTAssertFalse(failing.temporalDeviation(from: reference).satisfiesPokemonZThresholds)
    }

    private func parity(
        platform: BehaviorParityMetrics.ReferencePlatform,
        walk: Double,
        run: Double,
        timer: Double,
        transition: Double,
        audio: Double
    ) -> BehaviorParityMetrics {
        BehaviorParityMetrics(
            gameID: UUID(uuidString: "580E7623-7994-41B1-9F2A-67411B3EAE8C")!,
            platform: platform,
            displayRefreshRate: 60,
            targetFramesPerSecond: 60,
            effectiveFramesPerSecond: 60,
            frameTimeP95Milliseconds: 16.67,
            maximumFrameTimeMilliseconds: 20,
            logicTickP95Milliseconds: 16.67,
            walkingTileMilliseconds: walk,
            runningTileMilliseconds: run,
            timerRate: timer,
            transitionDurationMilliseconds: transition,
            audioDurationMilliseconds: audio,
            inputLatencyP95Milliseconds: 20,
            sampleDurationSeconds: 600,
            sampleCount: 36_000,
            profileFingerprint: "fixture"
        )
    }
}

@MainActor
final class MacTurboExperimentalConsentTests: XCTestCase {
    func testConsentPersistsRejectsEveryIdentityDriftAndRevokes() throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let gameID = UUID()
        let identity = makeMacTurboIdentity(gameID: gameID)
        let store = MacTurboExperimentalConsentStore(
            gameID: gameID,
            rootURL: fixture.root
        )

        try store.accept(identity: identity)
        let accepted = try XCTUnwrap(store.consent)
        XCTAssertTrue(accepted.isStructurallyValid())
        XCTAssertTrue(accepted.permits(identity: identity))
        XCTAssertEqual(accepted.maximumScale, .x125)
        XCTAssertEqual(accepted.audioPolicy, .mutedOutput)
        XCTAssertFalse(
            MacTurboExperimentalConsent(
                identity: identity,
                maximumScale: .x150
            ).isStructurallyValid()
        )
        XCTAssertFalse(
            MacTurboExperimentalConsent(
                identity: identity,
                maximumScale: .x200
            ).isStructurallyValid()
        )
        XCTAssertFalse(
            MacTurboExperimentalConsent(
                identity: identity,
                audioPolicy: .normalOutput
            ).isStructurallyValid()
        )

        let reloaded = MacTurboExperimentalConsentStore(
            gameID: gameID,
            rootURL: fixture.root
        )
        XCTAssertEqual(reloaded.consent, accepted)

        let drifts = [
            makeMacTurboIdentity(
                gameID: UUID(),
                base: identity
            ),
            makeMacTurboIdentity(
                engine: .rgssVX,
                base: identity
            ),
            makeMacTurboIdentity(
                profileIdentifier: "changed_profile",
                base: identity
            ),
            makeMacTurboIdentity(
                launchProfileFingerprint:
                    String(repeating: "9", count: 64),
                base: identity
            ),
            makeMacTurboIdentity(
                selectedRunnerVariant: .ruby19,
                base: identity
            ),
            makeMacTurboIdentity(
                gameContentFingerprint:
                    String(repeating: "8", count: 64),
                base: identity
            ),
            makeMacTurboIdentity(
                helperExecutableFingerprint:
                    String(repeating: "7", count: 64),
                base: identity
            ),
            makeMacTurboIdentity(
                hostBuildFingerprint:
                    String(repeating: "6", count: 64),
                base: identity
            ),
            makeMacTurboIdentity(
                appVersion: "2.0",
                base: identity
            ),
            makeMacTurboIdentity(
                buildNumber: "200",
                base: identity
            )
        ]
        for drift in drifts {
            XCTAssertFalse(
                accepted.permits(identity: drift),
                "Una identidad modificada no puede reutilizar consentimiento."
            )
        }

        try reloaded.revoke()
        XCTAssertNil(reloaded.consent)
        XCTAssertNil(
            try MacTurboExperimentalConsentStore.loadConsent(
                for: gameID,
                rootURL: fixture.root
            )
        )
    }

    func testCorruptConsentIsFailClosedAndCanBeRenewed() throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let gameID = UUID()
        let identity = makeMacTurboIdentity(gameID: gameID)
        let store = MacTurboExperimentalConsentStore(
            gameID: gameID,
            rootURL: fixture.root
        )
        try store.accept(identity: identity)

        let fileURL = fixture.root
            .appendingPathComponent("GameRuntime", isDirectory: true)
            .appendingPathComponent(
                gameID.uuidString.lowercased(),
                isDirectory: true
            )
            .appendingPathComponent(
                "turbo-experimental-consent-macos.json"
            )
        try Data("{corrupt".utf8).write(to: fileURL, options: .atomic)

        let corrupt = MacTurboExperimentalConsentStore(
            gameID: gameID,
            rootURL: fixture.root
        )
        XCTAssertNil(corrupt.consent)
        XCTAssertNotNil(corrupt.lastErrorMessage)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: fileURL.appendingPathExtension("corrupt").path
            )
        )

        try corrupt.accept(identity: identity)
        XCTAssertTrue(
            try XCTUnwrap(corrupt.consent).permits(identity: identity)
        )
        XCTAssertNoThrow(try corrupt.revoke())
    }

    func testStrictAndCandidateRunsExcludeStoredExperimentalConsent()
        async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let gameID = UUID()
        let identity = makeMacTurboIdentity(gameID: gameID)
        let store = MacTurboExperimentalConsentStore(
            gameID: gameID,
            rootURL: fixture.root
        )
        try store.accept(identity: identity)
        let gameRoot = fixture.root.appendingPathComponent(
            "Game",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: gameRoot,
            withIntermediateDirectories: true
        )
        let request = LaunchRequest(
            gameID: gameID,
            gameTitle: "Turbo Fixture",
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
            saveLocation: .sandbox(
                fixture.root.appendingPathComponent(
                    "Saves",
                    isDirectory: true
                )
            )
        )
        let runtime = RGSSRuntimeSession()

        for key in [
            "RPGMR_CERTIFICATION_STRICT",
            "RPGMR_CERTIFICATION_CANDIDATE"
        ] {
            let result =
                try await runtime.prepareExperimentalTurboPreflight(
                    for: request,
                    processEnvironment: [key: "1"],
                    consentRootURL: fixture.root
                )
            XCTAssertNil(result.admittedConsent)
            XCTAssertTrue(
                result.blockReason?.contains("Strict/Candidate") == true
            )
        }
    }

}

final class SaveBackupStoreTests: XCTestCase {
    func testExperimentalTurboBackupsAreAlwaysNewVerifiedAndRetainFive()
        async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let saveRoot = fixture.root.appendingPathComponent(
            "TurboSave",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: saveRoot,
            withIntermediateDirectories: true
        )
        let store = try SaveBackupStore(appPaths: fixture.paths)
        let gameID = UUID()
        var createdIDs: [UUID] = []

        for index in 0..<7 {
            try Data("slot-\(index)".utf8).write(
                to: saveRoot.appendingPathComponent("Save01.rxdata"),
                options: .atomic
            )
            let backup = try await store.createBackup(
                gameID: gameID,
                gameFingerprint: "portable-legacy-fingerprint",
                gameTitle: "Turbo Fixture",
                engine: .rgssXP,
                saveRoot: saveRoot,
                kind: .experimentalTurboSafety
            )
            createdIDs.append(backup.id)
            XCTAssertEqual(backup.displayName, "Antes de Turbo EXP")
            XCTAssertNotNil(backup.integrityVerifiedAt)
        }

        let retained = try await store.listBackups(for: gameID)
            .filter { $0.kind == .experimentalTurboSafety }
        XCTAssertEqual(
            retained.count,
            SaveBackupStore.experimentalTurboRetentionLimit
        )
        XCTAssertEqual(Set(retained.map(\.id)).count, 5)
        XCTAssertFalse(Set(retained.map(\.id)).contains(createdIDs[0]))
        XCTAssertFalse(Set(retained.map(\.id)).contains(createdIDs[1]))
        for backup in retained {
            let verified = try await store.verifyBackup(
                gameID: gameID,
                backupID: backup.id
            )
            XCTAssertEqual(verified.manifest, backup.manifest)
        }

        let newest = try XCTUnwrap(retained.first)
        try Data("mutated".utf8).write(
            to: saveRoot.appendingPathComponent("Save01.rxdata"),
            options: .atomic
        )
        try await store.restoreBackup(
            gameID: gameID,
            backupID: newest.id,
            expectedGameFingerprint: "portable-legacy-fingerprint",
            gameTitle: "Turbo Fixture",
            engine: .rgssXP,
            saveRoot: saveRoot,
            isGameRunning: false
        )
        XCTAssertNotEqual(
            try Data(
                contentsOf:
                    saveRoot.appendingPathComponent("Save01.rxdata")
            ),
            Data("mutated".utf8)
        )
    }

    func testBackupRestoreAndPackageRoundTrip() async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let fileManager = FileManager.default
        let saveRoot = fixture.root.appendingPathComponent("ActiveSave", isDirectory: true)
        try fileManager.createDirectory(at: saveRoot, withIntermediateDirectories: true)
        try Data("slot-one".utf8).write(to: saveRoot.appendingPathComponent("Save01.rxdata"))
        try fileManager.createDirectory(at: saveRoot.appendingPathComponent("config"), withIntermediateDirectories: true)
        try Data("settings".utf8).write(to: saveRoot.appendingPathComponent("config/options.json"))
        let store = try SaveBackupStore(appPaths: fixture.paths)
        let gameID = UUID()

        let backup = try await store.createBackup(
            gameID: gameID,
            gameFingerprint: "pokemon-z-fixture",
            gameTitle: "Pokémon Z",
            engine: .rgssXP,
            saveRoot: saveRoot,
            kind: .manual
        )
        XCTAssertEqual(backup.manifest.files.count, 2)
        _ = try await store.verifyBackup(gameID: gameID, backupID: backup.id)

        try Data("modified".utf8).write(to: saveRoot.appendingPathComponent("Save01.rxdata"))
        try await store.restoreBackup(
            gameID: gameID,
            backupID: backup.id,
            expectedGameFingerprint: "pokemon-z-fixture",
            gameTitle: "Pokémon Z",
            engine: .rgssXP,
            saveRoot: saveRoot,
            isGameRunning: false
        )
        XCTAssertEqual(try String(contentsOf: saveRoot.appendingPathComponent("Save01.rxdata"), encoding: .utf8), "slot-one")
        let backupsAfterRestore = try await store.listBackups(for: gameID)
        XCTAssertTrue(backupsAfterRestore.contains(where: { $0.kind == .recovery }))

        let packageURL = fixture.root.appendingPathComponent("Pokemon-Z.rpgmrsave", isDirectory: true)
        try await store.exportBackup(gameID: gameID, backupID: backup.id, to: packageURL)
        let imported = try await store.importPackage(at: packageURL, into: gameID)
        XCTAssertEqual(imported.kind, .imported)
        _ = try await store.verifyBackup(gameID: gameID, backupID: imported.id)
    }

    func testBackupPreservesHiddenFilesAndVerifiesTheirHashes() async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let fm = FileManager.default
        let saveRoot = fixture.root.appendingPathComponent("Save")
        let payloads = [".settings": Data("settings".utf8),
                        ".config/slot": Data("slot".utf8),
                        ".DS_Store": Data("metadata".utf8)]
        for (path, bytes) in payloads {
            let url = saveRoot.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url)
        }
        let store = try SaveBackupStore(appPaths: fixture.paths)
        let gameID = UUID()
        let backup = try await store.createBackup(gameID: gameID, gameFingerprint: "fixture", gameTitle: "Fixture", engine: .rgssXP, saveRoot: saveRoot, kind: .manual)
        XCTAssertEqual(Set(backup.manifest.files.map(\.relativePath)), Set(payloads.keys))
        try fm.removeItem(at: saveRoot)
        try await store.restoreBackup(gameID: gameID, backupID: backup.id, expectedGameFingerprint: "fixture", gameTitle: "Fixture", engine: .rgssXP, saveRoot: saveRoot, isGameRunning: false)
        for (path, bytes) in payloads { XCTAssertEqual(try Data(contentsOf: saveRoot.appendingPathComponent(path)), bytes) }
        let storedHidden = try fixture.paths.saveBackupsDirectoryURL.appendingPathComponent(gameID.uuidString)
            .appendingPathComponent(backup.id.uuidString).appendingPathComponent("Data/.settings")
        try Data("tampered".utf8).write(to: storedHidden)
        do {
            _ = try await store.verifyBackup(gameID: gameID, backupID: backup.id)
            XCTFail("Hidden corruption must fail verification")
        } catch SaveBackupStoreError.corruptBackup { }
    }

    func testPackageCopyMutationIsRejectedBeforeImportAndExportPublication() async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let fm = FileManager.default
        let saveRoot = fixture.root.appendingPathComponent("Save")
        try fm.createDirectory(at: saveRoot, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: saveRoot.appendingPathComponent("slot"))
        let store = try SaveBackupStore(appPaths: fixture.paths)
        let gameID = UUID()
        let backup = try await store.createBackup(gameID: gameID, gameFingerprint: "fixture", gameTitle: "Fixture", engine: .rgssXP, saveRoot: saveRoot, kind: .manual)
        let package = fixture.root.appendingPathComponent("Valid.rpgmrsave")
        try await store.exportBackup(gameID: gameID, backupID: backup.id, to: package)

        let importStore = try SaveBackupStore(appPaths: fixture.paths, fileManager: MutatingSaveCopyFileManager(sourceToMutate: package.appendingPathComponent("Data"), relativeFile: "slot"))
        do {
            _ = try await importStore.importPackage(at: package, into: gameID)
            XCTFail("A source changed after verification must not publish")
        } catch SaveBackupStoreError.corruptBackup { }
        let afterImport = try await store.listBackups(for: gameID)
        XCTAssertEqual(afterImport.map(\.id), [backup.id])
        let staging = try fixture.paths.saveBackupsDirectoryURL.appendingPathComponent(gameID.uuidString).appendingPathComponent(".staging")
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: staging.path).isEmpty)

        let originalBackup = try fixture.paths.saveBackupsDirectoryURL.appendingPathComponent(gameID.uuidString).appendingPathComponent(backup.id.uuidString)
        let exportStore = try SaveBackupStore(appPaths: fixture.paths, fileManager: MutatingSaveCopyFileManager(sourceToMutate: originalBackup, relativeFile: "Data/slot"))
        let rejectedExport = fixture.root.appendingPathComponent("Rejected.rpgmrsave")
        do {
            try await exportStore.exportBackup(gameID: gameID, backupID: backup.id, to: rejectedExport)
            XCTFail("An export changed during copy must not publish")
        } catch SaveBackupStoreError.corruptBackup { }
        XCTAssertFalse(fm.fileExists(atPath: rejectedExport.path))
        // The injected writer models another process changing the source; restore
        // the fixture so the pre-existing backup can be checked independently.
        try Data("original".utf8).write(to: originalBackup.appendingPathComponent("Data/slot"))
        _ = try await store.verifyBackup(gameID: gameID, backupID: backup.id)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: fixture.root.path).allSatisfy { !$0.hasPrefix(".rpgmrsave-export-") })
    }

    func testPackageRejectsUnknownSchemaBeforePublishing() async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let saveRoot = fixture.root.appendingPathComponent("Save")
        try FileManager.default.createDirectory(at: saveRoot, withIntermediateDirectories: true)
        try Data("save".utf8).write(to: saveRoot.appendingPathComponent("slot"))
        let store = try SaveBackupStore(appPaths: fixture.paths)
        let gameID = UUID()
        let backup = try await store.createBackup(gameID: gameID, gameFingerprint: "fixture", gameTitle: "Fixture", engine: .rgssXP, saveRoot: saveRoot, kind: .manual)
        let package = fixture.root.appendingPathComponent("Future.rpgmrsave")
        try await store.exportBackup(gameID: gameID, backupID: backup.id, to: package)
        let metadataURL = package.appendingPathComponent("package.json")
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: metadataURL)) as? [String: Any])
        for backupSchema in [false, true] {
            var object = original
            if backupSchema {
                var nested = try XCTUnwrap(object["backup"] as? [String: Any])
                nested["schemaVersion"] = 999
                object["backup"] = nested
            } else { object["schemaVersion"] = 999 }
            try JSONSerialization.data(withJSONObject: object).write(to: metadataURL)
            do {
                _ = try await store.importPackage(at: package, into: gameID)
                XCTFail("Future schema must be rejected")
            } catch SaveBackupStoreError.invalidPackage { }
        }
        let after = try await store.listBackups(for: gameID)
        XCTAssertEqual(after.map(\.id), [backup.id])
    }

    func testRestoreRejectsWrongGameAndRunningGame() async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let saveRoot = fixture.root.appendingPathComponent("Save", isDirectory: true)
        try FileManager.default.createDirectory(at: saveRoot, withIntermediateDirectories: true)
        try Data("save".utf8).write(to: saveRoot.appendingPathComponent("slot.json"))
        let store = try SaveBackupStore(appPaths: fixture.paths)
        let gameID = UUID()
        let backup = try await store.createBackup(
            gameID: gameID,
            gameFingerprint: "game-a",
            gameTitle: "A",
            engine: .rmmz,
            saveRoot: saveRoot,
            kind: .manual
        )

        do {
            try await store.restoreBackup(
                gameID: gameID,
                backupID: backup.id,
                expectedGameFingerprint: "game-a",
                gameTitle: "A",
                engine: .rmmz,
                saveRoot: saveRoot,
                isGameRunning: true
            )
            XCTFail("Expected running-game rejection")
        } catch SaveBackupStoreError.gameIsRunning {}

        // A package the player brings may be of any game.
        let package = fixture.root.appendingPathComponent("A.rpgmrsave")
        try await store.exportBackup(gameID: gameID, backupID: backup.id, to: package)
        let otherGameID = UUID()
        let brought = try await store.importPackage(at: package, into: otherGameID)
        do {
            try await store.restoreBackup(
                gameID: otherGameID,
                backupID: brought.id,
                expectedGameFingerprint: "game-b",
                gameTitle: "B",
                engine: .rmmz,
                saveRoot: saveRoot,
                isGameRunning: false
            )
            XCTFail("Expected fingerprint rejection")
        } catch SaveBackupStoreError.wrongGame {}
    }

    func testCopiesMadeBeforeAGameUpdateCanStillBeRestored() async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let saveRoot = fixture.root.appendingPathComponent("Save", isDirectory: true)
        let slot = saveRoot.appendingPathComponent("slot.json")
        try FileManager.default.createDirectory(at: saveRoot, withIntermediateDirectories: true)
        try Data("before the update".utf8).write(to: slot)
        let store = try SaveBackupStore(appPaths: fixture.paths)
        let gameID = UUID()
        let made = try await store.createAutomaticIfNeeded(
            gameID: gameID, gameTitle: "A", engine: .rmmz, saveRoot: saveRoot, gameFingerprint: { "version-1" }
        )
        let backup = try XCTUnwrap(made)
        let repeated = try await store.createAutomaticIfNeeded(
            gameID: gameID, gameTitle: "A", engine: .rmmz, saveRoot: saveRoot, gameFingerprint: { "version-1" }
        )
        XCTAssertNil(repeated, "A copy already holds these saves")
        try Data("broken by the update".utf8).write(to: slot)

        try await store.restoreBackup(
            gameID: gameID, backupID: backup.id, expectedGameFingerprint: "version-2", gameTitle: "A",
            engine: .rmmz, saveRoot: saveRoot, isGameRunning: false
        )
        XCTAssertEqual(try Data(contentsOf: slot), Data("before the update".utf8))
        let recovery = try await store.listBackups(for: gameID).first { $0.kind == .recovery }
        XCTAssertNotNil(recovery, "What was there before is kept too")
        let siblings = try FileManager.default.contentsOfDirectory(atPath: fixture.root.path)
        XCTAssertFalse(siblings.contains { $0.hasPrefix(".rpgmr-restore-") })

        // The one made right before updating the game, too.
        try Data("just before".utf8).write(to: slot)
        let safety = try await store.createBackup(
            gameID: gameID, gameFingerprint: "version-2", gameTitle: "A", engine: .rmmz, saveRoot: saveRoot,
            kind: .recovery, displayName: "Antes de actualizar"
        )
        try Data("broken again".utf8).write(to: slot)
        try await store.restoreBackup(
            gameID: gameID, backupID: safety.id, expectedGameFingerprint: "version-3", gameTitle: "A",
            engine: .rmmz, saveRoot: saveRoot, isGameRunning: false
        )
        XCTAssertEqual(try Data(contentsOf: slot), Data("just before".utf8))
    }

    func testEscapingSymbolicLinkIsRejected() async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let saveRoot = fixture.root.appendingPathComponent("Save", isDirectory: true)
        let outside = fixture.root.appendingPathComponent("outside.txt")
        try FileManager.default.createDirectory(at: saveRoot, withIntermediateDirectories: true)
        try Data("private".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: saveRoot.appendingPathComponent("escape"),
            withDestinationURL: outside
        )
        let store = try SaveBackupStore(appPaths: fixture.paths)

        do {
            _ = try await store.createBackup(
                gameID: UUID(),
                gameFingerprint: "fixture",
                gameTitle: "Fixture",
                engine: .rgssXP,
                saveRoot: saveRoot,
                kind: .manual
            )
            XCTFail("Expected unsafe symbolic-link rejection")
        } catch SaveBackupStoreError.unsafeSymbolicLink {}
    }

    func testAutomaticRetentionKeepsTenNewest() async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let saveRoot = fixture.root.appendingPathComponent("Save", isDirectory: true)
        try FileManager.default.createDirectory(at: saveRoot, withIntermediateDirectories: true)
        let file = saveRoot.appendingPathComponent("slot.json")
        let store = try SaveBackupStore(appPaths: fixture.paths)
        let gameID = UUID()
        for index in 0..<12 {
            try Data("save-\(index)".utf8).write(to: file, options: .atomic)
            _ = try await store.createBackup(
                gameID: gameID,
                gameFingerprint: "fixture",
                gameTitle: "Fixture",
                engine: .rmmv,
                saveRoot: saveRoot,
                kind: .automatic
            )
        }
        let retained = try await store.listBackups(for: gameID)
        XCTAssertEqual(retained.filter { $0.kind == .automatic }.count, 10)
    }

    func testMacOSHostCodeIdentityCoversExecutableAndFrameworkCode() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "RPGMR-HostCodeIdentity-\(UUID().uuidString).app",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: root) }
        let macOS = root.appendingPathComponent(
            "Contents/MacOS",
            isDirectory: true
        )
        let frameworks = root.appendingPathComponent(
            "Contents/Frameworks/Runtime.framework/Versions/A",
            isDirectory: true
        )
        let resources = root.appendingPathComponent(
            "Contents/Resources",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: macOS,
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: frameworks,
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: resources,
            withIntermediateDirectories: true
        )
        let executable = macOS.appendingPathComponent("Runner")
        let framework = frameworks.appendingPathComponent("Runtime")
        let certificate = resources.appendingPathComponent(
            "TurboCertification.json"
        )
        try Data("host-v1".utf8).write(to: executable)
        try Data("runtime-v1".utf8).write(to: framework)
        try Data("certificate-v1".utf8).write(to: certificate)

        let original = try RuntimeCodeIdentity.computeMacOSBundleCode(at: root)
        XCTAssertEqual(original.utf8.count, 64)
        XCTAssertEqual(
            original,
            "6bd531fc70af32741e3ed971fc48a140ae54b589c39d58743fe4aed294984a8d",
            "The macOS v2 algorithm must retain its existing digest."
        )
        XCTAssertEqual(
            original,
            try RuntimeCodeIdentity.computeMacOSBundleCode(at: root)
        )

        try Data("certificate-v2".utf8).write(to: certificate)
        XCTAssertEqual(
            original,
            try RuntimeCodeIdentity.computeMacOSBundleCode(at: root),
            "The code-signed certificate resource must not create a hash cycle."
        )

        try Data("runtime-v2".utf8).write(to: framework)
        XCTAssertNotEqual(
            original,
            try RuntimeCodeIdentity.computeMacOSBundleCode(at: root)
        )

        var signedMachO = Data()
        signedMachO.appendLittleEndian(UInt32(0xfeed_facf))
        signedMachO.appendLittleEndian(UInt32(0x0100_000c))
        signedMachO.appendLittleEndian(UInt32(0))
        signedMachO.appendLittleEndian(UInt32(2))
        signedMachO.appendLittleEndian(UInt32(1))
        signedMachO.appendLittleEndian(UInt32(16))
        signedMachO.appendLittleEndian(UInt32(0))
        signedMachO.appendLittleEndian(UInt32(0))
        signedMachO.appendLittleEndian(UInt32(0x1d))
        signedMachO.appendLittleEndian(UInt32(16))
        signedMachO.appendLittleEndian(UInt32(64))
        signedMachO.appendLittleEndian(UInt32(16))
        signedMachO.append(Data(repeating: 0x41, count: 16))
        signedMachO.append(Data(repeating: 0x11, count: 16))
        try signedMachO.write(to: executable)
        let signedOriginal = try RuntimeCodeIdentity
            .computeMacOSBundleCode(at: root)

        signedMachO.replaceSubrange(
            64..<80,
            with: Data(repeating: 0x22, count: 16)
        )
        try signedMachO.write(to: executable)
        XCTAssertEqual(
            signedOriginal,
            try RuntimeCodeIdentity.computeMacOSBundleCode(at: root),
            "Re-signing must not create a circular certificate fingerprint."
        )

        signedMachO[55] = 0x42
        try signedMachO.write(to: executable)
        XCTAssertNotEqual(
            signedOriginal,
            try RuntimeCodeIdentity.computeMacOSBundleCode(at: root),
            "Unsigned Mach-O code bytes must remain identity-protected."
        )
    }

    func testIOSHostCodeIdentityInventoriesOnlyMachOCode() throws {
        let fileManager = FileManager.default
        let parent = fileManager.temporaryDirectory.appendingPathComponent(
            "RPGMR-IOSHostCodeIdentity-\(UUID().uuidString)",
            isDirectory: true
        )
        let root = parent.appendingPathComponent(
            "Runner.app",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: parent) }

        let frameworks = root.appendingPathComponent(
            "Frameworks/Runtime.framework",
            isDirectory: true
        )
        let frameworkResources = frameworks.appendingPathComponent(
            "Resources",
            isDirectory: true
        )
        let plugIn = root.appendingPathComponent(
            "PlugIns/Widget.appex",
            isDirectory: true
        )
        let plugInResources = plugIn.appendingPathComponent(
            "Resources",
            isDirectory: true
        )
        let turboCertification = root.appendingPathComponent(
            "TurboCertification",
            isDirectory: true
        )
        let codeSignature = root.appendingPathComponent(
            "_CodeSignature",
            isDirectory: true
        )
        let externalFramework = parent.appendingPathComponent(
            "External.framework",
            isDirectory: true
        )
        for directory in [
            frameworks,
            frameworkResources,
            plugIn,
            plugInResources,
            turboCertification,
            codeSignature,
            externalFramework,
        ] {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
        }

        let main = root.appendingPathComponent("Runner")
        let debugDylib = root.appendingPathComponent("Runner.debug.dylib")
        let framework = frameworks.appendingPathComponent("Runtime")
        let extensionExecutable = plugIn.appendingPathComponent("Widget")
        let externalExecutable = externalFramework.appendingPathComponent(
            "External"
        )
        let linkedFramework = root.appendingPathComponent(
            "Frameworks/External.framework"
        )
        let certificate = turboCertification.appendingPathComponent(
            "realidea-ios.json"
        )
        let directResource = root.appendingPathComponent("Assets.car")
        let frameworkResource = frameworkResources.appendingPathComponent(
            "MalformedMachOMagic.bin"
        )
        let plugInResource = plugInResources.appendingPathComponent(
            "configuration.json"
        )
        let codeResources = codeSignature.appendingPathComponent(
            "CodeResources"
        )

        let mainV1 = makeSyntheticSignedMachO(
            codeByte: 0x41,
            signatureByte: 0x11
        )
        let debugV1 = makeSyntheticSignedMachO(
            codeByte: 0x42,
            signatureByte: 0x12
        )
        let frameworkV1 = makeSyntheticSignedMachO(
            codeByte: 0x43,
            signatureByte: 0x13
        )
        let extensionV1 = makeSyntheticSignedMachO(
            codeByte: 0x44,
            signatureByte: 0x14
        )
        try mainV1.write(to: main)
        try debugV1.write(to: debugDylib)
        try frameworkV1.write(to: framework)
        try extensionV1.write(to: extensionExecutable)
        try makeSyntheticSignedMachO(
            codeByte: 0x45,
            signatureByte: 0x15
        ).write(to: externalExecutable)
        try fileManager.createSymbolicLink(
            at: linkedFramework,
            withDestinationURL: externalFramework
        )
        try Data("certificate-v1".utf8).write(to: certificate)
        try Data("assets-v1".utf8).write(to: directResource)
        try Data([0xcf, 0xfa, 0xed, 0xfe]).write(to: frameworkResource)
        try Data("plugin-resource-v1".utf8).write(to: plugInResource)
        try Data("signature-metadata-v1".utf8).write(to: codeResources)

        XCTAssertEqual(
            RuntimeCodeIdentity.iosBundleAlgorithm,
            "rpgmr-ios-host-code-v1"
        )
        let original = try RuntimeCodeIdentity.computeIOSBundleCode(at: root)
        XCTAssertEqual(original.count, 64)
        XCTAssertEqual(
            original,
            try RuntimeCodeIdentity.computeIOSBundleCode(at: root)
        )

        try Data("certificate-v2".utf8).write(to: certificate)
        try Data("assets-v2".utf8).write(to: directResource)
        try Data([0xcf, 0xfa, 0xed, 0xfe, 0x99]).write(
            to: frameworkResource
        )
        try Data("plugin-resource-v2".utf8).write(to: plugInResource)
        try Data("signature-metadata-v2".utf8).write(to: codeResources)
        XCTAssertEqual(
            original,
            try RuntimeCodeIdentity.computeIOSBundleCode(at: root),
            "Resources and turbo certificates must not affect code identity."
        )

        try makeSyntheticSignedMachO(
            codeByte: 0x46,
            signatureByte: 0x15
        ).write(to: externalExecutable)
        XCTAssertEqual(
            original,
            try RuntimeCodeIdentity.computeIOSBundleCode(at: root),
            "A framework symlink must never pull external code into identity."
        )

        try makeSyntheticSignedMachO(
            codeByte: 0x52,
            signatureByte: 0x12
        ).write(to: debugDylib)
        XCTAssertNotEqual(
            original,
            try RuntimeCodeIdentity.computeIOSBundleCode(at: root),
            "The root Debug dylib is executable host code."
        )
        try debugV1.write(to: debugDylib)

        try makeSyntheticSignedMachO(
            codeByte: 0x53,
            signatureByte: 0x13
        ).write(to: framework)
        XCTAssertNotEqual(
            original,
            try RuntimeCodeIdentity.computeIOSBundleCode(at: root),
            "Framework Mach-O code must be identity-protected."
        )
        try frameworkV1.write(to: framework)

        try makeSyntheticSignedMachO(
            codeByte: 0x54,
            signatureByte: 0x14
        ).write(to: extensionExecutable)
        XCTAssertNotEqual(
            original,
            try RuntimeCodeIdentity.computeIOSBundleCode(at: root),
            "PlugIn Mach-O code must be identity-protected."
        )
        try extensionV1.write(to: extensionExecutable)

        try makeSyntheticSignedMachO(
            codeByte: 0x41,
            signatureByte: 0x22
        ).write(to: main)
        XCTAssertEqual(
            original,
            try RuntimeCodeIdentity.computeIOSBundleCode(at: root),
            "Re-signing must not change the iOS host code identity."
        )

        try makeSyntheticSignedMachO(
            codeByte: 0x61,
            signatureByte: 0x22
        ).write(to: main)
        XCTAssertNotEqual(
            original,
            try RuntimeCodeIdentity.computeIOSBundleCode(at: root),
            "Unsigned bytes in the main executable must remain protected."
        )
        try mainV1.write(to: main)

        let malformed = root.appendingPathComponent("Malformed.dylib")
        try Data([0xcf, 0xfa, 0xed, 0xfe]).write(to: malformed)
        XCTAssertThrowsError(
            try RuntimeCodeIdentity.computeIOSBundleCode(at: root)
        ) { error in
            XCTAssertEqual(
                error as? RuntimeCodeIdentityError,
                .malformedMachO("Malformed.dylib")
            )
        }
    }

    func testIOSHostCodeIdentityRejectsCanonicalDuplicateMachOPath() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "RPGMR-IOSDuplicateCode-\(UUID().uuidString).app",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        let executable = root.appendingPathComponent("Runner")
        try makeSyntheticSignedMachO(
            codeByte: 0x41,
            signatureByte: 0x11
        ).write(to: executable)
        let duplicateListing = DuplicateDirectoryEntryFileManager(
            repeatedEntry: executable
        )

        XCTAssertThrowsError(
            try RuntimeCodeIdentity.computeIOSBundleCode(
                at: root,
                fileManager: duplicateListing
            )
        ) { error in
            XCTAssertEqual(
                error as? RuntimeCodeIdentityError,
                .duplicateCanonicalPath("Runner")
            )
        }
    }
}

final class UniversalTurboSaveBackupTests: XCTestCase {
    func testUniversalTurboKindRoundTripsAndRetainsFiveVerifiedBackups()
        async throws {
        let fixture = try TemporaryAppPaths()
        defer { fixture.cleanup() }
        let saveRoot = fixture.root.appendingPathComponent(
            "UniversalTurboSave",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: saveRoot,
            withIntermediateDirectories: true
        )
        let store = try SaveBackupStore(appPaths: fixture.paths)
        let gameID = UUID()
        var createdIDs: [UUID] = []

        XCTAssertEqual(
            try JSONDecoder().decode(
                SaveBackupKind.self,
                from: JSONEncoder().encode(
                    SaveBackupKind.universalTurboSafety
                )
            ),
            .universalTurboSafety
        )

        for index in 0..<7 {
            try Data("universal-slot-\(index)".utf8).write(
                to: saveRoot.appendingPathComponent("Save01.rxdata"),
                options: .atomic
            )
            let created = try await store.createBackup(
                gameID: gameID,
                gameFingerprint: "legacy-universal-fixture",
                gameTitle: "Universal Fixture",
                engine: .rgssXP,
                saveRoot: saveRoot,
                kind: .universalTurboSafety
            )
            createdIDs.append(created.id)
            XCTAssertEqual(
                created.displayName,
                "Antes de Turbo universal"
            )
            XCTAssertNotNil(created.integrityVerifiedAt)
        }

        let retained = try await store.listBackups(for: gameID)
            .filter { $0.kind == .universalTurboSafety }
        XCTAssertEqual(
            retained.count,
            SaveBackupStore.universalTurboRetentionLimit
        )
        XCTAssertEqual(Set(retained.map(\.id)).count, 5)
        XCTAssertFalse(Set(retained.map(\.id)).contains(createdIDs[0]))
        XCTAssertFalse(Set(retained.map(\.id)).contains(createdIDs[1]))
        for backup in retained {
            let verified = try await store.verifyBackup(
                gameID: gameID,
                backupID: backup.id
            )
            XCTAssertEqual(verified.kind, .universalTurboSafety)
            XCTAssertEqual(verified.manifest, backup.manifest)
            XCTAssertNotNil(verified.integrityVerifiedAt)
        }
    }
}

private final class MutatingSaveCopyFileManager: FileManager, @unchecked Sendable {
    private let sourceToMutate: URL
    private let relativeFile: String

    init(sourceToMutate: URL, relativeFile: String) {
        self.sourceToMutate = sourceToMutate
        self.relativeFile = relativeFile
        super.init()
    }

    override func copyItem(at source: URL, to destination: URL) throws {
        if source.standardizedFileURL == sourceToMutate.standardizedFileURL {
            try Data("concurrent-writer".utf8).write(to: source.appendingPathComponent(relativeFile), options: .atomic)
        }
        try super.copyItem(at: source, to: destination)
    }
}

private final class DuplicateDirectoryEntryFileManager:
    FileManager,
    @unchecked Sendable
{
    private let repeatedEntry: URL

    init(repeatedEntry: URL) {
        self.repeatedEntry = repeatedEntry
        super.init()
    }

    override func contentsOfDirectory(
        at url: URL,
        includingPropertiesForKeys keys: [URLResourceKey]?,
        options mask: DirectoryEnumerationOptions = []
    ) throws -> [URL] {
        [repeatedEntry, repeatedEntry]
    }
}

private func makeSyntheticSignedMachO(
    codeByte: UInt8,
    signatureByte: UInt8
) -> Data {
    var data = Data()
    data.appendLittleEndian(UInt32(0xfeed_facf))
    data.appendLittleEndian(UInt32(0x0100_000c))
    data.appendLittleEndian(UInt32(0))
    data.appendLittleEndian(UInt32(2))
    data.appendLittleEndian(UInt32(1))
    data.appendLittleEndian(UInt32(16))
    data.appendLittleEndian(UInt32(0))
    data.appendLittleEndian(UInt32(0))
    data.appendLittleEndian(UInt32(0x1d))
    data.appendLittleEndian(UInt32(16))
    data.appendLittleEndian(UInt32(64))
    data.appendLittleEndian(UInt32(16))
    data.append(Data(repeating: codeByte, count: 16))
    data.append(Data(repeating: signatureByte, count: 16))
    return data
}

private func makeCentralDirectoryOnlyZip(entries: [String]) -> Data {
    var local = Data()
    var central = Data()
    for entry in entries {
        let name = Data(entry.utf8)
        let localOffset = UInt32(local.count)
        local.appendLittleEndian(UInt32(0x0403_4b50))
        local.appendLittleEndian(UInt16(20))
        local.appendLittleEndian(UInt16(0))
        local.appendLittleEndian(UInt16(0))
        local.appendLittleEndian(UInt16(0))
        local.appendLittleEndian(UInt16(0))
        local.appendLittleEndian(UInt32(0))
        local.appendLittleEndian(UInt32(1))
        local.appendLittleEndian(UInt32(1))
        local.appendLittleEndian(UInt16(name.count))
        local.appendLittleEndian(UInt16(0))
        local.append(name)
        local.append(0)

        central.appendLittleEndian(UInt32(0x0201_4b50))
        central.appendLittleEndian(UInt16(20))
        central.appendLittleEndian(UInt16(20))
        central.appendLittleEndian(UInt16(0))
        central.appendLittleEndian(UInt16(0))
        central.appendLittleEndian(UInt16(0))
        central.appendLittleEndian(UInt16(0))
        central.appendLittleEndian(UInt32(0))
        central.appendLittleEndian(UInt32(1))
        central.appendLittleEndian(UInt32(1))
        central.appendLittleEndian(UInt16(name.count))
        central.appendLittleEndian(UInt16(0))
        central.appendLittleEndian(UInt16(0))
        central.appendLittleEndian(UInt16(0))
        central.appendLittleEndian(UInt16(0))
        central.appendLittleEndian(UInt32(0))
        central.appendLittleEndian(localOffset)
        central.append(name)
    }

    var archive = local
    let centralOffset = UInt32(local.count)
    archive.append(central)
    archive.appendLittleEndian(UInt32(0x0605_4b50))
    archive.appendLittleEndian(UInt16(0))
    archive.appendLittleEndian(UInt16(0))
    archive.appendLittleEndian(UInt16(entries.count))
    archive.appendLittleEndian(UInt16(entries.count))
    archive.appendLittleEndian(UInt32(central.count))
    archive.appendLittleEndian(centralOffset)
    archive.appendLittleEndian(UInt16(0))
    return archive
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var encoded = value.littleEndian
        Swift.withUnsafeBytes(of: &encoded) { append(contentsOf: $0) }
    }

    mutating func replaceLittleEndian<T: FixedWidthInteger>(_ value: T, at offset: Int) {
        var encoded = value.littleEndian
        Swift.withUnsafeBytes(of: &encoded) { bytes in
            replaceSubrange(offset..<(offset + bytes.count), with: bytes)
        }
    }
}

private func makeMacTurboIdentity(
    gameID: UUID? = nil,
    engine: EngineKind? = nil,
    profileIdentifier: String? = nil,
    launchProfileFingerprint: String? = nil,
    selectedRunnerVariant: MKXPRunnerVariant? = nil,
    gameContentFingerprint: String? = nil,
    helperExecutableFingerprint: String? = nil,
    hostBuildFingerprint: String? = nil,
    appVersion: String? = nil,
    buildNumber: String? = nil,
    base: MacTurboExperimentalIdentity? = nil
) -> MacTurboExperimentalIdentity {
    MacTurboExperimentalIdentity(
        gameID: gameID ?? base?.gameID ?? UUID(),
        engine: engine ?? base?.engine ?? .rgssXP,
        profileIdentifier:
            profileIdentifier ?? base?.profileIdentifier ?? "uncertified",
        launchProfileFingerprint:
            launchProfileFingerprint ??
            base?.launchProfileFingerprint ??
            String(repeating: "1", count: 64),
        selectedRunnerVariant:
            selectedRunnerVariant ?? base?.selectedRunnerVariant ?? .ruby18,
        gameContentFingerprint:
            gameContentFingerprint ??
            base?.gameContentFingerprint ??
            String(repeating: "2", count: 64),
        helperExecutableFingerprint:
            helperExecutableFingerprint ??
            base?.helperExecutableFingerprint ??
            String(repeating: "3", count: 64),
        hostBuildFingerprint:
            hostBuildFingerprint ??
            base?.hostBuildFingerprint ??
            String(repeating: "4", count: 64),
        appVersion: appVersion ?? base?.appVersion ?? "1.0",
        buildNumber: buildNumber ?? base?.buildNumber ?? "100"
    )
}

private struct TemporaryAppPaths {
    let root: URL
    let paths: AppPaths

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RPGMR-ExperienceTests-\(UUID().uuidString)", isDirectory: true)
        paths = try AppPaths(applicationSupportRoot: root)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}
