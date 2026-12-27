import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// The appearance studio, as on iPhone and iPad: console style, background,
/// cartridges and colours, with a live preview at the top. The on-screen
/// controls and the space around the game are left out: the Mac has no
/// touch controls and plays each game in its own window.
struct AppAppearanceSettingsView: View {
    @ObservedObject var store: AppAppearancePreferencesStore
    /// Opens the page of places.
    var onScenery: () -> Void = {}
    var onBack: (() -> Void)?
    @State private var photoTarget: MacAppearanceImages.Kind?
    @State private var photoError: String?
    @State private var isConfirmingReset = false

    private var preferences: AppAppearancePreferences { store.preferences }

    var body: some View {
        MacHousePage(title: "Apariencia", maximumWidth: 760, onBack: onBack) {
            MacAppearancePreview(preferences: preferences)
            logo
            FGSection(title: "Colores", footer: "Los de los botones, los menús y las ventanas.", tab: FG.sky) {
                MacThemeCarousel(selection: $store.preferences.theme)
            }
            background
            cartridges
            FGSection(title: "Panel de rendimiento", footer: "Los números que puedes sacar mientras juegas.", tab: FG.slate) {
                FGColorRow(title: "Texto del HUD", systemImage: "textformat", tint: FG.sky, selection: rgbaBinding(\.hudColor))
                FGColorRow(title: "Fondo del HUD", systemImage: "rectangle.fill", tint: FG.slate, selection: rgbaBinding(\.hudFillColor))
                FGSliderRow(
                    title: "Opacidad del HUD", systemImage: "gauge.with.dots.needle.33percent", tint: FG.grass,
                    value: $store.preferences.hudOpacity, range: 0.2 ... 1
                )
            }
            FGSection {
                FGButtonRow(title: "Restaurar apariencia", systemImage: "arrow.counterclockwise", isDestructive: true) {
                    isConfirmingReset = true
                }
                if let error = store.persistenceError { FGNote(error) }
            }
        }
        .fileImporter(
            isPresented: Binding(get: { photoTarget != nil }, set: { if !$0 { photoTarget = nil } }),
            allowedContentTypes: [.image]
        ) { result in
            let target = photoTarget
            photoTarget = nil
            guard let target else { return }
            switch result {
            case .success(let url): importPhoto(url, kind: target)
            case .failure(let error): photoError = error.localizedDescription
            }
        }
        .confirmationDialog(
            "¿Restaurar la apariencia de FGplay?",
            isPresented: $isConfirmingReset,
            titleVisibility: .visible
        ) {
            Button("Restaurar", role: .destructive) {
                MacAppearanceImages.shared.removeAll()
                store.reset()
            }
        } message: {
            Text("Vuelven el logo, el estilo, el fondo y los cartuchos de siempre. Tus fotos se borran de FGplay.")
        }
        .alert(
            "No se ha podido usar la foto",
            isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })
        ) {
            Button("Aceptar") { photoError = nil }
        } message: {
            Text(photoError ?? "")
        }
        .tint(store.preferences.resolvedAccent.color)
        .accessibilityIdentifier("mac.appearance")
    }

    private var logo: some View {
        FGSection(
            title: "Logo",
            footer: "El icono del Dock mientras FGplay está abierto y el logo que ves dentro. Con la app cerrada, el Dock y el Finder muestran siempre El protagonista."
        ) {
            FGLogoPicker(selection: preferences.logo) { store.preferences.logo = $0 }
                .frame(maxWidth: .infinity)
        }
    }

    private var background: some View {
        FGSection(title: "Fondo", tab: Color(rgb: 0x6A4FA0)) {
            MacBackgroundGallery(store: store) { photoTarget = .background }
            if preferences.backdropSource == .pixelWorld {
                FGLinkRow(title: "Paisaje", systemImage: "photo.fill", subtitle: preferences.scenerySummary, action: onScenery)
            }
            FGChoiceRow(
                title: "Modo", systemImage: "circle.lefthalf.filled", tint: FG.slate, selection: $store.preferences.mode,
                options: [(.system, "Automático"), (.light, "Claro"), (.dark, "Oscuro")]
            )
            if preferences.background == .solid || preferences.background == .softGradient {
                FGColorRow(
                    title: "Color de fondo", systemImage: "paintbrush.fill", tint: FG.sky,
                    supportsOpacity: false, selection: rgbaBinding(\.backgroundColor)
                )
            }
            FGMenuPickerRow(
                title: "Color de acento", systemImage: "drop.fill", tint: preferences.resolvedAccent.color,
                selection: $store.preferences.accent, options: AppAppearanceAccent.allCases.map { ($0, $0.title) }
            )
            if preferences.accent == .custom {
                FGColorRow(
                    title: "Acento personalizado", systemImage: "eyedropper.halffull", tint: preferences.resolvedAccent.color,
                    supportsOpacity: false, selection: rgbaBinding(\.customAccent)
                )
            }
            FGToggleRow(title: "Contraste alto", systemImage: "circle.righthalf.filled.inverse", tint: FG.ink, isOn: Binding(
                get: { preferences.contrast == .high },
                set: { store.preferences.contrast = $0 ? .high : .standard }
            ))
        }
    }

    private var cartridges: some View {
        FGSection(title: "Cartuchos", footer: "Así se ven tus juegos en la biblioteca.", tab: Color(rgb: 0x8A5037)) {
            MacCartridgeCarousel(preferences: preferences, selection: $store.preferences.cartridgeStyle)
            if preferences.cartridgeStyle.frame == nil {
                FGChoiceRow(
                    title: "Color del plástico", systemImage: "swatchpalette.fill", tint: FG.berry,
                    selection: $store.preferences.cartridgeColorMode,
                    options: [(.artwork, "Según la carátula"), (.theme, "Del estilo"), (.custom, "Mi color")]
                )
                if preferences.cartridgeColorMode == .custom {
                    FGColorRow(
                        title: "Mi color", systemImage: "paintbrush.fill", tint: preferences.cartridgeColor.color,
                        supportsOpacity: false, selection: rgbaBinding(\.cartridgeColor)
                    )
                }
                FGButtonRow(
                    title: preferences.customCartridgeFile == nil ? "Usar una foto como plástico…" : "Cambiar la foto del plástico…",
                    systemImage: "photo.on.rectangle.angled", subtitle: "Una textura, un estampado o lo que quieras."
                ) { photoTarget = .cartridge }
                if preferences.customCartridgeFile != nil {
                    FGButtonRow(title: "Quitar la foto del plástico", systemImage: "xmark", isDestructive: true) {
                        MacAppearanceImages.shared.remove(preferences.customCartridgeFile)
                        store.preferences.customCartridgeFile = nil
                    }
                }
            } else {
                FGNote("Los cartuchos ilustrados tienen su propio plástico.")
            }
        }
    }

    private func importPhoto(_ url: URL, kind: MacAppearanceImages.Kind) {
        do {
            let images = MacAppearanceImages.shared
            switch kind {
            case .background:
                let name = try images.store(contentsOf: url, kind: .background, replacing: preferences.customBackgroundFile)
                store.preferences.customBackgroundFile = name
                store.preferences.background = .custom
            case .cartridge:
                let name = try images.store(contentsOf: url, kind: .cartridge, replacing: preferences.customCartridgeFile)
                store.preferences.customCartridgeFile = name
            }
        } catch {
            photoError = error.localizedDescription
        }
    }

    private func rgbaBinding(_ keyPath: WritableKeyPath<AppAppearancePreferences, AppRGBAColor>) -> Binding<Color> {
        Binding(
            get: { store.preferences[keyPath: keyPath].color },
            set: { color in store.preferences[keyPath: keyPath] = AppRGBAColor(color) }
        )
    }
}

// MARK: - Preview

/// A small scene with the current look: background, a cartridge, a text box
/// and a button.
private struct MacAppearancePreview: View {
    let preferences: AppAppearancePreferences
    private static let sampleID = UUID(uuidString: "6F1E9A2B-4C8D-4F2A-9B3E-1D2C3B4A5F6E")!

    var body: some View {
        let shape = PixelRoundedRect(step: 4, steps: 2)
        HStack(alignment: .center, spacing: 18) {
            MacSampleCartridge(
                style: preferences.cartridgeStyle,
                plastic: preferences.cartridgePlastic(accent: nil, id: Self.sampleID)
            )
            .frame(width: 128)
            VStack(alignment: .leading, spacing: 12) {
                FGDialogBox(showsContinueArrow: true) {
                    Text("¡Hola! Así se verá FGplay.").fgText()
                }
                Button {} label: {
                    Text("Jugar")
                        .fgText(.body, bold: true)
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(FGPixelButtonStyle(face: .sun))
                .allowsHitTesting(false)
            }
            .frame(maxWidth: 320)
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background {
            previewBackground
                .clipShape(shape)
        }
        .overlay(shape.strokeBorder(FG.ink, lineWidth: 4))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vista previa de la apariencia")
    }

    @ViewBuilder
    private var previewBackground: some View {
        if preferences.background == .system {
            Color(nsColor: .windowBackgroundColor)
        } else {
            FGSceneBackground()
        }
    }
}

/// "Mi juego" in a cartridge of the given style: drawn or illustrated.
private struct MacSampleCartridge: View {
    let style: AppCartridgeStyle
    let plastic: Color
    var isSelected = false

    var body: some View {
        if let frame = style.frame {
            FGFramedCartridge(frame: frame, isSelected: isSelected) {
                sampleArtwork(symbolSize: 20)
            }
        } else {
            FGCartridgeShell(plastic: plastic, isSelected: isSelected) {
                VStack(alignment: .leading, spacing: 6) {
                    sampleArtwork(symbolSize: 22)
                        .frame(height: 54)
                        .clipShape(PixelRoundedRect(step: 2, steps: 1))
                        .overlay(PixelRoundedRect(step: 2, steps: 1).strokeBorder(.white, lineWidth: 2))
                    Text("Mi juego")
                        .fgText(.small)
                        .foregroundStyle(.white)
                        .shadow(color: FG.ink, radius: 0, x: 1, y: 1)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
    }

    private func sampleArtwork(symbolSize: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [FG.sky, FG.grass], startPoint: .top, endPoint: .bottom)
            FGPixelIcon(.iconPad, scale: 1)
        }
    }
}

// MARK: - Theme carousel

private struct MacThemeCarousel: View {
    @Binding var selection: AppConsoleTheme

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(AppConsoleTheme.allCases) { theme in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { selection = theme }
                    } label: {
                        MacThemeTile(theme: theme, isSelected: theme == selection)
                    }
                    .buttonStyle(.plain)
                    .help(theme.displayName)
                    .accessibilityLabel(theme.displayName)
                    .accessibilityAddTraits(theme == selection ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.automatic)
    }
}

/// A tiny console in the theme's own colours.
private struct MacThemeTile: View {
    let theme: AppConsoleTheme
    let isSelected: Bool

    var body: some View {
        let palette = theme.palette
        let shell = PixelRoundedRect(step: 3, steps: 2)
        VStack(spacing: 7) {
            VStack(spacing: 7) {
                ZStack {
                    LinearGradient(colors: [palette.color(\.sky), palette.color(\.night)],
                                   startPoint: .top, endPoint: .bottom)
                    HStack(spacing: 3) {
                        Rectangle().fill(palette.color(\.sun)).frame(width: 8, height: 8)
                        Rectangle().fill(palette.color(\.grass)).frame(width: 16, height: 5)
                    }
                    .offset(y: 8)
                }
                .frame(height: 38)
                .clipShape(PixelRoundedRect(step: 2, steps: 1))
                .overlay(PixelRoundedRect(step: 2, steps: 1).strokeBorder(palette.color(\.ink), lineWidth: 2))
                HStack {
                    ZStack {
                        Rectangle().fill(palette.color(\.ink)).frame(width: 20, height: 7)
                        Rectangle().fill(palette.color(\.ink)).frame(width: 7, height: 20)
                    }
                    .frame(width: 20, height: 20)
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        Circle().fill(palette.color(\.berry))
                            .overlay(Circle().strokeBorder(palette.color(\.ink), lineWidth: 1.5))
                            .frame(width: 13, height: 13)
                        Circle().fill(palette.color(\.sun))
                            .overlay(Circle().strokeBorder(palette.color(\.ink), lineWidth: 1.5))
                            .frame(width: 13, height: 13)
                            .offset(y: -5)
                    }
                }
            }
            .padding(9)
            .frame(width: 92, height: 92)
            .background {
                ZStack {
                    shell.fill(palette.color(\.slate))
                    shell.inset(by: 3).fill(LinearGradient(colors: [.white.opacity(0.25), .clear],
                                                          startPoint: .top, endPoint: .center))
                    shell.strokeBorder(palette.color(\.ink), lineWidth: 3)
                }
            }
            Text(theme.displayName)
                .fgText(.small)
                .foregroundStyle(FG.ink)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
                .frame(width: 92)
        }
        .padding(6)
        .background {
            if isSelected { FGChipBackground(isSelected: true) }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Background gallery

private enum MacBackgroundChoice: Hashable {
    case pixelWorld
    case scene(FGPixelScene)
    case photo
    case solid
    case gradient
    case system
}

private struct MacBackgroundGallery: View {
    @ObservedObject var store: AppAppearancePreferencesStore
    let onChoosePhoto: () -> Void

    private var current: MacBackgroundChoice {
        let preferences = store.preferences
        switch preferences.background {
        case .scene:
            return FGPixelScene(rawValue: preferences.sceneID).map(MacBackgroundChoice.scene) ?? .pixelWorld
        case .custom: return .photo
        case .solid: return .solid
        case .softGradient: return .gradient
        case .system: return .system
        }
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 14) {
            tile(.pixelWorld, title: store.preferences.scenery.displayName) {
                FGSceneryMiniature(scenery: store.preferences.scenery).scaledToFill()
            }
            ForEach(FGPixelScene.allCases) { scene in
                tile(.scene(scene), title: scene.displayName) {
                    FGPixelSceneSample(scene: scene)
                }
            }
            Button {
                if store.preferences.customBackgroundFile != nil,
                   MacAppearanceImages.shared.image(store.preferences.customBackgroundFile) != nil,
                   current != .photo {
                    store.preferences.background = .custom
                } else {
                    onChoosePhoto()
                }
            } label: {
                MacGalleryTile(title: "Mi foto", isSelected: current == .photo) {
                    if let image = MacAppearanceImages.shared.image(store.preferences.customBackgroundFile) {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else {
                        ZStack {
                            FG.slate
                            FGPixelIcon(.iconPlus, scale: 2)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Elegir otra foto…", action: onChoosePhoto)
            }
            .help(store.preferences.customBackgroundFile == nil ? "Elegir una foto" : "Usar tu foto; clic derecho para cambiarla")
            .accessibilityLabel("Mi foto")
            tile(.solid, title: "Color") {
                store.preferences.backgroundColor.color
            }
            tile(.gradient, title: "Degradado") {
                LinearGradient(colors: [store.preferences.backgroundColor.color,
                                        store.preferences.resolvedAccent.color.opacity(0.4)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            tile(.system, title: "Sistema") {
                Color(nsColor: .windowBackgroundColor)
            }
        }
        .padding(.vertical, 6)
    }

    private func tile<Content: View>(
        _ choice: MacBackgroundChoice,
        title: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { select(choice) }
        } label: {
            MacGalleryTile(title: title, isSelected: current == choice, content: content)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(current == choice ? [.isButton, .isSelected] : .isButton)
    }

    private func select(_ choice: MacBackgroundChoice) {
        switch choice {
        case .pixelWorld:
            store.preferences.background = .scene
            store.preferences.sceneID = AppAppearancePreferences.pixelWorldSceneID
        case .scene(let scene):
            store.preferences.background = .scene
            store.preferences.sceneID = scene.rawValue
        case .photo:
            store.preferences.background = .custom
        case .solid:
            store.preferences.background = .solid
        case .gradient:
            store.preferences.background = .softGradient
        case .system:
            store.preferences.background = .system
        }
    }
}

/// A picture tile with a pixel frame and its name underneath.
private struct MacGalleryTile<Content: View>: View {
    let title: String
    let isSelected: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = PixelRoundedRect(step: 3, steps: 2)
        VStack(spacing: 6) {
            Color.clear
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay { content() }
                .clipShape(shape)
                .overlay(shape.strokeBorder(isSelected ? FG.sun : FG.ink, lineWidth: isSelected ? 5 : 3))
                .overlay(alignment: .topTrailing) {
                    if isSelected {
                        FGPixelSymbol(systemName: "checkmark")
                            .foregroundStyle(FG.ink)
                            .frame(width: 24, height: 24)
                            .background(FGChipBackground(isSelected: true))
                            .offset(x: 4, y: -4)
                    }
                }
            Text(title)
                .fgText(.small)
                .foregroundStyle(FG.ink)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Cartridges

private struct MacCartridgeCarousel: View {
    let preferences: AppAppearancePreferences
    @Binding var selection: AppCartridgeStyle
    @Environment(\.fgCartridgeLook) private var look
    private static let sampleIDs: [AppCartridgeStyle: UUID] = Dictionary(
        uniqueKeysWithValues: AppCartridgeStyle.allCases.map { ($0, UUID()) }
    )

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(AppCartridgeStyle.galleryOrder) { style in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { selection = style }
                    } label: {
                        VStack(spacing: 8) {
                            MacSampleCartridge(
                                style: style,
                                plastic: preferences.cartridgePlastic(
                                    accent: nil, id: Self.sampleIDs[style] ?? UUID()),
                                isSelected: style == selection
                            )
                            .environment(\.fgCartridgeLook, FGCartridgeLook(style: style, texture: look.texture))
                            .frame(width: 112, height: 156, alignment: .bottom)
                            Text(style.displayName)
                                .fgText(.small)
                                .foregroundStyle(FG.ink)
                                .multilineTextAlignment(.center)
                                .lineLimit(2, reservesSpace: true)
                                .frame(width: 112)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(style.displayName)
                    .accessibilityLabel(style.displayName)
                    .accessibilityAddTraits(style == selection ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
        }
        .scrollIndicators(.automatic)
    }
}

private extension AppCartridgeStyle {
    /// The FGplay classic, then the illustrated cartridges, then the drawn ones.
    static var galleryOrder: [AppCartridgeStyle] {
        [.classic] + allCases.filter { $0.frame != nil } + allCases.filter { $0.frame == nil && $0 != .classic }
    }
}

extension AppAppearancePreferences {
    var colorScheme: ColorScheme? {
        switch mode {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }

    @ViewBuilder
    var appBackground: some View {
        switch background {
        case .system:
            Color.clear
        default:
            // Scenes, photos, colours and gradients come from `fgBackdrop`.
            FGSceneBackground()
        }
    }
}

extension AppRGBAColor {
    var color: Color { Color(red: red, green: green, blue: blue, opacity: alpha) }

    init(_ color: Color) {
        let converted = NSColor(color).usingColorSpace(.sRGB) ?? .controlAccentColor
        self.init(
            red: Double(converted.redComponent),
            green: Double(converted.greenComponent),
            blue: Double(converted.blueComponent),
            alpha: Double(converted.alphaComponent)
        )
    }
}

private extension AppAppearanceAccent {
    var title: String {
        switch self {
        case .fgplay: "FGplay"
        case .emerald: "Esmeralda"
        case .blue: "Azul"
        case .violet: "Violeta"
        case .rose: "Rosa"
        case .orange: "Naranja"
        case .monochrome: "Monocromo"
        case .custom: "Personalizado"
        }
    }
}

/// Counts clicks on the app version; the seventh toggles developer mode.
struct DeveloperModeUnlockCounter: Equatable {
    enum Outcome: Equatable {
        case none
        case hint(remaining: Int)
        case toggled
    }

    private(set) var count = 0

    mutating func registerClick() -> Outcome {
        count += 1
        let remaining = FGplayDeveloperMode.unlockTapCount - count
        if remaining <= 0 {
            count = 0
            return .toggled
        }
        return remaining <= 3 ? .hint(remaining: remaining) : .none
    }

    /// "0.1.0 (2)" from the app bundle.
    static func versionText(bundle: Bundle = .main) -> String {
        let info = bundle.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }
}
