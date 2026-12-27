import SwiftUI
import UIKit
import QuartzCore
import os

private let iosGameSurfaceSignpostLog = OSLog(
    subsystem: "com.alvarito.fgplay2.ios",
    category: "GameSurface"
)

/// A provider installed by the native bridge after `mkxp_getSDLUIKitWindow`
/// becomes available. Keeping it as a closure lets this framework compile and
/// run before mkxp-z/SDL are linked.
public typealias IOSSDLWindowProvider = @MainActor () -> UIWindow?
public typealias IOSNativeSurfaceMutation = @MainActor () -> Bool
public typealias IOSNativeSurfaceMutationCompletion =
    @MainActor (_ didApply: Bool, _ errorDescription: String?) -> Void
public typealias IOSNativeSurfaceMutationPerformer = (
    @escaping IOSNativeSurfaceMutation,
    @escaping IOSNativeSurfaceMutationCompletion
) -> Void
public typealias IOSNativeGraphicsMetricsAppliedGenerationProvider =
    @MainActor () -> UInt64

public struct IOSGameSurfaceGeometryFailure: Equatable, Sendable {
    public enum Reason: String, Sendable {
        case acknowledgementTimedOut
        case unexpectedRendererGeneration
    }

    public let reason: Reason
    public let hostGeneration: UInt64
    public let expectedNativeGeneration: UInt64
    public let observedNativeGeneration: UInt64
}

/// Pixel-exact description of the SwiftUI-owned canvas that contains SDL.
///
/// Reparenting SDL's UIKit view does not reliably emit an SDL resize event on
/// iPadOS. The native renderer therefore consumes these host metrics directly
/// instead of inferring its drawable size from the original SDL UIWindow.
public struct IOSGameSurfaceMetrics: Equatable, Sendable {
    public let widthPoints: Double
    public let heightPoints: Double
    public let nativeScale: Double
    public let safeAreaTop: Double
    public let safeAreaBottom: Double
    public let safeAreaLeft: Double
    public let safeAreaRight: Double
    public let generation: UInt64

    public var drawableWidthPixels: Int {
        Int((widthPoints * nativeScale).rounded())
    }

    public var drawableHeightPixels: Int {
        Int((heightPoints * nativeScale).rounded())
    }
}

public struct IOSDirectPointerEvent: Equatable, Sendable {
    public let phase: NativePointerPhase
    public let x: Float
    public let y: Float
    public let sequence: UInt64

    public init(
        phase: NativePointerPhase,
        x: Float,
        y: Float,
        sequence: UInt64
    ) {
        self.phase = phase
        self.x = x
        self.y = y
        self.sequence = sequence
    }
}

/// The last frame of a game that waits. The renderer does not touch the screen
/// meanwhile, so when the phone is folded or turned the frame stays where the
/// old screen had it, until the game goes on.
public struct IOSHeldPicture: Equatable, Sendable {
    /// Where the renderer left it, in the surface's points.
    public var drawn: CGRect
    /// The place the next frame will have.
    public var wanted: CGRect
    /// The surface it was drawn on.
    public var surface: CGSize

    public init(drawn: CGRect, wanted: CGRect, surface: CGSize) {
        self.drawn = drawn
        self.wanted = wanted
        self.surface = surface
    }

    /// The whole picture, as big as its new place lets it be.
    public var scale: CGFloat {
        guard drawn.width > 0, drawn.height > 0, wanted.width > 0, wanted.height > 0 else { return 1 }
        return min(wanted.width / drawn.width, wanted.height / drawn.height)
    }

    /// For the sublayers of a view with these bounds, which turn and grow
    /// around its middle. The layer that holds the frame may already have the
    /// size of the new surface, and then the frame is stretched with it.
    public func transform(in bounds: CGRect, layer: CGSize? = nil) -> CATransform3D {
        guard !drawn.isEmpty, !wanted.isEmpty else { return CATransform3DIdentity }
        var stretch = CGSize(width: 1, height: 1)
        if let layer, layer.width > 0, layer.height > 0, surface.width > 0, surface.height > 0 {
            stretch = CGSize(width: layer.width / surface.width, height: layer.height / surface.height)
        }
        let x = scale / stretch.width, y = scale / stretch.height
        let move = CATransform3DMakeTranslation(
            wanted.midX - bounds.midX - x * (drawn.midX * stretch.width - bounds.midX),
            wanted.midY - bounds.midY - y * (drawn.midY * stretch.height - bounds.midY), 0)
        return CATransform3DScale(move, x, y, 1)
    }
}

@MainActor
public final class IOSGameSurfaceHandle {
    private weak var hostView: IOSGameSurfaceHostView?
    private weak var embeddedGameView: UIView?
    private weak var sourceWindow: UIWindow?
    private var windowProvider: IOSSDLWindowProvider?
    private var embeddingTask: Task<Void, Never>?
    private var forwardedMetricsGeneration: UInt64 = 0
    private var latestHostMetricsGeneration: UInt64?

    public private(set) var isFrozenForEngineTeardown = false
    public private(set) var isDetachedForNativeDestruction = false

    public var safeAreaDidChange: ((UIEdgeInsets) -> Void)?
    /// Installed by IOSNativePlatformBinding. Native drain waiting runs on a
    /// dedicated worker; only the short CoreAnimation mutation returns to
    /// MainActor while that worker owns the native presentation gate.
    public var performNativeSurfaceMutation: IOSNativeSurfaceMutationPerformer?
    public var graphicsMetricsAppliedGenerationProvider:
        IOSNativeGraphicsMetricsAppliedGenerationProvider? {
        didSet {
            hostView?.graphicsMetricsAppliedGenerationProvider =
                graphicsMetricsAppliedGenerationProvider
        }
    }
    public var surfaceMetricsDidChange: ((IOSGameSurfaceMetrics) -> Void)? {
        didSet {
            if let callback = surfaceMetricsDidChange,
               let latestSurfaceMetrics,
               let latestHostMetricsGeneration {
                callback(latestSurfaceMetrics)
                hostView?.surfaceMetricsWereForwarded(
                    hostGeneration: latestHostMetricsGeneration,
                    nativeGeneration: latestSurfaceMetrics.generation
                )
            }
        }
    }
    public var surfaceGeometryWillChange: (() -> Void)?
    /// Synchronous native generation bump performed before UIKit publishes a
    /// new surface. Returning false keeps the transaction closed and retries;
    /// stale SDL payloads must never cross a geometry generation boundary.
    public var invalidateNativePointerForSurfaceGeometryChange: (() -> Bool)?
    public var directPointerEnabledDidChange: ((Bool) -> Void)?
    public var directPointerReadinessDidChange: ((Bool) -> Void)?
    public var directPointerGeometryFailureDidChange:
        ((IOSGameSurfaceGeometryFailure?) -> Void)?
    public private(set) var directPointerGeometryFailure:
        IOSGameSurfaceGeometryFailure?
    public var directPointerEventHandler: ((IOSDirectPointerEvent) -> Void)?
    public private(set) var latestSurfaceMetrics: IOSGameSurfaceMetrics?
    public private(set) var isDirectPointerEnabled = false
    public private(set) var isDirectPointerReady = false
    private var isHostDirectPointerReady = false
    private var isNativeDirectPointerEnabled = false
    private var controlRegions: [String: CGRect] = [:]
    private var yieldsAllTouches = false
    private var reservedInsets: UIEdgeInsets = .zero
    private var ignoresVerticalSafeArea = false
    private var heldPicture: IOSHeldPicture?

    public init() {}

    /// Window-space frame of a host control drawn over the game (top bar,
    /// touch buttons). UIKit hands a touch to the deepest view under it, which
    /// is SDL's view wherever the game image reaches (the whole screen on a
    /// 4:3 iPad), so the SwiftUI button on top never saw it. The surface
    /// steps aside inside these frames.
    public func setControlRegion(_ frame: CGRect?, id: String) {
        controlRegions[id] = frame.flatMap { $0.isEmpty ? nil : $0 }
        hostView?.controlRegions = Array(controlRegions.values)
    }

    /// A window-space rect in the game view's own points (the engine's
    /// coordinates, see mkxp_getGameRect), or nil while no view is shown.
    public func gameViewRect(fromWindowRect rect: CGRect) -> CGRect? {
        guard let view = embeddedGameView ?? hostView, view.window != nil else { return nil }
        return view.convert(rect, from: nil)
    }

    /// The inverse of gameViewRect(fromWindowRect:).
    public func windowRect(fromGameViewRect rect: CGRect) -> CGRect? {
        guard let view = embeddedGameView ?? hostView, view.window != nil else { return nil }
        return view.convert(rect, to: nil)
    }

    /// The screen the game is on: a phone that opens has two.
    public var screen: UIScreen? { hostView?.window?.windowScene?.screen }

    /// Room the game image leaves for the touch controls beside or below it.
    /// The renderer fits the game inside the safe area minus these insets.
    public func setReservedInsets(_ insets: UIEdgeInsets) {
        guard insets != reservedInsets else { return }
        reservedInsets = insets
        hostView?.reservedInsets = insets
    }

    /// The image may use the top and bottom safe area (in landscape only the
    /// home indicator is there, and keeping clear of it left a black band
    /// below the game). The sides still keep their safe area.
    public func setIgnoresVerticalSafeArea(_ ignores: Bool) {
        guard ignores != ignoresVerticalSafeArea else { return }
        ignoresVerticalSafeArea = ignores
        hostView?.ignoresVerticalSafeArea = ignores
    }

    /// Takes the last frame of a paused game to its place on a screen that
    /// changed meanwhile; nil shows it as the renderer drew it.
    public func showHeldPicture(_ picture: IOSHeldPicture?) {
        guard picture != heldPicture else { return }
        heldPicture = picture
        hostView?.heldPicture = picture
    }

    /// Whole-screen host UI over the game (pause menu, control editor,
    /// loading box) owns every touch.
    public func setYieldsAllTouches(_ yields: Bool) {
        yieldsAllTouches = yields
        hostView?.yieldsAllTouches = yields
    }

    public func installSDLWindowProvider(_ provider: @escaping IOSSDLWindowProvider) {
        windowProvider = provider
        embedWhenAvailable()
    }

    public func clearSDLWindowProvider() {
        embeddingTask?.cancel()
        embeddingTask = nil
        windowProvider = nil
        detachGameView()
    }

    public func setDirectPointerEnabled(_ enabled: Bool) {
        let didChange = enabled != isDirectPointerEnabled
        isDirectPointerEnabled = enabled
        hostView?.setDirectPointerEnabled(enabled)
        /*
         * Reassert an unchanged ON request. On a physical device the first
         * Swift admission can race the final native link; the old early return
         * then left the host saying "enabled" while mkxp-z remained OFF for
         * the rest of the session. The bounded player reconciler repeats ON
         * until both UIKit geometry and the synchronous native bridge confirm
         * readiness. OFF remains edge-triggered to avoid redundant cancels.
         */
        if didChange || enabled {
            directPointerEnabledDidChange?(enabled)
        }
        publishDirectPointerReadinessIfNeeded()
    }

    public func cancelDirectPointer() {
        hostView?.cancelDirectPointer()
    }

    /// Called only after the typed native bridge has synchronously accepted
    /// the requested admission state. A desired Swift flag is not an ACK.
    func nativeDirectPointerEnabledDidChange(_ enabled: Bool) {
        isNativeDirectPointerEnabled =
            enabled && isDirectPointerEnabled
        publishDirectPointerReadinessIfNeeded()
    }

    /// Publishes the last event accepted by the native ingress as an
    /// accessibility value. This gives physical UI tests (and VoiceOver
    /// diagnostics) an end-to-end observation point without injecting input
    /// behind UIKit or exposing mutable engine state.
    public func directPointerEventDidReachNative(
        _ event: IOSDirectPointerEvent
    ) {
        hostView?.recordNativeDirectPointerEvent(event)
    }

    /// Stops retries and layout refreshes without mutating SDL's live UIView.
    /// RGSS may still own a CoreAnimation transaction at this point, so the
    /// hierarchy must remain stable until native confirms the thread join.
    public func freezeForEngineTeardown() {
        guard !isFrozenForEngineTeardown else { return }
        isFrozenForEngineTeardown = true
        embeddingTask?.cancel()
        embeddingTask = nil
    }

    /// Runs only after the native joiner confirms that RGSS has completely
    /// exited. SwiftUI-owned constraints are removed on MainActor before SDL
    /// destroys its renderer and UIWindow.
    public func detachForNativeDestruction() {
        precondition(Thread.isMainThread)
        guard !isDetachedForNativeDestruction else { return }
        freezeForEngineTeardown()
        isDetachedForNativeDestruction = true
        detachGameView()
    }

    /// Drops stale weak references only after native code confirms that SDL's
    /// UIKit window is gone. It deliberately does not message the destroyed
    /// window or its root controller.
    public func completeEngineTeardown(requiresAppRelaunch: Bool = true) {
        embeddingTask?.cancel()
        embeddingTask = nil
        if requiresAppRelaunch {
            windowProvider = nil
        } else {
            // No SDL window was created. Keep the process-owned provider so
            // the next player can embed its first native surface normally.
            isFrozenForEngineTeardown = false
            isDetachedForNativeDestruction = false
        }
        embeddedGameView = nil
        sourceWindow = nil
        hostView?.showPlaceholder()
    }

    /// Reasserts the UIKit constraints that keep SDL's root view inside the
    /// SwiftUI game canvas. Modal transitions can ask SDL's root controller to
    /// restore its original window-sized frame, so the host must win that race.
    public func refreshLayout() {
        guard !isFrozenForEngineTeardown else { return }
        hostView?.refreshEmbeddedGameViewLayout()
    }

    /// Re-arms an unchanged geometry after a lifecycle boundary. A modal can
    /// keep the native presentation gate closed long enough to exhaust the
    /// bounded retry budget; merely laying out the same bounds again would then
    /// leave metrics and direct-pointer admission closed for the whole session.
    public func retrySurfaceMetricsAfterLifecycleBoundary() {
        guard !isFrozenForEngineTeardown else { return }
        hostView?.retrySurfaceMetricsAfterLifecycleBoundary()
    }

    /// Native reset clears its ACK/admission ledger. Keep host generation
    /// counters monotonic so an old ACK can never equal the fresh publication.
    public func nativeSessionDidReset() {
        isNativeDirectPointerEnabled = false
        hostView?.nativeSessionDidReset()
        publishDirectPointerReadinessIfNeeded()
    }

    func connect(to hostView: IOSGameSurfaceHostView) {
        assert(Thread.isMainThread, "La superficie SDL solo puede conectarse desde UIKit main")
        hostView.reservedInsets = reservedInsets
        hostView.ignoresVerticalSafeArea = ignoresVerticalSafeArea
        hostView.heldPicture = heldPicture
        self.hostView = hostView
        hostView.controlRegions = Array(controlRegions.values)
        hostView.yieldsAllTouches = yieldsAllTouches
        hostView.safeAreaDidChange = { [weak self] insets in
            self?.safeAreaDidChange?(insets)
        }
        hostView.surfaceGeometryWillChange = { [weak self] in
            self?.surfaceGeometryWillChange?()
        }
        hostView.invalidateNativePointerForSurfaceGeometryChange = {
            [weak self] in
            self?.invalidateNativePointerForSurfaceGeometryChange?() ?? false
        }
        hostView.graphicsMetricsAppliedGenerationProvider =
            graphicsMetricsAppliedGenerationProvider
        hostView.surfaceMetricsDidChange = { [weak self, weak hostView] metrics in
            guard let self,
                  let nativeGeneration = self.forwardSurfaceMetrics(metrics)
            else {
                return
            }
            hostView?.surfaceMetricsWereForwarded(
                hostGeneration: metrics.generation,
                nativeGeneration: nativeGeneration
            )
        }
        hostView.performNativeSurfaceMutation = { [weak self] mutation, completion in
            guard let performer = self?.performNativeSurfaceMutation else {
                completion(false, "El coordinador de superficie no está disponible.")
                return
            }
            performer(mutation, completion)
        }
        hostView.directPointerEventHandler = { [weak self] event in
            self?.directPointerEventHandler?(event)
        }
        hostView.directPointerReadinessDidChange = {
            [weak self] isReady in
            guard let self else { return }
            isHostDirectPointerReady = isReady
            publishDirectPointerReadinessIfNeeded()
        }
        hostView.graphicsMetricsAcknowledgementFailureDidChange = {
            [weak self] failure in
            guard let self else { return }
            directPointerGeometryFailure = failure
            directPointerGeometryFailureDidChange?(failure)
        }
        hostView.setDirectPointerEnabled(isDirectPointerEnabled)
        isHostDirectPointerReady = hostView.isDirectPointerReady
        publishDirectPointerReadinessIfNeeded()
        safeAreaDidChange?(hostView.safeAreaInsets)
        embedWhenAvailable()
    }

    func disconnect(from hostView: IOSGameSurfaceHostView) {
        assert(Thread.isMainThread, "La superficie SDL solo puede desconectarse desde UIKit main")
        guard self.hostView === hostView else { return }
        embeddingTask?.cancel()
        embeddingTask = nil
        detachGameView()
        hostView.surfaceGeometryWillChange = nil
        hostView.invalidateNativePointerForSurfaceGeometryChange = nil
        hostView.surfaceMetricsDidChange = nil
        hostView.performNativeSurfaceMutation = nil
        hostView.graphicsMetricsAppliedGenerationProvider = nil
        hostView.clearPendingGraphicsMetricsAcknowledgement()
        hostView.graphicsMetricsAcknowledgementFailureDidChange = nil
        hostView.cancelDirectPointer()
        hostView.directPointerEventHandler = nil
        hostView.directPointerReadinessDidChange = nil
        isHostDirectPointerReady = false
        publishDirectPointerReadinessIfNeeded()
        self.hostView = nil
    }

    private func publishDirectPointerReadinessIfNeeded() {
        let isReady =
            isDirectPointerEnabled &&
            isHostDirectPointerReady &&
            isNativeDirectPointerEnabled
        guard isReady != isDirectPointerReady else { return }
        isDirectPointerReady = isReady
        directPointerReadinessDidChange?(isReady)
    }

    /// Looks for SDL's window until it is embedded, however long the game
    /// takes to prepare. Giving up would leave that window on its own, over
    /// the controls, the menu and every notice of the app.
    private func embedWhenAvailable() {
        embeddingTask?.cancel()
        guard !isFrozenForEngineTeardown, windowProvider != nil, hostView != nil else { return }
        embeddingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let surface = self, surface.hostView != nil,
                      !surface.isFrozenForEngineTeardown, !surface.embedIfPossible()
                else { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func forwardSurfaceMetrics(
        _ hostMetrics: IOSGameSurfaceMetrics
    ) -> UInt64? {
        forwardedMetricsGeneration &+= 1
        let metrics = IOSGameSurfaceMetrics(
            widthPoints: hostMetrics.widthPoints,
            heightPoints: hostMetrics.heightPoints,
            nativeScale: hostMetrics.nativeScale,
            safeAreaTop: hostMetrics.safeAreaTop,
            safeAreaBottom: hostMetrics.safeAreaBottom,
            safeAreaLeft: hostMetrics.safeAreaLeft,
            safeAreaRight: hostMetrics.safeAreaRight,
            generation: forwardedMetricsGeneration
        )
        latestHostMetricsGeneration = hostMetrics.generation
        latestSurfaceMetrics = metrics
        guard let surfaceMetricsDidChange else { return nil }
        surfaceMetricsDidChange(metrics)
        return metrics.generation
    }

    private func embedIfPossible() -> Bool {
        guard let hostView else { return false }
        if let embeddedGameView {
            // SwiftUI may rebuild the host while a game runs: the game goes to
            // the one on screen.
            if !embeddedGameView.isDescendant(of: hostView) {
                (embeddedGameView.superview as? IOSGameSurfaceHostView)?.uninstall(embeddedGameView)
                embeddedGameView.removeFromSuperview()
                hostView.install(embeddedGameView)
            }
            return true
        }
        guard
            let sourceWindow = windowProvider?(),
            let gameView = sourceWindow.rootViewController?.view
        else {
            return false
        }

        // Let UIKit complete SDL's root-controller disappearance while its
        // view still belongs to the SDL window. Hiding and reparenting in the
        // same run-loop turn leaves UIKit's automatic appearance transition
        // half-open until teardown, so the retry performs the move later.
        if !sourceWindow.isHidden {
            sourceWindow.isHidden = true
            return false
        }
        gameView.removeFromSuperview()
        gameView.frame = hostView.bounds
        gameView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        hostView.install(gameView)

        self.sourceWindow = sourceWindow
        embeddedGameView = gameView
        // SDL only takes typed text while its view sits in the key window.
        if let window = hostView.window, !window.isKeyWindow { window.makeKey() }
        return true
    }

    /// Gives SDL its view back. Its window stays hidden: shown, it would cover
    /// the whole app.
    private func detachGameView() {
        assert(Thread.isMainThread, "La jerarquía UIView de SDL solo puede mutar en main")
        guard let gameView = embeddedGameView else { return }
        let sourceWindow = sourceWindow

        hostView?.uninstall(gameView)
        gameView.removeFromSuperview()
        hostView?.showPlaceholder()
        embeddedGameView = nil
        self.sourceWindow = nil

        guard let sourceWindow else { return }
        gameView.frame = sourceWindow.bounds
        gameView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        sourceWindow.addSubview(gameView)
        sourceWindow.isHidden = true
    }
}

public final class IOSGameSurfaceHostView: UIView {
    /// See IOSGameSurfaceHandle.setControlRegion: window-space frames where
    /// touches belong to the SwiftUI controls drawn over the game.
    var controlRegions: [CGRect] = []
    var yieldsAllTouches = false
    /// Added to the safe area the renderer fits the game into.
    var reservedInsets: UIEdgeInsets = .zero {
        didSet {
            guard reservedInsets != oldValue else { return }
            setNeedsLayout()
        }
    }
    /// See IOSGameSurfaceHandle.setIgnoresVerticalSafeArea.
    var ignoresVerticalSafeArea = false {
        didSet {
            guard ignoresVerticalSafeArea != oldValue else { return }
            setNeedsLayout()
        }
    }

    /// The safe area the renderer fits the game into.
    private var fittingSafeArea: UIEdgeInsets {
        var insets = safeAreaInsets
        if ignoresVerticalSafeArea {
            insets.top = 0
            insets.bottom = 0
        }
        return insets
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if yieldsAllTouches { return nil }
        if !controlRegions.isEmpty {
            let windowPoint = convert(point, to: nil)
            if controlRegions.contains(where: { $0.contains(windowPoint) }) {
                return nil
            }
        }
        return super.hitTest(point, with: event)
    }

    fileprivate var safeAreaDidChange: ((UIEdgeInsets) -> Void)?
    var surfaceGeometryWillChange: (() -> Void)?
    var invalidateNativePointerForSurfaceGeometryChange: (() -> Bool)?
    var performNativeSurfaceMutation: IOSNativeSurfaceMutationPerformer?
    var surfaceMetricsDidChange: ((IOSGameSurfaceMetrics) -> Void)? {
        didSet {
            publishSurfaceMetricsIfNeeded()
        }
    }
    var graphicsMetricsAppliedGenerationProvider:
        IOSNativeGraphicsMetricsAppliedGenerationProvider? {
        didSet {
            beginGraphicsMetricsAcknowledgementWaitIfPossible()
        }
    }
    var directPointerEventHandler: ((IOSDirectPointerEvent) -> Void)?
    var directPointerReadinessDidChange: ((Bool) -> Void)? {
        didSet {
            directPointerReadinessDidChange?(isDirectPointerReady)
        }
    }
    var graphicsMetricsAcknowledgementFailureDidChange:
        ((IOSGameSurfaceGeometryFailure?) -> Void)?
    private(set) var graphicsMetricsAcknowledgementFailure:
        IOSGameSurfaceGeometryFailure?
    // Internal injection keeps timeout tests deterministic, without waiting
    // for the production deadline or depending on wall-clock adjustments.
    var graphicsMetricsAcknowledgementTimeout: Duration = .seconds(3)
    var graphicsMetricsAcknowledgementNow:
        @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }

    private let placeholderLabel = UILabel()
    private weak var installedGameView: UIView?
    private var installedGameViewConstraints: [NSLayoutConstraint] = []
    private var directPointerRecognizer: UILongPressGestureRecognizer?
    private var directPointerEnabled = false
    private var directPointerGeometryAdmissionOpen = false
    private var nextPointerSequence: UInt64 = 1
    private var activePointerSequence: UInt64?
    private var lastMetricsSignature: MetricsSignature?
    private weak var lastPublishedMetalLayer: CAMetalLayer?
    private weak var lastMetricsMetalLayer: CAMetalLayer?
    private var lastAppliedLayerSignature: MetricsSignature?
    private weak var lastInputInvalidationMetalLayer: CAMetalLayer?
    private var lastInputInvalidationSignature: MetricsSignature?
    private var metricsGeneration: UInt64 = 0
    private var layerRetryTask: Task<Void, Never>?
    private var nativeSurfaceMutationIsInFlight = false
    private var retrySignature: MetricsSignature?
    private var retryAttempt = 0
    private var pendingGraphicsMetricsAcknowledgement:
        PendingGraphicsMetricsAcknowledgement?
    private var graphicsMetricsAcknowledgementTask: Task<Void, Never>?
    private var graphicsMetricsAcknowledgementWaitID: UUID?
    private var lastForwardedNativeMetricsGeneration: UInt64 = 0
    private var lastForwardedHostMetricsGeneration: UInt64 = 0
    private var graphicsMetricsRecoveryAttempts = 0
    private var graphicsMetricsRecoverySignature: MetricsSignature?
    private weak var graphicsMetricsRecoveryMetalLayer: CAMetalLayer?

    fileprivate var isDirectPointerReady: Bool {
        directPointerEnabled &&
            directPointerGeometryAdmissionOpen &&
            installedGameView != nil &&
            directPointerRecognizer?.isEnabled == true
    }

    private struct MetricsSignature: Equatable {
        let widthPoints: Double
        let heightPoints: Double
        let nativeScale: Double
        let safeAreaTop: Double
        let safeAreaBottom: Double
        let safeAreaLeft: Double
        let safeAreaRight: Double
    }

    private struct PendingGraphicsMetricsAcknowledgement: Equatable {
        let hostGeneration: UInt64
        let nativeGeneration: UInt64
        let deadline: ContinuousClock.Instant
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityLabel = "Pantalla del juego"
        accessibilityIdentifier = "ios-game-surface"
        accessibilityValue = "direct-pointer-disabled"

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = true
        placeholderLabel.text = "Esperando al motor móvil"
        placeholderLabel.textColor = .secondaryLabel
        placeholderLabel.font = .preferredFont(forTextStyle: .callout)
        placeholderLabel.textAlignment = .center
        placeholderLabel.adjustsFontForContentSizeCategory = true
        addSubview(placeholderLabel)

    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        installedGameView?.setNeedsLayout()
        guard bounds.width > 0, bounds.height > 0 else {
            placeholderLabel.frame = .zero
            return
        }
        placeholderLabel.frame = bounds.insetBy(
            dx: min(24, bounds.width / 2),
            dy: 0
        )
        placeHeldPicture()
        publishSurfaceMetricsIfNeeded()
    }

    fileprivate var heldPicture: IOSHeldPicture? {
        didSet { if heldPicture != oldValue { placeHeldPicture() } }
    }

    /// Only what is shown moves: the game view keeps its frame, so neither
    /// the renderer nor the pointer notices.
    private func placeHeldPicture() {
        let frame = installedGameView.flatMap { Self.firstMetalLayer(in: $0.layer) }?.bounds.size
        layer.sublayerTransform = heldPicture?.transform(in: bounds, layer: frame) ?? CATransform3DIdentity
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) no está implementado")
    }

    public override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        safeAreaDidChange?(safeAreaInsets)
        publishSurfaceMetricsIfNeeded()
    }

    func install(_ gameView: UIView) {
        assert(Thread.isMainThread, "Auto Layout de SDL solo puede mutar en main")
        if let installedGameView, installedGameView !== gameView {
            uninstall(installedGameView)
            installedGameView.removeFromSuperview()
        }
        NSLayoutConstraint.deactivate(installedGameViewConstraints)
        installedGameViewConstraints.removeAll()

        placeholderLabel.isHidden = true
        gameView.translatesAutoresizingMaskIntoConstraints = false
        insertSubview(gameView, at: 0)
        installedGameView = gameView
        installedGameViewConstraints = [
            gameView.leadingAnchor.constraint(equalTo: leadingAnchor),
            gameView.trailingAnchor.constraint(equalTo: trailingAnchor),
            gameView.topAnchor.constraint(equalTo: topAnchor),
            gameView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
        NSLayoutConstraint.activate(installedGameViewConstraints)
        installDirectPointerRecognizer(on: gameView)
        refreshEmbeddedGameViewLayout()
        publishSurfaceMetricsIfNeeded()
        publishDirectPointerReadiness()
    }

    func uninstall(_ gameView: UIView) {
        assert(Thread.isMainThread, "Auto Layout de SDL solo puede mutar en main")
        guard installedGameView === gameView else { return }
        cancelDirectPointer()
        if let directPointerRecognizer {
            gameView.removeGestureRecognizer(directPointerRecognizer)
        }
        directPointerRecognizer = nil
        NSLayoutConstraint.deactivate(installedGameViewConstraints)
        installedGameViewConstraints.removeAll()
        installedGameView = nil
        gameView.translatesAutoresizingMaskIntoConstraints = true
        layerRetryTask?.cancel()
        layerRetryTask = nil
        lastMetricsMetalLayer = nil
        lastPublishedMetalLayer = nil
        lastAppliedLayerSignature = nil
        lastMetricsSignature = nil
        lastInputInvalidationMetalLayer = nil
        lastInputInvalidationSignature = nil
        directPointerGeometryAdmissionOpen = false
        nativeSurfaceMutationIsInFlight = false
        retrySignature = nil
        retryAttempt = 0
        graphicsMetricsRecoveryAttempts = 0
        graphicsMetricsRecoverySignature = nil
        graphicsMetricsRecoveryMetalLayer = nil
        lastForwardedNativeMetricsGeneration = 0
        lastForwardedHostMetricsGeneration = 0
        clearPendingGraphicsMetricsAcknowledgement()
        publishDirectPointerReadiness()
    }

    func setDirectPointerEnabled(_ enabled: Bool) {
        directPointerEnabled = enabled
        accessibilityValue = enabled
            ? (directPointerGeometryAdmissionOpen
                ? "direct-pointer-ready"
                : (graphicsMetricsAcknowledgementFailure != nil
                    ? "direct-pointer-geometry-failed"
                    : "direct-pointer-waiting-geometry"))
            : "direct-pointer-disabled"
#if DEBUG
        print(
            "RPGMR_DIRECT_POINTER_HOST enabled=\(enabled ? 1 : 0) " +
            "geometry=\(directPointerGeometryAdmissionOpen ? 1 : 0)"
        )
#endif
        guard let recognizer = directPointerRecognizer else { return }
        if !enabled {
            graphicsMetricsAcknowledgementTask?.cancel()
            graphicsMetricsAcknowledgementTask = nil
            cancelDirectPointer()
        }
        recognizer.isEnabled =
            enabled && directPointerGeometryAdmissionOpen
        if enabled {
            beginGraphicsMetricsAcknowledgementWaitIfPossible()
        }
        publishDirectPointerReadiness()
    }

    func recordNativeDirectPointerEvent(
        _ event: IOSDirectPointerEvent
    ) {
        let phase: String
        switch event.phase {
        case .began:
            phase = "began"
        case .moved:
            phase = "moved"
        case .ended:
            phase = "ended"
        case .cancelled:
            phase = "cancelled"
        }
        accessibilityValue =
            "direct-pointer-native-\(phase)-\(event.sequence)"
    }

    func cancelDirectPointer() {
        if let sequence = activePointerSequence {
            activePointerSequence = nil
            directPointerEventHandler?(IOSDirectPointerEvent(
                phase: .cancelled,
                x: 0,
                y: 0,
                sequence: sequence
            ))
        }
        guard let recognizer = directPointerRecognizer,
              recognizer.isEnabled
        else { return }
        recognizer.isEnabled = false
        recognizer.isEnabled =
            directPointerEnabled && directPointerGeometryAdmissionOpen
    }

    private func installDirectPointerRecognizer(on gameView: UIView) {
        if let directPointerRecognizer {
            directPointerRecognizer.isEnabled =
                directPointerEnabled &&
                directPointerGeometryAdmissionOpen
            return
        }
        let recognizer = UILongPressGestureRecognizer(
            target: self,
            action: #selector(handleDirectPointerGesture(_:))
        )
        recognizer.minimumPressDuration = 0
        recognizer.allowableMovement = .greatestFiniteMagnitude
        recognizer.numberOfTouchesRequired = 1
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        recognizer.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue),
        ]
        recognizer.isEnabled =
            directPointerEnabled && directPointerGeometryAdmissionOpen
        gameView.addGestureRecognizer(recognizer)
        directPointerRecognizer = recognizer
        publishDirectPointerReadiness()
    }

    @objc
    private func handleDirectPointerGesture(
        _ recognizer: UILongPressGestureRecognizer
    ) {
        guard directPointerEnabled,
              directPointerGeometryAdmissionOpen,
              let gameView = installedGameView else {
            cancelDirectPointer()
            return
        }
        let location = recognizer.location(in: gameView)
        guard location.x.isFinite, location.y.isFinite else {
            cancelDirectPointer()
            return
        }

        switch recognizer.state {
        case .began:
            let sequence = nextPointerSequence
            nextPointerSequence = nextPointerSequence == .max
                ? 1
                : nextPointerSequence + 1
            activePointerSequence = sequence
#if DEBUG
            print(
                "RPGMR_DIRECT_POINTER_GESTURE phase=began " +
                "sequence=\(sequence) x=\(location.x) y=\(location.y)"
            )
#endif
            emitDirectPointer(
                .began,
                location: location,
                sequence: sequence
            )
        case .changed:
            guard let sequence = activePointerSequence else { return }
            emitDirectPointer(
                .moved,
                location: location,
                sequence: sequence
            )
        case .ended:
            guard let sequence = activePointerSequence else { return }
            activePointerSequence = nil
#if DEBUG
            print(
                "RPGMR_DIRECT_POINTER_GESTURE phase=ended " +
                "sequence=\(sequence) x=\(location.x) y=\(location.y)"
            )
#endif
            emitDirectPointer(
                .ended,
                location: location,
                sequence: sequence
            )
        case .cancelled, .failed:
            guard let sequence = activePointerSequence else { return }
            activePointerSequence = nil
#if DEBUG
            print(
                "RPGMR_DIRECT_POINTER_GESTURE phase=cancelled " +
                "sequence=\(sequence)"
            )
#endif
            emitDirectPointer(
                .cancelled,
                location: location,
                sequence: sequence
            )
        case .possible:
            break
        @unknown default:
            cancelDirectPointer()
        }
    }

    private func emitDirectPointer(
        _ phase: NativePointerPhase,
        location: CGPoint,
        sequence: UInt64
    ) {
        directPointerEventHandler?(IOSDirectPointerEvent(
            phase: phase,
            x: Float(location.x),
            y: Float(location.y),
            sequence: sequence
        ))
    }

    func refreshEmbeddedGameViewLayout() {
        assert(Thread.isMainThread, "El layout de SDL solo puede actualizarse en main")
        setNeedsLayout()
        layoutIfNeeded()
        installedGameView?.setNeedsLayout()
        installedGameView?.layoutIfNeeded()
        publishSurfaceMetricsIfNeeded()
    }

    func retrySurfaceMetricsAfterLifecycleBoundary() {
        assert(
            Thread.isMainThread,
            "El rearmado de métricas de SDL solo puede ejecutarse en main"
        )
        guard installedGameView != nil else { return }
        layerRetryTask?.cancel()
        layerRetryTask = nil
        if !currentSurfaceMetricsAreAppliedAndPublished() {
            retrySignature = currentMetricsSignature()
            retryAttempt = 0
            os_signpost(
                .event,
                log: iosGameSurfaceSignpostLog,
                name: "LayerMetricsRetryRearmed"
            )
            publishSurfaceMetricsIfNeeded()
        } else {
            if graphicsMetricsAcknowledgementFailure != nil,
               graphicsMetricsRecoveryAttempts < 1 {
                // Only an explicit lifecycle boundary retries a failed ACK.
                // Publish a fresh host/native generation; a late old ACK is
                // never treated as recovery. One retry per geometry/layer.
                graphicsMetricsRecoveryAttempts += 1
                lastInputInvalidationMetalLayer = nil
                lastInputInvalidationSignature = nil
                lastPublishedMetalLayer = nil
                lastMetricsSignature = nil
                publishSurfaceMetricsIfNeeded()
            } else {
                beginGraphicsMetricsAcknowledgementWaitIfPossible()
            }
        }
    }

    func nativeSessionDidReset() {
        clearPendingGraphicsMetricsAcknowledgement()
        graphicsMetricsAcknowledgementWaitID = nil
        layerRetryTask?.cancel()
        layerRetryTask = nil
        retryAttempt = 0
        graphicsMetricsRecoveryAttempts = 0
        graphicsMetricsRecoverySignature = nil
        graphicsMetricsRecoveryMetalLayer = nil
        // Invalidate the publication, not its generation counter. Reusing
        // generation 1 here could admit a delayed ACK from the erased epoch.
        lastInputInvalidationMetalLayer = nil
        lastInputInvalidationSignature = nil
        lastPublishedMetalLayer = nil
        lastMetricsSignature = nil
        cancelDirectPointer()
        guard installedGameView != nil else { return }
        publishSurfaceMetricsIfNeeded()
    }

    fileprivate func showPlaceholder() {
        placeholderLabel.isHidden = false
    }

    private func publishSurfaceMetricsIfNeeded() {
        assert(Thread.isMainThread, "Las métricas de la superficie pertenecen a UIKit main")
        let width = Double(bounds.width)
        let height = Double(bounds.height)
        let scale = Double(window?.screen.nativeScale ?? traitCollection.displayScale)
        guard width.isFinite, height.isFinite, scale.isFinite,
              width > 0, height > 0, scale > 0 else {
            return
        }

        let signature = MetricsSignature(
            widthPoints: width,
            heightPoints: height,
            nativeScale: scale,
            safeAreaTop: Double(fittingSafeArea.top + reservedInsets.top),
            safeAreaBottom: Double(fittingSafeArea.bottom + reservedInsets.bottom),
            safeAreaLeft: Double(fittingSafeArea.left + reservedInsets.left),
            safeAreaRight: Double(fittingSafeArea.right + reservedInsets.right)
        )
        if retrySignature != signature {
            layerRetryTask?.cancel()
            layerRetryTask = nil
            retrySignature = signature
            retryAttempt = 0
        }
        guard let installedGameView,
              let metalLayer = Self.firstMetalLayer(in: installedGameView.layer)
        else {
            scheduleLayerRetry(for: signature)
            return
        }
        let needsLayerApply =
            lastMetricsMetalLayer !== metalLayer ||
            lastAppliedLayerSignature != signature
        let needsPublish =
            lastPublishedMetalLayer !== metalLayer ||
            signature != lastMetricsSignature
        guard needsLayerApply || needsPublish else { return }
        guard invalidateInputForPendingSurfaceChangeIfNeeded(
            signature,
            metalLayer: metalLayer
        ) else {
            scheduleLayerRetry(for: signature)
            return
        }
        guard !nativeSurfaceMutationIsInFlight else { return }
        guard let performNativeSurfaceMutation else {
            scheduleLayerRetry(for: signature)
            return
        }
        nativeSurfaceMutationIsInFlight = true
        performNativeSurfaceMutation(
            { [weak self, weak installedGameView, weak metalLayer] in
                guard let self,
                      let installedGameView,
                      let metalLayer,
                      self.installedGameView === installedGameView,
                      Self.firstMetalLayer(in: installedGameView.layer) === metalLayer,
                      self.currentMetricsSignature() == signature
                else {
                    return false
                }
                return self.applyAndPublishSurfaceMetrics(
                    signature,
                    gameView: installedGameView,
                    metalLayer: metalLayer
                )
            },
            { [weak self] didApply, errorDescription in
                guard let self else { return }
                self.nativeSurfaceMutationIsInFlight = false
                if didApply,
                   self.currentSurfaceMetricsAreAppliedAndPublished() {
                    self.layerRetryTask?.cancel()
                    self.layerRetryTask = nil
                    self.retryAttempt = 0
                    self.beginGraphicsMetricsAcknowledgementWaitIfPossible()
                    return
                }
                if let errorDescription {
                    os_signpost(
                        .event,
                        log: iosGameSurfaceSignpostLog,
                        name: "SurfaceMutationRejected",
                        "reason=%{public}s",
                        errorDescription
                    )
                }
                self.scheduleLayerRetry(for: signature)
            }
        )
    }

    private func invalidateInputForPendingSurfaceChangeIfNeeded(
        _ signature: MetricsSignature,
        metalLayer: CAMetalLayer
    ) -> Bool {
        guard lastInputInvalidationMetalLayer !== metalLayer ||
              lastInputInvalidationSignature != signature
        else {
            return true
        }
        directPointerGeometryAdmissionOpen = false
        directPointerRecognizer?.isEnabled = false
        accessibilityValue = directPointerEnabled
            ? "direct-pointer-waiting-geometry"
            : "direct-pointer-disabled"
        pendingGraphicsMetricsAcknowledgement = nil
        graphicsMetricsAcknowledgementTask?.cancel()
        graphicsMetricsAcknowledgementTask = nil
        if graphicsMetricsRecoverySignature != signature ||
           graphicsMetricsRecoveryMetalLayer !== metalLayer {
            graphicsMetricsRecoverySignature = signature
            graphicsMetricsRecoveryMetalLayer = metalLayer
            graphicsMetricsRecoveryAttempts = 0
        }
        setGraphicsMetricsAcknowledgementFailure(nil)
        cancelDirectPointer()
        publishDirectPointerReadiness()
        if let invalidateNativePointerForSurfaceGeometryChange,
           !invalidateNativePointerForSurfaceGeometryChange() {
            return false
        }
        lastInputInvalidationMetalLayer = metalLayer
        lastInputInvalidationSignature = signature
        surfaceGeometryWillChange?()
        return true
    }

    func surfaceMetricsWereForwarded(
        hostGeneration: UInt64,
        nativeGeneration: UInt64
    ) {
        guard hostGeneration > 0,
              nativeGeneration > 0,
              hostGeneration == metricsGeneration,
              hostGeneration > lastForwardedHostMetricsGeneration,
              nativeGeneration > lastForwardedNativeMetricsGeneration,
              graphicsMetricsAcknowledgementFailure?.hostGeneration != hostGeneration,
              currentSurfaceMetricsAreAppliedAndPublished()
        else {
            return
        }
        graphicsMetricsAcknowledgementTask?.cancel()
        graphicsMetricsAcknowledgementTask = nil
        lastForwardedNativeMetricsGeneration = nativeGeneration
        lastForwardedHostMetricsGeneration = hostGeneration
        pendingGraphicsMetricsAcknowledgement =
            PendingGraphicsMetricsAcknowledgement(
                hostGeneration: hostGeneration,
                nativeGeneration: nativeGeneration,
                deadline: graphicsMetricsAcknowledgementNow().advanced(
                    by: graphicsMetricsAcknowledgementTimeout
                )
            )
        setGraphicsMetricsAcknowledgementFailure(nil)
        beginGraphicsMetricsAcknowledgementWaitIfPossible()
    }

    func clearPendingGraphicsMetricsAcknowledgement() {
        pendingGraphicsMetricsAcknowledgement = nil
        graphicsMetricsAcknowledgementTask?.cancel()
        graphicsMetricsAcknowledgementTask = nil
        directPointerGeometryAdmissionOpen = false
        directPointerRecognizer?.isEnabled = false
        setGraphicsMetricsAcknowledgementFailure(nil)
        accessibilityValue = directPointerEnabled
            ? "direct-pointer-waiting-geometry"
            : "direct-pointer-disabled"
        publishDirectPointerReadiness()
    }

    private func beginGraphicsMetricsAcknowledgementWaitIfPossible() {
        guard graphicsMetricsAcknowledgementTask == nil,
              !nativeSurfaceMutationIsInFlight,
              let expected = pendingGraphicsMetricsAcknowledgement,
              expected.hostGeneration == metricsGeneration,
              currentSurfaceMetricsAreAppliedAndPublished()
        else {
            return
        }

        let waitID = UUID()
        graphicsMetricsAcknowledgementWaitID = waitID
        graphicsMetricsAcknowledgementTask = Task {
            @MainActor [weak self] in
            defer {
                if self?.graphicsMetricsAcknowledgementWaitID == waitID {
                    self?.graphicsMetricsAcknowledgementTask = nil
                    self?.graphicsMetricsAcknowledgementWaitID = nil
                }
            }
            var attempt = 0
            while !Task.isCancelled {
                guard let self,
                      self.graphicsMetricsAcknowledgementWaitID == waitID,
                      self.pendingGraphicsMetricsAcknowledgement == expected,
                      !self.nativeSurfaceMutationIsInFlight,
                      expected.hostGeneration == self.metricsGeneration,
                      self.currentSurfaceMetricsAreAppliedAndPublished()
                else {
                    return
                }

                let appliedGeneration =
                    self.graphicsMetricsAppliedGenerationProvider?() ?? 0
                // Check after the provider too: a delayed main-thread poll
                // cannot admit a late ACK merely because its value matches.
                if self.graphicsMetricsAcknowledgementNow() >= expected.deadline {
                    self.failGraphicsMetricsAcknowledgement(
                        expected,
                        reason: .acknowledgementTimedOut,
                        observedNativeGeneration: appliedGeneration
                    )
                    return
                }
                if appliedGeneration == expected.nativeGeneration {
                    self.pendingGraphicsMetricsAcknowledgement = nil
                    self.graphicsMetricsAcknowledgementTask = nil
                    self.openDirectPointerGeometryAdmission()
                    os_signpost(
                        .event,
                        log: iosGameSurfaceSignpostLog,
                        name: "DirectPointerGeometryAdmitted",
                        "hostGeneration=%{public}llu nativeGeneration=%{public}llu",
                        expected.hostGeneration,
                        expected.nativeGeneration
                    )
                    return
                }
                if appliedGeneration > expected.nativeGeneration {
                    // A newer renderer generation without the matching host
                    // publication is inconsistent. Keep input closed rather
                    // than admitting coordinates against an unknown viewport.
                    self.failGraphicsMetricsAcknowledgement(
                        expected,
                        reason: .unexpectedRendererGeneration,
                        observedNativeGeneration: appliedGeneration
                    )
                    return
                }

                attempt += 1
                let delayMilliseconds =
                    attempt < 20
                        ? 5
                        : 20
                try? await Task.sleep(
                    for: .milliseconds(delayMilliseconds)
                )
            }
        }
    }

    private func setGraphicsMetricsAcknowledgementFailure(
        _ failure: IOSGameSurfaceGeometryFailure?
    ) {
        guard graphicsMetricsAcknowledgementFailure != failure else { return }
        graphicsMetricsAcknowledgementFailure = failure
        graphicsMetricsAcknowledgementFailureDidChange?(failure)
    }

    private func failGraphicsMetricsAcknowledgement(
        _ expected: PendingGraphicsMetricsAcknowledgement,
        reason: IOSGameSurfaceGeometryFailure.Reason,
        observedNativeGeneration: UInt64
    ) {
        guard pendingGraphicsMetricsAcknowledgement == expected else { return }
        pendingGraphicsMetricsAcknowledgement = nil
        graphicsMetricsAcknowledgementTask = nil
        directPointerGeometryAdmissionOpen = false
        directPointerRecognizer?.isEnabled = false
        cancelDirectPointer()
        accessibilityValue = directPointerEnabled
            ? "direct-pointer-geometry-failed"
            : "direct-pointer-disabled"
        setGraphicsMetricsAcknowledgementFailure(IOSGameSurfaceGeometryFailure(
            reason: reason,
            hostGeneration: expected.hostGeneration,
            expectedNativeGeneration: expected.nativeGeneration,
            observedNativeGeneration: observedNativeGeneration
        ))
        publishDirectPointerReadiness()
        os_signpost(
            .event,
            log: iosGameSurfaceSignpostLog,
            name: "GraphicsMetricsAcknowledgementFailed",
            "reason=%{public}s hostGeneration=%{public}llu expected=%{public}llu observed=%{public}llu",
            reason.rawValue,
            expected.hostGeneration,
            expected.nativeGeneration,
            observedNativeGeneration
        )
    }

    private func openDirectPointerGeometryAdmission() {
        directPointerGeometryAdmissionOpen = true
        directPointerRecognizer?.isEnabled = directPointerEnabled
        accessibilityValue = directPointerEnabled
            ? "direct-pointer-ready"
            : "direct-pointer-disabled"
        publishDirectPointerReadiness()
#if DEBUG
        print(
            "RPGMR_DIRECT_POINTER_GEOMETRY_ADMITTED " +
            "enabled=\(directPointerEnabled ? 1 : 0)"
        )
#endif
    }

    private func publishDirectPointerReadiness() {
        directPointerReadinessDidChange?(isDirectPointerReady)
    }

    @discardableResult
    private func applyAndPublishSurfaceMetrics(
        _ signature: MetricsSignature,
        gameView installedGameView: UIView,
        metalLayer: CAMetalLayer
    ) -> Bool {
        guard applyDrawableMetricsToEmbeddedLayer(
            signature,
            gameView: installedGameView,
            metalLayer: metalLayer
        ) else {
            return false
        }
        let needsPublish =
            lastPublishedMetalLayer !== metalLayer ||
            signature != lastMetricsSignature
        guard needsPublish, surfaceMetricsDidChange != nil else { return true }
        lastMetricsSignature = signature
        lastPublishedMetalLayer = metalLayer
        metricsGeneration &+= 1
        os_signpost(
            .event,
            log: iosGameSurfaceSignpostLog,
            name: "SurfaceMetricsPublished",
            "generation=%{public}llu points=%{public}.1fx%{public}.1f drawable=%{public}dx%{public}d scale=%{public}.2f",
            metricsGeneration,
            signature.widthPoints,
            signature.heightPoints,
            Int(signature.widthPoints * signature.nativeScale),
            Int(signature.heightPoints * signature.nativeScale),
            signature.nativeScale
        )
        surfaceMetricsDidChange?(IOSGameSurfaceMetrics(
            widthPoints: signature.widthPoints,
            heightPoints: signature.heightPoints,
            nativeScale: signature.nativeScale,
            safeAreaTop: signature.safeAreaTop,
            safeAreaBottom: signature.safeAreaBottom,
            safeAreaLeft: signature.safeAreaLeft,
            safeAreaRight: signature.safeAreaRight,
            generation: metricsGeneration
        ))
        return true
    }

    /// CoreAnimation mutations stay on UIKit main and complete before the
    /// matching generation is published to RGSS. The renderer can therefore
    /// consume the dimensions while holding its frame gate without ever
    /// dispatching synchronously back to MainActor.
    @discardableResult
    private func applyDrawableMetricsToEmbeddedLayer(
        _ signature: MetricsSignature,
        gameView installedGameView: UIView,
        metalLayer: CAMetalLayer
    ) -> Bool {
        installedGameView.layoutIfNeeded()
        installedGameView.layer.frame = installedGameView.bounds
        installedGameView.layer.contentsScale = signature.nativeScale
        guard lastMetricsMetalLayer !== metalLayer ||
              lastAppliedLayerSignature != signature
        else {
            return true
        }
        // Not the view's own bounds: iOS can tell the new margins before the
        // view is laid out, and the layer would keep the shape it had.
        metalLayer.frame = CGRect(x: 0, y: 0, width: signature.widthPoints, height: signature.heightPoints)
        metalLayer.contentsScale = signature.nativeScale
        metalLayer.drawableSize = CGSize(
            width: signature.widthPoints * signature.nativeScale,
            height: signature.heightPoints * signature.nativeScale
        )
        metalLayer.setNeedsDisplay()
        lastMetricsMetalLayer = metalLayer
        lastAppliedLayerSignature = signature
        placeHeldPicture()
        os_signpost(
            .event,
            log: iosGameSurfaceSignpostLog,
            name: "LayerMetricsApplied",
            "drawable=%{public}dx%{public}d scale=%{public}.2f",
            Int(metalLayer.drawableSize.width),
            Int(metalLayer.drawableSize.height),
            signature.nativeScale
        )
        return true
    }

    /// The quick attempts cover a rotation. A game busy with something long
    /// refuses them all, and nothing announces when it draws again, so the
    /// size it still owes is offered once a second until it takes it.
    private static let quickLayerRetries = 8
    var patientLayerRetryDelayMilliseconds = 1000

    private func scheduleLayerRetry(for signature: MetricsSignature) {
        guard layerRetryTask == nil, installedGameView != nil else { return }
        let isQuick = retryAttempt < Self.quickLayerRetries
        if retryAttempt == Self.quickLayerRetries {
            os_signpost(
                .event,
                log: iosGameSurfaceSignpostLog,
                name: "LayerMetricsQuickRetriesExhausted"
            )
        }
        retrySignature = signature
        let delayMilliseconds = isQuick
            ? 25 * (1 << min(retryAttempt, 4)) : patientLayerRetryDelayMilliseconds
        retryAttempt += 1
        layerRetryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            guard !Task.isCancelled, installedGameView != nil else { return }
            layerRetryTask = nil
            publishSurfaceMetricsIfNeeded()
        }
    }

    private func currentMetricsSignature() -> MetricsSignature? {
        let width = Double(bounds.width)
        let height = Double(bounds.height)
        let scale = Double(window?.screen.nativeScale ?? traitCollection.displayScale)
        guard width.isFinite, height.isFinite, scale.isFinite,
              width > 0, height > 0, scale > 0 else {
            return nil
        }
        return MetricsSignature(
            widthPoints: width,
            heightPoints: height,
            nativeScale: scale,
            safeAreaTop: Double(fittingSafeArea.top + reservedInsets.top),
            safeAreaBottom: Double(fittingSafeArea.bottom + reservedInsets.bottom),
            safeAreaLeft: Double(fittingSafeArea.left + reservedInsets.left),
            safeAreaRight: Double(fittingSafeArea.right + reservedInsets.right)
        )
    }

    /// A retry may start after orientation A was already published and while
    /// orientation B is waiting for the native frame gate. Non-nil historical
    /// state therefore says nothing about whether the *current* geometry
    /// reached both CoreAnimation and RGSS. Recompute the target every pass so
    /// rotation, Split View and Stage Manager changes cannot terminate a retry
    /// against stale metrics.
    private func currentSurfaceMetricsAreAppliedAndPublished() -> Bool {
        guard let target = currentMetricsSignature(),
              let installedGameView,
              let metalLayer = Self.firstMetalLayer(in: installedGameView.layer)
        else {
            return false
        }
        return lastMetricsMetalLayer === metalLayer &&
            lastPublishedMetalLayer === metalLayer &&
            lastAppliedLayerSignature == target &&
            lastMetricsSignature == target
    }

    private static func firstMetalLayer(in layer: CALayer) -> CAMetalLayer? {
        if let metalLayer = layer as? CAMetalLayer {
            return metalLayer
        }
        for child in layer.sublayers ?? [] {
            if let match = firstMetalLayer(in: child) {
                return match
            }
        }
        return nil
    }
}

public struct IOSGameSurface: UIViewRepresentable {
    public final class Coordinator {
        fileprivate let handle: IOSGameSurfaceHandle

        fileprivate init(handle: IOSGameSurfaceHandle) {
            self.handle = handle
        }
    }

    private let handle: IOSGameSurfaceHandle
    private let heldPicture: IOSHeldPicture?

    /// The held picture travels with the view. It can come and go within one
    /// frame while the phone turns, and SwiftUI drops the second change of an
    /// `onChange`: the game would stay stretched until it was closed.
    public init(handle: IOSGameSurfaceHandle, heldPicture: IOSHeldPicture? = nil) {
        self.handle = handle
        self.heldPicture = heldPicture
    }

    public func makeUIView(context: Context) -> IOSGameSurfaceHostView {
        let view = IOSGameSurfaceHostView()
        handle.connect(to: view)
        return view
    }

    public func updateUIView(_ uiView: IOSGameSurfaceHostView, context: Context) {
        handle.showHeldPicture(heldPicture)
        uiView.refreshEmbeddedGameViewLayout()
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(handle: handle)
    }

    public static func dismantleUIView(
        _ uiView: IOSGameSurfaceHostView,
        coordinator: Coordinator
    ) {
        coordinator.handle.disconnect(from: uiView)
    }
}
