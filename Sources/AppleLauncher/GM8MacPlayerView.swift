import AppKit
import CompatibilityKit
import GameController
import GM8Runtime
import ImageIO
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

private final class GM8MacSessionBox: @unchecked Sendable {
    let session: GM8Session
    let plan: GameControlPlan?
    init(_ session: GM8Session, plan: GameControlPlan?) {
        self.session = session
        self.plan = plan
    }
}

private enum GM8MacLaunchError: LocalizedError {
    case missingExecutable

    var errorDescription: String? {
        switch self {
        case .missingExecutable:
            "No se encuentra el ejecutable de GameMaker 8 en la carpeta del juego."
        }
    }
}

/// The preferences RPG Maker games on Mac use too (UserDefaults keys), so
/// fast-forward and screenshots behave the same in every game.
enum GM8MacPlayPreferenceKey {
    /// Fast-forward speed in thousandths: 2000, 3000 or 4000.
    static let fastForwardSpeed = "mac.fastForward.speed"
    /// `TurboInteractionMode` raw value for R2: toggle or hold.
    static let fastForwardControllerMode = "mac.fastForward.controllerMode"
    /// Screenshot enlargement: 1 (the game's own size) to 4.
    static let screenshotScale = "fgplay.screenshotScale"
    static let fastForwardSpeeds = [2000, 3000, 4000]
}

/// When fast-forward runs: switched on (or R2 held), the game running and
/// FGplay in front. The game is silent while it runs fast.
enum GM8MacFastForward {
    static func multiplier(isOn: Bool, isHeld: Bool, isPaused: Bool, isInFront: Bool, isRendering: Bool,
                           speed: Int) -> Double {
        guard isOn || isHeld, !isPaused, isInFront, isRendering else { return 1 }
        let speed = GM8MacPlayPreferenceKey.fastForwardSpeeds.contains(speed) ? speed : 2000
        return Double(speed) / 1000
    }

    static func title(speed: Int) -> String {
        "×\(speed / 1000)"
    }
}

/// The copies of a GameMaker game's saves, made by the library while it plays.
struct GM8MacSaves {
    let automatic: AutomaticSaveBackup
    let createCopy: @MainActor () async throws -> Void
    /// The game no longer runs and its last save is copied.
    let didEnd: @MainActor () -> Void
}

/// GameMaker games whose thread has not finished, or whose last save is not copied yet.
/// Quitting the app waits for them, so a save the game is writing is not cut short.
@MainActor
enum GM8MacRunningGames {
    private(set) static var count = 0

    static func began() { count += 1 }
    static func ended() { count = max(0, count - 1) }

    static func waitUntilStopped(timeout: Duration) async {
        let deadline = ContinuousClock.now + timeout
        while count > 0, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// Runs one GameMaker 8 game in-process on macOS with FGplay's GM8Runtime.
@MainActor
final class GM8MacPlayerModel: ObservableObject {
    enum Phase: Equatable {
        case preparing
        case rendering
        case finished
        case failed(GameProblemExplanation)
    }

    struct Notice: Equatable {
        let title: String
        let message: String
    }

    @Published private(set) var phase: Phase = .preparing
    @Published private(set) var session: GM8Session?
    /// W A S D as arrows, unless the game or the player wants the letters.
    @Published private(set) var keyRemap: [NSNumber: NSNumber]?
    /// How the picture shows and the counter over it, from the game's settings.
    @Published private(set) var presentation = GamePresentationPreferences.default
    @Published private(set) var hud = PerformanceHUDPreferences.default
    @Published private(set) var pictureSize = CGSize(width: 640, height: 480)
    @Published private(set) var controllerName: String?
    @Published private(set) var isPaused = false
    /// Switched on by ⌘→, R2 or the pause menu. It survives pauses: the game
    /// runs fast again as soon as it runs in front.
    @Published private(set) var isFastForwardOn = false
    /// Fast-forward is running right now (silent).
    @Published private(set) var isRunningFast = false
    /// Something about the player's saves; the game waits until it is read.
    @Published private(set) var notice: Notice?
    var fastForwardSpeed = 2000 {
        didSet { applySpeed() }
    }
    var fastForwardControllerMode = TurboInteractionMode.toggle
    /// The pause menu's cursor moved or chose with the controller.
    var onMenuInput: ((MacMenuInput) -> Void)?
    /// Shows the game's window.
    var bringToFront: () -> Void = {}
    /// What the pause menu says and does.
    let menu = MacPauseMenuModel()
    let toggles = GM8MacKeyToggles()
    private(set) var gameID: UUID?
    private(set) var speedMultiplier = 1.0

    private let controller: GM8MacControllerInput
    private var plan: GameControlPlan?
    private var isFastForwardHeld = false
    /// The game's window has the keyboard.
    private var isInFront = false
    private var started = false
    private(set) var isStopping = false
    private var isTracked = false
    private var saves: GM8MacSaves?
    private var lastWriteFailureAt: ContinuousClock.Instant?
#if DEBUG
    private var frameDumpTask: Task<Void, Never>?
#endif

    init() {
        controller = GM8MacControllerInput(toggles: toggles)
    }

    func start(request: LaunchRequest, saves: GM8MacSaves) {
        guard !started else { return }
        started = true
        gameID = request.gameID
        self.saves = saves
        let directory = request.resolvedRootURL
        let saveDirectory = request.saveLocation.url
        let executable = request.entrypointURL ?? GameMakerExecutable.playableExecutable(in: directory)
        Task { @MainActor [weak self] in
            let result: Result<GM8MacSessionBox, any Error> = await Task.detached(priority: .userInitiated) {
                guard let executable else {
                    return .failure(GM8MacLaunchError.missingExecutable)
                }
                do {
                    // The same SoundFont as the iOS app when a bundled mkxp-z helper carries
                    // one; otherwise the synthesizer uses macOS's own General MIDI bank.
                    let session = try GM8Session(
                        executableURL: executable,
                        gameDirectory: directory,
                        saveDirectory: saveDirectory,
                        soundFontURL: GM8MacPlayerModel.bundledSoundFont()
                    )
                    return .success(GM8MacSessionBox(session, plan: GM8MacControlPlan.plan(executable: executable)))
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self else { return }
            switch result {
            case .failure(let error):
                phase = .failed(GameProblemExplanation(gameMakerError: error.localizedDescription, wasRunning: false))
            case .success(let box):
                let settings = await GM8MacGameSettings.load(for: request.gameID, plan: box.plan)
                guard !isStopping else { return }
                let session = box.session
                session.firstFrameHandler = { [weak self] in
                    Task { @MainActor in
                        guard let self, self.phase == .preparing else { return }
                        self.readPictureSize()
                        self.phase = .rendering
                        self.applySpeed()
                    }
                }
                session.finishHandler = { [weak self] failure in
                    Task { @MainActor in
                        guard let self, !self.isStopping else { return }
                        self.copyLastSave()
                        self.controller.detach()
                        self.phase = failure.map {
                            .failed(GameProblemExplanation(gameMakerError: $0, wasRunning: true))
                        } ?? .finished
                        self.applySpeed()
                    }
                }
                session.writeFailureHandler = { [weak self] isStorageFull in
                    Task { @MainActor in self?.didFailToWrite(isStorageFull: isStorageFull) }
                }
                self.session = session
                plan = box.plan
                let press: (Int32, Bool) -> Void = { [weak session] key, down in
                    if down { session?.keyDown(key) } else { session?.keyUp(key) }
                }
                toggles.press = press
                controller.press = press
                controller.onControllerChanged = { [weak self] name in self?.controllerName = name }
                controller.onFastForward = { [weak self] pressed in self?.fastForwardButton(pressed: pressed) }
                controller.onPauseChord = { [weak self] in self?.setPaused(true) }
                controller.onMenuInput = { [weak self] input in self?.onMenuInput?(input) }
                controller.attach(profile: settings.profile)
                controller.isInFront = isInFront
                use(settings)
                isTracked = true
                GM8MacRunningGames.began()
                saves.automatic.start()
                session.start()
#if DEBUG
                startFrameDumpIfRequested()
#endif
            }
        }
    }

    func stop() {
        guard !isStopping else { return }
        isStopping = true
        controller.detach()
#if DEBUG
        frameDumpTask?.cancel()
#endif
        guard let session else {
            saves?.didEnd()
            return
        }
        // Keeps this model, which the sheet has already let go, until the last save is copied.
        session.stop {
            MainActor.assumeIsolated {
                let copy = self.copyLastSave()
                Task { @MainActor in
                    await copy?.value
                    self.saves?.didEnd()
                }
            }
        }
    }

    /// The settings the player saved, also while the game runs.
    func use(_ settings: GM8MacGameSettings) {
        presentation = settings.presentation
        hud = settings.hud
        controller.use(settings.profile)
        toggles.use(settings.profile.toggledGameMakerKeys)
        keyRemap = MacWASDMovement.gameMakerKeyRemap(plan: plan, profile: settings.profile)
    }

    func readPictureSize() {
        guard let session, session.frameWidth > 0, session.frameHeight > 0 else { return }
        let size = CGSize(width: session.frameWidth, height: session.frameHeight)
        if pictureSize != size { pictureSize = size }
    }

    /// Opens the game again after a failure.
    func retry(request: LaunchRequest) {
        guard case .failed = phase, !isStopping, let saves else { return }
        session = nil
        phase = .preparing
        started = false
        start(request: request, saves: saves)
    }

    /// The game's thread has ended. Quitting FGplay waits for this copy too.
    @discardableResult
    private func copyLastSave() -> Task<Void, Never>? {
        let copy = saves?.automatic.finish()
        guard isTracked else { return copy }
        isTracked = false
        Task { @MainActor in
            await copy?.value
            GM8MacRunningGames.ended()
        }
        return copy
    }

    // MARK: Saves

    private func didFailToWrite(isStorageFull: Bool) {
        // A game can insist on every step; tell it once and not again for a while.
        if let lastWriteFailureAt, ContinuousClock.now - lastWriteFailureAt < .seconds(60) { return }
        lastWriteFailureAt = .now
        show(Notice(
            title: "No se ha podido guardar",
            message: isStorageFull
                ? "No queda espacio en el disco. Tu partida anterior sigue intacta: libera espacio y guarda otra vez antes de salir."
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

    private func applyPause() {
        session?.isPaused = isPaused || notice != nil
    }

    // MARK: Pause and fast-forward

    func setPaused(_ paused: Bool) {
        guard phase == .rendering || !paused, isPaused != paused else { return }
        isPaused = paused
        applyPause()
        controller.isMenuMode = paused
        applySpeed()
    }

    func resumeForPlayer() {
        guard isPaused else { return }
        setPaused(false)
        bringToFront()
    }

    func setFastForward(_ on: Bool) {
        isFastForwardOn = on
        if !on { isFastForwardHeld = false }
        applySpeed()
    }

    func toggleFastForward() {
        setFastForward(!(isFastForwardOn || isFastForwardHeld))
    }

    /// R2: one press switches it on or off, or it runs while held.
    private func fastForwardButton(pressed: Bool) {
        switch fastForwardControllerMode {
        case .toggle:
            if pressed { toggleFastForward() }
        case .hold:
            isFastForwardHeld = pressed
            applySpeed()
        }
    }

    func setInFront(_ inFront: Bool) {
        isInFront = inFront
        controller.isInFront = inFront
        applySpeed()
    }

    private var effectiveMultiplier: Double {
        GM8MacFastForward.multiplier(isOn: isFastForwardOn, isHeld: isFastForwardHeld, isPaused: isPaused,
                                     isInFront: isInFront, isRendering: phase == .rendering,
                                     speed: fastForwardSpeed)
    }

    private func applySpeed() {
        let multiplier = effectiveMultiplier
        speedMultiplier = multiplier
        session?.speedMultiplier = multiplier
        session?.isAudioMuted = multiplier > 1
        if isRunningFast != (multiplier > 1) { isRunningFast = multiplier > 1 }
#if DEBUG
        NSLog("RPGMR_GM8_SPEED x=%.1f muted=%d paused=%d front=%d", multiplier, multiplier > 1, isPaused, isInFront)
#endif
    }

    // MARK: Screenshots

    func takeScreenshot(gameTitle: String, scale: Int) {
        guard menu.screenshotStatus != .saving, let session else { return }
        guard let frame = GM8MacScreenshot.latestFrame(of: session) else {
            menu.screenshotStatus = .failed(GM8MacScreenshot.Failure.noFrame.localizedDescription)
            return
        }
        menu.screenshotStatus = .saving
        Task { @MainActor in
            do {
                let saved = try await Task.detached(priority: .userInitiated) {
                    try GM8MacScreenshot.save(frame, gameTitle: gameTitle, scale: scale)
                }.value
                menu.screenshotStatus = .saved(saved.url, width: saved.width, height: saved.height)
            } catch {
                menu.screenshotStatus = .failed(error.localizedDescription)
            }
        }
    }

    /// The SoundFont the iOS app plays MIDI with (GeneralUser GS). The Mac app
    /// carries it inside each embedded mkxp-z helper.
    nonisolated static func bundledSoundFont(in bundleURL: URL = Bundle.main.bundleURL) -> URL? {
        let resources = bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        let candidates = [resources.appendingPathComponent("GeneralUser-GS.sf2")]
            + ["ruby30", "ruby19", "ruby18"].map {
                resources.appendingPathComponent("MKXP/\($0)/mkxp-z.app/Contents/Game/soundfont.sf2")
            }
        return candidates.first { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

#if DEBUG
    /// Checks without looking at the screen: RPGMR_GM8_FRAME_DUMP_DIR=<folder> writes the
    /// game's latest frame there as frame.png once a second.
    private func startFrameDumpIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["RPGMR_GM8_FRAME_DUMP_DIR"], !path.isEmpty,
              let session else { return }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        frameDumpTask = Task { @MainActor in
            while !Task.isCancelled {
                if let frame = GM8MacScreenshot.latestFrame(of: session) {
                    _ = try? GM8MacScreenshot.writePNG(frame, scale: 1, to: folder.appendingPathComponent("frame.png"))
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
#endif
}

/// Saves GameMaker frames as PNG in Pictures › FGplay 2 › <game>, like the
/// screenshots of RPG Maker games, enlarged by whole factors with no filtering.
enum GM8MacScreenshot {
    static let maximumDimension = 8_192

    struct Frame: Sendable {
        let width: Int
        let height: Int
        /// BGRA, as GM8Runtime presents it.
        let pixels: Data
    }

    struct Saved: Equatable {
        let url: URL
        let width: Int
        let height: Int
    }

    enum Failure: LocalizedError {
        case noFrame
        case tooLarge
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .noFrame: "No se ha podido leer la imagen del juego."
            case .tooLarge: "La captura sería demasiado grande con ese tamaño. Elige uno menor."
            case .writeFailed(let reason): "No se ha podido guardar la captura: \(reason)"
            }
        }
    }

    @MainActor
    static func latestFrame(of session: GM8Session) -> Frame? {
        var frame: Frame?
        session.readLatestFrame { pixels, width, height, _ in
            frame = Frame(width: Int(width), height: Int(height),
                          pixels: Data(bytes: pixels, count: Int(width) * Int(height) * 4))
        }
        return frame
    }

    static func save(_ frame: Frame, gameTitle: String, scale: Int, now: Date = Date()) throws -> Saved {
        let directory = try picturesDirectory(for: gameTitle)
        let destination = uniqueURL(in: directory, name: "\(fileSafe(gameTitle)) \(timestamp(now))")
        return try writePNG(frame, scale: scale, to: destination)
    }

    /// Every game pixel becomes a `scale` × `scale` block.
    @discardableResult
    static func writePNG(_ frame: Frame, scale: Int, to url: URL) throws -> Saved {
        let factor = max(1, scale)
        let width = frame.width * factor, height = frame.height * factor
        guard width <= maximumDimension, height <= maximumDimension else { throw Failure.tooLarge }
        guard let provider = CGDataProvider(data: frame.pixels as CFData),
              let image = CGImage(
                  width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32,
                  bytesPerRow: frame.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                      | CGImageAlphaInfo.noneSkipFirst.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { throw Failure.noFrame }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Written beside the destination and moved in place: a reader never sees half a file.
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).png")
        guard let scaled = context.makeImage(),
              let output = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw Failure.writeFailed("no se pudo crear el archivo") }
        CGImageDestinationAddImage(output, scaled, nil)
        guard CGImageDestinationFinalize(output) else { throw Failure.writeFailed("no se pudo escribir el PNG") }
        do {
            if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw Failure.writeFailed(error.localizedDescription)
        }
        return Saved(url: url, width: width, height: height)
    }

    /// Pictures › FGplay 2 › <game>. `RPGMR_SCREENSHOT_ROOT` replaces
    /// Pictures › FGplay 2 for isolated test runs.
    static func picturesDirectory(for gameTitle: String) throws -> URL {
        let root: URL
        if let override = ProcessInfo.processInfo.environment["RPGMR_SCREENSHOT_ROOT"], !override.isEmpty {
            root = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            guard let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first else {
                throw Failure.writeFailed("no se encuentra la carpeta Imágenes")
            }
            root = pictures.appendingPathComponent("FGplay 2", isDirectory: true)
        }
        let directory = root.appendingPathComponent(fileSafe(gameTitle), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw Failure.writeFailed(error.localizedDescription)
        }
        return directory
    }

    /// "Pokémon Z: Edición/2" → "Pokémon Z- Edición-2".
    static func fileSafe(_ title: String) -> String {
        let cleaned = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "Juego" : cleaned
    }

    /// "2026-10-30 a las 12.34.56", as macOS names its own screenshots.
    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "yyyy-MM-dd 'a las' HH.mm.ss"
        return formatter.string(from: date)
    }

    private static func uniqueURL(in directory: URL, name: String) -> URL {
        var candidate = directory.appendingPathComponent("\(name).png", isDirectory: false)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = directory.appendingPathComponent("\(name) (\(counter)).png", isDirectory: false)
            counter += 1
        }
        return candidate
    }
}

/// Reads which keys a GameMaker game uses, as the iOS app does for its touch
/// buttons: the game's own key table when it has one, else its key checks.
enum GM8MacControlPlan {
    static func plan(executable: URL) -> GameControlPlan? {
        var escapeClosesGame: ObjCBool = true
        var f4TogglesFullscreen: ObjCBool = true
        var usesMouse: ObjCBool = false
        var table: NSDictionary?
        guard let uses = GM8Session.keyUsage(forExecutableURL: executable,
                                             escapeClosesGame: &escapeClosesGame,
                                             f4TogglesFullscreen: &f4TogglesFullscreen,
                                             usesMouse: &usesMouse,
                                             namedKeys: &table) else { return nil }
        var scores: [Int: Int] = [:]
        for (code, score) in uses { scores[code.intValue] = score.intValue }
        var namedKeys: [String: Int] = [:]
        for case let (name as String, code as NSNumber) in table ?? [:] { namedKeys[name] = code.intValue }
        return GameControlAnalyzer.gameMakerPlan(keyScores: scores,
                                                 escapeClosesGame: escapeClosesGame.boolValue,
                                                 f4TogglesFullscreen: f4TogglesFullscreen.boolValue,
                                                 usesMouse: usesMouse.boolValue,
                                                 namedKeys: namedKeys)
    }
}

/// GameMaker games read only the keyboard: each controller button presses the
/// key the game gives a job. A is its confirm key and B its cancel key, Menu its
/// menu key and View Space; X, Y, LB and RB take the next keys it uses while
/// playing, then the iOS defaults (C, V, A, S). The D-pad and the left stick are
/// the arrows. RT is fast-forward and Menu + View pause, as in RPG Maker games.
/// The player changes any of it in the game's settings (`profile`).
struct GM8MacControllerLayout: Equatable {
    enum Control: String, CaseIterable {
        case a, b, x, y, leftShoulder, rightShoulder, menu, options
    }

    private var keys: [Control: GameKeyboardKey] = [:]

    init(plan: GameControlPlan?) {
        let buttons = plan?.buttons ?? GameControlAnalyzer.defaultGameMakerPlan().buttons
        keys[.a] = buttons.first { $0.role == .confirm }?.key ?? .z
        keys[.b] = buttons.first { $0.role == .cancel }?.key ?? .x
        keys[.menu] = buttons.first { $0.role == .menu }?.key ?? .enter
        keys[.options] = .space
        let playable = buttons.filter {
            $0.slot == .ring || $0.key.category == .letters || [.space, .enter, .leftShift, .leftControl].contains($0.key)
        }
        var taken = Set(keys.values)
        var queue: [GameKeyboardKey] = []
        for key in playable.map(\.key) + [.c, .v, .a, .s] where !taken.contains(key) {
            taken.insert(key)
            queue.append(key)
        }
        for (control, key) in zip([Control.x, .y, .leftShoulder, .rightShoulder], queue) {
            keys[control] = key
        }
    }

    func key(for control: Control) -> GameKeyboardKey? {
        keys[control]
    }

    /// Windows virtual-key code GameMaker reads for `key`.
    static func virtualKey(for key: GameKeyboardKey) -> Int32? {
        if key == .numpadEnter { return 13 }
        return virtualKeyCodes[key]
    }

    private static let virtualKeyCodes: [GameKeyboardKey: Int32] = {
        var codes: [GameKeyboardKey: Int32] = [:]
        // The first code that names a key is GameMaker's own (vk_shift is 16, not 160).
        for code in 1...255 {
            if let key = GameControlAnalyzer.virtualKey(code), codes[key] == nil { codes[key] = Int32(code) }
        }
        return codes
    }()
}

struct GM8MacSurface: NSViewRepresentable {
    let session: GM8Session?
    /// No menu covers the game: it takes the keyboard.
    var ownsKeyboard = true
    var keyRemap: [NSNumber: NSNumber]?
    let toggles: GM8MacKeyToggles
    /// Every game pixel takes a whole number of device pixels.
    var usesWholePixels = false

    func makeNSView(context: Context) -> GM8MetalView {
        let view = GM8MetalView(frame: .zero, session: session)
        view.keyRemap = keyRemap
        view.keyHandler = { [toggles] key, down in MainActor.assumeIsolated { toggles.takes(key, down: down) } }
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ view: GM8MetalView, context: Context) {
        if view.session !== session {
            view.session = session
        }
        if view.keyRemap != keyRemap {
            view.keyRemap = keyRemap
        }
        if view.integerScaling != usesWholePixels {
            view.integerScaling = usesWholePixels
        }
        if ownsKeyboard {
            DispatchQueue.main.async {
                if let window = view.window, window.firstResponder !== view { window.makeFirstResponder(view) }
            }
        }
    }
}

/// The library while a GameMaker game plays: the same panel as RPG Maker games,
/// with the game in its own window (`GM8MacGameWindow`).
struct GM8MacPlayerView: View {
    let request: LaunchRequest
    /// The name the library shows (the player's own, or the game's).
    let title: String
    let saves: GM8MacSaves
    let onClose: () -> Void

    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var library: LibraryViewModel
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @StateObject private var model = GM8MacPlayerModel()
    @StateObject private var window = GM8MacGameWindow()
    @AppStorage(GM8MacPlayPreferenceKey.fastForwardSpeed) private var fastForwardSpeed = 2000
    @AppStorage(GM8MacPlayPreferenceKey.fastForwardControllerMode)
    private var controllerModeRaw = TurboInteractionMode.toggle.rawValue
    @AppStorage(GM8MacPlayPreferenceKey.screenshotScale) private var screenshotScale = 1
    @State private var isLaunchOver = false

    var body: some View {
        GM8MacPlayingPanel(
            model: model, menu: model.menu, game: library.games.first { $0.id == request.gameID }, title: title,
            fastForwardSpeed: fastForwardSpeed, actions: actions
        )
        .onAppear {
            applyPreferences()
            connect()
            library.gameMakerPlayer = model
            model.start(request: request, saves: saves)
        }
        .onDisappear {
            model.stop()
            window.close()
        }
        .onChange(of: fastForwardSpeed) { _, _ in applyPreferences() }
        .onChange(of: controllerModeRaw) { _, _ in applyPreferences() }
        .onChange(of: model.phase) { _, phase in
            switch phase {
            case .preparing: break
            case .rendering: showGame()
            // A game the player quits from its own menu goes back to the library.
            case .finished: close()
            case .failed: window.close()
            }
        }
        .onChange(of: model.isPaused) { _, paused in
            if paused { window.bringToFront() } else { model.menu.isConfirmingExit = false }
        }
        .onChange(of: model.presentation) { _, presentation in window.use(presentation) }
    }

    private var actions: MacPlayingActions {
        MacPlayingActions(
            pause: { model.setPaused(true) },
            resume: { model.resumeForPlayer() },
            setSpeed: setSpeed,
            toggleFastForward: { model.toggleFastForward() },
            takePhoto: takeScreenshot,
            openSettings: { openGameSettings(.display) },
            leave: {
                model.menu.isConfirmingExit = true
                model.setPaused(true)
            },
            close: close,
            retry: { model.retry(request: request) },
            launchEnded: {
                isLaunchOver = true
                showGame()
            }
        )
    }

    /// The pause menu, the window's keys and its buttons.
    private func connect() {
        let menu = model.menu
        menu.onResume = { model.resumeForPlayer() }
        menu.onScreenshot = { takeScreenshot() }
        menu.onControls = { openGameSettings(.controller) }
        menu.onSettings = { openGameSettings(.display) }
        menu.onToggleSpeed = { model.toggleFastForward() }
        menu.onSetSpeed = { setSpeed($0) }
        menu.onExit = { close() }
        menu.onBackup = { [saves] in
            guard menu.backupStatus != .saving else { return }
            menu.backupStatus = .saving
            Task { @MainActor in
                do {
                    try await saves.createCopy()
                    menu.backupStatus = .saved
                } catch {
                    menu.backupStatus = .failed(error.localizedDescription)
                }
            }
        }
        model.bringToFront = { window.bringToFront() }
        window.onClose = { close() }
        window.onFocusChange = { model.setInFront($0) }
        window.onShortcut = { shortcut in
            if shortcut == .fullScreen {
                window.toggleFullScreen()
                return true
            }
            // The pause menu has its own keys.
            guard !model.isPaused else { return false }
            switch shortcut {
            case .pause: model.setPaused(true)
            case .fastForward: model.toggleFastForward()
            case .photo: takeScreenshot()
            case .fullScreen: break
            }
            return true
        }
    }

    /// The game's window opens once the cartridge scene has gone into it.
    private func showGame() {
        guard model.phase == .rendering, isLaunchOver, !model.menu.isClosing, !window.isOpen else { return }
        window.open(
            title: title, gameID: request.gameID, picture: model.pictureSize, presentation: model.presentation,
            content: GM8MacGameScreen(
                model: model, appearance: appearance, title: title, saveFolder: request.saveLocation.url
            )
        )
    }

    /// The game stays paused behind its settings.
    private func openGameSettings(_ section: LibraryViewModel.GameExperienceSection) {
        library.selectedGameID = request.gameID
        library.gameExperienceSection = section
        openWindow(id: "game-experience")
        NSApp.activate()
    }

    private func setSpeed(_ speed: Int) {
        if speed != MacPauseSpeed.normal { fastForwardSpeed = speed }
        model.setFastForward(speed != MacPauseSpeed.normal)
    }

    private func applyPreferences() {
        model.fastForwardSpeed = fastForwardSpeed
        model.fastForwardControllerMode = TurboInteractionMode(rawValue: controllerModeRaw) ?? .toggle
    }

    private func takeScreenshot() {
        model.takeScreenshot(gameTitle: title, scale: min(4, max(1, screenshotScale)))
    }

    /// The window goes once the game has ended: it may be writing a save.
    private func close() {
        guard !model.menu.isClosing else { return }
        model.menu.isClosing = true
        model.stop()
        Task { @MainActor in
            await GM8MacRunningGames.waitUntilStopped(timeout: .seconds(5))
            window.close()
            onClose()
        }
    }
}

private struct GM8MacPlayingPanel: View {
    @ObservedObject var model: GM8MacPlayerModel
    @ObservedObject var menu: MacPauseMenuModel
    let game: GameRecord?
    let title: String
    let fastForwardSpeed: Int
    let actions: MacPlayingActions

    var body: some View {
        MacPlayingPanel(
            game: game,
            title: title,
            stage: stage,
            status: status,
            photo: menu.screenshotStatus,
            speeds: GM8MacPlayPreferenceKey.fastForwardSpeeds,
            speed: model.isFastForwardOn ? fastForwardSpeed : MacPauseSpeed.normal,
            entersGame: true,
            actions: actions
        ) { EmptyView() }
    }

    private var stage: MacPlayingStage {
        if menu.isClosing {
            return .closing(detail: "Tus partidas guardadas se quedan como están.")
        }
        return switch model.phase {
        case .preparing: .opening
        case .rendering: model.isPaused ? .paused : .playing
        case .finished: .ended(title: "El juego ha terminado.")
        case .failed(let problem): .failed(problem, isSavedGameIntact: false)
        }
    }

    private var status: String {
        if model.isRunningFast {
            "Va a \(GM8MacFastForward.title(speed: fastForwardSpeed)) y sin sonido."
        } else if model.isFastForwardOn {
            "Irá rápido en cuanto vuelvas a la ventana del juego."
        } else {
            "El juego está en su propia ventana."
        }
    }
}

/// The pause of a GameMaker game: the same menu as in RPG Maker games.
struct GM8MacPauseMenu: View {
    @ObservedObject var model: GM8MacPlayerModel
    @ObservedObject var menu: MacPauseMenuModel
    let title: String
    let saveFolder: URL
    @AppStorage(GM8MacPlayPreferenceKey.fastForwardSpeed) private var fastForwardSpeed = 2000
    @State private var lastSavedAt: Date?

    var body: some View {
        MacPauseScreen(
            title: title,
            rows: [.resume, .photo, .controls] + (menu.onBackup == nil ? [] : [.backup]) + [.settings, .exit],
            speeds: [MacPauseSpeed.normal] + GM8MacPlayPreferenceKey.fastForwardSpeeds,
            speed: model.isFastForwardOn ? fastForwardSpeed : MacPauseSpeed.normal,
            disabledRows: menu.busyRows,
            message: menu.message(lastSavedAt: lastSavedAt),
            isLeaving: $menu.isConfirmingExit,
            isClosing: menu.isClosing,
            connectController: { model.onMenuInput = $0 },
            choose: menu.choose,
            setSpeed: menu.onSetSpeed
        )
        .task {
            lastSavedAt = await Task.detached(priority: .userInitiated) { [saveFolder] in
                MacGameSaveSummary.lastSave(in: saveFolder)
            }.value
        }
    }
}
