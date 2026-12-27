import PlayerCore
import SwiftUI

/// First-launch welcome, as on iPhone and iPad: the hero waits in the valley
/// and a text box types itself. A click on the box (or Return) finishes the
/// line or moves on; Escape skips; the last page offers "Importar un juego".
struct MacWelcomeView: View {
    let onImport: () -> Void
    let onDismiss: () -> Void

    @State private var page = 0
    @State private var visibleCharacters = 0
    @State private var typingTask: Task<Void, Never>?
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let pages = [
        "¡Hola! Te doy la bienvenida a FGplay, el lugar donde viven tus fangames de RPG Maker y GameMaker 8.",
        "Para empezar, trae un juego: pulsa + y elige su carpeta o su \(GameArchiveFormat.readableNames), o arrástralo a esta ventana. Con «Vincular» lo juegas desde donde está, sin copiarlo.",
        "Yo me encargo del resto: preparo cada juego para que funcione a la primera y, si algo falla, te propongo cómo arreglarlo. ¿Empezamos?",
    ]

    private var line: String { Self.pages[page] }
    private var isLineComplete: Bool { visibleCharacters >= line.count }
    private var isLastPage: Bool { page == Self.pages.count - 1 }

    var body: some View {
        ZStack {
            FGValleyBackground().ignoresSafeArea()

            VStack(spacing: 18) {
                FGRaisedTitle("FGplay", scale: 6)
                    .padding(.top, 60)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 20)
                HStack(alignment: .bottom, spacing: 20) {
                    FGSpriteView(.hero, scale: 2 * fgPixel)
                    FGCritter()
                }
                .accessibilityHidden(true)

                FGDialogBox(showsContinueArrow: isLineComplete && !isLastPage) {
                    Text(String(line.prefix(visibleCharacters)))
                        .fgText()
                        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
                        // VoiceOver reads the whole line at once.
                        .accessibilityLabel(line)
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: advance)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(isLastPage ? "" : "Pasa a la siguiente página")
                .accessibilityAction { advance() }

                if isLastPage && isLineComplete {
                    HStack(spacing: 12) {
                        Button("Ahora no", action: onDismiss)
                            .buttonStyle(FGPixelButtonStyle(face: .paper, minHeight: 60))
                            .keyboardShortcut(.cancelAction)
                        Button {
                            onDismiss()
                            onImport()
                        } label: {
                            Text("Importar un juego").fgText(.title, bold: true).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .buttonStyle(FGPixelButtonStyle(face: .sun, minHeight: 60, fullWidth: true))
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("welcome.import")
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    Button("Saltar", action: onDismiss)
                        .buttonStyle(FGPixelButtonStyle(face: .paper, minHeight: 60))
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("welcome.skip")
                }
            }
            .frame(maxWidth: 600)
            .padding(.horizontal, 28)
            .padding(.bottom, 28)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.return) { advanceFromKeyboard() }
        .onKeyPress(.space) { advanceFromKeyboard() }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: isLastPage && isLineComplete)
        .onAppear {
            isFocused = true
            startTyping()
        }
        .onDisappear { typingTask?.cancel() }
    }

    /// Return and Space work like a click on the box until the last line
    /// is shown; there Return presses "Importar un juego".
    private func advanceFromKeyboard() -> KeyPress.Result {
        guard !(isLastPage && isLineComplete) else { return .ignored }
        advance()
        return .handled
    }

    private func advance() {
        if !isLineComplete {
            typingTask?.cancel()
            visibleCharacters = line.count
        } else if !isLastPage {
            page += 1
            startTyping()
        }
    }

    private func startTyping() {
        typingTask?.cancel()
        if reduceMotion {
            visibleCharacters = line.count
            return
        }
        visibleCharacters = 0
        let total = line.count
        typingTask = Task { @MainActor in
            while visibleCharacters < total {
                try? await Task.sleep(for: .milliseconds(22))
                guard !Task.isCancelled else { return }
                visibleCharacters += 1
            }
        }
    }
}
