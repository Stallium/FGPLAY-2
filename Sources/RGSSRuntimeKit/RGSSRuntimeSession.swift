import CompatibilityKit
import Combine
import CryptoKit
import Foundation
import ImageIO
import PlayerCore
#if os(macOS)
import AppKit
import Darwin
import Security
#endif

public enum MKXPRunnerVariant: String, Codable, Sendable, CaseIterable, Identifiable {
    case ruby18
    case ruby19
    case ruby30

    public var id: String { rawValue }

    public init(rubyVersion: RGSSRubyVersion) {
        switch rubyVersion {
        case .ruby18:
            self = .ruby18
        case .ruby19:
            self = .ruby19
        case .ruby30:
            self = .ruby30
        }
    }

    public var requestedRuntimeVersion: String {
        switch self {
        case .ruby18:
            "1.8.7"
        case .ruby19:
            "1.9.3"
        case .ruby30:
            "3.x"
        }
    }

    public var artifactFolderName: String { rawValue }

    public var fallbackCandidates: [MKXPRunnerVariant] {
        switch self {
        case .ruby18:
            [.ruby18, .ruby30, .ruby19]
        case .ruby19:
            [.ruby19, .ruby30, .ruby18]
        case .ruby30:
            [.ruby30, .ruby19, .ruby18]
        }
    }
}

public enum RGSSLaunchState: Sendable {
    case idle
    case launching
    case running(pid: Int32)
    case stalled(message: String)
    case stopping(reason: RGSSStopReason)
    case exited(code: Int32)
    case failed(message: String)
}

public enum RGSSStopReason: String, Codable, Hashable, Sendable {
    case userClosedGame
    case launchSheetDismissed
    case gameSelectionChanged
    case gameRemoved
    case sessionReplacement
    case applicationTermination
    case runtimeFailure
}

public enum RGSSShutdownStage: String, Codable, Sendable, CaseIterable {
    case idle
    case preparing
    case cooperativeRuntime
    case waitingForSaves
    case creatingBackup
    case requestingApplicationTermination
    case sendingSIGTERM
    case sendingSIGKILL
    case verifyingExit
    case completed
    case failed
}

public struct RGSSShutdownProgress: Sendable, Equatable {
    public var stage: RGSSShutdownStage
    public var elapsedMilliseconds: Int
    public var message: String
    public var wasForced: Bool

    public init(
        stage: RGSSShutdownStage = .idle,
        elapsedMilliseconds: Int = 0,
        message: String = "",
        wasForced: Bool = false
    ) {
        self.stage = stage
        self.elapsedMilliseconds = elapsedMilliseconds
        self.message = message
        self.wasForced = wasForced
    }
}

public extension Notification.Name {
    static let rgssRuntimeSettingsRequested = Notification.Name("RPGMakerRunner.RGSSSettingsRequested")
    /// ⌘S in the game window; the object is the game's ID.
    static let rgssRuntimeScreenshotRequested = Notification.Name("RPGMakerRunner.RGSSScreenshotRequested")
    /// Posted with the `RGSSLaunchSession` as object when its game asks to use
    /// the internet and the player has not decided yet; see
    /// `RGSSLaunchSession.pendingNetworkConsentDestination`.
    static let rgssNetworkConsentRequested = Notification.Name("RPGMakerRunner.RGSSNetworkConsentRequested")
    static let pokemonAnilUpdateRequested = Notification.Name("RPGMakerRunner.PokemonAnilUpdateRequested")
}

/// Size of a frame the engine wrote with `captureFrame`.
public struct RuntimeFrameCapture: Sendable, Equatable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public enum RuntimeFrameCaptureError: LocalizedError, Equatable, Sendable {
    case unsupported
    case engineUnavailable
    case timedOut
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupported:
            "Esta versión del motor todavía no puede hacer capturas."
        case .engineUnavailable:
            "El juego ya no está abierto."
        case .timedOut:
            "El juego no ha respondido a tiempo. Vuelve a intentarlo."
        case .failed:
            "No se ha podido sacar la imagen del juego."
        }
    }
}

public enum RGSSPreparationStatus: String, Sendable, CaseIterable, Equatable {
    case idle
    case preparing
    case prepared
    case failed

    public var displayName: String {
        switch self {
        case .idle:
            "Idle"
        case .preparing:
            "Preparando"
        case .prepared:
            "Preparado"
        case .failed:
            "Fallido"
        }
    }
}

public enum RGSSStartupStatus: String, Sendable, CaseIterable, Equatable {
    case idle
    case waitingForProcess
    case starting
    case waitingForFirstFrame
    case running
    case stalled
    case finished
    case failed

    public var displayName: String {
        switch self {
        case .idle:
            "Idle"
        case .waitingForProcess:
            "Esperando proceso"
        case .starting:
            "Arrancando"
        case .waitingForFirstFrame:
            "Esperando primer frame"
        case .running:
            "En marcha"
        case .stalled:
            "Stalled"
        case .finished:
            "Finalizado"
        case .failed:
            "Fallido"
        }
    }
}

public enum RGSSStartupMilestone: String, Codable, Sendable, CaseIterable, Identifiable, Equatable {
    case configLoaded = "config_loaded"
    case gameINILoaded = "game_ini_loaded"
    case rendererReady = "renderer_ready"
    case scriptsBootstrapStarted = "scripts_bootstrap_started"
    case firstFramePresented = "first_frame_presented"

    public var id: String { rawValue }

    public var displayName: String {
        rawValue
    }
}

/// Exact, revocable identity accepted by the user for the uncertified macOS
/// Turbo EXP lane. It is intentionally stricter than a game preference: an
/// updated game, helper, app executable, runner variant or app build requires
/// fresh consent.
public struct MacTurboExperimentalIdentity: Codable, Hashable, Sendable {
    public let gameID: UUID
    public let engine: EngineKind
    public let profileIdentifier: String
    public let launchProfileFingerprint: String
    public let selectedRunnerVariant: MKXPRunnerVariant
    public let gameContentFingerprint: String
    public let helperExecutableFingerprint: String
    public let hostBuildFingerprint: String
    public let appVersion: String
    public let buildNumber: String

    public init(
        gameID: UUID,
        engine: EngineKind,
        profileIdentifier: String,
        launchProfileFingerprint: String,
        selectedRunnerVariant: MKXPRunnerVariant,
        gameContentFingerprint: String,
        helperExecutableFingerprint: String,
        hostBuildFingerprint: String,
        appVersion: String,
        buildNumber: String
    ) {
        self.gameID = gameID
        self.engine = engine
        self.profileIdentifier = profileIdentifier
        self.launchProfileFingerprint = launchProfileFingerprint
        self.selectedRunnerVariant = selectedRunnerVariant
        self.gameContentFingerprint = gameContentFingerprint
        self.helperExecutableFingerprint = helperExecutableFingerprint
        self.hostBuildFingerprint = hostBuildFingerprint
        self.appVersion = appVersion
        self.buildNumber = buildNumber
    }
}

public struct MacTurboExperimentalConsent: Codable, Hashable, Sendable {
    public static let schemaVersion = 1
    public static let disclosureVersion = 1
    public static let maximumScale: GameTimeScale = .x125
    public static let requiredAudioPolicy: TurboAudioPolicy = .mutedOutput

    public let schemaVersion: Int
    public let disclosureVersion: Int
    public let consentID: UUID
    public let identity: MacTurboExperimentalIdentity
    public let maximumScale: GameTimeScale
    public let audioPolicy: TurboAudioPolicy
    public let acceptedAt: Date

    public init(
        schemaVersion: Int = Self.schemaVersion,
        disclosureVersion: Int = Self.disclosureVersion,
        consentID: UUID = UUID(),
        identity: MacTurboExperimentalIdentity,
        maximumScale: GameTimeScale = Self.maximumScale,
        audioPolicy: TurboAudioPolicy = Self.requiredAudioPolicy,
        acceptedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.disclosureVersion = disclosureVersion
        self.consentID = consentID
        self.identity = identity
        self.maximumScale = maximumScale
        self.audioPolicy = audioPolicy
        self.acceptedAt = acceptedAt
    }

    public func isStructurallyValid(now: Date = Date()) -> Bool {
        schemaVersion == Self.schemaVersion &&
            disclosureVersion == Self.disclosureVersion &&
            consentID != Self.zeroUUID &&
            identity.gameID != Self.zeroUUID &&
            Self.isValidBuildComponent(identity.profileIdentifier) &&
            Self.isLowercaseSHA256(
                identity.launchProfileFingerprint
            ) &&
            Self.isLowercaseSHA256(identity.gameContentFingerprint) &&
            Self.isLowercaseSHA256(identity.helperExecutableFingerprint) &&
            Self.isLowercaseSHA256(identity.hostBuildFingerprint) &&
            Self.isValidBuildComponent(identity.appVersion) &&
            Self.isValidBuildComponent(identity.buildNumber) &&
            maximumScale == Self.maximumScale &&
            audioPolicy == Self.requiredAudioPolicy &&
            acceptedAt <= now.addingTimeInterval(300)
    }

    public func permits(
        identity currentIdentity: MacTurboExperimentalIdentity,
        now: Date = Date()
    ) -> Bool {
        isStructurallyValid(now: now) && identity == currentIdentity
    }

    fileprivate static func isLowercaseSHA256(_ value: String) -> Bool {
        value != String(repeating: "0", count: 64) &&
            value.utf8.count == 64 &&
            value.utf8.allSatisfy {
                ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102)
            }
    }

    private static func isValidBuildComponent(_ value: String) -> Bool {
        !value.isEmpty &&
            value.utf8.count <= 128 &&
            !value.contains("\0") &&
            value == value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let zeroUUID = UUID(
        uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    )
}

public enum MacTurboExperimentalConsentError: LocalizedError, Sendable {
    case storageUnavailable
    case invalidIdentity
    case corruptConsent

    public var errorDescription: String? {
        switch self {
        case .storageUnavailable:
            "No se ha podido abrir el almacenamiento privado de Turbo EXP."
        case .invalidIdentity:
            "La identidad exacta de Turbo EXP no es válida."
        case .corruptConsent:
            "El consentimiento de Turbo EXP no supera su validación estricta."
        }
    }
}

/// Observable UI facade plus a synchronous, fail-closed reader used by the
/// launch preflight. The file contains no secret, but is kept in the app's
/// private Application Support tree and written atomically.
@MainActor
public final class MacTurboExperimentalConsentStore: ObservableObject {
    @Published public private(set) var consent: MacTurboExperimentalConsent?
    @Published public private(set) var lastErrorMessage: String?

    public let gameID: UUID
    private let fileURL: URL?

    public init(gameID: UUID, rootURL: URL? = nil) {
        self.gameID = gameID
        if let candidateURL = try? Self.consentFileURL(
                gameID: gameID,
                rootURL: rootURL
            ) {
            fileURL = candidateURL
            do {
                consent = try Self.readConsent(
                    from: candidateURL,
                    expectedGameID: gameID
                )
                lastErrorMessage = nil
            } catch {
                consent = nil
                lastErrorMessage =
                    "El consentimiento de Turbo EXP no se ha podido leer. Se mantiene desactivado; puedes revocarlo o renovarlo."
            }
        } else {
            fileURL = nil
            consent = nil
            lastErrorMessage =
                "El consentimiento de Turbo EXP no se ha podido leer. Se mantiene desactivado."
        }
    }

    public func accept(identity: MacTurboExperimentalIdentity) throws {
        guard identity.gameID == gameID,
              let fileURL
        else {
            throw MacTurboExperimentalConsentError.invalidIdentity
        }
        let value = MacTurboExperimentalConsent(identity: identity)
        guard value.isStructurallyValid() else {
            throw MacTurboExperimentalConsentError.invalidIdentity
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try encoder.encode(value).write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path
        )
        consent = value
        lastErrorMessage = nil
    }

    public func revoke() throws {
        guard let fileURL else {
            throw MacTurboExperimentalConsentError.storageUnavailable
        }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
        consent = nil
        lastErrorMessage = nil
    }

    nonisolated public static func loadConsent(
        for gameID: UUID,
        rootURL: URL? = nil
    ) throws -> MacTurboExperimentalConsent? {
        let fileURL = try consentFileURL(gameID: gameID, rootURL: rootURL)
        return try readConsent(from: fileURL, expectedGameID: gameID)
    }

    nonisolated private static func consentFileURL(
        gameID: UUID,
        rootURL: URL?
    ) throws -> URL {
        let applicationRoot = try rootURL ?? AppPaths().rootURL
        return applicationRoot
            .appendingPathComponent("GameRuntime", isDirectory: true)
            .appendingPathComponent(
                gameID.uuidString.lowercased(),
                isDirectory: true
            )
            .appendingPathComponent(
                "turbo-experimental-consent-macos.json",
                isDirectory: false
            )
    }

    nonisolated private static func readConsent(
        from fileURL: URL,
        expectedGameID: UUID
    ) throws -> MacTurboExperimentalConsent? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        do {
            let decoder = JSONDecoder()
            let value = try decoder.decode(
                MacTurboExperimentalConsent.self,
                from: Data(contentsOf: fileURL)
            )
            guard value.identity.gameID == expectedGameID,
                  value.isStructurallyValid()
            else {
                throw MacTurboExperimentalConsentError.corruptConsent
            }
            return value
        } catch {
            let corruptURL = fileURL.appendingPathExtension("corrupt")
            if !FileManager.default.fileExists(atPath: corruptURL.path) {
                try? FileManager.default.copyItem(
                    at: fileURL,
                    to: corruptURL
                )
            }
            throw MacTurboExperimentalConsentError.corruptConsent
        }
    }
}

public struct MacTurboExperimentalPreflight: Sendable {
    public let admittedConsent: MacTurboExperimentalConsent?
    public let blockReason: String?
    public let didCreateVerifiedSafetyBackup: Bool
    public let hadMutableSaveState: Bool

    init(
        admittedConsent: MacTurboExperimentalConsent?,
        blockReason: String? = nil,
        didCreateVerifiedSafetyBackup: Bool = false,
        hadMutableSaveState: Bool = false
    ) {
        self.admittedConsent = admittedConsent
        self.blockReason = blockReason
        self.didCreateVerifiedSafetyBackup =
            didCreateVerifiedSafetyBackup
        self.hadMutableSaveState = hadMutableSaveState
    }
}

public struct MacUniversalTurboAdmission: Hashable, Sendable {
    public let admissionID: UUID
    public let launchID: UUID
    public let gameID: UUID
    public let selectedScale: GameTimeScale
    public let helperExecutableFingerprint: String
    public let runtimeConfigurationFingerprint: String
    public let nativeRuntimeConfigurationFingerprint: String
    public let backup: SaveBackupMetadata
    public let admittedAt: Date

    init(
        admissionID: UUID = UUID(),
        launchID: UUID,
        gameID: UUID,
        selectedScale: GameTimeScale,
        helperExecutableFingerprint: String,
        runtimeConfigurationFingerprint: String,
        nativeRuntimeConfigurationFingerprint: String,
        backup: SaveBackupMetadata,
        admittedAt: Date = Date()
    ) {
        self.admissionID = admissionID
        self.launchID = launchID
        self.gameID = gameID
        self.selectedScale = selectedScale
        self.helperExecutableFingerprint =
            helperExecutableFingerprint
        self.runtimeConfigurationFingerprint =
            runtimeConfigurationFingerprint
        self.nativeRuntimeConfigurationFingerprint =
            nativeRuntimeConfigurationFingerprint
        self.backup = backup
        self.admittedAt = admittedAt
    }
}

public enum MacUniversalTurboAdmissionError: LocalizedError, Sendable {
    case invalidScale
    case unsafeSaveRoot
    case backupVerificationFailed

    public var errorDescription: String? {
        switch self {
        case .invalidScale:
            "Turbo universal solo admite ×1,25, ×1,5 o ×2."
        case .unsafeSaveRoot:
            "La carpeta de partidas no es un directorio seguro para crear la copia previa."
        case .backupVerificationFailed:
            "La copia previa de Turbo universal no supera la verificación exacta."
        }
    }
}

enum MacHostTurboAdmissionRoute: Equatable, Sendable {
    case universal
    case certified
    case experimental
    case unavailable

    var requiresRuntimeConfigurationAttestation: Bool {
        switch self {
        case .universal, .certified, .experimental:
            true
        case .unavailable:
            false
        }
    }

    static func resolve(
        hasUniversalAdmission: Bool,
        hasCertifiedAdmission: Bool,
        hasExperimentalAdmission: Bool
    ) -> Self {
        if hasUniversalAdmission {
            return .universal
        }
        if hasCertifiedAdmission {
            return .certified
        }
        if hasExperimentalAdmission {
            return .experimental
        }
        return .unavailable
    }
}

/// Creates the mandatory recovery point for the in-session universal lane.
/// Admission itself remains in memory on `RGSSLaunchSession`; this actor owns
/// only the stable, hash-verified backup transaction.
public actor MacUniversalTurboAdmissionStore {
    private let backupStore: SaveBackupStore
    private let fileManager: FileManager

    public init(
        backupStore: SaveBackupStore? = nil,
        fileManager: FileManager = .default
    ) throws {
        self.backupStore = try backupStore ?? SaveBackupStore()
        self.fileManager = fileManager
    }

    public func createVerifiedBackup(
        for request: LaunchRequest,
        selectedScale: GameTimeScale
    ) async throws -> SaveBackupMetadata {
        guard Self.allowedScales.contains(selectedScale) else {
            throw MacUniversalTurboAdmissionError.invalidScale
        }

        let saveRoot = request.saveLocation.url.standardizedFileURL
        if fileManager.fileExists(atPath: saveRoot.path) {
            let values = try saveRoot.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
            )
            guard values.isDirectory == true,
                  values.isSymbolicLink != true
            else {
                throw MacUniversalTurboAdmissionError.unsafeSaveRoot
            }
        } else {
            try fileManager.createDirectory(
                at: saveRoot,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }

        let gameFingerprint = try GameContentIdentity.computeLegacy(
            engine: request.engine,
            rootURL: request.resolvedRootURL
        ).digest
        let created = try await backupStore.createBackup(
            gameID: request.gameID,
            gameFingerprint: gameFingerprint,
            gameTitle: request.gameTitle,
            engine: request.engine,
            saveRoot: saveRoot,
            kind: .universalTurboSafety,
            displayName: "Antes de Turbo universal"
        )
        let verified = try await backupStore.verifyBackup(
            gameID: request.gameID,
            backupID: created.id
        )
        guard verified.id == created.id,
              verified.gameID == request.gameID,
              verified.gameFingerprint == gameFingerprint,
              verified.kind == .universalTurboSafety,
              verified.displayName == "Antes de Turbo universal",
              verified.integrityVerifiedAt != nil,
              verified.manifest == created.manifest
        else {
            throw MacUniversalTurboAdmissionError
                .backupVerificationFailed
        }
        return verified
    }

    public static let allowedScales: Set<GameTimeScale> = [
        .x125,
        .x150,
        .x200
    ]
}

public struct PreparedRGSSLaunch: Sendable, Identifiable {
    public let id: UUID
    public let gameTitle: String
    public let workingDirectory: URL
    public let configURL: URL
    public let generatedConfigURL: URL
    public let compatibilityScriptURLs: [URL]
    public let compatibilityPreloadScriptURLs: [URL]
    public let compatibilityPostloadScriptURLs: [URL]
    public let launcherBasePreloadScriptURLs: [URL]
    public let gameDeclaredPreloadScriptURLs: [URL]
    public let conventionalGamePreloadURL: URL?
    public let effectivePreloadScriptURLs: [URL]
    public let launcherBasePostloadScriptURLs: [URL]
    public let gameDeclaredPostloadScriptURLs: [URL]
    public let effectivePostloadScriptURLs: [URL]
    public let launchArguments: [String]
    public let summary: [String]
    public let preflightDiagnostics: [RuntimeDiagnostics]
    public let embeddedRunnerURL: URL?
    public let requestedRunnerVariant: MKXPRunnerVariant
    public let selectedRunnerVariant: MKXPRunnerVariant
    public let selectionReason: String?
    public let runnerBundleURL: URL?
    public let runnerExecutableURL: URL?
    public let fallbackReason: String?
    public let environment: [String: String]
    public let currentDirectoryURL: URL
    /// Preparation-time diagnostic identity retained for logs and backwards
    /// compatibility. On macOS it must never authorize turbo: certification
    /// is bound exclusively to the helper's challenged canonical native
    /// runtime-config attestation.
    public let turboRuntimeConfigurationFingerprint: String
    /// Exact bytes written for this launch. This is not portable enough for a
    /// certificate, but detects mutation of the generated config after it was
    /// prepared and before a turbo request.
    public let runtimeConfigurationFileSHA256: String
}

public struct RGSSLaunchLogSummary: Sendable {
    public var totalEvents: Int
    public var warningEvents: Int
    public var errorEvents: Int
    public var stderrEvents: Int
    public var persistedFlushes: Int
    public var longFrameCount: Int
    public var lastLongFrameMilliseconds: Double?
    public var maxFrameMilliseconds: Double?
    public var hitch20Count: Int
    public var slow125Count: Int
    public var slow150Count: Int
    public var slow200Count: Int
    public var hitch33Count: Int
    public var hitch50Count: Int
    public var hitch100Count: Int
    public var lastFramePacingMode: String?
    public var lastFramePacingRefreshRate: Int?
    public var lastFramePacingTargetFPS: Int?
    public var lastFramePacingTargetMilliseconds: Double?
    public var lastPresentedFrames: Int?
    public var lastEffectiveFPS: Double?
    public var lastFrameP50Milliseconds: Double?
    public var lastFrameP95Milliseconds: Double?
    public var lastFrameP99Milliseconds: Double?
    public var lastFrameWorkMilliseconds: Double?
    public var maxFrameWorkMilliseconds: Double?
    public var lastFrameOversleepMilliseconds: Double?
    public var maxFrameOversleepMilliseconds: Double?
    public var lastInputSnapshotMilliseconds: Double?
    public var maxInputSnapshotMilliseconds: Double?
    public var lastInputDispatchMilliseconds: Double?
    public var maxInputDispatchMilliseconds: Double?
    public var lastPlayerUpdateMilliseconds: Double?
    public var maxPlayerUpdateMilliseconds: Double?
    public var lastSceneMapMilliseconds: Double?
    public var maxSceneMapMilliseconds: Double?
    public var lastSpritesetMilliseconds: Double?
    public var maxSpritesetMilliseconds: Double?
    public var titleAcceptTriggerCount: Int
    public var lastDiagnosticsFlushMilliseconds: Double?
    public var maxDiagnosticsFlushMilliseconds: Double?
    public var lastTimestamp: Date?
    public var topMessages: [RuntimeDiagnosticsSummary.TopMessage]
    public var preparationStatus: RGSSPreparationStatus
    public var startupStatus: RGSSStartupStatus
    public var lastStartupMilestone: RGSSStartupMilestone?
    public var lastStartupMilestoneAt: Date?
    public var reachedStartupMilestones: [RGSSStartupMilestone]
    public var rendererReadyAt: Date?
    public var firstFramePresentedAt: Date?
    public var processAlive: Bool
    public var stalledBeforeFirstFrame: Bool
    public var stallMessage: String?

    public init(
        totalEvents: Int = 0,
        warningEvents: Int = 0,
        errorEvents: Int = 0,
        stderrEvents: Int = 0,
        persistedFlushes: Int = 0,
        longFrameCount: Int = 0,
        lastLongFrameMilliseconds: Double? = nil,
        maxFrameMilliseconds: Double? = nil,
        hitch20Count: Int = 0,
        slow125Count: Int = 0,
        slow150Count: Int = 0,
        slow200Count: Int = 0,
        hitch33Count: Int = 0,
        hitch50Count: Int = 0,
        hitch100Count: Int = 0,
        lastFramePacingMode: String? = nil,
        lastFramePacingRefreshRate: Int? = nil,
        lastFramePacingTargetFPS: Int? = nil,
        lastFramePacingTargetMilliseconds: Double? = nil,
        lastPresentedFrames: Int? = nil,
        lastEffectiveFPS: Double? = nil,
        lastFrameP50Milliseconds: Double? = nil,
        lastFrameP95Milliseconds: Double? = nil,
        lastFrameP99Milliseconds: Double? = nil,
        lastFrameWorkMilliseconds: Double? = nil,
        maxFrameWorkMilliseconds: Double? = nil,
        lastFrameOversleepMilliseconds: Double? = nil,
        maxFrameOversleepMilliseconds: Double? = nil,
        lastInputSnapshotMilliseconds: Double? = nil,
        maxInputSnapshotMilliseconds: Double? = nil,
        lastInputDispatchMilliseconds: Double? = nil,
        maxInputDispatchMilliseconds: Double? = nil,
        lastPlayerUpdateMilliseconds: Double? = nil,
        maxPlayerUpdateMilliseconds: Double? = nil,
        lastSceneMapMilliseconds: Double? = nil,
        maxSceneMapMilliseconds: Double? = nil,
        lastSpritesetMilliseconds: Double? = nil,
        maxSpritesetMilliseconds: Double? = nil,
        titleAcceptTriggerCount: Int = 0,
        lastDiagnosticsFlushMilliseconds: Double? = nil,
        maxDiagnosticsFlushMilliseconds: Double? = nil,
        lastTimestamp: Date? = nil,
        topMessages: [RuntimeDiagnosticsSummary.TopMessage] = [],
        preparationStatus: RGSSPreparationStatus = .idle,
        startupStatus: RGSSStartupStatus = .idle,
        lastStartupMilestone: RGSSStartupMilestone? = nil,
        lastStartupMilestoneAt: Date? = nil,
        reachedStartupMilestones: [RGSSStartupMilestone] = [],
        rendererReadyAt: Date? = nil,
        firstFramePresentedAt: Date? = nil,
        processAlive: Bool = false,
        stalledBeforeFirstFrame: Bool = false,
        stallMessage: String? = nil
    ) {
        self.totalEvents = totalEvents
        self.warningEvents = warningEvents
        self.errorEvents = errorEvents
        self.stderrEvents = stderrEvents
        self.persistedFlushes = persistedFlushes
        self.longFrameCount = longFrameCount
        self.lastLongFrameMilliseconds = lastLongFrameMilliseconds
        self.maxFrameMilliseconds = maxFrameMilliseconds
        self.hitch20Count = hitch20Count
        self.slow125Count = slow125Count
        self.slow150Count = slow150Count
        self.slow200Count = slow200Count
        self.hitch33Count = hitch33Count
        self.hitch50Count = hitch50Count
        self.hitch100Count = hitch100Count
        self.lastFramePacingMode = lastFramePacingMode
        self.lastFramePacingRefreshRate = lastFramePacingRefreshRate
        self.lastFramePacingTargetFPS = lastFramePacingTargetFPS
        self.lastFramePacingTargetMilliseconds = lastFramePacingTargetMilliseconds
        self.lastPresentedFrames = lastPresentedFrames
        self.lastEffectiveFPS = lastEffectiveFPS
        self.lastFrameP50Milliseconds = lastFrameP50Milliseconds
        self.lastFrameP95Milliseconds = lastFrameP95Milliseconds
        self.lastFrameP99Milliseconds = lastFrameP99Milliseconds
        self.lastFrameWorkMilliseconds = lastFrameWorkMilliseconds
        self.maxFrameWorkMilliseconds = maxFrameWorkMilliseconds
        self.lastFrameOversleepMilliseconds = lastFrameOversleepMilliseconds
        self.maxFrameOversleepMilliseconds = maxFrameOversleepMilliseconds
        self.lastInputSnapshotMilliseconds = lastInputSnapshotMilliseconds
        self.maxInputSnapshotMilliseconds = maxInputSnapshotMilliseconds
        self.lastInputDispatchMilliseconds = lastInputDispatchMilliseconds
        self.maxInputDispatchMilliseconds = maxInputDispatchMilliseconds
        self.lastPlayerUpdateMilliseconds = lastPlayerUpdateMilliseconds
        self.maxPlayerUpdateMilliseconds = maxPlayerUpdateMilliseconds
        self.lastSceneMapMilliseconds = lastSceneMapMilliseconds
        self.maxSceneMapMilliseconds = maxSceneMapMilliseconds
        self.lastSpritesetMilliseconds = lastSpritesetMilliseconds
        self.maxSpritesetMilliseconds = maxSpritesetMilliseconds
        self.titleAcceptTriggerCount = titleAcceptTriggerCount
        self.lastDiagnosticsFlushMilliseconds = lastDiagnosticsFlushMilliseconds
        self.maxDiagnosticsFlushMilliseconds = maxDiagnosticsFlushMilliseconds
        self.lastTimestamp = lastTimestamp
        self.topMessages = topMessages
        self.preparationStatus = preparationStatus
        self.startupStatus = startupStatus
        self.lastStartupMilestone = lastStartupMilestone
        self.lastStartupMilestoneAt = lastStartupMilestoneAt
        self.reachedStartupMilestones = reachedStartupMilestones
        self.rendererReadyAt = rendererReadyAt
        self.firstFramePresentedAt = firstFramePresentedAt
        self.processAlive = processAlive
        self.stalledBeforeFirstFrame = stalledBeforeFirstFrame
        self.stallMessage = stallMessage
    }
}

@MainActor
public final class RGSSLaunchSession: ObservableObject, Identifiable {
    typealias PrepareOperation = @Sendable (LaunchRequest) async throws -> PreparedRGSSLaunch
    typealias ProcessStartStrategy = @MainActor (RGSSLaunchSession, PreparedRGSSLaunch) throws -> Int32
    typealias ControlWriteStrategy = @MainActor (
        RuntimeControlMessage,
        Data
    ) throws -> Void

    private enum LifecycleStage {
        case notPrepared
        case preparing
        case prepared
        case starting
        case started
        case stopping
        case finished
    }

    struct RuntimeStreamChunk: Sendable {
        let data: Data
        let source: String
        let severity: RuntimeDiagnostics.Severity
    }

    nonisolated public let id: UUID
    nonisolated public let request: LaunchRequest
    public let launchID: UUID

    @Published public private(set) var prepared: PreparedRGSSLaunch?
    @Published public private(set) var state: RGSSLaunchState = .idle
    @Published public private(set) var diagnostics: [RuntimeDiagnostics] = []
    @Published public private(set) var logSummary = RGSSLaunchLogSummary()
    @Published public private(set) var shutdownProgress = RGSSShutdownProgress()
    @Published public private(set) var lastControlEvent: RuntimeControlMessage?
    @Published public private(set) var requestedRuntimeTimeScale: GameTimeScale = .normal
    @Published public private(set) var effectiveRuntimeTimeScale: GameTimeScale = .normal
    @Published public private(set) var isRuntimeTimeScaleCommandPending = false
    @Published public private(set) var runtimeTimeScaleRejectionReason: String?
    @Published public private(set) var turboPreferences: TurboPreferences = .default
    @Published public private(set) var turboCertificationPolicy: TurboCertificationPolicy?
    @Published public private(set) var isExperimentalTurboAdmission = false
    @Published public private(set) var universalTurboAdmission:
        MacUniversalTurboAdmission?
    @Published public private(set)
        var isPreparingUniversalTurboAdmission = false
    @Published public private(set) var universalTurboStatusMessage =
        "Habilítalo para esta sesión después de leer el aviso y crear una copia verificada."
    @Published public private(set) var turboCertificationBlockReason =
        "No certificado para esta versión del juego y del helper."
    /// The engine reported the game paused (pause menu, F1, ⌘P, Start+Select
    /// or the settings window) and has not resumed it yet.
    @Published public private(set) var isRuntimePaused = false
    /// The player switched "Avance rápido" on (a click, ⌘→, R2 or the pause
    /// menu). It survives pauses and focus changes: the game runs fast again
    /// as soon as it runs in front.
    @Published public private(set) var isFastForwardOn = false
    /// Why the game stopped by itself, for the player.
    @Published public private(set) var problem: GameProblemExplanation?
    /// The error did not touch the saved games: they are the ones this session
    /// opened with. False when there are none or that is not known.
    @Published public private(set) var isSavedGameIntact = false
    /// Something the player should read about fast-forward or screenshots.
    @Published public private(set) var playerNotice: String?
    /// `RPGMR_HELPER_CAPABILITY` markers found in the running helper.
    @Published public private(set) var helperCapabilities: Set<String> = []
    /// ×2, ×3 or ×4, chosen by the player.
    public var fastForwardSpeed: GameTimeScale = .x200 {
        didSet { if fastForwardSpeed != oldValue { reconcileFastForward() } }
    }
    /// How R2 (or the button assigned to fast-forward) behaves.
    public var fastForwardControllerMode: TurboInteractionMode = .toggle
    /// "host" or "host:port" while the game waits for the player to allow its
    /// first connection; nil otherwise.
    @Published public private(set) var pendingNetworkConsentDestination: String?
    /// Set when the game stopped on a Ruby syntax error before its first frame
    /// and FGplay saved the other Ruby for its next launch; the library
    /// relaunches it once.
    @Published public private(set) var rubyRetryMessage: String?

    private let internetPermissions = GameInternetPermissionStore()

    private let prepareOperation: PrepareOperation
    private let processStartStrategy: ProcessStartStrategy
    private let controlWriteStrategy: ControlWriteStrategy?
    private let diagnosticsStore: DiagnosticsStore
    private let maxVisibleDiagnostics = 300
    // Runtime diagnostics back the live HUD and settings centre. Keep their
    // observable snapshot responsive while still coalescing noisy telemetry.
    private let publishDebounceNanoseconds: UInt64 = 100_000_000
    private let flushDebounceNanoseconds: UInt64 = 1_000_000_000
    private let startupWatchdogNanoseconds: UInt64
    /// Idle deadline once the helper has proved that its native control path
    /// is ready. Cold helper startup is deliberately excluded: Turbo remains
    /// unavailable while waiting, but a large game is not permanently revoked
    /// before mkxp-z has had an opportunity to read the queued challenge.
    private let runtimeConfigAttestationIdleTimeoutNanoseconds: UInt64
    /// A universal admission may only snapshot saves after mkxp-z has emitted
    /// both a paused=true state and an ACK correlated to the exact pause
    /// command. This deadline bounds that proof and fails closed.
    private let runtimePauseConfirmationTimeoutNanoseconds: UInt64
    // Leave enough of the ten-second contract for EOF, descendant checks and
    // the final diagnostics flush. These phase budgets total 7.5 seconds.
    private let cooperativeStopNanoseconds: UInt64 = 5_000_000_000
    private let applicationStopNanoseconds: UInt64 = 500_000_000
    private let termStopNanoseconds: UInt64 = 1_500_000_000
    private let killStopNanoseconds: UInt64 = 500_000_000
    private let streamEOFAwaitNanoseconds: UInt64 = 300_000_000
    private let flushBatchSize = 64
    private static let maximumStreamDataRemainderBytes = 64 * 1024
    private var liveDiagnosticsBuffer: [RuntimeDiagnostics] = []
    private var pendingFlushDiagnostics: [RuntimeDiagnostics] = []
    private var openFlushDiagnostic: RuntimeDiagnostics?
    private var topMessageCounts: [String: RuntimeDiagnosticsSummary.TopMessage] = [:]
    private var suppressedRuntimeWarningCounts: [String: Int] = [:]
    private var scriptBreadcrumbCount = 0
    private var snapshotPublishTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    private var startupWatchdogTask: Task<Void, Never>?
    private var prepareTask: Task<PreparedRGSSLaunch, Error>?
    private var stopTask: Task<Void, Never>?
    private var internalPrepared: PreparedRGSSLaunch?
    private var internalState: RGSSLaunchState = .idle
    private var internalLogSummary = RGSSLaunchLogSummary()
    private var lifecycleStage: LifecycleStage = .notPrepared
    private var currentProcessIdentifier: Int32?
    /// The game process, while it runs: the Mac app lays its menus over
    /// that process's window.
    public var runtimeProcessIdentifier: Int32? { currentProcessIdentifier }
    private var streamDataRemainders: [String: Data] = [:]
    private var streamEOFSourceNames: Set<String> = []
    private var runtimeStreamContinuation: AsyncStream<RuntimeStreamChunk>.Continuation?
    private var runtimeStreamConsumerTask: Task<Void, Never>?
    private var lastTelemetrySequence: UInt64?
    private var telemetryEndObserved = false
    /// A Ruby exception can make mkxp-z stop cleanly with process status 0.
    /// Keep that semantic failure separate from noisy/non-fatal diagnostics so
    /// the launcher never reports a crashed game as a successful session.
    private var fatalRuntimeScriptFailure: String?
    /// The same failure as the engine words it for a person: script, line and
    /// error.
    private(set) var fatalEngineError: String?
    static let fatalEngineErrorPrefix = "RGSS fatal error:"
    private var savedGamesAtLaunch: SavedGameFiles?
    private var nextControlSequence: UInt64 = 1
    private var lastControlEventSequence: UInt64?
    private var pendingTimeScaleCommandSequence: UInt64?
    private var pendingTimeScaleCommandScale: GameTimeScale?
    private var pendingTimeScaleAppliedGeneration: UInt64?
    private var pendingTimeScaleRuntimeConfigAttestationGeneration: UInt64?
    private var pendingTimeScaleRequiresRuntimeConfigAttestation = false
    private var timeScaleCommandWatchdogTask: Task<Void, Never>?
    private let timeScaleCommandTimeoutNanoseconds: UInt64
    /// Set once this helper has been sent a factor other than ×1. Until then
    /// it still runs the ×1 clock it starts with, so an unconfirmed x1 reset
    /// cannot be hiding a turbo state: its deadline only reports it. A later
    /// x1 command confirmed by state + ACK, with no old turbo preflight still
    /// in flight, puts the helper back on that clock and clears it again.
    private var helperMayHaveLeftNormalTimeScale = false
    /// Set once the host rejected this helper's time-scale readback. Its later
    /// x1 confirmations no longer prove it is back on ×1, so every reset keeps
    /// the fail-closed deadline for the rest of the session.
    private var helperTimeScaleReadbackWasRejected = false
    /// Only names the lenient case in diagnostics.
    private var helperTimeScaleReturnedToNormal = false
    private struct PendingRuntimeConfigAttestation {
        let commandSequence: UInt64
        let challenge: String
        let purpose: String
        let expectedFingerprint: String?
    }
    /// A successful x1 command may supersede a turbo request while the helper's
    /// preflight records are already in flight. Keep the exact old challenge
    /// correlated until those ordered records have been validated. This is not
    /// an approval: the old turbo state/ACK remain stale, and any changed,
    /// malformed or differently-correlated attestation still revokes trust.
    private struct SupersededRuntimeConfigPreflight {
        let preflightCommandSequence: UInt64
        let challenge: String
        var resetCommandSequence: UInt64
        var resetAcknowledged: Bool
    }
    private struct RuntimeConfigAttestationAssembly {
        let generation: UInt64
        let purpose: String
        let commandSequence: UInt64
        let challenge: String
        let byteCount: Int
        let chunkCount: Int
        let algorithm: String
        let fingerprint: String
        let sealed: Bool
        var nextChunkIndex: Int
        var data: Data
    }
    private struct ValidatedRuntimeConfigAttestation {
        let generation: UInt64
        let fingerprint: String
        let certificationFingerprint: String
        let canonicalJSON: Data
    }
    private static let runtimeConfigAttestationSchemaVersion = 1
    private static let runtimeConfigAttestationAlgorithm =
        "rpgmr-native-runtime-config-v1"
    private static let runtimeConfigAttestationChunkBytes = 180
    private static let maximumRuntimeConfigAttestationBytes = 64 * 1024
    private var pendingRuntimeConfigAttestation:
        PendingRuntimeConfigAttestation?
    private var supersededRuntimeConfigPreflight:
        SupersededRuntimeConfigPreflight?
    private var runtimeConfigAttestationAssembly:
        RuntimeConfigAttestationAssembly?
    private var validatedRuntimeConfigAttestation:
        ValidatedRuntimeConfigAttestation?
    private var lastRuntimeConfigAttestationGeneration: UInt64?
    private var runtimeConfigAttestationRevoked = false
    private var runtimeConfigAttestationWatchdogTask: Task<Void, Never>?
    private var currentControllerProfile: ControllerProfile?
    private var hostControllerValues: [String: Double] = [:]
    private var activeHostControllerActions: Set<HostControlAction> = []
    private var turboWasActivatedByHostController = false
    private var turboActivationGeneration: UInt64 = 0
    private var isFastForwardHeld = false
    /// Fast-forward sent the speed the engine is on (or going to), so it is
    /// the one to bring it back to ×1. Other controls keep their own speeds.
    private var fastForwardOwnsTimeScale = false
    private var fastForwardActivationTask: Task<Void, Never>?
    private var fastForwardFailedAttempts = 0
    private var runtimeFocusObserver: NSObjectProtocol?
    private var pendingFrameCaptures: [UInt64: CheckedContinuation<RuntimeFrameCapture, Error>] = [:]
    private struct PendingRuntimePauseConfirmation {
        let commandSequence: UInt64
        var observedPausedState = false
        var observedAcknowledgement = false
    }
    private var pendingRuntimePauseConfirmation:
        PendingRuntimePauseConfirmation?
    private var runtimePauseConfirmationFailureReason: String?
    private var runtimePausedForSettings = false
    private var resumeRequestedAfterUniversalAdmission = false
#if os(macOS)
    private var process: Process?
    private var outputPipe: Pipe?
    private var errorPipe: Pipe?
    private var inputPipe: Pipe?
    private var processGroupIdentifier: pid_t?
    private var terminationFinalizationTask: Task<Void, Never>?
    private var activationTasks: [Task<Void, Never>] = []
    private var postCloseCPUProbeTask: Task<Void, Never>?
    private var saveChangeMonitor: SaveChangeMonitor?
    private var automaticBackupTask: Task<Void, Never>?
    private var saveChangeGeneration = 0
    private var lastObservedSaveSignature: String?
    private var lastBackedUpSaveSignature: String?
    private var lastAutomaticBackupDate: Date?
    private var terminationRequestedAt: Date?
    private var terminationForcedKillPIDs: Set<pid_t> = []
    private var terminationEscalatedPIDs: Set<pid_t> = []
#endif

    public init(
        request: LaunchRequest,
        runtimeSession: RGSSRuntimeSession = RGSSRuntimeSession(),
        diagnosticsStore: DiagnosticsStore = DiagnosticsStore()
    ) {
        let launchID = UUID()
        self.id = launchID
        self.request = request
        self.launchID = launchID
        self.diagnosticsStore = diagnosticsStore
        self.prepareOperation = { request in
            let preflight =
                try await runtimeSession
                    .prepareExperimentalTurboPreflight(for: request)
            return try await runtimeSession.prepareLaunch(
                for: request,
                processEnvironment:
                    ProcessInfo.processInfo.environment,
                experimentalTurboPreflight: preflight
            )
        }
        self.processStartStrategy = Self.defaultProcessStartStrategy
        self.controlWriteStrategy = nil
        self.startupWatchdogNanoseconds = 8_000_000_000
        self.runtimeConfigAttestationIdleTimeoutNanoseconds =
            3_000_000_000
        self.runtimePauseConfirmationTimeoutNanoseconds =
            1_500_000_000
        self.timeScaleCommandTimeoutNanoseconds = 1_000_000_000
    }

    init(
        request: LaunchRequest,
        prepareOperation: @escaping PrepareOperation,
        processStartStrategy: ProcessStartStrategy? = nil,
        controlWriteStrategy: ControlWriteStrategy? = nil,
        startupWatchdogNanoseconds: UInt64 = 8_000_000_000,
        runtimeConfigAttestationIdleTimeoutNanoseconds: UInt64 =
            3_000_000_000,
        runtimePauseConfirmationTimeoutNanoseconds: UInt64 =
            1_500_000_000,
        timeScaleCommandTimeoutNanoseconds: UInt64 = 1_000_000_000,
        diagnosticsStore: DiagnosticsStore = DiagnosticsStore()
    ) {
        let launchID = UUID()
        self.id = launchID
        self.request = request
        self.launchID = launchID
        self.diagnosticsStore = diagnosticsStore
        self.prepareOperation = prepareOperation
        self.processStartStrategy = processStartStrategy ?? Self.defaultProcessStartStrategy
        self.controlWriteStrategy = controlWriteStrategy
        self.startupWatchdogNanoseconds = startupWatchdogNanoseconds
        self.runtimeConfigAttestationIdleTimeoutNanoseconds =
            runtimeConfigAttestationIdleTimeoutNanoseconds
        self.runtimePauseConfirmationTimeoutNanoseconds =
            runtimePauseConfirmationTimeoutNanoseconds
        self.timeScaleCommandTimeoutNanoseconds =
            timeScaleCommandTimeoutNanoseconds
    }

    public var isSessionActive: Bool {
        switch lifecycleStage {
        case .notPrepared, .finished:
            return false
        case .preparing, .prepared, .starting, .started, .stopping:
            return true
        }
    }

    public func launch() async {
        do {
            _ = try await prepareIfNeeded()
        } catch {
            return
        }
        await startIfNeeded()
    }

    @discardableResult
    public func prepareIfNeeded() async throws -> PreparedRGSSLaunch {
#if os(macOS)
        if let prepared = internalPrepared {
            return prepared
        }

        if case .failed(let message) = internalState {
            throw Self.makeError(message)
        }

        internalLogSummary.preparationStatus = .preparing
        appendDiagnostic(
            phase: .preparingLaunch,
            severity: .info,
            message: "Preparando la sesion de \(request.gameTitle) antes de presentar la sheet.",
            source: "launch_orchestration"
        )
        lifecycleStage = .preparing

        let task: Task<PreparedRGSSLaunch, Error>
        if let prepareTask {
            task = prepareTask
        } else {
            let prepareOperation = self.prepareOperation
            let request = self.request
            task = Task {
                try await prepareOperation(request)
            }
            prepareTask = task
        }

        do {
            let prepared = try await task.value
            prepareTask = nil
            guard lifecycleStage != .stopping, lifecycleStage != .finished else {
                throw CancellationError()
            }
            return finalizePreparationIfNeeded(with: prepared)
        } catch {
            prepareTask = nil
            if lifecycleStage == .stopping || lifecycleStage == .finished {
                throw error
            }
            lifecycleStage = .finished
            internalLogSummary.preparationStatus = .failed
            internalLogSummary.startupStatus = .failed
            internalLogSummary.processAlive = false
            transitionState(
                to: .failed(message: error.localizedDescription),
                phase: .preparingLaunch,
                severity: .error,
                message: "La preparacion del runtime ha fallado: \(error.localizedDescription).",
                publishImmediately: true
            )
            publishSessionSnapshot()
            throw error
        }
#else
        let error = Self.makeError("El runner RGSS nativo todavia no esta integrado para iOS.")
        lifecycleStage = .finished
        internalLogSummary.preparationStatus = .failed
        internalLogSummary.startupStatus = .failed
        transitionState(
            to: .failed(message: error.localizedDescription),
            phase: .runtime,
            severity: .error,
            message: error.localizedDescription,
            publishImmediately: true
        )
        throw error
#endif
    }

    public func startIfNeeded() async {
#if os(macOS)
        if case .failed = internalState {
            return
        }
        switch lifecycleStage {
        case .starting, .started, .stopping, .finished:
            return
        case .notPrepared, .preparing, .prepared:
            break
        }

        let prepared: PreparedRGSSLaunch
        do {
            prepared = try await prepareIfNeeded()
        } catch {
            return
        }

        switch lifecycleStage {
        case .starting, .started, .stopping, .finished:
            return
        case .notPrepared, .preparing, .prepared:
            break
        }

        lifecycleStage = .starting
        internalLogSummary.startupStatus = .starting
        transitionState(
            to: .launching,
            phase: .runtime,
            severity: .info,
            message: "La sesion ha entrado en arranque del helper.",
            publishImmediately: true
        )
        appendDiagnostic(
            phase: .runtime,
            severity: .info,
            message: "Arrancando helper mkxp-z despues de presentar la sheet.",
            source: "launch_orchestration"
        )

        savedGamesAtLaunch = SavedGameFiles(in: request.saveLocation.url)
        do {
            let pid = try processStartStrategy(self, prepared)
            currentProcessIdentifier = pid
            lifecycleStage = .started
            internalLogSummary.processAlive = true
            internalLogSummary.startupStatus = .starting
            transitionState(
                to: .running(pid: pid),
                phase: .runtime,
                severity: .info,
                message: "El helper esta vivo con PID \(pid).",
                publishImmediately: true
            )
            appendDiagnostic(
                phase: .runtime,
                severity: .info,
                message: "mkxp-z lanzado con PID \(pid) usando \(prepared.selectedRunnerVariant.rawValue).",
                source: "launch_orchestration"
            )
            if prepared.environment[
                "RPGMR_CONTENT_LEASE_SEALED"
            ] == "1" {
                requestStartupRuntimeConfigAttestation()
            }
            beginPlayerControls()
            do {
                let settingsStore = try GameExperienceSettingsStore()
                let experience = try await settingsStore.effectiveExperience(for: request.gameID)
                let controllerProfile = try await settingsStore.loadControllerProfile(for: request.gameID)
                applyExperience(experience)
                applyControllerProfile(
                    controllerProfile.baseBindings.isEmpty
                        ? .default(for: request.engine)
                        : controllerProfile
                )
            } catch {
                appendDiagnostic(
                    phase: .runtime,
                    severity: .warning,
                    message: "initial_experience_apply_failed error=\(error.localizedDescription)",
                    source: "runtime_control"
                )
            }
            Task { @MainActor [weak self] in
                await self?.refreshTurboCertification()
            }
            beginSaveChangeMonitoring()
            publishSessionSnapshot()
        } catch {
            lifecycleStage = .finished
            internalLogSummary.processAlive = false
            internalLogSummary.startupStatus = .failed
            transitionState(
                to: .failed(message: error.localizedDescription),
                phase: .runtime,
                severity: .error,
                message: "El arranque del helper ha fallado: \(error.localizedDescription).",
                publishImmediately: true
            )
            publishSessionSnapshot()
        }
#else
        let error = "El runner RGSS nativo todavia no esta integrado para iOS."
        lifecycleStage = .finished
        internalLogSummary.preparationStatus = .failed
        internalLogSummary.startupStatus = .failed
        transitionState(
            to: .failed(message: error),
            phase: .runtime,
            severity: .error,
            message: error,
            publishImmediately: true
        )
#endif
    }

    /// Stops the helper and all session-owned work. Concurrent calls share the
    /// same operation, making shutdown safe to request from several UI paths.
    public func stop(reason: RGSSStopReason) async {
        if let stopTask {
            await stopTask.value
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performStop(reason: reason)
        }
        stopTask = task
        await task.value
    }

    /// Compatibility wrapper for callers that cannot yet await shutdown.
    public func terminate() {
        Task { @MainActor [weak self] in
            await self?.stop(reason: .userClosedGame)
        }
    }

    /// As on iOS (GameLaunchFailureClassifier): a game FGplay prepared by
    /// itself that stopped on a Ruby dialect error before its first frame is
    /// switched to the other Ruby for the next launch, once.
    @discardableResult
    private func recordRubyRetryAdvice() -> Bool {
        guard rubyRetryMessage == nil,
              let failure = fatalRuntimeScriptFailure,
              internalLogSummary.firstFramePresentedAt == nil,
              request.runtimeSelectionMode == .automatic,
              request.recommendedRubyVersion == nil,
              let environment = internalPrepared?.environment,
              environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] == nil,
              environment["MKXPZ_DETECTED_BUNDLED_RUBY"] == nil
        else { return false }
        let adjustments = GameLaunchAdjustmentStore.adjustments(for: request.gameID)
        // The profile says whether the game's Game.exe brings its own Ruby.
        let plan = GameLaunchPlan(
            recipe: GameRuntimeRecipe(genericXP: request.runtimeProfile.rubyVersion),
            autoProfile: (try? EngineDetector.detectGame(at: request.resolvedRootURL))
                .map { GameAutoProfiler.profile($0) },
            adjustments: adjustments
        )
        if let undone = GameLaunchFailureClassifier.adjustmentsBackOnOwnRuby(
            after: failure, plan: plan, reachedFirstFrame: false) {
            GameLaunchAdjustmentStore.setAdjustments(undone, for: request.gameID)
            return false
        }
        // reachedFirstFrame: true keeps only the dialect rule; an error FGplay
        // cannot explain does not change the game's Ruby by itself.
        guard let advice = GameLaunchFailureClassifier.advice(
                  for: failure,
                  plan: plan,
                  reachedFirstFrame: true
              ),
              advice.next.contains(.switchRuby),
              !adjustments.contains(.switchRuby)
        else { return false }
        GameLaunchAdjustmentStore.setAdjustments(adjustments.union(.switchRuby), for: request.gameID)
        rubyRetryMessage = advice.message
        appendDiagnostic(
            phase: .runtime,
            severity: .info,
            message: "ruby_retry_scheduled next=\(MKXPRunnerVariant(rubyVersion: plan.rubyVersion == .ruby18 ? .ruby30 : .ruby18).rawValue)",
            source: "ruby_retry",
            publishImmediately: true
        )
        return true
    }

    /// The player's answer to the game's first connection: remembered for the
    /// game (Ajustes del juego → Internet) and sent to the waiting helper.
    public func answerNetworkConsent(allowed: Bool) {
        guard pendingNetworkConsentDestination != nil else { return }
        pendingNetworkConsentDestination = nil
        internetPermissions.setPermission(allowed ? .allowed : .denied, for: request.gameID)
        sendControlSequence(.answerNetworkConsent, payload: ["allowed": .bool(allowed)])
        startStartupWatchdogIfNeeded()
    }

    private func requestNetworkConsent(destination: String) {
        // A decision taken in the game's settings while it was running
        // answers at once.
        if let decided = internetPermissions.permission(for: request.gameID) {
            sendControlSequence(.answerNetworkConsent, payload: ["allowed": .bool(decided == .allowed)])
            return
        }
        pendingNetworkConsentDestination = destination
        // The game waits for the player now, however long they take to answer.
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
        stopLaunchActivations()
        NotificationCenter.default.post(name: .rgssNetworkConsentRequested, object: self)
    }

    /// The launch puts the game in front again for its first seconds. Once
    /// the game asks for FGplay's menu or question over it, those late
    /// activations would cover that menu or question.
    private func stopLaunchActivations() {
        activationTasks.forEach { $0.cancel() }
        activationTasks.removeAll()
    }

    @discardableResult
    public func sendControl(
        _ type: RuntimeControlMessageType,
        payload: [String: RuntimeControlJSONValue] = [:]
    ) -> Bool {
        sendControlSequence(type, payload: payload) != nil
    }

    @discardableResult
    private func sendControlSequence(
        _ type: RuntimeControlMessageType,
        payload: [String: RuntimeControlJSONValue] = [:]
    ) -> UInt64? {
#if os(macOS)
        let message = RuntimeControlMessage(
            sequence: nextControlSequence,
            gameID: request.gameID,
            type: type,
            payload: payload
        )
        do {
            let data = try RuntimeControlCodec.encodeLine(message)
            if let controlWriteStrategy {
                try controlWriteStrategy(message, data)
            } else {
                guard let inputPipe,
                      process?.isRunning == true
                else {
                    return nil
                }
                try inputPipe.fileHandleForWriting.write(contentsOf: data)
            }
            nextControlSequence += 1
            appendDiagnostic(
                phase: .runtime,
                severity: .info,
                message: "control_sent type=\(type.rawValue) sequence=\(message.sequence)",
                source: "runtime_control"
            )
            return message.sequence
        } catch {
            appendDiagnostic(
                phase: .runtime,
                severity: .error,
                message: "control_send_failed type=\(type.rawValue) error=\(error.localizedDescription)",
                source: "runtime_control"
            )
            return nil
        }
#else
        return nil
#endif
    }

    private static func makeRuntimeConfigAttestationChallenge() -> String? {
#if os(macOS)
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(
            kSecRandomDefault,
            bytes.count,
            &bytes
        ) == errSecSuccess else {
            return nil
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
#else
        return nil
#endif
    }

    @discardableResult
    private func requestStartupRuntimeConfigAttestation() -> Bool {
        guard !runtimeConfigAttestationRevoked,
              pendingRuntimeConfigAttestation == nil,
              let challenge =
                Self.makeRuntimeConfigAttestationChallenge(),
              let sequence = sendControlSequence(
                .requestDiagnostics,
                payload: [
                    "runtimeConfigAttestationChallenge":
                        .string(challenge),
                    "runtimeConfigAttestationPurpose":
                        .string("startup")
                ]
              )
        else {
            revokeNativeRuntimeConfigAttestation(
                reason: "runtime_config_attestation_startup_unavailable"
            )
            return false
        }
        pendingRuntimeConfigAttestation =
            PendingRuntimeConfigAttestation(
                commandSequence: sequence,
                challenge: challenge,
                purpose: "startup",
                expectedFingerprint: nil
            )
        return true
    }

    /// Ordinary launches do not materialize a certified content lease. The
    /// universal lane still establishes an exact native baseline before its
    /// backup can grant admission, then every non-normal request must complete
    /// a fresh correlated preflight against that baseline.
    private func ensureUniversalRuntimeConfigAttestation()
        async throws -> String {
        if let validatedRuntimeConfigAttestation,
           !runtimeConfigAttestationRevoked {
            return validatedRuntimeConfigAttestation.fingerprint
        }
        guard !runtimeConfigAttestationRevoked else {
            throw NSError(
                domain: "RGSSLaunchSession.UniversalTurbo",
                code: 5,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "La atestación nativa de configuración ya fue revocada."
                ]
            )
        }
        if pendingRuntimeConfigAttestation == nil {
            guard requestStartupRuntimeConfigAttestation() else {
                throw NSError(
                    domain: "RGSSLaunchSession.UniversalTurbo",
                    code: 6,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "El helper no ha aceptado el desafío nativo inicial."
                    ]
                )
            }
        }
        guard pendingRuntimeConfigAttestation?.purpose == "startup" else {
            throw NSError(
                domain: "RGSSLaunchSession.UniversalTurbo",
                code: 7,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Existe otra atestación nativa en curso."
                ]
            )
        }

        // The runtime is already past first frame at this point, so unlike the
        // cold-start Certified/EXP challenge it is safe to arm immediately.
        armPendingStartupRuntimeConfigAttestationWatchdogIfReady()
        let pollNanoseconds: UInt64 = 25_000_000
        let maximumWaitNanoseconds = min(
            runtimeConfigAttestationIdleTimeoutNanoseconds,
            10_000_000_000
        ) + 500_000_000
        var elapsedNanoseconds: UInt64 = 0
        while elapsedNanoseconds <= maximumWaitNanoseconds {
            if let validatedRuntimeConfigAttestation,
               !runtimeConfigAttestationRevoked {
                return validatedRuntimeConfigAttestation.fingerprint
            }
            if runtimeConfigAttestationRevoked ||
                pendingRuntimeConfigAttestation == nil {
                break
            }
            try await Task.sleep(nanoseconds: pollNanoseconds)
            elapsedNanoseconds += pollNanoseconds
        }
        if !runtimeConfigAttestationRevoked {
            revokeNativeRuntimeConfigAttestation(
                reason: "runtime_config_attestation_startup_timeout"
            )
        }
        throw NSError(
            domain: "RGSSLaunchSession.UniversalTurbo",
            code: 8,
            userInfo: [
                NSLocalizedDescriptionKey:
                    "El helper no ha confirmado a tiempo su configuración efectiva."
            ]
        )
    }

    public func pauseRuntimeForSettings() {
        deactivateHostTimeScale()
        guard !runtimePausedForSettings,
              pendingRuntimePauseConfirmation == nil
        else {
            return
        }
        runtimePauseConfirmationFailureReason = nil
        guard let sequence = sendControlSequence(.pause) else {
            runtimePauseConfirmationFailureReason =
                "runtime_pause_control_unavailable"
            return
        }
        pendingRuntimePauseConfirmation =
            PendingRuntimePauseConfirmation(
                commandSequence: sequence
            )
    }

    public func resumeRuntimeAfterSettings() {
        if isPreparingUniversalTurboAdmission {
            resumeRequestedAfterUniversalAdmission = true
            invalidateRuntimePauseConfirmation(
                reason: "runtime_pause_cancelled_by_resume"
            )
            return
        }
        guard runtimePausedForSettings ||
                pendingRuntimePauseConfirmation != nil
        else {
            return
        }
        sendRuntimeResumeAndInvalidatePause(
            reason: "runtime_resume_requested"
        )
        resumeRequestedAfterUniversalAdmission = false
    }

    /// Waits for two independently emitted native facts tied to the exact
    /// pause command: paused=true state and the pause ACK. A state from an
    /// earlier command cannot satisfy this gate because mkxp-z includes the
    /// originating commandSequence in every host-driven pause state.
    @discardableResult
    func confirmRuntimePausedForUniversalTurboAdmission() async -> Bool {
        pauseRuntimeForSettings()
        if runtimePausedForSettings {
            return true
        }
        guard let commandSequence =
                pendingRuntimePauseConfirmation?.commandSequence
        else {
            return false
        }

        let pollNanoseconds = max(
            1_000_000,
            min(
                25_000_000,
                runtimePauseConfirmationTimeoutNanoseconds / 20
            )
        )
        var elapsedNanoseconds: UInt64 = 0
        while elapsedNanoseconds <
                runtimePauseConfirmationTimeoutNanoseconds {
            if Task.isCancelled {
                failRuntimePauseConfirmation(
                    commandSequence: commandSequence,
                    reason: "runtime_pause_confirmation_cancelled",
                    requestResume: true
                )
                return false
            }
            if runtimePausedForSettings {
                return true
            }
            guard pendingRuntimePauseConfirmation?
                    .commandSequence == commandSequence
            else {
                return false
            }
            do {
                try await Task.sleep(nanoseconds: pollNanoseconds)
            } catch {
                failRuntimePauseConfirmation(
                    commandSequence: commandSequence,
                    reason: "runtime_pause_confirmation_cancelled",
                    requestResume: true
                )
                return false
            }
            elapsedNanoseconds += pollNanoseconds
        }

        failRuntimePauseConfirmation(
            commandSequence: commandSequence,
            reason: "runtime_pause_confirmation_timeout",
            requestResume: true
        )
        return false
    }

    private func consumeRuntimePauseEvent(
        _ message: RuntimeControlMessage
    ) {
        switch message.type {
        case .state:
            guard let pausedValue = message.payload["paused"] else {
                return
            }
            guard case let .bool(paused) = pausedValue else {
                return
            }
            isRuntimePaused = paused
            if !paused {
                invalidateRuntimePauseConfirmation(
                    reason: "runtime_reported_resumed"
                )
                return
            }
            guard let commandSequence = Self.exactUInt64(
                    message.payload["commandSequence"]
                  ),
                  var pending = pendingRuntimePauseConfirmation,
                  commandSequence == pending.commandSequence
            else {
                // Unsolicited settings states use commandSequence 0, while
                // delayed states from superseded commands carry their old
                // sequence. Neither may grant universal admission.
                return
            }
            pending.observedPausedState = true
            pendingRuntimePauseConfirmation = pending
            completeRuntimePauseConfirmationIfReady()

        case .acknowledged:
            guard message.payload["command"] ==
                    .string(
                        RuntimeControlMessageType.pause.rawValue
                    ),
                  let commandSequence = Self.exactUInt64(
                    message.payload["commandSequence"]
                  ),
                  var pending = pendingRuntimePauseConfirmation,
                  commandSequence == pending.commandSequence
            else {
                return
            }
            pending.observedAcknowledgement = true
            pendingRuntimePauseConfirmation = pending
            completeRuntimePauseConfirmationIfReady()

        case .error:
            guard message.payload["command"] ==
                    .string(
                        RuntimeControlMessageType.pause.rawValue
                    ),
                  let commandSequence = Self.exactUInt64(
                    message.payload["commandSequence"]
                  ),
                  pendingRuntimePauseConfirmation?
                    .commandSequence == commandSequence
            else {
                return
            }
            failRuntimePauseConfirmation(
                commandSequence: commandSequence,
                reason: "runtime_pause_rejected",
                requestResume: true
            )

        default:
            break
        }
    }

    private func completeRuntimePauseConfirmationIfReady() {
        guard let pending = pendingRuntimePauseConfirmation,
              pending.observedPausedState,
              pending.observedAcknowledgement
        else {
            return
        }
        pendingRuntimePauseConfirmation = nil
        runtimePauseConfirmationFailureReason = nil
        runtimePausedForSettings = true
        appendDiagnostic(
            phase: .runtime,
            severity: .info,
            message:
                "runtime_pause_confirmed command_sequence=\(pending.commandSequence) state=paused ack=1",
            source: "runtime_control",
            publishImmediately: true
        )
    }

    private func failRuntimePauseConfirmation(
        commandSequence: UInt64,
        reason: String,
        requestResume: Bool
    ) {
        guard pendingRuntimePauseConfirmation?
                .commandSequence == commandSequence
        else {
            return
        }
        pendingRuntimePauseConfirmation = nil
        runtimePausedForSettings = false
        runtimePauseConfirmationFailureReason = reason
        appendDiagnostic(
            phase: .runtime,
            severity: .error,
            message:
                "runtime_pause_confirmation_failed command_sequence=\(commandSequence) reason=\(reason)",
            source: "runtime_control",
            publishImmediately: true
        )
        if requestResume {
            _ = sendControl(.resume)
        }
    }

    private func invalidateRuntimePauseConfirmation(reason: String) {
        guard pendingRuntimePauseConfirmation != nil ||
                runtimePausedForSettings
        else {
            return
        }
        pendingRuntimePauseConfirmation = nil
        runtimePausedForSettings = false
        runtimePauseConfirmationFailureReason = reason
    }

    private func sendRuntimeResumeAndInvalidatePause(reason: String) {
        _ = sendControl(.resume)
        invalidateRuntimePauseConfirmation(reason: reason)
    }

    private func resetRuntimePauseTracking(reason: String? = nil) {
        pendingRuntimePauseConfirmation = nil
        runtimePausedForSettings = false
        runtimePauseConfirmationFailureReason = reason
        resumeRequestedAfterUniversalAdmission = false
    }

    /// Applies one of the exact certified runtime clock factors.
    ///
    /// The request remains pending until mkxp-z returns its requested/effective
    /// milliscales. A missing helper or rejected command fails closed without
    /// advertising a turbo state that the runtime did not acknowledge.
    @discardableResult
    private func applyTimeScale(_ timeScale: GameTimeScale) -> Bool {
        if timeScale == .normal,
           isRuntimeTimeScaleCommandPending,
           pendingTimeScaleCommandSequence != nil,
           pendingTimeScaleCommandScale == .normal {
            // Releasing the same control through more than one host path must
            // not replace the already-correlated reset or restart its timeout.
            requestedRuntimeTimeScale = .normal
            return true
        }
        cancelTimeScaleCommandWatchdog()
        pendingTimeScaleRuntimeConfigAttestationGeneration = nil
        pendingTimeScaleRequiresRuntimeConfigAttestation = false
        let supersededPreflightCandidate =
            timeScale == .normal
                ? normalResetSupersessionCandidate()
                : nil
        requestedRuntimeTimeScale = timeScale
        runtimeTimeScaleRejectionReason = nil
        var payload: [String: RuntimeControlJSONValue] = [
            "milliscale": .number(Double(timeScale.rawValue))
        ]
        var attestationChallenge: String?
        var attestationFingerprint: String?
        // Every factor other than ×1 carries a fresh native attestation,
        // whichever control asked for it.
        let requiresRuntimeConfigAttestation = timeScale != .normal
        if requiresRuntimeConfigAttestation {
            guard !runtimeConfigAttestationRevoked,
                  pendingRuntimeConfigAttestation == nil,
                  runtimeConfigAttestationAssembly == nil,
                  let validatedRuntimeConfigAttestation,
                  let challenge =
                    Self.makeRuntimeConfigAttestationChallenge()
            else {
                requestedRuntimeTimeScale = effectiveRuntimeTimeScale
                runtimeTimeScaleRejectionReason =
                    "runtime_config_attestation_unavailable"
                return false
            }
            attestationChallenge = challenge
            attestationFingerprint =
                validatedRuntimeConfigAttestation.fingerprint
            payload["runtimeConfigAttestationChallenge"] =
                .string(challenge)
            payload["runtimeConfigAttestationExpectedSHA256"] =
                .string(validatedRuntimeConfigAttestation.fingerprint)
        }
        guard let sequence = sendControlSequence(
            .applyTimeScale,
            payload: payload
        ) else {
            requestedRuntimeTimeScale = effectiveRuntimeTimeScale
            isRuntimeTimeScaleCommandPending = false
            pendingTimeScaleCommandSequence = nil
            pendingTimeScaleCommandScale = nil
            pendingTimeScaleAppliedGeneration = nil
            pendingTimeScaleRuntimeConfigAttestationGeneration = nil
            pendingTimeScaleRequiresRuntimeConfigAttestation = false
            runtimeTimeScaleRejectionReason = "runtime_control_unavailable"
            return false
        }

        pendingTimeScaleCommandSequence = sequence
        pendingTimeScaleCommandScale = timeScale
        pendingTimeScaleAppliedGeneration = nil
        if timeScale != .normal {
            helperMayHaveLeftNormalTimeScale = true
        }
        if var supersededPreflightCandidate {
            supersededPreflightCandidate.resetCommandSequence = sequence
            supersededPreflightCandidate.resetAcknowledged = false
            supersededRuntimeConfigPreflight =
                supersededPreflightCandidate
            // The reset is now durably in the helper's FIFO. The old preflight
            // may still arrive, but its absence must not race a watchdog into
            // terminating an otherwise-confirmed x1 reset.
            cancelRuntimeConfigAttestationWatchdog()
        }
        if let attestationChallenge, let attestationFingerprint {
            pendingTimeScaleRequiresRuntimeConfigAttestation = true
            pendingRuntimeConfigAttestation =
                PendingRuntimeConfigAttestation(
                    commandSequence: sequence,
                    challenge: attestationChallenge,
                    purpose: "preflight",
                    expectedFingerprint: attestationFingerprint
                )
            armRuntimeConfigAttestationWatchdog(
                commandSequence: sequence,
                challenge: attestationChallenge
            )
        }
        isRuntimeTimeScaleCommandPending = true
        armTimeScaleCommandWatchdog(
            sequence: sequence,
            requestedScale: timeScale
        )
        return true
    }

    private func normalResetSupersessionCandidate()
        -> SupersededRuntimeConfigPreflight? {
        if let supersededRuntimeConfigPreflight {
            return supersededRuntimeConfigPreflight
        }
        guard let pending = pendingRuntimeConfigAttestation,
              pending.purpose == "preflight",
              pending.commandSequence ==
                pendingTimeScaleCommandSequence,
              pendingTimeScaleCommandScale != .normal
        else {
            return nil
        }
        return SupersededRuntimeConfigPreflight(
            preflightCommandSequence: pending.commandSequence,
            challenge: pending.challenge,
            // Replaced only after the x1 write succeeds.
            resetCommandSequence: 0,
            resetAcknowledged: false
        )
    }

    public func applyExperience(_ experience: EffectiveGameExperience) {
        turboPreferences = experience.turbo
        releaseAllHostControllerActions()
        deactivateHostTimeScale()
        if universalTurboAdmission != nil {
            _ = updateUniversalTurboScale(
                experience.turbo.selectedScale
            )
        }
        let presentation = experience.presentation
        _ = sendControl(.applyPresentation, payload: [
            "mode": .string(presentation.mode.rawValue),
            "aspect": .string(presentation.aspect.rawValue),
            "scale": .string(presentation.scale.rawValue),
            "fullScreen": .bool(presentation.isFullScreen)
        ])
        let hud = experience.performanceHUD
        _ = sendControl(.applyHUD, payload: [
            "enabled": .bool(hud.isEnabled),
            "mode": .string(hud.mode.rawValue),
            "position": .string(hud.position.rawValue),
            "opacity": .number(hud.opacity),
            "interval": .number(hud.interval.rawValue)
        ])
    }

    public var isUniversalTurboAdmission: Bool {
        guard let admission = universalTurboAdmission else {
            return false
        }
        return admission.launchID == launchID &&
            admission.gameID == request.gameID
    }

    public var universalTurboSelectedScale: GameTimeScale {
        if let admission = universalTurboAdmission {
            return admission.selectedScale
        }
        let preferred = turboPreferences.selectedScale
        return MacUniversalTurboAdmissionStore.allowedScales
            .contains(preferred) ? preferred : .x200
    }

    private var hostTurboAdmissionRoute:
        MacHostTurboAdmissionRoute {
        .resolve(
            hasUniversalAdmission: isUniversalTurboAdmission,
            hasCertifiedAdmission: turboCertificationPolicy != nil,
            hasExperimentalAdmission:
                isExperimentalTurboAdmission
        )
    }

    public var preferredHostTimeScale: GameTimeScale? {
        switch hostTurboAdmissionRoute {
        case .universal:
            return universalTurboSelectedScale
        case .certified:
            let preferred = turboPreferences.selectedScale
            if allowedCertifiedTimeScales.contains(preferred) {
                return preferred
            }
            return allowedCertifiedTimeScales.min {
                $0.rawValue < $1.rawValue
            }
        case .experimental:
            return .x125
        case .unavailable:
            return nil
        }
    }

    /// Arms the universal lane only for this running launch. The game is
    /// paused, the current native configuration/helper are pinned in memory,
    /// and a freshly published backup must pass a second hash inventory
    /// before admission is exposed to any ON/OFF control.
    @discardableResult
    public func authorizeUniversalTurbo(
        selectedScale: GameTimeScale,
        admissionStore suppliedAdmissionStore:
            MacUniversalTurboAdmissionStore? = nil
    ) async -> Bool {
        guard !isPreparingUniversalTurboAdmission else {
            return false
        }
        guard MacUniversalTurboAdmissionStore.allowedScales
            .contains(selectedScale)
        else {
            universalTurboStatusMessage =
                MacUniversalTurboAdmissionError.invalidScale
                    .localizedDescription
            return false
        }
        guard isRuntimeReadyForHostTimeScale,
              let prepared
        else {
            universalTurboStatusMessage =
                "Espera al primer frame antes de habilitar Turbo universal."
            return false
        }

        isPreparingUniversalTurboAdmission = true
        universalTurboStatusMessage =
            "Confirmando pausa nativa antes del backup…"
        defer {
            isPreparingUniversalTurboAdmission = false
            if resumeRequestedAfterUniversalAdmission {
                sendRuntimeResumeAndInvalidatePause(
                    reason:
                        "runtime_resume_after_universal_admission"
                )
                resumeRequestedAfterUniversalAdmission = false
            }
        }
        guard await confirmRuntimePausedForUniversalTurboAdmission(),
              !resumeRequestedAfterUniversalAdmission
        else {
            universalTurboStatusMessage =
                "No se recibió paused=true y ACK correlacionado; no se ha creado ningún backup."
            return false
        }
        universalTurboStatusMessage =
            "Pausa nativa confirmada; atestando la configuración efectiva antes del backup…"

        do {
            let helperFingerprint =
                try await Self.universalTurboHelperFingerprint(
                    prepared: prepared
                )
            let configurationFingerprint =
                try await Self.universalTurboConfigurationFingerprint(
                    prepared: prepared
                )
            let nativeConfigurationFingerprint =
                try await ensureUniversalRuntimeConfigAttestation()
            guard runtimePausedForSettings,
                  !resumeRequestedAfterUniversalAdmission
            else {
                universalTurboStatusMessage =
                    "La pausa dejó de estar confirmada; Turbo universal sigue deshabilitado y no se ha creado backup."
                return false
            }
            try Task.checkCancellation()
            universalTurboStatusMessage =
                "Creando y verificando «Antes de Turbo universal»…"
            let admissionStore =
                try suppliedAdmissionStore ??
                    MacUniversalTurboAdmissionStore()
            let backup = try await admissionStore.createVerifiedBackup(
                for: request,
                selectedScale: selectedScale
            )
            try Task.checkCancellation()

            guard runtimePausedForSettings,
                  !resumeRequestedAfterUniversalAdmission,
                  isRuntimeReadyForHostTimeScale,
                  !runtimeConfigAttestationRevoked,
                  validatedRuntimeConfigAttestation?.fingerprint ==
                    nativeConfigurationFingerprint,
                  try await Self.universalTurboHelperFingerprint(
                    prepared: prepared
                  ) == helperFingerprint,
                  try await Self
                    .universalTurboConfigurationFingerprint(
                        prepared: prepared
                    ) == configurationFingerprint
            else {
                universalTurboStatusMessage =
                    "El runtime cambió durante la copia; el backup se conserva, pero Turbo universal sigue deshabilitado."
                return false
            }

            universalTurboAdmission = MacUniversalTurboAdmission(
                launchID: launchID,
                gameID: request.gameID,
                selectedScale: selectedScale,
                helperExecutableFingerprint: helperFingerprint,
                runtimeConfigurationFingerprint:
                    configurationFingerprint,
                nativeRuntimeConfigurationFingerprint:
                    nativeConfigurationFingerprint,
                backup: backup
            )
            universalTurboStatusMessage =
                "Preparado para esta sesión en \(selectedScale.displayName). Configuración nativa atestada y backup verificado; Turbo permanece OFF hasta que pulses ON."
            appendDiagnostic(
                phase: .runtime,
                severity: .warning,
                message:
                    "universal_turbo_admitted scale=\(selectedScale.rawValue) backup_id=\(backup.id.uuidString.lowercased())",
                source: "runtime_control",
                publishImmediately: true
            )
            return true
        } catch is CancellationError {
            universalTurboStatusMessage =
                "La preparación de Turbo universal se ha cancelado; permanece deshabilitado."
            return false
        } catch {
            universalTurboStatusMessage =
                "Turbo universal no se ha habilitado: \(error.localizedDescription)"
            appendDiagnostic(
                phase: .runtime,
                severity: .warning,
                message:
                    "universal_turbo_admission_failed error=\(error.localizedDescription)",
                source: "runtime_control",
                publishImmediately: true
            )
            return false
        }
    }

    @discardableResult
    public func updateUniversalTurboScale(
        _ selectedScale: GameTimeScale
    ) -> Bool {
        guard MacUniversalTurboAdmissionStore.allowedScales
                .contains(selectedScale),
              let admission = universalTurboAdmission
        else {
            return false
        }
        deactivateHostTimeScale()
        universalTurboAdmission = MacUniversalTurboAdmission(
            admissionID: admission.admissionID,
            launchID: admission.launchID,
            gameID: admission.gameID,
            selectedScale: selectedScale,
            helperExecutableFingerprint:
                admission.helperExecutableFingerprint,
            runtimeConfigurationFingerprint:
                admission.runtimeConfigurationFingerprint,
            nativeRuntimeConfigurationFingerprint:
                admission.nativeRuntimeConfigurationFingerprint,
            backup: admission.backup,
            admittedAt: admission.admittedAt
        )
        universalTurboStatusMessage =
            "Factor de esta sesión actualizado a \(selectedScale.displayName). Turbo permanece OFF hasta que pulses ON."
        return true
    }

    public func disableUniversalTurboForSession() {
        deactivateHostTimeScale()
        universalTurboAdmission = nil
        universalTurboStatusMessage =
            "Turbo universal deshabilitado para esta sesión; el backup se conserva."
    }

    public var allowedCertifiedTimeScales: [GameTimeScale] {
        turboCertificationPolicy?.allowedScales.sorted {
            $0.rawValue < $1.rawValue
        } ?? []
    }

    /// A responsive control pipe is not enough to accelerate a game. The
    /// helper must have presented a real frame and still own a live running
    /// session; a renderer-ready stall can stop draining later commands.
    public var isRuntimeReadyForHostTimeScale: Bool {
        currentProcessIdentifier != nil &&
            internalLogSummary.processAlive &&
            internalLogSummary.firstFramePresentedAt != nil &&
            internalLogSummary.startupStatus == .running
    }

    /// Factors available through the app-owned host control. Explicit
    /// in-session Universal wins, then a valid signed certificate, then EXP.
    /// Universal remains bounded to the three native caps and EXP to ×1,25.
    public var allowedHostTimeScales: [GameTimeScale] {
        guard isRuntimeReadyForHostTimeScale else { return [] }
        switch hostTurboAdmissionRoute {
        case .universal:
            return MacUniversalTurboAdmissionStore.allowedScales
                .sorted { $0.rawValue < $1.rawValue }
        case .certified:
            return allowedCertifiedTimeScales
        case .experimental:
            return [.x125]
        case .unavailable:
            return []
        }
    }

    /// Product-facing gate. The low-level transport remains independently
    /// fail-closed, but UI callers must also prove the exact game/helper
    /// certificate before a non-normal request can leave the app.
    @discardableResult
    public func activateCertifiedTimeScale(
        _ scale: GameTimeScale
    ) async -> Bool {
        turboActivationGeneration &+= 1
        let activationGeneration = turboActivationGeneration
        guard isRuntimeReadyForHostTimeScale else {
            turboCertificationBlockReason =
                "Turbo espera a que el juego presente su primer frame y confirme una sesión en marcha."
            return false
        }
        guard Self.isTurboThermallyAllowed else {
            deactivateCertifiedTimeScale()
            turboCertificationBlockReason =
                "Turbo bloqueado por temperatura del equipo."
            return false
        }
        guard !isRuntimeTimeScaleCommandPending,
              supersededRuntimeConfigPreflight == nil
        else {
            turboCertificationBlockReason =
                "Esperando la confirmación nativa de ×1."
            return false
        }
        guard let policy = turboCertificationPolicy,
              let prepared,
              let profileIdentifier =
                prepared.environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"],
              let gameFingerprint = currentTurboGameFingerprint,
              let helperFingerprint = currentTurboHelperFingerprint,
              let hostFingerprint = currentTurboHostFingerprint,
              let nativeAttestation =
                validatedRuntimeConfigAttestation,
              !runtimeConfigAttestationRevoked,
              policy.allows(
                  scale,
                  profileIdentifier: profileIdentifier,
                  platform: .macOS,
                  backend: .helperMKXP,
                  gameContentFingerprint: gameFingerprint,
                  engineSourceFingerprint: helperFingerprint,
                  hostBuildFingerprint: hostFingerprint,
                  runtimeConfigurationFingerprint:
                    nativeAttestation.certificationFingerprint
              )
        else {
            deactivateCertifiedTimeScale()
            turboCertificationBlockReason =
                "Ese factor no está certificado para este juego y helper."
            return false
        }

        let expectedLeaseDirectory = prepared.workingDirectory
            .appendingPathComponent("content-lease", isDirectory: true)
        guard prepared.environment["RPGMR_CONTENT_LEASE_ROOT"] ==
                expectedLeaseDirectory.path(percentEncoded: false),
              prepared.environment[
                "RPGMR_CONTENT_LEASE_FINGERPRINT"
              ] == gameFingerprint,
              prepared.environment["RPGMR_CONTENT_LEASE_SEALED"] == "1",
              prepared.environment[
                "RPGMR_CONTENT_LEASE_SEAL_WITNESS_ALGORITHM"
              ] == "rpgmr-content-lease-seal-witness-v1",
              prepared.environment[
                "RPGMR_CONTENT_LEASE_SEAL_WITNESS"
              ].map(Self.isLowercaseSHA256) == true,
              GameContentExecutionLease.validateMaterializedLease(
                at: expectedLeaseDirectory,
                trustedParentURL: prepared.workingDirectory,
                expectedIdentityDigest: policy.gameContentFingerprint
              )
        else {
            revokeTurboCertification(
                reason:
                    "El lease de contenido perdió su witness inmutable; turbo revocado."
            )
            return false
        }

        guard await prepareRuntimeFocusForTimeScaleActivation(),
              turboActivationGeneration == activationGeneration
        else {
            turboCertificationBlockReason =
                "No se ha podido devolver el foco al juego; Turbo permanece en ×1."
            return false
        }
        turboCertificationBlockReason =
            "Solicitando atestación nativa previa…"
        let accepted = applyTimeScale(scale)
        if !accepted {
            turboCertificationBlockReason =
                "El helper no ha aceptado la solicitud de turbo."
        } else {
            turboCertificationBlockReason =
                "Pendiente de readback nativo correlacionado"
        }
        return accepted
    }

    /// Unified product gate used by the UI and host-controller action.
    /// Explicit in-session Universal has precedence over Certified and EXP;
    /// each branch keeps its own independent cap and safety contract.
    @discardableResult
    public func activateHostTimeScale(
        _ scale: GameTimeScale
    ) async -> Bool {
        switch hostTurboAdmissionRoute {
        case .universal:
            return await activateUniversalTimeScale(scale)
        case .certified:
            return await activateCertifiedTimeScale(scale)
        case .experimental:
            break
        case .unavailable:
            turboCertificationBlockReason =
                "Turbo no está habilitado para esta sesión."
            return false
        }

        turboActivationGeneration &+= 1
        let activationGeneration = turboActivationGeneration
        guard isRuntimeReadyForHostTimeScale else {
            turboCertificationBlockReason =
                "Turbo espera a que el juego presente su primer frame y confirme una sesión en marcha."
            return false
        }
        guard Self.isTurboThermallyAllowed else {
            deactivateCertifiedTimeScale()
            turboCertificationBlockReason =
                "Turbo bloqueado por temperatura del equipo."
            return false
        }
        guard !isRuntimeTimeScaleCommandPending,
              supersededRuntimeConfigPreflight == nil
        else {
            turboCertificationBlockReason =
                "Esperando la confirmación nativa de ×1."
            return false
        }
        guard isExperimentalTurboAdmission,
              scale == .x125,
              let prepared,
              let consent = currentExperimentalTurboConsent,
              consent.maximumScale == .x125,
              consent.audioPolicy == .mutedOutput,
              let gameFingerprint = currentTurboGameFingerprint,
              let helperFingerprint = currentTurboHelperFingerprint,
              let hostFingerprint = currentTurboHostFingerprint,
              let nativeAttestation =
                validatedRuntimeConfigAttestation,
              !runtimeConfigAttestationRevoked,
              currentExperimentalRuntimeConfigurationFingerprint ==
                nativeAttestation.certificationFingerprint,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_ADMITTED"
              ] == "1",
              prepared.environment["RPGMR_CERTIFICATION_CANDIDATE"] !=
                "1",
              prepared.environment["RPGMR_CERTIFICATION_STRICT"] != "1",
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_CONSENT_ID"
              ] == consent.consentID.uuidString.lowercased(),
              let profileIdentifier = prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_PROFILE_IDENTIFIER"
              ],
              let launchProfileFingerprint = prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_LAUNCH_PROFILE_FINGERPRINT"
              ],
              MacTurboExperimentalConsent.isLowercaseSHA256(
                launchProfileFingerprint
              ),
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_GAME_FINGERPRINT"
              ] == gameFingerprint,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_HELPER_FINGERPRINT"
              ] == helperFingerprint,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_HOST_FINGERPRINT"
              ] == hostFingerprint,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_RUNNER_VARIANT"
              ] == prepared.selectedRunnerVariant.rawValue,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_BACKUP_VERIFIED"
              ] == "1" ||
                prepared.environment[
                    "RPGMR_TURBO_EXPERIMENTAL_NO_SAVE_STATE"
                ] == "1"
        else {
            revokeTurboCertification(
                reason:
                    "Turbo EXP solo admite ×1,25 con consentimiento, backup/ausencia de partida, lease y atestación exactos."
            )
            return false
        }

        let appVersion = Self.mainBundleComponent(
            "CFBundleShortVersionString"
        )
        let buildNumber = Self.mainBundleComponent("CFBundleVersion")
        let identity = MacTurboExperimentalIdentity(
            gameID: request.gameID,
            engine: request.engine,
            profileIdentifier: profileIdentifier,
            launchProfileFingerprint: launchProfileFingerprint,
            selectedRunnerVariant: prepared.selectedRunnerVariant,
            gameContentFingerprint: gameFingerprint,
            helperExecutableFingerprint: helperFingerprint,
            hostBuildFingerprint: hostFingerprint,
            appVersion: appVersion,
            buildNumber: buildNumber
        )
        let persistedConsent =
            (try? MacTurboExperimentalConsentStore.loadConsent(
                for: request.gameID
            )) ?? nil
        guard consent.permits(identity: identity),
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_APP_VERSION"
              ] == appVersion,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_BUILD_NUMBER"
              ] == buildNumber,
              persistedConsent == consent
        else {
            revokeTurboCertification(
                reason:
                    "El consentimiento de Turbo EXP fue revocado o ya no coincide exactamente. Se mantiene ×1."
            )
            return false
        }

        let expectedLeaseDirectory = prepared.workingDirectory
            .appendingPathComponent("content-lease", isDirectory: true)
        guard prepared.environment["RPGMR_CONTENT_LEASE_ROOT"] ==
                expectedLeaseDirectory.path(percentEncoded: false),
              prepared.environment[
                "RPGMR_CONTENT_LEASE_FINGERPRINT"
              ] == gameFingerprint,
              prepared.environment["RPGMR_CONTENT_LEASE_SEALED"] == "1",
              prepared.environment[
                "RPGMR_CONTENT_LEASE_SEAL_WITNESS_ALGORITHM"
              ] == "rpgmr-content-lease-seal-witness-v1",
              prepared.environment[
                "RPGMR_CONTENT_LEASE_SEAL_WITNESS"
              ].map(Self.isLowercaseSHA256) == true,
              GameContentExecutionLease.validateMaterializedLease(
                at: expectedLeaseDirectory,
                trustedParentURL: prepared.workingDirectory,
                expectedIdentityDigest: gameFingerprint
              )
        else {
            revokeTurboCertification(
                reason:
                    "El lease de contenido EXP perdió su witness inmutable; turbo revocado."
            )
            return false
        }

        guard await prepareRuntimeFocusForTimeScaleActivation(),
              turboActivationGeneration == activationGeneration
        else {
            turboCertificationBlockReason =
                "No se ha podido devolver el foco al juego; Turbo EXP permanece en ×1."
            return false
        }
        turboCertificationBlockReason =
            "Solicitando atestación nativa previa para Turbo EXP…"
        let accepted = applyTimeScale(.x125)
        turboCertificationBlockReason = accepted
            ? "Turbo EXP pendiente de readback nativo correlacionado"
            : "El helper no ha aceptado Turbo EXP."
        return accepted
    }

    @discardableResult
    private func activateUniversalTimeScale(
        _ scale: GameTimeScale
    ) async -> Bool {
        turboActivationGeneration &+= 1
        let activationGeneration = turboActivationGeneration
        guard isRuntimeReadyForHostTimeScale else {
            universalTurboStatusMessage =
                "Turbo universal espera al primer frame y a una sesión nativa en marcha."
            return false
        }
        guard Self.isTurboThermallyAllowed else {
            deactivateHostTimeScale()
            universalTurboStatusMessage =
                "Turbo universal bloqueado por temperatura; se ha restaurado ×1."
            return false
        }
        guard !isRuntimeTimeScaleCommandPending,
              supersededRuntimeConfigPreflight == nil
        else {
            universalTurboStatusMessage =
                "Esperando la confirmación nativa de ×1."
            return false
        }
        guard let admission = universalTurboAdmission,
              admission.launchID == launchID,
              admission.gameID == request.gameID,
              admission.selectedScale == scale,
              MacUniversalTurboAdmissionStore.allowedScales
                .contains(scale),
              admission.backup.gameID == request.gameID,
              admission.backup.kind == .universalTurboSafety,
              admission.backup.integrityVerifiedAt != nil,
              !runtimeConfigAttestationRevoked,
              validatedRuntimeConfigAttestation?.fingerprint ==
                admission.nativeRuntimeConfigurationFingerprint,
              let prepared
        else {
            disableUniversalTurboForSession()
            universalTurboStatusMessage =
                "La admisión o la copia verificada ya no coincide con esta sesión; Turbo universal se ha deshabilitado."
            return false
        }

        guard await prepareRuntimeFocusForTimeScaleActivation(),
              turboActivationGeneration == activationGeneration
        else {
            universalTurboStatusMessage =
                "No se ha podido devolver el foco al juego; Turbo universal permanece OFF."
            return false
        }
        do {
            guard isRuntimeReadyForHostTimeScale,
                  Self.isTurboThermallyAllowed,
                  universalTurboAdmission?.admissionID ==
                    admission.admissionID,
                  !runtimeConfigAttestationRevoked,
                  validatedRuntimeConfigAttestation?.fingerprint ==
                    admission.nativeRuntimeConfigurationFingerprint,
                  try await Self.universalTurboHelperFingerprint(
                    prepared: prepared
                  ) == admission.helperExecutableFingerprint,
                  try await Self
                    .universalTurboConfigurationFingerprint(
                        prepared: prepared
                    ) == admission.runtimeConfigurationFingerprint,
                  turboActivationGeneration == activationGeneration
            else {
                throw NSError(
                    domain: "RGSSLaunchSession.UniversalTurbo",
                    code: 2,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "El helper, la configuración o la sesión cambió después del backup."
                    ]
                )
            }
        } catch {
            disableUniversalTurboForSession()
            universalTurboStatusMessage =
                "El helper, la configuración nativa o la sesión ya no coinciden; Turbo universal se ha deshabilitado y permanece ×1."
            return false
        }
        universalTurboStatusMessage =
            "Solicitando \(scale.displayName) con desafío, ACK y readback nativos…"
        let accepted = applyTimeScale(scale)
        universalTurboStatusMessage = accepted
            ? "Turbo universal pendiente de atestación, ACK y readback nativos."
            : "El helper no ha aceptado Turbo universal; permanece ×1."
        return accepted
    }

    /// A control in the Runner window necessarily makes the helper lose focus.
    /// Focus loss is also a safety reset, so a non-normal clock must never be
    /// queued until the helper is frontmost again and has drained that reset.
    /// Controller activation already originates in the focused game and takes
    /// the zero-delay path.
    private func prepareRuntimeFocusForTimeScaleActivation() async -> Bool {
#if os(macOS)
        guard let processIdentifier = currentProcessIdentifier,
              internalLogSummary.processAlive,
              let application = NSRunningApplication(
                  processIdentifier: processIdentifier
              )
        else {
            appendDiagnostic(
                phase: .runtime,
                severity: .warning,
                message: "turbo_focus_handoff accepted=0 reason=runtime_missing",
                source: "runtime_control",
                publishImmediately: true
            )
            return false
        }

        let wasFrontmost =
            NSWorkspace.shared.frontmostApplication?.processIdentifier ==
                processIdentifier
        if !wasFrontmost {
            application.unhide()
            let activationAccepted: Bool
            if #available(macOS 14.0, *) {
                activationAccepted = application.activate(
                    options: [.activateAllWindows]
                )
            } else {
                activationAccepted = application.activate(
                    options: [
                        .activateAllWindows,
                        .activateIgnoringOtherApps
                    ]
                )
            }
            guard activationAccepted else {
                appendDiagnostic(
                    phase: .runtime,
                    severity: .warning,
                    message:
                        "turbo_focus_handoff pid=\(processIdentifier) accepted=0 reason=activation_rejected",
                    source: "runtime_control",
                    publishImmediately: true
                )
                return false
            }

            for _ in 0..<20 {
                if NSWorkspace.shared.frontmostApplication?
                    .processIdentifier == processIdentifier {
                    break
                }
                do {
                    try await Task.sleep(nanoseconds: 25_000_000)
                } catch {
                    return false
                }
            }
            guard NSWorkspace.shared.frontmostApplication?
                .processIdentifier == processIdentifier
            else {
                appendDiagnostic(
                    phase: .runtime,
                    severity: .warning,
                    message:
                        "turbo_focus_handoff pid=\(processIdentifier) accepted=0 reason=frontmost_unconfirmed",
                    source: "runtime_control",
                    publishImmediately: true
                )
                return false
            }

            // Give SDL at least several event-loop turns to consume the
            // Runner-induced FOCUS_LOST followed by FOCUS_GAINED before the
            // non-normal generation enters the same runtime.
            do {
                try await Task.sleep(nanoseconds: 100_000_000)
            } catch {
                return false
            }
        }

        let focusConfirmed =
            currentProcessIdentifier == processIdentifier &&
            internalLogSummary.processAlive &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier ==
                processIdentifier
        appendDiagnostic(
            phase: .runtime,
            severity: focusConfirmed ? .info : .warning,
            message:
                "turbo_focus_handoff pid=\(processIdentifier) accepted=\(focusConfirmed ? 1 : 0) already_frontmost=\(wasFrontmost ? 1 : 0)",
            source: "runtime_control",
            publishImmediately: true
        )
        return focusConfirmed
#else
        return true
#endif
    }

    private static var isTurboThermallyAllowed: Bool {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal, .fair:
            true
        case .serious, .critical:
            false
        @unknown default:
            false
        }
    }

    private static func universalTurboHelperFingerprint(
        prepared: PreparedRGSSLaunch
    ) async throws -> String {
        guard let helperBundleURL = prepared.runnerBundleURL,
              let helperExecutableURL = prepared.runnerExecutableURL
        else {
            throw NSError(
                domain: "RGSSLaunchSession.UniversalTurbo",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "No existe un helper verificable para Turbo universal."
                ]
            )
        }
        let metadataURL = helperBundleURL
            .deletingLastPathComponent()
            .appendingPathComponent(
                "metadata.json",
                isDirectory: false
            )
        return try await Task.detached(priority: .utility) {
            _ = try RGSSRuntimeSession.validatedHelperCapabilities(
                metadataURL: metadataURL,
                executableURL: helperExecutableURL,
                requiredCapabilities: [
                    "runtime_time_scale_v1",
                    "audio_turbo_mute_v1",
                    "runtime_config_attestation_v1"
                ]
            )
            let data = try Data(
                contentsOf: helperExecutableURL,
                options: .mappedIfSafe
            )
            return SHA256.hash(data: data)
                .map { String(format: "%02x", $0) }
                .joined()
        }.value
    }

    private static func universalTurboConfigurationFingerprint(
        prepared: PreparedRGSSLaunch
    ) async throws -> String {
        let expected = prepared.runtimeConfigurationFileSHA256
        guard Self.isLowercaseSHA256(expected) else {
            throw NSError(
                domain: "RGSSLaunchSession.UniversalTurbo",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "La configuración preparada no incluye un SHA-256 válido."
                ]
            )
        }
        let configURL = prepared.configURL
        let actual = try await Task.detached(priority: .utility) {
            let data = try Data(
                contentsOf: configURL,
                options: .mappedIfSafe
            )
            return SHA256.hash(data: data)
                .map { String(format: "%02x", $0) }
                .joined()
        }.value
        guard actual == expected else {
            throw NSError(
                domain: "RGSSLaunchSession.UniversalTurbo",
                code: 4,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "La configuración del runtime cambió después del lanzamiento."
                ]
            )
        }
        return actual
    }

    private static func mainBundleComponent(_ key: String) -> String {
        let value =
            (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value, !value.isEmpty else {
            return "development"
        }
        return value
    }

    public func deactivateHostTimeScale() {
        turboActivationGeneration &+= 1
        turboWasActivatedByHostController = false
        // Lifecycle boundaries must revalidate native x1 rather than trusting
        // a potentially stale host readback. applyTimeScale is idempotent when
        // the exact correlated x1 reset is already pending.
        _ = applyTimeScale(.normal)
    }

    /// Compatibility name retained for existing Certified/EXP callers.
    public func deactivateCertifiedTimeScale() {
        deactivateHostTimeScale()
    }

    // MARK: - Playing on Mac: fast-forward, pause and screenshots

    nonisolated public static let fastForwardSpeedsCapability = "runtime_time_scale_v2"
    nonisolated public static let frameCaptureCapability = "capture_frame_v1"
    nonisolated public static let hostShortcutsCapability = "host_shortcuts_v1"
    nonisolated public static let controllerToggleCapability = "controller_toggle_v1"
    /// The engine reads the profile's keyRemaps (moving with W A S D).
    nonisolated public static let keyboardRemapCapability = "keyboard_remap_v1"
    /// The engine gives way to the internet question as it does to the pause menu.
    nonisolated public static let networkConsentYieldCapability = "network_consent_yield_v1"
    /// The game gives way to FGplay when it pauses itself (F1, ⌘P, Start+Select).
    nonisolated public static let activationYieldCapability = "host_activation_yield_v1"

    /// Speeds this helper accepts: ×2 always, ×3 and ×4 when it says so.
    public var fastForwardSpeeds: [GameTimeScale] {
        helperCapabilities.contains(Self.fastForwardSpeedsCapability)
            ? GameTimeScale.fastForwardSpeeds
            : [.x200]
    }

    public var supportsFrameCapture: Bool {
        helperCapabilities.contains(Self.frameCaptureCapability)
    }

    /// One press: off when it is on (whoever switched it on), on otherwise.
    public func toggleFastForward() {
        setFastForward(!(isFastForwardOn || isFastForwardHeld))
    }

    public func setFastForward(_ on: Bool) {
        isFastForwardOn = on
        if !on { isFastForwardHeld = false }
        fastForwardFailedAttempts = 0
        if on { playerNotice = nil }
        reconcileFastForward()
    }

    public func dismissPlayerNotice() {
        playerNotice = nil
    }

    public func showPlayerNotice(_ notice: String) {
        playerNotice = notice
    }

    private var effectiveFastForwardSpeed: GameTimeScale {
        fastForwardSpeeds.contains(fastForwardSpeed) ? fastForwardSpeed : .x200
    }

    /// The game runs fast only while it is running in front and the Mac is
    /// cool; the engine itself goes back to ×1 on pause and focus loss.
    private var canRunFastForward: Bool {
        guard isRuntimeReadyForHostTimeScale,
              !isRuntimePaused,
              !runtimePausedForSettings,
              pendingRuntimePauseConfirmation == nil,
              Self.isTurboThermallyAllowed
        else {
            return false
        }
#if os(macOS)
        return currentProcessIdentifier != nil &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier ==
                currentProcessIdentifier
#else
        return false
#endif
    }

    /// Brings the engine to the wanted speed. The player's choice, pauses,
    /// the game coming to the front and every engine confirmation call it.
    public func reconcileFastForward() {
        let wanted = (isFastForwardOn || isFastForwardHeld) && canRunFastForward
        guard wanted else {
            fastForwardActivationTask?.cancel()
            fastForwardActivationTask = nil
            guard fastForwardOwnsTimeScale else { return }
            let resetPending = isRuntimeTimeScaleCommandPending &&
                pendingTimeScaleCommandScale == .normal
            if !resetPending,
               requestedRuntimeTimeScale != .normal ||
                effectiveRuntimeTimeScale != .normal {
                _ = applyTimeScale(.normal)
            }
            fastForwardOwnsTimeScale = false
            return
        }
        let speed = effectiveFastForwardSpeed
        guard requestedRuntimeTimeScale != speed ||
                effectiveRuntimeTimeScale != speed,
              fastForwardActivationTask == nil,
              !isRuntimeTimeScaleCommandPending,
              supersededRuntimeConfigPreflight == nil
        else {
            return
        }
        guard fastForwardFailedAttempts < 3 else {
            giveUpFastForward()
            return
        }
        fastForwardFailedAttempts += 1
        fastForwardActivationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.ensureUniversalRuntimeConfigAttestation()
            } catch {
                self.fastForwardActivationTask = nil
                self.giveUpFastForward()
                return
            }
            guard !Task.isCancelled else { return }
            self.fastForwardActivationTask = nil
            guard (self.isFastForwardOn || self.isFastForwardHeld),
                  self.canRunFastForward,
                  !self.isRuntimeTimeScaleCommandPending,
                  self.supersededRuntimeConfigPreflight == nil
            else {
                self.reconcileFastForward()
                return
            }
            if self.applyTimeScale(self.effectiveFastForwardSpeed) {
                self.fastForwardOwnsTimeScale = true
            } else {
                self.giveUpFastForward()
            }
        }
    }

    private func giveUpFastForward() {
        isFastForwardOn = false
        isFastForwardHeld = false
        fastForwardFailedAttempts = 0
        playerNotice =
            "Este juego no puede ir más rápido ahora mismo. Sigue a velocidad normal."
        reconcileFastForward()
    }

    /// Resumes a game paused from anywhere (pause menu, F1, ⌘P, Start+Select)
    /// and puts its window in front.
    public func resumeForPlayer() {
        if isRuntimePaused ||
            runtimePausedForSettings ||
            pendingRuntimePauseConfirmation != nil {
            sendRuntimeResumeAndInvalidatePause(
                reason: "runtime_resume_requested"
            )
        }
        bringRuntimeToFront()
    }

    /// Hides the game window. A paused game uses it when macOS keeps the
    /// game in front of the pause menu; `bringRuntimeToFront` shows it again.
    public func hideRuntimeWindow() {
#if os(macOS)
        guard let processIdentifier = currentProcessIdentifier,
              let application = NSRunningApplication(
                  processIdentifier: processIdentifier
              )
        else {
            return
        }
        _ = application.hide()
#endif
    }

    /// Shows the game window again and gives it the front. A window that was
    /// hidden takes a moment to come back, so activation is retried briefly.
    public func bringRuntimeToFront() {
#if os(macOS)
        guard let processIdentifier = currentProcessIdentifier,
              let application = NSRunningApplication(
                  processIdentifier: processIdentifier
              )
        else {
            return
        }
        application.unhide()
        Task { @MainActor [weak self] in
            for _ in 0..<10 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier ==
                    processIdentifier {
                    break
                }
                NSApp.yieldActivation(to: application)
                _ = application.activate(options: [.activateAllWindows])
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            self?.reconcileFastForward()
        }
#endif
    }

    /// Asks the engine for the game's frame, at the game's own size, as a PNG
    /// at `url`. A paused game gives the frame it showed when it paused.
    public func captureFrame(to url: URL) async throws -> RuntimeFrameCapture {
        guard supportsFrameCapture else {
            throw RuntimeFrameCaptureError.unsupported
        }
        guard let sequence = sendControlSequence(
            .captureFrame,
            payload: ["path": .string(url.path(percentEncoded: false))]
        ) else {
            throw RuntimeFrameCaptureError.engineUnavailable
        }
        return try await withCheckedThrowingContinuation { continuation in
            pendingFrameCaptures[sequence] = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                self?.pendingFrameCaptures
                    .removeValue(forKey: sequence)?
                    .resume(throwing: RuntimeFrameCaptureError.timedOut)
            }
        }
    }

    /// Player-facing control events: the game window's shortcuts, frame
    /// captures, and anything that may change whether the game runs fast.
    private func consumePlayerControlEvent(_ message: RuntimeControlMessage) {
        switch message.type {
        case .state:
            if case let .string(shortcut)? = message.payload["hostShortcut"] {
                switch shortcut {
                case "fastForward":
                    toggleFastForward()
                case "screenshot":
                    NotificationCenter.default.post(
                        name: .rgssRuntimeScreenshotRequested,
                        object: request.gameID
                    )
                default:
                    break
                }
            }
            if let captured = message.payload["frameCaptured"],
               let sequence = Self.exactUInt64(message.payload["commandSequence"]),
               let continuation = pendingFrameCaptures.removeValue(forKey: sequence) {
                if captured == .bool(true),
                   let width = Self.exactInt(message.payload["width"]),
                   let height = Self.exactInt(message.payload["height"]),
                   width > 0, height > 0 {
                    continuation.resume(returning: RuntimeFrameCapture(width: width, height: height))
                } else {
                    let reason: String
                    if case let .string(value)? = message.payload["reason"] {
                        reason = value
                    } else {
                        reason = "frame_capture_failed"
                    }
                    continuation.resume(throwing: RuntimeFrameCaptureError.failed(reason))
                }
            }
            if effectiveRuntimeTimeScale != .normal,
               effectiveRuntimeTimeScale == effectiveFastForwardSpeed {
                fastForwardFailedAttempts = 0
            }
            reconcileFastForward()
        case .acknowledged, .error:
            reconcileFastForward()
        default:
            break
        }
    }

    private func beginPlayerControls() {
#if os(macOS)
        if runtimeFocusObserver == nil {
            runtimeFocusObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reconcileFastForward()
                }
            }
        }
#endif
        guard let executableURL = prepared?.runnerExecutableURL else { return }
        Task { @MainActor [weak self] in
            let capabilities = await Task.detached(priority: .utility) {
                Self.helperCapabilities(in: executableURL)
            }.value
            self?.helperCapabilities = capabilities
        }
    }

    private func endPlayerControls() {
#if os(macOS)
        if let runtimeFocusObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(runtimeFocusObserver)
            self.runtimeFocusObserver = nil
        }
#endif
        fastForwardActivationTask?.cancel()
        fastForwardActivationTask = nil
        isFastForwardHeld = false
        isRuntimePaused = false
        let captures = pendingFrameCaptures
        pendingFrameCaptures = [:]
        for continuation in captures.values {
            continuation.resume(throwing: RuntimeFrameCaptureError.engineUnavailable)
        }
    }

    /// `RPGMR_HELPER_CAPABILITY <name>` markers compiled into the helper.
    nonisolated public static func helperCapabilities(in executableURL: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: executableURL, options: .mappedIfSafe) else {
            return []
        }
        let marker = Data("RPGMR_HELPER_CAPABILITY ".utf8)
        var capabilities: Set<String> = []
        var searchStart = data.startIndex
        while let range = data.range(of: marker, in: searchStart..<data.endIndex) {
            var end = range.upperBound
            while end < data.endIndex, end - range.upperBound < 64 {
                let byte = data[end]
                let isNameByte = (byte >= 0x61 && byte <= 0x7A) ||
                    (byte >= 0x30 && byte <= 0x39) || byte == 0x5F
                guard isNameByte else { break }
                end += 1
            }
            if end > range.upperBound {
                capabilities.insert(String(decoding: data[range.upperBound..<end], as: UTF8.self))
            }
            searchStart = range.upperBound
        }
        return capabilities
    }

    private func revokeTurboCertification(reason: String) {
        deactivateHostTimeScale()
        turboCertificationPolicy = nil
        isExperimentalTurboAdmission = false
        currentExperimentalTurboConsent = nil
        currentExperimentalRuntimeConfigurationFingerprint = nil
        currentTurboGameFingerprint = nil
        currentTurboHelperFingerprint = nil
        currentTurboHostFingerprint = nil
        turboCertificationBlockReason = reason
    }

    private var currentTurboGameFingerprint: String?
    private var currentTurboHelperFingerprint: String?
    private var currentTurboHostFingerprint: String?
    private var currentExperimentalTurboConsent:
        MacTurboExperimentalConsent?
    private var currentExperimentalRuntimeConfigurationFingerprint: String?

    private func refreshTurboCertification() async {
        turboCertificationPolicy = nil
        isExperimentalTurboAdmission = false
        currentExperimentalTurboConsent = nil
        currentExperimentalRuntimeConfigurationFingerprint = nil
        currentTurboGameFingerprint = nil
        currentTurboHelperFingerprint = nil
        currentTurboHostFingerprint = nil
        turboCertificationBlockReason = prepared?.environment[
            "RPGMR_TURBO_EXPERIMENTAL_BLOCK_REASON"
        ] ?? "No certificado para esta versión del juego y del helper."

        guard let prepared,
              let helperURL = prepared.runnerExecutableURL,
              let gameFingerprint =
                prepared.environment[
                    "RPGMR_CONTENT_LEASE_FINGERPRINT"
                ],
              Self.isLowercaseSHA256(gameFingerprint),
              prepared.environment["RPGMR_CONTENT_LEASE_SEALED"] == "1",
              prepared.environment[
                "RPGMR_CONTENT_LEASE_SEAL_WITNESS_ALGORITHM"
              ] == "rpgmr-content-lease-seal-witness-v1",
              prepared.environment[
                "RPGMR_CONTENT_LEASE_SEAL_WITNESS"
              ].map(Self.isLowercaseSHA256) == true,
              let nativeAttestation =
                validatedRuntimeConfigAttestation,
              !runtimeConfigAttestationRevoked
        else { return }

        let leaseDirectory = prepared.workingDirectory
            .appendingPathComponent("content-lease", isDirectory: true)
        guard prepared.environment["RPGMR_CONTENT_LEASE_ROOT"] ==
                leaseDirectory.path(percentEncoded: false),
              GameContentExecutionLease.validateMaterializedLease(
                at: leaseDirectory,
                trustedParentURL: prepared.workingDirectory,
                expectedIdentityDigest: gameFingerprint
              )
        else {
            turboCertificationBlockReason =
                "El lease de contenido no conserva su witness inmutable."
            return
        }

        let hostBundleURL = Bundle.main.bundleURL
        let fingerprints = await Task.detached(priority: .utility) {
            () -> (
                helper: String,
                host: String,
                helperSupportsTurbo: Bool
            )? in
            guard let helperData = try? Data(
                contentsOf: helperURL,
                options: .mappedIfSafe
            ) else {
                return nil
            }
            let helper = SHA256.hash(data: helperData)
                .map { String(format: "%02x", $0) }
                .joined()
            guard let host = try? RuntimeCodeIdentity.computeMacOSBundleCode(
                at: hostBundleURL
            ) else {
                return nil
            }
            let requiredCapabilities = [
                "runtime_time_scale_v1",
                "audio_turbo_mute_v1",
                "runtime_config_attestation_v1"
            ]
            let supportsTurbo = requiredCapabilities.allSatisfy {
                helperData.range(
                    of: Data(
                        "RPGMR_HELPER_CAPABILITY \($0)".utf8
                    )
                ) != nil
            }
            return (
                helper,
                host,
                supportsTurbo
            )
        }.value
        guard !Task.isCancelled,
              let fingerprints,
              fingerprints.helperSupportsTurbo
        else {
            turboCertificationBlockReason =
                "El helper instalado no contiene reloj, silencio y atestación nativa v1."
            return
        }

        currentTurboGameFingerprint = gameFingerprint
        currentTurboHelperFingerprint = fingerprints.helper
        currentTurboHostFingerprint = fingerprints.host

        // Signed certification is always evaluated first and, when exact,
        // suppresses the experimental lane for this session.
        if let profileIdentifier =
            prepared.environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"],
           profileIdentifier != "uncertified",
           TurboCertificationPolicy.isValidProfileIdentifier(
               profileIdentifier
           ) {
            let trustedResources =
                Bundle.main.resourceURL ?? Bundle.main.bundleURL
            let certificateURL = trustedResources
                .appendingPathComponent(
                    "TurboCertification",
                    isDirectory: true
                )
                .appendingPathComponent(
                    "\(profileIdentifier)-macos.json",
                    isDirectory: false
                )
            if Self.mainBundleHasTrustedCodeSignature(),
               let certificationRootValues = try? certificateURL
                    .deletingLastPathComponent()
                    .resourceValues(
                        forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
                    ),
               certificationRootValues.isDirectory == true,
               certificationRootValues.isSymbolicLink != true,
               let values = try? certificateURL.resourceValues(
                    forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
               ),
               values.isRegularFile == true,
               values.isSymbolicLink != true,
               let data = try? Data(
                    contentsOf: certificateURL,
                    options: .mappedIfSafe
               ),
               let policy = try? TurboCertificationPolicy.decodeStrict(
                    from: data
               ),
               policy.allowedScales.contains(where: { scale in
                   policy.allows(
                       scale,
                       profileIdentifier: profileIdentifier,
                       platform: .macOS,
                       backend: .helperMKXP,
                       gameContentFingerprint: gameFingerprint,
                       engineSourceFingerprint: fingerprints.helper,
                       hostBuildFingerprint: fingerprints.host,
                       runtimeConfigurationFingerprint:
                        nativeAttestation.certificationFingerprint
                   )
               }) {
                turboCertificationPolicy = policy
                turboCertificationBlockReason =
                    "Turbo certificado listo"
                return
            }
        }

        guard prepared.environment["RPGMR_CERTIFICATION_CANDIDATE"] !=
                "1",
              prepared.environment["RPGMR_CERTIFICATION_STRICT"] != "1"
        else {
            turboCertificationBlockReason =
                "Turbo EXP está excluido en ejecuciones Strict/Candidate."
            return
        }
        let persistedExperimentalConsent =
            (try? MacTurboExperimentalConsentStore.loadConsent(
                for: request.gameID
            )) ?? nil
        guard prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_ADMITTED"
              ] == "1",
              let consent = persistedExperimentalConsent,
              let profileIdentifier = prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_PROFILE_IDENTIFIER"
              ],
              let launchProfileFingerprint = prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_LAUNCH_PROFILE_FINGERPRINT"
              ],
              MacTurboExperimentalConsent.isLowercaseSHA256(
                launchProfileFingerprint
              ),
              consent.maximumScale == .x125,
              consent.audioPolicy == .mutedOutput
        else { return }

        let appVersion = Self.mainBundleComponent(
            "CFBundleShortVersionString"
        )
        let buildNumber = Self.mainBundleComponent("CFBundleVersion")
        let identity = MacTurboExperimentalIdentity(
            gameID: request.gameID,
            engine: request.engine,
            profileIdentifier: profileIdentifier,
            launchProfileFingerprint: launchProfileFingerprint,
            selectedRunnerVariant: prepared.selectedRunnerVariant,
            gameContentFingerprint: gameFingerprint,
            helperExecutableFingerprint: fingerprints.helper,
            hostBuildFingerprint: fingerprints.host,
            appVersion: appVersion,
            buildNumber: buildNumber
        )
        let backupContractSatisfied =
            prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_BACKUP_VERIFIED"
            ] == "1" ||
            prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_NO_SAVE_STATE"
            ] == "1"
        guard consent.permits(identity: identity),
              backupContractSatisfied,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_CONSENT_ID"
              ] == consent.consentID.uuidString.lowercased(),
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_GAME_FINGERPRINT"
              ] == gameFingerprint,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_HELPER_FINGERPRINT"
              ] == fingerprints.helper,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_HOST_FINGERPRINT"
              ] == fingerprints.host,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_APP_VERSION"
              ] == appVersion,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_BUILD_NUMBER"
              ] == buildNumber,
              prepared.environment[
                "RPGMR_TURBO_EXPERIMENTAL_RUNNER_VARIANT"
              ] == prepared.selectedRunnerVariant.rawValue
        else {
            turboCertificationBlockReason =
                "La admisión Turbo EXP ya no coincide exactamente. Se mantiene ×1."
            return
        }

        currentExperimentalTurboConsent = consent
        currentExperimentalRuntimeConfigurationFingerprint =
            nativeAttestation.certificationFingerprint
        isExperimentalTurboAdmission = true
        turboCertificationBlockReason =
            "Turbo EXP listo · ×1,25 · audio silenciado"
    }

#if os(macOS)
    /// An embedded report is trusted only when the complete app bundle is
    /// signed by the same Apple Developer team as the official target.
    /// Re-signing the bundle with an unrelated valid certificate must not turn
    /// an attacker-supplied JSON file into a certification.
    nonisolated fileprivate static func mainBundleHasTrustedCodeSignature()
        -> Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(
            Bundle.main.bundleURL as CFURL,
            SecCSFlags(),
            &staticCode
        ) == errSecSuccess,
              let staticCode,
              SecStaticCodeCheckValidity(
                  staticCode,
                  SecCSFlags(
                      rawValue:
                          kSecCSStrictValidate |
                          kSecCSCheckNestedCode |
                          kSecCSCheckAllArchitectures
                  ),
                  nil
              ) == errSecSuccess
        else {
            return false
        }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &information
        ) == errSecSuccess,
              let dictionary = information as? [String: Any],
              let teamIdentifier =
                dictionary[kSecCodeInfoTeamIdentifier as String] as? String,
              teamIdentifier == "LW2LT28Z7R"
        else {
            return false
        }
        return true
    }
#endif

    public func applyControllerProfile(_ profile: ControllerProfile) {
        releaseAllHostControllerActions()
        currentControllerProfile = profile
        guard let data = try? JSONEncoder().encode(profile),
              let json = String(data: data, encoding: .utf8) else { return }
        _ = sendControl(.applyController, payload: ["profile": .string(json)])
    }

    private func appendDiagnostic(
        phase: RuntimeDiagnostics.Phase,
        severity: RuntimeDiagnostics.Severity,
        message: String,
        source: String,
        publishImmediately: Bool = false
    ) {
        appendDiagnostic(
            RuntimeDiagnostics(
                phase: phase,
                severity: severity,
                message: message,
                source: source
            ),
            publishImmediately: publishImmediately
        )
    }

    private func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, publishImmediately: Bool = false) {
        let launchScopedDiagnostic = diagnostic.launchID == nil ? diagnostic.forLaunch(launchID) : diagnostic
        recordLiveDiagnostic(launchScopedDiagnostic)
        enqueueDiagnosticForPersistence(launchScopedDiagnostic)
        scheduleSnapshotPublish(immediate: publishImmediately)
        scheduleDiagnosticsFlush()
    }

    func appendStreamData(
        _ data: Data,
        source: String,
        severity: RuntimeDiagnostics.Severity = .info
    ) {
        guard !data.isEmpty else {
            streamEOFSourceNames.insert(source)
            flushStreamDataRemainder(source: source, severity: severity)
            return
        }
        var buffered = streamDataRemainders.removeValue(forKey: source) ?? Data()
        buffered.append(data)
        while let newline = buffered.firstIndex(of: 0x0A) {
            var line = Data(buffered[..<newline])
            buffered.removeSubrange(buffered.startIndex...newline)
            if line.last == 0x0D {
                line.removeLast()
            }
            guard !line.isEmpty else { continue }
            consumeRuntimeOutput(
                String(decoding: line, as: UTF8.self),
                source: source,
                severity: severity
            )
        }
        if !buffered.isEmpty {
            if buffered.count > Self.maximumStreamDataRemainderBytes {
                let capturedBytes = buffered.count
                let boundedPrefix = buffered.prefix(Self.maximumStreamDataRemainderBytes)
                consumeRuntimeOutput(
                    String(decoding: boundedPrefix, as: UTF8.self),
                    source: source,
                    severity: severity
                )
                appendDiagnostic(
                    phase: .runtime,
                    severity: .error,
                    message: "runtime_stream_remainder_overflow source=\(source) captured_bytes=\(capturedBytes) limit_bytes=\(Self.maximumStreamDataRemainderBytes)",
                    source: "runtime_stream_remainder_overflow"
                )
            } else {
                streamDataRemainders[source] = buffered
            }
        }
    }

    @discardableResult
    func beginRuntimeStreamConsumption() -> AsyncStream<RuntimeStreamChunk>.Continuation {
        runtimeStreamContinuation?.finish()
        runtimeStreamConsumerTask?.cancel()

        var continuation: AsyncStream<RuntimeStreamChunk>.Continuation!
        let stream = AsyncStream<RuntimeStreamChunk> { createdContinuation in
            continuation = createdContinuation
        }
        runtimeStreamContinuation = continuation
        runtimeStreamConsumerTask = Task { @MainActor [weak self] in
            for await chunk in stream {
                guard let self, !Task.isCancelled else { return }
                self.appendStreamData(
                    chunk.data,
                    source: chunk.source,
                    severity: chunk.severity
                )
            }
        }
        return continuation
    }

    func yieldRuntimeStreamData(
        _ data: Data,
        source: String,
        severity: RuntimeDiagnostics.Severity = .info
    ) {
        runtimeStreamContinuation?.yield(
            RuntimeStreamChunk(data: data, source: source, severity: severity)
        )
    }

    func finishRuntimeStreamConsumption() async {
        runtimeStreamContinuation?.finish()
        runtimeStreamContinuation = nil
        if let runtimeStreamConsumerTask {
            await runtimeStreamConsumerTask.value
        }
        self.runtimeStreamConsumerTask = nil
    }

    private func flushStreamDataRemainder(
        source: String,
        severity: RuntimeDiagnostics.Severity
    ) {
        guard let remainder = streamDataRemainders.removeValue(forKey: source),
              !remainder.isEmpty else { return }
        consumeRuntimeOutput(
            String(decoding: remainder, as: UTF8.self),
            source: source,
            severity: severity
        )
    }

    private func flushAllStreamDataRemainders() {
        flushStreamDataRemainder(source: "mkxp-z.stdout", severity: .info)
        flushStreamDataRemainder(source: "mkxp-z.stderr", severity: .warning)
    }

    private func waitForRuntimeStreamEOF() async {
        let expectedSources: Set<String> = ["mkxp-z.stdout", "mkxp-z.stderr"]
        let pollNanoseconds: UInt64 = 10_000_000
        var remaining = streamEOFAwaitNanoseconds
        while !streamEOFSourceNames.isSuperset(of: expectedSources), remaining > 0 {
            let delay = min(pollNanoseconds, remaining)
            try? await Task.sleep(nanoseconds: delay)
            remaining -= delay
        }
        guard !streamEOFSourceNames.isSuperset(of: expectedSources) else { return }
        let missingSources = expectedSources.subtracting(streamEOFSourceNames).sorted().joined(separator: ",")
        appendDiagnostic(
            phase: .runtime,
            severity: .error,
            message: "runtime_stream_eof_timeout missing_sources=\(missingSources) timeout_ms=\(streamEOFAwaitNanoseconds / 1_000_000)",
            source: "runtime_stream_eof_timeout"
        )
    }

    func consumeRuntimeOutput(
        _ text: String,
        source: String = "mkxp-z.stdout",
        severity: RuntimeDiagnostics.Severity = .info
    ) {
        text
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .forEach { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if consumeControlEventIfPresent(trimmed, source: source) {
                    return
                }
                if trimmed == "RGSS Ruby telemetry: host_update_request game=pokemon_anil" {
                    if internalPrepared?.environment[
                        "MKXPZ_CERTIFIED_RUNTIME_PROFILE"
                    ] == "pokemon_anil" {
                        NotificationCenter.default.post(
                            name: .pokemonAnilUpdateRequested,
                            object: request.gameID
                        )
                        appendDiagnostic(
                            phase: .runtime,
                            severity: .info,
                            message: "host_update_request game=pokemon_anil",
                            source: "native_updater_bridge",
                            publishImmediately: true
                        )
                    } else {
                        appendDiagnostic(
                            phase: .runtime,
                            severity: .warning,
                            message: "host_update_request rejected profile_mismatch",
                            source: "native_updater_bridge_rejected",
                            publishImmediately: true
                        )
                    }
                    return
                }
                validateTelemetryEnvelope(in: trimmed, source: source)
                if let milestone = structuredStartupMilestone(from: trimmed) {
                    recordStartupMilestone(milestone, line: trimmed)
                    return
                }
                let classified = classifyRuntimeLog(line, fallbackSource: source, fallbackSeverity: severity)
                if shouldSuppressRuntimeDiagnostic(line, classifiedSource: classified.source) {
                    return
                }
                if classified.source == "rgss_fatal_error" {
                    fatalEngineError = trimmed.dropFirst(Self.fatalEngineErrorPrefix.count)
                        .trimmingCharacters(in: .whitespaces)
                    if fatalRuntimeScriptFailure == nil { fatalRuntimeScriptFailure = trimmed }
                }
                if classified.source == "rgss_script_exception",
                   fatalRuntimeScriptFailure == nil {
                    fatalRuntimeScriptFailure = trimmed
                    // The engine now waits on its error dialog. When the
                    // other Ruby is the fix, close this attempt right away.
                    if recordRubyRetryAdvice() {
                        Task { @MainActor [weak self] in
                            await self?.stop(reason: .runtimeFailure)
                        }
                    }
                }
                appendDiagnostic(
                    phase: .runtime,
                    severity: classified.severity,
                    message: line,
                    source: classified.source
                )
                if let milestone = inferredStartupMilestone(from: trimmed, classifiedSource: classified.source) {
                    recordStartupMilestone(milestone, line: trimmed)
                }
            }
    }

    private func consumeControlEventIfPresent(_ line: String, source: String) -> Bool {
        let prefix = "[[RPGMR_CONTROL]] "
        guard source == "mkxp-z.stdout", line.hasPrefix(prefix) else { return false }
        let payload = Data(line.dropFirst(prefix.count).utf8)
        do {
            let message = try RuntimeControlCodec.decodeLine(payload)
            guard message.gameID == request.gameID else {
                throw RuntimeControlProtocolError.wrongGame
            }
            _ = try message.validated(after: lastControlEventSequence)
            lastControlEventSequence = message.sequence
            lastControlEvent = message
            armPendingStartupRuntimeConfigAttestationWatchdogIfReady()
            _ = consumeRuntimeConfigAttestationEvent(message)
            consumeRuntimePauseEvent(message)
            consumeRuntimeTimeScaleEvent(message)
            consumeHostControllerEvent(message)
            consumePlayerControlEvent(message)
            if message.type == .settingsRequested {
                stopLaunchActivations()
                NotificationCenter.default.post(
                    name: .rgssRuntimeSettingsRequested,
                    object: request.gameID
                )
            }
            if message.type == .networkConsentRequested {
                let destination: String
                if case let .string(value)? = message.payload["destination"], !value.isEmpty {
                    destination = value
                } else {
                    destination = "internet"
                }
                requestNetworkConsent(destination: destination)
            }
            let controllerInventorySummary: String
            if message.type == .controllerInventory,
               case let .array(devices)? = message.payload["devices"] {
                let activeName = devices.compactMap { value -> String? in
                    guard case let .object(fields) = value,
                          case .bool(true)? = fields["active"],
                          case let .string(name)? = fields["name"]
                    else { return nil }
                    return name
                }.first ?? "none"
                let usedFallback: Bool
                if case let .bool(value)? = message.payload["usedFallback"] {
                    usedFallback = value
                } else {
                    usedFallback = false
                }
                controllerInventorySummary =
                    " devices=\(devices.count) active=\(activeName) fallback=\(usedFallback ? 1 : 0)"
            } else {
                controllerInventorySummary = ""
            }
            appendDiagnostic(
                phase: .runtime,
                severity: message.type == .error ? .error : .info,
                message: "control_event type=\(message.type.rawValue) sequence=\(message.sequence)\(controllerInventorySummary)",
                source: "runtime_control",
                publishImmediately: true
            )
        } catch {
            if let pauseCommandSequence =
                    pendingRuntimePauseConfirmation?
                        .commandSequence {
                failRuntimePauseConfirmation(
                    commandSequence: pauseCommandSequence,
                    reason:
                        "runtime_pause_control_order_failure",
                    requestResume: true
                )
            }
            if pendingRuntimeConfigAttestation != nil ||
                runtimeConfigAttestationAssembly != nil ||
                validatedRuntimeConfigAttestation != nil {
                revokeNativeRuntimeConfigAttestation(
                    reason: "runtime_config_attestation_control_order_failure"
                )
            }
            appendDiagnostic(
                phase: .runtime,
                severity: .error,
                message: "control_event_rejected error=\(error.localizedDescription)",
                source: "runtime_control",
                publishImmediately: true
            )
        }
        return true
    }

    @discardableResult
    private func consumeRuntimeConfigAttestationEvent(
        _ message: RuntimeControlMessage
    ) -> Bool {
        guard message.type == .state,
              case let .string(phase)? =
                message.payload["runtimeConfigAttestation"]
        else {
            return false
        }

        switch phase {
        case "begin":
            guard runtimeConfigAttestationAssembly == nil,
                  let generation = Self.exactUInt64(
                    message.payload["g"]
                  ),
                  generation > 0,
                  generation ==
                    (lastRuntimeConfigAttestationGeneration ?? 0) + 1,
                  Self.exactInt(
                    message.payload["s"]
                  ) == Self.runtimeConfigAttestationSchemaVersion,
                  case let .string(purpose)? =
                    message.payload["p"],
                  case let .string(challenge)? =
                    message.payload["c"],
                  let commandSequence = Self.exactUInt64(
                    message.payload["q"]
                  ),
                  let byteCount = Self.exactInt(
                    message.payload["n"]
                  ),
                  byteCount > 0,
                  byteCount <=
                    Self.maximumRuntimeConfigAttestationBytes,
                  let chunkCount = Self.exactInt(
                    message.payload["k"]
                  ),
                  chunkCount > 0,
                  chunkCount ==
                    (
                        byteCount +
                            Self.runtimeConfigAttestationChunkBytes - 1
                    ) / Self.runtimeConfigAttestationChunkBytes,
                  case let .string(algorithm)? =
                    message.payload["a"],
                  algorithm ==
                    Self.runtimeConfigAttestationAlgorithm,
                  case let .string(fingerprint)? =
                    message.payload["h"],
                  Self.isLowercaseSHA256(fingerprint),
                  case let .bool(sealed)? =
                    message.payload["z"],
                  let unsealedCount = Self.exactInt(
                    message.payload["u"]
                  ),
                  unsealedCount >= 0,
                  sealed == (unsealedCount == 0)
            else {
                revokeNativeRuntimeConfigAttestation(
                    reason: "runtime_config_attestation_malformed_begin"
                )
                return true
            }

            if purpose == "mutation" {
                guard commandSequence == 0,
                      challenge.isEmpty,
                      pendingRuntimeConfigAttestation == nil,
                      validatedRuntimeConfigAttestation != nil
                else {
                    revokeNativeRuntimeConfigAttestation(
                        reason:
                            "runtime_config_attestation_invalid_mutation_begin"
                    )
                    return true
                }
            } else {
                guard let pending = pendingRuntimeConfigAttestation,
                      pending.purpose == purpose,
                      pending.commandSequence == commandSequence,
                      pending.challenge == challenge
                else {
                    revokeNativeRuntimeConfigAttestation(
                        reason:
                            "runtime_config_attestation_unsolicited_begin"
                    )
                    return true
                }
            }

            runtimeConfigAttestationAssembly =
                RuntimeConfigAttestationAssembly(
                    generation: generation,
                    purpose: purpose,
                    commandSequence: commandSequence,
                    challenge: challenge,
                    byteCount: byteCount,
                    chunkCount: chunkCount,
                    algorithm: algorithm,
                    fingerprint: fingerprint,
                    sealed: sealed,
                    nextChunkIndex: 0,
                    data: Data()
                )
            armRuntimeConfigAttestationWatchdog(
                commandSequence: commandSequence,
                challenge: challenge
            )

        case "chunk":
            guard var assembly = runtimeConfigAttestationAssembly,
                  Self.exactUInt64(
                    message.payload["g"]
                  ) == assembly.generation,
                  let index = Self.exactInt(
                    message.payload["i"]
                  ),
                  index == assembly.nextChunkIndex,
                  index < assembly.chunkCount,
                  case let .string(encoded)? =
                    message.payload["d"],
                  let decoded = Data(base64Encoded: encoded),
                  !decoded.isEmpty,
                  decoded.count <=
                    Self.runtimeConfigAttestationChunkBytes,
                  assembly.data.count + decoded.count <=
                    assembly.byteCount
            else {
                revokeNativeRuntimeConfigAttestation(
                    reason:
                        "runtime_config_attestation_out_of_order_chunk"
                )
                return true
            }
            assembly.data.append(decoded)
            assembly.nextChunkIndex += 1
            runtimeConfigAttestationAssembly = assembly
            if let pending = pendingRuntimeConfigAttestation {
                armRuntimeConfigAttestationWatchdog(
                    commandSequence: pending.commandSequence,
                    challenge: pending.challenge
                )
            }

        case "end":
            guard let assembly = runtimeConfigAttestationAssembly,
                  Self.exactUInt64(
                    message.payload["g"]
                  ) == assembly.generation,
                  Self.exactInt(
                    message.payload["k"]
                  ) == assembly.chunkCount,
                  case let .string(fingerprint)? =
                    message.payload["h"],
                  fingerprint == assembly.fingerprint,
                  assembly.nextChunkIndex == assembly.chunkCount,
                  assembly.data.count == assembly.byteCount,
                  Self.runtimeConfigAttestationSHA256(
                    assembly.data
                  ) ==
                    assembly.fingerprint,
                  Self.validateCanonicalRuntimeConfigAttestation(
                    assembly.data,
                    expectedSealed: assembly.sealed
                  )
            else {
                revokeNativeRuntimeConfigAttestation(
                    reason:
                        "runtime_config_attestation_invalid_end"
                )
                return true
            }

            runtimeConfigAttestationAssembly = nil
            lastRuntimeConfigAttestationGeneration =
                assembly.generation
            if assembly.purpose == "mutation" {
                revokeNativeRuntimeConfigAttestation(
                    reason:
                        "runtime_config_attestation_runtime_mutation"
                )
                return true
            }
            guard let pending = pendingRuntimeConfigAttestation,
                  pending.commandSequence ==
                    assembly.commandSequence,
                  pending.challenge == assembly.challenge,
                  pending.purpose == assembly.purpose
            else {
                revokeNativeRuntimeConfigAttestation(
                    reason:
                        "runtime_config_attestation_uncorrelated"
                )
                return true
            }
            guard assembly.sealed else {
                let unsealedDependencies =
                    Self.runtimeConfigUnsealedDependencies(
                        assembly.data
                    )
                appendDiagnostic(
                    phase: .runtime,
                    severity: .error,
                    message:
                        "runtime_config_attestation_unsealed dependencies=\(unsealedDependencies.isEmpty ? "unknown" : unsealedDependencies.joined(separator: ","))",
                    source: "runtime_control",
                    publishImmediately: true
                )
                revokeNativeRuntimeConfigAttestation(
                    reason:
                        "runtime_config_dependency_unsealed"
                )
                return true
            }

            switch assembly.purpose {
            case "startup":
                guard validatedRuntimeConfigAttestation == nil,
                      pending.expectedFingerprint == nil
                else {
                    revokeNativeRuntimeConfigAttestation(
                        reason:
                            "runtime_config_attestation_duplicate_startup"
                    )
                    return true
                }
                validatedRuntimeConfigAttestation =
                    ValidatedRuntimeConfigAttestation(
                        generation: assembly.generation,
                        fingerprint: assembly.fingerprint,
                        certificationFingerprint:
                            TurboRuntimeConfigurationIdentity.fingerprint(
                                fields: [
                                    "nativeAttestationSchemaVersion":
                                        String(
                                            Self.runtimeConfigAttestationSchemaVersion
                                        ),
                                    "nativeCanonicalRepresentation":
                                        String(
                                            decoding: assembly.data,
                                            as: UTF8.self
                                        )
                                ]
                            ),
                        canonicalJSON: assembly.data
                    )
                pendingRuntimeConfigAttestation = nil
                cancelRuntimeConfigAttestationWatchdog()
                Task { @MainActor [weak self] in
                    await self?.refreshTurboCertification()
                }

            case "preflight":
                guard let baseline =
                        validatedRuntimeConfigAttestation,
                      pending.expectedFingerprint ==
                        baseline.fingerprint,
                      assembly.fingerprint ==
                        baseline.fingerprint
                else {
                    revokeNativeRuntimeConfigAttestation(
                        reason:
                            "runtime_config_attestation_preflight_changed"
                    )
                    return true
                }
                if let superseded = supersededRuntimeConfigPreflight,
                   superseded.preflightCommandSequence ==
                    assembly.commandSequence,
                   superseded.challenge == assembly.challenge,
                   superseded.resetCommandSequence > 0,
                   (
                    (
                        pendingTimeScaleCommandSequence ==
                            superseded.resetCommandSequence &&
                            pendingTimeScaleCommandScale == .normal
                    ) ||
                        (
                            superseded.resetAcknowledged &&
                                pendingTimeScaleCommandSequence == nil &&
                                pendingTimeScaleCommandScale == nil &&
                                !isRuntimeTimeScaleCommandPending &&
                                requestedRuntimeTimeScale == .normal &&
                                effectiveRuntimeTimeScale == .normal
                        )
                   ) {
                    // Validate and consume the exact obsolete preflight, but do
                    // not attach it to the x1 command and never make its later
                    // turbo state/ACK eligible for completion.
                    supersededRuntimeConfigPreflight = nil
                } else {
                    guard pendingTimeScaleCommandSequence ==
                            assembly.commandSequence,
                          pendingTimeScaleRequiresRuntimeConfigAttestation
                    else {
                        revokeNativeRuntimeConfigAttestation(
                            reason:
                                "runtime_config_attestation_preflight_changed"
                        )
                        return true
                    }
                    pendingTimeScaleRuntimeConfigAttestationGeneration =
                        assembly.generation
                }
                pendingRuntimeConfigAttestation = nil
                cancelRuntimeConfigAttestationWatchdog()

            default:
                revokeNativeRuntimeConfigAttestation(
                    reason:
                        "runtime_config_attestation_unknown_purpose"
                )
            }

        default:
            revokeNativeRuntimeConfigAttestation(
                reason: "runtime_config_attestation_unknown_phase"
            )
        }
        return true
    }

    private static func validateCanonicalRuntimeConfigAttestation(
        _ data: Data,
        expectedSealed: Bool
    ) -> Bool {
        guard data.count <= maximumRuntimeConfigAttestationBytes,
              let root = try? JSONSerialization.jsonObject(
                with: data,
                options: []
              ) as? [String: Any],
              root["schemaVersion"] as? Int ==
                runtimeConfigAttestationSchemaVersion,
              root["fingerprintAlgorithm"] as? String ==
                runtimeConfigAttestationAlgorithm,
              root["rawConfig"] is [String: Any],
              root["effective"] is [String: Any],
              root["dependencies"] is [Any],
              root["allExternalDependenciesSealed"] as? Bool ==
                expectedSealed,
              let unsealed =
                root["unsealedExternalDependencies"] as? [Any]
        else {
            return false
        }
        return expectedSealed ? unsealed.isEmpty : !unsealed.isEmpty
    }

    private static func runtimeConfigUnsealedDependencies(
        _ data: Data
    ) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(
                with: data,
                options: []
              ) as? [String: Any],
              let values =
                root["unsealedExternalDependencies"] as? [String]
        else {
            return []
        }
        return Array(values.prefix(32))
    }

    private static func exactInt(
        _ value: RuntimeControlJSONValue?
    ) -> Int? {
        guard case let .number(rawValue)? = value,
              rawValue.isFinite,
              rawValue.rounded(.towardZero) == rawValue,
              rawValue >= Double(Int.min),
              rawValue <= Double(Int.max)
        else {
            return nil
        }
        return Int(rawValue)
    }

    private static func isLowercaseSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            ($0 >= 48 && $0 <= 57) ||
                ($0 >= 97 && $0 <= 102)
        }
    }

    private static func runtimeConfigAttestationSHA256(
        _ data: Data
    ) -> String {
        SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private func consumeRuntimeTimeScaleEvent(_ message: RuntimeControlMessage) {
        switch message.type {
        case .state:
            let hasTimeScaleState =
                message.payload["requestedTimeScaleMilliscale"] != nil ||
                message.payload["effectiveTimeScaleMilliscale"] != nil
            guard hasTimeScaleState else { return }
            guard message.payload["timeScaleApplied"] == .bool(true),
                  let commandSequence = Self.exactUInt64(
                      message.payload["commandSequence"]
                  ),
                  let generation = Self.exactUInt64(
                      message.payload["generation"]
                  ),
                  generation > 0,
                  let requested = Self.runtimeTimeScale(
                message.payload["requestedTimeScaleMilliscale"]
            ), let effective = Self.runtimeTimeScale(
                message.payload["effectiveTimeScaleMilliscale"]
            ) else {
                failClosedRuntimeTimeScaleReadback(reason: "malformed_time_scale_state")
                return
            }

            if case let .string(resetReason)? =
                    message.payload["timeScaleResetReason"] {
                guard !resetReason.isEmpty,
                      commandSequence == 0,
                      requested == .normal,
                      effective == .normal
                else {
                    failClosedRuntimeTimeScaleReadback(
                        reason: "invalid_time_scale_safety_reset"
                    )
                    return
                }
                cancelTimeScaleCommandWatchdog()
                pendingTimeScaleCommandSequence = nil
                pendingTimeScaleCommandScale = nil
                pendingTimeScaleAppliedGeneration = nil
                pendingTimeScaleRuntimeConfigAttestationGeneration = nil
                pendingTimeScaleRequiresRuntimeConfigAttestation = false
                isRuntimeTimeScaleCommandPending = false
                requestedRuntimeTimeScale = .normal
                effectiveRuntimeTimeScale = .normal
                turboWasActivatedByHostController = false
                runtimeTimeScaleRejectionReason = resetReason
                if isUniversalTurboAdmission {
                    universalTurboStatusMessage =
                        "Turbo OFF · restaurado a ×1 por \(resetReason)."
                }
                appendDiagnostic(
                    phase: .runtime,
                    severity: .warning,
                    message:
                        "time_scale_safety_reset reason=\(resetReason) generation=\(generation)",
                    source: "runtime_control",
                    publishImmediately: true
                )
                return
            }

            guard commandSequence > 0 else {
                failClosedRuntimeTimeScaleReadback(
                    reason: "uncorrelated_time_scale_state"
                )
                return
            }
            requestedRuntimeTimeScale = requested
            effectiveRuntimeTimeScale = effective
            guard let pendingSequence = pendingTimeScaleCommandSequence,
                  let pendingScale = pendingTimeScaleCommandScale,
                  commandSequence == pendingSequence
            else {
                if effective != .normal &&
                    pendingTimeScaleCommandScale != .normal {
                    failClosedRuntimeTimeScaleReadback(
                        reason: "unexpected_time_scale_generation"
                    )
                }
                return
            }
            guard requested == effective,
                  requested == pendingScale || requested == .normal
            else {
                failClosedRuntimeTimeScaleReadback(
                    reason: "mismatched_time_scale_state"
                )
                return
            }
            if pendingTimeScaleRequiresRuntimeConfigAttestation {
                guard let attestationGeneration =
                        pendingTimeScaleRuntimeConfigAttestationGeneration,
                      Self.exactUInt64(
                        message.payload[
                            "rcag"
                        ]
                      ) == attestationGeneration,
                      case let .string(attestationFingerprint)? =
                        message.payload[
                            "rcah"
                        ],
                      attestationFingerprint ==
                        validatedRuntimeConfigAttestation?
                            .fingerprint
                else {
                    failClosedRuntimeTimeScaleReadback(
                        reason:
                            "time_scale_state_before_native_attestation"
                    )
                    return
                }
            }
            pendingTimeScaleAppliedGeneration = generation
            runtimeTimeScaleRejectionReason = nil

        case .acknowledged:
            guard message.payload["command"] ==
                .string(RuntimeControlMessageType.applyTimeScale.rawValue) else { return }
            guard let pendingSequence = pendingTimeScaleCommandSequence,
                  Self.exactUInt64(
                      message.payload["commandSequence"]
                  ) == pendingSequence
            else {
                return
            }
            guard let pendingScale = pendingTimeScaleCommandScale,
                  let appliedGeneration =
                    pendingTimeScaleAppliedGeneration,
                  Self.exactUInt64(
                      message.payload["generation"]
                  ) == appliedGeneration,
                  message.payload["timeScaleApplied"] == .bool(true)
            else {
                failClosedRuntimeTimeScaleReadback(
                    reason: "unconfirmed_time_scale_ack"
                )
                return
            }
            if pendingTimeScaleRequiresRuntimeConfigAttestation {
                guard let attestationGeneration =
                        pendingTimeScaleRuntimeConfigAttestationGeneration,
                      Self.exactUInt64(
                        message.payload[
                            "rcag"
                        ]
                      ) == attestationGeneration,
                      case let .string(attestationFingerprint)? =
                        message.payload[
                            "rcah"
                        ],
                      attestationFingerprint ==
                        validatedRuntimeConfigAttestation?
                            .fingerprint
                else {
                    failClosedRuntimeTimeScaleReadback(
                        reason:
                            "time_scale_ack_without_native_attestation"
                    )
                    return
                }
            }
            guard let requested = Self.runtimeTimeScale(
                message.payload["requestedMilliscale"]
            ), let effective = Self.runtimeTimeScale(
                message.payload["effectiveMilliscale"]
            ) else {
                failClosedRuntimeTimeScaleReadback(reason: "malformed_time_scale_ack")
                return
            }
            guard requested == pendingScale,
                  effective == pendingScale
            else {
                failClosedRuntimeTimeScaleReadback(
                    reason: "mismatched_time_scale_ack"
                )
                return
            }
            cancelTimeScaleCommandWatchdog()
            requestedRuntimeTimeScale = requested
            effectiveRuntimeTimeScale = effective
            if effective == .normal,
               var superseded = supersededRuntimeConfigPreflight,
               superseded.resetCommandSequence == pendingSequence {
                // Native emission is FIFO, so this normally follows the old
                // preflight end. Retain the proof defensively in case a future
                // transport presents the already-confirmed x1 first.
                superseded.resetAcknowledged = true
                supersededRuntimeConfigPreflight = superseded
            }
            if effective == .normal,
               helperMayHaveLeftNormalTimeScale,
               !helperTimeScaleReadbackWasRejected,
               supersededRuntimeConfigPreflight == nil,
               pendingRuntimeConfigAttestation?.purpose != "preflight" {
                // Commands are applied in FIFO order and only a host command
                // moves the pacer, so a confirmed x1 with nothing behind it
                // leaves the helper on ×1 until the next turbo request.
                helperMayHaveLeftNormalTimeScale = false
                helperTimeScaleReturnedToNormal = true
                appendDiagnostic(
                    phase: .runtime,
                    severity: .info,
                    message:
                        "time_scale_normal_confirmed action=lenient_reset_deadline sequence=\(pendingSequence)",
                    source: "runtime_control"
                )
            }
            pendingTimeScaleCommandSequence = nil
            pendingTimeScaleCommandScale = nil
            pendingTimeScaleAppliedGeneration = nil
            pendingTimeScaleRuntimeConfigAttestationGeneration = nil
            pendingTimeScaleRequiresRuntimeConfigAttestation = false
            isRuntimeTimeScaleCommandPending = false
            runtimeTimeScaleRejectionReason = nil
            if effective == .normal {
                turboWasActivatedByHostController = false
                if isUniversalTurboAdmission {
                    universalTurboStatusMessage =
                        "Turbo universal OFF · ×1 confirmado por el helper."
                }
            } else {
                turboCertificationBlockReason = "Activo"
                if isUniversalTurboAdmission {
                    universalTurboStatusMessage =
                        "Turbo universal ON · \(effective.displayName) confirmado por ACK y readback."
                }
            }

        case .error:
            guard message.payload["command"] ==
                .string(RuntimeControlMessageType.applyTimeScale.rawValue) else { return }
            guard let pendingSequence = pendingTimeScaleCommandSequence,
                  Self.exactUInt64(
                      message.payload["commandSequence"]
                  ) == pendingSequence
            else {
                return
            }
            guard let pendingScale = pendingTimeScaleCommandScale,
                  let appliedGeneration =
                    pendingTimeScaleAppliedGeneration,
                  Self.exactUInt64(
                      message.payload["generation"]
                  ) == appliedGeneration,
                  message.payload["timeScaleApplied"] == .bool(true),
                  Self.runtimeTimeScale(
                      message.payload["requestedMilliscale"]
                  ) == pendingScale,
                  Self.runtimeTimeScale(
                      message.payload["effectiveMilliscale"]
                  ) == .normal
            else {
                failClosedRuntimeTimeScaleReadback(
                    reason: "unconfirmed_time_scale_error"
                )
                return
            }
            if pendingTimeScaleRequiresRuntimeConfigAttestation {
                guard let attestationGeneration =
                        pendingTimeScaleRuntimeConfigAttestationGeneration,
                      Self.exactUInt64(
                        message.payload[
                            "rcag"
                        ]
                      ) == attestationGeneration,
                      case let .string(attestationFingerprint)? =
                        message.payload[
                            "rcah"
                        ],
                      attestationFingerprint ==
                        validatedRuntimeConfigAttestation?
                            .fingerprint
                else {
                    failClosedRuntimeTimeScaleReadback(
                        reason:
                            "time_scale_error_without_native_attestation"
                    )
                    return
                }
            }
            cancelTimeScaleCommandWatchdog()
            requestedRuntimeTimeScale = .normal
            effectiveRuntimeTimeScale = .normal
            pendingTimeScaleCommandSequence = nil
            pendingTimeScaleCommandScale = nil
            pendingTimeScaleAppliedGeneration = nil
            pendingTimeScaleRuntimeConfigAttestationGeneration = nil
            pendingTimeScaleRequiresRuntimeConfigAttestation = false
            isRuntimeTimeScaleCommandPending = false
            turboWasActivatedByHostController = false
            if case let .string(reason)? = message.payload["reason"] {
                runtimeTimeScaleRejectionReason = reason
            } else {
                runtimeTimeScaleRejectionReason = "time_scale_rejected"
            }
            if isUniversalTurboAdmission {
                universalTurboStatusMessage =
                    "Turbo universal OFF · el helper rechazó la solicitud y confirmó ×1."
            }

        default:
            break
        }
    }

    /// Deterministic protocol seam used by unit tests without spawning mkxp-z.
    ///
    /// This remains internal in every configuration. Release test bundles are
    /// compiled with `-enable-testing` but not with the `DEBUG` condition, so
    /// hiding the seam behind `#if DEBUG` made the safety protocol impossible
    /// to validate against the optimized runtime that is actually shipped.
    func primeTimeScaleCommandForTesting(
        sequence: UInt64,
        scale: GameTimeScale,
        requiresRuntimeConfigAttestation: Bool = false,
        armWatchdog: Bool = false
    ) {
        cancelTimeScaleCommandWatchdog()
        pendingTimeScaleCommandSequence = sequence
        pendingTimeScaleCommandScale = scale
        pendingTimeScaleAppliedGeneration = nil
        pendingTimeScaleRuntimeConfigAttestationGeneration = nil
        pendingTimeScaleRequiresRuntimeConfigAttestation =
            requiresRuntimeConfigAttestation
        if scale != .normal {
            helperMayHaveLeftNormalTimeScale = true
        }
        requestedRuntimeTimeScale = scale
        effectiveRuntimeTimeScale = .normal
        isRuntimeTimeScaleCommandPending = true
        runtimeTimeScaleRejectionReason = nil
        if armWatchdog {
            armTimeScaleCommandWatchdog(
                sequence: sequence,
                requestedScale: scale
            )
        }
    }

    func primeRuntimeConfigAttestationForTesting(
        commandSequence: UInt64,
        challenge: String,
        purpose: String,
        expectedFingerprint: String? = nil
    ) {
        pendingRuntimeConfigAttestation =
            PendingRuntimeConfigAttestation(
                commandSequence: commandSequence,
                challenge: challenge,
                purpose: purpose,
                expectedFingerprint: expectedFingerprint
            )
    }

    func supersedePendingPreflightWithNormalResetForTesting(
        resetCommandSequence: UInt64
    ) {
        guard var candidate = normalResetSupersessionCandidate() else {
            return
        }
        candidate.resetCommandSequence = resetCommandSequence
        candidate.resetAcknowledged = false
        supersededRuntimeConfigPreflight = candidate
        cancelRuntimeConfigAttestationWatchdog()
        pendingTimeScaleCommandSequence = resetCommandSequence
        pendingTimeScaleCommandScale = .normal
        pendingTimeScaleAppliedGeneration = nil
        pendingTimeScaleRuntimeConfigAttestationGeneration = nil
        pendingTimeScaleRequiresRuntimeConfigAttestation = false
        requestedRuntimeTimeScale = .normal
        isRuntimeTimeScaleCommandPending = true
    }

    var validatedRuntimeConfigAttestationFingerprintForTesting:
        String? {
        validatedRuntimeConfigAttestation?.fingerprint
    }

    var validatedRuntimeConfigAttestationCertificationFingerprintForTesting:
        String? {
        validatedRuntimeConfigAttestation?
            .certificationFingerprint
    }

    func setHelperCapabilitiesForTesting(_ capabilities: Set<String>) {
        helperCapabilities = capabilities
    }

    var runtimeConfigAttestationRevokedForTesting: Bool {
        runtimeConfigAttestationRevoked
    }

    var pendingTimeScaleCommandSequenceForTesting: UInt64? {
        pendingTimeScaleCommandSequence
    }

    var helperMayHaveLeftNormalTimeScaleForTesting: Bool {
        helperMayHaveLeftNormalTimeScale
    }

    var supersededRuntimeConfigResetSequenceForTesting: UInt64? {
        supersededRuntimeConfigPreflight?.resetCommandSequence
    }

    var pendingRuntimePauseCommandSequenceForTesting: UInt64? {
        pendingRuntimePauseConfirmation?.commandSequence
    }

    var runtimePausedForSettingsForTesting: Bool {
        runtimePausedForSettings
    }

    var runtimePauseConfirmationFailureReasonForTesting: String? {
        runtimePauseConfirmationFailureReason
    }

    private func revokeNativeRuntimeConfigAttestation(
        reason: String
    ) {
        guard !runtimeConfigAttestationRevoked else { return }
        let mustResetTimeScale =
            pendingTimeScaleCommandScale != nil ||
            requestedRuntimeTimeScale != .normal ||
            effectiveRuntimeTimeScale != .normal
        runtimeConfigAttestationRevoked = true
        validatedRuntimeConfigAttestation = nil
        pendingRuntimeConfigAttestation = nil
        supersededRuntimeConfigPreflight = nil
        runtimeConfigAttestationAssembly = nil
        cancelRuntimeConfigAttestationWatchdog()
        turboActivationGeneration &+= 1
        turboCertificationPolicy = nil
        isExperimentalTurboAdmission = false
        currentExperimentalTurboConsent = nil
        currentExperimentalRuntimeConfigurationFingerprint = nil
        currentTurboGameFingerprint = nil
        currentTurboHelperFingerprint = nil
        currentTurboHostFingerprint = nil
        if universalTurboAdmission != nil {
            universalTurboAdmission = nil
            universalTurboStatusMessage =
                "Turbo universal deshabilitado: la atestación nativa fue revocada (\(reason))."
        }
        turboCertificationBlockReason =
            "Atestación nativa revocada: \(reason)"
        appendDiagnostic(
            phase: .runtime,
            severity: .error,
            message:
                "runtime_config_attestation_revoked reason=\(reason)",
            source: "runtime_control",
            publishImmediately: true
        )
        if mustResetTimeScale {
            failClosedRuntimeTimeScaleReadback(reason: reason)
        }
    }

    private func armRuntimeConfigAttestationWatchdog(
        commandSequence: UInt64,
        challenge: String
    ) {
        cancelRuntimeConfigAttestationWatchdog()
        let delay = runtimeConfigAttestationIdleTimeoutNanoseconds
        runtimeConfigAttestationWatchdogTask =
            Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(
                        nanoseconds: delay
                    )
                } catch {
                    return
                }
                guard let self,
                      let pending =
                        self.pendingRuntimeConfigAttestation,
                      pending.commandSequence == commandSequence,
                      pending.challenge == challenge
                else {
                    return
                }
                self.revokeNativeRuntimeConfigAttestation(
                    reason:
                        "runtime_config_attestation_timeout"
                )
            }
    }

    /// A startup challenge is written as soon as the child process exists, but
    /// the pipe can legitimately remain unread while a real game initializes
    /// SDL and the RGSS runtime. Start the deadline only after native output
    /// proves that the control path is alive (or renderer readiness does so).
    /// No trust is granted while this timer is unarmed.
    private func armPendingStartupRuntimeConfigAttestationWatchdogIfReady() {
        guard runtimeConfigAttestationWatchdogTask == nil,
              runtimeConfigAttestationAssembly == nil,
              let pending = pendingRuntimeConfigAttestation,
              pending.purpose == "startup"
        else {
            return
        }
        armRuntimeConfigAttestationWatchdog(
            commandSequence: pending.commandSequence,
            challenge: pending.challenge
        )
    }

    private func cancelRuntimeConfigAttestationWatchdog() {
        runtimeConfigAttestationWatchdogTask?.cancel()
        runtimeConfigAttestationWatchdogTask = nil
    }

    private func resetRuntimeConfigAttestationTracking() {
        cancelRuntimeConfigAttestationWatchdog()
        pendingRuntimeConfigAttestation = nil
        supersededRuntimeConfigPreflight = nil
        runtimeConfigAttestationAssembly = nil
        validatedRuntimeConfigAttestation = nil
        lastRuntimeConfigAttestationGeneration = nil
        runtimeConfigAttestationRevoked = false
        pendingTimeScaleRuntimeConfigAttestationGeneration = nil
        pendingTimeScaleRequiresRuntimeConfigAttestation = false
    }

    private func failClosedRuntimeTimeScaleReadback(reason: String) {
        let failedScale = pendingTimeScaleCommandScale
        cancelTimeScaleCommandWatchdog()
        requestedRuntimeTimeScale = .normal
        pendingTimeScaleCommandSequence = nil
        pendingTimeScaleCommandScale = nil
        pendingTimeScaleAppliedGeneration = nil
        pendingTimeScaleRuntimeConfigAttestationGeneration = nil
        pendingTimeScaleRequiresRuntimeConfigAttestation = false
        isRuntimeTimeScaleCommandPending = false
        turboWasActivatedByHostController = false
        runtimeTimeScaleRejectionReason = reason
        // A helper whose readback was rejected may be on any factor, and its
        // later x1 confirmations are not trusted to say otherwise.
        helperMayHaveLeftNormalTimeScale = true
        helperTimeScaleReadbackWasRejected = true
        if isUniversalTurboAdmission {
            universalTurboStatusMessage =
                "Turbo universal OFF por error \(reason); solicitando restauración de emergencia a ×1."
        }
        appendDiagnostic(
            phase: .runtime,
            severity: .error,
            message: "time_scale_readback_rejected reason=\(reason)",
            source: "runtime_control",
            publishImmediately: true
        )
        if failedScale == .normal {
            terminateAfterUnconfirmedTimeScaleReset(reason: reason)
        } else {
            beginEmergencyNormalTimeScaleReset(reason: reason)
        }
    }

    private func armTimeScaleCommandWatchdog(
        sequence: UInt64,
        requestedScale: GameTimeScale
    ) {
        cancelTimeScaleCommandWatchdog()
        // mkxp-z applies a time-scale command inside Graphics.update, so it
        // cannot confirm one before the game draws its first frame, and big
        // games take seconds to get there. Until then the helper is still on
        // its ×1 start-up clock (no other factor has been sent to it, and
        // isRuntimeReadyForHostTimeScale keeps turbo closed), so an
        // unconfirmed x1 reset is not a safety problem yet. Its deadline
        // starts at the first frame instead. Turbo commands, the emergency
        // reset, and any reset sent while turbo may still be active keep
        // their fail-closed deadline from now.
        // The same holds during play: a game that stays in Ruby for seconds
        // (map load, save, compile) cannot confirm a focus-loss or settings
        // reset either, so on a helper that is known to be on ×1 (never left
        // it, or its last x1 was confirmed) the deadline only reports it and
        // the reset stays pending, which keeps turbo closed.
        if requestedScale == .normal,
           !helperMayHaveLeftNormalTimeScale,
           internalLogSummary.firstFramePresentedAt == nil {
            appendDiagnostic(
                phase: .runtime,
                severity: .info,
                message:
                    "time_scale_reset_deadline_deferred reason=awaiting_first_frame sequence=\(sequence)",
                source: "runtime_control"
            )
            return
        }
        let delay = timeScaleCommandTimeoutNanoseconds
        timeScaleCommandWatchdogTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }
            guard let self,
                  self.pendingTimeScaleCommandSequence == sequence,
                  self.pendingTimeScaleCommandScale == requestedScale
            else {
                return
            }
            if requestedScale == .normal,
               !self.helperMayHaveLeftNormalTimeScale {
                let helperState =
                    self.helperTimeScaleReturnedToNormal
                        ? "confirmed_normal"
                        : "never_left_normal"
                self.appendDiagnostic(
                    phase: .runtime,
                    severity: .warning,
                    message:
                        "time_scale_reset_slow reason=unconfirmed_after_deadline action=keep_helper helper=\(helperState) sequence=\(sequence)",
                    source: "runtime_control"
                )
            } else if requestedScale == .normal {
                self.failClosedRuntimeTimeScaleReadback(
                    reason: "time_scale_reset_timeout"
                )
            } else {
                self.failClosedRuntimeTimeScaleReadback(
                    reason: "time_scale_ack_timeout"
                )
            }
        }
    }

    private func cancelTimeScaleCommandWatchdog() {
        timeScaleCommandWatchdogTask?.cancel()
        timeScaleCommandWatchdogTask = nil
    }

    /// Starts the deadline of an x1 reset that was deferred because it was
    /// sent before the first frame (usually the launch-time reset). From here
    /// on the helper drains its commands every frame, so the normal timeout
    /// applies again (on a helper that never left ×1 it only reports).
    private func armDeferredTimeScaleResetWatchdogIfNeeded() {
        guard lifecycleStage == .started,
              timeScaleCommandWatchdogTask == nil,
              let sequence = pendingTimeScaleCommandSequence,
              pendingTimeScaleCommandScale == .normal
        else {
            return
        }
        appendDiagnostic(
            phase: .runtime,
            severity: .info,
            message:
                "time_scale_reset_deadline_started reason=first_frame_presented sequence=\(sequence)",
            source: "runtime_control"
        )
        armTimeScaleCommandWatchdog(
            sequence: sequence,
            requestedScale: .normal
        )
    }

    private func beginEmergencyNormalTimeScaleReset(reason: String) {
        guard let sequence = sendControlSequence(
            .applyTimeScale,
            payload: [
                "milliscale":
                    .number(Double(GameTimeScale.normal.rawValue))
            ]
        ) else {
            terminateAfterUnconfirmedTimeScaleReset(reason: reason)
            return
        }
        pendingTimeScaleCommandSequence = sequence
        pendingTimeScaleCommandScale = .normal
        pendingTimeScaleAppliedGeneration = nil
        pendingTimeScaleRuntimeConfigAttestationGeneration = nil
        pendingTimeScaleRequiresRuntimeConfigAttestation = false
        isRuntimeTimeScaleCommandPending = true
        armTimeScaleCommandWatchdog(
            sequence: sequence,
            requestedScale: .normal
        )
    }

    private func terminateAfterUnconfirmedTimeScaleReset(reason: String) {
        cancelTimeScaleCommandWatchdog()
        pendingTimeScaleCommandSequence = nil
        pendingTimeScaleCommandScale = nil
        pendingTimeScaleAppliedGeneration = nil
        pendingTimeScaleRuntimeConfigAttestationGeneration = nil
        pendingTimeScaleRequiresRuntimeConfigAttestation = false
        isRuntimeTimeScaleCommandPending = false
        appendDiagnostic(
            phase: .runtime,
            severity: .error,
            message:
                "time_scale_reset_unconfirmed reason=\(reason) action=terminate_helper",
            source: "runtime_control",
            publishImmediately: true
        )
#if os(macOS)
        guard currentProcessIdentifier != nil else { return }
        Task { @MainActor [weak self] in
            await self?.stop(reason: .runtimeFailure)
        }
#endif
    }

    private func resetRuntimeTimeScaleTracking() {
        cancelTimeScaleCommandWatchdog()
        requestedRuntimeTimeScale = .normal
        effectiveRuntimeTimeScale = .normal
        pendingTimeScaleCommandSequence = nil
        pendingTimeScaleCommandScale = nil
        pendingTimeScaleAppliedGeneration = nil
        pendingTimeScaleRuntimeConfigAttestationGeneration = nil
        pendingTimeScaleRequiresRuntimeConfigAttestation = false
        isRuntimeTimeScaleCommandPending = false
        runtimeTimeScaleRejectionReason = nil
        turboWasActivatedByHostController = false
        helperMayHaveLeftNormalTimeScale = false
        helperTimeScaleReadbackWasRejected = false
        helperTimeScaleReturnedToNormal = false
    }

    private func consumeHostControllerEvent(
        _ message: RuntimeControlMessage
    ) {
        switch message.type {
        case .controllerCapture:
            guard let source = Self.controllerInputSource(
                message.payload["source"]
            ), case let .number(rawValue)? = message.payload["value"],
                  rawValue.isFinite
            else {
                releaseAllHostControllerActions()
                return
            }
            hostControllerValues[source.physicalIdentity] =
                min(max(rawValue, 0), 1)
            refreshHostControllerActions()

        case .controllerInventory:
            // A new inventory is also emitted after disconnect/reselection.
            // Never leave a momentary or toggled host control armed across it.
            releaseAllHostControllerActions()

        default:
            break
        }
    }

    private func refreshHostControllerActions() {
        guard let profile = currentControllerProfile else {
            releaseAllHostControllerActions()
            return
        }
        let bindings = profile.hostBindings(
            for: profile.selectedDeviceGUID
        )
        var nextActions: Set<HostControlAction> = []
        for binding in bindings where binding.sources.contains(where: {
            source in
            let threshold: Double
            switch source {
            case .button, .hat:
                threshold = 0.5
            case let .axis(_, _, deadZone, configuredThreshold, _):
                threshold = max(deadZone, configuredThreshold)
            }
            return (
                hostControllerValues[
                    Self.effectiveControllerIdentity(for: source)
                ] ?? 0
            ) >= threshold
        }) {
            nextActions.insert(binding.action)
        }

        for action in activeHostControllerActions.subtracting(nextActions) {
            handleHostControllerAction(action, isPressed: false)
        }
        for action in nextActions.subtracting(activeHostControllerActions) {
            handleHostControllerAction(action, isPressed: true)
        }
        activeHostControllerActions = nextActions
    }

    private func handleHostControllerAction(
        _ action: HostControlAction,
        isPressed: Bool
    ) {
        guard action == .appTurbo else { return }
        switch fastForwardControllerMode {
        case .hold:
            isFastForwardHeld = isPressed
            reconcileFastForward()
        case .toggle:
            if isPressed { toggleFastForward() }
        }
    }

    /// A held fast-forward button is let go; one switched on stays on.
    private func releaseAllHostControllerActions() {
        hostControllerValues = [:]
        activeHostControllerActions = []
        isFastForwardHeld = false
        reconcileFastForward()
    }

    private static func effectiveControllerIdentity(
        for source: ControllerInputSource
    ) -> String {
        guard case let .axis(
            index,
            direction,
            deadZone,
            threshold,
            inverted
        ) = source, inverted else {
            return source.physicalIdentity
        }
        let effectiveDirection: ControllerAxisDirection =
            direction == .negative ? .positive : .negative
        return ControllerInputSource.axis(
            index: index,
            direction: effectiveDirection,
            deadZone: deadZone,
            threshold: threshold,
            inverted: false
        ).physicalIdentity
    }

    private static func controllerInputSource(
        _ value: RuntimeControlJSONValue?
    ) -> ControllerInputSource? {
        guard case let .object(source)? = value else { return nil }
        if case let .object(button)? = source["button"],
           case let .number(index)? = button["index"],
           let exactIndex = exactControllerIndex(index) {
            return .button(index: exactIndex)
        }
        if case let .object(hat)? = source["hat"],
           case let .number(index)? = hat["index"],
           let exactIndex = exactControllerIndex(index),
           case let .string(direction)? = hat["direction"],
           let parsedDirection = ControllerAxisDirection(
               rawValue: direction
           ) {
            return .hat(
                index: exactIndex,
                direction: parsedDirection
            )
        }
        if case let .object(axis)? = source["axis"],
           case let .number(index)? = axis["index"],
           let exactIndex = exactControllerIndex(index),
           case let .string(direction)? = axis["direction"],
           let parsedDirection = ControllerAxisDirection(
               rawValue: direction
           ) {
            let deadZone: Double
            let threshold: Double
            let inverted: Bool
            if case let .number(value)? = axis["deadZone"] {
                guard value.isFinite else { return nil }
                deadZone = min(max(value, 0), 1)
            } else {
                deadZone = 0.2
            }
            if case let .number(value)? = axis["threshold"] {
                guard value.isFinite else { return nil }
                threshold = min(max(value, 0), 1)
            } else {
                threshold = 0.5
            }
            if case let .bool(value)? = axis["inverted"] {
                inverted = value
            } else {
                inverted = false
            }
            return .axis(
                index: exactIndex,
                direction: parsedDirection,
                deadZone: deadZone,
                threshold: threshold,
                inverted: inverted
            )
        }
        return nil
    }

    private static func exactControllerIndex(_ value: Double) -> Int? {
        guard value.isFinite,
              value.rounded(.towardZero) == value,
              value >= 0,
              value <= Double(Int32.max)
        else { return nil }
        return Int(value)
    }

    private static func runtimeTimeScale(
        _ value: RuntimeControlJSONValue?
    ) -> GameTimeScale? {
        guard case let .number(rawValue)? = value,
              rawValue.isFinite,
              rawValue.rounded(.towardZero) == rawValue,
              rawValue >= Double(Int.min),
              rawValue <= Double(Int.max)
        else { return nil }
        return GameTimeScale(rawValue: Int(rawValue))
    }

    private static func exactUInt64(
        _ value: RuntimeControlJSONValue?
    ) -> UInt64? {
        guard case let .number(rawValue)? = value,
              rawValue.isFinite,
              rawValue.rounded(.towardZero) == rawValue,
              rawValue >= 0,
              rawValue <= 9_007_199_254_740_991
        else { return nil }
        return UInt64(rawValue)
    }

    private func validateTelemetryEnvelope(in line: String, source: String) {
        if source != "mkxp-z.stdout", line.hasPrefix("[[MKXPZ_TELEMETRY_END_FAILED]]") {
            // The stderr fallback is already classified as a fatal diagnostic.
            // Count it as a terminal handshake so shutdown does not add a
            // second, less precise telemetry_end_missing error.
            telemetryEndObserved = true
            return
        }
        guard source == "mkxp-z.stdout" else { return }

        let envelope = Self.telemetryEnvelope(in: line)
        let sequence = envelope?.sequence
        let isEnd = line.hasPrefix("[[MKXPZ_TELEMETRY_END]] telemetry_dropped=") && envelope == nil
        let isDropMarker = line.hasPrefix("[[MKXPZ_TELEMETRY_DROPPED]] telemetry_dropped=") && envelope == nil

        if isEnd {
            telemetryEndObserved = true
            guard let sequence = Self.unsignedTelemetryField("telemetry_seq", atEndOf: line) else {
                appendTelemetryIntegrityFailure("telemetry_end_missing_sequence")
                return
            }
            guard let dropped = Self.unsignedTelemetryField("telemetry_dropped", in: line) else {
                appendTelemetryIntegrityFailure("telemetry_end_missing_drop_count sequence=\(sequence)")
                return
            }
            if dropped > 0 {
                appendDiagnostic(
                    phase: .runtime,
                    severity: .error,
                    message: line,
                    source: "telemetry_dropped"
                )
            }
            let expected = lastTelemetrySequence ?? 0
            if sequence != expected {
                appendTelemetryIntegrityFailure(
                    "telemetry_end_sequence_mismatch expected=\(expected) actual=\(sequence)"
                )
            }
            return
        }

        if isDropMarker {
            if Self.unsignedTelemetryField("telemetry_seq", atEndOf: line) == nil {
                appendTelemetryIntegrityFailure("telemetry_drop_marker_missing_sequence")
            }
            return
        }

        guard let sequence else {
            appendTelemetryIntegrityFailure("telemetry_envelope_missing")
            return
        }
        guard lastTelemetrySequence != UInt64.max else {
            appendTelemetryIntegrityFailure("telemetry_sequence_overflow actual=\(sequence)")
            return
        }
        let expected = (lastTelemetrySequence ?? 0) + 1
        if sequence != expected {
            appendTelemetryIntegrityFailure(
                "telemetry_sequence_discontinuity expected=\(expected) actual=\(sequence)"
            )
        }
        lastTelemetrySequence = sequence
    }

    private static func telemetryEnvelope(in line: String) -> (producerMicroseconds: UInt64, sequence: UInt64)? {
        guard let envelopeRange = line.range(of: " producer_mono_us=", options: .backwards) else {
            return nil
        }
        let fields = line[envelopeRange.lowerBound...]
            .split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count == 2,
              fields[0].hasPrefix("producer_mono_us="),
              fields[1].hasPrefix("telemetry_seq="),
              let producer = UInt64(fields[0].dropFirst("producer_mono_us=".count)),
              let sequence = UInt64(fields[1].dropFirst("telemetry_seq=".count)) else {
            return nil
        }
        return (producer, sequence)
    }

    private static func unsignedTelemetryField(_ name: String, in line: String) -> UInt64? {
        guard let fieldRange = line.range(of: "\(name)=") else { return nil }
        let suffix = line[fieldRange.upperBound...]
        let digits = suffix.prefix(while: \.isNumber)
        return digits.isEmpty ? nil : UInt64(digits)
    }

    private static func unsignedTelemetryField(_ name: String, atEndOf line: String) -> UInt64? {
        guard let fieldRange = line.range(of: " \(name)=", options: .backwards) else { return nil }
        let digits = line[fieldRange.upperBound...]
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
        return UInt64(digits)
    }

    private func appendTelemetryIntegrityFailure(_ detail: String) {
        appendDiagnostic(
            phase: .runtime,
            severity: .error,
            message: detail,
            source: "telemetry_sequence_integrity"
        )
    }

    private func classifyRuntimeLog(
        _ line: String,
        fallbackSource: String,
        fallbackSeverity: RuntimeDiagnostics.Severity
    ) -> (source: String, severity: RuntimeDiagnostics.Severity) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.contains("[[MKXPZ_VISUAL_PROBE]]") {
            return ("visual_frame_probe", .info)
        }

        if trimmed.contains("[[MKXPZ_TELEMETRY_DROPPED]]") {
            return ("telemetry_dropped", .error)
        }

        if trimmed.contains("[[MKXPZ_TELEMETRY_END_FAILED]]") {
            return ("telemetry_end_failed", .error)
        }

        if trimmed.contains("[[MKXPZ_TELEMETRY_END]]") {
            return ("telemetry_end", .info)
        }

        if trimmed.contains("[[MKXPZ_INPUT_VISIBLE]]") {
            return ("input_visible_probe", .info)
        }

        if trimmed.contains("[[RPGMR_GAMEPLAY_SCENE]]") {
            return ("certification_gameplay_scene", .info)
        }

        if trimmed.contains("[[RPGMR_GAMEPLAY_MENU]]") {
            return ("certification_gameplay_menu", .info)
        }

        if trimmed.contains("[[RPGMR_GAMEPLAY_AUDIO]]") {
            return ("certification_gameplay_audio", .info)
        }

        if trimmed.hasPrefix("pokemon_z_legacy_proc_return_recovered_v1") {
            return ("pokemon_z_legacy_proc_return_recovered", .info)
        }

        if trimmed == "Installed Apple offline Discord compatibility surface"
            || trimmed == "Installed certified-offline Net::HTTP compatibility surface" {
            return ("runtime_optional_bridge", .info)
        }

        if trimmed == "RPGMR_HELPER_CAPABILITY realidea_audio_utilities_byte_index_v1"
            || trimmed == "RGSS Script normalization: AudioUtilities realidea_audio_utilities_byte_index_v1" {
            return ("realidea_audio_utilities_byte_index", .info)
        }
        if trimmed == "RPGMR_HELPER_CAPABILITY realidea_audio_utilities_byte_read_v2"
            || trimmed == "RGSS Script normalization: AudioUtilities realidea_audio_utilities_byte_read_v2" {
            return ("realidea_audio_utilities_byte_read", .info)
        }
        if trimmed == "RPGMR_HELPER_CAPABILITY realidea_optional_attribute_rescue_v1"
            || trimmed.contains("realidea_optional_attribute_rescue_v1") {
            return ("realidea_optional_attribute_rescue", .info)
        }
        if trimmed == "RPGMR_HELPER_CAPABILITY realidea_file_mixin_byte_readers_v1"
            || trimmed.contains("realidea_file_mixin_byte_readers_v1") {
            return ("realidea_file_mixin_byte_readers", .info)
        }

        if trimmed == "RPGMR_HELPER_CAPABILITY audio_quality_policy_v1"
            || trimmed.hasPrefix("OpenAL output limiter:")
            || trimmed.hasPrefix("OpenAL effect resampler:")
            || trimmed.hasPrefix("RPGMR_AUDIO_SE ") {
            return ("audio_runtime", .info)
        }

        if internalPrepared?.environment["RPGMR_NETWORK_POLICY"] == "certified_offline",
           isCertifiedOfflineUpdaterInformationalLine(trimmed) {
            return ("runtime_offline_service", .info)
        }

        if trimmed == "pokemon_z_legacy_proc_return_dispatch_v1 installed"
            || trimmed == "realidea_legacy_proc_return_dispatch_v1 installed"
            || trimmed.hasPrefix("realidea_legacy_proc_return_recovered_v1")
            || trimmed == "pokemon_z_native_tilemap_scroll_v1 installed"
            || trimmed == "pokemon_iberia_native_tilemap_scroll_v1 installed"
            || trimmed == "pokemon_titan_native_tilemap_scroll_v1 installed"
            || trimmed == "pokemon_africanvs_native_tilemap_scroll_v1 installed"
            || trimmed == "pokemon_synchronized_static_autotile_sync_v2 installed"
            || trimmed == "pokemon_synchronized_static_autotile_sync_v1 installed"
            || trimmed == "pokemon_opalo_native_tilemap_scroll_v1 installed"
            || trimmed == "pokemon_anil_60fps_clock_match_v1 installed"
            || trimmed == "pokemon_uranium_native_audio_bridge_v1 installed"
            || trimmed == "pokemon_uranium_disposed_mouse_guard_v2 installed"
            || trimmed == "pokemon_rejuvenation_native_tts_v1 installed"
            || trimmed == "pokemon_rejuvenation_offline_version_v1 installed"
            || trimmed == "pokemon_realidea_thread_critical_v1 installed"
            || trimmed == "pokemon_reminiscencia_native_apple_compat_v1 armed"
            || trimmed == "pokemon_reminiscencia_native_apple_compat_v1 installed" {
            return ("compat_patch_installed", .info)
        }

        if trimmed == "pokemon_z_native_tilemap_scroll_v1 unavailable"
            || trimmed == "pokemon_iberia_native_tilemap_scroll_v1 unavailable"
            || trimmed == "pokemon_titan_native_tilemap_scroll_v1 unavailable"
            || trimmed == "pokemon_africanvs_native_tilemap_scroll_v1 unavailable"
            || trimmed == "pokemon_synchronized_static_autotile_sync_v2 unavailable"
            || trimmed == "pokemon_synchronized_static_autotile_sync_v1 unavailable"
            || trimmed == "pokemon_opalo_native_tilemap_scroll_v1 unavailable"
            || trimmed == "pokemon_anil_60fps_clock_match_v1 unavailable"
            || trimmed == "pokemon_uranium_native_audio_bridge_v1 unavailable"
            || trimmed == "pokemon_uranium_disposed_mouse_guard_v2 unavailable"
            || trimmed == "pokemon_rejuvenation_native_tts_v1 unavailable"
            || trimmed == "pokemon_rejuvenation_offline_version_v1 unavailable"
            || trimmed == "pokemon_realidea_thread_critical_v1 unavailable"
            || trimmed == "pokemon_reminiscencia_native_apple_compat_v1 unavailable" {
            return ("compat_patch_unavailable", .error)
        }

        if isInformationalRuntimeLine(trimmed) {
            return ("runtime_info", .info)
        }

        if trimmed.hasPrefix("Backend") || trimmed.hasPrefix("Metal Device") || trimmed.hasPrefix("Renderer Version") {
            return ("renderer_selected", .info)
        }

        if trimmed.contains("[unsupported_windows_system_dll]") {
            if trimmed.contains("GetSystemPowerStatus") {
                return ("runtime_optional_bridge", .info)
            }
            return ("unsupported_windows_system_dll", .warning)
        }

        if trimmed.contains("[unsupported_windows_game_dll]") {
            if let family = supportedWindowsGameDLLFamily(in: trimmed),
               let support = supportedWindowsGameDLLSupport()[family] {
                switch support.policy {
                case .nativeReplacement, .softStub:
                    return ("runtime_optional_bridge", .warning)
                case .unsupportedBlocking:
                    break
                }
            }
            return ("unsupported_windows_game_dll", .error)
        }

        if trimmed.hasPrefix("[Win32API]") {
            return ("runtime_optional_bridge", .info)
        }

        if trimmed.hasPrefix("[Win32API Stub]") {
            return ("runtime_optional_bridge", .warning)
        }

        if trimmed.hasPrefix("Text input mode request:") {
            return ("text_input_mode_request", .info)
        }

        if trimmed.hasPrefix("Text input auto-enabled") {
            return ("text_input_auto_enabled", .info)
        }

        if trimmed.hasPrefix("Text input auto-disabled") {
            return ("text_input_auto_disabled", .info)
        }

        if trimmed.hasPrefix("Buffered SDL text input:") {
            return ("text_input_buffered", .info)
        }

        if trimmed.hasPrefix("Input.gets consumed") {
            return ("text_input_consumed", .info)
        }

        if trimmed.hasPrefix("Window title") {
            return ("window_title_utf8", .info)
        }

        if trimmed.hasPrefix("Long frame detected:") {
            return ("frame_pacing", .warning)
        }

        if trimmed.hasPrefix("Frame pacing summary:") {
            return ("frame_pacing_summary", .info)
        }

        if trimmed.hasPrefix("compat_native_frame_probe") {
            return ("compat_native_frame_probe", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: title_accept_source=") {
            return ("title_accept_source", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: text_input_mode=") {
            return ("text_input_mode", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_text_input_confirm_triggered") {
            return ("compat_text_input_confirm_triggered", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_text_input_backspace_triggered") {
            return ("compat_text_input_backspace_triggered", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_text_input_character_consumed") {
            return ("compat_text_input_character_consumed", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_gameplay_perf_probe") {
            return ("compat_gameplay_perf_probe", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_dash_state_probe") {
            return ("compat_dash_state_probe", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_frame_gap_probe") {
            return ("compat_frame_gap_probe", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_ruby_gc_probe") {
            return ("compat_ruby_gc_probe", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_asset_io_probe") {
            return ("compat_asset_io_probe", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_asset_io_top_probe") {
            return ("compat_asset_io_top_probe", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_tileset_cache_probe") {
            return ("compat_tileset_cache_probe", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: compat_ruby_hotspot_probe") {
            return ("compat_ruby_hotspot_probe", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: raw_snapshot_frame=") {
            return ("raw_snapshot_frame", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: inori_tilemap_fix_loaded") {
            return ("inori_tilemap_fix_loaded", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: control_config_compat_loaded") {
            return ("control_config_compat_loaded", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: httplite_json_compat_loaded") {
            return ("httplite_json_compat_loaded", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry: mega_tileset_patch_applied") {
            return ("mega_tileset_patch_applied", .info)
        }

        if trimmed.hasPrefix("RGSS Ruby telemetry:") {
            return ("rgss_ruby_telemetry", .info)
        }

        if trimmed.hasPrefix("RGSS Warning filter:") {
            return ("compat_warning_suppressed_summary", .info)
        }

        if trimmed.hasPrefix("RGSS Eval breadcrumb:") {
            return ("rgss_script_breadcrumb", .info)
        }

        if trimmed.hasPrefix("RGSS Eval exception:") && trimmed.contains("class=\"SystemExit\"") {
            return ("rgss_script_exit", .info)
        }

        if trimmed.hasPrefix("RGSS Eval exception:") {
            return ("rgss_script_exception", .error)
        }

        if trimmed.hasPrefix(Self.fatalEngineErrorPrefix) {
            return ("rgss_fatal_error", .error)
        }

        if trimmed.hasPrefix("RGSS Script normalization:") {
            return ("script_normalization", .info)
        }

        if trimmed == "*** BUG ***"
            || trimmed.contains("pixman_region_union_rect")
            || trimmed.contains("_pixman_log_error") {
            return ("runtime_info", .info)
        }

        if trimmed.hasPrefix("from ")
            || trimmed.hasPrefix("from\t")
            || trimmed.hasPrefix("\tfrom ") {
            return ("runtime_info", .info)
        }

        if trimmed.hasPrefix("Font resolved")
            || trimmed.hasPrefix("Font fallback to bundled")
            || trimmed.hasPrefix("Primary font not found:")
            || trimmed.hasPrefix("Fallback font not found:") {
            return ("font_resolution", .info)
        }

        if trimmed.contains("Smooth SpriteShader fallback")
            || trimmed.contains("Smooth AlphaSpriteShader fallback")
            || trimmed.contains("Smooth SpriteShader not implemented")
            || trimmed.contains("Smooth AlphaSpriteShader not implemented") {
            return ("shader_fallback", .warning)
        }

        if let suppressed = classifyKnownLegacyWarning(trimmed) {
            return suppressed
        }

        return (fallbackSource, fallbackSeverity)
    }

    private func shouldSuppressRuntimeDiagnostic(_ line: String, classifiedSource: String) -> Bool {
        if classifiedSource == "rgss_script_breadcrumb" {
            scriptBreadcrumbCount += 1
            return scriptBreadcrumbCount > 3 && !scriptBreadcrumbCount.isMultiple(of: 100)
        }
        if classifiedSource == "suppressed_known_legacy_warning" {
            recordSuppressedRuntimeWarningSummary(for: line)
            return true
        }
        if classifiedSource == "font_resolution" {
            return internalPrepared?.environment["MKXPZ_RGSS_VERBOSE_VISUAL_TELEMETRY"] != "1"
        }
        if classifiedSource == "raw_snapshot_frame" {
            return internalPrepared?.environment["MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY"] != "1"
        }
        if classifiedSource == "rgss_ruby_telemetry" {
            if line.contains("RGSS Ruby telemetry: customLegacyVisual blank_character") {
                return internalPrepared?.environment["MKXPZ_RGSS_VERBOSE_VISUAL_TELEMETRY"] != "1"
            }
            if line.contains("RGSS Ruby telemetry: customLegacyControls key=") {
                return internalPrepared?.environment["MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY"] != "1"
            }
        }
        return false
    }

    private func recordSuppressedRuntimeWarningSummary(for line: String) {
        let category = Self.suppressedRuntimeWarningCategory(for: line)
        let count = (suppressedRuntimeWarningCounts[category] ?? 0) + 1
        suppressedRuntimeWarningCounts[category] = count

        guard count == 1 || count.isMultiple(of: 100) else {
            return
        }

        appendDiagnostic(
            phase: .runtime,
            severity: .info,
            message: "category=\(category) count=\(count)",
            source: "compat_warning_suppressed_summary"
        )
    }

    private static func suppressedRuntimeWarningCategory(for line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("already initialized constant") {
            if let script = trimmed.split(separator: ":").dropLast(2).last {
                let normalized = script
                    .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                    .lowercased()
                    .replacingOccurrences(of: #"[^a-z0-9_]+"#, with: "_", options: .regularExpression)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
                return normalized.isEmpty ? "legacy_constant" : "legacy_constant_\(normalized)"
            }
            return "legacy_constant"
        }
        if trimmed.contains("found = in conditional") || trimmed.contains("found `= literal' in conditional") {
            return "legacy_conditional_assignment"
        }
        if trimmed.contains("exists? has been deprecated") {
            return "legacy_exists_deprecation"
        }
        if trimmed.contains("mkxp-z version") {
            return "anil_mkxp_version_warning"
        }
        if trimmed.contains("Essentials may not work properly") {
            return "anil_mkxp_version_warning"
        }
        if trimmed.contains("Object#id will be deprecated") {
            return "legacy_object_id_deprecation"
        }
        return "legacy_warning"
    }

    private func classifyKnownLegacyWarning(
        _ trimmed: String
    ) -> (source: String, severity: RuntimeDiagnostics.Severity)? {
        if trimmed.range(of: #"^(?:\d+:)?PokeBattle_Battler:\d+: warning: found = in conditional, should be ==$"#, options: .regularExpression) != nil {
            return ("suppressed_known_legacy_warning", .info)
        }

        if trimmed.range(of: #"^(?:\d+:)?(?:eval|PokeBattle_Battler):\d+: warning: found [`']?= literal[`']? in conditional, should be =="#, options: .regularExpression) != nil {
            return ("suppressed_known_legacy_warning", .info)
        }

        if trimmed.contains("Object#id will be deprecated; use Object#object_id") {
            return ("suppressed_known_legacy_warning", .info)
        }

        if trimmed.contains("Dir.exists?/File.exists? has been deprecated")
            || trimmed.contains("File.exists? has been deprecated")
            || trimmed.contains("Dir.exists? has been deprecated") {
            return ("suppressed_known_legacy_warning", .info)
        }

        if trimmed.range(
            of: #"^(?:\d+:)?PB(?:Species|Moves|Items|Abilities|Types|Trainers):\d+: warning: already initialized constant \S+\b"#,
            options: .regularExpression
        ) != nil {
            return ("suppressed_known_legacy_warning", .info)
        }

        let certifiedProfile = internalPrepared?.environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] ?? ""
        if certifiedProfile.contains("pokemon_anil"),
           trimmed.hasPrefix("WARNING: mkxp-z version "),
           trimmed.contains("Essentials was designed for mkxp-z version") {
            return ("suppressed_known_legacy_warning", .info)
        }
        if certifiedProfile.contains("pokemon_anil"),
           trimmed.hasPrefix("WARNING:"),
           trimmed.contains("Essentials may not work properly.") {
            return ("suppressed_known_legacy_warning", .info)
        }

        let scriptPackProfile = internalPrepared?.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_PROFILE"] ?? ""
        let capabilities = enabledEssentialsCapabilities()
        let legacyConstantNamePattern = #"\S+"#

        let capabilityPatterns: [String: [String]] = [
            EssentialsScriptPackCapability.customControlsConstants.rawValue: [
                #"^(?:\d+:)?(?:PSystem_Controls|PokemonControls|Controles):\d+: warning: already initialized constant (?:Input::)?(?:DOWN|LEFT|RIGHT|UP|A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|LeftMouseKey|RightMouseKey)\b"#,
                #"^(?:\d+:)?OpaloCard:\d+: warning: already initialized constant (?:Input::)?(?:DOWN|LEFT|RIGHT|UP|A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|Q|W|E|R|T|Y|U|I)\b"#
            ],
            EssentialsScriptPackCapability.hallOfFameConstantsOverlay.rawValue: [
                #"^(?:\d+:)?Hall:\d+: warning: already initialized constant (?:HallOfFameScene::)?(?:SINGLEROW|ANIMATION|ANIMATIONSPEED|ENTRYWAITTIME|HALLLIMIT|ENTRYMUSIC|ALLOWEGGS|REMOVEBARS|FINALFADESPEED|OPACITY|BASECOLOR|SHADOWCOLOR)\b"#
            ],
            EssentialsScriptPackCapability.walkRunOverlay.rawValue: [
                #"^(?:\d+:)?Transiciones:\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\b"#,
                #"^(?:\d+:)?LukaUtilities:\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\b"#
            ]
        ]

        for capability in capabilities {
            guard let patterns = capabilityPatterns[capability] else {
                continue
            }
            if patterns.contains(where: { trimmed.range(of: $0, options: .regularExpression) != nil }) {
                return ("suppressed_known_legacy_warning", .info)
            }
        }

        switch scriptPackProfile {
        case "customLegacyControlsPack":
            let patterns = [
                #"^(?:\d+:)?(?:PSystem_Controls|PokemonControls|Controles):\d+: warning: already initialized constant (?:Input::)?(?:DOWN|LEFT|RIGHT|UP|A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|LeftMouseKey|RightMouseKey)\b"#,
                #"^(?:\d+:)?Hall:\d+: warning: already initialized constant (?:HallOfFameScene::)?(?:SINGLEROW|ANIMATION|ANIMATIONSPEED|ENTRYWAITTIME|HALLLIMIT|ENTRYMUSIC|ALLOWEGGS|REMOVEBARS|FINALFADESPEED|OPACITY|BASECOLOR|SHADOWCOLOR)\b"#,
                #"^(?:\d+:)?OpaloCard:\d+: warning: already initialized constant (?:Input::)?(?:DOWN|LEFT|RIGHT|UP|A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|Q|W|E|R|T|Y|U|I)\b"#,
                #"^(?:\d+:)?Transiciones:\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\b"#,
                #"^(?:\d+:)?LukaUtilities:\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\b"#,
                #"^(?:\d+:)?PBSpecies:\d+: warning: already initialized constant \#(legacyConstantNamePattern)\b"#,
                #"^(?:\d+:)?PBMoves:\d+: warning: already initialized constant \#(legacyConstantNamePattern)\b"#,
                #"^(?:\d+:)?PBItems:\d+: warning: already initialized constant \#(legacyConstantNamePattern)\b"#,
                #"^(?:\d+:)?PBAbilities:\d+: warning: already initialized constant \#(legacyConstantNamePattern)\b"#,
                #"^(?:\d+:)?PBTypes:\d+: warning: already initialized constant \#(legacyConstantNamePattern)\b"#,
                #"^(?:\d+:)?PBTrainers:\d+: warning: already initialized constant \#(legacyConstantNamePattern)\b"#
            ]
            if patterns.contains(where: { trimmed.range(of: $0, options: .regularExpression) != nil }) {
                return ("suppressed_known_legacy_warning", .info)
            }
        case "referenceParityPack":
            let patterns = [
                #"^(?:\d+:)?PSystem_Controls:\d+: warning: already initialized constant (?:Input::)?(?:DOWN|LEFT|RIGHT|UP|A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|LeftMouseKey|RightMouseKey)\b"#,
                #"^(?:\d+:)?Transiciones:\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\b"#,
                #"^(?:\d+:)?LukaUtilities:\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\b"#,
                #"^PBMoves:\d+: warning: already initialized constant SECRETSWORD\b"#,
                #"^PBItems:\d+: warning: already initialized constant SASSYMINT\b"#
            ]
            if patterns.contains(where: { trimmed.range(of: $0, options: .regularExpression) != nil }) {
                return ("suppressed_known_legacy_warning", .info)
            }
        default:
            break
        }

        return nil
    }

    private func enabledEssentialsCapabilities() -> Set<String> {
        let rawValue = internalPrepared?.environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES"] ?? ""
        return Set(
            rawValue
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }

    private func supportedWindowsGameDLLSupport() -> [String: WindowsGamePluginSupport] {
        let rawValue = internalPrepared?.environment["MKXPZ_WINDOWS_GAME_DLL_SUPPORT"] ?? ""
        var supports: [String: WindowsGamePluginSupport] = [:]

        for entry in rawValue.split(separator: ",") {
            let components = entry.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            guard components.count >= 2 else {
                continue
            }
            let familyRaw = String(components[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let policyRaw = String(components[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            let functionsRaw = components.count == 3 ? String(components[2]) : "-"
            guard let family = WindowsGamePluginFamily(rawValue: familyRaw),
                  let policy = WindowsGamePluginPolicy(rawValue: policyRaw) else {
                continue
            }
            let functions = functionsRaw == "-" ? [] : functionsRaw.split(separator: "|").map(String.init)
            supports[family.rawValue.lowercased()] = WindowsGamePluginSupport(
                family: family,
                policy: policy,
                supportedFunctions: functions
            )
        }

        return supports
    }

    private func supportedWindowsGameDLLFamily(in line: String) -> String? {
        let pattern = #"\[unsupported_windows_game_dll\]\s+([^!]+)!"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line) else {
            return nil
        }
        let family = line[range]
            .replacingOccurrences(of: ".dll", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return family.lowercased()
    }

    private func isInformationalRuntimeLine(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("Skipping default game root bootstrap because MKXPZ_CONFIG_PATH is set to ")
            || trimmed.hasPrefix("Loading configuration from ")
            || trimmed.hasPrefix("Parsed configuration as UTF-8 without transcoding:")
            || trimmed.hasPrefix("Game folder resolved to ")
            || trimmed.hasPrefix("Reading game INI from ")
            || trimmed.contains("Game.Scripts=")
            || trimmed.hasPrefix("Resolved scripts path:")
            || trimmed.hasPrefix("RGSS version ")
            || trimmed.hasPrefix("GL Vendor")
            || trimmed.hasPrefix("GL Renderer")
            || trimmed.hasPrefix("GL Version")
            || trimmed.hasPrefix("GLSL Version")
            || trimmed.hasPrefix("ANGLE Version")
            || trimmed.hasPrefix("Using explicit MKXPZ_SAVE_ROOT ")
            || trimmed.hasPrefix("ALC_SOFT_pause_device present")
            || trimmed.hasPrefix("Loading path cache...")
            || trimmed.hasPrefix("Path cache completed.")
            || trimmed == "Errors found! Invalidating cache..."
            || trimmed == "Set a breakpoint on '_pixman_log_error' to debug"
            || trimmed.hasPrefix("EventThread termination requested")
            || trimmed.hasPrefix("RGSS thread ack'd request after ")
            || trimmed == "Shutting down."
    }

    private func isCertifiedOfflineUpdaterInformationalLine(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("GAME_TITLE = ")
            || trimmed.hasPrefix("GAME_VERSION = ")
            || trimmed.hasPrefix("MKXP_Z_VERSION = ")
            || trimmed.hasPrefix("JOIPLAY_ASSETS_VERSION = ")
            || trimmed.hasPrefix("KIRIN_ASSETS_VERSION = ")
            || trimmed.hasPrefix("GAME_PATCH_USER = ")
            || trimmed == "UPDATER_SERVERS = {"
            || trimmed == "UPDATER_PATHS = {"
            || trimmed.hasPrefix("default: \"")
            || trimmed.hasPrefix("alternate: \"")
            || trimmed.hasPrefix("game_versions: \"")
            || trimmed.hasPrefix("game_patch: \"")
            || trimmed.hasPrefix("game_tilesets: \"")
            || trimmed.hasPrefix("mkxp_z_windows: \"")
            || trimmed.hasPrefix("mkxp_z_linux: \"")
            || trimmed.hasPrefix("mkxp_z_macos: \"")
            || trimmed.hasPrefix("joiplay_assets: \"")
            || trimmed.hasPrefix("kirin_assets: \"")
            || trimmed == "}"
            || trimmed.hasPrefix("Server: ")
            || trimmed.hasPrefix("Platform: ")
            || trimmed.hasPrefix("Joiplay: ")
            || trimmed.hasPrefix("Kirin: ")
            || trimmed == "Initializing available version"
            || trimmed == "Unknown error when getting latest version"
            || trimmed.contains("Network disabled by host policy (IOError)")
    }

#if os(macOS)
    private func cleanupProcessHandlers() {
        // Forced shutdown paths may bypass the normal EOF handshake. Preserve
        // any complete final diagnostic already delivered before detaching.
        flushAllStreamDataRemainders()
        runtimeStreamContinuation?.finish()
        runtimeStreamContinuation = nil
        runtimeStreamConsumerTask?.cancel()
        runtimeStreamConsumerTask = nil
        snapshotPublishTask?.cancel()
        snapshotPublishTask = nil
        flushTask?.cancel()
        flushTask = nil
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
        activationTasks.forEach { $0.cancel() }
        activationTasks.removeAll()
        postCloseCPUProbeTask?.cancel()
        postCloseCPUProbeTask = nil
        stopSaveChangeMonitoring()
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        errorPipe?.fileHandleForReading.readabilityHandler = nil
        try? outputPipe?.fileHandleForReading.close()
        try? errorPipe?.fileHandleForReading.close()
        try? inputPipe?.fileHandleForWriting.close()
        outputPipe = nil
        errorPipe = nil
        inputPipe = nil
        process = nil
        processGroupIdentifier = nil
        universalTurboAdmission = nil
        isPreparingUniversalTurboAdmission = false
        resetRuntimePauseTracking(
            reason: "runtime_session_finished"
        )
        universalTurboStatusMessage =
            "La sesión terminó; Turbo universal se ha deshabilitado."
        resetRuntimeTimeScaleTracking()
        resetRuntimeConfigAttestationTracking()
    }
#endif

    private func recordLiveDiagnostic(_ diagnostic: RuntimeDiagnostics) {
        if let currentLast = internalLogSummary.lastTimestamp {
            internalLogSummary.lastTimestamp = max(currentLast, diagnostic.lastTimestamp)
        } else {
            internalLogSummary.lastTimestamp = diagnostic.lastTimestamp
        }
        internalLogSummary.totalEvents += diagnostic.occurrences
        switch diagnostic.severity {
        case .info:
            break
        case .warning:
            internalLogSummary.warningEvents += diagnostic.occurrences
        case .error:
            internalLogSummary.errorEvents += diagnostic.occurrences
        }
        if diagnostic.source.hasSuffix(".stderr") {
            internalLogSummary.stderrEvents += diagnostic.occurrences
        }
        if diagnostic.source == "frame_pacing" {
            internalLogSummary.longFrameCount += diagnostic.occurrences
            if let longFrameMilliseconds = Self.extractFirstFloatingPointValue(from: diagnostic.message) {
                internalLogSummary.lastLongFrameMilliseconds = longFrameMilliseconds
                internalLogSummary.maxFrameMilliseconds = max(internalLogSummary.maxFrameMilliseconds ?? 0, longFrameMilliseconds)
            }
        }
        if diagnostic.source == "frame_pacing_summary" {
            let metrics = Self.extractFramePacingMetrics(from: diagnostic.message)
            internalLogSummary.longFrameCount += metrics.slow125Count > 0 ? metrics.slow125Count : metrics.hitch20Count
            internalLogSummary.hitch20Count += metrics.hitch20Count
            internalLogSummary.slow125Count += metrics.slow125Count
            internalLogSummary.slow150Count += metrics.slow150Count
            internalLogSummary.slow200Count += metrics.slow200Count
            internalLogSummary.hitch33Count += metrics.hitch33Count
            internalLogSummary.hitch50Count += metrics.hitch50Count
            internalLogSummary.hitch100Count += metrics.hitch100Count
            if let maxFrameMilliseconds = metrics.maxFrameMilliseconds {
                internalLogSummary.lastLongFrameMilliseconds = maxFrameMilliseconds
                internalLogSummary.maxFrameMilliseconds = max(internalLogSummary.maxFrameMilliseconds ?? 0, maxFrameMilliseconds)
            }
            internalLogSummary.lastFramePacingMode = metrics.pacingMode ?? internalLogSummary.lastFramePacingMode
            internalLogSummary.lastFramePacingRefreshRate = metrics.refreshRate ?? internalLogSummary.lastFramePacingRefreshRate
            internalLogSummary.lastFramePacingTargetFPS = metrics.targetFPS ?? internalLogSummary.lastFramePacingTargetFPS
            internalLogSummary.lastFramePacingTargetMilliseconds = metrics.targetFrameMilliseconds ?? internalLogSummary.lastFramePacingTargetMilliseconds
            internalLogSummary.lastPresentedFrames = metrics.presentedFrames ?? internalLogSummary.lastPresentedFrames
            internalLogSummary.lastEffectiveFPS = metrics.effectiveFPS ?? internalLogSummary.lastEffectiveFPS
            internalLogSummary.lastFrameP50Milliseconds = metrics.p50FrameMilliseconds ?? internalLogSummary.lastFrameP50Milliseconds
            internalLogSummary.lastFrameP95Milliseconds = metrics.p95FrameMilliseconds ?? internalLogSummary.lastFrameP95Milliseconds
            internalLogSummary.lastFrameP99Milliseconds = metrics.p99FrameMilliseconds ?? internalLogSummary.lastFrameP99Milliseconds
            if let workMaxMilliseconds = metrics.workMaxMilliseconds {
                internalLogSummary.lastFrameWorkMilliseconds = workMaxMilliseconds
                internalLogSummary.maxFrameWorkMilliseconds = max(internalLogSummary.maxFrameWorkMilliseconds ?? 0, workMaxMilliseconds)
            }
            if let oversleepMaxMilliseconds = metrics.oversleepMaxMilliseconds {
                internalLogSummary.lastFrameOversleepMilliseconds = oversleepMaxMilliseconds
                internalLogSummary.maxFrameOversleepMilliseconds = max(internalLogSummary.maxFrameOversleepMilliseconds ?? 0, oversleepMaxMilliseconds)
            }
        }
        if diagnostic.source == "rgss_ruby_telemetry" {
            let metrics = Self.extractRubyTelemetryMetrics(from: diagnostic.message)
            if let snapshotAverage = metrics.inputSnapshot.averageMilliseconds {
                internalLogSummary.lastInputSnapshotMilliseconds = snapshotAverage
                internalLogSummary.maxInputSnapshotMilliseconds = max(internalLogSummary.maxInputSnapshotMilliseconds ?? 0, metrics.inputSnapshot.maxMilliseconds ?? snapshotAverage)
            }
            if let dispatchAverage = metrics.inputDispatch.averageMilliseconds {
                internalLogSummary.lastInputDispatchMilliseconds = dispatchAverage
                internalLogSummary.maxInputDispatchMilliseconds = max(internalLogSummary.maxInputDispatchMilliseconds ?? 0, metrics.inputDispatch.maxMilliseconds ?? dispatchAverage)
            }
            if let playerAverage = metrics.playerUpdate.averageMilliseconds {
                internalLogSummary.lastPlayerUpdateMilliseconds = playerAverage
                internalLogSummary.maxPlayerUpdateMilliseconds = max(internalLogSummary.maxPlayerUpdateMilliseconds ?? 0, metrics.playerUpdate.maxMilliseconds ?? playerAverage)
            }
            if let sceneMapAverage = metrics.sceneMap.averageMilliseconds {
                internalLogSummary.lastSceneMapMilliseconds = sceneMapAverage
                internalLogSummary.maxSceneMapMilliseconds = max(internalLogSummary.maxSceneMapMilliseconds ?? 0, metrics.sceneMap.maxMilliseconds ?? sceneMapAverage)
            }
            if let spritesetAverage = metrics.spriteset.averageMilliseconds {
                internalLogSummary.lastSpritesetMilliseconds = spritesetAverage
                internalLogSummary.maxSpritesetMilliseconds = max(internalLogSummary.maxSpritesetMilliseconds ?? 0, metrics.spriteset.maxMilliseconds ?? spritesetAverage)
            }
            internalLogSummary.titleAcceptTriggerCount += metrics.titleAcceptTriggerCount
        }

        let key = "\(diagnostic.severity.rawValue)|\(diagnostic.source)|\(Self.normalizedLiveTopMessageKey(diagnostic.message))"
        if var existing = topMessageCounts[key] {
            existing.occurrences += diagnostic.occurrences
            topMessageCounts[key] = existing
        } else {
            topMessageCounts[key] = RuntimeDiagnosticsSummary.TopMessage(
                source: diagnostic.source,
                severity: diagnostic.severity,
                message: diagnostic.message,
                occurrences: diagnostic.occurrences
            )
        }
        internalLogSummary.topMessages = topMessageCounts.values
            .sorted {
                if $0.occurrences == $1.occurrences {
                    return $0.message < $1.message
                }
                return $0.occurrences > $1.occurrences
            }
            .prefix(3)
            .map { $0 }

        if let last = liveDiagnosticsBuffer.last, last.canAggregate(with: diagnostic) {
            liveDiagnosticsBuffer[liveDiagnosticsBuffer.count - 1] = last.aggregated(with: diagnostic)
        } else {
            liveDiagnosticsBuffer.append(diagnostic)
            if liveDiagnosticsBuffer.count > maxVisibleDiagnostics {
                liveDiagnosticsBuffer.removeFirst(liveDiagnosticsBuffer.count - maxVisibleDiagnostics)
            }
        }
    }

    private static func normalizedLiveTopMessageKey(_ message: String) -> String {
        var normalized = message
        let replacements = [
            (#"raw_snapshot_frame=\d+"#, "raw_snapshot_frame=*"),
            (#"\bframe=\d+\b"#, "frame=*"),
            (#"\bframes=\d+\b"#, "frames=*"),
            (#"\bcount=\d+\b"#, "count=*"),
            (#"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#, "<uuid>")
        ]
        for (pattern, replacement) in replacements {
            normalized = normalized.replacingOccurrences(
                of: pattern,
                with: replacement,
                options: .regularExpression
            )
        }
        return normalized
    }

    private func enqueueDiagnosticForPersistence(_ diagnostic: RuntimeDiagnostics) {
        if let current = openFlushDiagnostic, current.canAggregate(with: diagnostic) {
            openFlushDiagnostic = current.aggregated(with: diagnostic)
            return
        }

        if let current = openFlushDiagnostic {
            pendingFlushDiagnostics.append(current)
        }
        openFlushDiagnostic = diagnostic
    }

    private func scheduleSnapshotPublish(immediate: Bool = false) {
        if immediate {
            snapshotPublishTask?.cancel()
            snapshotPublishTask = nil
            publishSessionSnapshot()
            return
        }

        guard snapshotPublishTask == nil else { return }
        let delay = publishDebounceNanoseconds
        snapshotPublishTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }
            guard let self else { return }
            await MainActor.run {
                self.publishSessionSnapshot()
            }
        }
    }

    private func scheduleDiagnosticsFlush() {
        if pendingFlushDiagnostics.count >= flushBatchSize {
            flushTask?.cancel()
            flushTask = nil
            Task { [weak self] in
                await self?.flushDiagnostics(force: false)
            }
            return
        }

        guard flushTask == nil else { return }
        let delay = flushDebounceNanoseconds
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            await self?.flushDiagnostics(force: false)
        }
    }

    private func publishSessionSnapshot() {
        snapshotPublishTask = nil
        prepared = internalPrepared
        state = internalState
        diagnostics = liveDiagnosticsBuffer
        logSummary = internalLogSummary
    }

    private func flushDiagnostics(force: Bool) async {
        flushTask = nil

        var batch = pendingFlushDiagnostics
        pendingFlushDiagnostics = []

        if force, let current = openFlushDiagnostic {
            batch.append(current)
            openFlushDiagnostic = nil
        }

        guard !batch.isEmpty else { return }
        do {
            let flushStartedAt = ContinuousClock().now
            try await diagnosticsStore.appendBatch(batch, for: request.gameID)
            let flushDuration = flushStartedAt.duration(to: ContinuousClock().now)
            let flushMilliseconds = Double(flushDuration.components.seconds) * 1000
                + Double(flushDuration.components.attoseconds) / 1_000_000_000_000_000
            internalLogSummary.persistedFlushes += 1
            internalLogSummary.lastDiagnosticsFlushMilliseconds = flushMilliseconds
            internalLogSummary.maxDiagnosticsFlushMilliseconds = max(internalLogSummary.maxDiagnosticsFlushMilliseconds ?? 0, flushMilliseconds)
            scheduleSnapshotPublish()
        } catch {
            let fallback = RuntimeDiagnostics(
                phase: .runtime,
                severity: .error,
                message: "No se pudieron persistir los diagnósticos: \(error.localizedDescription)",
                source: "DiagnosticsStore"
            )
            recordLiveDiagnostic(fallback)
            scheduleSnapshotPublish(immediate: true)
        }
    }

    private func finalizeDiagnostics() async {
        publishSessionSnapshot()
        await flushDiagnostics(force: true)
        publishSessionSnapshot()
    }

    private func finalizePreparationIfNeeded(with prepared: PreparedRGSSLaunch) -> PreparedRGSSLaunch {
        if let internalPrepared {
            return internalPrepared
        }

        internalPrepared = prepared
        lifecycleStage = .prepared
        internalLogSummary.preparationStatus = .prepared
        internalLogSummary.startupStatus = .waitingForProcess
        appendDiagnostic(
            phase: .preparingLaunch,
            severity: .info,
            message: "Sesion de lanzamiento \(launchID.uuidString).",
            source: "launch_orchestration"
        )
        prepared.preflightDiagnostics.forEach { appendDiagnostic($0) }
        publishSessionSnapshot()
        return prepared
    }

    private func transitionState(
        to newState: RGSSLaunchState,
        phase: RuntimeDiagnostics.Phase,
        severity: RuntimeDiagnostics.Severity,
        message: String,
        publishImmediately: Bool = false
    ) {
        guard !Self.stateEquals(internalState, newState) else { return }
        internalState = newState
        appendDiagnostic(
            phase: phase,
            severity: severity,
            message: message,
            source: "session_state_transition"
        )
        scheduleSnapshotPublish(immediate: publishImmediately)
    }

    private func structuredStartupMilestone(from line: String) -> RGSSStartupMilestone? {
        let markerPrefix = "[[MKXPZ_MILESTONE]]"
        guard let range = line.range(of: markerPrefix) else {
            return nil
        }

        let payload = line[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        let token = payload.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        return RGSSStartupMilestone(rawValue: token)
    }

    private func inferredStartupMilestone(from line: String, classifiedSource: String) -> RGSSStartupMilestone? {
        if line.hasPrefix("Loading configuration from") {
            return .configLoaded
        }

        if line.hasPrefix("Reading game INI from") {
            return .gameINILoaded
        }

        if classifiedSource == "renderer_selected" {
            return .rendererReady
        }

        return nil
    }

    private func recordStartupMilestone(_ milestone: RGSSStartupMilestone, line: String) {
        guard !internalLogSummary.reachedStartupMilestones.contains(milestone) else { return }

        let timestamp = Date()
        internalLogSummary.lastStartupMilestone = milestone
        internalLogSummary.lastStartupMilestoneAt = timestamp
        internalLogSummary.reachedStartupMilestones.append(milestone)
        appendDiagnostic(
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .info,
                message: "Startup milestone alcanzado: \(milestone.rawValue).",
                source: "startup_milestone",
                timestamp: timestamp
            ),
            publishImmediately: milestone == .firstFramePresented
        )

        switch milestone {
        case .configLoaded, .gameINILoaded:
            if internalLogSummary.startupStatus == .waitingForProcess {
                internalLogSummary.startupStatus = .starting
            }
        case .rendererReady:
            internalLogSummary.rendererReadyAt = timestamp
            armPendingStartupRuntimeConfigAttestationWatchdogIfReady()
            if internalLogSummary.firstFramePresentedAt == nil {
                internalLogSummary.startupStatus = .waitingForFirstFrame
                startStartupWatchdogIfNeeded()
            }
        case .scriptsBootstrapStarted:
            if internalLogSummary.firstFramePresentedAt == nil {
                internalLogSummary.startupStatus = .waitingForFirstFrame
            }
        case .firstFramePresented:
            startupWatchdogTask?.cancel()
            startupWatchdogTask = nil
            internalLogSummary.firstFramePresentedAt = timestamp
            internalLogSummary.startupStatus = .running
            internalLogSummary.processAlive = currentProcessIdentifier != nil
            if let currentProcessIdentifier {
                activateLaunchedApplication(processIdentifier: currentProcessIdentifier)
            }
            armDeferredTimeScaleResetWatchdogIfNeeded()
            if case .stalled = internalState, let currentProcessIdentifier {
                transitionState(
                    to: .running(pid: currentProcessIdentifier),
                    phase: .runtime,
                    severity: .info,
                    message: "La sesion ha recuperado el primer frame tras el stall inicial.",
                    publishImmediately: true
                )
            }
        }

        scheduleSnapshotPublish(immediate: milestone == .firstFramePresented)
    }

    private func startStartupWatchdogIfNeeded() {
        guard startupWatchdogTask == nil, pendingNetworkConsentDestination == nil else { return }
        guard internalLogSummary.rendererReadyAt != nil else { return }
        guard internalLogSummary.firstFramePresentedAt == nil else { return }
        guard internalLogSummary.processAlive else { return }

        let delay = startupWatchdogNanoseconds
        startupWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self else { return }
            await MainActor.run {
                self.handleStartupWatchdogTimeout()
            }
        }
    }

    private func handleStartupWatchdogTimeout() {
        startupWatchdogTask = nil
        guard pendingNetworkConsentDestination == nil else { return }
        guard internalLogSummary.rendererReadyAt != nil else { return }
        guard internalLogSummary.firstFramePresentedAt == nil else { return }
        guard internalLogSummary.processAlive else { return }

        let timeoutSeconds = Double(startupWatchdogNanoseconds) / 1_000_000_000
        let timeoutText = String(format: "%.1f", timeoutSeconds)
        let message = "El helper sigue vivo pero no ha llegado a first_frame_presented \(timeoutText)s despues de renderer_ready."
        internalLogSummary.startupStatus = .stalled
        internalLogSummary.stalledBeforeFirstFrame = true
        internalLogSummary.stallMessage = message
        appendDiagnostic(
            phase: .runtime,
            severity: .warning,
            message: message,
            source: "startup_watchdog"
        )
        transitionState(
            to: .stalled(message: message),
            phase: .runtime,
            severity: .warning,
            message: "La sesion ha entrado en stalled antes del primer frame.",
            publishImmediately: true
        )
        publishSessionSnapshot()
    }

    private static func defaultProcessStartStrategy(_ session: RGSSLaunchSession, _ prepared: PreparedRGSSLaunch) throws -> Int32 {
#if os(macOS)
        try session.launchUsingSystemProcess(prepared)
#else
        throw Self.makeError("El runner RGSS nativo todavia no esta integrado para iOS.")
#endif
    }

#if os(macOS)
    private func launchUsingSystemProcess(_ prepared: PreparedRGSSLaunch) throws -> Int32 {
        guard let executableURL = prepared.runnerExecutableURL else {
            throw Self.makeError("No se ha encontrado el ejecutable de mkxp-z para la variante \(prepared.selectedRunnerVariant.rawValue).")
        }

        let process = Process()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        let inputPipe = Pipe()
        process.executableURL = executableURL
        process.arguments = prepared.launchArguments
        process.currentDirectoryURL = prepared.currentDirectoryURL
        process.environment = prepared.environment
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        process.standardInput = inputPipe
        streamDataRemainders.removeAll(keepingCapacity: true)
        streamEOFSourceNames.removeAll(keepingCapacity: true)
        lastTelemetrySequence = nil
        telemetryEndObserved = false
        nextControlSequence = 1
        lastControlEventSequence = nil
        resetRuntimeTimeScaleTracking()
        resetRuntimeConfigAttestationTracking()
        resetRuntimePauseTracking()
        let streamContinuation = beginRuntimeStreamConsumption()

        outputPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            streamContinuation.yield(
                RuntimeStreamChunk(data: data, source: "mkxp-z.stdout", severity: .info)
            )
        }

        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            streamContinuation.yield(
                RuntimeStreamChunk(data: data, source: "mkxp-z.stderr", severity: .warning)
            )
        }

        process.terminationHandler = { [weak self] process in
            Task { @MainActor in
                await self?.finalizeProcessTerminationIfNeeded(process)
            }
        }

        do {
            try process.run()
        } catch {
            outputPipe.fileHandleForReading.readabilityHandler = nil
            errorPipe.fileHandleForReading.readabilityHandler = nil
            streamContinuation.finish()
            runtimeStreamContinuation = nil
            runtimeStreamConsumerTask?.cancel()
            runtimeStreamConsumerTask = nil
            try? outputPipe.fileHandleForReading.close()
            try? errorPipe.fileHandleForReading.close()
            try? inputPipe.fileHandleForWriting.close()
            throw error
        }
        let processIdentifier = process.processIdentifier
        if setpgid(processIdentifier, processIdentifier) == 0 || getpgid(processIdentifier) == processIdentifier {
            processGroupIdentifier = processIdentifier
        }
        self.process = process
        self.outputPipe = outputPipe
        self.errorPipe = errorPipe
        self.inputPipe = inputPipe
        activateLaunchedApplication(processIdentifier: processIdentifier)
        return processIdentifier
    }

    private func performStop(reason: RGSSStopReason) async {
        if lifecycleStage == .finished {
            cleanupProcessHandlers()
            return
        }

        deactivateHostTimeScale()
        universalTurboAdmission = nil
        resetRuntimePauseTracking(reason: "runtime_stop_requested")
        universalTurboStatusMessage =
            "Cerrando el juego: Turbo universal se ha restaurado a ×1."
        lifecycleStage = .stopping
        let shutdownStartedAt = Date()
        updateShutdownProgress(
            .preparing,
            startedAt: shutdownStartedAt,
            message: "Preparando cierre y bloqueando nuevas entradas."
        )
        prepareTask?.cancel()
        prepareTask = nil
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
        activationTasks.forEach { $0.cancel() }
        activationTasks.removeAll()
        postCloseCPUProbeTask?.cancel()
        postCloseCPUProbeTask = nil
        internalLogSummary.startupStatus = .finished
        transitionState(
            to: .stopping(reason: reason),
            phase: .runtime,
            severity: .info,
            message: "Cerrando helper y recursos de sesion (\(reason.rawValue)).",
            publishImmediately: true
        )

        guard let process else {
            currentProcessIdentifier = nil
            internalLogSummary.processAlive = false
            lifecycleStage = .finished
            transitionState(
                to: .exited(code: 0),
                phase: .runtime,
                severity: .info,
                message: "Sesion detenida antes de crear el proceso helper.",
                publishImmediately: true
            )
            await finalizeDiagnostics()
            cleanupProcessHandlers()
            updateShutdownProgress(
                .completed,
                startedAt: shutdownStartedAt,
                message: "La sesión se cerró antes de iniciar el helper."
            )
            return
        }

        let processIdentifier = process.processIdentifier
        terminationRequestedAt = Date()
        appendDiagnostic(
            phase: .runtime,
            severity: .info,
            message: "shutdown_requested pid=\(processIdentifier) reason=\(reason.rawValue)",
            source: "compat_runtime_shutdown_probe"
        )

        var trackedDescendants = Set(Self.descendantProcessIdentifiers(rootPID: processIdentifier))
        if process.isRunning {
            updateShutdownProgress(
                .cooperativeRuntime,
                startedAt: shutdownStartedAt,
                message: "Solicitando al runtime que cierre lógica, audio, renderer y telemetría."
            )
            _ = sendControl(.close, payload: ["reason": .string(reason.rawValue)])
            if await waitForExit(process, timeoutNanoseconds: cooperativeStopNanoseconds) == false {
                updateShutdownProgress(
                    .requestingApplicationTermination,
                    startedAt: shutdownStartedAt,
                    message: "El runtime no confirmó el cierre; solicitando terminación normal de macOS."
                )
                let applicationTerminationRequested = requestGracefulApplicationTermination(
                    processIdentifier: processIdentifier
                )
                if applicationTerminationRequested {
                    _ = await waitForExit(process, timeoutNanoseconds: applicationStopNanoseconds)
                }
            }
            if process.isRunning {
                terminationEscalatedPIDs.insert(processIdentifier)
                trackedDescendants.formUnion(Self.descendantProcessIdentifiers(rootPID: processIdentifier))
                updateShutdownProgress(
                    .sendingSIGTERM,
                    startedAt: shutdownStartedAt,
                    message: "El helper sigue activo; enviando SIGTERM al árbol de procesos."
                )
                signalProcessTree(
                    rootPID: processIdentifier,
                    knownDescendants: trackedDescendants,
                    signal: SIGTERM
                )
                appendDiagnostic(
                    phase: .runtime,
                    severity: .warning,
                    message: "sigterm_requested pid=\(processIdentifier) descendants=1",
                    source: "compat_runtime_shutdown_probe"
                )
                _ = await waitForProcessTreeExit(
                    process,
                    descendantPIDs: trackedDescendants,
                    timeoutNanoseconds: termStopNanoseconds
                )
            }
            trackedDescendants.formUnion(Self.descendantProcessIdentifiers(rootPID: processIdentifier))
            let liveDescendants = trackedDescendants.filter(Self.isProcessAlive)
            if process.isRunning || !liveDescendants.isEmpty {
                terminationForcedKillPIDs.insert(processIdentifier)
                terminationEscalatedPIDs.insert(processIdentifier)
                updateShutdownProgress(
                    .sendingSIGKILL,
                    startedAt: shutdownStartedAt,
                    message: "Agotado el límite cooperativo; forzando el árbol de procesos.",
                    wasForced: true
                )
                signalProcessTree(
                    rootPID: processIdentifier,
                    knownDescendants: Set(liveDescendants),
                    signal: SIGKILL
                )
                appendDiagnostic(
                    phase: .runtime,
                    severity: .warning,
                    message: "forced_sigkill pid=\(processIdentifier) grace_ms=\((cooperativeStopNanoseconds + applicationStopNanoseconds + termStopNanoseconds) / 1_000_000)",
                    source: "compat_runtime_shutdown_probe"
                )
                _ = await waitForProcessTreeExit(
                    process,
                    descendantPIDs: trackedDescendants,
                    timeoutNanoseconds: killStopNanoseconds
                )
            }
        }

        if process.isRunning || trackedDescendants.contains(where: Self.isProcessAlive) {
            // The OS has accepted SIGKILL but Process has not delivered its
            // termination callback yet. Detach all handlers before returning;
            // the complete escalation remains below the three-second contract.
            internalLogSummary.processAlive = false
            currentProcessIdentifier = nil
            lifecycleStage = .finished
            transitionState(
                to: .failed(message: "El helper no confirmo su cierre tras SIGKILL."),
                phase: .runtime,
                severity: .error,
                message: "El helper no confirmó su cierre dentro del límite de 10 segundos.",
                publishImmediately: true
            )
            await waitForRuntimeStreamEOF()
            await finishRuntimeStreamConsumption()
            flushAllStreamDataRemainders()
            await finalizeDiagnostics()
            cleanupProcessHandlers()
            updateShutdownProgress(
                .failed,
                startedAt: shutdownStartedAt,
                message: "No se pudo verificar la salida completa tras SIGKILL.",
                wasForced: true
            )
            return
        }

        // The system's own notice that the game ended may have finished all this
        // while we waited; what it recorded stays.
        if terminationRequestedAt != nil {
            updateShutdownProgress(
                .verifyingExit,
                startedAt: shutdownStartedAt,
                message: "Verificando EOF de logs y ausencia de procesos descendientes.",
                wasForced: terminationForcedKillPIDs.contains(processIdentifier)
            )
        }
        await finalizeProcessTerminationIfNeeded(process)
    }

    private func updateShutdownProgress(
        _ stage: RGSSShutdownStage,
        startedAt: Date,
        message: String,
        wasForced: Bool = false
    ) {
        shutdownProgress = RGSSShutdownProgress(
            stage: stage,
            elapsedMilliseconds: max(0, Int(Date().timeIntervalSince(startedAt) * 1_000)),
            message: message,
            wasForced: wasForced
        )
    }

    private func waitForExit(_ process: Process, timeoutNanoseconds: UInt64) async -> Bool {
        await waitForProcessTreeExit(
            process,
            descendantPIDs: [],
            timeoutNanoseconds: timeoutNanoseconds
        )
    }

    private func waitForProcessTreeExit(
        _ process: Process,
        descendantPIDs: Set<pid_t>,
        timeoutNanoseconds: UInt64
    ) async -> Bool {
        let pollNanoseconds: UInt64 = 25_000_000
        var remaining = timeoutNanoseconds
        while (process.isRunning || descendantPIDs.contains(where: Self.isProcessAlive)), remaining > 0 {
            let delay = min(pollNanoseconds, remaining)
            try? await Task.sleep(nanoseconds: delay)
            remaining -= delay
        }
        return !process.isRunning && !descendantPIDs.contains(where: Self.isProcessAlive)
    }

    private func signalProcessTree(
        rootPID: pid_t,
        knownDescendants: Set<pid_t>,
        signal: Int32
    ) {
        let descendants = knownDescendants.union(Self.descendantProcessIdentifiers(rootPID: rootPID))
        for childPID in descendants.reversed() {
            _ = kill(childPID, signal)
        }

        if let processGroupIdentifier,
           processGroupIdentifier == rootPID,
           processGroupIdentifier != getpgrp() {
            _ = kill(-processGroupIdentifier, signal)
        } else {
            _ = kill(rootPID, signal)
        }
    }

    private static func isProcessAlive(_ processIdentifier: pid_t) -> Bool {
        if kill(processIdentifier, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    private static func descendantProcessIdentifiers(rootPID: pid_t) -> [pid_t] {
        ProcessInspector.descendants(of: rootPID)
    }

    private func requestGracefulApplicationTermination(processIdentifier: pid_t) -> Bool {
        guard let application = NSRunningApplication(processIdentifier: processIdentifier) else {
            appendDiagnostic(
                phase: .runtime,
                severity: .warning,
                message: "macos_quit_requested pid=\(processIdentifier) accepted=0 reason=application_not_found",
                source: "compat_runtime_shutdown_probe"
            )
            return false
        }

        let accepted = application.terminate()
        appendDiagnostic(
            phase: .runtime,
            severity: accepted ? .info : .warning,
            message: "macos_quit_requested pid=\(processIdentifier) accepted=\(accepted ? 1 : 0)",
            source: "compat_runtime_shutdown_probe"
        )
        return accepted
    }

    private func activateLaunchedApplication(processIdentifier: pid_t) {
        let activate: @MainActor () -> Void = {
            guard let application = NSRunningApplication(processIdentifier: processIdentifier) else { return }
            application.unhide()
            if #available(macOS 14.0, *) {
                application.activate(options: [.activateAllWindows])
            } else {
                application.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            }
        }

        let immediateTask = Task { @MainActor in
            activate()
        }
        activationTasks.append(immediateTask)

        for delay in [300_000_000 as UInt64, 1_000_000_000, 2_000_000_000, 4_000_000_000] {
            let activationTask = Task.detached {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { return }
                await activate()
            }
            activationTasks.append(activationTask)
        }
    }

    private func finalizeProcessTerminationIfNeeded(_ process: Process) async {
        if let terminationFinalizationTask {
            await terminationFinalizationTask.value
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.handleProcessTermination(process)
        }
        terminationFinalizationTask = task
        await task.value
    }

    private func handleProcessTermination(_ process: Process) async {
        stopSaveChangeMonitoring()
        // Process.terminationHandler can race the final readability callbacks.
        // Yield briefly for both EOF sentinels before consuming partial tails.
        await waitForRuntimeStreamEOF()
        await finishRuntimeStreamConsumption()
        flushAllStreamDataRemainders()
        if process.executableURL?.lastPathComponent.hasPrefix("mkxp-z") == true,
           !telemetryEndObserved {
            appendTelemetryIntegrityFailure("telemetry_end_missing")
        }
        let processIdentifier = process.processIdentifier
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
        internalLogSummary.processAlive = false
        if internalLogSummary.startupStatus != .failed {
            internalLogSummary.startupStatus = .finished
        }
        currentProcessIdentifier = nil
        endPlayerControls()
        let termination = Self.terminationOutcome(
            terminationReason: process.terminationReason,
            terminationStatus: process.terminationStatus
        )
        appendDiagnostic(
            phase: .runtime,
            severity: termination.severity,
            message: termination.helperMessage,
            source: "mkxp-z"
        )
        let shutdownDurationMilliseconds: Int
        if let terminationRequestedAt {
            shutdownDurationMilliseconds = max(0, Int(Date().timeIntervalSince(terminationRequestedAt) * 1000.0))
        } else {
            shutdownDurationMilliseconds = 0
        }
        let forcedKill = terminationForcedKillPIDs.contains(processIdentifier)
        let escalated = terminationEscalatedPIDs.contains(processIdentifier)
        appendDiagnostic(
            phase: .runtime,
            severity: forcedKill ? .warning : termination.severity,
            message: [
                "shutdown_completed",
                "pid=\(processIdentifier)",
                "reason=\(Self.terminationReasonName(for: process.terminationReason))",
                "status=\(process.terminationStatus)",
                "duration_ms=\(shutdownDurationMilliseconds)",
                "forced_sigkill=\(forcedKill ? 1 : 0)"
            ].joined(separator: " "),
            source: "compat_runtime_shutdown_probe"
        )
        lifecycleStage = .finished
        // Nobody waits for an answer any more.
        pendingNetworkConsentDestination = nil
        let requestedStop = terminationRequestedAt != nil
        if requestedStop, !escalated {
            if let startedAt = terminationRequestedAt {
                updateShutdownProgress(
                    .waitingForSaves,
                    startedAt: startedAt,
                    message: "Los guardados están estables; preparando copia automática."
                )
                updateShutdownProgress(
                    .creatingBackup,
                    startedAt: startedAt,
                    message: "Creando copia automática de cierre."
                )
            }
            await createAutomaticCloseBackupBeforeDeadline()
        }
        let finalState: RGSSLaunchState
        let finalSeverity: RuntimeDiagnostics.Severity
        let finalMessage: String
        if requestedStop, escalated {
            finalState = .failed(message: "Cierre forzado; la última escritura podría estar incompleta.")
            finalSeverity = .warning
            finalMessage = "El helper se cerró mediante escalado. Se conserva diagnóstico y la última escritura podría estar incompleta."
        } else if requestedStop {
            finalState = .exited(code: process.terminationStatus)
            finalSeverity = .info
            finalMessage = "La sesión se ha detenido limpiamente y ha liberado todos sus recursos."
        } else {
            finalState = Self.finalStateForTermination(
                terminationReason: process.terminationReason,
                terminationStatus: process.terminationStatus,
                sessionMessage: termination.sessionMessage,
                fatalRuntimeScriptFailure: fatalRuntimeScriptFailure
            )
            finalSeverity = fatalRuntimeScriptFailure == nil ? termination.severity : .error
            finalMessage = fatalRuntimeScriptFailure ?? termination.sessionMessage
        }
        if case .failed = finalState, !requestedStop {
            recordRubyRetryAdvice()
        }
        if !requestedStop {
            problem = Self.problem(
                engineError: fatalEngineError ?? fatalRuntimeScriptFailure,
                closedByItself: process.terminationReason == .exit && process.terminationStatus == 0,
                sessionMessage: termination.sessionMessage
            )
            if problem != nil, let savedGamesAtLaunch, !savedGamesAtLaunch.isEmpty {
                isSavedGameIntact = SavedGameFiles(in: request.saveLocation.url) == savedGamesAtLaunch
            }
        }
        transitionState(
            to: finalState,
            phase: .runtime,
            severity: finalSeverity,
            message: finalMessage,
            publishImmediately: true
        )
        await finalizeDiagnostics()
        cleanupProcessHandlers()
        if requestedStop, let startedAt = terminationRequestedAt {
            updateShutdownProgress(
                .completed,
                startedAt: startedAt,
                message: escalated
                    ? "Cierre completado con escalado; revisa el diagnóstico."
                    : "Cierre limpio completado y procesos verificados.",
                wasForced: escalated
            )
        }
        terminationRequestedAt = nil
        terminationForcedKillPIDs.remove(processIdentifier)
        terminationEscalatedPIDs.remove(processIdentifier)
        if !requestedStop {
            schedulePostCloseCPUProbe(previousHelperPID: processIdentifier)
        }
    }

    private func beginSaveChangeMonitoring() {
        guard case .sandbox(let saveRoot) = request.saveLocation else { return }
        do {
            try FileManager.default.createDirectory(
                at: saveRoot,
                withIntermediateDirectories: true
            )
            let signature = try Self.saveContentSignature(at: saveRoot)
            lastObservedSaveSignature = signature
            // A previous session may have ended before copying these.
            lastBackedUpSaveSignature = nil
            let generation = saveChangeGeneration
            automaticBackupTask = Task { [weak self] in
                await self?.createAutomaticWriteBackupIfNeeded(expectedGeneration: generation)
            }
        } catch {
            appendDiagnostic(
                phase: .runtime,
                severity: .warning,
                message: "save_monitor_initial_signature_failed error=\(error.localizedDescription)",
                source: "save_backup"
            )
        }

        let monitor = SaveChangeMonitor(rootURL: saveRoot) { [weak self] in
            Task { @MainActor [weak self] in
                self?.saveDataDidChange()
            }
        }
        saveChangeMonitor = monitor
        monitor.start()
    }

    private func stopSaveChangeMonitoring() {
        automaticBackupTask?.cancel()
        automaticBackupTask = nil
        saveChangeMonitor?.stop()
        saveChangeMonitor = nil
    }

    private func saveDataDidChange() {
        guard lifecycleStage == .started else { return }
        saveChangeGeneration += 1
        let generation = saveChangeGeneration
        automaticBackupTask?.cancel()
        automaticBackupTask = Task { [weak self] in
            // Saves often arrive as several rename/write operations. Let the
            // directory settle before hashing or copying it.
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self,
                  generation == self.saveChangeGeneration else { return }
            await self.createAutomaticWriteBackupIfNeeded(expectedGeneration: generation)
        }
    }

    private func createAutomaticWriteBackupIfNeeded(expectedGeneration: Int) async {
        guard case .sandbox(let saveRoot) = request.saveLocation,
              FileManager.default.fileExists(atPath: saveRoot.path),
              expectedGeneration == saveChangeGeneration else { return }
        do {
            let signature = try await Task.detached(priority: .utility) {
                try Self.saveContentSignature(at: saveRoot)
            }.value
            guard expectedGeneration == saveChangeGeneration else { return }
            lastObservedSaveSignature = signature
            guard signature != lastBackedUpSaveSignature else { return }

            if let lastAutomaticBackupDate {
                let remaining = 30 - Date().timeIntervalSince(lastAutomaticBackupDate)
                if remaining > 0 {
                    automaticBackupTask = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(remaining))
                        guard !Task.isCancelled, let self,
                              expectedGeneration == self.saveChangeGeneration else { return }
                        await self.createAutomaticWriteBackupIfNeeded(
                            expectedGeneration: expectedGeneration
                        )
                    }
                    return
                }
            }

            let isNewCopy = try await createAutomaticBackup(
                saveRoot: saveRoot,
                displayName: "Automática durante la partida"
            )
            lastBackedUpSaveSignature = signature
            guard isNewCopy else { return }
            lastAutomaticBackupDate = Date()
            appendDiagnostic(
                phase: .runtime,
                severity: .info,
                message: "automatic_write_backup_completed generation=\(expectedGeneration)",
                source: "save_backup",
                publishImmediately: true
            )
        } catch {
            appendDiagnostic(
                phase: .runtime,
                severity: .warning,
                message: "automatic_write_backup_failed error=\(error.localizedDescription)",
                source: "save_backup",
                publishImmediately: true
            )
        }
    }

    /// False when a copy already had these saves.
    @discardableResult
    private func createAutomaticBackup(saveRoot: URL, displayName: String) async throws -> Bool {
        let backupStore = try SaveBackupStore()
        let record = GameRecord(
            id: request.gameID,
            title: request.gameTitle,
            engine: request.engine,
            runtimeKind: request.runtimeKind,
            sourceMode: .external,
            sourceURL: request.resolvedRootURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: request.runtimeProfile,
            runtimeSelectionMode: request.runtimeSelectionMode,
            runtimeBackend: request.runtimeBackend,
            compatibilityProfile: request.compatibilityProfile
        )
        let rootURL = request.resolvedRootURL
        return try await backupStore.createAutomaticIfNeeded(
            gameID: request.gameID,
            gameTitle: request.gameTitle,
            engine: request.engine,
            saveRoot: saveRoot,
            displayName: displayName,
            gameFingerprint: { try StableGameFingerprint.compute(record: record, rootURL: rootURL) }
        ) != nil
    }

    nonisolated static func saveContentSignature(at root: URL) throws -> String {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: root.path) else { return "missing" }
        let rootPath = root.standardizedFileURL.path
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else { return "empty" }

        var entries: [(String, URL)] = []
        while let url = enumerator.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(rootPath + "/") else { continue }
            entries.append((String(path.dropFirst(rootPath.count + 1)), url))
        }
        entries.sort { $0.0 < $1.0 }

        var digest = SHA256()
        for (relativePath, url) in entries {
            digest.update(data: Data(relativePath.utf8))
            digest.update(data: Data([0]))
            digest.update(data: try Data(contentsOf: url, options: [.mappedIfSafe]))
            digest.update(data: Data([0xff]))
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func createAutomaticCloseBackupIfNeeded() async {
        guard case .sandbox(let saveRoot) = request.saveLocation,
              FileManager.default.fileExists(atPath: saveRoot.path) else { return }
        do {
            let signature = try await Task.detached(priority: .utility) {
                try Self.saveContentSignature(at: saveRoot)
            }.value
            guard signature != lastBackedUpSaveSignature else { return }
            try await createAutomaticBackup(
                saveRoot: saveRoot,
                displayName: "Automática al cerrar"
            )
            lastBackedUpSaveSignature = signature
            appendDiagnostic(
                phase: .runtime,
                severity: .info,
                message: "automatic_close_backup_completed",
                source: "save_backup"
            )
        } catch {
            appendDiagnostic(
                phase: .runtime,
                severity: .warning,
                message: "automatic_close_backup_failed error=\(error.localizedDescription)",
                source: "save_backup"
            )
        }
    }

    private func createAutomaticCloseBackupBeforeDeadline() async {
        guard let terminationRequestedAt else {
            await createAutomaticCloseBackupIfNeeded()
            return
        }
        let remainingSeconds = 10.0 - Date().timeIntervalSince(terminationRequestedAt)
        guard remainingSeconds > 0 else {
            appendDiagnostic(
                phase: .runtime,
                severity: .warning,
                message: "automatic_close_backup_skipped shutdown_deadline_exhausted=1",
                source: "save_backup",
                publishImmediately: true
            )
            return
        }
        let backupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.createAutomaticCloseBackupIfNeeded()
        }
        let deadlineTask = Task {
            try? await Task.sleep(for: .seconds(remainingSeconds))
            guard !Task.isCancelled else { return }
            backupTask.cancel()
        }
        await backupTask.value
        deadlineTask.cancel()
        if backupTask.isCancelled {
            appendDiagnostic(
                phase: .runtime,
                severity: .warning,
                message: "automatic_close_backup_cancelled shutdown_deadline_seconds=10",
                source: "save_backup",
                publishImmediately: true
            )
        }
    }

    private func schedulePostCloseCPUProbe(previousHelperPID: pid_t) {
        postCloseCPUProbeTask?.cancel()
        postCloseCPUProbeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled else { return }
            let cpuPercent = Self.currentProcessCPUPercent()
            let formattedCPU = String(format: "%.1f", cpuPercent)
            self.appendDiagnostic(
                phase: .runtime,
                severity: cpuPercent >= 90.0 ? .warning : .info,
                message: "post_close_cpu_sample helper_pid=\(previousHelperPID) app_pid=\(ProcessInfo.processInfo.processIdentifier) cpu_percent=\(formattedCPU)",
                source: "compat_post_close_cpu_leak_probe"
            )
        }
    }

    private static func currentProcessCPUPercent() -> Double {
        ProcessInspector.currentProcessCPUPercent()
    }

    private static func terminationReasonName(for reason: Process.TerminationReason) -> String {
        switch reason {
        case .exit:
            return "exit"
        case .uncaughtSignal:
            return "uncaught_signal"
        @unknown default:
            return "unknown"
        }
    }

    static func terminationOutcome(
        terminationReason: Process.TerminationReason,
        terminationStatus: Int32
    ) -> (severity: RuntimeDiagnostics.Severity, helperMessage: String, sessionMessage: String) {
        switch terminationReason {
        case .exit:
            let severity: RuntimeDiagnostics.Severity = terminationStatus == 0 ? .info : .error
            return (
                severity,
                "mkxp-z finalizado con codigo \(terminationStatus).",
                "La sesion ha terminado con codigo \(terminationStatus)."
            )
        case .uncaughtSignal:
            let signalName = signalDisplayName(for: terminationStatus)
            return (
                .error,
                "mkxp-z finalizado por senal \(signalName) (\(terminationStatus)).",
                "La sesion ha terminado por senal \(signalName) (\(terminationStatus))."
            )
        @unknown default:
            return (
                .error,
                "mkxp-z finalizado con motivo desconocido \(terminationStatus).",
                "La sesion ha terminado con motivo desconocido \(terminationStatus)."
            )
        }
    }

    /// What to tell the player about a game that stopped without being asked;
    /// nil when it closed as games do.
    static func problem(engineError: String?, closedByItself: Bool, sessionMessage: String) -> GameProblemExplanation? {
        if let engineError { return GameProblemExplanation(engineMessage: engineError) }
        return closedByItself ? nil : GameProblemExplanation(suddenExit: sessionMessage)
    }

    static func finalStateForTermination(
        terminationReason: Process.TerminationReason,
        terminationStatus: Int32,
        sessionMessage: String,
        fatalRuntimeScriptFailure: String? = nil
    ) -> RGSSLaunchState {
        if fatalRuntimeScriptFailure != nil {
            return .failed(message: "El juego se ha detenido.")
        }
        switch terminationReason {
        case .exit:
            return .exited(code: terminationStatus)
        case .uncaughtSignal:
            return .failed(message: sessionMessage)
        @unknown default:
            return .failed(message: sessionMessage)
        }
    }

    private static func signalDisplayName(for terminationStatus: Int32) -> String {
        switch terminationStatus {
        case 2:
            return "SIGINT"
        case 4:
            return "SIGILL"
        case 5:
            return "SIGTRAP"
        case 6:
            return "SIGABRT"
        case 9:
            return "SIGKILL"
        case 10:
            return "SIGBUS"
        case 11:
            return "SIGSEGV"
        case 15:
            return "SIGTERM"
        default:
            return "SIG\(terminationStatus)"
        }
    }
#endif

    private static func makeError(_ message: String) -> NSError {
        NSError(
            domain: "RGSSLaunchSession",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    private static func stateEquals(_ lhs: RGSSLaunchState, _ rhs: RGSSLaunchState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.launching, .launching):
            true
        case (.running(let lhsPID), .running(let rhsPID)):
            lhsPID == rhsPID
        case (.stalled(let lhsMessage), .stalled(let rhsMessage)):
            lhsMessage == rhsMessage
        case (.stopping(let lhsReason), .stopping(let rhsReason)):
            lhsReason == rhsReason
        case (.exited(let lhsCode), .exited(let rhsCode)):
            lhsCode == rhsCode
        case (.failed(let lhsMessage), .failed(let rhsMessage)):
            lhsMessage == rhsMessage
        default:
            false
        }
    }

    private static func extractFirstFloatingPointValue(from string: String) -> Double? {
        let match = string.range(of: #"[0-9]+(?:\.[0-9]+)?"#, options: .regularExpression)
        guard let match else { return nil }
        return Double(string[match])
    }

    private static func extractIntegerMetric(named name: String, from string: String) -> Int {
        let pattern = "\(NSRegularExpression.escapedPattern(for: name))=\\s*([0-9]+)"
        guard let range = string.range(of: pattern, options: .regularExpression) else {
            return 0
        }
        let value = String(string[range]).split(separator: "=").last.map(String.init) ?? ""
        return Int(value.trimmingCharacters(in: .whitespaces)) ?? 0
    }

    private static func extractDoubleMetric(named name: String, from string: String) -> Double? {
        let pattern = "\(NSRegularExpression.escapedPattern(for: name))=\\s*([0-9]+(?:\\.[0-9]+)?)"
        guard let range = string.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        let value = String(string[range]).split(separator: "=").last.map(String.init) ?? ""
        return Double(value.trimmingCharacters(in: .whitespaces))
    }

    private static func extractStringMetric(named name: String, from string: String) -> String? {
        let pattern = "\(NSRegularExpression.escapedPattern(for: name))=\\s*([^\\s]+)"
        guard let range = string.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        let value = String(string[range]).split(separator: "=").last.map(String.init) ?? ""
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    private struct FramePacingMetrics {
        var hitch20Count = 0
        var slow125Count = 0
        var slow150Count = 0
        var slow200Count = 0
        var hitch33Count = 0
        var hitch50Count = 0
        var hitch100Count = 0
        var maxFrameMilliseconds: Double?
        var pacingMode: String?
        var refreshRate: Int?
        var targetFPS: Int?
        var targetFrameMilliseconds: Double?
        var presentedFrames: Int?
        var effectiveFPS: Double?
        var p50FrameMilliseconds: Double?
        var p95FrameMilliseconds: Double?
        var p99FrameMilliseconds: Double?
        var workMaxMilliseconds: Double?
        var oversleepMaxMilliseconds: Double?
    }

    private struct RubyTelemetryBucketMetrics {
        var averageMilliseconds: Double?
        var maxMilliseconds: Double?
    }

    private struct RubyTelemetryMetrics {
        var inputSnapshot = RubyTelemetryBucketMetrics()
        var inputDispatch = RubyTelemetryBucketMetrics()
        var playerUpdate = RubyTelemetryBucketMetrics()
        var sceneMap = RubyTelemetryBucketMetrics()
        var spriteset = RubyTelemetryBucketMetrics()
        var titleAcceptTriggerCount = 0
    }

    private static func extractFramePacingMetrics(from string: String) -> FramePacingMetrics {
        FramePacingMetrics(
            hitch20Count: extractIntegerMetric(named: "hitch20", from: string),
            slow125Count: extractIntegerMetric(named: "slow125", from: string),
            slow150Count: extractIntegerMetric(named: "slow150", from: string),
            slow200Count: extractIntegerMetric(named: "slow200", from: string),
            hitch33Count: extractIntegerMetric(named: "hitch33", from: string),
            hitch50Count: extractIntegerMetric(named: "hitch50", from: string),
            hitch100Count: extractIntegerMetric(named: "hitch100", from: string),
            maxFrameMilliseconds: extractDoubleMetric(named: "max", from: string),
            pacingMode: extractStringMetric(named: "pacingMode", from: string),
            refreshRate: {
                let value = extractIntegerMetric(named: "refreshRate", from: string)
                return value > 0 ? value : nil
            }(),
            targetFPS: {
                let value = extractIntegerMetric(named: "targetFPS", from: string)
                return value > 0 ? value : nil
            }(),
            targetFrameMilliseconds: extractDoubleMetric(named: "targetFrame", from: string),
            presentedFrames: {
                let value = extractIntegerMetric(named: "presentedFrames", from: string)
                return value > 0 ? value : nil
            }(),
            effectiveFPS: extractDoubleMetric(named: "effectiveFPS", from: string),
            p50FrameMilliseconds: extractDoubleMetric(named: "p50", from: string),
            p95FrameMilliseconds: extractDoubleMetric(named: "p95", from: string),
            p99FrameMilliseconds: extractDoubleMetric(named: "p99", from: string),
            workMaxMilliseconds: extractDoubleMetric(named: "workMax", from: string),
            oversleepMaxMilliseconds: extractDoubleMetric(named: "oversleepMax", from: string)
        )
    }

    private static func extractBucketMetric(named name: String, from string: String) -> RubyTelemetryBucketMetrics {
        let pattern = "\(NSRegularExpression.escapedPattern(for: name))=\\s*([0-9]+(?:\\.[0-9]+)?)/([0-9]+(?:\\.[0-9]+)?)"
        guard let range = string.range(of: pattern, options: .regularExpression) else {
            return RubyTelemetryBucketMetrics()
        }
        let fragment = String(string[range])
        let values = fragment
            .split(separator: "=")
            .last
            .map(String.init)?
            .split(separator: "/", maxSplits: 1)
            .map { Double($0.trimmingCharacters(in: .whitespaces)) } ?? []
        return RubyTelemetryBucketMetrics(
            averageMilliseconds: values.count > 0 ? values[0] : nil,
            maxMilliseconds: values.count > 1 ? values[1] : nil
        )
    }

    private static func extractRubyTelemetryMetrics(from string: String) -> RubyTelemetryMetrics {
        RubyTelemetryMetrics(
            inputSnapshot: extractBucketMetric(named: "inputSnapshotMs", from: string),
            inputDispatch: extractBucketMetric(named: "inputDispatchMs", from: string),
            playerUpdate: extractBucketMetric(named: "playerUpdateMs", from: string),
            sceneMap: extractBucketMetric(named: "sceneMapMs", from: string),
            spriteset: extractBucketMetric(named: "spritesetMs", from: string),
            titleAcceptTriggerCount: extractIntegerMetric(named: "titleAcceptTrigger", from: string)
        )
    }
}

private final class RGSSRuntimeKitBundleAnchor {}

public actor RGSSRuntimeSession {
    private let internetPermissions: GameInternetPermissionStore

    public init(internetPermissions: GameInternetPermissionStore = GameInternetPermissionStore()) {
        self.internetPermissions = internetPermissions
    }

    /// Resolves the exact executable inputs presented to the user before
    /// consent. This performs no launch-side writes and works for every RGSS
    /// title routed through the macOS mkxp-z helper.
    public func resolveExperimentalTurboIdentity(
        for request: LaunchRequest,
        processEnvironment: [String: String] =
            ProcessInfo.processInfo.environment,
        hostBundle: Bundle = .main
    ) throws -> MacTurboExperimentalIdentity {
        guard request.runtimeKind == .rgss,
              request.runtimeBackend == .nativeMKXP
        else {
            throw MacTurboExperimentalConsentError.invalidIdentity
        }
        let certifiedRuntimeProfile =
            Self.certifiedCompatibilityRuntimeProfile(for: request)
        let compatibilityFlavor = Self.compatibilityRuntimeFlavor(
            from: processEnvironment,
            certifiedRuntimeProfile: certifiedRuntimeProfile
        )
        let profileIdentifier =
            Self.certifiedRuntimeProfileIdentifier(
                certifiedRuntimeProfile,
                flavor: compatibilityFlavor
            )
        let launchProfileFingerprint =
            try Self.makeExperimentalLaunchProfileFingerprint(
                request: request,
                profileIdentifier: profileIdentifier,
                compatibilityFlavor: compatibilityFlavor,
                processEnvironment: processEnvironment
            )
        let resolvedProject = Self.resolveGameProject(
            in: request.resolvedRootURL,
            fallbackTitle: request.gameTitle
        )
        let requestedResolution = try Self.resolveRequestedVariant(
            for: request,
            resolvedProject: resolvedProject,
            processEnvironment: processEnvironment,
            certifiedRuntimeProfile: certifiedRuntimeProfile
        )
        let resolution = Self.resolveRunner(
            for: requestedResolution.effectiveRequestedVariant
        )
        guard let helperURL = resolution.runnerExecutableURL,
              let helperBundleURL = resolution.runnerBundleURL,
              FileManager.default.isReadableFile(atPath: helperURL.path)
        else {
            throw MacTurboExperimentalConsentError.invalidIdentity
        }
        _ = try Self.validatedHelperCapabilities(
            metadataURL: helperBundleURL
                .deletingLastPathComponent()
                .appendingPathComponent(
                    "metadata.json",
                    isDirectory: false
                ),
            executableURL: helperURL,
            requiredCapabilities: [
                "runtime_time_scale_v1",
                "audio_turbo_mute_v1",
                "runtime_config_attestation_v1"
            ]
        )
        let helperData = try Data(
            contentsOf: helperURL,
            options: .mappedIfSafe
        )
        guard Self.helperSupportsExperimentalTurbo(helperData) else {
            throw NSError(
                domain: "RGSSRuntimeSession.TurboExperimental",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "El helper instalado no incorpora reloj, silencio y atestación nativa v1."
                ]
            )
        }
        let helperFingerprint = Self.sha256Hex(for: helperData)
        let gameIdentity = try GameContentIdentity.compute(
            engine: request.engine,
            rootURL: request.resolvedRootURL
        )
        let hostFingerprint =
            try RuntimeCodeIdentity.computeMacOSBundleCode(
                at: hostBundle.bundleURL
            )
        let appVersion = Self.bundleComponent(
            "CFBundleShortVersionString",
            in: hostBundle
        )
        let buildNumber = Self.bundleComponent(
            "CFBundleVersion",
            in: hostBundle
        )
        let identity = MacTurboExperimentalIdentity(
            gameID: request.gameID,
            engine: request.engine,
            profileIdentifier: profileIdentifier,
            launchProfileFingerprint: launchProfileFingerprint,
            selectedRunnerVariant: resolution.selectedVariant,
            gameContentFingerprint: gameIdentity.digest,
            helperExecutableFingerprint: helperFingerprint,
            hostBuildFingerprint: hostFingerprint,
            appVersion: appVersion,
            buildNumber: buildNumber
        )
        guard MacTurboExperimentalConsent(identity: identity)
            .isStructurallyValid()
        else {
            throw MacTurboExperimentalConsentError.invalidIdentity
        }
        return identity
    }

    /// Revalidates saved consent and creates/verifies the safety backup before
    /// launch preparation can materialize a content lease. Ordinary launch is
    /// deliberately preserved if any EXP-only check fails.
    public func prepareExperimentalTurboPreflight(
        for request: LaunchRequest,
        processEnvironment: [String: String] =
            ProcessInfo.processInfo.environment,
        consentRootURL: URL? = nil,
        backupStore suppliedBackupStore: SaveBackupStore? = nil
    ) async throws -> MacTurboExperimentalPreflight {
        guard request.runtimeKind == .rgss,
              request.runtimeBackend == .nativeMKXP
        else {
            return MacTurboExperimentalPreflight(
                admittedConsent: nil
            )
        }

        let isCertificationRun =
            processEnvironment["RPGMR_CERTIFICATION_CANDIDATE"] == "1" ||
            processEnvironment["RPGMR_CERTIFICATION_STRICT"] == "1"
        let consent: MacTurboExperimentalConsent?
        do {
            consent = try MacTurboExperimentalConsentStore.loadConsent(
                for: request.gameID,
                rootURL: consentRootURL
            )
        } catch {
            return MacTurboExperimentalPreflight(
                admittedConsent: nil,
                blockReason:
                    "El consentimiento de Turbo EXP no es válido. El juego se ejecutará a ×1."
            )
        }
        guard let consent else {
            return MacTurboExperimentalPreflight(admittedConsent: nil)
        }
        guard !isCertificationRun else {
            return MacTurboExperimentalPreflight(
                admittedConsent: nil,
                blockReason:
                    "Turbo EXP se ha excluido de esta ejecución Strict/Candidate."
            )
        }

        let identity: MacTurboExperimentalIdentity
        do {
            identity = try resolveExperimentalTurboIdentity(
                for: request,
                processEnvironment: processEnvironment
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return MacTurboExperimentalPreflight(
                admittedConsent: nil,
                blockReason:
                    "No se ha podido verificar la identidad exacta de Turbo EXP. El juego se ejecutará a ×1."
            )
        }
        guard consent.permits(identity: identity) else {
            return MacTurboExperimentalPreflight(
                admittedConsent: nil,
                blockReason:
                    "Turbo EXP ya no coincide con el juego, helper o app exactos. El juego se ejecutará a ×1; renueva el consentimiento."
            )
        }

        let hasSaveState: Bool
        do {
            hasSaveState = try Self.hasMutableSaveState(
                at: request.saveLocation.url
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return MacTurboExperimentalPreflight(
                admittedConsent: nil,
                blockReason:
                    "No se ha podido inspeccionar la partida antes de Turbo EXP. El juego se ejecutará a ×1."
            )
        }
        guard hasSaveState else {
            return MacTurboExperimentalPreflight(
                admittedConsent: consent,
                didCreateVerifiedSafetyBackup: false,
                hadMutableSaveState: false
            )
        }

        do {
            let backupStore =
                try suppliedBackupStore ?? SaveBackupStore()
            // Backup packages intentionally retain the launcher's portable
            // legacy save-compatibility fingerprint. Turbo admission itself
            // continues to use the complete v2 content identity above.
            let backupGameFingerprint =
                try GameContentIdentity.computeLegacy(
                    engine: request.engine,
                    rootURL: request.resolvedRootURL
                ).digest
            let created = try await backupStore.createBackup(
                gameID: request.gameID,
                gameFingerprint: backupGameFingerprint,
                gameTitle: request.gameTitle,
                engine: request.engine,
                saveRoot: request.saveLocation.url,
                kind: .experimentalTurboSafety,
                displayName: "Antes de Turbo EXP"
            )
            let verified = try await backupStore.verifyBackup(
                gameID: request.gameID,
                backupID: created.id
            )
            guard verified.id == created.id,
                  verified.kind == .experimentalTurboSafety,
                  verified.gameFingerprint ==
                    backupGameFingerprint,
                  verified.integrityVerifiedAt != nil,
                  verified.manifest == created.manifest
            else {
                throw SaveBackupStoreError.corruptBackup(
                    "la copia Turbo EXP publicada no coincide con su verificación"
                )
            }
            return MacTurboExperimentalPreflight(
                admittedConsent: consent,
                didCreateVerifiedSafetyBackup: true,
                hadMutableSaveState: true
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return MacTurboExperimentalPreflight(
                admittedConsent: nil,
                blockReason:
                    "No se ha podido crear y verificar la copia previa. Turbo EXP se ha desactivado y el juego se ejecutará a ×1.",
                didCreateVerifiedSafetyBackup: false,
                hadMutableSaveState: true
            )
        }
    }

    private static let pokemonZTitleAssetRelativePaths = [
        "Graphics/Titles/custom_background.png",
        "Graphics/Titles/custom_pokelogo.png",
        "Graphics/Titles/pokestart.png"
    ]

    private static let pokemonZTitleBGMRelativePaths = [
        "Audio/BGM/Intro.ogg",
        "Audio/BGM/IntroLogo.ogg",
        "Audio/BGM/Titulo.ogg",
        "Audio/BGM/Titulo2.ogg"
    ]

    private enum CompatibilityRuntimeFlavor: String {
        case certified = "certified"
        case standaloneParity = "standalone_parity"
        case ruby30CompatExperimental = "ruby30_compat_experimental"

        var summaryName: String {
            switch self {
            case .certified:
                return "certificado"
            case .standaloneParity:
                return "standalone-parity"
            case .ruby30CompatExperimental:
                return "ruby30-compat-experimental"
            }
        }
    }

    private enum CompatibilityProfileMode: String {
        case normal
        case profile
    }

    fileprivate struct ResolvedGameProject {
        let execName: String
        let iniURL: URL?
        let scriptsRelativePath: String?
        let scriptsURL: URL?
    }

    private enum RunnerBundleSource: Hashable {
        case embeddedBundle
        case developmentFallback

        var displayName: String {
            switch self {
            case .embeddedBundle:
                return "recursos embebidos"
            case .developmentFallback:
                return "BuildArtifacts de desarrollo"
            }
        }
    }

    private struct ResolvedRunnerBundle {
        let bundleURL: URL
        let source: RunnerBundleSource
    }

    private struct RunnerResolution {
        let requestedVariant: MKXPRunnerVariant
        let selectedVariant: MKXPRunnerVariant
        let runnerBundleURL: URL?
        let runnerExecutableURL: URL?
        let runnerBundleSource: RunnerBundleSource?
        let fallbackReason: String?
    }

    private struct RequestedVariantResolution {
        let originallyRequestedVariant: MKXPRunnerVariant
        let effectiveRequestedVariant: MKXPRunnerVariant
        let selectionReason: String?
        let detectedGame: DetectedGame?
    }

    private enum RuntimeCacheStatus: String {
        case regenerated
        case reused
    }

    private struct RuntimeCacheDecision {
        let status: RuntimeCacheStatus
        let reason: String
    }

    fileprivate static func certifiedCompatibilityRuntimeProfile(for request: LaunchRequest) -> CertifiedXPGameProfile? {
        guard request.engine == .rgssXP,
              request.runtimeKind == .rgss,
              request.runtimeBackend == .nativeMKXP else {
            return nil
        }

        guard let detected = try? EngineDetector.detectGame(at: request.resolvedRootURL),
              let sharedProfile = CertifiedXPGameProfile.allCases.first(where: {
                  $0.matches(detected: detected, rootURL: request.resolvedRootURL)
              }) else { return nil }
        return sharedProfile
    }

    private static func trustedTurboCandidatePolicy(
        profileIdentifier: String
    ) -> TurboCertificationPolicy? {
#if os(macOS)
        guard TurboCertificationPolicy.isValidProfileIdentifier(
            profileIdentifier
        ),
              RGSSLaunchSession.mainBundleHasTrustedCodeSignature()
        else {
            return nil
        }
        let trustedResources =
            Bundle.main.resourceURL ?? Bundle.main.bundleURL
        let root = trustedResources.appendingPathComponent(
            "TurboCertification",
            isDirectory: true
        )
        let certificateURL = root.appendingPathComponent(
            "\(profileIdentifier)-macos.json",
            isDirectory: false
        )
        guard let rootValues = try? root.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        ),
              rootValues.isDirectory == true,
              rootValues.isSymbolicLink != true,
              let values = try? certificateURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
              ),
              values.isRegularFile == true,
              values.isSymbolicLink != true,
              let data = try? Data(
                contentsOf: certificateURL,
                options: .mappedIfSafe
              ),
              let policy = try? TurboCertificationPolicy.decodeStrict(
                  from: data
              )
        else {
            return nil
        }
        let isSHA256: (String) -> Bool = { value in
            value != String(repeating: "0", count: 64) &&
                value.utf8.count == 64 &&
                value.utf8.allSatisfy {
                    ($0 >= 48 && $0 <= 57) ||
                        ($0 >= 97 && $0 <= 102)
                }
        }
        guard policy.schemaVersion ==
                TurboCertificationPolicy.schemaVersion,
              policy.profileIdentifier == profileIdentifier,
              policy.platform == .macOS,
              policy.backend == .helperMKXP,
              policy.runtimeConfigurationAlgorithm ==
                TurboRuntimeConfigurationIdentity.algorithm,
              policy.audioPolicy == .mutedOutput,
              policy.nativeControlStrategy == .hostOnly,
              policy.certifiesWholeRuntime,
              !policy.allowedScales.isEmpty,
              !policy.allowedScales.contains(.normal),
              policy.certifiedAt <= Date().addingTimeInterval(300),
              isSHA256(policy.gameContentFingerprint),
              isSHA256(policy.engineSourceFingerprint),
              isSHA256(policy.hostBuildFingerprint),
              isSHA256(policy.runtimeConfigurationFingerprint),
              isSHA256(policy.evidenceSHA256)
        else {
            return nil
        }
        return policy
#else
        return nil
#endif
    }

    private static func hasLukaTitleAssets(in rootURL: URL) -> Bool {
        [
            "Graphics/Titles/custom_background.png",
            "Graphics/Titles/custom_pokelogo.png",
            "Graphics/Titles/pokestart.png"
        ].allSatisfy { fileExists(relativePath: $0, in: rootURL) }
    }

    private static func existingPokemonZTitleAssets(in rootURL: URL) -> [String] {
        pokemonZTitleAssetRelativePaths.filter {
            fileExists(relativePath: $0, in: rootURL)
        }
    }

    private static func existingPokemonZTitleBGM(in rootURL: URL) -> [String] {
        pokemonZTitleBGMRelativePaths.filter {
            fileExists(relativePath: $0, in: rootURL)
        }
    }

    private static func normalizedCertifiedPokemonIdentity(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    private static func fileExists(relativePath: String, in rootURL: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: rootURL.appendingPathComponent(relativePath, isDirectory: false).path(percentEncoded: false)
        )
    }

    private static func compatibilityRuntimeFlavor(
        from processEnvironment: [String: String],
        certifiedRuntimeProfile: CertifiedXPGameProfile?
    ) -> CompatibilityRuntimeFlavor {
        if certifiedRuntimeProfile == .pokemonZ {
            return .standaloneParity
        }

        guard let certifiedRuntimeProfile,
              certifiedRuntimeProfile.supportsRuby30Experiment else {
            return .certified
        }

        let requestedFlavor = processEnvironment["RPGMR_COMPAT_RUNTIME_FLAVOR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let ruby30Flag = processEnvironment["RPGMR_COMPAT_EXPERIMENTAL_RUBY30"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        if ruby30Flag == "1" || ruby30Flag == "true" || ruby30Flag == "yes" {
            return .ruby30CompatExperimental
        }
        switch requestedFlavor {
        case "ruby30", "ruby3", "ruby30-compat", "ruby30_compat", "ruby30-compat-experimental", "ruby30_compat_experimental":
            return .ruby30CompatExperimental
        default:
            return .certified
        }
    }

    private static func compatibilityProfileMode(from processEnvironment: [String: String]) -> CompatibilityProfileMode {
        let requestedMode = processEnvironment["RPGMR_COMPAT_PROFILE_MODE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let explicitProfiling = processEnvironment["MKXPZ_ENABLE_COMPAT_PROFILING"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let hotspotProfiling = processEnvironment["MKXPZ_ENABLE_RUBY_HOTSPOT_PROFILER"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        if requestedMode == "profile" ||
            explicitProfiling == "1" || explicitProfiling == "true" || explicitProfiling == "yes" ||
            hotspotProfiling == "1" || hotspotProfiling == "true" || hotspotProfiling == "yes" {
            return .profile
        }
        return .normal
    }

    private static func certifiedRuntimeProfileIdentifier(
        _ profile: CertifiedXPGameProfile?,
        flavor: CompatibilityRuntimeFlavor
    ) -> String {
        guard let profile else {
            return "uncertified"
        }
        if profile == .pokemonZ, flavor == .standaloneParity {
            return "pokemon_z_standalone_parity"
        }
        return profile.rawValue
    }

    private static func effectivePreferMetalRenderer(
        request: LaunchRequest,
        certifiedRuntimeProfile: CertifiedXPGameProfile?,
        processEnvironment: [String: String]
    ) -> Bool {
        switch processEnvironment["RPGMR_COMPAT_RENDERER"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() {
        case "opengl", "gl", "ruby18-clean":
            return false
        case "metal", "ruby18-metal":
            return true
        default:
            break
        }

        if certifiedRuntimeProfile != nil {
            return true
        }
        return request.runtimeProfile.preferMetalRenderer
    }

    private struct CompatibilityManifest: Codable, Equatable {
        struct ScriptDigest: Codable, Equatable {
            let relativePath: String
            let sha256: String
        }

        let generatorVersion: String
        let launcherVersion: String
        let gameID: UUID
        let selectedRunnerVariant: String
        let compatibilityProfile: CompatibilityProfile
        let scriptPackProfile: String
        let capabilities: [String]
        let windowsGamePluginSupport: [String]
        let disabledCompatibilityScripts: [String]
        let helperExecutableSHA256: String?
        let helperCapabilities: [String]
        let managedScripts: [ScriptDigest]
        let effectivePreloadScripts: [String]
        let effectivePostloadScripts: [String]
        let configSHA256: String

        func matchesFilesystem(in workingDirectory: URL) -> Bool {
            let fm = FileManager.default
            let configURL = workingDirectory.appendingPathComponent("mkxp.json", isDirectory: false)
            guard fm.fileExists(atPath: configURL.path(percentEncoded: false)),
                  RGSSRuntimeSession.sha256Hex(for: configURL) == configSHA256 else {
                return false
            }

            return managedScripts.allSatisfy { digest in
                let fileURL = workingDirectory.appendingPathComponent(digest.relativePath, isDirectory: false)
                guard fm.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
                    return false
                }
                return RGSSRuntimeSession.sha256Hex(for: fileURL) == digest.sha256
            }
        }
    }

    private struct HelperArtifactMetadata: Decodable {
        let actualExecutable: String
        let executableSHA256: String
        /// Only in the App Store build, where Apple signs the helpers again.
        let executableCodeSHA256: String?
        let capabilities: [String]
    }

    private static let compatibilityGeneratorVersion = "2026-07-24.5"
    private struct CertifiedAudioPatchMaterialization {
        let patchDirectories: [URL]
        let assetURLs: [URL]
        let diagnostics: [RuntimeDiagnostics]

        static let empty = CertifiedAudioPatchMaterialization(
            patchDirectories: [],
            assetURLs: [],
            diagnostics: []
        )
    }

    /// Titan 2 ships one 172 ms MP3 whose malformed/oversized ID3 metadata is
    /// rejected by the bundled SDL_sound decoder even though Core Audio can
    /// decode the MPEG frames. Keep the imported game read-only and expose an
    /// exact-fingerprint, tag-free copy through PhysFS' higher-priority patch
    /// mount. No audio samples are transcoded or otherwise changed.
    private static func materializeCertifiedAudioPatch(
        for request: LaunchRequest,
        in stagingDirectory: URL,
        gameRootURL: URL? = nil
    ) throws -> CertifiedAudioPatchMaterialization {
        guard certifiedCompatibilityRuntimeProfile(for: request) == .pokemonTitan else {
            return .empty
        }
        let relativePath = "Audio/SE/ballshake.mp3"
        let sourceURL = (gameRootURL ?? request.resolvedRootURL)
            .appendingPathComponent(relativePath, isDirectory: false)
            .standardizedFileURL
        guard FileManager.default.fileExists(atPath: sourceURL.path(percentEncoded: false)) else {
            return .empty
        }
        let expectedSourceSHA256 = "f445d1c41767f055902e91b59622ebe4971fe733d1e33055a7a2d30e1118379e"
        guard sha256Hex(for: sourceURL) == expectedSourceSHA256 else {
            return CertifiedAudioPatchMaterialization(
                patchDirectories: [],
                assetURLs: [],
                diagnostics: [RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .warning,
                    message: "Pokemon Titan: ballshake.mp3 no coincide con el recurso 2.0 certificado; no se aplicará la corrección de metadatos de audio.",
                    source: "pokemon_titan_audio_patch"
                )]
            )
        }
        let sourceData = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
        guard let strippedData = stripID3v2Tag(from: sourceData),
              sha256Hex(for: strippedData)
                == "3a10f4753f534f9a3763704deff1c19ebea80febe6e5d45d7f4b45e309991a1c" else {
            return CertifiedAudioPatchMaterialization(
                patchDirectories: [],
                assetURLs: [],
                diagnostics: [RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .warning,
                    message: "Pokemon Titan: no se ha podido validar la copia MP3 sin metadatos; se conservará el recurso original.",
                    source: "pokemon_titan_audio_patch"
                )]
            )
        }

        let patchRootURL = stagingDirectory.appendingPathComponent(
            "asset-patches",
            isDirectory: true
        )
        let destinationURL = patchRootURL.appendingPathComponent(
            relativePath,
            isDirectory: false
        )
        try AppPaths.ensureDirectoryExists(at: destinationURL.deletingLastPathComponent())
        try strippedData.write(to: destinationURL, options: .atomic)
        return CertifiedAudioPatchMaterialization(
            patchDirectories: [patchRootURL],
            assetURLs: [destinationURL],
            diagnostics: [RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Pokemon Titan: ballshake.mp3 se servirá desde una copia privada sin la etiqueta ID3 incompatible; los frames de audio originales y la carpeta importada se conservan intactos.",
                source: "pokemon_titan_audio_patch"
            )]
        )
    }

    static func stripID3v2Tag(from data: Data) -> Data? {
        guard data.count >= 11,
              data[0] == 0x49, data[1] == 0x44, data[2] == 0x33,
              (2...4).contains(Int(data[3])),
              data[6] & 0x80 == 0,
              data[7] & 0x80 == 0,
              data[8] & 0x80 == 0,
              data[9] & 0x80 == 0 else {
            return nil
        }
        let payloadSize = (Int(data[6]) << 21)
            | (Int(data[7]) << 14)
            | (Int(data[8]) << 7)
            | Int(data[9])
        let footerSize = data[3] == 4 && data[5] & 0x10 != 0 ? 10 : 0
        let audioOffset = 10 + payloadSize + footerSize
        guard audioOffset < data.count else { return nil }
        return Data(data[audioOffset...])
    }

    public func prepareLaunch(for request: LaunchRequest) throws -> PreparedRGSSLaunch {
        try prepareLaunch(
            for: request,
            processEnvironment: ProcessInfo.processInfo.environment,
            experimentalTurboPreflight: nil
        )
    }

    public func prepareLaunch(
        for request: LaunchRequest,
        processEnvironment: [String: String]
    ) throws -> PreparedRGSSLaunch {
        try prepareLaunch(
            for: request,
            processEnvironment: processEnvironment,
            experimentalTurboPreflight: nil
        )
    }

    func prepareLaunch(
        for request: LaunchRequest,
        processEnvironment: [String: String],
        experimentalTurboPreflight: MacTurboExperimentalPreflight?
    ) throws -> PreparedRGSSLaunch {
        precondition(request.runtimeKind == .rgss, "RGSSRuntimeSession solo acepta runtimes RGSS.")

        let runtimeDirectoryRoot = try AppPaths.runtimeDirectory
        try AppPaths.ensureDirectoryExists(at: runtimeDirectoryRoot)

        let workingDirectory = runtimeDirectoryRoot.appendingPathComponent(request.gameID.uuidString, isDirectory: true)
        let stagingDirectory = runtimeDirectoryRoot.appendingPathComponent(
            "\(request.gameID.uuidString)-staging-\(UUID().uuidString)",
            isDirectory: true
        )
        let stagedContentLeaseDirectory = stagingDirectory
            .appendingPathComponent("content-lease", isDirectory: true)
        if FileManager.default.fileExists(atPath: stagingDirectory.path(percentEncoded: false)) {
            _ = try GameContentExecutionLease.removeAbandonedLeases(
                in: stagingDirectory
            )
            try FileManager.default.removeItem(at: stagingDirectory)
        }
        try AppPaths.ensureDirectoryExists(at: stagingDirectory)
        defer {
            if FileManager.default.fileExists(atPath: stagingDirectory.path(percentEncoded: false)) {
                // Materialization may be interrupted after Game has been
                // sealed but before the completed marker replaces the
                // building marker. The lease scavenger is deliberately able
                // to clear either state (and any hidden partial sibling)
                // without weakening the narrow trusted-parent boundary.
                _ = try? GameContentExecutionLease.removeAbandonedLeases(
                    in: stagingDirectory
                )
                try? FileManager.default.removeItem(at: stagingDirectory)
            }
        }

        let certifiedRuntimeProfile = Self.certifiedCompatibilityRuntimeProfile(for: request)
        let compatibilityFlavor = Self.compatibilityRuntimeFlavor(
            from: processEnvironment,
            certifiedRuntimeProfile: certifiedRuntimeProfile
        )
        let certifiedRuntimeProfileIdentifier = Self.certifiedRuntimeProfileIdentifier(
            certifiedRuntimeProfile,
            flavor: compatibilityFlavor
        )
        let trustedTurboCandidate = certifiedRuntimeProfile.flatMap { _ in
            Self.trustedTurboCandidatePolicy(
                profileIdentifier: certifiedRuntimeProfileIdentifier
            )
        }
        let explicitCertificationLease =
            processEnvironment["RPGMR_CERTIFICATION_CANDIDATE"] == "1" ||
            processEnvironment["RPGMR_CERTIFICATION_STRICT"] == "1"
        let certifiedLeaseRequired: Bool
        if certifiedRuntimeProfile == nil {
            certifiedLeaseRequired = false
        } else if explicitCertificationLease {
            certifiedLeaseRequired = true
        } else if let trustedTurboCandidate,
                  let sourceIdentity = try? GameContentIdentity.compute(
                    engine: request.engine,
                    rootURL: request.resolvedRootURL
                  ) {
            certifiedLeaseRequired =
                sourceIdentity.digest ==
                    trustedTurboCandidate.gameContentFingerprint
        } else {
            certifiedLeaseRequired = false
        }

        var experimentalTurboBlockReason =
            experimentalTurboPreflight?.blockReason
        var admittedExperimentalConsent =
            experimentalTurboPreflight?.admittedConsent
        if explicitCertificationLease {
            admittedExperimentalConsent = nil
            if experimentalTurboPreflight?.admittedConsent != nil {
                experimentalTurboBlockReason =
                    "Turbo EXP se ha excluido de esta ejecución Strict/Candidate."
            }
        }
        if let consent = admittedExperimentalConsent {
            let backupContractSatisfied =
                experimentalTurboPreflight?.hadMutableSaveState != true ||
                experimentalTurboPreflight?
                    .didCreateVerifiedSafetyBackup == true
            if !consent.isStructurallyValid() ||
                consent.identity.gameID != request.gameID ||
                consent.identity.engine != request.engine ||
                !backupContractSatisfied {
                admittedExperimentalConsent = nil
                experimentalTurboBlockReason =
                    "La admisión previa de Turbo EXP no conserva sus invariantes. El juego se ejecutará a ×1."
            }
        }
        if let consent = admittedExperimentalConsent {
            do {
                let currentIdentity =
                    try resolveExperimentalTurboIdentity(
                        for: request,
                        processEnvironment: processEnvironment
                    )
                guard consent.permits(identity: currentIdentity) else {
                    throw MacTurboExperimentalConsentError.invalidIdentity
                }
            } catch {
                admittedExperimentalConsent = nil
                experimentalTurboBlockReason =
                    "La identidad exacta cambió entre el preflight y la preparación. Turbo EXP se ha desactivado y el juego se ejecutará a ×1."
            }
        }

        let shouldMaterializeContentLease =
            certifiedLeaseRequired ||
            admittedExperimentalConsent != nil
        var contentExecutionLease: GameContentExecutionLease?
        if shouldMaterializeContentLease {
            do {
                let lease = try GameContentExecutionLease.materialize(
                    engine: request.engine,
                    sourceRootURL: request.resolvedRootURL,
                    leaseDirectoryURL: stagedContentLeaseDirectory
                )
                guard lease.hasIntactSeal() else {
                    throw GameContentExecutionLeaseError.sealFailed(
                        lease.gameRootURL.lastPathComponent,
                        1
                    )
                }
                contentExecutionLease = lease
            } catch {
                guard !certifiedLeaseRequired else { throw error }
                try? GameContentExecutionLease.removeMaterializedLease(
                    at: stagedContentLeaseDirectory,
                    trustedParentURL: stagingDirectory
                )
                _ = try? GameContentExecutionLease
                    .removeAbandonedLeases(in: stagingDirectory)
                admittedExperimentalConsent = nil
                experimentalTurboBlockReason =
                    "No se ha podido sellar una copia privada del juego. Turbo EXP se ha desactivado y el juego se ejecutará a ×1."
                contentExecutionLease = nil
            }
        }
        if let consent = admittedExperimentalConsent,
           let lease = contentExecutionLease,
           consent.identity.gameContentFingerprint !=
            lease.identity.digest {
            admittedExperimentalConsent = nil
            experimentalTurboBlockReason =
                "La copia privada no coincide con el consentimiento de Turbo EXP. El juego se ejecutará a ×1."
            if !certifiedLeaseRequired {
                try? GameContentExecutionLease.removeMaterializedLease(
                    at: stagedContentLeaseDirectory,
                    trustedParentURL: stagingDirectory
                )
                contentExecutionLease = nil
            }
        }
        let preparationGameRootURL =
            contentExecutionLease?.gameRootURL ?? request.resolvedRootURL
        let resolvedProject = Self.resolveGameProject(
            in: preparationGameRootURL,
            fallbackTitle: request.gameTitle
        )
        let compatibilityProfileMode = Self.compatibilityProfileMode(from: processEnvironment)
        let effectivePreferMetalRenderer = Self.effectivePreferMetalRenderer(
            request: request,
            certifiedRuntimeProfile: certifiedRuntimeProfile,
            processEnvironment: processEnvironment
        )
        let certifiedPokemonZRuntime = certifiedRuntimeProfile == .pokemonZ
        let requestedResolution = try Self.resolveRequestedVariant(
            for: request,
            resolvedProject: resolvedProject,
            processEnvironment: processEnvironment,
            certifiedRuntimeProfile: certifiedRuntimeProfile
        )
        let resolution = Self.resolveRunner(for: requestedResolution.effectiveRequestedVariant)
        let helperCapabilities = try Self.resolveHelperCapabilities(
            for: resolution,
            certifiedRuntimeProfile: certifiedRuntimeProfile
        )
        if let consent = admittedExperimentalConsent {
            let currentHelperFingerprint =
                resolution.runnerExecutableURL.flatMap {
                    try? Data(contentsOf: $0, options: .mappedIfSafe)
                }.map(Self.sha256Hex(for:))
            if consent.identity.selectedRunnerVariant !=
                resolution.selectedVariant ||
                currentHelperFingerprint !=
                consent.identity.helperExecutableFingerprint {
                admittedExperimentalConsent = nil
                experimentalTurboBlockReason =
                    "El helper seleccionado cambió después del consentimiento. Turbo EXP se ha desactivado y el juego se ejecutará a ×1."
                if !certifiedLeaseRequired {
                    try? GameContentExecutionLease.removeMaterializedLease(
                        at: stagedContentLeaseDirectory,
                        trustedParentURL: stagingDirectory
                    )
                    contentExecutionLease = nil
                }
            }
        }
        let bundledSoundFontURL = Self.resolveBundledSoundFontURL(in: resolution.runnerBundleURL)

        let scriptsDirectory = stagingDirectory.appendingPathComponent("compatibility", isDirectory: true)
        try AppPaths.ensureDirectoryExists(at: scriptsDirectory)
        let sourceGameRootPath =
            preparationGameRootURL.path(percentEncoded: false)
        let usesUnicodeGameRootAlias = sourceGameRootPath.unicodeScalars.contains { $0.value > 0x7F }
        let runtimeGameRootURL: URL
        if contentExecutionLease != nil {
            runtimeGameRootURL = preparationGameRootURL
        } else if usesUnicodeGameRootAlias {
            let overlayDirectory = stagingDirectory.appendingPathComponent("overlay", isDirectory: true)
            try AppPaths.ensureDirectoryExists(at: overlayDirectory)
            let aliasURL = overlayDirectory.appendingPathComponent("game-root", isDirectory: true)
            try FileManager.default.createSymbolicLink(
                at: aliasURL,
                withDestinationURL: preparationGameRootURL
            )
            runtimeGameRootURL = aliasURL
        } else {
            runtimeGameRootURL = preparationGameRootURL
        }
        let materializedScripts = try PokemonCompatibilityScriptLibrary.materializeScripts(
            into: scriptsDirectory,
            rootURL: preparationGameRootURL,
            profile: request.compatibilityProfile,
            engine: request.engine,
            runnerVariant: resolution.selectedVariant,
            certifiedRuntimeProfile: certifiedRuntimeProfile,
            objectsHaveID: requestedResolution.detectedGame
                .map { GameAutoProfiler.profile($0).ownRubyHasObjectID } ?? true,
            certificationStrict: processEnvironment["RPGMR_CERTIFICATION_STRICT"] == "1",
            gameplayHarness: processEnvironment["RPGMR_GAMEPLAY_HARNESS"] == "1"
        )
        let disabledCompatibilityBasenames = Self.disabledCompatibilityScriptBasenames(from: processEnvironment)
        let filteredMaterializedScripts = materializedScripts.filtered(
            disablingCompatibilityBasenames: disabledCompatibilityBasenames
        )
        let disabledCompatibilityScriptNames = Self.disabledCompatibilityScriptNames(
            from: materializedScripts,
            matching: disabledCompatibilityBasenames
        )

        let certifiedAudioPatch = try Self.materializeCertifiedAudioPatch(
            for: request,
            in: stagingDirectory,
            gameRootURL: preparationGameRootURL
        )

        let stagingConfigURL = stagingDirectory.appendingPathComponent("mkxp.json")
        let renderedConfig = try MKXPConfigRenderer.render(
            request: request,
            materializedScripts: filteredMaterializedScripts,
            resolvedProject: resolvedProject,
            selectedRunnerVariant: resolution.selectedVariant,
            detectedGame: requestedResolution.detectedGame,
            bundledSoundFontURL: bundledSoundFontURL,
            preferMetalRenderer: effectivePreferMetalRenderer,
            runtimeGameRootURL: runtimeGameRootURL,
            sourceGameRootURL: preparationGameRootURL,
            managedPatchDirectories: certifiedAudioPatch.patchDirectories
        )
        try renderedConfig.jsonString.write(to: stagingConfigURL, atomically: true, encoding: .utf8)
        let activeConfigURL = workingDirectory.appendingPathComponent("mkxp.json", isDirectory: false)
        let finalConfigJSONString = Self.rebasedRuntimeConfigJSON(
            renderedConfig.jsonString,
            from: stagingDirectory,
            to: workingDirectory
        )
        let expectedManifest = try Self.makeCompatibilityManifest(
            for: request,
            workingDirectory: stagingDirectory,
            selectedRunnerVariant: resolution.selectedVariant,
            compatibilityProfile: request.compatibilityProfile,
            materializedScripts: filteredMaterializedScripts,
            renderedConfig: renderedConfig,
            finalConfigJSONString: finalConfigJSONString,
            disabledCompatibilityScriptNames: disabledCompatibilityScriptNames,
            helperExecutableURL: resolution.runnerExecutableURL,
            helperCapabilities: helperCapabilities,
            managedAssetURLs: certifiedAudioPatch.assetURLs
        )
        let runtimeCacheDecision: RuntimeCacheDecision
        if contentExecutionLease != nil {
            runtimeCacheDecision = RuntimeCacheDecision(
                status: .regenerated,
                reason: "sealed_content_lease_per_launch"
            )
        } else {
            runtimeCacheDecision = try Self.resolveRuntimeCacheDecision(
                runtimeDirectory: workingDirectory,
                expectedManifest: expectedManifest
            )
        }
        if runtimeCacheDecision.status == .regenerated {
            let previousLeaseDirectory = workingDirectory
                .appendingPathComponent("content-lease", isDirectory: true)
            try GameContentExecutionLease.removeMaterializedLease(
                at: previousLeaseDirectory,
                trustedParentURL: workingDirectory
            )
            try Self.replaceRuntimeDirectory(at: workingDirectory, with: stagingDirectory)
            try finalConfigJSONString.write(to: activeConfigURL, atomically: true, encoding: .utf8)
            try Self.writeCompatibilityManifest(expectedManifest, to: workingDirectory)
        }

        let activeRuntimeGameRootURL = Self.remapManagedURL(
            runtimeGameRootURL,
            from: stagingDirectory,
            to: workingDirectory
        )

        let activeLauncherBasePreloadScriptURLs = Self.remapManagedURLs(
            renderedConfig.launcherBasePreloadScriptURLs,
            from: stagingDirectory,
            to: workingDirectory
        )
        let activeCompatibilityPreloadScriptURLs = Self.remapManagedURLs(
            renderedConfig.compatibilityPreloadScriptURLs,
            from: stagingDirectory,
            to: workingDirectory
        )
        let activeCompatibilityPostloadScriptURLs = Self.remapManagedURLs(
            renderedConfig.compatibilityPostloadScriptURLs,
            from: stagingDirectory,
            to: workingDirectory
        )
        let activeGameDeclaredPreloadScriptURLs = Self.remapManagedURLs(
            renderedConfig.gameDeclaredPreloadScriptURLs,
            from: stagingDirectory,
            to: workingDirectory
        )
        let activeConventionalGamePreloadURL =
            renderedConfig.conventionalGamePreloadURL.map {
                Self.remapManagedURL(
                    $0,
                    from: stagingDirectory,
                    to: workingDirectory
                )
            }
        let activeLauncherBasePostloadScriptURLs = Self.remapManagedURLs(
            renderedConfig.launcherBasePostloadScriptURLs,
            from: stagingDirectory,
            to: workingDirectory
        )
        let activeGameDeclaredPostloadScriptURLs = Self.remapManagedURLs(
            renderedConfig.gameDeclaredPostloadScriptURLs,
            from: stagingDirectory,
            to: workingDirectory
        )
        let activeEffectivePreloadScriptURLs = Self.remapManagedURLs(
            renderedConfig.effectivePreloadScriptURLs,
            from: stagingDirectory,
            to: workingDirectory
        )
        let activeEffectivePostloadScriptURLs = Self.remapManagedURLs(
            renderedConfig.effectivePostloadScriptURLs,
            from: stagingDirectory,
            to: workingDirectory
        )
        let runtimeTempDirectory = workingDirectory.appendingPathComponent("tmp", isDirectory: true)
        try AppPaths.ensureDirectoryExists(at: runtimeTempDirectory)
        let syntheticHomeDirectory = try Self.prepareSyntheticHomeDirectory(
            in: workingDirectory,
            saveRoot: request.saveLocation.url
        )
        let stagedLegacyConfigURL = try Self.stageLegacyConfigFallbackIfRequested(
            configURL: activeConfigURL,
            in: resolution.runnerBundleURL,
            processEnvironment: processEnvironment
        )

        var environment = processEnvironment
        [
            "RPGMR_CONTENT_LEASE_ROOT",
            "RPGMR_CONTENT_LEASE_GAME_ROOT",
            "RPGMR_CONTENT_LEASE_FINGERPRINT",
            "RPGMR_CONTENT_LEASE_IDENTITY_ALGORITHM",
            "RPGMR_CONTENT_LEASE_SCHEMA_VERSION",
            "RPGMR_CONTENT_IDENTITY_SCHEMA_VERSION",
            "RPGMR_CONTENT_LEASE_ID",
            "RPGMR_CONTENT_LEASE_SEAL_WITNESS_ALGORITHM",
            "RPGMR_CONTENT_LEASE_SEAL_WITNESS",
            "RPGMR_CONTENT_LEASE_SEALED",
            "RPGMR_RUNTIME_CONFIG_LIVE_ATTESTATION",
            "RPGMR_TURBO_EXPERIMENTAL_ADMITTED",
            "RPGMR_TURBO_EXPERIMENTAL_CONSENT_ID",
            "RPGMR_TURBO_EXPERIMENTAL_PROFILE_IDENTIFIER",
            "RPGMR_TURBO_EXPERIMENTAL_LAUNCH_PROFILE_FINGERPRINT",
            "RPGMR_TURBO_EXPERIMENTAL_GAME_FINGERPRINT",
            "RPGMR_TURBO_EXPERIMENTAL_HELPER_FINGERPRINT",
            "RPGMR_TURBO_EXPERIMENTAL_HOST_FINGERPRINT",
            "RPGMR_TURBO_EXPERIMENTAL_APP_VERSION",
            "RPGMR_TURBO_EXPERIMENTAL_BUILD_NUMBER",
            "RPGMR_TURBO_EXPERIMENTAL_RUNNER_VARIANT",
            "RPGMR_TURBO_EXPERIMENTAL_BACKUP_VERIFIED",
            "RPGMR_TURBO_EXPERIMENTAL_NO_SAVE_STATE",
            "RPGMR_TURBO_EXPERIMENTAL_BLOCK_REASON",
            "RPGMR_NETWORK_POLICY",
            "RPGMR_NETWORK_CONSENT"
        ].forEach {
            environment.removeValue(forKey: $0)
        }
        environment["MKXPZ_CONFIG_PATH"] = activeConfigURL.path(percentEncoded: false)
        environment["MKXPZ_APPLE_RUNNER_VARIANT"] = resolution.selectedVariant.rawValue
        environment["MKXPZ_REQUESTED_RUNNER_VARIANT"] = resolution.requestedVariant.rawValue
        environment["MKXPZ_REQUESTED_RUNTIME"] = resolution.requestedVariant.requestedRuntimeVersion
        environment["MKXPZ_SELECTED_RUNTIME"] = resolution.selectedVariant.requestedRuntimeVersion
        environment["MKXPZ_GAME_TITLE"] = request.gameTitle
        environment["MKXPZ_GAME_ROOT"] =
            activeRuntimeGameRootURL.path(percentEncoded: false)
        environment["RPGMR_RUNTIME_ROOT"] =
            workingDirectory.path(percentEncoded: false)
        if let helperRootURL = resolution.runnerBundleURL.map({
            Self.helperRootURL(runnerBundleURL: $0, bundledSoundFontURL: bundledSoundFontURL)
        }) {
            environment["RPGMR_HELPER_ROOT"] =
                helperRootURL.path(percentEncoded: false)
        }
        if let contentExecutionLease {
            let activeLeaseDirectory = workingDirectory
                .appendingPathComponent("content-lease", isDirectory: true)
            environment["RPGMR_CONTENT_LEASE_ROOT"] =
                activeLeaseDirectory.path(percentEncoded: false)
            environment["RPGMR_CONTENT_LEASE_GAME_ROOT"] =
                activeRuntimeGameRootURL.path(percentEncoded: false)
            environment["RPGMR_CONTENT_LEASE_FINGERPRINT"] =
                contentExecutionLease.identity.digest
            environment["RPGMR_CONTENT_LEASE_IDENTITY_ALGORITHM"] =
                contentExecutionLease.identity.algorithm
            environment["RPGMR_CONTENT_LEASE_SCHEMA_VERSION"] =
                String(contentExecutionLease.schemaVersion)
            environment["RPGMR_CONTENT_IDENTITY_SCHEMA_VERSION"] =
                String(contentExecutionLease.identity.schemaVersion)
            environment["RPGMR_CONTENT_LEASE_ID"] =
                contentExecutionLease.leaseID.uuidString.lowercased()
            environment[
                "RPGMR_CONTENT_LEASE_SEAL_WITNESS_ALGORITHM"
            ] = "rpgmr-content-lease-seal-witness-v1"
            environment["RPGMR_CONTENT_LEASE_SEAL_WITNESS"] =
                contentExecutionLease.sealWitnessDigest
            environment["RPGMR_CONTENT_LEASE_SEALED"] = "1"
        } else {
            // Universal Turbo is authorized inside an already-running ordinary
            // session. Enable a native live-SHA baseline without creating the
            // immutable content lease reserved for Certified/EXP.
            environment["RPGMR_RUNTIME_CONFIG_LIVE_ATTESTATION"] = "1"
        }
        if let consent = admittedExperimentalConsent {
            let identity = consent.identity
            environment["RPGMR_TURBO_EXPERIMENTAL_ADMITTED"] = "1"
            environment["RPGMR_TURBO_EXPERIMENTAL_CONSENT_ID"] =
                consent.consentID.uuidString.lowercased()
            environment[
                "RPGMR_TURBO_EXPERIMENTAL_PROFILE_IDENTIFIER"
            ] = identity.profileIdentifier
            environment[
                "RPGMR_TURBO_EXPERIMENTAL_LAUNCH_PROFILE_FINGERPRINT"
            ] = identity.launchProfileFingerprint
            environment["RPGMR_TURBO_EXPERIMENTAL_GAME_FINGERPRINT"] =
                identity.gameContentFingerprint
            environment["RPGMR_TURBO_EXPERIMENTAL_HELPER_FINGERPRINT"] =
                identity.helperExecutableFingerprint
            environment["RPGMR_TURBO_EXPERIMENTAL_HOST_FINGERPRINT"] =
                identity.hostBuildFingerprint
            environment["RPGMR_TURBO_EXPERIMENTAL_APP_VERSION"] =
                identity.appVersion
            environment["RPGMR_TURBO_EXPERIMENTAL_BUILD_NUMBER"] =
                identity.buildNumber
            environment["RPGMR_TURBO_EXPERIMENTAL_RUNNER_VARIANT"] =
                identity.selectedRunnerVariant.rawValue
            environment["RPGMR_TURBO_EXPERIMENTAL_BACKUP_VERIFIED"] =
                experimentalTurboPreflight?
                    .didCreateVerifiedSafetyBackup == true ? "1" : "0"
            environment["RPGMR_TURBO_EXPERIMENTAL_NO_SAVE_STATE"] =
                experimentalTurboPreflight?.hadMutableSaveState == true
                    ? "0" : "1"
        } else if let experimentalTurboBlockReason {
            environment["RPGMR_TURBO_EXPERIMENTAL_BLOCK_REASON"] =
                experimentalTurboBlockReason
        }
        environment["MKXPZ_SAVE_ROOT"] = request.saveLocation.url.path(percentEncoded: false)
        environment["RPGMR_SAVE_ROOT"] = request.saveLocation.url.path(percentEncoded: false)
        environment["RPGMR_CONTROL_PROTOCOL"] = "1"
        environment["MKXPZ_HOST_EXPLAINS_ERRORS"] = "1"
        environment["RPGMR_GAME_ID"] = request.gameID.uuidString
        let controllerProfileURL = try AppPaths().controllerProfilesDirectoryURL
            .appendingPathComponent("\(request.gameID.uuidString).json", isDirectory: false)
        environment["RPGMR_CONTROLLER_PROFILE_PATH"] = controllerProfileURL.path(percentEncoded: false)
        if let realHome = processEnvironment["HOME"], !realHome.isEmpty {
            environment["RPGMR_REAL_HOME"] = realHome
        }
        let syntheticHomePath = syntheticHomeDirectory.path(percentEncoded: false)
        environment["HOME"] = syntheticHomePath
        environment["USERPROFILE"] = syntheticHomePath
        environment["HOMEPATH"] = syntheticHomePath
        environment["RPGMR_SYNTHETIC_HOME"] = syntheticHomePath
        environment["MKXPZ_SAVE_NAMESPACE"] = request.gameID.uuidString
        environment["MKXPZ_MACOS_METAL"] = renderedConfig.effectivePreferMetalRenderer ? "1" : "0"
        environment["MKXPZ_COMPAT_RUNTIME_FLAVOR"] = compatibilityFlavor.rawValue
        environment["MKXPZ_COMPAT_PROFILE_MODE"] = compatibilityProfileMode.rawValue
        environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_PROFILE"] = compatibilityFlavor == .standaloneParity
            ? "standaloneParity"
            : materializedScripts.essentialsScriptPackProfile.rawValue
        environment["MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES"] = materializedScripts.essentialsScriptPackCapabilities
            .map(\.rawValue)
            .sorted()
            .joined(separator: ",")
        environment["MKXPZ_WINDOWS_GAME_DLL_SUPPORT"] = materializedScripts.supportedWindowsGamePluginFamilies
            .map(\.envDescriptor)
            .joined(separator: ",")
        environment["MKXPZ_COMPAT_GENERATOR_VERSION"] = Self.compatibilityGeneratorVersion
        environment["MKXPZ_RUNTIME_CACHE_STATUS"] = runtimeCacheDecision.status.rawValue
        environment["MKXPZ_HELPER_SHA256"] = expectedManifest.helperExecutableSHA256 ?? "missing"
        let audioPolicy = certifiedRuntimeProfile?.audioPolicy ?? .qualityProtected
        environment["MKXPZ_AUDIO_OUTPUT_LIMITER"] = audioPolicy.enablesOutputLimiter ? "1" : "0"
        environment["MKXPZ_AUDIO_SE_RESAMPLER"] = audioPolicy.preferredEffectResampler.rawValue
        environment["MKXPZ_AUDIO_DIAGNOSTICS"] = audioPolicy.enablesDiagnosticsByDefault ? "1" : "0"
        if certifiedRuntimeProfile == .pokemonRejuvenation
            || certifiedRuntimeProfile == .pokemonUranium {
            // Rejuvenation's updater and Uranium's legacy OnlineScripts both
            // execute remotely supplied Ruby. Network services are mediated
            // by the host with explicit consent and verified artifacts, so the
            // embedded game process is deliberately offline.
            environment["RPGMR_NETWORK_POLICY"] = "certified_offline"
        } else {
            // As on iOS: a game reaches the internet only when the player lets
            // it. Without a decision the helper asks before the first
            // connection (networkConsentRequested); "No permitir" keeps it
            // offline.
            switch internetPermissions.permission(for: request.gameID) {
            case .denied?:
                environment["RPGMR_NETWORK_POLICY"] = "certified_offline"
            case .allowed?:
                environment["RPGMR_NETWORK_POLICY"] = "game_online"
                environment["RPGMR_NETWORK_CONSENT"] = "allowed"
            case nil:
                environment["RPGMR_NETWORK_POLICY"] = "game_online"
            }
        }
        if certifiedRuntimeProfile != nil {
            environment["MKXPZ_CERTIFIED_RUNTIME_PROFILE"] = certifiedRuntimeProfileIdentifier
            environment["MKXPZ_NATIVE_XP_ROUTE"] = "experimental_only"
        }
        if request.runtimeKind == .rgss, certifiedRuntimeProfileIdentifier != "pokemon_z_standalone_parity" {
            let defaultTelemetry = compatibilityProfileMode == .profile ? "1" : "0"
            environment["MKXPZ_RGSS_TELEMETRY"] = processEnvironment["MKXPZ_RGSS_TELEMETRY"] ?? defaultTelemetry
            environment["MKXPZ_RGSS_TELEMETRY_LEVEL"] = processEnvironment["MKXPZ_RGSS_TELEMETRY_LEVEL"] ?? "summary"
            environment["MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY"] = processEnvironment["MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY"] ?? "0"
            environment["MKXPZ_RGSS_VERBOSE_VISUAL_TELEMETRY"] = processEnvironment["MKXPZ_RGSS_VERBOSE_VISUAL_TELEMETRY"] ?? "0"
        }
        if compatibilityProfileMode == .profile {
            environment["MKXPZ_ENABLE_COMPAT_PROFILING"] = "1"
            environment["MKXPZ_ENABLE_RUBY_HOTSPOT_PROFILER"] = processEnvironment["MKXPZ_ENABLE_RUBY_HOTSPOT_PROFILER"] ?? "1"
        }
        if request.runtimeKind == .rgss {
            let tempRoot = runtimeTempDirectory.path(percentEncoded: false)
            environment["MKXPZ_TEMP_ROOT"] = tempRoot
            environment["TEMP"] = tempRoot
            environment["TMP"] = tempRoot
            environment["TMPDIR"] = tempRoot
        }
        if let detectedBundledRubyVersion = requestedResolution.detectedGame?.bundledRubyVersion ?? request.detectedBundledRubyVersion {
            environment["MKXPZ_DETECTED_BUNDLED_RUBY"] = detectedBundledRubyVersion
        }
        if let selectionReason = requestedResolution.selectionReason {
            environment["MKXPZ_SELECTION_REASON"] = selectionReason
        }
        if let fallbackReason = resolution.fallbackReason {
            environment["MKXPZ_FALLBACK_REASON"] = fallbackReason
        }
        if !disabledCompatibilityScriptNames.isEmpty {
            environment["RPGMR_DEBUG_DISABLE_COMPAT"] = disabledCompatibilityScriptNames.joined(separator: ",")
        }

        let launchArguments: [String] = []
        var summary = [
            "Motor: \(request.engine.displayName)",
            "Modo de runtime: \(request.runtimeSelectionMode == .automatic ? "automático" : "manual")",
            "Runtime solicitado: \(requestedResolution.originallyRequestedVariant.requestedRuntimeVersion)",
            "Runner seleccionado: \(resolution.selectedVariant.rawValue)",
            "Cache runtime: \(runtimeCacheDecision.status.rawValue) (\(runtimeCacheDecision.reason))",
            "Generador compatibilidad: \(Self.compatibilityGeneratorVersion)",
            "Sabor runtime compatibilidad: \(compatibilityFlavor.summaryName)",
            "Ruby embebido del juego: \(requestedResolution.detectedGame?.bundledRubyVersion ?? request.detectedBundledRubyVersion ?? "no detectado")",
            "INI resuelto: \(resolvedProject.iniURL?.lastPathComponent ?? "\(resolvedProject.execName).ini")",
            "Config runtime: \(activeConfigURL.path(percentEncoded: false))",
            "Save root: \(request.saveLocation.url.path(percentEncoded: false))",
            "HOME aislado: \(syntheticHomePath)",
            "Config del juego: \(renderedConfig.gameConfigURL?.lastPathComponent ?? "no encontrada")",
            "Claves heredadas: \(renderedConfig.mergedGameKeys.isEmpty ? "ninguna" : renderedConfig.mergedGameKeys.joined(separator: ", "))",
            "Config legacy helper: \(stagedLegacyConfigURL?.path(percentEncoded: false) ?? "no preparada")",
            "Scripts: \(resolvedProject.scriptsRelativePath ?? "no definidos en INI")",
            "Preloads base launcher: \(activeLauncherBasePreloadScriptURLs.isEmpty ? "ninguno" : activeLauncherBasePreloadScriptURLs.map { $0.lastPathComponent }.joined(separator: ", "))",
            "Preloads declarados por el juego: \(renderedConfig.gameDeclaredPreloadScriptURLs.isEmpty ? "ninguno" : renderedConfig.gameDeclaredPreloadScriptURLs.map { $0.lastPathComponent }.joined(separator: ", "))",
            "preload.rb convencional: \(renderedConfig.conventionalGamePreloadURL?.lastPathComponent ?? "no detectado")",
            "Preloads compatibilidad: \(activeCompatibilityPreloadScriptURLs.isEmpty ? "ninguno" : activeCompatibilityPreloadScriptURLs.map { $0.lastPathComponent }.joined(separator: ", "))",
            "Preloads efectivos: \(activeEffectivePreloadScriptURLs.isEmpty ? "ninguno" : activeEffectivePreloadScriptURLs.map { $0.lastPathComponent }.joined(separator: ", "))",
            "Postloads base launcher: \(activeLauncherBasePostloadScriptURLs.isEmpty ? "ninguno" : activeLauncherBasePostloadScriptURLs.map { $0.lastPathComponent }.joined(separator: ", "))",
            "Postloads declarados por el juego: \(renderedConfig.gameDeclaredPostloadScriptURLs.isEmpty ? "ninguno" : renderedConfig.gameDeclaredPostloadScriptURLs.map { $0.lastPathComponent }.joined(separator: ", "))",
            "Postloads compatibilidad: \(activeCompatibilityPostloadScriptURLs.isEmpty ? "ninguno" : activeCompatibilityPostloadScriptURLs.map { $0.lastPathComponent }.joined(separator: ", "))",
            "Postloads efectivos: \(activeEffectivePostloadScriptURLs.isEmpty ? "ninguno" : activeEffectivePostloadScriptURLs.map { $0.lastPathComponent }.joined(separator: ", "))",
            "Ruby load paths: \(renderedConfig.effectiveRubyLoadpaths.isEmpty ? "ninguno" : renderedConfig.effectiveRubyLoadpaths.joined(separator: ", "))",
            "Compatibilidad ruby18: \(activeEffectivePreloadScriptURLs.contains(where: { $0.lastPathComponent == "ruby18corecompat.rb" }) ? "activada" : "no aplicada")",
            "Filtro de warnings ruby18: \(activeEffectivePreloadScriptURLs.contains(where: { $0.lastPathComponent == "ruby18warningfilter.rb" }) ? "activado" : "no aplicado")",
            "Compatibilidad texto ruby18: \(activeEffectivePostloadScriptURLs.contains(where: { $0.lastPathComponent == "ruby18textinputcompat_postload.rb" }) ? "activada" : "no aplicada")",
            "Temp root runtime: \(environment["MKXPZ_TEMP_ROOT"] ?? environment["TMPDIR"] ?? "no configurado")",
            "Backend preferido: \(renderedConfig.effectivePreferMetalRenderer ? "Metal" : "OpenGL")",
            "Smooth scaling: \(renderedConfig.effectiveSmoothScaling)/\(renderedConfig.effectiveSmoothScalingDown)",
            "Bitmap scaling: \(renderedConfig.effectiveBitmapSmoothScaling)/\(renderedConfig.effectiveBitmapSmoothScalingDown)",
            "Integer scaling: \(renderedConfig.effectiveIntegerScalingActive ? "activo" : "inactivo")",
            "Last-mile scaling: \(renderedConfig.effectiveIntegerScalingLastMile ? "activo" : "inactivo")",
            "FontScale: \(String(format: "%.2f", renderedConfig.effectiveFontScale))",
            "Font kerning: \(renderedConfig.effectiveFontKerning ? "activo" : "desactivado")",
            "Font hinting: \(renderedConfig.effectiveFontHinting)",
            "Font height reporting: \(renderedConfig.effectiveFontHeightReporting)",
            "Font outline crop: \(renderedConfig.effectiveFontOutlineCrop ? "activo" : "desactivado")",
            "FontSub: \(renderedConfig.effectiveFontSubs.isEmpty ? "ninguno" : renderedConfig.effectiveFontSubs.joined(separator: ", "))",
            "Path cache: \(request.runtimeProfile.usePathCache ? "activado" : "desactivado")",
            "Pokemon fixes: \(request.compatibilityProfile.pokemonEssentialsFixes ? "activado" : "desactivado")",
            "Helper MKXP: \(resolution.runnerBundleSource?.displayName ?? "no detectado")",
            "SoundFont: \(renderedConfig.resolvedSoundFontURL?.path(percentEncoded: false) ?? renderedConfig.effectiveSoundFont ?? "no configurado")"
        ]
        if let certifiedRuntimeProfile {
            summary.append("\(certifiedRuntimeProfile.displayName): perfil candidato mkxp-z activo; la certificación requiere evidencia automatizada y manual.")
        }
        if let contentExecutionLease {
            summary.append(
                "Lease de ejecución: schema=\(contentExecutionLease.schemaVersion) identity=\(contentExecutionLease.identity.algorithm):\(contentExecutionLease.identity.digest) root=\(activeRuntimeGameRootURL.path(percentEncoded: false))"
            )
        }
        if admittedExperimentalConsent != nil {
            summary.append(
                "Turbo EXP: preadmitido solo para ×1,25 con audio silenciado; backup=\(experimentalTurboPreflight?.didCreateVerifiedSafetyBackup == true ? "verificado" : "sin partida mutable") y lease sellado pendiente de atestación nativa."
            )
        } else if let experimentalTurboBlockReason {
            summary.append("Turbo EXP: \(experimentalTurboBlockReason)")
        }
        if let selectionReason = requestedResolution.selectionReason {
            summary.append("Selección automática: \(selectionReason)")
        }
        if let fallbackReason = resolution.fallbackReason {
            summary.append("Fallback: \(fallbackReason)")
        }
        if !disabledCompatibilityScriptNames.isEmpty {
            summary.append("Compatibilidad desactivada por debug: \(disabledCompatibilityScriptNames.joined(separator: ", "))")
        }

        var preflightDiagnostics = renderedConfig.preflightDiagnostics
        preflightDiagnostics.append(contentsOf: certifiedAudioPatch.diagnostics)
        if let contentExecutionLease {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Contenido materializado por lanzamiento en raíz privada COW, sellada read-only e inmutable; schema=\(contentExecutionLease.schemaVersion) identity=\(contentExecutionLease.identity.algorithm):\(contentExecutionLease.identity.digest).",
                    source: "sealed_content_execution_lease"
                )
            )
        }
        if admittedExperimentalConsent != nil {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message:
                        "Turbo EXP preadmitido para la identidad exacta: ×1,25 máximo, audio silenciado, copia previa verificada cuando había partida y lease sellado. La atestación nativa posterior al arranque aún puede degradarlo a ×1.",
                    source: "turbo_experimental_preflight"
                )
            )
        } else if let experimentalTurboBlockReason {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .warning,
                    message: experimentalTurboBlockReason,
                    source: "turbo_experimental_preflight"
                )
            )
        }
        if usesUnicodeGameRootAlias {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Se usará un alias privado ASCII para conservar exactamente la ruta Unicode del juego importado; el contenido original no se modifica.",
                    source: "unicode_game_root_alias"
                )
            )
        }
        if let certifiedRuntimeProfile {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "\(certifiedRuntimeProfile.displayName): se probará el perfil candidato mkxp-z/preload; perfil=\(certifiedRuntimeProfileIdentifier) ruby=\(resolution.selectedVariant.rawValue) pantalla=\(request.runtimeProfile.screenSize.width)x\(request.runtimeProfile.screenSize.height).",
                    source: "pokemon_candidate_runtime_selected"
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonOpalo {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Opalo: el input de confirmación se limita al polling real de portada para no bloquear el selector Normal/Nuzlocke anidado bajo Scene_Intro; patch_id=pokemon_opalo_nested_confirm_scope_v1.",
                    source: "pokemon_opalo_nested_confirm_scope_patch"
                )
            )
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Opalo: el desplazamiento de mapa usará SynchronizedTilemap en lugar de reconstruir CustomTilemap en Ruby; patch_id=pokemon_opalo_native_tilemap_scroll_v1 target=pokemon_opalo reason=custom_tilemap_scroll_repaint_hitches regression=profile_scoped_native_tilemap_ruby18_metal_40fps.",
                    source: "pokemon_opalo_native_tilemap_scroll_patch"
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonIberia {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Iberia: el desplazamiento de mapa usará SynchronizedTilemap en lugar de reconstruir CustomTilemap en Ruby; patch_id=pokemon_iberia_native_tilemap_scroll_v1 target=pokemon_iberia reason=custom_tilemap_scroll_repaint_hitches regression=profile_scoped_native_tilemap_ruby18_metal_40fps.",
                    source: "pokemon_iberia_native_tilemap_scroll_patch"
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonTitan {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Titan: el desplazamiento de mapa usará SynchronizedTilemap en lugar de reconstruir CustomTilemap en Ruby; patch_id=pokemon_titan_native_tilemap_scroll_v1 target=pokemon_titan reason=custom_tilemap_scroll_repaint_hitches regression=profile_scoped_native_tilemap_ruby18_metal_40fps.",
                    source: "pokemon_titan_native_tilemap_scroll_patch"
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonAfricanvs {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Africanvs: el juego conservará Graphics.frame_rate como reloj de 40/120/60 FPS y el desplazamiento usará SynchronizedTilemap para sus tilesets de hasta 256x25000; patch_id=pokemon_africanvs_native_tilemap_scroll_v1 target=pokemon_africanvs reason=custom_tilemap_mega_surface regression=profile_scoped_native_tilemap_ruby18_game_owned_pacing.",
                    source: "pokemon_africanvs_native_tilemap_scroll_patch"
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonZ ||
            certifiedRuntimeProfile == .pokemonIberia ||
            certifiedRuntimeProfile == .pokemonTitan ||
            certifiedRuntimeProfile == .pokemonOpalo ||
            certifiedRuntimeProfile == .pokemonAfricanvs {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "SynchronizedTilemap sincronizará también autotiles estáticos de un fotograma para evitar regiones transparentes/negras, omitiendo slots ausentes sin entregarlos al setter nativo; patch_id=pokemon_synchronized_static_autotile_sync_v2 targets=pokemon_z,pokemon_iberia,pokemon_titan,pokemon_opalo,pokemon_africanvs reason=single_frame_autotile_not_forwarded regression=static_animated_and_nil_autotile_proxy_sync.",
                    source: "pokemon_synchronized_static_autotile_sync_patch"
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonAnil {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Añil A/B: el limitador mkxp-z y Graphics.frame_rate usarán 60 FPS, conservando el límite físico de dash en 8 tiles/s; patch_id=pokemon_anil_60fps_clock_match_v1 target=pokemon_anil reason=match_original_mkxp_60fps regression=wall_clock_and_dash_40_vs_60.",
                    source: "pokemon_anil_60fps_clock_match_patch"
                )
            )
        }
        if certifiedPokemonZRuntime {
            let titleAssets = Self.existingPokemonZTitleAssets(
                in: preparationGameRootURL
            )
            let titleBGM = Self.existingPokemonZTitleBGM(
                in: preparationGameRootURL
            )
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Z: se probará el perfil candidato mkxp-z standalone parity; nativeXP queda reservado para diagnóstico experimental.",
                    source: "pokemon_z_candidate_runtime_selected"
                )
            )
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: titleAssets.count >= Self.pokemonZTitleAssetRelativePaths.count ? .info : .warning,
                    message: "Assets de animación de título detectados: \(titleAssets.isEmpty ? "ninguno" : titleAssets.joined(separator: ", ")).",
                    source: "pokemon_z_boot_animation_probe"
                )
            )
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: titleBGM.isEmpty ? .warning : .info,
                    message: "BGM de título candidata detectada: \(titleBGM.isEmpty ? "ninguna" : titleBGM.joined(separator: ", ")).",
                    source: "pokemon_z_audio_lifecycle_probe"
                )
            )
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Input y gameplay se validarán en helper RGSS completo; no se aceptan frames estáticos como jugabilidad.",
                    source: "pokemon_z_gameplay_input_probe"
                )
            )
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Transiciones Scene_Intro, PokemonLoad y Scene_Map quedan bajo observación del perfil candidato.",
                    source: "pokemon_z_scene_transition_probe"
                )
            )
        }
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Config runtime generada en \(activeConfigURL.path(percentEncoded: false)).",
                source: "RGSSRuntimeKit"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Se pasará MKXPZ_CONFIG_PATH=\(activeConfigURL.path(percentEncoded: false)).",
                source: "RGSSRuntimeKit"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Save namespace aislado: gameID=\(request.gameID.uuidString) root=\(request.saveLocation.url.path(percentEncoded: false)).",
                source: "save_namespace_selected"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "HOME sintético preparado en \(syntheticHomePath); Documents/RGSS Game y Library/Application Support/RGSS Game apuntan al save root aislado.",
                source: "synthetic_home_v1"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Perfil de pacing para gameplay: mode=\(request.runtimeProfile.rgssFramePacingMode.rawValue) fixedFramerate=\(request.runtimeProfile.customFixedFramerate.map(String.init) ?? "runtime") frameSkip=\(request.runtimeProfile.customFrameSkip ? "on" : "off") syncToRefreshrate=\(request.runtimeProfile.customSyncToRefreshrate ? "on" : "off").",
                source: "compat_player_movement_probe"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Runtime cache \(runtimeCacheDecision.status.rawValue): \(runtimeCacheDecision.reason).",
                source: "runtime_cache_status"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Compatibility generator version \(Self.compatibilityGeneratorVersion).",
                source: "generator_version"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: [
                    "profile=\(certifiedRuntimeProfileIdentifier)",
                    "flavor=\(compatibilityFlavor.rawValue)",
                    "renderer=\(renderedConfig.effectivePreferMetalRenderer ? "metal" : "opengl")",
                    "generator=\(Self.compatibilityGeneratorVersion)",
                    "profile_mode=\(compatibilityProfileMode.rawValue)",
                    "cache=\(runtimeCacheDecision.status.rawValue)",
                    "reason=\(runtimeCacheDecision.reason)",
                    "ruby=\(resolution.selectedVariant.rawValue)",
                    "helper=\(resolution.runnerExecutableURL?.path(percentEncoded: false) ?? "missing")",
                    "helper_sha256=\(expectedManifest.helperExecutableSHA256 ?? "missing")",
                    "manifest=compatibility_manifest.json",
                    "config=\(activeConfigURL.path(percentEncoded: false))",
                    "preloads=\(activeCompatibilityPreloadScriptURLs.map(\.lastPathComponent).joined(separator: ","))",
                    "postloads=\(activeCompatibilityPostloadScriptURLs.map(\.lastPathComponent).joined(separator: ","))"
                ].joined(separator: " "),
                source: "compat_runtime_staging_profile"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: [
                    "renderer=\(renderedConfig.effectivePreferMetalRenderer ? "metal" : "opengl")",
                    "profile=\(certifiedRuntimeProfileIdentifier)",
                    "flavor=\(compatibilityFlavor.rawValue)",
                    "ruby=\(resolution.selectedVariant.rawValue)",
                    "generator=\(Self.compatibilityGeneratorVersion)",
                    "config=\(activeConfigURL.path(percentEncoded: false))"
                ].joined(separator: " "),
                source: "compat_renderer_selected"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: (activeLauncherBasePreloadScriptURLs + activeCompatibilityPreloadScriptURLs)
                    .map(\.lastPathComponent)
                    .joined(separator: ", "),
                source: "materialized_preloads"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: (activeCompatibilityPostloadScriptURLs + activeLauncherBasePostloadScriptURLs)
                    .map(\.lastPathComponent)
                    .joined(separator: ", "),
                source: "materialized_postloads"
            )
        )
        if let stagedLegacyConfigURL {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Se ha sincronizado mkxp.json en \(stagedLegacyConfigURL.path(percentEncoded: false)) para helpers legacy.",
                    source: "RGSSRuntimeKit"
                )
            )
        } else {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "No se muta el bundle mkxp-z compartido; el helper leerá la configuración por MKXPZ_CONFIG_PATH.",
                    source: "legacy_helper_config_isolated"
                )
            )
        }
        if let runnerBundleURL = resolution.runnerBundleURL {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: resolution.runnerBundleSource == .embeddedBundle ? .info : .warning,
                    message: "Helper mkxp-z resuelto desde \(resolution.runnerBundleSource?.displayName ?? "origen desconocido"): \(runnerBundleURL.path(percentEncoded: false)).",
                    source: "mkxp_helper_resolution"
                )
            )
        } else {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .error,
                    message: "No se ha encontrado mkxp-z para \(resolution.selectedVariant.rawValue). Se esperaba un helper embebido en MKXP/\(resolution.selectedVariant.artifactFolderName) o un fallback de desarrollo en BuildArtifacts/MKXP.",
                    source: "mkxp_helper_missing"
                )
            )
        }
        if resolution.runnerBundleURL != nil, resolution.runnerExecutableURL == nil {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .error,
                    message: "El bundle de mkxp-z para \(resolution.selectedVariant.rawValue) existe, pero no expone un ejecutable lanzable en Contents/MacOS.",
                    source: "mkxp_helper_missing_executable"
                )
            )
        }
        if !disabledCompatibilityScriptNames.isEmpty {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Se excluirán scripts de compatibilidad por RPGMR_DEBUG_DISABLE_COMPAT: \(disabledCompatibilityScriptNames.joined(separator: ", ")).",
                    source: "compat_override"
                )
            )
        }
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Cadena de preloads efectiva: \(renderedConfig.effectivePreloadScriptURLs.isEmpty ? "ninguna" : renderedConfig.effectivePreloadScriptURLs.map { $0.lastPathComponent }.joined(separator: ", ")).",
                source: "preload_chain"
            )
        )
        preflightDiagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Cadena de postloads efectiva: \(renderedConfig.effectivePostloadScriptURLs.isEmpty ? "ninguna" : renderedConfig.effectivePostloadScriptURLs.map { $0.lastPathComponent }.joined(separator: ", ")).",
                source: "postload_chain"
            )
        )
        if let selectionReason = requestedResolution.selectionReason {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: selectionReason,
                    source: "RGSSRuntimeKit"
                )
            )
        } else if request.runtimeSelectionMode == .manual,
                  let recommendedRubyVersion = requestedResolution.detectedGame?.recommendedRubyVersion ?? request.recommendedRubyVersion,
                  recommendedRubyVersion != request.runtimeProfile.rubyVersion {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .warning,
                    message: "El juego recomienda \(recommendedRubyVersion.rawValue), pero se respetará la selección manual \(request.runtimeProfile.rubyVersion.rawValue).",
                    source: "RGSSRuntimeKit"
                )
            )
        }
        if activeEffectivePreloadScriptURLs.contains(where: { $0.lastPathComponent == "ruby18corecompat.rb" }) {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Compatibilidad ruby18 activada antes del script pack.",
                    source: "RGSSRuntimeKit"
                )
            )
        }
        if activeEffectivePreloadScriptURLs.contains(where: { $0.lastPathComponent.hasSuffix("warningfilter.rb") }) {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Filtro de warnings Ruby activado antes del script pack.",
                    source: "RGSSRuntimeKit"
                )
            )
        }
        if activeEffectivePreloadScriptURLs.contains(where: { $0.lastPathComponent == "ruby18macosenvcompat.rb" }),
           let tempRoot = environment["MKXPZ_TEMP_ROOT"] ?? environment["TMPDIR"] {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Compatibilidad macOS para TEMP/TMP/TMPDIR activada con raíz \(tempRoot).",
                    source: "ruby18_env_compat_loaded"
                )
            )
        }
        if activeEffectivePreloadScriptURLs.contains(where: { $0.lastPathComponent == "win32_wrap.rb" }) {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Shim Win32API cargado antes del script pack para RGSS clásico.",
                    source: "win32api_shim_loaded"
                )
            )
        }
        if activeEffectivePostloadScriptURLs.contains(where: { $0.lastPathComponent == "ruby18textinputcompat_postload.rb" }) {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Compatibilidad de escenas de texto ruby18 cargada por postload.",
                    source: "text_input_scene_compat_loaded"
                )
            )
        }
        if !renderedConfig.effectiveFontSubs.isEmpty {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "FontSub efectivo: \(renderedConfig.effectiveFontSubs.joined(separator: ", ")).",
                    source: "RGSSRuntimeKit"
                )
            )
        }
        if !renderedConfig.addedFontSubs.isEmpty {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Fallback Apple añadido para Arial: \(renderedConfig.addedFontSubs.joined(separator: ", ")).",
                    source: "RGSSRuntimeKit"
                )
            )
        }
        if let scriptsURL = resolvedProject.scriptsURL {
            let exists = FileManager.default.fileExists(atPath: scriptsURL.path(percentEncoded: false))
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: exists ? .info : .warning,
                    message: "Scripts del juego resueltos a \(scriptsURL.path(percentEncoded: false))\(exists ? "" : " (no existe)")",
                    source: "RGSSRuntimeKit"
                )
            )
        } else {
            preflightDiagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .warning,
                    message: "No se ha podido resolver Game.Scripts antes del lanzamiento.",
                    source: "RGSSRuntimeKit"
                )
            )
        }

        let turboRuntimeConfigurationFingerprint =
            try Self.makeTurboRuntimeConfigurationFingerprint(
                request: request,
                profileIdentifier: certifiedRuntimeProfileIdentifier,
                selectedRunnerVariant: resolution.selectedVariant,
                finalConfigJSONString: finalConfigJSONString,
                compatibilityManifest: expectedManifest,
                environment: environment
            )

        return PreparedRGSSLaunch(
            id: request.gameID,
            gameTitle: request.gameTitle,
            workingDirectory: workingDirectory,
            configURL: activeConfigURL,
            generatedConfigURL: activeConfigURL,
            compatibilityScriptURLs: activeCompatibilityPreloadScriptURLs + activeCompatibilityPostloadScriptURLs,
            compatibilityPreloadScriptURLs: activeCompatibilityPreloadScriptURLs,
            compatibilityPostloadScriptURLs: activeCompatibilityPostloadScriptURLs,
            launcherBasePreloadScriptURLs: activeLauncherBasePreloadScriptURLs,
            gameDeclaredPreloadScriptURLs:
                activeGameDeclaredPreloadScriptURLs,
            conventionalGamePreloadURL: activeConventionalGamePreloadURL,
            effectivePreloadScriptURLs: activeEffectivePreloadScriptURLs,
            launcherBasePostloadScriptURLs: activeLauncherBasePostloadScriptURLs,
            gameDeclaredPostloadScriptURLs:
                activeGameDeclaredPostloadScriptURLs,
            effectivePostloadScriptURLs: activeEffectivePostloadScriptURLs,
            launchArguments: launchArguments,
            summary: summary,
            preflightDiagnostics: preflightDiagnostics,
            embeddedRunnerURL: resolution.runnerExecutableURL,
            requestedRunnerVariant: requestedResolution.originallyRequestedVariant,
            selectedRunnerVariant: resolution.selectedVariant,
            selectionReason: requestedResolution.selectionReason,
            runnerBundleURL: resolution.runnerBundleURL,
            runnerExecutableURL: resolution.runnerExecutableURL,
            fallbackReason: resolution.fallbackReason,
            environment: environment,
            currentDirectoryURL: activeRuntimeGameRootURL,
            turboRuntimeConfigurationFingerprint:
                turboRuntimeConfigurationFingerprint,
            runtimeConfigurationFileSHA256:
                expectedManifest.configSHA256
        )
    }

    private static func launcherVersionString() -> String {
        let candidates = [
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        ]
        for candidate in candidates {
            guard let candidate else { continue }
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return "development"
    }

    private static func compatibilityManifestURL(in workingDirectory: URL) -> URL {
        workingDirectory.appendingPathComponent("compatibility_manifest.json", isDirectory: false)
    }

    private static func makeCompatibilityManifest(
        for request: LaunchRequest,
        workingDirectory: URL,
        selectedRunnerVariant: MKXPRunnerVariant,
        compatibilityProfile: CompatibilityProfile,
        materializedScripts: MaterializedRGSSScripts,
        renderedConfig: MKXPConfigRenderer.RenderResult,
        finalConfigJSONString: String,
        disabledCompatibilityScriptNames: [String],
        helperExecutableURL: URL?,
        helperCapabilities: [String],
        managedAssetURLs: [URL] = []
    ) throws -> CompatibilityManifest {
        let managedScripts = try (
            materializedScripts.managedPreloadScriptURLs +
            materializedScripts.managedPostloadScriptURLs +
            managedAssetURLs
        )
        .sorted { $0.path(percentEncoded: false) < $1.path(percentEncoded: false) }
        .map { scriptURL in
            let relativePath = try compatibilityRelativePath(for: scriptURL, in: workingDirectory)
            return CompatibilityManifest.ScriptDigest(
                relativePath: relativePath,
                sha256: sha256Hex(for: scriptURL)
            )
        }
        return CompatibilityManifest(
            generatorVersion: compatibilityGeneratorVersion,
            launcherVersion: launcherVersionString(),
            gameID: request.gameID,
            selectedRunnerVariant: selectedRunnerVariant.rawValue,
            compatibilityProfile: compatibilityProfile,
            scriptPackProfile: materializedScripts.essentialsScriptPackProfile.rawValue,
            capabilities: materializedScripts.essentialsScriptPackCapabilities.map(\.rawValue).sorted(),
            windowsGamePluginSupport: materializedScripts.supportedWindowsGamePluginFamilies.map(\.envDescriptor).sorted(),
            disabledCompatibilityScripts: disabledCompatibilityScriptNames.sorted(),
            helperExecutableSHA256: helperExecutableURL.map { sha256Hex(for: $0) },
            helperCapabilities: helperCapabilities.sorted(),
            managedScripts: managedScripts,
            effectivePreloadScripts: renderedConfig.effectivePreloadScriptURLs.map(\.lastPathComponent),
            effectivePostloadScripts: renderedConfig.effectivePostloadScriptURLs.map(\.lastPathComponent),
            configSHA256: sha256Hex(for: Data(finalConfigJSONString.utf8))
        )
    }

    private static func compatibilityRelativePath(for fileURL: URL, in workingDirectory: URL) throws -> String {
        guard let relativePath = relativePath(for: fileURL, relativeTo: workingDirectory) else {
            throw NSError(
                domain: "RGSSRuntimeSession",
                code: 91,
                userInfo: [NSLocalizedDescriptionKey: "No se ha podido calcular la ruta relativa para \(fileURL.path(percentEncoded: false))."]
            )
        }
        return relativePath
    }

    private static func relativePath(for fileURL: URL, relativeTo rootURL: URL) -> String? {
        let rootPath = rootURL.standardizedFileURL.path(percentEncoded: false)
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let filePath = fileURL.standardizedFileURL.path(percentEncoded: false)
        guard filePath.hasPrefix(rootPrefix) else {
            return nil
        }
        return String(filePath.dropFirst(rootPrefix.count))
    }

    fileprivate static func sha256Hex(for fileURL: URL) -> String {
        let data = (try? Data(contentsOf: fileURL)) ?? Data()
        return sha256Hex(for: data)
    }

    private static func sha256Hex(for data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func helperSupportsExperimentalTurbo(
        _ executableData: Data
    ) -> Bool {
        [
            "runtime_time_scale_v1",
            "audio_turbo_mute_v1",
            "runtime_config_attestation_v1"
        ].allSatisfy { capability in
            executableData.range(
                of: Data(
                    "RPGMR_HELPER_CAPABILITY \(capability)".utf8
                )
            ) != nil
        }
    }

    private static func bundleComponent(
        _ key: String,
        in bundle: Bundle
    ) -> String {
        let value = (bundle.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value! : "development"
    }

    private static func hasMutableSaveState(at saveRoot: URL) throws -> Bool {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: saveRoot.path) else {
            return false
        }
        let values = try saveRoot.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        )
        guard values.isDirectory == true,
              values.isSymbolicLink != true
        else {
            throw SaveBackupStoreError.sourceMissing
        }
        guard let enumerator = fileManager.enumerator(
            at: saveRoot,
            includingPropertiesForKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey
            ],
            options: [.skipsHiddenFiles]
        ) else {
            throw SaveBackupStoreError.sourceMissing
        }
        for case let candidate as URL in enumerator {
            try Task.checkCancellation()
            let values = try candidate.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            )
            if values.isRegularFile == true ||
                values.isSymbolicLink == true {
                return true
            }
        }
        return false
    }

    private static func makeExperimentalLaunchProfileFingerprint(
        request: LaunchRequest,
        profileIdentifier: String,
        compatibilityFlavor: CompatibilityRuntimeFlavor,
        processEnvironment: [String: String]
    ) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let runtimeProfile = String(
            decoding: try encoder.encode(request.runtimeProfile),
            as: UTF8.self
        )
        let compatibilityProfile = String(
            decoding: try encoder.encode(request.compatibilityProfile),
            as: UTF8.self
        )
        return TurboRuntimeConfigurationIdentity.fingerprint(fields: [
            "profile_identifier": profileIdentifier,
            "compatibility_flavor": compatibilityFlavor.rawValue,
            "runtime_profile": runtimeProfile,
            "compatibility_profile": compatibilityProfile,
            "runtime_selection_mode":
                request.runtimeSelectionMode.rawValue,
            "runtime_backend": request.runtimeBackend.rawValue,
            "compat_renderer":
                processEnvironment["RPGMR_COMPAT_RENDERER"] ?? "",
            "compat_profile_mode":
                processEnvironment["RPGMR_COMPAT_PROFILE_MODE"] ?? "",
            "disabled_compat":
                processEnvironment["RPGMR_DEBUG_DISABLE_COMPAT"] ?? "",
            "gameplay_harness":
                processEnvironment["RPGMR_GAMEPLAY_HARNESS"] ?? "0"
        ])
    }

    private static func makeTurboRuntimeConfigurationFingerprint(
        request: LaunchRequest,
        profileIdentifier: String,
        selectedRunnerVariant: MKXPRunnerVariant,
        finalConfigJSONString: String,
        compatibilityManifest: CompatibilityManifest,
        environment: [String: String]
    ) throws -> String {
        guard let object = try JSONSerialization.jsonObject(
            with: Data(finalConfigJSONString.utf8)
        ) as? [String: Any] else {
            throw NSError(
                domain: "RGSSRuntimeSession",
                code: 96,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "No se ha podido identificar la configuración efectiva para turbo."
                ]
            )
        }

        func scalar(_ key: String) -> String {
            guard let value = object[key] else { return "absent" }
            if let bool = value as? Bool {
                return bool ? "true" : "false"
            }
            if let number = value as? NSNumber {
                return number.stringValue
            }
            if let string = value as? String {
                return string.precomposedStringWithCanonicalMapping
            }
            return "unsupported"
        }

        func pathList(_ key: String) -> String {
            guard let values = object[key] as? [String] else {
                return "[]"
            }
            return values.map {
                URL(fileURLWithPath: $0)
                    .lastPathComponent
                    .precomposedStringWithCanonicalMapping
            }.joined(separator: "\u{0}")
        }

        let fixedFramerate = object["fixedFramerate"] as? Int
        let syncToRefresh =
            (object["syncToRefreshrate"] as? Bool) ?? false
        let baseClockMode: String
        if syncToRefresh {
            baseClockMode = "display_refresh"
        } else if let fixedFramerate, fixedFramerate < 0 {
            baseClockMode = "disabled"
        } else if let fixedFramerate, fixedFramerate > 0 {
            baseClockMode = "fixed"
        } else {
            baseClockMode = "game_frame_rate"
        }

        let managedCodeSet = compatibilityManifest.managedScripts.map {
            "\($0.relativePath)\u{0}\($0.sha256)"
        }.joined(separator: "\u{0}")

        return TurboRuntimeConfigurationIdentity.fingerprint(fields: [
            "platform": TurboRuntimePlatform.macOS.rawValue,
            "profileIdentifier": profileIdentifier,
            "engineKind": request.engine.rawValue,
            "rgssVersion": scalar("rgssVersion"),
            "selectedRunnerVariant": selectedRunnerVariant.rawValue,
            "compatibilityGeneratorVersion": compatibilityGeneratorVersion,
            "timeScaleProtocolRevision": "1",
            "helperConfigurationContractRevision": "1",
            "baseClockMode": baseClockMode,
            "fixedFramerate":
                fixedFramerate.map(String.init) ?? "absent",
            "syncToRefreshrate": scalar("syncToRefreshrate"),
            "vsync": scalar("vsync"),
            "frameSkip": scalar("frameSkip"),
            "rendererBackend":
                scalar("preferMetalRenderer") == "true"
                    ? "metal"
                    : "opengl",
            "fullscreen": scalar("fullscreen"),
            "managedCodeSet": managedCodeSet,
            "effectivePreloadOrder":
                compatibilityManifest.effectivePreloadScripts
                    .joined(separator: "\u{0}"),
            "effectivePostloadOrder":
                compatibilityManifest.effectivePostloadScripts
                    .joined(separator: "\u{0}"),
            "patchOrder": pathList("patches"),
            "rubyLoadpathOrder": pathList("rubyLoadpath"),
            "rtpOrder": pathList("RTP"),
            "networkPolicy":
                environment["RPGMR_NETWORK_POLICY"] ?? "system_default",
            "turboAudioPolicy": TurboAudioPolicy.mutedOutput.rawValue,
            "audioOutputLimiter":
                environment["MKXPZ_AUDIO_OUTPUT_LIMITER"] ?? "0",
            "audioEffectResampler":
                environment["MKXPZ_AUDIO_SE_RESAMPLER"] ?? "unknown",
            "audioDiagnostics":
                environment["MKXPZ_AUDIO_DIAGNOSTICS"] ?? "0"
        ])
    }

    static func validatedHelperCapabilities(
        metadataURL: URL,
        executableURL: URL,
        requiredCapabilities: Set<String>
    ) throws -> [String] {
        let metadataData: Data
        do {
            metadataData = try Data(contentsOf: metadataURL)
        } catch {
            throw helperValidationError(
                "El helper mkxp-z no incluye metadata verificable en \(metadataURL.path(percentEncoded: false)). Reconstruye los helpers antes de iniciar este juego."
            )
        }

        let metadata: HelperArtifactMetadata
        do {
            metadata = try JSONDecoder().decode(HelperArtifactMetadata.self, from: metadataData)
        } catch {
            throw helperValidationError(
                "El metadata del helper mkxp-z no es válido: \(metadataURL.path(percentEncoded: false)). Reconstruye los helpers antes de iniciar este juego."
            )
        }

        guard metadata.actualExecutable == executableURL.lastPathComponent else {
            throw helperValidationError(
                "El ejecutable de mkxp-z no coincide con su metadata: esperado \(metadata.actualExecutable), resuelto \(executableURL.lastPathComponent)."
            )
        }

        let executableData: Data
        do {
            executableData = try Data(contentsOf: executableURL, options: .mappedIfSafe)
        } catch {
            throw helperValidationError(
                "No se ha podido verificar el ejecutable de mkxp-z en \(executableURL.path(percentEncoded: false))."
            )
        }

        let executableSHA256 = sha256Hex(for: executableData)
        guard metadata.executableSHA256.lowercased() == executableSHA256 ||
                metadata.executableCodeSHA256.map({
                    $0.lowercased() == RuntimeCodeIdentity.executableCodeSHA256(of: executableData)
                }) == true
        else {
            throw helperValidationError(
                "El SHA-256 del helper mkxp-z no coincide con su metadata. Reconstruye los helpers antes de iniciar este juego."
            )
        }

        let capabilities = Set(metadata.capabilities)
        let missingCapabilities = requiredCapabilities.subtracting(capabilities).sorted()
        guard missingCapabilities.isEmpty else {
            throw helperValidationError(
                "El helper mkxp-z está obsoleto y no ofrece: \(missingCapabilities.joined(separator: ", ")). Reconstruye los helpers antes de iniciar este juego."
            )
        }

        for capability in requiredCapabilities {
            let marker = Data("RPGMR_HELPER_CAPABILITY \(capability)".utf8)
            guard executableData.range(of: marker) != nil else {
                throw helperValidationError(
                    "El binario mkxp-z no contiene el marcador verificable \(capability), aunque su metadata lo declara. Reconstruye los helpers."
                )
            }
        }

        return capabilities.sorted()
    }

    private static func resolveHelperCapabilities(
        for resolution: RunnerResolution,
        certifiedRuntimeProfile: CertifiedXPGameProfile?
    ) throws -> [String] {
        let requiredCapabilities: Set<String> = certifiedRuntimeProfile == .pokemonRealidea
            ? [
                "realidea_audio_utilities_byte_read_v2",
                "realidea_optional_attribute_rescue_v1",
                "realidea_file_mixin_byte_readers_v1"
            ]
            : []

        guard let runnerBundleURL = resolution.runnerBundleURL,
              let executableURL = resolution.runnerExecutableURL else {
            if requiredCapabilities.isEmpty {
                return []
            }
            throw helperValidationError(
                "No se ha encontrado un helper mkxp-z verificable para iniciar Pokémon Realidea."
            )
        }

        let metadataURL = runnerBundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("metadata.json", isDirectory: false)

        if requiredCapabilities.isEmpty {
            return (try? validatedHelperCapabilities(
                metadataURL: metadataURL,
                executableURL: executableURL,
                requiredCapabilities: []
            )) ?? []
        }

        return try validatedHelperCapabilities(
            metadataURL: metadataURL,
            executableURL: executableURL,
            requiredCapabilities: requiredCapabilities
        )
    }

    private static func helperValidationError(_ message: String) -> NSError {
        NSError(
            domain: "RGSSRuntimeSession.HelperValidation",
            code: 92,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    private static func rebasedRuntimeConfigJSON(_ jsonString: String, from sourceRoot: URL, to targetRoot: URL) -> String {
        let sourcePath = sourceRoot.path(percentEncoded: false)
        let targetPath = targetRoot.path(percentEncoded: false)
        let sourceEscaped = sourcePath.replacingOccurrences(of: "/", with: "\\/")
        let targetEscaped = targetPath.replacingOccurrences(of: "/", with: "\\/")
        return jsonString
            .replacingOccurrences(
                of: sourceEscaped,
                with: targetEscaped
            )
            .replacingOccurrences(
            of: sourceRoot.path(percentEncoded: false),
            with: targetRoot.path(percentEncoded: false)
        )
    }

    private static func readCompatibilityManifest(at workingDirectory: URL) -> CompatibilityManifest? {
        let manifestURL = compatibilityManifestURL(in: workingDirectory)
        guard let data = try? Data(contentsOf: manifestURL) else {
            return nil
        }
        return try? JSONDecoder().decode(CompatibilityManifest.self, from: data)
    }

    private static func writeCompatibilityManifest(_ manifest: CompatibilityManifest, to workingDirectory: URL) throws {
        let manifestURL = compatibilityManifestURL(in: workingDirectory)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(manifest)
        try data.write(to: manifestURL, options: .atomic)
    }

    private static func resolveRuntimeCacheDecision(
        runtimeDirectory: URL,
        expectedManifest: CompatibilityManifest
    ) throws -> RuntimeCacheDecision {
        let fm = FileManager.default
        let runtimePath = runtimeDirectory.path(percentEncoded: false)
        guard fm.fileExists(atPath: runtimePath) else {
            return RuntimeCacheDecision(status: .regenerated, reason: "no_existing_runtime")
        }

        guard let currentManifest = readCompatibilityManifest(at: runtimeDirectory) else {
            return RuntimeCacheDecision(status: .regenerated, reason: "manifest_missing_or_invalid")
        }

        guard currentManifest == expectedManifest else {
            return RuntimeCacheDecision(status: .regenerated, reason: "manifest_changed")
        }

        guard currentManifest.matchesFilesystem(in: runtimeDirectory) else {
            return RuntimeCacheDecision(status: .regenerated, reason: "filesystem_mismatch")
        }

        return RuntimeCacheDecision(status: .reused, reason: "manifest_match")
    }

    private static func replaceRuntimeDirectory(at runtimeDirectory: URL, with stagedDirectory: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: runtimeDirectory.path(percentEncoded: false)) {
            try fm.removeItem(at: runtimeDirectory)
        }
        try fm.moveItem(at: stagedDirectory, to: runtimeDirectory)
    }

    /// Legacy Essentials probes `~/Documents` while deciding where to save.
    /// Pointing HOME at an app-owned tree prevents macOS TCC from blocking the
    /// Ruby 1.8 thread and keeps every probe and save inside the game sandbox.
    private static func prepareSyntheticHomeDirectory(
        in workingDirectory: URL,
        saveRoot: URL
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: saveRoot, withIntermediateDirectories: true)

        let syntheticHome = workingDirectory
            .appendingPathComponent("overlay", isDirectory: true)
            .appendingPathComponent("home-v1", isDirectory: true)
        let documents = syntheticHome.appendingPathComponent("Documents", isDirectory: true)
        let applicationSupport = syntheticHome
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
        try fm.createDirectory(at: documents, withIntermediateDirectories: true)
        try fm.createDirectory(at: applicationSupport, withIntermediateDirectories: true)

        try installSyntheticHomeAlias(
            documents.appendingPathComponent("RGSS Game", isDirectory: true),
            pointingTo: saveRoot,
            fileManager: fm
        )
        try installSyntheticHomeAlias(
            applicationSupport.appendingPathComponent("RGSS Game", isDirectory: true),
            pointingTo: saveRoot,
            fileManager: fm
        )
        return syntheticHome
    }

    private static func installSyntheticHomeAlias(
        _ aliasURL: URL,
        pointingTo targetURL: URL,
        fileManager: FileManager
    ) throws {
        let targetPath = normalizedFilesystemPath(for: targetURL)
        let aliasPath = normalizedFilesystemPath(for: aliasURL)
        let normalizedAliasURL = URL(fileURLWithPath: aliasPath, isDirectory: false)
        if let destination = try? fileManager.destinationOfSymbolicLink(atPath: aliasPath) {
            let resolvedDestination: String
            if destination.hasPrefix("/") {
                resolvedDestination = normalizedFilesystemPath(for: URL(fileURLWithPath: destination))
            } else {
                resolvedDestination = normalizedFilesystemPath(
                    for: normalizedAliasURL
                        .deletingLastPathComponent()
                        .appendingPathComponent(destination)
                )
            }
            if resolvedDestination == targetPath {
                return
            }
            try fileManager.removeItem(at: normalizedAliasURL)
        } else if fileManager.fileExists(atPath: aliasPath) {
            let contents = try fileManager.contentsOfDirectory(atPath: aliasPath)
            guard contents.isEmpty else {
                throw NSError(
                    domain: "RGSSRuntimeSession",
                    code: 94,
                    userInfo: [
                        NSLocalizedDescriptionKey: "No se puede reemplazar el HOME sintético porque \(aliasPath) contiene datos. Muévelos al save root \(targetPath) antes de reintentar."
                    ]
                )
            }
            try fileManager.removeItem(at: normalizedAliasURL)
        }
        try fileManager.createSymbolicLink(at: normalizedAliasURL, withDestinationURL: targetURL.standardizedFileURL)
    }

    /// `URL.appendingPathComponent(..., isDirectory: true)` may retain a
    /// trailing slash. POSIX `readlink(2)` rejects that spelling even when the
    /// underlying item is a valid symlink, while `fileExists` follows it and
    /// makes the target look like a real legacy directory. Filesystem APIs must
    /// always receive the slash-free spelling (except for `/` itself).
    private static func normalizedFilesystemPath(for url: URL) -> String {
        var path = url.standardizedFileURL.path(percentEncoded: false)
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    private static func remapManagedURL(_ url: URL, from sourceRoot: URL, to targetRoot: URL) -> URL {
        guard let relativePath = relativePath(for: url, relativeTo: sourceRoot) else {
            return url
        }
        return targetRoot.appendingPathComponent(relativePath, isDirectory: false)
    }

    private static func remapManagedURLs(_ urls: [URL], from sourceRoot: URL, to targetRoot: URL) -> [URL] {
        urls.map { remapManagedURL($0, from: sourceRoot, to: targetRoot) }
    }

    private static func disabledCompatibilityScriptBasenames(
        from environment: [String: String]
    ) -> Set<String> {
        let rawValue = environment["RPGMR_DEBUG_DISABLE_COMPAT"] ?? ""
        let basenames = rawValue
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { ($0 as NSString).lastPathComponent.lowercased() }
        return Set(basenames)
    }

    private static func disabledCompatibilityScriptNames(
        from materializedScripts: MaterializedRGSSScripts,
        matching disabledCompatibilityBasenames: Set<String>
    ) -> [String] {
        guard !disabledCompatibilityBasenames.isEmpty else {
            return []
        }

        let compatibilityNames = (
            materializedScripts.compatibilityPreloadScriptURLs +
            materializedScripts.compatibilityPostloadScriptURLs
        ).map(\.lastPathComponent)

        return Array(
            Set(
                compatibilityNames.filter {
                    disabledCompatibilityBasenames.contains($0.lowercased())
                }
            )
        ).sorted()
    }

    private static func resolveGameProject(in rootURL: URL, fallbackTitle: String) -> ResolvedGameProject {
        let fm = FileManager.default
        let iniURLs = (try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ))?
            .filter { $0.pathExtension.caseInsensitiveCompare("ini") == .orderedSame } ?? []

        let preferredBasenames = [
            "Game",
            fallbackTitle,
            rootURL.lastPathComponent
        ]
        .map {
            $0
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        }
        .filter { !$0.isEmpty }

        for preferred in preferredBasenames {
            if let matchedINI = iniURLs.first(where: {
                $0.deletingPathExtension().lastPathComponent.lowercased() == preferred
            }) {
                let scriptsRelativePath = Self.parseGameINI(at: matchedINI)["scripts"]
                return ResolvedGameProject(
                    execName: matchedINI.deletingPathExtension().lastPathComponent,
                    iniURL: matchedINI,
                    scriptsRelativePath: scriptsRelativePath,
                    scriptsURL: Self.resolveScriptsURL(relativePath: scriptsRelativePath, rootURL: rootURL)
                )
            }
        }

        if let firstINI = iniURLs.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }).first {
            let scriptsRelativePath = Self.parseGameINI(at: firstINI)["scripts"]
            return ResolvedGameProject(
                execName: firstINI.deletingPathExtension().lastPathComponent,
                iniURL: firstINI,
                scriptsRelativePath: scriptsRelativePath,
                scriptsURL: Self.resolveScriptsURL(relativePath: scriptsRelativePath, rootURL: rootURL)
            )
        }

        return ResolvedGameProject(execName: "Game", iniURL: nil, scriptsRelativePath: nil, scriptsURL: nil)
    }

    private static func resolveRequestedVariant(
        for request: LaunchRequest,
        resolvedProject _: ResolvedGameProject,
        processEnvironment: [String: String],
        certifiedRuntimeProfile: CertifiedXPGameProfile?
    ) throws -> RequestedVariantResolution {
        let originallyRequestedVariant = MKXPRunnerVariant(rubyVersion: request.runtimeProfile.rubyVersion)
        guard request.runtimeKind == .rgss else {
            return RequestedVariantResolution(
                originallyRequestedVariant: originallyRequestedVariant,
                effectiveRequestedVariant: originallyRequestedVariant,
                selectionReason: nil,
                detectedGame: nil
            )
        }

        let detectedGame = try? EngineDetector.detectGame(at: request.resolvedRootURL)
        let compatibilityFlavor = Self.compatibilityRuntimeFlavor(
            from: processEnvironment,
            certifiedRuntimeProfile: certifiedRuntimeProfile
        )
        if request.runtimeSelectionMode == .automatic,
           certifiedRuntimeProfile == .pokemonZ,
           compatibilityFlavor == .standaloneParity {
            return RequestedVariantResolution(
                originallyRequestedVariant: originallyRequestedVariant,
                effectiveRequestedVariant: .ruby30,
                selectionReason: "Pokemon Z standalone parity usa Ruby 3.x como el standalone macOS que funciona; no modifica assets ni Scripts.rxdata originales.",
                detectedGame: detectedGame
            )
        }
        if request.runtimeSelectionMode == .automatic,
           let certifiedRuntimeProfile,
           certifiedRuntimeProfile.supportsRuby30Experiment,
           compatibilityFlavor == .ruby30CompatExperimental {
            return RequestedVariantResolution(
                originallyRequestedVariant: originallyRequestedVariant,
                effectiveRequestedVariant: .ruby30,
                selectionReason: "Perfil ruby30-compat-experimental activado por staging para \(certifiedRuntimeProfile.rawValue); no modifica assets ni Scripts.rxdata originales.",
                detectedGame: detectedGame
            )
        }

        // A game prepared automatically that stopped on a Ruby syntax error
        // before its first frame runs on the other Ruby, remembered per game
        // as on iOS (GameLaunchAdjustmentStore). Games that bring their own
        // Ruby and certified profiles keep theirs.
        if request.runtimeSelectionMode == .automatic,
           certifiedRuntimeProfile == nil,
           detectedGame?.recommendedRubyVersion == nil,
           request.recommendedRubyVersion == nil {
            let plan = GameLaunchPlan(
                recipe: GameRuntimeRecipe(genericXP: request.runtimeProfile.rubyVersion),
                autoProfile: detectedGame.map { GameAutoProfiler.profile($0) },
                adjustments: GameLaunchAdjustmentStore.adjustments(for: request.gameID)
            )
            if plan.rubyVersion != request.runtimeProfile.rubyVersion {
                let switchedVariant = MKXPRunnerVariant(rubyVersion: plan.rubyVersion)
                return RequestedVariantResolution(
                    originallyRequestedVariant: originallyRequestedVariant,
                    effectiveRequestedVariant: switchedVariant,
                    selectionReason: "Se usará \(switchedVariant.rawValue) en lugar de \(originallyRequestedVariant.rawValue): el juego se detuvo antes con un error de sintaxis de Ruby.",
                    detectedGame: detectedGame
                )
            }
        }

        guard request.runtimeSelectionMode == .automatic,
              let recommendedRubyVersion = detectedGame?.recommendedRubyVersion ?? request.recommendedRubyVersion
        else {
            return RequestedVariantResolution(
                originallyRequestedVariant: originallyRequestedVariant,
                effectiveRequestedVariant: originallyRequestedVariant,
                selectionReason: nil,
                detectedGame: detectedGame
            )
        }

        let effectiveRequestedVariant = MKXPRunnerVariant(rubyVersion: recommendedRubyVersion)
        guard effectiveRequestedVariant != originallyRequestedVariant else {
            return RequestedVariantResolution(
                originallyRequestedVariant: originallyRequestedVariant,
                effectiveRequestedVariant: originallyRequestedVariant,
                selectionReason: nil,
                detectedGame: detectedGame
            )
        }

        let bundledRubyVersion = detectedGame?.bundledRubyVersion ?? request.detectedBundledRubyVersion ?? "desconocida"
        let reason = detectedGame?.runtimeRecommendationReason
            ?? request.runtimeRecommendationReason
            ?? "El juego aporta una librería Ruby moderna (\(bundledRubyVersion))."

        return RequestedVariantResolution(
            originallyRequestedVariant: originallyRequestedVariant,
            effectiveRequestedVariant: effectiveRequestedVariant,
            selectionReason: "Se usará \(effectiveRequestedVariant.rawValue) en lugar de \(originallyRequestedVariant.rawValue). \(reason)",
            detectedGame: detectedGame
        )
    }

    private static func resolveRunner(for requestedVariant: MKXPRunnerVariant) -> RunnerResolution {
        for candidate in requestedVariant.fallbackCandidates {
            guard let resolvedBundle = resolveRunnerBundle(for: candidate) else {
                continue
            }
            let executableURL = resolveRunnerExecutable(in: resolvedBundle.bundleURL)
            let fallbackReason: String?
            if candidate == requestedVariant {
                fallbackReason = nil
            } else {
                fallbackReason = "No había helper para \(requestedVariant.rawValue); se usará \(candidate.rawValue)."
            }

            return RunnerResolution(
                requestedVariant: requestedVariant,
                selectedVariant: candidate,
                runnerBundleURL: resolvedBundle.bundleURL,
                runnerExecutableURL: executableURL,
                runnerBundleSource: resolvedBundle.source,
                fallbackReason: fallbackReason
            )
        }

        return RunnerResolution(
            requestedVariant: requestedVariant,
            selectedVariant: requestedVariant,
            runnerBundleURL: nil,
            runnerExecutableURL: nil,
            runnerBundleSource: nil,
            fallbackReason: nil
        )
    }

    private static func resolveRunnerBundle(for variant: MKXPRunnerVariant) -> ResolvedRunnerBundle? {
        let fm = FileManager.default
        let runtimeRelativePath = [
            "MKXP",
            variant.artifactFolderName,
            "mkxp-z.app"
        ]
        let embeddedRelativePaths = [
            runtimeRelativePath,
            ["Contents", "Resources"] + runtimeRelativePath,
            ["Resources"] + runtimeRelativePath
        ]
        let developmentRelativePath = [
            "BuildArtifacts",
            "MKXP",
            variant.artifactFolderName,
            "mkxp-z.app"
        ]
        let searchDirectories = orderedArtifactSearchDirectories(fileManager: fm)

        for directory in searchDirectories {
            for relativePath in embeddedRelativePaths {
                let candidate = appendPathComponents(relativePath, to: directory)
                if fm.fileExists(atPath: candidate.path(percentEncoded: false)) {
                    return ResolvedRunnerBundle(
                        bundleURL: candidate,
                        source: .embeddedBundle
                    )
                }
            }
        }

        for directory in searchDirectories {
            let candidate = appendPathComponents(developmentRelativePath, to: directory)
            if fm.fileExists(atPath: candidate.path(percentEncoded: false)) {
                return ResolvedRunnerBundle(
                    bundleURL: candidate,
                    source: .developmentFallback
                )
            }
        }

        return nil
    }

    private static func orderedArtifactSearchDirectories(
        fileManager: FileManager = .default
    ) -> [URL] {
        _ = fileManager
        let hostBundle = Bundle.main
        let moduleBundle = Bundle(for: RGSSRuntimeKitBundleAnchor.self)
        let sourceRoot = URL(fileURLWithPath: #filePath, isDirectory: false)
            .deletingLastPathComponent()
        let roots: [URL?] = [
            hostBundle.resourceURL,
            hostBundle.bundleURL,
            hostBundle.executableURL?.deletingLastPathComponent(),
            moduleBundle.resourceURL,
            moduleBundle.bundleURL,
            moduleBundle.executableURL?.deletingLastPathComponent(),
            sourceRoot
        ]

        var orderedDirectories: [URL] = []
        var seenDirectories: Set<String> = []

        for root in roots.compactMap({ $0?.standardizedFileURL }) {
            for directory in ancestorDirectories(startingAt: root, maxDepth: 32) {
                let key = directory.path(percentEncoded: false)
                if seenDirectories.insert(key).inserted {
                    orderedDirectories.append(directory)
                }
            }
        }

        return orderedDirectories
    }

    private static func ancestorDirectories(
        startingAt root: URL,
        maxDepth: Int
    ) -> [URL] {
        var directories: [URL] = []
        var current = root.standardizedFileURL

        while directories.count < max(1, maxDepth) {
            directories.append(current)
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent == current {
                break
            }
            current = parent
        }

        return directories
    }

    private static func appendPathComponents(
        _ components: [String],
        to root: URL
    ) -> URL {
        components.enumerated().reduce(root.standardizedFileURL) { partial, entry in
            partial.appendingPathComponent(
                entry.element,
                isDirectory: entry.offset < components.count - 1
            )
        }
    }

    private static func resolveRunnerExecutable(in bundleURL: URL) -> URL? {
        let executableDirectory = bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)

        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: executableDirectory,
            includingPropertiesForKeys: nil
        ) else {
            return nil
        }

        return contents.first(where: {
            FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false))
        })
    }

    /// The folder whose files the engine takes as its own. It runs fast only
    /// when every file it uses is in there, in the game or in the launch, so
    /// with the shared sound bank it is the folder that holds the helpers.
    static func helperRootURL(runnerBundleURL: URL, bundledSoundFontURL: URL?) -> URL {
        guard let bundledSoundFontURL else { return runnerBundleURL }
        let soundFont = bundledSoundFontURL.standardizedFileURL.pathComponents
        let runner = runnerBundleURL.standardizedFileURL.pathComponents
        guard !soundFont.starts(with: runner) else { return runnerBundleURL }
        let helpersURL = runnerBundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return soundFont.starts(with: helpersURL.standardizedFileURL.pathComponents)
            ? helpersURL
            : runnerBundleURL
    }

    static func resolveBundledSoundFontURL(in runnerBundleURL: URL?) -> URL? {
        guard let runnerBundleURL else {
            return nil
        }

        // The app keeps one copy, in the ruby30 helper (package_mkxp_helpers.sh).
        let sharedHelperURL = runnerBundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ruby30/mkxp-z.app", isDirectory: true)
        return [runnerBundleURL, sharedHelperURL]
            .map { $0.appendingPathComponent("Contents/Game/soundfont.sf2", isDirectory: false) }
            .first { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    private static func stageLegacyConfigFallbackIfRequested(
        configURL: URL,
        in runnerBundleURL: URL?,
        processEnvironment: [String: String]
    ) throws -> URL? {
        guard processEnvironment["MKXPZ_STAGE_LEGACY_CONFIG_FALLBACK"] == "1" else {
            return nil
        }
        guard let runnerBundleURL else {
            return nil
        }

        let legacyGameDirectory = runnerBundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Game", isDirectory: true)
        guard FileManager.default.fileExists(atPath: legacyGameDirectory.path(percentEncoded: false)) else {
            return nil
        }

        let legacyConfigURL = legacyGameDirectory.appendingPathComponent("mkxp.json")
        if FileManager.default.fileExists(atPath: legacyConfigURL.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: legacyConfigURL)
        }
        try FileManager.default.copyItem(at: configURL, to: legacyConfigURL)
        return legacyConfigURL
    }

    private static func parseGameINI(at url: URL) -> [String: String] {
        guard let content = readTextFile(at: url) else {
            return [:]
        }

        var values: [String: String] = [:]
        var currentSection: String?
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix(";"), !line.hasPrefix("#") else {
                continue
            }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                currentSection = String(line.dropFirst().dropLast()).lowercased()
                continue
            }

            guard currentSection == "game",
                  let separatorIndex = line.firstIndex(of: "=")
            else {
                continue
            }

            let key = line[..<separatorIndex].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: separatorIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            values[key] = value
        }

        return values
    }

    private static func resolveScriptsURL(relativePath: String?, rootURL: URL) -> URL? {
        guard let relativePath, !relativePath.isEmpty else {
            return nil
        }

        let normalizedPath = relativePath.replacingOccurrences(of: "\\", with: "/")
        if normalizedPath.hasPrefix("/") {
            return URL(fileURLWithPath: normalizedPath).standardizedFileURL
        }

        return URL(fileURLWithPath: normalizedPath, relativeTo: rootURL).standardizedFileURL
    }

    private static func readTextFile(at url: URL) -> String? {
        let encodings: [String.Encoding] = [.utf8, .windowsCP1252, .isoLatin1]
        for encoding in encodings {
            if let string = try? String(contentsOf: url, encoding: encoding) {
                return string
            }
        }

        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }
}

fileprivate enum MKXPConfigRenderer {
    struct ResolvedPreloadScripts {
        let launcherBasePreloadScriptURLs: [URL]
        let compatibilityPreloadScriptURLs: [URL]
        let gameDeclaredPreloadScriptURLs: [URL]
        let skippedGamePreloadDiagnostics: [RuntimeDiagnostics]
        let conventionalGamePreloadURL: URL?
        let effectivePreloadScriptURLs: [URL]
    }

    struct ResolvedPostloadScripts {
        let launcherBasePostloadScriptURLs: [URL]
        let compatibilityPostloadScriptURLs: [URL]
        let gameDeclaredPostloadScriptURLs: [URL]
        let skippedGamePostloadDiagnostics: [RuntimeDiagnostics]
        let effectivePostloadScriptURLs: [URL]
    }

    struct RenderResult {
        let jsonString: String
        let gameConfigURL: URL?
        let mergedGameKeys: [String]
        let launcherBasePreloadScriptURLs: [URL]
        let compatibilityPreloadScriptURLs: [URL]
        let gameDeclaredPreloadScriptURLs: [URL]
        let conventionalGamePreloadURL: URL?
        let effectivePreloadScriptURLs: [URL]
        let launcherBasePostloadScriptURLs: [URL]
        let compatibilityPostloadScriptURLs: [URL]
        let gameDeclaredPostloadScriptURLs: [URL]
        let effectivePostloadScriptURLs: [URL]
        let effectiveSoundFont: String?
        let resolvedSoundFontURL: URL?
        let effectiveRubyLoadpaths: [String]
        let effectivePreferMetalRenderer: Bool
        let effectiveSmoothScaling: Int
        let effectiveSmoothScalingDown: Int
        let effectiveBitmapSmoothScaling: Int
        let effectiveBitmapSmoothScalingDown: Int
        let effectiveIntegerScalingActive: Bool
        let effectiveIntegerScalingLastMile: Bool
        let effectiveFontSubs: [String]
        let addedFontSubs: [String]
        let effectiveFontScale: Double
        let effectiveFontKerning: Bool
        let effectiveFontHinting: Int
        let effectiveFontHeightReporting: Int
        let effectiveFontOutlineCrop: Bool
        let preflightDiagnostics: [RuntimeDiagnostics]
    }

    struct ResolvedFramePacing {
        let launcherMode: RGSSFramePacingMode
        let runtimeModeName: String
        let fixedFramerateOverride: Int?
        let shouldInheritGameFixedFramerate: Bool
        let syncToRefreshrate: Bool
        let vsyncOverride: Bool?
        let frameSkipOverride: Bool?
    }

    struct ResolvedVisualPolicy {
        let integerScalingActive: Bool
        let integerScalingLastMile: Bool
        let fixedAspectRatio: Bool
        let usesAutomaticPolicy: Bool
    }

    static func render(
        request: LaunchRequest,
        materializedScripts: MaterializedRGSSScripts,
        resolvedProject: RGSSRuntimeSession.ResolvedGameProject,
        selectedRunnerVariant: MKXPRunnerVariant,
        detectedGame: DetectedGame?,
        bundledSoundFontURL: URL?,
        preferMetalRenderer: Bool,
        runtimeGameRootURL: URL,
        sourceGameRootURL: URL? = nil,
        managedPatchDirectories: [URL] = []
    ) throws -> RenderResult {
        let sourceGameRootURL =
            sourceGameRootURL ?? request.resolvedRootURL
        let compatibilityClass = EssentialsCompatibilityClass.resolve(
            rootURL: sourceGameRootURL,
            engine: request.engine,
            profile: request.compatibilityProfile,
            runnerVariant: selectedRunnerVariant
        )
        let defaultProfile = RuntimeProfile.default(for: request.engine)
        let framePacing = resolveFramePacing(
            request: request,
            defaultProfile: defaultProfile,
            compatibilityClass: compatibilityClass
        )
        let visualPolicy = resolveVisualPolicy(
            request: request,
            defaultProfile: defaultProfile
        )
        let visualPolicyApplies = appliesVisualPolicy(for: request)
        let certifiedRuntimeProfile = RGSSRuntimeSession.certifiedCompatibilityRuntimeProfile(for: request)
        var jsonObject: [String: Any] = [
            "rgssVersion": rgssVersion(for: request.engine),
            "debugMode": false,
            "fullscreen": false,
            "fixedAspectRatio": visualPolicy.fixedAspectRatio,
            "smoothScaling": visualPolicyApplies ? 0 : 0,
            "smoothScalingDown": visualPolicyApplies ? 0 : (request.runtimeProfile.useDownscale ? 1 : 0),
            "bitmapSmoothScaling": visualPolicyApplies ? 0 : 0,
            "bitmapSmoothScalingDown": visualPolicyApplies ? 0 : (request.runtimeProfile.useDownscale ? 1 : 0),
            "subImageFix": true,
            "enableBlitting": false,
            "largeBitmapRegion32": false,
            "maxTextureSize": 0,
            "preferMetalRenderer": preferMetalRenderer,
            "integerScalingActive": visualPolicy.integerScalingActive,
            "integerScalingLastMile": visualPolicy.integerScalingLastMile,
            "gameFolder": runtimeGameRootURL.path(percentEncoded: false),
            "execName": resolvedProject.execName,
            "windowTitle": request.gameTitle,
            "pathCache": request.runtimeProfile.usePathCache,
            "useScriptNames": true,
            "fontScale": request.runtimeProfile.fontScale,
            "fontKerning": request.runtimeProfile.fontKerning,
            "fontHinting": request.runtimeProfile.fontHinting,
            "fontHeightReporting": request.runtimeProfile.fontHeightReporting,
            "fontOutlineCrop": request.runtimeProfile.fontOutlineCrop,
            "defScreenW": request.runtimeProfile.screenSize.width,
            "defScreenH": request.runtimeProfile.screenSize.height,
            "preloadScript": materializedScripts.managedPreloadScriptURLs.map { $0.path(percentEncoded: false) },
            "patches": managedPatchDirectories.map { $0.path(percentEncoded: false) }
                + existingPatchDirectories(for: sourceGameRootURL),
            "rubyLoadpath": resolveRubyLoadpaths(
                rootURL: sourceGameRootURL,
                detectedGame: detectedGame,
                selectedRunnerVariant: selectedRunnerVariant
            ),
            "RTP": request.rtpURL.map { [$0.path(percentEncoded: false)] } ?? [],
            "SESourceCount": 32,
            "BGMTrackCount": 1
        ]

        var diagnostics: [RuntimeDiagnostics] = []
        var mergedGameKeys: [String] = []
        var gameConfigURL: URL?
        var loadedGameConfig: [String: Any]?
        do {
            let gameConfigResult = try loadGameConfiguration(
                from: sourceGameRootURL
            )
            if let gameConfigResult {
                gameConfigURL = gameConfigResult.url
                loadedGameConfig = gameConfigResult.object
                mergedGameKeys = mergeGameConfiguration(
                    gameConfigResult.object,
                    into: &jsonObject,
                    request: request,
                    compatibilityClass: compatibilityClass,
                    defaultProfile: defaultProfile,
                    framePacing: framePacing,
                    visualPolicy: visualPolicy
                )
                let mergedDescription = mergedGameKeys.isEmpty ? "ninguna" : mergedGameKeys.joined(separator: ", ")
                diagnostics.append(
                    RuntimeDiagnostics(
                        phase: .preparingLaunch,
                        severity: .info,
                        message: "Se ha cargado \(gameConfigResult.url.lastPathComponent) y se han heredado las claves: \(mergedDescription).",
                        source: "RGSSRuntimeKit"
                    )
                )
                diagnostics.append(contentsOf: gameConfigResult.diagnostics)
            } else {
                diagnostics.append(
                    RuntimeDiagnostics(
                        phase: .preparingLaunch,
                        severity: .info,
                        message: "El juego no aporta un mkxp.json propio; se usarán valores del launcher.",
                        source: "RGSSRuntimeKit"
                    )
                )
            }
        } catch {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .warning,
                    message: "No se ha podido parsear el mkxp.json del juego; se ignorará. Error: \(error.localizedDescription)",
                    source: "RGSSRuntimeKit"
                )
            )
        }

        applyAutomaticFamilyDefaults(
            to: &jsonObject,
            request: request,
            compatibilityClass: compatibilityClass,
            gameConfig: loadedGameConfig
        )

        let resolvedPreloads = resolveEffectivePreloadScripts(
            rootURL: sourceGameRootURL,
            gameConfig: loadedGameConfig,
            materializedScripts: materializedScripts
        )
        diagnostics.append(contentsOf: resolvedPreloads.skippedGamePreloadDiagnostics)
        let resolvedPostloads = resolveEffectivePostloadScripts(
            rootURL: sourceGameRootURL,
            gameConfig: loadedGameConfig,
            materializedScripts: materializedScripts
        )
        diagnostics.append(contentsOf: resolvedPostloads.skippedGamePostloadDiagnostics)
        applyLauncherOverrides(
            to: &jsonObject,
            request: request,
            resolvedProject: resolvedProject,
            defaultProfile: defaultProfile,
            framePacing: framePacing,
            visualPolicy: visualPolicy,
            preferMetalRenderer: preferMetalRenderer,
            effectivePreloadScriptURLs: resolvedPreloads.effectivePreloadScriptURLs,
            effectivePostloadScriptURLs: resolvedPostloads.effectivePostloadScriptURLs,
            managedPatchDirectories: managedPatchDirectories
        )
        // Keep the runtime-private alias authoritative after all game and
        // launcher configuration merges. It avoids Unicode normalization
        // failures in legacy helpers without renaming the imported game.
        jsonObject["gameFolder"] = runtimeGameRootURL.path(percentEncoded: false)

        if let certifiedRuntimeProfile = certifiedRuntimeProfile,
           certifiedRuntimeProfile == .pokemonIberia ||
            certifiedRuntimeProfile == .pokemonTitan ||
            certifiedRuntimeProfile == .pokemonOpalo ||
            certifiedRuntimeProfile == .pokemonAfricanvs {
            jsonObject["largeBitmapRegion32"] = true
            let patchID: String
            let reason: String
            let diagnosticSource: String
            switch certifiedRuntimeProfile {
            case .pokemonIberia:
                patchID = "pokemon_iberia_large_bitmap_region32_v1"
                reason = "tilesets_256x40026_exceed_pixman_region16_range"
                diagnosticSource = "pokemon_iberia_large_bitmap_region32_patch"
            case .pokemonOpalo:
                patchID = "pokemon_opalo_large_bitmap_region32_v1"
                reason = "tilesets_up_to_256x42036_exceed_pixman_region16_range"
                diagnosticSource = "pokemon_opalo_large_bitmap_region32_patch"
            case .pokemonTitan:
                patchID = "pokemon_titan_large_bitmap_region32_v1"
                reason = "tilesets_up_to_256x42068_exceed_pixman_region16_range"
                diagnosticSource = "pokemon_titan_large_bitmap_region32_patch"
            case .pokemonAfricanvs:
                patchID = "pokemon_africanvs_large_bitmap_region32_v1"
                reason = "tilesets_up_to_256x25000_require_mega_surface_region32"
                diagnosticSource = "pokemon_africanvs_large_bitmap_region32_patch"
            default:
                preconditionFailure("Region32 must remain scoped to oversized certified tileset profiles")
            }
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "patch_id=\(patchID) profile=\(certifiedRuntimeProfile.rawValue) reason=\(reason) regression=certified_profile_scoped_region32",
                    source: diagnosticSource
                )
            )

            if certifiedRuntimeProfile == .pokemonIberia || certifiedRuntimeProfile == .pokemonTitan {
                // patch_id=pokemon_legacy_mega_tileset_direct_upload_v1
                // ANGLE/Metal must upload every vertical segment of these
                // 40k+ pixel tilesets directly into the atlas. The historical
                // subImageFix path renders each segment through a temporary
                // texture/FBO and can leave later atlas segments transparent.
                jsonObject["subImageFix"] = false
                diagnostics.append(
                    RuntimeDiagnostics(
                        phase: .preparingLaunch,
                        severity: .info,
                        message: "patch_id=pokemon_legacy_mega_tileset_direct_upload_v1 profile=\(certifiedRuntimeProfile.rawValue) subImageFix=false reason=metal_angle_mega_tileset_later_segments regression=map_regular_tiles_second_atlas_segment",
                        source: "pokemon_legacy_mega_tileset_direct_upload_patch"
                    )
                )
            }
        }

        applyBundledSoundFontFallback(
            to: &jsonObject,
            request: request,
            bundledSoundFontURL: bundledSoundFontURL,
            diagnostics: &diagnostics
        )

        if visualPolicyApplies {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Se aplicará la política visual macOS para RGSS: integerScaling=\(visualPolicy.integerScalingActive ? "on" : "off"), lastMile=\(visualPolicy.integerScalingLastMile ? "on" : "off"), aspect=\(visualPolicy.fixedAspectRatio ? "on" : "off"), modo=\(visualPolicy.usesAutomaticPolicy ? "automatico" : "manual").",
                    source: "visual_policy_applied"
                )
            )
        }

        if let customDataPath = savePathSettings(for: request) {
            jsonObject["dataPathOrg"] = customDataPath.org
            jsonObject["dataPathApp"] = customDataPath.app
        } else {
            jsonObject.removeValue(forKey: "dataPathOrg")
            jsonObject.removeValue(forKey: "dataPathApp")
        }

        guard JSONSerialization.isValidJSONObject(jsonObject) else {
            throw NSError(
                domain: "MKXPConfigRenderer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "La configuración mkxp.json generada no es válida."]
            )
        }

        let (effectiveFontSubs, addedFontSubs) = applyAppleFontFallbacks(to: &jsonObject)

        let data = try JSONSerialization.data(withJSONObject: jsonObject, options: [.prettyPrinted, .sortedKeys])
        guard let string = String(data: data, encoding: .utf8) else {
            throw NSError(
                domain: "MKXPConfigRenderer",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "No se ha podido serializar mkxp.json en UTF-8."]
            )
        }

        let effectiveSoundFont = jsonObject["midiSoundFont"] as? String
        let resolvedSoundFontURL = resolveResourceURL(
            relativeOrAbsolutePath: effectiveSoundFont,
            rootURL: sourceGameRootURL
        )
        let effectiveRubyLoadpaths = stringArray(from: jsonObject["rubyLoadpath"])
        let effectivePreferMetalRenderer = boolValue(from: jsonObject["preferMetalRenderer"])
        let effectiveSmoothScaling = intValue(from: jsonObject["smoothScaling"])
        let effectiveSmoothScalingDown = intValue(from: jsonObject["smoothScalingDown"])
        let effectiveBitmapSmoothScaling = intValue(from: jsonObject["bitmapSmoothScaling"])
        let effectiveBitmapSmoothScalingDown = intValue(from: jsonObject["bitmapSmoothScalingDown"])
        let effectiveIntegerScalingActive = boolValue(from: jsonObject["integerScalingActive"])
        let effectiveIntegerScalingLastMile = boolValue(from: jsonObject["integerScalingLastMile"])
        let effectiveFontScale = doubleValue(from: jsonObject["fontScale"])
        let effectiveFontKerning = boolValue(from: jsonObject["fontKerning"])
        let effectiveFontHinting = intValue(from: jsonObject["fontHinting"])
        let effectiveFontHeightReporting = intValue(from: jsonObject["fontHeightReporting"])
        let effectiveFontOutlineCrop = boolValue(from: jsonObject["fontOutlineCrop"])
        let effectiveSyncToRefreshrate = boolValue(from: jsonObject["syncToRefreshrate"])
        let effectiveFixedFramerate = jsonObject["fixedFramerate"] as? Int
        let effectiveVSync = boolValue(from: jsonObject["vsync"])
        let effectiveFrameSkip = boolValue(from: jsonObject["frameSkip"])
        if effectiveRubyLoadpaths.isEmpty {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "No se han añadido rutas Ruby extra al runtime.",
                    source: "RGSSRuntimeKit"
                )
            )
        } else {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Ruby load paths efectivos: \(effectiveRubyLoadpaths.joined(separator: ", ")).",
                    source: "RGSSRuntimeKit"
                )
            )
        }
        diagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Backend preferido: \(effectivePreferMetalRenderer ? "Metal" : "OpenGL").",
                source: "renderer_selected"
            )
        )
        diagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Visual RGSS: smooth=\(effectiveSmoothScaling)/\(effectiveSmoothScalingDown), bitmap=\(effectiveBitmapSmoothScaling)/\(effectiveBitmapSmoothScalingDown), integerScaling=\(effectiveIntegerScalingActive ? "on" : "off"), lastMile=\(effectiveIntegerScalingLastMile ? "on" : "off").",
                source: "visual_policy_applied"
            )
        )
        if RGSSRuntimeSession.certifiedCompatibilityRuntimeProfile(for: request) == .pokemonZ {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Z standalone parity: defScreen=\(intValue(from: jsonObject["defScreenW"]))x\(intValue(from: jsonObject["defScreenH"])) windowScale=\(intValue(from: jsonObject["windowScale"])) fixedAspectRatio=\(boolValue(from: jsonObject["fixedAspectRatio"]) ? "true" : "false") smoothScaling=\(effectiveSmoothScaling) subImageFix=\(boolValue(from: jsonObject["subImageFix"]) ? "true" : "false") enableBlitting=\(boolValue(from: jsonObject["enableBlitting"]) ? "true" : "false") syncToRefreshrate=\(effectiveSyncToRefreshrate ? "true" : "false") vsync=\(effectiveVSync ? "true" : "false") frameSkip=\(effectiveFrameSkip ? "true" : "false") fixedFramerate=\(effectiveFixedFramerate.map(String.init) ?? "runtime").",
                    source: "pokemon_z_standalone_parity_profile"
                )
            )
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Z: framebuffer RGSS inicial 512x384 separado de la ventana 2x para alinear el contenido desde el primer frame; patch_id=pokemon_z_framebuffer_alignment_v1.",
                    source: "pokemon_z_framebuffer_alignment_v1"
                )
            )
        }
        diagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Tipografía RGSS: fontScale=\(effectiveFontScale), kerning=\(effectiveFontKerning ? "on" : "off"), hinting=\(effectiveFontHinting), heightReporting=\(effectiveFontHeightReporting), outlineCrop=\(effectiveFontOutlineCrop ? "on" : "off").",
                source: "font_resolution"
            )
        )
        if request.compatibilityProfile.pokemonEssentialsParityOverlay,
           request.runtimeProfile.rgssFramePacingMode == .legacyFixed,
           framePacing.launcherMode == .engineDefault {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Essentials parity evita el fixedFramerate=40 heredado y delega el pacing al runtime del juego.",
                    source: "frame_pacing_configuration"
                )
            )
        }
        if request.compatibilityProfile.pokemonEssentialsParityOverlay,
           request.runtimeProfile.rgssFramePacingMode == .custom,
           framePacing.launcherMode == .engineDefault {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Essentials parity evita un perfil custom legado 40 FPS y delega el pacing al runtime del juego.",
                    source: "frame_pacing_configuration"
                )
            )
        }
        diagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Clase de compatibilidad Essentials: \(compatibilityClass.rawValue).",
                source: "essentials_compatibility_class"
            )
        )
        diagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Perfil de script pack Essentials: \(materializedScripts.essentialsScriptPackProfile.rawValue).",
                source: "essentials_script_pack_profile"
            )
        )
        diagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Capacidades Essentials detectadas: \(materializedScripts.essentialsScriptPackCapabilities.isEmpty ? "ninguna" : materializedScripts.essentialsScriptPackCapabilities.map(\.rawValue).sorted().joined(separator: ", ")).",
                source: "essentials_script_pack_capabilities"
            )
        )
        diagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: materializedScripts.supportedWindowsGamePluginFamilies.isEmpty ? .info : .info,
                message: "Familias DLL Windows detectadas: \(materializedScripts.supportedWindowsGamePluginFamilies.isEmpty ? "ninguna" : materializedScripts.supportedWindowsGamePluginFamilies.map(\.diagnosticsDescriptor).joined(separator: "; ")).",
                source: "windows_game_plugin_support"
            )
        )
        diagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Frame pacing RGSS: launcherMode=\(framePacing.launcherMode.rawValue), runtimeMode=\(framePacing.runtimeModeName), syncToRefreshrate=\(effectiveSyncToRefreshrate ? "on" : "off"), fixedFramerate=\(effectiveFixedFramerate.map(String.init) ?? "runtime"), vsync=\(effectiveVSync ? "on" : "off"), frameSkip=\(effectiveFrameSkip ? "on" : "off").",
                source: "frame_pacing_configuration"
            )
        )
        if let resolvedSoundFontURL {
            let exists = FileManager.default.fileExists(atPath: resolvedSoundFontURL.path(percentEncoded: false))
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: exists ? .info : .warning,
                    message: "SoundFont resuelto a \(resolvedSoundFontURL.path(percentEncoded: false))\(exists ? "" : " (no existe)")",
                    source: "RGSSRuntimeKit"
                )
            )
        }

        return RenderResult(
            jsonString: string,
            gameConfigURL: gameConfigURL,
            mergedGameKeys: mergedGameKeys,
            launcherBasePreloadScriptURLs: resolvedPreloads.launcherBasePreloadScriptURLs,
            compatibilityPreloadScriptURLs: resolvedPreloads.compatibilityPreloadScriptURLs,
            gameDeclaredPreloadScriptURLs: resolvedPreloads.gameDeclaredPreloadScriptURLs,
            conventionalGamePreloadURL: resolvedPreloads.conventionalGamePreloadURL,
            effectivePreloadScriptURLs: resolvedPreloads.effectivePreloadScriptURLs,
            launcherBasePostloadScriptURLs: resolvedPostloads.launcherBasePostloadScriptURLs,
            compatibilityPostloadScriptURLs: resolvedPostloads.compatibilityPostloadScriptURLs,
            gameDeclaredPostloadScriptURLs: resolvedPostloads.gameDeclaredPostloadScriptURLs,
            effectivePostloadScriptURLs: resolvedPostloads.effectivePostloadScriptURLs,
            effectiveSoundFont: effectiveSoundFont,
            resolvedSoundFontURL: resolvedSoundFontURL,
            effectiveRubyLoadpaths: effectiveRubyLoadpaths,
            effectivePreferMetalRenderer: effectivePreferMetalRenderer,
            effectiveSmoothScaling: effectiveSmoothScaling,
            effectiveSmoothScalingDown: effectiveSmoothScalingDown,
            effectiveBitmapSmoothScaling: effectiveBitmapSmoothScaling,
            effectiveBitmapSmoothScalingDown: effectiveBitmapSmoothScalingDown,
            effectiveIntegerScalingActive: effectiveIntegerScalingActive,
            effectiveIntegerScalingLastMile: effectiveIntegerScalingLastMile,
            effectiveFontSubs: effectiveFontSubs,
            addedFontSubs: addedFontSubs,
            effectiveFontScale: effectiveFontScale,
            effectiveFontKerning: effectiveFontKerning,
            effectiveFontHinting: effectiveFontHinting,
            effectiveFontHeightReporting: effectiveFontHeightReporting,
            effectiveFontOutlineCrop: effectiveFontOutlineCrop,
            preflightDiagnostics: diagnostics
        )
    }

    private struct LoadedGameConfiguration {
        let url: URL
        let object: [String: Any]
        let diagnostics: [RuntimeDiagnostics]
    }

    private static func loadGameConfiguration(from rootURL: URL) throws -> LoadedGameConfiguration? {
        let url = rootURL.appendingPathComponent("mkxp.json")
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return nil
        }

        let raw = try decodeGameConfigurationText(from: url)
        let sanitized = sanitizeJSONC(raw)
        let data = Data(sanitized.utf8)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(
                domain: "MKXPConfigRenderer",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "El mkxp.json del juego no contiene un objeto JSON válido."]
            )
        }

        return LoadedGameConfiguration(
            url: url,
            object: object,
            diagnostics: [
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Se ha localizado un mkxp.json del juego en \(url.path(percentEncoded: false)).",
                    source: "RGSSRuntimeKit"
                )
            ]
        )
    }

    private static func decodeGameConfigurationText(from url: URL) throws -> String {
        let rawData = try Data(contentsOf: url)
        let data: Data
        if rawData.starts(with: [0xEF, 0xBB, 0xBF]) {
            data = Data(rawData.dropFirst(3))
        } else {
            data = rawData
        }

        let encodings: [String.Encoding] = [.utf8, .windowsCP1252, .isoLatin1]
        for encoding in encodings {
            if let string = String(data: data, encoding: encoding) {
                return string
            }
        }

        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult
    private static func mergeGameConfiguration(
        _ gameConfig: [String: Any],
        into jsonObject: inout [String: Any],
        request: LaunchRequest,
        compatibilityClass: EssentialsCompatibilityClass,
        defaultProfile: RuntimeProfile,
        framePacing: ResolvedFramePacing,
        visualPolicy: ResolvedVisualPolicy
    ) -> [String] {
        var mergedKeys: [String] = []
        let shouldInheritRuntimeManagedPacing =
            framePacing.launcherMode == .engineDefault &&
            compatibilityClass != .essentialsXPLegacyInput

        func inheritScalar<T>(_ key: String, as type: T.Type = T.self, when predicate: Bool = true) {
            guard predicate, let value = gameConfig[key] as? T else {
                return
            }
            jsonObject[key] = value
            mergedKeys.append(key)
        }

        inheritScalar("windowTitle", as: String.self)
        inheritScalar("midiSoundFont", as: String.self)
        inheritScalar("subImageFix", as: Bool.self)
        inheritScalar("enableBlitting", as: Bool.self)
        inheritScalar("bindingNames", as: [String: String].self)
        inheritScalar("fontSub", as: [String].self)
        inheritScalar("BGMTrackCount", as: Int.self)
        inheritScalar("SESourceCount", as: Int.self)

        inheritScalar("defScreenW", as: Int.self, when: request.runtimeProfile.screenSize == defaultProfile.screenSize)
        inheritScalar("defScreenH", as: Int.self, when: request.runtimeProfile.screenSize == defaultProfile.screenSize)
        inheritScalar("integerScalingActive", as: Bool.self, when: visualPolicy.usesAutomaticPolicy)
        inheritScalar("integerScalingLastMile", as: Bool.self, when: visualPolicy.usesAutomaticPolicy)
        inheritScalar("fixedAspectRatio", as: Bool.self, when: visualPolicy.usesAutomaticPolicy)
        inheritScalar(
            "vsync",
            as: Bool.self,
            when: shouldInheritRuntimeManagedPacing || (
                framePacing.launcherMode == .legacyFixed && request.runtimeProfile.vsync == defaultProfile.vsync
            )
        )
        inheritScalar(
            "frameSkip",
            as: Bool.self,
            when: shouldInheritRuntimeManagedPacing || (
                framePacing.launcherMode == .legacyFixed && request.runtimeProfile.frameSkip == defaultProfile.frameSkip
            )
        )
        inheritScalar(
            "syncToRefreshrate",
            as: Bool.self,
            when: shouldInheritRuntimeManagedPacing
        )
        inheritScalar(
            "fixedFramerate",
            as: Int.self,
            when: framePacing.shouldInheritGameFixedFramerate
        )

        return mergedKeys.sorted()
    }

    private static func applyBundledSoundFontFallback(
        to jsonObject: inout [String: Any],
        request: LaunchRequest,
        bundledSoundFontURL: URL?,
        diagnostics: inout [RuntimeDiagnostics]
    ) {
        let configuredSoundFont = jsonObject["midiSoundFont"] as? String
        let resolvedConfiguredURL = resolveResourceURL(
            relativeOrAbsolutePath: configuredSoundFont,
            rootURL: request.resolvedRootURL
        )
        let hasConfiguredSoundFont = resolvedConfiguredURL.map {
            FileManager.default.fileExists(atPath: $0.path(percentEncoded: false))
        } ?? false

        if hasConfiguredSoundFont {
            return
        }

        guard let bundledSoundFontURL else {
            return
        }

        jsonObject["midiSoundFont"] = bundledSoundFontURL.path(percentEncoded: false)
        diagnostics.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Se usará el SoundFont empaquetado del helper en \(bundledSoundFontURL.path(percentEncoded: false)).",
                source: "RGSSRuntimeKit"
            )
        )
    }

    private static func applyAutomaticFamilyDefaults(
        to jsonObject: inout [String: Any],
        request: LaunchRequest,
        compatibilityClass: EssentialsCompatibilityClass,
        gameConfig: [String: Any]?
    ) {
        if RGSSRuntimeSession.certifiedCompatibilityRuntimeProfile(for: request) == .pokemonZ {
            jsonObject["subImageFix"] = false
            jsonObject["enableBlitting"] = true
            return
        }

        guard request.engine == .rgssXP, compatibilityClass != .plainRGSSXP else {
            return
        }

        if gameConfig?["enableBlitting"] == nil {
            jsonObject["enableBlitting"] = true
        }
    }

    private static func applyLauncherOverrides(
        to jsonObject: inout [String: Any],
        request: LaunchRequest,
        resolvedProject: RGSSRuntimeSession.ResolvedGameProject,
        defaultProfile: RuntimeProfile,
        framePacing: ResolvedFramePacing,
        visualPolicy: ResolvedVisualPolicy,
        preferMetalRenderer: Bool,
        effectivePreloadScriptURLs: [URL],
        effectivePostloadScriptURLs: [URL],
        managedPatchDirectories: [URL]
    ) {
        jsonObject["rgssVersion"] = rgssVersion(for: request.engine)
        jsonObject["debugMode"] = false
        jsonObject["gameFolder"] = request.resolvedRootURL.path(percentEncoded: false)
        jsonObject["execName"] = resolvedProject.execName
        jsonObject["pathCache"] = request.runtimeProfile.usePathCache
        jsonObject["useScriptNames"] = true
        jsonObject["preloadScript"] = effectivePreloadScriptURLs.map { $0.path(percentEncoded: false) }
        jsonObject["postloadScript"] = effectivePostloadScriptURLs.map { $0.path(percentEncoded: false) }
        jsonObject["patches"] = managedPatchDirectories.map { $0.path(percentEncoded: false) }
            + existingPatchDirectories(for: request.resolvedRootURL)
        jsonObject["RTP"] = request.rtpURL.map { [$0.path(percentEncoded: false)] } ?? []
        jsonObject["preferMetalRenderer"] = preferMetalRenderer
        jsonObject["smoothScaling"] = 0
        jsonObject["smoothScalingDown"] = 0
        jsonObject["bitmapSmoothScaling"] = 0
        jsonObject["bitmapSmoothScalingDown"] = 0
        jsonObject["fontScale"] = request.runtimeProfile.fontScale
        jsonObject["fontKerning"] = request.runtimeProfile.fontKerning
        jsonObject["fontHinting"] = request.runtimeProfile.fontHinting
        jsonObject["fontHeightReporting"] = request.runtimeProfile.fontHeightReporting
        jsonObject["fontOutlineCrop"] = request.runtimeProfile.fontOutlineCrop
        if !visualPolicy.usesAutomaticPolicy {
            jsonObject["integerScalingActive"] = visualPolicy.integerScalingActive
            jsonObject["integerScalingLastMile"] = visualPolicy.integerScalingLastMile
            jsonObject["fixedAspectRatio"] = visualPolicy.fixedAspectRatio
        }
        if framePacing.launcherMode == .engineDefault {
            if jsonObject["syncToRefreshrate"] == nil {
                jsonObject["syncToRefreshrate"] = framePacing.syncToRefreshrate
            }
        } else {
            jsonObject["syncToRefreshrate"] = framePacing.syncToRefreshrate
        }

        if jsonObject["windowTitle"] == nil {
            jsonObject["windowTitle"] = request.gameTitle
        }

        if request.runtimeProfile.screenSize != defaultProfile.screenSize {
            jsonObject["defScreenW"] = request.runtimeProfile.screenSize.width
            jsonObject["defScreenH"] = request.runtimeProfile.screenSize.height
        }

        if let fixedFramerateOverride = framePacing.fixedFramerateOverride {
            jsonObject["fixedFramerate"] = fixedFramerateOverride
        }

        if let vsyncOverride = framePacing.vsyncOverride {
            jsonObject["vsync"] = vsyncOverride
        } else if jsonObject["vsync"] == nil {
            jsonObject["vsync"] = defaultProfile.vsync
        }

        if let frameSkipOverride = framePacing.frameSkipOverride {
            jsonObject["frameSkip"] = frameSkipOverride
        } else if jsonObject["frameSkip"] == nil {
            jsonObject["frameSkip"] = defaultProfile.frameSkip > 0
        }

        applyPokemonZStandaloneParityConfigIfNeeded(
            to: &jsonObject,
            request: request
        )
        applyRealideaInitialFramebufferIfNeeded(
            to: &jsonObject,
            request: request
        )
    }

    /// Realidea draws its whole interface at 512x384 from its first scene and
    /// never resizes the RGSS screen itself (it runs with `$MKXP` set), so the
    /// framebuffer starts at that size, as the iOS engine does for this game.
    private static func applyRealideaInitialFramebufferIfNeeded(
        to jsonObject: inout [String: Any],
        request: LaunchRequest
    ) {
        guard RGSSRuntimeSession.certifiedCompatibilityRuntimeProfile(for: request) == .pokemonRealidea else {
            return
        }
        jsonObject["gameScreenW"] = 512
        jsonObject["gameScreenH"] = 384
    }

    private static func resolveFramePacing(
        request: LaunchRequest,
        defaultProfile: RuntimeProfile,
        compatibilityClass: EssentialsCompatibilityClass
    ) -> ResolvedFramePacing {
        if RGSSRuntimeSession.certifiedCompatibilityRuntimeProfile(for: request) == .pokemonZ {
            return ResolvedFramePacing(
                launcherMode: .engineDefault,
                runtimeModeName: "standalone_runtime_frame_rate",
                fixedFramerateOverride: nil,
                shouldInheritGameFixedFramerate: false,
                syncToRefreshrate: false,
                vsyncOverride: false,
                frameSkipOverride: nil
            )
        }

        if RGSSRuntimeSession.certifiedCompatibilityRuntimeProfile(for: request) == .pokemonAnil {
            return ResolvedFramePacing(
                launcherMode: .custom,
                runtimeModeName: "fixed_framerate",
                fixedFramerateOverride: 60,
                shouldInheritGameFixedFramerate: false,
                syncToRefreshrate: false,
                vsyncOverride: false,
                frameSkipOverride: false
            )
        }

        if RGSSRuntimeSession.certifiedCompatibilityRuntimeProfile(for: request) == .pokemonAfricanvs {
            return ResolvedFramePacing(
                launcherMode: .engineDefault,
                runtimeModeName: "runtime_frame_rate",
                fixedFramerateOverride: nil,
                shouldInheritGameFixedFramerate: true,
                syncToRefreshrate: false,
                vsyncOverride: false,
                frameSkipOverride: false
            )
        }

        if let certifiedProfile = RGSSRuntimeSession.certifiedCompatibilityRuntimeProfile(for: request),
           let certifiedFixedFramerate = certifiedProfile.customFixedFramerate {
            return ResolvedFramePacing(
                launcherMode: .custom,
                runtimeModeName: "fixed_framerate",
                fixedFramerateOverride: certifiedFixedFramerate,
                shouldInheritGameFixedFramerate: false,
                syncToRefreshrate: false,
                vsyncOverride: false,
                frameSkipOverride: false
            )
        }

        if RGSSRuntimeSession.certifiedCompatibilityRuntimeProfile(for: request) != nil {
            return ResolvedFramePacing(
                launcherMode: .engineDefault,
                runtimeModeName: "runtime_frame_rate",
                fixedFramerateOverride: nil,
                shouldInheritGameFixedFramerate: true,
                syncToRefreshrate: false,
                vsyncOverride: false,
                frameSkipOverride: false
            )
        }

        if shouldPromoteLegacyCustomPacingToRuntimeDefault(request: request, defaultProfile: defaultProfile) {
            return ResolvedFramePacing(
                launcherMode: .engineDefault,
                runtimeModeName: "runtime_frame_rate",
                fixedFramerateOverride: nil,
                shouldInheritGameFixedFramerate: true,
                syncToRefreshrate: false,
                vsyncOverride: nil,
                frameSkipOverride: nil
            )
        }

        switch request.runtimeProfile.rgssFramePacingMode {
        case .legacyFixed:
            if compatibilityClass == .essentialsXPModernPreload {
                return ResolvedFramePacing(
                    launcherMode: .engineDefault,
                    runtimeModeName: "runtime_frame_rate",
                    fixedFramerateOverride: nil,
                    shouldInheritGameFixedFramerate: true,
                    syncToRefreshrate: false,
                    vsyncOverride: nil,
                    frameSkipOverride: nil
                )
            }
            if shouldPromoteLegacyFixedPacingToRuntimeDefault(request: request, defaultProfile: defaultProfile) {
                return ResolvedFramePacing(
                    launcherMode: .engineDefault,
                    runtimeModeName: "runtime_frame_rate",
                    fixedFramerateOverride: nil,
                    shouldInheritGameFixedFramerate: true,
                    syncToRefreshrate: false,
                    vsyncOverride: nil,
                    frameSkipOverride: nil
                )
            }
            return ResolvedFramePacing(
                launcherMode: .legacyFixed,
                runtimeModeName: "fixed_framerate",
                fixedFramerateOverride: defaultFixedFramerate(for: request.engine),
                shouldInheritGameFixedFramerate: false,
                syncToRefreshrate: false,
                vsyncOverride: request.runtimeProfile.vsync != defaultProfile.vsync ? request.runtimeProfile.vsync : nil,
                frameSkipOverride: request.runtimeProfile.frameSkip != defaultProfile.frameSkip ? request.runtimeProfile.frameSkip > 0 : nil
            )
        case .engineDefault:
            return ResolvedFramePacing(
                launcherMode: .engineDefault,
                runtimeModeName: "runtime_frame_rate",
                fixedFramerateOverride: nil,
                shouldInheritGameFixedFramerate: true,
                syncToRefreshrate: false,
                vsyncOverride: nil,
                frameSkipOverride: nil
            )
        case .displayRefresh:
            return ResolvedFramePacing(
                launcherMode: .displayRefresh,
                runtimeModeName: "display_refresh",
                fixedFramerateOverride: 0,
                shouldInheritGameFixedFramerate: false,
                syncToRefreshrate: true,
                vsyncOverride: false,
                frameSkipOverride: false
            )
        case .custom:
            let customFixedFramerate = request.runtimeProfile.customFixedFramerate
            let runtimeModeName: String
            if request.runtimeProfile.customSyncToRefreshrate {
                runtimeModeName = "display_refresh"
            } else if let customFixedFramerate, customFixedFramerate > 0 {
                runtimeModeName = "fixed_framerate"
            } else {
                runtimeModeName = "runtime_frame_rate"
            }
            return ResolvedFramePacing(
                launcherMode: .custom,
                runtimeModeName: runtimeModeName,
                fixedFramerateOverride: customFixedFramerate,
                shouldInheritGameFixedFramerate: customFixedFramerate == nil,
                syncToRefreshrate: request.runtimeProfile.customSyncToRefreshrate,
                vsyncOverride: request.runtimeProfile.customVSync,
                frameSkipOverride: request.runtimeProfile.customFrameSkip
            )
        }
    }

    private static func applyPokemonZStandaloneParityConfigIfNeeded(
        to jsonObject: inout [String: Any],
        request: LaunchRequest
    ) {
        guard RGSSRuntimeSession.certifiedCompatibilityRuntimeProfile(for: request) == .pokemonZ else {
            return
        }

        jsonObject["winResizable"] = true
        jsonObject["windowScale"] = 2
        jsonObject["fixedAspectRatio"] = true
        jsonObject["smoothScaling"] = 0
        jsonObject["bitmapSmoothScaling"] = 0
        jsonObject["subImageFix"] = false
        jsonObject["enableBlitting"] = true
        jsonObject["defScreenW"] = 512
        jsonObject["defScreenH"] = 384
        // patch_id=pokemon_z_framebuffer_alignment_v1
        // Pokemon Z draws its first title scene at 512x384 before its legacy
        // Sprite_Resizer script can call Graphics.resize_screen. Keep the RGSS
        // framebuffer independent from the 2x native window from frame zero.
        jsonObject["gameScreenW"] = 512
        jsonObject["gameScreenH"] = 384
        jsonObject["windowTitle"] = "Pokemon Z"
        jsonObject["vsync"] = false
        jsonObject["syncToRefreshrate"] = false
        jsonObject["gameFolder"] = request.resolvedRootURL.path(percentEncoded: false)

        jsonObject.removeValue(forKey: "fixedFramerate")
        jsonObject.removeValue(forKey: "frameSkip")
        jsonObject.removeValue(forKey: "preferMetalRenderer")
    }

    private static func resolveVisualPolicy(
        request: LaunchRequest,
        defaultProfile: RuntimeProfile
    ) -> ResolvedVisualPolicy {
        guard appliesVisualPolicy(for: request) else {
            return ResolvedVisualPolicy(
                integerScalingActive: request.runtimeProfile.integerScalingActive,
                integerScalingLastMile: request.runtimeProfile.integerScalingLastMile,
                fixedAspectRatio: request.runtimeProfile.fixedAspectRatio,
                usesAutomaticPolicy: false
            )
        }

        let matchesCurrentAutomaticDefaults =
            request.runtimeProfile.integerScalingActive == defaultProfile.integerScalingActive &&
            request.runtimeProfile.integerScalingLastMile == defaultProfile.integerScalingLastMile &&
            request.runtimeProfile.fixedAspectRatio == defaultProfile.fixedAspectRatio

        let matchesLegacyAutomaticDefaults =
            request.runtimeProfile.integerScalingActive == true &&
            request.runtimeProfile.integerScalingLastMile == false &&
            request.runtimeProfile.fixedAspectRatio == true

        let usesAutomaticPolicy = matchesCurrentAutomaticDefaults || matchesLegacyAutomaticDefaults
        if usesAutomaticPolicy {
            return ResolvedVisualPolicy(
                integerScalingActive: false,
                integerScalingLastMile: true,
                fixedAspectRatio: true,
                usesAutomaticPolicy: true
            )
        }

        return ResolvedVisualPolicy(
            integerScalingActive: request.runtimeProfile.integerScalingActive,
            integerScalingLastMile: request.runtimeProfile.integerScalingLastMile,
            fixedAspectRatio: request.runtimeProfile.fixedAspectRatio,
            usesAutomaticPolicy: false
        )
    }

    private static func shouldPromoteLegacyFixedPacingToRuntimeDefault(
        request: LaunchRequest,
        defaultProfile: RuntimeProfile
    ) -> Bool {
        guard request.engine == .rgssXP,
              request.compatibilityProfile.pokemonEssentialsParityOverlay,
              request.runtimeProfile.rgssFramePacingMode == .legacyFixed else {
            return false
        }

        let defaultFixedFramerate = defaultFixedFramerate(for: request.engine)
        let customFixedMatchesLegacyDefault = request.runtimeProfile.customFixedFramerate == nil
            || request.runtimeProfile.customFixedFramerate == defaultFixedFramerate

        return request.runtimeProfile.vsync == defaultProfile.vsync
            && request.runtimeProfile.frameSkip == defaultProfile.frameSkip
            && customFixedMatchesLegacyDefault
            && request.runtimeProfile.customSyncToRefreshrate == false
            && request.runtimeProfile.customVSync == defaultProfile.vsync
            && request.runtimeProfile.customFrameSkip == (defaultProfile.frameSkip > 0)
    }

    private static func shouldPromoteLegacyCustomPacingToRuntimeDefault(
        request: LaunchRequest,
        defaultProfile: RuntimeProfile
    ) -> Bool {
        guard request.engine == .rgssXP,
              request.compatibilityProfile.pokemonEssentialsParityOverlay,
              request.runtimeProfile.rgssFramePacingMode == .custom else {
            return false
        }

        let defaultFixedFramerate = defaultFixedFramerate(for: request.engine)
        return request.runtimeProfile.customFixedFramerate == defaultFixedFramerate
            && request.runtimeProfile.customSyncToRefreshrate == false
            && request.runtimeProfile.customVSync == defaultProfile.vsync
            && request.runtimeProfile.customFrameSkip == (defaultProfile.frameSkip > 0)
            && request.runtimeProfile.vsync == defaultProfile.vsync
            && request.runtimeProfile.frameSkip == defaultProfile.frameSkip
    }

    private static func appliesVisualPolicy(for request: LaunchRequest) -> Bool {
#if os(macOS)
        request.runtimeKind == .rgss
#else
        false
#endif
    }

    private static func defaultFixedFramerate(for engine: EngineKind) -> Int {
        switch engine {
        case .rgssXP:
            return 40
        case .rgssVX, .rgssVXAce:
            return 60
        case .rmmv, .rmmz, .gameMaker8:
            return 0
        }
    }

    private static func resolveRubyLoadpaths(
        rootURL: URL,
        detectedGame: DetectedGame?,
        selectedRunnerVariant: MKXPRunnerVariant
    ) -> [String] {
        guard selectedRunnerVariant == .ruby30 else {
            return []
        }

        let bundledRubyRoot =
            rebasedBundledRubyLibrary(
                detectedGame: detectedGame,
                runtimeGameRootURL: rootURL
            ) ?? locateBundledRubyLibrary(in: rootURL)
        // The engine's Ruby 3.1 carries no rbconfig.rb, which a game's own
        // RubyGems requires (Reborn's stdlib/rubygems.rb). The one the iOS
        // app ships is for the same Ruby; it goes after the game's library.
        let sharedConfiguration = PokemonCompatibilityScriptLibrary
            .sharedRubyConfigurationDirectory
            .map { $0.standardizedFileURL.path(percentEncoded: false) }
        guard let bundledRubyRoot else {
            return sharedConfiguration.map { [$0] } ?? []
        }

        var candidates = [bundledRubyRoot]
        let normalizedVersion = (detectedGame?.bundledRubyVersion ?? bundledRubyRoot.lastPathComponent)
            .replacingOccurrences(of: "Ruby Library ", with: "", options: [.caseInsensitive])
        if !normalizedVersion.isEmpty {
            let shortVersion = normalizedVersion
                .split(separator: ".")
                .prefix(2)
                .joined(separator: ".")
            if !shortVersion.isEmpty {
                candidates.append(bundledRubyRoot.appendingPathComponent("lib", isDirectory: true))
                candidates.append(bundledRubyRoot.appendingPathComponent("lib/ruby/\(shortVersion)", isDirectory: true))
                candidates.append(bundledRubyRoot.appendingPathComponent("lib/ruby/site_ruby/\(shortVersion)", isDirectory: true))
            }
        }

        let blockedComponents: Set<String> = [
            "x64-mingw-ucrt",
            "mingw-ucrt",
            "x64-mingw32",
            "i386-mingw32",
            "ucrt",
            "mswin"
        ]

        var paths: [String] = []
        for candidate in candidates {
            let standardized = candidate.standardizedFileURL
            let path = standardized.path(percentEncoded: false)
            guard FileManager.default.fileExists(atPath: path) else {
                continue
            }
            let components = Set(standardized.pathComponents.map { $0.lowercased() })
            guard blockedComponents.isDisjoint(with: components) else {
                continue
            }
            if !paths.contains(path) {
                paths.append(path)
            }
        }
        if let sharedConfiguration, !paths.contains(sharedConfiguration) {
            paths.append(sharedConfiguration)
        }
        return paths
    }

    /// Detection is performed against the durable library entry, but a
    /// certified or experimental launch can execute from a private sealed
    /// copy. Preserve the detected relative Ruby layout without retaining an
    /// absolute path back to the mutable source tree.
    private static func rebasedBundledRubyLibrary(
        detectedGame: DetectedGame?,
        runtimeGameRootURL: URL
    ) -> URL? {
        guard let detectedGame,
              let detectedLibraryURL =
                detectedGame.bundledRubyLibraryURL
        else {
            return nil
        }
        let detectedRoot = detectedGame.rootURL.standardizedFileURL
        let detectedLibrary = detectedLibraryURL.standardizedFileURL
        let detectedRootPath =
            detectedRoot.path(percentEncoded: false)
        let detectedLibraryPath =
            detectedLibrary.path(percentEncoded: false)
        let relativePath: String
        if detectedLibraryPath == detectedRootPath {
            relativePath = ""
        } else {
            let prefix = detectedRootPath + "/"
            guard detectedLibraryPath.hasPrefix(prefix) else {
                return nil
            }
            relativePath =
                String(detectedLibraryPath.dropFirst(prefix.count))
        }
        let candidate = relativePath.isEmpty
            ? runtimeGameRootURL.standardizedFileURL
            : runtimeGameRootURL
                .appendingPathComponent(
                    relativePath,
                    isDirectory: true
                )
                .standardizedFileURL
        guard FileManager.default.fileExists(
            atPath: candidate.path(percentEncoded: false)
        ) else {
            return nil
        }
        return candidate
    }

    private static func locateBundledRubyLibrary(in rootURL: URL) -> URL? {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        return contents.first {
            $0.hasDirectoryPath && $0.lastPathComponent.lowercased().hasPrefix("ruby library ")
        }
    }

    private static func applyAppleFontFallbacks(to jsonObject: inout [String: Any]) -> ([String], [String]) {
#if os(macOS)
        var effectiveFontSubs = stringArray(from: jsonObject["fontSub"])
        let appleFallbacks = [
            "Arial>Liberation Sans",
            "Arial Narrow>Liberation Sans",
            "Arial Black>Liberation Sans"
        ]
        // The engine keeps the last substitution of each family and matches
        // names without case, so a fallback must not follow the game's own.
        func family(of substitution: String) -> String? {
            substitution.firstIndex(of: ">").map { substitution[..<$0].lowercased() }
        }
        let gameFamilies = effectiveFontSubs.compactMap(family(of:))
        var added: [String] = []
        for fallback in appleFallbacks where !gameFamilies.contains(family(of: fallback) ?? "") {
            effectiveFontSubs.append(fallback)
            added.append(fallback)
        }
        if effectiveFontSubs.isEmpty {
            jsonObject.removeValue(forKey: "fontSub")
        } else {
            jsonObject["fontSub"] = effectiveFontSubs
        }
        return (effectiveFontSubs, added)
#else
        return (stringArray(from: jsonObject["fontSub"]), [])
#endif
    }

    private static func resolveEffectivePreloadScripts(
        rootURL: URL,
        gameConfig: [String: Any]?,
        materializedScripts: MaterializedRGSSScripts
    ) -> ResolvedPreloadScripts {
        var diagnostics: [RuntimeDiagnostics] = []
        let standardizedRootURL = rootURL.standardizedFileURL
        let gameDeclaredPreloadScriptURLs = resolveGameDeclaredPreloadScripts(
            gameConfig?["preloadScript"],
            rootURL: standardizedRootURL,
            diagnostics: &diagnostics
        )

        let conventionalGamePreloadURL: URL? = {
            let url = standardizedRootURL.appendingPathComponent("preload.rb", isDirectory: false).standardizedFileURL
            return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
        }()

        var effectivePreloadScriptURLs: [URL] = []
        appendUniquePreloadURLs(materializedScripts.launcherBasePreloadScriptURLs, to: &effectivePreloadScriptURLs)
        appendUniquePreloadURLs(gameDeclaredPreloadScriptURLs, to: &effectivePreloadScriptURLs)
        if let conventionalGamePreloadURL {
            appendUniquePreloadURLs([conventionalGamePreloadURL], to: &effectivePreloadScriptURLs)
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Se añadirá preload.rb desde la raíz del juego.",
                    source: "game_preload_included"
                )
            )
        }
        appendUniquePreloadURLs(materializedScripts.compatibilityPreloadScriptURLs, to: &effectivePreloadScriptURLs)

        if !gameDeclaredPreloadScriptURLs.isEmpty {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Preloads declarados por el juego: \(gameDeclaredPreloadScriptURLs.map(\.lastPathComponent).joined(separator: ", ")).",
                    source: "game_preload_included"
                )
            )
        }

        return ResolvedPreloadScripts(
            launcherBasePreloadScriptURLs: materializedScripts.launcherBasePreloadScriptURLs,
            compatibilityPreloadScriptURLs: materializedScripts.compatibilityPreloadScriptURLs,
            gameDeclaredPreloadScriptURLs: gameDeclaredPreloadScriptURLs,
            skippedGamePreloadDiagnostics: diagnostics,
            conventionalGamePreloadURL: conventionalGamePreloadURL,
            effectivePreloadScriptURLs: effectivePreloadScriptURLs
        )
    }

    private static func resolveEffectivePostloadScripts(
        rootURL: URL,
        gameConfig: [String: Any]?,
        materializedScripts: MaterializedRGSSScripts
    ) -> ResolvedPostloadScripts {
        var diagnostics: [RuntimeDiagnostics] = []
        let standardizedRootURL = rootURL.standardizedFileURL
        let gameDeclaredPostloadScriptURLs = resolveGameDeclaredScriptURLs(
            gameConfig?["postloadScript"],
            rootURL: standardizedRootURL,
            diagnostics: &diagnostics,
            label: "postloadScript",
            skippedSource: "game_postload_skipped"
        )

        var effectivePostloadScriptURLs: [URL] = []
        appendUniquePreloadURLs(gameDeclaredPostloadScriptURLs, to: &effectivePostloadScriptURLs)
        appendUniquePreloadURLs(materializedScripts.compatibilityPostloadScriptURLs, to: &effectivePostloadScriptURLs)
        appendUniquePreloadURLs(materializedScripts.launcherBasePostloadScriptURLs, to: &effectivePostloadScriptURLs)

        if !gameDeclaredPostloadScriptURLs.isEmpty {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Postloads declarados por el juego: \(gameDeclaredPostloadScriptURLs.map(\.lastPathComponent).joined(separator: ", ")).",
                    source: "game_postload_included"
                )
            )
        }

        return ResolvedPostloadScripts(
            launcherBasePostloadScriptURLs: materializedScripts.launcherBasePostloadScriptURLs,
            compatibilityPostloadScriptURLs: materializedScripts.compatibilityPostloadScriptURLs,
            gameDeclaredPostloadScriptURLs: gameDeclaredPostloadScriptURLs,
            skippedGamePostloadDiagnostics: diagnostics,
            effectivePostloadScriptURLs: effectivePostloadScriptURLs
        )
    }

    private static func resolveGameDeclaredPreloadScripts(
        _ rawValue: Any?,
        rootURL: URL,
        diagnostics: inout [RuntimeDiagnostics]
    ) -> [URL] {
        resolveGameDeclaredScriptURLs(
            rawValue,
            rootURL: rootURL,
            diagnostics: &diagnostics,
            label: "preloadScript",
            skippedSource: "game_preload_skipped"
        )
    }

    private static func resolveGameDeclaredScriptURLs(
        _ rawValue: Any?,
        rootURL: URL,
        diagnostics: inout [RuntimeDiagnostics],
        label: String,
        skippedSource: String
    ) -> [URL] {
        guard let values = rawValue as? [Any] else {
            return []
        }

        var urls: [URL] = []
        for value in values {
            guard let rawPath = value as? String, !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                diagnostics.append(
                    RuntimeDiagnostics(
                        phase: .preparingLaunch,
                        severity: .warning,
                        message: "Se ha ignorado una entrada de \(label) del juego porque no es una ruta válida.",
                        source: skippedSource
                    )
                )
                continue
            }

            guard let resolvedURL = resolveGameScript(rawPath, rootURL: rootURL, diagnostics: &diagnostics, label: label, skippedSource: skippedSource) else {
                continue
            }
            appendUniquePreloadURLs([resolvedURL], to: &urls)
        }

        return urls
    }

    private static func resolveGameScript(
        _ rawPath: String,
        rootURL: URL,
        diagnostics: inout [RuntimeDiagnostics],
        label: String,
        skippedSource: String
    ) -> URL? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if isWindowsAbsolutePath(trimmed) {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .warning,
                    message: "Se ha ignorado \(label)=\(trimmed) porque apunta a una ruta Windows no válida en macOS.",
                    source: skippedSource
                )
            )
            return nil
        }

        let normalized = trimmed.replacingOccurrences(of: "\\", with: "/")
        let candidateURL: URL
        if normalized.hasPrefix("/") {
            candidateURL = URL(fileURLWithPath: normalized).standardizedFileURL
            guard isDescendant(candidateURL, of: rootURL) else {
                diagnostics.append(
                    RuntimeDiagnostics(
                        phase: .preparingLaunch,
                        severity: .warning,
                        message: "Se ha ignorado \(label)=\(trimmed) porque queda fuera del árbol del juego.",
                        source: skippedSource
                    )
                )
                return nil
            }
        } else {
            candidateURL = URL(fileURLWithPath: normalized, relativeTo: rootURL).standardizedFileURL
            guard isDescendant(candidateURL, of: rootURL) else {
                diagnostics.append(
                    RuntimeDiagnostics(
                        phase: .preparingLaunch,
                        severity: .warning,
                        message: "Se ha ignorado \(label)=\(trimmed) porque resuelve fuera del árbol del juego.",
                        source: skippedSource
                    )
                )
                return nil
            }
        }

        guard FileManager.default.fileExists(atPath: candidateURL.path(percentEncoded: false)) else {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .warning,
                    message: "Se ha ignorado \(label)=\(trimmed) porque el archivo no existe.",
                    source: skippedSource
                )
            )
            return nil
        }

        return candidateURL
    }

    private static func appendUniquePreloadURLs(_ candidates: [URL], to urls: inout [URL]) {
        for candidate in candidates {
            let standardized = candidate.standardizedFileURL
            if !urls.contains(where: { $0.standardizedFileURL == standardized }) {
                urls.append(standardized)
            }
        }
    }

    private static func isWindowsAbsolutePath(_ path: String) -> Bool {
        let scalars = Array(path.unicodeScalars)
        if scalars.count >= 3,
           CharacterSet.letters.contains(scalars[0]),
           scalars[1] == ":",
           (scalars[2] == "\\" || scalars[2] == "/") {
            return true
        }
        return path.hasPrefix("\\\\")
    }

    private static func isDescendant(_ candidate: URL, of root: URL) -> Bool {
        let standardizedRoot = root.standardizedFileURL.path(percentEncoded: false)
        let rootPrefix = standardizedRoot.hasSuffix("/") ? standardizedRoot : standardizedRoot + "/"
        let standardizedCandidate = candidate.standardizedFileURL.path(percentEncoded: false)
        return standardizedCandidate == standardizedRoot || standardizedCandidate.hasPrefix(rootPrefix)
    }

    private static func stringArray(from value: Any?) -> [String] {
        (value as? [String]) ?? []
    }

    private static func boolValue(from value: Any?) -> Bool {
        (value as? Bool) ?? false
    }

    private static func intValue(from value: Any?) -> Int {
        (value as? Int) ?? 0
    }

    private static func doubleValue(from value: Any?) -> Double {
        if let value = value as? Double {
            return value
        }
        if let value = value as? Int {
            return Double(value)
        }
        return 0
    }

    private static func sanitizeJSONC(_ source: String) -> String {
        let withoutComments = stripCommentsAndNormalizeCommas(
            from: source.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
        )
        return removeTrailingCommas(from: withoutComments)
    }

    private static func stripCommentsAndNormalizeCommas(from source: String) -> String {
        let scalars = Array(source.unicodeScalars)
        var result = String.UnicodeScalarView()
        var index = 0
        var inString = false
        var escaping = false
        var inLineComment = false
        var inBlockComment = false
        var lastSignificantScalar: UnicodeScalar?

        func append(_ scalar: UnicodeScalar, significant: Bool) {
            result.append(scalar)
            if significant {
                lastSignificantScalar = scalar
            }
        }

        while index < scalars.count {
            let scalar = scalars[index]
            let nextScalar = index + 1 < scalars.count ? scalars[index + 1] : nil

            if inLineComment {
                if scalar == "\n" || scalar == "\r" {
                    inLineComment = false
                    append(scalar, significant: false)
                }
                index += 1
                continue
            }

            if inBlockComment {
                if scalar == "*" && nextScalar == "/" {
                    inBlockComment = false
                    index += 2
                } else {
                    index += 1
                }
                continue
            }

            if inString {
                append(scalar, significant: true)
                if escaping {
                    escaping = false
                } else if scalar == "\\" {
                    escaping = true
                } else if scalar == "\"" {
                    inString = false
                }
                index += 1
                continue
            }

            if scalar == "\"" {
                inString = true
                append(scalar, significant: true)
                index += 1
                continue
            }

            if scalar == "/" && nextScalar == "/" {
                inLineComment = true
                index += 2
                continue
            }

            if scalar == "/" && nextScalar == "*" {
                inBlockComment = true
                index += 2
                continue
            }

            if scalar == "," && lastSignificantScalar == "," {
                index += 1
                continue
            }

            append(scalar, significant: !CharacterSet.whitespacesAndNewlines.contains(scalar))
            index += 1
        }

        return String(result)
    }

    private static func removeTrailingCommas(from source: String) -> String {
        var result = ""
        var index = source.startIndex
        var inString = false
        var escaping = false

        while index < source.endIndex {
            let character = source[index]

            if inString {
                result.append(character)
                if escaping {
                    escaping = false
                } else if character == "\\" {
                    escaping = true
                } else if character == "\"" {
                    inString = false
                }
                index = source.index(after: index)
                continue
            }

            if character == "\"" {
                inString = true
                result.append(character)
                index = source.index(after: index)
                continue
            }

            if character == "," {
                var probe = source.index(after: index)
                while probe < source.endIndex, source[probe].isWhitespace {
                    probe = source.index(after: probe)
                }

                if probe < source.endIndex, (source[probe] == "}" || source[probe] == "]") {
                    index = source.index(after: index)
                    continue
                }
            }

            result.append(character)
            index = source.index(after: index)
        }

        return result
    }

    private static func resolveResourceURL(relativeOrAbsolutePath: String?, rootURL: URL) -> URL? {
        guard let relativeOrAbsolutePath, !relativeOrAbsolutePath.isEmpty else {
            return nil
        }

        if relativeOrAbsolutePath.hasPrefix("/") {
            return URL(fileURLWithPath: relativeOrAbsolutePath).standardizedFileURL
        }

        return URL(fileURLWithPath: relativeOrAbsolutePath, relativeTo: rootURL).standardizedFileURL
    }

    private static func rgssVersion(for engine: EngineKind) -> Int {
        switch engine {
        case .rgssXP:
            return 1
        case .rgssVX:
            return 2
        case .rgssVXAce:
            return 3
        case .rmmv, .rmmz, .gameMaker8:
            return 0
        }
    }

    private static func existingPatchDirectories(for rootURL: URL) -> [String] {
        let patchURL = rootURL.appendingPathComponent("patch", isDirectory: true)
        guard FileManager.default.fileExists(atPath: patchURL.path(percentEncoded: false)) else {
            return []
        }
        return [patchURL.path(percentEncoded: false)]
    }

    private static func savePathSettings(for request: LaunchRequest) -> (org: String, app: String)? {
        switch request.saveLocation {
        case .alongsideGame:
            return nil
        case .sandbox:
            return (
                org: "FGplay2",
                app: request.gameID.uuidString
            )
        }
    }
}

struct MaterializedRGSSScripts {
    let launcherBasePreloadScriptURLs: [URL]
    let launcherBasePostloadScriptURLs: [URL]
    let compatibilityPreloadScriptURLs: [URL]
    let compatibilityPostloadScriptURLs: [URL]
    let essentialsScriptPackCapabilities: Set<EssentialsScriptPackCapability>
    let essentialsScriptPackProfile: EssentialsScriptPackProfile
    let supportedWindowsGamePluginFamilies: [WindowsGamePluginSupport]

    var managedPreloadScriptURLs: [URL] {
        launcherBasePreloadScriptURLs + compatibilityPreloadScriptURLs
    }

    var managedPostloadScriptURLs: [URL] {
        compatibilityPostloadScriptURLs + launcherBasePostloadScriptURLs
    }

    func filtered(disablingCompatibilityBasenames basenames: Set<String>) -> MaterializedRGSSScripts {
        guard !basenames.isEmpty else {
            return self
        }

        let normalizedBasenames = Set(basenames.map { $0.lowercased() })
        return MaterializedRGSSScripts(
            launcherBasePreloadScriptURLs: launcherBasePreloadScriptURLs,
            launcherBasePostloadScriptURLs: launcherBasePostloadScriptURLs,
            compatibilityPreloadScriptURLs: compatibilityPreloadScriptURLs.filter {
                !normalizedBasenames.contains($0.lastPathComponent.lowercased())
            },
            compatibilityPostloadScriptURLs: compatibilityPostloadScriptURLs.filter {
                !normalizedBasenames.contains($0.lastPathComponent.lowercased())
            },
            essentialsScriptPackCapabilities: essentialsScriptPackCapabilities,
            essentialsScriptPackProfile: essentialsScriptPackProfile,
            supportedWindowsGamePluginFamilies: supportedWindowsGamePluginFamilies
        )
    }
}

enum EssentialsScriptPackCapability: String, CaseIterable, Sendable {
    case legacyTitleSceneHooks
    case customControlsConstants
    case walkRunOverlay
    case hallOfFameConstantsOverlay
    case overlaySprites
    case kleinBitmapBridgeNeeded
    case win32ScreenshotBridgeNeeded
    case gifBridgeNeeded
    case inoriTilemapMegaSurfaceFixNeeded
    case modernTitleSceneHooks
    case customTurboOverlay
}

enum WindowsGamePluginPolicy: String, Sendable {
    case nativeReplacement
    case softStub
    case unsupportedBlocking
}

enum WindowsGamePluginFamily: String, Sendable, CaseIterable {
    case kleinBitmap = "KleinBitmap"
    case rubyscreen = "Rubyscreen"
    case gif = "Gif"
}

struct WindowsGamePluginSupport: Sendable, Hashable {
    let family: WindowsGamePluginFamily
    let policy: WindowsGamePluginPolicy
    let supportedFunctions: [String]

    var envDescriptor: String {
        let functions = supportedFunctions.isEmpty ? "-" : supportedFunctions.joined(separator: "|")
        return "\(family.rawValue):\(policy.rawValue):\(functions)"
    }

    var diagnosticsDescriptor: String {
        let functions = supportedFunctions.isEmpty ? "sin funciones conocidas" : supportedFunctions.joined(separator: ", ")
        return "\(family.rawValue)=\(policy.rawValue) [\(functions)]"
    }
}

private struct PokemonEssentialsCompatibilityAnalysis: Sendable {
    let capabilities: Set<EssentialsScriptPackCapability>
    let scriptPackProfile: EssentialsScriptPackProfile
    let supportedWindowsGamePluginFamilies: [WindowsGamePluginSupport]

    static func resolve(
        rootURL: URL,
        engine: EngineKind,
        profile: CompatibilityProfile
    ) -> PokemonEssentialsCompatibilityAnalysis {
        guard engine == .rgssXP, profile.pokemonEssentialsParityOverlay else {
            return PokemonEssentialsCompatibilityAnalysis(
                capabilities: [],
                scriptPackProfile: .unknown,
                supportedWindowsGamePluginFamilies: []
            )
        }

        let scriptPackURL = rootURL
            .appendingPathComponent("Data", isDirectory: true)
            .appendingPathComponent("Scripts.rxdata", isDirectory: false)
        let data = try? Data(contentsOf: scriptPackURL)
        let haystack = data.flatMap { !$0.isEmpty ? binaryTokenHaystack(from: $0) : nil } ?? ""
        let fm = FileManager.default

        func hasToken(_ token: String) -> Bool {
            haystack.contains(token.lowercased())
        }

        func hasAnyToken(_ tokens: [String]) -> Bool {
            tokens.contains { hasToken($0) }
        }

        func hasPluginFile(_ filename: String) -> Bool {
            fm.fileExists(atPath: rootURL.appendingPathComponent(filename, isDirectory: false).path(percentEncoded: false))
        }

        var capabilities = Set<EssentialsScriptPackCapability>()
        if hasAnyToken(["psystem_controls", "pokemoncontrols", "controles"]) {
            capabilities.insert(.customControlsConstants)
        }
        if hasAnyToken(["walk_run", "turbonuevo", "siemprecorrer"]) {
            capabilities.insert(.walkRunOverlay)
        }
        if hasAnyToken(["scene_intro", "introeventscene", "eventscene", "gentwostyle", "titulo"]) {
            capabilities.insert(.legacyTitleSceneHooks)
        }
        if hasAnyToken(["hall", "pscreen_halloffame", "pokemonhalloffame"]) {
            capabilities.insert(.hallOfFameConstantsOverlay)
        }
        if hasAnyToken(["sombras", "huellas", "burbujitas", "kleinbitmapfunctions", "footsprite", "pondwaterbubblesprite", "shadowsprite", "reflectedsprite"]) {
            capabilities.insert(.overlaySprites)
        }
        if hasAnyToken(["ui_splashesandtitlescreen"]) {
            capabilities.insert(.modernTitleSceneHooks)
        }
        if hasToken("turbo") && !hasToken("turbonuevo") {
            capabilities.insert(.customTurboOverlay)
        }
        if hasPluginFile("KleinBitmap.dll") || hasAnyToken(["kleinbitmapfunctions"]) {
            capabilities.insert(.kleinBitmapBridgeNeeded)
        }
        if hasPluginFile("rubyscreen.dll") || hasAnyToken(["pbscreencapture", "takescreenshot", "swprgb", "swaprgb"]) {
            capabilities.insert(.win32ScreenshotBridgeNeeded)
        }
        if hasPluginFile("gif.dll") || hasAnyToken(["giftopngfiles", "giftopngfilesinmemory"]) {
            capabilities.insert(.gifBridgeNeeded)
        }
        if hasAnyToken(["tilemapxp", "tilemaploader"]) && containsMegaTileset(in: rootURL) {
            capabilities.insert(.inoriTilemapMegaSurfaceFixNeeded)
        }

        let supportedFamilies = WindowsGamePluginSupport.detect(
            rootURL: rootURL,
            capabilities: capabilities
        )

        return PokemonEssentialsCompatibilityAnalysis(
            capabilities: capabilities,
            scriptPackProfile: EssentialsScriptPackProfile.derive(from: capabilities),
            supportedWindowsGamePluginFamilies: supportedFamilies
        )
    }

    private static func binaryTokenHaystack(from data: Data) -> String {
        let mapped = data.map { byte -> UInt8 in
            switch byte {
            case 48...57, 65...90, 97...122, 95:
                return byte
            default:
                return 32
            }
        }
        return String(decoding: Data(mapped), as: UTF8.self).lowercased()
    }

    private static func containsMegaTileset(in rootURL: URL) -> Bool {
        let tilesetsURL = rootURL.appendingPathComponent("Graphics", isDirectory: true)
            .appendingPathComponent("Tilesets", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: tilesetsURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }

        for case let candidateURL as URL in enumerator {
            let ext = candidateURL.pathExtension.lowercased()
            guard ["png", "bmp", "gif", "jpg", "jpeg"].contains(ext) else {
                continue
            }
            guard let source = CGImageSourceCreateWithURL(candidateURL as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int else {
                continue
            }
            if width > 16384 || height > 16384 {
                return true
            }
        }

        return false
    }
}

extension WindowsGamePluginSupport {
    static func detect(
        rootURL: URL,
        capabilities: Set<EssentialsScriptPackCapability>
    ) -> [WindowsGamePluginSupport] {
        let fm = FileManager.default
        func hasFile(_ filename: String) -> Bool {
            fm.fileExists(atPath: rootURL.appendingPathComponent(filename, isDirectory: false).path(percentEncoded: false))
        }

        var supports: [WindowsGamePluginSupport] = []
        if hasFile("KleinBitmap.dll") || capabilities.contains(.kleinBitmapBridgeNeeded) {
            supports.append(
                WindowsGamePluginSupport(
                    family: .kleinBitmap,
                    policy: .softStub,
                    supportedFunctions: ["Version"]
                )
            )
        }
        if hasFile("rubyscreen.dll") || capabilities.contains(.win32ScreenshotBridgeNeeded) {
            supports.append(
                WindowsGamePluginSupport(
                    family: .rubyscreen,
                    policy: .nativeReplacement,
                    supportedFunctions: ["TakeScreenshot", "SwapRgb"]
                )
            )
        }
        if hasFile("gif.dll") || capabilities.contains(.gifBridgeNeeded) {
            supports.append(
                WindowsGamePluginSupport(
                    family: .gif,
                    policy: .softStub,
                    supportedFunctions: ["GifToPngFiles", "GifToPngFilesInMemory", "CopyDataString", "FreeDataString"]
                )
            )
        }
        return supports
    }
}

enum EssentialsScriptPackProfile: String, Sendable {
    case referenceParityPack
    case customLegacyControlsPack
    case customPatchedPack
    case unknown

    static func derive(from capabilities: Set<EssentialsScriptPackCapability>) -> EssentialsScriptPackProfile {
        if capabilities.contains(.modernTitleSceneHooks) || capabilities.contains(.customTurboOverlay) {
            return .customPatchedPack
        }

        let customLegacySignals: Set<EssentialsScriptPackCapability> = [
            .legacyTitleSceneHooks,
            .overlaySprites,
            .kleinBitmapBridgeNeeded,
            .win32ScreenshotBridgeNeeded
        ]

        if capabilities.contains(.customControlsConstants) &&
            capabilities.contains(.walkRunOverlay) &&
            capabilities.intersection(customLegacySignals).isEmpty {
            return .referenceParityPack
        }

        if capabilities.contains(.customControlsConstants) ||
            capabilities.intersection(customLegacySignals).isEmpty == false {
            return .customLegacyControlsPack
        }

        return .unknown
    }
}

fileprivate enum EssentialsCompatibilityClass: String, Sendable {
    case plainRGSSXP
    case essentialsXPModernPreload
    case essentialsXPLegacyInput

    static func resolve(
        rootURL: URL,
        engine: EngineKind,
        profile: CompatibilityProfile,
        runnerVariant: MKXPRunnerVariant
    ) -> EssentialsCompatibilityClass {
        guard engine == .rgssXP, profile.pokemonEssentialsParityOverlay else {
            return .plainRGSSXP
        }

        let fm = FileManager.default
        let hasPBSDirectory = fm.fileExists(
            atPath: rootURL.appendingPathComponent("PBS", isDirectory: true).path(percentEncoded: false)
        )
        let hasConventionalPreload = fm.fileExists(
            atPath: rootURL.appendingPathComponent("preload.rb", isDirectory: false).path(percentEncoded: false)
        )

        if hasConventionalPreload, runnerVariant == .ruby19 || runnerVariant == .ruby30 {
            return .essentialsXPModernPreload
        }

        if hasPBSDirectory || hasConventionalPreload {
            return .essentialsXPLegacyInput
        }

        return .plainRGSSXP
    }
}

private final class RGSSRuntimeBundleToken {}

enum PokemonCompatibilityScriptLibrary {
    private static let pokemonZStandaloneRuntimeShims = """
    # frozen_string_literal: true

    module PokemonZMacBridge
      module_function

      RGSS_WINDOW_HANDLE = 42
      DEFAULT_TITLE = "Pokemon Z"
      SAVE_ARTIFACT_PATTERN = /\\A(?:Game(?:_\\d+)?(?:_autosave)?\\.rxdata(?:\\.bak)?|LastSave\\.dat)\\z/

      def active?
        return true if RUBY_PLATFORM =~ /darwin/i
        defined?(System) && System.respond_to?(:is_mac?) && System.is_mac?
      end

      def ensure_path_for_restart!
        return unless active?
        cwd = Dir.pwd
        path = ENV.fetch("PATH", "")
        return if path.split(File::PATH_SEPARATOR).include?(cwd)
        ENV["PATH"] = [cwd, path].reject(&:empty?).join(File::PATH_SEPARATOR)
      rescue StandardError
        nil
      end

      def rgss_window_handle
        RGSS_WINDOW_HANDLE
      end

      def client_width
        Graphics.width
      rescue StandardError
        512
      end

      def client_height
        Graphics.height
      rescue StandardError
        384
      end

      def display_width
        if defined?(Graphics) && Graphics.respond_to?(:display_width)
          Graphics.display_width
        else
          client_width
        end
      rescue StandardError
        client_width
      end

      def display_height
        if defined?(Graphics) && Graphics.respond_to?(:display_height)
          Graphics.display_height
        else
          client_height
        end
      rescue StandardError
        client_height
      end

      def screen_metric(index)
        case index
        when 0 then display_width
        when 1 then display_height
        else 0
        end
      end

      def window_rect
        [0, 0, client_width, client_height]
      end

      def set_window_title(text)
        return unless active?
        return unless defined?(System) && System.respond_to?(:window_title=)
        System.window_title = text.to_s
      rescue StandardError
        nil
      end

      def resize_window(width, height)
        return false unless active?
        return false unless defined?(Graphics) && Graphics.respond_to?(:resize_window)
        Graphics.resize_window(width.to_i, height.to_i)
        Graphics.center if Graphics.respond_to?(:center)
        true
      rescue StandardError
        false
      end

      def fill_screen!
        return false unless active?
        return false unless defined?(Graphics) && Graphics.respond_to?(:fullscreen=)
        Graphics.fullscreen = true
        true
      rescue StandardError
        false
      end

      def restore_screen!(width, height)
        return false unless active?
        Graphics.fullscreen = false if defined?(Graphics) && Graphics.respond_to?(:fullscreen=)
        resize_window(width, height)
      rescue StandardError
        false
      end

      def screenshot(path)
        return false unless active?
        if Graphics.respond_to?(:screenshot)
          Graphics.screenshot(path)
        else
          Graphics.snap_to_bitmap.to_file(path)
        end
        true
      rescue StandardError
        false
      end

      def play_movie(path)
        return false unless active?
        return false unless File.file?(path)
        return false unless Graphics.respond_to?(:play_movie)
        Graphics.play_movie(path)
        true
      rescue StandardError
        false
      end

      def restart_command
        override = ENV["POKEMON_Z_RESTART_CMD"]
        return split_command(override) if override && !override.empty?
        bundle = bundle_path
        return ["open", "-n", bundle] if !bundle.empty? && File.directory?(bundle) && File.extname(bundle) == ".app"
        launcher = File.expand_path("Game", Dir.pwd)
        return [launcher] if File.executable?(launcher)
        nil
      end

      def restart_game!
        command = restart_command
        return false unless command && !command.empty?
        spawn(*command)
        true
      rescue StandardError
        false
      end

      def locale_name
        locale = ENV["LC_ALL"]
        locale = ENV["LANG"] if locale.nil? || locale.empty?
        locale.to_s
      end

      def windows_language_id
        locale = locale_name.downcase
        return 0x11 if locale.start_with?("ja")
        return 0x09 if locale.start_with?("en")
        return 0x0c if locale.start_with?("fr")
        return 0x10 if locale.start_with?("it")
        return 0x07 if locale.start_with?("de")
        return 0x0a if locale.start_with?("es")
        return 0x12 if locale.start_with?("ko")
        0x09
      end

      def windows_geo_id
        locale = locale_name.downcase
        return 0xF4 if locale.include?("_us") || locale.include?("-us")
        0
      end

      def sanitize_title(title)
        normalized = title.to_s
        normalized = DEFAULT_TITLE if normalized.empty?
        normalized.gsub(/[^\\w ]/, "_")
      end

      def mkdir_p(path)
        expanded = File.expand_path(path.to_s)
        current = expanded.start_with?(File::SEPARATOR) ? File::SEPARATOR : nil
        expanded.split(File::SEPARATOR).each do |part|
          next if part.nil? || part.empty?
          current = current ? File.join(current, part) : part
          next if File.directory?(current)
          Dir.mkdir(current)
        end
        expanded
      end

      def copy_file(source_path, target_path)
        File.open(source_path, "rb") do |source|
          File.open(target_path, "wb") do |target|
            while (chunk = source.read(64 * 1024))
              target.write(chunk)
            end
          end
        end
      end

      def split_command(command)
        tokens = []
        token = +""
        quote = nil
        escaped = false
        command.to_s.each_char do |char|
          if escaped
            token << char
            escaped = false
          elsif char == "\\\\"
            escaped = true
          elsif quote
            if char == quote
              quote = nil
            else
              token << char
            end
          elsif char == '"' || char == "'"
            quote = char
          elsif char =~ /\\s/
            unless token.empty?
              tokens << token
              token = +""
            end
          else
            token << char
          end
        end
        token << "\\\\" if escaped
        tokens << token unless token.empty?
        tokens
      rescue StandardError
        command.to_s.split(/\\s+/)
      end

      def game_support_dir(title = DEFAULT_TITLE)
        root = ENV["MKXPZ_SAVE_ROOT"]
        root = File.expand_path("~/Library/Application Support/#{sanitize_title(title)}") if root.nil? || root.empty?
        mkdir_p(root)
      end

      def legacy_save_dirs
        [File.expand_path("~/Library/Application Support/RGSS Game")]
      end

      def save_artifact?(path_or_name)
        SAVE_ARTIFACT_PATTERN.match?(File.basename(path_or_name).to_s)
      end

      def save_artifacts_in(dir)
        return [] unless dir && File.directory?(dir)
        Dir.children(dir).select { |entry| save_artifact?(entry) }
      rescue StandardError
        []
      end

      def migrate_legacy_save_data!(title = DEFAULT_TITLE)
        target = game_support_dir(title)
        existing = save_artifacts_in(target)
        return target unless existing.empty?
        legacy_save_dirs.each do |source|
          artifacts = save_artifacts_in(source)
          next if artifacts.empty?
          artifacts.each do |entry|
            source_path = File.join(source, entry)
            target_path = File.join(target, entry)
            copy_file(source_path, target_path) unless File.exist?(target_path)
          end
          break
        end
        target
      rescue StandardError
        game_support_dir(title)
      end

      def logs_dir(title = DEFAULT_TITLE)
        dir = File.join(game_support_dir(title), "Logs")
        mkdir_p(dir)
      end

      def diagnostic_log_path(title = DEFAULT_TITLE)
        File.join(logs_dir(title), "mac_port.log")
      end

      def log(message, title = DEFAULT_TITLE)
        return unless active?
        File.open(diagnostic_log_path(title), "a") do |file|
          file.puts("[#{Time.now.strftime('%Y-%m-%d %H:%M:%S')}] #{message}")
        end
      rescue StandardError
        nil
      end

      def executable_path
        File.expand_path($0.to_s)
      rescue StandardError
        ""
      end

      def bundle_path
        exec_path = executable_path
        return "" if exec_path.empty?
        File.expand_path("../..", File.dirname(exec_path))
      rescue StandardError
        ""
      end
    end

    PokemonZMacBridge.ensure_path_for_restart!

    # Patch: pokemon_z_save_root_guard_v1
    # Target: Pokemon Z standalone-parity only.
    # Reason: the game's late RTP implementation hardcodes Application Support
    # and bypasses the per-launch save root used by isolation, seed and reload.
    unless defined?(POKEMON_Z_SAVE_ROOT_GUARD_V1)
      POKEMON_Z_SAVE_ROOT_GUARD_V1 = true

      module PokemonZSaveRootGuard
        GUARDED_METHODS = [:getSaveFolder, :getSaveFileName]
        @installing = false

        class << self
          def root
            value = ENV["MKXPZ_SAVE_ROOT"].to_s
            raise "MKXPZ_SAVE_ROOT is required for Pokemon Z" if value.empty?
            PokemonZMacBridge.mkdir_p(File.expand_path(value))
          end

          def filename(name = "Game.rxdata")
            File.join(root, File.basename(name.to_s))
          end

          def method_changed(name)
            return if @installing
            install if GUARDED_METHODS.include?(name.to_sym)
          rescue StandardError
          end

          def install
            return if @installing
            @installing = true
            eigenclass = class << RTP; self; end
            eigenclass.send(:define_method, :getSaveFolder) { PokemonZSaveRootGuard.root }
            eigenclass.send(:define_method, :getSaveFileName) do |name = "Game.rxdata"|
              PokemonZSaveRootGuard.filename(name)
            end
            if RTP.class_variable_defined?(:@@folder)
              RTP.class_variable_set(:@@folder, root)
            end
          ensure
            @installing = false
          end
        end
      end

      module PokemonZSaveRootSingletonWatcher
        def singleton_method_added(name)
          super if defined?(super)
          PokemonZSaveRootGuard.method_changed(name)
        end
      end

      module RTP
      end
      rtp_eigenclass = class << RTP; self; end
      unless rtp_eigenclass.ancestors.include?(PokemonZSaveRootSingletonWatcher)
        rtp_eigenclass.send(:prepend, PokemonZSaveRootSingletonWatcher)
      end
      PokemonZSaveRootGuard.install
    end

    unless defined?(POKEMON_Z_MAC_TEMP_ENV_COMPAT)
      POKEMON_Z_MAC_TEMP_ENV_COMPAT = true
      candidates = [
        ENV["MKXPZ_TEMP_ROOT"],
        ENV["TEMP"],
        ENV["TMP"],
        ENV["TMPDIR"],
        "/tmp"
      ].compact.map { |value| value.to_s }.reject { |value| value.empty? }

      temp_root = candidates.find { |value| File.directory?(value) } || "/tmp"
      ENV["TEMP"] = temp_root
      ENV["TMP"] = temp_root
      ENV["TMPDIR"] = temp_root
    end

    # Patch: pokemon_z_writability_probe_redirect_v1
    # Target: Pokemon Z standalone-parity only.
    # Reason: Essentials' RTP.getSaveFolder probes "." by creating and
    # deleting writetest<24 hex>.tmp. mkxp-z changes cwd to gameFolder, so that
    # harmless probe still mutates the original imported asset directory.
    # Redirect only that exact disposable probe into the launch temp overlay;
    # all normal reads and writes retain standalone behavior.
    unless defined?(POKEMON_Z_WRITABILITY_PROBE_REDIRECT_V1)
      POKEMON_Z_WRITABILITY_PROBE_REDIRECT_V1 = true

      module PokemonZMacBridge
        WRITABILITY_PROBE_PATTERN = /\\Awritetest[0-9A-F]{24}\\.tmp\\z/i

        def self.redirect_writability_probe_path(path)
          return path unless path.is_a?(String)
          return path unless WRITABILITY_PROBE_PATTERN.match?(File.basename(path))
          root = ENV["MKXPZ_TEMP_ROOT"]
          root = ENV["TMPDIR"] if root.nil? || root.empty?
          return path if root.nil? || root.empty?
          File.join(root, File.basename(path))
        rescue StandardError
          path
        end
      end

      class << File
        unless method_defined?(:pokemon_z_open_without_writability_probe_redirect)
          alias_method :pokemon_z_open_without_writability_probe_redirect, :open
          alias_method :pokemon_z_delete_without_writability_probe_redirect, :delete

          def open(path, *arguments, &block)
            redirected = PokemonZMacBridge.redirect_writability_probe_path(path)
            pokemon_z_open_without_writability_probe_redirect(redirected, *arguments, &block)
          end

          def delete(*paths)
            redirected = paths.map { |path| PokemonZMacBridge.redirect_writability_probe_path(path) }
            pokemon_z_delete_without_writability_probe_redirect(*redirected)
          end
        end
      end
    end

    unless defined?(POKEMON_Z_RUBY18_SINGLE_BYTE_STRING_COMPAT)
      POKEMON_Z_RUBY18_SINGLE_BYTE_STRING_COMPAT = true

      class String
        unless method_defined?(:pokemon_z_ruby18_string_equal_without_compat)
          alias_method :pokemon_z_ruby18_string_equal_without_compat, :==

          def pokemon_z_ruby18_single_byte_value
            return nil unless length == 1
            unpack("C")[0]
          end

          def ==(other)
            if other.is_a?(Integer)
              byte = pokemon_z_ruby18_single_byte_value
              return false if byte.nil?
              return byte == other
            end
            pokemon_z_ruby18_string_equal_without_compat(other)
          end

          def times(&block)
            byte = pokemon_z_ruby18_single_byte_value
            if byte.nil?
              raise NoMethodError, "undefined method `times' for #{inspect}:String"
            end
            return byte.times unless block_given?
            byte.times(&block)
          end

          def >>(other)
            byte = pokemon_z_ruby18_single_byte_value
            if byte.nil?
              raise NoMethodError, "undefined method `>>' for #{inspect}:String"
            end
            byte >> other.to_i
          end

          def &(other)
            byte = pokemon_z_ruby18_single_byte_value
            if byte.nil?
              raise NoMethodError, "undefined method `&' for #{inspect}:String"
            end
            byte & other.to_i
          end

          def |(other)
            byte = pokemon_z_ruby18_single_byte_value
            if byte.nil?
              raise NoMethodError, "undefined method `|' for #{inspect}:String"
            end
            byte | other.to_i
          end

          def ^(other)
            byte = pokemon_z_ruby18_single_byte_value
            if byte.nil?
              raise NoMethodError, "undefined method `^' for #{inspect}:String"
            end
            byte ^ other.to_i
          end

          def coerce(other)
            byte = pokemon_z_ruby18_single_byte_value
            return [other, byte] if !byte.nil? && other.is_a?(Numeric)
            raise TypeError, "#{self.class} can't be coerced into #{other.class}"
          end
        end
      end
    end

    unless Thread.respond_to?(:critical)
      class << Thread
        attr_accessor :critical
      end

      Thread.critical = false
    end

    if defined?(MKXP) && MKXP.respond_to?(:zinflate) && MKXP.respond_to?(:zdeflate)
      module Zlib
        class Inflate
          def self.inflate(string)
            MKXP.zinflate(string)
          end
        end

        class Deflate
          def self.deflate(string, level = 0)
            MKXP.zdeflate(string)
          end
        end
      end
    end

    if defined?(Win32API_Impl)
      module Win32API_Impl
        module Kernel32
          class GetCurrentThreadId
            def call(_args)
              1
            end
          end

          class GetUserGeoID
            def call(_args)
              PokemonZMacBridge.windows_geo_id
            end
          end

          class GetUserDefaultLangID
            def call(_args)
              PokemonZMacBridge.windows_language_id
            end
          end

          class WriteProfileString
            def call(_args)
              1
            end
          end

          class RtlMoveMemory
            def call(args)
              dst, src, len = args
              return 0 if dst.nil? || src.nil? || len.to_i <= 0
              data = src.is_a?(String) ? src.byteslice(0, len.to_i) : "\\0" * len.to_i
              memcpy_string(dst, data)
              0
            end
          end

          class FormatMessageA
            def call(args)
              buffer = args[4]
              message = "Operation not supported\\0"
              memcpy_string(buffer, message) if buffer.is_a?(String)
              message.bytesize - 1
            end
          end
        end

        module User32
          class GetWindowThreadProcessId
            def call(_args)
              1
            end
          end

          class FindWindowEx
            def call(args)
              args[1].to_i == 0 ? PokemonZMacBridge.rgss_window_handle : 0
            end
          end

          class SetWindowTextA
            def call(args)
              PokemonZMacBridge.set_window_title(args[1])
              1
            end
          end

          class GetSystemMetrics
            def call(args)
              PokemonZMacBridge.screen_metric(args[0])
            end
          end

          class GetWindowRect
            def call(args)
              memcpy_string(args[1], PokemonZMacBridge.window_rect.pack("l4"))
              1
            end
          end

          class ShowWindow
            def call(_args)
              1
            end
          end

          class SetWindowLong
            def call(_args)
              1
            end
          end

          class SetWindowPos
            def call(args)
              PokemonZMacBridge.resize_window(args[4], args[5]) if args && args.length >= 6
              1
            end
          end

          class PostMessage
            def call(_args)
              1
            end
          end

          class SendMessage
            def call(_args)
              1
            end
          end

          class SetCapture
            def call(_args)
              PokemonZMacBridge.rgss_window_handle
            end
          end

          class ReleaseCapture
            def call(_args)
              1
            end
          end

          class SetClassLong
            def call(_args)
              0
            end
          end
        end

        module Shell32
          class SHGetSpecialFolderLocation
            def call(_args)
              1
            end
          end

          class SHGetPathFromIDList
            def call(_args)
              0
            end
          end

          class SHGetKnownFolderPath
            def call(_args)
              0
            end
          end
        end

        module Advapi32
          class RegOpenKeyExA
            def call(_args)
              1
            end
          end

          class RegCloseKey
            def call(_args)
              0
            end
          end

          class RegQueryValueExA
            def call(_args)
              1
            end
          end

          class GetUserName
            def call(args)
              buffer = args[0]
              size = args[1]
              name = "#{ENV.fetch('USER', 'Player')}\\0"
              memcpy_string(buffer, name) if buffer.is_a?(String)
              memcpy_string(size, [name.bytesize].pack("L")) if size.is_a?(String)
              1
            end
          end
        end

        module Gdi32
          class AddFontResource
            def call(_args)
              1
            end
          end
        end

        module Winmm
          class MciSendString
            def call(_args)
              1
            end
          end

          class MciGetErrorString
            def call(_args)
              0
            end
          end
        end
      end
    end
    """

    private static let pokemonZLegacyProcReturnPostload = """
    # Patch: pokemon_z_legacy_proc_return_dispatch_v1
    # Target: Pokemon Z standalone-parity only.
    # Reason: this Ruby 1.8 script pack stores top-level procs whose `return`
    # must behave like a proc-local exit. Ruby 3 raises LocalJumpError when
    # those callbacks are invoked after the defining top-level eval completed.
    unless defined?(POKEMON_Z_LEGACY_PROC_RETURN_DISPATCH_V1)
      POKEMON_Z_LEGACY_PROC_RETURN_DISPATCH_V1 = true

      module PokemonZLegacyProcReturnDispatch
        @reported_sites = {}

        class << self
          def call(callback, *arguments)
            callback.call(*arguments)
          rescue LocalJumpError => error
            is_legacy_return = error.respond_to?(:reason) && error.reason == :return
            raise unless is_legacy_return && error.respond_to?(:exit_value)
            site = error.backtrace && error.backtrace.first
            unless @reported_sites[site]
              @reported_sites[site] = true
              warn("pokemon_z_legacy_proc_return_recovered_v1 site=#{site}")
            end
            error.exit_value
          end
        end
      end

      if defined?(Event)
        class Event
          def trigger(*arguments)
            argument_list = arguments[1, arguments.length]
            for callback in @callbacks
              if callback.arity > 2 && arguments.length == callback.arity
                PokemonZLegacyProcReturnDispatch.call(callback, *arguments)
              else
                PokemonZLegacyProcReturnDispatch.call(callback, arguments[0], argument_list)
              end
            end
          end

          def trigger2(*arguments)
            for callback in @callbacks
              PokemonZLegacyProcReturnDispatch.call(callback, *arguments)
            end
          end
        end
      end

      if defined?(HandlerHash)
        class HandlerHash
          def trigger(symbol, *arguments)
            handler = self[symbol]
            return handler ? PokemonZLegacyProcReturnDispatch.call(
              handler,
              fromSymbol(symbol),
              *arguments
            ) : nil
          end
        end
      end

      if defined?(EncounterModifier)
        module EncounterModifier
          def self.trigger(encounter)
            for callback in @@procs
              encounter = PokemonZLegacyProcReturnDispatch.call(callback, encounter)
            end
            encounter
          end

          def self.triggerEncounterEnd
            for callback in @@procsEnd
              PokemonZLegacyProcReturnDispatch.call(callback)
            end
          end
        end
      end

      warn("pokemon_z_legacy_proc_return_dispatch_v1 installed")
    end
    """

    private static let pokemonZNativeTilemapPostload = """
    # Patch: pokemon_z_native_tilemap_scroll_v1
    # Target: Pokemon Z standalone-parity only.
    # Reason: CustomTilemap repaints a large Ruby bitmap whenever scrolling
    # exhausts its margin. On the certified map this blocks 69-83 ms and then
    # calls Graphics.frame_reset, producing a visible freeze-then-jump. mkxp-z's
    # native XP tilemap supports mega-surface tilesets and performs scrolling
    # without rebuilding the map bitmap on the Ruby thread.
    unless defined?(POKEMON_Z_NATIVE_TILEMAP_SCROLL_V1)
      POKEMON_Z_NATIVE_TILEMAP_SCROLL_V1 = true

      if defined?(TilemapLoader) && defined?(SynchronizedTilemap) && defined?(Tilemap)
        class TilemapLoader
          def updateClass
            setClass(SynchronizedTilemap)
          end
        end
        warn("pokemon_z_native_tilemap_scroll_v1 installed")
      else
        warn("pokemon_z_native_tilemap_scroll_v1 unavailable")
      end
    end
    """

    private static let pokemonOpaloNativeTilemapPostload = """
    # Patch: pokemon_opalo_native_tilemap_scroll_v1
    # Target: Pokemon Opalo certified profile only.
    # Reason: the game's CustomTilemap repaints large Ruby bitmaps while the
    # camera scrolls, producing periodic frames above 33 ms. mkxp-z's native
    # synchronized XP tilemap scrolls without rebuilding the map bitmap on the
    # Ruby thread. Keep Ruby 1.8, Metal and the certified 40 FPS pacing intact.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_opalo"
      unless defined?(POKEMON_OPALO_NATIVE_TILEMAP_SCROLL_V1)
        POKEMON_OPALO_NATIVE_TILEMAP_SCROLL_V1 = true

        if defined?(TilemapLoader) && defined?(SynchronizedTilemap) && defined?(Tilemap)
          class TilemapLoader
            def updateClass
              setClass(SynchronizedTilemap)
            end
          end
          warn("pokemon_opalo_native_tilemap_scroll_v1 installed")
        else
          # Certification must fail closed if this runtime cannot provide the
          # native class; the launcher classifies this exact line as an error.
          warn("pokemon_opalo_native_tilemap_scroll_v1 unavailable")
        end
      end
    end
    """

    private static let pokemonIberiaNativeTilemapPostload = """
    # Patch: pokemon_iberia_native_tilemap_scroll_v1
    # Target: Pokemon Iberia certified profile only.
    # Reason: the game's CustomTilemap repaints large Ruby bitmaps while the
    # camera scrolls, producing periodic frames above 33 ms. mkxp-z's native
    # synchronized XP tilemap scrolls without rebuilding the map bitmap on the
    # Ruby thread. Keep Ruby 1.8, Metal and the certified 40 FPS pacing intact.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_iberia"
      unless defined?(POKEMON_IBERIA_NATIVE_TILEMAP_SCROLL_V1)
        POKEMON_IBERIA_NATIVE_TILEMAP_SCROLL_V1 = true

        if defined?(TilemapLoader) && defined?(SynchronizedTilemap) && defined?(Tilemap)
          class TilemapLoader
            def updateClass
              setClass(SynchronizedTilemap)
            end
          end
          warn("pokemon_iberia_native_tilemap_scroll_v1 installed")
        else
          # Certification must fail closed if this runtime cannot provide the
          # native class; the launcher classifies this exact line as an error.
          warn("pokemon_iberia_native_tilemap_scroll_v1 unavailable")
        end
      end
    end
    """

    private static let pokemonTitanNativeSnapshotPreload = """
    # Patch: pokemon_titan_native_snapshot_capture_v1
    # Target: Pokemon Titan certified profile only.
    # Reason: preserve mkxp-z's framebuffer capture before SpriteResizer and
    # PokemonSystem replace Graphics.snap_to_bitmap with rubyscreen.dll code.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_titan"
      unless defined?(POKEMON_TITAN_NATIVE_SNAPSHOT_CAPTURE_V1)
        POKEMON_TITAN_NATIVE_SNAPSHOT_CAPTURE_V1 = true

        if defined?(Graphics) && Graphics.respond_to?(:snap_to_bitmap)
          Graphics.instance_variable_set(
            :@__rpgmr_native_snap_to_bitmap,
            Graphics.method(:snap_to_bitmap)
          )

          module Graphics
            def self.__rpgmr_native_snap_to_bitmap(*args)
              native = instance_variable_get(:@__rpgmr_native_snap_to_bitmap)
              native.call(*args) if native
            end
          end
          warn("pokemon_titan_native_snapshot_capture_v1 armed")
        else
          warn("pokemon_titan_native_snapshot_capture_v1 unavailable")
        end
      end
    end
    """

    private static let pokemonTitanNativeSnapshotPostload = """
    # Patch: pokemon_titan_native_snapshot_restore_v1
    # Target: Pokemon Titan certified profile only.
    # Reason: Titan's Windows-only rubyscreen.dll implementation returns nil
    # on Apple platforms; PokemonField then clones that nil during a transition.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_titan"
      unless defined?(POKEMON_TITAN_NATIVE_SNAPSHOT_RESTORE_V1)
        POKEMON_TITAN_NATIVE_SNAPSHOT_RESTORE_V1 = true

        if defined?(Graphics) && Graphics.respond_to?(:__rpgmr_native_snap_to_bitmap)
          module Graphics
            class << self
              def snap_to_bitmap(*args)
                __rpgmr_native_snap_to_bitmap(*args)
              end

              def poke_snap_to_bitmap(*args)
                __rpgmr_native_snap_to_bitmap(*args)
              end

              def mkxp_snap_to_bitmap(*args)
                __rpgmr_native_snap_to_bitmap(*args)
              end
            end
          end
          warn("pokemon_titan_native_snapshot_restore_v1 installed")
        else
          warn("pokemon_titan_native_snapshot_restore_v1 unavailable")
        end
      end
    end
    """

    private static let pokemonUraniumNativeAudioBridgePreload = """
    # Patch: pokemon_uranium_native_audio_bridge_v1
    # Target: Pokemon Uranium 1.3.2 certified profile only.
    # Reason: the game boots through RGSS Linker.dll and RGSS FmodEx.dll,
    # which are PE32 x86 Windows binaries. Preserve mkxp-z's native Audio
    # methods and expose only the two exact initialization exports required by
    # Uranium; unknown DLLs and exports remain blocked by the normal wrapper.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_uranium"
      unless defined?(POKEMON_URANIUM_NATIVE_AUDIO_BRIDGE_V1)
        POKEMON_URANIUM_NATIVE_AUDIO_BRIDGE_V1 = true

        if defined?(Audio) && Audio.is_a?(Module)
          Audio.instance_eval do
            @__rpgmr_native_bgm_play = method(:bgm_play) if respond_to?(:bgm_play)
            @__rpgmr_native_bgm_fade = method(:bgm_fade) if respond_to?(:bgm_fade)
            @__rpgmr_native_bgm_stop = method(:bgm_stop) if respond_to?(:bgm_stop)
            @__rpgmr_native_bgm_position = method(:bgm_position) if respond_to?(:bgm_position)
            @__rpgmr_native_bgs_play = method(:bgs_play) if respond_to?(:bgs_play)
            @__rpgmr_native_bgs_fade = method(:bgs_fade) if respond_to?(:bgs_fade)
            @__rpgmr_native_bgs_stop = method(:bgs_stop) if respond_to?(:bgs_stop)
            @__rpgmr_native_me_play = method(:me_play) if respond_to?(:me_play)
            @__rpgmr_native_me_fade = method(:me_fade) if respond_to?(:me_fade)
            @__rpgmr_native_me_stop = method(:me_stop) if respond_to?(:me_stop)
            @__rpgmr_native_se_play = method(:se_play) if respond_to?(:se_play)
            @__rpgmr_native_se_stop = method(:se_stop) if respond_to?(:se_stop)
          end

          def Audio.__rpgmr_native_call(name, *args)
            callback = instance_variable_get(name)
            callback.call(*args) if callback
          end

          class PokemonUraniumFmodExHandle
            def initialize(kind)
              @kind = kind
            end

            def set_position(_position)
            end

            def get_position
              begin
                Audio.__rpgmr_native_call(:@__rpgmr_native_bgm_position) || 0
              rescue StandardError
                0
              end
            end

            def set_loop_points(*_arguments)
            end

            def stop
              case @kind
              when :bgm
                Audio.__rpgmr_native_call(:@__rpgmr_native_bgm_stop)
              when :bgs
                Audio.__rpgmr_native_call(:@__rpgmr_native_bgs_stop)
              when :me
                Audio.__rpgmr_native_call(:@__rpgmr_native_me_stop)
              when :se
                Audio.__rpgmr_native_call(:@__rpgmr_native_se_stop)
              end
            end
          end

          module FmodEx
            module_function

            def init(*_arguments)
              true
            end

            def bgm_play(filename, volume = 100, pitch = 100, position = 0)
              begin
                Audio.__rpgmr_native_call(
                  :@__rpgmr_native_bgm_play,
                  filename,
                  volume,
                  pitch,
                  position
                )
              rescue ArgumentError
                Audio.__rpgmr_native_call(
                  :@__rpgmr_native_bgm_play,
                  filename,
                  volume,
                  pitch
                )
              end
              PokemonUraniumFmodExHandle.new(:bgm)
            end

            def bgm_fade(milliseconds)
              Audio.__rpgmr_native_call(:@__rpgmr_native_bgm_fade, milliseconds)
            end

            def bgm_stop
              Audio.__rpgmr_native_call(:@__rpgmr_native_bgm_stop)
            end

            def bgs_play(filename, volume = 100, pitch = 100)
              Audio.__rpgmr_native_call(
                :@__rpgmr_native_bgs_play,
                filename,
                volume,
                pitch
              )
              PokemonUraniumFmodExHandle.new(:bgs)
            end

            def bgs_fade(milliseconds)
              Audio.__rpgmr_native_call(:@__rpgmr_native_bgs_fade, milliseconds)
            end

            def bgs_stop
              Audio.__rpgmr_native_call(:@__rpgmr_native_bgs_stop)
            end

            def me_play(filename, volume = 100, pitch = 100)
              Audio.__rpgmr_native_call(
                :@__rpgmr_native_me_play,
                filename,
                volume,
                pitch
              )
              PokemonUraniumFmodExHandle.new(:me)
            end

            def me_fade(milliseconds)
              Audio.__rpgmr_native_call(:@__rpgmr_native_me_fade, milliseconds)
            end

            def me_stop
              Audio.__rpgmr_native_call(:@__rpgmr_native_me_stop)
            end

            def se_play(filename, volume = 100, pitch = 100)
              Audio.__rpgmr_native_call(
                :@__rpgmr_native_se_play,
                filename,
                volume,
                pitch
              )
              PokemonUraniumFmodExHandle.new(:se)
            end

            def se_stop
              Audio.__rpgmr_native_call(:@__rpgmr_native_se_stop)
            end
          end

          if defined?(Win32API_Impl)
            module Win32API_Impl
              module RGSSLinker
                # Win32API's mapper deliberately preserves underscores in
                # export names. Uranium requests RGSSLinker_Initialize
                # verbatim, so the compatibility constant must do the same.
                class RGSSLinker_Initialize
                  def call(_arguments)
                    1
                  end
                end
              end

              module RGSSFmodEx
                # Uranium asks Win32API for Init_FmodEx. Keep the underscore:
                # the mapper preserves the native export name verbatim.
                class Init_FmodEx
                  def call(_arguments)
                    1
                  end
                end
              end
            end
          end

          warn("pokemon_uranium_native_audio_bridge_v1 installed")
        else
          warn("pokemon_uranium_native_audio_bridge_v1 unavailable")
        end
      end
    end
    """

    private static let pokemonUraniumNativeSnapshotPreload = """
    # Patch: pokemon_uranium_native_snapshot_capture_v1
    # Target: Pokemon Uranium 1.3.2 certified profile only.
    # Reason: preserve mkxp-z's framebuffer capture before Sprite Resizer and
    # PSystem replace Graphics.snap_to_bitmap with rubyscreen.dll code.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_uranium"
      unless defined?(POKEMON_URANIUM_NATIVE_SNAPSHOT_CAPTURE_V1)
        POKEMON_URANIUM_NATIVE_SNAPSHOT_CAPTURE_V1 = true

        if defined?(Graphics) && Graphics.respond_to?(:snap_to_bitmap)
          Graphics.instance_variable_set(
            :@__rpgmr_native_snap_to_bitmap,
            Graphics.method(:snap_to_bitmap)
          )

          module Graphics
            def self.__rpgmr_native_snap_to_bitmap(*args)
              native = instance_variable_get(:@__rpgmr_native_snap_to_bitmap)
              native.call(*args) if native
            end
          end
          warn("pokemon_uranium_native_snapshot_capture_v1 armed")
        else
          warn("pokemon_uranium_native_snapshot_capture_v1 unavailable")
        end
      end
    end
    """

    private static let pokemonUraniumNativeSnapshotPostload = """
    # Patch: pokemon_uranium_native_snapshot_restore_v1
    # Target: Pokemon Uranium 1.3.2 certified profile only.
    # Evidence: EliteBattle_EntryAnimations (SHA-256
    # edf9dac948f5a1dcd7e97dbaa905dc8ccb875975efc623095b8dce57ac307c77)
    # reads bitmap.height after Sprite Resizer's Windows-only capture.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_uranium"
      unless defined?(POKEMON_URANIUM_NATIVE_SNAPSHOT_RESTORE_V1)
        POKEMON_URANIUM_NATIVE_SNAPSHOT_RESTORE_V1 = true

        if defined?(Graphics) && Graphics.respond_to?(:__rpgmr_native_snap_to_bitmap)
          module Graphics
            class << self
              def snap_to_bitmap(*args)
                __rpgmr_native_snap_to_bitmap(*args)
              end

              def poke_snap_to_bitmap(*args)
                __rpgmr_native_snap_to_bitmap(*args)
              end

              def mkxp_snap_to_bitmap(*args)
                __rpgmr_native_snap_to_bitmap(*args)
              end
            end
          end
          warn("pokemon_uranium_native_snapshot_restore_v1 installed")
        else
          warn("pokemon_uranium_native_snapshot_restore_v1 unavailable")
        end
      end
    end
    """

    private static let pokemonRejuvenationNativeTTSPreload = """
    # Patch: pokemon_rejuvenation_native_tts_v1
    # Target: Pokemon Rejuvenation 14 certified profile only.
    # The game's macOS TTS probe executes `defaults` before the generic Apple
    # postload is installed. Keep the certified process offline and expose the
    # already embedded NSSpeechSynthesizer bridge before game scripts load.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_rejuvenation"
      unless defined?(POKEMON_REJUVENATION_NATIVE_TTS_V1)
        POKEMON_REJUVENATION_NATIVE_TTS_V1 = true

        if defined?(System) &&
           System.respond_to?(:speak) &&
           System.respond_to?(:stop_speaking)
          unless defined?(CommandTextToSpeech)
            class CommandTextToSpeech
            end
          end

          unless defined?(MacOSTextToSpeech)
            class MacOSTextToSpeech < CommandTextToSpeech
            end
          end

          module PokemonRejuvenationNativeTTSClassMethods
            def isSupported?
              true
            end
          end

          module PokemonRejuvenationNativeTTSInstanceMethods
            def initialize(*_args)
            end

            def speak(message, interrupt = false)
              System.speak(message.to_s, !!interrupt)
            end

            def clear
              System.stop_speaking
            end
          end

          (class << MacOSTextToSpeech; self; end).send(
            :prepend,
            PokemonRejuvenationNativeTTSClassMethods
          )
          MacOSTextToSpeech.send(
            :prepend,
            PokemonRejuvenationNativeTTSInstanceMethods
          )
          warn("pokemon_rejuvenation_native_tts_v1 installed")
        else
          warn("pokemon_rejuvenation_native_tts_v1 unavailable")
        end
      end
    end
    """

    private static let pokemonRejuvenationOfflineVersionPreload = """
    # Patch: pokemon_rejuvenation_offline_version_v1
    # Target: Pokemon Rejuvenation 14 certified profile only.
    # The game only needs Gem::Version, but its Windows RubyGems bootstrap
    # requires a platform-specific rbconfig. Provide the required comparison
    # surface in-process and mark RubyGems as already satisfied. This keeps the
    # certified runtime offline and never loads the vendored Windows rbconfig.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_rejuvenation"
      unless defined?(POKEMON_REJUVENATION_OFFLINE_VERSION_V1)
        POKEMON_REJUVENATION_OFFLINE_VERSION_V1 = true

        unless defined?(Gem::Version)
          module Gem
            class Version
              include Comparable

              VERSION_PATTERN = "[0-9]+(?:[.][0-9A-Za-z]+)*(?:-[0-9A-Za-z.-]+)?"
              ANCHORED_VERSION_PATTERN = /\\A#{VERSION_PATTERN}\\z/

              class << self
                def correct?(version)
                  !!(version.to_s.strip =~ ANCHORED_VERSION_PATTERN)
                end

                def create(input)
                  return input if input.kind_of?(self)
                  new(input)
                rescue ArgumentError
                  nil
                end
              end

              attr_reader :version

              def initialize(version)
                candidate = version.to_s.strip
                unless self.class.correct?(candidate)
                  raise ArgumentError, "Malformed version number string #{candidate}"
                end
                @version = candidate
              end

              def segments
                @segments ||= @version.tr("-", ".").scan(/[0-9]+|[A-Za-z]+/).map do |segment|
                  segment =~ /\\A[0-9]+\\z/ ? segment.to_i : segment.downcase
                end
              end

              def <=>(other)
                other = self.class.new(other) unless other.kind_of?(self.class)
                left = canonical_segments
                right = other.send(:canonical_segments)
                limit = [left.length, right.length].max
                index = 0
                while index < limit
                  left_segment = left[index] || 0
                  right_segment = right[index] || 0
                  comparison =
                    if left_segment.kind_of?(String) && right_segment.kind_of?(Integer)
                      -1
                    elsif left_segment.kind_of?(Integer) && right_segment.kind_of?(String)
                      1
                    else
                      left_segment <=> right_segment
                    end
                  return comparison unless comparison == 0
                  index += 1
                end
                0
              end

              def ==(other)
                (self <=> other) == 0
              rescue ArgumentError
                false
              end

              def eql?(other)
                other.kind_of?(self.class) && self == other
              end

              def hash
                canonical_segments.hash
              end

              def to_s
                @version
              end

              def inspect
                "#<#{self.class} #{@version.inspect}>"
              end

              protected

              def canonical_segments
                normalized = segments.dup
                normalized.pop while normalized.length > 1 && normalized[-1] == 0
                normalized
              end
            end
          end
        end

        if defined?(Gem::Version)
          unless $LOADED_FEATURES.any? { |feature| feature == "rubygems.rb" }
            $LOADED_FEATURES << "rubygems.rb"
          end
          warn("pokemon_rejuvenation_offline_version_v1 installed")
        else
          warn("pokemon_rejuvenation_offline_version_v1 unavailable")
        end
      end
    end
    """

    private static let essentialsGameUpdaterPostload = """
    # Patch: essentials_game_updater_v1
    # The "Pokemon Essentials Game Updater" plugin (Pokemon World Frontier)
    # defines validate_version at top level. When a newer version is out and
    # the player accepts it, it starts its Windows updater with IO.popen and
    # quits. This engine starts no programs, so IO.popen raised and the game
    # closed at its load screen. As the shared stub does for PokeUpdater: take
    # the plugin's own non-installing path (it shows its download link), and a
    # forced update that still reaches IO.popen leaves the game running.
    # Essentials 21 loads plugins after the postloads, so the wrapper goes in
    # when the plugin defines the method.
    module FGplayGameUpdater
      def self.wrap
        return unless defined?(GameVersion) && GameVersion.respond_to?(:poke_updater_config)
        return unless Object.private_method_defined?(:validate_version)
        return if Object.private_method_defined?(:__fgplay_validate_version)
        Object.class_eval do
          alias_method :__fgplay_validate_version, :validate_version
          private :__fgplay_validate_version

          def validate_version(url, from_update_button = false, update = true)
            __fgplay_validate_version(url, from_update_button, false)
          rescue IOError
            nil
          end
          private :validate_version
        end
        warn("essentials_game_updater_v1 installed")
      end
    end

    FGplayGameUpdater.wrap
    class Object
      class << self
        unless private_method_defined?(:__fgplay_game_updater_method_added)
          alias_method :__fgplay_game_updater_method_added, :method_added
          private :__fgplay_game_updater_method_added

          def method_added(name)
            __fgplay_game_updater_method_added(name)
            FGplayGameUpdater.wrap if name == :validate_version && self == Object
          end
          private :method_added
        end
      end
    end
    """

    private static let pokemonUraniumDisposedMouseGuardPostload = """
    # Patch: pokemon_uranium_disposed_mouse_guard_v2
    # Target: Pokemon Uranium 1.3.2 certified profile only.
    # Evidence: PScreen_Load disposes PokemonLoadPanel sprites during its fade
    # while Mouse Input still calls width/height through Game_Mouse#over?.
    # Uranium's disposed? state is not reliable at this point, so retain the
    # fast check and neutralize only the exact RGSS exception raised by width.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_uranium"
      unless defined?(POKEMON_URANIUM_DISPOSED_MOUSE_GUARD_V2)
        POKEMON_URANIUM_DISPOSED_MOUSE_GUARD_V2 = true

        module PokemonUraniumDisposedMouseGuard
          module_function

          def disposed?(object)
            object && object.respond_to?(:disposed?) && object.disposed?
          rescue Exception
            false
          end

          def disposed_error?(error)
            error.class.to_s == "RGSSError" &&
              error.message.to_s == "disposed pokemonLoadPanel"
          rescue Exception
            false
          end
        end

        if defined?(Game_Mouse)
          class Game_Mouse
            if method_defined?(:objectParams?) &&
               !method_defined?(:rpgmr_uranium_v2_original_objectParams?)
              alias rpgmr_uranium_v2_original_objectParams? objectParams?

              def objectParams?(object = nil)
                return [0, 0, 0, 0] if PokemonUraniumDisposedMouseGuard.disposed?(object)
                begin
                  rpgmr_uranium_v2_original_objectParams?(object)
                rescue Exception => error
                  raise error unless PokemonUraniumDisposedMouseGuard.disposed_error?(error)
                  [0, 0, 0, 0]
                end
              end
            end

            if method_defined?(:over?) &&
               !method_defined?(:rpgmr_uranium_v2_original_over?)
              alias rpgmr_uranium_v2_original_over? over?

              def over?(*args)
                return false if PokemonUraniumDisposedMouseGuard.disposed?(args[0])
                begin
                  rpgmr_uranium_v2_original_over?(*args)
                rescue Exception => error
                  raise error unless PokemonUraniumDisposedMouseGuard.disposed_error?(error)
                  false
                end
              end
            end
          end
          warn("pokemon_uranium_disposed_mouse_guard_v2 installed")
        else
          warn("pokemon_uranium_disposed_mouse_guard_v2 unavailable")
        end
      end
    end
    """

    private static let pokemonRealideaLegacyProcReturnPostload = """
    # Patch: realidea_legacy_proc_return_dispatch_v1
    # Target: certified Pokemon Realidea only.
    # Reason: its Ruby 1.8 scripts store top-level callbacks whose `return`
    # must act as a proc-local exit. Ruby 3 raises LocalJumpError after the
    # defining script evaluation has already completed.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_realidea"
      unless defined?(RPGMR_REALIDEA_LEGACY_PROC_RETURN_DISPATCH_V1)
        RPGMR_REALIDEA_LEGACY_PROC_RETURN_DISPATCH_V1 = true

        module RPGMRRealideaLegacyProcReturnDispatch
          @reported_sites = {}

          class << self
            def call(callback, *arguments)
              callback.call(*arguments)
            rescue LocalJumpError => error
              legacy_return = error.respond_to?(:reason) && error.reason == :return
              raise unless legacy_return && error.respond_to?(:exit_value)
              site = error.backtrace && error.backtrace.first
              unless @reported_sites[site]
                @reported_sites[site] = true
                warn("realidea_legacy_proc_return_recovered_v1 site=#{site}")
              end
              error.exit_value
            end
          end
        end

        if defined?(Event)
          class Event
            def trigger(*arguments)
              argument_list = arguments[1, arguments.length]
              for callback in @callbacks
                if callback.arity > 2 && arguments.length == callback.arity
                  RPGMRRealideaLegacyProcReturnDispatch.call(callback, *arguments)
                else
                  RPGMRRealideaLegacyProcReturnDispatch.call(
                    callback,
                    arguments[0],
                    argument_list
                  )
                end
              end
            end

            def trigger2(*arguments)
              for callback in @callbacks
                RPGMRRealideaLegacyProcReturnDispatch.call(callback, *arguments)
              end
            end
          end
        end

        if defined?(HandlerHash)
          class HandlerHash
            def trigger(symbol, *arguments)
              handler = self[symbol]
              return nil unless handler
              RPGMRRealideaLegacyProcReturnDispatch.call(
                handler,
                fromSymbol(symbol),
                *arguments
              )
            end
          end
        end

        if defined?(EncounterModifier)
          module EncounterModifier
            def self.trigger(encounter)
              for callback in @@procs
                encounter = RPGMRRealideaLegacyProcReturnDispatch.call(
                  callback,
                  encounter
                )
              end
              encounter
            end

            def self.triggerEncounterEnd
              for callback in @@procsEnd
                RPGMRRealideaLegacyProcReturnDispatch.call(callback)
              end
            end
          end
        end

        warn("realidea_legacy_proc_return_dispatch_v1 installed")
      end
    end
    """

    private static let pokemonRealideaNativeCompatPreload = """
    # Patch: pokemon_realidea_native_apple_compat_v1
    # Keep the game's own mkxp branch and capture native Audio before its
    # audio.dll compatibility script replaces the singleton methods.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_realidea"
      $MKXP = true
      unless defined?(POKEMON_REALIDEA_NATIVE_APPLE_PRELOAD_V1)
        POKEMON_REALIDEA_NATIVE_APPLE_PRELOAD_V1 = true
        unless Thread.respond_to?(:critical) && Thread.respond_to?(:critical=)
          class << Thread
            attr_accessor :critical
          end
          Thread.critical = false
        end
        if Thread.respond_to?(:critical) && Thread.respond_to?(:critical=)
          warn("pokemon_realidea_thread_critical_v1 installed")
        else
          warn("pokemon_realidea_thread_critical_v1 unavailable")
        end
        if defined?(Audio)
          mappings = [:bgm_play, :bgm_fade, :bgm_stop, :bgs_play, :bgs_fade,
                      :bgs_stop, :me_play, :me_fade, :me_stop, :se_play, :se_stop]
          mappings.each do |name|
            Audio.instance_variable_set("@__rpgmr_native_#{name}", Audio.method(name)) if Audio.respond_to?(name)
          end
        end
        if defined?(Graphics) && Graphics.respond_to?(:snap_to_bitmap)
          Graphics.instance_variable_set(:@__rpgmr_native_snap_to_bitmap, Graphics.method(:snap_to_bitmap))
          def Graphics.__rpgmr_native_snap_to_bitmap(*args)
            native = instance_variable_get(:@__rpgmr_native_snap_to_bitmap)
            native.call(*args) if native
          end
        end
        warn("pokemon_realidea_native_apple_compat_v1 armed")
      end
    end
    """

    private static let pokemonRealideaNativeCompatPostload = """
    # Restore only APIs replaced by Windows DLL wrappers. Gameplay code,
    # shadows, GIF handling and minigame rules remain owned by Realidea.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_realidea"
      unless defined?(POKEMON_REALIDEA_NATIVE_APPLE_POSTLOAD_V1)
        POKEMON_REALIDEA_NATIVE_APPLE_POSTLOAD_V1 = true
        if defined?(Audio)
          singleton = class << Audio; self; end
          [:bgm_play, :bgm_fade, :bgm_stop, :bgs_play, :bgs_fade, :bgs_stop,
           :me_play, :me_fade, :me_stop, :se_play, :se_stop].each do |name|
            native = Audio.instance_variable_get("@__rpgmr_native_#{name}")
            singleton.send(:define_method, name) { |*args| native.call(*args) } if native
          end
        end
        if defined?(Graphics) && Graphics.respond_to?(:__rpgmr_native_snap_to_bitmap)
          module Graphics
            class << self
              def snap_to_bitmap(*args); __rpgmr_native_snap_to_bitmap(*args); end
              def poke_snap_to_bitmap(*args); __rpgmr_native_snap_to_bitmap(*args); end
              def mkxp_snap_to_bitmap(*args); __rpgmr_native_snap_to_bitmap(*args); end
            end
          end
        end
        warn("pokemon_realidea_native_apple_compat_v1 installed")
      end
    end
    """

    private static let pokemonReminiscenciaNativeCompatPreload = """
    # Patch: pokemon_reminiscencia_native_apple_compat_v1
    # Reminiscencia v2.3 ships mkxp-z/Ruby 3.1 but still installs the legacy
    # Windows audio.dll surface. Select its mkxp path and capture Apple Audio
    # before the external Data/export scripts replace the singleton methods.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_reminiscencia"
      $MKXP = true
      unless defined?(POKEMON_REMINISCENCIA_NATIVE_APPLE_PRELOAD_V1)
        POKEMON_REMINISCENCIA_NATIVE_APPLE_PRELOAD_V1 = true
        if defined?(Audio)
          mappings = [:bgm_play, :bgm_fade, :bgm_stop, :bgs_play, :bgs_fade,
                      :bgs_stop, :me_play, :me_fade, :me_stop, :se_play, :se_stop]
          mappings.each do |name|
            Audio.instance_variable_set("@__rpgmr_native_#{name}", Audio.method(name)) if Audio.respond_to?(name)
          end
        end
        warn("pokemon_reminiscencia_native_apple_compat_v1 armed")
      end
    end
    """

    private static let pokemonReminiscenciaNativeCompatPostload = """
    # Restore only the Audio methods replaced by Reminiscencia's Windows DLL
    # wrapper. Game timing, maps, battles and custom systems remain untouched.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_reminiscencia"
      unless defined?(POKEMON_REMINISCENCIA_NATIVE_APPLE_POSTLOAD_V1)
        POKEMON_REMINISCENCIA_NATIVE_APPLE_POSTLOAD_V1 = true
        restored = false
        if defined?(Audio)
          singleton = class << Audio; self; end
          [:bgm_play, :bgm_fade, :bgm_stop, :bgs_play, :bgs_fade, :bgs_stop,
           :me_play, :me_fade, :me_stop, :se_play, :se_stop].each do |name|
            native = Audio.instance_variable_get("@__rpgmr_native_#{name}")
            if native
              singleton.send(:define_method, name) { |*args| native.call(*args) }
              restored = true
            end
          end
        end
        warn(
          restored ?
            "pokemon_reminiscencia_native_apple_compat_v1 installed" :
            "pokemon_reminiscencia_native_apple_compat_v1 unavailable"
        )
      end
    end
    """

    private static let pokemonTitanNativeTilemapPostload = """
    # Patch: pokemon_titan_native_tilemap_scroll_v1
    # Target: Pokemon Titan certified profile only.
    # Reason: the game's CustomTilemap repaints large Ruby bitmaps while the
    # camera scrolls, producing periodic frames above 33 ms. mkxp-z's native
    # synchronized XP tilemap scrolls without rebuilding the map bitmap on the
    # Ruby thread. Keep Ruby 1.8, Metal and the certified 40 FPS pacing intact.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_titan"
      unless defined?(POKEMON_TITAN_NATIVE_TILEMAP_SCROLL_V1)
        POKEMON_TITAN_NATIVE_TILEMAP_SCROLL_V1 = true

        if defined?(TilemapLoader) && defined?(SynchronizedTilemap) && defined?(Tilemap)
          class TilemapLoader
            def updateClass
              setClass(SynchronizedTilemap)
            end
          end
          warn("pokemon_titan_native_tilemap_scroll_v1 installed")
        else
          # Certification must fail closed if this runtime cannot provide the
          # native class; the launcher classifies this exact line as an error.
          warn("pokemon_titan_native_tilemap_scroll_v1 unavailable")
        end
      end
    end
    """

    private static let pokemonAfricanvsNativeTilemapPostload = """
    # Patch: pokemon_africanvs_native_tilemap_scroll_v1
    # Target: Pokemon Africanvs certified profile only.
    # Reason: Africanvs ships CustomTilemap/TilemapLoader together with
    # 256x25000 tilesets. The synchronized native XP tilemap consumes mkxp-z
    # mega surfaces directly and avoids rebuilding the visible map in Ruby.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_africanvs"
      unless defined?(POKEMON_AFRICANVS_NATIVE_TILEMAP_SCROLL_V1)
        POKEMON_AFRICANVS_NATIVE_TILEMAP_SCROLL_V1 = true

        if defined?(TilemapLoader) && defined?(SynchronizedTilemap) && defined?(Tilemap)
          class TilemapLoader
            def updateClass
              setClass(SynchronizedTilemap)
            end
          end
          warn("pokemon_africanvs_native_tilemap_scroll_v1 installed")
        else
          warn("pokemon_africanvs_native_tilemap_scroll_v1 unavailable")
        end
      end
    end
    """

    private static let pokemonSynchronizedStaticAutotileSyncPostload = """
    # Patch: pokemon_synchronized_static_autotile_sync_v2
    # Targets: Pokemon Z, Iberia, Titan, Opalo and Africanvs native tilemap profiles.
    # Reason: the shared Essentials SynchronizedTilemap proxy only forwarded an
    # autotile when it had more than one animation frame. Static 96x128 assets
    # such as sendero.png and hierba.png therefore remained nil in the native
    # Tilemap and exposed the black clear color. Forward every changed frame,
    # including frame zero of a single-frame autotile.
    pokemon_synchronized_static_autotile_profiles = [
      "pokemon_z_standalone_parity",
      "pokemon_iberia",
      "pokemon_titan",
      "pokemon_opalo",
      "pokemon_africanvs"
    ]
    if pokemon_synchronized_static_autotile_profiles.include?(ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s)
      unless defined?(POKEMON_SYNCHRONIZED_STATIC_AUTOTILE_SYNC_V2)
        POKEMON_SYNCHRONIZED_STATIC_AUTOTILE_SYNC_V2 = true

        if defined?(SynchronizedTilemapAutotilesInternal)
          class SynchronizedTilemapAutotilesInternal
            def sync
              for i in 0...7
                candidates = @atframes[i]
                next unless candidates && !candidates.empty?
                frame = (Graphics.frame_count / 15) % candidates.length
                candidate = candidates[frame]
                next unless candidate
                if @atframe[i] != frame || !@oldat[i].equal?(candidate)
                  @oldat[i] = candidate
                  @atframe[i] = frame
                end
              end
            end
          end
          warn("pokemon_synchronized_static_autotile_sync_v2 installed")
        else
          warn("pokemon_synchronized_static_autotile_sync_v2 unavailable")
        end
      end
    end
    """

    fileprivate static func materializeScripts(
        into directory: URL,
        rootURL: URL,
        profile: CompatibilityProfile,
        engine: EngineKind,
        runnerVariant: MKXPRunnerVariant,
        certifiedRuntimeProfile: CertifiedXPGameProfile? = nil,
        objectsHaveID: Bool = true,
        certificationStrict: Bool = false,
        gameplayHarness: Bool = false
    ) throws -> MaterializedRGSSScripts {
        var launcherBasePreloadScriptURLs: [URL] = []
        var launcherBasePostloadScriptURLs: [URL] = []
        var compatibilityPreloadScriptURLs: [URL] = []
        var compatibilityPostloadScriptURLs: [URL] = []

        let analysis = PokemonEssentialsCompatibilityAnalysis.resolve(
            rootURL: rootURL,
            engine: engine,
            profile: profile
        )
        let scriptPackCapabilities = analysis.capabilities
        let scriptPackProfile = analysis.scriptPackProfile
        let shouldApplyReferenceParityStack = scriptPackProfile == .referenceParityPack
        // Africanvs ships the legacy Win32-key controls together with a custom
        // Turbo module, which makes the generic analyser label the pack as
        // `customPatchedPack`. Its certified profile still needs the legacy
        // input adapter on macOS; the game's Turbo module remains authoritative
        // for pacing and is deliberately left untouched.
        let shouldApplyCustomLegacyAdapters =
            scriptPackProfile == .customLegacyControlsPack ||
            certifiedRuntimeProfile == .pokemonAfricanvs
        let shouldInstallCertifiedLegacyWalkRun =
            certifiedRuntimeProfile == .pokemonIberia ||
            certifiedRuntimeProfile == .pokemonTitan ||
            certifiedRuntimeProfile == .pokemonOpalo ||
            certifiedRuntimeProfile == .pokemonAfricanvs
        let shouldInstallRawInputBridge =
            shouldApplyReferenceParityStack ||
            shouldApplyCustomLegacyAdapters
        let shouldUsePokemonIberiaNativeTilemap = certifiedRuntimeProfile == .pokemonIberia
        let shouldUsePokemonTitanNativeTilemap = certifiedRuntimeProfile == .pokemonTitan
        let shouldUsePokemonOpaloNativeTilemap = certifiedRuntimeProfile == .pokemonOpalo
        let shouldUsePokemonAfricanvsNativeTilemap = certifiedRuntimeProfile == .pokemonAfricanvs
        let shouldUseCertifiedNativeTilemap =
            shouldUsePokemonIberiaNativeTilemap ||
            shouldUsePokemonTitanNativeTilemap ||
            shouldUsePokemonOpaloNativeTilemap ||
            shouldUsePokemonAfricanvsNativeTilemap
        let shouldInstallMapOptimizer =
            profile.mapOptimizer && certifiedRuntimeProfile != .pokemonTitan
        let shouldInstallInoriTilemapFix =
            !shouldUseCertifiedNativeTilemap &&
            (profile.inoriTilemapFix ||
             scriptPackCapabilities.contains(.inoriTilemapMegaSurfaceFixNeeded))
        let shouldUsePokemonZStandaloneParity = certifiedRuntimeProfile == .pokemonZ

        if engine.runtimeKind == .rgss {
            launcherBasePreloadScriptURLs.append(try copyVendoredPreload(named: "ruby_classic_wrap.rb", to: directory))
            launcherBasePreloadScriptURLs.append(try copyVendoredPreload(named: "mkxp_wrap.rb", to: directory))
            launcherBasePreloadScriptURLs.append(try copyVendoredPreload(named: "win32_wrap.rb", to: directory))
            // Network layer shared with the iOS engine (HTTP, TCPSocket), then
            // the require fallbacks and process rules that go with it.
            launcherBasePreloadScriptURLs.append(try copyVendoredPreload(named: "http_compat.rb", to: directory))
            launcherBasePreloadScriptURLs.append(try copyVendoredPreload(named: "fgplay_network_compat.rb", to: directory))
            // Reborn-style loose-script loaders take their $joiplay path here.
            launcherBasePreloadScriptURLs.append(try copyVendoredPreload(named: "portable_script_loader.rb", to: directory))
            if !shouldUsePokemonZStandaloneParity {
                // Saves named in the game's own folder go to its save folder. Pokemon Z has
                // its own guard for that below.
                launcherBasePreloadScriptURLs.append(try copyVendoredPreload(named: "save_folder.rb", to: directory))
            }
            if shouldUsePokemonZStandaloneParity {
                launcherBasePreloadScriptURLs.append(
                    try write(
                        script: pokemonZStandaloneRuntimeShims,
                        named: "pokemon_z_runtime_shims.rb",
                        to: directory
                    )
                )
            }
        }

        if certifiedRuntimeProfile == .pokemonTitan {
            compatibilityPreloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonTitanNativeSnapshotPreload,
                    named: "pokemon_titan_native_snapshot_preload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonRejuvenation {
            compatibilityPreloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonRejuvenationOfflineVersionPreload,
                    named: "pokemon_rejuvenation_offline_version_preload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
            compatibilityPreloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonRejuvenationNativeTTSPreload,
                    named: "pokemon_rejuvenation_native_tts_preload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonUranium {
            compatibilityPreloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonUraniumNativeAudioBridgePreload,
                    named: "pokemon_uranium_native_audio_bridge_preload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
            compatibilityPreloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonUraniumNativeSnapshotPreload,
                    named: "pokemon_uranium_native_snapshot_preload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonRealidea {
            compatibilityPreloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonRealideaNativeCompatPreload,
                    named: "pokemon_realidea_native_compat_preload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonReminiscencia {
            compatibilityPreloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonReminiscenciaNativeCompatPreload,
                    named: "pokemon_reminiscencia_native_compat_preload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }

        if shouldUsePokemonZStandaloneParity {
            // Keep Pokemon Z byte-path close to the standalone macOS port: the
            // classic mkxp wrappers, the Pokemon Z runtime shim, and the game's
            // own preload.rb. Do not add generic Ruby warning/input/profiling
            // layers to the hot path.
        } else if runnerVariant == .ruby18 {
            launcherBasePreloadScriptURLs.append(try writeValidatedRubyScript(script: ruby18CoreCompat, named: "ruby18corecompat.rb", to: directory, runnerVariant: runnerVariant))
            launcherBasePreloadScriptURLs.append(try writeValidatedRubyScript(script: ruby18WarningFilter, named: "ruby18warningfilter.rb", to: directory, runnerVariant: runnerVariant))
            launcherBasePreloadScriptURLs.append(try write(script: ruby18MacOSEnvCompat, named: "ruby18macosenvcompat.rb", to: directory))
            launcherBasePreloadScriptURLs.append(try write(script: ruby18EncodingCompat, named: "ruby18encodingcompat.rb", to: directory))
        } else if runnerVariant == .ruby19 || runnerVariant == .ruby30 {
            let coreCompatFilename = runnerVariant == .ruby19 ? "ruby19corecompat.rb" : "ruby30corecompat.rb"
            let warningFilterFilename = runnerVariant == .ruby19 ? "ruby19warningfilter.rb" : "ruby30warningfilter.rb"
            launcherBasePreloadScriptURLs.append(try writeValidatedRubyScript(script: ruby30CoreCompat(objectsHaveID: objectsHaveID), named: coreCompatFilename, to: directory, runnerVariant: runnerVariant))
            launcherBasePreloadScriptURLs.append(try writeValidatedRubyScript(script: ruby30WarningFilter, named: warningFilterFilename, to: directory, runnerVariant: runnerVariant))
        }
        if engine.runtimeKind == .rgss && !shouldUsePokemonZStandaloneParity {
            launcherBasePostloadScriptURLs.append(try write(script: ruby18TextInputCompatPostload, named: "ruby18textinputcompat_postload.rb", to: directory))
        }
        if engine.runtimeKind == .rgss && !shouldUsePokemonZStandaloneParity {
            // Offline answers for GameJolt, downloaders and similar modules of
            // Essentials games (shared with iOS; inert without PokemonSystem).
            launcherBasePostloadScriptURLs.append(try copyVendoredPreload(named: "pokemon_online_stubs.rb", to: directory))
            launcherBasePostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: essentialsGameUpdaterPostload,
                    named: "essentials_game_updater_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if shouldUsePokemonZStandaloneParity {
            launcherBasePostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonZLegacyProcReturnPostload,
                    named: "pokemon_z_legacy_proc_return_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
            launcherBasePostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonZNativeTilemapPostload,
                    named: "pokemon_z_native_tilemap_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if !shouldUsePokemonZStandaloneParity {
            launcherBasePostloadScriptURLs.append(try write(script: startupMilestonesPostload, named: "startupmilestones_postload.rb", to: directory))
        }
        if engine.runtimeKind == .rgss, gameplayHarness {
            launcherBasePostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: gameplayHarnessMenuGuardPostload,
                    named: "gameplay_harness_menu_guard_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
            launcherBasePostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: gameplayHarnessAudioProbePostload,
                    named: "gameplay_harness_audio_probe_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if engine.runtimeKind == .rgss, certificationStrict || gameplayHarness {
            launcherBasePostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: certificationSceneProbePostload,
                    named: "certification_scene_probe_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if !shouldUsePokemonZStandaloneParity,
           profile.pokemonEssentialsFixes || profile.pokemonEssentialsParityOverlay {
            compatibilityPreloadScriptURLs.append(try write(script: essentialsControlConfigPreload, named: "essentials_control_config_preload.rb", to: directory))
            compatibilityPreloadScriptURLs.append(try write(script: essentialsHTTPJSONCompatPreload, named: "essentials_http_json_compat.rb", to: directory))
        }
        if !shouldUsePokemonZStandaloneParity, profile.pokemonEssentialsFixes {
            compatibilityPreloadScriptURLs.append(try write(script: pokefix, named: "pokefix.rb", to: directory))
        }
        if !shouldUsePokemonZStandaloneParity, profile.effectivePokemonInputOverride, shouldInstallRawInputBridge {
            compatibilityPreloadScriptURLs.append(try write(script: pokeinput, named: "pokeinput.rb", to: directory))
        }
        if !shouldUsePokemonZStandaloneParity, profile.disableAutoTiles {
            compatibilityPreloadScriptURLs.append(try write(script: disableAutotiles, named: "disableautotiles.rb", to: directory))
        }
        if !shouldUsePokemonZStandaloneParity, shouldInstallInoriTilemapFix {
            compatibilityPreloadScriptURLs.append(try write(script: inoriTilemapFix, named: "inoritilemapfix.rb", to: directory))
        }
        if !shouldUsePokemonZStandaloneParity, shouldInstallMapOptimizer {
            compatibilityPreloadScriptURLs.append(try write(script: mapOptimizer, named: "mapoptimizer.rb", to: directory))
        }
        if engine.runtimeKind == .rgss && !shouldUsePokemonZStandaloneParity {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: unicodeBitmapFallbackPostload,
                    named: "unicode_bitmap_fallback_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if !shouldUsePokemonZStandaloneParity, shouldInstallInoriTilemapFix {
            compatibilityPostloadScriptURLs.append(try write(script: inoriTilemapFixPostload, named: "inoritilemapfix_postload.rb", to: directory))
        }
        if certifiedRuntimeProfile == .pokemonIberia {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonIberiaInitialOutdoorTilesetPrewarmPostload,
                    named: "pokemon_iberia_initial_tileset_prewarm_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if !shouldUsePokemonZStandaloneParity, shouldApplyReferenceParityStack {
            compatibilityPostloadScriptURLs.append(try write(script: essentialsControlsPostload, named: "essentials_legacy_input_postload.rb", to: directory))
            compatibilityPostloadScriptURLs.append(try write(script: essentialsWalkRunPostload, named: "essentials_walk_run_postload.rb", to: directory))
            compatibilityPostloadScriptURLs.append(try write(script: essentialsSceneMapPostload, named: "essentials_scene_map_postload.rb", to: directory))
            compatibilityPostloadScriptURLs.append(try write(script: essentialsTurboPostload, named: "essentials_turbo_postload.rb", to: directory))
        } else if !shouldUsePokemonZStandaloneParity, shouldApplyCustomLegacyAdapters {
            compatibilityPostloadScriptURLs.append(try write(script: customLegacyControlsPostload, named: "custom_legacy_input_postload.rb", to: directory))
        }
        if shouldInstallCertifiedLegacyWalkRun {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: certifiedLegacyWalkRunPostload,
                    named: "certified_legacy_walk_run_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if certifiedRuntimeProfile != nil && !shouldUsePokemonZStandaloneParity {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: compatGameplayPerformancePostload,
                    named: "compat_gameplay_performance_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if shouldUsePokemonOpaloNativeTilemap {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonOpaloNativeTilemapPostload,
                    named: "pokemon_opalo_native_tilemap_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if shouldUsePokemonIberiaNativeTilemap {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonIberiaNativeTilemapPostload,
                    named: "pokemon_iberia_native_tilemap_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if shouldUsePokemonTitanNativeTilemap {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonTitanNativeSnapshotPostload,
                    named: "pokemon_titan_native_snapshot_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonTitanNativeTilemapPostload,
                    named: "pokemon_titan_native_tilemap_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonUranium {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonUraniumNativeSnapshotPostload,
                    named: "pokemon_uranium_native_snapshot_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonUraniumDisposedMouseGuardPostload,
                    named: "pokemon_uranium_disposed_mouse_guard_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonRealidea {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonRealideaLegacyProcReturnPostload,
                    named: "pokemon_realidea_legacy_proc_return_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonRealideaNativeCompatPostload,
                    named: "pokemon_realidea_native_compat_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonReminiscencia {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonReminiscenciaNativeCompatPostload,
                    named: "pokemon_reminiscencia_native_compat_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if shouldUsePokemonAfricanvsNativeTilemap {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonAfricanvsNativeTilemapPostload,
                    named: "pokemon_africanvs_native_tilemap_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if shouldUsePokemonZStandaloneParity {
            launcherBasePostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonSynchronizedStaticAutotileSyncPostload,
                    named: "pokemon_synchronized_static_autotile_sync_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        } else if shouldUseCertifiedNativeTilemap {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonSynchronizedStaticAutotileSyncPostload,
                    named: "pokemon_synchronized_static_autotile_sync_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        if certifiedRuntimeProfile == .pokemonAnil {
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonAnilNetworkOfflinePostload,
                    named: "pokemon_anil_network_offline_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
            compatibilityPostloadScriptURLs.append(
                try writeValidatedRubyScript(
                    script: pokemonAnilDashPacingPostload,
                    named: "pokemon_anil_dash_pacing_postload.rb",
                    to: directory,
                    runnerVariant: runnerVariant
                )
            )
        }
        return MaterializedRGSSScripts(
            launcherBasePreloadScriptURLs: launcherBasePreloadScriptURLs,
            launcherBasePostloadScriptURLs: launcherBasePostloadScriptURLs,
            compatibilityPreloadScriptURLs: compatibilityPreloadScriptURLs,
            compatibilityPostloadScriptURLs: compatibilityPostloadScriptURLs,
            essentialsScriptPackCapabilities: scriptPackCapabilities,
            essentialsScriptPackProfile: scriptPackProfile,
            supportedWindowsGamePluginFamilies: analysis.supportedWindowsGamePluginFamilies
        )
    }

    private static func write(script: String, named filename: String, to directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(filename)
        try script.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func writeValidatedRubyScript(
        script: String,
        named filename: String,
        to directory: URL,
        runnerVariant: MKXPRunnerVariant
    ) throws -> URL {
        try validateRubyScriptSyntax(
            script: script,
            named: filename,
            validatorURL: rubySyntaxValidatorExecutableURL(for: runnerVariant)
        )
        return try write(script: script, named: filename, to: directory)
    }

    /// Checks a generated script with `ruby -wc` when this Mac has a Ruby to
    /// run it. Without one (`validatorURL` nil, or a Ruby that cannot start) the
    /// check is skipped: the test suite already parses these scripts with the
    /// helpers' own Ruby versions, and a launch must not depend on a system Ruby.
    static func validateRubyScriptSyntax(
        script: String,
        named filename: String,
        validatorURL: URL?
    ) throws {
#if os(macOS)
        guard let validatorURL else { return }
        let fm = FileManager.default
        let validationDirectory = fm.temporaryDirectory
            .appendingPathComponent("rgss-ruby-validate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: validationDirectory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: validationDirectory) }

        let validationURL = validationDirectory.appendingPathComponent(filename, isDirectory: false)
        try script.write(to: validationURL, atomically: true, encoding: .utf8)

        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = validatorURL
        process.arguments = ["-wc", validationURL.path(percentEncoded: false)]
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        do {
            try process.run()
        } catch {
            return
        }
        // Read to EOF before waiting: many warnings can fill the pipe, and ruby
        // would then block on the write while this thread waited for it to exit.
        let outputData = (try? outputPipe.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        let output = String(decoding: outputData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "PokemonCompatibilityScriptLibrary",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey: "El script Ruby generado \(filename) no es válido: \(output.isEmpty ? "ruby -wc devolvió error" : output)"
                ]
            )
        }
#else
        _ = script
        _ = filename
        _ = validatorURL
#endif
    }

    /// The Ruby used to check generated scripts, or nil when this Mac has none.
    /// The App Store build starts no program that does not come inside it.
    private static func rubySyntaxValidatorExecutableURL(for runnerVariant: MKXPRunnerVariant) -> URL? {
#if os(macOS)
        guard !AppSandbox.isActive else { return nil }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let runnerFolderName: String
        switch runnerVariant {
        case .ruby18:
            runnerFolderName = "ruby18"
        case .ruby19:
            runnerFolderName = "ruby19"
        case .ruby30:
            runnerFolderName = "ruby30"
        }

        let bundledRuby = home
            .appendingPathComponent("Library/Caches/RPGMakerRunner/mkxp-z", isDirectory: true)
            .appendingPathComponent(runnerFolderName, isDirectory: true)
            .appendingPathComponent("workspace/macos/Dependencies/build-macosx-arm64/bin/ruby", isDirectory: false)
        if fm.isExecutableFile(atPath: bundledRuby.path(percentEncoded: false)) {
            return bundledRuby
        }
        let systemRuby = URL(fileURLWithPath: "/usr/bin/ruby")
        if fm.isExecutableFile(atPath: systemRuby.path(percentEncoded: false)) {
            return systemRuby
        }
#endif
        return nil
    }

    private static func copyVendoredPreload(named filename: String, to directory: URL) throws -> URL {
        let sourceURL = try vendoredPreloadURL(named: filename)
        let destinationURL = directory.appendingPathComponent(filename, isDirectory: false)
        if FileManager.default.fileExists(atPath: destinationURL.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        // Avoid FileManager.copyItem using APFS clonefile for these tiny scripts.
        let scriptData = try Data(contentsOf: sourceURL)
        try scriptData.write(to: destinationURL, options: .atomic)
        return destinationURL
    }

    private static func vendoredPreloadURL(named filename: String) throws -> URL {
        for directory in bundledPreloadDirectories {
            let url = directory.appendingPathComponent(filename, isDirectory: false)
            if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                return url
            }
        }

        for directory in vendoredPreloadDirectories {
            let sourceURL = directory.appendingPathComponent(filename, isDirectory: false)
            if FileManager.default.fileExists(atPath: sourceURL.path(percentEncoded: false)) {
                return sourceURL
            }
        }
        throw NSError(
            domain: "PokemonCompatibilityScriptLibrary",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "No se ha encontrado el preload vendorizado \(filename)."]
        )
    }

    private static var bundledPreloadDirectories: [URL] {
        var directories: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            directories.append(resourceURL.appendingPathComponent("MKXPPreloads", isDirectory: true))
        }
        if let resourceURL = Bundle(for: RGSSRuntimeBundleToken.self).resourceURL {
            directories.append(resourceURL.appendingPathComponent("MKXPPreloads", isDirectory: true))
        }
        return directories
    }

    /// rbconfig.rb for the engine's Ruby 3.1, the iOS app's own
    /// (IOSResources/Ruby/3.1.0), copied by Scripts/package_mkxp_helpers.sh.
    static var sharedRubyConfigurationDirectory: URL? {
        var directories: [URL] = []
        for bundle in [Bundle.main, Bundle(for: RGSSRuntimeBundleToken.self)] {
            if let resourceURL = bundle.resourceURL {
                directories.append(resourceURL.appendingPathComponent("MKXPRuby/3.1.0", isDirectory: true))
            }
        }
        directories.append(
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("IOSResources/Ruby/3.1.0", isDirectory: true)
        )
        return directories.first {
            FileManager.default.fileExists(
                atPath: $0.appendingPathComponent("rbconfig.rb", isDirectory: false).path(percentEncoded: false)
            )
        }
    }

    /// The desktop engine's own preloads, then the scripts shared with the iOS
    /// engine (see Scripts/package_mkxp_helpers.sh).
    private static let vendoredPreloadDirectories: [URL] = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return [
            "ThirdParty/mkxp-z/scripts/preload",
            "ThirdParty/mkxp-z-apple-mobile/scripts/preload",
            "ThirdParty/mkxp-z-apple-mobile/scripts/postload"
        ].map { root.appendingPathComponent($0, isDirectory: true) }
    }()

    private static let essentialsControlConfigPreload = """
    unless defined?(CODEX_ESSENTIALS_CONTROL_CONFIG_PRELOAD)
      CODEX_ESSENTIALS_CONTROL_CONFIG_PRELOAD = true

      unless defined?(ControlConfig)
        class ControlConfig
          attr_reader :controlAction
          attr_accessor :keyCode

          def initialize(controlAction = nil, defaultKey = 0)
            @controlAction = controlAction
            @keyCode = self.class.codex_key_code_for(defaultKey)
          end

          def self.codex_key_code_for(value)
            return value.to_i if value.is_a?(Numeric)
            if defined?(Keys) && Keys.respond_to?(:getKeyCode)
              return Keys.getKeyCode(value)
            end
            value.to_i
          rescue StandardError
            0
          end

          def keyName
            if defined?(Keys) && Keys.respond_to?(:getKeyName)
              return Keys.getKeyName(@keyCode)
            end
            @keyCode.to_i == 0 ? "" : @keyCode.to_i.to_s
          rescue StandardError
            @keyCode.to_i.to_s
          end
        end
      end

      if ENV["MKXPZ_RGSS_TELEMETRY"] == "1"
        line = "RGSS Ruby telemetry: control_config_compat_loaded"
        if defined?(System) && System.respond_to?(:telemetry)
          System.telemetry(line)
        elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
          MKXP.telemetry(line)
        elsif defined?(MKXP) && MKXP.respond_to?(:puts)
          MKXP.puts(line)
        elsif defined?(System) && System.respond_to?(:puts)
          System.puts(line)
        else
          Kernel.puts(line)
        end
      end
    end
    """

    private static let essentialsHTTPJSONCompatPreload = """
    unless defined?(CODEX_ESSENTIALS_HTTP_JSON_COMPAT)
      CODEX_ESSENTIALS_HTTP_JSON_COMPAT = true

      begin
        require "json" unless defined?(::JSON)
      rescue Exception
      end

      module HTTPLite
        module JSON
          unless const_defined?("ParserError")
            if defined?(::JSON) && ::JSON.const_defined?("ParserError")
              ParserError = ::JSON::ParserError
            else
              ParserError = StandardError
            end
          end

          def self.parse(source, *args)
            if defined?(::JSON) && ::JSON.respond_to?(:parse)
              return ::JSON.parse(source, *args)
            end
            raise ParserError, "JSON parser unavailable"
          rescue Exception => error
            if defined?(::JSON) && ::JSON.const_defined?("ParserError") && error.is_a?(::JSON::ParserError)
              raise error
            end
            raise ParserError, error.message
          end

          def self.load(source, *args)
            parse(source, *args)
          end
        end
      end

      if ENV["MKXPZ_RGSS_TELEMETRY"] == "1"
        line = "RGSS Ruby telemetry: httplite_json_compat_loaded"
        if defined?(System) && System.respond_to?(:telemetry)
          System.telemetry(line)
        elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
          MKXP.telemetry(line)
        elsif defined?(MKXP) && MKXP.respond_to?(:puts)
          MKXP.puts(line)
        elsif defined?(System) && System.respond_to?(:puts)
          System.puts(line)
        else
          Kernel.puts(line)
        end
      end
    end
    """

    private static let pokeinput = """
# FGplay raw key bridge.
# The Win32 keyboard calls emulated by win32_wrap.rb (GetAsyncKeyState,
# GetKeyState, GetKeyboardState) read the engine's native key snapshot, which
# only changes inside the native Input.update. Essentials games that poll the
# keyboard through Win32API never call it, so this file keeps the snapshot
# fresh (at most once per frame) and answers "is this virtual key down?".
# Interface kept for other FGplay scripts: common_keystate(vk),
# Input.codex_parity_raw_key_states and
# Input.codex_parity_raw_key_pressed?(vk, states = nil).
unless defined?(::FGplayRawKeyBridge)
  module FGplayRawKeyBridge
    @fgplay_update_at_load = nil
    @fgplay_states_at_load = nil
    @fgplay_refreshing = false
    @fgplay_refreshed_on = nil
    @fgplay_refresh_serial = 0
    @fgplay_kept_frame = nil
    @fgplay_kept_serial = nil
    @fgplay_kept_states = nil
    @fgplay_last_seen = {}
    @fgplay_twin_keys = {}

    # Virtual keys that stand for either of two (or three) physical keys.
    [
      [0x0D, "RETURN RETURN2 KP_ENTER"],
      [0x08, "BACKSPACE DELETE"],
      [0x10, "LSHIFT RSHIFT"],
      [0x11, "LCTRL RCTRL"],
      [0x12, "LALT RALT"]
    ].each do |fgplay_vk, fgplay_names|
      @fgplay_twin_keys[fgplay_vk] = fgplay_names.split(" ").map { |fgplay_name| fgplay_name.to_sym }
    end

    class << self
      # Remember the Input functions in force now, normally the native ones.
      def fgplay_remember_input
        return nil unless defined?(::Input) && ::Input.is_a?(Module)
        if ::Input.respond_to?(:update, true)
          @fgplay_update_at_load = ::Input.method(:update)
        end
        if ::Input.respond_to?(:raw_key_states, true)
          @fgplay_states_at_load = ::Input.method(:raw_key_states)
        end
        nil
      rescue StandardError
        nil
      end

      def fgplay_frame_number
        return nil unless defined?(::Graphics) && ::Graphics.respond_to?(:frame_count)
        ::Graphics.frame_count
      rescue StandardError
        nil
      end

      # Run the remembered Input.update once per frame, never re-entrantly.
      def fgplay_renew_snapshot
        updater = @fgplay_update_at_load
        return nil if updater.nil? || @fgplay_refreshing
        frame = fgplay_frame_number
        return nil if !frame.nil? && frame == @fgplay_refreshed_on
        @fgplay_refreshing = true
        begin
          updater.call
          @fgplay_refreshed_on = frame
          @fgplay_refresh_serial += 1
        rescue StandardError
          @fgplay_refreshed_on = nil
        ensure
          @fgplay_refreshing = false
        end
        nil
      end

      def fgplay_snapshot
        reader = @fgplay_states_at_load
        unless reader.nil?
          found = reader.call
          return found unless found.nil?
        end
        if defined?(::MKXP) && ::MKXP.respond_to?(:raw_key_states)
          return ::MKXP.raw_key_states
        end
        nil
      rescue StandardError
        nil
      end

      # The snapshot after the refresh. Within one frame, and until the next
      # refresh, the object read first is handed out again.
      def fgplay_fresh_snapshot
        fgplay_renew_snapshot
        frame = fgplay_frame_number
        if !frame.nil? && frame == @fgplay_kept_frame && @fgplay_kept_serial == @fgplay_refresh_serial &&
           !@fgplay_kept_states.nil?
          return @fgplay_kept_states
        end
        states = fgplay_snapshot
        @fgplay_kept_frame = frame
        @fgplay_kept_serial = @fgplay_refresh_serial
        @fgplay_kept_states = states
        states
      end

      def fgplay_key_number(vk)
        vk.to_i
      rescue StandardError
        0
      end

      def fgplay_text_entry_blocks?(code)
        return false unless defined?(::RunnerRuby18TextInputCompat)
        helper = ::RunnerRuby18TextInputCompat
        return false unless helper.respond_to?(:suppress_raw_key?)
        helper.suppress_raw_key?(code) ? true : false
      rescue StandardError
        false
      end

      def fgplay_cell_down?(states, symbol)
        scan = ::Scancodes::SDL[symbol]
        return false if scan.nil? || scan == 0
        cell = states[scan]
        case cell
        when true then true
        when false, nil then false
        else cell.to_i != 0
        end
      rescue StandardError
        false
      end

      # Windows key name -> SDL symbol, checking WIN2SDL by key, not value.
      def fgplay_symbol_for(code)
        tables = ::Scancodes
        return nil unless tables.const_defined?(:WIN32INV)
        name = tables::WIN32INV[code]
        return nil if name.nil?
        return name if tables::SDL.key?(name)
        return nil unless tables.const_defined?(:WIN2SDL)
        renames = tables::WIN2SDL
        renames.key?(name) ? renames[name] : nil
      rescue StandardError
        nil
      end

      # The SDL symbol found down for this virtual key, or nil.
      def fgplay_down_symbol(code, states)
        return nil if states.nil? || states == false
        return nil unless defined?(::Scancodes)
        return nil if code == 0x01 || code == 0x02 || code == 0x04
        twins = @fgplay_twin_keys[code]
        unless twins.nil?
          twins.each do |symbol|
            return symbol if fgplay_cell_down?(states, symbol)
          end
        end
        symbol = fgplay_symbol_for(code)
        return nil if symbol.nil?
        fgplay_cell_down?(states, symbol) ? symbol : nil
      end

      def fgplay_key_telemetry?
        ENV["MKXPZ_RGSS_TELEMETRY"] == "1" && ENV["MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY"] == "1"
      rescue StandardError
        false
      end

      def fgplay_track_key(code, symbol)
        return nil unless fgplay_key_telemetry?
        was_down = @fgplay_last_seen[code]
        @fgplay_last_seen[code] = !symbol.nil?
        if !symbol.nil? && !was_down
          fgplay_report("customLegacyControls key=0x" + code.to_s(16) + " source=" + symbol.to_s)
        end
        nil
      rescue StandardError
        nil
      end

      def fgplay_report(message)
        return nil unless ENV["MKXPZ_RGSS_TELEMETRY"] == "1"
        line = "RGSS Ruby telemetry: " + message
        queue = nil
        queue = ::System if defined?(::System) && ::System.respond_to?(:telemetry)
        queue ||= ::MKXP if defined?(::MKXP) && ::MKXP.respond_to?(:telemetry)
        if queue
          queue.telemetry(line)
        elsif defined?(::MKXP) && ::MKXP.respond_to?(:puts)
          ::MKXP.puts(line)
        elsif defined?(::System) && ::System.respond_to?(:puts)
          ::System.puts(line)
        else
          $stdout.puts(line)
        end
        nil
      rescue StandardError
        nil
      end

      # true when the virtual key reads as down; never raises.
      def fgplay_key_down?(vk, states)
        code = fgplay_key_number(vk)
        return false if code <= 0
        return false if fgplay_text_entry_blocks?(code)
        states = fgplay_fresh_snapshot if states.nil?
        symbol = fgplay_down_symbol(code, states)
        fgplay_track_key(code, symbol)
        !symbol.nil?
      rescue StandardError
        false
      end
    end

    fgplay_remember_input
  end

  begin
    Object.send(:remove_method, :common_keystate)
  rescue NameError
    nil
  end

  def common_keystate(vk)
    FGplayRawKeyBridge.fgplay_key_down?(vk, nil) ? 1 : 0
  rescue StandardError
    0
  end
  Object.send(:private, :common_keystate)

  if defined?(::Input) && ::Input.is_a?(Module)
    class << ::Input
      def codex_parity_raw_key_states
        FGplayRawKeyBridge.fgplay_fresh_snapshot
      end

      def codex_parity_raw_key_pressed?(vk, states = nil)
        FGplayRawKeyBridge.fgplay_key_down?(vk, states) ? true : false
      rescue StandardError
        false
      end
    end
  end
end
"""

    private static let unicodeBitmapFallbackPostload = """
unless defined?(CODEX_UNICODE_BITMAP_FALLBACK_POSTLOAD)
  CODEX_UNICODE_BITMAP_FALLBACK_POSTLOAD = true

  module CodexUnicodeBitmapFallback
    IMAGE_EXTENSIONS = ['.png', '.bmp', '.gif', '.jpg', '.jpeg']
    ACCENTED_CODEPOINTS = [
      0x00C1, 0x00C0, 0x00C2, 0x00C4, 0x00C3, 0x00C5,
      0x00E1, 0x00E0, 0x00E2, 0x00E4, 0x00E3, 0x00E5,
      0x00C9, 0x00C8, 0x00CA, 0x00CB,
      0x00E9, 0x00E8, 0x00EA, 0x00EB,
      0x00CD, 0x00CC, 0x00CE, 0x00CF,
      0x00ED, 0x00EC, 0x00EE, 0x00EF,
      0x00D3, 0x00D2, 0x00D4, 0x00D6, 0x00D5,
      0x00F3, 0x00F2, 0x00F4, 0x00F6, 0x00F5,
      0x00DA, 0x00D9, 0x00DB, 0x00DC,
      0x00FA, 0x00F9, 0x00FB, 0x00FC,
      0x00D1, 0x00F1, 0x00C7, 0x00E7
    ].freeze
    COMPOSED_ACCENTS = ACCENTED_CODEPOINTS.pack('U*')
    ASCII_EQUIVALENTS = "AAAAAAaaaaaaEEEEeeeeIIIIiiiiOOOOOoooooUUUUuuuuNnCc".freeze
    COMBINING_MARK_CODEPOINTS = [0x0300, 0x0301, 0x0302, 0x0303, 0x0308, 0x0327].freeze
    COMBINING_MARKS = Regexp.new("[#{COMBINING_MARK_CODEPOINTS.map { |cp| [cp].pack('U') }.join}]")
    @emitted_once = {}
    @resolved_candidates_cache = {}

    def self.diagnostics_enabled?
      ENV['MKXPZ_RGSS_TELEMETRY'] == '1'
    end

    def self.emit(message)
      return unless diagnostics_enabled?
      line = "RGSS Ruby telemetry: #{message}"
      if defined?(System) && System.respond_to?(:telemetry)
        System.telemetry(line)
      elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
        MKXP.telemetry(line)
      elsif defined?(MKXP) && MKXP.respond_to?(:puts)
        MKXP.puts(line)
      elsif defined?(System) && System.respond_to?(:puts)
        System.puts(line)
      else
        Kernel.puts(line)
      end
    rescue Exception
    end

    def self.emit_once(key, message)
      return unless diagnostics_enabled?
      normalized_key = key.to_s
      return if @emitted_once[normalized_key]
      @emitted_once[normalized_key] = true
      emit(message)
    rescue Exception
    end

    def self.normalize_key(value)
      key = value.to_s.dup
      key = key.gsub(COMBINING_MARKS, '')
      key = key.tr(COMPOSED_ACCENTS, ASCII_EQUIVALENTS)
      key.downcase
    rescue Exception
      value.to_s.downcase
    end

    def self.strip_accents_preserving_case(value)
      key = value.to_s.dup
      key = key.gsub(COMBINING_MARKS, '')
      key.tr(COMPOSED_ACCENTS, ASCII_EQUIVALENTS)
    rescue Exception
      value.to_s
    end

    def self.strip_known_extension(path)
      string = path.to_s
      lowercased = string.downcase
      IMAGE_EXTENSIONS.each do |extension|
        return string[0...(string.length - extension.length)] if lowercased.end_with?(extension)
      end
      string
    rescue Exception
      path.to_s
    end

    def self.absolute_path?(path)
      string = path.to_s
      return true if string.start_with?('/')
      return false if string.length < 3

      drive_letter = string[0]
      separator = string[2]
      drive_letter.match?(/[A-Za-z]/) && string[1] == ':' && (separator == '\\\\' || separator == '/')
    rescue Exception
      false
    end

    def self.logical_candidate_path(requested, stem)
      base_dir = File.dirname(strip_known_extension(requested))
      return stem if base_dir.nil? || base_dir.empty? || base_dir == '.'
      File.join(base_dir, stem)
    rescue Exception
      stem.to_s
    end

    def self.search_roots_for(path)
      requested = strip_known_extension(path)
      candidates = []
      candidates << requested if absolute_path?(requested)
      if defined?(RTP) && RTP.respond_to?(:eachPathFor)
        RTP.eachPathFor(requested) do |candidate|
          candidates << candidate.to_s
        end
      end
      if !absolute_path?(requested)
        requested_dir = File.dirname(requested)
        candidates << requested if requested_dir && requested_dir != '' && File.directory?(requested_dir)
      end
      candidates.map do |candidate|
        if defined?(canonicalize)
          canonicalize(candidate)
        else
          candidate
        end
      end.uniq
    rescue Exception
      absolute_path?(path) ? [strip_known_extension(path)] : []
    end

    def self.existing_image_path(path)
      base = strip_known_extension(path)
      IMAGE_EXTENSIONS.each do |extension|
        candidate = base + extension
        return candidate if File.file?(candidate)
      end
      nil
    rescue Exception
      nil
    end

    def self.candidate_score(requested_base, candidate_stem, candidate_path)
      [
        candidate_stem.ascii_only? ? 0 : 1,
        candidate_stem == requested_base ? 0 : 1,
        normalize_key(candidate_stem) == normalize_key(requested_base) ? 0 : 1,
        candidate_path.length
      ]
    rescue Exception
      [9, 9, 9, candidate_path.to_s.length]
    end

    def self.resolve_candidates_uncached(path)
      requested = strip_known_extension(path)
      requested_base = File.basename(requested)
      requested_key = normalize_key(requested_base)

      matches = []
      normalized_candidate = logical_candidate_path(requested, strip_accents_preserving_case(requested_base))
      if normalized_candidate != requested
        normalized_existing_path = existing_image_path(normalized_candidate)
        matches << [[0, 0, 0, normalized_candidate.length], normalized_candidate, normalized_existing_path || normalized_candidate]
      end
      search_roots_for(requested).each do |root_candidate|
        dir = File.dirname(root_candidate)
        next unless dir && dir != '' && File.directory?(dir)

        Dir.entries(dir).each do |entry|
          ext = File.extname(entry).downcase
          next unless IMAGE_EXTENSIONS.include?(ext)

          stem = File.basename(entry, ext)
          next unless normalize_key(stem) == requested_key

          candidate_path = File.join(dir, entry)
          logical_candidate = absolute_path?(requested) ? candidate_path : logical_candidate_path(requested, stem)
          matches << [candidate_score(requested_base, stem, candidate_path), logical_candidate, candidate_path]
        end
      end
      matches.sort_by! { |match| match[0] }
      matches.map { |match| [match[1], match[2]] }.uniq
    rescue Exception
      []
    end

    def self.resolve_candidates(path)
      key = path.to_s
      return @resolved_candidates_cache[key] if @resolved_candidates_cache.has_key?(key)
      @resolved_candidates_cache[key] = resolve_candidates_uncached(path)
    rescue Exception
      []
    end

    def self.resolve(path)
      resolve_candidates(path).map { |match| match[0] }.uniq
    rescue Exception
      []
    end

    def self.candidate_paths(path)
      resolved = []
      resolve_candidates(path).each do |logical_candidate, candidate_path|
        [logical_candidate, candidate_path].each do |candidate|
          next if candidate.nil?
          string = candidate.to_s
          next if string.empty?
          resolved << string
        end
      end
      resolved.uniq
    rescue Exception
      []
    end

    def self.preferred_candidate_path(path)
      candidate_paths(path).find { |candidate| !candidate.to_s.empty? }
    rescue Exception
      nil
    end
  end

  if defined?(BitmapCache)
    class << BitmapCache
      alias_method :codex_unicode_bitmap_original_load_bitmap, :load_bitmap unless method_defined?(:codex_unicode_bitmap_original_load_bitmap)

      def load_bitmap(path, hue = 0, failsafe = false)
        codex_unicode_bitmap_original_load_bitmap(path, hue, failsafe)
      rescue Exception => original_error
        CodexUnicodeBitmapFallback.candidate_paths(path).each do |candidate|
          next if candidate.to_s.empty? || candidate.to_s == path.to_s
          begin
            CodexUnicodeBitmapFallback.emit_once("bitmapFallback:#{path}:#{candidate}", "bitmapFallback original=#{path} candidate=#{candidate}")
            return codex_unicode_bitmap_original_load_bitmap(candidate, hue, failsafe)
          rescue Exception
          end
        end
        raise original_error
      end
    end
  end

  if defined?(RPG) && RPG.const_defined?(:Cache)
    cache_module = RPG.const_get(:Cache)
    class << cache_module
      alias_method :codex_unicode_bitmap_original_rpg_cache_load_bitmap, :load_bitmap unless method_defined?(:codex_unicode_bitmap_original_rpg_cache_load_bitmap)

      def load_bitmap(folder_name, filename, hue = 0)
        requested_path = File.join(folder_name.to_s, filename.to_s)
        codex_unicode_bitmap_original_rpg_cache_load_bitmap(folder_name, filename, hue)
      rescue Exception => original_error
        CodexUnicodeBitmapFallback.candidate_paths(requested_path).each do |candidate|
          next if candidate.to_s.empty?
          candidate_name = File.basename(CodexUnicodeBitmapFallback.strip_known_extension(candidate))
          next if candidate_name.nil? || candidate_name.empty? || candidate_name == filename.to_s
          begin
            CodexUnicodeBitmapFallback.emit_once("rpgCacheFallback:#{requested_path}:#{candidate_name}", "rpgCacheFallback original=#{requested_path} candidate=#{candidate_name}")
            return codex_unicode_bitmap_original_rpg_cache_load_bitmap(folder_name, candidate_name, hue)
          rescue Exception
          end
        end
        raise original_error
      end
    end
  end

  if defined?(Bitmap)
    class << Bitmap
      alias_method :codex_unicode_bitmap_original_new, :new unless method_defined?(:codex_unicode_bitmap_original_new)

      def new(*args)
        codex_unicode_bitmap_original_new(*args)
      rescue Exception => original_error
        return raise original_error if args.length != 1 || !args.first.is_a?(String)

        CodexUnicodeBitmapFallback.candidate_paths(args.first).each do |candidate|
          next if candidate.to_s.empty? || candidate.to_s == args.first.to_s
          begin
            CodexUnicodeBitmapFallback.emit_once("bitmapNewFallback:#{args.first}:#{candidate}", "bitmapNewFallback original=#{args.first} candidate=#{candidate}")
            return codex_unicode_bitmap_original_new(candidate)
          rescue Exception
          end
        end
        raise original_error
      end
    end
  end
end
"""

    private static let customLegacyControlsPostload = """
    unless defined?(CODEX_CUSTOM_LEGACY_INPUT_POSTLOAD)
      CODEX_CUSTOM_LEGACY_INPUT_POSTLOAD = true

      module CodexCustomLegacyInput
        class << self
          def telemetry_enabled?
            ENV["MKXPZ_RGSS_TELEMETRY"] == "1"
          end

          def verbose_input_telemetry_enabled?
            ENV["MKXPZ_RGSS_VERBOSE_INPUT_TELEMETRY"] == "1"
          end

          def verbose_visual_telemetry_enabled?
            ENV["MKXPZ_RGSS_VERBOSE_VISUAL_TELEMETRY"] == "1"
          end

          def capabilities
            @capabilities ||= ENV["MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES"].to_s.split(",").map { |value|
              value.to_s.strip
            }.reject { |value| value.nil? || value.empty? }
          rescue StandardError
            []
          end

          def capability_enabled?(name)
            capabilities.include?(name.to_s)
          rescue StandardError
            false
          end

          def legacy_title_scene_hooks_enabled?
            capability_enabled?("legacyTitleSceneHooks")
          end

          def custom_controls_enabled?
            capability_enabled?("customControlsConstants") || legacy_title_scene_hooks_enabled?
          end

          def overlay_sprites_enabled?
            # Production certification must never turn a missing asset or a
            # broken overlay into an invisible placeholder. The original
            # exception is intentionally allowed to surface so the profile is
            # fixed at its source and cannot earn a false "playable" result.
            false
          end

          def hall_of_fame_overlay_enabled?
            capability_enabled?("hallOfFameConstantsOverlay")
          end

          def win32_screenshot_bridge_enabled?
            capability_enabled?("win32ScreenshotBridgeNeeded")
          end

          def debug_auto_accept_enabled?
            ENV["MKXPZ_DEBUG_AUTO_ACCEPT_TITLE"] == "1"
          end

          def trace(message)
            return unless telemetry_enabled?
            enqueue_telemetry("RGSS Ruby telemetry: trace #{message}")
          rescue StandardError
          end

          def emit(message)
            return unless telemetry_enabled?
            enqueue_telemetry("RGSS Ruby telemetry: #{message}")
          rescue StandardError
          end

          def enqueue_telemetry(line)
            if defined?(System) && System.respond_to?(:telemetry)
              System.telemetry(line)
            elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
              MKXP.telemetry(line)
            elsif defined?(MKXP) && MKXP.respond_to?(:puts)
              MKXP.puts(line)
            elsif defined?(System) && System.respond_to?(:puts)
              System.puts(line)
            else
              Kernel.puts(line)
            end
          rescue StandardError
          end

          def write_screenshot(path)
            return false if path.nil? || path.empty?
            directory = File.dirname(path)
            if directory && !directory.empty? && directory != "." && !File.directory?(directory)
              require "fileutils" unless defined?(FileUtils)
              FileUtils.mkdir_p(directory)
            end
            if defined?(Graphics) && Graphics.respond_to?(:screenshot)
              Graphics.screenshot(path)
              return FileTest.exist?(path)
            end

            if defined?(Graphics) && Graphics.respond_to?(:snap_to_bitmap)
              bitmap = Graphics.snap_to_bitmap
              begin
                if bitmap && bitmap.respond_to?(:to_file)
                  bitmap.to_file(path)
                  return FileTest.exist?(path)
                end
              ensure
                bitmap.dispose if bitmap && bitmap.respond_to?(:dispose)
              end
            end
            false
          rescue StandardError
            false
          end

          def text_input_active?
            return false unless defined?(RunnerRuby18TextInputCompat)
            return false unless RunnerRuby18TextInputCompat.respond_to?(:text_input_active?)
            RunnerRuby18TextInputCompat.text_input_active?
          rescue StandardError
            false
          end
        end
      end

      CodexCustomLegacyInput.trace("customLegacyControls loaded")
      CodexCustomLegacyInput.trace(
        "customLegacyControls constants scene_intro=#{defined?(Scene_Intro)} intro_event_scene=#{defined?(IntroEventScene)} event_scene=#{defined?(EventScene)} gen_two_style=#{defined?(GenTwoStyle)} capabilities=#{CodexCustomLegacyInput.capabilities.join('|')}"
      )
      if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_opalo"
        CodexCustomLegacyInput.emit(
          "pokemon_opalo_nested_confirm_scope_patch patch_id=pokemon_opalo_nested_confirm_scope_v1 target=pokemon_opalo reason=nested_scene_intro_confirm"
        )
      end

      module CodexCustomLegacyVisualCompat
        class << self
          def diagnostics_enabled?
            CodexCustomLegacyInput.telemetry_enabled?
          rescue StandardError
            false
          end

          def emit(message)
            return unless diagnostics_enabled?
            CodexCustomLegacyInput.emit(message)
          rescue StandardError
          end

          def emit_once_message(key, message)
            return unless diagnostics_enabled?
            @emitted_messages ||= {}
            normalized_key = key.to_s
            return if @emitted_messages[normalized_key]
            @emitted_messages[normalized_key] = true
            emit(message)
          rescue StandardError
          end

          def blank_character?(character)
            return false if character.nil?
            return false if character.respond_to?(:tile_id) && character.tile_id.to_i >= 384
            name = character.respond_to?(:character_name) ? character.character_name.to_s.strip : ""
            name.empty? || name == "nil"
          rescue StandardError
            false
          end

          def blank_bitmap
            @blank_bitmap ||= begin
              bitmap = Bitmap.new(32, 32)
              bitmap.clear if bitmap.respond_to?(:clear)
              bitmap
            end
          end

          def blank_character_sheet
            @blank_character_sheet ||= begin
              bitmap = Bitmap.new(128, 128)
              bitmap.clear if bitmap.respond_to?(:clear)
              bitmap
            end
          end

          def blank_resource_bitmap(width = 32, height = 32)
            bitmap = if defined?(BitmapWrapper)
              BitmapWrapper.new(width, height)
            else
              Bitmap.new(width, height)
            end
            bitmap.clear if bitmap.respond_to?(:clear)
            bitmap
          rescue StandardError
            nil
          end

          def fallback_dimensions_for(path)
            requested = path.to_s.downcase
            return [128, 128] if requested.start_with?("graphics/characters/")
            return [128, 32] if requested.include?("graphics/pictures/footset")
            return [32, 32] if requested.include?("graphics/pictures/waterpondbubble")
            return [32, 14] if requested.include?("graphics/pictures/overworldshadow")
            [32, 32]
          rescue StandardError
            [32, 32]
          end

          def fallback_bitmap_for(path, error = nil)
            width, height = fallback_dimensions_for(path)
            bitmap = blank_resource_bitmap(width, height)
            emit_once_message("bitmap_fallback:#{path}", "customLegacyVisual bitmap_fallback path=#{path} size=#{width}x#{height} error=#{error.class}") if diagnostics_enabled? && error && bitmap
            bitmap
          rescue StandardError
            nil
          end

          def renderable_character_path(character)
            return nil if character.nil?
            return nil if character.respond_to?(:tile_id) && character.tile_id.to_i >= 384
            name = character.respond_to?(:character_name) ? character.character_name.to_s.strip : ""
            return nil if name.empty? || name == "nil"

            requested = "Graphics/Characters/#{name}"
            if defined?(pbResolveBitmap)
              resolved = pbResolveBitmap(requested)
              return resolved unless resolved.nil? || resolved.to_s.empty?
            end
            if defined?(CodexUnicodeBitmapFallback)
              candidate = CodexUnicodeBitmapFallback.candidate_paths(requested).first
              return candidate unless candidate.nil? || candidate.to_s.empty?
            end
            requested
          rescue StandardError
            nil
          end

          def safe_character_graphic?(character)
            path = renderable_character_path(character)
            return false if path.nil? || path.to_s.empty?
            true
          rescue StandardError
            false
          end

          def apply_blank_character_sprite(sprite, character)
            sprite.instance_variable_set(:@codex_custom_legacy_blank_character, true)
            sprite.instance_variable_set(:@tile_id, character.respond_to?(:tile_id) ? character.tile_id.to_i : 0)
            sprite.instance_variable_set(:@character_name, "")
            sprite.instance_variable_set(:@character_hue, character.respond_to?(:character_hue) ? character.character_hue : 0)
            sprite.instance_variable_set(:@oldbushdepth, character.respond_to?(:bush_depth) ? character.bush_depth : 0)
            sprite.instance_variable_set(:@charbitmapAnimated, false)
            sprite.instance_variable_set(:@bushbitmap, nil)
            sprite.instance_variable_set(:@cw, 32)
            sprite.instance_variable_set(:@ch, 32)
            sprite.bitmap = blank_bitmap
            sprite.src_rect.set(0, 0, 32, 32)
            sprite.ox = 16
            sprite.oy = 32
            sprite.x = character.screen_x if character.respond_to?(:screen_x)
            sprite.y = character.screen_y if character.respond_to?(:screen_y)
            sprite.z = character.screen_z(32) if character.respond_to?(:screen_z)
            if defined?(Game_Map::TILEWIDTH) && defined?(Game_Map::TILEHEIGHT)
              sprite.zoom_x = Game_Map::TILEWIDTH / 32.0
              sprite.zoom_y = Game_Map::TILEHEIGHT / 32.0
            end
            sprite.opacity = 0
            sprite.visible = false
            sprite.blend_type = character.blend_type if character.respond_to?(:blend_type)
            true
          rescue StandardError
            false
          end

          def apply_character_placeholder(animated_bitmap, file, error = nil)
            return false if animated_bitmap.nil?
            animated_bitmap.instance_variable_set(:@bitmap, StaticAnimatedBitmap.new(blank_character_sheet))
            emit("customLegacyVisual character_placeholder file=#{file} error=#{error.class}") if diagnostics_enabled? && error
            true
          rescue StandardError
            false
          end

          def hide_shadow_sprite(sprite)
            return false if sprite.nil?
            sprite.visible = false if sprite.respond_to?(:visible=)
            sprite.opacity = 0 if sprite.respond_to?(:opacity=)
            true
          rescue StandardError
            false
          end

          def deactivate_optional_overlay(owner, sprite = nil, label = "overlay", error = nil)
            sprite.visible = false if sprite && sprite.respond_to?(:visible=)
            sprite.opacity = 0 if sprite && sprite.respond_to?(:opacity=)
            sprite.dispose if sprite && sprite.respond_to?(:dispose) && !(sprite.respond_to?(:disposed?) && sprite.disposed?)
            owner.instance_variable_set(:@sprite, nil) if owner
            owner.instance_variable_set(:@disposed, true) if owner
            emit("customLegacyVisual #{label}_disabled error=#{error.class}") if diagnostics_enabled? && error
            true
          rescue Exception
            false
          end

          def invalid_overlay_source?(sprite)
            return true if sprite.nil?
            return true if sprite.respond_to?(:disposed?) && sprite.disposed?
            bitmap = sprite.respond_to?(:bitmap) ? sprite.bitmap : nil
            return true if bitmap.nil?
            return true if bitmap.respond_to?(:disposed?) && bitmap.disposed?
            rect = sprite.respond_to?(:src_rect) ? sprite.src_rect : nil
            return true if rect.nil?
            rect.width.to_i <= 0 || rect.height.to_i <= 0
          rescue StandardError
            true
          end

          def emit_once(owner, character)
            return unless CodexCustomLegacyInput.verbose_visual_telemetry_enabled?
            @emitted ||= {}
            key = "#{owner}:#{character.object_id}"
            return if @emitted[key]
            @emitted[key] = true
            CodexCustomLegacyInput.emit("customLegacyVisual blank_character owner=#{owner} class=#{character.class}")
          rescue StandardError
          end
        end

        class StaticAnimatedBitmap
          def initialize(bitmap)
            @bitmap = bitmap
          end

          def [](index)
            @bitmap
          end

          def width
            @bitmap.width
          end

          def height
            @bitmap.height
          end

          def length
            1
          end

          def each
            yield @bitmap if block_given?
          end

          def bitmap
            @bitmap
          end

          def currentIndex
            0
          end

          def frameDelay
            0
          end

          def totalFrames
            1
          end

          def disposed?
            @bitmap.nil? || @bitmap.disposed?
          end

          def update
          end

          def dispose
            return if @bitmap.nil? || @bitmap.disposed?
            @bitmap.dispose
          end

          def deanimate
            @bitmap
          end

          def copy
            duplicate = @bitmap.clone
            duplicate.resetRef if duplicate.respond_to?(:resetRef)
            duplicate
          rescue StandardError
            @bitmap
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(BitmapCache)
        class << BitmapCache
          alias codex_custom_legacy_bitmapcache_original_load_bitmap load_bitmap unless method_defined?(:codex_custom_legacy_bitmapcache_original_load_bitmap)

          def load_bitmap(path, hue = 0, failsafe = false)
            codex_custom_legacy_bitmapcache_original_load_bitmap(path, hue, failsafe)
          rescue Exception => error
            if defined?(CodexCustomLegacyVisualCompat)
              fallback = CodexCustomLegacyVisualCompat.fallback_bitmap_for(path, error)
              return fallback unless fallback.nil?
            end
            raise error
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(AnimatedBitmap)
        class AnimatedBitmap
          alias codex_custom_legacy_visual_original_initialize initialize unless method_defined?(:codex_custom_legacy_visual_original_initialize)

          def initialize(file, hue = 0)
            codex_custom_legacy_visual_original_initialize(file, hue)
          rescue Exception => error
            if file.to_s.start_with?("Graphics/Characters/")
              handled = defined?(CodexCustomLegacyVisualCompat) &&
                        CodexCustomLegacyVisualCompat.apply_character_placeholder(self, file, error)
              raise error unless handled
            else
              raise error
            end
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(TrainerWalkingCharSprite)
        class TrainerWalkingCharSprite
          alias codex_custom_legacy_trainer_charset_original_set charset= unless method_defined?(:codex_custom_legacy_trainer_charset_original_set)

          def charset=(value)
            codex_custom_legacy_trainer_charset_original_set(value)
            return unless self.bitmap.nil? || (self.bitmap.respond_to?(:disposed?) && self.bitmap.disposed?)

            bitmap = CodexCustomLegacyVisualCompat.blank_resource_bitmap(128, 128)
            raise RuntimeError, "trainer charset fallback unavailable" if bitmap.nil?

            @charset = value
            @animbitmap = CodexCustomLegacyVisualCompat::StaticAnimatedBitmap.new(bitmap)
            self.bitmap = bitmap
            self.src_rect.set(0, 0, bitmap.width / 4, bitmap.height / 4) if self.respond_to?(:src_rect) && self.src_rect
            CodexCustomLegacyVisualCompat.emit_once_message(
              "trainer_charset_fallback:#{value}",
              "customLegacyVisual trainer_charset_fallback charset=#{value}"
            )
          rescue Exception => error
            bitmap = CodexCustomLegacyVisualCompat.blank_resource_bitmap(128, 128) if defined?(CodexCustomLegacyVisualCompat)
            raise error if bitmap.nil?

            @charset = value
            @animbitmap = CodexCustomLegacyVisualCompat::StaticAnimatedBitmap.new(bitmap)
            self.bitmap = bitmap
            self.src_rect.set(0, 0, bitmap.width / 4, bitmap.height / 4) if self.respond_to?(:src_rect) && self.src_rect
            CodexCustomLegacyVisualCompat.emit_once_message(
              "trainer_charset_recovered:#{value}",
              "customLegacyVisual trainer_charset_recovered charset=#{value} error=#{error.class}"
            )
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(Sprite_Character)
        class Sprite_Character
          alias codex_custom_legacy_visual_original_initialize initialize unless method_defined?(:codex_custom_legacy_visual_original_initialize)
          alias codex_custom_legacy_visual_original_update update unless method_defined?(:codex_custom_legacy_visual_original_update)

          def initialize(viewport, character = nil)
            codex_custom_legacy_visual_original_initialize(viewport, character)
          rescue Exception => error
            @character = character
            @oldbushdepth = character.respond_to?(:bush_depth) ? character.bush_depth : 0
            begin
              super(viewport)
            rescue Exception
            end
            if defined?(CodexCustomLegacyVisualCompat) &&
               CodexCustomLegacyVisualCompat.apply_blank_character_sprite(self, @character)
              CodexCustomLegacyVisualCompat.emit("customLegacyVisual sprite_init_recovered class=#{self.class} error=#{error.class}")
              return
            end
            raise error
          end

          def update
            if defined?(CodexCustomLegacyVisualCompat) && CodexCustomLegacyVisualCompat.blank_character?(@character)
              CodexCustomLegacyVisualCompat.emit_once(self.class, @character)
              CodexCustomLegacyVisualCompat.apply_blank_character_sprite(self, @character)
              return
            end
            @codex_custom_legacy_blank_character = false
            codex_custom_legacy_visual_original_update
          rescue Exception => error
            if defined?(CodexCustomLegacyVisualCompat) &&
               CodexCustomLegacyVisualCompat.apply_blank_character_sprite(self, @character)
              CodexCustomLegacyVisualCompat.emit("customLegacyVisual sprite_recovered class=#{self.class} error=#{error.class}")
              return
            end
            raise error
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(Sprite_Shadow)
        class Sprite_Shadow
          alias codex_custom_legacy_shadow_original_update update unless method_defined?(:codex_custom_legacy_shadow_original_update)

          def update
            if defined?(CodexCustomLegacyVisualCompat) && CodexCustomLegacyVisualCompat.blank_character?(@character)
              CodexCustomLegacyVisualCompat.emit_once(self.class, @character)
              self.visible = false
              self.opacity = 0
              return
            end
            codex_custom_legacy_shadow_original_update
          rescue Exception => error
            if defined?(CodexCustomLegacyVisualCompat) &&
               CodexCustomLegacyVisualCompat.hide_shadow_sprite(self)
              CodexCustomLegacyVisualCompat.emit("customLegacyVisual shadow_recovered class=#{self.class} error=#{error.class}")
              return
            end
            raise error
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(ShadowSprite)
        class ShadowSprite
          alias codex_custom_legacy_shadow_sprite_original_update update unless method_defined?(:codex_custom_legacy_shadow_sprite_original_update)

          def update
            if defined?(CodexCustomLegacyVisualCompat) &&
               CodexCustomLegacyVisualCompat.invalid_overlay_source?(@rsprite)
              CodexCustomLegacyVisualCompat.hide_shadow_sprite(@sprite)
              return
            end
            codex_custom_legacy_shadow_sprite_original_update
          rescue Exception => error
            if defined?(CodexCustomLegacyVisualCompat) &&
               CodexCustomLegacyVisualCompat.hide_shadow_sprite(@sprite)
              CodexCustomLegacyVisualCompat.emit("customLegacyVisual overlay_recovered class=#{self.class} error=#{error.class}")
              return
            end
            raise error
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(ReflectedSprite)
        class ReflectedSprite
          alias codex_custom_legacy_reflected_original_initialize initialize unless method_defined?(:codex_custom_legacy_reflected_original_initialize)
          alias codex_custom_legacy_reflected_original_update update unless method_defined?(:codex_custom_legacy_reflected_original_update)

          def initialize(*args)
            codex_custom_legacy_reflected_original_initialize(*args)
          rescue Exception => error
            @rsprite = args[0]
            @event = args[1]
            @viewport = args[2]
            @sprite = nil
            @disposed = true
            CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, nil, "reflection", error) if defined?(CodexCustomLegacyVisualCompat)
          end

          def update
            return if @disposed
            codex_custom_legacy_reflected_original_update
          rescue Exception => error
            if defined?(CodexCustomLegacyVisualCompat) &&
               CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, @sprite, "reflection", error)
              return
            end
            raise error
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(AnimationSprite)
        class AnimationSprite
          alias codex_custom_legacy_animation_original_initialize initialize unless method_defined?(:codex_custom_legacy_animation_original_initialize)
          alias codex_custom_legacy_animation_original_update update unless method_defined?(:codex_custom_legacy_animation_original_update)

          def initialize(*args)
            codex_custom_legacy_animation_original_initialize(*args)
          rescue Exception => error
            @disposed = true
            self.visible = false if respond_to?(:visible=)
            CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, self, "animation_sprite", error) if defined?(CodexCustomLegacyVisualCompat)
          end

          def update
            begin
              return if disposed?
            rescue Exception
              return
            end
            codex_custom_legacy_animation_original_update
          rescue Exception => error
            if defined?(CodexCustomLegacyVisualCompat) &&
               CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, self, "animation_sprite", error)
              return
            end
            raise error
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(ShadowSprite)
        class ShadowSprite
          alias codex_custom_legacy_shadow_sprite_original_initialize initialize unless method_defined?(:codex_custom_legacy_shadow_sprite_original_initialize)

          def initialize(*args)
            codex_custom_legacy_shadow_sprite_original_initialize(*args)
          rescue Exception => error
            @rsprite = args[0]
            @event = args[1]
            @viewport = args[2]
            @map = args[3]
            @deventname = args[4]
            @test = args[5]
            @sprite = nil
            @disposed = true
            CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, nil, "shadow_overlay", error) if defined?(CodexCustomLegacyVisualCompat)
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(Footprint)
        class Footprint
          alias codex_custom_legacy_footprint_original_initialize initialize unless method_defined?(:codex_custom_legacy_footprint_original_initialize)

          def initialize(*args)
            codex_custom_legacy_footprint_original_initialize(*args)
          rescue Exception => error
            CodexCustomLegacyInput.emit("customLegacyVisual footprint_disabled error=#{error.class}") if CodexCustomLegacyInput.verbose_visual_telemetry_enabled?
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(Footsprite)
        class Footsprite
          alias codex_custom_legacy_footsprite_original_initialize initialize unless method_defined?(:codex_custom_legacy_footsprite_original_initialize)
          alias codex_custom_legacy_footsprite_original_update update unless method_defined?(:codex_custom_legacy_footsprite_original_update)

          def initialize(*args)
            codex_custom_legacy_footsprite_original_initialize(*args)
          rescue Exception => error
            @disposed = true
            @sprite = nil
            CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, nil, "footprint", error) if defined?(CodexCustomLegacyVisualCompat)
          end

          def update
            return if @disposed
            codex_custom_legacy_footsprite_original_update
          rescue Exception => error
            if defined?(CodexCustomLegacyVisualCompat) &&
               CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, @sprite, "footprint", error)
              return
            end
            raise error
          end
        end
      end

      if CodexCustomLegacyInput.overlay_sprites_enabled? && defined?(PondWaterBubbleSprite)
        class PondWaterBubbleSprite
          alias codex_custom_legacy_waterbubble_original_initialize initialize unless method_defined?(:codex_custom_legacy_waterbubble_original_initialize)
          alias codex_custom_legacy_waterbubble_original_update update unless method_defined?(:codex_custom_legacy_waterbubble_original_update)

          def initialize(*args)
            codex_custom_legacy_waterbubble_original_initialize(*args)
          rescue Exception => error
            @disposed = true
            @sprite = nil
            CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, nil, "waterbubble", error) if defined?(CodexCustomLegacyVisualCompat)
          end

          def update
            return if @disposed
            codex_custom_legacy_waterbubble_original_update
          rescue Exception => error
            if defined?(CodexCustomLegacyVisualCompat) &&
               CodexCustomLegacyVisualCompat.deactivate_optional_overlay(self, @sprite, "waterbubble", error)
              return
            end
            raise error
          end
        end
      end

      pokemon_map_bridge_class = if defined?(PokemonMapMetadata)
        PokemonMapMetadata
      elsif defined?(PokemonMap)
        PokemonMap
      else
        nil
      end

      if pokemon_map_bridge_class
        pokemon_map_bridge_class.class_eval do
          alias codex_pokemon_map_bridge_original_initialize initialize unless method_defined?(:codex_pokemon_map_bridge_original_initialize)

          def initialize(*args)
            codex_pokemon_map_bridge_original_initialize(*args)
            @bridge = 0 if @bridge.nil?
          end

          def bridge
            value = @bridge
            value.nil? ? 0 : value
          rescue StandardError
            0
          end

          def bridge=(value)
            @bridge = value.nil? ? 0 : value.to_i
          rescue StandardError
            @bridge = 0
          end
        end

        if defined?($PokemonMap) && !$PokemonMap.nil? && $PokemonMap.respond_to?(:bridge=)
          current_bridge = begin
            $PokemonMap.instance_variable_get(:@bridge)
          rescue StandardError
            nil
          end
          if current_bridge.nil?
            $PokemonMap.bridge = 0
            CodexCustomLegacyInput.emit("pokemon_map_bridge_normalized")
          end
        end
      end

      if CodexCustomLegacyInput.custom_controls_enabled? && defined?(Input)
      module Input
        class << self
          alias_method :codex_custom_legacy_base_count, :count if method_defined?(:count) && !method_defined?(:codex_custom_legacy_base_count)
          alias_method :codex_custom_legacy_base_trigger?, :trigger? if method_defined?(:trigger?) && !method_defined?(:codex_custom_legacy_base_trigger?)
          alias_method :codex_custom_legacy_base_repeat?, :repeat? if method_defined?(:repeat?) && !method_defined?(:codex_custom_legacy_base_repeat?)
          alias_method :codex_custom_legacy_base_press?, :press? if method_defined?(:press?) && !method_defined?(:codex_custom_legacy_base_press?)

          def codex_custom_legacy_pressed?(key_code)
            codex_custom_legacy_raw_code_pressed?(key_code)
          rescue StandardError
            false
          end

          def codex_custom_legacy_scene_name
            ($scene && $scene.class) ? $scene.class.name.to_s : ""
          rescue StandardError
            ""
          end

          def codex_custom_legacy_text_input_active?
            CodexCustomLegacyInput.text_input_active?
          rescue StandardError
            false
          end

          def codex_custom_legacy_key_code_for(key)
            return key.to_i if key.is_a?(Numeric)
            if key.is_a?(Symbol) || key.is_a?(String)
              symbol = key.to_s.upcase.to_sym
              aliases = {
                :RETURN => 0x0D,
                :RETURN2 => 0x0D,
                :ENTER => 0x0D,
                :KP_ENTER => 0x0D,
                :BACKSPACE => 0x08,
                :DELETE => 0x08,
                :ESCAPE => 0x1B,
                :ESC => 0x1B,
                :LEFT => 0x25,
                :UP => 0x26,
                :RIGHT => 0x27,
                :DOWN => 0x28
              }
              return aliases[symbol] if aliases.key?(symbol)
              if defined?(Scancodes) && Scancodes.const_defined?(:WIN32) && Scancodes::WIN32.key?(symbol)
                return Scancodes::WIN32[symbol].to_i
              end
            end
            key.to_i
          rescue StandardError
            0
          end

          def codex_custom_legacy_title_context?
            scene_name = codex_custom_legacy_scene_name.downcase
            title_scene = scene_name.include?("intro") || scene_name.include?("title")
            return false unless title_scene
            return true unless codex_custom_legacy_opalo_nested_confirm_fix?
            codex_custom_legacy_title_polling?
          rescue StandardError
            false
          end

          # Pokemon Opalo keeps $scene=Scene_Intro while closeTitle synchronously
          # runs PokemonLoad and the new-game map. Scene name alone therefore
          # cannot distinguish the actual title poller from nested gameplay UI.
          def codex_custom_legacy_opalo_nested_confirm_fix?
            ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_opalo"
          rescue StandardError
            false
          end

          def codex_custom_legacy_title_polling?
            codex_custom_legacy_ensure_storage
            @codex_custom_legacy_title_polling_depth.to_i > 0
          rescue StandardError
            false
          end

          def codex_custom_legacy_begin_title_polling!
            codex_custom_legacy_ensure_storage
            @codex_custom_legacy_title_polling_depth = @codex_custom_legacy_title_polling_depth.to_i + 1
          rescue StandardError
          end

          def codex_custom_legacy_end_title_polling!
            codex_custom_legacy_ensure_storage
            depth = @codex_custom_legacy_title_polling_depth.to_i - 1
            @codex_custom_legacy_title_polling_depth = depth > 0 ? depth : 0
            if @codex_custom_legacy_title_polling_depth == 0 && codex_custom_legacy_opalo_nested_confirm_fix?
              # Do not leak the title accept lock into PokemonLoad or Map156's
              # Normal/Nuzlocke selector, both nested under Scene_Intro.
              @codex_custom_legacy_title_accept_lock_until_release = false
            end
          rescue StandardError
            @codex_custom_legacy_title_polling_depth = 0
            @codex_custom_legacy_title_accept_lock_until_release = false
          end

          def codex_custom_legacy_ensure_storage
            @stateUpdated ||= Array.new(256, false)
            @keystate ||= Array.new(256, 0)
            @triggerstate ||= Array.new(256, false)
            @releasestate ||= Array.new(256, false)
            @codex_custom_legacy_frame_index ||= 0
            @codex_custom_legacy_last_graphics_frame ||= nil
            @codex_custom_legacy_last_text_input_mode ||= nil
            @codex_custom_legacy_raw_pressed_cache ||= {}
            @codex_custom_legacy_raw_trigger_cache ||= {}
            @codex_custom_legacy_raw_code_pressed ||= {}
            @codex_custom_legacy_raw_code_triggered ||= {}
            @codex_custom_legacy_raw_code_released ||= {}
            @codex_custom_legacy_raw_repeat_counts ||= {}
            @codex_custom_legacy_title_accept_consumed_frame ||= -1
            @codex_custom_legacy_title_accept_lock_until_release ||= false
            @codex_custom_legacy_title_polling_depth ||= 0
          end

          def codex_custom_legacy_frame_index
            codex_custom_legacy_ensure_storage
            @codex_custom_legacy_frame_index.to_i
          end

          def codex_custom_legacy_emit_text_input_mode_if_needed
            mode = codex_custom_legacy_text_input_active? ? "on" : "off"
            return if @codex_custom_legacy_last_text_input_mode == mode
            @codex_custom_legacy_last_text_input_mode = mode
            CodexCustomLegacyInput.emit("text_input_mode=#{mode} frame=#{codex_custom_legacy_frame_index}")
          rescue StandardError
          end

          def codex_custom_legacy_fallback_button_codes(button)
            case button
            when Input::DOWN then [0x28, 0x53]
            when Input::LEFT then [0x25, 0x41]
            when Input::RIGHT then [0x27, 0x44]
            when Input::UP then [0x26, 0x57]
            when Input::C then [0x0D, 0x20, 0x43, 0x5A]
            when Input::B then [0x1B, 0x58]
            when Input::A, Input::SHIFT then [0x10]
            when Input::CTRL then [0x11]
            when Input::ALT then [0x12]
            when Input::F5 then [0x74]
            when Input::F6 then [0x75]
            when Input::F7 then [0x76]
            when Input::F8 then [0x77]
            when Input::F9 then [0x78]
            else []
            end
          rescue StandardError
            []
          end

          def codex_custom_legacy_text_input_button_codes(button)
            case button
            when Input::DOWN then [0x28]
            when Input::LEFT then [0x25]
            when Input::RIGHT then [0x27]
            when Input::UP then [0x26]
            when Input::C then [0x0D]
            when Input::B then [0x08, 0x1B]
            when Input::A, Input::SHIFT then [0x10]
            when Input::CTRL then [0x11]
            when Input::ALT then [0x12]
            else []
            end
          rescue StandardError
            []
          end

          def codex_custom_legacy_button_codes(button)
            if codex_custom_legacy_text_input_active?
              return codex_custom_legacy_text_input_button_codes(button)
            end
            codex_custom_legacy_cached_button_codes(button)
          rescue StandardError
            codex_custom_legacy_fallback_button_codes(button)
          end

          def codex_custom_legacy_cached_button_codes(button)
            @codex_custom_legacy_cached_button_codes ||= {}
            key = button.to_i
            @codex_custom_legacy_cached_button_codes[key] ||= codex_custom_legacy_fallback_button_codes(button).uniq
          rescue StandardError
            codex_custom_legacy_fallback_button_codes(button)
          end

          def codex_custom_legacy_reentered?(name)
            @codex_custom_legacy_input_reentry_guard ||= {}
            @codex_custom_legacy_input_reentry_guard[name] == true
          rescue StandardError
            false
          end

          def codex_custom_legacy_enter_input_guard(name)
            @codex_custom_legacy_input_reentry_guard ||= {}
            return false if @codex_custom_legacy_input_reentry_guard[name] == true
            @codex_custom_legacy_input_reentry_guard[name] = true
            true
          rescue StandardError
            false
          end

          def codex_custom_legacy_leave_input_guard(name)
            @codex_custom_legacy_input_reentry_guard ||= {}
            @codex_custom_legacy_input_reentry_guard[name] = false
          rescue StandardError
          end

          def codex_custom_legacy_trackable_buttons
            buttons = []
            [
              :DOWN, :LEFT, :RIGHT, :UP,
              :C, :B, :A, :SHIFT, :CTRL, :ALT,
              :F5, :F6, :F7, :F8, :F9
            ].each do |name|
              buttons << Input.const_get(name) if Input.const_defined?(name)
            end
            buttons
          rescue StandardError
            []
          end

          def codex_custom_legacy_trackable_codes
            codes = []
            codex_custom_legacy_trackable_buttons.each do |button|
              codes.concat(codex_custom_legacy_button_codes(button))
            end
            codes.uniq
          rescue StandardError
            []
          end

          def codex_custom_legacy_refresh_raw_snapshot!
            codex_custom_legacy_ensure_storage
            states = respond_to?(:codex_parity_raw_key_states) ? codex_parity_raw_key_states : nil
            previous_pressed = @codex_custom_legacy_raw_code_pressed || {}
            previous_counts = @codex_custom_legacy_raw_repeat_counts || {}
            current_pressed = {}
            current_triggered = {}
            current_released = {}
            current_counts = {}

            codex_custom_legacy_trackable_codes.each do |code|
              pressed = if respond_to?(:codex_parity_raw_key_pressed?)
                codex_parity_raw_key_pressed?(code, states)
              else
                common_keystate(code.to_i) != 0
              end
              previous = previous_pressed[code] == true
              current_pressed[code] = pressed
              current_triggered[code] = pressed && !previous
              current_released[code] = !pressed && previous
              current_counts[code] = pressed ? previous_counts[code].to_i + 1 : 0
            end

            @codex_custom_legacy_raw_code_pressed = current_pressed
            @codex_custom_legacy_raw_code_triggered = current_triggered
            @codex_custom_legacy_raw_code_released = current_released
            @codex_custom_legacy_raw_repeat_counts = current_counts
          rescue StandardError
            @codex_custom_legacy_raw_code_pressed = {}
            @codex_custom_legacy_raw_code_triggered = {}
            @codex_custom_legacy_raw_code_released = {}
            @codex_custom_legacy_raw_repeat_counts = {}
          end

          def codex_custom_legacy_raw_code_pressed?(key_code)
            codex_custom_legacy_ensure_storage
            @codex_custom_legacy_raw_code_pressed[key_code.to_i] == true
          rescue StandardError
            false
          end

          def codex_custom_legacy_raw_code_triggered?(key_code)
            codex_custom_legacy_ensure_storage
            @codex_custom_legacy_raw_code_triggered[key_code.to_i] == true
          rescue StandardError
            false
          end

          def codex_custom_legacy_raw_code_released?(key_code)
            codex_custom_legacy_ensure_storage
            @codex_custom_legacy_raw_code_released[key_code.to_i] == true
          rescue StandardError
            false
          end

          def codex_custom_legacy_raw_code_count(key_code)
            codex_custom_legacy_ensure_storage
            @codex_custom_legacy_raw_repeat_counts[key_code.to_i].to_i
          rescue StandardError
            0
          end

          def codex_custom_legacy_raw_button_pressed?(button)
            codex_custom_legacy_ensure_storage
            return @codex_custom_legacy_raw_pressed_cache[button] if @codex_custom_legacy_raw_pressed_cache.key?(button)
            codes = codex_custom_legacy_button_codes(button)
            pressed = !codes.empty? && codes.any? { |code| codex_custom_legacy_raw_code_pressed?(code) }
            @codex_custom_legacy_raw_pressed_cache[button] = pressed
            if button == Input::C && codex_custom_legacy_title_context? && CodexCustomLegacyInput.verbose_input_telemetry_enabled?
              code_list = codes.map { |code| "0x#{code.to_i.to_s(16)}" }.join("|")
              CodexCustomLegacyInput.emit(
                "raw_snapshot_frame=#{codex_custom_legacy_frame_index} button=C codes=#{code_list} pressed=#{pressed ? 1 : 0}"
              )
            end
            pressed
          rescue StandardError
            false
          end

          def codex_custom_legacy_raw_button_trigger?(button)
            codex_custom_legacy_ensure_storage
            return @codex_custom_legacy_raw_trigger_cache[button] if @codex_custom_legacy_raw_trigger_cache.key?(button)
            codes = codex_custom_legacy_button_codes(button)
            triggered = !codes.empty? && codes.any? { |code| codex_custom_legacy_raw_code_triggered?(code) }
            @codex_custom_legacy_raw_trigger_cache[button] = triggered
            triggered
          rescue StandardError
            false
          end

          def codex_custom_legacy_consume_title_accept(source)
            return false unless codex_custom_legacy_title_context?
            frame = codex_custom_legacy_frame_index
            return false if @codex_custom_legacy_title_accept_consumed_frame.to_i == frame
            @codex_custom_legacy_title_accept_consumed_frame = frame
            @codex_custom_legacy_title_accept_lock_until_release = true
            scene_name = codex_custom_legacy_scene_name
            CodexCustomLegacyInput.emit("title_accept_source=#{source} scene=#{scene_name} frame=#{frame}")
            true
          rescue StandardError
            false
          end

          def codex_custom_legacy_title_accept_locked?
            codex_custom_legacy_ensure_storage
            return false unless @codex_custom_legacy_title_accept_lock_until_release
            if codex_custom_legacy_text_input_active?
              @codex_custom_legacy_title_accept_lock_until_release = false
              return false
            end
            still_pressed = codex_custom_legacy_raw_button_pressed?(Input::C)
            unless still_pressed
              @codex_custom_legacy_title_accept_lock_until_release = false
              return false
            end
            true
          rescue StandardError
            false
          end

          def codex_custom_legacy_should_block_confirm?
            return false if codex_custom_legacy_text_input_active?
            return false unless codex_custom_legacy_title_context?
            codex_custom_legacy_title_accept_locked?
          rescue StandardError
            false
          end

          def codex_custom_legacy_force_title_accept?
            return false if !codex_custom_legacy_title_context?
            return false if codex_custom_legacy_should_block_confirm?
            triggered = codex_custom_legacy_raw_button_trigger?(Input::C)
            if triggered
              scene_name = codex_custom_legacy_scene_name
              CodexCustomLegacyInput.emit("customLegacyControls forced_title_accept scene=#{scene_name}")
              return codex_custom_legacy_consume_title_accept("raw")
            end
            false
          rescue StandardError
            false
          end

          def getstate(key)
            codex_custom_legacy_pressed?(codex_custom_legacy_key_code_for(key))
          end

          def updateKeyState(index)
            code = codex_custom_legacy_key_code_for(index)
            return if code < 0 || code >= 256
            codex_custom_legacy_ensure_storage
            return if @stateUpdated[code]
            pressed = codex_custom_legacy_raw_code_pressed?(code)
            @triggerstate[code] = codex_custom_legacy_raw_code_triggered?(code)
            @releasestate[code] = codex_custom_legacy_raw_code_released?(code)
            @keystate[code] = codex_custom_legacy_raw_code_count(code)
            @stateUpdated[code] = true
            if @triggerstate[code] && codex_custom_legacy_text_input_active?
              scene_name = codex_custom_legacy_scene_name
              if code == 0x0D
                CodexCustomLegacyInput.emit("compat_text_input_confirm_triggered scene=#{scene_name} frame=#{codex_custom_legacy_frame_index} key=0x0d")
              elsif code == 0x08
                CodexCustomLegacyInput.emit("compat_text_input_backspace_triggered scene=#{scene_name} frame=#{codex_custom_legacy_frame_index} key=0x08")
              end
            end
            if @triggerstate[code] && (code == 0x0D || code == 0x20 || code == 0x43) && CodexCustomLegacyInput.verbose_input_telemetry_enabled?
              scene_name = codex_custom_legacy_scene_name
              if codex_custom_legacy_title_context?
                CodexCustomLegacyInput.emit("customLegacyControls key=0x#{code.to_s(16)} scene=#{scene_name}")
              end
            end
          end

          def update
            codex_custom_legacy_ensure_storage
            current_graphics_frame = nil
            if defined?(Graphics) && Graphics.respond_to?(:frame_count)
              current_graphics_frame = Graphics.frame_count rescue nil
            end
            if !current_graphics_frame.nil? && @codex_custom_legacy_last_graphics_frame == current_graphics_frame
              return
            end
            @codex_custom_legacy_last_graphics_frame = current_graphics_frame if !current_graphics_frame.nil?
            @codex_custom_legacy_frame_index = @codex_custom_legacy_frame_index.to_i + 1
            @codex_custom_legacy_raw_pressed_cache = {}
            @codex_custom_legacy_raw_trigger_cache = {}
            $win32KeyStates = nil if defined?($win32KeyStates)
            if @stateUpdated.respond_to?(:fill)
              @stateUpdated.fill(false)
            else
              0.upto(255) { |index| @stateUpdated[index] = false }
            end
            codex_custom_legacy_refresh_raw_snapshot!
            codex_custom_legacy_emit_text_input_mode_if_needed
          end

          def repeatcount(key)
            code = codex_custom_legacy_key_code_for(key)
            return 0 if code < 0 || code >= 256
            updateKeyState(code)
            @keystate[code].to_i
          end

          def releasex?(key)
            code = codex_custom_legacy_key_code_for(key)
            return false if code < 0 || code >= 256
            updateKeyState(code)
            @releasestate[code] == true
          end

          def triggerex?(key)
            code = codex_custom_legacy_key_code_for(key)
            return false if code < 0 || code >= 256
            updateKeyState(code)
            @triggerstate[code] == true
          end

          def repeatex?(key)
            count = repeatcount(key)
            count == 1 || (count > 20 && (count & 1) == 0)
          end

          def pressex?(key)
            repeatcount(key) > 0
          end

          def count(button)
            return 0 unless codex_custom_legacy_enter_input_guard(:count)
            return 0 if button == Input::C && codex_custom_legacy_should_block_confirm?
            counts = []
            for code in codex_custom_legacy_button_codes(button)
              count = repeatcount(code)
              counts << count if count > 0
            end
            return 0 if counts.empty?
            counts.min.to_i
          ensure
            codex_custom_legacy_leave_input_guard(:count)
          end

          def release?(button)
            return false unless codex_custom_legacy_enter_input_guard(:release)
            pressed = false
            released = false
            for code in codex_custom_legacy_button_codes(button)
              count = repeatcount(code)
              pressed ||= count > 0
              released ||= releasex?(code)
            end
            !pressed && released
          ensure
            codex_custom_legacy_leave_input_guard(:release)
          end

          def trigger?(button)
            return codex_custom_legacy_raw_button_trigger?(button) unless codex_custom_legacy_enter_input_guard(:trigger)
            return false if button == Input::C && codex_custom_legacy_should_block_confirm?
            triggered = codex_custom_legacy_button_codes(button).any? { |code| triggerex?(code) }
            source = "scene_hook"
            if !triggered
              triggered = codex_custom_legacy_raw_button_trigger?(button)
              source = "raw" if triggered
            end
            if triggered && button == Input::C
              scene_name = codex_custom_legacy_scene_name
              if codex_custom_legacy_text_input_active?
                CodexCustomLegacyInput.emit("compat_text_input_confirm_triggered scene=#{scene_name} frame=#{codex_custom_legacy_frame_index} key=0x0d")
                return true
              end
              if codex_custom_legacy_title_context?
                CodexCustomLegacyInput.emit("customLegacyControls title_accept scene=#{scene_name}")
                return codex_custom_legacy_consume_title_accept(source)
              end
            end
            triggered
          ensure
            codex_custom_legacy_leave_input_guard(:trigger)
          end

          def repeat?(button)
            return false unless codex_custom_legacy_enter_input_guard(:repeat)
            return false if button == Input::C && codex_custom_legacy_should_block_confirm?
            codex_custom_legacy_button_codes(button).any? { |code| repeatex?(code) }
          ensure
            codex_custom_legacy_leave_input_guard(:repeat)
          end

          def press?(button)
            return codex_custom_legacy_raw_button_pressed?(button) unless codex_custom_legacy_enter_input_guard(:press)
            return false if button == Input::C && codex_custom_legacy_should_block_confirm?
            codex_custom_legacy_raw_button_pressed?(button)
          ensure
            codex_custom_legacy_leave_input_guard(:press)
          end
        end
      end
      end

      if CodexCustomLegacyInput.legacy_title_scene_hooks_enabled? && defined?(EventScene)
        CodexCustomLegacyInput.trace("customLegacyControls patching EventScene")
        class EventScene
          def update
            return if disposed?
            @codex_custom_legacy_eventscene_frames ||= 0
            @codex_custom_legacy_eventscene_frames += 1
            Graphics.update
            Input.update
            (@pictures + @picturesprites).each { |item| item.update }
            # A title adds its own things here: some are not sprites and some
            # are already gone.
            @usersprites.each { |item| item.update if item.is_a?(Sprite) && !item.disposed? }
            @onUpdate.trigger(self)
            if defined?(Input) && Input.respond_to?(:codex_custom_legacy_title_context?) &&
               Input.codex_custom_legacy_title_context? &&
               (@codex_custom_legacy_eventscene_frames % 60) == 0
              scene_name = Input.codex_custom_legacy_scene_name
              c_count = Input.count(Input::C) rescue -1
              c_pressed = Input.press?(Input::C) rescue false
              raw_pressed = Input.codex_custom_legacy_raw_button_pressed?(Input::C) rescue false
              CodexCustomLegacyInput.trace(
                "EventScene update frame=#{@codex_custom_legacy_eventscene_frames} scene=#{scene_name} count=#{c_count} press=#{c_pressed} raw=#{raw_pressed}"
              )
            end
            c_triggered = false
            Input.codex_custom_legacy_begin_title_polling! if Input.respond_to?(:codex_custom_legacy_begin_title_polling!)
            begin
              c_triggered = Input.trigger?(Input::C)
              if !c_triggered && Input.respond_to?(:codex_custom_legacy_force_title_accept?)
                c_triggered = Input.codex_custom_legacy_force_title_accept?
              end
            ensure
              Input.codex_custom_legacy_end_title_polling! if Input.respond_to?(:codex_custom_legacy_end_title_polling!)
            end
            if c_triggered
              @onCTrigger.trigger(self)
            end
            if Input.trigger?(Input::B)
              @onBTrigger.trigger(self)
            end
          end
        end
      end

      if CodexCustomLegacyInput.legacy_title_scene_hooks_enabled? && defined?(IntroEventScene)
        CodexCustomLegacyInput.trace("customLegacyControls patching IntroEventScene")
        class IntroEventScene
          alias codex_custom_legacy_openSplash openSplash unless method_defined?(:codex_custom_legacy_openSplash)
          alias codex_custom_legacy_splashUpdate splashUpdate unless method_defined?(:codex_custom_legacy_splashUpdate)

          def openSplash(scene,args)
            @codex_custom_legacy_auto_accept_frames = 0
            CodexCustomLegacyInput.trace("IntroEventScene openSplash scene=#{self.class}")
            codex_custom_legacy_openSplash(scene,args)
          end

          def splashUpdate(scene,args)
            @codex_custom_legacy_auto_accept_frames ||= 0
            @codex_custom_legacy_auto_accept_frames += 1
            codex_custom_legacy_splashUpdate(scene,args)
            if (@codex_custom_legacy_auto_accept_frames % 60) == 0
              pressed = Input.press?(Input::C) rescue false
              raw_pressed = Input.codex_custom_legacy_raw_button_pressed?(Input::C) rescue false
              CodexCustomLegacyInput.trace(
                "IntroEventScene splashUpdate frame=#{@codex_custom_legacy_auto_accept_frames} press=#{pressed} raw=#{raw_pressed}"
              )
            end
            accepted = false
            Input.codex_custom_legacy_begin_title_polling! if defined?(Input) && Input.respond_to?(:codex_custom_legacy_begin_title_polling!)
            begin
              if defined?(Input) && Input.respond_to?(:codex_custom_legacy_force_title_accept?)
                accepted = Input.codex_custom_legacy_force_title_accept?
              end
            ensure
              Input.codex_custom_legacy_end_title_polling! if defined?(Input) && Input.respond_to?(:codex_custom_legacy_end_title_polling!)
            end
            if accepted
              CodexCustomLegacyInput.emit("customLegacyControls splash_accept scene=#{self.class}")
              closeSplash(scene,args)
            elsif CodexCustomLegacyInput.debug_auto_accept_enabled? &&
                  @codex_custom_legacy_auto_accept_frames >= 15
              CodexCustomLegacyInput.emit("customLegacyControls splash_auto_accept scene=#{self.class}")
              closeSplash(scene,args)
            end
          end

          alias codex_custom_legacy_closeSplash closeSplash unless method_defined?(:codex_custom_legacy_closeSplash)

          def closeSplash(scene,args)
            CodexCustomLegacyInput.trace("IntroEventScene closeSplash scene=#{self.class}")
            codex_custom_legacy_closeSplash(scene,args)
          end
        end
      end

  if CodexCustomLegacyInput.legacy_title_scene_hooks_enabled? && defined?(Scene_Intro)
    CodexCustomLegacyInput.trace("customLegacyControls patching Scene_Intro")
    class Scene_Intro
      alias codex_custom_legacy_original_update update unless method_defined?(:codex_custom_legacy_original_update)
      alias codex_custom_legacy_original_wait wait unless method_defined?(:codex_custom_legacy_original_wait)

      def codex_custom_legacy_title_accept?
        accepted = Input.trigger?(Input::C)
        if !accepted && defined?(Input) && Input.respond_to?(:codex_custom_legacy_force_title_accept?)
          accepted = Input.codex_custom_legacy_force_title_accept?
        end
        if accepted
          CodexCustomLegacyInput.emit("customLegacyControls title_scene_accept scene=#{self.class}")
        end
        accepted
      rescue StandardError
        false
      end

      def update
        ret = 0
        @codex_custom_legacy_title_frames ||= 0
        loop do
          @screen.update
          Graphics.update
          Input.update
          @codex_custom_legacy_title_frames += 1
          Input.codex_custom_legacy_begin_title_polling! if Input.respond_to?(:codex_custom_legacy_begin_title_polling!)
          begin
            if Input.press?(Input::DOWN) &&
               Input.press?(Input::B) &&
               Input.press?(Input::CTRL)
              ret = 1
            elsif codex_custom_legacy_title_accept? || (defined?($mouse) && $mouse.leftClick?)
              ret = 2
            elsif CodexCustomLegacyInput.debug_auto_accept_enabled? &&
                  @codex_custom_legacy_title_frames >= 30
              CodexCustomLegacyInput.emit("customLegacyControls title_auto_accept scene=#{self.class}")
              ret = 2
            end
          ensure
            # This must run before closeTitle enters PokemonLoad synchronously.
            Input.codex_custom_legacy_end_title_polling! if Input.respond_to?(:codex_custom_legacy_end_title_polling!)
          end
          break if ret != 0
        end
        way_out = { 1 => :closeTitleDelete, 2 => :closeTitle }[ret]
        send(way_out) if way_out && respond_to?(way_out)
      end

      def wait(frames,advance=true)
        return false if @skip
        frames.times do
          Graphics.update
          Input.update
          Input.codex_custom_legacy_begin_title_polling! if Input.respond_to?(:codex_custom_legacy_begin_title_polling!)
          begin
            @skip = true if codex_custom_legacy_title_accept?
          ensure
            Input.codex_custom_legacy_end_title_polling! if Input.respond_to?(:codex_custom_legacy_end_title_polling!)
          end
        end
        true
      end
    end
  end

      if CodexCustomLegacyInput.legacy_title_scene_hooks_enabled? && defined?(GenTwoStyle)
    CodexCustomLegacyInput.trace("customLegacyControls patching GenTwoStyle")
    class GenTwoStyle
      alias codex_custom_legacy_original_wait wait unless method_defined?(:codex_custom_legacy_original_wait)

      def wait(frames,advance=true)
        return false if @skip
        @codex_custom_legacy_intro_wait_frames ||= 0
        frames.times do
          @currentFrame += 1 if advance
          Graphics.update
          Input.update
          @codex_custom_legacy_intro_wait_frames += 1
          accepted = false
          Input.codex_custom_legacy_begin_title_polling! if Input.respond_to?(:codex_custom_legacy_begin_title_polling!)
          begin
            accepted = Input.trigger?(Input::C)
            if !accepted && defined?(Input) && Input.respond_to?(:codex_custom_legacy_force_title_accept?)
              accepted = Input.codex_custom_legacy_force_title_accept?
            end
          ensure
            Input.codex_custom_legacy_end_title_polling! if Input.respond_to?(:codex_custom_legacy_end_title_polling!)
          end
          if accepted
            CodexCustomLegacyInput.emit("customLegacyControls gen2_intro_accept scene=#{self.class}")
            @skip = true
            break
          end
          if CodexCustomLegacyInput.debug_auto_accept_enabled? &&
             @codex_custom_legacy_intro_wait_frames >= 30
            CodexCustomLegacyInput.emit("customLegacyControls gen2_intro_auto_skip scene=#{self.class}")
            @skip = true
            break
          end
        end
        true
      end
    end
  end

  if CodexCustomLegacyInput.win32_screenshot_bridge_enabled?
  class Object
    if private_method_defined?(:pbScreenCapture) && !private_method_defined?(:codex_custom_legacy_original_pbScreenCapture)
      alias_method :codex_custom_legacy_original_pbScreenCapture, :pbScreenCapture
    end

    def pbScreenCapture
      capturefile = nil
      5000.times do |i|
        filename = if defined?(RTP) && RTP.respond_to?(:getSaveFileName)
          RTP.getSaveFileName(sprintf("capture%03d.bmp", i))
        else
          sprintf("capture%03d.bmp", i)
        end
        exists = defined?(safeExists?) ? safeExists?(filename) : FileTest.exist?(filename)
        next if exists
        capturefile = filename
        break
      end

      if capturefile && CodexCustomLegacyInput.write_screenshot(capturefile)
        pbSEPlay("expfull") if defined?(pbSEPlay) && FileTest.respond_to?(:audio_exist?) && FileTest.audio_exist?("Audio/SE/expfull")
        CodexCustomLegacyInput.emit("customLegacyControls screenshot path=#{capturefile}")
        return capturefile
      end

      if defined?(codex_custom_legacy_original_pbScreenCapture)
        return codex_custom_legacy_original_pbScreenCapture
      end
      nil
    end
    private :pbScreenCapture
  end
  end
end
"""

    private static let essentialsControlsPostload = """
    module CodexPokemonEssentialsTelemetry
      @enabled = ENV["MKXPZ_RGSS_TELEMETRY"] == "1"
      @samples = {}
      @last_flush_at = Time.now.to_f

      class << self
        def enabled?
          @enabled
        end

        def measure(bucket)
          return yield if !enabled?
          started = Time.now.to_f
          result = yield
          add(bucket, (Time.now.to_f - started) * 1000.0)
          flush_if_due
          result
        end

        def add(bucket, milliseconds)
          return if !enabled?
          stats = (@samples[bucket] ||= { :total => 0.0, :max => 0.0, :count => 0 })
          value = milliseconds.to_f
          stats[:total] += value
          stats[:max] = value if value > stats[:max]
          stats[:count] += 1
        end

        def increment(bucket)
          add(bucket, 1.0)
        end

        def flush_if_due
          return if !enabled?
          now = Time.now.to_f
          return if now - @last_flush_at < 5.0
          emit_summary
          @samples = {}
          @last_flush_at = now
        end

        def emit_summary
          payload = [
            "RGSS Ruby telemetry:",
            render_bucket("inputSnapshotMs"),
            render_bucket("inputDispatchMs"),
            render_bucket("playerUpdateMs"),
            render_bucket("sceneMapMs"),
            render_bucket("spritesetMs"),
            "titleAcceptTrigger=" + render_counter("titleAcceptTrigger")
          ].join(" ")
          if defined?(System) && System.respond_to?(:telemetry)
            System.telemetry(payload)
          elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
            MKXP.telemetry(payload)
          elsif defined?(MKXP) && MKXP.respond_to?(:puts)
            MKXP.puts(payload)
          elsif defined?(System) && System.respond_to?(:puts)
            System.puts(payload)
          else
            Kernel.puts(payload)
          end
        rescue StandardError
          nil
        end

        def render_bucket(bucket)
          stats = @samples[bucket] || { :total => 0.0, :max => 0.0, :count => 0 }
          average = stats[:count] > 0 ? (stats[:total] / stats[:count]) : 0.0
          bucket + "=" + format("%.3f", average) + "/" + format("%.3f", stats[:max])
        end

        def render_counter(bucket)
          stats = @samples[bucket] || { :total => 0.0, :max => 0.0, :count => 0 }
          stats[:count].to_i.to_s
        end
      end
    end

    module CodexPokemonEssentialsParity
      module_function

      CURRENT_SCHEMA_VERSION = 2
      LEGACY_QUICK_ACTION_DEFAULTS = {
        "Curar" => 0x41,
        "Vuelo" => 0x53,
        "Radar" => 0x44
      }
      RAW_KEY_ALIASES = {
        0x0D => [:RETURN, :RETURN2, :KP_ENTER],
        0x08 => [:BACKSPACE, :DELETE],
        0x10 => [:LSHIFT, :RSHIFT],
        0x11 => [:LCTRL, :RCTRL],
        0x12 => [:LALT, :RALT]
      }
      CORE_CODES = [0x08, 0x10, 0x0D, 0x1B, 0x25, 0x26, 0x27, 0x28, 0x57, 0x41, 0x53, 0x44, 0x74, 0x75, 0x76, 0x77, 0x78]

      def control_definitions
        [
          { :action => _INTL("Abajo"),           :button => Input::DOWN,  :default => 0x28, :fallbacks => [0x53, 0x28] },
          { :action => _INTL("Izquierda"),       :button => Input::LEFT,  :default => 0x25, :fallbacks => [0x41, 0x25] },
          { :action => _INTL("Derecha"),         :button => Input::RIGHT, :default => 0x27, :fallbacks => [0x44, 0x27] },
          { :action => _INTL("Arriba"),          :button => Input::UP,    :default => 0x26, :fallbacks => [0x57, 0x26] },
          { :action => _INTL("Aceptar"),         :button => Input::C,     :default => 0x0D, :fallbacks => [0x0D] },
          { :action => _INTL("Cancelar/Pausa"),  :button => Input::B,     :default => 0x1B, :fallbacks => [0x1B] },
          { :action => _INTL("Correr/Acción"),   :button => Input::A,     :default => 0x5A, :fallbacks => [0x10] },
          { :action => _INTL("Turbo"),           :button => nil,          :default => 0x12, :fallbacks => [] },
          { :action => _INTL("Obj. registrado"), :button => Input::F5,    :default => 0x74, :fallbacks => [] },
          { :action => _INTL("Desp. abajo"),     :button => Input::R,     :default => 0x22, :fallbacks => [] },
          { :action => _INTL("Desp. arriba"),    :button => Input::L,     :default => 0x21, :fallbacks => [] },
          { :action => _INTL("Curar"),           :button => Input::X,     :default => 0x43, :fallbacks => [] },
          { :action => _INTL("Vuelo"),           :button => Input::Y,     :default => 0x56, :fallbacks => [] },
          { :action => _INTL("Radar"),           :button => Input::Z,     :default => 0x52, :fallbacks => [] }
        ]
      end

      def definition_for_action(control_action)
        control_definitions.find { |definition| definition[:action] == control_action }
      end

      def definition_for_button(button)
        control_definitions.find { |definition| definition[:button] == button }
      end

      def fallback_codes_for_action(control_action)
        definition = definition_for_action(control_action)
        definition ? definition[:fallbacks].clone : []
      end

      def valid_key_code?(key_code)
        return false if key_code.nil?
        return Keys::CONTROLSLIST.values.include?(key_code.to_i) if defined?(Keys) && Keys.const_defined?(:CONTROLSLIST)
        key_code.to_i > 0
      end
    end

    if defined?(Keys)
      module Keys
        def self.control_definitions
          CodexPokemonEssentialsParity.control_definitions
        end

        def self.definition_for_action(control_action)
          CodexPokemonEssentialsParity.definition_for_action(control_action)
        end

        def self.definition_for_button(button)
          CodexPokemonEssentialsParity.definition_for_button(button)
        end

        def self.valid_key_code?(key_code)
          CodexPokemonEssentialsParity.valid_key_code?(key_code)
        end

        def self.fixed_fallback_codes(control_action)
          CodexPokemonEssentialsParity.fallback_codes_for_action(control_action)
        end

        def self.defaultControls
          return [] if !defined?(ControlConfig)
          control_definitions.map { |definition| ControlConfig.new(definition[:action], definition[:default]) }
        end

        def self.migrate_legacy_controls!(controls, schemaVersion=nil)
          schemaVersion = schemaVersion.to_i
          migrated = false
          if schemaVersion < CodexPokemonEssentialsParity::CURRENT_SCHEMA_VERSION
            controlMap = {}
            Array(controls).each do |control|
              next if !control || !control.respond_to?(:controlAction)
              controlMap[control.controlAction] = control
            end
            {
              _INTL("Curar") => 0x43,
              _INTL("Vuelo") => 0x56,
              _INTL("Radar") => 0x52
            }.each do |action, newCode|
              control = controlMap[action]
              next if !control || !control.respond_to?(:keyCode)
              next if control.keyCode.to_i != CodexPokemonEssentialsParity::LEGACY_QUICK_ACTION_DEFAULTS[action]
              control.keyCode = newCode
              migrated = true
            end
          end
          migrated
        end

        def self.normalize_controls(existingControls=nil)
          existingByAction = Hash.new { |hash, key| hash[key] = [] }
          Array(existingControls).each do |control|
            next if !control || !control.respond_to?(:controlAction)
            existingByAction[control.controlAction] << (control.respond_to?(:keyCode) ? control.keyCode.to_i : 0)
          end
          control_definitions.map do |definition|
            existingCodes = existingByAction[definition[:action]]
            keyCode = nil
            while existingCodes && !existingCodes.empty?
              candidate = existingCodes.shift.to_i
              next if candidate == 0 || !valid_key_code?(candidate)
              keyCode = candidate
              break
            end
            ControlConfig.new(definition[:action], keyCode || definition[:default])
          end
        end

        def self.controls_snapshot(controls=nil)
          Array(normalize_controls(controls)).map do |control|
            "#{control.controlAction}=#{control.keyName}(0x#{sprintf('%02X', control.keyCode.to_i)})"
          end.join(", ")
        end

        def self.getKeyName(keyCode)
          ret = CONTROLSLIST.index(keyCode)
          ret ? ret : (keyCode.to_i == 0 ? _INTL("Sin asignar") : "?")
        end

        def self.getKeyCode(keyName)
          ret = CONTROLSLIST[keyName]
          raise "¡La tecla #{keyName} ha dejado de existir! " if !ret
          ret
        end

        def self.detectKey
          begin
            Input.instance_variable_set(:@codex_parity_detect_all_keys, true) if defined?(Input)
            loop do
              Graphics.update
              Input.update
              for key_code in CONTROLSLIST.values.uniq
                return key_code if Input.respond_to?(:key_code_triggered?) && Input.key_code_triggered?(key_code)
              end
            end
          ensure
            Input.instance_variable_set(:@codex_parity_detect_all_keys, false) if defined?(Input)
          end
        end
      end
    end

    if defined?(PokemonSystem)
      class PokemonSystem
        attr_accessor :gameControls
        attr_accessor :controlSchemaVersion

        def normalizedGameControls(controls)
          normalized = defined?(Keys) && Keys.respond_to?(:normalize_controls) ? Keys.normalize_controls(controls) : Array(controls)
          if defined?(Keys) && Keys.respond_to?(:migrate_legacy_controls!)
            Keys.migrate_legacy_controls!(normalized, @controlSchemaVersion)
          end
          @controlSchemaVersion = CodexPokemonEssentialsParity::CURRENT_SCHEMA_VERSION
          normalized
        end

        def gameControls
          @gameControls = normalizedGameControls(@gameControls)
          @gameControls
        end

        def gameControls=(controls)
          @gameControls = normalizedGameControls(controls)
        end

        def getGameControlCodes(controlAction)
          ret = []
          for control in gameControls
            next if !control || !control.respond_to?(:controlAction)
            key_code = control.respond_to?(:keyCode) ? control.keyCode : nil
            next if !CodexPokemonEssentialsParity.valid_key_code?(key_code)
            ret.push(key_code.to_i) if control.controlAction == controlAction
          end
          ret.uniq
        end

        def getPrimaryGameControlCode(controlAction)
          code = getGameControlCodes(controlAction).first
          return code if code && code != 0
          definition = defined?(Keys) && Keys.respond_to?(:definition_for_action) ? Keys.definition_for_action(controlAction) : nil
          definition ? definition[:default].to_i : 0
        end

        def getPrimaryGameControlName(controlAction)
          return Keys.getKeyName(getPrimaryGameControlCode(controlAction)) if defined?(Keys) && Keys.respond_to?(:getKeyName)
          getPrimaryGameControlCode(controlAction).to_s
        end
        end
      end

      class Object
        if private_method_defined?(:pbScreenCapture) && !private_method_defined?(:codex_custom_legacy_original_pbScreenCapture)
          alias_method :codex_custom_legacy_original_pbScreenCapture, :pbScreenCapture
        end

        def pbScreenCapture
          capturefile = nil
          5000.times do |i|
            filename = if defined?(RTP) && RTP.respond_to?(:getSaveFileName)
              RTP.getSaveFileName(sprintf("capture%03d.bmp", i))
            else
              sprintf("capture%03d.bmp", i)
            end
            exists = defined?(safeExists?) ? safeExists?(filename) : FileTest.exist?(filename)
            next if exists
            capturefile = filename
            break
          end

          if capturefile && CodexCustomLegacyInput.write_screenshot(capturefile)
            pbSEPlay("expfull") if defined?(pbSEPlay) && FileTest.respond_to?(:audio_exist?) && FileTest.audio_exist?("Audio/SE/expfull")
            CodexCustomLegacyInput.emit("customLegacyControls screenshot path=#{capturefile}")
            return capturefile
          end

          if defined?(codex_custom_legacy_original_pbScreenCapture)
            return codex_custom_legacy_original_pbScreenCapture
          end
          nil
        end
        private :pbScreenCapture
      end

      module Input
        class << self
        unless method_defined?(:buttonToKeyOldFL) || private_method_defined?(:buttonToKeyOldFL)
          alias :buttonToKeyOldFL :buttonToKey if method_defined?(:buttonToKey) || private_method_defined?(:buttonToKey)
        end
        unless method_defined?(:update_control_snapshot_base) || private_method_defined?(:update_control_snapshot_base)
          alias :update_control_snapshot_base :update if method_defined?(:update) || private_method_defined?(:update)
        end
        unless method_defined?(:repeatcount_control_snapshot_base) || private_method_defined?(:repeatcount_control_snapshot_base)
          alias :repeatcount_control_snapshot_base :repeatcount if method_defined?(:repeatcount) || private_method_defined?(:repeatcount)
        end
        unless method_defined?(:releaseex_control_snapshot_base) || private_method_defined?(:releaseex_control_snapshot_base)
          alias :releaseex_control_snapshot_base :releaseex? if method_defined?(:releaseex?) || private_method_defined?(:releaseex?)
        end
        unless method_defined?(:triggerex_control_snapshot_base) || private_method_defined?(:triggerex_control_snapshot_base)
          alias :triggerex_control_snapshot_base :triggerex? if method_defined?(:triggerex?) || private_method_defined?(:triggerex?)
        end
        unless method_defined?(:codex_parity_base_raw_key_pressed) || private_method_defined?(:codex_parity_base_raw_key_pressed)
          alias :codex_parity_base_raw_key_pressed :codex_parity_raw_key_pressed if method_defined?(:codex_parity_raw_key_pressed) || private_method_defined?(:codex_parity_raw_key_pressed)
        end

        def codex_parity_frame_token
          return Graphics.frame_count if defined?(Graphics) && Graphics.respond_to?(:frame_count)
          0
        rescue StandardError
          0
        end

        def codex_parity_consumed_codes
          token = codex_parity_frame_token
          if @codex_parity_consumed_codes_token != token
            @codex_parity_consumed_codes_token = token
            @codex_parity_consumed_codes = {}
          end
          @codex_parity_consumed_codes ||= {}
        end

        def codex_parity_merged_codes(*groups)
          ret = []
          groups.flatten.each do |item|
            next if item.nil?
            code = item.to_i
            next if code <= 0
            ret.push(code) if !ret.include?(code)
          end
          ret
        end

        def codex_parity_legacy_item_to_key_code(item)
          return nil if item.nil?
          return item.to_i if item.is_a?(Numeric)
          if defined?(Scancodes) && item.is_a?(Symbol) && Scancodes::WIN32.key?(item)
            return Scancodes::WIN32[item].to_i
          end
          nil
        end

        def codex_parity_key_code_for(key)
          return key.to_i if key.is_a?(Numeric)
          if key.is_a?(Symbol) || key.is_a?(String)
            symbol = key.to_s.upcase.to_sym
            aliases = {
              :RETURN => 0x0D,
              :RETURN2 => 0x0D,
              :ENTER => 0x0D,
              :KP_ENTER => 0x0D,
              :BACKSPACE => 0x08,
              :DELETE => 0x08,
              :ESCAPE => 0x1B,
              :ESC => 0x1B,
              :LEFT => 0x25,
              :UP => 0x26,
              :RIGHT => 0x27,
              :DOWN => 0x28
            }
            return aliases[symbol] if aliases.key?(symbol)
            if defined?(Scancodes) && Scancodes.const_defined?(:WIN32) && Scancodes::WIN32.key?(symbol)
              return Scancodes::WIN32[symbol].to_i
            end
          end
          key.to_i
        rescue StandardError
          0
        end

        def codex_parity_emit_text_input_trigger(code)
          return unless codex_parity_text_input_active?
          return unless defined?(RunnerRuby18TextInputCompat) && RunnerRuby18TextInputCompat.respond_to?(:emit)
          scene_name = ($scene && $scene.class) ? $scene.class.name.to_s : ""
          if code.to_i == 0x0D
            RunnerRuby18TextInputCompat.emit("compat_text_input_confirm_triggered scene=#{scene_name} key=0x0d")
          elsif code.to_i == 0x08
            RunnerRuby18TextInputCompat.emit("compat_text_input_backspace_triggered scene=#{scene_name} key=0x08")
          end
        rescue StandardError
        end

        def codex_parity_special_button_codes(button)
          case button
          when Input::SHIFT then [0x10]
          when Input::CTRL then [0x11]
          when Input::ALT then [0x12]
          when Input::F6 then [0x75]
          when Input::F7 then [0x76]
          when Input::F8 then [0x77]
          when Input::F9 then [0x78]
          else []
          end
        end

        def codex_parity_text_input_active?
          return false unless defined?(RunnerRuby18TextInputCompat)
          return false unless RunnerRuby18TextInputCompat.respond_to?(:text_input_active?)
          RunnerRuby18TextInputCompat.text_input_active?
        rescue StandardError
          false
        end

        def codex_parity_text_input_button_codes(button)
          case button
          when Input::DOWN then [0x28]
          when Input::LEFT then [0x25]
          when Input::RIGHT then [0x27]
          when Input::UP then [0x26]
          when Input::C then [0x0D]
          when Input::B then [0x08, 0x1B]
          when Input::SHIFT then [0x10]
          when Input::CTRL then [0x11]
          when Input::ALT then [0x12]
          when Input::F6 then [0x75]
          when Input::F7 then [0x76]
          when Input::F8 then [0x77]
          when Input::F9 then [0x78]
          else []
          end
        end

        def codex_parity_ensure_controls
          if defined?(PokemonSystem) && !$PokemonSystem
            $PokemonSystem = PokemonSystem.new
          end
          if $PokemonSystem && $PokemonSystem.respond_to?(:gameControls)
            $PokemonSystem.gameControls
          end
          $PokemonSystem
        end

        def codex_parity_trackable_codes
          codex_parity_ensure_controls
          if @codex_parity_detect_all_keys && defined?(Keys) && Keys.const_defined?(:CONTROLSLIST)
            return codex_parity_merged_codes(Keys::CONTROLSLIST.values.uniq)
          end
          configured_codes = []
          if $PokemonSystem && $PokemonSystem.respond_to?(:gameControls)
            configured_codes = $PokemonSystem.gameControls.map { |control| control.respond_to?(:keyCode) ? control.keyCode.to_i : nil }
          end
          active_codes = []
          if @codex_parity_raw_repeat_counts
            @codex_parity_raw_repeat_counts.each do |key_code, count|
              active_codes << key_code.to_i if count.to_i > 0
            end
          end
          codex_parity_merged_codes(
            CodexPokemonEssentialsParity::CORE_CODES,
            CodexPokemonEssentialsParity.control_definitions.map { |definition| [definition[:default], definition[:fallbacks]] },
            configured_codes,
            active_codes
          )
        end

        def codex_parity_raw_states
          return codex_parity_raw_key_states if respond_to?(:codex_parity_raw_key_states)
          return raw_key_states if respond_to?(:raw_key_states)
          return MKXP.raw_key_states if defined?(MKXP) && MKXP.respond_to?(:raw_key_states)
          nil
        rescue StandardError
          nil
        end

        def codex_parity_raw_symbol_pressed?(states, symbol)
          return false if !states || !defined?(Scancodes)
          scan = Scancodes::SDL[symbol]
          return false if !scan || scan == 0
          !!states[scan]
        rescue StandardError
          false
        end

        def codex_parity_raw_key_pressed?(key_code, states=nil)
          code = key_code.to_i
          return false if code <= 0
          if defined?(RunnerRuby18TextInputCompat) &&
             RunnerRuby18TextInputCompat.respond_to?(:suppress_raw_key?) &&
             RunnerRuby18TextInputCompat.suppress_raw_key?(code)
            return false
          end
          states ||= codex_parity_raw_states
          pressed = false
          if defined?(common_keystate)
            pressed ||= common_keystate(code) != 0
          elsif respond_to?(:repeatcount_control_snapshot_base)
            pressed ||= repeatcount_control_snapshot_base(code) > 0
          end
          if !pressed && respond_to?(:codex_parity_base_raw_key_pressed)
            pressed ||= codex_parity_base_raw_key_pressed(code, states)
          end
          aliases = CodexPokemonEssentialsParity::RAW_KEY_ALIASES[code]
          if !pressed && aliases
            aliases.each do |symbol|
              pressed ||= codex_parity_raw_symbol_pressed?(states, symbol)
            end
          end
          pressed
        rescue StandardError
          false
        end

        def codex_parity_ensure_legacy_state_storage
          @stateUpdated ||= Array.new(256, false)
          @keystate ||= Array.new(256, 0)
          @triggerstate ||= Array.new(256, false)
          @releasestate ||= Array.new(256, false)
        end

        def codex_parity_refresh_input_snapshot
          snapshot_started = Time.now.to_f
          states = codex_parity_raw_states
          previous_counts = @codex_parity_raw_repeat_counts || {}
          previous_pressed = @codex_parity_raw_pressed || {}
          current_pressed = {}
          current_triggered = {}
          current_released = {}
          current_counts = {}
          for key_code in codex_parity_trackable_codes
            pressed = codex_parity_raw_key_pressed?(key_code, states)
            current_pressed[key_code] = pressed
            current_triggered[key_code] = pressed && !previous_pressed[key_code]
            current_released[key_code] = !pressed && !!previous_pressed[key_code]
            current_counts[key_code] = pressed ? previous_counts[key_code].to_i + 1 : 0
          end
          @codex_parity_raw_pressed = current_pressed
          @codex_parity_raw_triggered = current_triggered
          @codex_parity_raw_released = current_released
          @codex_parity_raw_repeat_counts = current_counts
          @codex_parity_raw_snapshot_ready = true
          CodexPokemonEssentialsTelemetry.add("inputSnapshotMs", (Time.now.to_f - snapshot_started) * 1000.0)
        end

        def getstate(key)
          codex_parity_raw_key_pressed?(codex_parity_key_code_for(key))
        end

        def updateKeyState(index)
          code = codex_parity_key_code_for(index)
          return if code < 0 || code >= 256
          codex_parity_ensure_legacy_state_storage
          return if @stateUpdated[code]
          pressed = codex_parity_raw_key_pressed?(code)
          previous = @keystate[code].to_i
          @triggerstate[code] = pressed && previous == 0
          @releasestate[code] = !pressed && previous > 0
          @keystate[code] = pressed ? previous + 1 : 0
          @stateUpdated[code] = true
          codex_parity_emit_text_input_trigger(code) if @triggerstate[code]
        end

        def update
          update_control_snapshot_base if respond_to?(:update_control_snapshot_base)
          codex_parity_refresh_input_snapshot
          dispatch_started = Time.now.to_f
          codex_parity_ensure_legacy_state_storage
          if @stateUpdated.respond_to?(:fill)
            @stateUpdated.fill(false)
          else
            0.upto(255) { |index| @stateUpdated[index] = false }
          end
          for key_code in codex_parity_trackable_codes
            code = key_code.to_i
            next if code < 0 || code >= 256
            next if @keystate[code].to_i <= 0 && !codex_parity_raw_triggered_for_code?(code) && !codex_parity_raw_released_for_code?(code)
            updateKeyState(code)
          end
          CodexPokemonEssentialsTelemetry.add("inputDispatchMs", (Time.now.to_f - dispatch_started) * 1000.0)
          CodexPokemonEssentialsTelemetry.flush_if_due
        end

        def repeatcount(key)
          code = codex_parity_key_code_for(key)
          return 0 if code < 0 || code >= 256
          updateKeyState(code)
          @keystate[code].to_i
        end

        def releaseex?(key)
          code = codex_parity_key_code_for(key)
          return false if code < 0 || code >= 256
          updateKeyState(code)
          @releasestate[code] == true
        end

        def triggerex?(key)
          code = codex_parity_key_code_for(key)
          return false if code < 0 || code >= 256
          updateKeyState(code)
          @triggerstate[code] == true
        end

        def repeatex?(key)
          count = repeatcount(key)
          count == 1 || (count > 20 && (count & 1) == 0)
        end

        def pressex?(key)
          repeatcount(key) > 0
        end

        def codex_parity_raw_repeat_count_for_code(key_code)
          return 0 if !@codex_parity_raw_repeat_counts
          @codex_parity_raw_repeat_counts[key_code.to_i].to_i
        end

        def codex_parity_raw_pressed_for_code?(key_code)
          return false if !@codex_parity_raw_snapshot_ready
          !!@codex_parity_raw_pressed[key_code.to_i]
        end

        def codex_parity_raw_triggered_for_code?(key_code)
          return false if !@codex_parity_raw_snapshot_ready
          !!@codex_parity_raw_triggered[key_code.to_i]
        end

        def codex_parity_raw_released_for_code?(key_code)
          return false if !@codex_parity_raw_snapshot_ready
          !!@codex_parity_raw_released[key_code.to_i]
        end

        def codex_parity_minimum_positive_count(codes)
          counts = Array(codes).map { |code| codex_parity_raw_repeat_count_for_code(code) }.find_all { |count| count > 0 }
          return 0 if counts.empty?
          counts.min
        end

        def codex_parity_consume_codes!(codes)
          storage = codex_parity_consumed_codes
          Array(codes).each do |code|
            code = code.to_i
            storage[code] = true if code > 0
          end
        end

        def codex_parity_legacy_button_codes(button)
          return [] if !respond_to?(:buttonToKeyOldFL)
          legacy = buttonToKeyOldFL(button)
          codex_parity_merged_codes(Array(legacy).map { |item| codex_parity_legacy_item_to_key_code(item) })
        end

        def codex_parity_configured_action_codes(controlAction)
          codex_parity_ensure_controls
          return [] if !$PokemonSystem || !$PokemonSystem.respond_to?(:getGameControlCodes)
          codex_parity_merged_codes($PokemonSystem.getGameControlCodes(controlAction))
        end

        def codex_parity_action_codes(controlAction)
          codex_parity_merged_codes(
            codex_parity_configured_action_codes(controlAction),
            CodexPokemonEssentialsParity.fallback_codes_for_action(controlAction)
          )
        end

        def codex_parity_key_code_triggered?(key_code)
          code = key_code.to_i
          return false if code <= 0
          return false if codex_parity_consumed_codes[code]
          codex_parity_raw_triggered_for_code?(code) || repeatcount(code) == 1
        end

        def buttonToKey(button)
          if codex_parity_text_input_active?
            return codex_parity_text_input_button_codes(button)
          end
          definition = CodexPokemonEssentialsParity.definition_for_button(button)
          return codex_parity_action_codes(definition[:action]) if definition
          special = codex_parity_special_button_codes(button)
          return special if special.length > 0
          codex_parity_legacy_button_codes(button)
        end

        def count(button)
          codex_parity_minimum_positive_count(buttonToKey(button))
        end

        def release?(button)
          buttons = buttonToKey(button)
          return false if buttons.any? { |key_code| codex_parity_raw_pressed_for_code?(key_code) }
          buttons.any? { |key_code| codex_parity_raw_released_for_code?(key_code) }
        end

        def trigger?(button)
          triggered = buttonToKey(button).any? { |key_code| codex_parity_key_code_triggered?(key_code) }
          if triggered && button == Input::C
            scene_name = ($scene && $scene.class) ? $scene.class.name.to_s : ""
            if scene_name.downcase.include?("title")
              CodexPokemonEssentialsTelemetry.increment("titleAcceptTrigger")
            end
          end
          triggered
        end

        def repeat?(button)
          buttonToKey(button).any? do |key_code|
            count = codex_parity_raw_repeat_count_for_code(key_code)
            count == 1 || (count > 20 && (count & 1) == 0)
          end
        end

        def press?(button)
          count(button) > 0
        end

        def key_code_triggered?(keyCode)
          codex_parity_key_code_triggered?(codex_parity_key_code_for(keyCode))
        end

        def action_count(controlAction)
          codex_parity_minimum_positive_count(codex_parity_action_codes(controlAction))
        end

        def action_trigger?(controlAction, consume=false)
          codes = codex_parity_action_codes(controlAction)
          triggered = codes.any? { |key_code| codex_parity_key_code_triggered?(key_code) }
          codex_parity_consume_codes!(codes) if triggered && consume
          triggered
        end

        def primary_action_trigger?(controlAction, consume=false)
          codes = codex_parity_configured_action_codes(controlAction)
          return false if codes.length == 0
          triggered = codex_parity_key_code_triggered?(codes[0])
          codex_parity_consume_codes!([codes[0]]) if triggered && consume
          triggered
        end

        def configured_action_trigger?(controlAction, consume=false)
          codes = codex_parity_configured_action_codes(controlAction)
          triggered = codes.any? { |key_code| codex_parity_key_code_triggered?(key_code) }
          codex_parity_consume_codes!(codes) if triggered && consume
          triggered
        end

        def action_repeat?(controlAction)
          codex_parity_action_codes(controlAction).any? do |key_code|
            count = codex_parity_raw_repeat_count_for_code(key_code)
            count == 1 || (count > 20 && (count & 1) == 0)
          end
        end

        def action_press?(controlAction)
          action_count(controlAction) > 0
        end

        def tracked_raw_state_snapshot
          configured_codes = []
          if $PokemonSystem && $PokemonSystem.respond_to?(:gameControls)
            configured_codes = $PokemonSystem.gameControls.map { |control| control.respond_to?(:keyCode) ? control.keyCode.to_i : nil }
          end
          active_codes = []
          if @codex_parity_raw_repeat_counts
            @codex_parity_raw_repeat_counts.each do |key_code, count|
              active_codes << key_code.to_i if count.to_i > 0
            end
          end
          codes = codex_parity_merged_codes(CodexPokemonEssentialsParity::CORE_CODES, configured_codes, active_codes).sort
          codes.map do |key_code|
            key_name = defined?(Keys) && Keys.respond_to?(:getKeyName) ? Keys.getKeyName(key_code) : key_code.to_s
            key_name.to_s + "=" + codex_parity_raw_repeat_count_for_code(key_code).to_s
          end.join(" ")
        end
      end

      # The arrows being held, the last one pressed first.
      def self.codex_parity_held_arrows
        arrows = [Input::DOWN, Input::LEFT, Input::RIGHT, Input::UP].map { |arrow| [count(arrow), arrow] }
        arrows.select { |frames, _arrow| frames > 0 }.sort.map { |_frames, arrow| arrow }
      end

      # The last arrow pressed wins, and two opposite ones cancel each other.
      def self.dir4
        opposites = [[Input::DOWN, Input::UP], [Input::LEFT, Input::RIGHT]]
        return 0 if opposites.any? { |pair| pair.all? { |arrow| press?(arrow) } }
        codex_parity_held_arrows.first || 0
      end

      # Directions are the keys of a numeric pad, where a diagonal is next to
      # the arrow above or below it.
      def self.dir8
        held = codex_parity_held_arrows
        return 0 if held.length == 2 && held[0] + held[1] == Input::DOWN + Input::UP
        vertical = held.find { |arrow| arrow == Input::DOWN || arrow == Input::UP }
        horizontal = held.find { |arrow| arrow == Input::LEFT || arrow == Input::RIGHT }
        return vertical || horizontal || 0 unless vertical && horizontal
        horizontal == Input::LEFT ? vertical - 1 : vertical + 1
      end
    end

    if defined?(Spriteset_Map)
      class Spriteset_Map
        unless method_defined?(:codex_essentials_telemetry_base_update)
          alias :codex_essentials_telemetry_base_update :update

          def update(*args)
            CodexPokemonEssentialsTelemetry.measure("spritesetMs") do
              codex_essentials_telemetry_base_update(*args)
            end
          end
        end
      end
    end
    """

    private static let certifiedLegacyWalkRunPostload = """
    # Patch: certified_legacy_walk_run_input_v1
    # Targets: Pokemon Iberia, Pokemon Titan and Pokemon Opalo certified
    # profiles only. Their original Walk_Run scripts bind running to Input::C,
    # while the native macOS control layer exposes Shift as Input::A. Preserve
    # the original C/Z action and every game-specific speed/terrain rule, but
    # also let the advertised run action reach the existing movement code.
    profile = ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s
    if defined?(Game_Player) &&
       ["pokemon_iberia", "pokemon_titan", "pokemon_opalo"].include?(profile)
      class Game_Player
        def codex_certified_run_input_active?
          action = defined?(Input::A) && Input.press?(Input::A)
          confirm = defined?(Input::C) && Input.press?(Input::C)
          action || confirm
        rescue Exception
          false
        end

        # Nobody runs without the shoes, on a vehicle or while an event moves
        # the player.
        def codex_certified_run_on_foot?
          progress = $PokemonGlobal
          return false if !progress || !progress.runningShoes
          return false if pbMapInterpreterRunning? || @move_route_forcing
          [:diving, :surfing, :bicycle].all? { |vehicle| !progress.send(vehicle) }
        end

        def pbCanRun?
          return false unless codex_certified_run_on_foot?
          terrain = pbGetTerrainTag
          if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_opalo"
            return false if ($game_temp && $game_temp.in_menu) || PBTerrain.onlyWalk?(terrain)
            return $PokemonGlobal.runtoggle if $PokemonSystem && $PokemonSystem.runstyle == 1
          elsif [PBTerrain::TallGrass, PBTerrain::Ice].include?(terrain)
            return false
          end
          codex_certified_run_input_active?
        end
      end
    end
    """

    private static let essentialsWalkRunPostload = """
    if defined?(Game_Player)
      class Game_Player
        unless method_defined?(:codex_essentials_walk_run_base_update)
          alias :codex_essentials_walk_run_base_update :update
        end

        def pbRunInputActive?
          action_active = Input.respond_to?(:action_press?) ? Input.action_press?(_INTL("Correr/Acción")) : Input.press?(Input::C)
          return action_active if !$PokemonSystem || $PokemonSystem.runstyle != 1
          return ($PokemonGlobal && $PokemonGlobal.runtoggle) || action_active
        end

        def pbRunBlockReason(run_input=nil)
          run_input = pbRunInputActive? if run_input.nil?
          return "no_input" if !run_input
          return "menu" if $game_temp && $game_temp.in_menu
          terrain = pbGetTerrainTag
          return "interpreter" if pbMapInterpreterRunning?
          return "move_route" if @move_route_forcing
          return "pokemon_global_missing" if !$PokemonGlobal
          return "running_shoes" if !$PokemonGlobal.runningShoes
          return "diving" if $PokemonGlobal.diving
          return "surfing" if $PokemonGlobal.surfing
          return "bicycle" if $PokemonGlobal.bicycle
          return "only_walk_terrain" if PBTerrain.onlyWalk?(terrain)
          nil
        end

        def pbCanRun?
          pbRunBlockReason.nil?
        end

        def update
          CodexPokemonEssentialsTelemetry.measure("playerUpdateMs") do
            codex_essentials_walk_run_base_update
          end
        end
      end
    end
    """

    /// The map is the game's own. This only adds the two actions of the
    /// control layer that the game does not know by those names.
    private static let essentialsSceneMapPostload = """
    if defined?(Scene_Map)
      class Scene_Map
        unless method_defined?(:codex_scene_map_base_update)
          alias :codex_scene_map_base_update :update

          def update(*args)
            wants_run_switch = codex_scene_map_wants_run_switch?
            codex_scene_map_ask_for_registered_item
            before = $PokemonGlobal.runtoggle if wants_run_switch
            CodexPokemonEssentialsTelemetry.measure("sceneMapMs") do
              codex_scene_map_base_update(*args)
            end
            # The game may have switched it already with the same key.
            if wants_run_switch && $PokemonGlobal && $PokemonGlobal.runtoggle == before
              $PokemonGlobal.runtoggle = !before
            end
          end
        end

        def codex_scene_map_ask_for_registered_item
          return unless $PokemonTemp && Input.respond_to?(:primary_action_trigger?)
          return unless Input.primary_action_trigger?(_INTL("Obj. registrado"))
          $PokemonTemp.keyItemCalling = true unless pbMapInterpreterRunning? || $game_player.moving?
        end

        def codex_scene_map_wants_run_switch?
          return false unless $PokemonGlobal && $PokemonSystem && $PokemonSystem.runstyle == 1
          return false if !Input.respond_to?(:configured_action_trigger?) || pbMapInterpreterRunning?
          Input.configured_action_trigger?(_INTL("Correr/Acción")) ? true : false
        end
      end
    end
    """

    private static let essentialsTurboPostload = """
    module Input
      unless defined?(update_turbo_controls)
        class << self
          alias update_turbo_controls update
        end
      end

      def self.update
        update_turbo_controls
        if $CanToggle && respond_to?(:action_trigger?) && action_trigger?(_INTL("Turbo"))
          $GameSpeed += 1
          $GameSpeed = 0 if $GameSpeed >= SPEEDUP_STAGES.size
          $buttonframes = 0
        end
      end
    end
    """

    private static let certificationSceneProbePostload = """
    if (ENV["RPGMR_CERTIFICATION_STRICT"] == "1" || ENV["RPGMR_GAMEPLAY_HARNESS"] == "1") && defined?(Graphics)
      module CodexCertificationSceneProbe
        @next_emit_frame = nil
        @last_frame = nil
        @last_scene_class = nil
        @last_map_id = nil

        module_function

        def current_scene_class
          if defined?(SceneManager) && SceneManager.respond_to?(:scene) && SceneManager.scene
            SceneManager.scene.class
          elsif defined?($scene) && $scene
            $scene.class
          end
        rescue Exception
          nil
        end

        def current_map_id
          defined?($game_map) && $game_map && $game_map.respond_to?(:map_id) ? $game_map.map_id : 0
        rescue Exception
          0
        end

        def snapshot(scene_class, map)
          scene = scene_class ? scene_class.to_s : "unknown"
          player = if defined?($game_player) && $game_player && $game_player.respond_to?(:x) && $game_player.respond_to?(:y)
                     "#{$game_player.x},#{$game_player.y}"
                   else
                     "unknown"
                   end
          [scene, map, player]
        rescue Exception
          ["unknown", 0, "unknown"]
        end

        def emit(phase, state)
          scene, map, player = state
          line = "[[RPGMR_GAMEPLAY_SCENE]] phase=#{phase} scene=#{scene} map=#{map} player=#{player}"
          if defined?(System) && System.respond_to?(:telemetry)
            System.telemetry(line)
          elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
            MKXP.telemetry(line)
          elsif defined?(System) && System.respond_to?(:puts)
            System.puts(line)
          elsif defined?(MKXP) && MKXP.respond_to?(:puts)
            MKXP.puts(line)
          else
            Kernel.puts(line)
          end
        rescue Exception
        end

        def tick
          frame = Graphics.respond_to?(:frame_count) ? Graphics.frame_count.to_i : 0
          scene_class = current_scene_class
          map_id = current_map_id
          changed = scene_class != @last_scene_class || map_id != @last_map_id
          frame_reset = !@last_frame.nil? && frame < @last_frame
          due = @next_emit_frame.nil? || frame_reset || frame >= @next_emit_frame
          @last_frame = frame
          return unless changed || due

          frame_rate = Graphics.respond_to?(:frame_rate) ? Graphics.frame_rate.to_i : 40
          frame_rate = 40 if frame_rate <= 0
          @next_emit_frame = frame + frame_rate * 5
          @last_scene_class = scene_class
          @last_map_id = map_id
          emit(changed ? "scene_change" : "sample", snapshot(scene_class, map_id))
        rescue Exception
        end
      end

      class << Graphics
        unless method_defined?(:codex_certification_scene_probe_update)
          alias codex_certification_scene_probe_update update
          def update(*args)
            result = codex_certification_scene_probe_update(*args)
            CodexCertificationSceneProbe.tick
            result
          end
        end
      end
    end
    """

    private static let gameplayHarnessMenuGuardPostload = """
    if ENV["RPGMR_GAMEPLAY_HARNESS"] == "1"
      module CodexGameplayHarnessMenuGuard
        MARKER = "[[RPGMR_GAMEPLAY_MENU]]"

        class << self
          def command_label(command)
            value = command.is_a?(Array) ? command[0] : command
            value.to_s
          rescue Exception
            ""
          end

          def normalize(command)
            command_label(command).strip.downcase
          rescue Exception
            ""
          end

          def save_index(commands)
            commands.each_with_index do |command, index|
              return index if normalize(command) =~ /\\A(?:guardar|save)\\z/i
            end
            nil
          rescue Exception
            nil
          end

          def exit_command?(command)
            normalize(command) =~ /(?:salir|cerrar.*juego|exit|quit)/i ? true : false
          rescue Exception
            false
          end

          def preselect(index)
            if defined?($PokemonTemp) && $PokemonTemp && $PokemonTemp.respond_to?(:menuLastChoice=)
              $PokemonTemp.menuLastChoice = index
            end
            if defined?($game_temp) && $game_temp && $game_temp.respond_to?(:menu_last_choice=)
              $game_temp.menu_last_choice = index
            end
          rescue Exception
          end

          def emit(action, index, command)
            label = command_label(command)
            line = "#{MARKER} action=#{action} index=#{index} command=#{label.gsub(/\\s+/, "_")}"
            if defined?(System) && System.respond_to?(:telemetry)
              System.telemetry(line)
            elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
              MKXP.telemetry(line)
            elsif defined?(System) && System.respond_to?(:puts)
              System.puts(line)
            elsif defined?(MKXP) && MKXP.respond_to?(:puts)
              MKXP.puts(line)
            else
              Kernel.puts(line)
            end
          rescue Exception
          end

          def install(klass)
            return unless klass && klass.method_defined?(:pbShowCommands)
            return if klass.method_defined?(:codex_gameplay_harness_unguarded_show_commands)
            klass.class_eval do
              alias_method :codex_gameplay_harness_unguarded_show_commands, :pbShowCommands
              define_method(:pbShowCommands) do |commands, *args|
                save_index = CodexGameplayHarnessMenuGuard.save_index(commands)
                unless save_index.nil?
                  CodexGameplayHarnessMenuGuard.preselect(save_index)
                  CodexGameplayHarnessMenuGuard.emit("preselect_save", save_index, commands[save_index])
                end
                selected = codex_gameplay_harness_unguarded_show_commands(commands, *args)
                if selected && selected.to_i >= 0 &&
                   CodexGameplayHarnessMenuGuard.exit_command?(commands[selected.to_i])
                  CodexGameplayHarnessMenuGuard.emit("blocked_exit", selected.to_i, commands[selected.to_i])
                  -1
                else
                  selected
                end
              end
            end
          end

          def install_dp_pause_menu(klass)
            return unless klass && klass.method_defined?(:main)
            return if klass.method_defined?(:codex_gameplay_harness_unguarded_main)
            klass.class_eval do
              alias_method :codex_gameplay_harness_unguarded_main, :main
              define_method(:main) do |*args|
                commands = instance_variable_get(:@options)
                save_index = commands.is_a?(Array) ? CodexGameplayHarnessMenuGuard.save_index(commands) : nil
                unless save_index.nil?
                  instance_variable_set(:@option, save_index)
                  if defined?($PokemonGlobal) && $PokemonGlobal && $PokemonGlobal.respond_to?(:last_menu_index=)
                    $PokemonGlobal.last_menu_index = save_index
                  end
                  sprites = instance_variable_get(:@sprites)
                  selector = sprites["sel"] if sprites.respond_to?(:[])
                  selector.y = 10 + (48 * save_index) if selector && selector.respond_to?(:y=)
                  CodexGameplayHarnessMenuGuard.emit("preselect_save", save_index, commands[save_index])
                end
                codex_gameplay_harness_unguarded_main(*args)
              end
            end
          end

          def watch(klass)
            install(klass)
            eigenclass = class << klass; self; end
            return if eigenclass.method_defined?(:codex_gameplay_harness_method_added)
            if eigenclass.method_defined?(:method_added)
              eigenclass.send(
                :alias_method,
                :codex_gameplay_harness_previous_method_added,
                :method_added
              )
            end
            eigenclass.send(:define_method, :codex_gameplay_harness_method_added) do |name|
              if respond_to?(:codex_gameplay_harness_previous_method_added, true)
                send(:codex_gameplay_harness_previous_method_added, name)
              end
              return unless name.to_sym == :pbShowCommands
              return if @codex_gameplay_harness_installing
              @codex_gameplay_harness_installing = true
              begin
                CodexGameplayHarnessMenuGuard.install(self)
              ensure
                @codex_gameplay_harness_installing = false
              end
            end
            eigenclass.send(
              :alias_method,
              :method_added,
              :codex_gameplay_harness_method_added
            )
          end

          def watch_dp_pause_menu(klass)
            install_dp_pause_menu(klass)
            eigenclass = class << klass; self; end
            return if eigenclass.method_defined?(:codex_gameplay_harness_dp_method_added)
            if eigenclass.method_defined?(:method_added)
              eigenclass.send(
                :alias_method,
                :codex_gameplay_harness_dp_previous_method_added,
                :method_added
              )
            end
            eigenclass.send(:define_method, :codex_gameplay_harness_dp_method_added) do |name|
              if respond_to?(:codex_gameplay_harness_dp_previous_method_added, true)
                send(:codex_gameplay_harness_dp_previous_method_added, name)
              end
              return unless name.to_sym == :main
              return if @codex_gameplay_harness_dp_installing
              @codex_gameplay_harness_dp_installing = true
              begin
                CodexGameplayHarnessMenuGuard.install_dp_pause_menu(self)
              ensure
                @codex_gameplay_harness_dp_installing = false
              end
            end
            eigenclass.send(
              :alias_method,
              :method_added,
              :codex_gameplay_harness_dp_method_added
            )
          end
        end
      end

      class PokemonMenu_Scene; end unless defined?(PokemonMenu_Scene)
      class PokemonPauseMenu_Scene; end unless defined?(PokemonPauseMenu_Scene)
      class DP_PauseMenu; end unless defined?(DP_PauseMenu)
      CodexGameplayHarnessMenuGuard.watch(PokemonMenu_Scene)
      CodexGameplayHarnessMenuGuard.watch(PokemonPauseMenu_Scene)
      CodexGameplayHarnessMenuGuard.watch_dp_pause_menu(DP_PauseMenu)
    end
    """

    private static let gameplayHarnessAudioProbePostload = """
    if ENV["RPGMR_GAMEPLAY_HARNESS"] == "1" && defined?(Audio)
      module CodexGameplayHarnessAudioProbe
        MARKER = "[[RPGMR_GAMEPLAY_AUDIO]]"
        @emitted = {}

        class << self
          def audible_request?(args)
            filename = args[0]
            volume = args.length > 1 ? args[1].to_i : 100
            !filename.nil? && !filename.to_s.empty? && volume > 0
          rescue Exception
            false
          end

          def emit(kind)
            return if @emitted[kind]
            line = "#{MARKER} kind=#{kind} action=play accepted=true"
            if defined?(System) && System.respond_to?(:telemetry)
              System.telemetry(line)
            elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
              MKXP.telemetry(line)
            elsif defined?(System) && System.respond_to?(:puts)
              System.puts(line)
            elsif defined?(MKXP) && MKXP.respond_to?(:puts)
              MKXP.puts(line)
            else
              Kernel.puts(line)
            end
            @emitted[kind] = true
          rescue Exception
          end
        end
      end

      class << Audio
        if method_defined?(:bgm_play) && !method_defined?(:codex_gameplay_harness_original_bgm_play)
          alias codex_gameplay_harness_original_bgm_play bgm_play
          def bgm_play(*args)
            result = codex_gameplay_harness_original_bgm_play(*args)
            CodexGameplayHarnessAudioProbe.emit("bgm") if CodexGameplayHarnessAudioProbe.audible_request?(args)
            result
          end
        end

        if method_defined?(:bgs_play) && !method_defined?(:codex_gameplay_harness_original_bgs_play)
          alias codex_gameplay_harness_original_bgs_play bgs_play
          def bgs_play(*args)
            result = codex_gameplay_harness_original_bgs_play(*args)
            CodexGameplayHarnessAudioProbe.emit("bgs") if CodexGameplayHarnessAudioProbe.audible_request?(args)
            result
          end
        end

        if method_defined?(:me_play) && !method_defined?(:codex_gameplay_harness_original_me_play)
          alias codex_gameplay_harness_original_me_play me_play
          def me_play(*args)
            result = codex_gameplay_harness_original_me_play(*args)
            CodexGameplayHarnessAudioProbe.emit("me") if CodexGameplayHarnessAudioProbe.audible_request?(args)
            result
          end
        end

        if method_defined?(:se_play) && !method_defined?(:codex_gameplay_harness_original_se_play)
          alias codex_gameplay_harness_original_se_play se_play
          def se_play(*args)
            result = codex_gameplay_harness_original_se_play(*args)
            CodexGameplayHarnessAudioProbe.emit("se") if CodexGameplayHarnessAudioProbe.audible_request?(args)
            result
          end
        end
      end
    end
    """

    private static let startupMilestonesPostload = """
    module CodexStartupMilestones
      MARKER = "[[MKXPZ_MILESTONE]]"
      @first_frame_presented = false

      class << self
        def emit(name)
          payload = "#{MARKER} #{name}"
          if defined?(System) && System.respond_to?(:telemetry)
            System.telemetry(payload)
          elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
            MKXP.telemetry(payload)
          elsif defined?(System) && System.respond_to?(:puts)
            System.puts(payload)
          else
            Kernel.puts(payload)
          end
        rescue StandardError
          Kernel.puts(payload)
        end

        def mark_first_frame_presented
          return if @first_frame_presented
          @first_frame_presented = true
          emit("first_frame_presented")
        end
      end
    end

    CodexStartupMilestones.emit("scripts_bootstrap_started")

    if defined?(Graphics) && Graphics.respond_to?(:update)
      class << Graphics
        unless method_defined?(:codex_startup_milestones_original_update)
          alias_method :codex_startup_milestones_original_update, :update

          def update(*args, &block)
            result = codex_startup_milestones_original_update(*args, &block)
            CodexStartupMilestones.mark_first_frame_presented
            result
          end
        end
      end
    end
    """

    private static let pokefix = """
    # FGplay defaults for Pokemon Essentials games.
    # Loaded as a preload, before the game creates $PokemonSystem, so
    # in practice the gate below stays closed and nothing is defined (kept for
    # parity). With the gate open it provides: the screen zoom constant, a font
    # installer that installs nothing, a GameJolt login that always fails and an
    # empty autosave. Each part is independent of the others.
    if defined?($PokemonSystem) && !$PokemonSystem.nil?
      begin
        unless Object.const_defined?(:DEFAULTSCREENZOOM)
          Object.const_set(:DEFAULTSCREENZOOM, 0.5)
        end
      rescue StandardError
        nil
      end

      begin
        Object.const_set(:FontInstaller, Module.new) unless Object.const_defined?(:FontInstaller)
        if FontInstaller.is_a?(Module) && !FontInstaller.is_a?(Class)
          class << FontInstaller
            begin
              remove_method(:install)
            rescue NameError
              nil
            end

            def install
              nil
            end
          end
        end
      rescue StandardError
        nil
      end

      begin
        Object.const_set(:GameJolt, Module.new) unless Object.const_defined?(:GameJolt)
        if GameJolt.is_a?(Module) && !GameJolt.is_a?(Class)
          class << GameJolt
            begin
              remove_method(:login)
            rescue NameError
              nil
            end

            def login
              false
            end
          end
        end
      rescue StandardError
        nil
      end

      begin
        class Object
          begin
            remove_method(:autosave)
          rescue NameError
            nil
          end

          def autosave(*_fgplay_ignored)
            nil
          end
          private :autosave
        end
      rescue StandardError
        nil
      end
    end
    """

    private static let disableAutotiles = """
    # FGplay "Disable autotiles" switch.
    # Intentionally inert until the product decides what the switch should do
    # (question PM3). It is evaluated as a preload, before the game defines
    # Game_Map, so it must not create, wrap or otherwise touch Game_Map: a class
    # created this early could clash with the game's own superclass, and nothing
    # in RGSS, Essentials or the engine reads an "autotiles disabled" flag.
    # Loading it any number of times changes nothing.
    """

    private static let inoriTilemapFix = """
    # FGplay marker for the mega tileset tile cache.
    # The cache itself lives in inoritilemapfix_postload.rb; this
    # preload only declares InoriTilemapFix.enabled? (true). An existing module
    # keeps its other methods; a constant of any other kind is left alone.
    begin
      Object.const_set(:InoriTilemapFix, Module.new) unless Object.const_defined?(:InoriTilemapFix)
      if InoriTilemapFix.is_a?(Module) && !InoriTilemapFix.is_a?(Class)
        class << InoriTilemapFix
          begin
            remove_method(:enabled?)
          rescue NameError
            nil
          end

          def enabled?
            true
          end
        end
      end
    rescue StandardError
      nil
    end
    """

    private static let inoriTilemapFixPostload = """
    # FGplay tile cache for mega tilesets.
    # Essentials' CustomTilemap draws regular tiles (id 384 and up)
    # as sprites that show a window of the whole tileset. A tileset taller or
    # wider than the texture limit (Bitmap#mega?) cannot be shown that way, so for
    # those tilesets every regular tile sprite gets a bitmap of its own, one tile
    # in size. The bitmaps live in the game's @regularTileInfo array, so the game
    # disposes of them as usual. They are made on demand and, a few per frame,
    # ahead of time from the tiles of the current map.
    unless defined?(::FGplayMegaTileCache)
      module FGplayMegaTileCache
        FGPLAY_FIRST_REGULAR_ID = 384
        FGPLAY_CELLS_PER_STEP = 512
        FGPLAY_TILES_PER_STEP = 8
        FGPLAY_PROBE_SECONDS = 5.0

        @fgplay_prior = {}
        @fgplay_hidden = {}
        @fgplay_said = {}
        @fgplay_tallies = {}
        @fgplay_probed_at = {}

        class << self
          def fgplay_telemetry?
            ENV["MKXPZ_RGSS_TELEMETRY"] == "1"
          rescue StandardError
            false
          end

          def fgplay_report(message)
            return nil unless fgplay_telemetry?
            line = "RGSS Ruby telemetry: " + message
            queue = nil
            queue = ::System if defined?(::System) && ::System.respond_to?(:telemetry)
            queue ||= ::MKXP if defined?(::MKXP) && ::MKXP.respond_to?(:telemetry)
            if queue
              queue.telemetry(line)
            elsif defined?(::MKXP) && ::MKXP.respond_to?(:puts)
              ::MKXP.puts(line)
            elsif defined?(::System) && ::System.respond_to?(:puts)
              ::System.puts(line)
            else
              $stdout.puts(line)
            end
            nil
          rescue StandardError
            nil
          end

          def fgplay_report_once(tag, message)
            return nil unless fgplay_telemetry?
            return nil if @fgplay_said[tag]
            @fgplay_said[tag] = true
            fgplay_report(message)
          end

          def fgplay_ivar(object, name)
            object.instance_variable_defined?(name) ? object.instance_variable_get(name) : nil
          end

          def fgplay_mega?(tilemap)
            tileset = fgplay_ivar(tilemap, :@tileset)
            return false if tileset.nil? || !tileset.respond_to?(:mega?)
            tileset.mega? ? true : false
          rescue StandardError
            false
          end

          def fgplay_map_id
            return 0 unless defined?($game_map)
            current = $game_map
            return 0 if current.nil? || !current.respond_to?(:map_id)
            current.map_id.to_i
          rescue StandardError
            0
          end

          # Counters exist only while telemetry is on.
          def fgplay_tally(key, field)
            return nil unless fgplay_telemetry?
            counts = (@fgplay_tallies[key] ||= { "prewarmed" => 0, "hits" => 0, "misses" => 0 })
            counts[field] += 1
            nil
          end

          def fgplay_tally_of(key, field)
            counts = @fgplay_tallies[key]
            counts.nil? ? 0 : counts[field]
          end

          # Prewarm progress of one tilemap for (current map, tileset object).
          # It keeps ids, positions and flags only, never bitmaps.
          def fgplay_walk_state(tilemap)
            key = [fgplay_map_id, fgplay_ivar(tilemap, :@tileset).object_id]
            state = fgplay_ivar(tilemap, :@fgplay_megatile_walk)
            return state if !state.nil? && state["key"] == key
            state = { "key" => key, "x" => 0, "y" => 0, "z" => 0, "found" => {}, "order" => nil, "warmed" => false }
            tilemap.instance_variable_set(:@fgplay_megatile_walk, state)
            fgplay_report_once("applied " + key.join(" "),
                               "mega_tileset_patch_applied map_id=" + key[0].to_s + " tileset_id=" + key[1].to_s)
            state
          end

          def fgplay_discard(bitmap)
            bitmap.dispose if bitmap.respond_to?(:dispose)
            nil
          rescue StandardError
            nil
          end

          def fgplay_disposed?(bitmap)
            bitmap.respond_to?(:disposed?) && bitmap.disposed? ? true : false
          rescue StandardError
            false
          end

          # A new bitmap holding tile id, scaled to the tilemap's tile size.
          def fgplay_build_tile(tilemap, id)
            tileset = fgplay_ivar(tilemap, :@tileset)
            width = fgplay_ivar(tilemap, :@tileWidth).to_i
            height = fgplay_ivar(tilemap, :@tileHeight).to_i
            src_width = fgplay_ivar(tilemap, :@tileSrcWidth).to_i
            src_height = fgplay_ivar(tilemap, :@tileSrcHeight).to_i
            offset = id.to_i - FGPLAY_FIRST_REGULAR_ID
            source = ::Rect.new((offset % 8) * src_width, (offset / 8) * src_height, src_width, src_height)
            bitmap = ::Bitmap.new(width, height)
            drawn = false
            begin
              if width == src_width && height == src_height
                bitmap.blt(0, 0, tileset, source)
              else
                bitmap.stretch_blt(::Rect.new(0, 0, width, height), tileset, source)
              end
              drawn = true
            ensure
              fgplay_discard(bitmap) unless drawn
            end
            bitmap
          end

          def fgplay_store_tile(tilemap, id, key)
            bitmap = fgplay_build_tile(tilemap, id)
            stored = false
            begin
              cache = fgplay_ivar(tilemap, :@regularTileInfo)
              if cache.nil?
                cache = []
                tilemap.instance_variable_set(:@regularTileInfo, cache)
              end
              cache[id] = bitmap
              stored = true
            ensure
              fgplay_discard(bitmap) unless stored
            end
            fgplay_tally(key, "misses")
            bitmap
          end

          # CustomTilemap#getRegularTile with this cache in front of it.
          def fgplay_regular_tile(tilemap, sprite, id)
            return fgplay_call_prior(:getRegularTile, tilemap, [sprite, id], nil) unless fgplay_mega?(tilemap)
            key = fgplay_walk_state(tilemap)["key"]
            cache = fgplay_ivar(tilemap, :@regularTileInfo)
            bitmap = cache.nil? ? nil : cache[id]
            if bitmap && !fgplay_disposed?(bitmap)
              fgplay_tally(key, "hits")
            else
              cache[id] = nil if bitmap
              bitmap = fgplay_store_tile(tilemap, id, key)
            end
            sprite.bitmap = bitmap unless sprite.bitmap.equal?(bitmap)
            if sprite.respond_to?(:src_rect)
              frame = sprite.src_rect
              frame.set(0, 0, bitmap.width, bitmap.height) unless frame.nil?
            end
            nil
          end

          # CustomTilemap#update: one prewarm step, then the game's own update.
          def fgplay_tilemap_update(tilemap, args, block)
            fgplay_prewarm_step(tilemap)
            fgplay_call_prior(:update, tilemap, args, block)
          end

          def fgplay_call_prior(name, receiver, args, block)
            @fgplay_prior[name].bind(receiver).call(*args, &block)
          end

          def fgplay_prewarm_step(tilemap)
            return nil unless fgplay_mega?(tilemap)
            return nil unless defined?($game_map)
            current = $game_map
            return nil if current.nil? || !current.respond_to?(:data)
            data = current.data
            return nil if data.nil?
            return nil unless data.respond_to?(:xsize) && data.respond_to?(:ysize) && data.respond_to?(:zsize)
            state = fgplay_walk_state(tilemap)
            fgplay_walk(state, data) if state["order"].nil?
            fgplay_warm(tilemap, state) if !state["order"].nil? && !state["warmed"]
            fgplay_probe(state["key"])
            nil
          rescue StandardError => failure
            kind = failure.class.name.to_s
            fgplay_report_once("failed " + kind, "mega_tileset_prewarm_failed error=" + kind)
            nil
          end

          def fgplay_cell(data, x, y, z)
            data[x, y, z].to_i
          rescue StandardError
            0
          end

          # Visit up to FGPLAY_CELLS_PER_STEP cells: layer, then row, then column.
          def fgplay_walk(state, data)
            columns = data.xsize.to_i
            rows = data.ysize.to_i
            layers = data.zsize.to_i
            x = state["x"]
            y = state["y"]
            z = state["z"]
            found = state["found"]
            z = layers if columns <= 0 || rows <= 0
            budget = FGPLAY_CELLS_PER_STEP
            while budget > 0 && z < layers
              id = fgplay_cell(data, x, y, z)
              found[id] = true if id >= FGPLAY_FIRST_REGULAR_ID
              budget -= 1
              x += 1
              if x >= columns
                x = 0
                y += 1
                if y >= rows
                  y = 0
                  z += 1
                end
              end
            end
            state["x"] = x
            state["y"] = y
            state["z"] = z
            state["order"] = found.keys.sort if z >= layers
            nil
          end

          # Make up to FGPLAY_TILES_PER_STEP missing tiles, lowest id first.
          def fgplay_warm(tilemap, state)
            key = state["key"]
            made = 0
            state["order"].each do |id|
              break if made >= FGPLAY_TILES_PER_STEP
              cache = fgplay_ivar(tilemap, :@regularTileInfo)
              next if !cache.nil? && cache[id]
              begin
                fgplay_store_tile(tilemap, id, key)
              rescue StandardError
                next
              end
              made += 1
              fgplay_tally(key, "prewarmed")
            end
            return nil if made > 0
            state["warmed"] = true
            fgplay_report_once("prewarmed " + key.join(" "),
                               "mega_tileset_prewarmed map_id=" + key[0].to_s +
                               " tile_count=" + fgplay_tally_of(key, "prewarmed").to_s)
            nil
          end

          def fgplay_probe(key)
            return nil unless fgplay_telemetry?
            now = Time.now.to_f
            last = @fgplay_probed_at[key]
            return nil if !last.nil? && now - last < FGPLAY_PROBE_SECONDS
            @fgplay_probed_at[key] = now
            fgplay_report("compat_tileset_cache_probe map_id=" + key[0].to_s +
                          " tileset_id=" + key[1].to_s +
                          " prewarmed=" + fgplay_tally_of(key, "prewarmed").to_s +
                          " cache_hits=" + fgplay_tally_of(key, "hits").to_s +
                          " cache_misses=" + fgplay_tally_of(key, "misses").to_s)
          end

          # Keep the game's method aside (once per process); false if absent.
          def fgplay_take_over(klass, name)
            return false if @fgplay_prior.key?(name)
            if klass.public_method_defined?(name)
              @fgplay_hidden[name] = nil
            elsif klass.protected_method_defined?(name)
              @fgplay_hidden[name] = :protected
            elsif klass.private_method_defined?(name)
              @fgplay_hidden[name] = :private
            else
              return false
            end
            @fgplay_prior[name] = klass.instance_method(name)
            begin
              klass.send(:remove_method, name)
            rescue NameError
              nil
            end
            true
          rescue StandardError
            false
          end

          def fgplay_restore_visibility(klass, name)
            hidden = @fgplay_hidden[name]
            klass.send(hidden, name) unless hidden.nil?
            nil
          rescue StandardError
            nil
          end
        end

        fgplay_report("inori_tilemap_fix_loaded")
      end

      begin
        if defined?(::CustomTilemap) && ::CustomTilemap.is_a?(Class)
          class ::CustomTilemap
            if FGplayMegaTileCache.fgplay_take_over(self, :getRegularTile)
              def getRegularTile(sprite, id)
                FGplayMegaTileCache.fgplay_regular_tile(self, sprite, id)
              end
              FGplayMegaTileCache.fgplay_restore_visibility(self, :getRegularTile)
            end

            if FGplayMegaTileCache.fgplay_take_over(self, :update)
              def update(*args, &block)
                FGplayMegaTileCache.fgplay_tilemap_update(self, args, block)
              end
              FGplayMegaTileCache.fgplay_restore_visibility(self, :update)
            end
          end
        end
      rescue StandardError
        nil
      end
    end
    """

    private static let mapOptimizer = """
    # FGplay "Map optimizer" marker.
    # Declares MapOptimizer.enabled? (true) and nothing else; it has no effect at
    # run time. An existing module keeps its other methods; a constant of any
    # other kind is left alone.
    begin
      Object.const_set(:MapOptimizer, Module.new) unless Object.const_defined?(:MapOptimizer)
      if MapOptimizer.is_a?(Module) && !MapOptimizer.is_a?(Class)
        class << MapOptimizer
          begin
            remove_method(:enabled?)
          rescue NameError
            nil
          end

          def enabled?
            true
          end
        end
      end
    rescue StandardError
      nil
    end
    """

    private static let pokemonIberiaInitialOutdoorTilesetPrewarmPostload = """
    unless defined?(POKEMON_IBERIA_INITIAL_TILESET_PREWARM_V1)
      POKEMON_IBERIA_INITIAL_TILESET_PREWARM_V1 = true

      module PokemonIberiaInitialTilesetPrewarm
        TARGET_TILESET = "tileset"
        @retained_bitmap = nil

        module_function

        def emit(message)
          return unless ENV["MKXPZ_RGSS_TELEMETRY"].to_s == "1"
          line = "RGSS Ruby telemetry: #{message}"
          if defined?(System) && System.respond_to?(:telemetry)
            System.telemetry(line)
          elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
            MKXP.telemetry(line)
          elsif defined?(MKXP) && MKXP.respond_to?(:puts)
            MKXP.puts(line)
          elsif defined?(System) && System.respond_to?(:puts)
            System.puts(line)
          else
            Kernel.puts(line)
          end
        rescue Exception
        end

        def load
          return @retained_bitmap if @retained_bitmap && !@retained_bitmap.disposed?
          started_at = Time.now.to_f
          bitmap = if defined?(RPG::Cache) && RPG::Cache.respond_to?(:tileset)
                     RPG::Cache.tileset(TARGET_TILESET)
                   else
                     Bitmap.new("Graphics/Tilesets/#{TARGET_TILESET}")
                   end
          @retained_bitmap = bitmap
          emit(
            "pokemon_iberia_tileset_prewarm patch_id=pokemon_iberia_initial_tileset_prewarm_v1 " +
            "tileset=#{TARGET_TILESET} width=#{bitmap.width} height=#{bitmap.height} " +
            "elapsed_ms=#{format('%.1f', (Time.now.to_f - started_at) * 1000.0)} retained=1"
          )
          bitmap
        rescue Exception => error
          emit(
            "pokemon_iberia_tileset_prewarm_failed patch_id=pokemon_iberia_initial_tileset_prewarm_v1 " +
            "error=#{error.class}"
          )
          nil
        end
      end

      PokemonIberiaInitialTilesetPrewarm.load
    end
    """

    private static let compatGameplayPerformancePostload = """
    # Patch: pokemon_anil_hot_path_guard_v1 (profile-aware shared postload)
    # Target: Pokemon Anil when compatibility profiling and legacy GC smoothing
    # are both disabled. Avoid wrapping Graphics.update in the production hot
    # path; native mkxp-z telemetry remains the certification timing source.
    module CodexGameplayPerformanceCompat
      @profile = ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s
      @telemetry_enabled = ENV["MKXPZ_RGSS_TELEMETRY"].to_s == "1"
      @profiling_enabled = ENV["MKXPZ_ENABLE_COMPAT_PROFILING"].to_s == "1" || ENV["MKXPZ_ENABLE_RUBY_HOTSPOT_PROFILER"].to_s == "1"
      @last_emit_at = Time.now.to_f
      @frame_started_at = nil
      @last_frame_started_at = nil
      @frame_count = 0
      @maintenance_frame_count = 0
      @frame_time_max = 0.0
      @frame_gap_max = 0.0
      @frame_gap_hitch100 = 0
      @event_updates = 0
      @sprite_updates = 0
      @overlay_updates = 0
      @overlay_skips = 0
      @total_events = 0
      @bitmap_cache = {}
      @last_gc_count = nil
      @asset_calls = 0
      @asset_total_ms = 0.0
      @asset_max_ms = 0.0
      @asset_misses = 0
      @asset_top = {}
      @last_dash_input_active = false
      @dash_edge_seq = 0
      @pending_dash_release_edge_time = nil
      @pending_dash_release_sequence = nil
      @pending_dash_release_frames = 0
      @profile_mode = ENV["MKXPZ_COMPAT_PROFILE_MODE"].to_s
      @legacy_gc_smoothing_enabled = ENV["MKXPZ_DISABLE_LEGACY_GC_SMOOTHING"].to_s != "1" && !@profile.include?("pokemon_anil")
      @legacy_gc_disabled = false
      @legacy_gc_previously_disabled = false
      @legacy_gc_idle_since = nil
      @legacy_gc_last_collect_at = Time.now.to_f
      @legacy_gc_last_emit_at = 0.0

      TURBO_BITMAP_PATHS = [
        "Graphics/Pictures/FastForward",
        "Graphics/Pictures/FastForward1",
        "Graphics/Pictures/Turbo0",
        "Graphics/Pictures/Turbo1",
        "Graphics/Pictures/Turbo2"
      ]
      MAINTENANCE_FRAME_INTERVAL = 8

      module_function

      def telemetry_enabled?
        @telemetry_enabled
      end

      def profiling_enabled?
        @profiling_enabled || @profile_mode == "profile"
      end

      def legacy_gc_smoothing_enabled?
        @legacy_gc_smoothing_enabled &&
          defined?(GC) &&
          GC.respond_to?(:disable) &&
          GC.respond_to?(:enable)
      rescue Exception
        false
      end

      def frame_hook_required?
        telemetry_enabled? || profiling_enabled? || legacy_gc_smoothing_enabled?
      rescue Exception
        false
      end

      def profile
        @profile
      end

      def anil_profile?
        @profile.include?("pokemon_anil")
      end

      def start_frame
        return if !profiling_enabled?
        now = Time.now.to_f
        if @last_frame_started_at
          gap = (now - @last_frame_started_at) * 1000.0
          @frame_gap_max = gap if gap > @frame_gap_max
          @frame_gap_hitch100 += 1 if gap > 100.0
        end
        @last_frame_started_at = now
        @frame_started_at = now
      end

      def finish_frame
        profiling = profiling_enabled?
        now = nil
        if profiling && @frame_started_at
          now = Time.now.to_f
          elapsed = (now - @frame_started_at) * 1000.0
          @frame_time_max = elapsed if elapsed > @frame_time_max
        end
        sample_dash_state if telemetry_enabled?
        @frame_count += 1
        @maintenance_frame_count += 1
        return if @maintenance_frame_count < MAINTENANCE_FRAME_INTERVAL
        @maintenance_frame_count = 0
        now ||= Time.now.to_f
        smooth_legacy_gc(now)
        emit_if_due(now)
        if profiling && defined?(CodexRubyHotspotProfiler)
          CodexRubyHotspotProfiler.emit_if_due(now)
        end
      end

      def gc_count
        return GC.count if defined?(GC) && GC.respond_to?(:count)
        return GC.stat[:count] if defined?(GC) && GC.respond_to?(:stat) && GC.stat.respond_to?(:[])
        nil
      rescue Exception
        nil
      end

      def sanitized_probe_value(value)
        value.to_s.gsub("\\\\", "/").gsub(/\\s+/, "_").gsub(/[^A-Za-z0-9_\\.\\/:\\-]/, "_")
      rescue Exception
        "unknown"
      end

      def asset_detail(args)
        return "none" if args.nil? || args.empty?
        args.map { |arg| sanitized_probe_value(arg) }.join("|")
      rescue Exception
        "unknown"
      end

      def record_asset_io(label, detail = nil)
        started_at = Time.now.to_f
        failed = false
        begin
          result = yield
          result
        rescue Exception
          failed = true
          @asset_misses += 1 if profiling_enabled?
          raise
        ensure
          if profiling_enabled?
            elapsed = (Time.now.to_f - started_at) * 1000.0
            @asset_calls += 1
            @asset_total_ms += elapsed
            @asset_max_ms = elapsed if elapsed > @asset_max_ms
            key = sanitized_probe_value("#{label}:#{detail || "unknown"}")
            stats = @asset_top[key] ||= { "calls" => 0, "total_ms" => 0.0, "max_ms" => 0.0, "misses" => 0 }
            stats["calls"] += 1
            stats["total_ms"] += elapsed
            stats["max_ms"] = elapsed if elapsed > stats["max_ms"]
            stats["misses"] += 1 if failed
          end
        end
      end

      def increment_event_update
        @event_updates += 1
      end

      def increment_sprite_update
        @sprite_updates += 1
      end

      def increment_overlay_update
        @overlay_updates += 1
      end

      def increment_overlay_skip
        @overlay_skips += 1
      end

      def set_total_events(count)
        @total_events = count.to_i
      end

      def emit_if_due(now)
        return if !telemetry_enabled?
        return if now - @last_emit_at < 5.0
        elapsed = now - @last_emit_at
        fps = elapsed > 0.0 ? (@frame_count.to_f / elapsed) : 0.0
        emit([
          "compat_gameplay_perf_probe",
          "profile=#{@profile}",
          "scene=#{scene_name}",
          "map=#{map_id}",
          "player=#{player_coordinates}",
          "dash=#{player_dash? ? 1 : 0}",
          "fps=#{format('%.1f', fps)}",
          "frame_max_ms=#{format('%.1f', @frame_time_max)}",
          "events=#{@total_events}",
          "event_updates=#{@event_updates}",
          "sprite_updates=#{@sprite_updates}",
          "overlay_updates=#{@overlay_updates}",
          "overlay_skips=#{@overlay_skips}"
        ].join(" "))
        emit([
          "compat_frame_gap_probe",
          "profile=#{@profile}",
          "scene=#{scene_name}",
          "map=#{map_id}",
          "frames=#{@frame_count}",
          "frame_gap_max_ms=#{format('%.1f', @frame_gap_max)}",
          "hitch100=#{@frame_gap_hitch100}"
        ].join(" "))
        if profiling_enabled?
          current_gc_count = gc_count
          delta = (@last_gc_count && current_gc_count) ? current_gc_count.to_i - @last_gc_count.to_i : 0
          emit([
            "compat_ruby_gc_probe",
            "profile=#{@profile}",
            "scene=#{scene_name}",
            "map=#{map_id}",
            "count=#{current_gc_count.nil? ? "unknown" : current_gc_count}",
            "delta=#{delta}"
          ].join(" "))
          @last_gc_count = current_gc_count if current_gc_count
          emit([
            "compat_asset_io_probe",
            "profile=#{@profile}",
            "scene=#{scene_name}",
            "map=#{map_id}",
            "calls=#{@asset_calls}",
            "total_ms=#{format('%.1f', @asset_total_ms)}",
            "max_ms=#{format('%.1f', @asset_max_ms)}",
            "misses=#{@asset_misses}"
          ].join(" "))
          @asset_calls = 0
          @asset_total_ms = 0.0
          @asset_max_ms = 0.0
          @asset_misses = 0
          emit_asset_top
        end
        @last_emit_at = now
        @frame_count = 0
        @frame_time_max = 0.0
        @frame_gap_max = 0.0
        @frame_gap_hitch100 = 0
        @event_updates = 0
        @sprite_updates = 0
        @overlay_updates = 0
        @overlay_skips = 0
      end

      def emit(message)
        line = "RGSS Ruby telemetry: #{message}"
        if defined?(System) && System.respond_to?(:telemetry)
          System.telemetry(line)
        elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
          MKXP.telemetry(line)
        elsif defined?(MKXP) && MKXP.respond_to?(:puts)
          MKXP.puts(line)
        elsif defined?(System) && System.respond_to?(:puts)
          System.puts(line)
        else
          Kernel.puts(line)
        end
      rescue Exception
      end

      def emit_asset_top
        @asset_top.keys.sort_by { |key|
          stats = @asset_top[key]
          [-(stats["max_ms"] || 0.0), -(stats["total_ms"] || 0.0), key]
        }.first(5).each do |key|
          stats = @asset_top[key]
          emit([
            "compat_asset_io_top_probe",
            "profile=#{@profile}",
            "scene=#{scene_name}",
            "map=#{map_id}",
            "key=#{key}",
            "calls=#{stats["calls"]}",
            "total_ms=#{format('%.1f', stats["total_ms"])}",
            "max_ms=#{format('%.1f', stats["max_ms"])}",
            "misses=#{stats["misses"]}"
          ].join(" "))
        end
        @asset_top.clear
      rescue Exception
      end

      def scene_name
        scene = nil
        scene = $scene if defined?($scene)
        scene ? scene.class.name.to_s : "unknown"
      rescue Exception
        "unknown"
      end

      def map_id
        return $game_map.map_id if defined?($game_map) && $game_map && $game_map.respond_to?(:map_id)
        0
      rescue Exception
        0
      end

      def player_coordinates
        return "none" if !defined?($game_player) || !$game_player
        x = $game_player.respond_to?(:x) ? $game_player.x : "?"
        y = $game_player.respond_to?(:y) ? $game_player.y : "?"
        real_x = $game_player.respond_to?(:real_x) ? $game_player.real_x : "?"
        real_y = $game_player.respond_to?(:real_y) ? $game_player.real_y : "?"
        "#{x},#{y},#{real_x},#{real_y}"
      rescue Exception
        "unknown"
      end

      def player_dash?
        if defined?($game_player) && $game_player
          if $game_player.respond_to?(:pbRunInputActive?) && $game_player.respond_to?(:pbCanRun?)
            return $game_player.pbRunInputActive? && $game_player.pbCanRun?
          end
          return $game_player.pbCanRun? if $game_player.respond_to?(:pbCanRun?)
          return $game_player.pbIsRunning? if $game_player.respond_to?(:pbIsRunning?)
        end
        return $game_player.dash? if defined?($game_player) && $game_player && $game_player.respond_to?(:dash?)
        return $game_player.running? if defined?($game_player) && $game_player && $game_player.respond_to?(:running?)
        false
      rescue Exception
        false
      end

      def dash_input_active?
        if defined?($game_player) && $game_player && $game_player.respond_to?(:codex_certified_run_input_active?)
          return $game_player.codex_certified_run_input_active? ? true : false
        end
        if defined?($game_player) && $game_player && $game_player.respond_to?(:pbRunInputActive?)
          return $game_player.pbRunInputActive? ? true : false
        end
        return false if !defined?(Input) || !Input.respond_to?(:press?)
        return false if !defined?(Input::A)
        Input.press?(Input::A) ? true : false
      rescue Exception
        false
      end

      def player_speed_value
        return "unknown" if !defined?($game_player) || !$game_player
        return $game_player.move_speed if $game_player.respond_to?(:move_speed)
        return $game_player.instance_variable_get(:@move_speed) if $game_player.instance_variable_defined?(:@move_speed)
        "unknown"
      rescue Exception
        "unknown"
      end

      def certified_run_speed_active?
        expected = case @profile
                   when "pokemon_iberia", "pokemon_titan" then 4.6
                   when "pokemon_opalo" then 4.8
                   else nil
                   end
        return true if expected.nil?
        (player_speed_value.to_f - expected).abs <= 0.05
      rescue Exception
        false
      end

      def sample_dash_state
        active = dash_input_active?
        if active
          # If a new press somehow arrives before the prior release settles,
          # preserve the edge ordering and flush that release first.
          emit_pending_dash_release if @pending_dash_release_edge_time
          return if @last_dash_input_active
          @dash_edge_seq += 1
          emit_dash_state(true, @dash_edge_seq, Time.now.to_f)
          @last_dash_input_active = true
          return
        end

        if @last_dash_input_active
          # RGSS updates Input after Graphics.update. The first frame that sees
          # Shift released can therefore still expose the prior running speed.
          # Remember the physical edge time, then publish the release after the
          # game has applied its walking speed so strict evidence observes the
          # real 4.8->3.8 / 4.6->4.0 transition instead of a stale snapshot.
          @dash_edge_seq += 1
          @pending_dash_release_edge_time = Time.now.to_f
          @pending_dash_release_sequence = @dash_edge_seq
          @pending_dash_release_frames = 0
          @last_dash_input_active = false
        end
        return if !@pending_dash_release_edge_time

        @pending_dash_release_frames += 1
        emit_pending_dash_release if !certified_run_speed_active? || @pending_dash_release_frames >= 20
      rescue Exception
      end

      def emit_pending_dash_release
        return if !@pending_dash_release_edge_time
        emit_dash_state(false, @pending_dash_release_sequence, @pending_dash_release_edge_time)
        @pending_dash_release_edge_time = nil
        @pending_dash_release_sequence = nil
        @pending_dash_release_frames = 0
      rescue Exception
      end

      def emit_dash_state(active, edge_sequence, edge_time)
        # A direction key can keep the player moving even when the game ignores
        # the run action. Require the game's own running predicate in addition
        # to movement so walking with Shift cannot be reported as a dash.
        reported_dash = active && player_dash?
        effective = reported_dash && map_scene? && player_moving? && certified_run_speed_active?
        emit([
          "compat_dash_state_probe",
          "profile=#{@profile}",
          "scene=#{scene_name}",
          "map=#{map_id}",
          "edge_seq=#{edge_sequence}",
          "edge_unix=#{format('%.6f', edge_time)}",
          "input=#{active ? 1 : 0}",
          "effective=#{effective ? 1 : 0}",
          "reported_dash=#{reported_dash ? 1 : 0}",
          "player=#{player_coordinates}",
          "speed=#{sanitized_probe_value(player_speed_value)}"
        ].join(" "))
      rescue Exception
      end

      def player_moving?
        return false if !defined?($game_player) || !$game_player
        return true if $game_player.respond_to?(:moving?) && $game_player.moving?
        return true if $game_player.respond_to?(:move_route_forcing) && $game_player.move_route_forcing
        return true if player_dash?
        false
      rescue Exception
        false
      end

      def map_scene?
        name = scene_name
        name == "Scene_Map" || name.include?("Scene_Map")
      rescue Exception
        false
      end

      def smooth_legacy_gc(now)
        return if !legacy_gc_smoothing_enabled?
        active_map = map_scene?
        moving = active_map && player_moving?
        if moving
          if !@legacy_gc_disabled
            @legacy_gc_previously_disabled = GC.disable ? true : false
            @legacy_gc_disabled = true
            emit_gc_smoothing("disable_for_movement", now)
          elsif now - @legacy_gc_last_collect_at >= 15.0 && !@legacy_gc_previously_disabled
            GC.enable
            GC.start if GC.respond_to?(:start)
            GC.disable
            @legacy_gc_last_collect_at = now
            emit_gc_smoothing("periodic_movement_collect", now)
          end
          @legacy_gc_idle_since = nil
          return
        end

        @legacy_gc_idle_since ||= now
        if @legacy_gc_disabled && (!active_map || now - @legacy_gc_idle_since >= 0.75 || now - @legacy_gc_last_collect_at >= 12.0)
          GC.enable if !@legacy_gc_previously_disabled
          GC.start if GC.respond_to?(:start)
          @legacy_gc_last_collect_at = now
          @legacy_gc_disabled = false
          @legacy_gc_previously_disabled = false
          emit_gc_smoothing("collect_on_idle", now)
        end
      rescue Exception
      end

      def emit_gc_smoothing(action, now)
        return if now - @legacy_gc_last_emit_at < 2.0
        emit([
          "compat_ruby_gc_probe",
          "profile=#{@profile}",
          "scene=#{scene_name}",
          "map=#{map_id}",
          "action=#{action}",
          "legacy_gc_smoothing=1"
        ].join(" "))
        @legacy_gc_last_emit_at = now
      rescue Exception
      end

      def screen_size
        width = defined?(Graphics) && Graphics.respond_to?(:width) ? Graphics.width : 640
        height = defined?(Graphics) && Graphics.respond_to?(:height) ? Graphics.height : 480
        [width.to_i, height.to_i]
      rescue Exception
        [640, 480]
      end

      def in_active_range?(object, margin = 256)
        return true if object.nil?
        if defined?($game_player) && $game_player && object.equal?($game_player)
          return true
        end
        trigger = object.respond_to?(:trigger) ? object.trigger : nil
        return true if trigger == 3 || trigger == 4
        return true if !object.respond_to?(:screen_x) || !object.respond_to?(:screen_y)
        sx = object.screen_x
        sy = object.screen_y
        return true if sx.nil? || sy.nil?
        size = screen_size
        sx >= -margin && sx <= size[0] + margin && sy >= -margin && sy <= size[1] + margin
      rescue Exception
        true
      end

      def event_should_update?(event)
        in_active_range?(event, 320)
      end

      def sprite_character(sprite)
        return sprite.character if sprite.respond_to?(:character)
        character = sprite.instance_variable_get(:@character) rescue nil
        return character if character
        nested = sprite.instance_variable_get(:@rsprite) rescue nil
        return nested.character if nested && nested.respond_to?(:character)
        nested = sprite.instance_variable_get(:@sprite) rescue nil
        return nested.character if nested && nested.respond_to?(:character)
        nil
      rescue Exception
        nil
      end

      def optional_overlay_in_range?(owner)
        character = nil
        [:@event, :@character, :@rsprite, :@sprite].each do |ivar|
          value = owner.instance_variable_get(ivar) rescue nil
          next if value.nil?
          character = value.respond_to?(:character) ? value.character : value
          break if character
        end
        return true if character.nil?
        in_active_range?(character, 256)
      rescue Exception
        true
      end

      def normalized_turbo_bitmap_path(path)
        return nil if path.nil?
        normalized = path.to_s.gsub("\\\\", "/")
        TURBO_BITMAP_PATHS.each do |candidate|
          return candidate if normalized == candidate || normalized == candidate + ".png"
        end
        nil
      end

      def codex_disabled_perf_cached_bitmap(path)
        key = normalized_turbo_bitmap_path(path)
        return nil if key.nil?
        cached = @bitmap_cache[key]
        return cached if cached
        return nil if !defined?(Bitmap) || !Bitmap.respond_to?(:codex_gameplay_perf_original_new)
        bitmap = Bitmap.send(:codex_gameplay_perf_original_new, path)
        @bitmap_cache[key] = bitmap
        bitmap
      rescue Exception
        nil
      end

      def codex_gameplay_perf_dash_clamp_speed(speed)
        return speed if !anil_profile?
        numeric = speed.to_f
        return speed if numeric <= 4.8
        4.8
      rescue Exception
        speed
      end

      def codex_disabled_overlay_patch(class_name)
        klass = Object.const_get(class_name) rescue nil
        return if klass.nil? || !klass.method_defined?(:update)
        klass.class_eval do
          unless method_defined?(:codex_gameplay_perf_original_update)
            alias codex_gameplay_perf_original_update update
          end

          def update(*args)
            if !CodexGameplayPerformanceCompat.optional_overlay_in_range?(self)
              CodexGameplayPerformanceCompat.increment_overlay_skip
              return nil
            end
            CodexGameplayPerformanceCompat.increment_overlay_update
            codex_gameplay_perf_original_update(*args)
          end
        end
      rescue Exception
      end
    end

    module CodexRubyHotspotProfiler
      @telemetry_enabled = ENV["MKXPZ_RGSS_TELEMETRY"].to_s == "1"
      @last_emit_at = Time.now.to_f
      @calls = Hash.new(0)
      @total_ms = Hash.new(0.0)
      @max_ms = Hash.new(0.0)
      @owners = {}
      @installed_hooks = {}

      module_function

      def telemetry_enabled?
        @telemetry_enabled
      end

      def key_for(class_name, method_name)
        class_name.to_s + "#" + method_name.to_s
      end

      def alias_name_for(class_name, method_name)
        safe_class_name = class_name.to_s.gsub(/[^a-zA-Z0-9_]/, "_")
        "codex_ruby_hotspot_original_#{safe_class_name}_#{method_name}"
      end

      def measure(class_name, method_name)
        started_at = Time.now.to_f
        result = yield
        result
      ensure
        begin
          elapsed = (Time.now.to_f - started_at) * 1000.0
          key = key_for(class_name, method_name)
          @calls[key] += 1
          @total_ms[key] += elapsed
          @max_ms[key] = elapsed if elapsed > @max_ms[key]
        rescue Exception
        end
      end

      def emit_if_due(now = Time.now.to_f)
        return if !telemetry_enabled?
        return if now - @last_emit_at < 5.0
        @calls.keys.sort.each do |key|
          calls = @calls[key].to_i
          next if calls <= 0
          total = @total_ms[key].to_f
          max = @max_ms[key].to_f
          next if total < 1.0 && max < 1.0
          emit([
            "compat_ruby_hotspot_probe",
            "profile=#{CodexGameplayPerformanceCompat.profile}",
            "scene=#{CodexGameplayPerformanceCompat.scene_name}",
            "map=#{CodexGameplayPerformanceCompat.map_id}",
            "method=#{key}",
            "owner=#{@owners[key] || "unknown"}",
            "calls=#{calls}",
            "total_ms=#{format('%.1f', total)}",
            "max_ms=#{format('%.1f', max)}"
          ].join(" "))
        end
        @calls.clear
        @total_ms.clear
        @max_ms.clear
        @last_emit_at = now
      rescue Exception
      end

      def emit(message)
        CodexGameplayPerformanceCompat.emit(message)
      rescue Exception
      end

      def install_hotspot_hook(class_name, method_name)
        klass = Object.const_get(class_name) rescue nil
        return if klass.nil? || !klass.method_defined?(method_name)
        alias_name = alias_name_for(class_name, method_name)
        key = key_for(class_name, method_name)
        return if @installed_hooks[key]
        @installed_hooks[key] = true
        @owners[key] = klass.to_s
        klass.class_eval <<-RUBY
          unless method_defined?(:#{alias_name})
            alias #{alias_name} #{method_name}
          end

          def #{method_name}(*args, &block)
            CodexRubyHotspotProfiler.measure("#{class_name}", "#{method_name}") do
              #{alias_name}(*args, &block)
            end
          end
        RUBY
      rescue Exception
      end

      def install_all
        [
          ["Game_Map", "update"],
          ["Game_Map", "update_events"],
          ["Game_Player", "update"],
          ["Game_Player", "update_move"],
          ["Game_Character", "update"],
          ["Game_Character", "update_move"],
          ["Game_CharacterBase", "update"],
          ["Game_CharacterBase", "update_move"],
          ["Spriteset_Map", "update"],
          ["Spriteset_Map", "update_character_sprites"],
          ["Sprite_Character", "update"],
          ["ShadowSprite", "update"],
          ["Sprite_Shadow", "update"],
          ["ReflectedSprite", "update"],
          ["PondWaterBubbleSprite", "update"],
          ["Footsprite", "update"],
          ["Footprint", "update"]
        ].each do |entry|
          install_hotspot_hook(entry[0], entry[1])
        end
      rescue Exception
      end
    end

    if defined?(Graphics) && Graphics.respond_to?(:update) && CodexGameplayPerformanceCompat.frame_hook_required?
      class << Graphics
        unless method_defined?(:codex_gameplay_perf_original_update)
          alias codex_gameplay_perf_original_update update
        end

        def update(*args)
          CodexGameplayPerformanceCompat.start_frame
          begin
            codex_gameplay_perf_original_update(*args)
          ensure
            CodexGameplayPerformanceCompat.finish_frame
          end
        end
      end
    end

    # Certified runtime stability: this postload records frame timing only.
    # It must not replace map/event/sprite update methods.

    [
      "ShadowSprite",
      "Sprite_Shadow",
      "ReflectedSprite",
      "PondWaterBubbleSprite",
      "Footsprite",
      "Footprint"
    ].each do |class_name|
      # Overlay throttling is intentionally disabled in certified profiles.
    end

    if CodexGameplayPerformanceCompat.profiling_enabled?
      if defined?(BitmapCache)
        class << BitmapCache
          unless method_defined?(:codex_gameplay_perf_asset_original_load_bitmap)
            alias codex_gameplay_perf_asset_original_load_bitmap load_bitmap
          end

          def load_bitmap(*args, &block)
            CodexGameplayPerformanceCompat.record_asset_io("BitmapCache.load_bitmap", CodexGameplayPerformanceCompat.asset_detail(args)) do
              codex_gameplay_perf_asset_original_load_bitmap(*args, &block)
            end
          end
        end
      end

      if defined?(RPG) && RPG.const_defined?(:Cache)
        cache_module = RPG.const_get(:Cache)
        class << cache_module
          unless method_defined?(:codex_gameplay_perf_asset_original_rpg_cache_load_bitmap)
            alias codex_gameplay_perf_asset_original_rpg_cache_load_bitmap load_bitmap
          end

          def load_bitmap(*args, &block)
            CodexGameplayPerformanceCompat.record_asset_io("RPG::Cache.load_bitmap", CodexGameplayPerformanceCompat.asset_detail(args)) do
              codex_gameplay_perf_asset_original_rpg_cache_load_bitmap(*args, &block)
            end
          end
        end
      end

      if defined?(Bitmap)
        class << Bitmap
          unless method_defined?(:codex_gameplay_perf_asset_original_new)
            alias codex_gameplay_perf_asset_original_new new
          end

          def new(*args, &block)
            if args.length == 1 && args.first.is_a?(String)
              CodexGameplayPerformanceCompat.record_asset_io("Bitmap.new", CodexGameplayPerformanceCompat.asset_detail(args)) do
                codex_gameplay_perf_asset_original_new(*args, &block)
              end
            else
              codex_gameplay_perf_asset_original_new(*args, &block)
            end
          end
        end
      end
    end

    CodexRubyHotspotProfiler.install_all if CodexGameplayPerformanceCompat.profiling_enabled? && defined?(CodexRubyHotspotProfiler)
    """

    private static let pokemonAnilNetworkOfflinePostload = """
    unless defined?(CODEX_POKEMON_ANIL_NETWORK_OFFLINE_POSTLOAD)
      CODEX_POKEMON_ANIL_NETWORK_OFFLINE_POSTLOAD = true

      module CodexPokemonAnilNetworkOffline
        @emitted = false

        module_function

        def socket_feature?(path)
          normalized = path.to_s.downcase
          normalized == "socket" || normalized == "socket.so" || normalized.end_with?("/socket") || normalized.end_with?("/socket.so")
        rescue Exception
          false
        end

        def emit(message)
          line = "RGSS Ruby telemetry: #{message}"
          if defined?(System) && System.respond_to?(:telemetry)
            System.telemetry(line)
          elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
            MKXP.telemetry(line)
          elsif defined?(MKXP) && MKXP.respond_to?(:puts)
            MKXP.puts(line)
          elsif defined?(System) && System.respond_to?(:puts)
            System.puts(line)
          else
            Kernel.puts(line)
          end
        rescue Exception
        end

        def emit_disabled_once
          return if @emitted
          @emitted = true
          emit("compat_network_feature_disabled profile=pokemon_anil feature=cable_club reason=socket_extension_unavailable")
        rescue Exception
        end

        def updater_command?(command)
          normalized = command.to_s.strip.tr("\\\\", "/").downcase
          quoted_path = false
          quote_character = nil
          if normalized.length >= 2 &&
             ((normalized.start_with?('"') && normalized.end_with?('"')) ||
              (normalized.start_with?("'") && normalized.end_with?("'")))
            quote_character = normalized[0...1]
            normalized = normalized[1...-1].strip
            quoted_path = true
          end
          safe_path = normalized !~ /[|&;<>$()*?\\[\\]{}]/ &&
            !normalized.include?("`") &&
            (quote_character.nil? || !normalized.include?(quote_character)) &&
            (quoted_path || normalized !~ /[[:space:]"']/)
          normalized == "./poke_updater/poke_updater.exe" ||
            (normalized.start_with?("/") &&
             normalized.end_with?("/poke_updater/poke_updater.exe") &&
             safe_path)
        rescue Exception
          false
        end

        def request_native_update
          emit("host_update_request game=pokemon_anil")
          nil
        end

        def empty_update_stream
          reader, writer = IO.pipe
          writer.close
          reader
        rescue Exception
          nil
        end

        def offline_error!(operation)
          emit_disabled_once
          if defined?(SocketError)
            raise SocketError, "Cable Club networking is disabled in macOS compatibility mode (#{operation})"
          end
          raise StandardError, "Cable Club networking is disabled in macOS compatibility mode (#{operation})"
        end

        def install!
          emit_disabled_once
          true
        rescue Exception
          true
        end
      end

      unless defined?(::SocketError)
        class ::SocketError < StandardError
        end
      end

      unless defined?(::BasicSocket)
        class ::BasicSocket
          def initialize(*args)
            CodexPokemonAnilNetworkOffline.offline_error!("BasicSocket")
          end
        end
      end

      unless defined?(::Socket)
        class ::Socket < ::BasicSocket
          def self.getaddrinfo(*args)
            []
          end

          def self.gethostname
            "localhost"
          end
        end
      end

      unless defined?(::IPSocket)
        class ::IPSocket < ::BasicSocket
        end
      end

      unless defined?(::TCPSocket)
        class TCPSocket < IPSocket
          def initialize(*args)
            CodexPokemonAnilNetworkOffline.offline_error!("TCPSocket")
          end

          def self.open(*args)
            CodexPokemonAnilNetworkOffline.offline_error!("TCPSocket.open")
          end
        end
      end

      unless defined?(::TCPServer)
        class TCPServer < TCPSocket
          def initialize(*args)
            CodexPokemonAnilNetworkOffline.offline_error!("TCPServer")
          end
        end
      end

      unless defined?(::Addrinfo)
        class ::Addrinfo
          def self.getaddrinfo(*args)
            []
          end
        end
      end

      module Kernel
        unless method_defined?(:codex_pokemon_anil_network_original_require) ||
               private_method_defined?(:codex_pokemon_anil_network_original_require)
          alias_method :codex_pokemon_anil_network_original_require, :require
        end
        unless method_defined?(:codex_pokemon_anil_original_system) ||
               private_method_defined?(:codex_pokemon_anil_original_system)
          alias_method :codex_pokemon_anil_original_system, :system
        end

        def require(path)
          if defined?(CodexPokemonAnilNetworkOffline) && CodexPokemonAnilNetworkOffline.socket_feature?(path)
            CodexPokemonAnilNetworkOffline.install!
            return true
          end
          codex_pokemon_anil_network_original_require(path)
        end

        def system(command, *args)
          if defined?(CodexPokemonAnilNetworkOffline) &&
             CodexPokemonAnilNetworkOffline.updater_command?(command)
            CodexPokemonAnilNetworkOffline.request_native_update
            return true
          end
          codex_pokemon_anil_original_system(command, *args)
        end

        private :codex_pokemon_anil_network_original_require
        private :codex_pokemon_anil_original_system
        private :require
        private :system
        module_function :require
        module_function :system
      end


      class << IO
        unless method_defined?(:codex_pokemon_anil_original_popen)
          alias codex_pokemon_anil_original_popen popen
        end

        def popen(command, *args, &block)
          if CodexPokemonAnilNetworkOffline.updater_command?(command)
            CodexPokemonAnilNetworkOffline.request_native_update
            stream = CodexPokemonAnilNetworkOffline.empty_update_stream
            return stream unless block
            begin
              return block.call(stream)
            ensure
              stream.close if stream && !stream.closed?
            end
          end
          codex_pokemon_anil_original_popen(command, *args, &block)
        end
      end

      CodexPokemonAnilNetworkOffline.install!
    end
    """

    private static let pokemonAnilDashPacingPostload = """
    # Patch: pokemon_anil_60fps_clock_match_v1
    # Target: Pokemon Anil production candidate only.
    # Reason: match the game's original mkxp 60 FPS configuration with both the
    # native limiter and the RGSS clock. Frame-rate-derived timers/playtime keep
    # their wall-clock duration because frame_count and frame_rate advance at
    # the same rate. Hard-coded frame durations remain an A/B verification risk.
    if ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s == "pokemon_anil"
      if defined?(Graphics) && Graphics.respond_to?(:frame_rate=)
        Graphics.frame_rate = 60
        warn("pokemon_anil_60fps_clock_match_v1 installed")
      else
        warn("pokemon_anil_60fps_clock_match_v1 unavailable")
      end
    end

    # Pokemon Anil sets running speed to 5.5 and calculates @move_time inside
    # set_movement_type. A prepended module clamps the completed call before the
    # same update schedules movement and remains ahead of later class-method
    # redefinitions made by plugins. Do not wrap any per-frame movement method.
    module CodexPokemonAnilDashPacing
      MAX_MOVE_SPEED = 4.0
      MOVE_TIME = 0.125

      module GamePlayerMovementTypePatch
        def set_movement_type(movement_type, *args, &block)
          result = super
          CodexPokemonAnilDashPacing.clamp_running_movement(self, movement_type)
          result
        end
      end

      def self.on_foot?
        global = defined?($PokemonGlobal) ? $PokemonGlobal : nil
        return true if global.nil?
        [
          :bicycle, :surfing, :diving,
          :descending_waterfall, :ascending_waterfall,
          :rockclimb, :lavasurfing,
          :descending_lavafall, :ascending_lavafall,
          :crossing_whirlpool, :crossing_lavaswirl,
          :lifting
        ].each do |name|
          return false if global.respond_to?(name) && global.send(name)
        end
        true
      rescue Exception
        true
      end

      def self.player?(object)
        defined?($game_player) && !object.nil? && object.equal?($game_player)
      rescue Exception
        false
      end

      def self.clamp_running_movement(object, movement_type)
        return unless movement_type.to_sym == :running
        return unless player?(object) && on_foot?
        return if object.instance_variable_get(:@move_route_forcing)

        before =
          if object.respond_to?(:move_speed)
            object.move_speed
          else
            object.instance_variable_get(:@move_speed)
          end
        object.move_speed = MAX_MOVE_SPEED if object.respond_to?(:move_speed=)
        object.instance_variable_set(:@move_speed, MAX_MOVE_SPEED)
        object.instance_variable_set(:@move_time, MOVE_TIME)
        emit_first_clamp_once(before)
      rescue Exception
      end

      def self.emit_installation_once
        return if @installation_emitted
        @installation_emitted = true
        emit("compat_dash_pacing profile=pokemon_anil event=installed strategy=prepend move_speed=4.0 move_time=0.125")
      rescue Exception
      end

      def self.emit_first_clamp_once(before)
        return if @first_clamp_emitted
        @first_clamp_emitted = true
        emit("compat_dash_pacing profile=pokemon_anil event=first_clamp before=#{before} after=4.0 move_time=0.125")
      rescue Exception
      end

      def self.install!
        return false unless defined?(Game_Player)
        return false unless Game_Player.method_defined?(:set_movement_type)
        unless Game_Player.ancestors.include?(GamePlayerMovementTypePatch)
          Game_Player.prepend(GamePlayerMovementTypePatch)
        end
        emit_installation_once
        true
      rescue Exception
        false
      end

      def self.emit(message)
        line = "RGSS Ruby telemetry: #{message}"
        if defined?(System) && System.respond_to?(:telemetry)
          System.telemetry(line)
        elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
          MKXP.telemetry(line)
        elsif defined?(MKXP) && MKXP.respond_to?(:puts)
          MKXP.puts(line)
        elsif defined?(System) && System.respond_to?(:puts)
          System.puts(line)
        else
          Kernel.puts(line)
        end
      rescue Exception
      end
    end

    CodexPokemonAnilDashPacing.install!
    """

    private static let ruby18MacOSEnvCompat = """
    module RunnerMacOSEnvCompat
      module_function

      def normalize_path(value)
        return nil if value.nil?
        path = value.to_s.strip
        return nil if path.empty?
        path
      end

      def ensure_directory(path)
        return nil if !path || path.empty?
        return path if File.directory?(path)
        begin
          Dir.mkdir(path)
        rescue Errno::EEXIST
        rescue SystemCallError
        end
        File.directory?(path) ? path : nil
      end

      def resolve_temp_root
        [
          ENV["MKXPZ_TEMP_ROOT"],
          ENV["TEMP"],
          ENV["TMP"],
          ENV["TMPDIR"],
          "/tmp"
        ].each do |candidate|
          path = normalize_path(candidate)
          next if !path
          return path if File.directory?(path)
          created = ensure_directory(path)
          return created if created
        end
        "/tmp"
      end

      def install!
        temp_root = resolve_temp_root
        ENV["TEMP"] = temp_root
        ENV["TMP"] = temp_root
        ENV["TMPDIR"] = temp_root
      end
    end

    RunnerMacOSEnvCompat.install!
    """

    private static let ruby18EncodingCompat = """
    unless defined?(Encoding)
      module Encoding
      end
    end

    module Encoding
      class RunnerEncoding
        attr_reader :name

        def initialize(name)
          @name = name.to_s
        end

        def to_s
          @name
        end

        def inspect
          "#<Encoding:" + @name + ">"
        end

        def ==(other)
          other.respond_to?(:to_s) && other.to_s == @name
        end
      end unless const_defined?(:RunnerEncoding)

      UTF_8 = RunnerEncoding.new("UTF-8") unless const_defined?(:UTF_8)
      ASCII_8BIT = RunnerEncoding.new("ASCII-8BIT") unless const_defined?(:ASCII_8BIT)
      BINARY = ASCII_8BIT unless const_defined?(:BINARY)

      class << self
        def default_external
          @default_external ||= UTF_8
        end

        def default_external=(value)
          @default_external = normalize_encoding(value)
        end

        def default_internal
          @default_internal ||= UTF_8
        end

        def default_internal=(value)
          @default_internal = normalize_encoding(value)
        end

        def find(value)
          normalize_encoding(value)
        end

        def compatible?(*_values)
          default_internal || default_external || UTF_8
        end

        def locale_charmap
          default_external.to_s
        end

        def name_list
          [UTF_8.to_s, ASCII_8BIT.to_s]
        end

        def aliases
          {
            "BINARY" => ASCII_8BIT.to_s,
            "UTF8" => UTF_8.to_s
          }
        end

        private

        def normalize_encoding(value)
          case value
          when nil
            UTF_8
          when RunnerEncoding
            value
          else
            name = value.respond_to?(:name) ? value.name.to_s : value.to_s
            if name == ASCII_8BIT.to_s || name == BINARY.to_s
              ASCII_8BIT
            else
              RunnerEncoding.new(name.empty? ? UTF_8.to_s : name)
            end
          end
        end
      end
    end

    class String
      unless method_defined?(:force_encoding)
        def force_encoding(*_args)
          self
        end
      end

      unless method_defined?(:encode)
        def encode(*_args)
          self.dup
        end
      end

      unless method_defined?(:valid_encoding?)
        def valid_encoding?
          true
        end
      end

      unless method_defined?(:bytesize)
        def bytesize
          size
        end
      end
    end
    """

    private static let ruby18TextInputCompatPostload = """
    unless defined?(RUNNER_RUBY18_TEXT_INPUT_COMPAT)
      RUNNER_RUBY18_TEXT_INPUT_COMPAT = true

      module RunnerRuby18TextInputCompat
        TEXT_NAVIGATION_KEY_CODES = [
          0x08, 0x09, 0x0D, 0x1B,
          0x23, 0x24, 0x25, 0x26, 0x27, 0x28,
          0x2E,
          0x10, 0x11, 0x12,
          0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5
        ].freeze

        def self.emit(message)
          return unless ENV["MKXPZ_RGSS_TELEMETRY"] == "1"
          line = "RGSS Ruby telemetry: #{message}"
          if defined?(System) && System.respond_to?(:telemetry)
            System.telemetry(line)
          elsif defined?(MKXP) && MKXP.respond_to?(:telemetry)
            MKXP.telemetry(line)
          elsif defined?(MKXP) && MKXP.respond_to?(:puts)
            MKXP.puts(line)
          elsif defined?(System) && System.respond_to?(:puts)
            System.puts(line)
          else
            Kernel.puts(line)
          end
        rescue
        end

        def self.enable_text_input
          @text_input_active = true
          Input.text_input = true if defined?(Input) && Input.respond_to?(:text_input=)
          emit("text_input_mode=on")
        rescue
        end

        def self.disable_text_input
          @text_input_active = false
          Input.text_input = false if defined?(Input) && Input.respond_to?(:text_input=)
          emit("text_input_mode=off")
        rescue
        end

        def self.keyboard_enabled?
          !defined?(USEKEYBOARD) || USEKEYBOARD
        rescue
          true
        end

        def self.text_input_active?
          return true if @text_input_active == true
          return false unless defined?(Input) && Input.respond_to?(:text_input)
          !!Input.text_input
        rescue
          @text_input_active == true
        end

        def self.suppress_raw_key?(key_code)
          return false unless text_input_active?
          !TEXT_NAVIGATION_KEY_CODES.include?(key_code.to_i)
        rescue
          false
        end

        def self.scene_name
          ($scene && $scene.class) ? $scene.class.name.to_s : ""
        rescue
          ""
        end

        def self.each_pending_text_character
          return [] unless text_input_active?
          return [] unless defined?(Input) && Input.respond_to?(:gets)
          pending = Input.gets.to_s
          return [] if pending.empty?
          if pending.respond_to?(:each_char)
            pending.each_char.to_a
          else
            pending.scan(/./m)
          end
        rescue
          []
        end

        def self.consume_pending_text_into(window)
          return false if window.nil?
          if window.respond_to?(:active)
            return false unless window.active
          end
          return false unless window.respond_to?(:insert)
          count = 0
          each_pending_text_character.each do |char|
            next if char.nil? || char.empty?
            code = char.respond_to?(:ord) ? char.ord : char[0].to_i
            next if code == 0x0D || code == 0x0A || code == 0x08 || code == 0x1B
            window.insert(char)
            count += 1
          end
          if count > 0
            window.refresh if window.respond_to?(:refresh)
            emit("compat_text_input_character_consumed scene=#{scene_name} target=#{window.class.name} count=#{count}")
            return true
          end
          false
        rescue
          false
        end
      end

      if defined?(Window_TextEntry_Keyboard)
        Window_TextEntry_Keyboard.class_eval do
          unless instance_methods.map { |m| m.to_s }.include?("runner_ruby18_text_input_update")
            alias_method :runner_ruby18_text_input_update, :update
            def update(*args, &block)
              return if RunnerRuby18TextInputCompat.consume_pending_text_into(self)
              runner_ruby18_text_input_update(*args, &block)
            end
          end

          unless instance_methods.map { |m| m.to_s }.include?("runner_ruby18_text_input_initialize")
            alias_method :runner_ruby18_text_input_initialize, :initialize
            def initialize(*args, &block)
              runner_ruby18_text_input_initialize(*args, &block)
              RunnerRuby18TextInputCompat.enable_text_input
            end
          end

          unless instance_methods.map { |m| m.to_s }.include?("runner_ruby18_text_input_dispose")
            alias_method :runner_ruby18_text_input_dispose, :dispose
            def dispose(*args, &block)
              RunnerRuby18TextInputCompat.disable_text_input
              runner_ruby18_text_input_dispose(*args, &block)
            end
          end
        end
      end

      if defined?(PokemonEntryScene)
        PokemonEntryScene.class_eval do
          unless instance_methods.map { |m| m.to_s }.include?("runner_ruby18_text_input_pbStartScene")
            alias_method :runner_ruby18_text_input_pbStartScene, :pbStartScene
            def pbStartScene(*args, &block)
              RunnerRuby18TextInputCompat.enable_text_input if RunnerRuby18TextInputCompat.keyboard_enabled?
              runner_ruby18_text_input_pbStartScene(*args, &block)
            end
          end

          unless instance_methods.map { |m| m.to_s }.include?("runner_ruby18_text_input_pbEndScene")
            alias_method :runner_ruby18_text_input_pbEndScene, :pbEndScene
            def pbEndScene(*args, &block)
              RunnerRuby18TextInputCompat.disable_text_input
              runner_ruby18_text_input_pbEndScene(*args, &block)
            end
          end
        end
      end

      Object.class_eval do
        private
        if private_instance_methods.map { |m| m.to_s }.include?("pb_free_text_with_on_input") &&
           !private_instance_methods.map { |m| m.to_s }.include?("runner_ruby18_text_input_pb_free_text_with_on_input")
          alias_method :runner_ruby18_text_input_pb_free_text_with_on_input, :pb_free_text_with_on_input
          def pb_free_text_with_on_input(*args, &block)
            RunnerRuby18TextInputCompat.enable_text_input
            begin
              runner_ruby18_text_input_pb_free_text_with_on_input(*args, &block)
            ensure
              RunnerRuby18TextInputCompat.disable_text_input
            end
          end
        end
      end

      module Kernel
        class << self
          if (method_defined?(:pbFreeText) || private_method_defined?(:pbFreeText)) &&
             !method_defined?(:runner_ruby18_text_input_pbFreeText) &&
             !private_method_defined?(:runner_ruby18_text_input_pbFreeText)
            alias_method :runner_ruby18_text_input_pbFreeText, :pbFreeText
            def pbFreeText(*args, &block)
              RunnerRuby18TextInputCompat.enable_text_input
              begin
                runner_ruby18_text_input_pbFreeText(*args, &block)
              ensure
                RunnerRuby18TextInputCompat.disable_text_input
              end
            end
          end
        end
      end
    end
    """

    private static let commonRubyWarningFilter = """
    module CodexRuntimeWarningPolicy
      LEGACY_CONSTANT_NAME_PATTERN = "[^\\\\s]+".freeze

      SUPPRESSED_BY_CAPABILITY = {
        "customControlsConstants" => [
          [/^(?:\\d+:)?(?:PSystem_Controls|PokemonControls|Controles):\\d+: warning: already initialized constant (?:Input::)?(?:DOWN|LEFT|RIGHT|UP|A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|LeftMouseKey|RightMouseKey)\\b/, "legacy_input_constants"],
          [/^(?:\\d+:)?OpaloCard:\\d+: warning: already initialized constant (?:Input::)?(?:DOWN|LEFT|RIGHT|UP|A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|Q|W|E|R|T|Y|U|I)\\b/, "opalo_card_input_constants"]
        ],
        "hallOfFameConstantsOverlay" => [
          [/^(?:\\d+:)?Hall:\\d+: warning: already initialized constant (?:HallOfFameScene::)?(?:SINGLEROW|ANIMATION|ANIMATIONSPEED|ENTRYWAITTIME|HALLLIMIT|ENTRYMUSIC|ALLOWEGGS|REMOVEBARS|FINALFADESPEED|OPACITY|BASECOLOR|SHADOWCOLOR)\\b/, "hall_constants"]
        ],
        "walkRunOverlay" => [
          [/^(?:\\d+:)?Transiciones:\\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\\b/, "transition_constants"],
          [/^(?:\\d+:)?LukaUtilities:\\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\\b/, "transition_constants"]
        ]
      }

      SUPPRESSED_BY_PROFILE = {
        "customLegacyControlsPack" => [
          [/^(?:\\d+:)?(?:PSystem_Controls|PokemonControls|Controles):\\d+: warning: already initialized constant (?:Input::)?(?:DOWN|LEFT|RIGHT|UP|A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|LeftMouseKey|RightMouseKey)\\b/, "legacy_input_constants"],
          [/^(?:\\d+:)?Hall:\\d+: warning: already initialized constant (?:HallOfFameScene::)?(?:SINGLEROW|ANIMATION|ANIMATIONSPEED|ENTRYWAITTIME|HALLLIMIT|ENTRYMUSIC|ALLOWEGGS|REMOVEBARS|FINALFADESPEED|OPACITY|BASECOLOR|SHADOWCOLOR)\\b/, "hall_constants"],
          [/^(?:\\d+:)?OpaloCard:\\d+: warning: already initialized constant (?:Input::)?(?:DOWN|LEFT|RIGHT|UP|A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|Q|W|E|R|T|Y|U|I)\\b/, "opalo_card_input_constants"],
          [/^(?:\\d+:)?Transiciones:\\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\\b/, "transition_constants"],
          [/^(?:\\d+:)?LukaUtilities:\\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\\b/, "transition_constants"],
          [/^(?:\\d+:)?PBSpecies:\\d+: warning: already initialized constant #{LEGACY_CONSTANT_NAME_PATTERN}\\b/, "pbspecies_constants"],
          [/^(?:\\d+:)?PBMoves:\\d+: warning: already initialized constant #{LEGACY_CONSTANT_NAME_PATTERN}\\b/, "pbmoves_constants"],
          [/^(?:\\d+:)?PBItems:\\d+: warning: already initialized constant #{LEGACY_CONSTANT_NAME_PATTERN}\\b/, "pbitems_constants"],
          [/^(?:\\d+:)?PBAbilities:\\d+: warning: already initialized constant #{LEGACY_CONSTANT_NAME_PATTERN}\\b/, "pbabilities_constants"],
          [/^(?:\\d+:)?PBTypes:\\d+: warning: already initialized constant #{LEGACY_CONSTANT_NAME_PATTERN}\\b/, "pbtypes_constants"],
          [/^(?:\\d+:)?PBTrainers:\\d+: warning: already initialized constant #{LEGACY_CONSTANT_NAME_PATTERN}\\b/, "pbtrainers_constants"]
        ],
        "referenceParityPack" => [
          [/^(?:\\d+:)?PSystem_Controls:\\d+: warning: already initialized constant (?:Input::)?(?:DOWN|LEFT|RIGHT|UP|A|B|C|X|Y|Z|L|R|SHIFT|CTRL|ALT|F5|F6|F7|F8|F9|LeftMouseKey|RightMouseKey)\\b/, "legacy_input_constants"],
          [/^(?:\\d+:)?Transiciones:\\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\\b/, "transition_constants"],
          [/^(?:\\d+:)?LukaUtilities:\\d+: warning: already initialized constant (?:VIEWPORT_HEIGHT|VIEWPORT_OFFSET|USEBATTLEBASES)\\b/, "transition_constants"],
          [/^PBMoves:\\d+: warning: already initialized constant SECRETSWORD\\b/, "pbmoves_secret_sword"],
          [/^PBItems:\\d+: warning: already initialized constant SASSYMINT\\b/, "pbitems_sassy_mint"]
        ]
      }

      FIXED_PATTERNS = [
        [/^(?:\\d+:)?PokeBattle_Battler:\\d+: warning: found = in conditional, should be ==/, "legacy_conditional_parse"],
        [/^(?:\\d+:)?(?:eval|PokeBattle_Battler):\\d+: warning: found [`']?= literal[`']? in conditional, should be ==/, "legacy_conditional_parse"],
        [/Object#id will be deprecated; use Object#object_id/, "object_id_deprecation"],
        [/Dir\\.exists\\?\\/File\\.exists\\? has been deprecated|File\\.exists\\? has been deprecated|Dir\\.exists\\? has been deprecated/, "legacy_exists_deprecation"],
        [/^(?:\\d+:)?PB(?:Species|Moves|Items|Abilities|Types|Trainers):\\d+: warning: already initialized constant #{LEGACY_CONSTANT_NAME_PATTERN}\\b/, "legacy_pb_constants"]
      ]

      ANIL_FIXED_PATTERNS = [
        [/^WARNING: mkxp-z version .+Essentials was designed for mkxp-z version/, "anil_mkxp_version_advisory"],
        [/^WARNING: .*Essentials may not work properly\\./, "anil_mkxp_version_advisory"]
      ]

      @emitted = {}

      class FilteredStream
        def initialize(target)
          @target = target
          @buffer = ""
        end

        def write(value)
          @buffer << value.to_s
          flush_complete_lines
          value
        end

        def puts(*args)
          if args.empty?
            write("\\n")
          else
            args.each do |arg|
              write(arg.to_s)
              write("\\n")
            end
          end
          nil
        end

        def print(*args)
          args.each do |arg|
            write(arg.to_s)
          end
          nil
        end

        def <<(value)
          write(value)
          self
        end

        def flush
          if !@buffer.empty?
            forward_or_suppress(@buffer)
            @buffer = ""
          end
          @target.flush if @target.respond_to?(:flush)
          nil
        end

        def sync
          @target.sync if @target.respond_to?(:sync)
        end

        def sync=(value)
          @target.sync = value if @target.respond_to?(:sync=)
        end

        def tty?
          @target.respond_to?(:tty?) ? @target.tty? : false
        end

        def method_missing(method_name, *args, &block)
          @target.send(method_name, *args, &block)
        end

        def respond_to?(method_name, include_private = false)
          super || @target.respond_to?(method_name, include_private)
        end

        private

        def flush_complete_lines
          while (newline_index = @buffer.index("\\n"))
            line = @buffer.slice!(0, newline_index + 1)
            forward_or_suppress(line)
          end
        end

        def forward_or_suppress(line)
          text = line.to_s.sub(/\\n\\z/, "")
          return if CodexRuntimeWarningPolicy.suppress?(text)
          @target.write(line)
        end
      end

      class << self
        def capabilities
          @capabilities ||= ENV["MKXPZ_ESSENTIALS_SCRIPT_PACK_CAPABILITIES"].to_s.split(",").map { |value|
            value.to_s.strip
          }.reject { |value| value.nil? || value.empty? }
        rescue StandardError
          []
        end

        def certified_profile
          ENV["MKXPZ_CERTIFIED_RUNTIME_PROFILE"].to_s
        rescue StandardError
          ""
        end

        def emit_once(label)
          return if @emitted[label]
          @emitted[label] = true
          payload = "RGSS Warning filter: suppressed=#{label}"
          if defined?(MKXP) && MKXP.respond_to?(:puts)
            MKXP.puts(payload)
          elsif defined?(System) && System.respond_to?(:puts)
            System.puts(payload)
          else
            Kernel.puts(payload)
          end
        rescue StandardError
          nil
        end

        def suppress?(text)
          string = text.to_s
          FIXED_PATTERNS.each do |pattern, label|
            if string =~ pattern
              emit_once(label)
              return true
            end
          end

          if certified_profile.include?("pokemon_anil")
            ANIL_FIXED_PATTERNS.each do |pattern, label|
              if string =~ pattern
                emit_once(label)
                return true
              end
            end
          end

          capabilities.each do |capability|
            (SUPPRESSED_BY_CAPABILITY[capability] || []).each do |pattern, label|
              if string =~ pattern
                emit_once(label)
                return true
              end
            end
          end

          profile = ENV["MKXPZ_ESSENTIALS_SCRIPT_PACK_PROFILE"].to_s
          (SUPPRESSED_BY_PROFILE[profile] || []).each do |pattern, label|
            if string =~ pattern
              emit_once(label)
              return true
            end
          end

          false
        end

        def install!
          if defined?($stderr) && !($stderr.is_a?(FilteredStream))
            $stderr = FilteredStream.new($stderr)
          end

          if defined?(Warning) && Warning.respond_to?(:warn)
            class << Warning
              unless method_defined?(:codex_runtime_warning_without_filter)
                alias_method :codex_runtime_warning_without_filter, :warn

                def warn(*args)
                  text = args.empty? ? "" : args.first.to_s
                  return if CodexRuntimeWarningPolicy.suppress?(text)
                  codex_runtime_warning_without_filter(*args)
                end
                ruby2_keywords(:warn) if respond_to?(:ruby2_keywords, true)
              end
            end
          elsif defined?(Kernel) && Kernel.respond_to?(:warn)
            ::Kernel.module_eval do
              unless method_defined?(:codex_runtime_warning_without_filter)
                alias_method :codex_runtime_warning_without_filter, :warn

                def warn(*args)
                  text = args.empty? ? "" : args.first.to_s
                  return if CodexRuntimeWarningPolicy.suppress?(text)
                  codex_runtime_warning_without_filter(*args)
                end
                ruby2_keywords(:warn) if respond_to?(:ruby2_keywords, true)
              end
            end
          end
        end
      end
    end

    CodexRuntimeWarningPolicy.install!
    """

    private static let ruby18WarningFilter = [
        commonRubyWarningFilter
    ].joined(separator: "\n")

    private static let ruby30WarningFilter = [
        commonRubyWarningFilter
    ].joined(separator: "\n")

    private static let ruby18CoreCompat = [
        """
    unless defined?(RUNNER_RUBY18_LEGACY_COMPAT)
      RUNNER_RUBY18_LEGACY_COMPAT = true

      class Object
        unless method_defined?(:runner_object_id_without_deprecation)
          if method_defined?(:object_id)
            alias_method :runner_object_id_without_deprecation, :object_id
            def id
              runner_object_id_without_deprecation
            end
          elsif method_defined?(:id)
            alias_method :runner_object_id_without_deprecation, :id
            def object_id
              runner_object_id_without_deprecation
            end
          end
        end
      end

      class Dir
        unless respond_to?(:exists?)
          def self.exists?(*args, &block)
            if respond_to?(:exist?)
              exist?(*args, &block)
            else
              FileTest.directory?(args.first)
            end
          end
        end
      end

      class File
        unless respond_to?(:exists?)
          def self.exists?(*args, &block)
            if respond_to?(:exist?)
              exist?(*args, &block)
            else
              FileTest.exist?(args.first)
            end
          end
        end
      end
    end
    """
    ].joined(separator: "\n")

    /// Every object answers `id`, as on Ruby 1.8.
    private static let objectIDCompat = """
      class Object
        unless method_defined?(:runner_object_id_without_deprecation)
          alias_method :runner_object_id_without_deprecation, :object_id

          def id
            runner_object_id_without_deprecation
          end
        end
      end
    """

    /// A game made for a later Ruby may count on `id` and `type` being its
    /// own: `entry.respond_to?(:id) ? entry.id : entry` tells a data entry
    /// from its identifier. ruby_classic_wrap.rb has just defined them.
    private static let noObjectIDCompat = """
      [Object, Kernel, NilClass, TrueClass].each do |owner|
        [:id, :type].each do |name|
          owner.send(:remove_method, name) if owner.instance_methods(false).include?(name)
        end
      end
    """

    private static func ruby30CoreCompat(objectsHaveID: Bool) -> String {
        """
    unless defined?(RUNNER_RUBY30_LEGACY_COMPAT)
      RUNNER_RUBY30_LEGACY_COMPAT = true

    \(objectsHaveID ? objectIDCompat : noObjectIDCompat)

      class Dir
        unless respond_to?(:exists?)
          def self.exists?(*args, &block)
            if respond_to?(:exist?)
              exist?(*args, &block)
            else
              FileTest.directory?(args.first)
            end
          end
        end
      end

      class File
        unless respond_to?(:exists?)
          def self.exists?(*args, &block)
            if respond_to?(:exist?)
              exist?(*args, &block)
            else
              FileTest.exist?(args.first)
            end
          end
        end
      end

      # Ruby 1.9 removed Thread.critical, which older scripts set to true and
      # back to false around saving. The value only has to be remembered.
      unless Thread.respond_to?(:critical=)
        class << Thread
          attr_accessor :critical
        end
        Thread.critical = false
      end
    end
    """
    }
}
