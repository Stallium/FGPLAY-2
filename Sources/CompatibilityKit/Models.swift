import Foundation
import PlayerCore

public struct RuntimeProfile: Codable, Hashable, Sendable {
    public var rubyVersion: RGSSRubyVersion
    public var useHTTPServer: Bool
    public var usePathCache: Bool
    public var useDownscale: Bool
    public var preferMetalRenderer: Bool
    public var integerScalingActive: Bool
    public var integerScalingLastMile: Bool
    public var fontScale: Double
    public var fontKerning: Bool
    public var fontHinting: Int
    public var fontHeightReporting: Int
    public var fontOutlineCrop: Bool
    public var screenSize: ScreenSize
    public var rgssFramePacingMode: RGSSFramePacingMode
    public var customFixedFramerate: Int?
    public var customSyncToRefreshrate: Bool
    public var customVSync: Bool
    public var customFrameSkip: Bool
    public var vsync: Bool
    public var frameSkip: Int
    public var fixedAspectRatio: Bool

    public init(
        rubyVersion: RGSSRubyVersion,
        useHTTPServer: Bool,
        usePathCache: Bool,
        useDownscale: Bool,
        preferMetalRenderer: Bool,
        integerScalingActive: Bool,
        integerScalingLastMile: Bool,
        fontScale: Double,
        fontKerning: Bool,
        fontHinting: Int,
        fontHeightReporting: Int,
        fontOutlineCrop: Bool,
        screenSize: ScreenSize,
        rgssFramePacingMode: RGSSFramePacingMode,
        customFixedFramerate: Int?,
        customSyncToRefreshrate: Bool,
        customVSync: Bool,
        customFrameSkip: Bool,
        vsync: Bool,
        frameSkip: Int,
        fixedAspectRatio: Bool
    ) {
        self.rubyVersion = rubyVersion
        self.useHTTPServer = useHTTPServer
        self.usePathCache = usePathCache
        self.useDownscale = useDownscale
        self.preferMetalRenderer = preferMetalRenderer
        self.integerScalingActive = integerScalingActive
        self.integerScalingLastMile = integerScalingLastMile
        self.fontScale = fontScale
        self.fontKerning = fontKerning
        self.fontHinting = fontHinting
        self.fontHeightReporting = fontHeightReporting
        self.fontOutlineCrop = fontOutlineCrop
        self.screenSize = screenSize
        self.rgssFramePacingMode = rgssFramePacingMode
        self.customFixedFramerate = customFixedFramerate
        self.customSyncToRefreshrate = customSyncToRefreshrate
        self.customVSync = customVSync
        self.customFrameSkip = customFrameSkip
        self.vsync = vsync
        self.frameSkip = frameSkip
        self.fixedAspectRatio = fixedAspectRatio
    }

    public static func `default`(for engine: EngineKind) -> RuntimeProfile {
        let rubyVersion: RGSSRubyVersion
        switch engine {
        case .rgssXP, .rgssVX:
            rubyVersion = .ruby18
        case .rgssVXAce:
            rubyVersion = .ruby19
        case .rmmv, .rmmz:
            rubyVersion = .ruby30
        case .gameMaker8:
            rubyVersion = .ruby18  // unused: GameMaker games never run Ruby
        }

        return RuntimeProfile(
            rubyVersion: rubyVersion,
            useHTTPServer: engine.runtimeKind == .html,
            usePathCache: true,
            useDownscale: true,
            preferMetalRenderer: engine.runtimeKind == .rgss ? false : true,
            integerScalingActive: false,
            integerScalingLastMile: engine.runtimeKind == .rgss,
            fontScale: 1.0,
            fontKerning: engine.runtimeKind != .rgss,
            fontHinting: 3,
            fontHeightReporting: 1,
            fontOutlineCrop: true,
            screenSize: .defaultForEngine(engine),
            rgssFramePacingMode: .engineDefault,
            customFixedFramerate: nil,
            customSyncToRefreshrate: false,
            customVSync: false,
            customFrameSkip: false,
            vsync: false,
            frameSkip: 0,
            fixedAspectRatio: true
        )
    }

    private enum CodingKeys: String, CodingKey {
        case rubyVersion
        case useHTTPServer
        case usePathCache
        case useDownscale
        case preferMetalRenderer
        case integerScalingActive
        case integerScalingLastMile
        case fontScale
        case fontKerning
        case fontHinting
        case fontHeightReporting
        case fontOutlineCrop
        case screenSize
        case rgssFramePacingMode
        case customFixedFramerate
        case customSyncToRefreshrate
        case customVSync
        case customFrameSkip
        case vsync
        case frameSkip
        case fixedAspectRatio
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let hasVisualPolicyKeys =
            container.contains(.preferMetalRenderer) ||
            container.contains(.integerScalingActive) ||
            container.contains(.integerScalingLastMile) ||
            container.contains(.fontKerning) ||
            container.contains(.fontHinting) ||
            container.contains(.fontHeightReporting) ||
            container.contains(.fontOutlineCrop)
        rubyVersion = try container.decode(RGSSRubyVersion.self, forKey: .rubyVersion)
        useHTTPServer = try container.decode(Bool.self, forKey: .useHTTPServer)
        usePathCache = try container.decode(Bool.self, forKey: .usePathCache)
        useDownscale = try container.decode(Bool.self, forKey: .useDownscale)
        preferMetalRenderer = try container.decodeIfPresent(Bool.self, forKey: .preferMetalRenderer) ?? false
        integerScalingActive = try container.decodeIfPresent(Bool.self, forKey: .integerScalingActive) ?? false
        integerScalingLastMile = try container.decodeIfPresent(Bool.self, forKey: .integerScalingLastMile) ?? true
        let decodedFontScale = try container.decodeIfPresent(Double.self, forKey: .fontScale) ?? 1.0
        fontScale = !hasVisualPolicyKeys && decodedFontScale == 0.75 ? 1.0 : decodedFontScale
        fontKerning = try container.decodeIfPresent(Bool.self, forKey: .fontKerning) ?? false
        fontHinting = try container.decodeIfPresent(Int.self, forKey: .fontHinting) ?? 3
        fontHeightReporting = try container.decodeIfPresent(Int.self, forKey: .fontHeightReporting) ?? 1
        fontOutlineCrop = try container.decodeIfPresent(Bool.self, forKey: .fontOutlineCrop) ?? true
        screenSize = try container.decode(ScreenSize.self, forKey: .screenSize)
        rgssFramePacingMode = try container.decodeIfPresent(RGSSFramePacingMode.self, forKey: .rgssFramePacingMode) ?? .legacyFixed
        customFixedFramerate = try container.decodeIfPresent(Int.self, forKey: .customFixedFramerate)
        vsync = try container.decode(Bool.self, forKey: .vsync)
        frameSkip = try container.decode(Int.self, forKey: .frameSkip)
        customSyncToRefreshrate = try container.decodeIfPresent(Bool.self, forKey: .customSyncToRefreshrate) ?? false
        customVSync = try container.decodeIfPresent(Bool.self, forKey: .customVSync) ?? vsync
        customFrameSkip = try container.decodeIfPresent(Bool.self, forKey: .customFrameSkip) ?? (frameSkip > 0)
        fixedAspectRatio = try container.decode(Bool.self, forKey: .fixedAspectRatio)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(rubyVersion, forKey: .rubyVersion)
        try container.encode(useHTTPServer, forKey: .useHTTPServer)
        try container.encode(usePathCache, forKey: .usePathCache)
        try container.encode(useDownscale, forKey: .useDownscale)
        try container.encode(preferMetalRenderer, forKey: .preferMetalRenderer)
        try container.encode(integerScalingActive, forKey: .integerScalingActive)
        try container.encode(integerScalingLastMile, forKey: .integerScalingLastMile)
        try container.encode(fontScale, forKey: .fontScale)
        try container.encode(fontKerning, forKey: .fontKerning)
        try container.encode(fontHinting, forKey: .fontHinting)
        try container.encode(fontHeightReporting, forKey: .fontHeightReporting)
        try container.encode(fontOutlineCrop, forKey: .fontOutlineCrop)
        try container.encode(screenSize, forKey: .screenSize)
        try container.encode(rgssFramePacingMode, forKey: .rgssFramePacingMode)
        try container.encodeIfPresent(customFixedFramerate, forKey: .customFixedFramerate)
        try container.encode(customSyncToRefreshrate, forKey: .customSyncToRefreshrate)
        try container.encode(customVSync, forKey: .customVSync)
        try container.encode(customFrameSkip, forKey: .customFrameSkip)
        try container.encode(vsync, forKey: .vsync)
        try container.encode(frameSkip, forKey: .frameSkip)
        try container.encode(fixedAspectRatio, forKey: .fixedAspectRatio)
    }
}

public struct CompatibilityProfile: Codable, Hashable, Sendable {
    public var pokemonEssentialsFixes: Bool
    public var pokemonEssentialsParityOverlay: Bool
    public var pokemonInputOverride: Bool
    public var disableAutoTiles: Bool
    public var inoriTilemapFix: Bool
    public var mapOptimizer: Bool
    public var customPatchPack: PatchPack?

    public init(
        pokemonEssentialsFixes: Bool,
        pokemonEssentialsParityOverlay: Bool,
        pokemonInputOverride: Bool,
        disableAutoTiles: Bool,
        inoriTilemapFix: Bool,
        mapOptimizer: Bool,
        customPatchPack: PatchPack?
    ) {
        self.pokemonEssentialsFixes = pokemonEssentialsFixes
        self.pokemonEssentialsParityOverlay = pokemonEssentialsParityOverlay
        self.pokemonInputOverride = pokemonInputOverride
        self.disableAutoTiles = disableAutoTiles
        self.inoriTilemapFix = inoriTilemapFix
        self.mapOptimizer = mapOptimizer
        self.customPatchPack = customPatchPack
    }

    public static func `default`(pokemonEssentialsLikely: Bool) -> CompatibilityProfile {
        CompatibilityProfile(
            pokemonEssentialsFixes: pokemonEssentialsLikely,
            pokemonEssentialsParityOverlay: pokemonEssentialsLikely,
            pokemonInputOverride: pokemonEssentialsLikely,
            disableAutoTiles: false,
            inoriTilemapFix: pokemonEssentialsLikely,
            mapOptimizer: false,
            customPatchPack: nil
        )
    }

    public var effectivePokemonInputOverride: Bool {
        pokemonInputOverride || pokemonEssentialsParityOverlay
    }

    private enum CodingKeys: String, CodingKey {
        case pokemonEssentialsFixes
        case pokemonEssentialsParityOverlay
        case pokemonInputOverride
        case disableAutoTiles
        case inoriTilemapFix
        case mapOptimizer
        case customPatchPack
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pokemonEssentialsFixes = try container.decodeIfPresent(Bool.self, forKey: .pokemonEssentialsFixes) ?? false
        pokemonInputOverride = try container.decodeIfPresent(Bool.self, forKey: .pokemonInputOverride) ?? false
        pokemonEssentialsParityOverlay = try container.decodeIfPresent(Bool.self, forKey: .pokemonEssentialsParityOverlay) ?? pokemonInputOverride
        disableAutoTiles = try container.decodeIfPresent(Bool.self, forKey: .disableAutoTiles) ?? false
        inoriTilemapFix = try container.decodeIfPresent(Bool.self, forKey: .inoriTilemapFix) ?? false
        mapOptimizer = try container.decodeIfPresent(Bool.self, forKey: .mapOptimizer) ?? false
        customPatchPack = try container.decodeIfPresent(PatchPack.self, forKey: .customPatchPack)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(pokemonEssentialsFixes, forKey: .pokemonEssentialsFixes)
        try container.encode(pokemonEssentialsParityOverlay, forKey: .pokemonEssentialsParityOverlay)
        try container.encode(pokemonInputOverride, forKey: .pokemonInputOverride)
        try container.encode(disableAutoTiles, forKey: .disableAutoTiles)
        try container.encode(inoriTilemapFix, forKey: .inoriTilemapFix)
        try container.encode(mapOptimizer, forKey: .mapOptimizer)
        try container.encodeIfPresent(customPatchPack, forKey: .customPatchPack)
    }
}

public struct PatchPack: Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var archiveURL: URL

    public init(id: UUID = UUID(), name: String, archiveURL: URL) {
        self.id = id
        self.name = name
        self.archiveURL = archiveURL
    }
}

public struct GameRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var engine: EngineKind
    public var runtimeKind: RuntimeKind
    public var sourceMode: GameSourceMode
    public var sourceURL: URL?
    public var importedURL: URL?
    public var iconURL: URL?
    /// App-owned, versioned cover metadata. `iconURL` is the presentation URL
    /// (generated cover when available, detector icon as a legacy fallback);
    /// the durable automatic/manual choice lives only in this record.
    public var artwork: GameArtworkRecord?
    public var version: String?
    public var lastPlayedAt: Date?
    public var runtimeProfile: RuntimeProfile
    public var runtimeSelectionMode: RuntimeSelectionMode
    public var runtimeBackend: RuntimeBackend
    public var normalizationStatus: NormalizationStatus
    public var certificationState: CertificationState
    public var detectedBundledRubyVersion: String?
    public var recommendedRubyVersion: RGSSRubyVersion?
    public var runtimeRecommendationReason: String?
    public var compatibilityProfile: CompatibilityProfile

    public init(
        id: UUID = UUID(),
        title: String,
        engine: EngineKind,
        runtimeKind: RuntimeKind,
        sourceMode: GameSourceMode,
        sourceURL: URL?,
        importedURL: URL?,
        iconURL: URL?,
        artwork: GameArtworkRecord? = nil,
        version: String?,
        lastPlayedAt: Date? = nil,
        runtimeProfile: RuntimeProfile,
        runtimeSelectionMode: RuntimeSelectionMode = .automatic,
        runtimeBackend: RuntimeBackend? = nil,
        normalizationStatus: NormalizationStatus? = nil,
        certificationState: CertificationState = .uncertified,
        detectedBundledRubyVersion: String? = nil,
        recommendedRubyVersion: RGSSRubyVersion? = nil,
        runtimeRecommendationReason: String? = nil,
        compatibilityProfile: CompatibilityProfile
    ) {
        self.id = id
        self.title = title
        self.engine = engine
        self.runtimeKind = runtimeKind
        self.sourceMode = sourceMode
        self.sourceURL = sourceURL
        self.importedURL = importedURL
        self.iconURL = iconURL
        self.artwork = artwork
        self.version = version
        self.lastPlayedAt = lastPlayedAt
        self.runtimeProfile = runtimeProfile
        self.runtimeSelectionMode = runtimeSelectionMode
        self.runtimeBackend = runtimeBackend ?? RuntimeBackend.default(for: engine, runtimeKind: runtimeKind)
        self.normalizationStatus = normalizationStatus ?? GameRecord.defaultNormalizationStatus(
            engine: engine,
            runtimeKind: runtimeKind,
            runtimeBackend: self.runtimeBackend
        )
        self.certificationState = certificationState
        self.detectedBundledRubyVersion = detectedBundledRubyVersion
        self.recommendedRubyVersion = recommendedRubyVersion
        self.runtimeRecommendationReason = runtimeRecommendationReason
        self.compatibilityProfile = compatibilityProfile
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case engine
        case runtimeKind
        case sourceMode
        case sourceURL
        case importedURL
        case iconURL
        case artwork
        case version
        case lastPlayedAt
        case runtimeProfile
        case runtimeSelectionMode
        case runtimeBackend
        case normalizationStatus
        case certificationState
        case detectedBundledRubyVersion
        case recommendedRubyVersion
        case runtimeRecommendationReason
        case compatibilityProfile
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decode(String.self, forKey: .title)
        engine = try container.decode(EngineKind.self, forKey: .engine)
        runtimeKind = try container.decode(RuntimeKind.self, forKey: .runtimeKind)
        sourceMode = try container.decode(GameSourceMode.self, forKey: .sourceMode)
        sourceURL = try container.decodeIfPresent(URL.self, forKey: .sourceURL)
        importedURL = try container.decodeIfPresent(URL.self, forKey: .importedURL)
        iconURL = try container.decodeIfPresent(URL.self, forKey: .iconURL)
        artwork = try container.decodeIfPresent(GameArtworkRecord.self, forKey: .artwork)
        version = try container.decodeIfPresent(String.self, forKey: .version)
        lastPlayedAt = try container.decodeIfPresent(Date.self, forKey: .lastPlayedAt)
        runtimeProfile = try container.decode(RuntimeProfile.self, forKey: .runtimeProfile)
        compatibilityProfile = try container.decode(CompatibilityProfile.self, forKey: .compatibilityProfile)
        runtimeBackend = try container.decodeIfPresent(RuntimeBackend.self, forKey: .runtimeBackend)
            ?? RuntimeBackend.default(for: engine, runtimeKind: runtimeKind)
        normalizationStatus = try container.decodeIfPresent(NormalizationStatus.self, forKey: .normalizationStatus)
            ?? GameRecord.defaultNormalizationStatus(
                engine: engine,
                runtimeKind: runtimeKind,
                runtimeBackend: runtimeBackend
            )
        certificationState = try container.decodeIfPresent(CertificationState.self, forKey: .certificationState) ?? .uncertified
        detectedBundledRubyVersion = try container.decodeIfPresent(String.self, forKey: .detectedBundledRubyVersion)
        recommendedRubyVersion = try container.decodeIfPresent(RGSSRubyVersion.self, forKey: .recommendedRubyVersion)
        runtimeRecommendationReason = try container.decodeIfPresent(String.self, forKey: .runtimeRecommendationReason)

        if let storedMode = try container.decodeIfPresent(RuntimeSelectionMode.self, forKey: .runtimeSelectionMode) {
            runtimeSelectionMode = storedMode
        } else {
            let historicalDefault = RuntimeProfile.default(for: engine).rubyVersion
            runtimeSelectionMode = runtimeKind == .rgss && runtimeProfile.rubyVersion != historicalDefault ? .manual : .automatic
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(engine, forKey: .engine)
        try container.encode(runtimeKind, forKey: .runtimeKind)
        try container.encode(sourceMode, forKey: .sourceMode)
        try container.encodeIfPresent(sourceURL, forKey: .sourceURL)
        try container.encodeIfPresent(importedURL, forKey: .importedURL)
        try container.encodeIfPresent(iconURL, forKey: .iconURL)
        try container.encodeIfPresent(artwork, forKey: .artwork)
        try container.encodeIfPresent(version, forKey: .version)
        try container.encodeIfPresent(lastPlayedAt, forKey: .lastPlayedAt)
        try container.encode(runtimeProfile, forKey: .runtimeProfile)
        try container.encode(runtimeSelectionMode, forKey: .runtimeSelectionMode)
        try container.encode(runtimeBackend, forKey: .runtimeBackend)
        try container.encode(normalizationStatus, forKey: .normalizationStatus)
        try container.encode(certificationState, forKey: .certificationState)
        try container.encodeIfPresent(detectedBundledRubyVersion, forKey: .detectedBundledRubyVersion)
        try container.encodeIfPresent(recommendedRubyVersion, forKey: .recommendedRubyVersion)
        try container.encodeIfPresent(runtimeRecommendationReason, forKey: .runtimeRecommendationReason)
        try container.encode(compatibilityProfile, forKey: .compatibilityProfile)
    }

    private static func defaultNormalizationStatus(
        engine: EngineKind,
        runtimeKind: RuntimeKind,
        runtimeBackend: RuntimeBackend
    ) -> NormalizationStatus {
        guard runtimeKind == .rgss, engine == .rgssXP, runtimeBackend.usesNativeXPFoundation else {
            return .notRequired
        }
        return .pending
    }
}

public struct LaunchRequest: Sendable {
    public let gameID: UUID
    public let gameTitle: String
    public let engine: EngineKind
    public let runtimeKind: RuntimeKind
    public let resolvedRootURL: URL
    public let entrypointURL: URL?
    public let runtimeProfile: RuntimeProfile
    public let runtimeSelectionMode: RuntimeSelectionMode
    public let runtimeBackend: RuntimeBackend
    public let detectedBundledRubyVersion: String?
    public let recommendedRubyVersion: RGSSRubyVersion?
    public let runtimeRecommendationReason: String?
    public let compatibilityProfile: CompatibilityProfile
    public let rtpURL: URL?
    public let saveLocation: SaveLocation
    public let nativeXPDescriptor: NativeXPLaunchDescriptor?

    public init(
        gameID: UUID,
        gameTitle: String,
        engine: EngineKind,
        runtimeKind: RuntimeKind,
        resolvedRootURL: URL,
        entrypointURL: URL?,
        runtimeProfile: RuntimeProfile,
        runtimeSelectionMode: RuntimeSelectionMode,
        runtimeBackend: RuntimeBackend? = nil,
        detectedBundledRubyVersion: String?,
        recommendedRubyVersion: RGSSRubyVersion?,
        runtimeRecommendationReason: String?,
        compatibilityProfile: CompatibilityProfile,
        rtpURL: URL?,
        saveLocation: SaveLocation,
        nativeXPDescriptor: NativeXPLaunchDescriptor? = nil
    ) {
        self.gameID = gameID
        self.gameTitle = gameTitle
        self.engine = engine
        self.runtimeKind = runtimeKind
        self.resolvedRootURL = resolvedRootURL
        self.entrypointURL = entrypointURL
        self.runtimeProfile = runtimeProfile
        self.runtimeSelectionMode = runtimeSelectionMode
        self.runtimeBackend = runtimeBackend ?? RuntimeBackend.default(for: engine, runtimeKind: runtimeKind)
        self.detectedBundledRubyVersion = detectedBundledRubyVersion
        self.recommendedRubyVersion = recommendedRubyVersion
        self.runtimeRecommendationReason = runtimeRecommendationReason
        self.compatibilityProfile = compatibilityProfile
        self.rtpURL = rtpURL
        self.saveLocation = saveLocation
        self.nativeXPDescriptor = nativeXPDescriptor
    }
}

public enum SaveLocation: Sendable {
    case alongsideGame(URL)
    case sandbox(URL)

    public var url: URL {
        switch self {
        case .alongsideGame(let url), .sandbox(let url):
            return url
        }
    }
}

public struct RuntimeDiagnostics: Codable, Hashable, Sendable, Identifiable {
    public enum Phase: String, Codable, Sendable, CaseIterable {
        case detection
        case importing
        case preparingLaunch
        case runtime
    }

    public enum Severity: String, Codable, Sendable, CaseIterable {
        case info
        case warning
        case error
    }

    public var id: UUID
    public var phase: Phase
    public var severity: Severity
    public var message: String
    public var source: String
    public var launchID: UUID?
    public var timestamp: Date
    public var occurrences: Int
    public var firstTimestamp: Date
    public var lastTimestamp: Date

    public init(
        id: UUID = UUID(),
        phase: Phase,
        severity: Severity,
        message: String,
        source: String,
        launchID: UUID? = nil,
        timestamp: Date = .now,
        occurrences: Int = 1,
        firstTimestamp: Date? = nil,
        lastTimestamp: Date? = nil
    ) {
        self.id = id
        self.phase = phase
        self.severity = severity
        self.message = message
        self.source = source
        self.launchID = launchID
        self.timestamp = lastTimestamp ?? timestamp
        self.occurrences = max(occurrences, 1)
        self.firstTimestamp = firstTimestamp ?? timestamp
        self.lastTimestamp = lastTimestamp ?? timestamp
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case phase
        case severity
        case message
        case source
        case launchID
        case timestamp
        case occurrences
        case firstTimestamp
        case lastTimestamp
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedTimestamp = try container.decodeIfPresent(Date.self, forKey: .timestamp) ?? .now
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        phase = try container.decode(Phase.self, forKey: .phase)
        severity = try container.decode(Severity.self, forKey: .severity)
        message = try container.decode(String.self, forKey: .message)
        source = try container.decode(String.self, forKey: .source)
        launchID = try container.decodeIfPresent(UUID.self, forKey: .launchID)
        occurrences = max(try container.decodeIfPresent(Int.self, forKey: .occurrences) ?? 1, 1)
        firstTimestamp = try container.decodeIfPresent(Date.self, forKey: .firstTimestamp) ?? decodedTimestamp
        lastTimestamp = try container.decodeIfPresent(Date.self, forKey: .lastTimestamp) ?? decodedTimestamp
        timestamp = lastTimestamp
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(phase, forKey: .phase)
        try container.encode(severity, forKey: .severity)
        try container.encode(message, forKey: .message)
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(launchID, forKey: .launchID)
        try container.encode(lastTimestamp, forKey: .timestamp)
        try container.encode(occurrences, forKey: .occurrences)
        try container.encode(firstTimestamp, forKey: .firstTimestamp)
        try container.encode(lastTimestamp, forKey: .lastTimestamp)
    }

    public var aggregationKey: String {
        "\(launchID?.uuidString ?? "legacy")|\(phase.rawValue)|\(severity.rawValue)|\(source)|\(message)"
    }

    public func canAggregate(with other: RuntimeDiagnostics) -> Bool {
        aggregationKey == other.aggregationKey
    }

    public func aggregated(with other: RuntimeDiagnostics) -> RuntimeDiagnostics {
        guard canAggregate(with: other) else { return other }
        return RuntimeDiagnostics(
            id: id,
            phase: phase,
            severity: severity,
            message: message,
            source: source,
            launchID: launchID,
            timestamp: other.lastTimestamp,
            occurrences: occurrences + other.occurrences,
            firstTimestamp: min(firstTimestamp, other.firstTimestamp),
            lastTimestamp: max(lastTimestamp, other.lastTimestamp)
        )
    }

    public func forLaunch(_ launchID: UUID) -> RuntimeDiagnostics {
        RuntimeDiagnostics(
            id: id,
            phase: phase,
            severity: severity,
            message: message,
            source: source,
            launchID: launchID,
            timestamp: timestamp,
            occurrences: occurrences,
            firstTimestamp: firstTimestamp,
            lastTimestamp: lastTimestamp
        )
    }
}

public struct RuntimeDiagnosticsSummary: Codable, Hashable, Sendable {
    public struct TopMessage: Codable, Hashable, Sendable, Identifiable {
        public var id: String { "\(severity.rawValue)|\(source)|\(message)" }
        public var source: String
        public var severity: RuntimeDiagnostics.Severity
        public var message: String
        public var occurrences: Int

        public init(
            source: String,
            severity: RuntimeDiagnostics.Severity,
            message: String,
            occurrences: Int
        ) {
            self.source = source
            self.severity = severity
            self.message = message
            self.occurrences = occurrences
        }
    }

    public var totalEvents: Int
    public var warningEvents: Int
    public var errorEvents: Int
    public var launchID: UUID?
    public var lastTimestamp: Date?
    public var topMessages: [TopMessage]

    public init(
        totalEvents: Int = 0,
        warningEvents: Int = 0,
        errorEvents: Int = 0,
        launchID: UUID? = nil,
        lastTimestamp: Date? = nil,
        topMessages: [TopMessage] = []
    ) {
        self.totalEvents = totalEvents
        self.warningEvents = warningEvents
        self.errorEvents = errorEvents
        self.launchID = launchID
        self.lastTimestamp = lastTimestamp
        self.topMessages = topMessages
    }
}
