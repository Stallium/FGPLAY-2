import Combine
import Darwin
import Foundation
import IOSRuntimeKit
import PlayerCore
import UIKit

@MainActor
final class IOSGameRuntimeModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case launching
        case rendering
        case stopping
        case terminated(cleanly: Bool)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var renderMilestoneCount = 0
    @Published private(set) var diagnostics: NativeEngineDiagnostics?
    @Published private(set) var buildIdentity: IOSRuntimeBuildIdentity?
    @Published private(set) var textInputRequestGeneration: UInt64 = 0
    @Published private(set) var isTextInputRequested = false
    @Published private(set) var thermalStateDescription = "Normal"
    @Published private(set) var isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published private(set) var isStopping = false
    @Published private(set) var isTerminationPending = false
    @Published private(set) var isTeardownComplete = false
    @Published private(set) var requiresAppRelaunch = false
    @Published private(set) var teardownStage: IOSRuntimeTeardownStage?
    @Published private(set) var teardownElapsedSeconds = 0.0
    @Published private(set) var isTeardownStalled = false
    @Published private(set) var isSurfaceDetachmentRequested = false
    @Published private(set) var isCreatingBackup = false
    /// Where the engine draws the game image, in points of the game view.
    @Published private(set) var gameRect: NativeGameRect?
    /// What went wrong, for the player; the engine waits until it is read.
    @Published private(set) var problem: IOSGameNotice?
    /// A message of the game itself, or the result of a manual copy.
    @Published private(set) var information: IOSGameNotice?
    /// Checked when the game stops: there is a saved game, and it is the one
    /// this session opened with or the last one FGplay copied. Never assumed.
    @Published private(set) var isSavedGameIntact = false
    /// Where the game wants to connect while FGplay asks the player; the game
    /// waits for the answer.
    @Published private(set) var internetRequestDestination: String?
    /// Settings FGplay derived from the game for this launch.
    @Published private(set) var launchPlan: GameLaunchPlan?
    /// Set when a failed launch of an automatically prepared game can be
    /// retried with a correction FGplay has already stored.
    @Published private(set) var retryAdvice: GameLaunchFailureClassifier.Advice?

    let game: IOSImportedGame

    private let bridge: NativeEngineBridge
    private let session: IOSRuntimeSession
    private let launchPreparationWorker = IOSGameLaunchPreparationWorker()
    private var backupStore: IOSSaveBackupStore?
    private var storage: IOSGameStorageRoots?
    private var monitoringTask: Task<Void, Never>?
    private var automaticBackup: AutomaticSaveBackup?
    private var stopTask: Task<Result<Void, IOSRuntimeError>, Never>?
    private var hasStarted = false
    private var activeLaunchGeneration: UUID?
    /// The saves as they were when this session began, or at the last copy asked for.
    private var savedGameFiles: SavedGameFiles?
    private var lastLoggedHealthState: String?
    private var nativePausedHandler: (() -> Void)?
    private var nativeResumedHandler: (() -> Void)?
    private var nativeAudioRecoveryFailedHandler: ((String) -> Void)?
    private var nativeSessionResetHandler:
        (@MainActor @Sendable () -> Void)?
    private var textInputSession = TextInputSessionCoordinator()
    private let internetPermissions = GameInternetPermissionStore()

    init(
        game: IOSImportedGame,
        bridge: NativeEngineBridge = .shared
    ) {
        self.game = game
        self.bridge = bridge
        self.session = IOSRuntimeSession(nativeBridge: bridge)
    }

    var statusText: String {
        switch phase {
        case .idle:
            return "Preparando el juego"
        case .launching:
            return "Abriendo el juego"
        case .rendering:
            return "Juego abierto"
        case .stopping:
            if isTeardownStalled {
                return "El juego tarda en cerrarse"
            }
            if teardownElapsedSeconds >= 2, let teardownStage {
                return FGplayDeveloperMode.isEnabled()
                    ? teardownStage.technicalDescription
                    : teardownStage.localizedDescription
            }
            return "Cerrando el juego"
        case .terminated(let cleanly):
            return cleanly
                ? "La partida ha terminado correctamente"
                : "El juego se ha cerrado de forma inesperada"
        case .failed(let message):
            return message
        }
    }

    func installNativePauseStateHandlers(
        onPaused: @escaping () -> Void,
        onResumed: @escaping () -> Void,
        onAudioRecoveryFailed: @escaping (String) -> Void,
        onNativeSessionReset:
            @escaping @MainActor @Sendable () -> Void
    ) {
        nativePausedHandler = onPaused
        nativeResumedHandler = onResumed
        nativeAudioRecoveryFailedHandler = onAudioRecoveryFailed
        nativeSessionResetHandler = onNativeSessionReset
    }

    /// The engine keeps the main thread for itself while it starts: it is not
    /// handed the game until `beforeEngine` returns.
    func start(
        beforeEngine: @MainActor () async -> Void = {},
        onSurfaceDetachmentRequested: @escaping @MainActor @Sendable () -> Void
    ) async {
        guard !hasStarted else { return }
        hasStarted = true
        let launchGeneration = UUID()
        activeLaunchGeneration = launchGeneration
        defer {
            if activeLaunchGeneration == launchGeneration {
                activeLaunchGeneration = nil
            }
        }
        sampleRuntimeHealth()

        do {
            let bridge = self.bridge
            try bridge.installEventHandler(
                { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handle(event)
                    }
                },
                onSurfaceDetachmentRequested: { [weak self] in
                    Task { @MainActor [weak self] in
                        onSurfaceDetachmentRequested()
                        do {
                            try bridge.confirmSurfaceDetached()
                        } catch {
                            self?.problem = Self.closingProblem(error.localizedDescription)
                        }
                    }
                }
            )

            // Storage migration and legacy-save discovery can enumerate many
            // files. Keep it off MainActor so the launch overlay and controls
            // remain responsive on A12Z-class iPads.
            let roots = try await launchPreparationWorker.prepare(game: game)
            try Task.checkCancellation()
            guard canContinueLaunch(launchGeneration) else { return }
            storage = roots
            let saves = game.saves()
            let backupStore = saves.backupStore()
            self.backupStore = backupStore
            automaticBackup = saves.automaticBackup(in: backupStore)
            savedGameFiles = await Task.detached(priority: .utility) {
                SavedGameFiles(in: roots.userDataURL)
            }.value
            let plan = await Self.makeLaunchPlan(for: game)
            launchPlan = plan
            try await session.prepare(IOSSessionConfiguration(
                gameID: game.id,
                gameRootURL: game.gameDirectoryURL,
                saveRootURL: roots.userDataURL,
                runtimeRootURL: roots.runtimeURL,
                profile: plan.effectiveRecipe,
                gameContentFingerprint: "",
                launchPlan: plan,
                networkPolicy: IOSSessionConfiguration.networkPolicy(
                    for: internetPermissions.permission(for: game.id)
                )
            ))
            guard canContinueLaunch(launchGeneration) else {
                try? await session.stopAndAwaitTeardown()
                return
            }
            await beforeEngine()
            guard canContinueLaunch(launchGeneration) else {
                try? await session.stopAndAwaitTeardown()
                return
            }
            let onNativeSessionReset = nativeSessionResetHandler
            try await session.start(onNativeSessionReset: {
                await onNativeSessionReset?()
            })
            requiresAppRelaunch = await session.hasHandedGameToNativeEngine && !bridge.canStartAnotherSession
            buildIdentity = await session.buildIdentity
            guard canContinueLaunch(launchGeneration) else {
                try? await session.stopAndAwaitTeardown()
                return
            }
            phase = .launching
            beginMonitoring()
            automaticBackup?.start()
        } catch is CancellationError {
            if !isTerminationPending {
                phase = .idle
                hasStarted = false
            }
        } catch {
            guard !isTerminationPending else { return }
            buildIdentity = await session.buildIdentity
            let failure = error.localizedDescription
            recordRetryAdvice(for: failure)
            if case IOSRuntimeError.nativeEngine(let message) = error {
                reportEngineError(message)
            } else {
                reportProblem(IOSGameNotice(
                    title: "No se ha podido abrir el juego", message: failure,
                    technicalDetail: developerDetail(), gameHasStopped: true))
            }
            phase = .failed(problem?.title ?? failure)
        }
    }

    @discardableResult
    func stopAndAwaitTeardown() async -> Bool {
        // Invalidate an in-flight storage preparation before crossing the
        // session actor. Every suspension point in start() rechecks this token,
        // so the engine can never start after the host begins teardown.
        activeLaunchGeneration = nil
        monitoringTask?.cancel()
        monitoringTask = nil
        guard hasStarted else {
            markTeardownComplete()
            return true
        }
        if isTeardownComplete { return true }
        if let stopTask {
            guard (try? await stopTask.value.get()) != nil else { return false }
            requiresAppRelaunch = await session.hasHandedGameToNativeEngine && !bridge.canStartAnotherSession
            markTeardownComplete()
            return true
        }

        isStopping = true
        isTerminationPending = true
        phase = .stopping
        // The engine stops waiting for this answer once the game closes.
        internetRequestDestination = nil
        let session = self.session
        let task = Task { () -> Result<Void, IOSRuntimeError> in
            do {
                try await session.stopAndAwaitTeardown()
                return .success(())
            } catch let error as IOSRuntimeError {
                return .failure(error)
            } catch {
                return .failure(.nativeEngine(error.localizedDescription))
            }
        }
        stopTask = task
        let result = await task.value
        stopTask = nil
        isStopping = false

        switch result {
        case .success:
            requiresAppRelaunch = await session.hasHandedGameToNativeEngine && !bridge.canStartAnotherSession
            markTeardownComplete()
            return true
        case .failure(let error):
            automaticBackup?.copyBeforeSuspension()
            let notice = Self.closingProblem(error.localizedDescription)
            phase = .failed(notice.title)
            problem = notice
            return false
        }
    }

    func stop() async {
        _ = await stopAndAwaitTeardown()
    }

    func dismissError() {
        // SwiftUI can invoke both the button action and the binding setter.
        guard problem != nil else { return }
        problem = nil
        try? bridge.signalErrorDismissed()
    }

    func dismissInformation() {
        information = nil
        try? bridge.signalInformationDismissed()
    }

    /// The player's answer to "may this game use the internet?", kept for the
    /// game and handed to the waiting engine.
    func answerInternetRequest(allowed: Bool) {
        guard internetRequestDestination != nil else { return }
        internetRequestDestination = nil
        internetPermissions.setPermission(allowed ? .allowed : .denied, for: game.id)
        try? bridge.answerNetworkConsent(allowed: allowed)
    }

    func createManualBackup() async {
        guard let backupStore else {
            problem = IOSGameNotice(
                title: "La copia todavía no está lista",
                message: "Espera a que el juego termine de abrirse y vuelve a intentarlo.")
            return
        }
        isCreatingBackup = true
        defer { isCreatingBackup = false }
        do {
            if let storage {
                try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
                    from: game.gameDirectoryURL,
                    into: storage.userDataURL
                )
            }
            let files = storage.map { SavedGameFiles(in: $0.userDataURL) }
            let metadata = try await backupStore.create(kind: .manual)
            savedGameFiles = files
            information = IOSGameNotice(
                title: "Copia creada",
                message: "Tu partida tiene una copia más (\(saveFileCount(metadata.fileCount))).")
        } catch let error as IOSSaveBackupError where error == .userDataNotFound || error == .emptyUserData {
            problem = IOSGameNotice(
                title: "Todavía no hay partida que copiar",
                message: "Guarda la partida dentro del juego y vuelve a intentarlo.")
        } catch {
            problem = IOSGameNotice(title: "No se ha podido hacer la copia",
                                    message: error.localizedDescription)
        }
    }

    /// Backs up changed saves as the app goes to the background.
    func createAutomaticBackupBeforeSuspension() {
        automaticBackup?.copyBeforeSuspension()
    }

    private func handle(_ event: NativeEngineEvent) {
        switch event {
        case .engineTerminated:
            monitoringTask?.cancel()
            monitoringTask = nil
            isStopping = true
            isTerminationPending = true
            phase = .stopping
        case .engineTeardownCompleted:
            requiresAppRelaunch = !bridge.canStartAnotherSession
            markTeardownComplete()
        case .engineTeardownProgress(let stage, let elapsedSeconds):
            teardownStage = stage
            teardownElapsedSeconds = elapsedSeconds
            isTeardownStalled = stage == .stalled || isTeardownStalled
            if stage != .completed {
                isStopping = true
                isTerminationPending = true
                phase = .stopping
            }
        case .surfaceDetachmentRequested:
            isSurfaceDetachmentRequested = true
        case .error(let message):
            guard !Self.isExpectedCoordinatedShutdownMessage(
                message,
                terminationPending: isTerminationPending
            ) else {
#if DEBUG
                print("RPGMR_EXPECTED_SHUTDOWN_DIAGNOSTIC \(message)")
#endif
                return
            }
            recordRetryAdvice(for: message)
            reportEngineError(message)
        case .information(let message):
            information = IOSGameNotice(title: "Información del juego", message: message)
        case .networkConsentRequested(let destination):
            switch internetPermissions.permission(for: game.id) {
            case .allowed?:
                try? bridge.answerNetworkConsent(allowed: true)
            case .denied?:
                try? bridge.answerNetworkConsent(allowed: false)
            case nil:
                if isTerminationPending {
                    try? bridge.answerNetworkConsent(allowed: false)
                } else {
                    internetRequestDestination = destination.isEmpty ? "internet" : destination
                }
            }
        case .frameRendered:
            IOSPerformanceTrace.mark("RuntimeFirstFrame", message: game.title)
            renderMilestoneCount += 1
            if phase == .launching || phase == .idle {
                phase = .rendering
            }
            if renderMilestoneCount == 1 {
                diagnostics = bridge.diagnostics
            }
        case .keyChanged:
            break
        case .paused:
#if DEBUG
            print("RPGMR_NATIVE_PAUSED")
#endif
            nativePausedHandler?()
        case .resumed:
#if DEBUG
            print("RPGMR_NATIVE_RESUMED")
#endif
            nativeResumedHandler?()
        case .audioRecoveryFailed(let message):
            let diagnostic = diagnosticMessage(message)
            reportProblem(IOSGameNotice(
                title: "El juego se ha quedado sin sonido",
                message: "No se ha podido recuperar después de la pausa. Vuelve a abrir el juego para seguir.",
                technicalDetail: diagnostic, gameHasStopped: true))
            nativeAudioRecoveryFailedHandler?(diagnostic)
        case .textInputModeChanged(let isActive):
            isTextInputRequested = isActive
            if textInputSession.observeNativeMode(isActive: isActive) {
                textInputRequestGeneration = textInputSession.generation
            }
        case .gameRectChanged(let rect):
            gameRect = rect
        }
    }

    /// Older linked engines could emit these two messages after the user had
    /// already requested a coordinated exit. Keep this compatibility guard
    /// deliberately exact: any other native error, or the same text before an
    /// exit request, remains visible to the player.
    static func isExpectedCoordinatedShutdownMessage(
        _ message: String,
        terminationPending: Bool
    ) -> Bool {
        guard terminationPending else { return false }
        let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return detail == "Renderer admission cancelled during engine shutdown" ||
            detail == "Game close requested while preparing the path cache"
    }

    private func markTeardownComplete() {
        guard !isTeardownComplete else { return }
        // Retire this session's subscription only once teardown is complete, so a
        // later game can install its own handler. The bridge keeps the previous
        // callback userdata alive until the engine confirms quiescence.
        bridge.removeEventHandler()
        monitoringTask?.cancel()
        monitoringTask = nil
        automaticBackup?.finish()
        isStopping = false
        isTerminationPending = true
        isTeardownComplete = true
        teardownStage = .completed
        phase = .terminated(cleanly: bridge.didEngineExitCleanly)
        if let gameDataRoot = storage?.runtimeURL.deletingLastPathComponent().deletingLastPathComponent() {
            Task {
                _ = await IOSFrameIncidentRetention.shared.prune(gameDataRoot: gameDataRoot)
            }
        }
    }

    private func canContinueLaunch(_ generation: UUID) -> Bool {
        activeLaunchGeneration == generation &&
            !isTerminationPending &&
            !isTeardownComplete
    }

    private func beginMonitoring() {
        monitoringTask?.cancel()
        monitoringTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { return }
                self.sampleRuntimeHealth()
                if self.bridge.isEngineHung {
                    let notice = IOSGameNotice(
                        title: "El juego no responde",
                        message: "Cierra FGplay desde el selector de apps y vuelve a abrirlo.",
                        gameHasStopped: true)
                    self.phase = .failed(notice.title)
                    self.reportProblem(notice)
                    return
                }
            }
        }
    }

    private func sampleRuntimeHealth() {
        let processInfo = ProcessInfo.processInfo
        isLowPowerModeEnabled = processInfo.isLowPowerModeEnabled
        switch processInfo.thermalState {
        case .nominal:
            thermalStateDescription = "Normal"
        case .fair:
            thermalStateDescription = "Templado"
        case .serious:
            thermalStateDescription = "Elevado"
        case .critical:
            thermalStateDescription = "Crítico"
        @unknown default:
            thermalStateDescription = "Desconocido"
        }

        bridge.reportRuntimeEnvironment(thermal: processInfo.thermalState.rawValue,
                                        lowPower: processInfo.isLowPowerModeEnabled)
        bridge.setFrameDiagnosticsEnabled(IOSRuntimeDiagnosticsPreferences.automaticCaptureEnabled)

        let healthState = "thermal=\(thermalStateDescription) low_power=\(isLowPowerModeEnabled ? 1 : 0)"
        if healthState != lastLoggedHealthState {
            lastLoggedHealthState = healthState
#if DEBUG
            print("RPGMR_RUNTIME_HEALTH \(healthState)")
#endif
        }
#if DEBUG
        if ProcessInfo.processInfo.environment["RPGMR_IOS_AUTOMATION_PERFORMANCE"] == "1" {
            let currentDiagnostics = bridge.diagnostics
            print(
                "RPGMR_AUTOMATION_PERFORMANCE fps=" +
                    String(format: "%.2f", currentDiagnostics.averageFramesPerSecond) +
                    " render_milestones=\(renderMilestoneCount)"
            )
        }
#endif
    }

    /// Reads the game once (scripts, config, tilesets) off the main actor and
    /// combines it with the persisted recipe and the retry step.
    nonisolated static func makeLaunchPlan(for game: IOSImportedGame) async -> GameLaunchPlan {
        let recipe = game.profile
        let root = game.gameDirectoryURL
        let adjustments = GameLaunchAdjustmentStore.adjustments(for: game.id)
        return await Task.detached(priority: .userInitiated) {
            let profile = (try? EngineDetector.detectGame(at: root)).map { GameAutoProfiler.profile($0) }
            return GameLaunchPlan(recipe: recipe, autoProfile: profile, adjustments: adjustments,
                                  rtpLibrary: .standard)
        }.value
    }

    /// Stores the next correction before the player sees the error, so even
    /// closing the app and reopening the game applies it.
    private func recordRetryAdvice(for message: String) {
        // Once the game has saved, automatic corrections must stop.
        guard let plan = launchPlan, automaticBackup?.hasSeenSave != true else { return }
        let hasDrawn = renderMilestoneCount > 0
        guard let advice = GameLaunchFailureClassifier.advice(
            for: message, plan: plan, reachedFirstFrame: hasDrawn)
        else {
            if let undone = GameLaunchFailureClassifier.adjustmentsBackOnOwnRuby(
                after: message, plan: plan, reachedFirstFrame: hasDrawn) {
                GameLaunchAdjustmentStore.setAdjustments(undone, for: game.id)
            }
            return
        }
        GameLaunchAdjustmentStore.setAdjustments(advice.next, for: game.id)
        retryAdvice = advice
    }

    func dismissRetryAdvice() { retryAdvice = nil }

    private func reportEngineError(_ message: String) {
        let detail = diagnosticMessage(GameProblemExplanation(engineMessage: message).technicalDetail)
        if let retryAdvice {
            reportProblem(IOSGameNotice(title: "FGplay puede arreglarlo", message: retryAdvice.message,
                                        technicalDetail: detail, gameHasStopped: true))
        } else if let plan = launchPlan,
                  let hint = GameLaunchFailureClassifier.missingRTPHint(for: message, plan: plan) {
            reportProblem(IOSGameNotice(title: "Falta el RTP del juego", message: hint,
                                        technicalDetail: detail, gameHasStopped: true))
        } else {
            reportProblem(.engineError(message, detail: detail))
        }
    }

    private func reportProblem(_ notice: IOSGameNotice) {
        problem = notice
        isSavedGameIntact = false
        guard notice.gameHasStopped || notice.gameMayContinue, let userDataURL = storage?.userDataURL else { return }
        Task { [weak self] in
            let current = await Task.detached(priority: .userInitiated) {
                SavedGameFiles(in: userDataURL)
            }.value
            guard let self else { return }
            isSavedGameIntact = !current.isEmpty &&
                (current == savedGameFiles || current == automaticBackup?.copiedFiles)
        }
    }

    private static func closingProblem(_ detail: String) -> IOSGameNotice {
        IOSGameNotice(title: "El juego no se ha podido cerrar",
                      message: "Vuelve a intentarlo. Si sigue igual, cierra FGplay desde el selector de apps.",
                      technicalDetail: detail, gameHasStopped: true)
    }

    private func developerDetail() -> String? {
        guard FGplayDeveloperMode.isEnabled(), let buildIdentity else { return nil }
        return buildIdentity.shortDescription
    }

    private func diagnosticMessage(_ message: String) -> String {
        // Build hashes help bug reports, not players: developer mode only.
        guard FGplayDeveloperMode.isEnabled(), let buildIdentity else { return message }
        return buildIdentity.appending(to: message)
    }
}

private actor IOSGameLaunchPreparationWorker {
    func prepare(game: IOSImportedGame) throws -> IOSGameStorageRoots {
        let roots = try game.saves().bringTogether()
        // Older versions could leave a sealed private copy of the game here
        // for Turbo. Nothing uses it any more; reclaim the space quietly.
        let leaseParent = roots.runtimeURL.appendingPathComponent(
            "ContentLeases",
            isDirectory: true
        )
        if FileManager.default.fileExists(atPath: leaseParent.path) {
            _ = try? GameContentExecutionLease.removeAbandonedLeases(
                in: leaseParent,
                excludingLeaseIDs: []
            )
            try? FileManager.default.removeItem(at: leaseParent)
        }
        return roots
    }
}
