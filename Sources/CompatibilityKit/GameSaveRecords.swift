import Foundation
import PlayerCore

/// What FGplay writes down about each game's saves, next to them and apart from the library:
/// whose they are, and what the game's own folder held the last time it was looked at.
/// It outlives the game, so the same game added again finds what it left.
struct GameSaveRecords: Sendable {
    let appPaths: AppPaths

    private var rootURL: URL {
        appPaths.rootURL.appendingPathComponent("SaveRecords", isDirectory: true)
    }

    func directoryURL(for gameID: UUID) -> URL {
        rootURL.appendingPathComponent(gameID.uuidString, isDirectory: true)
    }

    func savesURL(for gameID: UUID) -> URL {
        appPaths.rootURL.appendingPathComponent("Saves", isDirectory: true)
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
    }

    func locations(for gameID: UUID, layout: GameMakerSaveStore.Layout) -> GameMakerSaveStore.Locations {
        let folder = directoryURL(for: gameID)
        return GameMakerSaveStore.Locations(
            saves: savesURL(for: gameID),
            state: folder.appendingPathComponent(layout == .gameMaker ? "GameMakerSaves.json" : "GameFolderSaves.json"),
            displaced: folder.appendingPathComponent("Replaced", isDirectory: true)
        )
    }

    func owner(of gameID: UUID) -> SaveOwner? {
        SaveOwner.load(from: directoryURL(for: gameID).appendingPathComponent(SaveOwner.fileName))
    }

    /// Writes down whose saves these are; `content` may be unknown.
    @discardableResult
    func record(_ owner: SaveOwner, of gameID: UUID) throws -> SaveOwner {
        let owner = owner.keepingContent(of: self.owner(of: gameID))
        try owner.save(to: directoryURL(for: gameID).appendingPathComponent(SaveOwner.fileName))
        return owner
    }

    /// Saves in this Mac whose game is not in `libraryIDs`.
    func keptSaves(notIn libraryIDs: Set<UUID>) -> [KeptSaves] {
        ((try? FileManager.default.contentsOfDirectory(atPath: rootURL.path)) ?? []).compactMap { name in
            guard let id = UUID(uuidString: name), !libraryIDs.contains(id), let owner = owner(of: id),
                  let date = KeptSaves.lastSaved(in: savesURL(for: id)) else { return nil }
            return KeptSaves(gameID: id, owner: owner, lastSavedAt: date)
        }
    }

    /// The identifier under which `game` left its saves the last time it was in the library.
    /// `content` is only worked out when the title does not settle it: it reads the whole game.
    func identifier(
        ofSavesFor game: SaveOwner,
        notIn libraryIDs: Set<UUID>,
        content: () throws -> GameContentIdentity
    ) throws -> UUID? {
        let kept = keptSaves(notIn: libraryIDs).filter { $0.owner.engine == game.engine }
        guard !kept.isEmpty else { return nil }
        let candidates = kept.filter { game.saveIdentifier == nil || game.canTakeSaves(of: $0.owner) }
        guard candidates.count > 1 || game.saveIdentifier == nil else { return candidates.first?.gameID }
        return KeptSaves.best(for: game.with(content: try content()), in: candidates)?.gameID
    }
}
