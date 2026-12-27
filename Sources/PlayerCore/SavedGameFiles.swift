import Foundation

/// The saved games of a folder as they are on disk now. Comparing two moments
/// tells whether a game that stopped had touched them; logs, settings and
/// other files a game writes there do not count.
public struct SavedGameFiles: Equatable, Sendable {
    private struct Stamp: Equatable, Sendable {
        let size: Int
        let modified: Date?
    }

    private let files: [String: Stamp]

    public var isEmpty: Bool { files.isEmpty }

    public init(in folder: URL) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        var files: [String: Stamp] = [:]
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys)
        while let url = enumerator?.nextObject() as? URL {
            guard Self.isSavedGame(url.lastPathComponent),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, let size = values.fileSize, size > 0 else { continue }
            files[url.path] = Stamp(size: size, modified: values.contentModificationDate)
        }
        self.files = files
    }

    /// Only names that surely are a saved game: what is said about it to the
    /// player has to be true.
    static func isSavedGame(_ name: String) -> Bool {
        let name = name.lowercased() as NSString
        guard ["rxdata", "rvdata", "rvdata2", "rpgsave", "rmmzsave"].contains(name.pathExtension) else { return false }
        let stem = name.deletingPathExtension
        return ["game", "save", "partida", "file", "slot"].contains { stem.contains($0) } &&
            !["setting", "option", "config", "global"].contains { stem.contains($0) }
    }
}

/// What RPG Maker games call the folder of their saves inside their own: "Save", or a name of
/// their own such as "Saved Games", "Guardar" or "Partidas". The engines send what a game keeps
/// there to its save folder, so a save found in one of them belongs there too.
/// Keep it the same as platform_compat.rb (iOS engine) and save_folder.rb (Mac engine).
public enum SaveFolderName {
    private static let pattern = #"\A(?:sav(?:e|es|ed)(?:[ \t_-]?(?:data|files?|games?))?"# +
        #"|guarda(?:r|d[oa]s?)|partidas?(?:[ \t_-]?guardadas?)?|sauvegardes?|salvataggi?o?)\z"#

    public static func matches(_ name: String) -> Bool {
        name.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
