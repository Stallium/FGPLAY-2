import Foundation
import zlib

/// One section of a game's `Scripts.rxdata` / `.rvdata` / `.rvdata2`.
public struct RGSSScriptSection: Hashable, Sendable {
    public let name: String
    public let source: String
    public let byteCount: Int

    public init(name: String, source: String, byteCount: Int) {
        self.name = name
        self.source = source
        self.byteCount = byteCount
    }
}

public struct RGSSScriptArchive: Sendable {
    public let sections: [RGSSScriptSection]
    /// Strings carried Ruby encoding instance variables: the file was written
    /// by Ruby 1.9 or later (Essentials v19+ editors, RPG Maker VX Ace).
    public let usesEncodingIVars: Bool
    /// Some sections could not be inflated or the limits were reached.
    public let truncated: Bool

    public var totalSourceBytes: Int { sections.reduce(0) { $0 + $1.byteCount } }
}

/// Bounded reader for the Ruby Marshal array RPG Maker stores scripts in:
/// `[[id, name, zlib(source)], …]`. It understands only the value types that
/// archive uses and fails closed on anything else.
public enum RGSSScriptArchiveReader {
    public enum ReadError: Error, Equatable, Sendable {
        case notMarshal
        case unsupported(UInt8)
        case truncated
        case tooLarge
    }

    public struct Limits: Sendable {
        public var maximumArchiveBytes = 24 * 1_048_576
        public var maximumSections = 4_000
        public var maximumSectionSourceBytes = 4 * 1_048_576
        public var maximumTotalSourceBytes = 32 * 1_048_576
        public init() {}
    }

    public static func read(contentsOf url: URL, limits: Limits = .init()) throws -> RGSSScriptArchive {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        if let size = attributes?[.size] as? NSNumber, size.intValue > limits.maximumArchiveBytes {
            throw ReadError.tooLarge
        }
        return try read(data: try Data(contentsOf: url), limits: limits)
    }

    public static func read(data: Data, limits: Limits = .init()) throws -> RGSSScriptArchive {
        guard data.count <= limits.maximumArchiveBytes else { throw ReadError.tooLarge }
        var parser = MarshalParser(bytes: [UInt8](data))
        guard parser.bytes.count >= 2, parser.bytes[0] == 4, parser.bytes[1] == 8 else {
            throw ReadError.notMarshal
        }
        parser.position = 2
        let root = try parser.value(depth: 0)
        guard case .array(let rows) = root else { throw ReadError.notMarshal }

        var sections: [RGSSScriptSection] = []
        var total = 0
        var truncated = false
        for row in rows.prefix(limits.maximumSections) {
            guard case .array(let fields) = row, fields.count >= 3,
                  case .bytes(let nameBytes) = fields[1],
                  case .bytes(let compressed) = fields[2] else { continue }
            let name = decodeText(nameBytes)
            guard let source = inflate(compressed, limit: limits.maximumSectionSourceBytes) else {
                truncated = true
                continue
            }
            guard total + source.count <= limits.maximumTotalSourceBytes else {
                truncated = true
                break
            }
            total += source.count
            sections.append(RGSSScriptSection(name: name, source: decodeText(source), byteCount: source.count))
        }
        if rows.count > limits.maximumSections { truncated = true }
        return RGSSScriptArchive(sections: sections, usesEncodingIVars: parser.sawEncodingIVar,
                                 truncated: truncated)
    }

    /// Reads Essentials v20+ `Data/PluginScripts.rxdata`:
    /// `[[plugin name, meta hash, [[path, zlib(source)], …]], …]`.
    public static func readPluginScripts(contentsOf url: URL, limits: Limits = .init()) throws -> [RGSSScriptSection] {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        if let size = attributes?[.size] as? NSNumber, size.intValue > limits.maximumArchiveBytes {
            throw ReadError.tooLarge
        }
        var parser = MarshalParser(bytes: [UInt8](try Data(contentsOf: url)))
        guard parser.bytes.count >= 2, parser.bytes[0] == 4, parser.bytes[1] == 8 else {
            throw ReadError.notMarshal
        }
        parser.position = 2
        let root = try parser.value(depth: 0)
        var sections: [RGSSScriptSection] = []
        var total = 0
        func walk(_ value: MarshalValue, plugin: String) {
            guard case .array(let items) = value, sections.count < limits.maximumSections else { return }
            if items.count == 2, case .bytes(let pathBytes) = items[0], case .bytes(let code) = items[1],
               let source = inflate(code, limit: limits.maximumSectionSourceBytes),
               total + source.count <= limits.maximumTotalSourceBytes {
                total += source.count
                sections.append(RGSSScriptSection(name: plugin + "/" + decodeText(pathBytes),
                                                  source: decodeText(source), byteCount: source.count))
                return
            }
            var name = plugin
            if case .bytes(let first)? = items.first { name = decodeText(first) }
            for item in items { walk(item, plugin: name) }
        }
        walk(root, plugin: "Plugins")
        return sections
    }

    static func decodeText(_ bytes: [UInt8]) -> String {
        String(bytes: bytes, encoding: .utf8)
            ?? String(bytes: bytes, encoding: .windowsCP1252)
            ?? String(decoding: bytes, as: UTF8.self)
    }

    /// Inflates a zlib stream (RGSS uses Zlib::Deflate with the zlib header).
    static func inflate(_ input: [UInt8], limit: Int) -> [UInt8]? {
        guard !input.isEmpty else { return [] }
        var stream = z_stream()
        guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            return nil
        }
        defer { inflateEnd(&stream) }
        var output = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        var source = input
        var status: Int32 = Z_OK
        source.withUnsafeMutableBufferPointer { inputBuffer in
            stream.next_in = inputBuffer.baseAddress
            stream.avail_in = uInt(inputBuffer.count)
            repeat {
                chunk.withUnsafeMutableBufferPointer { chunkBuffer in
                    stream.next_out = chunkBuffer.baseAddress
                    stream.avail_out = uInt(chunkBuffer.count)
                    status = zlib.inflate(&stream, Z_NO_FLUSH)
                    let produced = chunkBuffer.count - Int(stream.avail_out)
                    output.append(contentsOf: chunkBuffer.prefix(produced))
                }
            } while status == Z_OK && output.count <= limit
        }
        guard status == Z_STREAM_END, output.count <= limit else { return nil }
        return output
    }
}

private indirect enum MarshalValue {
    case nilValue
    case bool(Bool)
    case integer(Int)
    case bytes([UInt8])
    case symbol(String)
    case array([MarshalValue])
    case other
}

private struct MarshalParser {
    let bytes: [UInt8]
    var position = 0
    var symbols: [String] = []
    var sawEncodingIVar = false
    private var objectCount = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func byte() throws -> UInt8 {
        guard position < bytes.count else { throw RGSSScriptArchiveReader.ReadError.truncated }
        defer { position += 1 }
        return bytes[position]
    }

    mutating func integer() throws -> Int {
        let first = Int8(bitPattern: try byte())
        if first == 0 { return 0 }
        if first > 0 && first < 5 {
            var value = 0
            for index in 0..<Int(first) { value |= Int(try byte()) << (8 * index) }
            return value
        }
        if first < 0 && first > -5 {
            var value = -1
            for index in 0..<Int(-first) {
                value &= ~(0xFF << (8 * index))
                value |= Int(try byte()) << (8 * index)
            }
            return value
        }
        return first > 0 ? Int(first) - 5 : Int(first) + 5
    }

    mutating func rawBytes() throws -> [UInt8] {
        let length = try integer()
        guard length >= 0, position + length <= bytes.count else {
            throw RGSSScriptArchiveReader.ReadError.truncated
        }
        defer { position += length }
        return Array(bytes[position..<(position + length)])
    }

    mutating func symbol() throws -> String {
        let type = try byte()
        switch type {
        case UInt8(ascii: ":"):
            let name = RGSSScriptArchiveReader.decodeText(try rawBytes())
            symbols.append(name)
            return name
        case UInt8(ascii: ";"):
            let index = try integer()
            guard symbols.indices.contains(index) else { throw RGSSScriptArchiveReader.ReadError.truncated }
            return symbols[index]
        default:
            throw RGSSScriptArchiveReader.ReadError.unsupported(type)
        }
    }

    mutating func value(depth: Int) throws -> MarshalValue {
        guard depth < 16 else { throw RGSSScriptArchiveReader.ReadError.unsupported(0) }
        let type = try byte()
        switch type {
        case UInt8(ascii: "0"): return .nilValue
        case UInt8(ascii: "T"): return .bool(true)
        case UInt8(ascii: "F"): return .bool(false)
        case UInt8(ascii: "i"): return .integer(try integer())
        case UInt8(ascii: "\""):
            objectCount += 1
            return .bytes(try rawBytes())
        case UInt8(ascii: ":"), UInt8(ascii: ";"):
            position -= 1
            return .symbol(try symbol())
        case UInt8(ascii: "["):
            objectCount += 1
            let count = try integer()
            guard count >= 0, count <= 100_000 else { throw RGSSScriptArchiveReader.ReadError.tooLarge }
            var items: [MarshalValue] = []
            items.reserveCapacity(count)
            for _ in 0..<count { items.append(try value(depth: depth + 1)) }
            return .array(items)
        case UInt8(ascii: "I"):
            // Instance variables wrap a String: Ruby >= 1.9 records encoding.
            let wrapped = try value(depth: depth + 1)
            let ivarCount = try integer()
            for _ in 0..<max(0, ivarCount) {
                let name = try symbol()
                if name == "E" || name == "encoding" { sawEncodingIVar = true }
                _ = try value(depth: depth + 1)
            }
            return wrapped
        case UInt8(ascii: "@"):
            _ = try integer()
            return .other
        case UInt8(ascii: "{"), UInt8(ascii: "}"):
            objectCount += 1
            let count = try integer()
            guard count >= 0, count <= 100_000 else { throw RGSSScriptArchiveReader.ReadError.tooLarge }
            for _ in 0..<count {
                _ = try value(depth: depth + 1)
                _ = try value(depth: depth + 1)
            }
            if type == UInt8(ascii: "}") { _ = try value(depth: depth + 1) }
            return .other
        case UInt8(ascii: "l"):
            objectCount += 1
            _ = try byte()
            let words = try integer()
            guard words >= 0, position + words * 2 <= bytes.count else {
                throw RGSSScriptArchiveReader.ReadError.truncated
            }
            position += words * 2
            return .other
        default:
            throw RGSSScriptArchiveReader.ReadError.unsupported(type)
        }
    }
}
