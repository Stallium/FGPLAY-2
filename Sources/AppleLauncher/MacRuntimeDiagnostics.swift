import CompatibilityKit
import PlayerCore
import RGSSRuntimeKit
import SwiftUI

// Developer mode: the records of a session and of a game.

/// Engine details for developer mode: start-up, runner, prepared files and
/// logs of the running session.
struct MacRuntimeDiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: RGSSLaunchSession
    @AppStorage("rgss_launch_logs_expanded") private var logsExpanded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                Section("Estado") {
                    switch session.state {
                    case .idle:
                        Text("Sesion preparada; esperando arranque.")
                    case .launching:
                        Text("Iniciando helper mkxp-z...")
                    case .running(let pid):
                        Text("Ejecutándose con PID \(pid).")
                    case .stalled(let message):
                        Text("Stalled: \(message)")
                    case .stopping:
                        Text("Cerrando helper y liberando recursos...")
                    case .exited(let code):
                        Text("Finalizado con código \(code).")
                    case .failed(let message):
                        Text("Error: \(message)")
                    }

                    if session.shutdownProgress.stage != .idle {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                if session.shutdownProgress.stage != .completed,
                                   session.shutdownProgress.stage != .failed {
                                    ProgressView().controlSize(.small)
                                }
                                Text(session.shutdownProgress.message)
                            }
                            LabeledContent(
                                "Etapa de cierre",
                                value: session.shutdownProgress.stage.displayName
                            )
                            LabeledContent(
                                "Duración",
                                value: "\(session.shutdownProgress.elapsedMilliseconds) ms"
                            )
                            if session.shutdownProgress.wasForced {
                                Text("Cierre forzado: la última escritura podría estar incompleta.")
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(10)
                        .background(FG.ink.opacity(0.06), in: PixelRoundedRect(step: fgPixel, steps: 1))
                    }

                    if session.request.runtimeBackend == .nativeMKXP {
                        Text("mkxp-z nativo activo. El estado certificado solo se concede mediante un informe verificable.")
                            .foregroundStyle(.secondary)
                    }

                    LabeledContent("Preparacion", value: session.logSummary.preparationStatus.displayName)
                    LabeledContent("Arranque", value: session.logSummary.startupStatus.displayName)
                    LabeledContent("Pacing launcher", value: session.request.runtimeProfile.rgssFramePacingMode.displayName)
                    if let lastStartupMilestone = session.logSummary.lastStartupMilestone {
                        LabeledContent("Ultimo milestone", value: lastStartupMilestone.displayName)
                    }
                    LabeledContent("Proceso vivo", value: session.logSummary.processAlive ? "Si" : "No")
                    if let rendererReadyAt = session.logSummary.rendererReadyAt {
                        LabeledContent("renderer_ready", value: rendererReadyAt.formatted(date: .numeric, time: .standard))
                        if session.logSummary.firstFramePresentedAt == nil {
                            LabeledContent("Desde renderer_ready", value: elapsedString(since: rendererReadyAt))
                        }
                    }
                    if let firstFramePresentedAt = session.logSummary.firstFramePresentedAt {
                        LabeledContent("first_frame_presented", value: firstFramePresentedAt.formatted(date: .numeric, time: .standard))
                    }
                    if session.logSummary.stalledBeforeFirstFrame {
                        Text(session.logSummary.stallMessage ?? "Se detecto un stall antes del primer frame.")
                            .foregroundStyle(.yellow)
                    }
                }

                if !session.logSummary.reachedStartupMilestones.isEmpty {
                    Section("Milestones") {
                        ForEach(session.logSummary.reachedStartupMilestones) { milestone in
                            Text(milestone.displayName)
                        }
                    }
                }

                if let prepared = session.prepared {
                    Section("Runner") {
                        Text("Solicitado: \(prepared.requestedRunnerVariant.rawValue)")
                        Text("Seleccionado: \(prepared.selectedRunnerVariant.rawValue)")
                        if let selectionReason = prepared.selectionReason {
                            Text(selectionReason)
                                .foregroundStyle(.yellow)
                        }
                        if let fallbackReason = prepared.fallbackReason {
                            Text(fallbackReason)
                                .foregroundStyle(.yellow)
                        }
                        if let bundleURL = prepared.runnerBundleURL {
                            Text("Bundle: \(bundleURL.path(percentEncoded: false))")
                        } else {
                            Text("No se ha encontrado helper embebido.")
                        }
                        if let executableURL = prepared.runnerExecutableURL {
                            Text("Ejecutable: \(executableURL.path(percentEncoded: false))")
                        }
                    }

                    Section("Resumen") {
                        ForEach(prepared.summary, id: \.self) { line in
                            Text(line)
                        }
                    }

                    Section("Archivos preparados") {
                        Text(prepared.generatedConfigURL.path(percentEncoded: false))
                        ForEach(prepared.effectivePreloadScriptURLs, id: \.path) { url in
                            Text(url.lastPathComponent)
                        }
                    }
                }

                Section("Logs") {
                    DiagnosticsSummaryCard(
                        summary: RuntimeDiagnosticsSummary(
                            totalEvents: session.logSummary.totalEvents,
                            warningEvents: session.logSummary.warningEvents,
                            errorEvents: session.logSummary.errorEvents,
                            lastTimestamp: session.logSummary.lastTimestamp,
                            topMessages: session.logSummary.topMessages
                        )
                    )

                    LabeledContent("Flushes persistidos", value: "\(session.logSummary.persistedFlushes)")
                    LabeledContent("Eventos stderr", value: "\(session.logSummary.stderrEvents)")
                    LabeledContent("Frames largos", value: "\(session.logSummary.longFrameCount)")
                    if let longFrameMilliseconds = session.logSummary.lastLongFrameMilliseconds {
                        LabeledContent("Último frame largo", value: String(format: "%.1f ms", longFrameMilliseconds))
                    }
                    if let maxFrameMilliseconds = session.logSummary.maxFrameMilliseconds {
                        LabeledContent("Pico de frame", value: String(format: "%.1f ms", maxFrameMilliseconds))
                    }
                    if let pacingMode = session.logSummary.lastFramePacingMode {
                        LabeledContent("Pacing runtime", value: pacingMode)
                    }
                    if let targetFPS = session.logSummary.lastFramePacingTargetFPS {
                        LabeledContent("Target FPS", value: "\(targetFPS)")
                    }
                    if let targetFrameMilliseconds = session.logSummary.lastFramePacingTargetMilliseconds {
                        LabeledContent("Target frame", value: String(format: "%.2f ms", targetFrameMilliseconds))
                    }
                    if let effectiveFPS = session.logSummary.lastEffectiveFPS {
                        LabeledContent("FPS efectivos", value: String(format: "%.2f", effectiveFPS))
                    }
                    if let p50 = session.logSummary.lastFrameP50Milliseconds {
                        LabeledContent("Frame p50", value: String(format: "%.2f ms", p50))
                    }
                    if let p95 = session.logSummary.lastFrameP95Milliseconds {
                        LabeledContent("Frame p95", value: String(format: "%.2f ms", p95))
                    }
                    if let p99 = session.logSummary.lastFrameP99Milliseconds {
                        LabeledContent("Frame p99", value: String(format: "%.2f ms", p99))
                    }
                    if let lastWorkMilliseconds = session.logSummary.lastFrameWorkMilliseconds {
                        LabeledContent("Último work", value: String(format: "%.2f ms", lastWorkMilliseconds))
                    }
                    if let lastOversleepMilliseconds = session.logSummary.lastFrameOversleepMilliseconds {
                        LabeledContent("Último oversleep", value: String(format: "%.2f ms", lastOversleepMilliseconds))
                    }
                    if let maxOversleepMilliseconds = session.logSummary.maxFrameOversleepMilliseconds {
                        LabeledContent("Pico oversleep", value: String(format: "%.2f ms", maxOversleepMilliseconds))
                    }
                    if let inputSnapshotMilliseconds = session.logSummary.lastInputSnapshotMilliseconds {
                        LabeledContent("Input snapshot", value: String(format: "%.3f ms", inputSnapshotMilliseconds))
                    }
                    if let inputDispatchMilliseconds = session.logSummary.lastInputDispatchMilliseconds {
                        LabeledContent("Input dispatch", value: String(format: "%.3f ms", inputDispatchMilliseconds))
                    }
                    if let playerUpdateMilliseconds = session.logSummary.lastPlayerUpdateMilliseconds {
                        LabeledContent("Player update", value: String(format: "%.3f ms", playerUpdateMilliseconds))
                    }
                    if let sceneMapMilliseconds = session.logSummary.lastSceneMapMilliseconds {
                        LabeledContent("Scene_Map", value: String(format: "%.3f ms", sceneMapMilliseconds))
                    }
                    if let spritesetMilliseconds = session.logSummary.lastSpritesetMilliseconds {
                        LabeledContent("Spriteset", value: String(format: "%.3f ms", spritesetMilliseconds))
                    }
                    if session.logSummary.titleAcceptTriggerCount > 0 {
                        LabeledContent("Title accept", value: "\(session.logSummary.titleAcceptTriggerCount)")
                    }
                    LabeledContent(">125% objetivo", value: "\(session.logSummary.slow125Count)")
                    LabeledContent(">150% objetivo", value: "\(session.logSummary.slow150Count)")
                    LabeledContent(">200% objetivo", value: "\(session.logSummary.slow200Count)")
                    LabeledContent(">33 ms", value: "\(session.logSummary.hitch33Count)")
                    LabeledContent(">50 ms", value: "\(session.logSummary.hitch50Count)")
                    LabeledContent(">100 ms", value: "\(session.logSummary.hitch100Count)")
                    if let lastFlushMilliseconds = session.logSummary.lastDiagnosticsFlushMilliseconds {
                        LabeledContent("Último flush logs", value: String(format: "%.2f ms", lastFlushMilliseconds))
                    }
                    if let maxFlushMilliseconds = session.logSummary.maxDiagnosticsFlushMilliseconds {
                        LabeledContent("Pico flush logs", value: String(format: "%.2f ms", maxFlushMilliseconds))
                    }

                    Button(logsExpanded ? "Ocultar logs" : "Mostrar logs") {
                        logsExpanded.toggle()
                    }
                    .buttonStyle(.bordered)

                    if logsExpanded {
                        if session.diagnostics.isEmpty {
                            Text("Sin logs todavía.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(session.diagnostics) { diagnostic in
                                DiagnosticRowView(diagnostic: diagnostic, useMonospacedMessage: true)
                            }
                        }
                    }
                }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .background { FG.paper.ignoresSafeArea() }
            .environment(\.colorScheme, .light)
            .navigationTitle("Detalles técnicos")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .frame(minWidth: 700, minHeight: 500)
    }

    private func elapsedString(since date: Date) -> String {
        let elapsed = max(0, Date().timeIntervalSince(date))
        return String(format: "%.1f s", elapsed)
    }
}

private extension RGSSShutdownStage {
    var displayName: String {
        switch self {
        case .idle: "En espera"
        case .preparing: "Preparando cierre"
        case .cooperativeRuntime: "Cierre cooperativo"
        case .waitingForSaves: "Estabilizando partidas"
        case .creatingBackup: "Creando copia"
        case .requestingApplicationTermination: "Terminación normal macOS"
        case .sendingSIGTERM: "SIGTERM"
        case .sendingSIGKILL: "SIGKILL"
        case .verifyingExit: "Verificando procesos"
        case .completed: "Completado"
        case .failed: "No verificado"
        }
    }
}

struct DiagnosticsSummaryCard: View {
    let summary: RuntimeDiagnosticsSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Eventos agregados", value: "\(summary.totalEvents)")
            LabeledContent("Warnings", value: "\(summary.warningEvents)")
            LabeledContent("Errores", value: "\(summary.errorEvents)")
            if let launchID = summary.launchID {
                LabeledContent("Sesión", value: launchID.uuidString)
                    .font(.caption)
            }
            if let lastTimestamp = summary.lastTimestamp {
                LabeledContent("Último evento", value: lastTimestamp.formatted(date: .numeric, time: .standard))
            }
            if !summary.topMessages.isEmpty {
                Text("Mensajes más repetidos")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                ForEach(summary.topMessages) { message in
                    Text("x\(message.occurrences) [\(message.severity.rawValue.uppercased())] \(message.source): \(message.message)")
                        .font(.caption)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(FG.ink.opacity(0.06), in: PixelRoundedRect(step: fgPixel, steps: 1))
    }
}

struct DiagnosticRowView: View {
    let diagnostic: RuntimeDiagnostics
    var useMonospacedMessage = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("[\(diagnostic.severity.rawValue.uppercased())] \(diagnostic.source)")
                    .font(.caption.bold())
                if diagnostic.occurrences > 1 {
                    Text("x\(diagnostic.occurrences)")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
            }
            Text(diagnostic.message)
                .font(useMonospacedMessage ? .system(.body, design: .monospaced) : .body)
            if diagnostic.occurrences > 1 {
                Text("\(diagnostic.firstTimestamp.formatted(date: .numeric, time: .standard)) -> \(diagnostic.lastTimestamp.formatted(date: .numeric, time: .standard))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text(diagnostic.lastTimestamp.formatted(date: .numeric, time: .standard))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(FG.ink.opacity(0.06), in: PixelRoundedRect(step: fgPixel, steps: 1))
    }
}
