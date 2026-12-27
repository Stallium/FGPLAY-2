import Foundation

/// Reads the encrypted archives RPG Maker games ship instead of a plain
/// `Data/` folder: `Game.rgssad` (XP) and `Game.rgss2a` (VX) use the version 1
/// format; `Game.rgss3a` (VX Ace) uses version 3. Only the index is walked to
/// list entries; an entry's bytes are decrypted on demand and bounded.
public struct RGSSArchiveReader: Sendable {
    public struct Entry: Hashable, Sendable {
        /// Forward-slash relative path, e.g. `Data/Scripts.rxdata`.
        public let name: String
        public let offset: UInt64
        public let size: UInt32
        /// Initial key of the entry's data stream.
        public let key: UInt32
    }

    public enum ReadError: Error, Equatable, Sendable {
        case unreadable
        case notAnArchive
        case unsupportedVersion(Int)
        case malformedIndex
        case entryTooLarge(String)
        case missingEntry(String)
    }

    public static let maximumEntries = 1_000_000
    public static let maximumNameLength = 4_096

    public let url: URL
    public let version: Int
    public let entries: [Entry]

    /// File extensions RPG Maker uses for encrypted archives.
    public static let fileExtensions: Set<String> = ["rgssad", "rgss2a", "rgss3a"]

    public init(url: URL) throws {
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw ReadError.unreadable }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 8), header.count == 8,
              Array(header.prefix(7)) == Array("RGSSAD\0".utf8) else {
            throw ReadError.notAnArchive
        }
        let version = Int(header[7])
        switch version {
        case 1: entries = try Self.indexVersion1(handle)
        case 3: entries = try Self.indexVersion3(handle)
        default: throw ReadError.unsupportedVersion(version)
        }
        self.url = url
        self.version = version
    }

    public func entry(named name: String) -> Entry? {
        let wanted = Self.normalize(name)
        return entries.first { Self.normalize($0.name) == wanted }
    }

    /// Decrypts one entry. `limit` protects callers from oversized payloads.
    public func data(for entry: Entry, limit: Int = 32 * 1_048_576) throws -> Data {
        guard Int(entry.size) <= limit else { throw ReadError.entryTooLarge(entry.name) }
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw ReadError.unreadable }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: entry.offset)) != nil,
              let encrypted = try? handle.read(upToCount: Int(entry.size)),
              encrypted.count == Int(entry.size) else {
            throw ReadError.malformedIndex
        }
        var bytes = [UInt8](encrypted)
        var key = entry.key
        var index = 0
        while index < bytes.count {
            let keyBytes = withUnsafeBytes(of: key.littleEndian) { Array($0) }
            for offset in 0..<4 where index + offset < bytes.count {
                bytes[index + offset] ^= keyBytes[offset]
            }
            key = key &* 7 &+ 3
            index += 4
        }
        return Data(bytes)
    }

    public func data(named name: String, limit: Int = 32 * 1_048_576) throws -> Data {
        guard let entry = entry(named: name) else { throw ReadError.missingEntry(name) }
        return try data(for: entry, limit: limit)
    }

    static func normalize(_ name: String) -> String {
        name.replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
    }

    private static func indexVersion1(_ handle: FileHandle) throws -> [Entry] {
        var key: UInt32 = 0xDEAD_CAFE
        var result: [Entry] = []
        while let encryptedLength = readUInt32(handle) {
            let nameLength = encryptedLength ^ key
            key = key &* 7 &+ 3
            guard nameLength > 0, nameLength <= UInt32(maximumNameLength),
                  let encryptedName = try? handle.read(upToCount: Int(nameLength)),
                  encryptedName.count == Int(nameLength) else {
                throw ReadError.malformedIndex
            }
            var name = [UInt8]()
            name.reserveCapacity(encryptedName.count)
            for byte in encryptedName {
                name.append(byte ^ UInt8(truncatingIfNeeded: key))
                key = key &* 7 &+ 3
            }
            guard let encryptedSize = readUInt32(handle) else { throw ReadError.malformedIndex }
            let size = encryptedSize ^ key
            key = key &* 7 &+ 3
            let offset = (try? handle.offset()) ?? 0
            result.append(Entry(name: decodeName(name), offset: offset, size: size, key: key))
            guard result.count <= maximumEntries else { throw ReadError.malformedIndex }
            let (next, overflow) = offset.addingReportingOverflow(UInt64(size))
            guard !overflow, (try? handle.seek(toOffset: next)) != nil else {
                throw ReadError.malformedIndex
            }
        }
        return result
    }

    private static func indexVersion3(_ handle: FileHandle) throws -> [Entry] {
        guard let seed = readUInt32(handle) else { throw ReadError.malformedIndex }
        let key = seed &* 9 &+ 3
        let fileLength = (try? handle.seekToEnd()) ?? 0
        guard (try? handle.seek(toOffset: 12)) != nil else { throw ReadError.malformedIndex }
        var result: [Entry] = []
        while true {
            guard let rawOffset = readUInt32(handle) else { throw ReadError.malformedIndex }
            let offset = rawOffset ^ key
            if offset == 0 { break }
            guard let rawSize = readUInt32(handle), let rawMagic = readUInt32(handle),
                  let rawLength = readUInt32(handle) else {
                throw ReadError.malformedIndex
            }
            let size = rawSize ^ key
            let magic = rawMagic ^ key
            let nameLength = rawLength ^ key
            guard nameLength > 0, nameLength <= UInt32(maximumNameLength),
                  let encryptedName = try? handle.read(upToCount: Int(nameLength)),
                  encryptedName.count == Int(nameLength) else {
                throw ReadError.malformedIndex
            }
            let keyBytes = withUnsafeBytes(of: key.littleEndian) { Array($0) }
            let name = encryptedName.enumerated().map { $0.element ^ keyBytes[$0.offset % 4] }
            guard UInt64(offset) + UInt64(size) <= fileLength else { throw ReadError.malformedIndex }
            result.append(Entry(name: decodeName(name), offset: UInt64(offset), size: size, key: magic))
            guard result.count <= maximumEntries else { throw ReadError.malformedIndex }
        }
        return result
    }

    private static func decodeName(_ bytes: [UInt8]) -> String {
        let text = String(bytes: bytes, encoding: .utf8)
            ?? String(bytes: bytes, encoding: .windowsCP1252)
            ?? String(decoding: bytes, as: UTF8.self)
        return text.replacingOccurrences(of: "\\", with: "/")
    }

    private static func readUInt32(_ handle: FileHandle) -> UInt32? {
        guard let data = try? handle.read(upToCount: 4), data.count == 4 else { return nil }
        return data.enumerated().reduce(UInt32(0)) { $0 | (UInt32($1.element) << UInt32($1.offset * 8)) }
    }
}
