import Foundation

/// Reads the button checks RPG Maker events make: "Conditional Branch:
/// Button … is pressed", script conditions and script commands in every map
/// and common event. Maps are Ruby Marshal object graphs; this walks them
/// generically and keeps only `RPG::EventCommand` codes and parameters.
enum RGSSEventInputScanner {
    struct Result: Sendable {
        /// Base RGSS button → number of conditional branches checking it.
        var buttonChecks: [String: Int] = [:]
        /// Ruby text from script commands and script conditions.
        var scripts: [String] = []
        /// Message lines that name a key ("Pulsa M para resetear…").
        var messages: [String] = []
        var fileCount = 0
    }

    /// RGSS1/RGSS2 button numbers (RGSS3 events store the same names as symbols).
    static let buttonNumbers: [Int: String] = [
        11: "A", 12: "B", 13: "C", 14: "X", 15: "Y", 16: "Z", 17: "L", 18: "R",
        21: "SHIFT", 22: "CTRL", 23: "ALT", 25: "F5", 26: "F6", 27: "F7", 28: "F8", 29: "F9"
    ]

    static func scan(detected: DetectedGame, limits: GameControlAnalyzer.Limits) -> Result {
        var result = Result()
        var budget = limits.maximumEventBytes
        func consume(_ data: Data) {
            guard data.count <= budget, result.fileCount < limits.maximumEventFiles else { return }
            budget -= data.count
            result.fileCount += 1
            scan(data: [UInt8](data), into: &result)
        }
        if let archiveURL = detected.projectDescriptor?.encryptedArchiveURL,
           let archive = try? RGSSArchiveReader(url: archiveURL) {
            for entry in archive.entries where isEventFile(entry.name) {
                guard Int(entry.size) <= budget, let data = try? archive.data(for: entry, limit: budget) else { continue }
                consume(data)
            }
            return result
        }
        let dataFolder = EngineDetector.resolveCaseInsensitively("Data", in: detected.rootURL)
            ?? detected.rootURL.appendingPathComponent("Data", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dataFolder.path) else { return result }
        for name in names.sorted() where isEventFile(name) {
            let url = dataFolder.appendingPathComponent(name)
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= budget,
                  let data = try? Data(contentsOf: url) else { continue }
            consume(data)
        }
        return result
    }

    /// `Map001.rxdata`, `CommonEvents.rvdata2`… (archives use `Data\\` paths).
    static func isEventFile(_ path: String) -> Bool {
        let name = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? path
        let lower = name.lowercased()
        guard lower.hasSuffix(".rxdata") || lower.hasSuffix(".rvdata") || lower.hasSuffix(".rvdata2") else {
            return false
        }
        let stem = lower.split(separator: ".").first.map(String.init) ?? lower
        if stem == "commonevents" { return true }
        guard stem.hasPrefix("map"), stem.count > 3 else { return false }
        return stem.dropFirst(3).allSatisfy(\.isNumber)
    }

    /// Cheap filter before the hint reader: words that introduce a key.
    static func mentionsAKey(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["puls", "presion", "press", "tecla", "botón", "boton", "button", "["].contains { lower.contains($0) }
    }

    static func scan(data: [UInt8], into result: inout Result) {
        guard data.count >= 2, data[0] == 4, data[1] == 8 else { return }
        var walker = MarshalEventWalker(bytes: data)
        walker.position = 2
        _ = try? walker.value(depth: 0)
        for (code, parameters) in walker.commands {
            switch code {
            case 111:
                guard let kind = parameters.first?.integer else { return }
                if kind == 11, parameters.count > 1 {
                    let button: String?
                    switch parameters[1] {
                    case .integer(let number): button = buttonNumbers[number]
                    case .symbol(let name): button = buttonNumbers.values.contains(name) ? name : nil
                    default: button = nil
                    }
                    if let button { result.buttonChecks[button, default: 0] += 1 }
                } else if kind == 12, parameters.count > 1, let text = parameters[1].text {
                    result.scripts.append(text)
                }
            case 355, 655:
                if let text = parameters.first?.text, text.contains("?") { result.scripts.append(text) }
            case 101, 401:
                if result.messages.count < 4_000, let text = parameters.first?.text, mentionsAKey(text) {
                    result.messages.append(text)
                }
            default:
                break
            }
        }
    }
}

/// Generic, bounded Ruby Marshal 4.8 walker. Values that matter for event
/// commands (integers, strings, symbols, arrays) are materialised; objects,
/// hashes and user data are walked and dropped.
struct MarshalEventWalker {
    indirect enum Value {
        case nilValue
        case integer(Int)
        case string([UInt8])
        case symbol(String)
        case array([Value])
        case other

        var integer: Int? { if case .integer(let value) = self { value } else { nil } }
        var text: String? {
            if case .string(let bytes) = self { return RGSSScriptArchiveReader.decodeText(bytes) }
            return nil
        }
    }

    enum WalkError: Error { case truncated, unsupported(UInt8), tooDeep }

    let bytes: [UInt8]
    var position = 0
    var symbols: [String] = []
    /// Messages (101/401), conditional branches (111) and script commands
    /// (355/655), in order.
    private(set) var commands: [(code: Int, parameters: [Value])] = []

    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func byte() throws -> UInt8 {
        guard position < bytes.count else { throw WalkError.truncated }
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
        guard length >= 0, position + length <= bytes.count else { throw WalkError.truncated }
        defer { position += length }
        return Array(bytes[position..<(position + length)])
    }

    mutating func skipBytes() throws {
        let length = try integer()
        guard length >= 0, position + length <= bytes.count else { throw WalkError.truncated }
        position += length
    }

    mutating func symbol() throws -> String {
        let type = try byte()
        switch type {
        case UInt8(ascii: ":"):
            let name = String(decoding: try rawBytes(), as: UTF8.self)
            symbols.append(name)
            return name
        case UInt8(ascii: ";"):
            let index = try integer()
            guard symbols.indices.contains(index) else { throw WalkError.truncated }
            return symbols[index]
        default:
            throw WalkError.unsupported(type)
        }
    }

    mutating func value(depth: Int) throws -> Value {
        guard depth < 96 else { throw WalkError.tooDeep }
        let type = try byte()
        switch type {
        case UInt8(ascii: "0"): return .nilValue
        case UInt8(ascii: "T"), UInt8(ascii: "F"): return .other
        case UInt8(ascii: "i"): return .integer(try integer())
        case UInt8(ascii: "\""): return .string(try rawBytes())
        case UInt8(ascii: ":"), UInt8(ascii: ";"):
            position -= 1
            return .symbol(try symbol())
        case UInt8(ascii: "["):
            let count = try integer()
            guard count >= 0, count <= bytes.count else { throw WalkError.truncated }
            var items: [Value] = []
            items.reserveCapacity(min(count, 64))
            for _ in 0..<count { items.append(try value(depth: depth + 1)) }
            return .array(items)
        case UInt8(ascii: "I"):
            let wrapped = try value(depth: depth + 1)
            let count = try integer()
            for _ in 0..<max(0, count) {
                _ = try symbol()
                _ = try value(depth: depth + 1)
            }
            return wrapped
        case UInt8(ascii: "o"):
            let className = try symbol()
            let count = try integer()
            guard count >= 0 else { throw WalkError.truncated }
            let isCommand = className == "RPG::EventCommand"
            var code: Int?
            var parameters: [Value] = []
            for _ in 0..<count {
                let name = try symbol()
                let item = try value(depth: depth + 1)
                guard isCommand else { continue }
                if name == "@code" { code = item.integer }
                if name == "@parameters", case .array(let values) = item { parameters = values }
            }
            // Messages are many; only lines that name a key are kept.
            let isMessage = code == 101 || code == 401
            if isCommand, let code, [101, 111, 355, 401, 655].contains(code),
               !isMessage || parameters.first?.text.map(RGSSEventInputScanner.mentionsAKey) == true {
                commands.append((code, parameters))
            }
            return .other
        case UInt8(ascii: "{"), UInt8(ascii: "}"):
            let count = try integer()
            guard count >= 0, count <= bytes.count else { throw WalkError.truncated }
            for _ in 0..<count {
                _ = try value(depth: depth + 1)
                _ = try value(depth: depth + 1)
            }
            if type == UInt8(ascii: "}") { _ = try value(depth: depth + 1) }
            return .other
        case UInt8(ascii: "u"):
            _ = try symbol()
            try skipBytes()
            return .other
        case UInt8(ascii: "U"), UInt8(ascii: "e"), UInt8(ascii: "C"), UInt8(ascii: "d"):
            _ = try symbol()
            _ = try value(depth: depth + 1)
            return .other
        case UInt8(ascii: "S"):
            _ = try symbol()
            let count = try integer()
            for _ in 0..<max(0, count) {
                _ = try symbol()
                _ = try value(depth: depth + 1)
            }
            return .other
        case UInt8(ascii: "@"):
            _ = try integer()
            return .other
        case UInt8(ascii: "f"), UInt8(ascii: "c"), UInt8(ascii: "m"), UInt8(ascii: "M"):
            try skipBytes()
            return .other
        case UInt8(ascii: "/"):
            try skipBytes()
            _ = try byte()
            return .other
        case UInt8(ascii: "l"):
            _ = try byte()
            let words = try integer()
            guard words >= 0, position + words * 2 <= bytes.count else { throw WalkError.truncated }
            position += words * 2
            return .other
        default:
            throw WalkError.unsupported(type)
        }
    }
}
