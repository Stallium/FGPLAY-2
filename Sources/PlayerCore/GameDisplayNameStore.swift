import Foundation

/// Names the player gave to games in the library. The game's own title
/// (Game.ini) is never modified; this only changes what FGplay shows.
public enum GameDisplayNameStore {
    public static let maximumLength = 80

    private static func key(_ gameID: UUID) -> String { "fgplay.displayName.\(gameID.uuidString)" }

    public static func customName(for gameID: UUID, defaults: UserDefaults = .standard) -> String? {
        guard let name = defaults.string(forKey: key(gameID)), !name.isEmpty else { return nil }
        return name
    }

    /// Stores a trimmed name; nil or blank restores the game's own title.
    public static func setCustomName(_ name: String?, for gameID: UUID, defaults: UserDefaults = .standard) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            defaults.removeObject(forKey: key(gameID))
        } else {
            defaults.set(String(trimmed.prefix(maximumLength)), forKey: key(gameID))
        }
    }
}
