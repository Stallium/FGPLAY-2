import CompatibilityKit
import CryptoKit
import Foundation

/// An MV/MZ game's browser storage, kept as files in the game's own save
/// folder: each game sees only its own saves, and backups and sync find them.
///
/// The games run in browser mode (see `HTMLRuntimeViewModel.storageBridgeSource`),
/// so MV saves through `localStorage` and MZ through `localforage`. Their save
/// slots get the names and contents the PC (NW.js) build writes in its `save`
/// folder (`file1.rpgsave`, `global.rmmzsave`…), so saves can move between
/// FGplay and a PC. Any other key goes to `web/<namespace>/` as JSON that
/// carries the key itself.
struct HTMLSaveStore {
    enum Namespace: String, CaseIterable, Sendable {
        case localStorage
        case localforage
        /// `NWJSApi.saveFile`, kept in its original `<key>.json` layout.
        case nwjsAPI
    }

    struct Snapshot: Equatable {
        var entries: [Namespace: [String: String]] = [:]
        /// The keys this game had in the WebKit storage every game shared
        /// before 2026-10 have been copied in (see `importLegacy`).
        var hasImportedLegacyStorage = false

        func entries(in namespace: Namespace) -> [String: String] {
            entries[namespace] ?? [:]
        }
    }

    static let legacyImportMarkerName = ".fgplay-web-storage-imported"

    let directoryURL: URL
    /// `$dataSystem.advanced.gameId`: MZ puts it in every key it stores.
    let mzGameID: String?

    init(directoryURL: URL, mzGameID: String?) {
        self.directoryURL = directoryURL
        self.mzGameID = mzGameID
    }

    // MARK: Reading

    func snapshot() throws -> Snapshot {
        var snapshot = Snapshot()
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directoryURL.path(percentEncoded: false)) else {
            return snapshot
        }
        for url in try fileManager.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: [.isRegularFileKey]) {
            let name = url.lastPathComponent
            if name == Self.legacyImportMarkerName {
                snapshot.hasImportedLegacyStorage = true
                continue
            }
            guard Self.isRegularFile(url), let (namespace, key) = entry(forRootFileName: name),
                  let value = try? String(contentsOf: url, encoding: .utf8) else { continue }
            snapshot.entries[namespace, default: [:]][key] = value
        }
        for namespace in [Namespace.localStorage, .localforage] {
            let directory = genericDirectoryURL(for: namespace)
            guard fileManager.fileExists(atPath: directory.path(percentEncoded: false)) else { continue }
            for url in try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
            where url.pathExtension == "json" && Self.isRegularFile(url) {
                guard let data = try? Data(contentsOf: url),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let key = object["key"] as? String,
                      let value = object["value"] as? String else { continue }
                snapshot.entries[namespace, default: [:]][key] = value
            }
        }
        return snapshot
    }

    // MARK: Writing

    func setValue(_ value: String, forKey key: String, in namespace: Namespace) throws {
        let url = fileURL(forKey: key, in: namespace)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data: Data
        if isGeneric(key: key, in: namespace) {
            data = try JSONSerialization.data(withJSONObject: ["key": key, "value": value], options: [.sortedKeys])
        } else {
            data = Data(value.utf8)
        }
        try data.write(to: url, options: .atomic)
    }

    func removeValue(forKey key: String, in namespace: Namespace) throws {
        try Self.removeIfPresent(fileURL(forKey: key, in: namespace))
    }

    /// `localStorage.clear()` and `localforage.clear()`.
    func removeAll(in namespace: Namespace) throws {
        for key in try snapshot().entries(in: namespace).keys {
            try removeValue(forKey: key, in: namespace)
        }
    }

    /// Copies keys the game used to keep in the WebKit storage that every
    /// MV/MZ game shared, adding only what this game's store lacks, so a key
    /// the game has rewritten since is never replaced. Returns the keys added.
    @discardableResult
    func importLegacy(_ entries: [String: String], into namespace: Namespace) throws -> [String] {
        let existing = try snapshot().entries(in: namespace)
        var imported: [String] = []
        for (key, value) in entries where existing[key] == nil {
            try setValue(value, forKey: key, in: namespace)
            imported.append(key)
        }
        return imported.sorted()
    }

    /// After this, the shared storage is never read again for this game.
    func markLegacyImportComplete() throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let marker = directoryURL.appendingPathComponent(Self.legacyImportMarkerName, isDirectory: false)
        try Data(ISO8601DateFormatter().string(from: Date()).utf8).write(to: marker, options: .atomic)
    }

    // MARK: File names

    func relativePath(forKey key: String, in namespace: Namespace) -> String {
        switch namespace {
        case .localStorage:
            if let name = Self.mvSaveFileName(forKey: key) { return name }
        case .localforage:
            if let name = mzSaveFileName(forKey: key) { return name }
        case .nwjsAPI:
            return (key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? Self.digest(of: key)) + ".json"
        }
        return "web/\(namespace.rawValue)/\(Self.genericFileName(forKey: key))"
    }

    /// MV's web storage keys, named as MV's local mode names their files.
    static func mvSaveFileName(forKey key: String) -> String? {
        let isBackup = key.hasSuffix("bak")
        let base = isBackup ? String(key.dropLast(3)) : key
        let name: String
        switch base {
        case "RPG Config": name = "config.rpgsave"
        case "RPG Global": name = "global.rpgsave"
        default:
            guard base.hasPrefix("RPG File"), let slot = canonicalSlot(base.dropFirst(8)) else { return nil }
            name = "file\(slot).rpgsave"
        }
        return isBackup ? name + ".bak" : name
    }

    static func mvKey(forFileName fileName: String) -> String? {
        let isBackup = fileName.hasSuffix(".bak")
        let stem = isBackup ? String(fileName.dropLast(4)) : fileName
        guard stem.hasSuffix(".rpgsave") else { return nil }
        let base = stem.dropLast(8)
        let key: String
        switch base {
        case "config": key = "RPG Config"
        case "global": key = "RPG Global"
        default:
            guard base.hasPrefix("file"), let slot = canonicalSlot(base.dropFirst(4)) else { return nil }
            key = "RPG File\(slot)"
        }
        return isBackup ? key + "bak" : key
    }

    /// MZ's `rmmzsave.<gameId>.<name>`, named as MZ's local mode names it.
    func mzSaveFileName(forKey key: String) -> String? {
        guard let mzGameID else { return nil }
        let prefix = "rmmzsave.\(mzGameID)."
        guard key.hasPrefix(prefix) else { return nil }
        let name = key.dropFirst(prefix.count)
        return Self.isMZSaveName(name) ? name + ".rmmzsave" : nil
    }

    func mzKey(forFileName fileName: String) -> String? {
        guard let mzGameID, fileName.hasSuffix(".rmmzsave") else { return nil }
        let name = fileName.dropLast(9)
        return Self.isMZSaveName(name) ? "rmmzsave.\(mzGameID).\(name)" : nil
    }

    /// Readable, bounded and unique even on a case-insensitive disk.
    static func genericFileName(forKey key: String) -> String {
        let readable = key.addingPercentEncoding(withAllowedCharacters: readableCharacters) ?? ""
        return "\(readable.prefix(60))-\(digest(of: key).prefix(16)).json"
    }

    // MARK: Private

    private func fileURL(forKey key: String, in namespace: Namespace) -> URL {
        directoryURL.appendingPathComponent(relativePath(forKey: key, in: namespace), isDirectory: false)
    }

    private func genericDirectoryURL(for namespace: Namespace) -> URL {
        directoryURL.appendingPathComponent("web/\(namespace.rawValue)", isDirectory: true)
    }

    private func isGeneric(key: String, in namespace: Namespace) -> Bool {
        relativePath(forKey: key, in: namespace).hasPrefix("web/")
    }

    private func entry(forRootFileName name: String) -> (Namespace, String)? {
        if let key = Self.mvKey(forFileName: name) { return (.localStorage, key) }
        if let key = mzKey(forFileName: name) { return (.localforage, key) }
        if name.hasSuffix(".json"), !name.hasPrefix("."),
           let key = String(name.dropLast(5)).removingPercentEncoding {
            return (.nwjsAPI, key)
        }
        return nil
    }

    private static let readableCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"
    )

    /// "1", "12"… as MV writes slot numbers: no sign, no leading zero.
    private static func canonicalSlot(_ text: Substring) -> String? {
        guard (1...9).contains(text.count), text.first != "0",
              text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return String(text)
    }

    /// "config", "global", "file0"…; lowercase only, so two keys can never
    /// share a file on a case-insensitive disk.
    private static func isMZSaveName(_ name: Substring) -> Bool {
        (1...64).contains(name.count) && name.allSatisfy {
            $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_")
        }
    }

    private static func digest(of key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    private static func removeIfPresent(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: url)
        }
    }
}

extension HTMLSaveStore {
    /// Where `request`'s web saves live: its sandboxed save folder, never the
    /// game's own folder.
    init(request: LaunchRequest) {
        let directory: URL
        if case let .sandbox(url) = request.saveLocation {
            directory = url
        } else {
            directory = ((try? AppPaths.savesDirectory) ?? FileManager.default.temporaryDirectory)
                .appendingPathComponent(request.gameID.uuidString, isDirectory: true)
        }
        let gameFolder = (request.entrypointURL ?? request.resolvedRootURL.appendingPathComponent("index.html"))
            .deletingLastPathComponent()
        self.init(directoryURL: directory, mzGameID: Self.mzGameID(inGameFolder: gameFolder))
    }

    /// Reads `data/System.json` the way MZ builds its keys: `"rmmzsave." + gameId`.
    static func mzGameID(inGameFolder folder: URL) -> String? {
        let url = folder.appendingPathComponent("data/System.json", isDirectory: false)
        guard let data = try? Data(contentsOf: url),
              let system = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let advanced = system["advanced"] as? [String: Any] else { return nil }
        switch advanced["gameId"] {
        case let text as String:
            return text.isEmpty ? nil : text
        case let number as NSNumber:
            let value = number.doubleValue
            guard value.isFinite, value == value.rounded(), abs(value) < 1e15 else { return nil }
            return String(Int64(value))
        default:
            return nil
        }
    }
}
