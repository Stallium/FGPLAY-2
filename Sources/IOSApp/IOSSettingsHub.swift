import PlayerCore
import SwiftUI

/// The app's settings, inside the hero's house.
struct IOSSettingsHub: View {
    @ObservedObject var appearance: AppAppearancePreferencesStore
    @ObservedObject var performance: AppPerformancePreferencesStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false
    @AppStorage(IOSFastForwardPreferenceKey.speed) private var fastForwardSpeed = IOSFastForwardSpeed.x2
    @AppStorage("ios.controls.hapticsEnabled") private var hapticsEnabled = true
    @AppStorage(FGCartridgeLaunchPreference.storageKey) private var showsCartridgeLaunch = true
    @AppStorage(CloudSaveSyncPreferences.automaticUploadKey) private var automaticCloudUpload = true
    @State private var versionTapCount = 0
    @State private var versionTapMessage: String?

    private static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }

    /// Seven taps on the version toggle developer mode, as on iOS itself.
    private func registerVersionTap() {
        versionTapCount += 1
        let remaining = FGplayDeveloperMode.unlockTapCount - versionTapCount
        if remaining <= 0 {
            developerMode.toggle()
            versionTapCount = 0
            versionTapMessage = developerMode
                ? "Modo desarrollador activado: verás detalles técnicos en errores y diagnósticos."
                : "Modo desarrollador desactivado."
        } else if remaining <= 3 {
            versionTapMessage = "Estás a \(remaining) \(remaining == 1 ? "toque" : "toques") del modo desarrollador."
        }
    }

    var body: some View {
        NavigationStack {
            FGPage(title: "Ajustes", showsLivingRoom: true) {
                playing
                valley
                FGSoundSection()
                saves
                about
            }
            .toolbar {
                FGBarItem(placement: .confirmationAction) {
                    FGToolbarButton(title: "Hecho") { dismiss() }
                }
            }
        }
    }

    private var playing: some View {
        FGSection(title: "Al jugar", footer: "Cada juego recuerda además sus botones y su imagen: se cambian en su menú de pausa.") {
            FGNavigationRow(title: "Botones y bordes", systemImage: "gamecontroller.fill", subtitle: "Valen para todos los juegos.") {
                IOSGameLookSettingsView(store: appearance)
            }
            FGMenuPickerRow(
                title: "Avance rápido", systemImage: "forward.fill", selection: $fastForwardSpeed,
                options: IOSFastForwardSpeed.allCases.map { ($0, $0.title) }
            )
            FGToggleRow(title: "Vibrar al pulsar", systemImage: "iphone.radiowaves.left.and.right", isOn: $hapticsEnabled)
            FGNavigationRow(
                title: "Rendimiento", systemImage: FGSymbol.named("gauge.with.dots.needle.67percent"),
                subtitle: "Fluidez, batería y temperatura."
            ) {
                IOSPerformanceSettingsView(store: performance, showsDoneButton: false)
            }
        }
    }

    private var valley: some View {
        FGSection(title: "Tu valle", tab: FG.sky) {
            IOSSceneryRow(store: appearance)
            FGNavigationRow(title: "Apariencia", systemImage: "paintpalette.fill", subtitle: "Logo, colores, fondo y cartuchos.") {
                IOSAppearanceSettingsView(store: appearance, showsDoneButton: false)
            }
            FGToggleRow(
                title: "Meter el cartucho", systemImage: "play.tv.fill",
                subtitle: "La escena que se ve mientras se abre un juego.", isOn: $showsCartridgeLaunch
            )
        }
    }

    private var saves: some View {
        FGSection(
            title: "Tus partidas",
            footer: "Para hacer una copia o recuperarla, abre la ficha del juego.",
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
        }
    }

    private var about: some View {
        FGSection(title: "FGplay", footer: versionTapMessage, tab: Color(rgb: 0x8A5037)) {
            FGNavigationRow(
                title: "Recursos RTP", systemImage: "shippingbox.fill",
                subtitle: "Los gráficos y sonidos de RPG Maker que algunos juegos necesitan."
            ) {
                IOSRTPSettingsView()
            }
            FGNavigationRow(title: FGPrivacyNotice.title, systemImage: "lock.fill", subtitle: FGPrivacyNotice.subtitle) {
                IOSPrivacyPage()
            }
            .accessibilityIdentifier("settings.privacy.open")
            FGNavigationRow(title: "Licencia y créditos", systemImage: "doc.text.fill", subtitle: "Software libre (GPL v3), sin garantía.") {
                IOSLegalPage()
            }
            Button(action: registerVersionTap) {
                HStack(spacing: 10) {
                    FGRowLabel(title: "Versión", systemImage: "info.circle.fill")
                    Spacer(minLength: 8)
                    FGRowValue(Self.versionText)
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
}

private struct IOSPrivacyPage: View {
    var body: some View {
        FGPage(title: FGPrivacyNotice.title) {
            FGSection(title: "Tus datos") { FGPrivacyTopics() }
            FGSection(title: "Ayuda", tab: FG.sky) {
                if let url = FGPrivacyNotice.supportURL {
                    IOSWebRow(title: "Ayuda y contacto", systemImage: "questionmark.circle.fill", value: "Web", url: url)
                }
                if let url = FGLegalNotice.communityURL {
                    IOSWebRow(title: "Escríbenos en X", systemImage: "globe", value: "@FGplay_2", url: url)
                }
                if let url = FGPrivacyNotice.policyURL {
                    IOSWebRow(title: "Política de privacidad", systemImage: "lock.fill", value: "Web", url: url)
                }
            }
        }
        .accessibilityIdentifier("settings.privacy")
    }
}

private struct IOSLegalPage: View {
    var body: some View {
        FGPage(title: "Licencia y créditos") {
            FGSection(title: "FGplay") {
                VStack(alignment: .leading, spacing: 14) {
                    Text(FGLegalNotice.copyright).fgText(.body, bold: true)
                    Text(FGLegalNotice.freeSoftware)
                    Text(FGLegalNotice.noWarranty).foregroundStyle(FG.inkSoft)
                    Text(FGLegalNotice.thirdParty)
                    Text(FGLegalNotice.notAffiliated).foregroundStyle(FG.inkSoft)
                }
                .fgText()
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
            }
            FGSection(title: "Para leer", footer: FGLegalNotice.sourceCodeNote, tab: FG.sky) {
                FGNavigationRow(title: "Licencia GPL v3", systemImage: "doc.text.fill") {
                    IOSLegalText(title: "Licencia GPL v3", fileName: FGLegalNotice.licenseFileName)
                }
                FGNavigationRow(title: "Avisos de terceros", systemImage: "doc.on.doc.fill") {
                    IOSLegalText(title: "Avisos de terceros", fileName: FGLegalNotice.noticesFileName)
                }
                FGNavigationRow(title: "Bibliotecas del motor", systemImage: "books.vertical.fill") {
                    IOSLegalText(title: "Bibliotecas", fileName: FGLegalNotice.engineLibrariesFileName)
                }
                if let url = FGLegalNotice.sourceCodeURL {
                    IOSWebRow(title: "Código fuente", systemImage: "curlybraces", value: "GitHub", url: url)
                }
                if let url = FGLegalNotice.communityURL {
                    IOSWebRow(title: "FGplay en X", systemImage: "globe", value: "@FGplay_2", url: url)
                }
            }
        }
        .accessibilityIdentifier("settings.legal")
    }
}

/// Opens a page of the web.
private struct IOSWebRow: View {
    let title: String
    let systemImage: String
    let value: String
    let url: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(url) } label: {
            FGRowStack {
                FGRowLabel(title: title, systemImage: systemImage)
                Spacer(minLength: 8)
                FGRowValue(value)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isLink)
    }
}

/// A whole licence. Half open like a book it is read on the first page.
private struct IOSLegalText: View {
    let title: String
    let fileName: String
    @Environment(\.fgScreenShape) private var screenShape
    @State private var isBook = false

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets, width = proxy.size.width + insets.leading + insets.trailing
            let fold = screenShape.matching(CGSize(width: width, height: proxy.size.height + insets.top + insets.bottom)).fold
            let hinge = fold.flatMap { $0.isHalfOpen && !$0.isHorizontal ? $0.frame : nil }
            // Its own name would come back to the middle of the bar.
            FGBundledTextView(title: isBook ? "" : title, fileName: fileName)
                .padding(.trailing, hinge.map { max(0, width - insets.trailing - $0.minX) } ?? 0)
                .fgOnChange(of: hinge != nil, initial: true) { _, isOnePage in isBook = isOnePage }
        }
        .background { FG.paper.ignoresSafeArea() }
        .modifier(FGPageBar(title: title, isBook: isBook))
    }
}
