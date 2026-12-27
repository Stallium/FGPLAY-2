import AppKit
import PlayerCore
import RGSSRuntimeKit
import SwiftUI

/// A borderless panel that sits exactly over the game's own window, in a
/// window or full screen: the pause menu, the internet question and the
/// "F1" hint show there, over the game, as on iPhone. It lives as long as the
/// game: transparent and click-through while nothing shows, it keeps FGplay
/// present on the game's full-screen Space, so taking the front for the menu
/// never pulls the player off it.
@MainActor
final class MacGameOverlayWindow: ObservableObject {
    enum Content: Equatable {
        case none
        case hint
        case pause
        case consent(destination: String)

        var isInteractive: Bool {
            switch self {
            case .pause, .consent: true
            case .none, .hint: false
            }
        }
    }

    @Published private(set) var content: Content = .none
    /// The paused game's frame, drawn under the menu: whatever FGplay window
    /// comes in front of the game, the player sees the game, dimmed.
    @Published private(set) var snapshot: NSImage?

    private var panel: MacGameOverlayPanel?
    private var processIdentifier: pid_t?
    var isAttached: Bool { panel != nil }
    private var trackingTask: Task<Void, Never>?
    private var hintTask: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?

    func attach<Root: View>(processIdentifier: pid_t, root: Root) {
        guard self.processIdentifier != processIdentifier else { return }
        detach()
        self.processIdentifier = processIdentifier
        let panel = MacGameOverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        let hosting = NSHostingView(rootView: root)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        self.panel = panel
        updateFrame()
        trackingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.updateFrame()
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateFrame() }
        }
    }

    func detach() {
        trackingTask?.cancel()
        trackingTask = nil
        hintTask?.cancel()
        hintTask = nil
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        activationObserver = nil
        panel?.orderOut(nil)
        panel = nil
        processIdentifier = nil
        content = .none
        snapshot = nil
    }

    /// The pause menu, over the paused game's last frame.
    func showPause(session: RGSSLaunchSession) {
        snapshot = nil
        show(.pause)
        guard session.supportsFrameCapture else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fgplay-pause-\(UUID().uuidString).png", isDirectory: false)
        Task { @MainActor [weak self] in
            defer { try? FileManager.default.removeItem(at: url) }
            guard (try? await session.captureFrame(to: url)) != nil,
                  let image = NSImage(contentsOf: url),
                  self?.content == .pause
            else { return }
            self?.snapshot = image
        }
    }

    func showConsent(destination: String) {
        show(.consent(destination: destination))
    }

    /// "F1: menú de FGplay" over the game for a few seconds, without taking
    /// the keyboard or the mouse.
    func showHint(for seconds: Double = 6) {
        guard content == .none else { return }
        show(.hint)
        hintTask?.cancel()
        hintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, self?.content == .hint else { return }
            self?.hide()
        }
    }

    func hide() {
        content = .none
        snapshot = nil
        panel?.ignoresMouseEvents = true
        if panel?.isKeyWindow == true { panel?.resignKey() }
        updateFrame()
    }

    private func show(_ newContent: Content) {
        content = newContent
        updateFrame()
        guard let panel else { return }
        panel.ignoresMouseEvents = !newContent.isInteractive
        panel.orderFrontRegardless()
        guard newContent.isInteractive else { return }
        // The game gives way when it pauses or asks (the engine yields
        // activation). The panel becomes the key window first, on the game's
        // Space, and only then does FGplay activate: activating with another
        // window as key would leave a full-screen game's Space. A few tries
        // while macOS settles.
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        Task { @MainActor [weak self] in
            for _ in 0..<5 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, let panel = self.panel, self.content.isInteractive else { return }
                if NSApp.isActive && panel.isKeyWindow { return }
                panel.makeKeyAndOrderFront(nil)
                NSApp.activate()
            }
        }
    }

    /// Puts the panel over the game window and shows it only while the game
    /// or FGplay is in front.
    private func updateFrame() {
        guard let panel, let processIdentifier else { return }
        guard let placement = MacGameWindowPlacement.current(for: processIdentifier) else {
            panel.alphaValue = 0
            return
        }
        if panel.frame != placement.overlayFrame {
            panel.setFrame(placement.overlayFrame, display: true)
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let gameOrFGplayInFront = front == processIdentifier || front == ProcessInfo.processInfo.processIdentifier
        panel.alphaValue = (content == .none || gameOrFGplayInFront) ? 1 : 0
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

private final class MacGameOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Where the game's window is, from the window server.
struct MacGameWindowPlacement: Equatable {
    /// The game's picture, in AppKit screen coordinates: the window without
    /// its title bar, or the whole screen in full screen.
    var overlayFrame: NSRect
    var isFullScreen: Bool

    /// The largest window of the game, one with a title if there is any. macOS
    /// only tells the titles of other processes to an app allowed to record the
    /// screen, so without that permission none has one.
    static func gameWindow(of processIdentifier: pid_t, in windows: [[String: Any]]) -> CGRect? {
        let candidates = windows.compactMap { window -> (isTitled: Bool, bounds: CGRect)? in
            guard (window[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == processIdentifier,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width > 100, rect.height > 100
            else { return nil }
            return ((window[kCGWindowName as String] as? String)?.isEmpty == false, rect)
        }
        let titled = candidates.filter(\.isTitled)
        return (titled.isEmpty ? candidates : titled).map(\.bounds)
            .max { $0.width * $0.height < $1.width * $1.height }
    }

    static func current(for processIdentifier: pid_t) -> MacGameWindowPlacement? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        guard let bounds = gameWindow(of: processIdentifier, in: windows), let primary = NSScreen.screens.first else { return nil }
        // Window server rectangles start at the top left of the main screen.
        var frame = NSRect(
            x: bounds.minX,
            y: primary.frame.maxY - bounds.maxY,
            width: bounds.width,
            height: bounds.height
        )
        let isFullScreen = NSScreen.screens.contains { $0.frame == frame }
        if !isFullScreen {
            let titleBar = NSWindow.frameRect(
                forContentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                styleMask: [.titled, .closable, .miniaturizable]
            ).height - 100
            frame.size.height = max(frame.height - titleBar, 1)
        }
        return MacGameWindowPlacement(overlayFrame: frame, isFullScreen: isFullScreen)
    }
}

/// What the pause menu does, set by the game panel, and what it reports.
@MainActor
final class MacPauseMenuModel: ObservableObject {
    enum BackupStatus: Equatable {
        case idle
        case saving
        case saved
        case failed(String)
    }

    @Published var screenshotStatus: MacScreenshotStatus = .idle
    @Published var backupStatus: BackupStatus = .idle
    @Published var isConfirmingExit = false
    @Published var isClosing = false

    var onResume: () -> Void = {}
    var onSettings: () -> Void = {}
    var onControls: () -> Void = {}
    /// Nil when the game's saves cannot be copied.
    var onBackup: (() -> Void)?
    var onScreenshot: () -> Void = {}
    var onToggleSpeed: () -> Void = {}
    var onSetSpeed: (Int) -> Void = { _ in }
    var onExit: () -> Void = {}
    var onAnswerConsent: (Bool) -> Void = { _ in }

    func choose(_ row: MacPauseRow) {
        switch row {
        case .resume: onResume()
        case .photo:
            // The hero talks about the latest thing done.
            if backupStatus != .saving { backupStatus = .idle }
            onScreenshot()
        case .controls: onControls()
        case .backup:
            if screenshotStatus != .saving { screenshotStatus = .idle }
            onBackup?()
        case .settings: onSettings()
        case .exit: isConfirmingExit = true
        case .speed: onToggleSpeed()
        case .yes: onExit()
        case .no: isConfirmingExit = false
        }
    }

    /// Rows that wait for something to end.
    var busyRows: Set<MacPauseRow> {
        var rows: Set<MacPauseRow> = []
        if screenshotStatus == .saving { rows.insert(.photo) }
        if backupStatus == .saving { rows.insert(.backup) }
        return rows
    }

    /// What the hero says: the last thing done, or when the game last saved.
    func message(lastSavedAt: Date?) -> MacPauseMessage {
        switch (screenshotStatus, backupStatus) {
        case (.saving, _): .savingPhoto
        case (.saved(_, let width, let height), _): .savedPhoto(width: width, height: height)
        case (.failed(let reason), _): .failure("No ha salido la foto", reason)
        case (.idle, .saving): .savingBackup
        case (.idle, .saved): .savedBackup
        case (.idle, .failed(let reason)): .failure("No se ha podido copiar", reason)
        case (.idle, .idle): .rest(lastSavedAt: lastSavedAt)
        }
    }
}

/// Everything the overlay panel draws.
struct MacGameOverlayContent: View {
    @ObservedObject var overlay: MacGameOverlayWindow
    @ObservedObject var session: RGSSLaunchSession
    @ObservedObject var menu: MacPauseMenuModel
    let title: String
    let appearance: AppAppearancePreferences

    var body: some View {
        ZStack {
            switch overlay.content {
            case .none:
                Color.clear
            case .hint:
                MacPlayHint()
            case .pause:
                Color.black
                if let snapshot = overlay.snapshot {
                    Image(nsImage: snapshot)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .accessibilityHidden(true)
                }
                MacGameDimming()
                MacPauseOverlayMenu(session: session, menu: menu, title: title)
            case .consent(let destination):
                MacGameDimming()
                MacConsentOverlay(title: title, destination: destination, menu: menu)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fgAppearance(appearance)
    }
}

/// The dusk that falls on a game while a window is in front of it.
struct MacGameDimming: View {
    var body: some View {
        Color(rgb: 0x1D1B45).opacity(0.55).accessibilityHidden(true)
    }
}

/// The pause of an RPG Maker game.
struct MacPauseOverlayMenu: View {
    @ObservedObject var session: RGSSLaunchSession
    @ObservedObject var menu: MacPauseMenuModel
    let title: String

    @AppStorage(MacFastForwardPreferenceKey.speed) private var speedRaw = GameTimeScale.x200.rawValue
    @StateObject private var gamepad = MacMenuGamepad()
    @State private var lastSavedAt: Date?

    var body: some View {
        MacPauseScreen(
            title: title,
            rows: [.resume, .photo, .controls, .backup, .settings, .exit],
            speeds: [MacPauseSpeed.normal] + session.fastForwardSpeeds.map(\.rawValue),
            speed: session.isFastForwardOn ? fastSpeed : MacPauseSpeed.normal,
            disabledRows: menu.busyRows.union(session.supportsFrameCapture ? [] : [.photo]),
            message: menu.message(lastSavedAt: lastSavedAt),
            isLeaving: $menu.isConfirmingExit,
            isClosing: menu.isClosing,
            connectController: gamepad.connect,
            choose: menu.choose,
            setSpeed: menu.onSetSpeed
        )
        .task {
            let folder = session.request.saveLocation.url
            lastSavedAt = await Task.detached(priority: .userInitiated) {
                MacGameSaveSummary.lastSave(in: folder)
            }.value
        }
    }

    private var fastSpeed: Int {
        session.fastForwardSpeeds.contains { $0.rawValue == speedRaw } ? speedRaw : GameTimeScale.x200.rawValue
    }
}

/// "¿Conectar a internet?" over the game, which waits for the answer.
struct MacConsentOverlay: View {
    let title: String
    let destination: String
    @ObservedObject var menu: MacPauseMenuModel
    @StateObject private var gamepad = MacMenuGamepad()

    var body: some View {
        MacGameQuestion(
            message: MacPauseMessage(
                title: "¿Conectar a internet?",
                text: "«\(title)» quiere conectarse a \(destination) para usar sus funciones online."
            ),
            note: "FGplay recordará tu respuesta para este juego; puedes cambiarla en sus ajustes, en «Internet».",
            yes: "Permitir",
            no: "No permitir",
            connectController: gamepad.connect,
            answer: { menu.onAnswerConsent($0) }
        )
    }
}

/// A question over a game, with its two answers.
struct MacGameQuestion: View {
    let message: MacPauseMessage
    let note: String
    let yes: String
    let no: String
    let connectController: (((MacMenuInput) -> Void)?) -> Void
    let answer: (Bool) -> Void
    @State private var isYes = true
    @FocusState private var hasFocus: Bool

    var body: some View {
        GeometryReader { proxy in
            let layout = MacPauseLayout(size: proxy.size)
            FGWindow(title: "Internet", tab: FG.sky, padding: EdgeInsets(top: 12, leading: 12, bottom: 16, trailing: 14)) {
                HStack(alignment: .top, spacing: 14) {
                    if layout.showsPortrait { MacHeroPortrait() }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(message.title).fgText(.body, bold: true).accessibilityAddTraits(.isHeader)
                        Text(message.text).fgText(.body)
                        Text(note).fgText(.small).foregroundStyle(FG.inkSoft)
                        HStack(spacing: 10) {
                            choice(yes, isYes: true)
                            choice(no, isYes: false)
                        }
                        .padding(.top, 8)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 560)
            .padding(16)
            .frame(width: proxy.size.width / layout.scale, height: proxy.size.height / layout.scale)
            .scaleEffect(layout.scale)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($hasFocus)
        .onAppear {
            hasFocus = true
            connectController { input in
                switch input {
                case .up, .left: isYes = true
                case .down, .right: isYes = false
                case .select: answer(isYes)
                case .back: answer(false)
                }
            }
        }
        .onDisappear { connectController(nil) }
        .onKeyPress(keys: [.leftArrow, .upArrow]) { _ in isYes = true; return .handled }
        .onKeyPress(keys: [.rightArrow, .downArrow]) { _ in isYes = false; return .handled }
        .onKeyPress(.return) { answer(isYes); return .handled }
        .onKeyPress(.space) { answer(isYes); return .handled }
        .onKeyPress(.escape) { answer(false); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func choice(_ title: String, isYes value: Bool) -> some View {
        Button { answer(value) } label: {
            Text(title).fgText(.body, bold: true).lineLimit(1).minimumScaleFactor(0.7)
        }
        .buttonStyle(FGPixelButtonStyle(face: isYes == value ? .sun : .paper, fullWidth: true, horizontalPadding: 8))
        .focusable(false)
        .onHover { if $0 { isYes = value } }
    }
}

/// The first games: a reminder of the key that opens FGplay's menu.
struct MacPlayHint: View {
    var body: some View {
        VStack {
            Spacer()
            Text("F1: menú de FGplay")
                .fgText(.body, bold: true)
                .foregroundStyle(Color(rgb: 0xFFF6DF))
                .shadow(color: Color(rgb: 0x5E3430), radius: 0, x: fgPixel, y: fgPixel)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(FGWoodBoard())
                .padding(.bottom, 18)
        }
        .allowsHitTesting(false)
    }
}

/// How many times the "F1" hint has shown; it stops after a few games.
enum MacPlayHintPreference {
    static let storageKey = "mac.playHint.shownCount"
    static let maximumShows = 3

    static func takeShow(defaults: UserDefaults = .standard) -> Bool {
        let shown = defaults.integer(forKey: storageKey)
        guard shown < maximumShows else { return false }
        defaults.set(shown + 1, forKey: storageKey)
        return true
    }
}
