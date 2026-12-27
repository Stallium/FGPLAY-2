import Foundation

/// Recognizes Windows executables built with GameMaker 8.0, the version
/// FGplay's native GameMaker runtime plays. Only a bounded header is read;
/// nothing from the executable is loaded or run.
public enum GameMakerExecutable {
    /// GameMaker 8.0 stores its game data header at offset 2,000,000 (or a
    /// later multiple of 10,000 bytes): the magic 1234321 then version 800.
    public static func gameMaker80Header(at url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size >= 2_000_008,
              let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let dos = try? file.read(upToCount: 2), dos == Data([0x4d, 0x5a]) else { return false }
        var offset = 2_000_000
        // The runner itself scans forward in 10,000 byte steps; bound the scan.
        while offset + 8 <= size, offset <= 64_000_000 {
            guard (try? file.seek(toOffset: UInt64(offset))) != nil,
                  let header = try? file.read(upToCount: 8), header.count == 8 else { return false }
            let magic = header.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
            let version = header.suffix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
            if magic == 1_234_321 { return version == 800 }
            offset += 10_000
        }
        return false
    }

    /// What the game calls itself: the name of its executable, the same in every copy, while
    /// its folder can have any name. Nil when that name fits any game ("Game.exe").
    public static func gameTitle(from executable: URL) -> String? {
        let name = executable.deletingPathExtension().lastPathComponent
        let letters = String(name.lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) })
        let anyGame: Set = ["", "game", "juego", "jogo", "jeu", "play", "start", "run", "runner", "pokemon", "v"]
        return anyGame.contains(letters) ? nil : name
    }

    /// The largest GameMaker 8.0 executable at the top level of `rootURL`.
    /// Helper tools in sub-folders (common in fangames) are never chosen.
    public static func playableExecutable(in rootURL: URL) -> URL? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: rootURL, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        let executables = entries
            .filter { $0.pathExtension.lowercased() == "exe" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .prefix(16)
            .filter(gameMaker80Header(at:))
        return executables.max { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let r = (try? rhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return l < r
        }
    }
}

extension DetectedGame {
    /// The title a game's saves go by: its own, the same wherever its folder is.
    public var ownTitle: String {
        guard runtimeKind == .gm8 else { return title }
        return entrypointURL.flatMap(GameMakerExecutable.gameTitle) ?? title
    }
}
