import Foundation
import zlib

/// Builds small .zip, .rar (4 and 5) archives in memory, healthy or broken on
/// purpose. Contents are stored without compression, except the RAR 5 ones that
/// ask for it.
struct ArchiveFixture {
    enum Kind: CaseIterable {
        case zip, rar4, rar5

        var fileExtension: String { self == .zip ? "zip" : "rar" }
    }

    struct Item {
        var name: String
        var content: [UInt8] = []
        var isDirectory = false
        var isLink = false
        var isEncrypted = false
        /// RAR 5: this entry repeats the content of another one.
        var copyOf: String?
        /// The name in an old code page, without any Unicode mark.
        var legacyName: [UInt8]?
        /// ZIP: what the Unicode name kept beside the old one belongs to. WinRAR
        /// adds it when the old code page lacks a letter.
        var unicodeNameOwner: [UInt8]?
        var declaredSize: UInt64?
        var corruptCRC = false
        /// RAR 5: packed as WinRAR leaves some sounds, with a last block that
        /// adds nothing to the file.
        var isCompressed = false
    }

    var items: [Item] = []
    var isVolume = false
    var isSolid = false
    var hasEncryptedNames = false

    static func game(in folder: String = "Aventura/", title: String = "Aventura ñandú") -> ArchiveFixture {
        var fixture = ArchiveFixture()
        fixture.add(folder + "Game.ini", "[Game]\r\nLibrary=RGSS104E.dll\r\nTitle=\(title)\r\n")
        fixture.add(folder + "Data/Scripts.rxdata", String(repeating: "RGSS ", count: 4_000))
        fixture.add(folder + "Audio/Canción ÁÉÍ.ogg", "canción")
        fixture.items.append(Item(name: folder + "Graphics", isDirectory: true))
        fixture.add(folder + "vacio.txt", "")
        return fixture
    }

    mutating func add(_ name: String, _ text: String) {
        items.append(Item(name: name, content: Array(text.utf8)))
    }

    func data(_ kind: Kind) -> Data {
        switch kind {
        case .zip: Data(zip())
        case .rar4: Data(rar4())
        case .rar5: Data(rar5())
        }
    }

    // MARK: - ZIP

    private func zip() -> [UInt8] {
        var archive: [UInt8] = []
        var directory: [UInt8] = []
        for item in items {
            let name = item.legacyName ?? Array((item.name + (item.isDirectory ? "/" : "")).utf8)
            let crc = Self.crc(item.content) ^ (item.corruptCRC ? 0xDEAD_BEEF : 0)
            let flags: UInt16 = (item.legacyName == nil ? 0x0800 : 0) | (item.isEncrypted ? 1 : 0)
            let size = UInt32(clamping: item.declaredSize ?? UInt64(item.content.count))
            let mode: UInt32 = item.isLink ? 0o120777 : item.isDirectory ? 0o040755 : 0o100644
            let offset = UInt32(archive.count)
            let extra = item.unicodeNameOwner.map { owner in
                le16(0x000A) + le16(4) + le32(0) + le16(0x7075) + le16(UInt16(5 + item.name.utf8.count))
                    + [1] + le32(Self.crc(owner)) + Array(item.name.utf8)
            } ?? []
            archive += le32(0x0403_4B50) + le16(20) + le16(flags) + le16(0) + le32(0)
            archive += le32(crc) + le32(UInt32(item.content.count)) + le32(size)
            archive += le16(UInt16(name.count)) + le16(0) + name + item.content
            directory += le32(0x0201_4B50) + le16(0x0314) + le16(20) + le16(flags) + le16(0)
            directory += le32(0) + le32(crc) + le32(UInt32(item.content.count)) + le32(size)
            directory += le16(UInt16(name.count)) + le16(UInt16(extra.count)) + le16(0) + le16(0) + le16(0)
            directory += le32(mode << 16) + le32(offset) + name + extra
        }
        let offset = UInt32(archive.count)
        archive += directory
        archive += le32(0x0605_4B50) + le16(isVolume ? 2 : 0) + le16(0) + le16(UInt16(items.count))
        archive += le16(UInt16(items.count)) + le32(UInt32(directory.count)) + le32(offset) + le16(0)
        return archive
    }

    // MARK: - RAR 4

    private func rar4() -> [UInt8] {
        func block(_ type: UInt8, _ flags: UInt16, _ body: [UInt8]) -> [UInt8] {
            let header = [type] + le16(flags) + le16(UInt16(7 + body.count)) + body
            return le16(UInt16(truncatingIfNeeded: Self.crc(header))) + header
        }
        var archive: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]
        let main: UInt16 = (isVolume ? 1 : 0) | (isSolid ? 8 : 0) | (hasEncryptedNames ? 0x80 : 0)
        archive += block(0x73, main, [UInt8](repeating: 0, count: 6))
        for item in items {
            var flags: UInt16 = 0x8000 | (item.isEncrypted ? 4 : 0) | (item.isDirectory ? 0xE0 : 0)
            var name = item.legacyName ?? Array(item.name.replacingOccurrences(of: "/", with: "\\").utf8)
            if item.legacyName == nil, name.contains(where: { $0 >= 0x80 }) {
                flags |= 0x0200
                name = Self.rar4UnicodeName(item.name.replacingOccurrences(of: "/", with: "\\"))
            }
            let size = item.declaredSize ?? UInt64(item.content.count)
            var body = le32(UInt32(item.content.count)) + le32(UInt32(truncatingIfNeeded: size))
            body += [item.isLink ? 3 : 2]
            body += le32(Self.crc(item.content) ^ (item.corruptCRC ? 0xDEAD_BEEF : 0))
            body += le32(0x4A21_5C00) + [20, 0x30] + le16(UInt16(name.count))
            body += le32(item.isLink ? 0o120777 : item.isDirectory ? 0x10 : 0x20)
            if size > UInt64(UInt32.max) {
                flags |= 0x0100
                body += le32(0) + le32(UInt32(size >> 32))
            }
            archive += block(0x74, flags, body + name) + item.content
        }
        return archive + block(0x7B, isVolume ? 1 : 0, [])
    }

    /// The name twice: in plain bytes and as the differences from them, using
    /// each kind of instruction the format has.
    static func rar4UnicodeName(_ name: String) -> [UInt8] {
        let units = Array(name.utf16)
        let plain = units.map { $0 < 0x80 ? UInt8($0) : UInt8(ascii: "_") }
        let high = UInt8((units.first { $0 >= 0x100 } ?? 0) >> 8)
        var steps: [(code: UInt8, bytes: [UInt8])] = []
        var index = 0
        while index < units.count {
            var run = 0
            while index + run < units.count, units[index + run] < 0x80, run < 129 { run += 1 }
            if run >= 2 {
                steps.append((3, [UInt8(run - 2)]))
                index += run
                continue
            }
            let unit = units[index]
            if unit < 0x100 {
                steps.append((0, [UInt8(unit)]))
            } else if UInt8(unit >> 8) == high {
                steps.append((1, [UInt8(unit & 0xFF)]))
            } else {
                steps.append((2, [UInt8(unit & 0xFF), UInt8(unit >> 8)]))
            }
            index += 1
        }
        var packed: [UInt8] = [high]
        for start in stride(from: 0, to: steps.count, by: 4) {
            let group = steps[start..<min(start + 4, steps.count)]
            packed.append(group.enumerated().reduce(UInt8(0)) { $0 | $1.element.code << UInt8(6 - 2 * $1.offset) })
            packed += group.flatMap(\.bytes)
        }
        return plain + [0] + packed
    }

    // MARK: - RAR 5

    private func rar5() -> [UInt8] {
        func block(_ type: UInt64, extra: [UInt8] = [], data: [UInt8]? = nil, _ body: [UInt8]) -> [UInt8] {
            var header = vint(type) + vint((extra.isEmpty ? 0 : 1) | (data == nil ? 0 : 2))
            if !extra.isEmpty { header += vint(UInt64(extra.count)) }
            if let data { header += vint(UInt64(data.count)) }
            header += body + extra
            let sized = vint(UInt64(header.count)) + header
            return le32(Self.crc(sized)) + sized + (data ?? [])
        }
        var archive: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]
        if hasEncryptedNames {
            return archive + block(4, vint(0) + vint(0) + [15] + [UInt8](repeating: 7, count: 16))
                + [UInt8](repeating: 0x5A, count: 64)
        }
        archive += block(1, vint((isVolume ? 1 : 0) | (isSolid ? 4 : 0)))
        for item in items {
            let isPlain = !item.isDirectory && !item.isLink && item.copyOf == nil
            var body = vint((item.isDirectory ? 1 : 0) | (isPlain ? 4 : 0))
            body += vint(item.declaredSize ?? UInt64(item.content.count)) + vint(item.isDirectory ? 0x10 : 0x20)
            if isPlain { body += le32(Self.crc(item.content) ^ (item.corruptCRC ? 0xDEAD_BEEF : 0)) }
            body += vint(item.isCompressed ? 3 << 7 : 0) + vint(0)
            body += vint(UInt64(item.name.utf8.count)) + Array(item.name.utf8)
            var extra: [UInt8] = []
            if item.isEncrypted {
                let record = vint(1) + vint(0) + vint(0) + [15] + [UInt8](repeating: 9, count: 32)
                extra += vint(UInt64(record.count)) + record
            }
            if let target = item.copyOf ?? (item.isLink ? "/etc/passwd" : nil) {
                let record = vint(5) + vint(item.isLink ? 1 : 5) + vint(0)
                    + vint(UInt64(target.utf8.count)) + Array(target.utf8)
                extra += vint(UInt64(record.count)) + record
            }
            let content = item.isCompressed ? Self.rar5Packed(item.content) : item.content
            archive += block(2, extra: extra, data: isPlain ? content : [], body)
        }
        return archive + block(5, vint(isVolume ? 1 : 0))
    }

    /// A block with every byte as an eight-bit code, and an empty last one.
    private static func rar5Packed(_ content: [UInt8]) -> [UInt8] {
        func block(_ content: [UInt8], isLast: Bool) -> [UInt8] {
            var bits: [Bool] = []
            func put(_ value: Int, _ count: Int) {
                for shift in (0..<count).reversed() { bits.append(value >> shift & 1 == 1) }
            }
            // The lengths of the codes that describe the table: "8 bits",
            // "repeat the previous one" and "repeat zero".
            for symbol in 0..<20 { put([8: 1, 17: 2, 19: 2][symbol] ?? 0, 4) }
            put(0, 1)
            for count in [138, 117] { put(0b10, 2); put(count - 11, 7) }
            for count in [138, 36] { put(0b11, 2); put(count - 11, 7) }
            for byte in content { put(Int(byte), 8) }
            let lastBits = (bits.count - 1) % 8
            while bits.count % 8 != 0 { bits.append(false) }
            let bytes = stride(from: 0, to: bits.count, by: 8).map { start in
                bits[start..<(start + 8)].reduce(UInt8(0)) { $0 << 1 | ($1 ? 1 : 0) }
            }
            let flags = UInt8(0x80 | (isLast ? 0x40 : 0) | 2 << 3 | lastBits)
            let size = [UInt8(bytes.count & 0xFF), UInt8(bytes.count >> 8 & 0xFF), UInt8(bytes.count >> 16)]
            return [flags, size.reduce(0x5A ^ flags, ^)] + size + bytes
        }
        return block(content, isLast: false) + block([], isLast: true)
    }

    // MARK: - Bytes

    static func crc(_ bytes: [UInt8]) -> UInt32 {
        bytes.withUnsafeBufferPointer { UInt32(zlib.crc32(0, $0.baseAddress, uInt($0.count))) }
    }

    private func vint(_ value: UInt64) -> [UInt8] {
        var rest = value
        var bytes: [UInt8] = []
        repeat {
            let low = UInt8(rest & 0x7F)
            rest >>= 7
            bytes.append(rest == 0 ? low : low | 0x80)
        } while rest != 0
        return bytes
    }

    private func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
    private func le32(_ value: UInt32) -> [UInt8] {
        le16(UInt16(truncatingIfNeeded: value)) + le16(UInt16(value >> 16))
    }
}
