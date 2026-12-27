import Darwin
import Foundation

/// Rules for replacing an installed game with a newer download of it.
public enum GameUpdateFiles {
    /// True when `updated` holds much less than `installed`: a patch meant to
    /// be copied over the game. Replacing the game with it would break it.
    public static func looksLikePatch(
        installed: GameContentIdentity.InventorySignature,
        updated: GameContentIdentity.InventorySignature
    ) -> Bool {
        updated.totalBytes < installed.totalBytes / 2 || updated.fileCount < installed.fileCount / 3
    }

    /// Copies into `updated` the files the game wrote in its own folder, so an
    /// update does not lose them. Returns their relative paths.
    ///
    /// RPG Maker saves usually live apart from the game. What it wrote next to
    /// its files since it was imported is kept when the new version does not
    /// bring it, and a save wins over the one the new version brings, also if
    /// it was already there when the player added the game.
    /// GameMaker games keep their saves next to the program under any name:
    /// every file the new version does not bring is kept, and those the game
    /// changed win.
    @discardableResult
    public static func carryOver(
        from installed: URL,
        to updated: URL,
        engine: EngineKind,
        importedAt: Date?
    ) throws -> [String] {
        let fileManager = FileManager.default
        var spellings: [String: String] = [:]
        try visit(updated) { path, _, _ in spellings[GameArchivePlan.folded(path)] = path }

        var kept: [String] = []
        try visit(installed) { path, isDirectory, modified in
            guard !isDirectory else { return }
            let name = (path as NSString).lastPathComponent.lowercased()
            guard !name.hasSuffix(".exe"), !name.hasSuffix(".dll") else { return }
            // Two seconds: the coarsest clock of the disks games come from.
            let source = installed.appendingPathComponent(path)
            let writtenByGame = wasCarriedOver(source)
                || (importedAt.map { modified > $0.addingTimeInterval(2) } ?? false)
            let existing = spellings[GameArchivePlan.folded(path)]
            let keeps = engine == .gameMaker8
                ? existing == nil || writtenByGame
                : isPlayersSave(path) || writtenByGame && (existing == nil || isSave(path))
            guard keeps else { return }

            let target = existing ?? respelled(path, spellings)
            let destination = updated.appendingPathComponent(target)
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if existing != nil { try fileManager.removeItem(at: destination) }
            try fileManager.copyItem(at: source, to: destination)
            markCarriedOver(destination)
            kept.append(target)
        }
        return kept.sorted()
    }

    /// A kept file is older than the update that kept it. The mark tells the
    /// next update that it is still the game's, without touching its date:
    /// games look at it to find the latest save.
    private static let carriedOverMark = "com.alvarito.fgplay2.written-by-game"

    private static func markCarriedOver(_ url: URL) {
        _ = setxattr(url.path, carriedOverMark, "1", 1, 0, XATTR_NOFOLLOW)
    }

    private static func wasCarriedOver(_ url: URL) -> Bool {
        getxattr(url.path, carriedOverMark, nil, 0, 0, XATTR_NOFOLLOW) > 0
    }

    /// An RPG Maker save: never inside Data, where the game's own files share
    /// the extension.
    private static func isSave(_ path: String) -> Bool {
        let components = path.lowercased().split(separator: "/").map(String.init)
        guard let name = components.last, !components.dropLast().contains("data") else { return false }
        let extensions = ["rxdata", "rvdata", "rvdata2", "rpgsave", "rmmzsave", "sav", "bak"]
        return name == "lastsave.dat" || extensions.contains((name as NSString).pathExtension)
    }

    /// A save where players' saves are: next to the program or in a folder
    /// for them. Elsewhere a file of that kind may be part of the game.
    private static func isPlayersSave(_ path: String) -> Bool {
        let folders = path.lowercased().split(separator: "/").dropLast()
        return isSave(path) && folders.allSatisfy { folder in
            SaveFolderName.matches(String(folder)) || ["save", "partida", "backup"].contains { folder.contains($0) }
        }
    }

    /// The path with its folders spelled as the new version spells them.
    private static func respelled(_ path: String, _ spellings: [String: String]) -> String {
        let components = path.split(separator: "/").map(String.init)
        for count in stride(from: components.count - 1, to: 0, by: -1) {
            let folder = components.prefix(count).joined(separator: "/")
            if let known = spellings[GameArchivePlan.folded(folder)] {
                return ([known] + components.dropFirst(count)).joined(separator: "/")
            }
        }
        return path
    }

    /// Every file and folder below `root`, links and hidden files aside.
    private static func visit(
        _ root: URL, _ body: (_ path: String, _ isDirectory: Bool, _ modified: Date) throws -> Void
    ) throws {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey,
        ]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .producesRelativePathURLs]
        ) else { throw CocoaError(.fileReadUnknown) }
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true || values.isDirectory == true else { continue }
            var path = url.relativePath
            while path.hasSuffix("/") { path.removeLast() }
            try body(path, values.isDirectory == true, values.contentModificationDate ?? .distantPast)
        }
    }
}
