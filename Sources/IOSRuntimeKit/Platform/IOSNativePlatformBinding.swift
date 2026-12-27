import Combine
import UIKit

private final class IOSNativeSurfaceMutationCoordinator: @unchecked Sendable {
    private let bridge: NativeEngineBridge
    private let queue = DispatchQueue(
        label: "com.alvarito.fgplay2.surface-mutation",
        qos: .userInteractive
    )

    init(bridge: NativeEngineBridge) {
        self.bridge = bridge
    }

    func perform(
        mutation: @escaping IOSNativeSurfaceMutation,
        completion: @escaping IOSNativeSurfaceMutationCompletion
    ) {
        queue.async { [bridge] in
            do {
                try bridge.beginSurfaceMutation()
            } catch {
                let description = error.localizedDescription
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        completion(false, description)
                    }
                }
                return
            }

            var didApply = false
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    didApply = mutation()
                }
            }

            var endError: String?
            do {
                // The recursive native mutex must be released by the same
                // worker thread that acquired it above.
                try bridge.endSurfaceMutation()
            } catch {
                endError = error.localizedDescription
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    completion(didApply, endError)
                }
            }
        }
    }
}

/// Closes Metal admission synchronously at the UIKit lifecycle boundary, then
/// performs the potentially blocking ANGLE drain away from MainActor.
///
/// Keeping close/open transactions on one serial queue preserves their order
/// across a fast background/foreground cycle. MainActor remains free to finish
/// an already-admitted CAMetalLayer mutation, which is required before the
/// native frame owner can acknowledge GPU quiescence.
final class IOSNativePresentationGateCoordinator: @unchecked Sendable {
    typealias RequestPresentationState = (Bool) throws -> UInt64
    typealias ApplyPresentationState =
        (UInt64) throws -> NativePresentationStateApplication

    private let requestPresentationState: RequestPresentationState
    private let applyPresentationState: ApplyPresentationState
    // This lock protects only the Swift callback identity. It is never held
    // across a native call: supersession at the actual check/use boundary is
    // enforced by the opaque native desired-state token.
    private let requestStateLock = NSLock()
    private var latestRequestGeneration: UInt64 = 0
    private var latestDesiredStateToken: UInt64 = 0
    private var latestRequestedClosed = true
    private let queue: DispatchQueue

    init(bridge: NativeEngineBridge) {
        requestPresentationState = {
            try bridge.requestPresentationState(suspended: $0)
        }
        applyPresentationState = {
            try bridge.applyPresentationState(desiredStateToken: $0)
        }
        queue = DispatchQueue(
            label: "com.alvarito.fgplay2.presentation-gate",
            qos: .userInteractive
        )
    }

    init(
        queue: DispatchQueue,
        requestPresentationState: @escaping RequestPresentationState,
        applyPresentationState: @escaping ApplyPresentationState
    ) {
        self.queue = queue
        self.requestPresentationState = requestPresentationState
        self.applyPresentationState = applyPresentationState
    }

    @MainActor
    func setClosed(
        _ isClosed: Bool,
        completion: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        let generation = beginRequest(isClosed: isClosed)
        let desiredStateToken: UInt64
        do {
            // A close flips native admission before returning but never waits
            // for RGSS/GL. An open only publishes intent; the worker must
            // revalidate and apply this exact token after it acquires the gate.
            desiredStateToken = try requestPresentationState(isClosed)
        } catch {
            completion(error.localizedDescription)
            return
        }
        finishRequest(
            generation: generation,
            desiredStateToken: desiredStateToken
        )

        queue.async { [self] in
            guard isCurrentRequest(
                generation: generation,
                desiredStateToken: desiredStateToken,
                isClosed: isClosed
            ) else {
                return
            }

            // A failure belongs to this request alone. The lifecycle
            // controller owns what it means for the game, and forgets it with
            // that game.
            let errorDescription: String?
            do {
                let application = try applyPresentationState(
                    desiredStateToken
                )
                guard application == .applied else {
                    // Native state changed after Swift's snapshot (for
                    // example teardown/reset). It already failed closed.
                    return
                }
                errorDescription = nil
            } catch {
                errorDescription = error.localizedDescription
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.isCurrentRequest(
                        generation: generation,
                        desiredStateToken: desiredStateToken,
                        isClosed: isClosed
                    ) else {
                        return
                    }
                    completion(errorDescription)
                }
            }
        }
    }

    private func beginRequest(isClosed: Bool) -> UInt64 {
        requestStateLock.lock()
        defer { requestStateLock.unlock() }
        latestRequestGeneration &+= 1
        latestDesiredStateToken = 0
        latestRequestedClosed = isClosed
        return latestRequestGeneration
    }

    private func finishRequest(
        generation: UInt64,
        desiredStateToken: UInt64
    ) {
        requestStateLock.lock()
        defer { requestStateLock.unlock() }
        guard latestRequestGeneration == generation else { return }
        latestDesiredStateToken = desiredStateToken
    }

    private func isCurrentRequest(
        generation: UInt64,
        desiredStateToken: UInt64,
        isClosed: Bool
    ) -> Bool {
        requestStateLock.lock()
        defer { requestStateLock.unlock() }
        return latestRequestGeneration == generation
            && latestDesiredStateToken == desiredStateToken
            && latestRequestedClosed == isClosed
    }
}

/// Wires the iOS platform shell to the typed native bridge while keeping both
/// sides independently buildable. Calls are ignored until app_bridge symbols
/// are present in the final executable.
@MainActor
public final class IOSNativePlatformBinding: ObservableObject {
    @Published public private(set) var lastErrorDescription: String?

    private let lifecycle: IOSPlatformLifecycleController
    private let bridge: NativeEngineBridge
    private let surfaceMutationCoordinator: IOSNativeSurfaceMutationCoordinator
    private let presentationGateCoordinator:
        IOSNativePresentationGateCoordinator

    public init(
        lifecycle: IOSPlatformLifecycleController,
        bridge: NativeEngineBridge = .shared
    ) {
        self.lifecycle = lifecycle
        self.bridge = bridge
        surfaceMutationCoordinator = IOSNativeSurfaceMutationCoordinator(
            bridge: bridge
        )
        presentationGateCoordinator = IOSNativePresentationGateCoordinator(
            bridge: bridge
        )
        install()
    }

    public func install() {
        lifecycle.eventHandler = { [weak self] event in
            self?.handleLifecycleEvent(event)
        }
        lifecycle.inputRouter.eventHandler = { [weak self] event in
            self?.handleInputEvent(event)
        }
        lifecycle.inputRouter.keyEventHandler = { [weak self] event in
            self?.handleKeyInputEvent(event)
        }
        lifecycle.gameSurface.directPointerEnabledDidChange = {
            [weak self] enabled in
            self?.setDirectPointerEnabled(enabled)
        }
        lifecycle.gameSurface.directPointerEventHandler = {
            [weak self] event in
            self?.handleDirectPointerEvent(event)
        }
        lifecycle.gameSurface.invalidateNativePointerForSurfaceGeometryChange = {
            [weak self] in
            guard let self, isEngineLinked else { return false }
            do {
                try bridge.invalidatePointerInputForSurfaceMutation()
                return true
            } catch {
                lastErrorDescription = error.localizedDescription
                return false
            }
        }
        // Insets travel inside IOSGameSurfaceMetrics so the renderer applies
        // one coherent size/scale/safe-area generation. Publishing them
        // separately can combine a new orientation with stale dimensions.
        lifecycle.gameSurface.safeAreaDidChange = nil
        lifecycle.gameSurface.surfaceMetricsDidChange = { [weak self] metrics in
            self?.updateSurfaceMetrics(metrics)
        }
        lifecycle.gameSurface.graphicsMetricsAppliedGenerationProvider = {
            [weak self] in
            self?.bridge.graphicsMetricsAppliedGeneration ?? 0
        }
        lifecycle.gameSurface.performNativeSurfaceMutation = {
            [weak self] mutation, completion in
            guard let self, isEngineLinked else {
                completion(false, "El motor nativo no está enlazado.")
                return
            }
            surfaceMutationCoordinator.perform(
                mutation: mutation,
                completion: { [weak self] didApply, errorDescription in
                    self?.lastErrorDescription = errorDescription
                    completion(didApply, errorDescription)
                }
            )
        }
        lifecycle.gameSurface.installSDLWindowProvider { [weak self] in
            self?.bridge.sdlUIKitWindow()
        }
        // Catch a desired admission that was published before this binding
        // finished installing. Subsequent unchanged ON reconciliations keep
        // retrying until the native bridge acknowledges it.
        setDirectPointerEnabled(
            lifecycle.gameSurface.isDirectPointerEnabled
        )
    }

    public func uninstall() {
        lifecycle.inputRouter.releaseAll()
        lifecycle.gameSurface.cancelDirectPointer()
        try? bridge.setDirectPointerEnabled(false)
        lifecycle.gameSurface
            .nativeDirectPointerEnabledDidChange(false)
        try? bridge.setRuntimeTimeScaleMillis(1000)
        lifecycle.eventHandler = nil
        lifecycle.inputRouter.eventHandler = nil
        lifecycle.inputRouter.keyEventHandler = nil
        lifecycle.gameSurface.directPointerEnabledDidChange = nil
        lifecycle.gameSurface.directPointerEventHandler = nil
        lifecycle.gameSurface.invalidateNativePointerForSurfaceGeometryChange = nil
        lifecycle.gameSurface.safeAreaDidChange = nil
        lifecycle.gameSurface.surfaceMetricsDidChange = nil
        lifecycle.gameSurface.graphicsMetricsAppliedGenerationProvider = nil
        lifecycle.gameSurface.performNativeSurfaceMutation = nil
        lifecycle.gameSurface.clearSDLWindowProvider()
    }

    private var isEngineLinked: Bool {
        if case .linked = NativeEngineBridge.linkStatus {
            return true
        }
        return false
    }

    private func handleLifecycleEvent(_ event: IOSPlatformLifecycleEvent) {
        guard isEngineLinked else { return }
        if case .presentationGateRequested(let isClosed) = event {
            if isClosed {
                lifecycle.gameSurface.cancelDirectPointer()
                try? bridge.cancelPointer()
                try? bridge.setRuntimeTimeScaleMillis(1000)
            }
            presentationGateCoordinator.setClosed(isClosed) {
                [weak self] errorDescription in
                guard let self else { return }
                lastErrorDescription = errorDescription
                guard let errorDescription else { return }
                if isClosed {
                    lifecycle.nativePresentationBarrierFailed(errorDescription)
                } else {
                    lifecycle.nativeEngineResumeFailed(errorDescription)
                }
            }
            return
        }
        do {
            switch event {
            case .pauseRequested(let reason):
#if DEBUG
                print("RPGMR_LIFECYCLE_PAUSE reason=\(reason)")
#endif
                lifecycle.gameSurface.cancelDirectPointer()
                try bridge.cancelPointer()
                try bridge.setRuntimeTimeScaleMillis(1000)
                try bridge.requestPause()

            case .resumeRequested:
#if DEBUG
                print("RPGMR_LIFECYCLE_RESUME")
#endif
                // AVAudioSession is live at this boundary, but Metal admission
                // remains closed until the controller emits the separate
                // presentation-gate transaction.
                try bridge.requestFrameTimingReset()
                try bridge.requestResume()

            case .presentationGateRequested:
                break

            case .audioRecoveryRequested:
                try bridge.requestAudioRecovery()

            case .frameTimingResetRequested:
                try bridge.requestFrameTimingReset()
            }
            lastErrorDescription = nil
        } catch {
            lastErrorDescription = error.localizedDescription
            switch event {
            case .resumeRequested:
                lifecycle.nativeEngineResumeFailed(error.localizedDescription)
            case .presentationGateRequested:
                break
            case .pauseRequested,
                 .audioRecoveryRequested:
                lifecycle.nativePresentationBarrierFailed(
                    error.localizedDescription
                )
            case .frameTimingResetRequested:
                break
            }
        }
    }

    private func handleInputEvent(_ event: IOSVirtualInputEvent) {
        guard isEngineLinked else { return }
        perform {
            try bridge.sendKey(
                Self.scancode(for: event.control),
                isPressed: event.phase == .pressed
            )
        }
    }

    private func handleKeyInputEvent(_ event: IOSKeyInputEvent) {
        guard isEngineLinked else { return }
        perform {
            try bridge.sendKey(
                event.scancode,
                isPressed: event.phase == .pressed
            )
        }
    }

    private func setDirectPointerEnabled(_ enabled: Bool) {
        guard isEngineLinked else {
            lifecycle.gameSurface
                .nativeDirectPointerEnabledDidChange(false)
            return
        }
        do {
            if !enabled {
                try bridge.cancelPointer()
            }
            try bridge.setDirectPointerEnabled(enabled)
            lifecycle.gameSurface
                .nativeDirectPointerEnabledDidChange(enabled)
            lastErrorDescription = nil
        } catch {
            lifecycle.gameSurface
                .nativeDirectPointerEnabledDidChange(false)
            lastErrorDescription = error.localizedDescription
            if enabled {
                try? bridge.cancelPointer()
            }
        }
    }

    private func handleDirectPointerEvent(_ event: IOSDirectPointerEvent) {
        guard isEngineLinked else { return }
        do {
            try bridge.sendPointer(
                phase: event.phase,
                x: event.x,
                y: event.y,
                sequence: event.sequence
            )
#if DEBUG
            if event.phase != .moved {
                print(
                    "RPGMR_DIRECT_POINTER_NATIVE phase=\(event.phase) " +
                    "sequence=\(event.sequence) x=\(event.x) y=\(event.y)"
                )
            }
#endif
            lifecycle.gameSurface
                .directPointerEventDidReachNative(event)
            lastErrorDescription = nil
        } catch {
            // Queue admission is part of the pointer contract. Any failed
            // phase—including BEGIN/END—invalidates the whole capture so UIKit
            // and RGSS can never disagree about a held left button.
            lastErrorDescription = error.localizedDescription
            lifecycle.gameSurface.cancelDirectPointer()
            try? bridge.cancelPointer()
        }
    }

    private func updateSurfaceMetrics(_ metrics: IOSGameSurfaceMetrics) {
        guard isEngineLinked else { return }
        perform {
            try bridge.updateEmbeddedSurfaceMetrics(metrics)
        }
    }

    private func perform(_ operation: () throws -> Void) {
        do {
            try operation()
            lastErrorDescription = nil
        } catch {
            lastErrorDescription = error.localizedDescription
        }
    }

    /// Default RGSS1 keyboard mapping used by the certified XP profiles.
    /// Confirm must be Input::C (Return), not SDL Z: under RGSS1 Z maps to
    /// the auxiliary Input::A button.
    nonisolated public static func scancode(
        for control: IOSVirtualControl
    ) -> NativeScancode {
        switch control {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .actionA: .returnKey
        case .actionB: .escape
        case .actionX: .z
        case .actionY: .a
        case .leftShoulder: .q
        case .rightShoulder: .w
        case .menu: .escape
        }
    }
}
