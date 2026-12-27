import CryptoKit
import Foundation
import PlayerCore

public enum GameImportError: LocalizedError, Sendable {
    case sourceMissing
    case destinationExists
    case invalidRelativePath(String)
    case symbolicLinkEscapesRoot(String)
    case sourceChangedDuringCopy
    case invalidEntrypoint(String)
    case insufficientSpace(required: Int64, available: Int64)
    case manifestPublicationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sourceMissing: "No se encuentra la carpeta del juego."
        case .destinationExists: "Ya existe un juego importado con ese UUID; no se ha sobrescrito."
        case let .invalidRelativePath(path): "La importación contiene una ruta no segura: \(path)"
        case let .symbolicLinkEscapesRoot(path): "La importación contiene un enlace que sale de la carpeta: \(path)"
        case .sourceChangedDuringCopy: "El juego original cambió mientras se estaba importando."
        case let .invalidEntrypoint(path): "Falta o no se puede leer el entrypoint requerido: \(path)"
        case let .insufficientSpace(required, available): "Espacio insuficiente (necesarios \(required) bytes, disponibles \(available))."
        case let .manifestPublicationFailed(reason): "No se pudo publicar el manifiesto de importación: \(reason)"
        }
    }
}

public struct GameImportProgress: Sendable, Hashable {
    public enum Phase: String, Sendable {
        case inventory
        case copying
        case validating
        case publishing
    }

    public var phase: Phase
    public var completedBytes: Int64
    public var totalBytes: Int64

    public init(phase: Phase, completedBytes: Int64 = 0, totalBytes: Int64 = 0) {
        self.phase = phase
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
    }
}

struct ImportedGamePublication: Sendable {
    let rootURL: URL
    let detected: DetectedGame
    let manifest: GameImportManifest
}

struct StagedGameImporter {
    typealias ProgressHandler = @Sendable (GameImportProgress) -> Void

    let appPaths: AppPaths
    var fileManager: FileManager = .default

    func importCopy(
        from sourceURL: URL,
        gameID: UUID,
        progress: ProgressHandler? = nil
    ) throws -> ImportedGamePublication {
        guard fileManager.fileExists(atPath: sourceURL.path) else { throw GameImportError.sourceMissing }
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let transactionID = UUID()
        let importsRoot = try appPaths.importsDirectoryURL
        let stagingRoot = importsRoot.appendingPathComponent(".staging", isDirectory: true)
        try cleanupStaleTransactions(in: stagingRoot)
        let stagingTransaction = stagingRoot
            .appendingPathComponent(transactionID.uuidString, isDirectory: true)
        let stagedGame = stagingTransaction.appendingPathComponent("Game", isDirectory: true)
        let destination = importsRoot.appendingPathComponent(gameID.uuidString, isDirectory: true)
        guard !fileManager.fileExists(atPath: destination.path) else {
            throw GameImportError.destinationExists
        }

        do {
            progress?(GameImportProgress(phase: .inventory))
            let sourceInventory = try inventory(root: sourceURL)
            let available = GameImportSpace.available(at: importsRoot) ?? Int64.max
            guard available >= sourceInventory.totalByteCount else {
                throw GameImportError.insufficientSpace(
                    required: sourceInventory.totalByteCount,
                    available: available
                )
            }
            try Task.checkCancellation()
            try fileManager.createDirectory(at: stagingTransaction, withIntermediateDirectories: true)
            progress?(GameImportProgress(
                phase: .copying,
                completedBytes: 0,
                totalBytes: sourceInventory.totalByteCount
            ))
            try fileManager.createDirectory(at: stagedGame, withIntermediateDirectories: true)
            for directory in sourceInventory.directories {
                try Task.checkCancellation()
                try fileManager.createDirectory(
                    at: stagedGame.appendingPathComponent(directory, isDirectory: true),
                    withIntermediateDirectories: true
                )
            }
            var copiedBytes: Int64 = 0
            var lastReportedBytes: Int64 = 0
            let reportingStride = max(
                1,
                min(16 * 1_024 * 1_024, max(1, sourceInventory.totalByteCount / 100))
            )
            for file in sourceInventory.files {
                try Task.checkCancellation()
                let source = sourceURL.appendingPathComponent(file.relativePath)
                let destinationFile = stagedGame.appendingPathComponent(file.relativePath)
                try fileManager.createDirectory(
                    at: destinationFile.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if let linkDestination = file.symbolicLinkDestination {
                    try fileManager.createSymbolicLink(
                        atPath: destinationFile.path,
                        withDestinationPath: linkDestination
                    )
                } else {
                    try fileManager.copyItem(at: source, to: destinationFile)
                }
                copiedBytes += file.byteCount
                if copiedBytes == sourceInventory.totalByteCount ||
                    copiedBytes - lastReportedBytes >= reportingStride {
                    lastReportedBytes = copiedBytes
                    progress?(GameImportProgress(
                        phase: .copying,
                        completedBytes: copiedBytes,
                        totalBytes: sourceInventory.totalByteCount
                    ))
                }
            }
            try Task.checkCancellation()

            progress?(GameImportProgress(
                phase: .validating,
                completedBytes: sourceInventory.totalByteCount,
                totalBytes: sourceInventory.totalByteCount
            ))
            let stagedInventory = try inventory(root: stagedGame)
            let sourceAfterCopy = try inventory(root: sourceURL)
            guard stagedInventory == sourceInventory, sourceAfterCopy == sourceInventory else {
                throw GameImportError.sourceChangedDuringCopy
            }
            let stagedDetection = try EngineDetector.detectGame(at: stagedGame)
            if let entrypoint = stagedDetection.entrypointURL,
               (!fileManager.fileExists(atPath: entrypoint.path) || !fileManager.isReadableFile(atPath: entrypoint.path)) {
                throw GameImportError.invalidEntrypoint(entrypoint.lastPathComponent)
            }
            let manifest = GameImportManifest(
                transactionID: transactionID,
                gameID: gameID,
                engine: stagedDetection.engine,
                files: stagedInventory.files,
                totalByteCount: stagedInventory.totalByteCount,
                contentFingerprint: stagedInventory.contentFingerprint
            )
            progress?(GameImportProgress(
                phase: .publishing,
                completedBytes: sourceInventory.totalByteCount,
                totalBytes: sourceInventory.totalByteCount
            ))
            try fileManager.moveItem(at: stagedGame, to: destination)
            do {
                try saveManifest(manifest)
            } catch {
                try? fileManager.removeItem(at: destination)
                try preserveFailure(
                    at: stagingTransaction,
                    transactionID: transactionID,
                    message: error.localizedDescription
                )
                throw GameImportError.manifestPublicationFailed(error.localizedDescription)
            }
            try? fileManager.removeItem(at: stagingTransaction)
            // A game without a title of its own would be named after the
            // private staging folder; it takes its source folder's name then.
            let declaresTitle = stagedDetection.title != stagedGame.lastPathComponent
                && !stagedDetection.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let publishedDetection = rebasedDetection(
                stagedDetection,
                from: stagedGame,
                to: destination,
                sourceTitle: declaresTitle ? stagedDetection.title : sourceURL.lastPathComponent
            )
            return ImportedGamePublication(
                rootURL: destination,
                detected: publishedDetection,
                manifest: manifest
            )
        } catch {
            if fileManager.fileExists(atPath: stagedGame.path) {
                try? fileManager.removeItem(at: stagedGame)
            }
            if (try? fileManager.contentsOfDirectory(atPath: stagingTransaction.path).isEmpty) == true {
                try? fileManager.removeItem(at: stagingTransaction)
            }
            throw error
        }
    }

    /// `EngineDetector` deliberately validates the staged copy. Once that
    /// directory is atomically moved, however, none of the URLs returned from
    /// the detector may continue to reference staging, and the private
    /// `Game`/UUID directory names must not become the game's title.
    private func rebasedDetection(
        _ detected: DetectedGame,
        from stagedRoot: URL,
        to publishedRoot: URL,
        sourceTitle: String
    ) -> DetectedGame {
        func rebase(_ url: URL?) -> URL? {
            guard let url else { return nil }
            let rootPath = stagedRoot.standardizedFileURL.path
            let itemPath = url.standardizedFileURL.path
            guard itemPath == rootPath || itemPath.hasPrefix(rootPath + "/") else {
                return url
            }
            let relativePath = itemPath == rootPath
                ? ""
                : String(itemPath.dropFirst(rootPath.count + 1))
            return relativePath.isEmpty
                ? publishedRoot
                : publishedRoot.appendingPathComponent(relativePath)
        }

        return DetectedGame(
            title: sourceTitle,
            engine: detected.engine,
            runtimeKind: detected.runtimeKind,
            rootURL: publishedRoot,
            entrypointURL: rebase(detected.entrypointURL),
            version: detected.version,
            iconURL: rebase(detected.iconURL),
            pokemonEssentialsLikely: detected.pokemonEssentialsLikely,
            bundledRubyVersion: detected.bundledRubyVersion,
            bundledRubyLibraryURL: rebase(detected.bundledRubyLibraryURL),
            recommendedRubyVersion: detected.recommendedRubyVersion,
            runtimeRecommendationReason: detected.runtimeRecommendationReason
        )
    }

    func saveManifest(_ manifest: GameImportManifest) throws {
        let manifestURL = try appPaths.importManifestsDirectoryURL
            .appendingPathComponent("\(manifest.gameID.uuidString).json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)
    }

    func loadManifest(gameID: UUID) throws -> GameImportManifest? {
        let url = try appPaths.importManifestsDirectoryURL
            .appendingPathComponent("\(gameID.uuidString).json")
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(GameImportManifest.self, from: Data(contentsOf: url))
    }

    func quickVerify(manifest: GameImportManifest, rootURL: URL) throws -> Bool {
        for keyFile in manifest.keyFiles {
            try Task.checkCancellation()
            let url = rootURL.appendingPathComponent(keyFile.relativePath)
            guard fileManager.fileExists(atPath: url.path) else { return false }
            if keyFile.symbolicLinkDestination != nil {
                let inventory = try inventory(root: rootURL)
                return inventory.files == manifest.files &&
                    inventory.totalByteCount == manifest.totalByteCount &&
                    inventory.contentFingerprint == manifest.contentFingerprint
            }
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard Int64(values.fileSize ?? -1) == keyFile.byteCount else { return false }
            let digest = Self.sha256(try Data(contentsOf: url, options: .mappedIfSafe))
            guard digest == keyFile.sha256 else { return false }
        }
        return true
    }

    private func inventory(root: URL) throws -> Inventory {
        let rootPath = root.standardizedFileURL.path
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else { throw GameImportError.sourceMissing }
        var files: [GameImportFileMetadata] = []
        var directories: [String] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try url.resourceValues(
                forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
            let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            try Self.validateRelativePath(relative)
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                let link = try fileManager.destinationOfSymbolicLink(atPath: url.path)
                let target = URL(fileURLWithPath: link, relativeTo: url.deletingLastPathComponent())
                    .standardizedFileURL
                guard Self.isContained(target, in: root) else {
                    throw GameImportError.symbolicLinkEscapesRoot(relative)
                }
                let data = try Data(contentsOf: target, options: .mappedIfSafe)
                files.append(GameImportFileMetadata(
                    relativePath: relative,
                    byteCount: Int64(data.count),
                    sha256: Self.sha256(data),
                    symbolicLinkDestination: link
                ))
            } else if values.isDirectory == true {
                directories.append(relative)
            } else if values.isRegularFile == true {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                files.append(GameImportFileMetadata(
                    relativePath: relative,
                    byteCount: Int64(values.fileSize ?? data.count),
                    sha256: Self.sha256(data)
                ))
            }
        }
        files.sort { $0.relativePath < $1.relativePath }
        directories.sort()
        return Inventory(files: files, directories: directories)
    }

    private func preserveFailure(at transactionURL: URL, transactionID: UUID, message: String) throws {
        try fileManager.createDirectory(at: transactionURL, withIntermediateDirectories: true)
        let payload: [String: String] = [
            "transactionID": transactionID.uuidString,
            "failedAt": ISO8601DateFormatter().string(from: Date()),
            "error": message
        ]
        try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            .write(to: transactionURL.appendingPathComponent("failure.json"), options: .atomic)
    }

    private func cleanupStaleTransactions(in stagingRoot: URL) throws {
        try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let candidates = try fileManager.contentsOfDirectory(
            at: stagingRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
        for candidate in candidates {
            guard UUID(uuidString: candidate.lastPathComponent) != nil else { continue }
            let values = try candidate.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            guard values.isDirectory == true,
                  let modified = values.contentModificationDate,
                  modified < cutoff else { continue }
            try fileManager.removeItem(at: candidate)
        }
    }

    private static func validateRelativePath(_ path: String) throws {
        let components = NSString(string: path).pathComponents
        guard !path.isEmpty, !path.hasPrefix("/"), !components.contains("..") else {
            throw GameImportError.invalidRelativePath(path)
        }
    }

    private static func isContained(_ candidate: URL, in root: URL) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let candidatePath = candidate.standardizedFileURL.path
        return candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/")
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private struct Inventory: Equatable {
        let files: [GameImportFileMetadata]
        let directories: [String]
        let totalByteCount: Int64
        let contentFingerprint: String

        init(files: [GameImportFileMetadata], directories: [String]) {
            self.files = files
            self.directories = directories
            totalByteCount = files.reduce(0) { $0 + $1.byteCount }
            let payload = files.reduce(into: Data()) { data, file in
                data.append(Data("\(file.relativePath)\0\(file.byteCount)\0\(file.sha256)\n".utf8))
            }
            contentFingerprint = StagedGameImporter.sha256(payload)
        }
    }
}
