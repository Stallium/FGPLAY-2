import AppKit
import CompatibilityKit
import GM8Runtime
import PlayerCore
import SwiftUI

/// The keys FGplay keeps for itself in a game's window, the same as the engine
/// of RPG Maker games. None of them reaches the game.
enum GM8MacHostShortcut: Equatable {
    case pause, fastForward, photo, fullScreen

    static let f1: UInt16 = 122

    init?(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) {
        switch (keyCode, modifiers.intersection([.command, .option, .control, .shift])) {
        case (Self.f1, let held) where !held.contains(.command): self = .pause
        case (36, .option), (76, .option): self = .fullScreen // Return
        case (124, .command): self = .fastForward // →
        case (_, .command):
            switch characters?.lowercased() {
            case "p": self = .pause
            case "s": self = .photo
            default: return nil
            }
        default: return nil
        }
    }
}

/// A game's window as the player left it.
struct GM8MacWindowPlace: Codable, Equatable {
    var frame: CGRect
    /// The settings it had: choosing another size there counts again.
    var scale: GamePresentationScale
    var aspect: GamePresentationAspect

    static func key(for gameID: UUID) -> String { "mac.gameWindow.\(gameID.uuidString)" }

    static func load(for gameID: UUID, from defaults: UserDefaults) -> GM8MacWindowPlace? {
        defaults.data(forKey: key(for: gameID)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    func save(for gameID: UUID, to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(for: gameID)) }
    }

    static func forget(_ gameID: UUID, in defaults: UserDefaults) {
        defaults.removeObject(forKey: key(for: gameID))
    }
}

/// Where a game's window opens and how big.
enum GM8MacWindowLayout {
    static let minimumContentSize = CGSize(width: 320, height: 180)

    /// The rule of the engine of RPG Maker games: the picture in the chosen
    /// shape, a whole number of times, as big as it fits.
    static func contentSize(
        picture: CGSize, presentation: GamePresentationPreferences, screen: CGSize
    ) -> CGSize {
        let height = max(picture.height, 1)
        let ratio = presentation.aspect.ratio(
            originalSize: PresentationSize(width: max(picture.width, 1), height: height)
        )
        let width = (height * ratio).rounded()
        let largest = Int(min(screen.width / width, max(screen.height - 72, height) / height))
        let limit = min(max(largest, 1), 4)
        let scale = CGFloat(min(presentation.scale.multiplier ?? limit, limit))
        return CGSize(
            width: max(width * scale, minimumContentSize.width), height: max(height * scale, minimumContentSize.height)
        )
    }

    /// Where the player left it while its title bar is still on a screen, or
    /// centred on the first one. `size` is the window's when none was left.
    static func frame(
        size: CGSize, place: GM8MacWindowPlace?, presentation: GamePresentationPreferences, screens: [CGRect]
    ) -> CGRect {
        guard let main = screens.first else { return CGRect(origin: .zero, size: size) }
        guard let place else { return centred(size, in: main) }
        let keepsSize = place.scale == presentation.scale && place.aspect == presentation.aspect
        let left = place.frame
        let titleBar = CGRect(x: left.minX, y: left.maxY - 28, width: left.width, height: 28)
        guard let screen = screens.first(where: { $0.intersection(titleBar).width >= 80 }) else {
            return centred(keepsSize ? left.size : size, in: main)
        }
        guard !keepsSize else { return left }
        return resized(left, to: size, in: screen)
    }

    /// Grows or shrinks around its title bar, without leaving the screen.
    static func resized(_ frame: CGRect, to size: CGSize, in screen: CGRect) -> CGRect {
        let width = min(size.width, screen.width), height = min(size.height, screen.height)
        return CGRect(
            x: min(max(frame.midX - width / 2, screen.minX), screen.maxX - width),
            y: min(max(frame.maxY - height, screen.minY), screen.maxY - height),
            width: width, height: height
        )
    }

    private static func centred(_ size: CGSize, in screen: CGRect) -> CGRect {
        let width = min(size.width, screen.width), height = min(size.height, screen.height)
        return CGRect(
            x: (screen.midX - width / 2).rounded(), y: (screen.midY - height / 2).rounded(),
            width: width, height: height
        )
    }
}

/// The window of a GameMaker game, with the same life as the one an RPG Maker
/// game opens: it moves, changes size, is put away and goes full screen on
/// its own, while the library stays behind.
@MainActor
final class GM8MacGameWindow: NSObject, ObservableObject, NSWindowDelegate {
    /// The red button or ⌘W.
    var onClose: () -> Void = {}
    /// It has the keyboard, or no longer has it.
    var onFocusChange: (Bool) -> Void = { _ in }
    /// False leaves the key to whatever the window shows.
    var onShortcut: (GM8MacHostShortcut) -> Bool = { _ in false }

    private let defaults: UserDefaults
    private var window: Window?
    private var gameID: UUID?
    private var picture = CGSize.zero
    private var presentation = GamePresentationPreferences.default
    /// The window outside full screen.
    private var frame = CGRect.zero

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var isOpen: Bool { window != nil }

    func open(
        title: String, gameID: UUID, picture: CGSize, presentation: GamePresentationPreferences, content: some View
    ) {
        close()
        self.gameID = gameID
        self.picture = picture
        self.presentation = presentation
        let window = Window(
            contentRect: CGRect(origin: .zero, size: GM8MacWindowLayout.minimumContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        window.title = title
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = GM8MacWindowLayout.minimumContentSize
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.acceptsMouseMovedEvents = true
        window.onShortcut = { [weak self] in self?.onShortcut($0) ?? false }
        let hosting = NSHostingView(rootView: content.ignoresSafeArea())
        // The window's size is the player's, never the content's.
        hosting.sizingOptions = []
        window.contentView = hosting
        window.identifier = NSUserInterfaceItemIdentifier("mac.game.window")
        let screens = Self.screens
        window.setFrame(
            GM8MacWindowLayout.frame(
                size: size(of: window, on: screens.first), place: .load(for: gameID, from: defaults),
                presentation: presentation, screens: screens
            ),
            display: false
        )
        frame = window.frame
        window.delegate = self
        self.window = window
        window.makeKeyAndOrderFront(nil)
        if presentation.isFullScreen { window.toggleFullScreen(nil) }
    }

    /// The library is behind: whatever screen the game was on comes back.
    func close() {
        guard let window, let gameID else { return }
        self.window = nil
        GM8MacWindowPlace(frame: frame, scale: presentation.scale, aspect: presentation.aspect)
            .save(for: gameID, to: defaults)
        window.delegate = nil
        window.close()
        window.contentView = nil
    }

    func bringToFront() {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func toggleFullScreen() {
        window?.toggleFullScreen(nil)
    }

    /// The settings changed while the game is open. What the player did by
    /// hand stays unless the setting itself is another.
    func use(_ next: GamePresentationPreferences) {
        let last = presentation
        presentation = next
        guard let window else { return }
        let isFullScreen = window.styleMask.contains(.fullScreen)
        if next.scale != last.scale || next.aspect != last.aspect, !isFullScreen {
            if let screen = window.screen?.visibleFrame ?? Self.screens.first {
                let size = size(of: window, on: screen)
                window.setFrame(GM8MacWindowLayout.resized(frame, to: size, in: screen), display: true, animate: true)
            }
        }
        if next.isFullScreen != last.isFullScreen, next.isFullScreen != isFullScreen { window.toggleFullScreen(nil) }
    }

    /// The window for the size the settings ask for.
    private func size(of window: NSWindow, on screen: CGRect?) -> CGSize {
        let content = GM8MacWindowLayout.contentSize(
            picture: picture, presentation: presentation, screen: screen?.size ?? CGSize(width: 1_280, height: 800)
        )
        return window.frameRect(forContentRect: CGRect(origin: .zero, size: content)).size
    }

    private static var screens: [CGRect] {
        let main = NSScreen.main
        return ([main].compactMap { $0 } + NSScreen.screens.filter { $0 != main }).map(\.visibleFrame)
    }

    // MARK: NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // The game ends first: it may be writing a save.
        onClose()
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) { onFocusChange(true) }
    func windowDidResignKey(_ notification: Notification) { onFocusChange(false) }
    func windowDidMove(_ notification: Notification) { rememberFrame() }
    func windowDidResize(_ notification: Notification) { rememberFrame() }

    private var isChangingFullScreen = false
    func windowWillEnterFullScreen(_ notification: Notification) { isChangingFullScreen = true }
    func windowDidEnterFullScreen(_ notification: Notification) { isChangingFullScreen = false }
    func windowWillExitFullScreen(_ notification: Notification) { isChangingFullScreen = true }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { isChangingFullScreen = false }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { isChangingFullScreen = false }
    func windowDidExitFullScreen(_ notification: Notification) {
        isChangingFullScreen = false
        rememberFrame()
    }

    private func rememberFrame() {
        guard let window, !isChangingFullScreen, !window.styleMask.contains(.fullScreen) else { return }
        frame = window.frame
    }

    private final class Window: NSWindow {
        var onShortcut: (GM8MacHostShortcut) -> Bool = { _ in false }

        override func sendEvent(_ event: NSEvent) {
            if event.type == .keyDown || event.type == .keyUp, takes(event) { return }
            super.sendEvent(event)
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            event.type == .keyDown && takes(event) || super.performKeyEquivalent(with: event)
        }

        /// Held keys count once. A release goes on to the game, which may have
        /// seen that key pressed before Command was; F1 it never sees.
        private func takes(_ event: NSEvent) -> Bool {
            guard let shortcut = GM8MacHostShortcut(
                keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: event.modifierFlags
            ) else { return false }
            guard event.type == .keyDown else { return event.keyCode == GM8MacHostShortcut.f1 }
            return event.isARepeat || onShortcut(shortcut)
        }
    }
}

/// Everything in a GameMaker game's window: the picture in the shape the
/// settings ask for, the counter, the "F1" hint and the pause menu.
struct GM8MacGameScreen: View {
    @ObservedObject var model: GM8MacPlayerModel
    @ObservedObject var appearance: AppAppearancePreferencesStore
    let title: String
    let saveFolder: URL

    @State private var showsHint = false

    var body: some View {
        GeometryReader { proxy in
            let geometry = PresentationGeometry.calculate(
                container: PresentationSize(width: proxy.size.width, height: proxy.size.height),
                logicalSize: PresentationSize(width: model.pictureSize.width, height: model.pictureSize.height),
                preferences: model.presentation
            )
            ZStack(alignment: .topLeading) {
                Color.black
                picture(geometry)
                if model.hud.isEnabled {
                    GM8MacCounter(model: model, hud: model.hud)
                        .frame(
                            width: model.hud.constrainsViewport ? geometry.viewport.size.width : proxy.size.width,
                            height: model.hud.constrainsViewport ? geometry.viewport.size.height : proxy.size.height,
                            alignment: model.hud.position.alignment
                        )
                        .offset(
                            x: model.hud.constrainsViewport ? geometry.viewport.origin.x : 0,
                            y: model.hud.constrainsViewport ? geometry.viewport.origin.y : 0
                        )
                        .allowsHitTesting(false)
                }
                if model.isPaused {
                    MacGameDimming()
                    GM8MacPauseMenu(model: model, menu: model.menu, title: title, saveFolder: saveFolder)
                } else if showsHint {
                    MacPlayHint().frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
        }
        .fgAppearance(appearance.preferences)
        .alert(
            model.notice?.title ?? "",
            isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.dismissNotice() } })
        ) {
            Button("Seguir") { model.dismissNotice() }
        } message: {
            Text(model.notice?.message ?? "")
        }
        .task {
            // Rooms can change the size of the picture.
            while !Task.isCancelled {
                model.readPictureSize()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        .task {
            guard MacPlayHintPreference.takeShow() else { return }
            showsHint = true
            try? await Task.sleep(for: .seconds(6))
            showsHint = false
        }
    }

    /// The view is as big as the whole picture; what "Rellenar" leaves out of
    /// the chosen shape is cut.
    private func picture(_ geometry: PresentationGeometry) -> some View {
        GM8MacSurface(
            session: model.session, ownsKeyboard: !model.isPaused, keyRemap: model.keyRemap, toggles: model.toggles,
            usesWholePixels: model.presentation.mode == .wholePixels
        )
        .frame(width: geometry.framebuffer.size.width, height: geometry.framebuffer.size.height)
        .frame(width: geometry.viewport.size.width, height: geometry.viewport.size.height)
        .clipped()
        .contentShape(Rectangle())
        .offset(x: geometry.viewport.origin.x, y: geometry.viewport.origin.y)
    }
}

private extension PerformanceHUDPosition {
    var alignment: Alignment {
        switch self {
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        }
    }
}

/// What the counter says, in the words and the order of RPG Maker games.
struct GM8MacCounterReading: Equatable {
    var framesPerSecond = 0.0
    var targetFramesPerSecond = 0
    var processorShare = 0.0
    var memory: UInt64 = 0
    var peakMemory: UInt64 = 0
    var playedSeconds = 0

    func text(mode: PerformanceHUDMode, picture: CGSize, controllerName: String?) -> String {
        let milliseconds = framesPerSecond > 0 ? 1_000 / framesPerSecond : 0
        let first = String(
            format: "FPS %d/%d   %.2f ms   CPU %.0f%%   RAM %.0f MB",
            Int(framesPerSecond.rounded()), targetFramesPerSecond, milliseconds, processorShare, Self.megabytes(memory)
        )
        guard mode == .detailed else { return first }
        return first + "\n" + String(
            format: "Pico RAM %.0f MB   Duración %02d:%02d:%02d\nResolución %dx%d   Presentación Metal\nGameMaker 8   Mando ",
            Self.megabytes(peakMemory), playedSeconds / 3_600, playedSeconds / 60 % 60, playedSeconds % 60,
            Int(picture.width), Int(picture.height)
        ) + (controllerName ?? "teclado")
    }

    private static func megabytes(_ bytes: UInt64) -> Double { Double(bytes) / 1_048_576 }
}

/// Reads the game's pace and what FGplay uses with it.
@MainActor
private final class GM8MacMeter: ObservableObject {
    @Published private(set) var reading = GM8MacCounterReading()
    private let start = ContinuousClock.now
    private var last: (time: ContinuousClock.Instant, frames: UInt64, processor: Double)?

    func read(_ session: GM8Session, speed: Double) {
        let now = ContinuousClock.now
        let frames = session.frameSerial, processor = Self.processorSeconds(), memory = Self.memory()
        var next = reading
        if let last {
            let seconds = (now - last.time) / .seconds(1)
            if seconds > 0 {
                next.framesPerSecond = Double(frames &- last.frames) / seconds
                next.processorShare = max(processor - last.processor, 0) / seconds * 100
            }
        }
        last = (now, frames, processor)
        next.targetFramesPerSecond = Int((Double(session.stepRate) * speed).rounded())
        next.memory = memory
        next.peakMemory = max(next.peakMemory, memory)
        next.playedSeconds = Int((now - start) / .seconds(1))
        reading = next
    }

    private static func processorSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        func seconds(_ value: timeval) -> Double { Double(value.tv_sec) + Double(value.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    private static func memory() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.resident_size : 0
    }
}

/// The counter over the picture, drawn like the one of RPG Maker games.
private struct GM8MacCounter: View {
    @ObservedObject var model: GM8MacPlayerModel
    let hud: PerformanceHUDPreferences
    @StateObject private var meter = GM8MacMeter()

    var body: some View {
        Text(meter.reading.text(mode: hud.mode, picture: model.pictureSize, controllerName: model.controllerName))
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(.white)
            .lineLimit(hud.mode == .detailed ? 4 : 1)
            .minimumScaleFactor(0.4)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(white: 0.04).opacity(0.88), in: RoundedRectangle(cornerRadius: 9))
            .opacity(hud.opacity)
            .padding(12)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("mac.game.counter")
            .task(id: hud.interval) {
                while !Task.isCancelled {
                    if let session = model.session { meter.read(session, speed: model.speedMultiplier) }
                    try? await Task.sleep(for: .seconds(hud.interval.rawValue))
                }
            }
    }
}
