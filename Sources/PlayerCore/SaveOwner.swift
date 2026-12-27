import Foundation

/// Which game a save folder belongs to, kept next to the saves. The library knows games by an
/// identifier that changes with every import; this lets a game imported again (or whose folder
/// was renamed) find the saves it left behind.
public struct SaveOwner: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let fileName = "SaveOwner.json"

    public let schemaVersion: Int
    /// The game's own title, not the name the player gave it.
    public let title: String
    public let engine: EngineKind
    /// The same identifier iCloud copies use: stable across versions of the game.
    public let saveIdentifier: String?
    /// The exact copy of the game, when known.
    public private(set) var contentDigest: String?

    public init(title: String, engine: EngineKind, recipe: GameRuntimeRecipe, content: GameContentIdentity?) {
        schemaVersion = Self.currentSchemaVersion
        self.title = title
        self.engine = engine
        saveIdentifier = recipe.cloudSaveIdentifier(gameTitle: title)
        contentDigest = content?.digest
    }

    public static func load(from url: URL) -> SaveOwner? {
        guard let data = try? Data(contentsOf: url),
              let owner = try? JSONDecoder().decode(SaveOwner.self, from: data),
              owner.schemaVersion == currentSchemaVersion else { return nil }
        return owner
    }

    /// Writes the record if it changed.
    public func save(to url: URL) throws {
        guard Self.load(from: url) != self else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    /// Names this game's copies in iCloud, the same in every device; nil when its title
    /// says nothing about it.
    public var cloudIdentity: GameContentIdentity? {
        saveIdentifier.flatMap {
            try? GameContentIdentity.saveCompatibilityIdentity(engine: engine, stableGameIdentifier: $0)
        }
    }

    public func with(content: GameContentIdentity) -> SaveOwner {
        var owner = self
        owner.contentDigest = content.digest
        return owner
    }

    /// The same game looked at again without reading all of it.
    public func keepingContent(of previous: SaveOwner?) -> SaveOwner {
        guard contentDigest == nil, let previous, previous.title == title, previous.engine == engine else { return self }
        var owner = self
        owner.contentDigest = previous.contentDigest
        return owner
    }

    /// Two titles with nothing in common. A new version may change its title a little
    /// ("Aventura 1.2", "Aventura Definitiva") and goes on with its saves.
    public func hasUnrelatedTitle(to other: SaveOwner) -> Bool {
        func letters(_ title: String) -> String {
            let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return String(folded.unicodeScalars.filter { CharacterSet.letters.contains($0) })
        }
        let mine = letters(title), theirs = letters(other.title)
        return !mine.isEmpty && !theirs.isEmpty && !mine.contains(theirs) && !theirs.contains(mine)
    }

    public func canTakeSaves(of other: SaveOwner) -> Bool {
        guard engine == other.engine else { return false }
        if let saveIdentifier { return saveIdentifier == other.saveIdentifier }
        return contentDigest != nil && contentDigest == other.contentDigest
    }
}

/// Saves whose game is no longer in the library.
public struct KeptSaves: Equatable, Sendable {
    public let gameID: UUID
    public let owner: SaveOwner
    public let lastSavedAt: Date

    public init(gameID: UUID, owner: SaveOwner, lastSavedAt: Date) {
        self.gameID = gameID
        self.owner = owner
        self.lastSavedAt = lastSavedAt
    }

    /// The saves `game` should continue with: those of the very same copy if there are any,
    /// otherwise the ones played last.
    public static func best(for game: SaveOwner, in kept: [KeptSaves]) -> KeptSaves? {
        kept.filter { game.canTakeSaves(of: $0.owner) }.max { lhs, rhs in
            let left = game.contentDigest != nil && lhs.owner.contentDigest == game.contentDigest
            let right = game.contentDigest != nil && rhs.owner.contentDigest == game.contentDigest
            return left == right ? lhs.lastSavedAt < rhs.lastSavedAt : !left
        }
    }

    /// Date of the newest file in a save folder; nil when nothing was ever saved there. The
    /// player's key bindings live there too, and are not a saved game.
    public static func lastSaved(in saves: URL, leavingOut isLeftOut: (String) -> Bool = { _ in false }) -> Date? {
        guard let files = FileManager.default.enumerator(atPath: saves.path) else { return nil }
        var newest: Date?
        while let path = files.nextObject() as? String {
            guard let attributes = files.fileAttributes, attributes[.type] as? FileAttributeType == .typeRegular,
                  let date = attributes[.modificationDate] as? Date, !isLeftOut(path),
                  !path.hasPrefix("keybindings.mkxp") else { continue }
            newest = max(newest ?? date, date)
        }
        return newest
    }
}
