import IOSRuntimeKit
import PlayerCore
import Combine
import GameController
import SwiftUI
import UIKit

struct IOSGamePlayerView: View {
    let game: IOSImportedGame
    let onSuccessfulLaunch: @MainActor () -> Void
    let onDismissPlayer: @MainActor () -> Void
    /// Asks the library to open the same game again after this player closes.
    let onRequestRelaunch: @MainActor () -> Void

    @Environment(\.displayScale) private var displayScale
    /// The hinge and the camera of a phone that opens.
    @Environment(\.fgScreenShape) private var screenShape
    @EnvironmentObject private var lifecycle: IOSPlatformLifecycleController
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @EnvironmentObject private var performance: AppPerformancePreferencesStore
    @StateObject private var displayClock = IOSRuntimeDisplayClock()
    @StateObject private var runtime: IOSGameRuntimeModel
    @StateObject private var layoutStore: IOSControlLayoutStore
    @StateObject private var presentationStore: IOSGamePresentationPreferencesStore
    @StateObject private var directTouchStore: IOSDirectTouchPreferencesStore
    @StateObject private var fastForward = IOSFastForwardController()
    @StateObject private var hudSettingsStore: IOSPerformanceHUDSettingsStore
    @StateObject private var performanceMonitor: IOSPerformanceMonitor
    @ObservedObject private var orientationMonitor = IOSInterfaceOrientationMonitor.shared
    @StateObject private var controllerManager: IOSGameControllerManager
    @State private var isShowingSettings = false
    @State private var isShowingPauseMenu = false
    @State private var screenshotStatus: IOSScreenshotStatus = .idle
    @State private var screenshotStatusGeneration: UInt64 = 0
    @State private var screenshotTask: Task<Void, Never>?
    @State private var playClock = GamePlaySessionClock()
    @State private var isKeyboardVisible = false
    @State private var keyboardRequested = false
    @State private var manuallyHiddenTextInputGeneration: UInt64?
    @State private var keyboardResumeGeneration: UInt64 = 0
    @State private var lastAutomaticKeyboardAttempt: KeyboardAttempt?
    @State private var automaticKeyboardAttemptCount = 0
    @State private var keyboardApplicationIsActive =
        UIApplication.shared.applicationState == .active
    /// When the software keyboard last finished appearing, and where it sits
    /// on screen, for telling the player's own dismissal from a system one.
    @State private var keyboardShownAt: Date?
    @State private var keyboardScreenFrame: CGRect = .zero
    @State private var lastKeyboardRequestByFGplay = Date.distantPast
    /// The phone was turned, folded or unfolded: iOS takes the keyboard away
    /// and brings it back on its own each time.
    @State private var lastScreenChange = Date.distantPast
    @State private var keyboardOpenedByPlayer = false
    @State private var fastForwardMessage: String?
    @State private var hudPersistenceError: String?
    @State private var isEditingControls = false
    /// The cartridge going in, over the game while it loads.
    @State private var isShowingLaunch: Bool
    @State private var launchGate = IOSLaunchGate()
    @State private var isTransitioningToControlEditor = false
    /// Why the game shows a still picture, while it does.
    @State private var gameWait: IOSGameWait?
    @State private var isClosing = false
    @State private var hasRequestedExit = false
    @State private var didCompleteCoordinatedExit = false
    @State private var relaunchAfterExit = false
    @State private var orientationPreference: IOSGameOrientationPreference
    @State private var pendingOrientationPreference:
        IOSGameOrientationPreference?
    @State private var didReassertOrientationAfterNativeWindowHandoff = false
    @State private var directPointerAdmissionTask: Task<Void, Never>?
    @State private var directPointerChannelIsReady = false
    @State private var directPointerGeometryFailure:
        IOSGameSurfaceGeometryFailure?
    @State private var gameplaySettingsPauseReconciliationTask:
        Task<Void, Never>?
    @State private var gameplaySettingsPauseReconciliationGeneration:
        UInt64 = 0
    /// The magnifier is off whenever a game opens.
    @State private var isMagnifierOn = false
    /// Where the game view and its visible (clipped) area sit, in window
    /// points, for placing the magnifier.
    @State private var gameSurfaceWindowFrame: CGRect = .zero
    @State private var gameViewportWindowFrame: CGRect = .zero
    /// The screen the last frame was drawn for. The game says where it draws
    /// whenever that changes, so this never has to be guessed later.
    @State private var drawnScreen: DrawnScreen?
    /// The game may still have to draw for the screen there is now.
    @State private var owesFrame = false

    @AppStorage("ios.controls.hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("ios.controls.hideWithController") private var hidesTouchControlsWithController = true
    @AppStorage(IOSFastForwardPreferenceKey.speed) private var fastForwardSpeed = IOSFastForwardSpeed.x2
    @AppStorage(IOSFastForwardPreferenceKey.buttonMode) private var fastForwardButtonMode = IOSButtonMode.toggle
    @AppStorage(IOSMagnifierPreferenceKey.zoom) private var magnifierZoom = IOSMagnifierZoom.x2
    @AppStorage(IOSMagnifierPreferenceKey.size) private var magnifierSize = IOSMagnifierSize.medium
    @AppStorage(IOSMagnifierPreferenceKey.showsButton) private var showsMagnifierButton =
        IOSMagnifierPreferenceKey.showsButtonByDefault
    @AppStorage(IOSMagnifierPreferenceKey.panX) private var magnifierPanX =
        Double(IOSMagnifierGeometry.defaultPan.x)
    @AppStorage(IOSMagnifierPreferenceKey.panY) private var magnifierPanY =
        Double(IOSMagnifierGeometry.defaultPan.y)

    init(
        game: IOSImportedGame,
        onSuccessfulLaunch: @escaping @MainActor () -> Void = {},
        onDismissPlayer: @escaping @MainActor () -> Void,
        onRequestRelaunch: @escaping @MainActor () -> Void = {}
    ) {
        self.game = game
        self.onSuccessfulLaunch = onSuccessfulLaunch
        self.onDismissPlayer = onDismissPlayer
        self.onRequestRelaunch = onRequestRelaunch
        _runtime = StateObject(wrappedValue: IOSGameRuntimeModel(game: game))
        _layoutStore = StateObject(wrappedValue: IOSControlLayoutStore(
            gameID: game.id,
            profile: game.profile,
            legacyTurboEnabled: IOSLegacyTurboButton.wasEnabled(gameID: game.id)
        ))
        _presentationStore = StateObject(wrappedValue: IOSGamePresentationPreferencesStore(
            gameID: game.id
        ))
        _directTouchStore = StateObject(wrappedValue: IOSDirectTouchPreferencesStore(
            gameID: game.id
        ))
        _hudSettingsStore = StateObject(wrappedValue: IOSPerformanceHUDSettingsStore(
            gameID: game.id
        ))
        _performanceMonitor = StateObject(wrappedValue: IOSPerformanceMonitor())
        _controllerManager = StateObject(wrappedValue: IOSGameControllerManager(
            gameID: game.id,
            engine: game.engine,
            gameProfile: game.profile
        ))
        _orientationPreference = State(initialValue:
            IOSGameOrientationPreferenceStore.shared.preference(for: game.id)
        )
        _isShowingLaunch = State(initialValue: IOSCartridgeLaunch.isWanted(for: game))
    }

    var body: some View {
        // The software keyboard slides over the game: the controls stay
        // where the player knows them.
        playerAlertContent
            .ignoresSafeArea(.keyboard)
    }

    /// The game's logical resolution, as the runtime will draw it.
    private var logicalGameSize: CGSize {
        let screenSize = runtime.launchPlan?.logicalScreenSize ?? game.profile.screenSize
        return CGSize(width: CGFloat(screenSize.width), height: CGFloat(screenSize.height))
    }

    /// Touch controls beside the image rather than over it (off while a
    /// controller replaces them, unless the image would cross the hinge).
    private var keepsGameClearOfControls: Bool {
        presentationStore.keepsControlsBesideGame
            && (!hidesGameControls || screenShape.fold?.isHalfOpen == true)
    }

    private var hidesGameControls: Bool {
        hidesTouchControlsWithController && controllerManager.hasControllerInUse
    }

    private func controlArrangement(in proxy: GeometryProxy) -> IOSControlArrangement {
        let outer = IOSControlArrangementContext.screenInsets(of: proxy)
        return IOSControlArranger.arrange(
            layoutStore.layout.visibleElements,
            context: IOSControlArrangementContext(
                container: proxy.size,
                safeArea: IOSControlArrangementContext.innerSafeArea(of: proxy, screenInsets: outer),
                gameSize: logicalGameSize,
                keepsGameClear: keepsGameClearOfControls,
                isPad: UIDevice.current.userInterfaceIdiom == .pad,
                screenInsets: outer,
                sensorHousing: orientationMonitor.sensorHousing,
                framesGame: appearance.preferences.framesGameWithConsole,
                hasMagnifierButton: showsMagnifierButton,
                shape: screenShape
            )
        )
    }

    private func toggleKeyboard() {
        guard runtime.phase == .rendering, !isClosing else { return }
        if isKeyboardVisible || keyboardRequested {
            hideKeyboardForPlayer()
            return
        }
        keyboardRequested = true
        keyboardOpenedByPlayer = true
        manuallyHiddenTextInputGeneration = nil
        do {
            try requestKeyboardFromFGplay(true)
        } catch {
            keyboardRequested = false
            keyboardOpenedByPlayer = false
        }
    }

    private var playerGeometryContent: some View {
        GeometryReader { proxy in
            let arrangement = controlArrangement(in: proxy)
            let posture = IOSPlayerPosture(proxy, shape: screenShape)
            let window = IOSControlArrangementContext.window(
                of: proxy, gameSize: logicalGameSize, keepsGameClear: keepsGameClearOfControls,
                sensorHousing: orientationMonitor.sensorHousing,
                framesGame: appearance.preferences.framesGameWithConsole, hasMagnifierButton: showsMagnifierButton,
                shape: screenShape)
            let scene = IOSControlScene.make(layout: layoutStore.layout, context: window, pauseName: "Pausa",
                                             fastForwardName: fastForwardSpeed.title)
            let held = heldPicture(expected: scene.picture)
            let console = IOSConsoleLook(
                preferences: appearance.preferences, game: game, context: window, scene: scene,
                shownPicture: runtime.phase == .rendering && held == nil
                    ? magnifierImageFrame?.intersection(gameViewportWindowFrame) : nil)
            ZStack {
                IOSGameBackdropView()

                gameViewport(in: proxy.size, reserved: arrangement.reservedInsets,
                             safeArea: IOSControlArrangementContext.innerSafeArea(
                                of: proxy, screenInsets: IOSControlArrangementContext.screenInsets(of: proxy)),
                             verticalBleed: surfaceVerticalBleed(proxy),
                             verticalShift: posture.variant.isOpen ? surfaceVerticalShift(arrangement, in: proxy) : 0, held: held)
                    .accessibilityLabel("Pantalla de \(game.title)")
                    .accessibilityIdentifier(
                        runtime.phase == .rendering
                            ? "ios-game-runtime-rendering"
                            : "ios-game-runtime-waiting"
                    )

                if let console {
                    IOSConsoleShellLayer(look: console, scene: scene, hidesGameControls: hidesGameControls, isPlain: isEditingControls)
                }

                // Under the touch controls, which keep their touches where
                // the two meet.
                if isMagnifierShown, held == nil, let image = magnifierImageFrame {
                    IOSGameMagnifierOverlay(
                        image: image,
                        visibleImage: gameViewportWindowFrame,
                        drawable: console?.picture ?? gameSurfaceWindowFrame.intersection(gameViewportWindowFrame),
                        gameViewOrigin: gameSurfaceWindowFrame.origin,
                        zoom: magnifierZoom,
                        size: magnifierSize,
                        pan: Binding(
                            get: { CGPoint(x: magnifierPanX, y: magnifierPanY) },
                            set: {
                                magnifierPanX = Double($0.x)
                                magnifierPanY = Double($0.y)
                            }
                        ),
                        onZoom: { magnifierZoom = magnifierZoom.next },
                        onClose: { isMagnifierOn = false },
                        onEngineRequest: { applyMagnifier($0) },
                        reportControlRegion: { id, frame in
                            lifecycle.gameSurface.setControlRegion(frame, id: id)
                        }
                    )
                }

                if runtime.phase != .rendering {
                    IOSRuntimeStatusOverlay(runtime: runtime).fgOffTheHinge(.game)
                }

                if isEditingControls {
                    IOSControlLayoutEditorView(
                        game: game,
                        layoutStore: layoutStore,
                        onCancel: { finishEditingControls() },
                        onSave: { finishEditingControls() },
                        gameSize: logicalGameSize,
                        keepsGameClear: keepsGameClearOfControls,
                        sensorHousing: orientationMonitor.sensorHousing,
                        console: console
                    )
                } else if !isTransitioningToControlEditor {
                    IOSGameControlOverlay(
                        router: lifecycle.inputRouter,
                        layoutStore: layoutStore,
                        isExiting: isClosing || runtime.isStopping,
                        isInputEnabled: !isClosing &&
                            !runtime.isTerminationPending,
                        fastForwardSpeed: fastForwardSpeed,
                        fastForwardButtonMode: fastForwardButtonMode,
                        isFastForwardActive: fastForward.isActive,
                        isFastForwardAvailable: isFastForwardSupported,
                        onFastForwardPressedChanged: { isPressed in
                            if isPressed {
                                fastForward.press(.touch)
                            } else {
                                fastForward.release(.touch)
                            }
                        },
                        onFastForwardToggle: { fastForward.toggle() },
                        onClose: { requestPauseMenu() },
                        showsMagnifierButton: showsMagnifierButton,
                        isMagnifierOn: isMagnifierOn,
                        onMagnifier: {
                            guard runtime.phase == .rendering, !isClosing else { return }
                            isMagnifierOn.toggle()
                        },
                        hidesGameControls: hidesGameControls,
                        reportControlRegion: { id, frame in
                            lifecycle.gameSurface.setControlRegion(frame, id: id)
                        },
                        gameSize: logicalGameSize,
                        keepsGameClear: keepsGameClearOfControls,
                        sensorHousing: orientationMonitor.sensorHousing,
                        console: console,
                        isGameRunning: runtime.phase == .rendering
                    )
                }

                if hudSettingsStore.settings.isEnabled, !isEditingControls,
                   let snapshot = performanceMonitor.snapshot {
                    IOSPerformanceHUD(
                        snapshot: snapshot,
                        settings: hudSettingsStore.settings,
                        availableSize: proxy.size,
                        onMove: { location, variant in
                            var settings = hudSettingsStore.settings
                            var positions = settings.customPositions ?? [:]
                            positions[variant.rawValue] = location
                            settings.customPositions = positions
                            do { try hudSettingsStore.save(settings) }
                            catch { hudPersistenceError = error.localizedDescription }
                        }
                    )
                }

                // With a hardware keyboard there is nothing on screen to hide.
                if keyboardOverlap(in: proxy) > 0, !isHostMenuOverGame, runtime.phase == .rendering {
                    Button(action: { hideKeyboardForPlayer() }) {
                        HStack(spacing: 8) {
                            FGPixelIcon(.iconKeys)
                            Text("Ocultar teclado")
                        }
                    }
                    .buttonStyle(FGPixelButtonStyle(face: .paper))
                    .accessibilityIdentifier("ios-game-keyboard-hide")
                    // The game view underneath takes every touch outside the
                    // regions controls report.
                    .modifier(IOSControlRegionReporter(id: "keyboard-hide") { id, frame in
                        lifecycle.gameSurface.setControlRegion(frame, id: id)
                    })
                    .padding(.trailing, 16 + proxy.safeAreaInsets.trailing)
                    .padding(.bottom, keyboardOverlap(in: proxy) + 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.opacity)
                }

                if isShowingLaunch, showsNothingButLaunch {
                    IOSCartridgeLaunch(
                        game: game,
                        isReady: runtime.phase == .rendering,
                        hapticsEnabled: hapticsEnabled,
                        onFinished: { isShowingLaunch = false },
                        onLeave: { beginCoordinatedExit() },
                        onPlugged: { launchGate.open() }
                    )
                }

                if isShowingPauseMenu {
                    IOSGamePauseMenu(
                        title: game.title,
                        isExiting: isClosing,
                        isFastForwardAvailable: isFastForwardSupported,
                        isFastForwardOn: Binding(
                            get: { fastForward.isLatched },
                            set: { fastForward.setLatched($0) }
                        ),
                        fastForwardSpeed: $fastForwardSpeed,
                        onResume: { isShowingPauseMenu = false },
                        onSettings: {
                            // One transaction: the gameplay pause never lifts.
                            isShowingPauseMenu = false
                            isShowingSettings = true
                        },
                        onEditControls: {
                            isShowingPauseMenu = false
                            beginEditingControls()
                        },
                        onBackup: {
                            Task { await runtime.createManualBackup() }
                        },
                        screenshotStatus: screenshotStatus,
                        onScreenshot: { savePausedFrame(scale: $0) },
                        onExit: { beginCoordinatedExit() },
                        isMagnifierOn: isMagnifierOn,
                        onMagnifier: {
                            // Back to the game, where the lens is used.
                            isMagnifierOn.toggle()
                            isShowingPauseMenu = false
                        },
                        onKeyboard: {
                            isShowingPauseMenu = false
                            Task { @MainActor in
                                // Once the game runs again.
                                try? await Task.sleep(for: .milliseconds(250))
                                toggleKeyboard()
                            }
                        },
                        lastSave: { [game] in IOSGameSaveSummary.read(for: game).lastSavedAt }
                    )
                    .transition(.opacity)
                }

                if let gameWait, !isHostMenuOverGame, !isShowingNotice {
                    IOSGameWaitNotice(wait: gameWait) {
                        self.gameWait = nil
                        try? NativeEngineBridge.shared.cancelNetworkWaits()
                    }
                    .modifier(IOSControlRegionReporter(id: "wait-notice") { id, frame in
                        lifecycle.gameSurface.setControlRegion(frame, id: id)
                    })
                    .padding(.horizontal, 22)
                    // Over the picture it talks about.
                    .fgOffTheHinge(.game)
                    .transition(.opacity)
                }

                gameNoticeOverlay
            }
            .animation(.easeOut(duration: 0.18), value: isShowingPauseMenu)
            .animation(.easeOut(duration: 0.18), value: isShowingNotice)
            // Sideways the clock would lie over the game; upright it sits on
            // the console's frame. Opened, the image starts at the top edge.
            .statusBarHidden(proxy.size.width > proxy.size.height || posture.variant.isOpen)
            .fgOnChange(of: surfaceYieldsAllTouches, initial: true) { _, yields in
                lifecycle.gameSurface.setYieldsAllTouches(yields)
            }
            .fgOnChange(of: isHostMenuOverGame) { _, isOver in
                // The software keyboard would cover the menu. A keyboard the
                // game asked for comes back through keyboard reconciliation
                // once the menu closes.
                guard isOver, isKeyboardVisible || keyboardRequested else { return }
                keyboardRequested = false
                try? requestKeyboardFromFGplay(false)
            }
            .fgOnChange(of: isShowingPauseMenu) { _, _ in
                // A confirmation belongs to the pause it was shown in.
                if screenshotTask == nil { screenshotStatus = .idle }
            }
            .coordinateSpace(name: "performanceHUDCanvas")
            .frame(width: proxy.size.width, height: proxy.size.height)
            // Not clipped: touch controls may sit in the notch and home
            // indicator strips beside the container. The game image clips
            // itself (gameViewport).
            .fgOnChange(of: nativeReservedInsets(arrangement, variant: posture.variant), initial: true) { _, insets in
                lifecycle.gameSurface.setReservedInsets(insets)
            }
            // In landscape only the home indicator sits above or below the
            // image; the control layout lets the image use that strip, and
            // the renderer keeping clear of it left a black band.
            .fgOnChange(of: proxy.size.width > proxy.size.height, initial: true) { _, ignores in
                lifecycle.gameSurface.setIgnoresVerticalSafeArea(ignores)
            }
            // Folding the phone changes the posture and not always the size.
            .fgOnChange(of: posture, initial: true) { previous, posture in
                if previous != posture {
                    lastScreenChange = Date()
                    prepareForSurfaceGeometryChange()
                }
                let variant = posture.variant
                orientationMonitor.refresh()
                displayClock.follow(lifecycle.gameSurface.screen)
                layoutStore.switchVariant(to: variant)
                presentationStore.switchVariant(to: variant)
                refreshPerformanceMonitoring()
            }
        }
    }

    private var playerObservationContent: some View {
        playerGeometryContent
        .background(Color.black)
        .toolbar(.hidden, for: .navigationBar)
        .persistentSystemOverlays(.hidden)
        .interactiveDismissDisabled(true)
        .fgOnChange(of: hapticsEnabled, initial: true) { _, enabled in
            lifecycle.inputRouter.hapticsEnabled = enabled
        }
        .fgOnChange(of: isPlayClockRunning, initial: true) { _, running in
            playClock.setRunning(running)
        }
        .fgOnChange(of: isGameHeld, initial: true) { _, isHeld in
            if !isHeld {
                // A new screen that came meanwhile is still owed to the game.
                lifecycle.gameSurface.retrySurfaceMetricsAfterLifecycleBoundary()
            }
            if isHeld {
                owesFrame = true
            } else if drawnScreen?.shape == screenShape {
                owesFrame = false
            } else {
                // Until the game draws for the new screen, which it always
                // says; a second at most.
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    if !isGameHeld { owesFrame = false }
                }
            }
        }
        .fgOnChange(of: runtime.gameRect) { _, _ in
            drawnScreen = currentScreen
            owesFrame = isGameHeld
        }
        .task(id: screenShape) { await followFrames() }
        .task(id: isGameExpectedToDraw) {
            gameWait = nil
            guard isGameExpectedToDraw else { return }
            let bridge = NativeEngineBridge.shared
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                // Before its first frame the game has no "last frame" yet.
                let still = runtime.phase == .launching
                    ? IOSGameWait.networkDelay : bridge.secondsSinceLastFrame
                gameWait = .current(secondsSinceLastFrame: still,
                                    isWaitingForNetwork: bridge.isWaitingForNetwork)
            }
        }
        .fgOnChange(of: isGameplayPresentationActive) { _, isPresented in
            controllerManager.setGameplayPaused(isPresented)
            if isPresented {
                fastForward.releaseHeldInput()
                lifecycle.inputRouter.releaseLatchedKeys()
                updateDirectPointerAdmission(forceDisabled: true)
                // A title that is still loading must be allowed to publish its
                // first real frame. Otherwise opening Settings early pauses
                // RGSS forever in `.launching`.
                if runtime.phase == .rendering {
                    presentGameplaySettingsIfRuntimeReady()
                } else {
                    scheduleGameplaySettingsPauseReconciliation()
                }
            } else {
                cancelGameplaySettingsPauseReconciliation()
                lifecycle.dismissGameplaySettings()
                lifecycle.gameSurface
                    .retrySurfaceMetricsAfterLifecycleBoundary()
                refreshGameSurfaceAfterTransition()
                updateDirectPointerAdmission()
            }
            refreshPerformanceMonitoring()
        }
        .fgOnChange(of: hudSettingsStore.settings) { _, settings in
            try? NativeEngineBridge.shared.setShowViewportBounds(
                settings.showsViewportBounds
            )
            refreshPerformanceMonitoring()
        }
        .fgOnChange(of: presentationStore.preferences) { _, _ in
            refreshPerformanceMonitoring()
        }
        .fgOnChange(of: directTouchStore.preferences) { _, _ in
            updateDirectPointerAdmission()
            scheduleDirectPointerAdmissionReconciliation()
        }
        .fgOnChange(of: isFastForwardRunnable) { _, _ in
            fastForward.reconcile()
        }
        .fgOnChange(of: fastForwardSpeed, initial: true) { _, speed in
            fastForward.speed = speed
        }
        .fgOnChange(of: lifecycle.isRuntimeSuspended) { _, isSuspended in
            if isSuspended {
                fastForward.releaseHeldInput()
            } else {
                keyboardResumeGeneration &+= 1
                lifecycle.gameSurface
                    .retrySurfaceMetricsAfterLifecycleBoundary()
            }
            updateDirectPointerAdmission()
        }
        .fgOnChange(of: runtime.phase) { oldPhase, newPhase in
            if oldPhase != .rendering, newPhase == .rendering {
                // The room kept for the controls travels with the surface
                // metrics; make sure the renderer has them once it draws.
                lifecycle.gameSurface.retrySurfaceMetricsAfterLifecycleBoundary()
                if isGameplayPresentationActive {
                    presentGameplaySettingsIfRuntimeReady()
                }
                reassertOrientationAfterNativeWindowHandoff()
                onSuccessfulLaunch()
            }
            if newPhase != .rendering {
                if runtime.isTerminationPending ||
                    lifecycle.isEngineTeardownInProgress {
                    cancelGameplaySettingsPauseReconciliation()
                }
            }
            updateDirectPointerAdmission()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                keyboardScreenFrame = frame
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { note in
            if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                keyboardScreenFrame = frame
            }
            guard isKeyboardVisible || keyboardScreenFrame.height > 0 || isKeyboardWanted else { return }
            if !isKeyboardVisible { keyboardShownAt = Date() }
            isKeyboardVisible = true
            keyboardRequested = true
            NativeEngineBridge.shared.reportKeyboardPresentation(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            let shownAt = keyboardShownAt
            let height = keyboardScreenFrame.height
            isKeyboardVisible = false
            keyboardRequested = false
            keyboardShownAt = nil
            NativeEngineBridge.shared.reportKeyboardPresentation(false)
            noteKeyboardHiddenOutsideFGplay(shownAt: shownAt, height: height)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            lastScreenChange = Date()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            keyboardApplicationIsActive = true
            keyboardResumeGeneration &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            keyboardApplicationIsActive = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            try? NativeEngineBridge.shared.notifyMemoryPressure()
        }
        .fgOnChange(of: performance.systemEnvironmentRevision) { _, _ in
            refreshPerformanceMonitoring()
        }
    }

    private var playerPresentationContent: some View {
        playerObservationContent
        .sheet(
            isPresented: $isShowingSettings,
            onDismiss: finishGameplaySettingsSheetDismissal
        ) {
            IOSGameplaySettingsView(
                game: game,
                gameSize: logicalGameSize,
                framesPerSecond: game.profile.targetFramesPerSecond,
                thermalStateDescription: runtime.thermalStateDescription,
                isLowPowerModeEnabled: runtime.isLowPowerModeEnabled,
                layoutStore: layoutStore,
                presentationStore: presentationStore,
                directTouchStore: directTouchStore,
                directTouchStatus: directTouchStatus,
                isFastForwardAvailable: isFastForwardSupported,
                fastForwardSpeed: $fastForwardSpeed,
                fastForwardButtonMode: $fastForwardButtonMode,
                orientationController: lifecycle.orientation,
                orientationPreference: $orientationPreference,
                onOrientationChange: { preference in
                    applyOrientationPreference(preference)
                },
                hudSettingsStore: hudSettingsStore,
                performanceSnapshot: performanceMonitor.snapshot,
                buildIdentity: runtime.buildIdentity,
                controllerManager: controllerManager,
                hapticsEnabled: $hapticsEnabled,
                hidesTouchControlsWithController: $hidesTouchControlsWithController,
                onEditLayout: { beginEditingControls() },
                onCreateBackup: {
                    Task { await runtime.createManualBackup() }
                },
                onOpenSystemSettings: {
                    controllerManager.openSystemSettingsForControllerPairing {
                        lifecycle.prepareForExternalSystemSettings()
                    }
                }
            )
            .presentationDetents([.large])
            .fgSheetOnPages()
            .fgPresentationBackground(Color(uiColor: .systemGroupedBackground))
        }
        .task { await startRuntimeTask() }
        .task(id: presentationStore.effectiveDisplayMode) {
            // An engine without it keeps fitting the image as before.
            try? NativeEngineBridge.shared.setScreenFit(presentationStore.effectiveDisplayMode.screenFit)
        }
        .task {
            // Read which buttons the game uses (cached after the first time).
            if let plan = await IOSControlPlanProvider.plan(for: game, cached: layoutStore.controlPlan) {
                withAnimation(.easeInOut(duration: 0.25)) { layoutStore.applyAnalyzedPlan(plan) }
            }
        }
        .task(id: keyboardReconciliationRequest) {
            let request = keyboardReconciliationRequest
            let generation = request.generation
            guard generation > 0, request.canPresent else { return }
            let attempt = KeyboardAttempt(generation: generation, resume: keyboardResumeGeneration)
            // SDL's window handoff and rotation can each finish a keyboard hide
            // after a successful show. Reconcile actual UIKit visibility with a
            // bounded budget per text request/resume. Manual dismissal always
            // wins, including while an automatic retry is waiting.
            let retryDelays = [450, 900, 1_800, 3_600]
            if lastAutomaticKeyboardAttempt != attempt {
                lastAutomaticKeyboardAttempt = attempt
                automaticKeyboardAttemptCount = 0
            }
            while automaticKeyboardAttemptCount < retryDelays.count {
                let delay = retryDelays[automaticKeyboardAttemptCount]
                do { try await Task.sleep(for: .milliseconds(delay)) }
                catch { return }
                guard !Task.isCancelled, !isClosing,
                      UIApplication.shared.applicationState == .active,
                      runtime.phase == .rendering, runtime.isTextInputRequested,
                      generation == runtime.textInputRequestGeneration,
                      manuallyHiddenTextInputGeneration != generation,
                      !isShowingSettings, !lifecycle.isRuntimeSuspended,
                      !NativeEngineBridge.shared.isKeyboardPresented else { return }
                guard lastAutomaticKeyboardAttempt == attempt,
                      automaticKeyboardAttemptCount < retryDelays.count else { return }
                automaticKeyboardAttemptCount += 1
                try? requestKeyboardFromFGplay(true)
            }
        }
        .fgOnChange(of: lifecycle.applicationState) { _, state in
            // The lifecycle controller hears the scene delegate; this view's
            // own scenePhase does not reliably report the background.
            if state != .active {
                cancelGameplaySettingsPauseReconciliation()
                fastForward.releaseHeldInput()
                updateDirectPointerAdmission(forceDisabled: true)
            } else {
                keyboardResumeGeneration &+= 1
                updateDirectPointerAdmission()
                if isGameplayPresentationActive {
                    if !presentGameplaySettingsIfRuntimeReady() {
                        scheduleGameplaySettingsPauseReconciliation()
                    }
                }
            }
        }
        .fgOnChange(of: lifecycle.applicationState) { _, state in
            guard state == .background else { return }
            runtime.createAutomaticBackupBeforeSuspension()
        }
        .fgOnChange(of: runtime.isTeardownComplete) { _, isComplete in
            guard isComplete else { return }
            // Natural SystemExit/exit! from a game's menu is a coordinated
            // exit too.  Dismiss the full-screen cover after native teardown
            // instead of leaving a dead surface above the library.
            if !hasRequestedExit {
                hasRequestedExit = true
                isClosing = true
            }
            completeCoordinatedExit()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: UIApplication.userDidTakeScreenshotNotification
            )
        ) { _ in
            lifecycle.handleSystemScreenshot()
        }
        .onDisappear {
            IOSGameplayScreenWake.setGameOnScreen(false)
            displayClock.stop()
            fastForward.canRun = { false }
            fastForward.onUnavailable = nil
            fastForward.shutDown()
            directPointerAdmissionTask?.cancel()
            directPointerAdmissionTask = nil
            cancelGameplaySettingsPauseReconciliation()
            lifecycle.gameSurface.surfaceGeometryWillChange = nil
            lifecycle.gameSurface.setDirectPointerEnabled(false)
            lifecycle.gameSurface.directPointerReadinessDidChange = nil
            lifecycle.gameSurface.directPointerGeometryFailureDidChange = nil
            directPointerChannelIsReady = false
            directPointerGeometryFailure = nil
            performanceMonitor.stop()
            controllerManager.stop()
            controllerManager.detach()
            controllerManager.onSettingsChord = nil
            controllerManager.onHostActionChanged = nil
            guard !didCompleteCoordinatedExit else { return }
            hasRequestedExit = true
            lifecycle.beginEngineTeardown()
            lifecycle.gameSurface.freezeForEngineTeardown()
            Task {
                if await runtime.stopAndAwaitTeardown() {
                    lifecycle.gameSurface.completeEngineTeardown(
                        requiresAppRelaunch: runtime.requiresAppRelaunch
                    )
                    lifecycle.completeEngineTeardown(
                        requiresAppRelaunch: runtime.requiresAppRelaunch
                    )
                }
            }
        }
    }

    /// Every keyboard show or hide FGplay itself asks for goes through here,
    /// so the hide it causes is not taken for the player's.
    @MainActor
    private func requestKeyboardFromFGplay(_ visible: Bool) throws {
        lastKeyboardRequestByFGplay = Date()
        try NativeEngineBridge.shared.requestKeyboardVisibility(visible)
    }

    /// The player put the keyboard away: it stays hidden until the game asks
    /// for text again or the keyboard button is tapped.
    private func hideKeyboardForPlayer() {
        keyboardRequested = false
        keyboardOpenedByPlayer = false
        manuallyHiddenTextInputGeneration = runtime.textInputRequestGeneration
        try? requestKeyboardFromFGplay(false)
    }

    /// A keyboard that went away without FGplay asking — the iPad's hide key,
    /// for example — was dismissed by the player. Hides that follow a
    /// rotation, a fold, a window handoff or a request of our own, and a
    /// keyboard shown for less than a second, are left to keyboard
    /// reconciliation.
    private func noteKeyboardHiddenOutsideFGplay(shownAt: Date?, height: CGFloat) {
        let now = Date()
        guard let shownAt, now.timeIntervalSince(shownAt) >= 1.0,
              now.timeIntervalSince(lastKeyboardRequestByFGplay) >= 0.8,
              now.timeIntervalSince(lastScreenChange) >= 1.5,
              height >= 150,
              UIApplication.shared.applicationState == .active,
              runtime.phase == .rendering, !isClosing, !isHostMenuOverGame,
              NativeEngineBridge.shared.isTextInputActive || keyboardOpenedByPlayer,
              // A hardware keyboard hides the software one while typing goes
              // on through it: not a dismissal.
              GCKeyboard.coalesced == nil
        else { return }
        hideKeyboardForPlayer()
    }

    /// The player or the game has asked for a keyboard. Once one has been put
    /// away, iOS announces another without any height every time the phone
    /// turns; with a hardware keyboard that is what a real one looks like.
    private var isKeyboardWanted: Bool {
        keyboardRequested || runtime.isTextInputRequested &&
            manuallyHiddenTextInputGeneration != runtime.textInputRequestGeneration
    }

    /// How far the software keyboard reaches into this view, in points.
    private func keyboardOverlap(in proxy: GeometryProxy) -> CGFloat {
        guard isKeyboardVisible, keyboardScreenFrame.height > 0 else { return 0 }
        return max(0, proxy.frame(in: .global).maxY - keyboardScreenFrame.minY)
    }

    private struct KeyboardReconciliationRequest: Hashable {
        let generation: UInt64
        let resume: UInt64
        let canPresent: Bool
    }

    private struct KeyboardAttempt: Equatable {
        let generation: UInt64
        let resume: UInt64
    }

    private var keyboardReconciliationRequest: KeyboardReconciliationRequest {
        .init(
            generation: runtime.textInputRequestGeneration,
            resume: keyboardResumeGeneration,
            canPresent: runtime.isTextInputRequested && runtime.phase == .rendering &&
                keyboardApplicationIsActive && !isClosing && !isShowingSettings &&
                !isShowingPauseMenu &&
                !isEditingControls && !isTransitioningToControlEditor &&
                !lifecycle.isRuntimeSuspended && !isKeyboardVisible
        )
    }

    private var isShowingNotice: Bool {
        runtime.problem != nil || runtime.internetRequestDestination != nil || runtime.information != nil
    }

    /// The game draws nothing until something else happens: the menu closes, a
    /// notice is answered or what it waits for arrives.
    private var isGameHeld: Bool {
        lifecycle.isRuntimeSuspended || isShowingNotice || gameWait != nil
    }

    /// The game should be putting frames on screen: nothing of ours holds it.
    private var isGameExpectedToDraw: Bool {
        isPlayClockRunning ||
            (runtime.phase == .launching && lifecycle.applicationState == .active && !isClosing)
    }

    /// The notices the engine waits for. One at a time, the most urgent first.
    @ViewBuilder
    private var gameNoticeOverlay: some View {
        if let problem = runtime.problem {
            IOSGameNoticePanel(
                title: problem.title, message: problem.message,
                note: runtime.isSavedGameIntact
                    ? "Tu partida guardada está a salvo." : nil,
                technicalDetail: problem.technicalDetail,
                identifier: "ios-game-problem"
            ) {
                if problem.gameHasStopped {
                    Button("Reintentar") { leaveStoppedGame(retrying: true) }
                        .buttonStyle(FGButtonStyle(kind: .primary))
                        .accessibilityIdentifier("ios-game-problem-retry")
                    Button("Volver a la biblioteca") { leaveStoppedGame(retrying: false) }
                        .buttonStyle(FGButtonStyle(kind: .secondary))
                        .accessibilityIdentifier("ios-game-problem-library")
                } else if problem.gameMayContinue {
                    Button("Continuar") { runtime.dismissError() }
                        .buttonStyle(FGButtonStyle(kind: .primary))
                        .accessibilityIdentifier("ios-game-problem-continue")
                    Button("Volver a la biblioteca") { leaveStoppedGame(retrying: false) }
                        .buttonStyle(FGButtonStyle(kind: .secondary))
                        .accessibilityIdentifier("ios-game-problem-library")
                } else {
                    Button("Aceptar") { runtime.dismissError() }
                        .buttonStyle(FGButtonStyle(kind: .primary))
                        .accessibilityIdentifier("ios-game-problem-accept")
                }
            }
            .transition(.opacity)
        } else if let destination = runtime.internetRequestDestination {
            IOSGameNoticePanel(
                title: "¿Conectar a internet?",
                message: "«\(game.title)» quiere conectarse a \(destination) para usar sus funciones online. FGplay recordará tu respuesta para este juego; puedes cambiarla en sus ajustes, en «Internet».",
                identifier: "ios-game-internet"
            ) {
                Button("Permitir") { runtime.answerInternetRequest(allowed: true) }
                    .buttonStyle(FGButtonStyle(kind: .primary))
                    .accessibilityIdentifier("ios-game-internet-allow")
                Button("No permitir") { runtime.answerInternetRequest(allowed: false) }
                    .buttonStyle(FGButtonStyle(kind: .secondary))
                    .accessibilityIdentifier("ios-game-internet-deny")
            }
            .transition(.opacity)
        } else if let information = runtime.information {
            IOSGameNoticePanel(title: information.title, message: information.message,
                               identifier: "ios-game-information") {
                Button("Continuar") { runtime.dismissInformation() }
                    .buttonStyle(FGButtonStyle(kind: .primary))
                    .accessibilityIdentifier("ios-game-information-continue")
            }
            .transition(.opacity)
        }
    }

    /// The engine waits for the notice to be read before it closes the game.
    private func leaveStoppedGame(retrying: Bool) {
        relaunchAfterExit = retrying
        runtime.dismissError()
        runtime.dismissRetryAdvice()
        beginCoordinatedExit()
    }

    private var playerAlertContent: some View {
        playerPresentationContent
        .alert("No se ha podido guardar la posición del HUD", isPresented: Binding(
            get: { hudPersistenceError != nil },
            set: { if !$0 { hudPersistenceError = nil } }
        )) {
            Button("Aceptar", role: .cancel) { hudPersistenceError = nil }
        } message: {
            Text(hudPersistenceError ?? "")
        }
        .alert("Avance rápido", isPresented: Binding(
            get: { fastForwardMessage != nil },
            set: { if !$0 { fastForwardMessage = nil } }
        )) {
            Button("Aceptar", role: .cancel) { fastForwardMessage = nil }
        } message: {
            Text(fastForwardMessage ?? "")
        }
    }

    /// Space the native renderer keeps clear for the controls. It fits the
    /// game itself on iPad, in portrait and opened; on a landscape iPhone the surface
    /// is already sized by `gameViewport`, so nothing more is reserved there.
    private func nativeReservedInsets(_ arrangement: IOSControlArrangement, variant: IOSControlLayoutVariant) -> UIEdgeInsets {
        guard variant.fitsInRenderer else { return .zero }
        let reserved = arrangement.reservedInsets
        return UIEdgeInsets(top: reserved.top, left: reserved.leading, bottom: reserved.bottom,
                            right: reserved.trailing)
    }

    /// In landscape the image may use the strips above and below the
    /// player's safe container (only the home indicator is there), as the
    /// control layout assumes; in portrait it stays inside.
    private func surfaceVerticalBleed(_ proxy: GeometryProxy) -> (top: CGFloat, bottom: CGFloat) {
        guard proxy.size.width > proxy.size.height else { return (0, 0) }
        let outer = IOSControlArrangementContext.screenInsets(of: proxy)
        return (outer.top, outer.bottom)
    }

    /// See `IOSGameSurfacePlacement.verticalShift`.
    private func surfaceVerticalShift(_ arrangement: IOSControlArrangement, in proxy: GeometryProxy) -> CGFloat {
        let bleed = surfaceVerticalBleed(proxy)
        return IOSGameSurfacePlacement.verticalShift(
            picture: arrangement.gameFrame,
            surface: CGRect(x: 0, y: -bleed.top, width: proxy.size.width, height: proxy.size.height + bleed.top + bleed.bottom),
            displayScale: displayScale)
    }

    @ViewBuilder
    private func gameViewport(
        in container: CGSize,
        reserved: EdgeInsets,
        safeArea: EdgeInsets,
        verticalBleed: (top: CGFloat, bottom: CGFloat) = (0, 0),
        verticalShift: CGFloat = 0,
        held: IOSHeldPicture? = nil
    ) -> some View {
        let logicalSize = logicalGameSize
        // The surface reaches into the strips above and below (see
        // surfaceVerticalBleed); the renderer then ignores that safe area.
        let bleedHeight = verticalBleed.top + verticalBleed.bottom
        let fullContainer = CGSize(width: container.width, height: container.height + bleedHeight)
        // On a landscape iPhone the surface is sized here: the controls'
        // gutters (safe area included) are kept clear on both sides.
        let clearWidth = reserved.leading + reserved.trailing > 0
            ? container.width - (reserved.leading + safeArea.leading) - (reserved.trailing + safeArea.trailing)
            : container.width
        let geometry = IOSGameViewportGeometry.calculate(
            container: CGSize(width: max(1, clearWidth), height: fullContainer.height),
            logicalGameSize: logicalSize,
            mode: presentationStore.effectiveDisplayMode,
            verticalFraming: presentationStore.preferences.verticalFraming
        )
        // Gutters of different widths (the camera side keeps clear of its
        // whole strip) move the image away from the wider one.
        let horizontalShift = reserved.leading + reserved.trailing > 0
            ? ((reserved.leading + safeArea.leading) - (reserved.trailing + safeArea.trailing)) / 2
            : 0
        let placement = IOSGameSurfacePlacement.calculate(
            container: fullContainer,
            viewport: geometry,
            variant: presentationStore.variant,
            horizontalShift: horizontalShift,
            verticalShift: verticalShift
        )
        Color.clear
            .overlay {
                IOSGameSurface(handle: lifecycle.gameSurface, heldPicture: held)
                    .frame(width: placement.size.width, height: placement.size.height)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        gameSurfaceWindowFrame = $0
                    }
                    .offset(x: placement.offset.width, y: placement.offset.height)
            }
            .frame(width: fullContainer.width, height: fullContainer.height)
            .clipped()
            // Inside the offset, so the frame is where the image shows.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                gameViewportWindowFrame = $0
            }
            .offset(y: (verticalBleed.bottom - verticalBleed.top) / 2)
            // The strips it reaches into must not make the player's layers
            // taller: the controls and the console measure the same screen.
            .frame(width: container.width, height: container.height)
    }

    /// Off while the game is not drawing and while the controls are edited.
    private var isMagnifierShown: Bool {
        isMagnifierOn && runtime.phase == .rendering && !isClosing &&
            !runtime.isStopping && !isEditingControls && !isTransitioningToControlEditor
    }

    /// The game image in window points (the engine reports it in points of
    /// the game view).
    private var magnifierImageFrame: CGRect? {
        guard let rect = runtime.gameRect, rect.width > 0, rect.height > 0,
              gameSurfaceWindowFrame.width > 0, gameSurfaceWindowFrame.height > 0
        else { return nil }
        return CGRect(x: gameSurfaceWindowFrame.minX + CGFloat(rect.x),
                      y: gameSurfaceWindowFrame.minY + CGFloat(rect.y),
                      width: CGFloat(rect.width), height: CGFloat(rect.height))
    }

    /// Set while the game waits on a screen it has not drawn for: the phone
    /// was folded or turned with the menu or a notice open.
    private func heldPicture(expected: CGRect) -> IOSHeldPicture? {
        guard owesFrame, let drawnScreen, drawnScreen.shape != screenShape,
              runtime.phase == .rendering, let drawn = magnifierImageFrame else { return nil }
        let surface = gameSurfaceWindowFrame
        // On a phone held sideways the view itself has the picture's size.
        let wanted = presentationStore.variant.fitsInRenderer ? expected : surface
        return IOSHeldPicture(drawn: drawn.offsetBy(dx: -surface.minX, dy: -surface.minY),
                              wanted: wanted.offsetBy(dx: -surface.minX, dy: -surface.minY),
                              surface: drawnScreen.surface)
    }

    /// The screen a frame was drawn for.
    private struct DrawnScreen: Equatable {
        var shape: FGScreenShape
        var surface: CGSize
    }

    /// With the surface the renderer was told about: while the phone opens,
    /// the one measured here goes through sizes it never draws for.
    private var currentScreen: DrawnScreen {
        let told = lifecycle.gameSurface.latestSurfaceMetrics
        return DrawnScreen(shape: screenShape, surface: told.map {
            CGSize(width: $0.widthPoints, height: $0.heightPoints)
        } ?? gameSurfaceWindowFrame.size)
    }

    /// After folding or turning the phone. A game busy with something long
    /// draws nothing for a while: its last frame is held meanwhile, without
    /// waiting for the notice that says so.
    private func followFrames() async {
        let bridge = NativeEngineBridge.shared
        let pause = 0.5
        var wasStill = false
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
            guard runtime.phase == .rendering else { continue }
            if isGameHeld || bridge.secondsSinceLastFrame >= pause {
                owesFrame = true
                wasStill = true
            } else if wasStill {
                // It draws again: the new size is offered at once.
                wasStill = false
                lifecycle.gameSurface.retrySurfaceMetricsAfterLifecycleBoundary()
                try? await Task.sleep(for: .seconds(pause))
            } else {
                break
            }
        }
        guard !Task.isCancelled else { return }
        // Frames flow. The picture may have the same place on both screens,
        // and then the game had nothing to say.
        drawnScreen = currentScreen
        owesFrame = false
    }

    private func applyMagnifier(_ request: IOSMagnifierEngineRequest?) {
        try? NativeEngineBridge.shared.setMagnifier(
            request?.rect,
            pan: request?.pan ?? IOSMagnifierGeometry.defaultPan,
            zoomMillis: Int32((request?.zoom ?? .x2).rawValue)
        )
    }

    @MainActor
    private func startRuntimeTask() async {
        IOSGameplayScreenWake.setGameOnScreen(true)
        displayClock.start(screen: UIScreen.main)
        fastForward.canRun = { isFastForwardRunnable }
        fastForward.onUnavailable = { message in
            fastForwardMessage = message
        }
        lifecycle.gameSurface.directPointerReadinessDidChange = {
            isReady in
            directPointerChannelIsReady = isReady
        }
        directPointerChannelIsReady =
            lifecycle.gameSurface.isDirectPointerReady
        lifecycle.gameSurface.directPointerGeometryFailureDidChange = {
            failure in
            directPointerGeometryFailure = failure
        }
        directPointerGeometryFailure =
            lifecycle.gameSurface.directPointerGeometryFailure
        lifecycle.gameSurface.surfaceGeometryWillChange = {
            prepareForSurfaceGeometryChange()
        }
        if isLibraryTransitionAutomationStub {
            // The iPad UI suite validates cover mounting, library unmounting
            // and state restoration independently from the bridge fixtures.
            return
        }
        runtime.installNativePauseStateHandlers(
            onPaused: { lifecycle.nativeEngineDidPause() },
            onResumed: { lifecycle.nativeEngineDidResume() },
            onAudioRecoveryFailed: {
                lifecycle.nativeAudioRecoveryFailed($0)
            },
            onNativeSessionReset: {
                lifecycle.nativeSessionDidReset()
            }
        )
        controllerManager.attach(to: lifecycle.inputRouter)
        controllerManager.onSettingsChord = {
            guard !isClosing, !runtime.isTerminationPending,
                  !isGameplayPresentationActive else { return }
            isShowingPauseMenu = true
        }
        controllerManager.onHostActionChanged = { action, phase in
            handleHostControl(action, phase: phase)
        }
        lifecycle.beginGameplay(gameID: game.id)
        orientationPreference = lifecycle.orientation.gameplayPreference
        updateDirectPointerAdmission(forceDisabled: true)
        if isGameplayPresentationActive {
            scheduleGameplaySettingsPauseReconciliation()
        }
        await runtime.start(beforeEngine: {
            // The scene of the cartridge would freeze halfway.
            if isShowingLaunch { await launchGate.wait(atMost: 2.5) }
        }) {
            // A game can terminate itself from its own menu without first
            // touching the host's Salir button. Enter the same lifecycle
            // boundary before SDL asks us to detach its view.
            lifecycle.beginEngineTeardown()
            lifecycle.gameSurface.freezeForEngineTeardown()
            lifecycle.gameSurface.detachForNativeDestruction()
        }
        if runtime.phase == .rendering {
            // Cover the case where the first rendering publication was
            // coalesced while SDL temporarily owned the process main thread.
            if isGameplayPresentationActive {
                presentGameplaySettingsIfRuntimeReady()
            }
            reassertOrientationAfterNativeWindowHandoff()
        }
        try? NativeEngineBridge.shared.setShowViewportBounds(
            hudSettingsStore.settings.showsViewportBounds
        )
        updateDirectPointerAdmission()
        scheduleDirectPointerAdmissionReconciliation()
        fastForward.reconcile()
        refreshPerformanceMonitoring()
#if DEBUG
        await runAutomationIfRequested()
#endif
    }

#if DEBUG
    @MainActor
    private func runAutomationIfRequested() async {
        let environment = ProcessInfo.processInfo.environment
        let isCertifiedGameAutomation =
            environment["RPGMR_IOS_AUTOMATION_CERTIFIED_PROFILE"] ==
            game.profile.identifier

        if game.isAutomationFixture,
           environment["RPGMR_IOS_AUTOMATION_AFRICANVS_LANGUAGE"] == "1" {
            await waitForRendering()
            // Africanvs opens its language command window while Scripts.rxdata
            // is still loading. Exercise DOWN without confirming or skipping it.
            try? await Task.sleep(for: .seconds(4))
            print("RPGMR_AFRICANVS_LANGUAGE_READY")
            try? await Task.sleep(for: .seconds(2))
            lifecycle.inputRouter.setPressed(true, control: .down)
            try? await Task.sleep(for: .milliseconds(350))
            lifecycle.inputRouter.setPressed(false, control: .down)
            print("RPGMR_AFRICANVS_LANGUAGE_DOWN_SENT")
        }

        // Simulator check of the camera side (no hardware rotation there):
        // turns the interface to the other landscape side mid-game.
        if game.isAutomationFixture,
           let rawDelay = environment["RPGMR_IOS_AUTOMATION_FLIP_LANDSCAPE_AFTER"],
           let delay = Double(rawDelay),
           let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            try? await Task.sleep(for: .seconds(delay))
            let other: UIInterfaceOrientationMask =
                orientationMonitor.orientation == .landscapeRight ? .landscapeLeft : .landscapeRight
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: other)) { error in
                print("RPGMR_AUTOMATION_FLIP_FAILED \(error.localizedDescription)")
            }
            print("RPGMR_AUTOMATION_FLIP_REQUESTED")
        }

        if (game.isAutomationFixture || isCertifiedGameAutomation),
           environment["RPGMR_IOS_AUTOMATION_INPUT"] == "1" {
            await waitForRendering()
            try? await Task.sleep(for: .seconds(1))
            print("RPGMR_AUTOMATION_INPUT_BEGIN")
            // The first confirm skips an animated intro in some XP games; the
            // second exercises the fully loaded title screen.
            for attempt in 1...2 {
                lifecycle.inputRouter.setPressed(true, control: .actionA)
                try? await Task.sleep(for: .milliseconds(180))
                lifecycle.inputRouter.setPressed(false, control: .actionA)
                print("RPGMR_AUTOMATION_CONFIRM attempt=\(attempt)")
                try? await Task.sleep(for: .seconds(3))
            }
            lifecycle.inputRouter.setPressed(true, control: .down)
            try? await Task.sleep(for: .milliseconds(180))
            lifecycle.inputRouter.setPressed(false, control: .down)
            print("RPGMR_AUTOMATION_DIRECTION control=down")
            print("RPGMR_AUTOMATION_INPUT_END")
        }

        if game.isAutomationFixture || isCertifiedGameAutomation,
           let sequence = environment["RPGMR_IOS_AUTOMATION_SEQUENCE"], !sequence.isEmpty {
            await waitForRendering()
            await runAutomationSequence(sequence)
        }

        if game.isAutomationFixture,
           let rawScale = environment["RPGMR_IOS_AUTOMATION_PAUSE_SCREENSHOT"],
           let scale = Int(rawScale).flatMap(IOSScreenshotScale.init(rawValue:)) {
            // Same path as tapping Salir and then Captura in the pause menu.
            await waitForRendering()
            try? await Task.sleep(for: .seconds(2))
            requestPauseMenu()
            try? await Task.sleep(for: .seconds(1))
            print("RPGMR_AUTOMATION_PAUSE_SCREENSHOT scale=\(scale.rawValue)")
            savePausedFrame(scale: scale)
        }

        if game.isAutomationFixture,
           environment["RPGMR_IOS_AUTOMATION_SETTINGS"] == "1" {
            try? await Task.sleep(for: .seconds(1))
            isShowingSettings = true
        }

        if (game.isAutomationFixture || isCertifiedGameAutomation),
           let rawDelay = environment["RPGMR_IOS_AUTOMATION_EXIT_AFTER_SECONDS"],
           let exitDelay = Double(rawDelay),
           exitDelay > 0 {
            await waitForRendering()
            try? await Task.sleep(for: .seconds(exitDelay))
            print("RPGMR_AUTOMATION_EXIT_BEGIN delay=\(exitDelay)")
            beginCoordinatedExit()
        }
    }

    /// Debug automation: comma-separated steps such as
    /// `wait:3,actionA,down*4,hold:right:2`. Controls are IOSVirtualControl
    /// raw values; a tap presses for 150 ms and then rests 250 ms.
    /// `fastForward` is one tap on the fast-forward button.
    @MainActor
    private func runAutomationSequence(_ sequence: String) async {
        for rawStep in sequence.split(separator: ",") {
            let step = rawStep.trimmingCharacters(in: .whitespaces)
            let parts = step.split(separator: ":").map(String.init)
            if parts.first == "wait", parts.count == 2, let seconds = Double(parts[1]) {
                try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
                continue
            }
            if parts.first == "hold", parts.count == 3,
               let control = IOSVirtualControl(rawValue: parts[1]), let seconds = Double(parts[2]) {
                lifecycle.inputRouter.setPressed(true, control: control)
                try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
                lifecycle.inputRouter.setPressed(false, control: control)
                try? await Task.sleep(for: .milliseconds(250))
                continue
            }
            if step == "fastForward" {
                fastForward.toggle()
                continue
            }
            if step == "memoryWarning" {
                NotificationCenter.default.post(
                    name: UIApplication.didReceiveMemoryWarningNotification, object: UIApplication.shared)
                continue
            }
            let repeatParts = step.split(separator: "*").map(String.init)
            guard let control = IOSVirtualControl(rawValue: repeatParts[0]) else {
                print("RPGMR_AUTOMATION_SEQUENCE_UNKNOWN step=\(step)")
                continue
            }
            let count = repeatParts.count == 2 ? max(1, Int(repeatParts[1]) ?? 1) : 1
            for _ in 0..<count {
                lifecycle.inputRouter.setPressed(true, control: control)
                try? await Task.sleep(for: .milliseconds(150))
                lifecycle.inputRouter.setPressed(false, control: control)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        print("RPGMR_AUTOMATION_SEQUENCE_END")
    }

    @MainActor
    private func waitForRendering() async {
        for _ in 0..<100 where runtime.phase != .rendering {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
#endif

    private func refreshPerformanceMonitoring() {
        var settings = hudSettingsStore.settings
        if isShowingSettings { settings.isEnabled = true }
        performanceMonitor.start(
            settings: settings,
            profile: game.profile,
            displayMode: presentationStore.effectiveDisplayMode,
            minimumRefreshInterval: performanceResolution.workload.monitorRefreshInterval
        )
    }

    private var performanceResolution: AppPerformanceResolution {
        performance.resolution(
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalSeverity: AppThermalSeverity(
                processInfoThermalState: ProcessInfo.processInfo.thermalState
            ),
            capabilityTier: currentIOSPerformanceCapabilityTier
        )
    }

    private func beginEditingControls() {
        guard !isEditingControls, !isTransitioningToControlEditor else {
            return
        }
        // Preserve one continuous settings pause while the sheet hands off to
        // the editor. Reopening the engine during this gap used to admit a
        // Metal frame just as UIKit was replacing the surface hierarchy.
        isTransitioningToControlEditor = true
        isShowingSettings = false
        Task { @MainActor in
            // Let the settings sheet complete its dismissal before replacing
            // it with the in-game editor. Overlapping both transitions can
            // leave SDL with the sheet's intermediate drawable size.
            try? await Task.sleep(for: .milliseconds(350))
            isEditingControls = true
            isTransitioningToControlEditor = false
            refreshGameSurfaceAfterTransition()
        }
    }

    /// Play time counts only while the game is on screen and running. The
    /// lifecycle controller tracks UIKit's state; SwiftUI's scenePhase is not
    /// delivered reliably to this UIKit-hosted player.
    private var isPlayClockRunning: Bool {
        runtime.phase == .rendering &&
            lifecycle.applicationState == .active &&
            !isGameplayPresentationActive &&
            !lifecycle.isRuntimeSuspended &&
            !isClosing
    }

    /// "Salir" pauses into the menu while the game runs; a game that has
    /// already stopped (or never started) closes straight away.
    private func requestPauseMenu() {
        guard !isClosing, !didCompleteCoordinatedExit else { return }
        if runtime.phase != .rendering || runtime.isTerminationPending {
            beginCoordinatedExit()
            return
        }
        isShowingPauseMenu = true
    }

    private func beginCoordinatedExit() {
        guard !didCompleteCoordinatedExit, !isClosing else { return }
        if isLibraryTransitionAutomationStub {
            didCompleteCoordinatedExit = true
            onDismissPlayer()
            return
        }
        hasRequestedExit = true
        isClosing = true
        cancelGameplaySettingsPauseReconciliation()
        fastForward.stop()
        lifecycle.gameSurface.setDirectPointerEnabled(false)

        // All three operations are MainActor-isolated and finish before the
        // asynchronous native stop request is sent.
        lifecycle.beginEngineTeardown()
        lifecycle.gameSurface.freezeForEngineTeardown()

        Task { @MainActor in
            let completed = await runtime.stopAndAwaitTeardown()
            guard completed else {
                // A recoverable bridge error keeps the surface frozen and
                // attached. Re-enable only the idempotent safe retry.
                isClosing = false
                return
            }
            completeCoordinatedExit()
        }
    }

    private func completeCoordinatedExit() {
        guard runtime.isTeardownComplete, !didCompleteCoordinatedExit else { return }
        didCompleteCoordinatedExit = true
        lifecycle.gameSurface.completeEngineTeardown(
            requiresAppRelaunch: runtime.requiresAppRelaunch
        )
        lifecycle.completeEngineTeardown(
            requiresAppRelaunch: runtime.requiresAppRelaunch
        )
        let playedSeconds = playClock.finish()
        if !game.isAutomationFixture {
            GamePlayStatsStore.shared.recordSession(gameID: game.id, seconds: playedSeconds)
        }
#if DEBUG
        print("RPGMR_COORDINATED_EXIT_COMPLETED")
#endif
        let shouldRelaunch = relaunchAfterExit && !runtime.requiresAppRelaunch
        onDismissPlayer()
        if shouldRelaunch { onRequestRelaunch() }
    }

    private func finishEditingControls() {
        isEditingControls = false
        isTransitioningToControlEditor = false
        Task { @MainActor in
            // Commit the in-tree editor removal before invalidating the root
            // controller's orientation mask and refreshing SDL's drawable.
            await Task.yield()
            applyDeferredOrientationAfterPresentation()
        }
    }

    /// Host UI covering the whole game takes every touch from SDL's view.
    private var surfaceYieldsAllTouches: Bool {
        isShowingPauseMenu || isEditingControls || isShowingNotice || runtime.phase != .rendering ||
            (isShowingLaunch && showsNothingButLaunch)
    }

    /// Whatever FGplay has to tell or ask goes before the cartridge's scene.
    private var showsNothingButLaunch: Bool {
        guard !isEditingControls, !isTransitioningToControlEditor, !isClosing, !runtime.isStopping,
              !isShowingNotice else { return false }
        switch runtime.phase {
        case .idle, .launching, .rendering: return true
        case .stopping, .terminated, .failed: return false
        }
    }

    private var isHostMenuOverGame: Bool {
        isShowingPauseMenu || isShowingSettings || isEditingControls
    }

    private var isGameplayPresentationActive: Bool {
        isShowingPauseMenu ||
            isShowingSettings ||
            isEditingControls ||
            isTransitioningToControlEditor
    }

    @discardableResult
    private func presentGameplaySettingsIfRuntimeReady() -> Bool {
        guard isGameplayPresentationActive,
              runtime.phase == .rendering,
              lifecycle.applicationState == .active,
              lifecycle.isGameplayActive,
              !lifecycle.isEngineTeardownInProgress,
              !isClosing,
              !runtime.isTerminationPending
        else {
            return false
        }
        cancelGameplaySettingsPauseReconciliation()
        armPausedFrameCaptureIfNeeded()
        lifecycle.presentGameplaySettings()
        return true
    }

    /// "Captura" needs the frame the pause menu covers. Arm the engine only
    /// while the game is still presenting, immediately before this pause
    /// closes the presentation gate: RGSS reads the frame back inside that
    /// close's drain, so nothing touches the GPU once the game is paused.
    private func armPausedFrameCaptureIfNeeded() {
        guard isShowingPauseMenu,
              lifecycle.applicationState == .active,
              !lifecycle.isRuntimeSuspended
        else { return }
        try? NativeEngineBridge.shared.requestPausedFrameCapture()
    }

    /// Copies the paused frame, enlarges/encodes it off the main actor and
    /// adds it to Photos. The game stays paused throughout.
    private func savePausedFrame(scale: IOSScreenshotScale) {
        guard screenshotTask == nil else { return }
        screenshotStatusGeneration &+= 1
        screenshotStatus = .saving
        let fileName = IOSGameScreenshot.fileName(gameTitle: game.title)
        screenshotTask = Task { @MainActor in
            defer { screenshotTask = nil }
            do {
                let frame = try await IOSGameScreenshot.waitForPausedFrame()
                let image = try await Task.detached(priority: .userInitiated) {
                    try IOSGameScreenshot.png(from: frame, scale: scale)
                }.value
                try await IOSGameScreenshot.saveToPhotos(
                    image.data,
                    fileName: fileName
                )
#if DEBUG
                print("RPGMR_SCREENSHOT_SAVED width=\(image.width) height=\(image.height) native=\(frame.width)x\(frame.height)")
#endif
                showScreenshotStatus(.saved(width: image.width, height: image.height))
            } catch {
                showScreenshotStatus(.failed(
                    (error as? LocalizedError)?.errorDescription ??
                        error.localizedDescription
                ))
            }
        }
    }

    private func showScreenshotStatus(_ status: IOSScreenshotStatus) {
        screenshotStatusGeneration &+= 1
        let generation = screenshotStatusGeneration
        screenshotStatus = status
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if screenshotStatusGeneration == generation {
                screenshotStatus = .idle
            }
        }
    }

    /// `runtime.phase` is delivered through MainActor and can be coalesced while
    /// SDL temporarily owns that thread. Keep one bounded observer alive while
    /// an in-game sheet/editor is visible so even a missed `onChange` acquires
    /// the Settings pause immediately after the first real frame.
    private func scheduleGameplaySettingsPauseReconciliation() {
        cancelGameplaySettingsPauseReconciliation()
        guard isGameplayPresentationActive,
              lifecycle.applicationState == .active,
              lifecycle.isGameplayActive,
              !lifecycle.isEngineTeardownInProgress,
              !isClosing,
              !runtime.isTerminationPending
        else {
            return
        }
        if presentGameplaySettingsIfRuntimeReady() {
            return
        }

        let generation = gameplaySettingsPauseReconciliationGeneration
        gameplaySettingsPauseReconciliationTask = Task { @MainActor in
            defer {
                if gameplaySettingsPauseReconciliationGeneration ==
                    generation {
                    gameplaySettingsPauseReconciliationTask = nil
                }
            }
            do {
                let isReady = try await IOSGameplayReadinessBarrier
                    .waitUntilReady { gameplayRuntimeReadiness }
                guard isReady,
                      gameplaySettingsPauseReconciliationGeneration ==
                        generation,
                      isGameplayPresentationActive
                else {
                    return
                }
                _ = presentGameplaySettingsIfRuntimeReady()
            } catch {
                // Cancelled: a newer presentation or the exit took over.
            }
        }
    }

    private func cancelGameplaySettingsPauseReconciliation() {
        gameplaySettingsPauseReconciliationGeneration &+= 1
        gameplaySettingsPauseReconciliationTask?.cancel()
        gameplaySettingsPauseReconciliationTask = nil
    }

    /// The installed engine can change its clock and silences audio while
    /// it runs fast. Every shipped engine can; old test builds could not.
    private var isFastForwardSupported: Bool {
        guard let capabilities = runtime.buildIdentity?.nativeCapabilities
        else { return false }
        return capabilities.contains(.runtimeTimeScaleV1) &&
            capabilities.contains(.audioTurboMuteV1)
    }

    /// The game is on screen and running with nothing on top of it.
    private var isFastForwardRunnable: Bool {
        isFastForwardSupported &&
            runtime.phase == .rendering &&
            !runtime.isTerminationPending &&
            !isClosing &&
            !isGameplayPresentationActive &&
            lifecycle.applicationState == .active &&
            lifecycle.isGameplayActive &&
            !lifecycle.isEngineTeardownInProgress &&
            !lifecycle.isRuntimeSuspended &&
            lifecycle.suspendPhase == .active
    }

    private var gameplayRuntimeReadiness: IOSGameplayRuntimeReadiness {
        guard !isClosing,
              lifecycle.applicationState == .active,
              lifecycle.isGameplayActive,
              !lifecycle.isEngineTeardownInProgress,
              !runtime.isTerminationPending
        else {
            return .unavailable
        }
        if case .fault = lifecycle.suspendPhase {
            return .unavailable
        }
        switch runtime.phase {
        case .idle, .launching:
            return .waitingForFirstFrame
        case .rendering:
            return .ready
        case .stopping, .terminated, .failed:
            return .unavailable
        }
    }

    private func handleHostControl(
        _ action: HostControlAction,
        phase: IOSControllerHostActionPhase
    ) {
        guard action == .appTurbo else { return }
        switch fastForwardButtonMode {
        case .hold:
            switch phase {
            case .pressed:
                fastForward.press(.controller)
            case .released, .cancelled:
                fastForward.release(.controller)
            }
        case .toggle:
            // A pause cancels the press; a toggle stays on through it.
            if phase == .pressed {
                fastForward.toggle()
            }
        }
    }

    private func applyOrientationPreference(
        _ preference: IOSGameOrientationPreference
    ) -> String? {
        do {
            try IOSGameOrientationPreferenceStore.shared.setPreference(
                preference,
                for: game.id
            )
            orientationPreference = preference
            // A SwiftUI sheet is still the topmost presentation controller
            // while this picker setter runs. Persist immediately, but wait for
            // the sheet's real dismissal callback before asking UIKit to rotate.
            pendingOrientationPreference = preference
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func finishGameplaySettingsSheetDismissal() {
        keyboardResumeGeneration &+= 1
        guard !isEditingControls, !isTransitioningToControlEditor else {
            return
        }
        applyDeferredOrientationAfterPresentation()
    }

    private func applyDeferredOrientationAfterPresentation() {
        if let pendingOrientationPreference {
            self.pendingOrientationPreference = nil
            prepareForSurfaceGeometryChange()
            lifecycle.orientation.applyGameplayPreference(
                pendingOrientationPreference
            )
        } else {
            lifecycle.orientation.retryPendingGeometryRequestIfNeeded()
        }
        lifecycle.gameSurface.retrySurfaceMetricsAfterLifecycleBoundary()
        refreshGameSurfaceAfterTransition()
    }

    /// SDL briefly creates its own key UIWindow before its native view is
    /// reparented into the app-owned SwiftUI surface. A geometry request made
    /// by beginGameplay can be accepted during that handoff and then lose its
    /// effective controller, which made orientation appear game-dependent:
    /// faster-loading titles raced more often than slower ones.
    ///
    /// Reassert exactly once when RGSS is genuinely rendering and the stable
    /// host controller owns the scene again. Rejections still use the
    /// controller's bounded retry/union policy.
    private func reassertOrientationAfterNativeWindowHandoff() {
        guard !didReassertOrientationAfterNativeWindowHandoff,
              lifecycle.isGameplayActive,
              !isClosing,
              !runtime.isTerminationPending else {
            return
        }
        didReassertOrientationAfterNativeWindowHandoff = true
        prepareForSurfaceGeometryChange()
        lifecycle.orientation.applyGameplayPreference(orientationPreference)
        lifecycle.gameSurface.retrySurfaceMetricsAfterLifecycleBoundary()
    }

    private func prepareForSurfaceGeometryChange() {
        lifecycle.gameSurface.cancelDirectPointer()
        fastForward.releaseHeldInput()
    }

    private func updateDirectPointerAdmission(forceDisabled: Bool = false) {
        let isEnabled = !forceDisabled &&
            directTouchStore.preferences.isEnabled &&
            directTouchStore.isPersistenceVerified &&
            runtime.phase == .rendering &&
            !lifecycle.isRuntimeSuspended &&
            !isGameplayPresentationActive &&
            !isClosing &&
            !runtime.isTerminationPending
        lifecycle.gameSurface.setDirectPointerEnabled(isEnabled)
    }

    /// SDL owns the process main thread while a game is running. Its nested
    /// UIKit pump can coalesce the first `@Published` phase/resume changes
    /// before SwiftUI's `onChange` callbacks are mounted. In that race the
    /// preference is already ON and RGSS is rendering, but direct input stays
    /// disabled until an unrelated settings/background transition happens.
    ///
    /// Reconcile only the launch boundary, for a bounded period. The normal
    /// lifecycle observers remain authoritative afterwards, and every retry
    /// still evaluates the full fail-closed admission predicate above.
    private func scheduleDirectPointerAdmissionReconciliation() {
        directPointerAdmissionTask?.cancel()
        directPointerAdmissionTask = nil

        guard directTouchStore.preferences.isEnabled,
              !isClosing,
              !runtime.isTerminationPending
        else {
            return
        }

        directPointerAdmissionTask = Task { @MainActor in
            for _ in 0..<100 {
                guard !Task.isCancelled,
                      !isClosing,
                      !runtime.isTerminationPending
                else {
                    return
                }

                updateDirectPointerAdmission()
                if lifecycle.gameSurface.isDirectPointerReady {
                    directPointerAdmissionTask = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }

#if DEBUG
            print(
                "RPGMR_DIRECT_POINTER_ADMISSION_TIMEOUT " +
                "phase=\(runtime.phase) " +
                "suspended=\(lifecycle.isRuntimeSuspended ? 1 : 0)"
            )
#endif
            directPointerAdmissionTask = nil
        }
    }

    private var directTouchStatus: String {
        guard directTouchStore.preferences.isEnabled else {
            return "Desactivado"
        }
        guard directTouchStore.isPersistenceVerified else {
            return "Pendiente de guardar"
        }
        if directPointerGeometryFailure != nil {
            return "El juego no ha aceptado el toque directo. Puedes usar los controles en pantalla."
        }
        if isShowingSettings {
            return "Se activará al cerrar Ajustes"
        }
        if runtime.phase != .rendering {
            return "Esperando al juego"
        }
        if lifecycle.isRuntimeSuspended {
            return "Pausado por el sistema"
        }
        return directPointerChannelIsReady
            ? "Listo"
            : "Conectando…"
    }

    private func refreshGameSurfaceAfterTransition() {
        lifecycle.gameSurface.refreshLayout()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            lifecycle.gameSurface.refreshLayout()
            try? await Task.sleep(for: .milliseconds(280))
            lifecycle.gameSurface.refreshLayout()
        }
    }

    private var isLibraryTransitionAutomationStub: Bool {
#if DEBUG
        game.isAutomationFixture &&
            ProcessInfo.processInfo.environment[
                "RPGMR_IOS_AUTOMATION_LIBRARY_PLAYER_STUB"
            ] == "1"
#else
        false
#endif
    }
}

private struct IOSRuntimeStatusOverlay: View {
    @ObservedObject var runtime: IOSGameRuntimeModel

    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false

    var body: some View {
        FGWindow {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    if runtime.phase == .idle || runtime.phase == .launching ||
                        (runtime.phase == .stopping && !runtime.isTeardownStalled) {
                        ProgressView().tint(FG.ink)
                    }
                    Text(runtime.statusText)
                        .fgText(.body, bold: true)
                }
                // Engine details are for bug reports, not players.
                if developerMode, let diagnostics = runtime.diagnostics {
                    Text(diagnosticText(diagnostics))
                        .font(.caption.monospaced())
                        .foregroundStyle(FG.slate)
                }
                if developerMode, let buildIdentity = runtime.buildIdentity {
                    Text(buildIdentity.shortDescription)
                        .font(.caption2.monospaced())
                        .foregroundStyle(FG.slate)
                }
                if runtime.isTeardownStalled {
                    Text("Espera un poco más. Si no termina, cierra FGplay desde el selector de apps y vuelve a abrirlo.")
                        .fgText(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: 460)
        .padding(24)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    private func diagnosticText(_ value: NativeEngineDiagnostics) -> String {
        let fps = value.averageFramesPerSecond.formatted(.number.precision(.fractionLength(1)))
        return "RGSS \(value.rgssVersion) · Ruby \(value.rubyVersion ?? "—") · \(fps) FPS\n" +
            "ANGLE \(value.angleVersion ?? "—") · \(value.metalDeviceName ?? "Metal")"
    }
}
