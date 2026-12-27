import Foundation

public enum TextInputSessionState: String, Codable, Equatable, Sendable {
    case inactive
    case requested
    case presenting
    case active
    case closing
}

/// Host-side guard for the process-wide UIKit text responder. Ruby owns the
/// scene/window leases; this coordinator deduplicates the resulting native
/// mode callbacks so lifecycle and diagnostics observe one stable keyboard
/// session rather than transient responder notifications.
public struct TextInputSessionCoordinator: Equatable, Sendable {
    public private(set) var state: TextInputSessionState = .inactive
    public private(set) var generation: UInt64 = 0

    public init() {}

    @discardableResult
    public mutating func requestPresentation() -> Bool {
        guard state == .inactive else { return false }
        state = .requested
        return true
    }

    public mutating func markPresenting() {
        guard state == .requested else { return }
        state = .presenting
    }

    /// Returns true only on the first active callback of a session.
    @discardableResult
    public mutating func observeNativeMode(isActive: Bool) -> Bool {
        if isActive {
            guard state != .active else { return false }
            state = .active
            generation &+= 1
            return true
        }
        guard state != .inactive else { return false }
        state = .inactive
        return false
    }

    public mutating func beginClosing() {
        guard state != .inactive else { return }
        state = .closing
    }

    public mutating func reset() {
        state = .inactive
    }
}
