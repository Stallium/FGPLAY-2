import CryptoKit
import Darwin
import Foundation

/// Installation-independent identity for one immutable game build. Version 2
/// inventories the complete game payload (apart from exact, known mutable save
/// files and operating-system metadata), so two games that only share an
/// entrypoint or scripts can never be treated as duplicates. Directories named
/// Save/Saves and host-looking `.rpgmr-*` files are intentionally not omitted:
/// RGSS can load executable Ruby or assets from either location.
public struct GameContentIdentity: Codable, Hashable, Sendable {
    public static let schemaVersion = 2
    public static let algorithm = "rpgmr-game-content-v2"
    /// Save compatibility deliberately remains stable when the same game is
    /// updated. It must never be used for duplicate-content detection.
    public static let saveCompatibilityAlgorithm = "rpgmr-save-compatibility-v1"
    public static let legacySchemaVersion = 1
    public static let legacyAlgorithm = "rpgmr-game-fingerprint-v1"
    /// Used only when no classic legacy entrypoint exists. Existing legacy
    /// digests remain byte-for-byte stable; descriptor-only games had no digest.
    public static let legacyDescriptorAlgorithm = "rpgmr-game-fingerprint-descriptor-v1"

    public let schemaVersion: Int
    public let algorithm: String
    public let engine: EngineKind
    public let digest: String

    public init(
        schemaVersion: Int = Self.schemaVersion,
        algorithm: String = Self.algorithm,
        engine: EngineKind,
        digest: String
    ) {
        self.schemaVersion = schemaVersion
        self.algorithm = algorithm
        self.engine = engine
        self.digest = digest
    }

    /// Builds the portable identity used only by encrypted save sync. Known
    /// games pass their certified profile identifier, which is identical on
    /// macOS and iOS and does not change when assets or scripts are updated.
    /// A normalized title can be used as the fallback for an uncertified game.
    public static func saveCompatibilityIdentity(
        engine: EngineKind,
        stableGameIdentifier: String
    ) throws -> Self {
        let normalized = stableGameIdentifier
            .precomposedStringWithCanonicalMapping
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized.utf8.count <= 512 else {
            throw GameContentIdentityError.noReadableIdentityFiles
        }
        let material = Data(
            "\(saveCompatibilityAlgorithm)\0\(engine.rawValue)\0\(normalized)".utf8
        )
        let digest = SHA256.hash(data: material)
            .map { String(format: "%02x", $0) }
            .joined()
        return Self(
            schemaVersion: schemaVersion,
            algorithm: saveCompatibilityAlgorithm,
            engine: engine,
            digest: digest
        )
    }

    /// Hashes a canonical inventory plus the contents of every immutable game
    /// file. Reads are streamed so large audio/graphics archives do not need to
    /// be held in memory.
    public static func compute(
        engine: EngineKind,
        rootURL: URL,
        fileManager: FileManager = .default
    ) throws -> Self {
        let root = rootURL.standardizedFileURL
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw GameContentIdentityError.invalidGameDirectory
        }

        let files = try inventoryFiles(at: root, fileManager: fileManager)
        guard !files.isEmpty else {
            throw GameContentIdentityError.noReadableIdentityFiles
        }

        var hasher = SHA256()
        hasher.update(data: Data("\(algorithm)\0\(engine.rawValue)\n".utf8))
        var canonicalPaths = Set<String>()
        for file in files {
            try Task.checkCancellation()
            try autoreleasepool {
                let canonicalPath = file.relativePath
                    .precomposedStringWithCanonicalMapping
                    .lowercased()
                guard canonicalPaths.insert(canonicalPath).inserted else {
                    throw GameContentIdentityError.duplicateCanonicalPath(file.relativePath)
                }
                let byteCount = try file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize
                guard let byteCount, byteCount >= 0 else {
                    throw GameContentIdentityError.unreadableFile(file.relativePath)
                }
                hasher.update(data: Data("\(canonicalPath)\0\(byteCount)\0".utf8))
                do {
                    try update(&hasher, withContentsOf: file.url)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw GameContentIdentityError.unreadableFile(file.relativePath)
                }
            }
        }

        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return Self(engine: engine, digest: digest)
    }

    /// File count and total size of exactly what `compute` hashes, read from
    /// the directory without opening any file. Two games with different
    /// signatures cannot share an identity, so a duplicate search only needs
    /// to hash the candidates whose signature matches.
    public struct InventorySignature: Equatable, Sendable {
        public let fileCount: Int
        public let totalBytes: Int64
    }

    /// The walk only counts: a library adds up to half a million files, and
    /// listing them in order the way `compute` needs took most of a minute.
    public static func inventorySignature(rootURL: URL) throws -> InventorySignature {
        guard let path = strdup(rootURL.standardizedFileURL.path) else {
            throw GameContentIdentityError.invalidGameDirectory
        }
        defer { free(path) }
        var roots: [UnsafeMutablePointer<CChar>?] = [path, nil]
        guard let walk = fts_open(&roots, FTS_PHYSICAL | FTS_COMFOLLOW | FTS_NOCHDIR, nil) else {
            throw GameContentIdentityError.invalidGameDirectory
        }
        defer { fts_close(walk) }

        var fileCount = 0
        var totalBytes: Int64 = 0
        while let entry = fts_read(walk) {
            let kind = Int32(entry.pointee.fts_info)
            guard entry.pointee.fts_level > 0 else {
                guard kind == FTS_D || kind == FTS_DP else { throw GameContentIdentityError.invalidGameDirectory }
                continue
            }
            if kind == FTS_DP { continue }
            let name = String(cString: entry.pointee.fts_path
                + Int(entry.pointee.fts_pathlen) - Int(entry.pointee.fts_namelen))
            if shouldExcludeFromIdentity(name: name, isAtTheTop: entry.pointee.fts_level == 1) {
                if kind == FTS_D { fts_set(walk, entry, FTS_SKIP) }
                continue
            }
            switch kind {
            case FTS_D:
                try Task.checkCancellation()
            case FTS_F:
                fileCount += 1
                totalBytes += Int64(entry.pointee.fts_statp.pointee.st_size)
            case FTS_SL, FTS_SLNONE:
                // The Mac app leaves a link where a played game had its save.
                continue
            case FTS_DEFAULT:
                throw GameContentIdentityError.unsupportedFileType(name)
            default:
                throw GameContentIdentityError.unreadableFile(name)
            }
        }
        return InventorySignature(fileCount: fileCount, totalBytes: totalBytes)
    }

    /// Whether the game at `rootURL` is this same build. A library can hold tens
    /// of gigabytes, so the game is only read whole when its file count and
    /// total size are those of `signature`.
    public func matchesContent(
        ofGameAt rootURL: URL,
        signature: InventorySignature?,
        fileManager: FileManager = .default,
        compute: (EngineKind, URL, FileManager) throws -> Self = {
            try Self.compute(engine: $0, rootURL: $1, fileManager: $2)
        }
    ) -> Bool {
        if let signature, (try? Self.inventorySignature(rootURL: rootURL)) != signature { return false }
        return (try? compute(engine, rootURL, fileManager)) == self
    }

    /// Compatibility digest used by existing manifests and exported save
    /// metadata. New duplicate detection and sync must use `compute` (v2).
    /// Any readable classic candidate retains the exact historical algorithm,
    /// even when Game.ini refers to alternate scripts. Only descriptor-only
    /// projects use the separately versioned fallback. Neither is a complete
    /// certification identity, and no persisted backup digest is rewritten.
    public static func computeLegacy(
        engine: EngineKind,
        rootURL: URL,
        fileManager: FileManager = .default
    ) throws -> Self {
        var hasher = SHA256()
        hasher.update(data: Data("\(legacyAlgorithm)\0\(engine.rawValue)\n".utf8))

        var includedFileCount = 0
        for relativePath in legacyCandidatePaths(for: engine) {
            try Task.checkCancellation()
            let fileURL = rootURL.appendingPathComponent(relativePath, isDirectory: false)
            guard fileManager.isReadableFile(atPath: fileURL.path) else { continue }

            hasher.update(data: Data("\(relativePath.lowercased())\0".utf8))
            try update(&hasher, withContentsOf: fileURL)
            includedFileCount += 1
        }

        guard includedFileCount > 0 else {
            return try computeDescriptorLegacy(
                engine: engine,
                rootURL: rootURL,
                fileManager: fileManager
            )
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return Self(
            schemaVersion: legacySchemaVersion,
            algorithm: legacyAlgorithm,
            engine: engine,
            digest: digest
        )
    }

    private static func computeDescriptorLegacy(
        engine: EngineKind,
        rootURL: URL,
        fileManager: FileManager
    ) throws -> Self {
        try Task.checkCancellation()
        guard engine.runtimeKind == .rgss,
              let detected = try? EngineDetector.detectGame(at: rootURL),
              detected.engine == engine, let descriptor = detected.projectDescriptor else {
            throw GameContentIdentityError.noReadableIdentityFiles
        }
        let root = rootURL.standardizedFileURL
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw GameContentIdentityError.invalidGameDirectory
        }
        let candidates = [descriptor.iniURL,
                          root.appendingPathComponent(descriptor.scriptsRelativePath)] +
            [descriptor.encryptedArchiveURL].compactMap { $0 }
        var files: [String: URL] = [:]
        let rootComponents = root.pathComponents
        for candidate in candidates {
            let file = candidate.standardizedFileURL
            let components = file.pathComponents
            guard components.count > rootComponents.count,
                  Array(components.prefix(rootComponents.count)) == rootComponents else {
                throw GameContentIdentityError.invalidGameDirectory
            }
            guard fileManager.fileExists(atPath: file.path) else { continue }
            let relativeComponents = components.dropFirst(rootComponents.count)
            var descendant = root
            for component in relativeComponents {
                descendant.appendPathComponent(component)
                if try descendant.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                    throw GameContentIdentityError.symbolicLinkRejected(relativeComponents.joined(separator: "/"))
                }
            }
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
                  fileManager.isReadableFile(atPath: file.path) else {
                throw GameContentIdentityError.unreadableFile(relativeComponents.joined(separator: "/"))
            }
            let relative = relativeComponents.joined(separator: "/")
                .precomposedStringWithCanonicalMapping.lowercased()
            if let previous = files[relative], previous != file {
                throw GameContentIdentityError.duplicateCanonicalPath(relative)
            }
            files[relative] = file
        }
        guard !files.isEmpty else { throw GameContentIdentityError.noReadableIdentityFiles }
        var hasher = SHA256()
        hasher.update(data: Data("\(legacyDescriptorAlgorithm)\0\(engine.rawValue)\n".utf8))
        for path in files.keys.sorted() {
            try Task.checkCancellation()
            let file = files[path]!
            guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size >= 0 else {
                throw GameContentIdentityError.unreadableFile(path)
            }
            hasher.update(data: Data("\(path)\0\(size)\0".utf8))
            try update(&hasher, withContentsOf: file)
        }
        return Self(
            schemaVersion: legacySchemaVersion,
            algorithm: legacyDescriptorAlgorithm,
            engine: engine,
            digest: hasher.finalize().map { String(format: "%02x", $0) }.joined()
        )
    }

    static func inventoryFiles(
        at root: URL,
        fileManager: FileManager
    ) throws -> [(relativePath: String, url: URL)] {
        var files: [(String, URL)] = []

        // Only plain values leave each listing's autorelease pool: the URLs
        // FileManager returns carry their prefetched resource values, and
        // holding 18,000 of them (plus every temporary of the walk) took a
        // large game's import to more than 1 GB on iPhone.
        struct Child {
            let name: String
            let isDirectory: Bool
            let isRegularFile: Bool
            let isSymbolicLink: Bool
        }

        func visit(_ directory: URL, components: [String]) throws {
            let children: [Child] = try autoreleasepool {
                try fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
                    options: []
                ).sorted {
                    $0.lastPathComponent.precomposedStringWithCanonicalMapping <
                        $1.lastPathComponent.precomposedStringWithCanonicalMapping
                }.compactMap { child in
                    if shouldExcludeFromIdentity(components + [child.lastPathComponent]) { return nil }
                    let values = try child.resourceValues(
                        forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
                    )
                    return Child(
                        name: child.lastPathComponent,
                        isDirectory: values.isDirectory == true,
                        isRegularFile: values.isRegularFile == true,
                        isSymbolicLink: values.isSymbolicLink == true
                    )
                }
            }

            for child in children {
                try Task.checkCancellation()
                let childComponents = components + [child.name]
                let relativePath = childComponents.joined(separator: "/")
                let childURL = directory.appendingPathComponent(child.name, isDirectory: child.isDirectory)
                if child.isSymbolicLink {
                    throw GameContentIdentityError.symbolicLinkRejected(relativePath)
                }
                if child.isDirectory {
                    try visit(childURL, components: childComponents)
                } else if child.isRegularFile {
                    files.append((relativePath, childURL))
                } else {
                    throw GameContentIdentityError.unsupportedFileType(relativePath)
                }
            }
        }

        try visit(root, components: [])
        return files.sorted {
            $0.0.precomposedStringWithCanonicalMapping.lowercased() <
                $1.0.precomposedStringWithCanonicalMapping.lowercased()
        }
    }

    static func shouldExcludeFromIdentity(_ components: [String]) -> Bool {
        guard let name = components.last else { return true }
        return shouldExcludeFromIdentity(name: name, isAtTheTop: components.count == 1)
    }

    private static func shouldExcludeFromIdentity(name: String, isAtTheTop: Bool) -> Bool {
        let name = name.lowercased()
        if name == ".ds_store" || name == "thumbs.db" {
            return true
        }
        guard isAtTheTop else { return false }
        let nsName = name as NSString
        let stem = nsName.deletingPathExtension
        let ext = nsName.pathExtension
        let isSaveExtension = ["rxdata", "rvdata", "rvdata2", "rpgsave", "rmmzsave"].contains(ext)
        let slot = stem.dropFirst(4)
        return isSaveExtension &&
            stem.hasPrefix("save") &&
            !slot.isEmpty &&
            slot.allSatisfy(\.isNumber)
    }

    private static func legacyCandidatePaths(for engine: EngineKind) -> [String] {
        switch engine {
        case .rgssXP:
            return ["Game.ini", "Data/Scripts.rxdata", "Game.rgssad"]
        case .rgssVX:
            return ["Game.ini", "Data/Scripts.rvdata", "Game.rgss2a"]
        case .rgssVXAce:
            return ["Game.ini", "Data/Scripts.rvdata2", "Game.rgss3a"]
        case .rmmv:
            return ["index.html", "js/rpg_core.js", "package.json"]
        case .rmmz:
            return ["index.html", "js/rmmz_core.js", "package.json"]
        case .gameMaker8:
            return []
        }
    }

    private static func update(_ hasher: inout SHA256, withContentsOf url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        while true {
            try Task.checkCancellation()
            // Each read returns an autoreleased buffer; without a pool per
            // chunk a whole game's bytes stay alive until the import ends.
            let more = try autoreleasepool { () throws -> Bool in
                guard let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty else {
                    return false
                }
                hasher.update(data: chunk)
                return true
            }
            if !more { return }
        }
    }
}

/// A per-launch, content-addressed execution root. The engine reads this
/// private tree instead of the mutable imported folder. Every included file is
/// cloned (APFS copy-on-write when available, ordinary copied otherwise), the
/// completed tree is hashed, and only then is it sealed read-only with the
/// user-immutable flag.
///
/// This changes the turbo trust boundary from "the source happened to match
/// when it was polled" to "the exact bytes being executed matched before the
/// engine could open them". Saves remain outside the lease in the existing
/// per-game UserData root.
public struct GameContentExecutionLease: Sendable, Equatable {
    public static let schemaVersion = 1
    public static let markerFilename = ".rpgmr-content-lease-v1.json"
    public static let buildingMarkerFilename =
        ".rpgmr-content-lease-building-v1.json"
    private static let sealWitnessAlgorithm =
        "rpgmr-content-lease-seal-witness-v1"

    public let schemaVersion: Int
    public let leaseID: UUID
    public let leaseDirectoryURL: URL
    public let gameRootURL: URL
    public let identity: GameContentIdentity
    public let sealWitnessDigest: String

    private init(
        leaseID: UUID,
        leaseDirectoryURL: URL,
        gameRootURL: URL,
        identity: GameContentIdentity,
        sealWitnessDigest: String
    ) {
        schemaVersion = Self.schemaVersion
        self.leaseID = leaseID
        self.leaseDirectoryURL = leaseDirectoryURL
        self.gameRootURL = gameRootURL
        self.identity = identity
        self.sealWitnessDigest = sealWitnessDigest
    }

    /// Materializes into an absent destination. The final directory is
    /// published atomically only after all bytes have been copied and hashed.
    public static func materialize(
        engine: EngineKind,
        sourceRootURL: URL,
        leaseDirectoryURL: URL,
        fileManager: FileManager = .default
    ) throws -> Self {
        let sourceRoot = sourceRootURL.standardizedFileURL
        let finalLeaseDirectory = leaseDirectoryURL.standardizedFileURL
        let sourceValues = try sourceRoot.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        )
        guard sourceValues.isDirectory == true,
              sourceValues.isSymbolicLink != true else {
            throw GameContentExecutionLeaseError.invalidSourceDirectory
        }
        guard !isSameOrDescendant(finalLeaseDirectory, of: sourceRoot),
              !isSameOrDescendant(sourceRoot, of: finalLeaseDirectory) else {
            throw GameContentExecutionLeaseError.overlappingSourceAndLease
        }
        guard !fileManager.fileExists(atPath: finalLeaseDirectory.path) else {
            throw GameContentExecutionLeaseError.destinationAlreadyExists
        }

        let parent = finalLeaseDirectory.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: parent,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        guard isRealDirectory(parent) else {
            throw GameContentExecutionLeaseError.invalidLeaseParent
        }
        let leaseID = UUID()
        let temporaryLeaseDirectory = parent.appendingPathComponent(
            ".\(finalLeaseDirectory.lastPathComponent).partial-\(leaseID.uuidString.lowercased())",
            isDirectory: true
        )
        let temporaryGameRoot = temporaryLeaseDirectory.appendingPathComponent(
            "Game",
            isDirectory: true
        )
        do {
            try fileManager.createDirectory(
                at: temporaryLeaseDirectory,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            let buildingMarker = BuildingMarker(
                schemaVersion: schemaVersion,
                leaseID: leaseID,
                finalDirectoryName: finalLeaseDirectory.lastPathComponent
            )
            try encoded(buildingMarker).write(
                to: temporaryLeaseDirectory.appendingPathComponent(
                    buildingMarkerFilename,
                    isDirectory: false
                ),
                options: .atomic
            )
            try fileManager.createDirectory(
                at: temporaryGameRoot,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            try copyTree(
                from: sourceRoot,
                to: temporaryGameRoot,
                components: [],
                fileManager: fileManager
            )
            let identity = try GameContentIdentity.compute(
                engine: engine,
                rootURL: temporaryGameRoot,
                fileManager: fileManager
            )
            try sealTree(
                at: temporaryGameRoot,
                fileManager: fileManager
            )
            try fileManager.moveItem(
                at: temporaryLeaseDirectory,
                to: finalLeaseDirectory
            )
            let finalGameRoot = finalLeaseDirectory.appendingPathComponent(
                "Game",
                isDirectory: true
            )
            let witness = try sealWitness(
                at: finalGameRoot,
                fileManager: fileManager
            )
            let marker = Marker(
                schemaVersion: schemaVersion,
                leaseID: leaseID,
                leaseDirectoryName: finalLeaseDirectory.lastPathComponent,
                gameRootRelativePath: "Game",
                identityAlgorithm: identity.algorithm,
                identityDigest: identity.digest,
                sealWitnessAlgorithm: sealWitnessAlgorithm,
                sealWitnessDigest: witness
            )
            try encoded(marker).write(
                to: finalLeaseDirectory.appendingPathComponent(
                    markerFilename,
                    isDirectory: false
                ),
                options: .atomic
            )
            try fileManager.removeItem(
                at: finalLeaseDirectory.appendingPathComponent(
                    buildingMarkerFilename,
                    isDirectory: false
                )
            )
            return Self(
                leaseID: leaseID,
                leaseDirectoryURL: finalLeaseDirectory,
                gameRootURL: finalGameRoot,
                identity: identity,
                sealWitnessDigest: witness
            )
        } catch {
            if fileManager.fileExists(atPath: temporaryLeaseDirectory.path) {
                try? removeBuildingLease(
                    at: temporaryLeaseDirectory,
                    trustedParentURL: parent,
                    fileManager: fileManager
                )
            }
            if fileManager.fileExists(atPath: finalLeaseDirectory.path) {
                try? removeBuildingLease(
                    at: finalLeaseDirectory,
                    trustedParentURL: parent,
                    fileManager: fileManager
                )
            }
            throw error
        }
    }

    /// Removes only a directory carrying this lease's exact marker. This is
    /// intentionally narrower than a generic recursive-delete primitive.
    public func release(fileManager: FileManager = .default) throws {
        var status = stat()
        if lstat(leaseDirectoryURL.path, &status) != 0, errno == ENOENT {
            return
        }
        let expectedMarker = Marker(
            schemaVersion: schemaVersion,
            leaseID: leaseID,
            leaseDirectoryName: leaseDirectoryURL.lastPathComponent,
            gameRootRelativePath: "Game",
            identityAlgorithm: identity.algorithm,
            identityDigest: identity.digest,
            sealWitnessAlgorithm: Self.sealWitnessAlgorithm,
            sealWitnessDigest: sealWitnessDigest
        )
        try Self.removeCompletedLease(
            at: leaseDirectoryURL,
            trustedParentURL: leaseDirectoryURL.deletingLastPathComponent(),
            expectedMarker: expectedMarker,
            fileManager: fileManager
        )
    }

    /// Used by a trusted runtime-cache owner (macOS) and by startup recovery.
    /// The target must be one direct child of the explicitly supplied parent;
    /// symlink roots and markers are rejected before any flags are changed.
    public static func removeMaterializedLease(
        at leaseDirectoryURL: URL,
        trustedParentURL: URL? = nil,
        fileManager: FileManager = .default
    ) throws {
        let leaseDirectory = leaseDirectoryURL.standardizedFileURL
        var status = stat()
        if lstat(leaseDirectory.path, &status) != 0, errno == ENOENT {
            return
        }
        let trustedParent = (
            trustedParentURL ??
                leaseDirectory.deletingLastPathComponent()
        ).standardizedFileURL
        let marker = try loadCompletedMarker(
            at: leaseDirectory,
            trustedParentURL: trustedParent,
            fileManager: fileManager
        )
        try removeCompletedLease(
            at: leaseDirectory,
            trustedParentURL: trustedParent,
            expectedMarker: marker,
            fileManager: fileManager
        )
    }

    /// Revalidates a completed materialized lease without trusting cached
    /// process state. Intended for runtimes that hand the lease directory
    /// across a process boundary (for example the macOS helper).
    ///
    /// This is deliberately metadata-only: the content bytes were hashed
    /// before publication, while the witness binds the exact sealed inode tree
    /// being executed. A changed inode, size, ctime, mode, type or immutable
    /// flag rejects admission before turbo can be enabled.
    public static func validateMaterializedLease(
        at leaseDirectoryURL: URL,
        trustedParentURL: URL? = nil,
        expectedIdentityDigest: String? = nil,
        fileManager: FileManager = .default
    ) -> Bool {
        let leaseDirectory = leaseDirectoryURL.standardizedFileURL
        let trustedParent = (
            trustedParentURL ??
                leaseDirectory.deletingLastPathComponent()
        ).standardizedFileURL
        guard let marker = try? loadCompletedMarker(
            at: leaseDirectory,
            trustedParentURL: trustedParent,
            fileManager: fileManager
        ), expectedIdentityDigest.map({ $0 == marker.identityDigest }) ?? true
        else {
            return false
        }
        let gameRoot = leaseDirectory.appendingPathComponent(
            marker.gameRootRelativePath,
            isDirectory: true
        )
        guard let currentWitness = try? sealWitness(
            at: gameRoot,
            fileManager: fileManager
        ) else {
            return false
        }
        return currentWitness == marker.sealWitnessDigest
    }

    /// Removes abandoned complete leases and crash-interrupted staging leases
    /// only from the exact, caller-owned ContentLeases directory.
    @discardableResult
    public static func removeAbandonedLeases(
        in trustedParentURL: URL,
        excludingLeaseIDs: Set<UUID> = [],
        fileManager: FileManager = .default
    ) throws -> Int {
        let parent = trustedParentURL.standardizedFileURL
        guard fileManager.fileExists(atPath: parent.path) else {
            return 0
        }
        guard isRealDirectory(parent) else {
            throw GameContentExecutionLeaseError.invalidLeaseParent
        }
        var removed = 0
        let children = try fileManager.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: nil,
            options: []
        )
        for child in children {
            var childStatus = stat()
            guard lstat(child.path, &childStatus) == 0,
                  childStatus.st_mode & S_IFMT == S_IFDIR else {
                continue
            }
            if let marker = try? loadCompletedMarker(
                at: child,
                trustedParentURL: parent,
                fileManager: fileManager
            ), !excludingLeaseIDs.contains(marker.leaseID) {
                try removeCompletedLease(
                    at: child,
                    trustedParentURL: parent,
                    expectedMarker: marker,
                    fileManager: fileManager
                )
                removed += 1
                continue
            }
            if let marker = try? loadBuildingMarker(
                at: child,
                trustedParentURL: parent,
                fileManager: fileManager
            ), !excludingLeaseIDs.contains(marker.leaseID) {
                try removeBuildingLease(
                    at: child,
                    trustedParentURL: parent,
                    expectedMarker: marker,
                    fileManager: fileManager
                )
                removed += 1
                continue
            }
            // A process can die after mkdir but before the first marker
            // write. Only the exact private staging-name grammar and an empty
            // real directory qualify for markerless recovery. `rmdir` never
            // follows a replacement symlink and refuses a directory that
            // gained content after the emptiness check.
            if isRecognizedEmptyStagingDirectory(
                child,
                fileManager: fileManager
            ) {
                guard rmdir(child.path) == 0 else {
                    if errno == ENOENT { continue }
                    throw GameContentExecutionLeaseError.cleanupFailed(
                        child.lastPathComponent,
                        Int(errno)
                    )
                }
                removed += 1
            }
        }
        return removed
    }

    /// Non-content-hashing admission check. The witness binds every relative
    /// path, inode, type, size, ctime, permissions and immutable flag recorded
    /// after the sealed tree was moved into its final location.
    public func hasIntactSeal(
        fileManager: FileManager = .default
    ) -> Bool {
        guard let marker = try? Self.loadCompletedMarker(
            at: leaseDirectoryURL,
            trustedParentURL: leaseDirectoryURL.deletingLastPathComponent(),
            fileManager: fileManager
        ), marker == Marker(
            schemaVersion: schemaVersion,
            leaseID: leaseID,
            leaseDirectoryName: leaseDirectoryURL.lastPathComponent,
            gameRootRelativePath: "Game",
            identityAlgorithm: identity.algorithm,
            identityDigest: identity.digest,
            sealWitnessAlgorithm: Self.sealWitnessAlgorithm,
            sealWitnessDigest: sealWitnessDigest
        ), let currentWitness = try? Self.sealWitness(
            at: gameRootURL,
            fileManager: fileManager
        ) else {
            return false
        }
        return currentWitness == sealWitnessDigest
    }

    private struct Marker: Codable, Equatable {
        let schemaVersion: Int
        let leaseID: UUID
        let leaseDirectoryName: String
        let gameRootRelativePath: String
        let identityAlgorithm: String
        let identityDigest: String
        let sealWitnessAlgorithm: String
        let sealWitnessDigest: String
    }

    private struct BuildingMarker: Codable, Equatable {
        let schemaVersion: Int
        let leaseID: UUID
        let finalDirectoryName: String
    }

    private struct TreeEntry {
        let url: URL
        let relativePath: String
        let status: stat
    }

    private static func copyTree(
        from sourceDirectory: URL,
        to destinationDirectory: URL,
        components: [String],
        fileManager: FileManager
    ) throws {
        let children = try fileManager.contentsOfDirectory(
            at: sourceDirectory,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey
            ],
            options: []
        ).sorted {
            $0.lastPathComponent.precomposedStringWithCanonicalMapping <
                $1.lastPathComponent.precomposedStringWithCanonicalMapping
        }

        for source in children {
            try Task.checkCancellation()
            let childComponents = components + [source.lastPathComponent]
            if GameContentIdentity.shouldExcludeFromIdentity(childComponents) {
                continue
            }
            let relativePath = childComponents.joined(separator: "/")
            let values = try source.resourceValues(
                forKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ]
            )
            guard values.isSymbolicLink != true else {
                throw GameContentIdentityError.symbolicLinkRejected(relativePath)
            }
            let destination = destinationDirectory.appendingPathComponent(
                source.lastPathComponent,
                isDirectory: values.isDirectory == true
            )
            if values.isDirectory == true {
                try fileManager.createDirectory(
                    at: destination,
                    withIntermediateDirectories: false,
                    attributes: [.posixPermissions: 0o700]
                )
                try copyTree(
                    from: source,
                    to: destination,
                    components: childComponents,
                    fileManager: fileManager
                )
            } else if values.isRegularFile == true {
                try cloneOrCopyFile(
                    from: source,
                    to: destination,
                    fileManager: fileManager
                )
            } else {
                throw GameContentIdentityError.unsupportedFileType(relativePath)
            }
        }
    }

    private static func cloneOrCopyFile(
        from source: URL,
        to destination: URL,
        fileManager: FileManager
    ) throws {
        if clonefile(source.path, destination.path, 0) == 0 {
            return
        }
        let cloneError = errno
        let fallbackErrors: Set<Int32> = [
            EXDEV, ENOTSUP, EOPNOTSUPP, EINVAL
        ]
        guard fallbackErrors.contains(cloneError) else {
            throw GameContentExecutionLeaseError.copyFailed(
                source.lastPathComponent,
                Int(cloneError)
            )
        }
        do {
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            throw GameContentExecutionLeaseError.copyFailed(
                source.lastPathComponent,
                (error as NSError).code
            )
        }
    }

    private static func encoded<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    private static func sealTree(
        at root: URL,
        fileManager: FileManager
    ) throws {
        let descendants = try descendantURLs(
            at: root,
            fileManager: fileManager
        )
        for url in descendants.reversed() + [root] {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            let original = (attributes[.posixPermissions] as? NSNumber)?
                .uint16Value ?? 0o700
            let isDirectory = (attributes[.type] as? FileAttributeType) ==
                .typeDirectory
            let sealedPermissions: UInt16
            if isDirectory {
                sealedPermissions = (original & 0o555) | 0o500
            } else {
                sealedPermissions = (original & 0o555) | 0o400
            }
            try fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: sealedPermissions)],
                ofItemAtPath: url.path
            )
            guard chflags(url.path, UInt32(UF_IMMUTABLE)) == 0 else {
                throw GameContentExecutionLeaseError.sealFailed(
                    url.lastPathComponent,
                    Int(errno)
                )
            }
        }
    }

    private static func sealWitness(
        at root: URL,
        fileManager: FileManager
    ) throws -> String {
        let entries = try validatedTreeEntries(
            at: root,
            requiresSeal: true,
            fileManager: fileManager
        )
        var hasher = SHA256()
        appendWitnessField(sealWitnessAlgorithm, to: &hasher)
        appendWitnessField(String(entries.count), to: &hasher)
        for entry in entries.sorted(by: {
            $0.relativePath.precomposedStringWithCanonicalMapping <
                $1.relativePath.precomposedStringWithCanonicalMapping
        }) {
            let status = entry.status
            appendWitnessField(
                entry.relativePath.precomposedStringWithCanonicalMapping,
                to: &hasher
            )
            appendWitnessField(
                status.st_mode & S_IFMT == S_IFDIR ? "directory" : "file",
                to: &hasher
            )
            appendWitnessField(String(status.st_dev), to: &hasher)
            appendWitnessField(String(status.st_ino), to: &hasher)
            appendWitnessField(String(status.st_size), to: &hasher)
            appendWitnessField(
                String(status.st_mode & (S_IFMT | 0o7777)),
                to: &hasher
            )
            appendWitnessField(String(status.st_flags), to: &hasher)
            appendWitnessField(
                String(status.st_ctimespec.tv_sec),
                to: &hasher
            )
            appendWitnessField(
                String(status.st_ctimespec.tv_nsec),
                to: &hasher
            )
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func appendWitnessField(
        _ value: String,
        to hasher: inout SHA256
    ) {
        let data = Data(value.utf8)
        var count = UInt64(data.count).bigEndian
        withUnsafeBytes(of: &count) {
            hasher.update(data: Data($0))
        }
        hasher.update(data: data)
    }

    private static func clearSealRecursively(
        at root: URL,
        fileManager: FileManager
    ) throws {
        let entries = try validatedTreeEntries(
            at: root,
            requiresSeal: false,
            fileManager: fileManager
        )
        for entry in entries {
            let isDirectory = entry.status.st_mode & S_IFMT == S_IFDIR
            let flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW |
                (isDirectory ? O_DIRECTORY : 0)
            let descriptor = open(entry.url.path, flags)
            guard descriptor >= 0 else {
                throw GameContentExecutionLeaseError.cleanupFailed(
                    entry.relativePath,
                    Int(errno)
                )
            }
            defer { close(descriptor) }
            var openedStatus = stat()
            guard fstat(descriptor, &openedStatus) == 0,
                  openedStatus.st_dev == entry.status.st_dev,
                  openedStatus.st_ino == entry.status.st_ino,
                  fchflags(descriptor, 0) == 0,
                  fchmod(
                      descriptor,
                      mode_t(isDirectory ? 0o700 : 0o600)
                  ) == 0 else {
                throw GameContentExecutionLeaseError.cleanupFailed(
                    entry.relativePath,
                    Int(errno)
                )
            }
        }
    }

    private static func validatedTreeEntries(
        at root: URL,
        requiresSeal: Bool,
        fileManager: FileManager
    ) throws -> [TreeEntry] {
        let standardizedRoot = root.standardizedFileURL
        var urls = [standardizedRoot]
        urls.append(contentsOf: try descendantURLs(
            at: standardizedRoot,
            fileManager: fileManager
        ))
        var entries: [TreeEntry] = []
        for url in urls {
            // FileManager may enumerate `/private/var/...` for a root supplied
            // through `/var/...`. Use one standardized URL for containment,
            // lstat, relative paths and the retained descriptor target; mixing
            // the normalized containment check with the raw path rejects a
            // valid lease and can also make later inode checks address a
            // different spelling of the tree.
            let normalizedURL = url.standardizedFileURL
            guard isSameOrDescendant(normalizedURL, of: standardizedRoot) else {
                throw GameContentExecutionLeaseError.invalidLeaseTree
            }
            var status = stat()
            guard lstat(normalizedURL.path, &status) == 0,
                  status.st_mode & S_IFMT == S_IFDIR ||
                    status.st_mode & S_IFMT == S_IFREG else {
                throw GameContentExecutionLeaseError.invalidLeaseTree
            }
            if requiresSeal {
                guard status.st_mode & 0o222 == 0,
                      UInt32(status.st_flags) &
                        UInt32(UF_IMMUTABLE) != 0 else {
                    throw GameContentExecutionLeaseError.invalidLeaseSeal
                }
            }
            let relativePath: String
            if normalizedURL == standardizedRoot {
                relativePath = "."
            } else {
                let prefix = standardizedRoot.path.hasSuffix("/")
                    ? standardizedRoot.path
                    : standardizedRoot.path + "/"
                guard normalizedURL.path.hasPrefix(prefix) else {
                    throw GameContentExecutionLeaseError.invalidLeaseTree
                }
                relativePath = String(
                    normalizedURL.path.dropFirst(prefix.count)
                )
            }
            entries.append(
                TreeEntry(
                    url: normalizedURL,
                    relativePath: relativePath,
                    status: status
                )
            )
        }
        return entries.sorted {
            let leftDepth = $0.url.pathComponents.count
            let rightDepth = $1.url.pathComponents.count
            if leftDepth != rightDepth {
                return leftDepth > rightDepth
            }
            return $0.url.path > $1.url.path
        }
    }

    private static func descendantURLs(
        at root: URL,
        fileManager: FileManager
    ) throws -> [URL] {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [],
            errorHandler: nil
        ) else {
            return []
        }
        var result: [URL] = []
        for case let url as URL in enumerator {
            result.append(url)
        }
        return result.sorted {
            let leftDepth = $0.pathComponents.count
            let rightDepth = $1.pathComponents.count
            if leftDepth != rightDepth {
                return leftDepth < rightDepth
            }
            return $0.path < $1.path
        }
    }

    private static func loadCompletedMarker(
        at leaseDirectoryURL: URL,
        trustedParentURL: URL,
        fileManager: FileManager
    ) throws -> Marker {
        let leaseDirectory = leaseDirectoryURL.standardizedFileURL
        let parent = trustedParentURL.standardizedFileURL
        guard leaseDirectory.deletingLastPathComponent() == parent,
              isRealDirectory(parent),
              isRealDirectory(leaseDirectory) else {
            throw GameContentExecutionLeaseError.invalidLeaseParent
        }
        let markerURL = leaseDirectory.appendingPathComponent(
            markerFilename,
            isDirectory: false
        )
        guard isRealRegularFile(markerURL),
              let data = try? Data(
                  contentsOf: markerURL,
                  options: .mappedIfSafe
              ),
              let marker = try? JSONDecoder().decode(
                  Marker.self,
                  from: data
              ),
              marker.schemaVersion == schemaVersion,
              marker.leaseDirectoryName ==
                leaseDirectory.lastPathComponent,
              marker.gameRootRelativePath == "Game",
              marker.identityAlgorithm ==
                GameContentIdentity.algorithm,
              isSHA256(marker.identityDigest),
              marker.sealWitnessAlgorithm == sealWitnessAlgorithm,
              isSHA256(marker.sealWitnessDigest) else {
            throw GameContentExecutionLeaseError.invalidLeaseMarker
        }
        return marker
    }

    private static func loadBuildingMarker(
        at leaseDirectoryURL: URL,
        trustedParentURL: URL,
        fileManager: FileManager
    ) throws -> BuildingMarker {
        let leaseDirectory = leaseDirectoryURL.standardizedFileURL
        let parent = trustedParentURL.standardizedFileURL
        guard leaseDirectory.deletingLastPathComponent() == parent,
              isRealDirectory(parent),
              isRealDirectory(leaseDirectory) else {
            throw GameContentExecutionLeaseError.invalidLeaseParent
        }
        let markerURL = leaseDirectory.appendingPathComponent(
            buildingMarkerFilename,
            isDirectory: false
        )
        guard isRealRegularFile(markerURL),
              let data = try? Data(contentsOf: markerURL),
              let marker = try? JSONDecoder().decode(
                  BuildingMarker.self,
                  from: data
              ),
              marker.schemaVersion == schemaVersion,
              isSafeDirectoryName(marker.finalDirectoryName),
              leaseDirectory.lastPathComponent ==
                marker.finalDirectoryName ||
                leaseDirectory.lastPathComponent ==
                ".\(marker.finalDirectoryName).partial-\(marker.leaseID.uuidString.lowercased())"
        else {
            throw GameContentExecutionLeaseError.invalidLeaseMarker
        }
        return marker
    }

    private static func removeCompletedLease(
        at leaseDirectoryURL: URL,
        trustedParentURL: URL,
        expectedMarker: Marker,
        fileManager: FileManager
    ) throws {
        let marker = try loadCompletedMarker(
            at: leaseDirectoryURL,
            trustedParentURL: trustedParentURL,
            fileManager: fileManager
        )
        guard marker == expectedMarker else {
            throw GameContentExecutionLeaseError.invalidLeaseMarker
        }
        var leaseStatus = stat()
        guard lstat(leaseDirectoryURL.path, &leaseStatus) == 0,
              leaseStatus.st_mode & S_IFMT == S_IFDIR else {
            throw GameContentExecutionLeaseError.invalidLeaseTree
        }
        let gameRoot = leaseDirectoryURL.appendingPathComponent(
            marker.gameRootRelativePath,
            isDirectory: true
        )
        try clearSealRecursively(
            at: gameRoot,
            fileManager: fileManager
        )
        try removeDirectoryTreeByDescriptor(
            at: leaseDirectoryURL,
            trustedParentURL: trustedParentURL,
            expectedRootStatus: leaseStatus
        )
    }

    private static func removeBuildingLease(
        at leaseDirectoryURL: URL,
        trustedParentURL: URL,
        expectedMarker: BuildingMarker? = nil,
        fileManager: FileManager
    ) throws {
        let marker = try loadBuildingMarker(
            at: leaseDirectoryURL,
            trustedParentURL: trustedParentURL,
            fileManager: fileManager
        )
        if let expectedMarker, marker != expectedMarker {
            throw GameContentExecutionLeaseError.invalidLeaseMarker
        }
        var leaseStatus = stat()
        guard lstat(leaseDirectoryURL.path, &leaseStatus) == 0,
              leaseStatus.st_mode & S_IFMT == S_IFDIR else {
            throw GameContentExecutionLeaseError.invalidLeaseTree
        }
        let gameRoot = leaseDirectoryURL.appendingPathComponent(
            "Game",
            isDirectory: true
        )
        var gameStatus = stat()
        if lstat(gameRoot.path, &gameStatus) == 0 {
            try clearSealRecursively(
                at: gameRoot,
                fileManager: fileManager
            )
        } else if errno != ENOENT {
            throw GameContentExecutionLeaseError.cleanupFailed(
                "Game",
                Int(errno)
            )
        }
        try removeDirectoryTreeByDescriptor(
            at: leaseDirectoryURL,
            trustedParentURL: trustedParentURL,
            expectedRootStatus: leaseStatus
        )
    }

    /// Deletes through directory descriptors instead of handing a mutable path
    /// to a recursive filesystem API. The lease root and every descendant are
    /// rechecked by device/inode immediately before `unlinkat`; a substituted
    /// non-empty directory can therefore never become a new recursive target.
    private static func removeDirectoryTreeByDescriptor(
        at leaseDirectoryURL: URL,
        trustedParentURL: URL,
        expectedRootStatus: stat
    ) throws {
        let parent = trustedParentURL.standardizedFileURL
        let leaseDirectory = leaseDirectoryURL.standardizedFileURL
        guard leaseDirectory.deletingLastPathComponent() == parent,
              isSafeDirectoryName(leaseDirectory.lastPathComponent) else {
            throw GameContentExecutionLeaseError.invalidLeaseParent
        }

        let parentDescriptor = open(
            parent.path,
            O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
        )
        guard parentDescriptor >= 0 else {
            throw GameContentExecutionLeaseError.cleanupFailed(
                parent.lastPathComponent,
                Int(errno)
            )
        }
        defer { close(parentDescriptor) }

        var openedParentStatus = stat()
        var namedParentStatus = stat()
        guard fstat(parentDescriptor, &openedParentStatus) == 0,
              lstat(parent.path, &namedParentStatus) == 0,
              sameFilesystemObject(
                  openedParentStatus,
                  namedParentStatus
              ) else {
            throw GameContentExecutionLeaseError.invalidLeaseParent
        }

        let rootDescriptor = leaseDirectory.lastPathComponent.withCString {
            openat(
                parentDescriptor,
                $0,
                O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
            )
        }
        guard rootDescriptor >= 0 else {
            throw GameContentExecutionLeaseError.cleanupFailed(
                leaseDirectory.lastPathComponent,
                Int(errno)
            )
        }
        var shouldCloseRoot = true
        defer {
            if shouldCloseRoot {
                close(rootDescriptor)
            }
        }

        var openedRootStatus = stat()
        guard fstat(rootDescriptor, &openedRootStatus) == 0,
              sameFilesystemObject(
                  openedRootStatus,
                  expectedRootStatus
              ) else {
            throw GameContentExecutionLeaseError.invalidLeaseTree
        }
        try removeDirectoryContents(
            descriptor: rootDescriptor,
            relativePath: leaseDirectory.lastPathComponent
        )

        var namedRootStatus = stat()
        let rootStillMatches = leaseDirectory.lastPathComponent.withCString {
            fstatat(
                parentDescriptor,
                $0,
                &namedRootStatus,
                AT_SYMLINK_NOFOLLOW
            )
        } == 0 && sameFilesystemObject(
            namedRootStatus,
            openedRootStatus
        )
        guard rootStillMatches else {
            throw GameContentExecutionLeaseError.invalidLeaseTree
        }

        close(rootDescriptor)
        shouldCloseRoot = false
        let removalResult = leaseDirectory.lastPathComponent.withCString {
            unlinkat(parentDescriptor, $0, AT_REMOVEDIR)
        }
        guard removalResult == 0 else {
            throw GameContentExecutionLeaseError.cleanupFailed(
                leaseDirectory.lastPathComponent,
                Int(errno)
            )
        }
    }

    private static func removeDirectoryContents(
        descriptor: Int32,
        relativePath: String
    ) throws {
        let duplicate = dup(descriptor)
        guard duplicate >= 0 else {
            throw GameContentExecutionLeaseError.cleanupFailed(
                relativePath,
                Int(errno)
            )
        }
        guard let stream = fdopendir(duplicate) else {
            let code = errno
            close(duplicate)
            throw GameContentExecutionLeaseError.cleanupFailed(
                relativePath,
                Int(code)
            )
        }
        var names: [String] = []
        errno = 0
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(
                    to: CChar.self,
                    capacity: Int(MAXNAMLEN) + 1
                ) {
                    String(cString: $0)
                }
            }
            if name != ".", name != ".." {
                names.append(name)
            }
            errno = 0
        }
        let readError = errno
        closedir(stream)
        guard readError == 0 else {
            throw GameContentExecutionLeaseError.cleanupFailed(
                relativePath,
                Int(readError)
            )
        }

        for name in names.sorted() {
            guard isSafeDirectoryName(name) else {
                throw GameContentExecutionLeaseError.invalidLeaseTree
            }
            let childPath = relativePath + "/" + name
            var namedStatus = stat()
            let statusResult = name.withCString {
                fstatat(
                    descriptor,
                    $0,
                    &namedStatus,
                    AT_SYMLINK_NOFOLLOW
                )
            }
            guard statusResult == 0 else {
                throw GameContentExecutionLeaseError.cleanupFailed(
                    childPath,
                    Int(errno)
                )
            }
            let kind = namedStatus.st_mode & S_IFMT
            guard kind == S_IFDIR || kind == S_IFREG else {
                throw GameContentExecutionLeaseError.invalidLeaseTree
            }
            let flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW |
                (kind == S_IFDIR ? O_DIRECTORY : 0)
            let childDescriptor = name.withCString {
                openat(descriptor, $0, flags)
            }
            guard childDescriptor >= 0 else {
                throw GameContentExecutionLeaseError.cleanupFailed(
                    childPath,
                    Int(errno)
                )
            }
            var openedStatus = stat()
            guard fstat(childDescriptor, &openedStatus) == 0 else {
                let code = errno
                close(childDescriptor)
                throw GameContentExecutionLeaseError.cleanupFailed(
                    childPath,
                    Int(code)
                )
            }
            guard sameFilesystemObject(openedStatus, namedStatus) else {
                close(childDescriptor)
                throw GameContentExecutionLeaseError.invalidLeaseTree
            }
            if kind == S_IFDIR {
                do {
                    try removeDirectoryContents(
                        descriptor: childDescriptor,
                        relativePath: childPath
                    )
                } catch {
                    close(childDescriptor)
                    throw error
                }
            }

            var finalStatus = stat()
            let finalMatches = name.withCString {
                fstatat(
                    descriptor,
                    $0,
                    &finalStatus,
                    AT_SYMLINK_NOFOLLOW
                )
            } == 0 && sameFilesystemObject(
                finalStatus,
                openedStatus
            )
            close(childDescriptor)
            guard finalMatches else {
                throw GameContentExecutionLeaseError.invalidLeaseTree
            }
            let removalResult = name.withCString {
                unlinkat(
                    descriptor,
                    $0,
                    kind == S_IFDIR ? AT_REMOVEDIR : 0
                )
            }
            guard removalResult == 0 else {
                throw GameContentExecutionLeaseError.cleanupFailed(
                    childPath,
                    Int(errno)
                )
            }
        }
    }

    private static func sameFilesystemObject(
        _ left: stat,
        _ right: stat
    ) -> Bool {
        left.st_dev == right.st_dev &&
            left.st_ino == right.st_ino &&
            (left.st_mode & S_IFMT) == (right.st_mode & S_IFMT)
    }

    private static func isRealDirectory(_ url: URL) -> Bool {
        var status = stat()
        return lstat(url.path, &status) == 0 &&
            status.st_mode & S_IFMT == S_IFDIR
    }

    private static func isRealRegularFile(_ url: URL) -> Bool {
        var status = stat()
        return lstat(url.path, &status) == 0 &&
            status.st_mode & S_IFMT == S_IFREG
    }

    private static func isSafeDirectoryName(_ value: String) -> Bool {
        !value.isEmpty &&
            value != "." &&
            value != ".." &&
            !value.contains("/") &&
            !value.contains("\0")
    }

    private static func isRecognizedEmptyStagingDirectory(
        _ directory: URL,
        fileManager: FileManager
    ) -> Bool {
        let name = directory.lastPathComponent
        guard name.first == ".",
              let separator = name.range(
                  of: ".partial-",
                  options: .backwards
              ),
              separator.lowerBound > name.index(after: name.startIndex)
        else {
            return false
        }
        let finalName = String(
            name[name.index(after: name.startIndex)..<separator.lowerBound]
        )
        let identifier = String(name[separator.upperBound...])
        guard isSafeDirectoryName(finalName),
              let uuid = UUID(uuidString: identifier),
              uuid.uuidString.lowercased() == identifier,
              isRealDirectory(directory),
              let contents = try? fileManager.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: nil,
                  options: []
              ),
              contents.isEmpty else {
            return false
        }
        return true
    }

    private static func isSameOrDescendant(
        _ candidate: URL,
        of root: URL
    ) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let candidatePath = candidate.standardizedFileURL.path
        return candidatePath == rootPath ||
            candidatePath.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102)
        }
    }
}

public enum GameContentExecutionLeaseError: LocalizedError, Equatable, Sendable {
    case invalidSourceDirectory
    case overlappingSourceAndLease
    case destinationAlreadyExists
    case invalidLeaseParent
    case copyFailed(String, Int)
    case sealFailed(String, Int)
    case invalidLeaseMarker
    case invalidLeaseTree
    case invalidLeaseSeal
    case cleanupFailed(String, Int)

    public var errorDescription: String? {
        switch self {
        case .invalidSourceDirectory:
            return "No se puede crear un lease desde una carpeta de juego no válida."
        case .overlappingSourceAndLease:
            return "La copia de ejecución no puede quedar dentro del árbol de origen."
        case .destinationAlreadyExists:
            return "La carpeta privada de ejecución ya existe."
        case .invalidLeaseParent:
            return "La carpeta contenedora del lease no es un directorio local de confianza."
        case let .copyFailed(name, code):
            return "No se ha podido copiar \(name) a la raíz privada (errno \(code))."
        case let .sealFailed(name, code):
            return "No se ha podido sellar \(name) como inmutable (errno \(code))."
        case .invalidLeaseMarker:
            return "La carpeta indicada no es un lease de contenido válido."
        case .invalidLeaseTree:
            return "El árbol privado contiene una ruta o un tipo de archivo no permitido."
        case .invalidLeaseSeal:
            return "El sello inmutable del árbol privado ya no está intacto."
        case let .cleanupFailed(name, code):
            return "No se ha podido liberar de forma segura \(name) (errno \(code))."
        }
    }
}

public enum GameContentIdentityError: LocalizedError, Equatable, Sendable {
    case invalidGameDirectory
    case noReadableIdentityFiles
    case symbolicLinkRejected(String)
    case unsupportedFileType(String)
    case duplicateCanonicalPath(String)
    case unreadableFile(String)

    public var errorDescription: String? {
        switch self {
        case .invalidGameDirectory:
            return "La carpeta del juego no es un directorio local válido."
        case .noReadableIdentityFiles:
            return "No hay archivos legibles para identificar el juego."
        case let .symbolicLinkRejected(path):
            return "La identidad del juego no admite enlaces simbólicos: \(path)."
        case let .unsupportedFileType(path):
            return "La identidad del juego no admite el tipo de archivo de \(path)."
        case let .duplicateCanonicalPath(path):
            return "La ruta \(path) colisiona por mayúsculas, minúsculas o Unicode."
        case let .unreadableFile(path):
            return "No se ha podido leer \(path) para identificar el juego."
        }
    }
}
