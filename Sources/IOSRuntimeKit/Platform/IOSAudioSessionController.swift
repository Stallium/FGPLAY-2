import AVFAudio
import Combine
import Foundation

public enum IOSAudioSessionStatus: Equatable, Sendable {
    case inactive
    case active
    case interrupted
    case failed(String)
}

public enum IOSAudioSessionEvent: Equatable, Sendable {
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    case mediaServicesWereReset
}

@MainActor
public protocol IOSAudioSessionControlling: AnyObject {
    var status: IOSAudioSessionStatus { get }
    var eventHandler: ((IOSAudioSessionEvent) -> Void)? { get set }

    func prepare()
    @discardableResult func activate() -> Bool
    func deactivate()
}

/// Owns the process-wide audio policy used by the future OpenAL/SDL runtime.
///
/// The session is configured before gameplay starts and is deliberately kept
/// independent from the engine bridge. This lets OpenAL attach to an already
/// configured iOS audio session once the native engine is linked.
@MainActor
public final class IOSAudioSessionController: NSObject, ObservableObject,
    IOSAudioSessionControlling {
    @Published public private(set) var status: IOSAudioSessionStatus = .inactive

    public var eventHandler: ((IOSAudioSessionEvent) -> Void)?

    private let audioSession: AVAudioSession
    private let notificationCenter: NotificationCenter
    private var shouldBeActive = false

    public init(
        audioSession: AVAudioSession = .sharedInstance(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.audioSession = audioSession
        self.notificationCenter = notificationCenter
        super.init()

        notificationCenter.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: audioSession
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(handleMediaServicesReset(_:)),
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: audioSession
        )
        prepare()
    }

    deinit {
        notificationCenter.removeObserver(self)
    }

    /// Matches the proven OpenAL-Soft host policy: game audio remains audible
    /// with the silent switch enabled and can coexist with the user's audio.
    public func prepare() {
        do {
            try configureForGameAudio()
            if status != .active && status != .interrupted {
                status = .inactive
            }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    @discardableResult
    public func activate() -> Bool {
        shouldBeActive = true
        do {
            try configureForGameAudio()
            try audioSession.setActive(true)
            status = .active
            return true
        } catch {
            status = .failed(error.localizedDescription)
            return false
        }
    }

    public func deactivate() {
        shouldBeActive = false
        do {
            try audioSession.setActive(false, options: [.notifyOthersOnDeactivation])
            status = .inactive
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard
            let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: rawType)
        else {
            return
        }

        switch type {
        case .began:
            status = .interrupted
            eventHandler?(.interruptionBegan)

        case .ended:
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            let systemAllowsResume = options.contains(.shouldResume) && shouldBeActive
            let didResume: Bool
            if systemAllowsResume {
                didResume = activate()
            } else if shouldBeActive {
                status = .inactive
                didResume = false
            } else {
                didResume = false
            }
            eventHandler?(.interruptionEnded(shouldResume: didResume))

        @unknown default:
            status = .inactive
        }
    }

    @objc private func handleMediaServicesReset(_ notification: Notification) {
        if shouldBeActive {
            _ = activate()
        } else {
            prepare()
        }
        eventHandler?(.mediaServicesWereReset)
    }

    private func configureForGameAudio() throws {
        try audioSession.setCategory(.playback, mode: .default, options: [.mixWithOthers])

        // iPhone hardware and the system screenshot/keyboard sounds commonly
        // run at 48 kHz. Ask for that rate up front and keep about 21 ms of
        // device-side buffering, avoiding a first-use route reconfiguration
        // that would otherwise be audible as a short stutter. These hints are
        // best-effort because Bluetooth and AirPlay routes may reject them.
        try? audioSession.setPreferredSampleRate(48_000)
        try? audioSession.setPreferredIOBufferDuration(1_024.0 / 48_000.0)
    }
}
