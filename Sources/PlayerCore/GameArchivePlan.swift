import Foundation

/// One entry of an archive, whatever its format.
struct GameArchiveItem: Equatable {
    enum Kind: Equatable {
        case file
        case directory
        /// Symbolic links and special files: never created.
        case link
        /// The same content as an earlier file of the archive (.rar).
        case copy(of: String)
    }

    var name: String
    var kind: Kind
    /// Bytes once unpacked, nil when the archive does not say.
    var size: UInt64?
    var crc32: UInt32?
    var isEncrypted = false
}

/// What will be written for each entry of an archive, decided before writing
/// anything. The same rules protect the three formats:
///
/// - every path stays inside the destination and links are skipped;
/// - names that only differ in case or in how an accent is stored are the same
///   file, as on the Windows computers these games come from: the last one
///   wins and folders are merged instead of splitting the game in two;
/// - an archive that would grow out of all proportion is refused.
struct GameArchivePlan {
    enum Step: Equatable {
        case skip
        case directory(String)
        case file(String, size: Int64)
        case copy(from: String, to: String, size: Int64)
    }

    static let maximumItemCount = 500_000
    /// Games shrink to between a half and a tenth; this leaves ample room.
    static let suspiciousRatio: Int64 = 100
    static let suspiciousMinimumBytes: Int64 = 1_024 * 1_024 * 1_024

    /// One step per item, in the archive's order.
    private(set) var steps: [Step] = []
    private(set) var totalBytes: Int64 = 0
    private(set) var fileCount = 0

    init(items: [GameArchiveItem], archiveBytes: Int64) throws {
        guard items.count <= Self.maximumItemCount else {
            throw GameArchiveError.suspiciousSize(expandedBytes: .max)
        }
        steps.reserveCapacity(items.count)
        var nodes: [String: Node] = [:]
        for (index, item) in items.enumerated() {
            guard let components = try ZIPArchiveExtractor.safeComponents(item.name) else {
                steps.append(.skip)
                continue
            }
            if item.isEncrypted { throw GameArchiveError.encrypted }
            if item.kind == .link {
                steps.append(.skip)
                continue
            }
            let shown = components.joined(separator: "/")
            guard components.count <= 64,
                  components.allSatisfy({ $0.utf8.count <= 255 && !$0.contains("\0") }) else {
                throw GameArchiveError.corrupt(String(shown.prefix(80)))
            }

            // The parent folder, under the spelling it was first seen with.
            var parentKey = ""
            var parentPath = ""
            for component in components.dropLast() {
                let key = parentKey.isEmpty ? Self.folded(component) : parentKey + "/" + Self.folded(component)
                switch nodes[key] {
                case .directory(let path)?:
                    parentPath = path
                case .file?:
                    throw GameArchiveError.corrupt(shown)
                case nil:
                    parentPath = parentPath.isEmpty ? component : parentPath + "/" + component
                    nodes[key] = .directory(parentPath)
                }
                parentKey = key
            }
            let last = components[components.count - 1]
            let key = parentKey.isEmpty ? Self.folded(last) : parentKey + "/" + Self.folded(last)
            let path = parentPath.isEmpty ? last : parentPath + "/" + last

            if item.kind == .directory {
                switch nodes[key] {
                case .file?: throw GameArchiveError.corrupt(shown)
                case .directory(let existing)?: steps.append(.directory(existing))
                case nil:
                    nodes[key] = .directory(path)
                    steps.append(.directory(path))
                }
                continue
            }

            var target = path
            switch nodes[key] {
            case .directory?:
                throw GameArchiveError.corrupt(shown)
            case .file(let existing, let previous)?:
                // The same file again: only the last content is written.
                target = existing
                totalBytes -= Self.size(of: steps[previous])
                fileCount -= 1
                steps[previous] = .skip
            case nil:
                break
            }
            let step: Step
            if case .copy(let source) = item.kind {
                guard let sourceComponents = try ZIPArchiveExtractor.safeComponents(source),
                      case .file(let sourcePath, let sourceIndex)? =
                        nodes[sourceComponents.map(Self.folded).joined(separator: "/")],
                      sourcePath != target else { throw GameArchiveError.corrupt(shown) }
                step = .copy(from: sourcePath, to: target, size: Self.size(of: steps[sourceIndex]))
            } else {
                guard let size = item.size, size <= UInt64(Int64.max) else {
                    throw GameArchiveError.corrupt(shown)
                }
                step = .file(target, size: Int64(size))
            }
            nodes[key] = .file(target, step: index)
            steps.append(step)
            fileCount += 1
            let (sum, overflow) = totalBytes.addingReportingOverflow(Self.size(of: step))
            guard !overflow else { throw GameArchiveError.suspiciousSize(expandedBytes: .max) }
            totalBytes = sum
        }
        if totalBytes > Self.suspiciousMinimumBytes,
           totalBytes / Self.suspiciousRatio > max(archiveBytes, 1) {
            throw GameArchiveError.suspiciousSize(expandedBytes: totalBytes)
        }
    }

    private enum Node {
        case directory(String)
        case file(String, step: Int)
    }

    private static func size(of step: Step) -> Int64 {
        switch step {
        case .file(_, let size), .copy(_, _, let size): size
        case .skip, .directory: 0
        }
    }

    static func folded(_ component: String) -> String {
        component.precomposedStringWithCanonicalMapping.lowercased()
    }
}
