import Combine
import IOSRuntimeKit
import Metal
import PlayerCore
import MetricKit
import os
import SwiftUI
import UIKit

@_silgen_name("RPGMRProcessLaunchElapsedMilliseconds")
private func RPGMRProcessLaunchElapsedMilliseconds() -> Double

/// Capability-based default for current Apple GPUs. Apple family 9 debuted
/// with A17 Pro/M3-class hardware; later families also satisfy this check.
/// Automatic mode can therefore spend the available headroom on full-quality
/// covers and UI while low-power/thermal guards still take precedence.
let currentIOSPerformanceCapabilityTier: AppPerformanceCapabilityTier = {
    guard MTLCreateSystemDefaultDevice()?.supportsFamily(.apple9) == true else {
        return .standard
    }
    return .highPerformance
}()

private enum IOSLaunchMetrics {
    static let logger = Logger(
        subsystem: "com.alvarito.fgplay2.ios",
        category: "Launch"
    )
    static let signpostLog = OSLog(
        subsystem: "com.alvarito.fgplay2.ios",
        category: "Launch"
    )

    static func mark(_ milestone: String) {
        let milliseconds = RPGMRProcessLaunchElapsedMilliseconds()
        os_signpost(
            .event,
            log: signpostLog,
            name: "Launch milestone",
            "%{public}@ elapsed_ms=%{public}.1f",
            milestone,
            milliseconds
        )
        logger.notice("\(milestone, privacy: .public) elapsed_ms=\(milliseconds, format: .fixed(precision: 1))")
#if DEBUG
        print("RPGMR_LAUNCH milestone=\(milestone) elapsed_ms=\(milliseconds)")
#endif
    }
}

enum IOSLaunchPhase: String, Equatable, Sendable {
    case openingInterface
    case loadingManifest
    case preparingLibrary
    case verifyingGames
    case ready

    var description: String {
        switch self {
        case .openingInterface: "Abriendo FGplay…"
        case .loadingManifest: "Cargando tu biblioteca…"
        case .preparingLibrary: "Preparando los juegos…"
        case .verifyingGames: "Verificando los juegos en segundo plano…"
        case .ready: "Todo preparado"
        }
    }
}

@MainActor
final class IOSLaunchCoordinator: ObservableObject {
    @Published private(set) var phase: IOSLaunchPhase = .openingInterface
    @Published private(set) var showsExplanation = false
    @Published private(set) var isLibraryInteractive = false

    private var explanationTask: Task<Void, Never>?

    init() {
        IOSLaunchMetrics.mark("process-start")
    }

    func begin() {
        guard explanationTask == nil, !isLibraryInteractive else { return }
        phase = .openingInterface
        explanationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled, !self.isLibraryInteractive else { return }
            self.showsExplanation = true
        }
    }

    func transition(to phase: IOSLaunchPhase) {
        self.phase = phase
        IOSLaunchMetrics.mark(phase.rawValue)
    }

    func markLibraryInteractive() {
        guard !isLibraryInteractive else { return }
        isLibraryInteractive = true
        showsExplanation = false
        explanationTask?.cancel()
        explanationTask = nil
        IOSLaunchMetrics.mark("library-interactive")
        IOSPerformanceTrace.mark("LibraryInteractive")
    }

    deinit {
        explanationTask?.cancel()
    }
}

/// Persists Apple's on-device energy, hang and crash payloads locally. MetricKit
/// delivers them after iOS has aggregated enough data, so the next physical
/// reproduction remains diagnosable even when the process exits abruptly.
private final class IOSMetricKitRecorder: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = IOSMetricKitRecorder()

    private let stateLock = NSLock()
    private let persistenceQueue = DispatchQueue(
        label: "com.alvarito.fgplay2.ios.metrickit",
        qos: .utility
    )
    private var isStarted = false

    func start() {
        stateLock.lock()
        guard !isStarted else {
            stateLock.unlock()
            return
        }
        isStarted = true
        stateLock.unlock()
        MXMetricManager.shared.add(self)
        persistenceQueue.async {
            do {
                try IOSDiagnosticReports.archive.get().prune()
            } catch {
                IOSLaunchMetrics.logger.error(
                    "MetricKit retention failed: \(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        persist(payloads.map { $0.jsonRepresentation() }, category: .metric)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        persist(payloads.map { $0.jsonRepresentation() }, category: .diagnostic)
    }

    private func persist(_ payloads: [Data], category: DiagnosticArchiveStore.Category) {
        guard !payloads.isEmpty else { return }
        persistenceQueue.async {
            for payload in payloads {
                do {
                    _ = try IOSDiagnosticReports.archive.get().append(payload, category: category)
                } catch {
                    // One oversized or unreadable payload must not discard the
                    // rest of the batch delivered by MetricKit.
                    IOSLaunchMetrics.logger.error(
                        "MetricKit persistence failed: \(error.localizedDescription, privacy: .public)"
                    )
                }
            }
        }
    }
}

/// Shared SwiftUI root for both the temporary Swift entry point and SDL's
/// UIKit scene bootstrap. Once libSDL2main owns `main`, the app target defines
/// `RPGMR_SDL_ENTRYPOINT` and only the scene-delegate path remains compiled.
struct IOSApplicationRootView: View {
    @ObservedObject var lifecycle: IOSPlatformLifecycleController
    @StateObject private var launchCoordinator = IOSLaunchCoordinator()
    @StateObject private var appearance = AppAppearancePreferencesStore()
    @StateObject private var performance = AppPerformancePreferencesStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        IOSScreenShapeReader(onUnfold: { lifecycle.orientation.setUnfolded($0) }) {
            ZStack {
                IOSLibraryView(launchCoordinator: launchCoordinator)
                if launchCoordinator.showsExplanation {
                    IOSAdaptiveLaunchView(phase: launchCoordinator.phase)
                        .transition(.opacity)
                        .zIndex(10)
                }
            }
        }
            .environmentObject(lifecycle)
            .environmentObject(appearance)
            .environmentObject(performance)
            .fgAppearance(appearance.preferences)
            .preferredColorScheme(appearance.preferences.colorScheme)
            .tint(appearance.preferences.resolvedAccent.color)
            .onAppear {
                // The icon iOS kept wins (a restored iPhone may have lost it):
                // changing it here would show the system's notice unasked.
                if appearance.preferences.logo != IOSAppIcon.current {
                    appearance.preferences.logo = IOSAppIcon.current
                }
                launchCoordinator.begin()
                IOSLaunchMetrics.mark("first-interface")
                Task { @MainActor in
                    await Task.yield()
                    IOSMetricKitRecorder.shared.start()
                }
            }
            .fgOnChange(of: scenePhase, initial: true) { _, newPhase in
                forwardSwiftUIScenePhase(newPhase)
            }
    }

    private func forwardSwiftUIScenePhase(_ newPhase: ScenePhase) {
#if RPGMR_SDL_ENTRYPOINT
        // The shipping app is hosted by RPGMakerRunnerIOSSceneDelegate. Its
        // callbacks are the lifecycle authority because they are emitted by
        // the UIWindowScene that actually owns SDL. A manually installed
        // UIHostingController can initially expose SwiftUI's stale `.inactive`
        // value after sceneDidBecomeActive has already fired; forwarding that
        // duplicate regresses the native state machine to suspended until a
        // later Settings/background transition happens.
        _ = newPhase
#else
        // The temporary pure-SwiftUI bootstrap has no UIKit scene delegate, so
        // it still needs the environment producer.
        lifecycle.handleApplicationState(newPhase.platformApplicationState)
#endif
    }
}

/// Lightweight UIKit bridge shown immediately after the static launch screen.
/// Constructing the complete SwiftUI library can be noticeably slower in a
/// cold debugger launch. Keeping this controller on screen means that work no
/// longer exposes an unexplained black frame, and it adds no minimum delay.
@MainActor
private final class IOSBootstrapLoadingViewController: UIViewController {
    var onFirstAppearance: (() -> Void)?

    private var didReportAppearance = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(named: "LaunchBackground") ?? .black

        // The launch screen again, in the same place, so nothing jumps.
        let markView = UIImageView(image: UIImage(named: "LaunchMark"))
        markView.layer.magnificationFilter = .nearest
        markView.translatesAutoresizingMaskIntoConstraints = false

        let phaseLabel = UILabel()
        phaseLabel.text = IOSLaunchPhase.openingInterface.description
        phaseLabel.textColor = UIColor(red: 1, green: 0.965, blue: 0.875, alpha: 1)
        // Large text swaps the pixel lettering for the system's, as elsewhere.
        phaseLabel.font = traitCollection.preferredContentSizeCategory.isAccessibilityCategory || !FGFont.isReady
            ? .preferredFont(forTextStyle: .body)
            : UIFont(name: FGFont.regular, size: 24) ?? .preferredFont(forTextStyle: .body)
        phaseLabel.textAlignment = .center
        phaseLabel.numberOfLines = 0
        phaseLabel.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(markView)
        view.addSubview(phaseLabel)
        NSLayoutConstraint.activate([
            markView.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            markView.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            phaseLabel.topAnchor.constraint(equalTo: markView.bottomAnchor, constant: 20),
            phaseLabel.centerXAnchor.constraint(equalTo: markView.centerXAnchor),
            phaseLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 28
            ),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didReportAppearance else { return }
        didReportAppearance = true
        IOSLaunchMetrics.mark("bootstrap-visible")
        let completion = onFirstAppearance
        onFirstAppearance = nil
        DispatchQueue.main.async {
            completion?()
        }
    }
}

@objc(RPGMakerRunnerIOSSceneDelegate)
final class RPGMakerRunnerIOSSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    private let lifecycle: IOSPlatformLifecycleController
    private let nativePlatformBinding: IOSNativePlatformBinding
    private var didInstallApplicationRoot = false

    override init() {
        GameExecutableTitle.install()
        let lifecycle = IOSPlatformLifecycleController()
        self.lifecycle = lifecycle
        self.nativePlatformBinding = IOSNativePlatformBinding(lifecycle: lifecycle)
        super.init()
    }

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        IOSLaunchMetrics.mark("scene-will-connect")
        IncomingGameFiles.shared.receive(connectionOptions.urlContexts.map(\.url))

        let bootstrapController = IOSBootstrapLoadingViewController()
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = bootstrapController
        window.tintColor = .systemIndigo
        bootstrapController.onFirstAppearance = { [weak self, weak window] in
            guard let self, let window else { return }
            self.installApplicationRootIfNeeded(in: window)
        }
        window.makeKeyAndVisible()
        self.window = window
        lifecycle.orientation.installWindowSceneProvider {
            [weak windowScene] in windowScene
        }
        IOSInterfaceOrientationMonitor.shared.update(from: windowScene)
        lifecycle.orientation.installHostWindowProvider {
            [weak window] in window
        }

        // `viewDidAppear` can be skipped when iOS restores a scene snapshot
        // immediately after an interrupted engine teardown. Keep the visible
        // bootstrap controller as the first frame, but never let that UIKit
        // callback become the only route into the SwiftUI library.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak window] in
            guard let self, let window else { return }
            self.installApplicationRootIfNeeded(in: window)
        }
    }

    private func installApplicationRootIfNeeded(in window: UIWindow) {
        guard !didInstallApplicationRoot else { return }
        didInstallApplicationRoot = true
        let rootView = IOSApplicationRootView(lifecycle: lifecycle)
        let rootController = IOSRootHostingController(
            rootView: rootView,
            lifecycle: lifecycle
        )
        // The hosting controller is fully constructed before this swap. A
        // cross-dissolve blended the opaque bootstrap artwork with an already
        // interactive library for ~160 ms, producing a visibly half-loaded
        // screen and duplicated progress UI. Make the handoff atomic instead.
        UIView.performWithoutAnimation {
            window.rootViewController = rootController
        }
    }

    /// A compressed game opened or shared from another app.
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        IncomingGameFiles.shared.receive(URLContexts.map(\.url))
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        lifecycle.handleApplicationState(.active)
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        didUpdate previousCoordinateSpace: any UICoordinateSpace,
        interfaceOrientation previousInterfaceOrientation: UIInterfaceOrientation,
        traitCollection previousTraitCollection: UITraitCollection
    ) {
        lifecycle.orientation.sceneGeometryDidChange()
        IOSInterfaceOrientationMonitor.shared.update(from: windowScene)
    }

    #if compiler(>=6.2) // iOS 26 SDK API (Xcode 26+)
    @available(iOS 26.0, *)
    func windowScene(
        _ windowScene: UIWindowScene,
        didUpdateEffectiveGeometry previousEffectiveGeometry:
            UIWindowScene.Geometry
    ) {
        lifecycle.orientation.sceneGeometryDidChange()
        IOSInterfaceOrientationMonitor.shared.update(from: windowScene)
    }
    #endif

    func sceneWillResignActive(_ scene: UIScene) {
        lifecycle.handleApplicationState(.inactive)
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        lifecycle.handleApplicationState(.background)
    }
}

#if !RPGMR_SDL_ENTRYPOINT
/// Compile-only bootstrap used until SDL's C entry point is linked. The final
/// engine target excludes this type with `-D RPGMR_SDL_ENTRYPOINT` and names
/// `RPGMakerRunnerIOSSceneDelegate` in its UIApplication scene manifest.
@main
struct RPGMakerRunnerIOSBootstrapApp: App {
    @StateObject private var lifecycle: IOSPlatformLifecycleController
    private let nativePlatformBinding: IOSNativePlatformBinding

    init() {
        GameExecutableTitle.install()
        let lifecycle = IOSPlatformLifecycleController()
        _lifecycle = StateObject(wrappedValue: lifecycle)
        nativePlatformBinding = IOSNativePlatformBinding(lifecycle: lifecycle)
    }

    var body: some Scene {
        WindowGroup {
            IOSApplicationRootView(lifecycle: lifecycle)
        }
    }
}
#endif

private struct IOSAdaptiveLaunchView: View {
    let phase: IOSLaunchPhase

    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            Image("LaunchMark")
                .overlay(alignment: .bottom) {
                    Text(phase.description)
                        .fgText(.body)
                        .foregroundStyle(Color(rgb: 0xFFF6DF))
                        .fixedSize()
                        .alignmentGuide(.bottom) { $0[.top] - 20 }
                }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension ScenePhase {
    var platformApplicationState: IOSPlatformApplicationState {
        switch self {
        case .active:
            return .active
        case .inactive:
            return .inactive
        case .background:
            return .background
        @unknown default:
            return .inactive
        }
    }
}
