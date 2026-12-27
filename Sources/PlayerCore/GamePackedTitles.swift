import CoreGraphics
import CryptoKit
import Foundation

// Many games ship their pictures inside one file: RPG Maker's encrypted
// archive, or the executable itself in GameMaker. Their title screen is as
// good a cover as a loose picture.

/// The title screen kept in the executable of a GameMaker game. Only its
/// runtime can read it, so the app says how when it starts.
public enum GameExecutableTitle {
    public struct Layers: @unchecked Sendable {
        public let picture: CGImage
        /// The name of the game, when it is drawn apart from the scene.
        public let logo: CGImage?

        public init(picture: CGImage, logo: CGImage?) {
            self.picture = picture
            self.logo = logo
        }
    }

    public typealias Reader = @Sendable (URL) -> Layers?

    private static let lock = NSLock()
    private nonisolated(unsafe) static var installed: Reader?

    public static var reader: Reader? {
        get { lock.withLock { installed } }
        set { lock.withLock { installed = newValue } }
    }
}

struct GamePackedTitles {
    /// The archive or the executable, below the game's folder.
    let fileURL: URL
    let relativePath: String
    /// Name, size and date: enough to know whether it is the same file, for
    /// some weigh half a gigabyte.
    let fingerprint: String

    static let executableExtension = "exe"
    static let maximumPictures = 96
    static let maximumPictureBytes = 12 * 1_048_576
    static let maximumTotalBytes = 96 * 1_048_576

    init?(relativePath: String, below rootURL: URL) {
        let url = rootURL.appendingPathComponent(relativePath, isDirectory: false)
        guard url.deletingLastPathComponent().standardizedFileURL == rootURL.standardizedFileURL,
              Self.isPackage(url),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize, size > 0 else { return nil }
        fileURL = url
        self.relativePath = relativePath
        // The date to the second: that is what survives a copy to another disk.
        let date = Int(values.contentModificationDate?.timeIntervalSince1970 ?? 0)
        let text = "packed-v1|\(relativePath)|\(size)|\(date)"
        fingerprint = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func isPackage(_ url: URL) -> Bool {
        let kind = url.pathExtension.lowercased()
        return kind == executableExtension || RGSSArchiveReader.fileExtensions.contains(kind)
    }

    /// The files of a game that may keep its title screen, the biggest first.
    static func find(engine: EngineKind, rootURL: URL, fileManager: FileManager) -> [GamePackedTitles] {
        switch engine {
        case .rgssXP, .rgssVX, .rgssVXAce: break
        case .gameMaker8:
            return GameMakerExecutable.playableExecutable(in: rootURL)
                .flatMap { GamePackedTitles(relativePath: $0.lastPathComponent, below: rootURL) }.map { [$0] } ?? []
        case .rmmv, .rmmz: return []
        }
        let files = (try? fileManager.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        return files.filter { RGSSArchiveReader.fileExtensions.contains($0.pathExtension.lowercased()) }
            .map { ($0, (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.lastPathComponent < $1.0.lastPathComponent }
            .prefix(3)
            .compactMap { GamePackedTitles(relativePath: $0.0.lastPathComponent, below: rootURL) }
    }

    /// Takes out of an RPG Maker archive the pictures `isWanted` accepts, with
    /// the folders they have there. False when there are none.
    func unpackPictures(into folderURL: URL, fileManager: FileManager, isWanted: (_ folder: String, _ name: String) -> Bool) throws -> Bool {
        let archive = try RGSSArchiveReader(url: fileURL)
        var count = 0, total = 0
        // The folder of the titles first: some games keep hundreds of others.
        let named = archive.entries.map { ($0, $0.name.replacingOccurrences(of: "\\", with: "/")) }
        let isTitle = { (name: String) in name.lowercased().hasPrefix("graphics/titles") }
        for (entry, name) in named.filter({ isTitle($0.1) }) + named.filter({ !isTitle($0.1) }) {
            try Task.checkCancellation()
            let parts = name.split(separator: "/").map(String.init)
            guard let file = parts.last, parts.count >= 2, parts.count <= 5,
                  !parts.contains(where: { $0 == ".." || $0 == "." || $0.contains(":") || $0.contains("\0") }),
                  isWanted(parts.dropLast().joined(separator: "/").lowercased(), file.lowercased()),
                  Int(entry.size) <= Self.maximumPictureBytes, total + Int(entry.size) <= Self.maximumTotalBytes else { continue }
            guard let data = try? archive.data(for: entry, limit: Self.maximumPictureBytes) else { continue }
            let directory = parts.dropLast().reduce(folderURL) { $0.appendingPathComponent($1, isDirectory: true) }
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(file, isDirectory: false))
            count += 1
            total += data.count
            if count == Self.maximumPictures { break }
        }
        return count > 0
    }
}
