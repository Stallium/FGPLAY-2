import Combine
import IOSRuntimeKit
import SwiftUI
import UIKit

class IOSRootHostingController<Content: View>: UIHostingController<Content> {
    private let lifecycle: IOSPlatformLifecycleController
    private var observations: Set<AnyCancellable> = []
    /// What the system was last told about the status bar.
    private var hidesStatusBar = false

    init(
        rootView: Content,
        lifecycle: IOSPlatformLifecycleController
    ) {
        self.lifecycle = lifecycle
        super.init(rootView: rootView)

        lifecycle.$isGameplayActive
            .removeDuplicates()
            .sink { [weak self] _ in
                // Published values reach this block before they are stored.
                DispatchQueue.main.async { self?.updateStatusBar() }
                self?.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                self?.setNeedsUpdateOfHomeIndicatorAutoHidden()
                self?.setNeedsUpdateOfSupportedInterfaceOrientations()
                #if compiler(>=6.2) // iOS 26 SDK API (Xcode 26+)
                if #available(iOS 26.0, *) {
                    self?
                        .setNeedsUpdateOfPrefersInterfaceOrientationLocked()
                }
                #endif
            }
            .store(in: &observations)
        lifecycle.orientation.$isUnfolded
            .removeDuplicates()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateStatusBar() } }
            .store(in: &observations)
        lifecycle.orientation.$requestedOrientations
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.setNeedsUpdateOfSupportedInterfaceOrientations()
                #if compiler(>=6.2) // iOS 26 SDK API (Xcode 26+)
                if #available(iOS 26.0, *) {
                    self?
                        .setNeedsUpdateOfPrefersInterfaceOrientationLocked()
                }
                #endif
            }
            .store(in: &observations)
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) no está implementado")
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        lifecycle.orientation.requestedOrientations
    }

    #if compiler(>=6.2) // iOS 26 SDK API (Xcode 26+)
    @available(iOS 26.0, *)
    override var prefersInterfaceOrientationLocked: Bool {
        lifecycle.isGameplayActive &&
            lifecycle.orientation.prefersCurrentInterfaceOrientationLocked
    }
    #endif

    override var prefersStatusBarHidden: Bool {
        lifecycle.isGameplayActive && (view.bounds.width > view.bounds.height || lifecycle.orientation.isUnfolded)
    }

    /// The bar covers the game's top buttons and takes their touches. Whether
    /// it hides depends on the screen's shape, known only once it has turned.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateStatusBar()
        updateTopClearance()
    }

    /// Room for what iPadOS draws over the top of the app: the three window
    /// buttons, or the status bar.
    private func updateTopClearance() {
        #if compiler(>=6.2) // iOS 26 SDK API (Xcode 26+)
        guard #available(iOS 26.0, *), traitCollection.userInterfaceIdiom == .pad,
              let window = view.window, let scene = window.windowScene
        else { return }
        // Read from the window, which the extra room given here does not change.
        let top = IOSTopClearance.extra(
            fillsScreen: window.bounds.size == scene.screen.bounds.size,
            safeTop: window.safeAreaInsets.top,
            buttonsBottom: window.edgeInsets(for: .safeArea(cornerAdaptation: .vertical)).top,
            statusBarHeight: prefersStatusBarHidden ? 0 : scene.statusBarManager?.statusBarFrame.height ?? 0
        )
        if additionalSafeAreaInsets.top != top { additionalSafeAreaInsets.top = top }
        #endif
    }

    private func updateStatusBar() {
        guard hidesStatusBar != prefersStatusBarHidden else { return }
        hidesStatusBar = prefersStatusBarHidden
        setNeedsStatusBarAppearanceUpdate()
    }

    /// During a game a swipe from any edge first reaches the game; a second
    /// swipe opens Control Center, notifications or the Home screen.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        lifecycle.isGameplayActive ? .all : []
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        lifecycle.isGameplayActive
    }
}

enum IOSTopClearance {
    /// What the top safe area lacks. In a window it does not count the window
    /// buttons, and a window made full screen on iPadOS 26 keeps the margins
    /// it had, under the status bar.
    static func extra(fillsScreen: Bool, safeTop: CGFloat, buttonsBottom: CGFloat, statusBarHeight: CGFloat) -> CGFloat {
        max(0, (fillsScreen ? statusBarHeight : buttonsBottom) - safeTop)
    }
}
