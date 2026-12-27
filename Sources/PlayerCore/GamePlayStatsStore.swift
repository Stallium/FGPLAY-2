import Combine
import Foundation

/// The shelf a game stands on in the library.
public enum GameShelf: String, Codable, Sendable, CaseIterable, Identifiable {
    case playing, pending, finished
    public var id: String { rawValue }
}

/// What FGplay remembers about how a game has been played.
public struct GamePlayStats: Codable, Hashable, Sendable {
    public var totalPlaySeconds: TimeInterval
    public var sessionCount: Int
    public var isFavorite: Bool
    /// The shelf the player chose; nil leaves it to FGplay. Optional so the
    /// statistics saved by earlier versions keep loading.
    public var shelf: GameShelf?

    public init(
        totalPlaySeconds: TimeInterval = 0, sessionCount: Int = 0, isFavorite: Bool = false, shelf: GameShelf? = nil
    ) {
        self.totalPlaySeconds = totalPlaySeconds
        self.sessionCount = sessionCount
        self.isFavorite = isFavorite
        self.shelf = shelf
    }
}

/// Play time and favourites per game, kept in the app's user defaults and
/// shared by the iPhone, iPad and Mac libraries.
@MainActor
public final class GamePlayStatsStore: ObservableObject {
    public static let storageKey = "fgplay.playStats.v1"
    public static let shared = GamePlayStatsStore()
    /// Longest single session counted; protects totals from a clock jump or
    /// a session left paused overnight.
    public static let maximumSessionSeconds: TimeInterval = 12 * 60 * 60

    @Published public private(set) var stats: [UUID: GamePlayStats]

    private let defaults: UserDefaults
    private let storageKey: String

    public init(defaults: UserDefaults = .standard, storageKey: String = GamePlayStatsStore.storageKey) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: GamePlayStats].self, from: data) {
            var restored: [UUID: GamePlayStats] = [:]
            for (key, value) in decoded {
                if let id = UUID(uuidString: key) { restored[id] = value }
            }
            stats = restored
        } else {
            stats = [:]
        }
    }

    public func stats(for gameID: UUID) -> GamePlayStats {
        stats[gameID] ?? GamePlayStats()
    }

    public func isFavorite(_ gameID: UUID) -> Bool {
        stats[gameID]?.isFavorite ?? false
    }

    /// Adds one finished session. Sessions shorter than a second are ignored.
    public func recordSession(gameID: UUID, seconds: TimeInterval) {
        guard seconds.isFinite, seconds >= 1 else { return }
        var entry = stats(for: gameID)
        entry.totalPlaySeconds += min(seconds, Self.maximumSessionSeconds)
        entry.sessionCount += 1
        // Playing a game set aside takes it back off that shelf.
        if entry.shelf == .pending { entry.shelf = nil }
        stats[gameID] = entry
        persist()
    }

    public func setFavorite(_ isFavorite: Bool, gameID: UUID) {
        var entry = stats(for: gameID)
        guard entry.isFavorite != isFavorite else { return }
        entry.isFavorite = isFavorite
        stats[gameID] = entry
        persist()
    }

    public func toggleFavorite(gameID: UUID) {
        setFavorite(!isFavorite(gameID), gameID: gameID)
    }

    /// Where the game stands: the player's choice or, without one, "playing"
    /// once it has been opened.
    public func shelf(for gameID: UUID, hasBeenPlayed: Bool) -> GameShelf {
        stats[gameID]?.shelf ?? (hasBeenPlayed ? .playing : .pending)
    }

    public func setShelf(_ shelf: GameShelf?, gameID: UUID) {
        var entry = stats(for: gameID)
        guard entry.shelf != shelf else { return }
        entry.shelf = shelf
        stats[gameID] = entry
        persist()
    }

    public func forget(gameID: UUID) {
        guard stats.removeValue(forKey: gameID) != nil else { return }
        persist()
    }

    private func persist() {
        var encoded: [String: GamePlayStats] = [:]
        for (id, value) in stats { encoded[id.uuidString] = value }
        if let data = try? JSONEncoder().encode(encoded) {
            defaults.set(data, forKey: storageKey)
        }
    }

    /// "3 h 05 min", "12 min" or "menos de 1 min"; nil when never played.
    public nonisolated static func formattedPlayTime(_ seconds: TimeInterval) -> String? {
        guard seconds >= 1 else { return nil }
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "menos de 1 min" }
        let hours = minutes / 60
        if hours == 0 { return "\(minutes) min" }
        return String(format: "%d h %02d min", hours, minutes % 60)
    }
}

/// Measures time actually spent playing: it only runs while the game is on
/// screen, rendering and not paused.
public struct GamePlaySessionClock: Sendable {
    private var runningSince: Date?
    public private(set) var accumulatedSeconds: TimeInterval = 0

    public init() {}

    public var isRunning: Bool { runningSince != nil }

    public mutating func setRunning(_ running: Bool, at date: Date = Date()) {
        if running {
            if runningSince == nil { runningSince = date }
        } else if let start = runningSince {
            accumulatedSeconds += max(0, date.timeIntervalSince(start))
            runningSince = nil
        }
    }

    /// Stops the clock and returns the whole session's playing time.
    public mutating func finish(at date: Date = Date()) -> TimeInterval {
        setRunning(false, at: date)
        defer { accumulatedSeconds = 0 }
        return accumulatedSeconds
    }
}
