import CryptoKit
import Darwin
import Foundation
import PlayerCore

public enum SaveBackupStoreError: LocalizedError, Sendable {
    case sourceMissing
    case sourceChangedDuringCopy
    case unsafeSymbolicLink(String)
    case invalidRelativePath(String)
    case insufficientSpace(required: Int64, available: Int64)
    case backupNotFound
    case corruptBackup(String)
    case gameIsRunning
    case wrongGame(expected: String, found: String)
    case destinationExists
    case invalidPackage

    public var errorDescription: String? {
        switch self {
        case .sourceMissing: "No existe la carpeta de partidas que se quiere copiar."
        case .sourceChangedDuringCopy: "La partida siguió cambiando durante tres intentos de copia."
        case let .unsafeSymbolicLink(path): "El enlace simbólico sale de la carpeta de partidas: \(path)"
        case let .invalidRelativePath(path): "La ruta no es segura: \(path)"
        case let .insufficientSpace(required, available): "Espacio insuficiente (necesarios \(required) bytes, disponibles \(available))."
        case .backupNotFound: "No se encontró la copia de partida."
        case let .corruptBackup(reason): "La copia no supera la verificación de integridad: \(reason)"
        case .gameIsRunning: "Hay que cerrar el juego de forma segura antes de restaurar."
        case let .wrongGame(expected, found): "La copia pertenece a otro juego (esperado \(expected), encontrado \(found))."
        case .destinationExists: "Ya existe un archivo o paquete con ese nombre."
        case .invalidPackage: "El paquete .rpgmrsave no es válido."
        }
    }
}

public struct SaveBackupProgress: Sendable, Hashable {
    public enum Phase: String, Sendable {
        case waitingForQuiet
        case preflight
        case copying
        case verifying
        case publishing
        case restoring
    }

    public var phase: Phase
    public var completedFiles: Int
    public var totalFiles: Int

    public init(phase: Phase, completedFiles: Int = 0, totalFiles: Int = 0) {
        self.phase = phase
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
    }
}

/// Whole-directory save backup manager shared by RGSS and MV/MZ on macOS.
/// Every publication is staged, hashed and atomically moved into place.
public actor SaveBackupStore {
    public typealias ProgressHandler = @Sendable (SaveBackupProgress) -> Void
    public static let automaticRetentionLimit = AutomaticSaveCopyRetention.limit
    public static let experimentalTurboRetentionLimit = 5
    public static let universalTurboRetentionLimit = 5

    private let appPaths: AppPaths
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(appPaths: AppPaths? = nil, fileManager: FileManager = .default) throws {
        self.appPaths = try appPaths ?? AppPaths()
        self.fileManager = fileManager
        encoder = JSONEncoder()
        decoder = JSONDecoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Foundation's plain `.iso8601` strategy drops sub-second precision.
        // Several verified per-launch backups can be published within one
        // second, so retaining the newest five requires a stable chronology.
        // Decode both the new fractional form and existing whole-second files.
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [
                .withInternetDateTime,
                .withFractionalSeconds
            ]
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [
                .withInternetDateTime,
                .withFractionalSeconds
            ]
            if let date = fractional.date(from: value) {
                return date
            }
            let wholeSeconds = ISO8601DateFormatter()
            wholeSeconds.formatOptions = [.withInternetDateTime]
            if let date = wholeSeconds.date(from: value) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Fecha ISO-8601 de backup no válida."
            )
        }
    }

    @discardableResult
    public func createBackup(
        gameID: UUID,
        gameFingerprint: String,
        gameTitle: String,
        engine: EngineKind,
        saveRoot: URL,
        kind: SaveBackupKind,
        displayName: String? = nil,
        progress: ProgressHandler? = nil
    ) async throws -> SaveBackupMetadata {
        guard Self.nodeExists(saveRoot, fileManager: fileManager) else {
            throw SaveBackupStoreError.sourceMissing
        }
        let gameRoot = try backupRoot(for: gameID)
        let stagingRoot = gameRoot.appendingPathComponent(".staging", isDirectory: true)
        try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        for attempt in 1...3 {
            try Task.checkCancellation()
            progress?(SaveBackupProgress(phase: .waitingForQuiet))
            let before = try Self.buildManifest(root: saveRoot, fileManager: fileManager)
            if kind == .automatic,
               let latest = try listBackups(for: gameID).first,
               latest.manifest.contentFingerprint == before.contentFingerprint {
                return latest
            }
            try preflight(requiredBytes: before.totalByteCount, destination: gameRoot)

            let backupID = UUID()
            let transactionRoot = stagingRoot.appendingPathComponent(backupID.uuidString, isDirectory: true)
            let stagedData = transactionRoot.appendingPathComponent("Data", isDirectory: true)
            do {
                try fileManager.createDirectory(at: stagedData, withIntermediateDirectories: true)
                progress?(SaveBackupProgress(phase: .copying, totalFiles: before.files.count))
                try Self.copyManifestFiles(
                    before.files,
                    from: saveRoot,
                    to: stagedData,
                    fileManager: fileManager,
                    progress: { completed in
                        progress?(SaveBackupProgress(
                            phase: .copying,
                            completedFiles: completed,
                            totalFiles: before.files.count
                        ))
                    }
                )
                try Task.checkCancellation()
                progress?(SaveBackupProgress(phase: .verifying, totalFiles: before.files.count))
                let staged = try Self.buildManifest(root: stagedData, fileManager: fileManager)
                let after = try Self.buildManifest(root: saveRoot, fileManager: fileManager)
                guard staged == before, after == before else {
                    try? fileManager.removeItem(at: transactionRoot)
                    if attempt < 3 {
                        try await Task.sleep(for: .milliseconds(350))
                        continue
                    }
                    throw SaveBackupStoreError.sourceChangedDuringCopy
                }

                let metadata = SaveBackupMetadata(
                    id: backupID,
                    gameID: gameID,
                    gameFingerprint: gameFingerprint,
                    gameTitle: gameTitle,
                    engine: engine,
                    kind: kind,
                    displayName: displayName ?? Self.defaultName(kind: kind),
                    integrityVerifiedAt: Date(),
                    manifest: staged
                )
                try encoder.encode(metadata).write(
                    to: transactionRoot.appendingPathComponent("metadata.json"),
                    options: .atomic
                )
                progress?(SaveBackupProgress(phase: .publishing, totalFiles: before.files.count))
                let published = gameRoot.appendingPathComponent(backupID.uuidString, isDirectory: true)
                guard !fileManager.fileExists(atPath: published.path) else {
                    throw SaveBackupStoreError.destinationExists
                }
                try fileManager.moveItem(at: transactionRoot, to: published)
                switch kind {
                case .automatic:
                    try enforceRetention(
                        gameID: gameID,
                        kind: .automatic,
                        keeping: Self.automaticRetentionLimit
                    )
                case .experimentalTurboSafety:
                    try enforceRetention(
                        gameID: gameID,
                        kind: .experimentalTurboSafety,
                        keeping: Self.experimentalTurboRetentionLimit
                    )
                case .universalTurboSafety:
                    try enforceRetention(
                        gameID: gameID,
                        kind: .universalTurboSafety,
                        keeping: Self.universalTurboRetentionLimit
                    )
                case .manual, .recovery, .imported:
                    break
                }
                return metadata
            } catch {
                try? fileManager.removeItem(at: transactionRoot)
                throw error
            }
        }
        throw SaveBackupStoreError.sourceChangedDuringCopy
    }

    /// An automatic copy, unless one of the copies already holds exactly these saves. Returns
    /// nil when there was nothing new to protect.
    @discardableResult
    public func createAutomaticIfNeeded(
        gameID: UUID,
        gameTitle: String,
        engine: EngineKind,
        saveRoot: URL,
        displayName: String? = nil,
        gameFingerprint: @Sendable () throws -> String
    ) async throws -> SaveBackupMetadata? {
        guard KeptSaves.lastSaved(in: saveRoot) != nil else { return nil }
        let signature = try SaveFolderSignature.quick(of: saveRoot)
        let coveredURL = try backupRoot(for: gameID).appendingPathComponent(".covered-saves")
        let copies = try listBackups(for: gameID)
        if let covered = try? String(contentsOf: coveredURL, encoding: .utf8),
           copies.contains(where: { covered == signature + $0.id.uuidString }) { return nil }
        let current = try Self.buildManifest(root: saveRoot, fileManager: fileManager)
        let covering = copies.first { $0.manifest.contentFingerprint == current.contentFingerprint }
        var created: SaveBackupMetadata?
        if covering == nil {
            created = try await createBackup(
                gameID: gameID,
                gameFingerprint: try gameFingerprint(),
                gameTitle: gameTitle,
                engine: engine,
                saveRoot: saveRoot,
                kind: .automatic,
                displayName: displayName
            )
        }
        // Only a shortcut for the next check: without it the saves are hashed again.
        if let copy = created ?? covering, try SaveFolderSignature.quick(of: saveRoot) == signature {
            try? Data((signature + copy.id.uuidString).utf8).write(to: coveredURL, options: .atomic)
        }
        return created
    }

    public func listBackups(for gameID: UUID) throws -> [SaveBackupMetadata] {
        let root = try backupRoot(for: gameID)
        let children = try fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        return children.compactMap { child -> SaveBackupMetadata? in
            guard child.lastPathComponent != ".staging" else { return nil }
            return try? decoder.decode(
                SaveBackupMetadata.self,
                from: Data(contentsOf: child.appendingPathComponent("metadata.json"))
            )
        }.sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    public func verifyBackup(gameID: UUID, backupID: UUID) throws -> SaveBackupMetadata {
        let root = try backupURL(gameID: gameID, backupID: backupID)
        guard fileManager.fileExists(atPath: root.path) else { throw SaveBackupStoreError.backupNotFound }
        let metadata = try decoder.decode(
            SaveBackupMetadata.self,
            from: Data(contentsOf: root.appendingPathComponent("metadata.json"))
        )
        let manifest = try Self.buildManifest(
            root: root.appendingPathComponent("Data", isDirectory: true),
            fileManager: fileManager
        )
        guard manifest == metadata.manifest else {
            throw SaveBackupStoreError.corruptBackup("los hashes o el inventario no coinciden")
        }
        return metadata
    }

    public func restoreBackup(
        gameID: UUID,
        backupID: UUID,
        expectedGameFingerprint: String,
        gameTitle: String,
        engine: EngineKind,
        saveRoot: URL,
        isGameRunning: Bool,
        progress: ProgressHandler? = nil
    ) async throws {
        guard !isGameRunning else { throw SaveBackupStoreError.gameIsRunning }
        let metadata = try verifyBackup(gameID: gameID, backupID: backupID)
        // The copies FGplay makes live with this game: another fingerprint only means that the
        // game was updated since. A package brought by the player may be of any game.
        guard metadata.kind != .imported || metadata.gameFingerprint == expectedGameFingerprint else {
            throw SaveBackupStoreError.wrongGame(
                expected: expectedGameFingerprint,
                found: metadata.gameFingerprint
            )
        }

        if Self.nodeExists(saveRoot, fileManager: fileManager) {
            _ = try await createBackup(
                gameID: gameID,
                gameFingerprint: expectedGameFingerprint,
                gameTitle: gameTitle,
                engine: engine,
                saveRoot: saveRoot,
                kind: .recovery,
                displayName: "Recuperación antes de restaurar",
                progress: progress
            )
        }

        let backupRoot = try backupURL(gameID: gameID, backupID: backupID)
        let restoreStaging = saveRoot.deletingLastPathComponent()
            .appendingPathComponent(".rpgmr-restore-\(UUID().uuidString)", isDirectory: true)
        do {
            progress?(SaveBackupProgress(phase: .restoring, totalFiles: metadata.manifest.files.count))
            try fileManager.createDirectory(at: restoreStaging, withIntermediateDirectories: true)
            try Self.copyManifestFiles(
                metadata.manifest.files,
                from: backupRoot.appendingPathComponent("Data", isDirectory: true),
                to: restoreStaging,
                fileManager: fileManager,
                progress: { completed in
                    progress?(SaveBackupProgress(
                        phase: .restoring,
                        completedFiles: completed,
                        totalFiles: metadata.manifest.files.count
                    ))
                }
            )
            let restoredManifest = try Self.buildManifest(root: restoreStaging, fileManager: fileManager)
            guard restoredManifest == metadata.manifest else {
                throw SaveBackupStoreError.corruptBackup("el staging de restauración no coincide")
            }
            try fileManager.createDirectory(at: saveRoot.deletingLastPathComponent(), withIntermediateDirectories: true)
            if Self.nodeExists(saveRoot, fileManager: fileManager) {
                // Both folders change places in one step: closed at any point, the game finds
                // either the previous saves or the restored ones, never neither.
                guard renamex_np(restoreStaging.path, saveRoot.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: saveRoot.path])
                }
                try? fileManager.removeItem(at: restoreStaging)
            } else {
                try fileManager.moveItem(at: restoreStaging, to: saveRoot)
            }
        } catch {
            try? fileManager.removeItem(at: restoreStaging)
            throw error
        }
    }

    public func renameBackup(gameID: UUID, backupID: UUID, to displayName: String) throws {
        let root = try backupURL(gameID: gameID, backupID: backupID)
        let metadataURL = root.appendingPathComponent("metadata.json")
        guard fileManager.fileExists(atPath: metadataURL.path) else { throw SaveBackupStoreError.backupNotFound }
        var metadata = try decoder.decode(SaveBackupMetadata.self, from: Data(contentsOf: metadataURL))
        metadata.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        try encoder.encode(metadata).write(to: metadataURL, options: .atomic)
    }

    public func deleteBackup(gameID: UUID, backupID: UUID) throws {
        let url = try backupURL(gameID: gameID, backupID: backupID)
        guard fileManager.fileExists(atPath: url.path) else { throw SaveBackupStoreError.backupNotFound }
        var trashedURL: NSURL?
        try fileManager.trashItem(at: url, resultingItemURL: &trashedURL)
    }

    public func exportBackup(gameID: UUID, backupID: UUID, to packageURL: URL) throws {
        guard packageURL.pathExtension.lowercased() == SaveBackupPackageMetadata.fileExtension else {
            throw SaveBackupStoreError.invalidPackage
        }
        guard !fileManager.fileExists(atPath: packageURL.path) else {
            throw SaveBackupStoreError.destinationExists
        }
        let metadata = try verifyBackup(gameID: gameID, backupID: backupID)
        let source = try backupURL(gameID: gameID, backupID: backupID)
        // Prepared in the folder macOS keeps for this and not next to the
        // package: inside the App Sandbox, choosing where to save opens the way
        // to that one file.
        let stagingRoot = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: packageURL, create: true
        )
        defer { try? fileManager.removeItem(at: stagingRoot) }
        let staging = stagingRoot.appendingPathComponent(packageURL.lastPathComponent, isDirectory: true)
        do {
            try fileManager.copyItem(at: source, to: staging)
            let package = SaveBackupPackageMetadata(backup: metadata)
            try encoder.encode(package).write(
                to: staging.appendingPathComponent("package.json"),
                options: .atomic
            )
            guard try Self.buildManifest(
                root: staging.appendingPathComponent("Data", isDirectory: true),
                fileManager: fileManager
            ) == metadata.manifest else {
                throw SaveBackupStoreError.corruptBackup("el staging de exportación no coincide")
            }
            try Task.checkCancellation()
            try fileManager.moveItem(at: staging, to: packageURL)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    @discardableResult
    public func importPackage(at packageURL: URL, into gameID: UUID) throws -> SaveBackupMetadata {
        guard packageURL.pathExtension.lowercased() == SaveBackupPackageMetadata.fileExtension else {
            throw SaveBackupStoreError.invalidPackage
        }
        let package = try decoder.decode(
            SaveBackupPackageMetadata.self,
            from: Data(contentsOf: packageURL.appendingPathComponent("package.json"))
        )
        guard package.schemaVersion == SaveBackupPackageMetadata.schemaVersion,
              package.backup.schemaVersion == SaveBackupMetadata.schemaVersion else {
            throw SaveBackupStoreError.invalidPackage
        }
        let sourceData = packageURL.appendingPathComponent("Data", isDirectory: true)
        let actual = try Self.buildManifest(root: sourceData, fileManager: fileManager)
        guard actual == package.backup.manifest else {
            throw SaveBackupStoreError.corruptBackup("el paquete ha sido modificado")
        }

        let importedID = UUID()
        let gameRoot = try backupRoot(for: gameID)
        try preflight(requiredBytes: actual.totalByteCount, destination: gameRoot)
        let staging = gameRoot.appendingPathComponent(".staging/\(importedID.uuidString)", isDirectory: true)
        let destination = gameRoot.appendingPathComponent(importedID.uuidString, isDirectory: true)
        do {
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
            try fileManager.copyItem(at: sourceData, to: staging.appendingPathComponent("Data", isDirectory: true))
            guard try Self.buildManifest(
                root: staging.appendingPathComponent("Data", isDirectory: true),
                fileManager: fileManager
            ) == package.backup.manifest else {
                throw SaveBackupStoreError.corruptBackup("el staging de importación no coincide")
            }
            try Task.checkCancellation()
            var metadata = package.backup
            metadata.id = importedID
            metadata.gameID = gameID
            metadata.kind = .imported
            metadata.integrityVerifiedAt = Date()
            try encoder.encode(metadata).write(
                to: staging.appendingPathComponent("metadata.json"),
                options: .atomic
            )
            try fileManager.moveItem(at: staging, to: destination)
            return metadata
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    private func backupRoot(for gameID: UUID) throws -> URL {
        let root = try appPaths.saveBackupsDirectoryURL.appendingPathComponent(gameID.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func backupURL(gameID: UUID, backupID: UUID) throws -> URL {
        try backupRoot(for: gameID).appendingPathComponent(backupID.uuidString, isDirectory: true)
    }

    private func preflight(requiredBytes: Int64, destination: URL) throws {
        let values = try destination.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
        ])
        if let available = Self.availableBytes(
            forImportantUsage: values.volumeAvailableCapacityForImportantUsage,
            now: values.volumeAvailableCapacity
        ), available < requiredBytes {
            throw SaveBackupStoreError.insufficientSpace(required: requiredBytes, available: available)
        }
    }

    /// Only the system's own volume counts what it could make room for: the others answer
    /// zero to that, however much space they have.
    static func availableBytes(forImportantUsage important: Int64?, now: Int?) -> Int64? {
        guard let important, important > 0 else { return now.map(Int64.init) ?? important }
        return important
    }

    private func enforceRetention(
        gameID: UUID,
        kind: SaveBackupKind,
        keeping limit: Int
    ) throws {
        let matching = try listBackups(for: gameID).filter {
            $0.kind == kind
        }
        let kept = kind == .automatic
            ? AutomaticSaveCopyRetention.kept(matching.map { ($0.id, $0.createdAt) })
            : Set(matching.prefix(limit).map(\.id))
        for expired in matching where !kept.contains(expired.id) {
            try? fileManager.removeItem(at: try backupURL(gameID: gameID, backupID: expired.id))
        }
    }

    private static func buildManifest(root: URL, fileManager: FileManager) throws -> SaveBackupManifest {
        guard nodeExists(root, fileManager: fileManager) else {
            return SaveBackupManifest(files: [], totalByteCount: 0, contentFingerprint: sha256(Data()))
        }
        let rootPath = root.standardizedFileURL.path
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            // Preserve every save file, including hidden settings and OS metadata.
            options: []
        ) else {
            throw SaveBackupStoreError.sourceMissing
        }
        var files: [SaveBackupFileMetadata] = []
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            let relativePath = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            try validateRelativePath(relativePath)
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                let destination = try fileManager.destinationOfSymbolicLink(atPath: url.path)
                let resolved = URL(fileURLWithPath: destination, relativeTo: url.deletingLastPathComponent())
                    .standardizedFileURL
                guard isContained(resolved, in: root) else {
                    throw SaveBackupStoreError.unsafeSymbolicLink(relativePath)
                }
                let targetData = try Data(contentsOf: resolved, options: .mappedIfSafe)
                files.append(SaveBackupFileMetadata(
                    relativePath: relativePath,
                    byteCount: Int64(targetData.count),
                    sha256: sha256(targetData),
                    symbolicLinkDestination: destination
                ))
            } else if values.isRegularFile == true {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                files.append(SaveBackupFileMetadata(
                    relativePath: relativePath,
                    byteCount: Int64(values.fileSize ?? data.count),
                    sha256: sha256(data)
                ))
            }
        }
        files.sort { $0.relativePath < $1.relativePath }
        let fingerprintData = files.reduce(into: Data()) { data, file in
            data.append(Data("\(file.relativePath)\0\(file.byteCount)\0\(file.sha256)\n".utf8))
        }
        return SaveBackupManifest(
            files: files,
            totalByteCount: files.reduce(0) { $0 + $1.byteCount },
            contentFingerprint: sha256(fingerprintData)
        )
    }

    private static func copyManifestFiles(
        _ files: [SaveBackupFileMetadata],
        from sourceRoot: URL,
        to destinationRoot: URL,
        fileManager: FileManager,
        progress: (Int) -> Void
    ) throws {
        try fileManager.createDirectory(at: destinationRoot, withIntermediateDirectories: true)
        for (index, file) in files.enumerated() {
            try Task.checkCancellation()
            try validateRelativePath(file.relativePath)
            let source = sourceRoot.appendingPathComponent(file.relativePath)
            let destination = destinationRoot.appendingPathComponent(file.relativePath)
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let linkDestination = file.symbolicLinkDestination {
                let resolved = URL(fileURLWithPath: linkDestination, relativeTo: destination.deletingLastPathComponent())
                    .standardizedFileURL
                guard isContained(resolved, in: destinationRoot) else {
                    throw SaveBackupStoreError.unsafeSymbolicLink(file.relativePath)
                }
                try fileManager.createSymbolicLink(atPath: destination.path, withDestinationPath: linkDestination)
            } else {
                try fileManager.copyItem(at: source, to: destination)
            }
            progress(index + 1)
        }
    }

    private static func validateRelativePath(_ path: String) throws {
        let components = NSString(string: path).pathComponents
        guard !path.isEmpty, !path.hasPrefix("/"), !components.contains("..") else {
            throw SaveBackupStoreError.invalidRelativePath(path)
        }
    }

    private static func isContained(_ candidate: URL, in root: URL) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let candidatePath = candidate.standardizedFileURL.path
        return candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/")
    }

    private static func nodeExists(_ url: URL, fileManager: FileManager) -> Bool {
        fileManager.fileExists(atPath: url.path) ||
            (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func defaultName(kind: SaveBackupKind) -> String {
        switch kind {
        case .automatic: "Copia automática"
        case .manual: "Copia manual"
        case .recovery: "Copia de recuperación"
        case .imported: "Copia importada"
        case .experimentalTurboSafety: "Antes de Turbo EXP"
        case .universalTurboSafety: "Antes de Turbo universal"
        }
    }
}
