import CryptoKit
import Foundation

/// Canonical identity for executable code shipped in an Apple application
/// bundle. Hashing only `Bundle.executableURL` is insufficient in Debug builds
/// (where app code lives in a sibling dylib) and for code split into dynamic
/// frameworks.
public enum RuntimeCodeIdentity {
    /// Hashes the executable payload while deliberately omitting Mach-O code
    /// signature blobs. The certificate itself is a signed bundle resource;
    /// including the signature blob would create a circular identity because
    /// adding that resource changes the outer app signature.
    public static let macOSBundleAlgorithm = "rpgmr-macos-host-code-v2"
    public static let iosBundleAlgorithm = "rpgmr-ios-host-code-v1"

    public static func computeMacOSBundleCode(
        at bundleURL: URL,
        fileManager: FileManager = .default
    ) throws -> String {
        let root = try validatedBundleRoot(bundleURL)
        let relativeRoots = ["Contents/MacOS", "Contents/Frameworks"]
        var files: [(relativePath: String, url: URL)] = []
        for relativeRoot in relativeRoots {
            let directory = root.appendingPathComponent(
                relativeRoot,
                isDirectory: true
            )
            guard fileManager.fileExists(atPath: directory.path) else {
                continue
            }
            guard let enumerator = fileManager.enumerator(
                at: directory,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ],
                options: [.skipsHiddenFiles]
            ) else {
                throw RuntimeCodeIdentityError.unreadableBundle
            }
            for case let candidate as URL in enumerator {
                try Task.checkCancellation()
                let values = try candidate.resourceValues(
                    forKeys: [
                        .isDirectoryKey,
                        .isRegularFileKey,
                        .isSymbolicLinkKey
                    ]
                )
                if values.isSymbolicLink == true {
                    if values.isDirectory == true {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard values.isRegularFile == true else { continue }
                let file = try codeFile(for: candidate, relativeTo: root)
                let relativePath = file.relativePath
                let components = relativePath.split(separator: "/")
                if components.contains("_CodeSignature") ||
                    (
                        relativePath.hasPrefix("Contents/Frameworks/") &&
                        components.contains("Resources")
                    ) {
                    continue
                }
                files.append(file)
            }
        }

        return try computeBundleCode(
            files: files,
            algorithm: macOSBundleAlgorithm,
            requiresMachO: false
        )
    }

    /// Computes the identity of executable Mach-O payloads in an iOS app.
    ///
    /// iOS places the main executable and Debug dylibs directly in the app
    /// root. Framework and extension executables live below `Frameworks` and
    /// `PlugIns`. Resources and signatures are deliberately outside the
    /// inventory so a signed turbo certificate cannot create a hash cycle.
    public static func computeIOSBundleCode(
        at bundleURL: URL,
        fileManager: FileManager = .default
    ) throws -> String {
        let root = try validatedBundleRoot(bundleURL)
        var files: [(relativePath: String, url: URL)] = []

        let rootEntries: [URL]
        do {
            rootEntries = try fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ]
            )
        } catch {
            throw RuntimeCodeIdentityError.unreadableBundle
        }
        for candidate in rootEntries {
            try Task.checkCancellation()
            let values = try candidate.resourceValues(
                forKeys: [
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ]
            )
            guard values.isSymbolicLink != true,
                  values.isRegularFile == true
            else {
                continue
            }
            files.append(try codeFile(for: candidate, relativeTo: root))
        }

        for relativeRoot in ["Frameworks", "PlugIns"] {
            let directory = root.appendingPathComponent(
                relativeRoot,
                isDirectory: true
            )
            guard fileManager.fileExists(atPath: directory.path) else {
                continue
            }
            let rootValues = try directory.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
            )
            if rootValues.isSymbolicLink == true {
                continue
            }
            guard rootValues.isDirectory == true else {
                throw RuntimeCodeIdentityError.unreadableBundle
            }
            guard let enumerator = fileManager.enumerator(
                at: directory,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ]
            ) else {
                throw RuntimeCodeIdentityError.unreadableBundle
            }
            for case let candidate as URL in enumerator {
                try Task.checkCancellation()
                let values = try candidate.resourceValues(
                    forKeys: [
                        .isDirectoryKey,
                        .isRegularFileKey,
                        .isSymbolicLinkKey
                    ]
                )
                if values.isSymbolicLink == true {
                    if values.isDirectory == true {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard values.isRegularFile == true else { continue }
                let file = try codeFile(for: candidate, relativeTo: root)
                let components = file.relativePath.split(separator: "/")
                if components.contains("_CodeSignature") ||
                    components.contains("Resources") {
                    continue
                }
                files.append(file)
            }
        }

        return try computeBundleCode(
            files: files,
            algorithm: iosBundleAlgorithm,
            requiresMachO: true
        )
    }

    private static func validatedBundleRoot(
        _ bundleURL: URL
    ) throws -> URL {
        let root = bundleURL.standardizedFileURL
        let rootValues = try root.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        )
        guard rootValues.isDirectory == true,
              rootValues.isSymbolicLink != true
        else {
            throw RuntimeCodeIdentityError.invalidBundle
        }
        return root
    }

    private static func codeFile(
        for candidate: URL,
        relativeTo root: URL
    ) throws -> (relativePath: String, url: URL) {
        let standardized = candidate.standardizedFileURL
        let path = standardized.path
        let prefix = root.path.hasSuffix("/")
            ? root.path
            : root.path + "/"
        guard path.hasPrefix(prefix) else {
            throw RuntimeCodeIdentityError.pathEscapedBundle
        }
        let relativePath = String(path.dropFirst(prefix.count))
        let components = relativePath.split(
            separator: "/",
            omittingEmptySubsequences: false
        )
        guard !relativePath.isEmpty,
              components.allSatisfy({
                  !$0.isEmpty && $0 != "." && $0 != ".."
              })
        else {
            throw RuntimeCodeIdentityError.pathEscapedBundle
        }
        return (relativePath, standardized)
    }

    private static func computeBundleCode(
        files unorderedFiles: [(relativePath: String, url: URL)],
        algorithm: String,
        requiresMachO: Bool
    ) throws -> String {
        let files = unorderedFiles.sorted {
            $0.relativePath.precomposedStringWithCanonicalMapping <
                $1.relativePath.precomposedStringWithCanonicalMapping
        }
        guard !files.isEmpty else {
            throw RuntimeCodeIdentityError.noCodeFiles
        }

        var hasher = SHA256()
        hasher.update(data: Data("\(algorithm)\n".utf8))
        var canonicalPaths: Set<String> = []
        var includedFileCount = 0
        for file in files {
            try Task.checkCancellation()
            let data: Data
            do {
                data = try Data(contentsOf: file.url, options: .mappedIfSafe)
            } catch {
                throw RuntimeCodeIdentityError.unreadableCodeFile(
                    file.relativePath
                )
            }
            if requiresMachO && !MachOCodeSignature.isMachO(data) {
                continue
            }
            includedFileCount += 1
            let canonicalPath = file.relativePath
                .precomposedStringWithCanonicalMapping
                .lowercased()
            guard canonicalPaths.insert(canonicalPath).inserted else {
                throw RuntimeCodeIdentityError.duplicateCanonicalPath(
                    file.relativePath
                )
            }
            let excludedRanges: [Range<Int>]
            do {
                excludedRanges = try MachOCodeSignature.excludedRanges(
                    in: data
                )
            } catch {
                throw RuntimeCodeIdentityError.malformedMachO(
                    file.relativePath
                )
            }
            hasher.update(
                data: Data("\(canonicalPath)\0\(data.count)\0".utf8)
            )
            let rangeDescriptor = excludedRanges.map {
                "\($0.lowerBound):\($0.count);"
            }.joined()
            hasher.update(data: Data("codesig:\(rangeDescriptor)\0".utf8))
            var cursor = 0
            for range in excludedRanges {
                try Task.checkCancellation()
                if cursor < range.lowerBound {
                    hasher.update(
                        data: data.subdata(in: cursor..<range.lowerBound)
                    )
                }
                cursor = range.upperBound
            }
            if cursor < data.count {
                hasher.update(
                    data: data.subdata(in: cursor..<data.count)
                )
            }
        }
        guard includedFileCount > 0 else {
            throw RuntimeCodeIdentityError.noCodeFiles
        }
        return hasher.finalize()
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// SHA-256 of a 64-bit executable as if it had no signature: it stays the
    /// same when somebody signs it again, as the App Store does with every
    /// program inside an app, and changes with any other byte. Nil for files
    /// that are not a signed executable for one architecture.
    /// Scripts/synchronize_embedded_mkxp_metadata.rb computes the same value.
    public static func executableCodeSHA256(of data: Data) -> String? {
        guard let layout = MachOCodeSignature.signatureLayout(in: data) else {
            return nil
        }
        var code = Data(data.prefix(layout.signatureOffset))
        for range in layout.signatureSizeFields {
            code.replaceSubrange(range, with: Data(count: range.count))
        }
        return SHA256.hash(data: code)
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

private enum MachOCodeSignature {
    private enum Endianness {
        case little
        case big
    }

    private static let machO32: UInt32 = 0xfeed_face
    private static let machO32Swapped: UInt32 = 0xcefa_edfe
    private static let machO64: UInt32 = 0xfeed_facf
    private static let machO64Swapped: UInt32 = 0xcffa_edfe
    private static let fat32: UInt32 = 0xcafe_babe
    private static let fat32Swapped: UInt32 = 0xbeba_feca
    private static let fat64: UInt32 = 0xcafe_babf
    private static let fat64Swapped: UInt32 = 0xbfba_feca
    private static let loadCodeSignature: UInt32 = 0x1d
    private static let loadSegment64: UInt32 = 0x19
    private static let linkEditName = Data("__LINKEDIT".utf8) + Data(count: 6)

    static func isMachO(_ data: Data) -> Bool {
        guard let magic = try? readUInt32(data, at: 0, endian: .big) else {
            return false
        }
        switch magic {
        case machO32, machO32Swapped,
             machO64, machO64Swapped,
             fat32, fat32Swapped,
             fat64, fat64Swapped:
            return true
        default:
            return false
        }
    }

    static func excludedRanges(in data: Data) throws -> [Range<Int>] {
        guard data.count >= 4 else { return [] }
        let magic = try readUInt32(data, at: 0, endian: .big)
        let ranges: [Range<Int>]
        switch magic {
        case machO32:
            ranges = try thinRanges(
                in: data,
                base: 0,
                size: data.count,
                endian: .big,
                is64Bit: false
            )
        case machO32Swapped:
            ranges = try thinRanges(
                in: data,
                base: 0,
                size: data.count,
                endian: .little,
                is64Bit: false
            )
        case machO64:
            ranges = try thinRanges(
                in: data,
                base: 0,
                size: data.count,
                endian: .big,
                is64Bit: true
            )
        case machO64Swapped:
            ranges = try thinRanges(
                in: data,
                base: 0,
                size: data.count,
                endian: .little,
                is64Bit: true
            )
        case fat32, fat32Swapped, fat64, fat64Swapped:
            ranges = try fatRanges(
                in: data,
                endian:
                    (magic == fat32 || magic == fat64) ? .big : .little,
                is64Bit: magic == fat64 || magic == fat64Swapped
            )
        default:
            return []
        }
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        for (previous, next) in zip(sorted, sorted.dropFirst()) {
            guard previous.upperBound <= next.lowerBound else {
                throw MachOError.malformed
            }
        }
        return sorted
    }

    private static func fatRanges(
        in data: Data,
        endian: Endianness,
        is64Bit: Bool
    ) throws -> [Range<Int>] {
        let count = Int(try readUInt32(data, at: 4, endian: endian))
        guard count > 0, count <= 64 else {
            throw MachOError.malformed
        }
        let entrySize = is64Bit ? 32 : 20
        guard 8 + count * entrySize <= data.count else {
            throw MachOError.malformed
        }
        var ranges: [Range<Int>] = []
        for index in 0..<count {
            let entry = 8 + index * entrySize
            let offset: UInt64
            let size: UInt64
            if is64Bit {
                offset = try readUInt64(
                    data,
                    at: entry + 8,
                    endian: endian
                )
                size = try readUInt64(
                    data,
                    at: entry + 16,
                    endian: endian
                )
            } else {
                offset = UInt64(try readUInt32(
                    data,
                    at: entry + 8,
                    endian: endian
                ))
                size = UInt64(try readUInt32(
                    data,
                    at: entry + 12,
                    endian: endian
                ))
            }
            guard offset <= UInt64(Int.max),
                  size <= UInt64(Int.max),
                  offset <= UInt64(data.count),
                  size <= UInt64(data.count) - offset
            else {
                throw MachOError.malformed
            }
            let base = Int(offset)
            let sliceSize = Int(size)
            guard sliceSize >= 4 else {
                throw MachOError.malformed
            }
            let sliceMagic = try readUInt32(
                data,
                at: base,
                endian: .big
            )
            switch sliceMagic {
            case machO32:
                ranges += try thinRanges(
                    in: data,
                    base: base,
                    size: sliceSize,
                    endian: .big,
                    is64Bit: false
                )
            case machO32Swapped:
                ranges += try thinRanges(
                    in: data,
                    base: base,
                    size: sliceSize,
                    endian: .little,
                    is64Bit: false
                )
            case machO64:
                ranges += try thinRanges(
                    in: data,
                    base: base,
                    size: sliceSize,
                    endian: .big,
                    is64Bit: true
                )
            case machO64Swapped:
                ranges += try thinRanges(
                    in: data,
                    base: base,
                    size: sliceSize,
                    endian: .little,
                    is64Bit: true
                )
            default:
                throw MachOError.malformed
            }
        }
        return ranges
    }

    private static func thinRanges(
        in data: Data,
        base: Int,
        size: Int,
        endian: Endianness,
        is64Bit: Bool
    ) throws -> [Range<Int>] {
        let headerSize = is64Bit ? 32 : 28
        guard base >= 0,
              size >= headerSize,
              base <= data.count - size
        else {
            throw MachOError.malformed
        }
        let commandCount = Int(try readUInt32(
            data,
            at: base + 16,
            endian: endian
        ))
        let commandBytes = Int(try readUInt32(
            data,
            at: base + 20,
            endian: endian
        ))
        guard commandCount <= 4_096,
              commandBytes >= 0,
              headerSize <= size,
              commandBytes <= size - headerSize
        else {
            throw MachOError.malformed
        }
        let commandsEnd = base + headerSize + commandBytes
        var cursor = base + headerSize
        var ranges: [Range<Int>] = []
        for _ in 0..<commandCount {
            guard cursor <= commandsEnd - 8 else {
                throw MachOError.malformed
            }
            let command = try readUInt32(data, at: cursor, endian: endian)
            let commandSize = Int(try readUInt32(
                data,
                at: cursor + 4,
                endian: endian
            ))
            guard commandSize >= 8,
                  commandSize <= commandsEnd - cursor
            else {
                throw MachOError.malformed
            }
            if command == loadCodeSignature {
                guard commandSize >= 16 else {
                    throw MachOError.malformed
                }
                let relativeOffset = Int(try readUInt32(
                    data,
                    at: cursor + 8,
                    endian: endian
                ))
                let signatureSize = Int(try readUInt32(
                    data,
                    at: cursor + 12,
                    endian: endian
                ))
                guard signatureSize > 0,
                      relativeOffset >= headerSize + commandBytes,
                      relativeOffset <= size - signatureSize
                else {
                    throw MachOError.malformed
                }
                let start = base + relativeOffset
                ranges.append(start..<(start + signatureSize))
            }
            cursor += commandSize
        }
        guard cursor == commandsEnd else {
            throw MachOError.malformed
        }
        return ranges
    }

    /// Where the signature of a thin 64-bit executable starts, and the header
    /// fields whose value depends on the size of that signature.
    static func signatureLayout(
        in data: Data
    ) -> (signatureOffset: Int, signatureSizeFields: [Range<Int>])? {
        let data = data.startIndex == 0 ? data : Data(data)
        guard (try? readUInt32(data, at: 0, endian: .big)) == machO64Swapped,
              let signature = try? excludedRanges(in: data),
              signature.count == 1,
              signature[0].upperBound == data.count,
              let commandCount = try? readUInt32(data, at: 16, endian: .little)
        else { return nil }
        var fields: [Range<Int>] = []
        var cursor = 32
        for _ in 0..<commandCount {
            guard let command = try? readUInt32(data, at: cursor, endian: .little),
                  let size = try? readUInt32(data, at: cursor + 4, endian: .little)
            else { return nil }
            if command == loadCodeSignature {
                fields.append((cursor + 12)..<(cursor + 16))
            } else if command == loadSegment64, size >= 72,
                      data[(cursor + 8)..<(cursor + 24)] == linkEditName {
                fields.append((cursor + 32)..<(cursor + 40))
                fields.append((cursor + 48)..<(cursor + 56))
            }
            cursor += Int(size)
        }
        return (signature[0].lowerBound, fields)
    }

    private static func readUInt32(
        _ data: Data,
        at offset: Int,
        endian: Endianness
    ) throws -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else {
            throw MachOError.malformed
        }
        let bytes = data[offset..<(offset + 4)]
        let value = bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return endian == .big ? value : value.byteSwapped
    }

    private static func readUInt64(
        _ data: Data,
        at offset: Int,
        endian: Endianness
    ) throws -> UInt64 {
        guard offset >= 0, offset <= data.count - 8 else {
            throw MachOError.malformed
        }
        let bytes = data[offset..<(offset + 8)]
        let value = bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return endian == .big ? value : value.byteSwapped
    }

    private enum MachOError: Error {
        case malformed
    }
}

public enum RuntimeCodeIdentityError: LocalizedError, Equatable, Sendable {
    case invalidBundle
    case unreadableBundle
    case pathEscapedBundle
    case noCodeFiles
    case duplicateCanonicalPath(String)
    case unreadableCodeFile(String)
    case malformedMachO(String)

    public var errorDescription: String? {
        switch self {
        case .invalidBundle:
            "El bundle host no es un directorio local válido."
        case .unreadableBundle:
            "No se puede inventariar el código del bundle host."
        case .pathEscapedBundle:
            "Un archivo de código sale del bundle host."
        case .noCodeFiles:
            "El bundle host no contiene código inventariable."
        case .duplicateCanonicalPath(let path):
            "El bundle host contiene una ruta de código ambigua: \(path)."
        case .unreadableCodeFile(let path):
            "No se puede leer el archivo de código host \(path)."
        case .malformedMachO(let path):
            "El archivo Mach-O host está malformado: \(path)."
        }
    }
}
