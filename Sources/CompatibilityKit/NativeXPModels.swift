import Foundation

public enum RuntimeBackend: String, Codable, Sendable, CaseIterable {
    case htmlWebView
    case nativeMKXP
    case nativeXP
    /// FGplay's in-process GameMaker 8 runtime (GM8Runtime).
    case nativeGM8

    /// Source compatibility for callers that have not migrated yet. Newly
    /// encoded libraries always persist `nativeMKXP`.
    @available(*, deprecated, renamed: "nativeMKXP")
    public static var legacyRGSSHelper: RuntimeBackend { .nativeMKXP }

    /// An experimental engine that is gone. The case stays so that libraries
    /// stored with it still open; those games run with mkxp-z.
    public static let isNativeXPAvailable = false

    public static func `default`(for engine: EngineKind, runtimeKind: RuntimeKind) -> RuntimeBackend {
        switch runtimeKind {
        case .html:
            return .htmlWebView
        case .gm8:
            return .nativeGM8
        case .rgss:
            switch engine {
            case .rgssXP:
                return .nativeMKXP
            case .rgssVX, .rgssVXAce:
                return .nativeMKXP
            case .rmmv, .rmmz:
                return .htmlWebView
            case .gameMaker8:
                return .nativeGM8
            }
        }
    }

    public func normalized(for engine: EngineKind, runtimeKind: RuntimeKind) -> RuntimeBackend {
        switch runtimeKind {
        case .html:
            return .htmlWebView
        case .gm8:
            return .nativeGM8
        case .rgss:
            switch engine {
            case .rgssXP:
                return usesNativeXPFoundation ? self : .nativeMKXP
            case .rgssVX, .rgssVXAce:
                return .nativeMKXP
            case .rmmv, .rmmz:
                return .htmlWebView
            case .gameMaker8:
                return .nativeGM8
            }
        }
    }

    public var displayName: String {
        switch self {
        case .htmlWebView:
            return "HTML WebView"
        case .nativeMKXP:
            return "Native mkxp-z"
        case .nativeXP:
            return "Native XP"
        case .nativeGM8:
            return "GameMaker 8 nativo"
        }
    }

    public var usesNativeXPFoundation: Bool {
        Self.isNativeXPAvailable && self == .nativeXP
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        if value == "legacyRGSSHelper" {
            self = .nativeMKXP
        } else if let decoded = Self(rawValue: value) {
            self = decoded
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Runtime backend desconocido: \(value)")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum NormalizationStatus: String, Codable, Sendable, CaseIterable {
    case notRequired
    case pending
    case normalized
    case failed

    public var displayName: String {
        switch self {
        case .notRequired:
            return "No requerida"
        case .pending:
            return "Pendiente"
        case .normalized:
            return "Normalizada"
        case .failed:
            return "Fallida"
        }
    }
}

public enum CertificationState: String, Codable, Sendable, CaseIterable {
    case uncertified
    case candidate
    case certified

    public var displayName: String {
        switch self {
        case .uncertified:
            return "Sin certificar"
        case .candidate:
            return "Candidata"
        case .certified:
            return "Certificada"
        }
    }
}

public enum GameCertificationResult: String, Codable, Hashable, Sendable, CaseIterable {
    case pending
    case failed
    case passed
    case invalidated
}

public struct GameCertificationFingerprint: Codable, Hashable, Sendable {
    public let game: String
    public let profile: String
    public let helper: String
    public let app: String

    public init(game: String, profile: String, helper: String, app: String) {
        self.game = game
        self.profile = profile
        self.helper = helper
        self.app = app
    }

    public var isComplete: Bool {
        !game.isEmpty && !profile.isEmpty && !helper.isEmpty && !app.isEmpty &&
            !helper.hasPrefix("missing:")
    }
}

public struct GameCertificationEvidence: Codable, Hashable, Sendable {
    public static let requiredManualCheckpoints: Set<String> = [
        "title", "new_or_load", "name_entry", "map", "movement", "interaction",
        "menu", "battle_or_event", "audio", "save", "reload"
    ]

    public var coldLaunchesPassed: Int
    public var automatedSmokePassed: Bool
    public var manualPassed: Bool
    public var manualGameplaySeconds: TimeInterval
    public var manualCheckpoints: Set<String>
    public var screenshotNames: [String]
    public var notes: String?

    public init(
        coldLaunchesPassed: Int,
        automatedSmokePassed: Bool,
        manualPassed: Bool,
        manualGameplaySeconds: TimeInterval,
        manualCheckpoints: Set<String>,
        screenshotNames: [String],
        notes: String? = nil
    ) {
        self.coldLaunchesPassed = coldLaunchesPassed
        self.automatedSmokePassed = automatedSmokePassed
        self.manualPassed = manualPassed
        self.manualGameplaySeconds = manualGameplaySeconds
        self.manualCheckpoints = manualCheckpoints
        self.screenshotNames = screenshotNames
        self.notes = notes
    }

    public var isComplete: Bool {
        coldLaunchesPassed >= 3 &&
            automatedSmokePassed &&
            manualPassed &&
            manualGameplaySeconds >= 20 * 60 &&
            manualCheckpoints.isSuperset(of: Self.requiredManualCheckpoints) &&
            screenshotNames.count >= 4
    }
}

public struct GameCertificationMetrics: Codable, Hashable, Sendable {
    public var targetFPS: Double
    public var effectiveFPS: Double
    public var p50FrameTimeMilliseconds: Double
    public var p95FrameTimeMilliseconds: Double
    public var p99FrameTimeMilliseconds: Double
    public var framesOver33Milliseconds: Int
    public var framesOver50Milliseconds: Int
    public var framesOver100Milliseconds: Int
    public var inputLatencyP95Frames: Double
    public var stableGameplaySeconds: TimeInterval
    public var sustainedMemoryGrowth: Bool
    public var busyWaitRegression: Bool

    public init(
        targetFPS: Double,
        effectiveFPS: Double,
        p50FrameTimeMilliseconds: Double,
        p95FrameTimeMilliseconds: Double,
        p99FrameTimeMilliseconds: Double,
        framesOver33Milliseconds: Int,
        framesOver50Milliseconds: Int,
        framesOver100Milliseconds: Int,
        inputLatencyP95Frames: Double,
        stableGameplaySeconds: TimeInterval,
        sustainedMemoryGrowth: Bool,
        busyWaitRegression: Bool
    ) {
        self.targetFPS = targetFPS
        self.effectiveFPS = effectiveFPS
        self.p50FrameTimeMilliseconds = p50FrameTimeMilliseconds
        self.p95FrameTimeMilliseconds = p95FrameTimeMilliseconds
        self.p99FrameTimeMilliseconds = p99FrameTimeMilliseconds
        self.framesOver33Milliseconds = framesOver33Milliseconds
        self.framesOver50Milliseconds = framesOver50Milliseconds
        self.framesOver100Milliseconds = framesOver100Milliseconds
        self.inputLatencyP95Frames = inputLatencyP95Frames
        self.stableGameplaySeconds = stableGameplaySeconds
        self.sustainedMemoryGrowth = sustainedMemoryGrowth
        self.busyWaitRegression = busyWaitRegression
    }

    public var meetsStrictThresholds: Bool {
        guard targetFPS > 0 else { return false }
        let frameBudget = 1_000 / targetFPS
        return stableGameplaySeconds >= 10 * 60 &&
            effectiveFPS >= targetFPS * 0.98 &&
            p95FrameTimeMilliseconds <= frameBudget * 1.25 &&
            framesOver100Milliseconds == 0 &&
            inputLatencyP95Frames <= 2 &&
            !sustainedMemoryGrowth &&
            !busyWaitRegression
    }
}

public struct GameCertificationArtifactDigest: Codable, Hashable, Sendable {
    public let role: String
    public let name: String
    public let sha256: String

    public init(role: String, name: String, sha256: String) {
        self.role = role
        self.name = name
        self.sha256 = sha256
    }

    public var isValid: Bool {
        !role.isEmpty && !name.isEmpty &&
            sha256.count == 64 && sha256.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}

/// Immutable audit trail produced by `GameCertificationReportAssembler` after
/// reading every referenced artifact and recalculating its digest. This does
/// not replace the source evidence; it makes a persisted report independently
/// checkable and prevents legacy boolean-only reports from authorizing a game.
public struct GameCertificationArtifactAudit: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public let campaignID: UUID?
    public let campaignCreatedAt: Date?
    public let appVersion: String?
    public let appBuild: String?
    public let campaignSeedSHA256: String?
    public let automatedLaunchIDs: [String]
    public let manualLaunchIDs: [String]
    public let longestAutomatedGameplaySeconds: TimeInterval
    public let manualStartedAt: Date
    public let manualEndedAt: Date
    public let artifacts: [GameCertificationArtifactDigest]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        campaignID: UUID? = nil,
        campaignCreatedAt: Date? = nil,
        appVersion: String? = nil,
        appBuild: String? = nil,
        campaignSeedSHA256: String? = nil,
        automatedLaunchIDs: [String],
        manualLaunchIDs: [String],
        longestAutomatedGameplaySeconds: TimeInterval,
        manualStartedAt: Date,
        manualEndedAt: Date,
        artifacts: [GameCertificationArtifactDigest]
    ) {
        self.schemaVersion = schemaVersion
        self.campaignID = campaignID
        self.campaignCreatedAt = campaignCreatedAt
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.campaignSeedSHA256 = campaignSeedSHA256
        self.automatedLaunchIDs = automatedLaunchIDs
        self.manualLaunchIDs = manualLaunchIDs
        self.longestAutomatedGameplaySeconds = longestAutomatedGameplaySeconds
        self.manualStartedAt = manualStartedAt
        self.manualEndedAt = manualEndedAt
        self.artifacts = artifacts
    }

    public var isComplete: Bool {
        let automatedIDs = Set(automatedLaunchIDs)
        let manualIDs = Set(manualLaunchIDs)
        let roles = Set(artifacts.map(\.role))
        let requiredRoles: Set<String> = [
            "game", "profile", "helper", "app", "campaign-seed", "manual-manifest",
            "smoke-report", "smoke-binding", "smoke-seed", "smoke-profile",
            "gameplay-report", "manual-diagnostics", "screenshot:title", "screenshot:map",
            "screenshot:menu", "screenshot:battle_or_event"
        ]
        return schemaVersion == Self.currentSchemaVersion &&
            campaignID != nil && campaignCreatedAt != nil &&
            appVersion?.isEmpty == false && appBuild?.isEmpty == false &&
            campaignSeedSHA256.map {
                $0.count == 64 && $0.allSatisfy { $0.isHexDigit && !$0.isUppercase }
            } == true &&
            automatedLaunchIDs.count >= 3 && automatedIDs.count == automatedLaunchIDs.count &&
            !automatedIDs.contains("") && !manualLaunchIDs.isEmpty &&
            manualIDs.count == manualLaunchIDs.count && !manualIDs.contains("") &&
            longestAutomatedGameplaySeconds >= 10 * 60 &&
            manualEndedAt.timeIntervalSince(manualStartedAt) >= 20 * 60 &&
            artifacts.count >= 20 && artifacts.allSatisfy(\.isValid) &&
            artifacts.filter { $0.role == "smoke-report" }.count >= 3 &&
            artifacts.filter { $0.role == "smoke-binding" }.count >= 3 &&
            artifacts.filter { $0.role == "smoke-seed" }.count >= 3 &&
            artifacts.filter { $0.role == "smoke-profile" }.count >= 3 &&
            roles.isSuperset(of: requiredRoles)
    }
}

/// Durable proof for one certified game build. The report is intentionally
/// independent from `GameRecord`: a record can be a candidate without proof,
/// but it can only become certified through a valid report.
public struct GameCertificationReport: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let campaignID: UUID?
    public let createdAt: Date?
    public let appVersion: String?
    public let appBuild: String?
    public let gameID: UUID
    public var gameTitle: String
    public var fingerprint: GameCertificationFingerprint
    public var evidence: GameCertificationEvidence
    public var metrics: GameCertificationMetrics
    public var result: GameCertificationResult
    public var testedAt: Date
    public var invalidationReason: String?
    public var artifactAudit: GameCertificationArtifactAudit?
    public var behaviorParity: [BehaviorParityMetrics]?

    public init(
        id: UUID = UUID(),
        campaignID: UUID? = nil,
        createdAt: Date? = nil,
        appVersion: String? = nil,
        appBuild: String? = nil,
        gameID: UUID,
        gameTitle: String,
        fingerprint: GameCertificationFingerprint,
        evidence: GameCertificationEvidence,
        metrics: GameCertificationMetrics,
        result: GameCertificationResult,
        testedAt: Date = Date(),
        invalidationReason: String? = nil,
        artifactAudit: GameCertificationArtifactAudit? = nil,
        behaviorParity: [BehaviorParityMetrics]? = nil
    ) {
        self.id = id
        self.campaignID = campaignID
        self.createdAt = createdAt
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.gameID = gameID
        self.gameTitle = gameTitle
        self.fingerprint = fingerprint
        self.evidence = evidence
        self.metrics = metrics
        self.result = result
        self.testedAt = testedAt
        self.invalidationReason = invalidationReason
        self.artifactAudit = artifactAudit
        self.behaviorParity = behaviorParity
    }

    public func authorizesCertification(currentFingerprint: GameCertificationFingerprint) -> Bool {
        guard let campaignID,
              let createdAt,
              let appVersion, !appVersion.isEmpty,
              let appBuild, !appBuild.isEmpty,
              let artifactAudit else {
            return false
        }
        let behaviorParityAuthorizes: Bool
        if gameID == BehaviorParityMetrics.canonicalPokemonZGameID {
            behaviorParityAuthorizes = BehaviorParityMetrics.certifiesPokemonZ(
                behaviorParity ?? [],
                profileFingerprint: fingerprint.profile
            )
        } else {
            behaviorParityAuthorizes = true
        }
        return result == .passed &&
            currentFingerprint.isComplete &&
            fingerprint == currentFingerprint &&
            evidence.isComplete &&
            metrics.meetsStrictThresholds &&
            artifactAudit.isComplete &&
            artifactAudit.campaignID == campaignID &&
            artifactAudit.campaignCreatedAt == createdAt &&
            artifactAudit.appVersion == appVersion &&
            artifactAudit.appBuild == appBuild &&
            behaviorParityAuthorizes
    }

    public func invalidated(reason: String) -> GameCertificationReport {
        var copy = self
        copy.result = .invalidated
        copy.invalidationReason = reason
        return copy
    }
}

/// Without NativeXP a launch request never carries a descriptor; this empty
/// type only keeps `LaunchRequest.nativeXPDescriptor` (always nil) in place.
public enum NativeXPLaunchDescriptor: Hashable, Sendable {}
