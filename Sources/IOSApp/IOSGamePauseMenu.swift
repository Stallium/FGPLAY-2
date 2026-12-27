import SwiftUI

/// The pause: a wooden sign with the game's name, the hero with something to
/// say and a handheld's menu with a ▶ cursor. The game stays paused while it
/// is visible (the player view treats it like the settings sheet), and
/// leaving asks first so a stray tap never loses progress.
struct IOSGamePauseMenu: View {
    let title: String
    let isExiting: Bool
    let isFastForwardAvailable: Bool
    /// On means the game runs fast as soon as it resumes.
    @Binding var isFastForwardOn: Bool
    @Binding var fastForwardSpeed: IOSFastForwardSpeed
    let onResume: () -> Void
    let onSettings: () -> Void
    let onEditControls: () -> Void
    let onBackup: () -> Void
    let screenshotStatus: IOSScreenshotStatus
    let onScreenshot: (IOSScreenshotScale) -> Void
    let onExit: () -> Void
    /// Runtimes without the RGSS settings sheet (GameMaker) hide that button.
    var showsSettings = true
    /// Turns the magnifier on or off and resumes; nil hides the row.
    var isMagnifierOn = false
    var onMagnifier: (() -> Void)?
    /// Back to the game with the keyboard out, or without it.
    var isKeyboardVisible = false
    var onKeyboard: (() -> Void)?
    /// When the game last saved, read off the main thread; nil if unknown.
    var lastSave: (@Sendable () -> Date?)?

    @State private var isConfirmingExit = false
    /// Row under the ▶ cursor; it follows the finger like a handheld menu.
    @State private var cursor = Row.resume
    @State private var lastSavedAt: Date?
    @State private var hasMadeBackup = false
    @AppStorage(IOSScreenshotScale.storageKey) private var screenshotScale =
        IOSScreenshotScale.native.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.fgScreenShape) private var screenShape

    private enum Row { case resume, photo, controls, magnifier, exit, yes, no }

    var body: some View {
        GeometryReader { proxy in
            // Half open, the pause takes the buttons' half and the game stays
            // in sight on the other one.
            let desk = screenShape.half(.buttons, in: proxy)
            let size = desk?.size ?? proxy.size
            // Side by side only where a column does not fit: a phone held
            // sideways. On an iPad it is a column in the middle.
            let isLandscape = size.width > size.height && size.height < 600 && !textSize.isAccessibilitySize
            ZStack {
                if desk == nil {
                    Rectangle()
                        .fill(Color(rgb: 0x1D1B45).opacity(0.55))
                        .ignoresSafeArea()
                        .onTapGesture { if !isConfirmingExit && !isExiting { onResume() } }
                        .accessibilityHidden(true)
                } else {
                    // A tap on the game goes back to it.
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture { if !isConfirmingExit && !isExiting { onResume() } }
                        .accessibilityHidden(true)
                }

                ZStack {
                if isExiting {
                    dialogue(title: "Cerrando el juego…", text: "Tus partidas guardadas se quedan como están.")
                        .frame(maxWidth: 460)
                        .padding(16)
                } else if isConfirmingExit {
                    exitConfirmation(isLandscape: isLandscape)
                } else if textSize.isAccessibilitySize {
                    largeMenu
                } else if isLandscape {
                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 0) {
                            // Beside a wide menu the name keeps a size it fits in.
                            sign(hasPost: false).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            Spacer(minLength: 8)
                            hero
                        }
                        .frame(maxWidth: 460)
                        Spacer(minLength: 0)
                        menu(isCompact: true)
                            .frame(width: min(344, size.width * 0.48))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: 1000, maxHeight: 460)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        sign(hasPost: true)
                        menu(isCompact: false)
                        hero.padding(.top, 14)
                    }
                    .frame(maxWidth: 440)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                }
                .frame(width: size.width, height: size.height)
                .background {
                    if let desk {
                        // The whole half, its unsafe strips included.
                        Rectangle()
                            .fill(Color(rgb: 0x1D1B45).opacity(0.72))
                            .frame(width: desk.full.width, height: desk.full.height)
                            .offset(x: desk.full.midX - desk.frame.midX, y: desk.full.midY - desk.frame.midY)
                    }
                }
                .position(x: desk?.frame.midX ?? size.width / 2, y: desk?.frame.midY ?? size.height / 2)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: desk?.frame)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: isConfirmingExit)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: screenshotStatus)
        .accessibilityAddTraits(.isModal)
        .task {
            guard let lastSave else { return }
            lastSavedAt = await Task.detached(priority: .userInitiated) { lastSave() }.value
        }
    }

    // MARK: The sign and the hero

    private func sign(hasPost: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .fgText(.body, bold: true)
                .foregroundStyle(Color(rgb: 0xFFF6DF))
                .shadow(color: Color(rgb: 0x5E3430), radius: 0, x: fgPixel, y: fgPixel)
                .lineLimit(2)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(FGWoodBoard())
                .zIndex(1)
            if hasPost {
                // Stuck in the window underneath.
                Rectangle()
                    .fill(Color(rgb: 0x8A5037))
                    .overlay(Rectangle().strokeBorder(FG.ink, lineWidth: fgPixel))
                    .frame(width: 5 * fgPixel, height: 7 * fgPixel)
                    .padding(.leading, 28)
                    .padding(.vertical, -fgPixel)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }

    /// With very large text the menu needs the room: the hero only comes for
    /// news, and their advice goes under the last row.
    private var showsHero: Bool {
        !textSize.isAccessibilitySize || hasMadeBackup || screenshotStatus != .idle
    }

    @ViewBuilder
    private var hero: some View {
        Group {
            switch screenshotStatus {
            case .idle:
                if hasMadeBackup {
                    dialogue(title: "¡Copia hecha!", text: "Guarda lo último que grabaste dentro del juego.")
                } else {
                    dialogue(title: "¡Hora de un descanso!", text: restMessage)
                }
            case .saving:
                dialogue(title: "¡Patata!", text: "Guardando la foto…")
            case .saved(let width, let height):
                // Pixel sizes read "1920×1080", without locale grouping.
                dialogue(title: "¡Qué buena foto!", text: "Está en Fotos, a \(String(width))×\(String(height)).")
            case .failed(let message):
                dialogue(title: "No ha salido la foto", text: message)
            }
        }
        .transition(.opacity)
        .accessibilityIdentifier("ios-pause-screenshot-status")
    }

    private var restMessage: String {
        guard let lastSavedAt else { return "Guarda dentro del juego antes de salir." }
        let elapsed = Date().timeIntervalSince(lastSavedAt)
        let when: String
        if elapsed < 60 {
            when = "de hace un momento"
        } else {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Locale(identifier: "es")
            formatter.unitsStyle = .full
            when = "de " + formatter.localizedString(for: lastSavedAt, relativeTo: Date())
        }
        return "Tu última partida es \(when). Guarda antes de salir."
    }

    /// The hero, in their corner of a text box.
    private func dialogue(title: String, text: String) -> some View {
        FGWindow(padding: EdgeInsets(top: 10, leading: 10, bottom: 12, trailing: 14)) {
            HStack(alignment: .top, spacing: 14) {
                FGHeroPortrait()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fgText(.body, bold: true).foregroundStyle(FG.ink)
                    Text(text).fgText(.body).foregroundStyle(FG.inkSoft)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: The menu

    /// Scrolls only when the rows do not fit, e.g. a small phone held
    /// sideways or large text.
    private func menu(isCompact: Bool) -> some View {
        FGWindow(title: "Pausa", padding: EdgeInsets(top: 10, leading: 8, bottom: isCompact ? 12 : 16, trailing: 8)) {
            ViewThatFits(in: .vertical) {
                rows(isCompact: isCompact)
                if !isCompact { rows(isCompact: true) }
                ScrollView { rows(isCompact: true) }
                    .fgScrollBouncesOnlyWhenScrollable()
            }
        }
    }

    /// With the letters of Accessibility the hero's words would push the menu
    /// off the screen: one column of the whole width, which scrolls.
    private var largeMenu: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sign(hasPost: true)
                if showsHero { hero.padding(.bottom, 14) }
                FGWindow(title: "Pausa", padding: EdgeInsets(top: 10, leading: 8, bottom: 16, trailing: 8)) {
                    rows(isCompact: false)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .fgScrollBouncesOnlyWhenScrollable()
        .frame(maxWidth: 640)
    }

    private func rows(isCompact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            row(.resume, "Seguir jugando", icon: .iconPad, isCompact: isCompact, identifier: "ios-pause-resume", action: onResume)
            photoRow(isCompact: isCompact)
            row(.controls, "Botones", icon: .iconCross, isCompact: isCompact, identifier: "ios-pause-controles", action: onEditControls)
            if let onMagnifier {
                row(.magnifier, isMagnifierOn ? "Quitar lupa" : "Lupa", icon: .iconMagnifier, isCompact: isCompact,
                    identifier: "ios-pause-magnifier", action: onMagnifier)
            }
            row(.exit, "Salir a la biblioteca", icon: .iconExit, isCompact: isCompact, identifier: "ios-pause-exit") {
                isConfirmingExit = true
            }
            Rectangle().fill(Color(rgb: 0xD8C7A6)).frame(height: fgPixel)
                .padding(.horizontal, 10)
                .padding(.vertical, isCompact ? 6 : 10)
                .accessibilityHidden(true)
            if isFastForwardAvailable { speeds(isCompact: isCompact) }
            shortcuts.padding(.horizontal, 10).padding(.top, isCompact ? 6 : 10)
            if !showsHero {
                Text(restMessage).fgText(.body).foregroundStyle(FG.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.top, 10)
            }
        }
    }

    /// What is used now and then: smaller, side by side.
    private var shortcuts: some View {
        HStack(spacing: 8) {
            if let onKeyboard {
                shortcut(isKeyboardVisible ? "Sin teclas" : "Teclado", icon: .iconKeys, label: isKeyboardVisible ? "Ocultar teclado" : "Teclado",
                         identifier: "ios-game-keyboard", action: onKeyboard)
            }
            shortcut("Copia", icon: .iconSave, label: "Hacer una copia de la partida", identifier: "ios-pause-copia") {
                hasMadeBackup = true
                onBackup()
            }
            if showsSettings {
                shortcut("Ajustes", icon: .iconGear, label: "Ajustes", identifier: "ios-game-settings", action: onSettings)
            }
        }
    }

    private func shortcut(_ title: String, icon: FGSprite, label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                // Large text says it alone; the drawing would not fit above it.
                if !textSize.isAccessibilitySize {
                    FGPixelIcon(icon).foregroundStyle(FG.sky).frame(height: 20)
                }
                Text(title).fgText(.small).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(FGPixelButtonStyle(face: .paper, minHeight: 46, fullWidth: true, horizontalPadding: 4))
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    /// ×1 is the game's own pace; the others are applied as it resumes.
    private func speeds(isCompact: Bool) -> some View {
        let layout = isCompact
            ? AnyLayout(HStackLayout(spacing: 10))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        return layout {
            Text("Velocidad").fgText(.body).foregroundStyle(FG.inkSoft).fixedSize()
            HStack(spacing: 6) {
                speed("×1", isSelected: !isFastForwardOn, label: "Velocidad normal") { isFastForwardOn = false }
                    .accessibilityIdentifier("ios-pause-fast-forward")
                ForEach(IOSFastForwardSpeed.allCases) { value in
                    speed(value.title, isSelected: isFastForwardOn && fastForwardSpeed == value, label: "Velocidad \(value.title)") {
                        fastForwardSpeed = value
                        isFastForwardOn = true
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("ios-pause-fast-forward-speed")
        }
        .padding(.horizontal, 10)
    }

    private func speed(_ title: String, isSelected: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fgText(.body, bold: true).lineLimit(1).minimumScaleFactor(0.6)
        }
        .buttonStyle(FGPixelButtonStyle(face: isSelected ? .sky : .paper, minHeight: 40, fullWidth: true, horizontalPadding: 2))
        .accessibilityLabel(label)
        .accessibilityHint("Se aplica al seguir jugando. El juego rápido va sin sonido.")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Tap saves at the remembered size; a long press picks another size.
    private func photoRow(isCompact: Bool) -> some View {
        let scale = IOSScreenshotScale(rawValue: screenshotScale) ?? .native
        return Menu {
            Picker("Tamaño de la foto", selection: $screenshotScale) {
                ForEach(IOSScreenshotScale.allCases) { option in
                    Text(option.title).tag(option.rawValue)
                }
            }
        } label: {
            FGMenuRowLabel(title: "Hacer una foto", icon: .iconCamera, note: scale == .native ? nil : scale.title)
        } primaryAction: {
            onScreenshot(scale)
        }
        .menuStyle(.button)
        .buttonStyle(FGMenuRowStyle(isCursor: cursor == .photo, minHeight: isCompact ? 38 : 46) { cursor = .photo })
        .disabled(screenshotStatus == .saving)
        .accessibilityLabel(scale == .native ? "Hacer una foto" : "Hacer una foto, \(scale.title)")
        .accessibilityHint("Guarda la imagen del juego en Fotos. Mantén pulsado para elegir el tamaño.")
        .accessibilityIdentifier("ios-pause-screenshot")
    }

    private func row(_ row: Row, _ title: String, icon: FGSprite?, isCompact: Bool = false, identifier: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) { FGMenuRowLabel(title: title, icon: icon) }
            .buttonStyle(FGMenuRowStyle(isCursor: cursor == row, minHeight: isCompact ? 38 : 46) { cursor = row })
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
    }

    // MARK: Leaving

    private func exitConfirmation(isLandscape: Bool) -> some View {
        let layout = isLandscape
            ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 14))
            : AnyLayout(VStackLayout(alignment: .trailing, spacing: 14))
        let question = dialogue(title: "¿Quieres salir del juego?", text: "Lo que no hayas guardado dentro del juego se perderá.")
        return layout {
            Group {
                if textSize.isAccessibilitySize {
                    // The answers are always in sight, whatever the letters.
                    ViewThatFits(in: .vertical) {
                        question
                        ScrollView { question }
                    }
                } else {
                    question
                }
            }
            .frame(maxWidth: 460)
            FGWindow(padding: EdgeInsets(top: 10, leading: 8, bottom: 12, trailing: 8)) {
                row(.yes, "Sí", icon: nil, identifier: "ios-pause-exit-confirm", action: onExit)
                row(.no, "No", icon: nil, identifier: "ios-pause-no") {
                    cursor = .resume
                    isConfirmingExit = false
                    onResume()
                }
            }
            .frame(width: 150)
        }
        .padding(16)
        // Once the row that asked is released, so that it does not take the
        // cursor back.
        .task { cursor = .no }
    }
}

/// The hero on a striped wall, framed like a portrait in a text box.
struct FGHeroPortrait: View {
    @Environment(\.fgPalette) private var palette
    @Environment(\.fgOutfit) private var outfit

    var body: some View {
        if let image = FGPixelCache.painted("portrait/\(outfit.rawValue)/\(palette.sky)/\(palette.ink)", width: 40, height: 40, { a in
            a.rect(0, 0, 40, 40, palette.ink)
            a.rect(1, 1, 38, 38, palette.sky)
            for x in stride(from: 5, to: 39, by: 8) { a.rect(x, 1, min(4, 39 - x), 38, palette.sky.fgMixed(with: 0xFFFFFF, 0.06)) }
            a.draw(.heroPortrait, in: outfit, x: 1, y: 1)
        }) {
            Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
        }
    }
}

struct FGMenuRowLabel: View {
    let title: String
    var icon: FGSprite?
    var note: String?
    /// Set by the row's style.
    @Environment(\.fgMenuRowIsActive) private var isActive
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                FGPixelIcon(icon)
                    .foregroundStyle(isActive ? FG.berryDeep : FG.sky)
                    .frame(minWidth: 26)
            }
            Text(title).fgText(.body, bold: isActive).foregroundStyle(FG.ink)
                .lineLimit(textSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.7)
            if let note { Text(note).fgText(.small, bold: true).foregroundStyle(FG.inkSoft) }
            Spacer(minLength: 0)
        }
    }
}

private struct FGMenuRowActiveKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var fgMenuRowIsActive: Bool {
        get { self[FGMenuRowActiveKey.self] }
        set { self[FGMenuRowActiveKey.self] = newValue }
    }
}

/// A row of a handheld's menu: the ▶ cursor and a sunny strip mark the one
/// being pressed or focused with a controller.
struct FGMenuRowStyle: ButtonStyle {
    var isCursor = false
    var minHeight: CGFloat = 44
    /// The finger lands on the row. A gesture of its own would keep the finger
    /// and the menu would not scroll.
    var onPress: () -> Void = {}
    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        let isActive = configuration.isPressed || isFocused || isCursor
        HStack(spacing: 10) {
            FGMenuCursor().opacity(isActive ? 1 : 0)
            configuration.label.environment(\.fgMenuRowIsActive, isActive)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .background(isActive ? FG.highlight : .clear, in: PixelRoundedRect(step: 2, steps: 1))
        .contentShape(Rectangle())
        .fgOnChange(of: configuration.isPressed) { _, isPressed in if isPressed { onPress() } }
    }
}

/// «▶», drawn.
struct FGMenuCursor: View {
    @Environment(\.fgPalette) private var palette

    var body: some View {
        if let image = FGPixelCache.painted("cursor/\(palette.berry)", width: 6, height: 9, { a in
            for row in 0..<9 { a.rect(0, row, 2 + min(row, 8 - row), 1, palette.berry) }
        }) {
            Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
        }
    }
}
