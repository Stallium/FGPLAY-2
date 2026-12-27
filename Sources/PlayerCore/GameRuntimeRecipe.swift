import Foundation

/// Launch configuration is separate from certification. Legacy known-profile
/// strings retain their exact wire format; a generic recipe never impersonates
/// a known game or supplies its game-specific shims.
public struct GameRuntimeRecipe: RawRepresentable, Codable, Hashable, Sendable, Identifiable {
    public static let revision = 1
    public let rawValue: String
    public let knownProfile: CertifiedXPGameProfile?
    public let rubyVersion: RGSSRubyVersion
    /// Which runtime plays the game. GameMaker recipes never use Ruby.
    public let runtimeKind: RuntimeKind

    public init(_ profile: CertifiedXPGameProfile) {
        rawValue = profile.rawValue
        knownProfile = profile
        rubyVersion = profile.rubyVersion
        runtimeKind = .rgss
    }

    public init(genericXP rubyVersion: RGSSRubyVersion) {
        self.rawValue = "generic_xp_\(rubyVersion.rawValue)_v1"
        self.knownProfile = nil
        self.rubyVersion = rubyVersion
        self.runtimeKind = .rgss
    }

    /// Automatic preparation for a GameMaker 8.0 executable, played by GM8Runtime.
    public static let gameMaker8 = Self(gameMaker8Revision: 1)

    private init(gameMaker8Revision: Int) {
        rawValue = "gamemaker8_classic_v\(gameMaker8Revision)"
        knownProfile = nil
        rubyVersion = .ruby18
        runtimeKind = .gm8
    }

    public var isGameMaker8: Bool { runtimeKind == .gm8 }

    public init?(rawValue: String) {
        if let profile = CertifiedXPGameProfile(rawValue: rawValue) {
            self.init(profile)
        } else if let ruby = RGSSRubyVersion.allCases.first(where: {
            Self(genericXP: $0).rawValue == rawValue
        }) {
            self.init(genericXP: ruby)
        } else if rawValue == Self.gameMaker8.rawValue {
            self = .gameMaker8
        } else {
            return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        guard let recipe = Self(rawValue: value) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                debugDescription: "Receta de compatibilidad desconocida: \(value)"))
        }
        self = recipe
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var id: String { rawValue }
    public var identifier: String { rawValue }
    public var isGeneric: Bool { knownProfile == nil }
    /// A shared generic recipe must never become a shared save namespace.
    public var saveCompatibilityIdentifier: String? {
        knownProfile.map { "certified:\($0.identifier)" }
    }

    /// Cross-device save namespace: the known profile, or for a game prepared
    /// automatically its normalised title (stable across game updates and
    /// devices, and different for every game in a personal library).
    public func cloudSaveIdentifier(gameTitle: String) -> String? {
        if let saveCompatibilityIdentifier { return saveCompatibilityIdentifier }
        // A GameMaker title is its executable's name, which often carries the version.
        let title = isGameMaker8
            ? gameTitle.replacingOccurrences(
                of: #"\bv?\d+(\.\d+)+\w*"#, with: "", options: [.regularExpression, .caseInsensitive])
            : gameTitle
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let normalized = String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        return normalized.isEmpty ? nil : "auto:\(normalized)"
    }

    /// Files the engine keeps with the saves that iCloud does without: the pictures and
    /// sounds a GameMaker game writes (its own screenshots) would fill the package.
    public func isLeftOutOfCloud(_ path: String) -> Bool {
        isGameMaker8 && GameMakerSaveStore.isGameAsset(path)
    }
    public var displayName: String {
        if isGameMaker8 { return "GameMaker 8 · ajustes automáticos" }
        return knownProfile?.displayName ?? "RPG Maker XP · ajustes automáticos"
    }
    public var screenSize: ScreenSize { knownProfile?.screenSize ?? .init(width: 640, height: 480) }
    public var customFixedFramerate: Int? { knownProfile?.customFixedFramerate }
    public var targetFramesPerSecond: Int { knownProfile?.targetFramesPerSecond ?? (isGameMaker8 ? 30 : 40) }
    public var customFrameSkip: Bool { false }
    public var compatibilityEngineVersion: String? { knownProfile?.compatibilityEngineVersion }
    public var textInputPolicy: TextInputCompatibilityPolicy { knownProfile?.textInputPolicy ?? .gameOwnedNative }
    public var usesLegacyTextInputBridge: Bool { knownProfile?.usesLegacyTextInputBridge ?? false }
    public var restoresNativeAudio: Bool { knownProfile?.restoresNativeAudio ?? false }
    public var supportsRuby30Experiment: Bool { knownProfile?.supportsRuby30Experiment ?? false }
    public var audioPolicy: AudioCompatibilityPolicy { knownProfile?.audioPolicy ?? .qualityProtected }
    public var requiredIOSNativeCapabilities: Set<NativeEngineCapability> {
        // GM8Runtime is linked into the app; it needs nothing from the mkxp-z engine.
        if isGameMaker8 { return [] }
        return knownProfile?.requiredIOSNativeCapabilities ?? [
            .nativeBuildManifestV1, .nativeHostManifestV1,
            .nativeTextInputBridgeV2, .iosTextInputSessionV3,
            .presentationSuspensionV1, .presentationSubmissionGateV3,
            .coordinatedEngineShutdownV1, .audioQualityPolicyV1,
            .iosDirectPointerV1, .iosDirectPointerSemanticV2,
            .runtimeTimeScaleV1, .audioTurboMuteV1,
            .runtimeConfigurationAttestationV1, .genericXPRecipeV1
        ]
    }

    public func matches(detected: DetectedGame, rootURL: URL) -> Bool {
        knownProfile?.matches(detected: detected, rootURL: rootURL) ?? false
    }

    /// Only recognized games belong to the fixed fixture catalogue.
    public static var allCases: [Self] { CertifiedXPGameProfile.allCases.map(Self.init) }
}

public enum GamePreparationError: LocalizedError, Equatable, Sendable {
    case unsupportedEngine
    case ambiguousProfiles([String])
    public var errorDescription: String? {
        switch self {
        case .unsupportedEngine:
            return "FGplay prepara automáticamente juegos de RPG Maker XP, VX y VX Ace, y de GameMaker 8."
        case .ambiguousProfiles(let names):
            return "La carpeta coincide con varios juegos: \(names.joined(separator: ", ")). Selecciona la carpeta de un único juego."
        }
    }
}

public enum GamePreparationResolver {
    public static func resolve(detected: DetectedGame, rootURL: URL) throws -> GameRuntimeRecipe {
        if detected.runtimeKind == .gm8, detected.engine == .gameMaker8 {
            guard let executable = detected.entrypointURL,
                  GameMakerExecutable.gameMaker80Header(at: executable) else {
                throw GamePreparationError.unsupportedEngine
            }
            return .gameMaker8
        }
        guard detected.runtimeKind == .rgss,
              [.rgssXP, .rgssVX, .rgssVXAce].contains(detected.engine) else {
            throw GamePreparationError.unsupportedEngine
        }
        // Known profiles describe RPG Maker XP games only.
        let matches = detected.engine == .rgssXP ? CertifiedXPGameProfile.allCases.filter {
            $0.matches(detected: detected, rootURL: rootURL)
        } : []
        if matches.count == 1, let profile = matches.first { return GameRuntimeRecipe(profile) }
        // No known profile, or a folder that resembles several: prepare the
        // game from its own content instead of refusing it.
        let ruby = detected.recommendedRubyVersion
            ?? GameAutoProfiler.profile(detected).rubyVersion
            ?? .ruby18
        return GameRuntimeRecipe(genericXP: ruby)
    }
}

public extension GameInputPreset {
    static func preset(forRecipe recipe: GameRuntimeRecipe) -> Self {
        // Base RGSS actions, without another game's keyboard remapping.
        recipe.knownProfile.map { preset(for: $0) } ?? Self()
    }
}

public extension GameRuntimeRecipe {
    static let pokemonZ = Self(.pokemonZ)
    static let pokemonAnil = Self(.pokemonAnil)
    static let pokemonIberia = Self(.pokemonIberia)
    static let pokemonOpalo = Self(.pokemonOpalo)
    static let pokemonTitan = Self(.pokemonTitan)
    static let pokemonAfricanvs = Self(.pokemonAfricanvs)
    static let pokemonUranium = Self(.pokemonUranium)
    static let pokemonRejuvenation = Self(.pokemonRejuvenation)
    static let pokemonNova = Self(.pokemonNova)
    static let pokemonRealidea = Self(.pokemonRealidea)
    static let pokemonReminiscencia = Self(.pokemonReminiscencia)
    static let pokemonRelict = Self(.pokemonRelict)
}
