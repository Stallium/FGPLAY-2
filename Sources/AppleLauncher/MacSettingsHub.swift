import CompatibilityKit
import PlayerCore
import SwiftUI

// The app's settings, inside the hero's house: a room for each thing, with
// its own way back.

enum MacSettingsPage: String, Hashable {
    case home, appearance, scenery, resources, earlierLibrary, privacy, legal, license, notices, libraries

    /// Where the back button goes; nil in the living room.
    var parent: MacSettingsPage? {
        switch self {
        case .home: nil
        case .appearance, .scenery, .resources, .earlierLibrary, .privacy, .legal: .home
        case .license, .notices, .libraries: .legal
        }
    }
}

struct MacSettingsScreen: View {
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @Binding var page: MacSettingsPage
    /// The places open from two pages, and go back to the right one.
    @State private var isInsideAppearance = false

    var body: some View {
        switch page {
        case .home: MacSettingsHub(appearance: appearance) { page = $0 }
        case .appearance: AppAppearanceSettingsView(store: appearance, onScenery: { isInsideAppearance = true; page = .scenery }, onBack: goBack)
        case .scenery: MacSceneryPage(store: appearance, onBack: goBack)
        case .resources: MacRTPSettingsView(onBack: goBack)
        case .earlierLibrary: MacEarlierLibraryPage(onBack: goBack)
        case .privacy: MacPrivacyPage(onBack: goBack)
        case .legal: MacLegalPage(onOpen: { page = $0 }, onBack: goBack)
        case .license: MacBundledTextPage(title: "Licencia GPL v3", fileName: FGLegalNotice.licenseFileName, onBack: goBack)
        case .notices: MacBundledTextPage(title: "Avisos de terceros", fileName: FGLegalNotice.noticesFileName, onBack: goBack)
        case .libraries: MacBundledTextPage(title: "Bibliotecas del motor", fileName: FGLegalNotice.engineLibrariesFileName, onBack: goBack)
        }
    }

    private func goBack() {
        if page == .scenery, isInsideAppearance {
            page = .appearance
        } else if let parent = page.parent {
            page = parent
        }
        isInsideAppearance = false
    }
}

struct MacSettingsHub: View {
    @ObservedObject var appearance: AppAppearancePreferencesStore
    let onOpen: (MacSettingsPage) -> Void

    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false
    @AppStorage(MacFastForwardPreferenceKey.speed) private var fastForwardSpeed = GameTimeScale.x200
    @AppStorage(MacFastForwardPreferenceKey.controllerMode) private var fastForwardMode = TurboInteractionMode.toggle
    @AppStorage(MacScreenshotScale.storageKey) private var screenshotScale = MacScreenshotScale.native
    @AppStorage(CloudSaveSyncPreferences.automaticUploadKey) private var automaticCloudUpload = true
    @AppStorage(FGCartridgeLaunchPreference.storageKey) private var showsCartridgeLaunch = true
    @State private var versionClicks = DeveloperModeUnlockCounter()
    @State private var versionMessage: String?

    var body: some View {
        MacHousePage(title: "Ajustes", showsLivingRoom: true) {
            playing
            valley
            FGSoundSection()
            saves
            about
        }
        .accessibilityIdentifier("mac.settings")
    }

    private var playing: some View {
        FGSection(title: "Al jugar", footer: "Cada juego recuerda además su pantalla, sus teclas y su mando: se cambian en su ficha.") {
            FGMenuPickerRow(
                title: "Avance rápido", systemImage: "forward.fill", selection: $fastForwardSpeed,
                options: GameTimeScale.fastForwardSpeeds.map { ($0, $0.displayName) }
            )
            FGMenuPickerRow(
                title: "R2 en el mando", systemImage: "gamecontroller.fill",
                subtitle: "Cómo acelera el juego.", selection: $fastForwardMode,
                options: [(.toggle, "Pulsar"), (.hold, "Mantener")]
            )
            FGMenuPickerRow(
                title: "Tamaño de las fotos", systemImage: "camera.fill",
                subtitle: "Agranda los píxeles sin difuminarlos.", selection: $screenshotScale,
                options: MacScreenshotScale.allCases.map { ($0, $0.title) }
            )
        }
    }

    private var valley: some View {
        FGSection(title: "Tu valle", tab: FG.sky) {
            FGLinkRow(title: "Paisaje", systemImage: "photo.fill", subtitle: appearance.preferences.scenerySummary) {
                onOpen(.scenery)
            }
            .accessibilityIdentifier("settings.scenery")
            FGLinkRow(title: "Apariencia", systemImage: "paintpalette.fill", subtitle: "Logo, colores, fondo y cartuchos.") {
                onOpen(.appearance)
            }
            .accessibilityIdentifier("settings.appearance")
            FGToggleRow(
                title: "Meter el cartucho", systemImage: "play.tv.fill",
                subtitle: "La escena que se ve mientras se abre un juego.", isOn: $showsCartridgeLaunch
            )
        }
    }

    private var saves: some View {
        FGSection(
            title: "Tus partidas", footer: "Para hacer una copia o recuperarla, abre la ficha del juego.",
            tab: Color(rgb: 0x6A4FA0)
        ) {
            FGToggleRow(
                title: "Subir a iCloud", systemImage: "icloud.fill",
                subtitle: CloudKitSaveSyncAvailability.hasRequiredEntitlements
                    ? "Al cerrar cada juego, cifradas."
                    : "iCloud no está disponible en esta versión de la app.",
                isOn: $automaticCloudUpload
            )
            .disabled(!CloudKitSaveSyncAvailability.hasRequiredEntitlements)
            if MacEarlierLibrary.isOffered {
                FGLinkRow(
                    title: MacEarlierLibrary.title, systemImage: "tray.and.arrow.down.fill",
                    subtitle: "Copia aquí los juegos y las partidas del FGplay descargado de la web."
                ) { onOpen(.earlierLibrary) }
                    .accessibilityIdentifier("settings.earlierLibrary")
            }
        }
    }

    private var about: some View {
        FGSection(title: "FGplay", footer: versionMessage, tab: Color(rgb: 0x8A5037)) {
            FGLinkRow(
                title: "Recursos RTP", systemImage: "shippingbox.fill",
                subtitle: "Los gráficos y sonidos de RPG Maker que algunos juegos necesitan."
            ) { onOpen(.resources) }
                .accessibilityIdentifier("settings.resources")
            FGLinkRow(title: FGPrivacyNotice.title, systemImage: "lock.fill", subtitle: FGPrivacyNotice.subtitle) {
                onOpen(.privacy)
            }
            .accessibilityIdentifier("settings.privacy.open")
            FGLinkRow(title: "Licencia y créditos", systemImage: "doc.text.fill", subtitle: "Software libre (GPL v3), sin garantía.") {
                onOpen(.legal)
            }
            Button(action: registerVersionClick) {
                HStack(spacing: 10) {
                    FGRowLabel(title: "Versión", systemImage: "info.circle.fill")
                    Spacer(minLength: 8)
                    FGRowValue(DeveloperModeUnlockCounter.versionText())
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.version")
            if developerMode {
                FGToggleRow(title: "Modo desarrollador", systemImage: "hammer.fill", isOn: $developerMode)
            }
        }
    }

    /// Seven clicks on the version toggle developer mode, as on iPhone and iPad.
    private func registerVersionClick() {
        switch versionClicks.registerClick() {
        case .none:
            break
        case .hint(let remaining):
            versionMessage = "Estás a \(remaining) \(remaining == 1 ? "clic" : "clics") del modo desarrollador."
        case .toggled:
            developerMode.toggle()
            versionMessage = developerMode
                ? "Modo desarrollador activado: verás los detalles técnicos de cada juego."
                : "Modo desarrollador desactivado."
        }
    }
}

// MARK: - Privacy and help

private struct MacPrivacyPage: View {
    let onBack: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        MacHousePage(title: FGPrivacyNotice.title, onBack: onBack) {
            FGSection(title: "Tus datos") { FGPrivacyTopics().textSelection(.enabled) }
            FGSection(title: "Ayuda", tab: FG.sky) {
                if let url = FGPrivacyNotice.supportURL {
                    FGLinkRow(title: "Ayuda y contacto", systemImage: "questionmark.circle.fill", value: "Web") { openURL(url) }
                }
                if let url = FGLegalNotice.communityURL {
                    FGLinkRow(title: "Escríbenos en X", systemImage: "globe", value: "@FGplay_2") { openURL(url) }
                }
                if let url = FGPrivacyNotice.policyURL {
                    FGLinkRow(title: "Política de privacidad", systemImage: "lock.fill", value: "Web") { openURL(url) }
                }
            }
        }
        .accessibilityIdentifier("settings.privacy")
    }
}

// MARK: - Licence

private struct MacLegalPage: View {
    let onOpen: (MacSettingsPage) -> Void
    let onBack: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        MacHousePage(title: "Licencia y créditos", onBack: onBack) {
            FGSection(title: "FGplay") {
                VStack(alignment: .leading, spacing: 14) {
                    Text(FGLegalNotice.copyright).fgText(.body, bold: true)
                    Text(FGLegalNotice.freeSoftware)
                    Text(FGLegalNotice.noWarranty).foregroundStyle(FG.inkSoft)
                    Text(FGLegalNotice.thirdParty)
                    Text(FGLegalNotice.notAffiliated).foregroundStyle(FG.inkSoft)
                }
                .fgText()
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
            }
            FGSection(title: "Para leer", footer: FGLegalNotice.sourceCodeNote, tab: FG.sky) {
                FGLinkRow(title: "Licencia GPL v3", systemImage: "doc.text.fill") { onOpen(.license) }
                FGLinkRow(title: "Avisos de terceros", systemImage: "doc.on.doc.fill") { onOpen(.notices) }
                FGLinkRow(title: "Bibliotecas del motor", systemImage: "books.vertical.fill") { onOpen(.libraries) }
                if let url = FGLegalNotice.sourceCodeURL {
                    FGLinkRow(title: "Código fuente", systemImage: "curlybraces", value: "GitHub") { openURL(url) }
                }
                if let url = FGLegalNotice.communityURL {
                    FGLinkRow(title: "FGplay en X", systemImage: "globe", value: "@FGplay_2") { openURL(url) }
                }
            }
        }
        .accessibilityIdentifier("settings.legal")
    }
}

/// A long text on plain paper, under the page's own header.
private struct MacBundledTextPage: View {
    let title: String
    let fileName: String
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            MacPageHeader(title: title, onBack: onBack)
                .padding(.horizontal, 20)
            // As wide as its lines, and as the windows of the other pages.
            FGBundledTextView(title: title, fileName: fileName)
                .frame(maxWidth: 640)
                .clipShape(PixelRoundedRect(step: fgPixel, steps: 2))
                .overlay(PixelRoundedRect(step: fgPixel, steps: 2).strokeBorder(FG.ink, lineWidth: 4))
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { FGHouseBackdrop().ignoresSafeArea() }
    }
}
