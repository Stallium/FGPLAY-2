import CompatibilityKit
import PlayerCore
import SwiftUI

enum MacPlayingStage: Equatable {
    case opening
    /// Still opening after longer than usual: it may appear at any moment.
    case delayed
    /// The game asked to go online and waits for the player's answer.
    case asking
    case closing(detail: String)
    case playing
    case paused
    case ended(title: String)
    case failed(GameProblemExplanation, isSavedGameIntact: Bool)
}

/// The keys and buttons that work in a game's window.
enum MacPlayingShortcuts {
    static let hint = hint(keys: "⌘P o F1 para la pausa, ⌘→ para ir más rápido y ⌘S para una foto")

    static func hint(keys: String) -> String {
        "En la ventana del juego: \(keys). Con mando: Start + Select un segundo para la pausa y R2 para ir más rápido."
    }
}

/// What the buttons of `MacPlayingPanel` do.
struct MacPlayingActions {
    let pause: () -> Void
    let resume: () -> Void
    /// ×1 is `MacPauseSpeed.normal`.
    let setSpeed: (Int) -> Void
    let toggleFastForward: () -> Void
    let takePhoto: () -> Void
    let openSettings: () -> Void
    /// Pauses and asks before leaving.
    let leave: () -> Void
    let close: () -> Void
    /// Opens the game again after a failure.
    let retry: () -> Void
    /// The cartridge scene is over, or there was none.
    var launchEnded: () -> Void = {}
}

/// The plastic of a cartridge the library no longer has.
private let unknownGameID = UUID()

/// The library while a game plays in its own window: the hero plays on the
/// television in the valley, with the pause, the speed, photos and settings
/// at hand. RPG Maker and GameMaker games share it.
struct MacPlayingPanel<Tools: View>: View {
    let game: GameRecord?
    let title: String
    let stage: MacPlayingStage
    /// What the game is doing, when there is no photo to talk about.
    let status: String
    let photo: MacScreenshotStatus
    var canTakePhotos = true
    /// The fast speeds of the game, in thousandths, and the one it has now.
    let speeds: [Int]
    let speed: Int
    var hint = MacPlayingShortcuts.hint
    /// The library shows the game itself once the cartridge scene is over.
    var entersGame = false
    let actions: MacPlayingActions
    /// Next to the hint.
    @ViewBuilder let tools: Tools

    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @AppStorage(FGCartridgeLaunchPreference.storageKey) private var wantsLaunch = true
    @State private var isLaunchOver = false

    /// The cartridge goes in while the game opens.
    private var showsLaunch: Bool {
        wantsLaunch && !isLaunchOver && (stage == .opening || stage == .playing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 24) {
                MacPlayerTelevision(game: game, stage: stage, tunesIn: !wantsLaunch)
                VStack(alignment: .leading, spacing: 0) {
                    MacSignpost(title: title)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fgLandmark(.column)
            }
            HStack(alignment: .center, spacing: 12) {
                if stage == .playing || stage == .paused { MacPaperStrip(hint) }
                Spacer(minLength: 0)
                tools
            }
            .frame(minHeight: 40)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(minWidth: 760, idealWidth: 760, minHeight: 500, idealHeight: 500)
        .fgSceneryBehindTelevision()
        .overlay { if showsLaunch { launch } }
        .onChange(of: showsLaunch, initial: true) { _, shows in
            guard !shows else { return }
            isLaunchOver = true
            actions.launchEnded()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac.player")
        .interactiveDismissDisabled(true)
    }

    private var launch: some View {
        FGCartridgeLaunch(
            title: title,
            plastic: appearance.preferences.cartridgePlastic(accent: game?.artwork?.palette.accent, id: game?.id ?? unknownGameID),
            isReady: stage == .playing,
            entersGame: entersGame,
            hasCover: game?.iconURL != nil,
            onFinished: { isLaunchOver = true },
            onLeave: actions.close
        ) {
            // Exactly the frame it is given, whatever its proportions.
            Color.clear.overlay { MacGameCover(game: game, maximumPixelSize: 560) }.clipped()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch stage {
        case .opening: waitingBox(title: "Abriendo el juego…", detail: "Se abre en su propia ventana.")
        case .delayed:
            VStack(alignment: .leading, spacing: 12) {
                waitingBox(title: "Abriendo el juego…", detail: "Tarda más de lo normal. Puedes esperar un poco o volver a la biblioteca.")
                Button("Volver a la biblioteca", action: actions.close)
                    .buttonStyle(FGPixelButtonStyle(face: .paper, fullWidth: true))
            }
        case .asking:
            FGDialogBox { Text("El juego quiere conectarse a internet y espera tu respuesta.").fgText().fixedSize(horizontal: false, vertical: true) }
        case .closing(let detail): waitingBox(title: "Cerrando el juego…", detail: detail)
        case .playing: playingBox
        case .paused: pausedBox
        case .ended(let title): endedBox(title: title)
        case .failed(let problem, let isSavedGameIntact):
            MacGameProblemBox(
                problem: problem, isSavedGameIntact: isSavedGameIntact, retry: actions.retry, close: actions.close
            )
        }
    }

    private func waitingBox(title: String, detail: String) -> some View {
        FGDialogBox {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).fgText(.body, bold: true)
                Text(detail).fgText().foregroundStyle(FG.inkSoft)
                MacWaitingBar().padding(.top, 4)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func endedBox(title: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FGDialogBox { Text(title).fgText().fixedSize(horizontal: false, vertical: true) }
            Button("Volver a la biblioteca", action: actions.close)
                .buttonStyle(FGPixelButtonStyle(face: .sun, fullWidth: true))
                .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: - Playing

    private var playingBox: some View {
        FGWindow(title: "Jugando", tab: FG.sky) {
            statusLine
                .frame(minHeight: 48, alignment: .topLeading)
            speedChoices.padding(.top, 6)
            Button(action: actions.pause) {
                Text("Pausa").fgText(.title, bold: true)
            }
            .buttonStyle(FGPixelButtonStyle(face: .sun, minHeight: 56, fullWidth: true))
            .keyboardShortcut("p", modifiers: .command)
            .help("Pausa el juego y abre el menú de pausa (⌘P)")
            .accessibilityIdentifier("mac.player.pause")
            .padding(.top, 14)
            HStack(spacing: 8) {
                tool("Foto", icon: .iconCamera, help: photoHelp, action: actions.takePhoto)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!canTakePhotos || photo == .saving)
                tool("Ajustes", icon: .iconGear, help: "Los ajustes de este juego", action: actions.openSettings)
                tool("Salir", icon: .iconExit, help: "Pausa el juego y pregunta antes de salir", action: actions.leave)
            }
            .padding(.top, 10)
        }
    }

    private func tool(_ title: String, icon: FGSprite, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                FGPixelIcon(icon).foregroundStyle(FG.sky)
                Text(title).fgText(.small).lineLimit(1)
            }
        }
        .buttonStyle(FGPixelButtonStyle(face: .paper, minHeight: 50, fullWidth: true, horizontalPadding: 4))
        .help(help)
    }

    /// The latest photo, or what the game is doing.
    @ViewBuilder
    private var statusLine: some View {
        Group {
            switch photo {
            case .saving:
                Text("Guardando la foto…")
            case .saved(let url, let width, let height):
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Foto en Imágenes › FGplay 2, a \(String(width))×\(String(height)).")
                    Button("Ver") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .buttonStyle(FGChipStyle(isSelected: false))
                        .accessibilityLabel("Ver la foto en el Finder")
                }
            case .failed(let message):
                Text(message).foregroundStyle(FG.berryDeep)
            case .idle:
                Text(status)
            }
        }
        .fgText()
        .foregroundStyle(FG.inkSoft)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// «Velocidad»: ×1 is the game's own pace. ⌘→ goes fast and back.
    private var speedChoices: some View {
        HStack(spacing: 6) {
            Text("Velocidad").fgText().fixedSize()
            ForEach([MacPauseSpeed.normal] + speeds, id: \.self) { speedButton($0) }
        }
        .background {
            Button("Avance rápido", action: actions.toggleFastForward)
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .help("El juego va más rápido y sin sonido (⌘→)")
    }

    private func speedButton(_ value: Int) -> some View {
        Button { actions.setSpeed(value) } label: {
            Text(MacPauseSpeed.title(value)).fgText(.body, bold: true).lineLimit(1).minimumScaleFactor(0.6)
        }
        .buttonStyle(FGPixelButtonStyle(
            face: value == speed ? .sky : .paper, minHeight: 38, fullWidth: true, horizontalPadding: 2
        ))
        .accessibilityLabel(value == MacPauseSpeed.normal ? "Velocidad normal" : "Velocidad \(MacPauseSpeed.title(value))")
        .accessibilityHint("El juego rápido va sin sonido.")
        .accessibilityAddTraits(value == speed ? .isSelected : [])
    }

    private var photoHelp: String {
        canTakePhotos
            ? "Guarda la imagen del juego en Imágenes › FGplay 2"
            : "Este juego todavía no deja hacer fotos"
    }

    // MARK: - Paused

    /// The menu itself is over the game window; this one says so.
    private var pausedBox: some View {
        VStack(alignment: .leading, spacing: 12) {
            FGDialogBox {
                VStack(alignment: .leading, spacing: 2) {
                    Text("En pausa").fgText(.body, bold: true)
                    Text("El menú está sobre la ventana del juego.").fgText().foregroundStyle(FG.inkSoft)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Button("Seguir jugando", action: actions.resume)
                .buttonStyle(FGPixelButtonStyle(face: .sun, minHeight: 56, fullWidth: true))
                .keyboardShortcut("p", modifiers: .command)
        }
    }
}
