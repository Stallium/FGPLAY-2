import Foundation
import IOSRuntimeKit
import PlayerCore

// The library and a game's page on iPhone and iPad: what the app knows about
// each game, handed to the shared valley (FGValleyLibrary, FGValleyGamePage).

/// Picks the game the television offers: the most recently played one.
enum IOSContinueSelection {
    static func mostRecent(in games: [IOSImportedGame]) -> IOSImportedGame? {
        games.filter { $0.lastPlayedAt != nil }
            .max { ($0.lastPlayedAt ?? .distantPast) < ($1.lastPlayedAt ?? .distantPast) }
    }
}

enum IOSLibrarySortOrder: String, CaseIterable, Identifiable {
    case recentlyPlayed, title

    static let storageKey = "fgplay.library.sortOrder"
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .recentlyPlayed: "Recientes"
        case .title: "Nombre"
        }
    }
}

/// The shelves of the library, from the games and what is known of them.
@MainActor
struct IOSLibraryShelves {
    let games: [IOSImportedGame]
    let stats: GamePlayStatsStore
    let preferences: AppAppearancePreferences
    let sortOrder: IOSLibrarySortOrder

    func shelves(matching search: String) -> [FGValleyShelf<UUID>] {
        let sorted = sortedGames
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.isEmpty else {
            let found = sorted.filter { $0.title.localizedStandardContains(query) }
            return found.isEmpty ? [] : [FGValleyShelf(title: "Resultados", games: found.map(card))]
        }
        return [(GameShelf.playing, "Jugando"), (.pending, "Sin empezar"), (.finished, "Terminados")].compactMap { shelf, title in
            let games = sorted.filter { self.shelf(of: $0) == shelf }
            return games.isEmpty ? nil : FGValleyShelf(title: title, games: games.map(card))
        }
    }

    var sortedGames: [IOSImportedGame] {
        games.sorted { first, second in
            let favorites = (stats.isFavorite(first.id), stats.isFavorite(second.id))
            if favorites.0 != favorites.1 { return favorites.0 }
            if sortOrder == .recentlyPlayed, first.lastPlayedAt != second.lastPlayedAt {
                return (first.lastPlayedAt ?? .distantPast) > (second.lastPlayedAt ?? .distantPast)
            }
            let order = first.title.localizedStandardCompare(second.title)
            return order == .orderedSame ? first.id.uuidString < second.id.uuidString : order == .orderedAscending
        }
    }

    func shelf(of game: IOSImportedGame) -> GameShelf {
        stats.shelf(for: game.id, hasBeenPlayed: game.hasBeenPlayed(stats))
    }

    private func card(_ game: IOSImportedGame) -> FGValleyGame<UUID> {
        let shelf = shelf(of: game)
        return FGValleyGame(
            id: game.id,
            title: game.title,
            plastic: preferences.cartridgePlastic(accent: game.artwork?.palette.accent, id: game.id),
            playTime: stats.adventureTime(for: game.id),
            isFavorite: stats.isFavorite(game.id),
            badge: shelf == .finished ? .finished : game.hasBeenPlayed(stats) ? nil : .new
        )
    }
}

extension GamePlayStatsStore {
    /// The time played, once there is a whole minute to tell.
    func adventureTime(for gameID: UUID) -> String? {
        let seconds = stats(for: gameID).totalPlaySeconds
        return seconds >= 60 ? Self.formattedPlayTime(seconds) : nil
    }
}

extension IOSImportedGame {
    @MainActor
    func hasBeenPlayed(_ stats: GamePlayStatsStore) -> Bool {
        lastPlayedAt != nil || stats.stats(for: id).totalPlaySeconds > 0
    }
}

/// When the game last saved and when that reached iCloud. Reads the folders
/// as they are; it never creates or moves anything.
struct IOSGameSaveSummary: Sendable, Equatable {
    var lastSavedAt: Date?
    var lastUploadedAt: Date?

    static func read(for game: IOSImportedGame) -> IOSGameSaveSummary {
        var summary = IOSGameSaveSummary()
        let folder = IOSGameStorageCoordinator.roots(gameID: game.id, profile: game.profile).userDataURL
        summary.lastSavedAt = lastSave(in: folder)
        if let identifier = game.profile.cloudSaveIdentifier(gameTitle: game.title),
           let identity = try? GameContentIdentity.saveCompatibilityIdentity(engine: game.engine, stableGameIdentifier: identifier) {
            summary.lastUploadedAt = CloudSaveSyncStatusStore.status(for: identity)?.lastSuccessfulUploadAt
        }
        return summary
    }

    static func lastSave(in folder: URL) -> Date? {
        let extensions: Set<String> = ["rxdata", "rvdata", "rvdata2", "sav", "save"]
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return nil }
        var latest: Date?
        for case let file as URL in files where extensions.contains(file.pathExtension.lowercased()) {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let date = values.contentModificationDate else { continue }
            latest = max(latest ?? date, date)
        }
        return latest
    }
}
