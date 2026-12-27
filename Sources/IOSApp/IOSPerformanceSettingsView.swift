import PlayerCore
import SwiftUI

struct IOSPerformanceSettingsView: View {
    @ObservedObject var store: AppPerformancePreferencesStore
    var showsDoneButton = true

    @Environment(\.dismiss) private var dismiss
    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false
    @State private var environmentRevision = 0

    var body: some View {
        FGPage(title: "Rendimiento") {
            FGSection(
                title: "Perfil",
                footer: "Solo afecta a la biblioteca, los menús y el HUD. No cambia la velocidad, la imagen ni el sonido de los juegos."
            ) {
                FGChoiceRow(
                    title: "Modo",
                    systemImage: FGSymbol.named("gauge.with.dots.needle.67percent"),
                    tint: FG.grass,
                    subtitle: modeExplanation,
                    selection: $store.preferences.mode,
                    options: AppPerformanceMode.allCases.map { ($0, $0.title) }
                )
                FGValueRow(title: "Modo en uso", systemImage: "checkmark.seal.fill", tint: FG.sky,
                           value: resolution.effectiveMode.title)
            }

            // Workload numbers help tune the app, not play: developer mode only.
            if developerMode {
                FGSection(title: "Ahorro real") {
                    FGValueRow(title: "Carátulas", systemImage: "photo.fill", tint: FG.berry,
                               value: "hasta \(resolution.workload.thumbnailMaximumPixelDimension) px")
                    FGValueRow(
                        title: "Animaciones auxiliares",
                        systemImage: "sparkles",
                        tint: FG.sun,
                        value: resolution.workload.allowsNonessentialInterfaceAnimations ? "Activadas" : "Reducidas"
                    )
                    FGValueRow(title: "Monitor", systemImage: "waveform.path.ecg", tint: FG.grass,
                               value: "cada \(resolution.workload.monitorRefreshInterval.formatted()) s")
                    FGValueRow(title: "Decodificaciones simultáneas", systemImage: "square.stack.3d.up.fill", tint: FG.sky,
                               value: resolution.workload.artworkMaximumConcurrentDecodes.formatted())
                    FGValueRow(
                        title: "Caché de carátulas",
                        systemImage: "tray.full.fill",
                        tint: FG.slate,
                        value: "\(resolution.workload.artworkMaximumCachedImages) · \(resolution.workload.artworkMaximumDecodedBytes.formatted(.byteCount(style: .memory)))"
                    )
                    FGValueRow(
                        title: "Precarga",
                        systemImage: "arrow.down.circle.fill",
                        tint: FG.sky,
                        value: resolution.workload.artworkPrefetchCount == 0
                            ? "Desactivada"
                            : "\(resolution.workload.artworkPrefetchCount) carátulas"
                    )
                    FGValueRow(
                        title: "Superficies",
                        systemImage: "square.on.square",
                        tint: FG.slate,
                        value: resolution.workload.usesReducedTranslucency ? "Opacas" : "Material controlado"
                    )
                }
            }

            FGSection(title: "Estado del dispositivo") {
                FGValueRow(title: "Bajo consumo", systemImage: FGSymbol.named("battery.25percent"), tint: FG.sun,
                           value: processInfo.isLowPowerModeEnabled ? "Activo" : "Inactivo")
                FGValueRow(title: "Estado térmico", systemImage: "thermometer.medium", tint: FG.berry,
                           value: thermalSeverity.title)
                FGValueRow(
                    title: "Capacidad gráfica",
                    systemImage: "cpu.fill",
                    tint: FG.sky,
                    value: currentIOSPerformanceCapabilityTier == .highPerformance ? "Alta" : "Estándar"
                )
                FGValueRow(title: "Recomendación", systemImage: "lightbulb.fill", tint: FG.sunDeep,
                           value: resolution.recommendation.title)
            }

            FGSection {
                FGButtonRow(title: "Restaurar modo automático", systemImage: "arrow.counterclockwise", tint: FG.slate) {
                    store.reset()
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
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            environmentRevision &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            environmentRevision &+= 1
        }
    }

    private var processInfo: ProcessInfo {
        _ = environmentRevision
        return .processInfo
    }

    private var thermalSeverity: AppThermalSeverity {
        AppThermalSeverity(processInfoThermalState: processInfo.thermalState)
    }

    private var resolution: AppPerformanceResolution {
        store.resolution(
            lowPowerMode: processInfo.isLowPowerModeEnabled,
            thermalSeverity: thermalSeverity,
            capabilityTier: currentIOSPerformanceCapabilityTier
        )
    }

    private var modeExplanation: String {
        switch store.preferences.mode {
        case .automatic: "Se adapta a la capacidad gráfica, al modo de bajo consumo y a la temperatura del dispositivo."
        case .balanced: "Equilibra nitidez, fluidez y consumo."
        case .efficient: "Reduce trabajo visual auxiliar en dispositivos con menos margen."
        case .quality: "Prioriza carátulas y actualizaciones visuales más frecuentes."
        }
    }
}

private extension AppPerformanceMode {
    var title: String {
        switch self {
        case .automatic: "Automático"
        case .balanced: "Equilibrado"
        case .efficient: "Eficiente"
        case .quality: "Calidad"
        }
    }
}

private extension AppThermalSeverity {
    var title: String {
        switch self {
        case .nominal: "Normal"
        case .fair: "Templado"
        case .serious: "Elevado"
        case .critical: "Crítico"
        }
    }
}
