import Foundation
import PlayerCore
import XCTest

@MainActor
final class AppPerformancePreferencesTests: XCTestCase {
    func testDefaultsAreAutomaticAndResolveToSafeBalancedWork() {
        let preferences = AppPerformancePreferences.default
        let resolution = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: false,
            thermalSeverity: .nominal
        )

        XCTAssertEqual(preferences.schemaVersion, AppPerformancePreferences.schemaVersion)
        XCTAssertEqual(preferences.mode, .automatic)
        XCTAssertEqual(resolution.recommendation, .balanced)
        XCTAssertEqual(resolution.effectiveMode, .balanced)
        XCTAssertEqual(resolution.recommendationReason, .normal)
        XCTAssertEqual(resolution.workload.thumbnailMaximumPixelDimension, 640)
        XCTAssertEqual(resolution.workload.monitorRefreshInterval, 2)
        XCTAssertEqual(resolution.workload.artworkMaximumConcurrentDecodes, 1)
        XCTAssertEqual(resolution.workload.artworkMaximumCachedImages, 16)
        XCTAssertEqual(resolution.workload.artworkMaximumDecodedBytes, 24 * 1_024 * 1_024)
        XCTAssertEqual(resolution.workload.artworkPrefetchCount, 2)
        XCTAssertTrue(resolution.workload.usesReducedTranslucency)
    }

    func testLegacyPreSchemaPayloadMigratesAndReencodesCurrentSchema() throws {
        let legacy = Data(#"{"performanceMode":"efficient"}"#.utf8)

        let migrated = try JSONDecoder().decode(AppPerformancePreferences.self, from: legacy)
        let encoded = try JSONEncoder().encode(migrated)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )

        XCTAssertEqual(migrated.schemaVersion, AppPerformancePreferences.schemaVersion)
        XCTAssertEqual(migrated.mode, .efficient)
        XCTAssertEqual(object["schemaVersion"] as? Int, AppPerformancePreferences.schemaVersion)
        XCTAssertEqual(object["mode"] as? String, AppPerformanceMode.efficient.rawValue)
        XCTAssertNil(object["performanceMode"])
    }

    func testMissingLegacyModeMigratesToAutomatic() throws {
        let migrated = try JSONDecoder().decode(
            AppPerformancePreferences.self,
            from: Data("{}".utf8)
        )

        XCTAssertEqual(migrated, .default)
    }

    func testAutomaticResolutionRespondsToLowPowerAndThermalHysteresis() {
        let preferences = AppPerformancePreferences.default
        let lowPower = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: true,
            thermalSeverity: .nominal
        )
        let heldDuringRecovery = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: false,
            thermalSeverity: .fair,
            previousRecommendation: lowPower.recommendation
        )
        let recovered = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: false,
            thermalSeverity: .nominal,
            previousRecommendation: heldDuringRecovery.recommendation
        )
        let serious = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: false,
            thermalSeverity: .serious
        )

        XCTAssertEqual(lowPower.effectiveMode, .efficient)
        XCTAssertEqual(lowPower.recommendationReason, .lowPowerMode)
        XCTAssertEqual(heldDuringRecovery.effectiveMode, .efficient)
        XCTAssertEqual(heldDuringRecovery.recommendationReason, .recoveryHysteresis)
        XCTAssertEqual(recovered.effectiveMode, .balanced)
        XCTAssertEqual(serious.effectiveMode, .efficient)
        XCTAssertFalse(serious.workload.allowsNonessentialInterfaceAnimations)
        XCTAssertEqual(serious.workload.artworkMaximumCachedImages, 8)
        XCTAssertEqual(serious.workload.artworkMaximumDecodedBytes, 12 * 1_024 * 1_024)
        XCTAssertEqual(serious.workload.artworkPrefetchCount, 0)
        XCTAssertGreaterThan(
            serious.workload.monitorRefreshInterval,
            recovered.workload.monitorRefreshInterval
        )
    }

    func testAutomaticUsesQualityOnHighPerformanceHardwareUntilThermalPressureRises() {
        let preferences = AppPerformancePreferences.default
        let nominal = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: false,
            thermalSeverity: .nominal,
            capabilityTier: .highPerformance
        )
        let fair = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: false,
            thermalSeverity: .fair,
            capabilityTier: .highPerformance,
            previousRecommendation: nominal.recommendation
        )
        let lowPower = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: true,
            thermalSeverity: .nominal,
            capabilityTier: .highPerformance
        )

        XCTAssertEqual(nominal.recommendation, .quality)
        XCTAssertEqual(nominal.effectiveMode, .quality)
        XCTAssertEqual(nominal.recommendationReason, .highPerformanceHardware)
        XCTAssertEqual(nominal.workload.thumbnailMaximumPixelDimension, 768)
        XCTAssertEqual(nominal.workload.artworkMaximumConcurrentDecodes, 2)
        XCTAssertEqual(nominal.workload.artworkMaximumCachedImages, 24)
        XCTAssertEqual(nominal.workload.artworkMaximumDecodedBytes, 48 * 1_024 * 1_024)
        XCTAssertEqual(nominal.workload.artworkPrefetchCount, 4)
        XCTAssertFalse(nominal.workload.usesReducedTranslucency)
        XCTAssertEqual(fair.effectiveMode, .balanced)
        XCTAssertEqual(lowPower.effectiveMode, .efficient)
    }

    func testManualQualityOnlyCapsAuxiliaryWorkUnderConstraints() {
        let preferences = AppPerformancePreferences(mode: .quality)
        let nominal = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: false,
            thermalSeverity: .nominal
        )
        let lowPower = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: true,
            thermalSeverity: .nominal
        )
        let serious = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: false,
            thermalSeverity: .serious
        )
        let critical = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: false,
            thermalSeverity: .critical
        )

        XCTAssertEqual(nominal.effectiveMode, .quality)
        XCTAssertEqual(lowPower.recommendation, .efficient)
        XCTAssertEqual(lowPower.effectiveMode, .balanced)
        XCTAssertEqual(serious.effectiveMode, .balanced)
        XCTAssertEqual(critical.effectiveMode, .efficient)
        XCTAssertLessThan(
            critical.workload.thumbnailMaximumPixelDimension,
            nominal.workload.thumbnailMaximumPixelDimension
        )
    }

    func testManualEfficientModeRemainsEfficientAtNominalConditions() {
        let resolution = AppPerformanceResolver.resolve(
            preferences: AppPerformancePreferences(mode: .efficient),
            lowPowerMode: false,
            thermalSeverity: .nominal
        )

        XCTAssertEqual(resolution.recommendation, .balanced)
        XCTAssertEqual(resolution.effectiveMode, .efficient)
    }

    func testStorePersistsAndReloadsPreferences() {
        let suiteName = "AppPerformancePreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppPerformancePreferencesStore(defaults: defaults, storageKey: "performance")
        store.preferences.mode = .quality

        let reloaded = AppPerformancePreferencesStore(defaults: defaults, storageKey: "performance")
        XCTAssertEqual(reloaded.preferences.mode, .quality)
        XCTAssertNil(reloaded.persistenceError)
        XCTAssertEqual(
            reloaded.resolution(lowPowerMode: false, thermalSeverity: .nominal).effectiveMode,
            .quality
        )
    }

    func testStoreFallsBackSafelyAndPreservesFuturePayload() {
        let suiteName = "AppPerformancePreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let key = "performance"
        let futureData = Data(#"{"schemaVersion":999,"mode":"quality"}"#.utf8)
        defaults.set(futureData, forKey: key)

        let store = AppPerformancePreferencesStore(defaults: defaults, storageKey: key)

        XCTAssertEqual(store.preferences, .default)
        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(defaults.data(forKey: key), futureData)
    }
}
