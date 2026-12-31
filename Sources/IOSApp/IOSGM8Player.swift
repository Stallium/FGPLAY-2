import GM8Runtime
import IOSRuntimeKit
import PlayerCore
import SwiftUI
import UIKit

/// GameMaker virtual key codes for the keys FGplay's controls can send.
enum IOSGM8KeyMap {
    static func keyCode(for key: IOSInputKey) -> Int32? {
        switch key {
        case .a: 65
        case .b: 66
        case .c: 67
        case .d: 68
        case .e: 69
        case .f: 70
        case .g: 71
        case .h: 72
        case .i: 73
        case .j: 74
        case .k: 75
        case .l: 76
        case .m: 77
        case .n: 78
        case .o: 79
        case .p: 80
        case .q: 81
        case .r: 82
        case .s: 83
        case .t: 84
        case .u: 85
        case .v: 86
        case .w: 87
        case .x: 88
        case .y: 89
        case .z: 90
        case .digit0: 48
        case .digit1: 49
        case .digit2: 50
        case .digit3: 51
        case .digit4: 52
        case .digit5: 53
        case .digit6: 54
        case .digit7: 55
        case .digit8: 56
        case .digit9: 57
        case .up: 38
        case .down: 40
        case .left: 37
        case .right: 39
        case .returnKey, .numpadEnter: 13
        case .escape: 27
        case .space: 32
        case .tab: 9
        case .backspace: 8
        case .delete: 46
        case .insert: 45
        case .home: 36
        case .end: 35
        case .pageUp: 33
        case .pageDown: 34
        case .capsLock: 20
        case .shift, .rightShift: 16
        case .control, .rightControl: 17
        case .alt, .rightAlt: 18
        case .f1: 112
        case .f2: 113
        case .f3: 114
        case .f4: 115
        case .f5: 116
        case .f6: 117
        case .f7: 118
        case .f8: 119
        case .f9: 120
        case .f10: 121
        case .f11: 122
        case .f12: 123
        case .grave: 192
        case .minus: 189
        case .equal: 187
        case .leftBracket: 219
        case .rightBracket: 221
        case .backslash: 220
        case .semicolon: 186
        case .apostrophe: 222
        case .comma: 188
        case .period: 190
        case .slash: 191
        case .numpad0: 96
        case .numpad1: 97
        case .numpad2: 98
        case .numpad3: 99
        case .numpad4: 100
        case .numpad5: 101
        case .numpad6: 102
        case .numpad7: 103
        case .numpad8: 104
        case .numpad9: 105
        case .numpadDivide: 111
        case .numpadMultiply: 106
        case .numpadMinus: 109
        case .numpadPlus: 107
        case .numpadPeriod: 110
        }
    }
}

private final class IOSGM8SessionBox: @unchecked Sendable {
    let session: GM8Session
    init(_ session: GM8Session) { self.session = session }
}

private enum IOSGM8LaunchError: LocalizedError {
    case missingExecutable

    var errorDescription: String? {
        switch self {
        case .missingExecutable:
            "No se encuentra el ejecutable de GameMaker 8 en la carpeta del juego."
        }
    }
}

/// The speed of a GameMaker session, for the fast-forward controller every
/// game shares. Its sounds are silenced above ×1, as in the RGSS engine.
final class IOSGM8TimeScale: IOSRuntimeTimeScaleControlling {
    weak var session: GM8Session? {
        didSet { apply() }
    }
    private(set) var runtimeTimeScaleMillis: Int32 = 1000

    func setRuntimeTimeScaleMillis(_ value: Int32) {
        runtimeTimeScaleMillis = value
        apply()
    }

    private func apply() {
        session?.speedMultiplier = Double(runtimeTimeScaleMillis) / 1000
        session?.isAudioMuted = runtimeTimeScaleMillis > 1000
    }
}

/// Owns one GameMaker session: loading off the main thread, pause sources
/// (pause menu and app lifecycle) and the exit handshake.
@MainActor
final class IOSGM8RuntimeModel: ObservableObject {
    enum Phase: Equatable {
        case preparing
        case rendering
        case finished
        case failed(GameProblemExplanation)
    }

    @Published private(set) var phase: Phase = .preparing
    @Published private(set) var session: GM8Session?
    /// The game waits for typed text (get_string): the keyboard should open.
    @Published var textInputRequest = false

    /// Something about the saves the player has to read; the game waits meanwhile.
    @Published private(set) var notice: Notice?

    struct Notice: Equatable {
        let title: String
        let message: String
    }

    let game: IOSImportedGame
    private let timeScale: IOSGM8TimeScale
    private var backupStore: IOSSaveBackupStore?
    private var automaticBackup: AutomaticSaveBackup?
    private var lastWriteFailureAt: ContinuousClock.Instant?
    private var userPaused = false
    private var lifecyclePaused = true
    private(set) var isStopping = false

    init(game: IOSImportedGame, timeScale: IOSGM8TimeScale) {
        self.game = game
        self.timeScale = timeScale
    }

    static func soundFontURL() -> URL? {
        guard let url = Bundle.main.resourceURL?
            .appendingPathComponent("Assets.bundle/SoundFonts/GeneralUser-GS.sf2"),
            FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return url
    }

    func start() {
        guard session == nil, phase == .preparing, !isStopping else { return }
        let directory = game.gameDirectoryURL
        let saves = game.saves()
        let soundFont = Self.soundFontURL()
        Task { @MainActor in
            let result: Result<IOSGM8SessionBox, any Error> = await Task.detached(priority: .userInitiated) {
                guard let executable = GameMakerExecutable.playableExecutable(in: directory) else {
                    return .failure(IOSGM8LaunchError.missingExecutable)
                }
                do {
                    let roots = try saves.prepareFolders()
                    // A save that cannot be moved now is still read from the game's
                    // folder, and the next launch tries again.
                    _ = try? saves.bringTogether()
                    let session = try GM8Session(
                        executableURL: executable,
                        gameDirectory: directory,
                        saveDirectory: roots.userDataURL,
                        soundFontURL: soundFont
                    )
                    return .success(IOSGM8SessionBox(session))
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .failure(let error):
                phase = .failed(GameProblemExplanation(gameMakerError: error.localizedDescription, wasRunning: false))
            case .success(let box):
                guard !isStopping else { return }
                let session = box.session
                session.firstFrameHandler = { [weak self] in
                    Task { @MainActor in self?.didPresentFirstFrame() }
                }
                session.finishHandler = { [weak self] failure in
                    Task { @MainActor in self?.didFinish(failure: failure) }
                }
                session.textInputHandler = { [weak self] active in
                    Task { @MainActor in self?.textInputRequest = active }
                }
                session.writeFailureHandler = { [weak self] isStorageFull in
                    Task { @MainActor in self?.didFailToWrite(isStorageFull: isStorageFull) }
                }
                self.session = session
                let store = saves.backupStore()
                let backup = saves.automaticBackup(in: store)
                backupStore = store
                automaticBackup = backup
                backup.start()
                applyPause()
                timeScale.session = session
                session.start()
            }
        }
    }

    private func didPresentFirstFrame() {
        if phase == .preparing { phase = .rendering }
    }

    private func didFailToWrite(isStorageFull: Bool) {
        // A game can insist on every step; tell it once and not again for a while.
        if let lastWriteFailureAt, ContinuousClock.now - lastWriteFailureAt < .seconds(60) { return }
        lastWriteFailureAt = .now
        show(Notice(
            title: "No se ha podido guardar",
            message: isStorageFull
                ? "No queda espacio en el dispositivo. Tu partida anterior sigue intacta: libera espacio y guarda otra vez antes de salir."
                : "El juego no ha podido escribir uno de sus archivos. Si acabas de guardar, guarda otra vez antes de salir."
        ))
    }

    private func show(_ notice: Notice) {
        self.notice = notice
        applyPause()
    }

    func dismissNotice() {
        notice = nil
        applyPause()
    }

    func createManualBackup() {
        guard let backupStore else { return }
        Task { @MainActor in
            do {
                let copy = try await backupStore.create(kind: .manual)
                show(Notice(title: "Copia creada", message: "Tu partida tiene una copia más (\(saveFileCount(copy.fileCount)))."))
            } catch {
                show(Notice(title: "No se ha podido crear la copia", message: error.localizedDescription))
            }
        }
    }

    /// Backs up changed saves as the app goes to the background.
    func createAutomaticBackupBeforeSuspension() {
        automaticBackup?.copyBeforeSuspension()
    }

    private func didFinish(failure: String?) {
        automaticBackup?.copyBeforeSuspension()
        guard !isStopping else { return }
        phase = failure.map { .failed(GameProblemExplanation(gameMakerError: $0, wasRunning: true)) } ?? .finished
    }

    /// Opens the game again after a failure.
    func retry() {
        guard case .failed = phase, !isStopping else { return }
        session = nil
        textInputRequest = false
        phase = .preparing
        start()
    }

    func setUserPaused(_ paused: Bool) {
        userPaused = paused
        applyPause()
    }

    func setLifecyclePaused(_ paused: Bool) {
        lifecyclePaused = paused
        applyPause()
    }

    private func applyPause() {
        session?.isPaused = userPaused || lifecyclePaused || notice != nil
    }

    /// For the performance readout; nil until the game draws.
    func frameReading() -> IOSGameFrameReading? {
        guard phase == .rendering, let session else { return nil }
        return IOSGameFrameReading(
            engine: game.engine.displayName,
            serial: session.frameSerial,
            targetFramesPerSecond: Double(session.stepRate) * session.speedMultiplier,
            width: session.frameWidth, height: session.frameHeight,
            isRunning: !session.isPaused
        )
    }

    func recoverAudio() {
        session?.recoverAudio()
    }

    func send(key: IOSInputKey, pressed: Bool) {
        guard let code = IOSGM8KeyMap.keyCode(for: key), let session else { return }
        if pressed { session.keyDown(code) } else { session.keyUp(code) }
    }

    private var stopCompletion: (@MainActor () -> Void)?

    /// Stops the game thread; `completion` runs on the main actor once it exited.
    func stop(completion: @escaping @MainActor () -> Void) {
        guard !isStopping else { return }
        isStopping = true
        guard let session else {
            completion()
            return
        }
        stopCompletion = completion
        session.stop { [weak self] in
            Task { @MainActor in self?.completeStop() }
        }
    }

    private func completeStop() {
        automaticBackup?.finish()
        let completion = stopCompletion
        stopCompletion = nil
        completion?()
    }

    /// The latest frame as top-down opaque RGBA, for screenshots.
    func currentFrame() -> NativePausedFrame? {
        guard let session else { return nil }
        var frame: NativePausedFrame?
        session.readLatestFrame { pixels, width, height, _ in
            let count = Int(width) * Int(height)
            var rgba = Data(count: count * 4)
            rgba.withUnsafeMutableBytes { raw in
                guard let out = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for index in 0..<count {
                    let p = pixels[index]
                    out[index * 4] = UInt8((p >> 16) & 0xFF)
                    out[index * 4 + 1] = UInt8((p >> 8) & 0xFF)
                    out[index * 4 + 2] = UInt8(p & 0xFF)
                    out[index * 4 + 3] = 0xFF
                }
            }
            frame = NativePausedFrame(width: Int(width), height: Int(height), rgba: rgba)
        }
        return frame
    }
}

/// Hosts the GameMaker Metal view inside SwiftUI. The view also takes physical
/// keyboards and, while `isTextInputActive`, the on-screen keyboard.
struct IOSGM8SurfaceView: UIViewRepresentable {
    let session: GM8Session?
    var isTextInputActive = false
    /// No menu, sheet or editor is up: the game owns the keyboard focus.
    var ownsKeyboardFocus = true
    var onTextInputDismissed: () -> Void = {}
    var controlRegions: IOSGM8ControlRegions?
    var magnifier: IOSGM8MagnifierTarget?
    var yieldsAllTouches = false
    var displayMode = IOSGameDisplayMode.fit
    /// The finger is the game's mouse.
    var takesDirectTouch = true

    func makeUIView(context: Context) -> IOSGM8SurfaceContainer {
        let view = GM8MetalView(frame: .zero, session: session)
        view.isOpaque = true
        view.barKeyColor = UIColor(FG.paper)
        view.barInkColor = UIColor(FG.ink)
        let container = IOSGM8SurfaceContainer(metalView: view)
        controlRegions?.container = container
        magnifier?.container = container
        return container
    }

    func updateUIView(_ container: IOSGM8SurfaceContainer, context: Context) {
        if let controlRegions, controlRegions.container !== container {
            controlRegions.container = container
        }
        if let magnifier, magnifier.container !== container {
            magnifier.container = container
        }
        container.yieldsAllTouches = yieldsAllTouches
        let view = container.metalView
        if view.integerScaling != (displayMode == .integer) { view.integerScaling = displayMode == .integer }
        if view.fillsView != (displayMode == .fill) { view.fillsView = displayMode == .fill }
        if view.forwardsPointer != takesDirectTouch { view.forwardsPointer = takesDirectTouch }
        if view.session !== session { view.session = session }
        view.textInputDismissHandler = onTextInputDismissed
        container.wantsTextInput = isTextInputActive
        if ownsKeyboardFocus {
            // A dismissed sheet may not hand the focus back by itself.
            DispatchQueue.main.async { view.reclaimKeyboardFocus() }
        }
    }
}

/// Where the overlay's controls sit, handed straight to the GameMaker view. A
/// plain object rather than SwiftUI state: frames change during layout (the
/// keyboard hiding, rotation) and must not re-render the player mid-update.
@MainActor
final class IOSGM8ControlRegions {
    private var frames: [String: CGRect] = [:]
    weak var container: IOSGM8SurfaceContainer? {
        didSet { container?.controlRegions = Array(frames.values) }
    }

    func set(_ frame: CGRect?, id: String) {
        frames[id] = frame.flatMap { $0.isEmpty ? nil : $0 }
        container?.controlRegions = Array(frames.values)
    }
}

/// Hands the magnifier to the GameMaker view, which draws the enlarged
/// picture inside the lens (GM8MetalView.setMagnifierRect).
@MainActor
final class IOSGM8MagnifierTarget {
    private var request: IOSMagnifierEngineRequest?
    weak var container: IOSGM8SurfaceContainer? {
        didSet { apply() }
    }

    func set(_ request: IOSMagnifierEngineRequest?) {
        self.request = request
        apply()
    }

    private func apply() {
        guard let view = container?.metalView else { return }
        if let request {
            view.setMagnifierRect(request.rect, pan: request.pan,
                                  zoom: CGFloat(request.zoom.rawValue) / 1000)
        } else {
            view.setMagnifierRect(.null, pan: .zero, zoom: 1)
        }
    }
}

/// The GameMaker view fills the screen, so UIKit would hand it the taps meant
/// for FGplay's controls drawn on top. This container steps aside inside their
/// window frames and while a menu covers the game.
final class IOSGM8SurfaceContainer: UIView {
    let metalView: GM8MetalView
    var controlRegions: [CGRect] = []
    var yieldsAllTouches = false
    /// Showing or hiding the keyboard re-lays out the whole player. Doing it
    /// inside SwiftUI's update, while the pause menu is being inserted, trips
    /// SwiftUI's container bookkeeping (DynamicContainer fatal error), so the
    /// change is applied right after the update instead.
    var wantsTextInput = false {
        didSet {
            guard wantsTextInput != oldValue else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, metalView.textInputActive != wantsTextInput else { return }
                metalView.textInputActive = wantsTextInput
            }
        }
    }

    init(metalView: GM8MetalView) {
        self.metalView = metalView
        super.init(frame: .zero)
        backgroundColor = .black
        metalView.frame = bounds
        metalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(metalView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if yieldsAllTouches { return nil }
        if !controlRegions.isEmpty {
            let windowPoint = convert(point, to: nil)
            if controlRegions.contains(where: { $0.contains(windowPoint) }) { return nil }
        }
        return super.hitTest(point, with: event)
    }
}

/// Player for GameMaker 8 games. Shares FGplay's touch controls, pause menu,
/// settings and orientation handling; the game itself runs in GM8Runtime, not
/// in mkxp-z.
struct IOSGM8PlayerView: View {
    let game: IOSImportedGame
    let onSuccessfulLaunch: @MainActor () -> Void
    let onDismissPlayer: @MainActor () -> Void

    @EnvironmentObject private var lifecycle: IOSPlatformLifecycleController
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @EnvironmentObject private var performance: AppPerformancePreferencesStore
    @Environment(\.displayScale) private var displayScale
    /// The hinge and the camera of a phone that opens.
    @Environment(\.fgScreenShape) private var screenShape
    @StateObject private var runtime: IOSGM8RuntimeModel
    @StateObject private var fastForward: IOSFastForwardController
    @StateObject private var layoutStore: IOSControlLayoutStore
    @StateObject private var presentationStore: IOSGamePresentationPreferencesStore
    @StateObject private var directTouchStore: IOSDirectTouchPreferencesStore
    @StateObject private var hudSettingsStore: IOSPerformanceHUDSettingsStore
    @StateObject private var performanceMonitor = IOSPerformanceMonitor()
    @ObservedObject private var orientationMonitor = IOSInterfaceOrientationMonitor.shared
    @State private var isShowingPauseMenu = false
    @State private var isEditingControls = false
    /// The cartridge going in, over the game while it loads.
    @State private var isShowingLaunch: Bool
    @State private var isClosing = false
    @State private var didStart = false
    @State private var didReportLaunch = false
    @State private var screenshotStatus: IOSScreenshotStatus = .idle
    @State private var screenshotTask: Task<Void, Never>?
    @State private var savedHandlers: SavedHandlers?
    @State private var controlRegions = IOSGM8ControlRegions()
    @State private var isShowingSettings = false
    @State private var isKeyboardRequested = false
    @State private var playClock = GamePlaySessionClock()
    @State private var orientationPreference: IOSGameOrientationPreference
    /// Chosen in the settings; applied once their sheet is gone.
    @State private var pendingOrientationPreference: IOSGameOrientationPreference?
    @State private var hudPersistenceError: String?
    /// The magnifier is off whenever a game opens.
    @State private var isMagnifierOn = false
    @State private var magnifier = IOSGM8MagnifierTarget()
    /// Where the GameMaker view sits, in window points.
    @State private var surfaceWindowFrame: CGRect = .zero
    @StateObject private var controllerManager: IOSGameControllerManager
    @AppStorage("ios.controls.hapticsEnabled") private var hapticsEnabled = true
    @AppStorage("ios.controls.hideWithController") private var hidesTouchControlsWithController = true
    @AppStorage(IOSFastForwardPreferenceKey.speed) private var fastForwardSpeed = IOSFastForwardSpeed.x2
    @AppStorage(IOSFastForwardPreferenceKey.buttonMode) private var fastForwardButtonMode = IOSButtonMode.toggle
    @AppStorage(IOSMagnifierPreferenceKey.zoom) private var magnifierZoom = IOSMagnifierZoom.x2
    @AppStorage(IOSMagnifierPreferenceKey.size) private var magnifierSize = IOSMagnifierSize.medium
    @AppStorage(IOSMagnifierPreferenceKey.panX) private var magnifierPanX =
        Double(IOSMagnifierGeometry.defaultPan.x)
    @AppStorage(IOSMagnifierPreferenceKey.panY) private var magnifierPanY =
        Double(IOSMagnifierGeometry.defaultPan.y)

    /// Handlers the mkxp-z binding installed; restored when this player closes.
    private struct SavedHandlers {
        let lifecycle: ((IOSPlatformLifecycleEvent) -> Void)?
        let controls: ((IOSVirtualInputEvent) -> Void)?
        let keys: ((IOSKeyInputEvent) -> Void)?
    }

    init(
        game: IOSImportedGame,
        onSuccessfulLaunch: @escaping @MainActor () -> Void = {},
        onDismissPlayer: @escaping @MainActor () -> Void
    ) {
        self.game = game
        self.onSuccessfulLaunch = onSuccessfulLaunch
        self.onDismissPlayer = onDismissPlayer
        let timeScale = IOSGM8TimeScale()
        _runtime = StateObject(wrappedValue: IOSGM8RuntimeModel(game: game, timeScale: timeScale))
        _fastForward = StateObject(wrappedValue: IOSFastForwardController(bridge: timeScale))
        _layoutStore = StateObject(wrappedValue: IOSControlLayoutStore(gameID: game.id, profile: game.profile))
        _presentationStore = StateObject(wrappedValue: IOSGamePresentationPreferencesStore(gameID: game.id))
        _directTouchStore = StateObject(wrappedValue: IOSDirectTouchPreferencesStore(
            gameID: game.id, enabledByDefault: true))
        _hudSettingsStore = StateObject(wrappedValue: IOSPerformanceHUDSettingsStore(gameID: game.id))
        _orientationPreference = State(initialValue:
            IOSGameOrientationPreferenceStore.shared.preference(for: game.id))
        _isShowingLaunch = State(initialValue: IOSCartridgeLaunch.isWanted(for: game))
        _controllerManager = StateObject(wrappedValue: IOSGameControllerManager(
            gameID: game.id,
            engine: game.engine,
            gameProfile: game.profile
        ))
    }

    /// The game's room size once it draws; GameMaker's default before that.
    private var gameSize: CGSize {
        guard let session = runtime.session, session.frameWidth > 0, session.frameHeight > 0 else {
            return CGSize(width: 640, height: 480)
        }
        return CGSize(width: session.frameWidth, height: session.frameHeight)
    }

    /// Where the GameMaker view draws the picture, in window points.
    private var pictureWindowFrame: CGRect? {
        let surface = surfaceWindowFrame
        guard surface.width > 0, surface.height > 0 else { return nil }
        let mode = presentationStore.effectiveDisplayMode
        // Filling, the view itself has the picture's proportions.
        guard mode != .fill else { return surface }
        return GM8MetalView.pictureRect(
            forFrame: gameSize, in: surface.size, contentScale: displayScale, integerScaling: mode == .integer
        ).offsetBy(dx: surface.minX, dy: surface.minY)
    }

    private var keepsGameClearOfControls: Bool {
        presentationStore.keepsControlsBesideGame && (!hidesGameControls || screenShape.fold?.isHalfOpen == true)
    }

    /// Something of FGplay covers the game, which waits.
    private var isMenuOverGame: Bool {
        isShowingPauseMenu || isShowingSettings || isEditingControls || runtime.notice != nil
    }

    /// Whatever FGplay has to tell goes before the cartridge's scene.
    private var showsNothingButLaunch: Bool {
        !isEditingControls && !isClosing && (runtime.phase == .preparing || runtime.phase == .rendering)
    }

    private var isGameRunning: Bool {
        runtime.phase == .rendering && !isClosing && !isMenuOverGame && lifecycle.applicationState == .active
    }

    private var hidesGameControls: Bool {
        hidesTouchControlsWithController && controllerManager.hasControllerInUse
    }

    /// How big the Metal view is inside its insets, how far it moves and the
    /// part of the window left to it. Filling the screen makes it larger than
    /// that part, which cuts it.
    private func surfacePlacement(
        insets: EdgeInsets, in proxy: GeometryProxy
    ) -> (size: CGSize, offset: CGSize, visible: CGRect) {
        let outer = IOSControlArrangementContext.screenInsets(of: proxy)
        let area = CGSize(
            width: max(1, proxy.size.width + outer.leading + outer.trailing - insets.leading - insets.trailing),
            height: max(1, proxy.size.height + outer.top + outer.bottom - insets.top - insets.bottom))
        let visible = CGRect(origin: CGPoint(x: insets.leading, y: insets.top), size: area)
        guard presentationStore.effectiveDisplayMode == .fill else { return (area, .zero, visible) }
        let filled = IOSGameViewportGeometry.calculate(
            container: area, logicalGameSize: gameSize, mode: .fill,
            verticalFraming: presentationStore.preferences.verticalFraming)
        return (filled.scaledSize, filled.offset, visible)
    }

    /// The Metal view fills the whole screen; these insets keep the image
    /// out of the controls' gutters (landscape) or area (portrait).
    private func surfaceInsets(in proxy: GeometryProxy) -> EdgeInsets {
        let outer = IOSControlArrangementContext.screenInsets(of: proxy)
        let safe = IOSControlArrangementContext.innerSafeArea(of: proxy, screenInsets: outer)
        let arrangement = IOSControlArranger.arrange(
            layoutStore.layout.visibleElements,
            context: IOSControlArrangementContext(
                container: proxy.size, safeArea: safe, gameSize: gameSize,
                keepsGameClear: keepsGameClearOfControls, isPad: UIDevice.current.userInterfaceIdiom == .pad,
                screenInsets: outer, sensorHousing: orientationMonitor.sensorHousing,
                framesGame: appearance.preferences.framesGameWithConsole,
                shape: screenShape))
        // Measured from the screen edges: the Metal view ignores the safe area.
        let reserved = arrangement.reservedInsets
        if IOSPlayerPosture(proxy, shape: screenShape).variant.isOpen
            || appearance.preferences.framesGameWithConsole && proxy.size.height > proxy.size.width {
            // Upright or opened, the view is exactly the image the console
            // frames.
            let image = arrangement.gameFrame
            return EdgeInsets(top: outer.top + image.minY, leading: outer.leading + image.minX,
                              bottom: outer.bottom + proxy.size.height - image.maxY,
                              trailing: outer.trailing + proxy.size.width - image.maxX)
        }
        return EdgeInsets(
            top: reserved.bottom > 0 ? outer.top + safe.top : 0,
            leading: reserved.leading > 0 ? outer.leading + safe.leading + reserved.leading : 0,
            bottom: reserved.bottom > 0 ? outer.bottom + safe.bottom + reserved.bottom : 0,
            trailing: reserved.trailing > 0 ? outer.trailing + safe.trailing + reserved.trailing : 0)
    }

    var body: some View {
        GeometryReader { proxy in
            let posture = IOSPlayerPosture(proxy, shape: screenShape)
            let window = IOSControlArrangementContext.window(
                of: proxy, gameSize: gameSize, keepsGameClear: keepsGameClearOfControls,
                sensorHousing: orientationMonitor.sensorHousing,
                framesGame: appearance.preferences.framesGameWithConsole,
                shape: screenShape)
            let scene = IOSControlScene.make(layout: layoutStore.layout, context: window, pauseName: "Pausa",
                                             fastForwardName: fastForwardSpeed.title)
            let insets = surfaceInsets(in: proxy)
            let placement = surfacePlacement(insets: insets, in: proxy)
            let console = IOSConsoleLook(preferences: appearance.preferences, game: game, context: window, scene: scene,
                                         shownPicture: pictureWindowFrame?.intersection(placement.visible))
            ZStack {
                IOSGameBackdropView()

                Color.clear.overlay {
                    IOSGM8SurfaceView(
                        session: runtime.session,
                        isTextInputActive: isKeyboardRequested && !isMenuOverGame && !isClosing,
                        ownsKeyboardFocus: !isMenuOverGame && !isClosing,
                        onTextInputDismissed: { isKeyboardRequested = false },
                        controlRegions: controlRegions,
                        magnifier: magnifier,
                        yieldsAllTouches: isShowingPauseMenu || isEditingControls ||
                            (isShowingLaunch && showsNothingButLaunch) ||
                            runtime.phase != .rendering,
                        displayMode: presentationStore.effectiveDisplayMode,
                        takesDirectTouch: directTouchStore.preferences.isEnabled
                    )
                        .frame(width: placement.size.width, height: placement.size.height)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            surfaceWindowFrame = $0
                        }
                        .offset(placement.offset)
                }
                .clipped()
                .padding(insets)
                .ignoresSafeArea()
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
                if isMagnifierOn, runtime.phase == .rendering, !isClosing, !isEditingControls,
                   let picture = pictureWindowFrame {
                    // A picture that fills the screen reaches beyond it.
                    let screen = placement.visible
                    IOSGameMagnifierOverlay(
                        image: picture,
                        visibleImage: picture.intersection(screen),
                        drawable: console?.picture ?? surfaceWindowFrame.intersection(screen),
                        gameViewOrigin: surfaceWindowFrame.origin,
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
                        onEngineRequest: { magnifier.set($0) },
                        reportControlRegion: { id, frame in controlRegions.set(frame, id: id) }
                    )
                }

                if runtime.phase == .preparing || runtime.phase == .finished {
                    statusOverlay.fgOffTheHinge(.game)
                }

                if isEditingControls {
                    IOSControlLayoutEditorView(
                        game: game,
                        layoutStore: layoutStore,
                        onCancel: { finishEditingControls() },
                        onSave: { finishEditingControls() },
                        gameSize: gameSize,
                        keepsGameClear: keepsGameClearOfControls,
                        sensorHousing: orientationMonitor.sensorHousing,
                        console: console
                    )
                } else {
                    IOSGameControlOverlay(
                        router: lifecycle.inputRouter,
                        layoutStore: layoutStore,
                        isExiting: isClosing,
                        isInputEnabled: !isClosing && runtime.phase == .rendering,
                        isPaused: isMenuOverGame || lifecycle.applicationState != .active,
                        fastForwardSpeed: fastForwardSpeed,
                        fastForwardButtonMode: fastForwardButtonMode,
                        isFastForwardActive: fastForward.isActive,
                        isFastForwardAvailable: true,
                        onFastForwardPressedChanged: { isPressed in
                            if isPressed {
                                fastForward.press(.touch)
                            } else {
                                fastForward.release(.touch)
                            }
                        },
                        onFastForwardToggle: { fastForward.toggle() },
                        onClose: { openPauseMenu() },
                        isKeyboardOn: isKeyboardRequested,
                        onKeyboard: {
                            guard runtime.phase == .rendering, !isClosing else { return }
                            isKeyboardRequested.toggle()
                        },
                        isMagnifierOn: isMagnifierOn,
                        onMagnifier: {
                            guard runtime.phase == .rendering, !isClosing else { return }
                            isMagnifierOn.toggle()
                        },
                        hidesGameControls: hidesGameControls,
                        reportControlRegion: { id, frame in controlRegions.set(frame, id: id) },
                        gameSize: gameSize,
                        keepsGameClear: keepsGameClearOfControls,
                        sensorHousing: orientationMonitor.sensorHousing,
                        console: console,
                        isGameRunning: runtime.phase == .rendering
                    )
                }

                if hudSettingsStore.settings.isEnabled, !isEditingControls, let snapshot = performanceMonitor.snapshot {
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

                if isShowingLaunch, showsNothingButLaunch {
                    IOSCartridgeLaunch(
                        game: game,
                        isReady: runtime.phase == .rendering,
                        hapticsEnabled: hapticsEnabled,
                        onFinished: { isShowingLaunch = false },
                        onLeave: { exitGame() },
                        // It runs on a thread of its own from the start.
                        onPlugged: {}
                    )
                }

                if isShowingPauseMenu {
                    IOSGamePauseMenu(
                        title: game.title,
                        isExiting: isClosing,
                        isFastForwardAvailable: true,
                        isFastForwardOn: Binding(
                            get: { fastForward.isLatched },
                            set: { fastForward.setLatched($0) }
                        ),
                        fastForwardSpeed: $fastForwardSpeed,
                        onResume: { closePauseMenu() },
                        onSettings: {
                            isShowingPauseMenu = false
                            isShowingSettings = true
                        },
                        onEditControls: {
                            isShowingPauseMenu = false
                            isEditingControls = true
                        },
                        onBackup: { runtime.createManualBackup() },
                        screenshotStatus: screenshotStatus,
                        onScreenshot: { saveScreenshot(scale: $0) },
                        onExit: { exitGame() },
                        isMagnifierOn: isMagnifierOn,
                        onMagnifier: {
                            // Back to the game, where the lens is used.
                            isMagnifierOn.toggle()
                            closePauseMenu()
                        },
                        isKeyboardVisible: isKeyboardRequested,
                        onKeyboard: {
                            isKeyboardRequested.toggle()
                            closePauseMenu()
                        },
                        lastSave: { [game] in IOSGameSaveSummary.read(for: game).lastSavedAt }
                    )
                    .transition(.opacity)
                }

                if let notice = runtime.notice, !isClosing {
                    IOSGameNoticePanel(title: notice.title, message: notice.message) {
                        Button("Aceptar") { runtime.dismissNotice() }
                            .buttonStyle(FGButtonStyle(kind: .primary))
                            .accessibilityIdentifier("ios-game-notice-accept")
                    }
                    .transition(.opacity)
                }

                if case .failed(let problem) = runtime.phase, !isClosing {
                    IOSGameNoticePanel(
                        title: problem.title, message: problem.message,
                        technicalDetail: problem.technicalDetail,
                        identifier: "ios-game-problem"
                    ) {
                        Button("Reintentar") { runtime.retry() }
                            .buttonStyle(FGButtonStyle(kind: .primary))
                            .accessibilityIdentifier("ios-game-problem-retry")
                        Button("Volver a la biblioteca") { exitGame() }
                            .buttonStyle(FGButtonStyle(kind: .secondary))
                            .accessibilityIdentifier("ios-game-problem-library")
                    }
                }
            }
            .animation(.easeOut(duration: 0.18), value: isShowingPauseMenu)
            .animation(.easeOut(duration: 0.18), value: runtime.notice)
            // Sideways the clock would lie over the game; upright it sits on
            // the console's frame. Opened, the image starts at the top edge.
            .statusBarHidden(proxy.size.width > proxy.size.height || posture.variant.isOpen)
            .fgOnChange(of: isShowingPauseMenu) { _, _ in
                // A confirmation belongs to the pause it was shown in.
                if screenshotTask == nil { screenshotStatus = .idle }
            }
            .coordinateSpace(name: "performanceHUDCanvas")
            .frame(width: proxy.size.width, height: proxy.size.height)
            // Folding the phone changes the posture and not always the size.
            .fgOnChange(of: posture, initial: true) { _, posture in
                let variant = posture.variant
                orientationMonitor.refresh()
                layoutStore.switchVariant(to: variant)
                presentationStore.switchVariant(to: variant)
            }
        }
        // The software keyboard slides over the game: the controls stay
        // where the player knows them.
        .ignoresSafeArea(.keyboard)
        .background(Color.black)
        .sheet(isPresented: $isShowingSettings, onDismiss: { closeSettings() }) {
            IOSGameplaySettingsView(
                game: game,
                gameSize: gameSize,
                framesPerSecond: runtime.session?.stepRate ?? game.profile.targetFramesPerSecond,
                thermalStateDescription: IOSPerformanceMonitor.thermalDescription(ProcessInfo.processInfo.thermalState),
                isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled,
                layoutStore: layoutStore,
                presentationStore: presentationStore,
                directTouchStore: directTouchStore,
                directTouchStatus: directTouchStore.preferences.isEnabled ? "Listo" : "Desactivado",
                isFastForwardAvailable: true,
                fastForwardSpeed: $fastForwardSpeed,
                fastForwardButtonMode: $fastForwardButtonMode,
                orientationController: lifecycle.orientation,
                orientationPreference: $orientationPreference,
                onOrientationChange: { applyOrientationPreference($0) },
                hudSettingsStore: hudSettingsStore,
                performanceSnapshot: performanceMonitor.snapshot,
                buildIdentity: nil,
                controllerManager: controllerManager,
                hapticsEnabled: $hapticsEnabled,
                hidesTouchControlsWithController: $hidesTouchControlsWithController,
                onEditLayout: {
                    isShowingSettings = false
                    isEditingControls = true
                    runtime.setUserPaused(true)
                },
                onCreateBackup: nil,
                onOpenSystemSettings: {
                    controllerManager.openSystemSettingsForControllerPairing {
                        lifecycle.prepareForExternalSystemSettings()
                    }
                }
            )
            .presentationDetents([.large])
            .fgSheetOnPages()
        }
        .toolbar(.hidden, for: .navigationBar)
        .persistentSystemOverlays(.hidden)
        .interactiveDismissDisabled(true)
        .onAppear {
            orientationMonitor.refresh()
            IOSGameplayScreenWake.setGameOnScreen(true)
            startIfNeeded()
        }
        .task {
            // Read which keys the game uses (cached after the first time).
            if let plan = await IOSControlPlanProvider.plan(for: game, cached: layoutStore.controlPlan) {
                withAnimation(.easeInOut(duration: 0.25)) { layoutStore.applyAnalyzedPlan(plan) }
            }
        }
        .fgOnChange(of: lifecycle.applicationState) { _, state in
            guard state == .background else { return }
            runtime.createAutomaticBackupBeforeSuspension()
        }
        .onDisappear {
            IOSGameplayScreenWake.setGameOnScreen(false)
            fastForward.canRun = { false }
            fastForward.shutDown()
            performanceMonitor.stop()
        }
        .fgOnChange(of: isGameRunning, initial: true) { _, running in
            playClock.setRunning(running)
            if !running { fastForward.releaseHeldInput() }
            fastForward.reconcile()
        }
        .fgOnChange(of: monitoring, initial: true) { _, _ in refreshPerformanceMonitoring() }
        .alert("No se ha podido guardar la posición", isPresented: Binding(
            get: { hudPersistenceError != nil },
            set: { if !$0 { hudPersistenceError = nil } }
        )) {
            Button("Aceptar", role: .cancel) { hudPersistenceError = nil }
        } message: {
            Text(hudPersistenceError ?? "")
        }
        .fgOnChange(of: hapticsEnabled, initial: true) { _, enabled in
            lifecycle.inputRouter.hapticsEnabled = enabled
        }
        .fgOnChange(of: fastForwardSpeed, initial: true) { _, speed in
            fastForward.speed = speed
        }
        .fgOnChange(of: runtime.textInputRequest) { _, requested in
            isKeyboardRequested = requested
        }
        .fgOnChange(of: runtime.phase) { _, phase in
            if phase == .rendering, !didReportLaunch {
                didReportLaunch = true
                onSuccessfulLaunch()
#if DEBUG
                runAutomationIfRequested()
#endif
            }
        }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        FGWindow {
            VStack(alignment: .leading, spacing: 12) {
                switch runtime.phase {
                case .preparing:
                    HStack(spacing: 12) {
                        ProgressView().tint(FG.ink)
                        Text("Abriendo \(game.title)…").fgText(.body, bold: true)
                    }
                case .finished:
                    Text("El juego ha terminado").fgText(.body, bold: true)
                    Button("Volver a la biblioteca") { exitGame() }.buttonStyle(FGPixelButtonStyle(face: .sun))
                case .failed, .rendering:
                    EmptyView()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 460)
        .padding(24)
        .accessibilityIdentifier("ios-gm8-status")
    }

    private func startIfNeeded() {
        guard !didStart else { return }
        didStart = true
        let router = lifecycle.inputRouter
        savedHandlers = SavedHandlers(
            lifecycle: lifecycle.eventHandler,
            controls: router.eventHandler,
            keys: router.keyEventHandler
        )
        router.releaseAll()
        router.eventHandler = nil
        router.keyEventHandler = { [runtime] event in
            runtime.send(key: event.key, pressed: event.phase == .pressed)
        }
        lifecycle.eventHandler = { [runtime, lifecycle] event in
            switch event {
            case .pauseRequested:
                runtime.setLifecyclePaused(true)
                Task { @MainActor in lifecycle.nativeEngineDidPause() }
            case .resumeRequested:
                runtime.setLifecyclePaused(false)
                runtime.recoverAudio()
                Task { @MainActor in lifecycle.nativeEngineDidResume() }
            case .audioRecoveryRequested:
                runtime.recoverAudio()
            case .presentationGateRequested, .frameTimingResetRequested:
                break
            }
        }
        controllerManager.attach(to: router)
        controllerManager.onSettingsChord = {
            openPauseMenu()
        }
        controllerManager.onHostActionChanged = { action, phase in
            handleHostControl(action, phase: phase)
        }
        fastForward.canRun = { isGameRunning }
        performanceMonitor.frameReading = { [weak runtime] in runtime?.frameReading() }
        lifecycle.beginGameplay(gameID: game.id)
        if !lifecycle.isGameplayActive {
            // The lifecycle refuses gameplay after an mkxp-z session ended;
            // GameMaker does not depend on it, so run unpaused anyway.
            runtime.setLifecyclePaused(false)
            lifecycle.orientation.enterGameplay(gameID: game.id)
        }
        runtime.start()
    }

#if DEBUG
    /// Simulator checks: RPGMR_IOS_AUTOMATION_GM8_SHOW=settings|keyboard|pause opens that
    /// screen a few seconds after the first frame.
    private func runAutomationIfRequested() {
        guard let target = ProcessInfo.processInfo.environment["RPGMR_IOS_AUTOMATION_GM8_SHOW"] else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            switch target {
            case "settings": openSettings()
            case "keyboard": isKeyboardRequested = true
            case "pause": openPauseMenu()
            default: break
            }
            print("RPGMR_GM8_AUTOMATION_SHOWN \(target) controllers=\(controllerManager.devices.map(\.name))")
        }
    }
#endif

    private func openPauseMenu() {
        guard !isClosing, !isShowingPauseMenu, !isShowingSettings, !isEditingControls else { return }
        lifecycle.inputRouter.releaseAll()
        runtime.setUserPaused(true)
        controllerManager.setGameplayPaused(true)
        isShowingPauseMenu = true
    }

    private func closePauseMenu() {
        isShowingPauseMenu = false
        resumeFromMenus()
    }

    private func openSettings() {
        guard !isClosing, !isShowingSettings else { return }
        lifecycle.inputRouter.releaseAll()
        runtime.setUserPaused(true)
        controllerManager.setGameplayPaused(true)
        isShowingSettings = true
    }

    private func closeSettings() {
        // A sheet stays on top until it is gone; the screen turns after it.
        if let pendingOrientationPreference {
            self.pendingOrientationPreference = nil
            lifecycle.orientation.applyGameplayPreference(pendingOrientationPreference)
        } else {
            lifecycle.orientation.retryPendingGeometryRequestIfNeeded()
        }
        guard !isEditingControls else { return }
        resumeFromMenus()
    }

    private func applyOrientationPreference(_ preference: IOSGameOrientationPreference) -> String? {
        do {
            try IOSGameOrientationPreferenceStore.shared.setPreference(preference, for: game.id)
            orientationPreference = preference
            pendingOrientationPreference = preference
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Everything the performance readings depend on.
    private struct Monitoring: Equatable {
        var settings: IOSPerformanceHUDSettings
        var displayMode: IOSGameDisplayMode
        var minimumInterval: TimeInterval
    }

    private var monitoring: Monitoring {
        var settings = hudSettingsStore.settings
        if isShowingSettings { settings.isEnabled = true }
        let resolution = performance.resolution(
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalSeverity: AppThermalSeverity(processInfoThermalState: ProcessInfo.processInfo.thermalState),
            capabilityTier: currentIOSPerformanceCapabilityTier
        )
        return Monitoring(settings: settings, displayMode: presentationStore.effectiveDisplayMode,
                          minimumInterval: resolution.workload.monitorRefreshInterval)
    }

    private func refreshPerformanceMonitoring() {
        let monitoring = monitoring
        performanceMonitor.start(settings: monitoring.settings, profile: game.profile,
                                 displayMode: monitoring.displayMode,
                                 minimumRefreshInterval: monitoring.minimumInterval)
    }

    private func finishEditingControls() {
        isEditingControls = false
        resumeFromMenus()
    }

    private func resumeFromMenus() {
        guard !isClosing, !isShowingPauseMenu, !isShowingSettings, !isEditingControls else { return }
        controllerManager.setGameplayPaused(false)
        runtime.setUserPaused(false)
    }

    private func handleHostControl(_ action: HostControlAction, phase: IOSControllerHostActionPhase) {
        guard action == .appTurbo else { return }
        switch fastForwardButtonMode {
        case .hold:
            if phase == .pressed {
                fastForward.press(.controller)
            } else {
                fastForward.release(.controller)
            }
        case .toggle:
            // A pause cancels the press; a toggle stays on through it.
            if phase == .pressed { fastForward.toggle() }
        }
    }

    private func exitGame() {
        guard !isClosing else { return }
        isClosing = true
        isKeyboardRequested = false
        lifecycle.inputRouter.releaseAll()
        controllerManager.stop()
        controllerManager.detach()
        controllerManager.onSettingsChord = nil
        controllerManager.onHostActionChanged = nil
        fastForward.stop()
        let playedSeconds = playClock.finish()
        if !game.isAutomationFixture {
            GamePlayStatsStore.shared.recordSession(gameID: game.id, seconds: playedSeconds)
        }
        runtime.stop { [lifecycle, savedHandlers, onDismissPlayer] in
            let heldLifecycle = lifecycle.isGameplayActive
            lifecycle.endGameplay()
            if !heldLifecycle { lifecycle.orientation.leaveGameplay() }
            if let savedHandlers {
                lifecycle.eventHandler = savedHandlers.lifecycle
                lifecycle.inputRouter.eventHandler = savedHandlers.controls
                lifecycle.inputRouter.keyEventHandler = savedHandlers.keys
            }
            onDismissPlayer()
        }
    }

    private func saveScreenshot(scale: IOSScreenshotScale) {
        guard screenshotTask == nil, let frame = runtime.currentFrame() else {
            screenshotStatus = .failed(IOSScreenshotError.frameUnavailable.errorDescription ?? "")
            return
        }
        screenshotStatus = .saving
        let fileName = IOSGameScreenshot.fileName(gameTitle: game.title)
        screenshotTask = Task { @MainActor in
            defer { screenshotTask = nil }
            do {
                let image = try await Task.detached(priority: .userInitiated) {
                    try IOSGameScreenshot.png(from: frame, scale: scale)
                }.value
                try await IOSGameScreenshot.saveToPhotos(image.data, fileName: fileName)
                screenshotStatus = .saved(width: image.width, height: image.height)
            } catch {
                screenshotStatus = .failed(
                    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                )
            }
        }
    }
}
