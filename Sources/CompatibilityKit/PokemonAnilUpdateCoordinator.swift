import CryptoKit
import Foundation
import PlayerCore
#if os(macOS)
import Darwin
@_silgen_name("flock")
private func rpgmrPosixFlock(_ descriptor: Int32, _ operation: Int32) -> Int32
#endif

public enum PokemonAnilUpdateError: LocalizedError, Sendable {
    case managedCopyRequired
    case unmanagedImportedLocation
    case updateInProgress
    case currentVersionUnknown
    case downgradeRejected(current: String, requested: String)
    case wrongGame
    case invalidAssetSize
    case insufficientSpace(required: Int64, available: Int64)
    case unsafeArchive(String)
    case downloadRejected
    case sizeMismatch(expected: Int64, actual: Int64)
    case hashMismatch
    case extractionFailed
    case publicationFailed
    case rollbackFailed(recoveryURL: URL)

    public var errorDescription: String? {
        switch self {
        case .managedCopyRequired:
            "Para actualizar hay que importar primero una copia gestionada del juego."
        case .unmanagedImportedLocation:
            "La copia de Añil no está dentro de la carpeta gestionada esperada y no se modificará."
        case .updateInProgress:
            "Ya hay una actualización o recuperación de Pokémon Añil en curso."
        case .currentVersionUnknown:
            "No se ha podido verificar la versión instalada; la actualización se ha detenido para impedir un downgrade."
        case let .downgradeRejected(current, requested):
            "La versión \(requested) no es posterior a la instalada (\(current)); no se reemplazará el juego."
        case .wrongGame:
            "El contenido descargado no es una copia válida de Pokémon Añil."
        case .invalidAssetSize:
            "El tamaño anunciado para la actualización no es válido o supera el límite seguro."
        case let .insufficientSpace(required, available):
            "Espacio insuficiente para actualizar (necesarios \(required), disponibles \(available) bytes)."
        case let .unsafeArchive(path):
            "El paquete contiene una entrada no segura: \(path)."
        case .downloadRejected:
            "La descarga abandonó los dominios HTTPS permitidos."
        case let .sizeMismatch(expected, actual):
            "El tamaño del paquete no coincide (esperado \(expected), recibido \(actual))."
        case .hashMismatch:
            "El SHA-256 del paquete no coincide con la release oficial."
        case .extractionFailed:
            "No se ha podido extraer el paquete oficial de forma segura."
        case .publicationFailed:
            "No se ha podido publicar la actualización; se ha restaurado la versión anterior."
        case let .rollbackFailed(recoveryURL):
            "No se ha podido restaurar automáticamente la versión anterior. La copia de recuperación se conserva en \(recoveryURL.path)."
        }
    }
}

private struct PokemonAnilUpdateJournal: Codable, Sendable {
    static let schemaVersion = 1

    enum State: String, Codable, Sendable {
        case prepared
        case previousMoved
        case published
    }

    let schemaVersion: Int
    let transactionID: UUID
    let gameID: UUID
    let destinationPath: String
    let previousPath: String
    let recoveryPath: String
    let createdAt: Date
    var state: State
}

private struct PokemonAnilInstalledVersionMarker: Codable, Sendable {
    static let schemaVersion = 1
    static let fileName = ".rpgmr-official-version.json"

    let schemaVersion: Int
    let gameID: UUID
    let version: String
    let archiveSHA256: String
    let installedAt: Date
}

private final class PokemonAnilUpdateLease: @unchecked Sendable {
    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    static func acquire(at applicationSupportRoot: URL, nonBlocking: Bool) throws -> PokemonAnilUpdateLease? {
        #if os(macOS)
        // Keep coordination metadata outside ImportedGames. The library root is
        // user-visible, scanned by import recovery and expected to contain only
        // managed games plus its documented staging directories.
        let lockURL = applicationSupportRoot.appendingPathComponent(".rpgmr-anil-update.lock")
        let descriptor = Darwin.open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw PokemonAnilUpdateError.updateInProgress }
        let operation = LOCK_EX | (nonBlocking ? LOCK_NB : 0)
        guard rpgmrPosixFlock(descriptor, operation) == 0 else {
            let status = errno
            Darwin.close(descriptor)
            if nonBlocking, status == EWOULDBLOCK { return nil }
            throw PokemonAnilUpdateError.updateInProgress
        }
        return PokemonAnilUpdateLease(descriptor: descriptor)
        #else
        return PokemonAnilUpdateLease(descriptor: -1)
        #endif
    }

    deinit {
        #if os(macOS)
        if descriptor >= 0 {
            _ = rpgmrPosixFlock(descriptor, LOCK_UN)
            Darwin.close(descriptor)
        }
        #endif
    }
}

public struct PokemonAnilArchiveSummary: Sendable, Hashable {
    public let entryCount: Int
    public let totalUncompressedBytes: Int64
}

public struct PokemonAnilUpdateResult: Sendable, Hashable {
    public var version: String
    public var rootURL: URL

    public init(version: String, rootURL: URL) {
        self.version = version
        self.rootURL = rootURL
    }
}

/// macOS-only transactional installer for the official Pokémon Añil archive.
/// It never launches payload executables and only replaces a managed import.
public actor PokemonAnilUpdateCoordinator {
    public typealias ProgressHandler = @Sendable (PokemonAnilUpdateProgress) -> Void

    private let fileManager: FileManager
    private let appPaths: AppPaths
    private let backupStore: SaveBackupStore

    public init(fileManager: FileManager = .default) throws {
        self.fileManager = fileManager
        appPaths = try AppPaths()
        backupStore = try SaveBackupStore(appPaths: appPaths)
    }

    public func install(
        report: PokemonAnilVersionReport,
        game: GameRecord,
        saveRoot: URL,
        gameFingerprint: String,
        progress: ProgressHandler? = nil
    ) async throws -> PokemonAnilUpdateResult {
        guard game.sourceMode == .imported, let destination = game.importedURL else {
            throw PokemonAnilUpdateError.managedCopyRequired
        }
        let importsRoot = try appPaths.importsDirectoryURL.standardizedFileURL
        let expectedDestination = destination.standardizedFileURL
        try Self.validateManagedLocation(
            importsRoot: importsRoot,
            destination: expectedDestination,
            gameID: game.id,
            fileManager: fileManager
        )
        guard let updateLease = try PokemonAnilUpdateLease.acquire(
            at: appPaths.rootURL,
            nonBlocking: true
        ) else {
            throw PokemonAnilUpdateError.updateInProgress
        }
        defer { withExtendedLifetime(updateLease) {} }
        try Self.recoverInterruptedUpdatesAssumingLease(
            appPaths: appPaths,
            importsRoot: importsRoot,
            fileManager: fileManager
        )
        let detectedCurrent = try EngineDetector.detectGame(at: destination)
        guard CertifiedXPGameProfile.pokemonAnil.matches(
            detected: detectedCurrent,
            rootURL: destination
        ) else {
            throw PokemonAnilUpdateError.wrongGame
        }
        guard let currentVersion = try Self.detectInstalledVersion(
            at: destination,
            gameID: game.id,
            fileManager: fileManager
        ) ?? detectedCurrent.version ?? game.version else {
            throw PokemonAnilUpdateError.currentVersionUnknown
        }
        try Self.validateUpgrade(
            currentVersion: currentVersion,
            requestedVersion: report.latestVersion
        )

        let transactionID = UUID()
        let transactionRoot = importsRoot
            .appendingPathComponent(".rpgmr-anil-update-\(transactionID.uuidString)", isDirectory: true)
        let archiveURL = transactionRoot.appendingPathComponent("POKEMON_ANIL.zip", isDirectory: false)
        let extractedRoot = transactionRoot.appendingPathComponent("Extracted", isDirectory: true)
        let previousRoot = transactionRoot.appendingPathComponent("Previous", isDirectory: true)
        let recoveryRoot = importsRoot.appendingPathComponent(
            ".rpgmr-anil-recovery-\(game.id.uuidString)",
            isDirectory: true
        )
        let journalURL = transactionRoot.appendingPathComponent("journal.json", isDirectory: false)
        var movedPrevious = false

        guard report.asset.byteCount > 0,
              report.asset.byteCount <= 4_000_000_000 else {
            throw PokemonAnilUpdateError.invalidAssetSize
        }
        let multiplied = report.asset.byteCount.multipliedReportingOverflow(by: 4)
        let additive = report.asset.byteCount.addingReportingOverflow(1_500_000_000)
        guard !multiplied.overflow, !additive.overflow else {
            throw PokemonAnilUpdateError.invalidAssetSize
        }
        try preflight(
            requiredBytes: max(multiplied.partialValue, additive.partialValue),
            destination: importsRoot
        )
        try fileManager.createDirectory(at: transactionRoot, withIntermediateDirectories: true)
        try Self.synchronizeDirectory(at: importsRoot)
        var journal = PokemonAnilUpdateJournal(
            schemaVersion: PokemonAnilUpdateJournal.schemaVersion,
            transactionID: transactionID,
            gameID: game.id,
            destinationPath: destination.standardizedFileURL.path,
            previousPath: previousRoot.standardizedFileURL.path,
            recoveryPath: recoveryRoot.standardizedFileURL.path,
            createdAt: Date(),
            state: .prepared
        )
        try Self.persist(journal: journal, to: journalURL)

        do {
            progress?(.init(phase: .downloading, totalBytes: report.asset.byteCount, detail: "Descargando paquete oficial"))
            let download = SecureDownloadOperation(
                sourceURL: report.asset.downloadURL,
                destinationURL: archiveURL,
                expectedByteCount: report.asset.byteCount,
                progress: { completed, total in
                    progress?(.init(
                        phase: .downloading,
                        completedBytes: completed,
                        totalBytes: total > 0 ? total : report.asset.byteCount,
                        detail: "Descargando paquete oficial"
                    ))
                }
            )
            try await download.start()
            try Task.checkCancellation()

            let archiveSize = try archiveURL.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(Int64.init) ?? -1
            guard archiveSize == report.asset.byteCount else {
                throw PokemonAnilUpdateError.sizeMismatch(
                    expected: report.asset.byteCount,
                    actual: archiveSize
                )
            }
            progress?(.init(phase: .verifying, totalBytes: archiveSize, detail: "Verificando SHA-256 y estructura ZIP"))
            guard try Self.sha256(of: archiveURL) == report.asset.sha256.lowercased() else {
                throw PokemonAnilUpdateError.hashMismatch
            }
            let archiveSummary = try Self.inspectOfficialArchive(at: archiveURL)
            let archiveAndExpanded = archiveSize.addingReportingOverflow(
                archiveSummary.totalUncompressedBytes
            )
            let withSafetyMargin = archiveAndExpanded.partialValue.addingReportingOverflow(
                1_000_000_000
            )
            guard !archiveAndExpanded.overflow, !withSafetyMargin.overflow else {
                throw PokemonAnilUpdateError.invalidAssetSize
            }
            try preflight(
                requiredBytes: withSafetyMargin.partialValue,
                destination: importsRoot
            )

            progress?(.init(phase: .preparingBackup, detail: "Creando copia de recuperación de partidas"))
            if fileManager.fileExists(atPath: saveRoot.path(percentEncoded: false)) {
                _ = try await backupStore.createBackup(
                    gameID: game.id,
                    gameFingerprint: gameFingerprint,
                    gameTitle: game.title,
                    engine: game.engine,
                    saveRoot: saveRoot,
                    kind: .recovery,
                    displayName: "Antes de actualizar Añil a \(report.latestVersion)"
                )
            }
            try preflight(
                requiredBytes: withSafetyMargin.partialValue,
                destination: importsRoot
            )

            progress?(.init(phase: .extracting, detail: "Extrayendo en staging seguro"))
            try fileManager.createDirectory(at: extractedRoot, withIntermediateDirectories: true)
            try await extract(archiveURL, to: extractedRoot)
            try Self.validateExtractedTree(extractedRoot, fileManager: fileManager)
            let stagedGame = try locatePokemonAnilRoot(in: extractedRoot)
            let stagedDetection = try EngineDetector.detectGame(at: stagedGame)
            guard CertifiedXPGameProfile.pokemonAnil.matches(
                detected: stagedDetection,
                rootURL: stagedGame
            ) else {
                throw PokemonAnilUpdateError.wrongGame
            }
            try Self.writeInstalledVersionMarker(
                gameID: game.id,
                version: report.latestVersion,
                archiveSHA256: report.asset.sha256,
                to: stagedGame
            )

            progress?(.init(phase: .publishing, detail: "Publicando actualización atómica"))
            try preserveImportManifest(for: game.id, transactionRoot: transactionRoot)
            try fileManager.moveItem(at: destination, to: previousRoot)
            try Self.synchronizeDirectory(at: importsRoot)
            try Self.synchronizeDirectory(at: transactionRoot)
            movedPrevious = true
            journal.state = .previousMoved
            try Self.persist(journal: journal, to: journalURL)
            do {
                try fileManager.moveItem(at: stagedGame, to: destination)
                try Self.synchronizeDirectory(at: importsRoot)
                let publishedDetection = try EngineDetector.detectGame(at: destination)
                guard CertifiedXPGameProfile.pokemonAnil.matches(
                    detected: publishedDetection,
                    rootURL: destination
                ) else {
                    throw PokemonAnilUpdateError.wrongGame
                }
                try writeImportManifest(
                    for: game,
                    rootURL: destination,
                    transactionID: transactionID
                )
                // The save files that come inside the update must not replace the player's.
                try GameMakerSaveStore.acceptNewCopy(
                    destination,
                    at: GameSaveRecords(appPaths: appPaths).locations(for: game.id, layout: .rpgMaker),
                    layout: .rpgMaker
                )
                journal.state = .published
                try Self.persist(journal: journal, to: journalURL)
            } catch {
                progress?(.init(phase: .rollingBack, detail: "Restaurando versión anterior"))
                try restorePreviousVersion(
                    destination: destination,
                    previousRoot: previousRoot,
                    transactionRoot: transactionRoot,
                    gameID: game.id
                )
                movedPrevious = false
                throw PokemonAnilUpdateError.publicationFailed
            }

            do {
                try Self.publishRecoveryCopy(
                    previousRoot: previousRoot,
                    recoveryRoot: recoveryRoot,
                    transactionRoot: transactionRoot,
                    fileManager: fileManager
                )
            } catch {
                progress?(.init(phase: .rollingBack, detail: "Conservando versión anterior"))
                try restorePreviousVersion(
                    destination: destination,
                    previousRoot: previousRoot,
                    transactionRoot: transactionRoot,
                    gameID: game.id
                )
                movedPrevious = false
                throw PokemonAnilUpdateError.publicationFailed
            }
            movedPrevious = false
            try fileManager.removeItem(at: transactionRoot)
            try Self.synchronizeDirectory(at: importsRoot)
            progress?(.init(phase: .completed, detail: "Pokémon Añil \(report.latestVersion) instalado"))
            return PokemonAnilUpdateResult(version: report.latestVersion, rootURL: destination)
        } catch is CancellationError {
            progress?(.init(phase: .cancelled, detail: "Actualización cancelada"))
            if movedPrevious {
                try restorePreviousVersion(
                    destination: destination,
                    previousRoot: previousRoot,
                    transactionRoot: transactionRoot,
                    gameID: game.id
                )
            }
            if fileManager.fileExists(atPath: transactionRoot.path(percentEncoded: false)) {
                try fileManager.removeItem(at: transactionRoot)
                try Self.synchronizeDirectory(at: importsRoot)
            }
            throw CancellationError()
        } catch {
            if movedPrevious {
                progress?(.init(phase: .rollingBack, detail: "Restaurando versión anterior"))
                do {
                    try restorePreviousVersion(
                        destination: destination,
                        previousRoot: previousRoot,
                        transactionRoot: transactionRoot,
                        gameID: game.id
                    )
                    movedPrevious = false
                } catch {
                    throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: previousRoot)
                }
            }
            if fileManager.fileExists(atPath: transactionRoot.path(percentEncoded: false)) {
                try fileManager.removeItem(at: transactionRoot)
                try Self.synchronizeDirectory(at: importsRoot)
            }
            throw error
        }
    }

    /// Repairs a process interruption at the same boundary used by the
    /// transactional publisher. It only trusts journals below the managed
    /// imports root and never discards `Previous` until either the old or the
    /// newly published game has been detected successfully.
    public nonisolated static func recoverInterruptedUpdates(
        appPaths: AppPaths,
        fileManager: FileManager = .default
    ) throws {
        let importsRoot = try appPaths.importsDirectoryURL.standardizedFileURL
        let rootValues = try importsRoot.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey
        ])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: importsRoot)
        }
        guard let recoveryLease = try PokemonAnilUpdateLease.acquire(
            at: appPaths.rootURL,
            nonBlocking: true
        ) else {
            // A live updater owns the lease. Its transaction is not abandoned.
            return
        }
        defer { withExtendedLifetime(recoveryLease) {} }
        try recoverInterruptedUpdatesAssumingLease(
            appPaths: appPaths,
            importsRoot: importsRoot,
            fileManager: fileManager
        )
    }

    private nonisolated static func recoverInterruptedUpdatesAssumingLease(
        appPaths: AppPaths,
        importsRoot: URL,
        fileManager: FileManager
    ) throws {
        let importManifestsRoot = try appPaths.importManifestsDirectoryURL.standardizedFileURL
        let children = try fileManager.contentsOfDirectory(
            at: importsRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        )
        for transactionRoot in children where transactionRoot.lastPathComponent.hasPrefix(
            ".rpgmr-anil-update-"
        ) {
            let values = try transactionRoot.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey
            ])
            guard values.isDirectory == true, values.isSymbolicLink != true else { continue }
            let journalURL = transactionRoot.appendingPathComponent("journal.json")
            guard fileManager.fileExists(atPath: journalURL.path(percentEncoded: false)) else {
                continue
            }
            let recoveryContext: (
                journal: PokemonAnilUpdateJournal,
                destination: URL,
                previousRoot: URL,
                recoveryRoot: URL
            )
            do {
                let journalValues = try journalURL.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
                ])
                guard journalValues.isRegularFile == true,
                      journalValues.isSymbolicLink != true,
                      let journalSize = journalValues.fileSize,
                      journalSize > 0, journalSize <= 65_536 else {
                    throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: transactionRoot)
                }
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let journal = try decoder.decode(
                    PokemonAnilUpdateJournal.self,
                    from: Data(contentsOf: journalURL)
                )
                let destination = URL(fileURLWithPath: journal.destinationPath).standardizedFileURL
                let previousRoot = URL(fileURLWithPath: journal.previousPath).standardizedFileURL
                let recoveryRoot = URL(fileURLWithPath: journal.recoveryPath).standardizedFileURL
                let transactionName = transactionRoot.lastPathComponent
                let transactionIDText = String(
                    transactionName.dropFirst(".rpgmr-anil-update-".count)
                )
                guard journal.schemaVersion == PokemonAnilUpdateJournal.schemaVersion,
                      UUID(uuidString: transactionIDText) == journal.transactionID,
                      destination.deletingLastPathComponent() == importsRoot,
                      isSupportedManagedImportName(
                        destination.lastPathComponent,
                        gameID: journal.gameID
                      ),
                      previousRoot == transactionRoot.appendingPathComponent(
                        "Previous",
                        isDirectory: true
                      ).standardizedFileURL,
                      recoveryRoot == importsRoot.appendingPathComponent(
                        ".rpgmr-anil-recovery-\(journal.gameID.uuidString)",
                        isDirectory: true
                      ).standardizedFileURL else {
                    throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: transactionRoot)
                }
                try validateManagedLocation(
                    importsRoot: importsRoot,
                    destination: destination,
                    gameID: journal.gameID,
                    fileManager: fileManager,
                    destinationMayBeMissing: true
                )
                recoveryContext = (journal, destination, previousRoot, recoveryRoot)
            } catch {
                // A malformed or path-tampered journal must not prevent the
                // rest of the game library from loading. Move the complete
                // transaction aside atomically; in particular, never delete
                // a potentially recoverable `Previous` directory.
                try quarantineCorruptTransaction(
                    transactionRoot,
                    below: importsRoot,
                    fileManager: fileManager
                )
                continue
            }
            let journal = recoveryContext.journal
            let destination = recoveryContext.destination
            let previousRoot = recoveryContext.previousRoot
            let recoveryRoot = recoveryContext.recoveryRoot

            switch journal.state {
            case .prepared:
                if isValidPokemonAnil(at: destination, fileManager: fileManager) {
                    // Download/extraction was interrupted before publication.
                    break
                }
                if isValidPokemonAnil(at: previousRoot, fileManager: fileManager) {
                    // Filesystem move completed just before `.previousMoved`
                    // could be persisted. Reconcile from bytes, not journal lag.
                    try restorePreviousVersion(
                        destination: destination,
                        previousRoot: previousRoot,
                        transactionRoot: transactionRoot,
                        importManifestsRoot: importManifestsRoot,
                        gameID: journal.gameID,
                        fileManager: fileManager
                    )
                } else {
                    throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: transactionRoot)
                }
            case .previousMoved:
                if isValidPokemonAnil(at: previousRoot, fileManager: fileManager) {
                    try restorePreviousVersion(
                        destination: destination,
                        previousRoot: previousRoot,
                        transactionRoot: transactionRoot,
                        importManifestsRoot: importManifestsRoot,
                        gameID: journal.gameID,
                        fileManager: fileManager
                    )
                } else if !isValidPokemonAnil(at: destination, fileManager: fileManager) {
                    throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: transactionRoot)
                }
            case .published:
                if isValidPokemonAnil(at: destination, fileManager: fileManager) {
                    if fileManager.fileExists(atPath: previousRoot.path(percentEncoded: false)) {
                        try publishRecoveryCopy(
                            previousRoot: previousRoot,
                            recoveryRoot: recoveryRoot,
                            transactionRoot: transactionRoot,
                            fileManager: fileManager
                        )
                    }
                } else {
                    try restorePreviousVersion(
                        destination: destination,
                        previousRoot: previousRoot,
                        transactionRoot: transactionRoot,
                        importManifestsRoot: importManifestsRoot,
                        gameID: journal.gameID,
                        fileManager: fileManager
                    )
                }
            }
            if fileManager.fileExists(atPath: transactionRoot.path(percentEncoded: false)) {
                try fileManager.removeItem(at: transactionRoot)
                try synchronizeDirectory(at: importsRoot)
            }
        }
    }

    private static func persist(
        journal: PokemonAnilUpdateJournal,
        to journalURL: URL
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(journal).write(to: journalURL, options: .atomic)
        try synchronizeRegularFile(at: journalURL)
        try synchronizeDirectory(at: journalURL.deletingLastPathComponent())
    }

    private nonisolated static func quarantineCorruptTransaction(
        _ transactionRoot: URL,
        below importsRoot: URL,
        fileManager: FileManager
    ) throws {
        let quarantineRoot = importsRoot.appendingPathComponent(
            ".rpgmr-anil-quarantine-\(UUID().uuidString.lowercased())",
            isDirectory: true
        )
        // `transactionRoot` comes directly from `contentsOfDirectory(at:
        // importsRoot)`. Avoid comparing `/var` with its `/private/var`
        // spelling here; they are the same inode on macOS but unequal URLs.
        guard transactionRoot.lastPathComponent.hasPrefix(".rpgmr-anil-update-"),
              !fileManager.fileExists(atPath: quarantineRoot.path(percentEncoded: false)) else {
            throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: transactionRoot)
        }
        do {
            try fileManager.moveItem(at: transactionRoot, to: quarantineRoot)
            try synchronizeDirectory(at: importsRoot)
        } catch {
            throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: transactionRoot)
        }
    }

    private nonisolated static func synchronizeRegularFile(at url: URL) throws {
        #if os(macOS)
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw PokemonAnilUpdateError.publicationFailed }
        defer { Darwin.close(descriptor) }
        guard Darwin.fsync(descriptor) == 0 else {
            throw PokemonAnilUpdateError.publicationFailed
        }
        #else
        _ = url
        #endif
    }

    private nonisolated static func synchronizeDirectory(at url: URL) throws {
        #if os(macOS)
        let descriptor = Darwin.open(
            url.path,
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        )
        guard descriptor >= 0 else { throw PokemonAnilUpdateError.publicationFailed }
        defer { Darwin.close(descriptor) }
        guard Darwin.fsync(descriptor) == 0 else {
            throw PokemonAnilUpdateError.publicationFailed
        }
        #else
        _ = url
        #endif
    }

    public nonisolated static func validateUpgrade(
        currentVersion: String,
        requestedVersion: String
    ) throws {
        guard let current = numericVersion(currentVersion),
              let requested = numericVersion(requestedVersion) else {
            throw PokemonAnilUpdateError.currentVersionUnknown
        }
        let componentCount = max(current.count, requested.count)
        for index in 0..<componentCount {
            let currentComponent = index < current.count ? current[index] : 0
            let requestedComponent = index < requested.count ? requested[index] : 0
            if requestedComponent > currentComponent { return }
            if requestedComponent < currentComponent {
                throw PokemonAnilUpdateError.downgradeRejected(
                    current: currentVersion,
                    requested: requestedVersion
                )
            }
        }
        throw PokemonAnilUpdateError.downgradeRejected(
            current: currentVersion,
            requested: requestedVersion
        )
    }

    private nonisolated static func numericVersion(_ value: String) -> [Int]? {
        var normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.lowercased().hasPrefix("v") { normalized.removeFirst() }
        let components = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.count <= 8 else { return nil }
        var result: [Int] = []
        for component in components {
            guard !component.isEmpty,
                  component.allSatisfy(\.isNumber),
                  component.count <= 9,
                  let number = Int(component) else {
                return nil
            }
            result.append(number)
        }
        return result
    }

    private nonisolated static func validateManagedLocation(
        importsRoot: URL,
        destination: URL,
        gameID: UUID,
        fileManager: FileManager,
        destinationMayBeMissing: Bool = false
    ) throws {
        let managedRoot = importsRoot.standardizedFileURL
        let managedDestination = destination.standardizedFileURL
        guard managedDestination.deletingLastPathComponent() == managedRoot,
              isSupportedManagedImportName(
                managedDestination.lastPathComponent,
                gameID: gameID
              ) else {
            throw PokemonAnilUpdateError.unmanagedImportedLocation
        }
        let rootValues = try managedRoot.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard rootValues.isDirectory == true,
              rootValues.isSymbolicLink != true else {
            throw PokemonAnilUpdateError.unmanagedImportedLocation
        }
        if fileManager.fileExists(atPath: managedDestination.path(percentEncoded: false)) {
            let destinationValues = try managedDestination.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey,
            ])
            guard destinationValues.isDirectory == true,
                  destinationValues.isSymbolicLink != true else {
                throw PokemonAnilUpdateError.unmanagedImportedLocation
            }
        } else if !destinationMayBeMissing {
            throw PokemonAnilUpdateError.unmanagedImportedLocation
        }
    }

    public nonisolated static func isSupportedManagedImportName(
        _ name: String,
        gameID: UUID
    ) -> Bool {
        if name.caseInsensitiveCompare(gameID.uuidString) == .orderedSame { return true }
        let suffix = "-\(gameID.uuidString)"
        guard name.count > suffix.count,
              name.lowercased().hasSuffix(suffix.lowercased()),
              !name.hasPrefix("."),
              !name.contains("/"),
              !name.contains(":") else { return false }
        return true
    }

    public nonisolated static func detectInstalledVersion(
        at rootURL: URL,
        gameID: UUID,
        fileManager: FileManager = .default
    ) throws -> String? {
        let markerURL = rootURL.appendingPathComponent(
            PokemonAnilInstalledVersionMarker.fileName,
            isDirectory: false
        )
        if fileManager.fileExists(atPath: markerURL.path(percentEncoded: false)) {
            let data = try readSmallRegularFile(markerURL, maximumBytes: 16_384)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let marker = try decoder.decode(PokemonAnilInstalledVersionMarker.self, from: data)
            guard marker.schemaVersion == PokemonAnilInstalledVersionMarker.schemaVersion,
                  marker.gameID == gameID,
                  numericVersion(marker.version) != nil,
                  marker.archiveSHA256.utf8.count == 64,
                  marker.archiveSHA256.utf8.allSatisfy({
                      ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) ||
                          ($0 >= 97 && $0 <= 102)
                  }) else {
                throw PokemonAnilUpdateError.currentVersionUnknown
            }
            return marker.version
        }

        let officialConfigURL = rootURL.appendingPathComponent("pu_config", isDirectory: false)
        guard fileManager.fileExists(atPath: officialConfigURL.path(percentEncoded: false)) else {
            return nil
        }
        let data = try readSmallRegularFile(officialConfigURL, maximumBytes: 65_536)
        guard let source = String(data: data, encoding: .utf8) else {
            throw PokemonAnilUpdateError.currentVersionUnknown
        }
        let matches = source.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let text = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = "CURRENT_GAME_VERSION="
            guard text.hasPrefix(prefix) else { return nil }
            return String(text.dropFirst(prefix.count))
        }
        guard matches.count == 1,
              numericVersion(matches[0]) != nil else {
            throw PokemonAnilUpdateError.currentVersionUnknown
        }
        return matches[0]
    }

    private nonisolated static func writeInstalledVersionMarker(
        gameID: UUID,
        version: String,
        archiveSHA256: String,
        to gameRoot: URL
    ) throws {
        guard numericVersion(version) != nil else {
            throw PokemonAnilUpdateError.currentVersionUnknown
        }
        let marker = PokemonAnilInstalledVersionMarker(
            schemaVersion: PokemonAnilInstalledVersionMarker.schemaVersion,
            gameID: gameID,
            version: version,
            archiveSHA256: archiveSHA256.lowercased(),
            installedAt: Date()
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(marker).write(
            to: gameRoot.appendingPathComponent(
                PokemonAnilInstalledVersionMarker.fileName,
                isDirectory: false
            ),
            options: .atomic
        )
    }

    private nonisolated static func readSmallRegularFile(
        _ url: URL,
        maximumBytes: Int
    ) throws -> Data {
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
        ])
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= maximumBytes else {
            throw PokemonAnilUpdateError.currentVersionUnknown
        }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    private nonisolated static func publishRecoveryCopy(
        previousRoot: URL,
        recoveryRoot: URL,
        transactionRoot: URL,
        fileManager: FileManager
    ) throws {
        guard fileManager.fileExists(atPath: previousRoot.path(percentEncoded: false)) else {
            throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: previousRoot)
        }
        let olderRecovery = transactionRoot.appendingPathComponent(
            "OlderRecovery-\(UUID().uuidString)",
            isDirectory: true
        )
        var movedOlderRecovery = false
        if fileManager.fileExists(atPath: recoveryRoot.path(percentEncoded: false)) {
            try fileManager.moveItem(at: recoveryRoot, to: olderRecovery)
            try synchronizeDirectory(at: recoveryRoot.deletingLastPathComponent())
            try synchronizeDirectory(at: transactionRoot)
            movedOlderRecovery = true
        }
        do {
            try fileManager.moveItem(at: previousRoot, to: recoveryRoot)
            try synchronizeDirectory(at: recoveryRoot.deletingLastPathComponent())
            try synchronizeDirectory(at: transactionRoot)
        } catch {
            if movedOlderRecovery,
               !fileManager.fileExists(atPath: recoveryRoot.path(percentEncoded: false)) {
                do {
                    try fileManager.moveItem(at: olderRecovery, to: recoveryRoot)
                    try synchronizeDirectory(at: recoveryRoot.deletingLastPathComponent())
                    try synchronizeDirectory(at: transactionRoot)
                } catch {
                    throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: olderRecovery)
                }
            }
            throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: previousRoot)
        }
    }

    private func restorePreviousVersion(
        destination: URL,
        previousRoot: URL,
        transactionRoot: URL,
        gameID: UUID
    ) throws {
        try Self.restorePreviousVersion(
            destination: destination,
            previousRoot: previousRoot,
            transactionRoot: transactionRoot,
            importManifestsRoot: try appPaths.importManifestsDirectoryURL,
            gameID: gameID,
            fileManager: fileManager
        )
    }

    private nonisolated static func restorePreviousVersion(
        destination: URL,
        previousRoot: URL,
        transactionRoot: URL,
        importManifestsRoot: URL,
        gameID: UUID,
        fileManager: FileManager
    ) throws {
        guard fileManager.fileExists(atPath: previousRoot.path(percentEncoded: false)) else {
            throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: previousRoot)
        }
        let failedPublished = transactionRoot.appendingPathComponent(
            "FailedPublished-\(UUID().uuidString)",
            isDirectory: true
        )
        var stagedFailedPublication = false
        if fileManager.fileExists(atPath: destination.path(percentEncoded: false)) {
            try fileManager.moveItem(at: destination, to: failedPublished)
            try synchronizeDirectory(at: destination.deletingLastPathComponent())
            try synchronizeDirectory(at: transactionRoot)
            stagedFailedPublication = true
        }
        do {
            try fileManager.moveItem(at: previousRoot, to: destination)
            try synchronizeDirectory(at: destination.deletingLastPathComponent())
            try synchronizeDirectory(at: transactionRoot)
            guard isValidPokemonAnil(at: destination, fileManager: fileManager) else {
                throw PokemonAnilUpdateError.wrongGame
            }
            try restoreImportManifest(
                transactionRoot: transactionRoot,
                importManifestsRoot: importManifestsRoot,
                gameID: gameID,
                fileManager: fileManager
            )
        } catch {
            if stagedFailedPublication,
               !fileManager.fileExists(atPath: destination.path(percentEncoded: false)) {
                do {
                    try fileManager.moveItem(at: failedPublished, to: destination)
                    try synchronizeDirectory(at: destination.deletingLastPathComponent())
                    try synchronizeDirectory(at: transactionRoot)
                } catch {
                    throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: previousRoot)
                }
            }
            throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: previousRoot)
        }
    }

    private nonisolated static func isValidPokemonAnil(
        at rootURL: URL,
        fileManager: FileManager
    ) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(
            atPath: rootURL.path(percentEncoded: false),
            isDirectory: &isDirectory
        ), isDirectory.boolValue,
        let detected = try? EngineDetector.detectGame(at: rootURL) else {
            return false
        }
        return CertifiedXPGameProfile.pokemonAnil.matches(
            detected: detected,
            rootURL: rootURL
        )
    }

    private func preflight(requiredBytes: Int64, destination: URL) throws {
        let values = try destination.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let available = values.volumeAvailableCapacityForImportantUsage ?? 0
        guard available >= requiredBytes else {
            throw PokemonAnilUpdateError.insufficientSpace(required: requiredBytes, available: available)
        }
    }

    public nonisolated static func validateOfficialArchive(at archiveURL: URL) throws {
        _ = try inspectOfficialArchive(at: archiveURL)
    }

    public nonisolated static func inspectOfficialArchive(
        at archiveURL: URL
    ) throws -> PokemonAnilArchiveSummary {
        let summary = try ZipSafetyInspector.inspect(archiveURL)
        return PokemonAnilArchiveSummary(
            entryCount: summary.entryCount,
            totalUncompressedBytes: summary.totalUncompressedBytes
        )
    }

    private func extract(_ archiveURL: URL, to destinationURL: URL) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archiveURL.path, destinationURL.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        while process.isRunning {
            if Task.isCancelled {
                process.terminate()
                let clock = ContinuousClock()
                let deadline = clock.now.advanced(by: .milliseconds(500))
                while process.isRunning, clock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(25))
                }
                if process.isRunning {
                    #if os(macOS)
                    _ = Darwin.kill(process.processIdentifier, SIGKILL)
                    #endif
                    process.waitUntilExit()
                }
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard process.terminationStatus == 0 else {
            throw PokemonAnilUpdateError.extractionFailed
        }
    }

    private func locatePokemonAnilRoot(in extractionRoot: URL) throws -> URL {
        if let detected = try? EngineDetector.detectGame(at: extractionRoot),
           CertifiedXPGameProfile.pokemonAnil.matches(detected: detected, rootURL: extractionRoot) {
            return extractionRoot
        }
        let children = try fileManager.contentsOfDirectory(
            at: extractionRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        let matches = children.filter { child in
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let detected = try? EngineDetector.detectGame(at: child) else { return false }
            return CertifiedXPGameProfile.pokemonAnil.matches(detected: detected, rootURL: child)
        }
        guard matches.count == 1, let match = matches.first else {
            throw PokemonAnilUpdateError.wrongGame
        }
        return match
    }

    private func writeImportManifest(
        for game: GameRecord,
        rootURL: URL,
        transactionID: UUID
    ) throws {
        let inventory = try Self.inventory(rootURL, fileManager: fileManager)
        let manifest = GameImportManifest(
            transactionID: transactionID,
            gameID: game.id,
            engine: game.engine,
            files: inventory.files,
            totalByteCount: inventory.totalBytes,
            contentFingerprint: inventory.fingerprint
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestURL = try appPaths.importManifestsDirectoryURL
            .appendingPathComponent("\(game.id.uuidString).json", isDirectory: false)
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)
    }

    private func preserveImportManifest(for gameID: UUID, transactionRoot: URL) throws {
        let manifestURL = try appPaths.importManifestsDirectoryURL
            .appendingPathComponent("\(gameID.uuidString).json", isDirectory: false)
        let preservedURL = transactionRoot.appendingPathComponent(
            "PreviousImportManifest.json",
            isDirectory: false
        )
        let absentMarker = transactionRoot.appendingPathComponent(
            "PreviousImportManifest.absent",
            isDirectory: false
        )
        guard fileManager.fileExists(atPath: manifestURL.path(percentEncoded: false)) else {
            try Data().write(to: absentMarker, options: .atomic)
            return
        }
        let values = try manifestURL.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
        ])
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let size = values.fileSize,
              size > 0, size <= 16 * 1_024 * 1_024 else {
            throw PokemonAnilUpdateError.publicationFailed
        }
        try Data(contentsOf: manifestURL).write(to: preservedURL, options: .atomic)
    }

    private nonisolated static func restoreImportManifest(
        transactionRoot: URL,
        importManifestsRoot: URL,
        gameID: UUID,
        fileManager: FileManager
    ) throws {
        let preservedURL = transactionRoot.appendingPathComponent(
            "PreviousImportManifest.json",
            isDirectory: false
        )
        let absentMarker = transactionRoot.appendingPathComponent(
            "PreviousImportManifest.absent",
            isDirectory: false
        )
        let hasPreserved = fileManager.fileExists(atPath: preservedURL.path(percentEncoded: false))
        let wasAbsent = fileManager.fileExists(atPath: absentMarker.path(percentEncoded: false))
        guard hasPreserved || wasAbsent else { return }

        let manifestURL = importManifestsRoot.appendingPathComponent(
            "\(gameID.uuidString).json",
            isDirectory: false
        )
        let failedManifestURL = transactionRoot.appendingPathComponent(
            "FailedImportManifest-\(UUID().uuidString).json",
            isDirectory: false
        )
        var movedCurrent = false
        if fileManager.fileExists(atPath: manifestURL.path(percentEncoded: false)) {
            try fileManager.moveItem(at: manifestURL, to: failedManifestURL)
            movedCurrent = true
        }
        do {
            if hasPreserved {
                try fileManager.moveItem(at: preservedURL, to: manifestURL)
            }
        } catch {
            if movedCurrent,
               !fileManager.fileExists(atPath: manifestURL.path(percentEncoded: false)) {
                try? fileManager.moveItem(at: failedManifestURL, to: manifestURL)
            }
            throw PokemonAnilUpdateError.rollbackFailed(recoveryURL: preservedURL)
        }
    }

    private static func validateExtractedTree(_ root: URL, fileManager: FileManager) throws {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey],
            options: []
        ) else { throw PokemonAnilUpdateError.extractionFailed }
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
            guard values.isSymbolicLink != true,
                  values.isRegularFile == true || values.isDirectory == true else {
                throw PokemonAnilUpdateError.unsafeArchive(url.lastPathComponent)
            }
        }
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private struct Inventory {
        var files: [GameImportFileMetadata]
        var totalBytes: Int64
        var fingerprint: String
    }

    private static func inventory(_ root: URL, fileManager: FileManager) throws -> Inventory {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else { throw PokemonAnilUpdateError.extractionFailed }
        let prefix = root.standardizedFileURL.path + "/"
        var files: [GameImportFileMetadata] = []
        var total: Int64 = 0
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isSymbolicLink != true else {
                throw PokemonAnilUpdateError.unsafeArchive(url.lastPathComponent)
            }
            guard values.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { throw PokemonAnilUpdateError.unsafeArchive(url.lastPathComponent) }
            let relative = String(path.dropFirst(prefix.count))
            let size = Int64(values.fileSize ?? 0)
            let digest = try sha256(of: url)
            total += size
            files.append(.init(relativePath: relative, byteCount: size, sha256: digest))
        }
        files.sort { $0.relativePath < $1.relativePath }
        var fingerprintHasher = SHA256()
        for file in files {
            fingerprintHasher.update(data: Data("\(file.relativePath)\u{0}\(file.byteCount)\u{0}\(file.sha256)\n".utf8))
        }
        let fingerprint = fingerprintHasher.finalize().map { String(format: "%02x", $0) }.joined()
        return Inventory(files: files, totalBytes: total, fingerprint: fingerprint)
    }
}

private final class SecureDownloadOperation: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let sourceURL: URL
    private let destinationURL: URL
    private let expectedByteCount: Int64
    private let progress: @Sendable (Int64, Int64) -> Void
    private let allowedHosts: Set<String> = [
        "github.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com",
        "github-releases.githubusercontent.com"
    ]
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var task: URLSessionDownloadTask?
    private var session: URLSession?
    private var completed = false
    private var cancellationRequested = false
    private var resumedOnce = false

    init(
        sourceURL: URL,
        destinationURL: URL,
        expectedByteCount: Int64,
        progress: @escaping @Sendable (Int64, Int64) -> Void
    ) {
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.expectedByteCount = expectedByteCount
        self.progress = progress
    }

    func start() async throws {
        try Task.checkCancellation()
        guard sourceURL.scheme?.lowercased() == "https",
              let sourceHost = sourceURL.host?.lowercased(),
              allowedHosts.contains(sourceHost),
              expectedByteCount > 0,
              expectedByteCount <= 4_000_000_000 else {
            throw PokemonAnilUpdateError.downloadRejected
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                self.continuation = continuation
                let configuration = URLSessionConfiguration.ephemeral
                configuration.timeoutIntervalForRequest = 30
                configuration.timeoutIntervalForResource = 60 * 60
                configuration.waitsForConnectivity = false
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                self.session = session
                let task = session.downloadTask(with: sourceURL)
                self.task = task
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        lock.lock()
        cancellationRequested = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard request.url?.scheme?.lowercased() == "https",
              let host = request.url?.host?.lowercased(),
              allowedHosts.contains(host) else {
            completionHandler(nil)
            finish(.failure(PokemonAnilUpdateError.downloadRejected))
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > expectedByteCount ||
            (totalBytesExpectedToWrite > 0 && totalBytesExpectedToWrite != expectedByteCount) {
            downloadTask.cancel()
            finish(.failure(PokemonAnilUpdateError.sizeMismatch(
                expected: expectedByteCount,
                actual: totalBytesWritten
            )))
            return
        }
        progress(totalBytesWritten, totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedByteCount)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let response = downloadTask.response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode),
              response.url?.scheme?.lowercased() == "https",
              let host = response.url?.host?.lowercased(),
              allowedHosts.contains(host) else {
            finish(.failure(PokemonAnilUpdateError.downloadRejected))
            return
        }
        if response.expectedContentLength > 0,
           response.expectedContentLength != expectedByteCount {
            finish(.failure(PokemonAnilUpdateError.sizeMismatch(
                expected: expectedByteCount,
                actual: response.expectedContentLength
            )))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.moveItem(at: location, to: destinationURL)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let nsError = error as NSError
        let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data

        lock.lock()
        if cancellationRequested {
            lock.unlock()
            finish(.failure(CancellationError()))
            return
        }
        let shouldResume = !resumedOnce && resumeData?.isEmpty == false
        if shouldResume, let resumeData {
            resumedOnce = true
            let resumedTask = session.downloadTask(withResumeData: resumeData)
            if task === self.task {
                self.task = resumedTask
            }
            lock.unlock()
            resumedTask.resume()
            return
        }
        lock.unlock()
        finish(.failure(error))
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        completed = true
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        lock.unlock()
        switch result {
        case .success:
            session?.finishTasksAndInvalidate()
        case .failure:
            session?.invalidateAndCancel()
        }
        continuation?.resume(with: result)
    }
}

private enum ZipSafetyInspector {
    struct Summary: Sendable {
        var entryCount: Int
        var totalUncompressedBytes: Int64
    }

    static func inspect(_ archiveURL: URL) throws -> Summary {
        let handle = try FileHandle(forReadingFrom: archiveURL)
        defer { try? handle.close() }
        let fileSize = try handle.seekToEnd()
        let tailSize = min(UInt64(65_557), fileSize)
        try handle.seek(toOffset: fileSize - tailSize)
        let tail = try handle.readToEnd() ?? Data()
        let eocdCandidates = tail.offsets(ofLittleEndianUInt32: 0x0605_4b50).filter { offset in
            guard offset + 22 <= tail.count else { return false }
            let commentLength = Int(tail.uint16LE(at: offset + 20))
            return offset + 22 + commentLength == tail.count
        }
        guard eocdCandidates.count == 1,
              let eocdOffset = eocdCandidates.first else {
            throw PokemonAnilUpdateError.unsafeArchive("directorio ZIP ausente")
        }
        let disk = tail.uint16LE(at: eocdOffset + 4)
        let centralDisk = tail.uint16LE(at: eocdOffset + 6)
        let entriesOnDisk = Int(tail.uint16LE(at: eocdOffset + 8))
        let entries = Int(tail.uint16LE(at: eocdOffset + 10))
        let centralSize = UInt64(tail.uint32LE(at: eocdOffset + 12))
        let centralOffset = UInt64(tail.uint32LE(at: eocdOffset + 16))
        let absoluteEOCDOffset = fileSize - tailSize + UInt64(eocdOffset)
        guard disk == 0,
              centralDisk == 0,
              entriesOnDisk == entries,
              entries > 0,
              entries < Int(UInt16.max),
              entries <= 150_000,
              centralOffset <= absoluteEOCDOffset,
              centralSize <= absoluteEOCDOffset - centralOffset,
              centralOffset + centralSize == absoluteEOCDOffset else {
            throw PokemonAnilUpdateError.unsafeArchive("ZIP multidisco o fuera de límites")
        }

        try handle.seek(toOffset: centralOffset)
        var totalUncompressed: Int64 = 0
        var seen = Set<String>()
        var localEntries: [(
            name: String,
            flags: UInt16,
            method: UInt16,
            crc32: UInt32,
            compressed: UInt32,
            uncompressed: UInt32,
            offset: UInt32
        )] = []
        for _ in 0..<entries {
            try Task.checkCancellation()
            guard let fixed = try handle.read(upToCount: 46), fixed.count == 46,
                  fixed.uint32LE(at: 0) == 0x0201_4b50 else {
                throw PokemonAnilUpdateError.unsafeArchive("cabecera central inválida")
            }
            let flags = fixed.uint16LE(at: 8)
            let method = fixed.uint16LE(at: 10)
            let crc32 = fixed.uint32LE(at: 16)
            let compressed = Int64(fixed.uint32LE(at: 20))
            let uncompressed = Int64(fixed.uint32LE(at: 24))
            let nameLength = Int(fixed.uint16LE(at: 28))
            let extraLength = Int(fixed.uint16LE(at: 30))
            let commentLength = Int(fixed.uint16LE(at: 32))
            let madeBy = fixed.uint16LE(at: 4)
            let creatorOS = UInt8(madeBy >> 8)
            let externalAttributes = fixed.uint32LE(at: 38)
            let localHeaderOffset = fixed.uint32LE(at: 42)
            let allowedFlags: UInt16 = 0x080e // deflate level, descriptor and UTF-8
            guard flags & ~allowedFlags == 0,
                  (method == 8 || flags & 0x0006 == 0),
                  method == 0 || method == 8,
                  compressed != Int64(UInt32.max), uncompressed != Int64(UInt32.max),
                  nameLength > 0, nameLength <= 4096,
                  uncompressed <= 2_500_000_000 else {
                throw PokemonAnilUpdateError.unsafeArchive("entrada cifrada, ZIP64 o desmesurada")
            }
            guard let nameData = try handle.read(upToCount: nameLength), nameData.count == nameLength else {
                throw PokemonAnilUpdateError.unsafeArchive("nombre truncado")
            }
            let name: String
            if flags & 0x0800 != 0 {
                guard let utf8Name = String(data: nameData, encoding: .utf8) else {
                    throw PokemonAnilUpdateError.unsafeArchive("nombre UTF-8 inválido")
                }
                name = utf8Name
            } else {
                name = String(data: nameData, encoding: .utf8)
                    ?? String(data: nameData, encoding: .isoLatin1)
                    ?? ""
            }
            let normalized = try normalizedPath(name)
            let folded = normalized.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            guard seen.insert(folded).inserted else {
                throw PokemonAnilUpdateError.unsafeArchive(normalized)
            }
            guard creatorOS == 0 || creatorOS == 3 || creatorOS == 19 else {
                throw PokemonAnilUpdateError.unsafeArchive(
                    "creador ZIP no soportado: \(normalized)"
                )
            }
            let isDirectoryName = normalized.hasSuffix("/")
            if creatorOS == 3 || creatorOS == 19 {
                let mode = UInt16((externalAttributes >> 16) & 0xffff)
                let type = mode & 0xf000
                guard type == 0 ||
                        (type == 0x4000 && isDirectoryName) ||
                        (type == 0x8000 && !isDirectoryName) else {
                    throw PokemonAnilUpdateError.unsafeArchive(normalized)
                }
            } else {
                let dosAttributes = UInt8(externalAttributes & 0xff)
                let isDOSDirectory = dosAttributes & 0x10 != 0
                guard dosAttributes & 0x08 == 0,
                      !isDOSDirectory || isDirectoryName else {
                    throw PokemonAnilUpdateError.unsafeArchive(normalized)
                }
            }
            if compressed == 0 && uncompressed > 0 ||
               (compressed > 0 && uncompressed / compressed > 250) {
                throw PokemonAnilUpdateError.unsafeArchive(normalized)
            }
            totalUncompressed += uncompressed
            guard totalUncompressed <= 8_000_000_000 else {
                throw PokemonAnilUpdateError.unsafeArchive("tamaño descomprimido excesivo")
            }
            localEntries.append((
                name: normalized,
                flags: flags,
                method: method,
                crc32: crc32,
                compressed: UInt32(compressed),
                uncompressed: UInt32(uncompressed),
                offset: localHeaderOffset
            ))
            try handle.seek(toOffset: try handle.offset() + UInt64(extraLength + commentLength))
        }

        let parsedCentralEnd = try handle.offset()
        guard parsedCentralEnd == centralOffset + centralSize else {
            throw PokemonAnilUpdateError.unsafeArchive("tamaño del directorio central inconsistente")
        }

        var localOffsets = Set<UInt32>()
        var occupiedRanges: [(start: UInt64, end: UInt64, name: String)] = []
        for entry in localEntries {
            try Task.checkCancellation()
            guard localOffsets.insert(entry.offset).inserted,
                  UInt64(entry.offset) + 30 <= centralOffset else {
                throw PokemonAnilUpdateError.unsafeArchive(entry.name)
            }
            try handle.seek(toOffset: UInt64(entry.offset))
            guard let local = try handle.read(upToCount: 30), local.count == 30,
                  local.uint32LE(at: 0) == 0x0403_4b50,
                  local.uint16LE(at: 6) == entry.flags,
                  local.uint16LE(at: 8) == entry.method else {
                throw PokemonAnilUpdateError.unsafeArchive("cabecera local distinta: \(entry.name)")
            }
            let localCompressed = local.uint32LE(at: 18)
            let localUncompressed = local.uint32LE(at: 22)
            let localCRC32 = local.uint32LE(at: 14)
            let localNameLength = Int(local.uint16LE(at: 26))
            let localExtraLength = Int(local.uint16LE(at: 28))
            guard localNameLength > 0, localNameLength <= 4096,
                  let localNameData = try handle.read(upToCount: localNameLength),
                  localNameData.count == localNameLength else {
                throw PokemonAnilUpdateError.unsafeArchive(entry.name)
            }
            let localName = String(data: localNameData, encoding: .utf8)
                ?? String(data: localNameData, encoding: .isoLatin1)
                ?? ""
            guard try normalizedPath(localName) == entry.name else {
                throw PokemonAnilUpdateError.unsafeArchive("nombre local distinto: \(entry.name)")
            }
            if entry.flags & 0x8 == 0 {
                guard localCRC32 == entry.crc32,
                      localCompressed == entry.compressed,
                      localUncompressed == entry.uncompressed else {
                    throw PokemonAnilUpdateError.unsafeArchive("tamaño local distinto: \(entry.name)")
                }
            }
            let payloadOffset = UInt64(entry.offset)
                + 30 + UInt64(localNameLength + localExtraLength)
            guard payloadOffset <= centralOffset,
                  payloadOffset + UInt64(entry.compressed) <= centralOffset else {
                throw PokemonAnilUpdateError.unsafeArchive("datos fuera de límites: \(entry.name)")
            }
            var entryEnd = payloadOffset + UInt64(entry.compressed)
            if entry.flags & 0x8 != 0 {
                try handle.seek(toOffset: entryEnd)
                guard let descriptorPrefix = try handle.read(upToCount: 16),
                      descriptorPrefix.count >= 12 else {
                    throw PokemonAnilUpdateError.unsafeArchive("descriptor truncado: \(entry.name)")
                }
                let hasSignature = descriptorPrefix.uint32LE(at: 0) == 0x0807_4b50
                let valueOffset = hasSignature ? 4 : 0
                guard descriptorPrefix.count >= valueOffset + 12,
                      descriptorPrefix.uint32LE(at: valueOffset) == entry.crc32,
                      descriptorPrefix.uint32LE(at: valueOffset + 4) == entry.compressed,
                      descriptorPrefix.uint32LE(at: valueOffset + 8) == entry.uncompressed else {
                    throw PokemonAnilUpdateError.unsafeArchive("descriptor distinto: \(entry.name)")
                }
                entryEnd += UInt64(valueOffset + 12)
                guard entryEnd <= centralOffset else {
                    throw PokemonAnilUpdateError.unsafeArchive("descriptor fuera de límites: \(entry.name)")
                }
            }
            occupiedRanges.append((UInt64(entry.offset), entryEnd, entry.name))
        }
        occupiedRanges.sort { $0.start < $1.start }
        guard occupiedRanges.first?.start == 0,
              occupiedRanges.last?.end == centralOffset else {
            throw PokemonAnilUpdateError.unsafeArchive("regiones ZIP no contiguas")
        }
        for pair in zip(occupiedRanges, occupiedRanges.dropFirst()) {
            guard pair.0.end == pair.1.start else {
                throw PokemonAnilUpdateError.unsafeArchive(
                    "datos solapados o hueco ambiguo: \(pair.0.name) / \(pair.1.name)"
                )
            }
        }
        return Summary(entryCount: entries, totalUncompressedBytes: totalUncompressed)
    }

    private static func normalizedPath(_ raw: String) throws -> String {
        let value = raw.replacingOccurrences(of: "\\", with: "/")
        let components = value.split(separator: "/", omittingEmptySubsequences: false)
        guard !value.isEmpty, !value.hasPrefix("/"), !value.contains("\u{0}"),
              !value.contains("//"),
              !value.contains(":"),
              components.allSatisfy({ !$0.isEmpty || $0 == components.last }),
              components.allSatisfy({ $0 != "." && $0 != ".." }) else {
            throw PokemonAnilUpdateError.unsafeArchive(raw)
        }
        return value
    }
}

private extension Data {
    func uint16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func uint32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset]) |
            (UInt32(self[offset + 1]) << 8) |
            (UInt32(self[offset + 2]) << 16) |
            (UInt32(self[offset + 3]) << 24)
    }

    func offsets(ofLittleEndianUInt32 value: UInt32) -> [Int] {
        guard count >= 4 else { return [] }
        var matches: [Int] = []
        for offset in 0...(count - 4) where uint32LE(at: offset) == value {
            matches.append(offset)
        }
        return matches
    }
}
