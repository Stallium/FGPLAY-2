import PlayerCore
import SwiftUI

/// First-launch welcome, told like the opening of a handheld RPG: the hero
/// waits in the valley and a text box types itself. Tapping the box
/// finishes the line or moves on; the last page offers "Importar un juego".
struct IOSWelcomeView: View {
    let onImport: () -> Void
    let onDismiss: () -> Void

    @State private var page = 0
    @State private var visibleCharacters = 0
    @State private var typingTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The hinge of a phone that opens.
    @Environment(\.fgScreenShape) private var screenShape

    private let pages = [
        "¡Hola! Te doy la bienvenida a FGplay, el lugar donde viven tus fangames de RPG Maker y GameMaker 8.",
        "Para empezar, trae un juego: pulsa + y elige su carpeta o su \(GameArchiveFormat.readableNames). O compártelo con FGplay desde Safari o Discord.",
        "Yo me encargo del resto: preparo cada juego para que funcione a la primera y, si algo falla, te propongo cómo arreglarlo. ¿Empezamos?",
    ]

    private var line: String { pages[page] }
    private var isLineComplete: Bool { visibleCharacters >= line.count }
    private var isLastPage: Bool { page == pages.count - 1 }

    var body: some View {
        GeometryReader { proxy in
            if let fold = screenShape.fold, !dynamicTypeSize.isAccessibilitySize {
                opened(fold, in: proxy)
            } else {
                // A phone held sideways: the scene beside the text box.
                let isShort = proxy.size.height < 520
                ViewThatFits(in: .vertical) {
                    page(isShort: isShort)
                    ScrollView { page(isShort: isShort) }
                }
                .frame(maxWidth: isShort ? 780 : 520)
                .padding(.horizontal, 22)
                .padding(.top, isShort ? 14 : 0)
                .padding(.bottom, isShort ? 14 : 18)
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .background { FGValleyBackground().ignoresSafeArea() }
        .animation(.snappy(duration: 0.25), value: isLastPage && isLineComplete)
        .onAppear(perform: startTyping)
        .onDisappear { typingTask?.cancel() }
    }

    /// On the inner screen of a phone that opens: the scene on one side of the
    /// hinge and the text box on the other.
    private func opened(_ fold: FGFold, in proxy: GeometryProxy) -> some View {
        let safe = CGRect(origin: CGPoint(x: proxy.safeAreaInsets.leading, y: proxy.safeAreaInsets.top), size: proxy.size)
        let panes = fold.panes(in: screenShape.size)
        let scene = panes.first.intersection(safe).offsetBy(dx: -safe.minX, dy: -safe.minY)
        let text = panes.second.intersection(safe).offsetBy(dx: -safe.minX, dy: -safe.minY)
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 16) {
                title(scale: 5).padding(.top, fold.isHorizontal ? 24 : 90)
                Spacer(minLength: 12)
                characters.padding(.bottom, fold.isHorizontal ? 6 : 110)
            }
            .frame(width: scene.width, height: scene.height)
            .offset(x: scene.minX, y: scene.minY)
            VStack(spacing: 16) {
                dialogue(minHeight: 104)
                if isLastPage && isLineComplete {
                    importButton
                    dismissButton
                } else {
                    skipButton
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 18)
            .padding(.top, 24)
            .frame(width: text.width, height: text.height, alignment: fold.isHorizontal ? .top : .center)
            .offset(x: text.minX, y: text.minY)
        }
        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
    }

    @ViewBuilder
    private func page(isShort: Bool) -> some View {
        if isShort {
            HStack(alignment: .bottom, spacing: 20) {
                VStack(spacing: 16) {
                    title(scale: 3)
                    Spacer(minLength: 0)
                    characters
                }
                VStack(spacing: 12) {
                    dialogue(minHeight: 84)
                    if isLastPage && isLineComplete {
                        importButton
                        dismissButton
                    } else {
                        skipButton
                    }
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: 16) {
                title(scale: 5).padding(.top, 48)
                Spacer(minLength: 20)
                characters
                dialogue(minHeight: 104)
                if isLastPage && isLineComplete {
                    VStack(spacing: 12) {
                        importButton
                        dismissButton
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    skipButton
                }
            }
        }
    }

    private func title(scale: Int) -> some View {
        FGRaisedTitle("FGplay", scale: scale)
            .accessibilityAddTraits(.isHeader)
    }

    private var characters: some View {
        HStack(alignment: .bottom, spacing: 18) {
            FGSpriteView(.hero)
            FGCritter()
        }
        .accessibilityHidden(true)
    }

    private func dialogue(minHeight: CGFloat) -> some View {
        FGDialogBox(showsContinueArrow: isLineComplete && !isLastPage) {
            // The whole line holds the place, so the box does not grow as it
            // types; VoiceOver reads it at once.
            Text(line)
                .fgText()
                .hidden()
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                .overlay(alignment: .topLeading) {
                    Text(String(line.prefix(visibleCharacters))).fgText()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line)
        }
        .onTapGesture(perform: advance)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isLastPage ? "" : "Pasa a la siguiente página")
        .accessibilityAction { advance() }
    }

    private var importButton: some View {
        Button {
            onDismiss()
            onImport()
        } label: {
            Text("Importar un juego").fgText(.title, bold: true)
        }
        .buttonStyle(FGPixelButtonStyle(face: .sun, minHeight: 64, fullWidth: true))
        .accessibilityIdentifier("welcome.import")
    }

    private var dismissButton: some View {
        Button(action: onDismiss) { Text("Ahora no").fgText() }
            .buttonStyle(FGPixelButtonStyle(face: .paper, fullWidth: true))
    }

    private var skipButton: some View {
        Button(action: onDismiss) { Text("Saltar").fgText() }
            .buttonStyle(FGPixelButtonStyle(face: .paper))
            .accessibilityIdentifier("welcome.skip")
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
