import AppKit
import CompatibilityKit
import PlayerCore
import RGSSRuntimeKit
import SwiftUI

/// App-wide fast-forward preferences (UserDefaults keys used with `@AppStorage`).
enum MacFastForwardPreferenceKey {
    /// `GameTimeScale` raw value: ×2, ×3 or ×4.
    static let speed = "mac.fastForward.speed"
    /// `TurboInteractionMode` raw value for R2: toggle or hold.
    static let controllerMode = "mac.fastForward.controllerMode"
}

/// The main window while an RPG Maker game runs in its own window: the hero
/// plays on the television in the valley, with the pause, the speed, photos
/// and settings at hand.
struct MacGamePlayerPanel: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var model: LibraryViewModel
    @ObservedObject var session: RGSSLaunchSession
    let closeSession: () async -> Void
    let retry: () async -> Void

    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false
    @AppStorage(MacFastForwardPreferenceKey.speed) private var speedRaw = GameTimeScale.x200.rawValue
    @AppStorage(MacFastForwardPreferenceKey.controllerMode)
    private var controllerModeRaw = TurboInteractionMode.toggle.rawValue
    @AppStorage(MacScreenshotScale.storageKey) private var screenshotScaleRaw = MacScreenshotScale.native.rawValue

    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @State private var isClosing = false
    @State private var isShowingDiagnostics = false
    /// The pause menu, the internet question and the "F1" hint show over
    /// the game's own window (`MacGameOverlayWindow`), not in this one.
    @StateObject private var overlay = MacGameOverlayWindow()
    @StateObject private var pauseMenu = MacPauseMenuModel()

    var body: some View {
        MacPlayingPanel(
            game: model.games.first { $0.id == session.request.gameID },
            title: gameTitle,
            stage: stage,
            status: status,
            photo: pauseMenu.screenshotStatus,
            canTakePhotos: session.supportsFrameCapture,
            speeds: session.fastForwardSpeeds.map(\.rawValue),
            speed: session.isFastForwardOn ? effectiveSpeed.rawValue : MacPauseSpeed.normal,
            hint: shortcutsHint,
            actions: actions
        ) {
            if developerMode {
                Button("Detalles técnicos…") { isShowingDiagnostics = true }
                    .buttonStyle(FGChipStyle(isSelected: false))
            }
        }
        .onAppear {
            applyPreferences()
            configurePauseMenu()
        }
        .onChange(of: speedRaw) { _, _ in applyPreferences() }
        .onChange(of: controllerModeRaw) { _, _ in applyPreferences() }
        .task(id: session.isRuntimeReadyForHostTimeScale) { attachOverlay() }
        .onChange(of: session.isRuntimePaused) { _, paused in
            if paused {
                attachOverlay()
                overlay.showPause(session: session)
            } else {
                pauseMenu.isConfirmingExit = false
                if overlay.content == .pause { overlay.hide() }
            }
        }
        .onChange(of: session.pendingNetworkConsentDestination) { _, destination in
            if let destination, session.helperCapabilities.contains(RGSSLaunchSession.networkConsentYieldCapability) {
                attachOverlay()
                overlay.showConsent(destination: destination)
            } else if destination == nil, case .consent = overlay.content {
                overlay.hide()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rgssRuntimeScreenshotRequested)) { notification in
            guard notification.object as? UUID == session.request.gameID else { return }
            takeScreenshot()
        }
        .onReceive(session.$state) { state in
            // A game the player quits from its own menu goes back to the library.
            if case .exited(code: 0) = state, !isClosing { close() }
        }
        .onDisappear { overlay.detach() }
        .sheet(isPresented: $isShowingDiagnostics) {
            MacRuntimeDiagnosticsView(session: session)
        }
    }

    // MARK: - States

    private var stage: MacPlayingStage {
        if isClosing || isShuttingDown || isStopping {
            .closing(
                detail: session.shutdownProgress.stage == .idle
                    ? "Tus partidas guardadas se quedan como están."
                    : session.shutdownProgress.message
            )
        } else if let problem = session.problem {
            .failed(problem, isSavedGameIntact: session.isSavedGameIntact)
        } else if let message = finishedMessage {
            .ended(title: message)
        } else if session.pendingNetworkConsentDestination != nil {
            .asking
        } else if case .stalled = session.state {
            // Only before its first picture, and it may still arrive.
            .delayed
        } else if !session.isRuntimeReadyForHostTimeScale {
            .opening
        } else if session.isRuntimePaused {
            .paused
        } else {
            .playing
        }
    }

    private var isStopping: Bool {
        if case .stopping = session.state { return true }
        return false
    }

    private var isShuttingDown: Bool {
        switch session.shutdownProgress.stage {
        case .idle, .completed, .failed: false
        default: true
        }
    }

    /// Why the game is no longer running, or nil while it runs.
    private var finishedMessage: String? {
        switch session.state {
        case .exited(let code):
            return code == 0
                ? "El juego se ha cerrado."
                : "El juego se ha cerrado de forma inesperada (código \(code))."
        case .failed(let message):
            return message
        case .idle, .launching, .running, .stalled, .stopping:
            return nil
        }
    }

    private var gameTitle: String {
        model.customDisplayNames[session.request.gameID] ?? session.request.gameTitle
    }

    // MARK: - Playing

    /// A notice, the speed or where the game is.
    private var status: String {
        if let notice = session.playerNotice {
            notice
        } else if session.effectiveRuntimeTimeScale != .normal {
            "Va a \(session.effectiveRuntimeTimeScale.displayName) y sin sonido."
        } else if session.isFastForwardOn {
            "Irá rápido en cuanto vuelvas a la ventana del juego."
        } else {
            "El juego está en su propia ventana."
        }
    }

    private var actions: MacPlayingActions {
        MacPlayingActions(
            pause: { session.pauseRuntimeForSettings() },
            resume: resume,
            setSpeed: setSpeed,
            toggleFastForward: { session.toggleFastForward() },
            takePhoto: takeScreenshot,
            openSettings: openSettings,
            leave: {
                pauseMenu.isConfirmingExit = true
                session.pauseRuntimeForSettings()
            },
            close: close,
            retry: { Task { @MainActor in await retry() } }
        )
    }

    private func setSpeed(_ speed: Int) {
        guard speed != MacPauseSpeed.normal else { return session.setFastForward(false) }
        speedRaw = speed
        session.setFastForward(true)
    }

    private var effectiveSpeed: GameTimeScale {
        let chosen = GameTimeScale(rawValue: speedRaw) ?? .x200
        return session.fastForwardSpeeds.contains(chosen) ? chosen : .x200
    }

    private var shortcutsHint: String {
        session.helperCapabilities.contains(RGSSLaunchSession.hostShortcutsCapability)
            ? MacPlayingShortcuts.hint
            : MacPlayingShortcuts.hint(keys: "F1 para la pausa")
    }

    // MARK: - Actions

    private func resume() {
        pauseMenu.isConfirmingExit = false
        overlay.hide()
        session.resumeForPlayer()
    }

    private func openSettings() {
        openGameSettings(.display)
    }

    /// Ajustes and Controles from the pause menu: the game stays paused, and
    /// the menu steps aside for the settings window.
    private func openGameSettings(_ section: LibraryViewModel.GameExperienceSection) {
        if overlay.content == .pause { overlay.hide() }
        model.selectedGameID = session.request.gameID
        model.gameExperienceSection = section
        openWindow(id: "game-experience")
        NSApp.activate()
    }

    /// The pause menu's buttons; the menu draws itself in the overlay.
    private func configurePauseMenu() {
        pauseMenu.onResume = { resume() }
        pauseMenu.onSettings = { openGameSettings(.display) }
        pauseMenu.onControls = { openGameSettings(.controller) }
        pauseMenu.onBackup = { createBackup() }
        pauseMenu.onScreenshot = { takeScreenshot() }
        pauseMenu.onToggleSpeed = { session.toggleFastForward() }
        pauseMenu.onSetSpeed = { setSpeed($0) }
        pauseMenu.onExit = { exit() }
        pauseMenu.onAnswerConsent = { allowed in
            session.answerNetworkConsent(allowed: allowed)
            overlay.hide()
            session.bringRuntimeToFront()
        }
    }

    private func attachOverlay() {
        guard let processIdentifier = session.runtimeProcessIdentifier else { return }
        let firstTime = !overlay.isAttached
        overlay.attach(
            processIdentifier: processIdentifier,
            root: MacGameOverlayContent(
                overlay: overlay,
                session: session,
                menu: pauseMenu,
                title: gameTitle,
                appearance: appearance.preferences
            )
        )
        if firstTime, session.isRuntimeReadyForHostTimeScale, !session.isRuntimePaused,
           MacPlayHintPreference.takeShow() {
            overlay.showHint()
        }
    }

    /// "Copia": a manual copy of the game's saves, as on iPhone.
    private func createBackup() {
        guard pauseMenu.backupStatus != .saving else { return }
        pauseMenu.backupStatus = .saving
        let request = session.request
        let title = gameTitle
        Task { @MainActor in
            do {
                try await model.createManualSaveCopy(for: request, title: title)
                pauseMenu.backupStatus = .saved
            } catch {
                pauseMenu.backupStatus = .failed(error.localizedDescription)
            }
        }
    }

    private func exit() {
        guard !isClosing else { return }
        isClosing = true
        pauseMenu.isClosing = true
        session.setFastForward(false)
        Task { @MainActor in
            await closeSession()
            isClosing = false
            pauseMenu.isClosing = false
        }
    }

    private func close() {
        Task { @MainActor in await closeSession() }
    }

    private func applyPreferences() {
        session.fastForwardSpeed = GameTimeScale(rawValue: speedRaw) ?? .x200
        session.fastForwardControllerMode = TurboInteractionMode(rawValue: controllerModeRaw) ?? .toggle
    }

    private func takeScreenshot() {
        guard pauseMenu.screenshotStatus != .saving else { return }
        guard session.supportsFrameCapture else {
            pauseMenu.screenshotStatus = .failed(RuntimeFrameCaptureError.unsupported.errorDescription ?? "")
            return
        }
        pauseMenu.screenshotStatus = .saving
        let scale = MacScreenshotScale(rawValue: screenshotScaleRaw) ?? .native
        let title = gameTitle
        Task { @MainActor in
            do {
                let saved = try await MacGameScreenshot.save(from: session, gameTitle: title, scale: scale)
                pauseMenu.screenshotStatus = .saved(saved.url, width: saved.width, height: saved.height)
            } catch {
                pauseMenu.screenshotStatus = .failed(error.localizedDescription)
            }
        }
    }
}

/// Hands the view's window to SwiftUI state once it is in one.
struct MacWindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(nsView.window) }
    }
}

/// The television in the valley, with the hero playing in front of it.
struct MacPlayerTelevision: View {
    let game: GameRecord?
    let stage: MacPlayingStage
    /// A moment of snow before the picture; the cartridge scene had its own.
    let tunesIn: Bool

    @StateObject private var actors = FGStage()
    @Environment(\.fgLandscape) private var hour

    /// Only snow comes in before the game and after it.
    private var hasPicture: Bool { (stage == .playing || stage == .paused) && game?.iconURL != nil }

    var body: some View {
        FGTelevision(size: .small) {
            if hasPicture {
                MacGameCover(game: game, maximumPixelSize: 560)
                FGSignalView(stage: actors)
                if tunesIn { FGTuningIn(channel: game?.id) }
            } else {
                FGSignalView(stage: actors)
            }
        }
        .fgLandmark(.television)
        .overlay(alignment: .bottomLeading) {
            FGHeroView(stage: actors).offset(x: 22 * fgPixel, y: 14 * fgPixel)
        }
        .overlay(alignment: .bottomTrailing) {
            FGCritterView(stage: actors).offset(x: -14 * fgPixel, y: 13 * fgPixel)
        }
        .fgStage(actors, isNight: hour == .night, hasPicture: hasPicture, isPaused: stage == .paused)
        .padding(.bottom, 16 * fgPixel)
        .accessibilityHidden(true)
    }
}

/// A line of help on a strip of paper, readable over any background.
struct MacPaperStrip: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .fgText(.small)
            .foregroundStyle(FG.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(FG.paper.opacity(0.88), in: PixelRoundedRect(step: fgPixel, steps: 1))
    }
}

/// Little squares that light up in turn while something takes its time.
struct MacWaitingBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.22)) { context in
            let lit = reduceMotion ? -1 : Int(context.date.timeIntervalSinceReferenceDate / 0.22) % 6
            HStack(spacing: 6) {
                ForEach(0..<6, id: \.self) { index in
                    Rectangle()
                        .fill(index == lit || reduceMotion ? FG.coral : FG.ink.opacity(0.18))
                        .frame(width: 12, height: 12)
                }
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

/// Why the game stopped, in plain words, with the technical text apart for a
/// bug report.
struct MacGameProblemBox: View {
    let problem: GameProblemExplanation
    let isSavedGameIntact: Bool
    let retry: () -> Void
    let close: () -> Void

    @State private var isShowingDetail = false
    @State private var didCopy = false

    var body: some View {
        VStack(spacing: 14) {
            FGDialogBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text(problem.title).fgText(.body, bold: true).accessibilityAddTraits(.isHeader)
                    Text(problem.message).fgText().foregroundStyle(FG.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    if isSavedGameIntact {
                        Label("Tu partida guardada está a salvo.", systemImage: "checkmark.seal.fill")
                            .fgText(.body, bold: true)
                    }
                    if !problem.technicalDetail.isEmpty { detail }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button("Reintentar", action: retry)
                    .buttonStyle(FGPixelButtonStyle(face: .sun, fullWidth: true))
                    .keyboardShortcut(.defaultAction)
                Button("Ir a la biblioteca", action: close)
                    .buttonStyle(FGPixelButtonStyle(face: .paper, fullWidth: true))
                    .keyboardShortcut(.cancelAction)
            }
        }
        // The game's window has just gone: this one has the answer.
        .onAppear { NSApp.activate(ignoringOtherApps: true) }
    }

    @ViewBuilder
    private var detail: some View {
        Button {
            isShowingDetail.toggle()
        } label: {
            Label("Detalle técnico", systemImage: isShowingDetail ? "chevron.down" : "chevron.right")
                .fgText(.small, bold: true)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isShowingDetail ? "Abierto" : "Cerrado")
        if isShowingDetail {
            ScrollView {
                Text(problem.technicalDetail)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 120)
            Button {
                NSPasteboard.general.clearContents()
                didCopy = NSPasteboard.general.setString(problem.technicalDetail, forType: .string)
            } label: {
                Label(didCopy ? "Copiado" : "Copiar", systemImage: didCopy ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(FGChipStyle(isSelected: false))
        }
    }
}
