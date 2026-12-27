import Foundation
import zlib

/// Reads the .zip format: stored and deflated entries, ZIP64 and names in old
/// Windows encodings. `GameArchiveExtractor` decides what is written and where.
///
/// Entries are streamed through two fixed buffers with POSIX reads: an archive
/// is never loaded into memory and nothing is left for an autorelease pool to
/// hold, so memory stays flat with games of several gigabytes.
enum ZIPArchiveExtractor {
    struct Entry {
        let path: [String]
        let isDirectory: Bool
        let isSymbolicLink: Bool
        let method: UInt16
        let flags: UInt16
        let crc32: UInt32
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let localHeaderOffset: UInt64

        var item: GameArchiveItem {
            GameArchiveItem(
                name: path.joined(separator: "/"),
                kind: isSymbolicLink ? .link : isDirectory ? .directory : .file,
                size: uncompressedSize,
                crc32: crc32,
                isEncrypted: flags & 0x1 != 0
            )
        }
    }

    static func isZIPArchive(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let magic = try? handle.read(upToCount: 4) else { return false }
        return Array(magic) == [0x50, 0x4B, 0x03, 0x04] || Array(magic) == [0x50, 0x4B, 0x05, 0x06]
    }

    /// True once the whole archive is on disk: its central directory (at the
    /// very end of the file) is present and readable. A ZIP still being
    /// copied in by the Files app fails this check.
    static func isCompleteArchive(_ url: URL) -> Bool {
        guard isZIPArchive(url), let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? readCentralDirectory(handle)).map { !$0.isEmpty } ?? false
    }

    /// The two chunk buffers every entry is streamed through.
    struct Buffers {
        static let chunk = 256 * 1024
        var input = [UInt8](repeating: 0, count: chunk)
        var output = [UInt8](repeating: 0, count: chunk)
    }

    // MARK: - Central directory

    static func readCentralDirectory(_ handle: FileHandle) throws -> [Entry] {
        let fileSize = try handle.seekToEnd()
        guard fileSize >= 22 else { throw GameArchiveError.corrupt("falta el final") }
        let tailLength = min(fileSize, 65_557)
        try handle.seek(toOffset: fileSize - tailLength)
        let tail = [UInt8](try handle.read(upToCount: Int(tailLength)) ?? Data())
        guard let eocd = stride(from: tail.count - 22, through: 0, by: -1).first(where: {
            tail[$0] == 0x50 && tail[$0 + 1] == 0x4B && tail[$0 + 2] == 0x05 && tail[$0 + 3] == 0x06
        }) else { throw GameArchiveError.corrupt("falta el final") }
        // Written as several disks: this file is only the last piece.
        let disk = le16(tail, eocd + 4)
        if disk != 0, disk != 0xFFFF { throw GameArchiveError.multiPart }

        var entryCount = UInt64(le16(tail, eocd + 10))
        var directorySize = UInt64(le32(tail, eocd + 12))
        var directoryOffset = UInt64(le32(tail, eocd + 16))
        if entryCount == 0xFFFF || directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF {
            // ZIP64: the locator sits right before the classic record.
            let locator = eocd - 20
            guard locator >= 0, le32(tail, locator) == 0x0706_4B50 else { throw GameArchiveError.corrupt("ZIP64") }
            let recordOffset = le64(tail, locator + 8)
            guard recordOffset < fileSize else { throw GameArchiveError.corrupt("ZIP64") }
            try handle.seek(toOffset: recordOffset)
            let record = [UInt8](try handle.read(upToCount: 56) ?? Data())
            guard record.count == 56, le32(record, 0) == 0x0606_4B50 else { throw GameArchiveError.corrupt("ZIP64") }
            entryCount = le64(record, 32)
            directorySize = le64(record, 40)
            directoryOffset = le64(record, 48)
        }
        guard directoryOffset <= fileSize, directorySize <= fileSize - directoryOffset,
              directorySize < 512 * 1024 * 1024 else {
            throw GameArchiveError.corrupt("directorio central")
        }
        try handle.seek(toOffset: directoryOffset)
        let directory = [UInt8](try handle.read(upToCount: Int(directorySize)) ?? Data())
        guard directory.count == Int(directorySize) else { throw GameArchiveError.corrupt("directorio central") }

        // Names without the UTF-8 flag are decoded with one encoding chosen for
        // the whole archive. Choosing per entry split games across folders:
        // a Spanish "Axón/..." archive decoded mostly as Shift-JIS ("Ax｢n")
        // except the few names Shift-JIS could not read.
        let legacyEncoding = legacyNameEncoding(
            rawNames(in: directory, entryCount: entryCount)
        )
        var entries: [Entry] = []
        var cursor = 0
        while entries.count < entryCount, cursor + 46 <= directory.count {
            guard le32(directory, cursor) == 0x0201_4B50 else { throw GameArchiveError.corrupt("directorio central") }
            let flags = le16(directory, cursor + 8)
            let method = le16(directory, cursor + 10)
            let crc = le32(directory, cursor + 16)
            var compressed = UInt64(le32(directory, cursor + 20))
            var uncompressed = UInt64(le32(directory, cursor + 24))
            let nameLength = Int(le16(directory, cursor + 28))
            let extraLength = Int(le16(directory, cursor + 30))
            let commentLength = Int(le16(directory, cursor + 32))
            let madeBy = le16(directory, cursor + 4) >> 8
            let externalAttributes = le32(directory, cursor + 38)
            var localOffset = UInt64(le32(directory, cursor + 42))
            let nameStart = cursor + 46
            let extraStart = nameStart + nameLength
            let next = extraStart + extraLength + commentLength
            guard next <= directory.count else { throw GameArchiveError.corrupt("directorio central") }

            let rawName = Array(directory[nameStart..<extraStart])
            var unicodeName: String?
            // ZIP64 extended information replaces only the saturated fields.
            var extra = extraStart
            while extra + 4 <= extraStart + extraLength {
                let tag = le16(directory, extra)
                let size = Int(le16(directory, extra + 2))
                guard extra + 4 + size <= extraStart + extraLength else { break }
                if tag == 0x0001 {
                    var field = extra + 4
                    if uncompressed == 0xFFFF_FFFF, field + 8 <= extra + 4 + size {
                        uncompressed = le64(directory, field); field += 8
                    }
                    if compressed == 0xFFFF_FFFF, field + 8 <= extra + 4 + size {
                        compressed = le64(directory, field); field += 8
                    }
                    if localOffset == 0xFFFF_FFFF, field + 8 <= extra + 4 + size {
                        localOffset = le64(directory, field)
                    }
                } else if tag == 0x7075, size > 5, directory[extra + 4] == 1,
                          le32(directory, extra + 5) == crc32(rawName) {
                    // WinRAR keeps here the names its old code page cannot
                    // write; the sum tells whether it is still this name's.
                    unicodeName = String(bytes: directory[(extra + 9)..<(extra + 4 + size)], encoding: .utf8)
                }
                extra += 4 + size
            }

            let name = unicodeName ?? decodeName(rawName, isUTF8: flags & 0x0800 != 0, legacy: legacyEncoding)
            cursor = next
            guard let path = try safeComponents(name) else { continue }
            let unixMode = madeBy == 3 ? (externalAttributes >> 16) & 0o170000 : 0
            entries.append(Entry(
                path: path,
                isDirectory: name.hasSuffix("/") || name.hasSuffix("\\"),
                isSymbolicLink: unixMode == 0o120000,
                method: method,
                flags: flags,
                crc32: crc,
                compressedSize: compressed,
                uncompressedSize: uncompressed,
                localHeaderOffset: localOffset
            ))
        }
        return entries
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        bytes.withUnsafeBufferPointer { UInt32(zlib.crc32(0, $0.baseAddress, uInt($0.count))) }
    }

    /// Path components inside the archive, nil for entries to skip (macOS
    /// metadata), or an error for paths that could escape the destination.
    static func safeComponents(_ name: String) throws -> [String]? {
        let normalized = name.replacingOccurrences(of: "\\", with: "/")
        let hasDriveLetter = normalized.count >= 2 && normalized.first?.isLetter == true
            && normalized.dropFirst().first == ":"
        if normalized.hasPrefix("/") || hasDriveLetter { throw GameArchiveError.unsafePath(name) }
        let components = normalized.split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { $0 != "." }
        if components.contains("..") { throw GameArchiveError.unsafePath(name) }
        guard let first = components.first else { return nil }
        if first == "__MACOSX" || components.last == ".DS_Store" { return nil }
        return components
    }

    /// Western Windows OEM code page (Spanish, French, German... ZIPs made
    /// by Explorer). Same accented lowercase letters as CP437, plus the
    /// accented capitals CP437 lacks.
    static let windowsWesternOEM = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.dosLatin1.rawValue)))

    /// The raw names of the entries that carry no UTF-8 flag.
    static func rawNames(in directory: [UInt8], entryCount: UInt64) -> [[UInt8]] {
        var names: [[UInt8]] = []
        var cursor = 0
        var seen: UInt64 = 0
        while seen < entryCount, cursor + 46 <= directory.count,
              le32(directory, cursor) == 0x0201_4B50 {
            let flags = le16(directory, cursor + 8)
            let nameLength = Int(le16(directory, cursor + 28))
            let next = cursor + 46 + nameLength
                + Int(le16(directory, cursor + 30)) + Int(le16(directory, cursor + 32))
            guard next <= directory.count else { break }
            if flags & 0x0800 == 0 {
                names.append(Array(directory[(cursor + 46)..<(cursor + 46 + nameLength)]))
            }
            cursor = next
            seen += 1
        }
        return names
    }

    /// One encoding for every unflagged name of an archive: UTF-8 when they
    /// all are (macOS and Linux tools), Shift-JIS when they all decode and
    /// some can only be Japanese, otherwise the Western Windows code page.
    static func legacyNameEncoding(_ names: [[UInt8]]) -> String.Encoding {
        let nonASCII = names.filter { $0.contains(where: { $0 >= 0x80 }) }
        if nonASCII.isEmpty { return .utf8 }
        if nonASCII.allSatisfy({ String(data: Data($0), encoding: .utf8) != nil }) { return .utf8 }
        if nonASCII.allSatisfy({ String(data: Data($0), encoding: .shiftJIS) != nil }),
           nonASCII.contains(where: isJapaneseText) {
            return .shiftJIS
        }
        return windowsWesternOEM
    }

    /// Whether a name that can be read as Shift-JIS really is. An accented
    /// letter and the plain one after it are also a kanji or a katakana there
    /// ("POKÉMON" reads "POK信ON"), so one of those proves nothing: it takes a
    /// character without plain letters inside, or three in a row.
    private static func isJapaneseText(_ name: [UInt8]) -> Bool {
        var run = 0
        var index = 0
        while index < name.count {
            let isPair = (0x81...0x9F).contains(name[index]) || (0xE0...0xFC).contains(name[index])
            guard isPair, index + 1 < name.count else {
                run = 0
                index += 1
                continue
            }
            let pair = name[index...(index + 1)]
            index += 2
            switch String(data: Data(pair), encoding: .shiftJIS)?.unicodeScalars.first?.value ?? 0 {
            case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF:
                run += 1
                if run == 3 || pair.last! >= 0x80 { return true }
            default:
                run = 0
            }
        }
        return false
    }

    static func decodeName(_ bytes: [UInt8], isUTF8: Bool, legacy: String.Encoding = .utf8) -> String {
        let data = Data(bytes)
        if isUTF8 || bytes.allSatisfy({ $0 < 0x80 }), let text = String(data: data, encoding: .utf8) {
            return text
        }
        if let text = String(data: data, encoding: legacy) { return text }
        return String(data: data, encoding: windowsWesternOEM) ?? String(decoding: bytes, as: UTF8.self)
    }

    // MARK: - Entry data

    static func localDataOffset(_ handle: FileHandle, entry: Entry, name: String) throws -> UInt64 {
        guard entry.localHeaderOffset < UInt64(Int64.max) - 200_000 else { throw GameArchiveError.corrupt(name) }
        try handle.seek(toOffset: entry.localHeaderOffset)
        let header = [UInt8](try handle.read(upToCount: 30) ?? Data())
        guard header.count == 30, le32(header, 0) == 0x0403_4B50 else { throw GameArchiveError.corrupt(name) }
        return entry.localHeaderOffset + 30 + UInt64(le16(header, 26)) + UInt64(le16(header, 28))
    }

    /// Unpacks one entry and hands its bytes to `output` in order.
    static func copyEntry(
        _ entry: Entry,
        from handle: FileHandle,
        buffers: inout Buffers,
        to output: (UnsafeBufferPointer<UInt8>) throws -> Void
    ) throws {
        let name = entry.path.joined(separator: "/")
        let dataOffset = try localDataOffset(handle, entry: entry, name: name)
        let input = handle.fileDescriptor
        let chunk = Buffers.chunk
        var remaining = entry.compressedSize
        guard let start = off_t(exactly: dataOffset) else { throw GameArchiveError.corrupt(name) }
        var readOffset = start

        /// Reads exactly `count` bytes of the archive into the input buffer.
        func readChunk(_ count: Int, into buffer: UnsafeMutableBufferPointer<UInt8>) throws {
            var filled = 0
            while filled < count {
                let result = pread(input, buffer.baseAddress! + filled, count - filled, readOffset)
                if result < 0 {
                    if errno == EINTR { continue }
                    throw GameArchiveError.corrupt(name)
                }
                guard result > 0 else { throw GameArchiveError.corrupt(name) }
                filled += result
                readOffset += off_t(result)
            }
        }

        switch entry.method {
        case 0:
            try buffers.input.withUnsafeMutableBufferPointer { inBuffer in
                while remaining > 0 {
                    try Task.checkCancellation()
                    let count = Int(min(UInt64(chunk), remaining))
                    try readChunk(count, into: inBuffer)
                    remaining -= UInt64(count)
                    try output(UnsafeBufferPointer(rebasing: inBuffer[0..<count]))
                }
            }
        case 8:
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw GameArchiveError.corrupt(name)
            }
            defer { inflateEnd(&stream) }
            var finished = false
            try buffers.input.withUnsafeMutableBufferPointer { inBuffer in
                try buffers.output.withUnsafeMutableBufferPointer { outBuffer in
                    while !finished {
                        try Task.checkCancellation()
                        let count = Int(min(UInt64(chunk), remaining))
                        try readChunk(count, into: inBuffer)
                        remaining -= UInt64(count)
                        stream.next_in = inBuffer.baseAddress
                        stream.avail_in = uInt(count)
                        repeat {
                            stream.next_out = outBuffer.baseAddress
                            stream.avail_out = uInt(chunk)
                            let status = zlib.inflate(&stream, Z_NO_FLUSH)
                            let producedNow = chunk - Int(stream.avail_out)
                            try output(UnsafeBufferPointer(rebasing: outBuffer[0..<producedNow]))
                            if status == Z_STREAM_END { finished = true; break }
                            guard status == Z_OK || (status == Z_BUF_ERROR && stream.avail_in == 0) else {
                                throw GameArchiveError.corrupt(name)
                            }
                        } while stream.avail_out == 0 || stream.avail_in > 0
                        if !finished && remaining == 0 { throw GameArchiveError.corrupt(name) }
                    }
                }
            }
        default:
            throw GameArchiveError.unsupportedCompression(name)
        }
    }

    // MARK: - Little-endian helpers

    static func le16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    static func le32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(le16(bytes, offset)) | UInt32(le16(bytes, offset + 2)) << 16
    }

    static func le64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        UInt64(le32(bytes, offset)) | UInt64(le32(bytes, offset + 4)) << 32
    }
}
