import Foundation
import IOSRuntimeKit
import PlayerCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum IOSDiagnosticReports {
    // FileManager's application-support root is supplied by the OS. Resolve
    // system aliases such as /var before appending our dedicated owned path.
    static let archive: Result<DiagnosticArchiveStore, Error> = Result {
        let root = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: false)
            .resolvingSymlinksInPath()
        return DiagnosticArchiveStore(directory: root.appendingPathComponent(
            "RPGMakerRunner/Diagnostics/MetricKit", isDirectory: true))
    }
}

struct IOSDiagnosticReport: Transferable, Sendable {
    let context: [String: String]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { report in
            try await Task.detached(priority: .utility) {
                try IOSDiagnosticReports.archive.get().exportReport(context: report.context)
            }.value
        }
        .suggestedFileName("RPGMakerRunner-diagnostico.json")
    }
}

enum IOSPerformanceHUDMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact
    case detailed

    var id: String { rawValue }
    var title: String { self == .compact ? "Compacto" : "Detallado" }
}

enum IOSPerformanceHUDPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topLeading: "Arriba izquierda"
        case .topTrailing: "Arriba derecha"
        case .bottomLeading: "Abajo izquierda"
        case .bottomTrailing: "Abajo derecha"
        }
    }

    var alignment: Alignment {
        switch self {
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        }
    }
}

enum IOSPerformanceHUDInterval: Double, Codable, CaseIterable, Identifiable, Sendable {
    case halfSecond = 0.5
    case oneSecond = 1
    case twoSeconds = 2

    var id: Double { rawValue }
    var title: String { rawValue.formatted() + " s" }
}

struct IOSPerformanceHUDSettings: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion = currentSchemaVersion
    var isEnabled = false
    var mode: IOSPerformanceHUDMode = .compact
    var position: IOSPerformanceHUDPosition = .topTrailing
    var opacity = 0.82
    var interval: IOSPerformanceHUDInterval = .oneSecond
    var showsViewportBounds = false
    // Optional so existing schema-1 settings decode without losing preferences.
    // Coordinates describe the available travel, keeping either edge reachable
    // when changing detail, rotating, or showing the software keyboard.
    var customPositions: [String: IOSPerformanceHUDLocation]? = nil

    static let `default` = Self()
}

struct IOSPerformanceHUDLocation: Codable, Equatable, Sendable {
    var x: Double
    var y: Double

    var clamped: Self {
        Self(x: x.isFinite ? min(max(x, 0), 1) : 1,
             y: y.isFinite ? min(max(y, 0), 1) : 0)
    }
}

struct IOSPerformanceSnapshot: Equatable, Sendable {
    let framesPerSecond: Double
    let targetFramesPerSecond: Double
    let averageFrameMilliseconds: Double
    let cpuPercentage: Double
    let residentMemoryBytes: UInt64
    let peakMemoryBytes: UInt64
    let thermalState: String
    let isLowPowerModeEnabled: Bool
    let batteryLevel: Float?
    let batteryState: String
    let logicalResolution: String
    let displayMode: IOSGameDisplayMode
    let rgssVersion: Int
    let rubyVersion: String
    let angleVersion: String
    let metalDeviceName: String
    let sessionDuration: Duration
    var frameTiming: NativeFrameTimingSnapshot? = nil
    /// A game that does not run on the RGSS engine: its engine and the rate
    /// counted from its frames (nil until there are two readings).
    var otherEngine: String? = nil
    var countedFramesPerSecond: Double? = nil

    var isFrameRateKnown: Bool { countedFramesPerSecond != nil || frameTiming?.valid == true }

    var fpsText: String {
        guard isFrameRateKnown else { return "—" }
        return framesPerSecond.formatted(.number.precision(.fractionLength(1)))
    }

    var diagnosticReport: String {
        let seconds = sessionDuration.components.seconds
        return [
            "FGplay · diagnóstico iOS",
            "FPS lógicos: \(fpsText) / \(targetFramesPerSecond)",
            "Presentación física: no medida; el contador registra envíos del motor",
            "p95 / p99: \(frameTiming?.valid == true ? String(format: "%.2f / %.2f ms", frameTiming!.p95MS, frameTiming!.p99MS) : "—")",
            "Frame: \(averageFrameMilliseconds.formatted(.number.precision(.fractionLength(2)))) ms",
            "CPU app: \(cpuPercentage.formatted(.number.precision(.fractionLength(1)))) %",
            "RAM: \(Self.memory(residentMemoryBytes)) · pico \(Self.memory(peakMemoryBytes))",
            "Térmica: \(thermalState) · bajo consumo: \(isLowPowerModeEnabled ? "sí" : "no")",
            "Batería: \(batteryLevel.map { Int($0 * 100).description + "%" } ?? "no disponible") · \(batteryState)",
            "Juego: \(logicalResolution) · \(displayMode.title)",
            otherEngine ?? "RGSS \(rgssVersion) · Ruby \(rubyVersion)",
            otherEngine == nil ? "ANGLE \(angleVersion) · \(metalDeviceName)" : metalDeviceName,
            "Sesión: \(seconds) s",
        ].joined(separator: "\n")
    }

    static func memory(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }
}

@MainActor
final class IOSPerformanceHUDSettingsStore: ObservableObject {
    @Published private(set) var settings: IOSPerformanceHUDSettings
    @Published private(set) var lastErrorMessage: String?

    private let fileURL: URL

    init(gameID: UUID, rootURL: URL? = nil) {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let root = rootURL ?? applicationSupport
            .appendingPathComponent("AdvancedSettings", isDirectory: true)
        fileURL = root.appendingPathComponent(
            "\(gameID.uuidString.lowercased()).json",
            isDirectory: false
        )
        do {
            let value = try JSONDecoder().decode(
                IOSPerformanceHUDSettings.self,
                from: Data(contentsOf: fileURL)
            )
            guard value.schemaVersion == IOSPerformanceHUDSettings.currentSchemaVersion else {
                throw CocoaError(.coderReadCorrupt)
            }
            settings = value
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            settings = .default
        } catch {
            settings = .default
            lastErrorMessage = "Los ajustes avanzados no se han podido leer; se usan los valores seguros."
        }
    }

    func save(_ newValue: IOSPerformanceHUDSettings) throws {
        var value = newValue
        value.schemaVersion = IOSPerformanceHUDSettings.currentSchemaVersion
        value.opacity = min(max(value.opacity, 0.35), 1)
        value.customPositions = value.customPositions?.mapValues { $0.clamped }
        if value == settings {
            lastErrorMessage = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try IOSStorageCoordinator.writeIfChanged(encoder.encode(value), to: fileURL)
        settings = value
        lastErrorMessage = nil
    }

    func reset() throws { try save(.default) }
}

/// What a game that does not run on the RGSS engine says about its picture.
struct IOSGameFrameReading: Equatable, Sendable {
    var engine: String
    /// Grows by one with every picture the game shows.
    var serial: UInt64
    /// Pictures per second it means to show, fast-forward included.
    var targetFramesPerSecond: Double
    var width: Int
    var height: Int
    /// A paused game shows nothing new: its last rate stands.
    var isRunning: Bool
}

/// Frames per second from two readings of the same counter.
struct IOSFrameRateMeter: Equatable, Sendable {
    private(set) var framesPerSecond: Double?
    private var previousSerial: UInt64?

    mutating func read(serial: UInt64, isRunning: Bool, elapsed: Double) {
        guard isRunning else {
            previousSerial = nil
            return
        }
        if let previousSerial, serial >= previousSerial, elapsed > 0 {
            framesPerSecond = Double(serial - previousSerial) / elapsed
        }
        previousSerial = serial
    }
}

@MainActor
final class IOSPerformanceMonitor: ObservableObject {
    @Published private(set) var snapshot: IOSPerformanceSnapshot?
    /// Set for a game that does not run on the RGSS engine; nil while it opens.
    var frameReading: (@MainActor () -> IOSGameFrameReading?)?

    private var frameRate = IOSFrameRateMeter()
    private let bridge: NativeEngineBridge
    private var task: Task<Void, Never>?
    private var previousCPUSeconds: Double?
    private var previousSampleDate: ContinuousClock.Instant?
    private var sessionStartedAt = ContinuousClock.now

    init(bridge: NativeEngineBridge = .shared) {
        self.bridge = bridge
    }

    func start(
        settings: IOSPerformanceHUDSettings,
        profile: GameRuntimeRecipe,
        displayMode: IOSGameDisplayMode,
        minimumRefreshInterval: TimeInterval = 0
    ) {
        task?.cancel()
        task = nil
        guard settings.isEnabled else {
            snapshot = nil
            UIDevice.current.isBatteryMonitoringEnabled = false
            return
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let interval = max(settings.interval.rawValue, minimumRefreshInterval)
        task = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await sample(profile: profile, displayMode: displayMode)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        snapshot = nil
        previousCPUSeconds = nil
        previousSampleDate = nil
        UIDevice.current.isBatteryMonitoringEnabled = false
    }

    private func sample(
        profile: GameRuntimeRecipe,
        displayMode: IOSGameDisplayMode
    ) async {
        let bridge = self.bridge
        let native = await Task.detached(priority: .utility) {
            (bridge.diagnostics, bridge.processMetrics)
        }.value
        guard !Task.isCancelled else { return }

        let now = ContinuousClock.now
        let wallSeconds = previousSampleDate.map {
            Double((now - $0).components.attoseconds) / 1_000_000_000_000_000_000 +
                Double((now - $0).components.seconds)
        } ?? 0
        let cpuDelta = previousCPUSeconds.map {
            max(0, native.1.totalCPUSeconds - $0)
        } ?? 0
        previousCPUSeconds = native.1.totalCPUSeconds
        previousSampleDate = now
        let reading = frameReading?()
        if let reading {
            frameRate.read(serial: reading.serial, isRunning: reading.isRunning, elapsed: wallSeconds)
        }
        // The RGSS engine may still hold the figures of an earlier game.
        let timing = frameReading == nil ? native.0.frameTiming : nil
        let fps = reading == nil ? (timing?.valid == true ? timing!.measuredFPS : 0) : frameRate.framesPerSecond ?? 0
        let device = UIDevice.current
        let batteryLevel = device.batteryLevel >= 0 ? device.batteryLevel : nil
        snapshot = IOSPerformanceSnapshot(
            framesPerSecond: fps,
            targetFramesPerSecond: reading?.targetFramesPerSecond ?? timing?.effectiveFPS
                ?? Double(profile.targetFramesPerSecond),
            averageFrameMilliseconds: fps > 0 ? 1_000 / fps : 0,
            cpuPercentage: wallSeconds > 0 ? cpuDelta / wallSeconds * 100 : 0,
            residentMemoryBytes: native.1.residentMemoryBytes,
            peakMemoryBytes: native.1.peakMemoryBytes,
            thermalState: Self.thermalDescription(ProcessInfo.processInfo.thermalState),
            isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled,
            batteryLevel: batteryLevel,
            batteryState: Self.batteryDescription(device.batteryState),
            logicalResolution: reading.map { "\($0.width) × \($0.height)" }
                ?? "\(profile.screenSize.width) × \(profile.screenSize.height)",
            displayMode: displayMode,
            rgssVersion: native.0.rgssVersion,
            rubyVersion: native.0.rubyVersion ?? "—",
            angleVersion: native.0.angleVersion ?? "—",
            metalDeviceName: native.0.metalDeviceName ?? "Metal",
            sessionDuration: now - sessionStartedAt,
            frameTiming: timing,
            otherEngine: reading?.engine,
            countedFramesPerSecond: reading == nil ? nil : frameRate.framesPerSecond
        )
    }

    static func thermalDescription(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "Normal"
        case .fair: "Templado"
        case .serious: "Elevado"
        case .critical: "Crítico"
        @unknown default: "Desconocido"
        }
    }

    private static func batteryDescription(_ state: UIDevice.BatteryState) -> String {
        switch state {
        case .unknown: "desconocida"
        case .unplugged: "en uso"
        case .charging: "cargando"
        case .full: "cargada"
        @unknown default: "desconocida"
        }
    }
}

/// HUD geometry is independent of control geometry. No reserved rectangle is
/// passed to the control layout: showing or dragging it never moves a button.
enum IOSPerformanceHUDPlacementResolver {
    static func frame(
        contentSize: CGSize,
        in container: CGSize,
        preferred: IOSPerformanceHUDPosition,
        customLocation: IOSPerformanceHUDLocation? = nil,
        fold: FGFold? = nil
    ) -> CGRect? {
        let inset: CGFloat = 8
        let top = IOSControlPlacementResolver.topReservedHeight
        guard container.width.isFinite, container.height.isFinite,
              contentSize.width.isFinite, contentSize.height.isFinite,
              contentSize.width > 0, contentSize.height > 0,
              contentSize.width <= container.width,
              contentSize.height <= container.height else { return nil }
        if let location = customLocation?.clamped {
            return CGRect(x: (container.width - contentSize.width) * location.x,
                          y: (container.height - contentSize.height) * location.y,
                          width: contentSize.width, height: contentSize.height)
        }
        let leading = preferred == .topLeading || preferred == .bottomLeading
        let upper = preferred == .topLeading || preferred == .topTrailing
        // A phone that opens, held sideways, has its buttons up there: over
        // the image when flat, under it when half open like a book.
        if upper, let fold, !fold.isHorizontal {
            let origin = fold.isHalfOpen
                // Down to the edge: the movement control ends just above.
                ? CGPoint(x: max(0, fold.frame.minX - inset - contentSize.width), y: fold.frame.maxY - fgPixel - contentSize.height)
                : CGPoint(x: (container.width - contentSize.width) / 2, y: inset)
            return CGRect(origin: origin, size: contentSize)
        }
        return CGRect(x: max(0, leading ? min(inset, container.width - contentSize.width) : container.width - inset - contentSize.width),
                      y: max(0, upper ? min(top, container.height - contentSize.height) : container.height - inset - contentSize.height),
                      width: contentSize.width, height: contentSize.height)
    }

    static func location(for origin: CGPoint, contentSize: CGSize,
                         in container: CGSize) -> IOSPerformanceHUDLocation {
        IOSPerformanceHUDLocation(
            x: container.width > contentSize.width ? origin.x / (container.width - contentSize.width) : 0,
            y: container.height > contentSize.height ? origin.y / (container.height - contentSize.height) : 0
        ).clamped
    }
}

struct IOSPerformanceHUD: View {
    let snapshot: IOSPerformanceSnapshot
    let settings: IOSPerformanceHUDSettings
    var availableSize: CGSize = .zero
    var onMove: (IOSPerformanceHUDLocation, IOSControlLayoutVariant) -> Void = { _, _ in }
    @State private var measuredContentSize: CGSize = .zero
    @State private var dragOrigin: CGPoint?
    @State private var dragLocation: IOSPerformanceHUDLocation?
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @Environment(\.fgScreenShape) private var screenShape
    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false

    // Keep the readout anchored below the host toolbar.
    // A software keyboard temporarily reduces detail, without changing the
    // user's saved mode. Top-corner detail starts below the toolbar.
    private var showsDetail: Bool {
        settings.mode == .detailed && (availableSize.height == 0 || availableSize.height >= 320)
    }
    private var placement: CGRect? {
        IOSPerformanceHUDPlacementResolver.frame(
            contentSize: measuredContentSize,
            in: availableSize,
            preferred: settings.position,
            customLocation: dragLocation ?? settings.customPositions?[variant.rawValue],
            fold: screenShape.fold
        )
    }

    private var variant: IOSControlLayoutVariant {
        // The window is a little larger than the space inside its safe area.
        .current(size: availableSize, shape: screenShape.matching(screenShape.size))
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("performanceHUDCanvas"))
            .onChanged { value in
                guard let frame = placement else { return }
                let origin = dragOrigin ?? frame.origin
                dragOrigin = origin
                dragLocation = IOSPerformanceHUDPlacementResolver.location(
                    for: CGPoint(x: origin.x + value.translation.width,
                                 y: origin.y + value.translation.height),
                    contentSize: measuredContentSize, in: availableSize)
            }
            .onEnded { _ in
                if let location = dragLocation { onMove(location, variant) }
                dragOrigin = nil
                dragLocation = nil
            }
    }

    var body: some View {
        let hudFrame = placement
        VStack(alignment: .leading, spacing: 3) {
            Text("\(snapshot.fpsText) / \(snapshot.targetFramesPerSecond.formatted(.number.precision(.fractionLength(0...1)))) FPS")
                .fgText(.small, bold: true)
                .padding(.trailing, 32)
            Text("CPU \(snapshot.cpuPercentage.formatted(.number.precision(.fractionLength(0))))% · RAM \(IOSPerformanceSnapshot.memory(snapshot.residentMemoryBytes))")
            if showsDetail {
                if let timing = snapshot.frameTiming, timing.valid {
                    Text("p95 \(timing.p95MS.formatted(.number.precision(.fractionLength(1)))) · p99 \(timing.p99MS.formatted(.number.precision(.fractionLength(1)))) ms")
                    if developerMode {
                        Text("Lógica \(timing.logicalTicks) · envíos \(timing.submissions) · ×\((Double(timing.scaleMillis) / 1000).formatted())")
                    }
                }
                Text("\(snapshot.averageFrameMilliseconds.formatted(.number.precision(.fractionLength(2)))) ms · pico \(IOSPerformanceSnapshot.memory(snapshot.peakMemoryBytes))")
                Text("\(snapshot.thermalState) · \(snapshot.isLowPowerModeEnabled ? "Ahorro" : snapshot.batteryState)")
                // Engine versions help bug reports, not players.
                Text(developerMode
                     ? "\(snapshot.otherEngine ?? "RGSS \(snapshot.rgssVersion) · Ruby \(snapshot.rubyVersion)") · \(snapshot.displayMode.title)"
                     : snapshot.displayMode.title)
            }
        }
        .fgText(.small)
        .foregroundStyle(appearance.preferences.hudColor.color)
        .padding(8)
        .frame(width: min(showsDetail ? 330 : 250, max(1, availableSize.width - 16)), alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            appearance.preferences.hudFillColor.color.opacity(
                settings.opacity * appearance.preferences.hudOpacity
            ),
            in: PixelRoundedRect(step: 2, steps: 2)
        )
        .onGeometryChange(for: CGSize.self) { proxy in proxy.size } action: { size in
            if measuredContentSize != size { measuredContentSize = size }
        }
        // Only the small move handle receives touches. Readout/background are
        // transparent to gameplay, including when they cover a control.
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay(alignment: .topTrailing) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.preferences.hudColor.color)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
                .gesture(moveGesture)
                .accessibilityLabel("Mover HUD de rendimiento")
                .accessibilityHint("Arrastra para colocar el panel en cualquier lugar")
                .accessibilityIdentifier("ios-performance-hud-move")
        }
        .position(x: hudFrame?.midX ?? availableSize.width / 2,
                  y: hudFrame?.midY ?? availableSize.height / 2)
        // The transparent HUD still measures on an undersized canvas and
        // reappears in the selected corner as soon as it fits.
        .opacity(hudFrame == nil ? 0 : 1)
        .allowsHitTesting(hudFrame != nil)
        .fgOnChange(of: availableSize) { _, _ in
            dragOrigin = nil
            dragLocation = nil
        }
    }
}
