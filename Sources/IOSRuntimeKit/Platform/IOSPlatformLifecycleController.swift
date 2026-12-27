import Combine
import Foundation
import os

private enum IOSLifecycleTrace {
    static let log = OSLog(
        subsystem: "com.alvarito.fgplay2.ios",
        category: "Lifecycle"
    )

    static func mark(_ name: StaticString, _ detail: String = "") {
        os_signpost(.event, log: log, name: name, "%{public}@", detail)
    }
}

public enum IOSPlatformApplicationState: Equatable, Sendable {
    case active
    case inactive
    case background
}

public enum IOSPlatformPauseReason: Equatable, Sendable {
    case applicationInactive
    case applicationBackgrounded
    case audioInterruption
    case gameplayEnded
    case settingsPresented
    case externalSystemSettings
    case presentationBarrierFailure
}

public enum IOSPlatformLifecycleEvent: Equatable, Sendable {
    case pauseRequested(IOSPlatformPauseReason)
    case resumeRequested
    case presentationGateRequested(isClosed: Bool)
    case audioRecoveryRequested
    case frameTimingResetRequested
}

public enum IOSLifecycleSuspendPhase: Equatable, Sendable {
    case active
    case captureSuspended
    case backgroundDraining
    case paused
    case resuming
    case fault(String)
}

public struct IOSLifecycleSafetyPauseToken: Hashable, Sendable {
    fileprivate let id: UUID

    fileprivate init(id: UUID = UUID()) {
        self.id = id
    }
}

public enum IOSLifecycleSafetyPauseError:
    LocalizedError, Equatable, Sendable {
    case applicationNotActive
    case gameplayUnavailable
    case engineTeardownInProgress
    case lifecycleFault(String)
    case tokenInvalidated
    case acknowledgementTimedOut

    public var errorDescription: String? {
        switch self {
        case .applicationNotActive:
            "La app dejó de estar activa antes de confirmar la pausa del motor."
        case .gameplayUnavailable:
            "La partida ya no está activa; no se puede crear una copia segura."
        case .engineTeardownInProgress:
            "El motor está cerrándose; no se creará la copia."
        case .lifecycleFault(let description):
            "La pausa nativa ha fallado: \(description)"
        case .tokenInvalidated:
            "La pausa de seguridad dejó de pertenecer a esta operación."
        case .acknowledgementTimedOut:
            "El motor no confirmó la pausa a tiempo."
        }
    }
}

/// Coordinates scene, audio, orientation, and virtual input without knowing
/// which native engine implementation will consume the resulting events.
@MainActor
public final class IOSPlatformLifecycleController: ObservableObject {
    @Published public private(set) var applicationState: IOSPlatformApplicationState = .inactive
    @Published public private(set) var isGameplayActive = false
    @Published public private(set) var isRuntimeSuspended = true
    @Published public private(set) var isEngineTeardownInProgress = false
    @Published public private(set) var hasCompletedEngineSession = false
    @Published public private(set) var isGameplaySettingsPresented = false
    @Published public private(set) var suspendPhase: IOSLifecycleSuspendPhase = .paused

    public let audioSession: any IOSAudioSessionControlling
    public let orientation: IOSOrientationController
    public let inputRouter: IOSVirtualInputRouter
    public let gameSurface: IOSGameSurfaceHandle
    public var eventHandler: ((IOSPlatformLifecycleEvent) -> Void)?

    private let managesAudioSession: Bool
    private let audioActivationRetryDelays: [TimeInterval]
    private var audioActivationRetryTask: Task<Void, Never>?
    private var resumeWatchdogTask: Task<Void, Never>?
    private var resumeInFlightSince: ContinuousClock.Instant?
    private var isNativeEnginePaused = false
    private var isEnginePauseRequested = true
    private var isPauseTransitionInFlight = false
    private var isResumeTransitionInFlight = false
    private var pendingResumeAfterPauseAcknowledgement = false
    private var isPresentationGateClosed = false
    private var pendingAudioRecoveryResume = false
    /// A call, an alarm or another app holds the sound, and with it the pause:
    /// only its end or the player coming back to the game takes it over.
    private var isAudioInterrupted = false
    private var safetyPauseTokens: Set<IOSLifecycleSafetyPauseToken> = []

    private var hasTerminalFault: Bool {
        if case .fault = suspendPhase {
            return true
        }
        return false
    }

    public init(
        managesAudioSession: Bool = true,
        requestsOrientationChanges: Bool = true,
        audioSession: (any IOSAudioSessionControlling)? = nil,
        screenshotInactiveGracePeriod: TimeInterval = 0.12,
        audioActivationRetryDelays: [TimeInterval] = [0.05, 0.15, 0.3],
        monotonicTimeProvider: @escaping () -> TimeInterval = {
            ProcessInfo.processInfo.systemUptime
        }
    ) {
        self.managesAudioSession = managesAudioSession
        // Kept as a source-compatible initializer argument for callers built
        // against the previous capture gate. Screenshot notifications arrive
        // after iPadOS/iOS has already captured the frame, so there is no
        // capture window to wait out.
        _ = screenshotInactiveGracePeriod
        self.audioActivationRetryDelays = audioActivationRetryDelays.map {
            max(0, $0)
        }
        _ = monotonicTimeProvider
        self.audioSession = audioSession ?? IOSAudioSessionController()
        self.orientation = IOSOrientationController(
            requestsGeometryUpdates: requestsOrientationChanges
        )
        self.inputRouter = IOSVirtualInputRouter()
        self.gameSurface = IOSGameSurfaceHandle()

        self.audioSession.eventHandler = { [weak self] event in
            self?.handleAudioSessionEvent(event)
        }
    }

    public func handleApplicationState(_ newState: IOSPlatformApplicationState) {
        // SwiftUI scenePhase and UIWindowSceneDelegate both report lifecycle
        // changes. Treat them as two producers of one state machine, not as
        // two independent pause/resume command streams.
        guard applicationState != newState else {
            // Two producers can report the same .active; the second one still
            // gets to notice an engine that was left paused.
            if newState == .active { reconcileStalledPause(resumeTimeout: nil) }
            return
        }
        applicationState = newState

        switch newState {
        case .active:
            guard isGameplayActive, !isEngineTeardownInProgress else { return }
            orientation.retryPendingGeometryRequestIfNeeded()
            guard !hasTerminalFault else {
                isRuntimeSuspended = true
                closePresentationGateIfNeeded()
                return
            }
            // Returning from Settings must not reopen ANGLE/Metal while our
            // gameplay-settings sheet is still covering the game. The sheet
            // owns this pause until dismissGameplaySettings() is called.
            guard !isGameplaySettingsPresented else { return }
            resumeAfterAudioActivation()

        case .inactive:
            // Never suppress a real inactive transition. A screenshot followed
            // immediately by Home, Control Center or device lock must still
            // close Metal admission before iPadOS revokes background execution.
            cancelAudioActivationRetry()
            requestPauseIfNeeded(reason: .applicationInactive)

        case .background:
            cancelAudioActivationRetry()
            requestPauseIfNeeded(reason: .applicationBackgrounded)
            inputRouter.releaseAll()
            inputRouter.releaseHapticResources()
            // A game that has not paused yet (a long script) keeps its audio
            // session: taking it from under a playing OpenAL hangs it.
            // nativeEngineDidPause() gives it up instead.
            if isNativeEnginePaused, !isEngineTeardownInProgress {
                deactivateAudioForBackground()
            }
        }
    }

    public func beginGameplay(gameID: UUID? = nil) {
        guard !isGameplayActive, !hasCompletedEngineSession else { return }
        safetyPauseTokens.removeAll()
        isEngineTeardownInProgress = false
        isGameplayActive = true
        isGameplaySettingsPresented = false
        isEnginePauseRequested = true
        isNativeEnginePaused = false
        isPauseTransitionInFlight = false
        isResumeTransitionInFlight = false
        pendingResumeAfterPauseAcknowledgement = false
        isRuntimeSuspended = true
        suspendPhase = .paused
        if let gameID {
            orientation.enterGameplay(gameID: gameID)
        } else {
            orientation.enterGameplay()
        }

        if applicationState == .active {
            resumeAfterAudioActivation()
        } else {
            requestPauseIfNeeded(
                reason: applicationState == .background
                    ? .applicationBackgrounded
                    : .applicationInactive
            )
        }
        startResumeWatchdog()
    }

    /// Reconciles the host lifecycle after the process-persistent native bridge
    /// has reset all per-session generations.
    ///
    /// `beginGameplay` can legitimately run while storage is still being
    /// prepared. Its first pause/resume request therefore belongs to the old
    /// native epoch and `mkxp_resetSessionState` must erase it. Rebase every
    /// acknowledged/in-flight assumption here and publish a fresh request for
    /// the current UIKit state. Without this boundary the host can remain
    /// `.resuming` forever and keep direct pointer input disabled until an
    /// unrelated settings/background transition happens to issue another
    /// generation.
    public func nativeSessionDidReset() {
        IOSLifecycleTrace.mark("NativeSessionReset")
        guard isGameplayActive, !isEngineTeardownInProgress else {
            isRuntimeSuspended = true
            return
        }
        guard !hasTerminalFault else {
            isRuntimeSuspended = true
            closePresentationGateIfNeeded()
            return
        }

        // The native reset also erased geometry acknowledgements. Re-publish
        // before resuming without reusing a generation from the previous epoch.
        gameSurface.nativeSessionDidReset()
        cancelAudioActivationRetry()
        isNativeEnginePaused = false
        isEnginePauseRequested = true
        isPauseTransitionInFlight = false
        isResumeTransitionInFlight = false
        pendingResumeAfterPauseAcknowledgement = false
        pendingAudioRecoveryResume = false
        isRuntimeSuspended = true
        suspendPhase = .paused

        // Native reset opens its presentation ledger. Mirror that exact state
        // before requesting the current one, otherwise an inactive/settings
        // launch could incorrectly skip the close transaction.
        isPresentationGateClosed = false

        guard applicationState == .active,
              !isGameplaySettingsPresented else {
            requestPauseIfNeeded(
                reason: isGameplaySettingsPresented
                    ? .settingsPresented
                    : (applicationState == .background
                        ? .applicationBackgrounded
                        : .applicationInactive)
            )
            return
        }
        resumeAfterAudioActivation()
    }

    public func endGameplay() {
        guard isGameplayActive else { return }
        stopResumeWatchdog()
        cancelAudioActivationRetry()
        isGameplaySettingsPresented = false
        // Only the explicit post-SDL callback may finalize a coordinated
        // teardown. A generic disappearance must not advance this boundary.
        guard !isEngineTeardownInProgress else {
            inputRouter.releaseAll()
            return
        }
        requestPauseIfNeeded(reason: .gameplayEnded)
        isGameplayActive = false
        inputRouter.releaseAll()
        orientation.leaveGameplay()
    }

    /// Freezes host-driven lifecycle events before native destruction starts.
    /// In particular, a background/foreground transition cannot enqueue a
    /// resume while SDL is already processing its quit event.
    public func beginEngineTeardown() {
        cancelAudioActivationRetry()
        inputRouter.releaseAll()
        inputRouter.releaseHapticResources()
        guard !isEngineTeardownInProgress else { return }
        isEngineTeardownInProgress = true
        let presentationGateDidClose = closePresentationGateIfNeeded()
        if !isNativeEnginePaused, !isPauseTransitionInFlight {
            isEnginePauseRequested = true
            isPauseTransitionInFlight = true
            isResumeTransitionInFlight = false
            eventHandler?(.pauseRequested(.gameplayEnded))
        }
        isRuntimeSuspended = true
        // Teardown must keep progressing even if ANGLE rejects the close
        // request, but the synchronous bridge callback owns the terminal
        // diagnosis. Never replace that fault with a phase that would imply
        // the presentation barrier drained successfully.
        if presentationGateDidClose, !hasTerminalFault {
            suspendPhase = .backgroundDraining
        }
        isGameplaySettingsPresented = false
        // Keep AVAudioSession active until the native completion callback.
        // OpenAL still owns its context, device and streaming threads here;
        // deactivating the hardware underneath an active BGM can deadlock the
        // real-device destructor. completeEngineTeardown() deactivates only
        // after OpenAL, ANGLE and SDL have all finished.
    }

    /// Finalizes host state without sending pause/resume to an engine whose
    /// SDL event loop and UIKit window no longer exist.
    public func completeEngineTeardown(requiresAppRelaunch: Bool = true) {
        guard isGameplayActive || isEngineTeardownInProgress else { return }
        stopResumeWatchdog()
        cancelAudioActivationRetry()
        isEngineTeardownInProgress = false
        isGameplayActive = false
        isRuntimeSuspended = true
        suspendPhase = .paused
        hasCompletedEngineSession = hasCompletedEngineSession || requiresAppRelaunch
        safetyPauseTokens.removeAll()
        isNativeEnginePaused = false
        isEnginePauseRequested = true
        isPauseTransitionInFlight = false
        isResumeTransitionInFlight = false
        pendingResumeAfterPauseAcknowledgement = false
        isPresentationGateClosed = true
        pendingAudioRecoveryResume = false
        isGameplaySettingsPresented = false
        inputRouter.releaseAll()
        inputRouter.releaseHapticResources()
        if managesAudioSession {
            audioSession.deactivate()
        }
        orientation.leaveGameplay()
    }

    /// Rebase frame pacing after iPadOS/iOS has taken a screenshot.
    ///
    /// `userDidTakeScreenshotNotification` is a post-capture notification:
    /// closing the Metal gate here cannot protect the captured frame. It only
    /// stalls RGSS for the old 120 ms grace period while OpenAL keeps running,
    /// which is audible as a click/desynchronization and makes the game appear
    /// to lag. Real inactive/background transitions still use the full native
    /// presentation and audio barrier through `handleApplicationState`.
    public func handleSystemScreenshot() {
        guard applicationState == .active,
              isGameplayActive,
              !isEngineTeardownInProgress,
              !hasTerminalFault
        else { return }
        IOSLifecycleTrace.mark("CaptureObserved")
#if DEBUG
        print("RPGMR_FRAME_TIMING_RESET reason=system-screenshot")
#endif
        eventHandler?(.frameTimingResetRequested)
    }

    public func presentGameplaySettings() {
        guard isGameplayActive, !isEngineTeardownInProgress else { return }
        isGameplaySettingsPresented = true
        inputRouter.releaseAll()
        requestPauseIfNeeded(reason: .settingsPresented)
    }

    public func dismissGameplaySettings() {
        isGameplaySettingsPresented = false
        guard applicationState == .active,
              isGameplayActive,
              !hasTerminalFault
        else { return }
        // A trip through system Settings may have deactivated AVAudioSession
        // after the native pause acknowledgement. Restore audio before
        // reopening the engine/presentation gate.
        resumeAfterAudioActivation()
    }

    /// Owns a native pause independently from the settings sheet. This keeps
    /// a safety backup stable even if SwiftUI dismisses that sheet while the
    /// filesystem copy is still in progress.
    public func beginSafetyCriticalPause()
        throws -> IOSLifecycleSafetyPauseToken {
        guard applicationState == .active else {
            throw IOSLifecycleSafetyPauseError.applicationNotActive
        }
        guard isGameplayActive else {
            throw IOSLifecycleSafetyPauseError.gameplayUnavailable
        }
        guard !isEngineTeardownInProgress else {
            throw IOSLifecycleSafetyPauseError.engineTeardownInProgress
        }
        if case .fault(let description) = suspendPhase {
            throw IOSLifecycleSafetyPauseError.lifecycleFault(description)
        }

        let token = IOSLifecycleSafetyPauseToken()
        safetyPauseTokens.insert(token)
        inputRouter.releaseAll()
        requestPauseIfNeeded(reason: .settingsPresented)
        return token
    }

    /// Waits for the engine-owned pause callback, which is emitted only after
    /// OpenAL and RGSS have crossed the physical pause boundary. Merely
    /// writing `requestPause` or observing `isRuntimeSuspended` is not enough.
    public func waitForSafetyCriticalPauseAcknowledgement(
        token: IOSLifecycleSafetyPauseToken,
        timeout: Duration = .seconds(2)
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)

        while true {
            try Task.checkCancellation()
            guard safetyPauseTokens.contains(token) else {
                throw IOSLifecycleSafetyPauseError.tokenInvalidated
            }
            guard applicationState == .active else {
                throw IOSLifecycleSafetyPauseError.applicationNotActive
            }
            guard isGameplayActive else {
                throw IOSLifecycleSafetyPauseError.gameplayUnavailable
            }
            guard !isEngineTeardownInProgress else {
                throw IOSLifecycleSafetyPauseError
                    .engineTeardownInProgress
            }
            if case .fault(let description) = suspendPhase {
                throw IOSLifecycleSafetyPauseError
                    .lifecycleFault(description)
            }
            if isNativeEnginePaused,
               isEnginePauseRequested,
               !isPauseTransitionInFlight,
               !isResumeTransitionInFlight,
               isPresentationGateClosed,
               suspendPhase == .paused {
                return
            }
            guard clock.now < deadline else {
                throw IOSLifecycleSafetyPauseError
                    .acknowledgementTimedOut
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    public func endSafetyCriticalPause(
        _ token: IOSLifecycleSafetyPauseToken
    ) {
        guard safetyPauseTokens.remove(token) != nil,
              safetyPauseTokens.isEmpty,
              !isGameplaySettingsPresented,
              applicationState == .active,
              isGameplayActive,
              !isEngineTeardownInProgress,
              !hasTerminalFault
        else {
            return
        }
        resumeAfterAudioActivation()
    }

    /// Closes the native presentation gate synchronously before UIKit moves
    /// the app to Settings. Waiting for `sceneWillResignActive` is too late on
    /// some devices: iOS may revoke Metal submission permission while an
    /// already-started frame is still reaching ANGLE. This request is emitted
    /// even when the in-app settings sheet has already paused gameplay so the
    /// presentation gate cannot remain open during the external transition.
    public func prepareForExternalSystemSettings() {
        guard applicationState == .active,
              isGameplayActive,
              !isEngineTeardownInProgress
        else { return }
        inputRouter.releaseAll()
        requestPauseIfNeeded(reason: .externalSystemSettings)
    }

    /// Native pause acknowledgement arrives only after OpenAL has recorded and
    /// paused every playing source. Deactivate the hardware session at this
    /// boundary so foreground restoration can resume those exact sources.
    public func nativeEngineDidPause() {
        IOSLifecycleTrace.mark("NativePauseAck")
        isNativeEnginePaused = true
        isPauseTransitionInFlight = false
        isResumeTransitionInFlight = false
        isRuntimeSuspended = true
        if case .fault = suspendPhase {
            // Callback delivery hops to MainActor. Preserve a recovery fault
            // if its message won the race with an older pause acknowledgement.
            closePresentationGateIfNeeded()
            return
        }
        suspendPhase = .paused
        if applicationState == .background,
           isGameplayActive,
           !isEngineTeardownInProgress {
            deactivateAudioForBackground()
        } else if applicationState == .active,
                  isGameplayActive,
                  !isGameplaySettingsPresented,
                  !isEngineTeardownInProgress,
                  (pendingResumeAfterPauseAcknowledgement ||
                   pendingAudioRecoveryResume) {
            pendingResumeAfterPauseAcknowledgement = false
            resumeAfterAudioActivation()
        }
    }

    public func nativeEngineDidResume() {
        IOSLifecycleTrace.mark("NativeResumeAck")
        if case .fault = suspendPhase {
            // A resume acknowledgement can already be queued on MainActor
            // when native recovery exhausts its retry budget. The native side
            // remains paused; never let that stale callback reopen Metal.
            isRuntimeSuspended = true
            closePresentationGateIfNeeded()
            return
        }
        if isPauseTransitionInFlight || isEnginePauseRequested {
            // A resume callback can be queued on MainActor just before UIKit
            // emits a newer inactive/background pause. It belongs to the old
            // command and must never clear that newer pause or reopen Metal.
            isRuntimeSuspended = true
            guard closePresentationGateIfNeeded() else { return }
            suspendPhase = .backgroundDraining
            return
        }
        isNativeEnginePaused = false
        isResumeTransitionInFlight = false
        guard applicationState == .active,
              isGameplayActive,
              !isGameplaySettingsPresented,
              !isEngineTeardownInProgress
        else {
            // The scene can become inactive while OpenAL is recovering. Keep
            // the newer pause request and the Metal gate closed instead of
            // letting a stale resume acknowledgement reopen rendering.
            isRuntimeSuspended = true
            guard closePresentationGateIfNeeded() else {
                requestNativePauseAfterPresentationFailure()
                return
            }
            suspendPhase = .backgroundDraining
            requestPauseIfNeeded(
                reason: applicationState == .background
                    ? .applicationBackgrounded
                    : .applicationInactive
            )
            return
        }
        isEnginePauseRequested = false
        isPauseTransitionInFlight = false
        pendingResumeAfterPauseAcknowledgement = false
        pendingAudioRecoveryResume = false
        guard openPresentationGateIfNeeded() else {
            isRuntimeSuspended = true
            requestNativePauseAfterPresentationFailure()
            return
        }
        isRuntimeSuspended = false
        suspendPhase = .active
        resumeInFlightSince = nil
        // Surface retries give up while the engine is paused; SwiftUI's
        // onChange is not guaranteed to see every resume, so retry here too.
        gameSurface.retrySurfaceMetricsAfterLifecycleBoundary()
    }

    public func nativeEngineResumeFailed(_ description: String) {
        isRuntimeSuspended = true
        isEnginePauseRequested = true
        isResumeTransitionInFlight = false
        suspendPhase = .fault(description)
        closePresentationGateIfNeeded()
    }

    public func nativeAudioRecoveryFailed(_ description: String) {
        IOSLifecycleTrace.mark("AudioRecoveryFailed", description)
        cancelAudioActivationRetry()
        pendingAudioRecoveryResume = false
        pendingResumeAfterPauseAcknowledgement = false
        isRuntimeSuspended = true
        isNativeEnginePaused = true
        isEnginePauseRequested = true
        isPauseTransitionInFlight = false
        isResumeTransitionInFlight = false
        suspendPhase = .fault(description)
        closePresentationGateIfNeeded()
    }

    public func nativePresentationBarrierFailed(_ description: String) {
        isRuntimeSuspended = true
        isEnginePauseRequested = true
        isPauseTransitionInFlight = false
        isResumeTransitionInFlight = false
        isPresentationGateClosed = true
        suspendPhase = .fault(description)
    }

    private func handleAudioSessionEvent(_ event: IOSAudioSessionEvent) {
        if event != .mediaServicesWereReset {
            isAudioInterrupted = event == .interruptionBegan
        }
        guard !hasTerminalFault else {
            isRuntimeSuspended = true
            closePresentationGateIfNeeded()
            return
        }
        switch event {
        case .interruptionBegan:
            cancelAudioActivationRetry()
            requestPauseIfNeeded(reason: .audioInterruption)

        case .interruptionEnded(let shouldResume):
            guard shouldResume,
                  applicationState == .active,
                  isGameplayActive,
                  !isGameplaySettingsPresented
            else { return }
            resumeAfterAudioActivation()

        case .mediaServicesWereReset:
            IOSLifecycleTrace.mark("MediaServicesReset")
            pendingAudioRecoveryResume = true
            eventHandler?(.audioRecoveryRequested)
            requestPauseIfNeeded(reason: .audioInterruption)
            if isNativeEnginePaused,
               applicationState == .active,
               isGameplayActive,
               !isGameplaySettingsPresented,
               !isEngineTeardownInProgress {
                pendingAudioRecoveryResume = false
                resumeAfterAudioActivation()
            }
        }
    }

    private func requestPauseIfNeeded(reason: IOSPlatformPauseReason) {
        // Whatever pauses the game, it resumes with no key left switched on.
        inputRouter.releaseLatchedKeys()
        guard isGameplayActive else { return }
        guard !hasTerminalFault else {
            isRuntimeSuspended = true
            closePresentationGateIfNeeded()
            return
        }
        guard !isEngineTeardownInProgress || reason == .gameplayEnded else {
            isRuntimeSuspended = true
            return
        }
        pendingResumeAfterPauseAcknowledgement = false
        if reasonRequiresClosedPresentationGate(reason) {
            guard closePresentationGateIfNeeded() else {
                requestNativePauseAfterPresentationFailure(reason: reason)
                return
            }
            // If RGSS has already acknowledged the settings pause, the gate
            // is already closed and there is no drain in flight. Preserve
            // `.paused` when the user now jumps to system Settings.
            if !isNativeEnginePaused {
                suspendPhase = .backgroundDraining
            }
        }
        guard !(isEnginePauseRequested &&
                (isPauseTransitionInFlight || isNativeEnginePaused))
        else {
            isRuntimeSuspended = true
            return
        }
        // `isNativeEnginePaused` is the last acknowledgement, not proof that
        // OpenAL is still asleep while a resume command is in flight. If the
        // scene becomes inactive during that wake, issue a fresh pause so the
        // native desired-state latch wins before sources can restart.
        let needsNativePauseRequest =
            !isNativeEnginePaused || isResumeTransitionInFlight
        isEnginePauseRequested = true
        isPauseTransitionInFlight = needsNativePauseRequest
        isResumeTransitionInFlight = false
        isRuntimeSuspended = true
        if needsNativePauseRequest {
            eventHandler?(.pauseRequested(reason))
        }
    }

    private func requestResumeIfNeeded() {
        guard !hasTerminalFault else {
            isRuntimeSuspended = true
            closePresentationGateIfNeeded()
            return
        }
        guard isGameplayActive,
              (isEnginePauseRequested || isNativeEnginePaused || isPresentationGateClosed),
              !isEngineTeardownInProgress
        else { return }
        guard applicationState == .active, !isGameplaySettingsPresented else {
            return
        }
        guard safetyPauseTokens.isEmpty else { return }
        if isPauseTransitionInFlight && !isNativeEnginePaused {
            // The native side must complete the pause boundary first. Waking
            // it early used to lose the condition-variable notification and
            // could leave the Metal gate closed forever.
            pendingResumeAfterPauseAcknowledgement = true
            suspendPhase = .resuming
            return
        }
        guard !isResumeTransitionInFlight else { return }
        suspendPhase = .resuming
        // A resume request supersedes the previous pause request immediately.
        // If UIKit becomes inactive before the native resume callback arrives,
        // it must be able to issue a fresh pause instead of assuming the old
        // pause is still pending. Synchronous bridge failures restore this
        // flag through nativeEngineResumeFailed(_:).
        isEnginePauseRequested = false
        isResumeTransitionInFlight = true
        resumeInFlightSince = ContinuousClock.now
        pendingResumeAfterPauseAcknowledgement = false
        pendingAudioRecoveryResume = false
        eventHandler?(.resumeRequested)
        if case .fault = suspendPhase {
            return
        }
    }

    private func reasonRequiresClosedPresentationGate(
        _ reason: IOSPlatformPauseReason
    ) -> Bool {
        switch reason {
        case .applicationInactive, .applicationBackgrounded,
             .audioInterruption, .gameplayEnded, .settingsPresented,
             .externalSystemSettings, .presentationBarrierFailure:
            true
        }
    }

    @discardableResult
    private func closePresentationGateIfNeeded() -> Bool {
        guard !isPresentationGateClosed else { return !hasTerminalFault }
        IOSLifecycleTrace.mark("GateCloseRequested")
        isPresentationGateClosed = true
        eventHandler?(.presentationGateRequested(isClosed: true))
        return !hasTerminalFault && isPresentationGateClosed
    }

    @discardableResult
    private func openPresentationGateIfNeeded() -> Bool {
        guard isPresentationGateClosed else { return !hasTerminalFault }
        IOSLifecycleTrace.mark("GateOpenRequested")
        isPresentationGateClosed = false
        eventHandler?(.presentationGateRequested(isClosed: false))
        return !hasTerminalFault && !isPresentationGateClosed
    }

    private func requestNativePauseAfterPresentationFailure(
        reason: IOSPlatformPauseReason = .presentationBarrierFailure
    ) {
        guard isGameplayActive,
              !isEngineTeardownInProgress
        else { return }
        let needsNativePauseRequest =
            !isNativeEnginePaused || isResumeTransitionInFlight
        isEnginePauseRequested = true
        isPauseTransitionInFlight = needsNativePauseRequest
        isResumeTransitionInFlight = false
        isRuntimeSuspended = true
        if needsNativePauseRequest {
            eventHandler?(.pauseRequested(reason))
        }
    }

    private func resumeAfterAudioActivation() {
        cancelAudioActivationRetry()
        guard safetyPauseTokens.isEmpty else { return }
        guard !hasTerminalFault else {
            isRuntimeSuspended = true
            closePresentationGateIfNeeded()
            return
        }
        guard !isGameplaySettingsPresented else { return }
        guard managesAudioSession else {
            requestResumeIfNeeded()
            return
        }
        if audioSession.activate() {
            IOSLifecycleTrace.mark("AVAudioSessionActivated")
            // iOS does not announce the end of every interruption.
            isAudioInterrupted = false
            requestResumeIfNeeded()
            return
        }
        guard !isAudioInterrupted else { return }

        audioActivationRetryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for delay in audioActivationRetryDelays {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled,
                      applicationState == .active,
                      isGameplayActive,
                      !isGameplaySettingsPresented,
                      !isEngineTeardownInProgress,
                      !hasTerminalFault
                else { return }
                if audioSession.activate() {
                    IOSLifecycleTrace.mark("AVAudioSessionActivated")
                    requestResumeIfNeeded()
                    audioActivationRetryTask = nil
                    return
                }
            }
#if DEBUG
            print("RPGMR_AUDIO_REACTIVATION_FAILED")
#endif
            // Never wake RGSS without a live audio route. The game stays
            // paused and the watchdog keeps trying while the app is in front:
            // a call that started before the game ends without telling it.
            isRuntimeSuspended = true
            audioActivationRetryTask = nil
        }
    }

    private func deactivateAudioForBackground() {
        guard managesAudioSession else { return }
        IOSLifecycleTrace.mark("AVAudioSessionDeactivated")
        audioSession.deactivate()
    }

    /// Safety net for lifecycle races seen on iPad (Notification Center or a
    /// window resize while a game loads): pause and resume acknowledgements
    /// can cross so that the engine stays paused although the app is active
    /// and nothing asks for a pause, leaving the game on "Cargando" forever.
    private func startResumeWatchdog() {
        resumeWatchdogTask?.cancel()
        resumeWatchdogTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.reconcileStalledPause(resumeTimeout: .seconds(3))
            }
        }
    }

    private func stopResumeWatchdog() {
        resumeWatchdogTask?.cancel()
        resumeWatchdogTask = nil
        resumeInFlightSince = nil
    }

    /// Acts only when the game should be running: the app is active, no
    /// settings sheet, safety pause, teardown, fault, call or audio retry owns
    /// the pause. Anything still legitimately in flight is left alone, except a
    /// resume that was never acknowledged within `resumeTimeout`.
    private func reconcileStalledPause(resumeTimeout: Duration?) {
        guard isGameplayActive,
              applicationState == .active,
              !isGameplaySettingsPresented,
              safetyPauseTokens.isEmpty,
              !isEngineTeardownInProgress,
              !hasTerminalFault,
              audioActivationRetryTask == nil,
              !isAudioInterrupted,
              isRuntimeSuspended
        else { return }

        if isPauseTransitionInFlight && !isNativeEnginePaused {
            // RGSS acknowledges only at its next Graphics.update (scripts can
            // load for seconds). Make sure that acknowledgement resumes.
            if !pendingResumeAfterPauseAcknowledgement {
                pendingResumeAfterPauseAcknowledgement = true
                suspendPhase = .resuming
                logWatchdog("pending-resume")
            }
            return
        }
        if isResumeTransitionInFlight {
            guard let resumeTimeout, let since = resumeInFlightSince,
                  ContinuousClock.now - since >= resumeTimeout
            else { return }
            // The resume command or its acknowledgement was lost: send a
            // fresh generation.
            isResumeTransitionInFlight = false
            isEnginePauseRequested = true
            logWatchdog("resume-retry")
            requestResumeIfNeeded()
            return
        }
        guard isNativeEnginePaused || isEnginePauseRequested || isPresentationGateClosed
        else { return }
        logWatchdog("resume")
        resumeAfterAudioActivation()
    }

    private func logWatchdog(_ action: String) {
        IOSLifecycleTrace.mark("ResumeWatchdog", action)
#if DEBUG
        print("RPGMR_LIFECYCLE_WATCHDOG action=\(action)")
#endif
    }

    private func cancelAudioActivationRetry() {
        audioActivationRetryTask?.cancel()
        audioActivationRetryTask = nil
    }
}
