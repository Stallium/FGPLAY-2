import Combine
import QuartzCore
import UIKit

/// Observes the system's actual timing. A requested range is a preference;
/// RGSS remains the owner of the logical game frequency.
@MainActor
public final class IOSRuntimeDisplayClock: NSObject, ObservableObject {
    private var displayLink: CADisplayLink?
    private weak var screen: UIScreen?
    private var policy = IOSDisplayRatePolicy()

    public func start(screen: UIScreen) {
        stop()
        self.screen = screen
        policy = IOSDisplayRatePolicy(
            refusedGameRates: IOSRefusedDisplayRates.load(maximumFPS: screen.maximumFramesPerSecond))
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    /// The game moved to another screen: a phone that opens has two. The rate
    /// is asked for again, now within what this one can do.
    public func follow(_ screen: UIScreen?) {
        guard displayLink != nil, let screen, screen !== self.screen else { return }
        let sameLimit = screen.maximumFramesPerSecond == self.screen?.maximumFramesPerSecond
        self.screen = screen
        guard !sameLimit else { return }
        policy = IOSDisplayRatePolicy(
            refusedGameRates: IOSRefusedDisplayRates.load(maximumFPS: screen.maximumFramesPerSecond))
    }

    public func stop() {
        displayLink?.invalidate()
        displayLink = nil
        screen = nil
        policy = IOSDisplayRatePolicy()
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let screen else { return }
        let maximum = max(1, screen.maximumFramesPerSecond)
        NativeEngineBridge.shared.reportDisplayTiming(
            timestamp: link.timestamp, targetTimestamp: link.targetTimestamp,
            maximumFPS: maximum)
        let gameFPS = NativeEngineBridge.shared.frameTimingSnapshot?.targetFPS ?? 60
        let refusedBefore = policy.refusedGameRates
        guard let preferred = policy.update(
            timestamp: link.timestamp, linkInterval: link.targetTimestamp - link.timestamp,
            gameFPS: gameFPS, maximumFPS: maximum)
        else { return }
        if policy.refusedGameRates != refusedBefore {
            IOSRefusedDisplayRates.save(policy.refusedGameRates, maximumFPS: maximum)
        }
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: Float(preferred), maximum: Float(preferred), preferred: Float(preferred))
    }
}

/// Chooses the display-link rate for a game running at `gameFPS`.
///
/// The game's own rate is requested first when it divides the panel maximum
/// (40 Hz on a 120 Hz iPad Pro saves energy). Some iPhones grant a different
/// rate for that request: device telemetry from builds 54–58 shows 30 Hz for a
/// 40 Hz request, so the engine waited for drawables in 10–16 % of frames and
/// frames alternated between one and two VSyncs. When the observed rate is not
/// a whole multiple of the game rate for a full second, the policy escalates to
/// the panel maximum for the rest of the session, which every ProMotion panel
/// honours and which the engine's VSync-locked clock divides exactly.
/// A refused rate is remembered (per device, across sessions), so later
/// requests go straight to the maximum instead of spending a second at 30 Hz.
struct IOSDisplayRatePolicy: Equatable {
    private(set) var requested = 0
    private(set) var escalated = false
    private(set) var refusedGameRates: Set<Int>
    private var lastGameFPS = 0
    private var mismatchSince: CFTimeInterval?

    init(refusedGameRates: Set<Int> = []) {
        self.refusedGameRates = refusedGameRates
    }

    /// Returns a new preferred rate when the request must change.
    mutating func update(timestamp: CFTimeInterval, linkInterval: CFTimeInterval,
                         gameFPS: Int, maximumFPS: Int) -> Int? {
        let maximum = max(1, maximumFPS)
        let game = max(1, gameFPS)
        if game != lastGameFPS {
            lastGameFPS = game
            mismatchSince = nil
            escalated = refusedGameRates.contains(game)
        }
        let target = escalated || maximum % game != 0 ? maximum : game
        if target != requested {
            requested = target
            mismatchSince = nil
            return target
        }
        guard !escalated, target != maximum, linkInterval > 0 else { return nil }
        let observed = 1 / linkInterval
        let framesPerTick = observed / Double(game)
        let isWholeMultiple = framesPerTick >= 0.98
            && abs(framesPerTick - framesPerTick.rounded()) < 0.05
        if isWholeMultiple {
            mismatchSince = nil
            return nil
        }
        let since = mismatchSince ?? timestamp
        mismatchSince = since
        guard timestamp - since >= 1 else { return nil }
        escalated = true
        refusedGameRates.insert(game)
        requested = maximum
        return maximum
    }
}

/// Game rates this device's display refused, keyed by its maximum rate.
enum IOSRefusedDisplayRates {
    private static func key(_ maximumFPS: Int) -> String { "fgplay.refusedDisplayRates.\(maximumFPS)" }

    static func load(maximumFPS: Int, defaults: UserDefaults = .standard) -> Set<Int> {
        Set(defaults.array(forKey: key(maximumFPS)) as? [Int] ?? [])
    }

    static func save(_ rates: Set<Int>, maximumFPS: Int, defaults: UserDefaults = .standard) {
        defaults.set(rates.sorted(), forKey: key(maximumFPS))
    }
}

public enum IOSRuntimeDiagnosticsPreferences {
    public static let automaticCaptureKey = "rpgmr.automaticFrameDiagnostics"
    public static var automaticCaptureEnabled: Bool {
        UserDefaults.standard.object(forKey: automaticCaptureKey) as? Bool ?? true
    }
}
