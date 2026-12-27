import PhotosUI
import PlayerCore
import SwiftUI
import UIKit

/// The appearance studio: console theme, background, cartridges and the
/// look of the game screen, with a live preview at the top.
struct IOSAppearanceSettingsView: View {
    @ObservedObject var store: AppAppearancePreferencesStore
    var showsDoneButton = true
    @Environment(\.dismiss) private var dismiss
    @State private var backgroundPhoto: PhotosPickerItem?
    @State private var cartridgePhoto: PhotosPickerItem?
    @State private var photoError: String?
    @State private var isConfirmingReset = false
    @State private var logoChangeFailed = false

    private var preferences: AppAppearancePreferences { store.preferences }

    var body: some View {
        FGPage(title: "Apariencia") {
            IOSAppearancePreview(preferences: preferences)

            FGSection(
                title: "Logo",
                footer: "El icono de la app en tu pantalla de inicio y el logo que ves dentro."
            ) {
                FGLogoPicker(selection: preferences.logo, onSelect: applyLogo)
                    .frame(maxWidth: .infinity)
            }

            FGSection(
                title: "Colores",
                footer: "Los de los botones, los menús y las ventanas.",
                tab: FG.sky
            ) {
                IOSThemeCarousel(selection: $store.preferences.theme)
            }

            FGSection(title: "Fondo", tab: Color(rgb: 0x6A4FA0)) {
                IOSBackgroundGallery(store: store, photoItem: $backgroundPhoto)
                if store.preferences.backdropSource == .pixelWorld {
                    IOSSceneryRow(store: store)
                }
                FGChoiceRow(
                    title: "Modo",
                    systemImage: "circle.lefthalf.filled",
                    tint: FG.slate,
                    selection: $store.preferences.mode,
                    options: [(.system, "Automático"), (.light, "Claro"), (.dark, "Oscuro")]
                )
                if preferences.background == .solid || preferences.background == .softGradient {
                    FGColorRow(title: "Color de fondo", systemImage: "paintbrush.fill", tint: FG.sky,
                               supportsOpacity: false, selection: rgbaBinding(\.backgroundColor))
                }
                FGMenuPickerRow(
                    title: "Color de acento",
                    systemImage: "drop.fill",
                    tint: preferences.resolvedAccent.color,
                    selection: $store.preferences.accent,
                    options: AppAppearanceAccent.allCases.map { ($0, $0.title) }
                )
                if preferences.accent == .custom {
                    FGColorRow(title: "Acento personalizado", systemImage: "eyedropper.halffull",
                               tint: preferences.resolvedAccent.color, supportsOpacity: false,
                               selection: rgbaBinding(\.customAccent))
                }
                FGToggleRow(
                    title: "Contraste alto",
                    systemImage: FGSymbol.named("circle.righthalf.filled.inverse"),
                    tint: FG.ink,
                    isOn: Binding(
                        get: { preferences.contrast == .high },
                        set: { store.preferences.contrast = $0 ? .high : .standard }
                    )
                )
            }

            FGSection(
                title: "Cartuchos",
                footer: "Así se ven tus juegos en la biblioteca.",
                tab: Color(rgb: 0x8A5037)
            ) {
                IOSCartridgeCarousel(preferences: preferences, selection: $store.preferences.cartridgeStyle)
                if preferences.cartridgeStyle.frame == nil {
                FGChoiceRow(
                    title: "Color del plástico",
                    systemImage: "swatchpalette.fill",
                    tint: FG.berry,
                    selection: $store.preferences.cartridgeColorMode,
                    options: [(.artwork, "Según la carátula"), (.theme, "Del estilo"), (.custom, "Mi color")]
                )
                if preferences.cartridgeColorMode == .custom {
                    FGColorRow(title: "Mi color", systemImage: "paintbrush.fill", tint: preferences.cartridgeColor.color,
                               supportsOpacity: false, selection: rgbaBinding(\.cartridgeColor))
                }
                PhotosPicker(selection: $cartridgePhoto, matching: .images) {
                    IOSPhotoRowLabel(
                        title: preferences.customCartridgeFile == nil ? "Usar una foto como plástico" : "Cambiar la foto del plástico",
                        subtitle: "Una textura, un estampado o lo que quieras."
                    )
                }
                .buttonStyle(.plain)
                if preferences.customCartridgeFile != nil {
                    FGButtonRow(title: "Quitar la foto del plástico", systemImage: "xmark", isDestructive: true) {
                        IOSAppearanceImages.shared.remove(preferences.customCartridgeFile)
                        store.preferences.customCartridgeFile = nil
                    }
                }
                } else {
                    FGNote("Los cartuchos ilustrados tienen su propio plástico.")
                }
            }

            FGSection {
                FGButtonRow(title: "Restaurar apariencia", systemImage: "arrow.counterclockwise", isDestructive: true) {
                    isConfirmingReset = true
                }
                if let error = store.persistenceError {
                    FGNote(error)
                }
            }
        }
        .toolbar {
            if showsDoneButton {
                FGBarItem(placement: .confirmationAction) {
                    FGToolbarButton(title: "Hecho") { dismiss() }
                }
            }
        }
        .fgOnChange(of: backgroundPhoto) { _, item in importPhoto(item, kind: .background) }
        .fgOnChange(of: cartridgePhoto) { _, item in importPhoto(item, kind: .cartridge) }
        .confirmationDialog(
            "¿Restaurar la apariencia de FGplay?",
            isPresented: $isConfirmingReset,
            titleVisibility: .visible
        ) {
            Button("Restaurar", role: .destructive) {
                IOSAppearanceImages.shared.removeAll()
                store.reset()
                applyLogo(.hero)
            }
        } message: {
            Text("Vuelven el logo, el estilo, el fondo, los cartuchos y los controles de siempre. Tus fotos se borran de FGplay.")
        }
        .alert(
            "No se ha podido usar la foto",
            isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })
        ) {
            Button("Aceptar") { photoError = nil }
        } message: {
            Text(photoError ?? "")
        }
        .alert("No se ha podido cambiar el icono", isPresented: $logoChangeFailed) {
            Button("Aceptar") {}
        } message: {
            Text("Se queda el que tenías. Vuelve a intentarlo en un momento.")
        }
    }

    /// The mark inside the app changes at once; if iOS refuses the new icon,
    /// both go back to the one it kept.
    private func applyLogo(_ logo: AppLogo) {
        store.preferences.logo = logo
        Task { @MainActor in
            do {
                try await IOSAppIcon.apply(logo)
            } catch {
                store.preferences.logo = IOSAppIcon.current
                logoChangeFailed = true
            }
        }
    }

    private func rgbaBinding(_ keyPath: WritableKeyPath<AppAppearancePreferences, AppRGBAColor>) -> Binding<Color> {
        Binding(
            get: { store.preferences[keyPath: keyPath].color },
            set: { store.preferences[keyPath: keyPath] = AppRGBAColor($0) }
        )
    }

    private func importPhoto(_ item: PhotosPickerItem?, kind: IOSAppearanceImages.Kind) {
        guard let item else { return }
        Task { @MainActor in
            defer {
                switch kind {
                case .background: backgroundPhoto = nil
                case .cartridge: cartridgePhoto = nil
                case .gameBackdrop: break
                }
            }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw IOSAppearanceImages.Failure.unreadable
                }
                let images = IOSAppearanceImages.shared
                switch kind {
                case .background:
                    let name = try images.store(data, kind: .background, replacing: preferences.customBackgroundFile)
                    store.preferences.customBackgroundFile = name
                    store.preferences.background = .custom
                case .cartridge:
                    let name = try images.store(data, kind: .cartridge, replacing: preferences.customCartridgeFile)
                    store.preferences.customCartridgeFile = name
                case .gameBackdrop:
                    break
                }
            } catch {
                photoError = error.localizedDescription
            }
        }
    }
}

/// How the games look while playing, for all of them: the buttons, the edges
/// around the picture and the performance panel.
struct IOSGameLookSettingsView: View {
    @ObservedObject var store: AppAppearancePreferencesStore
    @State private var backdropPhoto: PhotosPickerItem?
    @State private var photoError: String?

    private var preferences: AppAppearancePreferences { store.preferences }

    var body: some View {
        FGPage(title: "Botones y bordes") {
            FGSection(title: "Botones", footer: "Para mover, cambiar de tamaño, añadir o quitar botones: Pausa › Botones, dentro del juego.") {
                IOSControlSkinCarousel(selection: $store.preferences.controlSkin)
                if preferences.controlSkin.takesPlayerColors {
                    FGColorRow(title: "Símbolos de los botones", systemImage: "character", tint: FG.sky,
                               selection: buttonColorBinding(\.touchControlColor))
                    FGColorRow(title: "Relleno de los botones", systemImage: "circle.fill", tint: FG.slate,
                               selection: buttonColorBinding(\.touchControlFillColor))
                    if preferences.paintsControls {
                        FGButtonRow(title: "Volver a los colores de FGplay", systemImage: "arrow.counterclockwise") {
                            store.preferences.touchControlColor = AppAppearancePreferences.default.touchControlColor
                            store.preferences.touchControlFillColor = AppAppearancePreferences.default.touchControlFillColor
                        }
                    }
                } else {
                    FGNote("El estilo \(preferences.controlSkin.displayName) tiene sus propios colores. Elige FGplay o FGplay clásico para usar los tuyos.")
                }
                FGSliderRow(title: "Opacidad de los controles", systemImage: "circle.dotted", tint: FG.grass,
                            value: $store.preferences.touchControlOpacity, range: 0.2...1, step: 0.05)
            }

            FGSection(title: "Bordes", tab: FG.sky) {
                FGChoiceRow(
                    title: "Alrededor del juego",
                    systemImage: "rectangle.inset.filled",
                    tint: FG.slate,
                    subtitle: "La consola toma el color del cartucho de cada juego.",
                    selection: Binding(
                        get: { preferences.gameBackdrop },
                        set: { newValue in
                            if newValue == .custom, preferences.customGameBackdropFile == nil {
                                // Nothing chosen yet: the picker below does it.
                                return
                            }
                            store.preferences.gameBackdrop = newValue
                        }
                    ),
                    options: [(.console, "Consola"), (.black, "Negro"), (.scene, "Paisaje"), (.custom, "Mi foto")]
                )
                PhotosPicker(selection: $backdropPhoto, matching: .images) {
                    IOSPhotoRowLabel(
                        title: preferences.customGameBackdropFile == nil ? "Elegir una foto para los bordes" : "Cambiar la foto de los bordes",
                        subtitle: nil
                    )
                }
                .buttonStyle(.plain)
            }

            FGSection(title: "Panel de rendimiento", footer: "Los números que puedes sacar mientras juegas.", tab: Color(rgb: 0x6A4FA0)) {
                FGColorRow(title: "Texto del HUD", systemImage: "textformat", tint: FG.sky,
                           selection: rgbaBinding(\.hudColor))
                FGColorRow(title: "Fondo del HUD", systemImage: "rectangle.fill", tint: FG.slate,
                           selection: rgbaBinding(\.hudFillColor))
                FGSliderRow(title: "Opacidad del HUD", systemImage: FGSymbol.named("gauge.with.dots.needle.33percent"), tint: FG.grass,
                            value: $store.preferences.hudOpacity, range: 0.2...1, step: 0.05)
            }
        }
        .fgOnChange(of: backdropPhoto) { _, item in importBackdrop(item) }
        .alert(
            "No se ha podido usar la foto",
            isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })
        ) {
            Button("Aceptar") { photoError = nil }
        } message: {
            Text(photoError ?? "")
        }
    }

    private func rgbaBinding(_ keyPath: WritableKeyPath<AppAppearancePreferences, AppRGBAColor>) -> Binding<Color> {
        Binding(
            get: { store.preferences[keyPath: keyPath].color },
            set: { store.preferences[keyPath: keyPath] = AppRGBAColor($0) }
        )
    }

    private func buttonColorBinding(_ keyPath: WritableKeyPath<AppAppearancePreferences, AppRGBAColor>) -> Binding<Color> {
        Binding(
            get: { store.preferences[keyPath: keyPath].color },
            set: { store.preferences[keyPath: keyPath] = AppRGBAColor($0).chosen }
        )
    }

    private func importBackdrop(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task { @MainActor in
            defer { backdropPhoto = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw IOSAppearanceImages.Failure.unreadable
                }
                store.preferences.customGameBackdropFile = try IOSAppearanceImages.shared.store(
                    data, kind: .gameBackdrop, replacing: preferences.customGameBackdropFile
                )
                store.preferences.gameBackdrop = .custom
            } catch {
                photoError = error.localizedDescription
            }
        }
    }
}

// MARK: - Preview

/// A small scene with the current look: background, a cartridge, a text box,
/// a button and the game controls.
private struct IOSAppearancePreview: View {
    let preferences: AppAppearancePreferences
    private static let sampleID = UUID(uuidString: "6F1E9A2B-4C8D-4F2A-9B3E-1D2C3B4A5F6E")!
    /// What the box, the button and the controls need with a cartridge of
    /// full size; a narrower page takes it from the cartridge.
    private static let comfortableWidth: CGFloat = 400
    @State private var width: CGFloat = comfortableWidth

    var body: some View {
        let shape = PixelRoundedRect(step: 4, steps: 2)
        HStack(alignment: .center, spacing: 14) {
            IOSSampleCartridge(style: preferences.cartridgeStyle,
                               plastic: preferences.cartridgePlastic(accent: nil, id: Self.sampleID))
                .frame(width: min(112, max(64, 112 - Self.comfortableWidth + width)))
            VStack(alignment: .leading, spacing: 10) {
                FGDialogBox(showsContinueArrow: true) {
                    Text("¡Bienvenido a FGplay!")
                        .fgText()
                        // Clear of the ▼ when the words fill the box.
                        .padding(.trailing, 10)
                }
                HStack(spacing: 10) {
                    Button {} label: {
                        Text("Jugar")
                            .fgText(.body, bold: true)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .buttonStyle(FGButtonStyle(kind: .primary, fullWidth: false))
                    .allowsHitTesting(false)
                    IOSSkinSample(skin: preferences.controlSkin, size: 40)
                }
            }
        }
        .padding(14)
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .background {
            FGSceneBackground()
                .clipShape(shape)
        }
        .overlay(shape.strokeBorder(FG.ink, lineWidth: 4))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vista previa de la apariencia")
    }
}

/// "Mi juego" in a cartridge of the given style: drawn or illustrated.
private struct IOSSampleCartridge: View {
    let style: AppCartridgeStyle
    let plastic: Color
    var isSelected = false

    var body: some View {
        if let frame = style.frame {
            FGFramedCartridge(frame: frame, isSelected: isSelected) {
                ZStack {
                    LinearGradient(colors: [FG.sky, FG.grass], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 20, weight: .black))
                        .foregroundStyle(.white)
                        .shadow(color: FG.ink, radius: 0, x: 1.5, y: 1.5)
                }
            }
        } else {
            FGCartridgeShell(plastic: plastic, isSelected: isSelected) {
                IOSSampleLabel(title: "Mi juego")
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
            }
        }
    }
}

private struct IOSSampleLabel: View {
    var title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                LinearGradient(colors: [FG.sky, FG.grass], startPoint: .top, endPoint: .bottom)
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 22, weight: .black))
                    .foregroundStyle(.white)
                    .shadow(color: FG.ink, radius: 0, x: 1.5, y: 1.5)
            }
            .frame(height: 54)
            .clipShape(PixelRoundedRect(step: 2, steps: 1))
            .overlay(PixelRoundedRect(step: 2, steps: 1).strokeBorder(.white, lineWidth: 2))
            Text(title)
                .fgText(.small)
                .foregroundStyle(.white)
                .shadow(color: FG.ink, radius: 0, x: 1, y: 1)
                .lineLimit(1)
        }
    }
}

// MARK: - Theme carousel

private struct IOSThemeCarousel: View {
    @Binding var selection: AppConsoleTheme

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(AppConsoleTheme.allCases) { theme in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { selection = theme }
                    } label: {
                        IOSThemeTile(theme: theme, isSelected: theme == selection)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme.displayName)
                    .accessibilityAddTraits(theme == selection ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
    }
}

/// A tiny console in the theme's own colours.
private struct IOSThemeTile: View {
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
                    FGDpadShape().fill(palette.color(\.ink)).frame(width: 20, height: 20)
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
                .lineLimit(2)
                .frame(width: 92)
        }
        .padding(6)
        .background {
            if isSelected { FGChipBackground(isSelected: true) }
        }
    }
}

// MARK: - Background gallery

private enum IOSBackgroundChoice: Hashable {
    case pixelWorld
    case scene(FGPixelScene)
    case photo
    case solid
    case gradient
    case system
}

private struct IOSBackgroundGallery: View {
    @ObservedObject var store: AppAppearancePreferencesStore
    @Binding var photoItem: PhotosPickerItem?

    private var current: IOSBackgroundChoice {
        let preferences = store.preferences
        switch preferences.background {
        case .scene:
            return FGPixelScene(rawValue: preferences.sceneID).map(IOSBackgroundChoice.scene) ?? .pixelWorld
        case .custom: return .photo
        case .solid: return .solid
        case .softGradient: return .gradient
        case .system: return .system
        }
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 10)], spacing: 12) {
            tile(.pixelWorld, title: store.preferences.scenery.displayName) {
                FGSceneryMiniature(scenery: store.preferences.scenery).scaledToFill()
            }
            ForEach(FGPixelScene.allCases) { scene in
                tile(.scene(scene), title: scene.displayName) {
                    FGPixelSceneSample(scene: scene)
                }
            }
            PhotosPicker(selection: $photoItem, matching: .images) {
                IOSGalleryTile(title: "Mi foto", isSelected: current == .photo) {
                    if let image = IOSAppearanceImages.shared.image(store.preferences.customBackgroundFile) {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else {
                        ZStack {
                            FG.slate
                            Image(systemName: FGSymbol.named("photo.badge.plus"))
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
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
                Color(uiColor: .systemBackground)
            }
        }
        .padding(.vertical, 12)
    }

    private func tile<Content: View>(
        _ choice: IOSBackgroundChoice,
        title: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { select(choice) }
        } label: {
            IOSGalleryTile(title: title, isSelected: current == choice, content: content)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(current == choice ? [.isButton, .isSelected] : .isButton)
    }

    private func select(_ choice: IOSBackgroundChoice) {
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
private struct IOSGalleryTile<Content: View>: View {
    let title: String
    let isSelected: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = PixelRoundedRect(step: 3, steps: 2)
        VStack(spacing: 6) {
            Color.clear
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay { content() }
                .clipShape(shape)
                .overlay(shape.strokeBorder(isSelected ? FG.sun : FG.ink, lineWidth: isSelected ? 5 : 3))
                .overlay(alignment: .topTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .black))
                            .foregroundStyle(FG.ink)
                            .frame(width: 22, height: 22)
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

private struct IOSCartridgeCarousel: View {
    let preferences: AppAppearancePreferences
    @Binding var selection: AppCartridgeStyle
    @Environment(\.fgCartridgeLook) private var look
    private static let sampleIDs: [AppCartridgeStyle: UUID] = Dictionary(
        uniqueKeysWithValues: AppCartridgeStyle.allCases.map { ($0, UUID()) }
    )

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(AppCartridgeStyle.galleryOrder) { style in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { selection = style }
                    } label: {
                        VStack(spacing: 8) {
                            IOSSampleCartridge(
                                style: style,
                                plastic: preferences.cartridgePlastic(
                                    accent: nil, id: Self.sampleIDs[style] ?? UUID()),
                                isSelected: style == selection
                            )
                            .environment(\.fgCartridgeLook, FGCartridgeLook(style: style, texture: look.texture))
                            .frame(width: 104, height: 150, alignment: .bottom)
                            Text(style.displayName)
                                .fgText(.small)
                                .foregroundStyle(FG.ink)
                                .multilineTextAlignment(.center)
                                .lineLimit(2, reservesSpace: true)
                                .frame(width: 104)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(style.displayName)
                    .accessibilityAddTraits(style == selection ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 4)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - Control skins

private struct IOSControlSkinCarousel: View {
    @Binding var selection: AppControlSkin

    /// Plastic of the console, where the buttons usually sit.
    private var skinWall: Color { Color(rgb: FGConsolePlastic(tint: 0x5B6FB5).base) }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(AppControlSkin.galleryOrder) { skin in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { selection = skin }
                    } label: {
                        VStack(spacing: 7) {
                            IOSSkinSample(skin: skin, size: 34)
                                .padding(10)
                                .frame(width: 112, height: 70)
                                .background {
                                    PixelRoundedRect(step: 3, steps: 2).fill(skinWall)
                                }
                                .overlay(PixelRoundedRect(step: 3, steps: 2).strokeBorder(
                                    skin == selection ? FG.sun : FG.ink, lineWidth: skin == selection ? 5 : 3))
                            Text(skin.displayName)
                                .fgText(.small)
                                .foregroundStyle(FG.ink)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Controles \(skin.displayName)")
                    .accessibilityAddTraits(skin == selection ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 4)
        }
        .scrollIndicators(.hidden)
    }
}

/// A d-pad and two face buttons drawn in a control skin.
private struct IOSSkinSample: View {
    let skin: AppControlSkin
    var size: CGFloat
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore

    var body: some View {
        Group {
            if skin == .fgplay {
                HStack(spacing: 4) {
                    FGConsoleCross(side: 58, face: appearance.preferences.consoleFace(.dark))
                    HStack(spacing: -12) {
                        consoleFace("B", .back).offset(y: 9)
                        consoleFace("A", .main).offset(y: -9)
                    }
                }
                .padding(-8)
            } else {
                HStack(spacing: size * 0.35) {
                    FGDpadView(activeKeys: [], skin: skin)
                        .frame(width: size, height: size)
                    HStack(spacing: 4) {
                        face("B").offset(y: size * 0.12)
                        face("A").offset(y: -size * 0.12)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func consoleFace(_ label: String, _ face: FGConsoleFace) -> some View {
        let side = CGSize(width: 38, height: 38)
        return FGConsoleButton(face: appearance.preferences.consoleFace(face), size: side) { FGConsoleLegend(text: label, size: side) }
    }

    @ViewBuilder
    private func face(_ label: String) -> some View {
        if let artwork = skin.artwork {
            let side = size * 0.62
            Image(artwork.face(label: label, isMain: label == "A"))
                .resizable()
                .interpolation(artwork.interpolation)
                .scaledToFit()
                .frame(width: side, height: side)
        } else {
            drawnFace(label)
        }
    }

    private func drawnFace(_ label: String) -> some View {
        let face = skin.face(
            label: label,
            userFill: appearance.preferences.touchControlFillColor.color,
            userSymbol: appearance.preferences.touchControlColor.color
        )
        let side = size * 0.62
        return ZStack {
            Circle().fill(face.fill)
            Circle().inset(by: 2).fill(LinearGradient(colors: [.white.opacity(face.gloss), .clear],
                                                      startPoint: .top, endPoint: .center))
            Circle().strokeBorder(face.rim, lineWidth: face.rimWidth)
                .shadow(color: face.glow ?? .clear, radius: face.glow == nil ? 0 : 4)
            Text(label)
                .font(.custom("Futura-Bold", size: side * 0.42))
                .foregroundStyle(face.symbol)
        }
        .frame(width: side, height: side)
    }
}

// MARK: - Rows

private struct IOSPhotoRowLabel: View {
    let title: String
    let subtitle: String?

    var body: some View {
        HStack(spacing: 10) {
            FGRowLabel(title: title, systemImage: "photo.on.rectangle.angled", tint: FG.grass, subtitle: subtitle)
            Spacer(minLength: 8)
            FGChevron()
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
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

private extension AppCartridgeStyle {
    /// The FGplay classic, then the illustrated cartridges, then the drawn ones.
    static var galleryOrder: [AppCartridgeStyle] {
        [.classic] + allCases.filter { $0.frame != nil } + allCases.filter { $0.frame == nil && $0 != .classic }
    }
}

private extension AppControlSkin {
    /// FGplay's own skin, then the illustrated skins, then the drawn ones.
    static var galleryOrder: [AppControlSkin] {
        [.fgplay] + allCases.filter { $0.artwork != nil } + allCases.filter { $0.artwork == nil && $0 != .fgplay }
    }
}
