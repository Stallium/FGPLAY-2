import CryptoKit
import Darwin
import Foundation

/// GameMaker 8 games save next to their executable. FGplay keeps those files in the
/// player's own save folder instead, with the same layout: the engine reads the save folder
/// first and the game folder after it, and only writes to the save folder.
///
/// This brings over what a game had already saved inside its own folder. The originals are
/// left where they are, every copy is verified before it counts, and a file the save folder
/// already has is never replaced by an old one, so it can stop at any point and run again.
///
/// RPG Maker games on the Mac do the same with the files that `save_folder.rb` sends there.
public enum GameMakerSaveStore {
    public enum Layout: Sendable {
        /// The save folder mirrors the game's.
        case gameMaker
        /// Save files beside the game and whatever its "Save" folder holds, all together.
        case rpgMaker
    }

    /// List the engine keeps of game files the game deleted (`GameFiles::kDeletedList`).
    static let deletedListName = ".fgplay-deleted"

    public struct Locations: Hashable, Sendable {
        /// Where the engine writes: the folder that backups and iCloud copy.
        public let saves: URL
        /// Remembers what the game folder held the last time it was looked at.
        public let state: URL
        /// Saves replaced by a newer file someone put in the game folder.
        public let displaced: URL

        public init(saves: URL, state: URL, displaced: URL) {
            self.saves = saves
            self.state = state
            self.displaced = displaced
        }
    }

    public struct Report: Equatable, Sendable {
        /// Paths below the save folder, sorted.
        public var copied: [String] = []
        public var replaced: [String] = []

        public init() {}
    }

    public enum Failure: LocalizedError, Equatable {
        case couldNotCopy(String, reason: String)

        public var errorDescription: String? {
            switch self {
            case .couldNotCopy(let path, let reason):
                "No se ha podido pasar la partida «\(path)» a su carpeta: \(reason)"
            }
        }
    }

    /// Brings over the saves in `gameDirectory`. The first time it looks for everything the
    /// game wrote since `importedAt`; from then on, only for save files that someone changed
    /// in the game folder, which the game itself no longer touches (a save copied from a PC).
    @discardableResult
    public static func bringSaves(
        from gameDirectory: URL,
        to locations: Locations,
        importedAt: Date?,
        layout: Layout = .gameMaker
    ) throws -> Report {
        guard isDirectory(gameDirectory) else { return Report() }
        try FileManager.default.createDirectory(at: locations.saves, withIntermediateDirectories: true)
        let report: Report
        if let state = loadState(at: locations.state) {
            report = try copyChanges(from: gameDirectory, to: locations, since: state, layout: layout)
        } else {
            report = try firstCopy(from: gameDirectory, to: locations, importedAt: importedAt, layout: layout)
        }
        try acknowledge(gameDirectory, at: locations, layout: layout, alsoKnown: nil)
        return report
    }

    /// The player's saves now belong to a new copy of the game: the save files it brings must
    /// not pass for ones the player put there. Those of the copy it replaces stay known too,
    /// in case the new one is not installed in the end.
    public static func acceptNewCopy(
        _ gameDirectory: URL, at locations: Locations, layout: Layout = .gameMaker
    ) throws {
        guard let state = loadState(at: locations.state) else { return }  // the first copy never replaces
        try acknowledge(gameDirectory, at: locations, layout: layout, alsoKnown: state)
    }

    /// Remembers the game folder as it is now.
    private static func acknowledge(
        _ gameDirectory: URL, at locations: Locations, layout: Layout, alsoKnown: State?
    ) throws {
        var folders = Set(alsoKnown?.folders ?? []), seen = (alsoKnown?.files ?? [:]).mapValues(Set.init)
        switch layout {
        case .gameMaker:
            for folder in saveFolders(in: locations.saves) {
                guard let entries = files(in: folder, of: gameDirectory) else { continue }
                folders.insert(folder)
                for entry in entries { seen[entry.path, default: []].insert(entry.fingerprint) }
            }
        case .rpgMaker:
            for entry in rpgMakerSaves(in: gameDirectory) { seen[entry.path, default: []].insert(entry.fingerprint) }
        }
        let state = State(schemaVersion: State.currentVersion, folders: folders.sorted(), files: seen.mapValues { $0.sorted() })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        guard (try? Data(contentsOf: locations.state)) != data else { return }
        try FileManager.default.createDirectory(
            at: locations.state.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try data.write(to: locations.state, options: .atomic)
    }

    // MARK: - What to copy

    private static func firstCopy(
        from gameDirectory: URL, to locations: Locations, importedAt: Date?, layout: Layout
    ) throws -> Report {
        let deleted = deletedFiles(in: locations.saves)
        var report = Report(), failure: Failure?
        let paths = switch layout {
        case .gameMaker: savePaths(in: gameDirectory, importedAt: importedAt)
        // Of two files with the same place in the save folder, the last one saved.
        case .rpgMaker: rpgMakerSaves(in: gameDirectory).sorted { $0.modifiedAt > $1.modifiedAt }.map(\.path)
        }
        for path in paths {
            let target = locations.saves.appendingPathComponent(place(of: path, in: layout))
            guard !deleted.contains(path.lowercased()), !exists(target) else { continue }
            do {
                try copy(gameDirectory.appendingPathComponent(path), to: target, replacing: false)
                report.copied.append(path)
            } catch {
                failure = failure ?? .couldNotCopy(path, reason: error.localizedDescription)
            }
        }
        if let failure { throw failure }
        report.copied.sort()
        return report
    }

    private static func copyChanges(
        from gameDirectory: URL, to locations: Locations, since state: State, layout: Layout
    ) throws -> Report {
        var report = Report(), failure: Failure?
        let entries = switch layout {
        case .gameMaker:
            state.folders.flatMap { files(in: $0, of: gameDirectory) ?? [] }.filter { !isGameAsset($0.path) }
        case .rpgMaker: rpgMakerSaves(in: gameDirectory)
        }
        for entry in entries where state.files[entry.path]?.contains(entry.fingerprint) != true {
            let source = gameDirectory.appendingPathComponent(entry.path)
            let place = place(of: entry.path, in: layout)
            let target = locations.saves.appendingPathComponent(place)
            do {
                guard exists(target) else {
                    try copy(source, to: target, replacing: false)
                    report.copied.append(entry.path)
                    continue
                }
                guard try digest(source) != digest(target) else { continue }
                let archive = locations.displaced
                    .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
                    .appendingPathComponent(place)
                try copy(target, to: archive, replacing: false)
                try copy(source, to: target, replacing: true)
                report.replaced.append(entry.path)
            } catch {
                failure = failure ?? .couldNotCopy(entry.path, reason: error.localizedDescription)
            }
        }
        if let failure { throw failure }
        report.copied.sort()
        report.replaced.sort()
        return report
    }

    /// What an RPG Maker game saves with names of its own folder, as `save_folder.rb` sees it.
    private static func rpgMakerSaves(in gameDirectory: URL) -> [Entry] {
        var entries = (files(in: "", of: gameDirectory) ?? []).filter {
            let name = $0.path.lowercased()
            return [".rxdata", ".rvdata", ".rvdata2", ".bak"].contains { name.hasSuffix($0) }
        }
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: gameDirectory.path)) ?? []
        for folder in folders where SaveFolderName.matches(folder) {
            let inside = allFiles(in: gameDirectory.appendingPathComponent(folder, isDirectory: true))
            entries += inside.filter { !isSystemFile($0.path) }.map { $0.moved(to: folder + "/" + $0.path) }
        }
        return entries
    }

    /// Where a file of the game's folder goes in the save folder.
    private static func place(of path: String, in layout: Layout) -> String {
        guard layout == .rpgMaker, let separator = path.firstIndex(of: "/") else { return path }
        return String(path[path.index(after: separator)...])
    }

    /// Everything in a game folder that the player would miss: files written after the game
    /// was imported, saves that came with it, and untouched saves next to written ones.
    static func savePaths(in gameDirectory: URL, importedAt: Date?) -> [String] {
        let entries = allFiles(in: gameDirectory)
        // Without an import date, the executable tells when the folder was put here.
        let reference: Date? = importedAt ?? entries
            .filter { !$0.path.contains("/") && ($0.path as NSString).pathExtension.lowercased() == "exe" }
            .map(\.changedAt).max()
        var written: [Entry] = []
        if let reference {
            written = entries.filter { $0.modifiedAt > reference.addingTimeInterval(1) && !isSystemFile($0.path) }
            // Dates that make a whole game look freshly written say nothing about saves.
            if written.count > 2000 || written.reduce(0, { $0 + $1.size }) > 512 << 20 { written = [] }
        }
        var paths = Set(written.map(\.path))
        paths.formUnion(entries.map(\.path).filter(looksLikeSave))

        let settings: Set<String> = ["ini", "txt", "cfg", "xml", "json", "log", ""]
        let groups = Set(written.filter { $0.path.contains("/") && !isGameAsset($0.path) }.map(\.group))
            .filter { !settings.contains(($0 as NSString).pathExtension) }
        for (_, siblings) in Dictionary(grouping: entries.filter { groups.contains($0.group) }, by: \.group)
        where siblings.count <= 200 {
            paths.formUnion(siblings.map(\.path))
        }
        return paths.sorted()
    }

    static func looksLikeSave(_ path: String) -> Bool {
        guard !isGameAsset(path), !isSystemFile(path) else { return false }
        let components = path.lowercased().split(separator: "/").map(String.init)
        guard let name = components.last else { return false }
        let words = ["save", "partida", "guarda", "slot"]
        return (name as NSString).pathExtension.hasPrefix("sav") || name.hasSuffix(".gm8sav")
            || components.contains { part in words.contains { part.hasPrefix($0) } }
    }

    /// Pictures, sounds and code are never a save, whatever their folder is called.
    public static func isGameAsset(_ path: String) -> Bool {
        let assets: Set<String> = [
            "png", "jpg", "jpeg", "gif", "bmp", "ico", "gmspr", "gmbck", "tga",
            "wav", "ogg", "mp3", "mid", "midi", "wma", "mod", "it", "xm",
            "ttf", "otf", "fon", "exe", "dll", "zip", "rar", "7z", "avi", "mpg", "wmv", "mp4",
        ]
        return assets.contains((path.lowercased() as NSString).pathExtension)
    }

    private static func isSystemFile(_ path: String) -> Bool {
        let name = (path.lowercased() as NSString).lastPathComponent
        return [".ds_store", "thumbs.db", "desktop.ini"].contains(name) || name.hasPrefix("._")
    }

    // MARK: - Files

    private struct State: Codable {
        static let currentVersion = 1
        let schemaVersion: Int
        /// Folders with saves, below the game folder; "" is the game folder itself.
        let folders: [String]
        /// What each file was like: two versions of it during an update.
        let files: [String: [String]]
    }

    struct Entry {
        private(set) var path: String
        let size: Int64
        let modifiedAt: Date
        let changedAt: Date
        let fingerprint: String

        init(path: String, status: stat) {
            self.path = path
            size = Int64(status.st_size)
            modifiedAt = Self.date(status.st_mtimespec)
            changedAt = Self.date(status.st_ctimespec)
            fingerprint = "\(status.st_size):\(status.st_mtimespec.tv_sec).\(status.st_mtimespec.tv_nsec)"
        }

        func moved(to path: String) -> Entry {
            var entry = self
            entry.path = path
            return entry
        }

        /// Files of the same kind in the same folder.
        var group: String {
            let path = self.path.lowercased() as NSString
            return path.deletingLastPathComponent + "/*." + path.pathExtension
        }

        private static func date(_ time: timespec) -> Date {
            Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1e9)
        }
    }

    private static func loadState(at url: URL) -> State? {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(State.self, from: data),
              state.schemaVersion == State.currentVersion else { return nil }
        return state
    }

    private static func deletedFiles(in saves: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: saves.appendingPathComponent(deletedListName)) else { return [] }
        return Set(String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init))
    }

    private static func saveFolders(in saves: URL) -> Set<String> {
        var folders: Set<String> = [""]
        for entry in allFiles(in: saves) {
            var folder = (entry.path as NSString).deletingLastPathComponent
            while !folder.isEmpty, folders.insert(folder).inserted {
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        return folders
    }

    /// Regular files directly inside `folder`; nil when the game has no such folder.
    private static func files(in folder: String, of gameDirectory: URL) -> [Entry]? {
        let url = folder.isEmpty ? gameDirectory : gameDirectory.appendingPathComponent(folder, isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return nil }
        return names.compactMap { name in
            let path = folder.isEmpty ? name : folder + "/" + name
            var status = stat()
            guard !isSystemFile(path), lstat(url.appendingPathComponent(name).path, &status) == 0,
                  status.st_mode & S_IFMT == S_IFREG else { return nil }
            return Entry(path: path, status: status)
        }
    }

    /// Every regular file below `root`, without following links.
    private static func allFiles(in root: URL) -> [Entry] {
        let base = root.standardizedFileURL.path
        guard let argument = strdup(base) else { return [] }
        defer { free(argument) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [argument, nil]
        guard let walk = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return [] }
        defer { fts_close(walk) }
        var entries: [Entry] = []
        while let item = fts_read(walk) {
            guard Int32(item.pointee.fts_info) == FTS_F, let status = item.pointee.fts_statp else { continue }
            let path = String(cString: item.pointee.fts_path)
            guard path.hasPrefix(base + "/") else { continue }
            entries.append(Entry(path: String(path.dropFirst(base.count + 1)), status: status.pointee))
        }
        return entries
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private static func digest(_ url: URL) throws -> SHA256.Digest {
        SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
    }

    /// Copies beside the target, checks the bytes and only then gives it its name.
    private static func copy(_ source: URL, to target: URL, replacing: Bool) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = target.appendingPathExtension("fgplay-new")
        try? fileManager.removeItem(at: temporary)
        defer { try? fileManager.removeItem(at: temporary) }
        try fileManager.copyItem(at: source, to: temporary)
        guard try digest(source) == digest(temporary) else { throw CocoaError(.fileReadCorruptFile) }
        let flags = replacing ? 0 : UInt32(RENAME_EXCL)
        guard renamex_np(temporary.path, target.path, flags) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}
