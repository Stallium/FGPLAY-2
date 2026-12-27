import Foundation
import zlib

/// Reads the list of files of a .rar (versions 4 and 5) from its headers,
/// without unpacking anything. Unpacking is left to the archive library; this
/// list is what lets FGplay show the game, check the free space and refuse
/// split, protected or damaged archives before writing a single byte.
struct RARArchiveDirectory {
    var items: [GameArchiveItem] = []
    /// Files share one compression stream, so reading one means unpacking all
    /// the ones before it.
    var isSolid = false
    /// Version 4 archives compressed as one stream use a decoder of their own.
    var isLegacyFormat = false

    private static let maximumHeaderSize = 2 * 1024 * 1024

    static func read(_ handle: FileHandle) throws -> RARArchiveDirectory {
        let input = ArchiveBytes(handle)
        let signature = try input.bytes(at: 0, count: 8)
        if signature.starts(with: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]) {
            return try readVersion5(input)
        }
        guard signature.starts(with: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]) else {
            throw GameArchiveError.notAnArchive
        }
        return try readVersion4(input)
    }

    // MARK: - Version 4

    private static func readVersion4(_ input: ArchiveBytes) throws -> RARArchiveDirectory {
        struct RawName {
            let bytes: [UInt8]
            let unicode: String?
        }
        var directory = RARArchiveDirectory()
        directory.isLegacyFormat = true
        var names: [RawName] = []
        var offset: UInt64 = 7
        var hasMainHeader = false
        reading: while offset + 7 <= input.size {
            let base = try input.bytes(at: offset, count: 7)
            let type = base[2]
            let flags = ZIPArchiveExtractor.le16(base, 3)
            let headerSize = Int(ZIPArchiveExtractor.le16(base, 5))
            guard headerSize >= 7, (0x72...0x7B).contains(type) else { throw damagedHeader }
            let header = try input.bytes(at: offset, count: headerSize)
            // The old comment and signature blocks sum only part of themselves.
            if type == 0x73 || type == 0x74 || type == 0x7A {
                let sum = header[2...].withUnsafeBufferPointer {
                    UInt16(truncatingIfNeeded: zlib.crc32(0, $0.baseAddress, uInt($0.count)))
                }
                guard sum == ZIPArchiveExtractor.le16(header, 0) else { throw damagedHeader }
            }
            var dataSize: UInt64 = 0
            if flags & 0x8000 != 0 || type == 0x74 || type == 0x7A {
                guard headerSize >= 11 else { throw damagedHeader }
                dataSize = UInt64(ZIPArchiveExtractor.le32(header, 7))
            }
            switch type {
            case 0x73:
                hasMainHeader = true
                if flags & 0x0080 != 0 { throw GameArchiveError.encrypted }
                if flags & 0x0001 != 0 { throw GameArchiveError.multiPart }
                directory.isSolid = flags & 0x0008 != 0
            case 0x74:
                guard hasMainHeader, headerSize >= 32 else { throw damagedHeader }
                if flags & 0x0003 != 0 { throw GameArchiveError.multiPart }
                var size = UInt64(ZIPArchiveExtractor.le32(header, 11))
                let host = header[15]
                let crc = ZIPArchiveExtractor.le32(header, 16)
                let nameSize = Int(ZIPArchiveExtractor.le16(header, 26))
                let attributes = ZIPArchiveExtractor.le32(header, 28)
                var nameStart = 32
                if flags & 0x0100 != 0 {
                    guard headerSize >= 40 else { throw damagedHeader }
                    dataSize |= UInt64(ZIPArchiveExtractor.le32(header, 32)) << 32
                    size |= UInt64(ZIPArchiveExtractor.le32(header, 36)) << 32
                    nameStart = 40
                }
                guard nameSize > 0, nameStart + nameSize <= headerSize else { throw damagedHeader }
                let field = Array(header[nameStart..<(nameStart + nameSize)])
                let isDirectory = flags & 0x00E0 == 0x00E0
                let isLink = host == 3 && attributes & 0o170000 == 0o120000
                names.append(decodeVersion4Name(field, hasUnicode: flags & 0x0200 != 0).map {
                    RawName(bytes: [], unicode: $0)
                } ?? RawName(bytes: field, unicode: nil))
                directory.items.append(GameArchiveItem(
                    name: "",
                    kind: isDirectory ? .directory : isLink ? .link : .file,
                    size: size,
                    crc32: isDirectory || isLink ? nil : crc,
                    isEncrypted: flags & 0x0004 != 0
                ))
                try checkCount(directory.items.count)
            case 0x7B:
                if flags & 0x0001 != 0 { throw GameArchiveError.multiPart }
                break reading
            default:
                break
            }
            offset = try next(offset, headerSize: UInt64(headerSize), dataSize: dataSize, in: input)
        }
        guard hasMainHeader else { throw damagedHeader }
        // Names without Unicode follow the code page of the computer that made
        // the archive: one for all of them, as in a ZIP.
        let encoding = ZIPArchiveExtractor.legacyNameEncoding(
            names.filter { $0.unicode == nil }.map(\.bytes)
        )
        for index in directory.items.indices {
            directory.items[index].name = names[index].unicode
                ?? ZIPArchiveExtractor.decodeName(names[index].bytes, isUTF8: false, legacy: encoding)
        }
        return directory
    }

    /// The Unicode name of a version 4 entry, nil when it only has plain bytes.
    /// The field holds the plain name, a zero and a packed form that stores
    /// only what differs from it, two bits of instructions per step.
    static func decodeVersion4Name(_ field: [UInt8], hasUnicode: Bool) -> String? {
        guard hasUnicode else { return nil }
        guard let zero = field.firstIndex(of: 0) else {
            return String(bytes: field, encoding: .utf8)
        }
        let plain = Array(field[..<zero])
        let packed = Array(field[(zero + 1)...])
        guard let highByte = packed.first else { return nil }
        var units: [UInt16] = []
        var cursor = 1
        var instructions: UInt8 = 0
        var remainingBits = 0
        func take() -> UInt8? {
            guard cursor < packed.count else { return nil }
            defer { cursor += 1 }
            return packed[cursor]
        }
        while cursor < packed.count, units.count < 4_096 {
            if remainingBits == 0 {
                guard let byte = take() else { break }
                instructions = byte
                remainingBits = 8
            }
            remainingBits -= 2
            switch (instructions >> UInt8(remainingBits)) & 3 {
            case 0:
                guard let low = take() else { return finish(units) }
                units.append(UInt16(low))
            case 1:
                guard let low = take() else { return finish(units) }
                units.append(UInt16(highByte) << 8 | UInt16(low))
            case 2:
                guard let low = take(), let high = take() else { return finish(units) }
                units.append(UInt16(high) << 8 | UInt16(low))
            default:
                guard let lengthByte = take() else { return finish(units) }
                var correction: UInt8 = 0
                var high: UInt8 = 0
                if lengthByte & 0x80 != 0 {
                    guard let value = take() else { return finish(units) }
                    correction = value
                    high = highByte
                }
                for _ in 0..<(Int(lengthByte & 0x7F) + 2) where units.count < plain.count {
                    units.append(UInt16(high) << 8 | UInt16(plain[units.count] &+ correction))
                }
            }
        }
        return finish(units)

        func finish(_ units: [UInt16]) -> String? {
            units.isEmpty ? nil : String(decoding: units, as: UTF16.self)
        }
    }

    // MARK: - Version 5

    private static func readVersion5(_ input: ArchiveBytes) throws -> RARArchiveDirectory {
        var directory = RARArchiveDirectory()
        var offset: UInt64 = 8
        var hasMainHeader = false
        reading: while offset + 7 <= input.size {
            // CRC, then the header's own length as a variable-size number.
            let probe = try input.bytes(at: offset, count: Int(min(UInt64(8), input.size - offset)))
            var sizeReader = VariableIntReader(probe, from: 4)
            guard let size = sizeReader.next(), size > 0, size <= maximumHeaderSize else { throw damagedHeader }
            let headerSize = sizeReader.cursor + Int(size)
            let header = try input.bytes(at: offset, count: headerSize)
            let sum = header[4...].withUnsafeBufferPointer {
                UInt32(zlib.crc32(0, $0.baseAddress, uInt($0.count)))
            }
            guard sum == ZIPArchiveExtractor.le32(header, 0) else { throw damagedHeader }

            var reader = VariableIntReader(header, from: sizeReader.cursor)
            guard let type = reader.next(), let flags = reader.next() else { throw damagedHeader }
            var extraSize: UInt64 = 0
            var dataSize: UInt64 = 0
            if flags & 0x1 != 0 {
                guard let value = reader.next(), value <= size else { throw damagedHeader }
                extraSize = value
            }
            if flags & 0x2 != 0 {
                guard let value = reader.next() else { throw damagedHeader }
                dataSize = value
            }
            switch type {
            case 1:
                guard let archiveFlags = reader.next() else { throw damagedHeader }
                hasMainHeader = true
                if archiveFlags & 0x1 != 0 { throw GameArchiveError.multiPart }
                directory.isSolid = archiveFlags & 0x4 != 0
            case 2:
                guard hasMainHeader else { throw damagedHeader }
                if flags & 0x18 != 0 { throw GameArchiveError.multiPart }
                let extraStart = headerSize - Int(extraSize)
                guard let item = version5Item(&reader, header: header, extraStart: extraStart) else {
                    throw damagedHeader
                }
                directory.items.append(item)
                try checkCount(directory.items.count)
            case 4:
                // Everything after this header is encrypted, names included.
                throw GameArchiveError.encrypted
            case 5:
                if let endFlags = reader.next(), endFlags & 0x1 != 0 { throw GameArchiveError.multiPart }
                break reading
            default:
                break
            }
            offset = try next(offset, headerSize: UInt64(headerSize), dataSize: dataSize, in: input)
        }
        guard hasMainHeader else { throw damagedHeader }
        return directory
    }

    private static func version5Item(
        _ reader: inout VariableIntReader, header: [UInt8], extraStart: Int
    ) -> GameArchiveItem? {
        guard let fileFlags = reader.next(), let size = reader.next(), reader.next() != nil else { return nil }
        if fileFlags & 0x2 != 0 { guard reader.skip(4) else { return nil } }
        var crc: UInt32?
        if fileFlags & 0x4 != 0 {
            guard reader.cursor + 4 <= header.count else { return nil }
            crc = ZIPArchiveExtractor.le32(header, reader.cursor)
            guard reader.skip(4) else { return nil }
        }
        guard reader.next() != nil, reader.next() != nil,
              let nameLength = reader.next(), nameLength > 0,
              nameLength <= UInt64(header.count), extraStart >= 0,
              reader.cursor + Int(nameLength) <= extraStart else { return nil }
        let name = String(decoding: header[reader.cursor..<(reader.cursor + Int(nameLength))], as: UTF8.self)

        var kind: GameArchiveItem.Kind = fileFlags & 0x1 != 0 ? .directory : .file
        var isEncrypted = false
        var extra = VariableIntReader(header, from: extraStart)
        while extra.cursor < header.count {
            guard let recordSize = extra.next(), recordSize > 0,
                  recordSize <= UInt64(header.count - extra.cursor) else { return nil }
            let recordEnd = extra.cursor + Int(recordSize)
            guard let recordType = extra.next() else { return nil }
            if recordType == 1 {
                isEncrypted = true
            } else if recordType == 5 {
                guard let redirection = extra.next(), extra.next() != nil,
                      let targetLength = extra.next(),
                      targetLength <= UInt64(recordEnd - min(extra.cursor, recordEnd)) else { return nil }
                let target = String(
                    decoding: header[extra.cursor..<(extra.cursor + Int(targetLength))], as: UTF8.self
                )
                // 4: hard link, 5: the same content as an earlier file. Both
                // stand for real files; the rest are symbolic links.
                kind = redirection == 4 || redirection == 5 ? .copy(of: target) : .link
            }
            extra.cursor = recordEnd
        }
        return GameArchiveItem(
            name: name,
            kind: kind,
            size: fileFlags & 0x8 != 0 ? nil : size,
            crc32: kind == .file && !isEncrypted ? crc : nil,
            isEncrypted: isEncrypted
        )
    }

    // MARK: - Helpers

    private static let damagedHeader = GameArchiveError.corrupt("índice")

    private static func checkCount(_ count: Int) throws {
        guard count <= GameArchivePlan.maximumItemCount else {
            throw GameArchiveError.suspiciousSize(expandedBytes: .max)
        }
    }

    private static func next(
        _ offset: UInt64, headerSize: UInt64, dataSize: UInt64, in input: ArchiveBytes
    ) throws -> UInt64 {
        let (afterHeader, overflow) = offset.addingReportingOverflow(headerSize)
        let (result, dataOverflow) = afterHeader.addingReportingOverflow(dataSize)
        // Data past the end of the file: the download was cut short.
        guard !overflow, !dataOverflow, result <= input.size else {
            throw GameArchiveError.corrupt("faltan datos")
        }
        return result
    }
}

/// Numbers stored seven bits per byte, the lowest first.
private struct VariableIntReader {
    let bytes: [UInt8]
    var cursor: Int

    init(_ bytes: [UInt8], from cursor: Int) {
        self.bytes = bytes
        self.cursor = cursor
    }

    mutating func next() -> UInt64? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while cursor < bytes.count, shift < 64 {
            let byte = bytes[cursor]
            cursor += 1
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
        }
        return nil
    }

    mutating func skip(_ count: Int) -> Bool {
        guard cursor + count <= bytes.count else { return false }
        cursor += count
        return true
    }
}

/// Bounded reads at any position of an archive.
struct ArchiveBytes {
    let descriptor: Int32
    let size: UInt64

    init(_ handle: FileHandle) {
        descriptor = handle.fileDescriptor
        size = (try? handle.seekToEnd()) ?? 0
    }

    /// Exactly `count` bytes, or an error when the file ends before.
    func bytes(at offset: UInt64, count: Int) throws -> [UInt8] {
        guard count >= 0, offset <= size, UInt64(count) <= size - offset else {
            throw GameArchiveError.corrupt("faltan datos")
        }
        var result = [UInt8](repeating: 0, count: count)
        var filled = 0
        while filled < count {
            let read = result.withUnsafeMutableBytes {
                pread(descriptor, $0.baseAddress! + filled, count - filled, off_t(offset) + off_t(filled))
            }
            if read < 0, errno == EINTR { continue }
            guard read > 0 else { throw GameArchiveError.corrupt("faltan datos") }
            filled += read
        }
        return result
    }
}
