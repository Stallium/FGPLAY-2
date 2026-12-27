import Foundation

public enum AppPerformanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case balanced
    case efficient
    case quality

    public var id: String { rawValue }
}

/// Platform-neutral thermal pressure supplied by the app layer.
///
/// PlayerCore deliberately does not import UIKit or AppKit. Platform roots can
/// map `ProcessInfo.ThermalState` to this type before resolving preferences.
public enum AppThermalSeverity: Int, Codable, CaseIterable, Comparable, Sendable {
    case nominal
    case fair
    case serious
    case critical

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public init(processInfoThermalState: ProcessInfo.ThermalState) {
        switch processInfoThermalState {
        case .nominal:
            self = .nominal
        case .fair:
            self = .fair
        case .serious:
            self = .serious
        case .critical:
            self = .critical
        @unknown default:
            self = .serious
        }
    }
}

public struct AppPerformancePreferences: Codable, Hashable, Sendable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var mode: AppPerformanceMode

    public init(
        schemaVersion: Int = Self.schemaVersion,
        mode: AppPerformanceMode = .automatic
    ) {
        self.schemaVersion = schemaVersion
        self.mode = mode
    }

    public static let `default` = AppPerformancePreferences()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case mode
        // Pre-release payloads used this name before the public schema existed.
        case performanceMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let storedSchemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
        guard storedSchemaVersion <= Self.schemaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription: "Unsupported app performance schema version \(storedSchemaVersion)."
            )
        }

        schemaVersion = Self.schemaVersion
        mode = try container.decodeIfPresent(AppPerformanceMode.self, forKey: .mode)
            ?? container.decodeIfPresent(AppPerformanceMode.self, forKey: .performanceMode)
            ?? .automatic
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.schemaVersion, forKey: .schemaVersion)
        try container.encode(mode, forKey: .mode)
    }
}

public enum AppPerformanceRecommendationReason: String, Codable, Hashable, Sendable {
    case normal
    case highPerformanceHardware
    case lowPowerMode
    case elevatedThermalState
    case recoveryHysteresis
}

/// Broad hardware capability supplied by the platform app.
///
/// PlayerCore deliberately avoids model-name tables: iOS and macOS can map
/// durable GPU/CPU capabilities into this tier without coupling preferences to
/// a particular marketing generation.
public enum AppPerformanceCapabilityTier: String, Codable, Hashable, Sendable {
    case standard
    case highPerformance
}

/// Auxiliary UI workload selected by `AppPerformanceResolver`.
///
/// These values intentionally cannot influence gameplay FPS, audio, renderer,
/// frame pacing, or engine configuration.
public struct AppPerformanceAuxiliaryWorkload: Codable, Hashable, Sendable {
    public var thumbnailMaximumPixelDimension: Int
    public var allowsNonessentialInterfaceAnimations: Bool
    public var monitorRefreshInterval: TimeInterval
    public var artworkMaximumConcurrentDecodes: Int
    public var artworkMaximumCachedImages: Int
    public var artworkMaximumDecodedBytes: Int
    public var artworkPrefetchCount: Int
    public var usesReducedTranslucency: Bool

    public init(
        thumbnailMaximumPixelDimension: Int,
        allowsNonessentialInterfaceAnimations: Bool,
        monitorRefreshInterval: TimeInterval,
        artworkMaximumConcurrentDecodes: Int = 1,
        artworkMaximumCachedImages: Int = 16,
        artworkMaximumDecodedBytes: Int = 24 * 1_024 * 1_024,
        artworkPrefetchCount: Int = 2,
        usesReducedTranslucency: Bool = true
    ) {
        self.thumbnailMaximumPixelDimension = max(1, thumbnailMaximumPixelDimension)
        self.allowsNonessentialInterfaceAnimations = allowsNonessentialInterfaceAnimations
        self.monitorRefreshInterval = max(0.1, monitorRefreshInterval)
        self.artworkMaximumConcurrentDecodes = max(1, artworkMaximumConcurrentDecodes)
        self.artworkMaximumCachedImages = max(1, artworkMaximumCachedImages)
        self.artworkMaximumDecodedBytes = max(1, artworkMaximumDecodedBytes)
        self.artworkPrefetchCount = max(0, artworkPrefetchCount)
        self.usesReducedTranslucency = usesReducedTranslucency
    }
}

public struct AppPerformanceResolution: Codable, Hashable, Sendable {
    public let selectedMode: AppPerformanceMode
    public let recommendation: AppPerformanceMode
    public let effectiveMode: AppPerformanceMode
    public let recommendationReason: AppPerformanceRecommendationReason
    public let workload: AppPerformanceAuxiliaryWorkload

    public init(
        selectedMode: AppPerformanceMode,
        recommendation: AppPerformanceMode,
        effectiveMode: AppPerformanceMode,
        recommendationReason: AppPerformanceRecommendationReason,
        workload: AppPerformanceAuxiliaryWorkload
    ) {
        self.selectedMode = selectedMode
        self.recommendation = recommendation
        self.effectiveMode = effectiveMode
        self.recommendationReason = recommendationReason
        self.workload = workload
    }
}

public enum AppPerformanceResolver {
    /// Resolves only auxiliary application work.
    ///
    /// `previousRecommendation` provides caller-owned, stateless hysteresis:
    /// after an efficient recommendation, a merely `fair` thermal state holds
    /// that recommendation until the device returns to `nominal`. The resolver
    /// remains pure and requires no timers or platform frameworks.
    public static func resolve(
        preferences: AppPerformancePreferences,
        lowPowerMode: Bool,
        thermalSeverity: AppThermalSeverity,
        capabilityTier: AppPerformanceCapabilityTier = .standard,
        previousRecommendation: AppPerformanceMode? = nil
    ) -> AppPerformanceResolution {
        let recommendationResult = recommendation(
            lowPowerMode: lowPowerMode,
            thermalSeverity: thermalSeverity,
            capabilityTier: capabilityTier,
            previousRecommendation: previousRecommendation
        )
        let effectiveMode = effectiveMode(
            selectedMode: preferences.mode,
            recommendation: recommendationResult.mode,
            lowPowerMode: lowPowerMode,
            thermalSeverity: thermalSeverity
        )

        return AppPerformanceResolution(
            selectedMode: preferences.mode,
            recommendation: recommendationResult.mode,
            effectiveMode: effectiveMode,
            recommendationReason: recommendationResult.reason,
            workload: workload(for: effectiveMode)
        )
    }

    private static func recommendation(
        lowPowerMode: Bool,
        thermalSeverity: AppThermalSeverity,
        capabilityTier: AppPerformanceCapabilityTier,
        previousRecommendation: AppPerformanceMode?
    ) -> (mode: AppPerformanceMode, reason: AppPerformanceRecommendationReason) {
        if lowPowerMode {
            return (.efficient, .lowPowerMode)
        }
        if thermalSeverity >= .serious {
            return (.efficient, .elevatedThermalState)
        }
        if thermalSeverity == .fair, previousRecommendation == .efficient {
            return (.efficient, .recoveryHysteresis)
        }
        if thermalSeverity == .nominal, capabilityTier == .highPerformance {
            return (.quality, .highPerformanceHardware)
        }
        return (.balanced, thermalSeverity == .fair ? .elevatedThermalState : .normal)
    }

    private static func effectiveMode(
        selectedMode: AppPerformanceMode,
        recommendation: AppPerformanceMode,
        lowPowerMode: Bool,
        thermalSeverity: AppThermalSeverity
    ) -> AppPerformanceMode {
        if selectedMode == .automatic {
            return recommendation
        }

        // Critical pressure always minimizes optional work. Under less severe
        // constraints a manual quality preference is only capped to balanced.
        if thermalSeverity == .critical {
            return .efficient
        }
        if selectedMode == .quality, lowPowerMode || thermalSeverity == .serious {
            return .balanced
        }
        return selectedMode
    }

    private static func workload(for mode: AppPerformanceMode) -> AppPerformanceAuxiliaryWorkload {
        switch mode {
        case .automatic, .balanced:
            return AppPerformanceAuxiliaryWorkload(
                thumbnailMaximumPixelDimension: 640,
                allowsNonessentialInterfaceAnimations: true,
                monitorRefreshInterval: 2,
                artworkMaximumConcurrentDecodes: 1,
                artworkMaximumCachedImages: 16,
                artworkMaximumDecodedBytes: 24 * 1_024 * 1_024,
                artworkPrefetchCount: 2,
                usesReducedTranslucency: true
            )
        case .efficient:
            return AppPerformanceAuxiliaryWorkload(
                thumbnailMaximumPixelDimension: 384,
                allowsNonessentialInterfaceAnimations: false,
                monitorRefreshInterval: 4,
                artworkMaximumConcurrentDecodes: 1,
                artworkMaximumCachedImages: 8,
                artworkMaximumDecodedBytes: 12 * 1_024 * 1_024,
                artworkPrefetchCount: 0,
                usesReducedTranslucency: true
            )
        case .quality:
            return AppPerformanceAuxiliaryWorkload(
                thumbnailMaximumPixelDimension: 768,
                allowsNonessentialInterfaceAnimations: true,
                monitorRefreshInterval: 1,
                artworkMaximumConcurrentDecodes: 2,
                artworkMaximumCachedImages: 24,
                artworkMaximumDecodedBytes: 48 * 1_024 * 1_024,
                artworkPrefetchCount: 4,
                usesReducedTranslucency: false
            )
        }
    }
}
