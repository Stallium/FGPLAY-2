import Foundation

/// What a compressed file holds, read from its index without unpacking it:
/// enough to show the player which game it is and how much it takes before
/// adding it.
public struct GameArchiveSummary: Sendable, Equatable {
    public enum Content: Sendable, Equatable {
        /// The files of an RPG Maker game are there.
        case game(EngineKind)
        /// A Windows program that may be a GameMaker 8 game: only unpacking it
        /// tells.
        case windowsProgram(String)
        case installer(String)
        case consoleGame(ConsoleGameFile)
        case nestedArchive(String)
        case noGame
    }

    public let fileName: String
    public let format: GameArchiveFormat
    public let archiveBytes: Int64
    public let expandedBytes: Int64
    public let fileCount: Int
    /// The title the game declares, or the name of its folder or file.
    public let title: String
    /// The folder of the archive that holds the game, nil at the top.
    public let folderName: String?
    public let content: Content

    public var engine: EngineKind? {
        if case .game(let engine) = content { return engine }
        return nil
    }

    /// Why this file cannot be added, nil when it is worth trying.
    public var problem: String? {
        switch content {
        case .game, .windowsProgram:
            return nil
        case .installer(let name):
            return "Dentro hay un instalador de Windows («\(name)»), no el juego. Instálalo en un PC y añade aquí la carpeta del juego."
        case .consoleGame(let file):
            return file.explanation(inside: true)
        case .nestedArchive(let name):
            return "Dentro hay otro archivo comprimido («\(name)»). Descomprime este primero y abre después el de dentro."
        case .noGame:
            return "No contiene ningún juego de RPG Maker ni de GameMaker 8. Comprueba que has descargado el juego completo y no solo un parche o sus recursos."
        }
    }

    /// Reads the index of `url`. Throws `GameArchiveError` when the file could
    /// not be unpacked either (damaged, protected, split, unsafe...).
    public static func read(_ url: URL) throws -> GameArchiveSummary {
        let archive = try OpenArchive(url)
        let plan = try GameArchivePlan(items: archive.items, archiveBytes: archive.byteCount)
        let listing = Listing(archive.items)
        let title = listing.titleItems.prefix(3).lazy.compactMap { index -> String? in
            // Only a nicety: a slow or unreadable file never blocks adding.
            guard let data = try? archive.contents(
                ofItemAt: index, limit: 1_048_576, budget: 48 * 1024 * 1024
            ) else { return nil }
            return declaredTitle(data)
        }.first
        return GameArchiveSummary(
            fileName: url.lastPathComponent,
            format: archive.format,
            archiveBytes: archive.byteCount,
            expandedBytes: plan.totalBytes,
            fileCount: plan.fileCount,
            title: title ?? listing.rootFolderName ?? url.deletingPathExtension().lastPathComponent,
            folderName: listing.rootFolderName,
            content: listing.content
        )
    }

    private static func declaredTitle(_ data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
            return nil
        }
        let values = EngineDetector.parseGameINI(text)
        guard values["library"] != nil, let title = values["title"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return nil }
        return title
    }

    /// The names of an archive, looked at the way the engine detector looks at
    /// a folder.
    struct Listing {
        private(set) var content: Content = .noGame
        /// Positions of the .ini files next to the game's, the likeliest to
        /// hold its title first: Game.ini, or one named like the program.
        private(set) var titleItems: [Int] = []
        /// The folder of the archive that holds the game, nil at the top.
        private(set) var rootFolderName: String?

        init(_ items: [GameArchiveItem]) {
            struct Found {
                let engine: EngineKind
                let root: [String]
            }
            var games: [Found] = []
            var programs: [[String]] = []
            var archives: [[String]] = []
            var consoleGames: [[String]] = []
            var descriptions: [String: [(name: String, index: Int)]] = [:]
            for (index, item) in items.enumerated() where item.kind != .directory && item.kind != .link {
                guard let path = try? ZIPArchiveExtractor.safeComponents(item.name) else { continue }
                let lowercased = path.map { $0.lowercased() }
                let name = lowercased[lowercased.count - 1]
                if name.hasSuffix(".ini") {
                    descriptions[lowercased.dropLast().joined(separator: "/"), default: []].append((name, index))
                }
                if let engine = Self.engine(for: lowercased) {
                    games.append(Found(engine: engine.kind, root: Array(path.dropLast(engine.depth))))
                } else if name.hasSuffix(".exe") {
                    programs.append(path)
                } else if GameArchiveFormat.allCases.contains(where: { name.hasSuffix("." + $0.fileExtension) }) {
                    archives.append(path)
                } else if ConsoleGameFile(name: name) != nil {
                    consoleGames.append(path)
                }
            }
            func isShallower(_ lhs: [String], _ rhs: [String]) -> Bool { lhs.count < rhs.count }
            if let game = games.min(by: { isShallower($0.root, $1.root) }) {
                content = .game(game.engine)
                rootFolderName = game.root.last
                titleItems = (descriptions[game.root.map { $0.lowercased() }.joined(separator: "/")] ?? [])
                    .sorted { ($0.name == "game.ini" ? "" : $0.name) < ($1.name == "game.ini" ? "" : $1.name) }
                    .map(\.index)
            } else if let program = programs.min(by: isShallower), let name = program.last {
                let isInstaller = programs.count == 1
                    && name.range(of: "setup|instal", options: [.regularExpression, .caseInsensitive]) != nil
                content = isInstaller ? .installer(name) : .windowsProgram(name)
                rootFolderName = program.dropLast().last
            } else if let name = consoleGames.min(by: isShallower)?.last, let file = ConsoleGameFile(name: name) {
                // Only when nothing in there could be a PC game.
                content = .consoleGame(file)
            } else if let archive = archives.min(by: isShallower), let name = archive.last {
                content = .nestedArchive(name)
            }
        }

        /// The engine a file gives away and how many components separate it
        /// from the game's folder.
        private static func engine(for path: [String]) -> (kind: EngineKind, depth: Int)? {
            let name = path[path.count - 1]
            let folder = path.count > 1 ? path[path.count - 2] : ""
            if folder == "data" {
                switch (name as NSString).pathExtension {
                case "rxdata": return (.rgssXP, 2)
                case "rvdata": return (.rgssVX, 2)
                case "rvdata2": return (.rgssVXAce, 2)
                default: break
                }
            }
            if folder == "js" {
                if name == "rmmz_core.js" { return (.rmmz, 2) }
                if name == "rpg_core.js" { return (.rmmv, 2) }
            }
            switch (name as NSString).pathExtension {
            case "rgssad", "rxproj": return (.rgssXP, 1)
            case "rgss2a", "rvproj": return (.rgssVX, 1)
            case "rgss3a", "rvproj2": return (.rgssVXAce, 1)
            default: return nil
            }
        }
    }
}

/// What the library knows of a game, to tell whether a file brings another
/// version of it.
public struct InstalledGameName: Sendable, Equatable {
    public let id: UUID
    /// The titles it goes by: shown, original, name of its folder.
    public let names: [String]
    public let engine: EngineKind

    public init(id: UUID, names: [String], engine: EngineKind) {
        self.id = id
        self.names = names
        self.engine = engine
    }
}

extension GameArchiveSummary {
    /// The first of `games` that looks like another version of this one. It
    /// is only a suggestion: the player decides.
    public func installedVersion(in games: [InstalledGameName]) -> UUID? {
        let ownNames = [title, folderName, (fileName as NSString).deletingPathExtension].compactMap { $0 }
        return games.first { game in
            let mayBeSameEngine = switch content {
            case .game(let engine): engine == game.engine
            case .windowsProgram: game.engine == .gameMaker8
            case .installer, .consoleGame, .nestedArchive, .noGame: false
            }
            return mayBeSameEngine && game.names.contains { installed in
                ownNames.contains { GameTitleMatcher.isSameGame($0, installed) }
            }
        }?.id
    }
}

/// Recognises a game that is already in the library under a different version
/// number: "Pokémon Z V2.18" and "Pokemon Z v2.20" are the same game.
public enum GameTitleMatcher {
    public static func isSameGame(_ lhs: String, _ rhs: String) -> Bool {
        let first = key(lhs)
        return !first.isEmpty && !generic.contains(first) && first == key(rhs)
    }

    /// Titles many unrelated games share because their author never changed
    /// the one the editor or the starter kit gives.
    private static let generic: Set<String> = [
        "game", "juego", "project", "project1", "proyecto", "proyecto1", "untitled", "sin titulo", "rpg",
        "new project", "nuevo proyecto", "my game", "mi juego", "pokemon", "essentials", "pokemon essentials",
        "pokemon essentials bes", "rpg maker xp", "rpg maker vx", "rpg maker vx ace",
    ]

    /// The title without case, accents, punctuation, versions or platform.
    static func key(_ title: String) -> String {
        let plain = title.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "_", with: " ")
        // "v2", "2.18", "1.2.7b", "(1)": versions and repeated downloads. A
        // lone number stays, because it usually tells a sequel apart.
        let unversioned = plain
            .replacingOccurrences(
                of: #"\bv(er(sion)?)?\.?\s*\d+([._]\d+)*[a-z]?\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\b\d+([._]\d+)+[a-z]?\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\(\d+\)\s*$"#, with: " ", options: .regularExpression)
        let ignored: Set<String> = [
            "windows", "win", "win32", "win64", "linux", "mac", "macos", "pc", "beta", "alpha", "version", "final",
            "release",
        ]
        let words = unversioned.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let kept = words.filter { !ignored.contains($0) }
        return (kept.isEmpty ? words : kept).joined(separator: " ")
    }
}
