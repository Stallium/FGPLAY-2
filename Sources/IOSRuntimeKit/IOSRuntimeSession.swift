import CryptoKit
import Darwin
import Foundation
import OSLog
import PlayerCore

/// Shared, idempotent storage primitive for the iOS host. It avoids asking
/// Foundation to create the same directory repeatedly and skips atomic file
/// replacement when the serialized payload is unchanged.
public enum IOSStorageCoordinator {
    private static let registry = IOSPreparedDirectoryRegistry()
    private static let logger = Logger(
        subsystem: "com.alvarito.fgplay2.ios",
        category: "Storage"
    )

    @discardableResult
    public static func ensureDirectory(
        at url: URL,
        fileManager: FileManager = .default
    ) throws -> Bool {
        let created = try registry.ensureDirectory(
            at: url.standardizedFileURL,
            fileManager: fileManager
        )
        logger.debug("operation=directory created=\(created)")
        return created
    }

    @discardableResult
    public static func writeIfChanged(
        _ data: Data,
        to url: URL,
        options: Data.WritingOptions = .atomic,
        fileManager: FileManager = .default
    ) throws -> Bool {
        let existing = try? Data(contentsOf: url)
        logger.debug("operation=read result=\(existing == nil ? "missing" : "present")")
        if existing == data {
            logger.debug("operation=write result=unchanged bytes=\(data.count)")
            return false
        }
        try ensureDirectory(at: url.deletingLastPathComponent(), fileManager: fileManager)
        try data.write(to: url, options: options)
        logger.debug("operation=write result=updated bytes=\(data.count)")
        return true
    }
}

public struct IOSRuntimeDiagnosticLogFiles: Equatable, Sendable {
    public let current: URL
    public let previous: URL
}

/// Keeps one bounded native log plus the immediately preceding session. The
/// native writer enforces the per-session byte ceiling; this host-side
/// rotation prevents that ceiling from accumulating across app launches.
public enum IOSRuntimeDiagnosticLogStore {
    public static let currentFilename = "native-runtime.log"
    public static let previousFilename = "native-runtime.previous.log"

    @discardableResult
    public static func rotateAndPrepare(
        in runtimeRootURL: URL,
        fileManager: FileManager = .default
    ) throws -> IOSRuntimeDiagnosticLogFiles {
        try IOSStorageCoordinator.ensureDirectory(
            at: runtimeRootURL,
            fileManager: fileManager
        )
        let current = runtimeRootURL.appendingPathComponent(
            currentFilename,
            isDirectory: false
        )
        let previous = runtimeRootURL.appendingPathComponent(
            previousFilename,
            isDirectory: false
        )

        if fileManager.fileExists(atPath: previous.path) {
            try fileManager.removeItem(at: previous)
        }
        if fileManager.fileExists(atPath: current.path) {
            try fileManager.moveItem(at: current, to: previous)
        }
        try Data().write(to: current, options: .atomic)

        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var currentForMetadata = current
        try? currentForMetadata.setResourceValues(values)
        var previousForMetadata = previous
        try? previousForMetadata.setResourceValues(values)

        return IOSRuntimeDiagnosticLogFiles(
            current: current,
            previous: previous
        )
    }
}

private final class IOSPreparedDirectoryRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var preparedPaths: Set<String> = []

    func ensureDirectory(at url: URL, fileManager: FileManager) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !preparedPaths.contains(url.path) else { return false }

        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else {
                throw CocoaError(.fileWriteFileExists)
            }
            preparedPaths.insert(url.path)
            return false
        }
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        preparedPaths.insert(url.path)
        return true
    }
}

public enum IOSRuntimeState: Equatable, Sendable {
    case idle
    case prepared
    case running
    case paused
    case stopping
    case stopped
    case failed(String)
    case requiresRelaunch
}

public struct IOSSessionConfiguration: Equatable, Sendable {
    public let gameID: UUID
    public let gameRootURL: URL
    public let saveRootURL: URL
    public let runtimeRootURL: URL
    public let profile: GameRuntimeRecipe
    public let gameContentFingerprint: String
    /// Effective settings derived from the game itself. Without a plan the
    /// recipe's own values are used, exactly as before.
    public let launchPlan: GameLaunchPlan
    /// Offline, or online once the player allows it (asked on first use).
    public let networkPolicy: NativeNetworkPolicy

    public init(
        gameID: UUID,
        gameRootURL: URL,
        saveRootURL: URL,
        runtimeRootURL: URL,
        profile: GameRuntimeRecipe,
        gameContentFingerprint: String = "",
        launchPlan: GameLaunchPlan? = nil,
        networkPolicy: NativeNetworkPolicy = .certifiedOffline
    ) {
        self.gameID = gameID
        self.gameRootURL = gameRootURL
        self.saveRootURL = saveRootURL
        self.runtimeRootURL = runtimeRootURL
        self.profile = profile
        self.gameContentFingerprint = gameContentFingerprint
        self.launchPlan = launchPlan ?? GameLaunchPlan(recipe: profile, autoProfile: nil)
        self.networkPolicy = networkPolicy
    }

    /// The game asks the player before its first connection unless the
    /// player already said no for this game.
    public static func networkPolicy(
        for permission: GameInternetPermission?
    ) -> NativeNetworkPolicy {
        permission == .denied ? .certifiedOffline : .gameOnline
    }
}

public enum IOSRuntimeError: LocalizedError, Equatable, Sendable {
    case invalidTransition(from: String, action: String)
    case engineNotIntegrated
    case runtimeBuildIdentityInvalid(String)
    case nativeEngineCapabilitiesMissing([String])
    case nativeEngine(String)

    public var errorDescription: String? {
        switch self {
        case .invalidTransition(let state, let action):
            return "No se puede ejecutar \(action) desde el estado \(state)."
        case .engineNotIntegrated:
            return "Esta versión de FGplay no incluye el motor para jugar a RPG Maker."
        case .runtimeBuildIdentityInvalid(let reason):
            return "La instalación no ha superado la verificación del motor: \(reason)"
        case .nativeEngineCapabilitiesMissing(let capabilities):
            return "El motor iOS instalado está obsoleto; faltan capacidades: \(capabilities.joined(separator: ", "))."
        case .nativeEngine(let message):
            return "El juego no ha podido completar la operación: \(message)"
        }
    }
}

public actor IOSRuntimeSession {
    private static let logger = Logger(
        subsystem: "com.alvarito.fgplay2.ios",
        category: "NativeRuntime"
    )

    public private(set) var state: IOSRuntimeState = .idle
    public private(set) var configuration: IOSSessionConfiguration?
    public private(set) var buildIdentity: IOSRuntimeBuildIdentity?
    public private(set) var turboRuntimeConfigurationFingerprint: String?
    /// A current, canonical session configuration can support universal Turbo
    /// without claiming that the game content has a whole-runtime certificate.
    public private(set) var universalRuntimeConfigurationFingerprint: String?
    public private(set) var nativeDiagnosticLogURL: URL?
    /// True only after the native event loop has accepted a game. Storage
    /// preparation and bridge configuration do not consume the single session.
    public private(set) var hasHandedGameToNativeEngine = false
    private var preparationGeneration: UUID?
    private var startingGeneration: UUID?
    private let nativeBridge: any IOSNativeEngineControlling
    private let buildIdentityExpectation: IOSRuntimeBuildIdentityExpectation?
    private let buildIdentityLoadFailure: String?
    private let requiresBuildIdentity: Bool
    private let runtimeAttestationTimeout: Duration

    public init(nativeBridge: any IOSNativeEngineControlling = NativeEngineBridge.shared) {
        self.nativeBridge = nativeBridge
        runtimeAttestationTimeout = .seconds(2)
        requiresBuildIdentity = nativeBridge is NativeEngineBridge
        if requiresBuildIdentity {
            do {
                buildIdentityExpectation = try IOSRuntimeBuildIdentityExpectation.load()
                buildIdentityLoadFailure = nil
            } catch {
                buildIdentityExpectation = nil
                buildIdentityLoadFailure = error.localizedDescription
            }
        } else {
            buildIdentityExpectation = nil
            buildIdentityLoadFailure = nil
        }
    }

    init(
        nativeBridge: any IOSNativeEngineControlling,
        buildIdentityExpectation: IOSRuntimeBuildIdentityExpectation?,
        buildIdentityLoadFailure: String? = nil,
        requiresBuildIdentity: Bool,
        runtimeAttestationTimeout: Duration = .seconds(2)
    ) {
        self.nativeBridge = nativeBridge
        self.buildIdentityExpectation = buildIdentityExpectation
        self.buildIdentityLoadFailure = buildIdentityLoadFailure
        self.requiresBuildIdentity = requiresBuildIdentity
        self.runtimeAttestationTimeout = runtimeAttestationTimeout
    }

    public func prepare(_ configuration: IOSSessionConfiguration) throws {
        guard !hasHandedGameToNativeEngine, state == .idle || state == .stopped else {
            throw invalidTransition(action: "preparar")
        }
        self.configuration = configuration
        preparationGeneration = UUID()
        startingGeneration = nil
        buildIdentity = nil
        turboRuntimeConfigurationFingerprint = nil
        universalRuntimeConfigurationFingerprint = nil
        nativeDiagnosticLogURL = nil
        state = .prepared
    }

    public func start(
        onNativeSessionReset: (@Sendable () async -> Void)? = nil
    ) async throws {
        guard state == .prepared else {
            throw invalidTransition(action: "iniciar")
        }
        guard case .linked = nativeBridge.linkStatus else {
            throw IOSRuntimeError.engineNotIntegrated
        }
        guard let configuration else {
            throw invalidTransition(action: "iniciar sin configuración")
        }
        guard startingGeneration == nil, let generation = preparationGeneration else {
            throw invalidTransition(action: "iniciar una preparación ya en curso")
        }
        startingGeneration = generation
        defer {
            if startingGeneration == generation { startingGeneration = nil }
        }

        do {
            try IOSStorageCoordinator.ensureDirectory(at: configuration.saveRootURL)
            try IOSStorageCoordinator.ensureDirectory(at: configuration.runtimeRootURL)
            try IOSStorageCoordinator.writeIfChanged(
                Data(configuration.launchPlan.engineProfileIdentifier.utf8),
                to: configuration.runtimeRootURL.appendingPathComponent(
                    ".certified-profile",
                    isDirectory: false
                )
            )
            try IOSStorageCoordinator.writeIfChanged(
                Data(configuration.launchPlan.launchFlagsFileContents.utf8),
                to: configuration.runtimeRootURL.appendingPathComponent(
                    ".fgplay-launch-flags",
                    isDirectory: false
                )
            )
            let overlayURL = configuration.runtimeRootURL.appendingPathComponent(
                "fgplay-overlay.json", isDirectory: false)
            if let overlay = configuration.launchPlan.engineConfigOverlay {
                try IOSStorageCoordinator.writeIfChanged(overlay, to: overlayURL)
            } else if FileManager.default.fileExists(atPath: overlayURL.path) {
                try FileManager.default.removeItem(at: overlayURL)
            }

            prepareNativeDiagnosticLog(
                in: configuration.runtimeRootURL
            )
            try nativeBridge.resetSession()
            let observedResetAttestation =
                nativeBridge.runtimeConfigurationAttestation() == nil
            await onNativeSessionReset?()
            // The host callback suspends this actor. stop() (or a subsequent
            // prepare) may have run meanwhile; never revive that old launch.
            try Task.checkCancellation()
            guard state == .prepared, preparationGeneration == generation else {
                throw CancellationError()
            }
            let nativeConfiguration = NativeEngineSessionConfiguration(
                managedConfigurationURL: configuration.runtimeRootURL,
                userDataURL: configuration.saveRootURL,
                rubyVersion: configuration.launchPlan.effectiveRecipe.nativeRubyVersion,
                syntaxTransformMode: configuration.launchPlan.usesLegacySyntax ? .legacy : .disabled,
                // Only profiles that genuinely require a host-owned fixed
                // limiter should override the game. Pokemon Z deliberately
                // owns Graphics.frame_rate itself; pinning it to 60 here
                // bypasses its normal pacing and produced visible hitches on
                // ProMotion devices.
                fixedFramesPerSecond: Int32(
                    configuration.profile.customFixedFramerate ?? 0
                ),
                verticalAlignment: .topCenter,
                isPostloadEnabled: true,
                usesInGameKeyboard: configuration.profile.usesNativeInGameKeyboard,
                compatibilityEngineVersion: configuration.profile.compatibilityEngineVersion,
                networkPolicy: configuration.networkPolicy,
                certifiedProfileIdentifier: configuration.launchPlan.engineProfileIdentifier,
                gameContentFingerprint:
                    configuration.gameContentFingerprint,
                audioOutputLimiterEnabled: configuration.profile.audioPolicy.enablesOutputLimiter,
                audioEffectResampler: configuration.profile.audioPolicy.preferredEffectResampler.rawValue,
                audioDiagnosticsEnabled: configuration.profile.audioPolicy.enablesDiagnosticsByDefault
            )
            try nativeBridge.configure(nativeConfiguration)
            guard let manifest = nativeBridge.buildManifest else {
                throw IOSRuntimeError.nativeEngineCapabilitiesMissing(
                    configuration.profile.requiredIOSNativeCapabilities
                        .map(\.rawValue).sorted()
                )
            }
            if requiresBuildIdentity {
                guard let buildIdentityExpectation else {
                    throw IOSRuntimeError.runtimeBuildIdentityInvalid(
                        buildIdentityLoadFailure
                            ?? IOSRuntimeBuildIdentityError.metadataMissing.localizedDescription
                    )
                }
                do {
                    buildIdentity = try buildIdentityExpectation.resolve(
                        nativeManifest: manifest
                    )
                } catch {
                    throw IOSRuntimeError.runtimeBuildIdentityInvalid(
                        error.localizedDescription + "\n" +
                            buildIdentityExpectation.shortDescription
                    )
                }
            }
            let missingCapabilities = configuration.profile.requiredIOSNativeCapabilities
                .subtracting(manifest.capabilities)
                .map(\.rawValue)
                .sorted()
            guard missingCapabilities.isEmpty else {
                throw IOSRuntimeError.nativeEngineCapabilitiesMissing(missingCapabilities)
            }
            if let bridge = nativeBridge as? NativeEngineBridge {
                try bridge.configureFrameDiagnostics(
                    enabled: IOSRuntimeDiagnosticsPreferences.automaticCaptureEnabled,
                    context: [
                        "gameID": configuration.gameID.uuidString.lowercased(),
                        "profile": configuration.launchPlan.engineProfileIdentifier,
                        "sessionID": UUID().uuidString.lowercased(),
                        "build": buildIdentity?.shortDescription ?? "unavailable",
                        "rootFingerprint": buildIdentity?.rootSourceFingerprint ?? "",
                        "nativeFingerprint": buildIdentity?.linkedNativeArtifactSetFingerprint ?? "",
                        "gcCoverage": "garbage_collect entry wall and collecting-thread CPU time; Ruby 1.8 lazy-sweep slices count as entries; drain covers gap plus update; CPU -1 if any entry lacks coverage; other incremental work outside entries is not included",
                        "resourceCoverage": "filesystem openRead including handler work",
                        "phaseFlags": "1=startup,2=transition,4=keyboard,8=boundary,16=noPresentation,32=multiplePresentations,64=failedSwap"
                    ])
            }
            try nativeBridge.selectGame(at: configuration.gameRootURL)
            hasHandedGameToNativeEngine = true

            // Hand-off has happened. Mark the lifecycle boundary before the
            // asynchronous attestation wait so a concurrent stop can request
            // native teardown instead of treating this as an unstarted game.
            state = .running
            guard observedResetAttestation else {
                // A representation visible immediately after reset can only
                // belong to an earlier game. Continue running at x1.
                return
            }
            let attestation =
                await waitForRuntimeConfigurationAttestation()
            guard state == .running else {
                // stop() may re-enter this actor while the monotonic wait is
                // suspended. Never publish turbo identity after teardown.
                return
            }
            turboRuntimeConfigurationFingerprint =
                attestation.flatMap(
                    Self.makeTurboRuntimeConfigurationFingerprint
                )
            universalRuntimeConfigurationFingerprint = attestation.flatMap {
                Self.makeRuntimeConfigurationFingerprint($0, requireCertification: false)
            }
        } catch is CancellationError {
            // A stale start must not close the next preparation's log or
            // overwrite its state after yielding to the lifecycle callback.
            if preparationGeneration == generation {
                closeNativeDiagnosticLog()
                preparationGeneration = nil
                state = .stopped
            }
            throw CancellationError()
        } catch let error as IOSRuntimeError {
            closeNativeDiagnosticLog()
            let message = error.localizedDescription
            state = .failed(message)
            throw error
        } catch {
            closeNativeDiagnosticLog()
            let message = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            state = .failed(message)
            throw IOSRuntimeError.nativeEngine(message)
        }
    }

    public func markEngineStarted() throws {
        guard state == .prepared else {
            throw invalidTransition(action: "confirmar arranque")
        }
        hasHandedGameToNativeEngine = true
        state = .running
    }

    public func pause() throws {
        guard state == .running else {
            throw invalidTransition(action: "pausar")
        }
        do {
            try nativeBridge.requestPause()
        } catch {
            throw IOSRuntimeError.nativeEngine(error.localizedDescription)
        }
        state = .paused
    }

    public func resume() throws {
        guard state == .paused else {
            throw invalidTransition(action: "reanudar")
        }
        do {
            try nativeBridge.requestResume()
        } catch {
            throw IOSRuntimeError.nativeEngine(error.localizedDescription)
        }
        state = .running
    }

    public func stop(
        requiresRelaunch: Bool = true,
        timeout: Duration = .seconds(10)
    ) async throws {
        try await stopAndAwaitTeardown(
            requiresRelaunch: requiresRelaunch,
            timeout: timeout
        )
    }

    /// Requests native termination once, then waits for the post-SDL teardown
    /// callback. Calls made while another stop is in flight simply join the
    /// same native lifecycle boundary instead of sending a second SDL_QUIT.
    public func stopAndAwaitTeardown(
        requiresRelaunch: Bool = true,
        timeout: Duration = .seconds(10)
    ) async throws {
        preparationGeneration = nil
        startingGeneration = nil
        // Kept for source compatibility. A caller cannot make this native
        // backend reentrant merely by opting out of the relaunch requirement.
        _ = requiresRelaunch
        if !hasHandedGameToNativeEngine {
            // There is no RGSS execution to tear down. This includes failures
            // in capability/identity checks and cancellation during preparation.
            closeNativeDiagnosticLog()
            state = .stopped
            return
        }
        switch state {
        case .stopped, .requiresRelaunch:
            closeNativeDiagnosticLog()
            return

        case .stopping:
            break

        case .running, .paused, .failed:
            let previousState = state
            state = .stopping
            do {
                try nativeBridge.requestTermination()
            } catch {
                state = previousState
                throw IOSRuntimeError.nativeEngine(error.localizedDescription)
            }

        case .idle, .prepared:
            // Defensive fallback: an accepted native session is never made
            // reusable by a host state change alone.
            closeNativeDiagnosticLog()
            state = .requiresRelaunch
            return
        }

        // The duration is a polling/reporting interval, not a destructive
        // timeout. Native code emits `.stalled` independently after ten
        // seconds and continues pumping UIKit until RGSS acknowledges.
        while !(await nativeBridge.waitForEngineTeardown(timeout: timeout)) {
            try Task.checkCancellation()
        }
        closeNativeDiagnosticLog()
        state = .requiresRelaunch
    }

    public func fail(_ message: String) {
        state = .failed(message)
    }

    private func invalidTransition(action: String) -> IOSRuntimeError {
        IOSRuntimeError.invalidTransition(from: String(describing: state), action: action)
    }

    private func prepareNativeDiagnosticLog(in runtimeRootURL: URL) {
        guard let bridge = nativeBridge as? NativeEngineBridge else {
            return
        }
        do {
            // A process-persistent engine may still hold the preceding file
            // descriptor. Close it before any filesystem rotation.
            try bridge.setDebugLogURL(nil)
            let files = try IOSRuntimeDiagnosticLogStore.rotateAndPrepare(
                in: runtimeRootURL
            )
            try bridge.setDebugLogURL(files.current)
            nativeDiagnosticLogURL = files.current
            Self.logger.info(
                "native_log=enabled file=\(files.current.lastPathComponent, privacy: .public)"
            )
        } catch {
            try? bridge.setDebugLogURL(nil)
            nativeDiagnosticLogURL = nil
            Self.logger.error(
                "native_log=disabled reason=\(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func closeNativeDiagnosticLog() {
        guard let bridge = nativeBridge as? NativeEngineBridge else {
            return
        }
        do {
            try bridge.setDebugLogURL(nil)
        } catch {
            Self.logger.error(
                "native_log=close_failed reason=\(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func waitForRuntimeConfigurationAttestation() async
        -> NativeRuntimeConfigurationAttestation? {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(
            by: runtimeAttestationTimeout
        )
        repeat {
            guard !Task.isCancelled else { return nil }
            if let attestation =
                nativeBridge.runtimeConfigurationAttestation() {
                return attestation
            }
            if clock.now >= deadline {
                return nil
            }
            try? await Task.sleep(for: .milliseconds(5))
        } while clock.now < deadline
        return nativeBridge.runtimeConfigurationAttestation()
    }

    private static func makeTurboRuntimeConfigurationFingerprint(
        _ attestation: NativeRuntimeConfigurationAttestation
    ) -> String? {
        makeRuntimeConfigurationFingerprint(attestation, requireCertification: true)
    }

    static func makeRuntimeConfigurationFingerprint(
        _ attestation: NativeRuntimeConfigurationAttestation,
        requireCertification: Bool
    ) -> String? {
        guard
            attestation.schemaVersion ==
                NativeRuntimeConfigurationAttestation
                    .supportedSchemaVersion,
            // resetSessionState guarantees 0 before launch; exactly one final
            // Config publication must therefore be generation 1.
            attestation.generation == 1,
            (!requireCertification || attestation.isCertificationEligible)
        else {
            return nil
        }

        let canonicalData = Data(
            attestation.canonicalRepresentation.utf8
        )
        guard
            !canonicalData.isEmpty,
            canonicalData.count <= 1_048_576,
            let object = try? JSONSerialization.jsonObject(
                with: canonicalData
            ) as? [String: Any],
            (object["attestationSchemaVersion"] as? NSNumber)?
                .uint32Value == attestation.schemaVersion,
            object["platform"] as? String == "ios",
            let eligible = object["certificationEligible"] as? Bool,
            eligible == attestation.isCertificationEligible,
            (!requireCertification || eligible)
        else {
            return nil
        }

        // Both fields originate in the post-parse native attestation. No
        // NativeEngineSessionConfiguration/pre-parse host guess participates.
        return TurboRuntimeConfigurationIdentity.fingerprint(fields: [
            "nativeAttestationSchemaVersion":
                String(attestation.schemaVersion),
            "nativeCanonicalRepresentation":
                attestation.canonicalRepresentation
        ])
    }
}

public struct IOSGameStorageRoots: Equatable, Sendable {
    public let userDataURL: URL
    public let runtimeURL: URL
    public let backupsURL: URL
    public let isUsingLegacyUserData: Bool

    public init(
        userDataURL: URL,
        runtimeURL: URL,
        backupsURL: URL,
        isUsingLegacyUserData: Bool = false
    ) {
        self.userDataURL = userDataURL
        self.runtimeURL = runtimeURL
        self.backupsURL = backupsURL
        self.isUsingLegacyUserData = isUsingLegacyUserData
    }
}

public enum IOSLegacySaveReconciliationPolicy: Equatable, Sendable {
    /// Import only missing files. This is safe while a runtime may still be
    /// active because an older sidecar can never replace canonical UserData.
    case preserveCanonical

    /// At a proven runtime-stopped boundary, recover a sidecar save only when
    /// it is strictly newer and byte-for-byte different from the canonical
    /// file. The displaced canonical bytes are archived before replacement.
    case preferNewerSource
}

/// Resolves UUID-based storage and performs the one-time migration from the
/// previous profile-based directory. The legacy directory is never deleted;
/// it doubles as the final fallback if either safety copy fails.
public enum IOSGameStorageCoordinator {
    private struct StableFileIdentity: Equatable {
        let device: UInt64
        let inode: UInt64
        let size: Int64
        let modificationSeconds: Int64
        let modificationNanoseconds: Int64
        let changeSeconds: Int64
        let changeNanoseconds: Int64
    }

    private struct StableFileSnapshot {
        let data: Data
        let identity: StableFileIdentity
        let sha256: String
    }

    private struct PromotedSidecarFingerprint: Codable, Equatable {
        let byteCount: Int64
        let modificationSeconds: Int64
        let modificationNanoseconds: Int64
        let sha256: String
    }

    private struct PromotedSidecarReceipt: Codable, Equatable {
        let schemaVersion: Int
        let sourceRelativePath: String
        let destinationRelativePath: String
        let fingerprint: PromotedSidecarFingerprint
    }

    public static func roots(
        gameID: UUID,
        profile: GameRuntimeRecipe,
        documentsURL: URL? = nil,
        applicationSupportURL: URL? = nil
    ) -> IOSGameStorageRoots {
        let fileManager = FileManager.default
        let documents = documentsURL ?? fileManager.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        let applicationSupport = applicationSupportURL ?? fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        let storageKey = gameID.uuidString.lowercased()
        let gameSupport = applicationSupport
            .appendingPathComponent("GameData", isDirectory: true)
            .appendingPathComponent(storageKey, isDirectory: true)
        return IOSGameStorageRoots(
            userDataURL: documents
                .appendingPathComponent("GameData", isDirectory: true)
                .appendingPathComponent(storageKey, isDirectory: true)
                .appendingPathComponent("UserData", isDirectory: true),
            runtimeURL: gameSupport.appendingPathComponent("Runtime", isDirectory: true),
            backupsURL: gameSupport.appendingPathComponent("SaveBackups", isDirectory: true)
        )
    }

    public static func prepare(
        gameID: UUID,
        profile: GameRuntimeRecipe,
        documentsURL: URL? = nil,
        applicationSupportURL: URL? = nil
    ) throws -> IOSGameStorageRoots {
        let fileManager = FileManager.default
        let documents = documentsURL ?? fileManager.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        let applicationSupport = applicationSupportURL ?? fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        let roots = roots(
            gameID: gameID,
            profile: profile,
            documentsURL: documents,
            applicationSupportURL: applicationSupport
        )
        try recoverInterruptedRestore(of: roots.userDataURL)
        try bringFilesSavedBeside(roots.userDataURL)
        if fileManager.fileExists(atPath: roots.userDataURL.path) {
            return roots
        }

        // Generic recipes share configuration, never save ownership.
        guard profile.knownProfile != nil else { return roots }
        let legacyKey = profile.rawValue.replacingOccurrences(of: "/", with: "-")
        let legacyURL = documents
            .appendingPathComponent("GameData", isDirectory: true)
            .appendingPathComponent(legacyKey, isDirectory: true)
            .appendingPathComponent("UserData", isDirectory: true)
        guard fileManager.fileExists(atPath: legacyURL.path) else {
            return roots
        }

        let migrationRoot = roots.backupsURL
            .deletingLastPathComponent()
            .appendingPathComponent("MigrationBackups", isDirectory: true)
        let preservedURL = migrationRoot
            .appendingPathComponent(String(Int(Date().timeIntervalSince1970)), isDirectory: true)
            .appendingPathComponent("UserData", isDirectory: true)
        do {
            try fileManager.createDirectory(
                at: preservedURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try IOSCoordinatedDirectoryCopy.copy(from: legacyURL, to: preservedURL)
            try fileManager.createDirectory(
                at: roots.userDataURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try IOSCoordinatedDirectoryCopy.copy(from: legacyURL, to: roots.userDataURL)
            return roots
        } catch {
            try? fileManager.removeItem(at: roots.userDataURL)
            return IOSGameStorageRoots(
                userDataURL: legacyURL,
                runtimeURL: roots.runtimeURL,
                backupsURL: roots.backupsURL,
                isUsingLegacyUserData: true
            )
        }
    }

    /// Brings into UserData the saves a game has in its own folder, whatever its engine.
    static func bringSaves(
        from gameDirectoryURL: URL,
        to roots: IOSGameStorageRoots,
        profile: GameRuntimeRecipe,
        importedAt: Date?
    ) throws {
        if profile.isGameMaker8 {
            try GameMakerSaveStore.bringSaves(
                from: gameDirectoryURL,
                to: gameMakerLocations(for: roots),
                importedAt: importedAt
            )
        } else {
            try reconcileLegacySaveFiles(
                from: gameDirectoryURL,
                into: roots.userDataURL,
                policy: .preferNewerSource
            )
        }
    }

    static func gameMakerLocations(for roots: IOSGameStorageRoots) -> GameMakerSaveStore.Locations {
        let folder = roots.userDataURL.deletingLastPathComponent()
        return GameMakerSaveStore.Locations(
            saves: roots.userDataURL,
            state: folder.appendingPathComponent("GameMakerSaves.json"),
            displaced: folder.appendingPathComponent("LegacyReconciliationBackups", isDirectory: true)
        )
    }

    /// A restore swaps two folders. If the app was closed between both steps, the player's
    /// saves are in the folder that was moved aside: put them back.
    private static func recoverInterruptedRestore(of userDataURL: URL) throws {
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: userDataURL.path) else { return }
        let parent = userDataURL.deletingLastPathComponent()
        let asides = ((try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? [])
            .filter { $0.hasPrefix(".rollback-") }
            .map { parent.appendingPathComponent($0, isDirectory: true) }
        guard let newest = asides.max(by: {
            (KeptSaves.lastSaved(in: $0) ?? .distantPast) < (KeptSaves.lastSaved(in: $1) ?? .distantPast)
        }) else { return }
        try fileManager.moveItem(at: newest, to: userDataURL)
    }

    // MARK: - Saves of games that left the library

    /// Writes down whose saves these are, for when the game is imported again.
    public static func recordOwner(
        _ owner: SaveOwner,
        gameID: UUID,
        documentsURL: URL? = nil
    ) throws {
        let folder = gameDataURL(documentsURL: documentsURL)
            .appendingPathComponent(gameID.uuidString.lowercased(), isDirectory: true)
        try owner.save(to: folder.appendingPathComponent(SaveOwner.fileName))
    }

    public static func recordOwnerIfPlayed(_ owner: SaveOwner, gameID: UUID, documentsURL: URL? = nil) {
        let folder = gameDataURL(documentsURL: documentsURL)
            .appendingPathComponent(gameID.uuidString.lowercased(), isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try? recordOwner(owner, gameID: gameID, documentsURL: documentsURL)
    }

    public static func savesOwner(of gameID: UUID, documentsURL: URL? = nil) -> SaveOwner? {
        SaveOwner.load(from: gameDataURL(documentsURL: documentsURL)
            .appendingPathComponent(gameID.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent(SaveOwner.fileName))
    }

    /// Saves in this device whose game is not in `libraryIDs`.
    public static func keptSaves(notIn libraryIDs: Set<UUID>, documentsURL: URL? = nil) -> [KeptSaves] {
        let root = gameDataURL(documentsURL: documentsURL)
        return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).compactMap { name in
            let folder = root.appendingPathComponent(name, isDirectory: true)
            guard let id = UUID(uuidString: name), !libraryIDs.contains(id),
                  let owner = SaveOwner.load(from: folder.appendingPathComponent(SaveOwner.fileName)),
                  let date = KeptSaves.lastSaved(in: folder.appendingPathComponent("UserData", isDirectory: true))
            else { return nil }
            return KeptSaves(gameID: id, owner: owner, lastSavedAt: date)
        }
    }

    /// A new copy of the game takes over saves that were kept. The save files that come inside
    /// it have today's date once unpacked, and must not replace the player's.
    public static func handOverSaves(
        of gameID: UUID,
        profile: GameRuntimeRecipe,
        toCopyAt gameDirectoryURL: URL,
        documentsURL: URL? = nil,
        applicationSupportURL: URL? = nil
    ) throws {
        let roots = roots(
            gameID: gameID,
            profile: profile,
            documentsURL: documentsURL,
            applicationSupportURL: applicationSupportURL
        )
        if profile.isGameMaker8 {
            try GameMakerSaveStore.acceptNewCopy(gameDirectoryURL, at: gameMakerLocations(for: roots))
        } else {
            try setAsideBundledSaves(in: gameDirectoryURL, keeping: roots.userDataURL)
        }
    }

    private static func setAsideBundledSaves(in gameRootURL: URL, keeping userDataURL: URL) throws {
        let sourceRoot = gameRootURL.standardizedFileURL
        let destinationRoot = userDataURL.standardizedFileURL
        for candidate in try legacySaveCandidates(in: sourceRoot, fileManager: .default)
        where FileManager.default.fileExists(
            atPath: destinationRoot.appendingPathComponent(candidate.relativePath).path
        ) {
            let snapshot = try stableRegularFileSnapshot(at: candidate.source)
            let receiptData = try encodedReceipt(PromotedSidecarReceipt(
                schemaVersion: 1,
                sourceRelativePath: try relativePath(of: candidate.source, under: sourceRoot),
                destinationRelativePath: candidate.relativePath,
                fingerprint: fingerprint(for: snapshot)
            ))
            try writeReceiptIfNeeded(
                receiptData,
                to: promotedSidecarReceiptURL(for: receiptData, destinationRoot: destinationRoot)
            )
        }
    }

    private static func gameDataURL(documentsURL: URL?) -> URL {
        let fileManager = FileManager.default
        let documents = documentsURL ?? fileManager.urls(
            for: .documentDirectory, in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        return documents.appendingPathComponent("GameData", isDirectory: true)
    }

    /// Imports save files left beside an older imported game into the UUID
    /// UserData directory. Early mobile builds and some game-specific RTP
    /// helpers could keep writing there. The default policy never overwrites
    /// canonical data. A runtime-stopped caller can opt into recovering a
    /// strictly newer sidecar; both the sidecar and an archived copy of the
    /// displaced canonical bytes are retained.
    @discardableResult
    public static func reconcileLegacySaveFiles(
        from gameRootURL: URL,
        into userDataURL: URL,
        policy: IOSLegacySaveReconciliationPolicy = .preserveCanonical
    ) throws -> [URL] {
        let fileManager = FileManager.default
        let sourceRoot = gameRootURL.standardizedFileURL
        let destinationRoot = userDataURL.standardizedFileURL
        guard sourceRoot != destinationRoot,
              fileManager.fileExists(atPath: sourceRoot.path) else {
            return []
        }

        try IOSStorageCoordinator.ensureDirectory(
            at: destinationRoot,
            fileManager: fileManager
        )
        try secureEnsureDirectory(
            at: destinationRoot,
            under: destinationRoot.deletingLastPathComponent()
        )
        var candidates = try legacySaveCandidates(
            in: sourceRoot,
            fileManager: fileManager
        )

        var preparedSourceSnapshots: [String: StableFileSnapshot] = [:]
        if policy == .preferNewerSource {
            for candidate in candidates {
                preparedSourceSnapshots[candidate.source.standardizedFileURL.path] =
                    try stableRegularFileSnapshot(at: candidate.source)
            }
            // Multiple legacy locations can flatten onto one canonical path
            // (for example Game.rxdata and Save/Game.rxdata). Consume the
            // newest immutable snapshot first so the atomic publication time
            // cannot hide a genuinely newer sibling later in this pass.
            candidates.sort { lhs, rhs in
                guard lhs.relativePath == rhs.relativePath else {
                    return lhs.relativePath < rhs.relativePath
                }
                guard let left = preparedSourceSnapshots[lhs.source.standardizedFileURL.path],
                      let right = preparedSourceSnapshots[rhs.source.standardizedFileURL.path] else {
                    return lhs.source.path < rhs.source.path
                }
                let leftTime = (
                    left.identity.modificationSeconds,
                    left.identity.modificationNanoseconds
                )
                let rightTime = (
                    right.identity.modificationSeconds,
                    right.identity.modificationNanoseconds
                )
                return leftTime > rightTime
            }
            var selectedDestinations: Set<String> = []
            candidates = candidates.filter { candidate in
                selectedDestinations.insert(candidate.relativePath).inserted
            }
        }

        var imported: [URL] = []
        var recoveryRoot: URL?
        for candidate in candidates {
            let destination = destinationRoot.appendingPathComponent(
                candidate.relativePath,
                isDirectory: false
            )
            try secureEnsureDirectory(
                at: destination.deletingLastPathComponent(),
                under: destinationRoot.deletingLastPathComponent()
            )
            guard policy == .preferNewerSource else {
                guard !fileManager.fileExists(atPath: destination.path) else { continue }
                let sourceSnapshot = try stableRegularFileSnapshot(at: candidate.source)
                let receipt = PromotedSidecarReceipt(
                    schemaVersion: 1,
                    sourceRelativePath: try relativePath(of: candidate.source, under: sourceRoot),
                    destinationRelativePath: candidate.relativePath,
                    fingerprint: fingerprint(for: sourceSnapshot)
                )
                let receiptData = try encodedReceipt(receipt)
                let receiptURL = try promotedSidecarReceiptURL(
                    for: receiptData,
                    destinationRoot: destinationRoot
                )
                guard try !receiptExistsAndMatches(receiptData, at: receiptURL) else {
                    continue
                }
                let published = try securePublish(
                    sourceSnapshot.data,
                    to: destination,
                    expectedDestination: nil
                )
                do {
                    try writeReceiptIfNeeded(receiptData, to: receiptURL)
                } catch {
                    try? secureRemove(destination, expected: published)
                    throw error
                }
                imported.append(destination)
                continue
            }

            guard let sourceSnapshot = preparedSourceSnapshots[
                candidate.source.standardizedFileURL.path
            ] else {
                throw IOSSaveBackupError.invalidBackup(candidate.relativePath)
            }
            let sourceRelativePath = try relativePath(
                of: candidate.source,
                under: sourceRoot
            )
            let receipt = PromotedSidecarReceipt(
                schemaVersion: 1,
                sourceRelativePath: sourceRelativePath,
                destinationRelativePath: candidate.relativePath,
                fingerprint: fingerprint(for: sourceSnapshot)
            )
            let receiptData = try encodedReceipt(receipt)
            let receiptURL = try promotedSidecarReceiptURL(
                for: receiptData,
                destinationRoot: destinationRoot
            )
            if try receiptExistsAndMatches(receiptData, at: receiptURL) {
                continue
            }

            if fileManager.fileExists(atPath: destination.path) {
                let destinationValues = try destination.resourceValues(forKeys: [
                    .isRegularFileKey,
                    .isSymbolicLinkKey,
                ])
                guard destinationValues.isRegularFile == true,
                      destinationValues.isSymbolicLink != true else {
                    continue
                }
                let destinationSnapshot = try stableRegularFileSnapshot(at: destination)
                guard shouldPromoteLegacySave(
                    sourceSnapshot,
                    over: destinationSnapshot
                ) else {
                    // The canonical save already contains the same bytes or
                    // is newer. Mark this exact sidecar as consumed as well;
                    // otherwise a later intentional restore with a historical
                    // mtime could make this stale file appear current again.
                    try writeReceiptIfNeeded(receiptData, to: receiptURL)
                    continue
                }

                let operationRecoveryRoot: URL
                if let recoveryRoot {
                    operationRecoveryRoot = recoveryRoot
                } else {
                    let created = destinationRoot.deletingLastPathComponent()
                        .appendingPathComponent(
                            "LegacyReconciliationBackups",
                            isDirectory: true
                        )
                        .appendingPathComponent(
                            UUID().uuidString.lowercased(),
                            isDirectory: true
                        )
                    recoveryRoot = created
                    operationRecoveryRoot = created
                }
                try replaceCanonicalSave(
                    at: destination,
                    with: sourceSnapshot,
                    replacing: destinationSnapshot,
                    relativePath: candidate.relativePath,
                    recoveryRoot: operationRecoveryRoot,
                    receiptData: receiptData,
                    receiptURL: receiptURL,
                    fileManager: fileManager
                )
                imported.append(destination)
                continue
            }

            let published = try securePublish(
                sourceSnapshot.data,
                to: destination,
                expectedDestination: nil
            )
            do {
                try writeReceiptIfNeeded(receiptData, to: receiptURL)
            } catch {
                try? secureRemove(destination, expected: published)
                throw error
            }
            imported.append(destination)
        }
        return imported
    }

    /// Removes save sidecars from an app-owned staging copy before that copy
    /// replaces an existing installation. The original folder selected in
    /// Files is never modified. Canonical UUID-owned UserData remains the sole
    /// source of truth, so a freshly extracted but stale save cannot win only
    /// because its filesystem modification date is newer.
    @discardableResult
    public static func removeLegacySaveSidecars(
        from stagedGameRootURL: URL
    ) throws -> [String] {
        let fileManager = FileManager.default
        let sourceRoot = stagedGameRootURL.standardizedFileURL
        guard fileManager.fileExists(atPath: sourceRoot.path) else { return [] }

        let candidates = try updateSaveSidecarCandidates(
            in: sourceRoot,
            fileManager: fileManager
        )
        var removedPaths: [String] = []
        var removedSources: Set<String> = []
        for candidate in candidates {
            try Task.checkCancellation()
            let source = candidate.source.standardizedFileURL
            guard removedSources.insert(source.path).inserted else { continue }
            let relativeSourcePath = try relativePath(of: source, under: sourceRoot)
            try fileManager.removeItem(at: source)
            removedPaths.append(relativeSourcePath)
        }
        return removedPaths.sorted()
    }

    /// Removes from the staged copy of a new version every save the player
    /// already has, whatever its name: just unpacked, it would look newer and
    /// replace the player's on the next launch.
    public static func removeSaves(from stagedGameRootURL: URL, alreadyIn userDataURL: URL) throws {
        let fileManager = FileManager.default
        for candidate in try legacySaveCandidates(in: stagedGameRootURL.standardizedFileURL, fileManager: fileManager)
        where fileManager.fileExists(atPath: userDataURL.appendingPathComponent(candidate.relativePath).path) {
            try fileManager.removeItem(at: candidate.source)
        }
    }

    private static func shouldPromoteLegacySave(
        _ source: StableFileSnapshot,
        over destination: StableFileSnapshot
    ) -> Bool {
        let sourceTime = (
            source.identity.modificationSeconds,
            source.identity.modificationNanoseconds
        )
        let destinationTime = (
            destination.identity.modificationSeconds,
            destination.identity.modificationNanoseconds
        )
        guard sourceTime > destinationTime else { return false }
        return source.sha256 != destination.sha256
    }

    private static func replaceCanonicalSave(
        at destination: URL,
        with source: StableFileSnapshot,
        replacing canonical: StableFileSnapshot,
        relativePath: String,
        recoveryRoot: URL,
        receiptData: Data,
        receiptURL: URL,
        fileManager: FileManager
    ) throws {
        let preferredRecoveryURL = recoveryRoot.appendingPathComponent(
            relativePath,
            isDirectory: false
        )
        let recoveryURL = uniqueRecoveryURL(
            preferred: preferredRecoveryURL,
            fileManager: fileManager
        )
        try secureEnsureDirectory(
            at: recoveryURL.deletingLastPathComponent(),
            under: recoveryRoot.deletingLastPathComponent().deletingLastPathComponent()
        )
        let recoverySnapshot = try securePublish(
            canonical.data,
            to: recoveryURL,
            expectedDestination: nil
        )
        guard recoverySnapshot.sha256 == canonical.sha256 else {
            throw IOSSaveBackupError.hashMismatch(relativePath)
        }

        var published: StableFileSnapshot?
        do {
            let newCanonical = try securePublish(
                source.data,
                to: destination,
                expectedDestination: canonical
            )
            published = newCanonical
            guard newCanonical.sha256 == source.sha256 else {
                throw IOSSaveBackupError.hashMismatch(relativePath)
            }
            try writeReceiptIfNeeded(receiptData, to: receiptURL)
        } catch {
            if let published {
                _ = try? securePublish(
                    canonical.data,
                    to: destination,
                    expectedDestination: published
                )
            }
            throw error
        }
    }

    private static func fingerprint(
        for snapshot: StableFileSnapshot
    ) -> PromotedSidecarFingerprint {
        PromotedSidecarFingerprint(
            byteCount: snapshot.identity.size,
            modificationSeconds: snapshot.identity.modificationSeconds,
            modificationNanoseconds: snapshot.identity.modificationNanoseconds,
            sha256: snapshot.sha256
        )
    }

    private static func encodedReceipt(_ receipt: PromotedSidecarReceipt) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(receipt)
    }

    private static func promotedSidecarReceiptURL(
        for receiptData: Data,
        destinationRoot: URL
    ) throws -> URL {
        let receiptRoot = destinationRoot.deletingLastPathComponent()
            .appendingPathComponent("LegacyReconciliationReceipts", isDirectory: true)
        try secureEnsureDirectory(
            at: receiptRoot,
            under: destinationRoot.deletingLastPathComponent()
        )
        return receiptRoot.appendingPathComponent(
            "\(SHA256.hash(data: receiptData).hexString).json",
            isDirectory: false
        )
    }

    private static func receiptExistsAndMatches(
        _ receiptData: Data,
        at receiptURL: URL
    ) throws -> Bool {
        guard FileManager.default.fileExists(atPath: receiptURL.path) else { return false }
        return try stableRegularFileSnapshot(at: receiptURL).data == receiptData
    }

    private static func writeReceiptIfNeeded(
        _ receiptData: Data,
        to receiptURL: URL
    ) throws {
        if try receiptExistsAndMatches(receiptData, at: receiptURL) { return }
        do {
            _ = try securePublish(
                receiptData,
                to: receiptURL,
                expectedDestination: nil
            )
        } catch {
            // Another reconciler may have published the same immutable
            // receipt after our initial lookup.
            if try receiptExistsAndMatches(receiptData, at: receiptURL) { return }
            throw error
        }
    }

    private static func relativePath(of url: URL, under root: URL) throws -> String {
        let rootComponents = root.standardizedFileURL.pathComponents
        let components = url.standardizedFileURL.pathComponents
        guard components.count > rootComponents.count,
              Array(components.prefix(rootComponents.count)) == rootComponents else {
            throw IOSSaveBackupError.invalidBackup(url.lastPathComponent)
        }
        return components.dropFirst(rootComponents.count).joined(separator: "/")
    }

    private static func stableRegularFileSnapshot(at url: URL) throws -> StableFileSnapshot {
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        }
        guard descriptor >= 0 else { throw posixError(path: url.path) }
        defer { Darwin.close(descriptor) }
        return try stableRegularFileSnapshot(
            descriptor: descriptor,
            path: url.path
        )
    }

    private static func stableRegularFileSnapshot(
        descriptor: Int32,
        path: String
    ) throws -> StableFileSnapshot {
        var before = stat()
        guard Darwin.fstat(descriptor, &before) == 0 else {
            throw posixError(path: path)
        }
        guard (before.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              before.st_size >= 0 else {
            throw IOSSaveBackupError.invalidBackup(path)
        }
        guard Darwin.lseek(descriptor, 0, SEEK_SET) >= 0 else {
            throw posixError(path: path)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        let data = try handle.readToEnd() ?? Data()
        var after = stat()
        guard Darwin.fstat(descriptor, &after) == 0 else {
            throw posixError(path: path)
        }
        let beforeIdentity = stableIdentity(from: before)
        let afterIdentity = stableIdentity(from: after)
        guard beforeIdentity == afterIdentity,
              Int64(data.count) == beforeIdentity.size else {
            throw IOSSaveBackupError.hashMismatch(path)
        }
        return StableFileSnapshot(
            data: data,
            identity: beforeIdentity,
            sha256: SHA256.hash(data: data).hexString
        )
    }

    private static func stableIdentity(from value: stat) -> StableFileIdentity {
        StableFileIdentity(
            device: UInt64(value.st_dev),
            inode: UInt64(value.st_ino),
            size: Int64(value.st_size),
            modificationSeconds: Int64(value.st_mtimespec.tv_sec),
            modificationNanoseconds: Int64(value.st_mtimespec.tv_nsec),
            changeSeconds: Int64(value.st_ctimespec.tv_sec),
            changeNanoseconds: Int64(value.st_ctimespec.tv_nsec)
        )
    }

    @discardableResult
    private static func securePublish(
        _ data: Data,
        to destination: URL,
        expectedDestination: StableFileSnapshot?
    ) throws -> StableFileSnapshot {
        let parent = destination.deletingLastPathComponent()
        let directoryDescriptor = parent.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        }
        guard directoryDescriptor >= 0 else { throw posixError(path: parent.path) }
        defer { Darwin.close(directoryDescriptor) }

        let destinationName = destination.lastPathComponent
        try validateDestination(
            named: destinationName,
            in: directoryDescriptor,
            expected: expectedDestination
        )

        let temporaryName = ".legacy-save-\(UUID().uuidString.lowercased())"
        let temporaryDescriptor = temporaryName.withCString { name in
            Darwin.openat(
                directoryDescriptor,
                name,
                O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
                mode_t(S_IRUSR | S_IWUSR)
            )
        }
        guard temporaryDescriptor >= 0 else { throw posixError(path: parent.path) }
        var temporaryExists = true
        defer {
            Darwin.close(temporaryDescriptor)
            if temporaryExists {
                _ = temporaryName.withCString {
                    Darwin.unlinkat(directoryDescriptor, $0, 0)
                }
            }
        }

        try writeAll(data, to: temporaryDescriptor, path: destination.path)
        guard Darwin.fsync(temporaryDescriptor) == 0 else {
            throw posixError(path: destination.path)
        }

        // Revalidate after staging, immediately before the atomic rename. A
        // concurrently saved canonical file is never overwritten.
        try validateDestination(
            named: destinationName,
            in: directoryDescriptor,
            expected: expectedDestination
        )
        let renameResult = temporaryName.withCString { temporary in
            destinationName.withCString { final in
                Darwin.renameat(directoryDescriptor, temporary, directoryDescriptor, final)
            }
        }
        guard renameResult == 0 else { throw posixError(path: destination.path) }
        temporaryExists = false
        guard Darwin.fsync(directoryDescriptor) == 0 else {
            throw posixError(path: parent.path)
        }

        let published = try snapshot(
            named: destinationName,
            in: directoryDescriptor,
            path: destination.path
        )
        guard published.sha256 == SHA256.hash(data: data).hexString else {
            throw IOSSaveBackupError.hashMismatch(destination.path)
        }
        return published
    }

    private static func validateDestination(
        named name: String,
        in directoryDescriptor: Int32,
        expected: StableFileSnapshot?
    ) throws {
        let current = try optionalSnapshot(
            named: name,
            in: directoryDescriptor,
            path: name
        )
        guard let expected else {
            guard current == nil else {
                throw IOSSaveBackupError.invalidBackup("el destino cambió antes de publicar")
            }
            return
        }
        guard let current,
              current.identity == expected.identity,
              current.sha256 == expected.sha256 else {
            throw IOSSaveBackupError.invalidBackup("el destino cambió durante la reconciliación")
        }
    }

    private static func optionalSnapshot(
        named name: String,
        in directoryDescriptor: Int32,
        path: String
    ) throws -> StableFileSnapshot? {
        let descriptor = name.withCString {
            Darwin.openat(directoryDescriptor, $0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        }
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw posixError(path: path)
        }
        defer { Darwin.close(descriptor) }
        return try stableRegularFileSnapshot(descriptor: descriptor, path: path)
    }

    private static func snapshot(
        named name: String,
        in directoryDescriptor: Int32,
        path: String
    ) throws -> StableFileSnapshot {
        guard let result = try optionalSnapshot(
            named: name,
            in: directoryDescriptor,
            path: path
        ) else {
            throw IOSSaveBackupError.invalidBackup(path)
        }
        return result
    }

    private static func secureRemove(
        _ url: URL,
        expected: StableFileSnapshot
    ) throws {
        let parent = url.deletingLastPathComponent()
        let directoryDescriptor = parent.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        }
        guard directoryDescriptor >= 0 else { throw posixError(path: parent.path) }
        defer { Darwin.close(directoryDescriptor) }
        try validateDestination(
            named: url.lastPathComponent,
            in: directoryDescriptor,
            expected: expected
        )
        let result = url.lastPathComponent.withCString {
            Darwin.unlinkat(directoryDescriptor, $0, 0)
        }
        guard result == 0 else { throw posixError(path: url.path) }
        guard Darwin.fsync(directoryDescriptor) == 0 else {
            throw posixError(path: parent.path)
        }
    }

    private static func writeAll(
        _ data: Data,
        to descriptor: Int32,
        path: String
    ) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < rawBuffer.count {
                let written = Darwin.write(
                    descriptor,
                    base.advanced(by: offset),
                    rawBuffer.count - offset
                )
                if written < 0 {
                    if errno == EINTR { continue }
                    throw posixError(path: path)
                }
                guard written > 0 else {
                    throw IOSSaveBackupError.invalidBackup(path)
                }
                offset += written
            }
        }
    }

    private static func secureEnsureDirectory(
        at target: URL,
        under root: URL
    ) throws {
        let rootComponents = root.standardizedFileURL.pathComponents
        let targetComponents = target.standardizedFileURL.pathComponents
        guard targetComponents.count >= rootComponents.count,
              Array(targetComponents.prefix(rootComponents.count)) == rootComponents else {
            throw IOSSaveBackupError.invalidBackup(target.path)
        }
        var descriptor = root.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        }
        guard descriptor >= 0 else { throw posixError(path: root.path) }
        defer { Darwin.close(descriptor) }

        for component in targetComponents.dropFirst(rootComponents.count) {
            var next = component.withCString {
                Darwin.openat(descriptor, $0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            }
            if next < 0, errno == ENOENT {
                let created = component.withCString {
                    Darwin.mkdirat(descriptor, $0, mode_t(S_IRWXU))
                }
                guard created == 0 || errno == EEXIST else {
                    throw posixError(path: target.path)
                }
                next = component.withCString {
                    Darwin.openat(descriptor, $0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
                }
            }
            guard next >= 0 else { throw posixError(path: target.path) }
            Darwin.close(descriptor)
            descriptor = next
        }
    }

    private static func posixError(path: String) -> NSError {
        let code = errno
        return NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(code),
            userInfo: [NSFilePathErrorKey: path]
        )
    }

    private static func uniqueRecoveryURL(
        preferred: URL,
        fileManager: FileManager
    ) -> URL {
        guard fileManager.fileExists(atPath: preferred.path) else { return preferred }

        let directory = preferred.deletingLastPathComponent()
        let ext = preferred.pathExtension
        let stem = preferred.deletingPathExtension().lastPathComponent
        let uniqueName = ext.isEmpty
            ? "\(stem)-\(UUID().uuidString.lowercased())"
            : "\(stem)-\(UUID().uuidString.lowercased()).\(ext)"
        return directory.appendingPathComponent(uniqueName, isDirectory: false)
    }

    private static func legacySaveCandidates(
        in sourceRoot: URL,
        fileManager: FileManager
    ) throws -> [(source: URL, relativePath: String)] {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isRegularFileKey,
            .isSymbolicLinkKey,
        ]
        let rootItems = try fileManager.contentsOfDirectory(
            at: sourceRoot,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )

        var candidates: [(source: URL, relativePath: String)] = []
        for item in rootItems {
            let values = try item.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true else { continue }
            if values.isRegularFile == true,
               isLegacySaveFile(item.lastPathComponent) {
                candidates.append((item, item.lastPathComponent))
                continue
            }
            guard values.isDirectory == true,
                  SaveFolderName.matches(item.lastPathComponent) else {
                continue
            }
            candidates.append(contentsOf: try saveFiles(in: item))
        }
        return candidates
    }

    private static func updateSaveSidecarCandidates(
        in sourceRoot: URL,
        fileManager: FileManager
    ) throws -> [(source: URL, relativePath: String)] {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isRegularFileKey,
            .isSymbolicLinkKey,
        ]
        let rootItems = try fileManager.contentsOfDirectory(
            at: sourceRoot,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )

        var candidates: [(source: URL, relativePath: String)] = []
        for item in rootItems {
            let values = try item.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true else { continue }
            if values.isRegularFile == true,
               isRecognizedRootSaveSidecar(item.lastPathComponent) {
                candidates.append((item, item.lastPathComponent))
                continue
            }
            guard values.isDirectory == true,
                  SaveFolderName.matches(item.lastPathComponent) else {
                continue
            }
            // An explicitly named Save directory is save-owned, but still
            // retain unrelated README/config files inside it.
            candidates.append(contentsOf: try saveFiles(in: item))
        }
        return candidates
    }

    private static func isRecognizedRootSaveSidecar(_ name: String) -> Bool {
        var normalized = name.lowercased()
        if normalized == "lastsave.dat" { return true }

        let saveExtensions = [".bak", ".rxdata", ".rvdata", ".rvdata2"]
        var removedExtension = false
        var didStrip = true
        while didStrip {
            didStrip = false
            for ext in saveExtensions where normalized.hasSuffix(ext) {
                normalized.removeLast(ext.count)
                removedExtension = true
                didStrip = true
                break
            }
        }
        guard removedExtension else { return false }
        // "Game.rxdata", and the slots beside it: "Game_2.rxdata", "Game_autosave.rxdata".
        return normalized == "game" ||
            normalized.hasPrefix("game_") ||
            normalized.hasPrefix("save") ||
            normalized.hasPrefix("partida") ||
            normalized.hasPrefix("slot")
    }

    private static func saveFiles(in directoryURL: URL) throws -> [(source: URL, relativePath: String)] {
        let fileManager = FileManager.default
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
        ]
        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return [] }
        let rootComponents = directoryURL.standardizedFileURL.pathComponents
        var result: [(source: URL, relativePath: String)] = []
        while let item = enumerator.nextObject() as? URL {
            let values = try item.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true,
                  isLegacySaveFile(item.lastPathComponent) else { continue }
            let components = item.standardizedFileURL.pathComponents
            guard components.count > rootComponents.count,
                  Array(components.prefix(rootComponents.count)) == rootComponents else {
                continue
            }
            result.append((
                item,
                components.dropFirst(rootComponents.count).joined(separator: "/")
            ))
        }
        return result
    }

    private static func isLegacySaveFile(_ name: String) -> Bool {
        let lowercased = name.lowercased()
        if lowercased == "lastsave.dat" { return true }
        return lowercased.hasSuffix(".rxdata") ||
            lowercased.hasSuffix(".rvdata") ||
            lowercased.hasSuffix(".rvdata2") ||
            lowercased.hasSuffix(".bak")
    }
}

public enum IOSSaveBackupKind: String, Codable, CaseIterable, Sendable {
    case manual
    case automatic
    case recovery
    case experimentalTurboSafety
    case universalTurboSafety

    public var displayName: String {
        switch self {
        case .manual: "Manual"
        case .automatic: "Automática"
        case .recovery: "Recuperación"
        case .experimentalTurboSafety: "Seguridad Turbo EXP"
        case .universalTurboSafety: "Seguridad Turbo universal"
        }
    }
}

public struct IOSSaveBackupMetadata: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let kind: IOSSaveBackupKind
    public var name: String
    public let sizeInBytes: Int64
    public let fileCount: Int

    public init(
        id: UUID,
        createdAt: Date,
        kind: IOSSaveBackupKind,
        name: String,
        sizeInBytes: Int64,
        fileCount: Int
    ) {
        self.id = id
        self.createdAt = createdAt
        self.kind = kind
        self.name = name
        self.sizeInBytes = sizeInBytes
        self.fileCount = fileCount
    }
}

public enum IOSSaveBackupError: LocalizedError, Equatable, Sendable {
    case userDataNotFound
    case emptyUserData
    case backupNotFound(UUID)
    case invalidBackup(String)
    case hashMismatch(String)

    public var errorDescription: String? {
        switch self {
        case .userDataNotFound:
            "Este juego todavía no ha guardado ninguna partida que copiar."
        case .emptyUserData:
            "Todavía no hay ninguna partida guardada que copiar."
        case .backupNotFound:
            "La copia seleccionada ya no existe."
        case .invalidBackup(let reason):
            "La copia de partida no es válida: \(reason)"
        case .hashMismatch(let path):
            "La verificación SHA-256 no coincide para \(path)."
        }
    }
}

private struct IOSSaveBackupFileDigest: Codable, Equatable, Sendable {
    let path: String
    let sizeInBytes: Int64
    let sha256: String
}

private struct IOSSaveBackupHashManifest: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let files: [IOSSaveBackupFileDigest]
}

/// Versioned, whole-directory save copies. Every operation builds into a
/// staging directory first and validates hashes before publishing it.
public actor IOSSaveBackupStore {
    public static let automaticRetentionLimit = AutomaticSaveCopyRetention.limit
    public static let experimentalTurboRetentionLimit = 5
    public static let universalTurboRetentionLimit = 5

    public let userDataURL: URL
    public let backupsRootURL: URL

    public init(userDataURL: URL, backupsRootURL: URL) {
        self.userDataURL = userDataURL
        self.backupsRootURL = backupsRootURL
    }

    @discardableResult
    public func create(
        kind: IOSSaveBackupKind,
        name: String? = nil
    ) throws -> IOSSaveBackupMetadata {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: userDataURL.path) else {
            throw IOSSaveBackupError.userDataNotFound
        }
        let sourceDigests = try Self.digests(in: userDataURL)
        guard !sourceDigests.isEmpty else {
            throw IOSSaveBackupError.emptyUserData
        }

        try IOSStorageCoordinator.ensureDirectory(
            at: backupsRootURL,
            fileManager: fileManager
        )
        let identifier = UUID()
        let stagingURL = backupsRootURL.appendingPathComponent(
            ".staging-\(identifier.uuidString.lowercased())",
            isDirectory: true
        )
        let finalURL = backupURL(for: identifier)
        try? fileManager.removeItem(at: stagingURL)
        try fileManager.createDirectory(at: stagingURL, withIntermediateDirectories: false)
        var published = false
        defer {
            if !published { try? fileManager.removeItem(at: stagingURL) }
        }

        let dataURL = stagingURL.appendingPathComponent("UserData", isDirectory: true)
        try IOSCoordinatedDirectoryCopy.copy(from: userDataURL, to: dataURL)
        let copiedDigests = try Self.digests(in: dataURL)
        try Self.verify(expected: sourceDigests, actual: copiedDigests)

        let manifest = IOSSaveBackupHashManifest(schemaVersion: 1, files: copiedDigests)
        try Self.encoder.encode(manifest).write(
            to: stagingURL.appendingPathComponent("hashes.json"),
            options: .atomic
        )
        let metadata = IOSSaveBackupMetadata(
            id: identifier,
            createdAt: Date(),
            kind: kind,
            name: name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? Self.defaultName(for: kind),
            sizeInBytes: copiedDigests.reduce(0) { $0 + $1.sizeInBytes },
            fileCount: copiedDigests.count
        )
        try Self.encoder.encode(metadata).write(
            to: stagingURL.appendingPathComponent("metadata.json"),
            options: .atomic
        )
        try fileManager.moveItem(at: stagingURL, to: finalURL)
        published = true
        switch kind {
        case .automatic:
            try enforceRetention(
                kind: .automatic,
                limit: Self.automaticRetentionLimit
            )
        case .experimentalTurboSafety:
            try enforceRetention(
                kind: .experimentalTurboSafety,
                limit: Self.experimentalTurboRetentionLimit
            )
        case .universalTurboSafety:
            try enforceRetention(
                kind: .universalTurboSafety,
                limit: Self.universalTurboRetentionLimit
            )
        case .manual, .recovery:
            break
        }
        return metadata
    }

    /// Makes an automatic copy unless one of the copies already holds exactly these saves.
    /// Returns nil when there was nothing new to protect.
    @discardableResult
    public func createAutomaticIfNeeded() throws -> IOSSaveBackupMetadata? {
        guard FileManager.default.fileExists(atPath: userDataURL.path) else { return nil }
        let signature = try Self.contentSignature(at: userDataURL)
        let coveredURL = backupsRootURL.appendingPathComponent("covered-saves.txt")
        let copies = try list()
        if let covered = try? String(contentsOf: coveredURL, encoding: .utf8),
           copies.contains(where: { covered == signature + $0.id.uuidString }) { return nil }
        let current = try Self.digests(in: userDataURL)
        guard !current.isEmpty else { return nil }
        let covering = copies.first { copy in
            let hashURL = backupURL(for: copy.id).appendingPathComponent("hashes.json")
            return (try? Self.decoder.decode(
                IOSSaveBackupHashManifest.self, from: Data(contentsOf: hashURL)
            ))?.files == current
        }
        let created = covering == nil ? try create(kind: .automatic) : nil
        // Only a shortcut for the next check: without it the saves are hashed again.
        if let copy = created ?? covering, try Self.contentSignature(at: userDataURL) == signature {
            try? Data((signature + copy.id.uuidString).utf8).write(to: coveredURL, options: .atomic)
        }
        return created
    }

    public func list() throws -> [IOSSaveBackupMetadata] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: backupsRootURL.path) else { return [] }
        return try fileManager.contentsOfDirectory(
            at: backupsRootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ).compactMap { url in
            guard UUID(uuidString: url.lastPathComponent) != nil else { return nil }
            return try? Self.decoder.decode(
                IOSSaveBackupMetadata.self,
                from: Data(contentsOf: url.appendingPathComponent("metadata.json"))
            )
        }.sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    public func rename(id: UUID, to name: String) throws -> IOSSaveBackupMetadata {
        let metadataURL = backupURL(for: id).appendingPathComponent("metadata.json")
        guard FileManager.default.fileExists(atPath: metadataURL.path) else {
            throw IOSSaveBackupError.backupNotFound(id)
        }
        var metadata = try Self.decoder.decode(
            IOSSaveBackupMetadata.self,
            from: Data(contentsOf: metadataURL)
        )
        metadata.name = name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? Self.defaultName(for: metadata.kind)
        try IOSStorageCoordinator.writeIfChanged(
            Self.encoder.encode(metadata),
            to: metadataURL
        )
        return metadata
    }

    public func delete(id: UUID) throws {
        let url = backupURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw IOSSaveBackupError.backupNotFound(id)
        }
        try FileManager.default.removeItem(at: url)
    }

    /// No recovery is needed on a fresh installation. Existing save bytes must
    /// still be backed up successfully before either local or cloud publication.
    public func createRecoveryIfNeeded(name: String) throws -> IOSSaveBackupMetadata? {
        guard try !Self.digests(in: userDataURL).isEmpty else { return nil }
        return try create(kind: .recovery, name: name)
    }

    /// Verifies the staged directory and protects any existing save before
    /// publication. Returns nil when there were no local files to protect.
    @discardableResult
    public func restore(id: UUID) throws -> IOSSaveBackupMetadata? {
        let fileManager = FileManager.default
        let selectedURL = backupURL(for: id)
        let selectedDataURL = selectedURL.appendingPathComponent("UserData", isDirectory: true)
        let hashURL = selectedURL.appendingPathComponent("hashes.json")
        guard fileManager.fileExists(atPath: selectedDataURL.path),
              fileManager.fileExists(atPath: hashURL.path) else {
            throw IOSSaveBackupError.backupNotFound(id)
        }
        let manifest = try Self.decoder.decode(
            IOSSaveBackupHashManifest.self,
            from: Data(contentsOf: hashURL)
        )
        guard manifest.schemaVersion == 1 else {
            throw IOSSaveBackupError.invalidBackup("versión de manifiesto desconocida")
        }
        try Self.verify(expected: manifest.files, actual: Self.digests(in: selectedDataURL))

        let recovery = try createRecoveryIfNeeded(name: "Antes de restaurar")
        let parentURL = userDataURL.deletingLastPathComponent()
        let stagingURL = parentURL.appendingPathComponent(
            ".restore-\(UUID().uuidString.lowercased())",
            isDirectory: true
        )
        try? fileManager.removeItem(at: stagingURL)
        defer { try? fileManager.removeItem(at: stagingURL) }
        try IOSCoordinatedDirectoryCopy.copy(from: selectedDataURL, to: stagingURL)
        try Self.verify(expected: manifest.files, actual: Self.digests(in: stagingURL))

        if fileManager.fileExists(atPath: userDataURL.path) {
            // Both folders change places in one step: closed at any point, the game finds
            // either the previous saves or the restored ones, never neither.
            guard renamex_np(stagingURL.path, userDataURL.path, UInt32(RENAME_SWAP)) == 0 else {
                throw NSError(
                    domain: NSPOSIXErrorDomain,
                    code: Int(errno),
                    userInfo: [NSFilePathErrorKey: userDataURL.path]
                )
            }
        } else {
            try fileManager.moveItem(at: stagingURL, to: userDataURL)
        }
        return recovery
    }

    public nonisolated static func contentSignature(at directoryURL: URL) throws -> String {
        let digests = try descriptors(in: directoryURL)
        let payload = digests.map {
            "\($0.path)\u{0}\($0.sizeInBytes)\u{0}\($0.modificationStamp)"
        }.joined(separator: "\n")
        return SHA256.hash(data: Data(payload.utf8)).hexString
    }

    public nonisolated static func verifiedContentSignature(
        at directoryURL: URL
    ) throws -> String {
        let digests = try digests(in: directoryURL)
        let payload = digests.map {
            "\($0.path)\u{0}\($0.sizeInBytes)\u{0}\($0.sha256)"
        }.joined(separator: "\n")
        return SHA256.hash(data: Data(payload.utf8)).hexString
    }

    private func enforceRetention(
        kind: IOSSaveBackupKind,
        limit: Int
    ) throws {
        let matching = try list()
            .filter { $0.kind == kind }
            .sorted { $0.createdAt > $1.createdAt }
        let kept = kind == .automatic
            ? AutomaticSaveCopyRetention.kept(matching.map { ($0.id, $0.createdAt) })
            : Set(matching.prefix(limit).map(\.id))
        for expired in matching where !kept.contains(expired.id) {
            try FileManager.default.removeItem(at: backupURL(for: expired.id))
        }
    }

    private func backupURL(for id: UUID) -> URL {
        backupsRootURL.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
    }

    private static func defaultName(for kind: IOSSaveBackupKind) -> String {
        switch kind {
        case .manual: "Copia manual"
        case .automatic: "Copia automática"
        case .recovery: "Copia de recuperación"
        case .experimentalTurboSafety: "Antes de Turbo EXP"
        case .universalTurboSafety: "Antes de Turbo universal"
        }
    }

    private struct FileDescriptor {
        let url: URL
        let path: String
        let sizeInBytes: Int64
        let modificationStamp: TimeInterval
    }

    private static func descriptors(in rootURL: URL) throws -> [FileDescriptor] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: rootURL.path) else { return [] }
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey,
        ]
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: Array(keys),
            // Whole-directory saves include hidden settings and companion data.
            options: []
        ) else {
            throw CocoaError(.fileReadUnknown)
        }
        let rootComponents = rootURL.standardizedFileURL.pathComponents
        var files: [FileDescriptor] = []
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: keys)
            let itemComponents = url.standardizedFileURL.pathComponents
            guard itemComponents.count > rootComponents.count,
                  Array(itemComponents.prefix(rootComponents.count)) == rootComponents else {
                throw IOSCoordinatedDirectoryCopyError.itemEscapesSource(url.path)
            }
            let path = itemComponents.dropFirst(rootComponents.count).joined(separator: "/")
            if values.isSymbolicLink == true {
                throw IOSCoordinatedDirectoryCopyError.symbolicLinkNotSupported(path)
            }
            guard values.isRegularFile == true else { continue }
            files.append(FileDescriptor(
                url: url,
                path: path,
                sizeInBytes: Int64(values.fileSize ?? 0),
                modificationStamp: values.contentModificationDate?.timeIntervalSince1970 ?? 0
            ))
        }
        return files.sorted { $0.path < $1.path }
    }

    private static func digests(in rootURL: URL) throws -> [IOSSaveBackupFileDigest] {
        try descriptors(in: rootURL).map { descriptor in
            IOSSaveBackupFileDigest(
                path: descriptor.path,
                sizeInBytes: descriptor.sizeInBytes,
                sha256: try sha256(of: descriptor.url)
            )
        }
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().hexString
    }

    private static func verify(
        expected: [IOSSaveBackupFileDigest],
        actual: [IOSSaveBackupFileDigest]
    ) throws {
        guard expected.count == actual.count else {
            throw IOSSaveBackupError.invalidBackup("el número de archivos no coincide")
        }
        for (expectedFile, actualFile) in zip(expected, actual) {
            guard expectedFile.path == actualFile.path,
                  expectedFile.sizeInBytes == actualFile.sizeInBytes,
                  expectedFile.sha256 == actualFile.sha256 else {
                throw IOSSaveBackupError.hashMismatch(expectedFile.path)
            }
        }
    }

    private static let encoder: JSONEncoder = {
        let value = JSONEncoder()
        value.dateEncodingStrategy = .iso8601
        value.outputFormatting = [.prettyPrinted, .sortedKeys]
        return value
    }()

    private static let decoder: JSONDecoder = {
        let value = JSONDecoder()
        value.dateDecodingStrategy = .iso8601
        return value
    }()
}

/// Keeps hashing and authenticated publication away from SwiftUI's main actor.
/// The game runtime is stopped whenever this coordinator is used.
public actor IOSCloudSaveRestoreCoordinator {
    private let restoreWorker: SaveSyncRestoreWorker

    public init(limits: SaveSyncPackageLimits = .init()) {
        restoreWorker = SaveSyncRestoreWorker(limits: limits)
    }

    public func contentSignature(at directoryURL: URL) throws -> String {
        try IOSSaveBackupStore.verifiedContentSignature(at: directoryURL)
    }

    public func publish(
        _ snapshot: SaveSyncDecodedSnapshot,
        toSavesDirectory savesDirectory: URL,
        recipe: GameRuntimeRecipe? = nil
    ) async throws -> SaveSyncRestoreResult {
        try await restoreWorker.restore(
            snapshot,
            toSavesDirectory: savesDirectory,
            sourceState: .runtimeStopped,
            keepingLocal: { recipe?.isLeftOutOfCloud($0) == true }
        )
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

private extension Digest {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}

private extension GameRuntimeRecipe {
    var nativeRubyVersion: NativeRubyVersion {
        switch rubyVersion {
        case .ruby18:
            return .ruby18
        case .ruby19:
            return .ruby19
        case .ruby30:
            // El motor móvil ejecuta los juegos que distribuyen Ruby 3.0/3.x
            // sobre Ruby 3.1 con las transformaciones de sintaxis de legado.
            return .ruby31
        }
    }

    var usesNativeInGameKeyboard: Bool {
        // Prefer the host-owned iOS keyboard for every certified profile.
        // Modern Essentials games consume Input.gets directly; only the three
        // legacy profiles install the compatibility adapter in pokemon_input.rb.
        false
    }
}
