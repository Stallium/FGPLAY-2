import CompatibilityKit
import PlayerCore
import RGSSRuntimeKit
import SwiftUI
import UniformTypeIdentifiers

// Developer mode: how the engine runs a game, its profile, its certification
// and its records. Extra windows at the foot of the game's page.

struct MacGameDeveloperWindows: View {
    @EnvironmentObject private var model: LibraryViewModel
    @AppStorage("game_detail_logs_expanded") private var logsExpanded = false
    /// The profile being edited; nothing changes until it is saved.
    @State private var draft: GameRecord
    @State private var isImportingManifest = false
    let game: GameRecord

    init(game: GameRecord) {
        self.game = game
        _draft = State(initialValue: game)
    }

    var body: some View {
        VStack(spacing: 24) {
            details
            runtimeProfile
            compatibilityProfile
            certification
            records
        }
        .task(id: model.selectedGameID) {
            await model.refreshCertificationReport()
            await reloadDiagnosticsForCurrentSelection()
        }
        .onChange(of: logsExpanded) { _, _ in
            Task { await reloadDiagnosticsForCurrentSelection() }
        }
        .onChange(of: game.lastPlayedAt) { _, lastPlayedAt in
            // Keep the editable draft in step with the launch history, so a
            // later profile save cannot write an older date back.
            draft.lastPlayedAt = lastPlayedAt
        }
        .fileImporter(isPresented: $isImportingManifest, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                Task { @MainActor in
                    await model.importCertificationManifest(from: url)
                    if let updated = model.games.first(where: { $0.id == draft.id }) { draft = updated }
                }
            case .failure(let error):
                model.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Details

    private var details: some View {
        FGSection(title: "Detalles técnicos", tab: FG.slate) {
            FGValueRow(title: "Runtime", value: draft.runtimeKind.rawValue)
            FGValueRow(title: "Backend", value: draft.runtimeBackend.displayName)
            FGValueRow(title: "Certificación", value: draft.certificationState.displayName)
            if draft.runtimeKind == .rgss {
                FGValueRow(title: "Modo de runtime", value: draft.runtimeSelectionMode == .automatic ? "Automático" : "Manual")
                FGValueRow(title: "Ruby efectivo", value: effectiveRubyVersion.rawValue)
                if let version = draft.detectedBundledRubyVersion { FGValueRow(title: "Ruby embebido", value: version) }
                if let reason = draft.runtimeRecommendationReason { FGNote("Motivo: \(reason)") }
            }
            if let source = draft.sourceURL?.path(percentEncoded: false) ?? draft.importedURL?.path(percentEncoded: false) {
                FGNote(source).textSelection(.enabled)
            }
            if let certifiedRuntimeStatusMessage { FGNote(certifiedRuntimeStatusMessage) }
            if let report = model.selectedCertificationReport, report.gameID == draft.id {
                FGValueRow(title: "Resultado verificable", value: report.result.rawValue)
                FGValueRow(title: "Última prueba", value: report.testedAt.formatted(date: .abbreviated, time: .shortened))
                FGValueRow(title: "Build", value: String(report.fingerprint.app.prefix(12)))
                FGValueRow(title: "Helper", value: String(report.fingerprint.helper.prefix(12)))
                FGValueRow(title: "Rendimiento", value: String(
                    format: "%.2f/%.0f FPS · p95 %.2f ms",
                    report.metrics.effectiveFPS, report.metrics.targetFPS, report.metrics.p95FrameTimeMilliseconds
                ))
                if let invalidationReason = report.invalidationReason { FGNote(invalidationReason) }
            }
        }
    }

    // MARK: Profile

    private var runtimeProfile: some View {
        FGSection(title: "Runtime Profile", tab: FG.slate) {
            if draft.runtimeKind == .rgss {
                FGChoiceRow(title: "Selección", selection: $draft.runtimeSelectionMode, options: [
                    (.automatic, "Automático"), (.manual, "Manual"),
                ])
                .onChange(of: draft.runtimeSelectionMode) { _, newMode in
                    if newMode == .automatic { draft.runtimeProfile.rubyVersion = effectiveRubyVersion }
                }
                if draft.runtimeSelectionMode == .manual {
                    FGChoiceRow(
                        title: "Ruby", selection: $draft.runtimeProfile.rubyVersion,
                        options: RGSSRubyVersion.allCases.map { ($0, $0.rawValue) }
                    )
                } else {
                    FGValueRow(title: "Ruby automático", value: effectiveRubyVersion.rawValue)
                }
                FGChoiceRow(
                    title: "Pacing RGSS", selection: $draft.runtimeProfile.rgssFramePacingMode,
                    options: RGSSFramePacingMode.allCases.map { ($0, $0.displayName) }
                )
                .onChange(of: draft.runtimeProfile.rgssFramePacingMode) { oldMode, newMode in
                    if newMode == .custom { seedCustomPacing(for: oldMode) }
                }
                if draft.engine == .rgssXP, draft.runtimeProfile.rgssFramePacingMode == .displayRefresh {
                    FGNote("Suavidad pantalla prioriza fluidez y puede alterar el timing frente a los 40 FPS originales.")
                }
                if draft.runtimeProfile.rgssFramePacingMode == .custom {
                    FGToggleRow(title: "Usar fixed framerate manual", isOn: hasCustomFixedFramerateBinding)
                    if draft.runtimeProfile.customFixedFramerate != nil {
                        FGSliderRow(
                            title: "Fixed framerate",
                            value: Binding(
                                get: { Double(customFixedFramerateBinding.wrappedValue) },
                                set: { customFixedFramerateBinding.wrappedValue = Int($0.rounded()) }
                            ),
                            range: 0 ... 240, step: 1, format: { "\(Int($0)) FPS" }
                        )
                    }
                    FGToggleRow(title: "Sync con refresco", isOn: $draft.runtimeProfile.customSyncToRefreshrate)
                    FGToggleRow(title: "VSync", isOn: $draft.runtimeProfile.customVSync)
                    FGToggleRow(title: "Frame skip", isOn: $draft.runtimeProfile.customFrameSkip)
                }
            }
            FGToggleRow(title: "Path cache", isOn: $draft.runtimeProfile.usePathCache)
            FGToggleRow(title: "HTTP server / custom scheme", isOn: $draft.runtimeProfile.useHTTPServer)
            FGToggleRow(title: "Downscale bitmaps", isOn: $draft.runtimeProfile.useDownscale)
            FGToggleRow(title: "Aspect ratio fijo", isOn: $draft.runtimeProfile.fixedAspectRatio)
            FGSliderRow(
                title: "Escala de fuente", value: $draft.runtimeProfile.fontScale, range: 0.5 ... 1.5,
                format: { String(format: "%.2f", $0) }
            )
        }
    }

    private var compatibilityProfile: some View {
        FGSection(title: "Compatibility Profile", tab: FG.slate) {
            FGToggleRow(title: "Pokemon Essentials fixes", isOn: $draft.compatibilityProfile.pokemonEssentialsFixes)
            FGToggleRow(
                title: "Pokemon Essentials parity overlay", subtitle: "Usa el puente de input raw internamente.",
                isOn: $draft.compatibilityProfile.pokemonEssentialsParityOverlay
            )
            FGToggleRow(title: "Pokemon input override", isOn: $draft.compatibilityProfile.pokemonInputOverride)
                .disabled(draft.compatibilityProfile.pokemonEssentialsParityOverlay)
            FGToggleRow(title: "Disable autotiles", isOn: $draft.compatibilityProfile.disableAutoTiles)
            FGToggleRow(title: "Inori tilemap fix", isOn: $draft.compatibilityProfile.inoriTilemapFix)
            FGToggleRow(title: "Map optimizer", isOn: $draft.compatibilityProfile.mapOptimizer)
            FGFlowLayout(spacing: 8, lineSpacing: 8) {
                Button { model.save(draft) } label: { Text("Guardar perfil").fgText() }
                    .buttonStyle(FGChipStyle(isSelected: true))
                Button { model.launch(draft) } label: { Text("Lanzar con este perfil").fgText() }
                    .buttonStyle(FGChipStyle(isSelected: false))
                    .disabled(model.isPokemonAnilMaintenanceActive)
            }
            .padding(.vertical, 10)
        }
    }

    // MARK: Certification

    private var certification: some View {
        FGSection(title: "Evidencia de certificación", tab: FG.slate) {
            FGNote("Importa el manifiesto JSON generado por la campaña de pruebas. La app recalcula todos los hashes, exige tres arranques, diez minutos automatizados, veinte minutos manuales, capturas y métricas estrictas antes de certificar.")
            FGButtonRow(title: "Seleccionar manifiesto de evidencia…", systemImage: "doc.badge.plus") { isImportingManifest = true }
                .disabled(model.isBusy)
            if let message = model.certificationImportMessage { FGNote(message) }
        }
    }

    // MARK: Records

    private var records: some View {
        FGSection(title: "Diagnósticos", tab: FG.slate) {
            FGToggleRow(title: "Ver los registros", isOn: $logsExpanded)
            DiagnosticsSummaryCard(summary: model.diagnosticsSummary)
            if model.hasActiveRGSSSession(for: draft.id) {
                FGNote("Hay una sesión RGSS activa. El histórico queda congelado aquí y los logs vivos se muestran en la ventana de lanzamiento.")
            } else if model.hasActiveNativeXPSession(for: draft.id) {
                FGNote("Hay una sesión XP nativa activa. El histórico queda congelado aquí y el estado vivo se muestra en la ventana nativa.")
            } else if logsExpanded {
                if model.diagnostics.isEmpty {
                    FGNote("Sin logs en el tramo visible.")
                } else {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(model.diagnostics) { DiagnosticRowView(diagnostic: $0) }
                    }
                }
            }
        }
    }

    private var effectiveRubyVersion: RGSSRubyVersion {
        if draft.runtimeSelectionMode == .manual {
            return draft.runtimeProfile.rubyVersion
        }
        return draft.recommendedRubyVersion ?? RuntimeProfile.default(for: draft.engine).rubyVersion
    }

    private var hasCustomFixedFramerateBinding: Binding<Bool> {
        Binding(
            get: { draft.runtimeProfile.customFixedFramerate != nil },
            set: { enabled in
                draft.runtimeProfile.customFixedFramerate = enabled ? defaultLegacyFixedFramerate : nil
            }
        )
    }

    private var customFixedFramerateBinding: Binding<Int> {
        Binding(
            get: { draft.runtimeProfile.customFixedFramerate ?? defaultLegacyFixedFramerate },
            set: { newValue in
                draft.runtimeProfile.customFixedFramerate = max(0, newValue)
            }
        )
    }

    private var defaultLegacyFixedFramerate: Int {
        switch draft.engine {
        case .rgssXP:
            40
        case .rgssVX, .rgssVXAce:
            60
        case .rmmv, .rmmz, .gameMaker8:
            0
        }
    }


    private var certifiedRuntimeStatusMessage: String? {
        guard draft.runtimeBackend == .nativeMKXP else {
            return nil
        }
        switch draft.certificationState {
        case .certified:
            return "Certificado con evidencia automatizada, métricas estrictas y recorrido manual."
        case .candidate:
            return "Perfil candidato: todavía no existe evidencia suficiente para anunciarlo como jugable."
        case .uncertified:
            return "No probado: el launcher no afirmará compatibilidad hasta completar la certificación."
        }
    }

    private func seedCustomPacing(for previousMode: RGSSFramePacingMode) {
        switch previousMode {
        case .legacyFixed:
            draft.runtimeProfile.customFixedFramerate = defaultLegacyFixedFramerate
            draft.runtimeProfile.customSyncToRefreshrate = false
            draft.runtimeProfile.customVSync = draft.runtimeProfile.vsync
            draft.runtimeProfile.customFrameSkip = draft.runtimeProfile.frameSkip > 0
        case .engineDefault:
            draft.runtimeProfile.customFixedFramerate = nil
            draft.runtimeProfile.customSyncToRefreshrate = false
            draft.runtimeProfile.customVSync = false
            draft.runtimeProfile.customFrameSkip = false
        case .displayRefresh:
            draft.runtimeProfile.customFixedFramerate = 0
            draft.runtimeProfile.customSyncToRefreshrate = true
            draft.runtimeProfile.customVSync = false
            draft.runtimeProfile.customFrameSkip = false
        case .custom:
            break
        }
    }

    private func reloadDiagnosticsForCurrentSelection() async {
        await Task.yield()
        await model.refreshDiagnosticsSummary()
        if logsExpanded {
            await model.loadDiagnosticsTail(limit: 200)
        } else {
            model.clearLoadedDiagnostics()
        }
    }
}
