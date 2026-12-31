import Foundation

/// How much of the engine's compatibility layer a launch enables.
public enum CompatibilityTier: String, Codable, Hashable, Sendable {
    /// A recognised game: its known profile drives everything.
    case knownProfile
    /// Any Pokémon Essentials game: the generic Essentials adapters
    /// (input, graphics aliases, windowskin, tilemap, online stubs, FmodEx).
    case essentials
    /// Plain RGSS: platform, Win32 and text-input adapters only.
    case core
}

/// Automatic corrections applied after a failed launch of a generic game.
public struct GameLaunchAdjustments: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    /// Run on the other Ruby dialect (1.8 <-> 3.x).
    public static let switchRuby = Self(rawValue: 1)
    /// Turn the Pokémon Essentials adapters on (or off if they were on).
    public static let toggleEssentials = Self(rawValue: 2)
    /// Keep running when the game's own picture files are missing.
    public static let tolerateMissingFiles = Self(rawValue: 4)
    /// The other Ruby did not understand the game either: it runs on its own again,
    /// and the switch is not suggested any more. Changes nothing in a launch.
    public static let otherRubyFailed = Self(rawValue: 8)
    public static let all: Self = [.switchRuby, .toggleEssentials, .tolerateMissingFiles, .otherRubyFailed]
}

/// The effective settings for one launch: the persisted recipe refined by what
/// the auto profiler read from the game. Known profiles are never changed.
public struct GameLaunchPlan: Equatable, Sendable {
    public let recipe: GameRuntimeRecipe
    public let tier: CompatibilityTier
    public let rubyVersion: RGSSRubyVersion
    public let usesLegacySyntax: Bool
    public let logicalScreenSize: ScreenSize
    public let targetFramesPerSecond: Int
    /// Profile name handed to the engine; it selects the engine script set.
    public let engineProfileIdentifier: String
    /// Corrections FGplay applied after earlier failed launches of this game.
    public let adjustments: GameLaunchAdjustments
    /// The Ruby is the game's own (a known profile, or the one built into its
    /// mkxp-z Game.exe): a retry never swaps it.
    public let keepsRuby: Bool
    /// `$joiplay` stays on (our shims provide what games call behind it)
    /// unless the game only uses it to warn that a mobile player was detected.
    public let joiPlayCompatibility: Bool
    /// Every object keeps Ruby 1.8's `id` and `type`. A game made for a later
    /// Ruby may ask for them to tell a data entry from its identifier.
    public let objectsHaveID: Bool
    /// Imported RTP folders matching the RTPs the game declares.
    public let rtpPaths: [URL]
    /// RTPs the game declares that the player has not imported.
    public let missingRTPs: [RTPKind]

    public init(recipe: GameRuntimeRecipe, autoProfile: GameAutoProfile?,
                adjustments: GameLaunchAdjustments = [], rtpLibrary: RTPLibrary? = nil) {
        self.recipe = recipe
        let declared = autoProfile?.declaredRTPs ?? []
        rtpPaths = rtpLibrary?.paths(forDeclared: declared) ?? []
        missingRTPs = rtpLibrary?.missing(forDeclared: declared) ?? []
        // Known profiles keep their configuration; only the missing-file
        // tolerance (a script-level safety net) may apply to them.
        var adjustments = recipe.knownProfile == nil
            ? adjustments : adjustments.intersection(.tolerateMissingFiles)
        // A game whose Game.exe brings its Ruby keeps it. A switch stored
        // when FGplay still ran those games on Ruby 3 led to that same Ruby.
        keepsRuby = recipe.knownProfile != nil || autoProfile?.executableRuby != nil
        if keepsRuby { adjustments.remove(.switchRuby) }
        self.adjustments = adjustments
        objectsHaveID = autoProfile?.ownRubyHasObjectID ?? true
        // Known profiles were certified with `$joiplay` on; keep them so.
        joiPlayCompatibility = recipe.knownProfile != nil || !(autoProfile?.warnsOnJoiPlay ?? false)
        if let known = recipe.knownProfile {
            tier = .knownProfile
            rubyVersion = known.rubyVersion
            usesLegacySyntax = known == .pokemonZ
            logicalScreenSize = known.screenSize
            targetFramesPerSecond = known.targetFramesPerSecond
            engineProfileIdentifier = recipe.identifier
            return
        }
        let essentials = autoProfile?.isEssentials ?? false
        var ruby = recipe.rubyVersion
        var legacy = autoProfile?.needsLegacySyntax ?? false
        var tier: CompatibilityTier = essentials ? .essentials : .core
        if adjustments.contains(.switchRuby) {
            ruby = ruby == .ruby18 ? .ruby30 : .ruby18
            // A game that failed on 1.8 keeps 1.8-era code: parse it leniently.
            legacy = ruby == .ruby30
        }
        if adjustments.contains(.toggleEssentials) {
            tier = tier == .essentials ? .core : .essentials
        }
        self.tier = tier
        rubyVersion = ruby
        usesLegacySyntax = legacy && ruby == .ruby30
        // RGSS2/3 default to 544×416 at 60 FPS; RGSS1 to 640×480 at 40 FPS.
        let modernRGSS = autoProfile.map { [.rgssVX, .rgssVXAce].contains($0.engine) } ?? false
        logicalScreenSize = autoProfile?.logicalScreenSize
            ?? (modernRGSS ? ScreenSize(width: 544, height: 416) : recipe.screenSize)
        targetFramesPerSecond = autoProfile?.gameFrameRate ?? (modernRGSS ? 60 : recipe.targetFramesPerSecond)
        let family = tier == .essentials ? "generic_essentials_" : "generic_xp_"
        engineProfileIdentifier = family + ruby.rawValue + "_v1"
    }

    /// The other Ruby has not been tried yet.
    var mayTryOtherRuby: Bool {
        !keepsRuby && adjustments.isDisjoint(with: [.switchRuby, .otherRubyFailed])
    }

    /// The recipe the engine runs with. Retry steps may switch the Ruby core.
    public var effectiveRecipe: GameRuntimeRecipe {
        recipe.knownProfile == nil && rubyVersion != recipe.rubyVersion
            ? GameRuntimeRecipe(genericXP: rubyVersion) : recipe
    }

    /// Player-facing description of how the game was prepared.
    public var summary: String {
        switch tier {
        case .knownProfile:
            return "Ajustes probados para \(recipe.displayName)"
        case .essentials:
            return "Pokémon Essentials · ajustes automáticos"
        case .core:
            return "RPG Maker · ajustes automáticos"
        }
    }


    /// `fgplay-overlay.json` merged by the engine after the game's own
    /// mkxp.json, or nil when the game needs nothing from it.
    public var engineConfigOverlay: Data? {
        guard !rtpPaths.isEmpty else { return nil }
        let object: [String: Any] = ["RTP": rtpPaths.map { $0.path(percentEncoded: false) }]
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
    }

    /// `key=value` lines written to `.fgplay-launch-flags` in the managed
    /// runtime folder, read by the engine's preload scripts.
    public var launchFlagsFileContents: String {
        [
            "tier=\(tier.rawValue)",
            "joiplay=\(joiPlayCompatibility ? 1 : 0)",
            "objectID=\(objectsHaveID ? 1 : 0)",
            "tolerantAssets=\(adjustments.contains(.tolerateMissingFiles) ? 1 : 0)",
            "adjustments=\(adjustments.rawValue)"
        ].joined(separator: "\n") + "\n"
    }
}

/// Remembers, per game, which automatic corrections made it start. Shared by
/// iOS and macOS through the standard user defaults of each app.
public enum GameLaunchAdjustmentStore {
    private static func key(_ gameID: UUID) -> String { "fgplay.launchAdjustments.\(gameID.uuidString)" }

    public static func adjustments(for gameID: UUID, defaults: UserDefaults = .standard) -> GameLaunchAdjustments {
        GameLaunchAdjustments(rawValue: defaults.integer(forKey: key(gameID))).intersection(.all)
    }

    public static func setAdjustments(_ value: GameLaunchAdjustments, for gameID: UUID,
                                      defaults: UserDefaults = .standard) {
        if value.isEmpty {
            defaults.removeObject(forKey: key(gameID))
        } else {
            defaults.set(value.intersection(.all).rawValue, forKey: key(gameID))
        }
    }

    /// The other Ruby may understand the new version of a game.
    public static func gameWasUpdated(_ gameID: UUID, defaults: UserDefaults = .standard) {
        let stored = adjustments(for: gameID, defaults: defaults)
        guard stored.contains(.otherRubyFailed) else { return }
        setAdjustments(stored.subtracting(.otherRubyFailed), for: gameID, defaults: defaults)
    }
}

/// Decides, from an engine error, which correction to try next on a game
/// FGplay prepared automatically. Known profiles are never adjusted.
public enum GameLaunchFailureClassifier {
    public struct Advice: Equatable, Sendable {
        public let next: GameLaunchAdjustments
        public let message: String
    }

    /// Explains a missing-file error when the game declares an RTP the player
    /// has not imported yet.
    public static func missingRTPHint(for error: String, plan: GameLaunchPlan) -> String? {
        guard !plan.missingRTPs.isEmpty else { return nil }
        let text = error.lowercased()
        guard missingFileMarkers.contains(where: text.contains) else { return nil }
        let names = plan.missingRTPs.map(\.displayName).joined(separator: " y ")
        return "Este juego usa el RTP de \(names), que todavía no está importado. Impórtalo una vez en Ajustes → Recursos RTP y vuelve a abrir el juego."
    }

    /// What a game remembers when the other Ruby does not understand it either: without this
    /// it would stay on the wrong one for good. Nil when there is nothing to undo.
    public static func adjustmentsBackOnOwnRuby(
        after error: String, plan: GameLaunchPlan, reachedFirstFrame: Bool
    ) -> GameLaunchAdjustments? {
        let text = error.lowercased()
        guard !reachedFirstFrame, plan.adjustments.contains(.switchRuby),
              rubyDialectMarkers.contains(where: text.contains)
        else { return nil }
        return plan.adjustments.subtracting(.switchRuby).union(.otherRubyFailed)
    }

    /// Errors of code written for the other Ruby.
    static let rubyDialectMarkers = [
        "syntaxerror", "syntax error", "invalid multibyte char", "unterminated string",
        "undefined method `ord'", "undefined method 'ord'", "force_encoding",
        "uninitialized constant encoding", "undefined method `each' for", "undefined method 'each' for",
        "undefined method `bytesize'", "undefined method 'bytesize'"
    ]
    static let missingFileMarkers = ["unable to find", "no such file", "enoent", "not found", "no se encuentra"]

    public static func advice(for error: String, plan: GameLaunchPlan, reachedFirstFrame: Bool) -> Advice? {
        let text = error.lowercased()
        // A missing file is never fixed by another Ruby or adapter set. Unless
        // an RTP explains it, the game can run on without that picture.
        if missingFileMarkers.contains(where: text.contains) {
            guard plan.missingRTPs.isEmpty, !plan.adjustments.contains(.tolerateMissingFiles) else { return nil }
            return Advice(
                next: plan.adjustments.union(.tolerateMissingFiles),
                message: "Falta un archivo del juego. FGplay puede seguir sin él y lo dejará en blanco."
            )
        }
        let essentials = [
            "required compatibility script failed", "poke_", "screensize", "windowskin",
            "pokemonsystem", "undefined method `pb", "undefined method 'pb"
        ]
        // Known profiles keep their exact configuration otherwise.
        guard plan.recipe.knownProfile == nil else { return nil }
        if plan.mayTryOtherRuby, rubyDialectMarkers.contains(where: text.contains) {
            return Advice(
                next: plan.adjustments.union(.switchRuby),
                message: "Este juego necesita otro modo de compatibilidad. FGplay lo cambiará automáticamente al reintentar."
            )
        }
        if !plan.adjustments.contains(.toggleEssentials), essentials.contains(where: text.contains) {
            return Advice(
                next: plan.adjustments.union(.toggleEssentials),
                message: plan.tier == .essentials
                    ? "Algunas adaptaciones de Pokémon Essentials no encajan con este juego. FGplay las desactivará al reintentar."
                    : "Este juego necesita las adaptaciones de Pokémon Essentials. FGplay las activará al reintentar."
            )
        }
        // An unexplained failure before the first frame: try the other Ruby once.
        if !reachedFirstFrame, plan.mayTryOtherRuby {
            return Advice(
                next: plan.adjustments.union(.switchRuby),
                message: "El juego no ha llegado a arrancar. FGplay probará otra configuración al reintentar."
            )
        }
        return nil
    }
}
