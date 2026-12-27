import Foundation
import IOSRuntimeKit

/// Speeds offered by "Avance rápido". The raw value is the engine's time
/// scale in thousandths, as accepted by `mkxp_setRuntimeTimeScaleMillis`.
enum IOSFastForwardSpeed: Int, CaseIterable, Identifiable, Sendable {
    case x2 = 2000
    case x3 = 3000
    case x4 = 4000

    var id: Int { rawValue }
    var title: String { "×\(rawValue / 1000)" }
}

/// App-wide preferences (UserDefaults keys used with `@AppStorage`).
enum IOSFastForwardPreferenceKey {
    static let speed = "ios.fastForward.speed"
    static let buttonMode = "ios.fastForward.buttonMode"
}

enum IOSFastForwardSource: Hashable, Sendable {
    case touch
    case controller
}

/// Games whose on-screen Turbo button was switched on by an older version keep
/// that button when their saved control layouts are migrated.
enum IOSLegacyTurboButton {
    static func wasEnabled(gameID: UUID) -> Bool {
        guard let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            return false
        }
        return FileManager.default.fileExists(
            atPath: applicationSupport
                .appendingPathComponent("GameRuntime", isDirectory: true)
                .appendingPathComponent(gameID.uuidString.lowercased(), isDirectory: true)
                .appendingPathComponent("turbo-universal-consent.json", isDirectory: false)
                .path
        )
    }
}

protocol IOSRuntimeTimeScaleControlling: AnyObject {
    func setRuntimeTimeScaleMillis(_ value: Int32) throws
    var runtimeTimeScaleMillis: Int32 { get }
}

extension NativeEngineBridge: IOSRuntimeTimeScaleControlling {}

/// Runs the game faster through the engine's own clock. The engine silences
/// its audio above ×1 and the platform binding forces ×1 whenever the game is
/// paused, so this object only asks for a speed, trusts nothing but the
/// engine's readback, and keeps checking it while fast-forward is wanted.
@MainActor
final class IOSFastForwardController: ObservableObject {
    static let watchdogInterval: Duration = .milliseconds(250)
    /// Consecutive refusals while the game is running before giving up.
    static let maximumRefusals = 3

    /// Speed the engine has confirmed; nil means normal speed.
    @Published private(set) var effectiveSpeed: IOSFastForwardSpeed? {
        didSet {
#if DEBUG
            if effectiveSpeed != oldValue {
                print("RPGMR_FAST_FORWARD effective=\(effectiveSpeed?.rawValue ?? 1000)")
            }
#endif
        }
    }
    /// Switched on by a tap, the controller or the pause menu. It survives
    /// pauses and comes back as soon as the game runs again.
    @Published private(set) var isLatched = false

    var speed: IOSFastForwardSpeed = .x2 {
        didSet { if speed != oldValue { reconcile() } }
    }
    /// Whether the game may run fast right now: on screen, running, with no
    /// menu on top of it.
    var canRun: @MainActor () -> Bool = { false }
    /// Called when the engine keeps refusing to speed up.
    var onUnavailable: (@MainActor (String) -> Void)?

    private let bridge: any IOSRuntimeTimeScaleControlling
    private var heldSources: Set<IOSFastForwardSource> = []
    private var refusals = 0
    private var watchdogTask: Task<Void, Never>?

    init(
        bridge: any IOSRuntimeTimeScaleControlling = NativeEngineBridge.shared
    ) {
        self.bridge = bridge
    }

    var isActive: Bool { effectiveSpeed != nil }
    var isRequested: Bool { isLatched || !heldSources.isEmpty }

    /// One tap: off when it is on (whoever switched it on), on otherwise.
    func toggle() {
        if isRequested {
            stop()
        } else {
            isLatched = true
            reconcile()
        }
    }

    func setLatched(_ latched: Bool) {
        if latched {
            isLatched = true
            reconcile()
        } else {
            stop()
        }
    }

    func press(_ source: IOSFastForwardSource) {
        heldSources.insert(source)
        reconcile()
    }

    func release(_ source: IOSFastForwardSource) {
        guard heldSources.remove(source) != nil else { return }
        reconcile()
    }

    /// A covered game cannot see a finger lift; held buttons start over.
    func releaseHeldInput() {
        guard !heldSources.isEmpty else { return }
        heldSources.removeAll()
        reconcile()
    }

    func stop() {
        isLatched = false
        heldSources.removeAll()
        refusals = 0
        reconcile()
    }

    /// Leaves the engine at ×1 and stops watching; used when the player closes.
    func shutDown() {
        isLatched = false
        heldSources.removeAll()
        stopWatchdog()
        returnToNormalSpeed()
    }

    /// Brings the engine to the wanted speed. Every state change calls it and
    /// so does the watchdog, which also notices the engine going back to ×1
    /// on its own (for example after a pause).
    func reconcile() {
        let wanted: IOSFastForwardSpeed? = isRequested && canRun() ? speed : nil
        guard let wanted else {
            if bridge.runtimeTimeScaleMillis != 1000 {
                returnToNormalSpeed()
            } else {
                effectiveSpeed = nil
            }
            updateWatchdog()
            return
        }
        if bridge.runtimeTimeScaleMillis != Int32(wanted.rawValue) {
            try? bridge.setRuntimeTimeScaleMillis(Int32(wanted.rawValue))
        }
        if bridge.runtimeTimeScaleMillis == Int32(wanted.rawValue) {
            effectiveSpeed = wanted
            refusals = 0
            updateWatchdog()
            return
        }
        returnToNormalSpeed()
        refusals += 1
        if refusals >= Self.maximumRefusals {
            isLatched = false
            heldSources.removeAll()
            refusals = 0
            onUnavailable?(
                "Este juego no puede ir más rápido ahora mismo. Sigue a velocidad normal."
            )
        }
        updateWatchdog()
    }

    private func returnToNormalSpeed() {
        try? bridge.setRuntimeTimeScaleMillis(1000)
        let readback = bridge.runtimeTimeScaleMillis
        effectiveSpeed = readback == 1000
            ? nil
            : IOSFastForwardSpeed(rawValue: Int(readback))
    }

    private func updateWatchdog() {
        let needsWatching = isRequested ||
            bridge.runtimeTimeScaleMillis != 1000
        if needsWatching {
            guard watchdogTask == nil else { return }
            watchdogTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.watchdogInterval)
                    guard !Task.isCancelled, let self else { return }
                    self.reconcile()
                }
            }
        } else {
            stopWatchdog()
        }
    }

    private func stopWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = nil
    }
}
