import Foundation
import PlayerCore

public enum GameLibraryAdmissionError: LocalizedError, Equatable, Sendable {
    case duplicateExternalLocation(existingTitle: String)
    case duplicateContent(existingTitle: String)
    case duplicateCleanupFailed(String)

    public var errorDescription: String? {
        switch self {
        case .duplicateExternalLocation(let existingTitle):
            return "Esta carpeta ya está enlazada en la biblioteca como \(existingTitle)."
        case .duplicateContent(let existingTitle):
            return "Ya tienes esta misma versión de «\(existingTitle)». No hace falta volver a añadirla."
        case .duplicateCleanupFailed(let reason):
            return "Se detectó un juego duplicado, pero no se pudo limpiar la copia nueva: \(reason)"
        }
    }
}

public enum GameUpdateError: LocalizedError, Equatable, Sendable {
    case gameMissing
    case anotherEngine(installedTitle: String)
    case looksLikePatch(installedTitle: String)
    case failed(installedTitle: String, reason: String)
    case rollbackFailed(recoveryURL: URL)

    public var errorDescription: String? {
        switch self {
        case .gameMissing:
            return "El juego que querías actualizar ya no está en la biblioteca. Añade el archivo como juego nuevo."
        case .anotherEngine(let title):
            return "El archivo no parece una versión de «\(title)»: está hecho con otro motor. No se ha cambiado nada; puedes añadirlo como juego nuevo."
        case .looksLikePatch(let title):
            return "El archivo ocupa mucho menos que «\(title)» y parece un parche, no el juego completo. No se ha cambiado nada. Descarga la versión completa, o añádelo como juego nuevo si lo es."
        case .failed(let title, let reason):
            return "No se ha podido actualizar «\(title)». Sigues teniendo la versión anterior, con tus partidas. (\(reason))"
        case .rollbackFailed(let recoveryURL):
            return "No se ha podido terminar la actualización ni recuperar la versión anterior. Sus archivos están en \(recoveryURL.path)."
        }
    }
}

public enum GameLibraryRemovalError: LocalizedError, Equatable, Sendable {
    case unmanagedImportedLocation
    case rollbackFailed(String)
    case cleanupPending(String)

    public var errorDescription: String? {
        switch self {
        case .unmanagedImportedLocation:
            return "La copia registrada no está dentro de la biblioteca administrada y no se ha eliminado."
        case .rollbackFailed(let reason):
            return "No se pudo completar ni revertir la eliminación de forma segura: \(reason)"
        case .cleanupPending(let reason):
            return "El juego se ha retirado de la biblioteca, pero queda una limpieza segura pendiente: \(reason)"
        }
    }
}

enum GameRemovalFaultPoint: String, Sendable {
    case afterJournalPersisted
    case afterPayloadStaged
    case afterRecordRemoved
    case beforePayloadCleanup
}

private struct GameRemovalJournal: Codable, Sendable {
    static let schemaVersion = 1

    enum State: String, Codable, Sendable {
        case prepared
        case payloadStaged
        case recordRemoved
        case cleanupPending
    }

    let schemaVersion: Int
    let transactionID: UUID
    let gameID: UUID
    let expectedManagedPath: String
    let payloadWasPresent: Bool
    let createdAt: Date
    var state: State
    var failureDescription: String?
}

private struct GameAdmissionWaiter {
    let id: UUID
    let continuation: CheckedContinuation<Bool, Never>
}

private enum ManagedRemovalPathValidationError: LocalizedError {
    case outsideManagedRoot(path: String, root: String)
    case symbolicLink(path: String)

    var errorDescription: String? {
        switch self {
        case let .outsideManagedRoot(path, root):
            return "La ruta \(path) no pertenece físicamente a la raíz administrada \(root)."
        case let .symbolicLink(path):
            return "La jerarquía administrada contiene un enlace simbólico: \(path)"
        }
    }
}

enum SaveMigrationFaultPoint: String, Sendable {
    case afterMove
    case afterAlias
}

private struct SaveMigrationManifest: Codable {
    enum State: String, Codable {
        case prepared
        case committed
        case rolledBack
        case rollbackFailed
    }

    struct Entry: Codable {
        let originalPath: String
        let snapshotName: String
        let existed: Bool
    }

    let transactionID: UUID
    let gameID: UUID
    let createdAt: Date
    var completedAt: Date?
    var state: State
    let entries: [Entry]
    var failureDescription: String?
}

/// Filesystem snapshot used only while normalizing save locations. The backup
/// is durable and timestamped; the staging directory is an in-flight marker so
/// an interrupted migration can never look committed.
private final class SaveMigrationTransaction {
    private let fileManager = FileManager.default
    private let backupURL: URL
    private let stagingURL: URL
    private let backupManifestURL: URL
    private let stagingManifestURL: URL
    private var manifest: SaveMigrationManifest

    init(gameID: UUID, appPaths: AppPaths, targets: [URL]) throws {
        let transactionID = UUID()
        let timestamp = Self.timestamp()
        backupURL = appPaths.rootURL
            .appendingPathComponent("SaveMigrationBackups", isDirectory: true)
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
            .appendingPathComponent("\(timestamp)-\(transactionID.uuidString)", isDirectory: true)
        stagingURL = appPaths.rootURL
            .appendingPathComponent("SaveMigrationStaging", isDirectory: true)
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
            .appendingPathComponent(transactionID.uuidString, isDirectory: true)
        backupManifestURL = backupURL.appendingPathComponent("manifest.json", isDirectory: false)
        stagingManifestURL = stagingURL.appendingPathComponent("manifest.json", isDirectory: false)

        let fm = FileManager.default
        let uniqueTargets = Dictionary(grouping: targets.map(\.standardizedFileURL), by: \.path)
            .values
            .compactMap(\.first)
            .sorted { $0.path < $1.path }
        let entries = uniqueTargets.enumerated().map { index, url in
            SaveMigrationManifest.Entry(
                originalPath: url.path,
                snapshotName: String(format: "%03d.snapshot", index),
                existed: Self.nodeExists(at: url, fileManager: fm)
            )
        }
        manifest = SaveMigrationManifest(
            transactionID: transactionID,
            gameID: gameID,
            createdAt: Date(),
            completedAt: nil,
            state: .prepared,
            entries: entries,
            failureDescription: nil
        )

        do {
            try fileManager.createDirectory(at: backupURL, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: stagingURL, withIntermediateDirectories: true)
            let snapshotsURL = backupURL.appendingPathComponent("snapshots", isDirectory: true)
            try fileManager.createDirectory(at: snapshotsURL, withIntermediateDirectories: true)
            for entry in entries where entry.existed {
                try Self.cloneNode(
                    from: URL(fileURLWithPath: entry.originalPath),
                    to: snapshotsURL.appendingPathComponent(entry.snapshotName),
                    fileManager: fileManager
                )
            }
            try persistManifest()
        } catch {
            try? fileManager.removeItem(at: stagingURL)
            try? fileManager.removeItem(at: backupURL)
            throw error
        }
    }

    func commit() throws {
        manifest.state = .committed
        manifest.completedAt = Date()
        try persistManifest()
        try fileManager.removeItem(at: stagingURL)
    }

    func rollback(after failure: Error) throws {
        do {
            let snapshotsURL = backupURL.appendingPathComponent("snapshots", isDirectory: true)
            for entry in manifest.entries.reversed() {
                let originalURL = URL(fileURLWithPath: entry.originalPath)
                if Self.nodeExists(at: originalURL, fileManager: fileManager) {
                    try fileManager.removeItem(at: originalURL)
                }
                guard entry.existed else { continue }
                try fileManager.createDirectory(
                    at: originalURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try Self.cloneNode(
                    from: snapshotsURL.appendingPathComponent(entry.snapshotName),
                    to: originalURL,
                    fileManager: fileManager
                )
            }
            manifest.state = .rolledBack
            manifest.completedAt = Date()
            manifest.failureDescription = failure.localizedDescription
            try persistManifest()
            try fileManager.removeItem(at: stagingURL)
        } catch {
            manifest.state = .rollbackFailed
            manifest.completedAt = Date()
            manifest.failureDescription = "\(failure.localizedDescription); rollback: \(error.localizedDescription)"
            try? persistManifest()
            throw error
        }
    }

    private func persistManifest() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(manifest)
        try data.write(to: backupManifestURL, options: .atomic)
        try data.write(to: stagingManifestURL, options: .atomic)
    }

    private static func nodeExists(at url: URL, fileManager: FileManager) -> Bool {
        fileManager.fileExists(atPath: url.path) ||
            (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private static func cloneNode(from sourceURL: URL, to destinationURL: URL, fileManager: FileManager) throws {
        if let destination = try? fileManager.destinationOfSymbolicLink(atPath: sourceURL.path) {
            try fileManager.createSymbolicLink(atPath: destinationURL.path, withDestinationPath: destination)
        } else {
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
        }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter.string(from: Date())
    }
}

private actor GameArtworkLibraryMutationGate {
    private var activeGameIDs: Set<UUID> = []
    private var waiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]

    func perform<T: Sendable>(
        gameID: UUID,
        operation: @Sendable () async throws -> T
    ) async rethrows -> T {
        await acquire(gameID)
        do {
            let result = try await operation()
            release(gameID)
            return result
        } catch {
            release(gameID)
            throw error
        }
    }

    private func acquire(_ gameID: UUID) async {
        guard activeGameIDs.contains(gameID) else {
            activeGameIDs.insert(gameID)
            return
        }
        await withCheckedContinuation { continuation in
            waiters[gameID, default: []].append(continuation)
        }
    }

    private func release(_ gameID: UUID) {
        guard var queued = waiters[gameID], !queued.isEmpty else {
            waiters.removeValue(forKey: gameID)
            activeGameIDs.remove(gameID)
            return
        }
        let next = queued.removeFirst()
        waiters[gameID] = queued.isEmpty ? nil : queued
        next.resume()
    }
}

public actor GameLibraryCoordinator {
    public typealias CertificationFingerprintProvider = @Sendable (GameRecord, URL) throws -> GameCertificationFingerprint

    private let libraryStore: GameLibraryStore
    private let bookmarkStore: SecurityScopedBookmarkStore
    private let diagnosticsStore: DiagnosticsStore
    private let appPaths: AppPaths
    private let stagedGameImporter: StagedGameImporter
    private let artworkStore: GameArtworkStore
    private let artworkMutationGate = GameArtworkLibraryMutationGate()
    private let certificationFingerprintProvider: CertificationFingerprintProvider
    private let saveMigrationFaultInjector: (@Sendable (SaveMigrationFaultPoint) throws -> Void)?
    private let gameRemovalFaultInjector: (@Sendable (GameRemovalFaultPoint) throws -> Void)?
    private var verificationGeneration: UUID?
    private var gameRemovalRecoveryTask: Task<Void, Error>?
    private var activeGameRemovalTransactions: Set<UUID> = []
    private var gameAdmissionIsActive = false
    private var gameAdmissionWaiters: [GameAdmissionWaiter] = []
    private var artworkPrecommitDelay: Duration = .zero

    func setArtworkPrecommitDelayForTesting(_ delay: Duration) {
        artworkPrecommitDelay = delay
    }

    public init(
        libraryStore: GameLibraryStore? = nil,
        bookmarkStore: SecurityScopedBookmarkStore? = nil,
        diagnosticsStore: DiagnosticsStore? = nil,
        appPaths: AppPaths? = nil,
        certificationFingerprintProvider: CertificationFingerprintProvider? = nil
    ) throws {
        let resolvedAppPaths = try appPaths ?? AppPaths()
        self.appPaths = resolvedAppPaths
        self.libraryStore = try libraryStore ?? GameLibraryStore(fileURL: resolvedAppPaths.libraryFileURL)
        self.bookmarkStore = try bookmarkStore ?? SecurityScopedBookmarkStore(fileURL: resolvedAppPaths.bookmarksFileURL)
        self.diagnosticsStore = try diagnosticsStore ?? DiagnosticsStore(
            directoryURL: resolvedAppPaths.diagnosticsDirectoryURL
        )
        self.stagedGameImporter = StagedGameImporter(appPaths: resolvedAppPaths)
        self.artworkStore = GameArtworkStore(storageRootURL: try resolvedAppPaths.artworkDirectoryURL)
        self.certificationFingerprintProvider = certificationFingerprintProvider ?? Self.defaultCertificationFingerprint
        self.saveMigrationFaultInjector = nil
        self.gameRemovalFaultInjector = nil
    }

    init(
        libraryStore: GameLibraryStore? = nil,
        bookmarkStore: SecurityScopedBookmarkStore? = nil,
        diagnosticsStore: DiagnosticsStore? = nil,
        appPaths: AppPaths? = nil,
        certificationFingerprintProvider: CertificationFingerprintProvider? = nil,
        _testingSaveMigrationFaultInjector: @escaping @Sendable (SaveMigrationFaultPoint) throws -> Void
    ) throws {
        let resolvedAppPaths = try appPaths ?? AppPaths()
        self.appPaths = resolvedAppPaths
        self.libraryStore = try libraryStore ?? GameLibraryStore(fileURL: resolvedAppPaths.libraryFileURL)
        self.bookmarkStore = try bookmarkStore ?? SecurityScopedBookmarkStore(fileURL: resolvedAppPaths.bookmarksFileURL)
        self.diagnosticsStore = try diagnosticsStore ?? DiagnosticsStore(
            directoryURL: resolvedAppPaths.diagnosticsDirectoryURL
        )
        self.stagedGameImporter = StagedGameImporter(appPaths: resolvedAppPaths)
        self.artworkStore = GameArtworkStore(storageRootURL: try resolvedAppPaths.artworkDirectoryURL)
        self.certificationFingerprintProvider = certificationFingerprintProvider ?? Self.defaultCertificationFingerprint
        self.saveMigrationFaultInjector = _testingSaveMigrationFaultInjector
        self.gameRemovalFaultInjector = nil
    }

    init(
        libraryStore: GameLibraryStore? = nil,
        bookmarkStore: SecurityScopedBookmarkStore? = nil,
        diagnosticsStore: DiagnosticsStore? = nil,
        appPaths: AppPaths? = nil,
        certificationFingerprintProvider: CertificationFingerprintProvider? = nil,
        _testingGameRemovalFaultInjector: @escaping @Sendable (GameRemovalFaultPoint) throws -> Void
    ) throws {
        let resolvedAppPaths = try appPaths ?? AppPaths()
        self.appPaths = resolvedAppPaths
        self.libraryStore = try libraryStore ?? GameLibraryStore(fileURL: resolvedAppPaths.libraryFileURL)
        self.bookmarkStore = try bookmarkStore ?? SecurityScopedBookmarkStore(fileURL: resolvedAppPaths.bookmarksFileURL)
        self.diagnosticsStore = try diagnosticsStore ?? DiagnosticsStore(
            directoryURL: resolvedAppPaths.diagnosticsDirectoryURL
        )
        self.stagedGameImporter = StagedGameImporter(appPaths: resolvedAppPaths)
        self.artworkStore = GameArtworkStore(storageRootURL: try resolvedAppPaths.artworkDirectoryURL)
        self.certificationFingerprintProvider = certificationFingerprintProvider ?? Self.defaultCertificationFingerprint
        self.saveMigrationFaultInjector = nil
        self.gameRemovalFaultInjector = _testingGameRemovalFaultInjector
    }

    public func loadGames() async throws -> [GameRecord] {
        try await recoverPendingGameRemovals()
        try PokemonAnilUpdateCoordinator.recoverInterruptedUpdates(appPaths: appPaths)
        let baseline = try await libraryStore.load()
        let refreshed = try await refreshRecords(baseline)
        for (oldRecord, refreshedRecord) in zip(baseline, refreshed)
        where oldRecord.id == refreshedRecord.id && oldRecord != refreshedRecord {
            do {
                _ = try await libraryStore.mutate(recordID: oldRecord.id) { latest in
                    Self.threeWayMergeVerification(
                        verified: refreshedRecord,
                        baseline: oldRecord,
                        current: latest
                    )
                }
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                // A concurrent removal owns the missing record. Never
                // resurrect it from the stale refresh snapshot.
                continue
            }
        }
        return try await libraryStore.load()
    }

    /// Fast path used during app startup. It performs no bookmark resolution,
    /// hashing or engine detection and therefore never blocks the first paint
    /// on the size of the game library.
    public func loadCachedGames() async throws -> [GameRecord] {
        try await recoverPendingGameRemovals()
        try PokemonAnilUpdateCoordinator.recoverInterruptedUpdates(appPaths: appPaths)
        return try await libraryStore.load()
    }

    /// Verifies cached rows asynchronously in small batches. Starting a new
    /// stream supersedes the preceding generation, which coalesces duplicate
    /// refreshes and prevents stale results from mutating the library.
    public func verificationUpdates(
        for records: [GameRecord]
    ) -> AsyncStream<GameLibraryVerificationEvent> {
        let generation = UUID()
        verificationGeneration = generation
        return AsyncStream { continuation in
            let task = Task { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                for record in records {
                    guard !Task.isCancelled,
                          await self.isVerificationGenerationCurrent(generation) else {
                        continuation.finish()
                        return
                    }
                    continuation.yield(GameLibraryVerificationEvent(
                        update: LibraryVerificationUpdate(gameID: record.id, state: .verifying)
                    ))
                }

                for batchStart in stride(from: 0, to: records.count, by: 3) {
                    guard !Task.isCancelled,
                          await self.isVerificationGenerationCurrent(generation) else {
                        continuation.finish()
                        return
                    }
                    let batchEnd = min(batchStart + 3, records.count)
                    let batch = Array(records[batchStart..<batchEnd])
                    await withTaskGroup(of: GameLibraryVerificationEvent.self) { group in
                        for record in batch {
                            group.addTask { await self.verifyCachedRecord(record) }
                        }
                        for await event in group {
                            guard !Task.isCancelled,
                                  await self.isVerificationGenerationCurrent(generation) else {
                                group.cancelAll()
                                return
                            }
                            var committedEvent = event
                            if let verifiedRecord = event.verifiedRecord {
                                let baseline = records.first { $0.id == verifiedRecord.id }
                                if let baseline,
                                   let committed = try? await self.persistVerificationResult(
                                    verifiedRecord,
                                    baseline: baseline
                                   ) {
                                    committedEvent.verifiedRecord = committed
                                } else {
                                    committedEvent.verifiedRecord = nil
                                }
                            }
                            continuation.yield(committedEvent)
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func isVerificationGenerationCurrent(_ generation: UUID) -> Bool {
        verificationGeneration == generation
    }

    private func verifyCachedRecord(_ record: GameRecord) async -> GameLibraryVerificationEvent {
        do {
            try Task.checkCancellation()
            let rootURL = try await resolveRootURL(for: record)
            guard FileManager.default.fileExists(atPath: rootURL.path) else {
                return GameLibraryVerificationEvent(
                    update: LibraryVerificationUpdate(
                        gameID: record.id,
                        state: .missing,
                        message: "La carpeta del juego ya no existe."
                    )
                )
            }

            if record.sourceMode == .imported,
               let manifest = try stagedGameImporter.loadManifest(gameID: record.id),
               try !stagedGameImporter.quickVerify(manifest: manifest, rootURL: rootURL) {
                var refreshed = try refreshRecord(record, rootURL: rootURL)
                refreshed = await refreshingArtwork(for: refreshed, rootURL: rootURL)
                recordSaveOwner(of: refreshed, rootURL: rootURL)
                return GameLibraryVerificationEvent(
                    update: LibraryVerificationUpdate(
                        gameID: record.id,
                        state: .changed,
                        message: "Han cambiado archivos clave desde la importación."
                    ),
                    verifiedRecord: refreshed
                )
            }

            var refreshed = try refreshRecord(record, rootURL: rootURL)
            refreshed = try reconcileCertificationState(for: refreshed, rootURL: rootURL)
            refreshed = await refreshingArtwork(for: refreshed, rootURL: rootURL)
            recordSaveOwner(of: refreshed, rootURL: rootURL)
            let state: LibraryVerificationState = refreshed == record ? .available : .changed
            return GameLibraryVerificationEvent(
                update: LibraryVerificationUpdate(gameID: record.id, state: state),
                verifiedRecord: refreshed
            )
        } catch is CancellationError {
            return GameLibraryVerificationEvent(
                update: LibraryVerificationUpdate(gameID: record.id, state: .cached)
            )
        } catch {
            let state: LibraryVerificationState
            if record.sourceMode == .external,
               record.sourceURL == nil || !FileManager.default.isReadableFile(atPath: record.sourceURL?.path ?? "") {
                state = .permissionRequired
            } else {
                state = .invalid
            }
            return GameLibraryVerificationEvent(
                update: LibraryVerificationUpdate(
                    gameID: record.id,
                    state: state,
                    message: error.localizedDescription
                )
            )
        }
    }

    private func persistVerificationResult(
        _ verified: GameRecord,
        baseline: GameRecord
    ) async throws -> GameRecord {
        try await libraryStore.mutate(recordID: verified.id) { current in
            Self.threeWayMergeVerification(
                verified: verified,
                baseline: baseline,
                current: current
            )
        }
    }

    /// Verification owns only fields it actually changed. If the user changed
    /// the same field after the snapshot was taken, the current value wins.
    /// This includes artwork and editable runtime settings.
    nonisolated private static func threeWayMergeVerification(
        verified: GameRecord,
        baseline: GameRecord,
        current: GameRecord
    ) -> GameRecord {
        var merged = current
        func merge<Value: Equatable>(_ keyPath: WritableKeyPath<GameRecord, Value>) {
            let oldValue = baseline[keyPath: keyPath]
            let verifiedValue = verified[keyPath: keyPath]
            let currentValue = current[keyPath: keyPath]
            if verifiedValue != oldValue, currentValue == oldValue {
                merged[keyPath: keyPath] = verifiedValue
            }
        }

        merge(\.title)
        merge(\.engine)
        merge(\.runtimeKind)
        merge(\.sourceMode)
        merge(\.sourceURL)
        merge(\.importedURL)
        merge(\.iconURL)
        merge(\.artwork)
        merge(\.version)
        merge(\.lastPlayedAt)
        merge(\.runtimeProfile)
        merge(\.runtimeSelectionMode)
        merge(\.runtimeBackend)
        merge(\.normalizationStatus)
        merge(\.certificationState)
        merge(\.detectedBundledRubyVersion)
        merge(\.recommendedRubyVersion)
        merge(\.runtimeRecommendationReason)
        merge(\.compatibilityProfile)
        return merged
    }

    public func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord {
        try await addGame(from: sourceURL, mode: mode, progress: nil)
    }

    public func addGame(
        from sourceURL: URL,
        mode: GameSourceMode,
        progress: (@Sendable (GameImportProgress) -> Void)?
    ) async throws -> GameRecord {
        let didAccessSource = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccessSource { sourceURL.stopAccessingSecurityScopedResource() } }
        try await acquireGameAdmissionPermit()
        var holdsAdmissionPermit = true
        defer {
            if holdsAdmissionPermit {
                releaseGameAdmissionPermit()
            }
        }
        try Task.checkCancellation()
        try await recoverPendingGameRemovals()
        // The chosen folder may hold the game one or more folders deep
        // ("NovaV2.0/Nova"), as a ZIP often does: link or copy that folder.
        let gameRootURL = try EngineDetector.detectGame(in: sourceURL).rootURL
        let currentRecords = try await libraryStore.load()
        if mode == .external,
           let duplicate = currentRecords.first(where: {
               $0.sourceMode == .external && Self.locationsMatch($0.sourceURL, gameRootURL)
           }) {
            throw GameLibraryAdmissionError.duplicateExternalLocation(existingTitle: duplicate.title)
        }

        // A game that comes back takes up the saves it left when it was removed.
        let saveRecords = GameSaveRecords(appPaths: appPaths)
        let recordID = try identifierLeftBy(
            EngineDetector.detectGame(at: gameRootURL), at: gameRootURL, among: currentRecords
        ) ?? UUID()
        var contentIdentity: GameContentIdentity?
        let publication: ImportedGamePublication?
        let detected: DetectedGame
        let importedURL: URL?
        switch mode {
        case .external:
            publication = nil
            importedURL = nil
            detected = try EngineDetector.detectGame(at: gameRootURL)
        case .imported:
            let importsRoot = try appPaths.importsDirectoryURL
            try validateManagedImportTarget(importsRoot, fileManager: .default)
            let imported = try stagedGameImporter.importCopy(
                from: gameRootURL,
                gameID: recordID,
                progress: progress
            )
            try validateManagedImportTarget(imported.rootURL, fileManager: .default)
            publication = imported
            importedURL = imported.rootURL
            detected = imported.detected

            let identity: GameContentIdentity
            do {
                identity = try GameContentIdentity.compute(
                    engine: detected.engine,
                    rootURL: imported.rootURL
                )
            } catch {
                try? discardPublishedImport(imported, gameID: recordID)
                throw error
            }
            if let duplicate = existingDuplicate(
                for: imported,
                identity: identity,
                among: currentRecords
            ) {
                do {
                    try discardPublishedImport(imported, gameID: recordID)
                } catch {
                    throw GameLibraryAdmissionError.duplicateCleanupFailed(error.localizedDescription)
                }
                throw GameLibraryAdmissionError.duplicateContent(existingTitle: duplicate.title)
            }
            contentIdentity = identity
        }

        let automatic = Self.automaticPreparation(for: detected)
        let initialRubyVersion = detected.recommendedRubyVersion
            ?? automatic?.rubyVersion
            ?? RuntimeProfile.default(for: detected.engine).rubyVersion
        var runtimeProfile = RuntimeProfile.default(for: detected.engine)
        runtimeProfile.rubyVersion = initialRubyVersion
        if let size = automatic?.logicalScreenSize { runtimeProfile.screenSize = size }

        var record = GameRecord(
            id: recordID,
            title: Self.libraryTitle(for: detected, folderName: gameRootURL.lastPathComponent),
            engine: detected.engine,
            runtimeKind: detected.runtimeKind,
            sourceMode: mode,
            sourceURL: mode == .external ? gameRootURL : nil,
            importedURL: importedURL,
            iconURL: detected.iconURL,
            version: detected.version,
            runtimeProfile: runtimeProfile,
            runtimeSelectionMode: .automatic,
            detectedBundledRubyVersion: detected.bundledRubyVersion,
            recommendedRubyVersion: detected.recommendedRubyVersion,
            runtimeRecommendationReason: detected.runtimeRecommendationReason,
            compatibilityProfile: .default(
                pokemonEssentialsLikely: detected.pokemonEssentialsLikely || (automatic?.isEssentials ?? false)
            )
        )
        let validatedRootURL = importedURL ?? gameRootURL
        let candidateProfile: CertifiedXPGameProfile?
        do {
            // A copy is also known by the name of the folder it came from.
            // Check the actual published INI as well, without losing that
            // source identity.
            let sourceIdentity = publication == nil ? detected
                : Self.detection(detected, titled: gameRootURL.deletingPathExtension().lastPathComponent)
            let sourceProfile = try Self.certifiedCompatibilityProfile(detected: sourceIdentity, rootURL: validatedRootURL)
            let publishedProfile = publication == nil ? sourceProfile
                : try Self.certifiedCompatibilityProfile(rootURL: validatedRootURL)
            // Folder name and INI title pointing at different known games:
            // prepare it from its own content rather than refuse it.
            if let sourceProfile, let publishedProfile, sourceProfile != publishedProfile {
                candidateProfile = nil
            } else {
                candidateProfile = publishedProfile ?? sourceProfile
            }
        } catch {
            if let publication {
                try rollbackPublishedImport(publication, gameID: recordID, failure: error)
            }
            throw error
        }
        if let candidateProfile {
            Self.applyCandidateCompatibilityRuntime(candidateProfile, to: &record)
        }

        // Artwork is auxiliary, but when available it follows the same durable
        // ordering as later refreshes: stage bytes, publish the library row,
        // then commit the small internal cache manifest.
        let preparedInitialArtwork = try? await artworkStore.prepareAutomaticArtwork(
            gameID: record.id,
            engine: record.engine,
            gameRootURL: validatedRootURL,
            previousRecord: nil
        )
        if let preparedInitialArtwork {
            record.artwork = preparedInitialArtwork.result.record
            record.iconURL = preparedInitialArtwork.result.coverURL
        }

        if mode == .external {
            try await bookmarkStore.save(url: gameRootURL, for: record.id)
        }

        do {
            try acceptBundledSaves(of: record, at: validatedRootURL)
        } catch {
            if let publication {
                try rollbackPublishedImport(publication, gameID: recordID, failure: error)
            }
            throw error
        }
        if let owner = try? Self.saveOwner(of: record, rootURL: validatedRootURL) {
            _ = try? saveRecords.record(contentIdentity.map(owner.with(content:)) ?? owner, of: recordID)
        }

        var libraryWasPublished = false
        do {
            _ = try await libraryStore.upsert(record)
            libraryWasPublished = true
            if let preparedInitialArtwork {
                let didCommit = try await artworkStore.commitPreparedArtworkChange(preparedInitialArtwork)
                if !didCommit {
                    throw NSError(
                        domain: "GameLibraryCoordinator",
                        code: 46,
                        userInfo: [NSLocalizedDescriptionKey: "La carátula inicial fue sustituida antes de confirmar su caché."]
                    )
                }
            }
        } catch {
            if let preparedInitialArtwork {
                var mayDiscardPreparedBytes = !libraryWasPublished
                if libraryWasPublished,
                   (try? await libraryStore.remove(recordID: record.id)) != nil {
                    mayDiscardPreparedBytes = true
                }
                if mayDiscardPreparedBytes {
                    try? await artworkStore.rollbackPreparedArtworkChange(preparedInitialArtwork)
                }
            }
            if let publication {
                try? rollbackPublishedImport(publication, gameID: recordID, failure: error)
            }
            throw error
        }
        // Duplicate admission is now impossible: the read, optional import
        // publication and library upsert all happened while this admission held
        // the permit. Diagnostics do not participate in that invariant, so let
        // the next admission proceed while they are persisted.
        releaseGameAdmissionPermit()
        holdsAdmissionPermit = false
        try await diagnosticsStore.append(
            RuntimeDiagnostics(
                phase: .detection,
                severity: .info,
                message: detectionSummary(for: detected),
                source: "EngineDetector"
            ),
            for: record.id
        )
        if let candidateProfile {
            for diagnostic in Self.certifiedRuntimeDiagnostics(
                for: candidateProfile,
                rootURL: validatedRootURL
            ) {
                try await diagnosticsStore.append(diagnostic, for: record.id)
            }
        }
        return record
    }

    /// Adds the games of another FGplay from its data folder, with their saves
    /// and settings. That folder is only read.
    public func copyLibrary(
        from folderURL: URL,
        progress: (@Sendable (_ title: String) -> Void)? = nil
    ) async throws -> CopiedLibrary {
        let didAccessSource = folderURL.startAccessingSecurityScopedResource()
        defer { if didAccessSource { folderURL.stopAccessingSecurityScopedResource() } }
        try await acquireGameAdmissionPermit()
        defer { releaseGameAdmissionPermit() }
        try await recoverPendingGameRemovals()
        let copier = try EarlierLibraryCopy(chosen: folderURL, appPaths: appPaths)
        let records = try await GameLibraryStore(
            fileURL: copier.sourceURL.appendingPathComponent("library.json")
        ).load()
        let here = try await Set(libraryStore.load().map(\.id))
        var result = CopiedLibrary()
        try await Task.detached(priority: .userInitiated) { try copier.copyShared() }.value
        for record in records {
            try Task.checkCancellation()
            if here.contains(record.id) {
                result.alreadyHere.append(record.title)
                continue
            }
            progress?(record.title)
            do {
                let copied = try await Task.detached(priority: .userInitiated) { try copier.copy(record) }.value
                if let copied {
                    _ = try await libraryStore.upsert(copied)
                    result.added.append(record.title)
                } else {
                    result.linked.append(record.title)
                }
            } catch {
                result.failed.append("\(record.title): \(error.localizedDescription)")
            }
        }
        return result
    }

    /// Replaces a managed copy with the newer version found in `sourceURL`,
    /// keeping its place in the library, its settings and its saves. The
    /// installed version stays until the new one is complete, and comes back
    /// if publishing it fails.
    public func updateGame(
        gameID: UUID,
        from sourceURL: URL,
        progress: (@Sendable (GameImportProgress) -> Void)?
    ) async throws -> GameRecord {
        let fileManager = FileManager.default
        let didAccessSource = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccessSource { sourceURL.stopAccessingSecurityScopedResource() } }
        try await acquireGameAdmissionPermit()
        defer { releaseGameAdmissionPermit() }
        try Task.checkCancellation()
        try await recoverPendingGameRemovals()

        let records = try await libraryStore.load()
        let installedURL = try appPaths.importsDirectoryURL
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
            .standardizedFileURL
        guard let record = records.first(where: { $0.id == gameID }),
              record.sourceMode == .imported,
              record.importedURL?.standardizedFileURL == installedURL,
              fileManager.fileExists(atPath: installedURL.path) else {
            throw GameUpdateError.gameMissing
        }
        try validateManagedImportTarget(installedURL, fileManager: fileManager)
        let sourceRootURL = try EngineDetector.detectGame(in: sourceURL).rootURL
        let importedManifest = try? stagedGameImporter.loadManifest(gameID: gameID)

        let stagingID = UUID()
        let staged = try stagedGameImporter.importCopy(from: sourceRootURL, gameID: stagingID, progress: progress)
        defer { try? discardPublishedImport(staged, gameID: stagingID) }
        guard staged.detected.engine == record.engine else {
            throw GameUpdateError.anotherEngine(installedTitle: record.title)
        }
        let identity = try GameContentIdentity.compute(engine: record.engine, rootURL: staged.rootURL)
        if let duplicate = existingDuplicate(for: staged, identity: identity, among: records) {
            throw GameLibraryAdmissionError.duplicateContent(existingTitle: duplicate.title)
        }
        guard try !GameUpdateFiles.looksLikePatch(
            installed: GameContentIdentity.inventorySignature(rootURL: installedURL),
            updated: GameContentIdentity.inventorySignature(rootURL: staged.rootURL)
        ) else {
            throw GameUpdateError.looksLikePatch(installedTitle: record.title)
        }

        try await protectSaves(of: record, at: installedURL, from: staged.rootURL)
        try GameUpdateFiles.carryOver(
            from: installedURL,
            to: staged.rootURL,
            engine: record.engine,
            importedAt: importedManifest?.importedAt
        )
        try acceptBundledSaves(of: record, at: staged.rootURL)
        try Task.checkCancellation()

        let backupName = ".update-backup-\(gameID.uuidString)"
        let backupURL = installedURL.deletingLastPathComponent().appendingPathComponent(backupName, isDirectory: true)
        // Left by an update the Mac switched off on; the installed copy is good.
        try? fileManager.removeItem(at: backupURL)
        do {
            _ = try fileManager.replaceItemAt(
                installedURL,
                withItemAt: staged.rootURL,
                backupItemName: backupName,
                options: [.withoutDeletingBackupItem]
            )
            try stagedGameImporter.saveManifest(GameImportManifest(
                transactionID: staged.manifest.transactionID,
                gameID: gameID,
                engine: staged.manifest.engine,
                files: staged.manifest.files,
                totalByteCount: staged.manifest.totalByteCount,
                contentFingerprint: staged.manifest.contentFingerprint
            ))
            let refreshed = try reconcileCertificationState(
                for: refreshRecord(record, rootURL: installedURL), rootURL: installedURL)
            let updated = try await libraryStore.mutate(recordID: gameID) { current in
                var updated = refreshed
                updated.artwork = current.artwork
                updated.iconURL = current.iconURL
                updated.lastPlayedAt = current.lastPlayedAt
                return updated
            }
            try? fileManager.removeItem(at: backupURL)
            GameLaunchAdjustmentStore.gameWasUpdated(gameID)
            return updated
        } catch {
            if fileManager.fileExists(atPath: backupURL.path) {
                do {
                    if fileManager.fileExists(atPath: installedURL.path) {
                        _ = try fileManager.replaceItemAt(installedURL, withItemAt: backupURL)
                    } else {
                        try fileManager.moveItem(at: backupURL, to: installedURL)
                    }
                    if let importedManifest { try stagedGameImporter.saveManifest(importedManifest) }
                } catch {
                    throw GameUpdateError.rollbackFailed(recoveryURL: backupURL)
                }
            }
            throw GameUpdateError.failed(installedTitle: record.title, reason: error.localizedDescription)
        }
    }

    /// Before an update: moves the saves still next to the game to their own
    /// folder, copies them aside and drops those the new version brings.
    private func protectSaves(of record: GameRecord, at installedURL: URL, from updatedURL: URL) async throws {
        let fileManager = FileManager.default
        let savesURL = try await maintainImportedSaveArtifactsIfNeeded(for: record, rootURL: installedURL)
        let hasSaveFiles = try !fileManager.contentsOfDirectory(
            at: savesURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ).isEmpty
        if hasSaveFiles {
            _ = try await SaveBackupStore(appPaths: appPaths).createBackup(
                gameID: record.id,
                gameFingerprint: StableGameFingerprint.compute(record: record, rootURL: installedURL),
                gameTitle: record.title,
                engine: record.engine,
                saveRoot: savesURL,
                kind: .recovery,
                displayName: "Antes de actualizar"
            )
        }
        guard try hasSavePayloadArtifacts(at: savesURL) else { return }
        for item in try fileManager.contentsOfDirectory(at: updatedURL, includingPropertiesForKeys: nil)
        where isBundledImportedSaveArtifact(item) {
            try fileManager.removeItem(at: item)
        }
    }

    private func acquireGameAdmissionPermit() async throws {
        try Task.checkCancellation()
        if !gameAdmissionIsActive {
            gameAdmissionIsActive = true
            return
        }

        let waiterID = UUID()
        let acquired = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gameAdmissionWaiters.append(GameAdmissionWaiter(
                    id: waiterID,
                    continuation: continuation
                ))
            }
        } onCancel: {
            Task { await self.cancelGameAdmissionWaiter(waiterID) }
        }
        guard acquired else { throw CancellationError() }
        if Task.isCancelled {
            // Ownership was transferred to this waiter before its cancellation
            // hop reached the actor. Return that permit instead of stranding the
            // admission queue.
            releaseGameAdmissionPermit()
            throw CancellationError()
        }
    }

    private func releaseGameAdmissionPermit() {
        if gameAdmissionWaiters.isEmpty {
            gameAdmissionIsActive = false
        } else {
            gameAdmissionWaiters.removeFirst().continuation.resume(returning: true)
        }
    }

    private func cancelGameAdmissionWaiter(_ waiterID: UUID) {
        guard let index = gameAdmissionWaiters.firstIndex(where: { $0.id == waiterID }) else {
            return
        }
        gameAdmissionWaiters.remove(at: index).continuation.resume(returning: false)
    }

    public func update(_ record: GameRecord) async throws {
        try await recoverPendingGameRemovals()
        let rootURL = try await resolveRootURL(for: record)
        let validated = try reconcileCertificationState(for: record, rootURL: rootURL)
        _ = try await libraryStore.mutate(recordID: record.id) { current in
            var updated = validated
            // Runtime/profile updates never own artwork. Preserve whatever a
            // concurrent artwork operation committed most recently.
            updated.artwork = current.artwork
            updated.iconURL = current.iconURL
            return updated
        }
    }

    public func remove(gameID: UUID) async throws {
        try await remove(gameID: gameID, keepingSaves: true)
    }

    /// Removes a game. With `keepingSaves`, whatever it saved inside its own folder is moved
    /// out first, and the game stays if that is not possible.
    public func remove(gameID: UUID, keepingSaves: Bool) async throws {
        try await recoverPendingGameRemovals()
        let current = try await libraryStore.load()
        guard let record = current.first(where: { $0.id == gameID }) else {
            return
        }

        if let importedURL = record.importedURL {
            let fileManager = FileManager.default
            let expectedURL = try appPaths.importsDirectoryURL
                .appendingPathComponent(gameID.uuidString, isDirectory: true)
                .standardizedFileURL
            guard importedURL.standardizedFileURL == expectedURL else {
                throw GameLibraryRemovalError.unmanagedImportedLocation
            }
            do {
                try validateManagedImportTarget(expectedURL, fileManager: fileManager)
            } catch {
                throw GameLibraryRemovalError.unmanagedImportedLocation
            }
            if keepingSaves, fileManager.fileExists(atPath: expectedURL.path) {
                _ = try await maintainImportedSaveArtifactsIfNeeded(for: record, rootURL: expectedURL)
                recordSaveOwner(of: record, rootURL: expectedURL)
            }
            try await removeManagedGame(
                record,
                expectedURL: expectedURL,
                fileManager: fileManager
            )
        } else {
            _ = try await libraryStore.remove(recordID: gameID)
            do {
                try await bookmarkStore.remove(for: gameID)
            } catch {
                _ = try? await libraryStore.upsert(record)
                throw error
            }
        }

        try? FileManager.default.removeItem(
            at: try appPaths.importManifestsDirectoryURL.appendingPathComponent("\(gameID.uuidString).json")
        )
        try? FileManager.default.removeItem(at: try appPaths.certificationFileURL(for: gameID))
        try? await artworkStore.removeArtwork(gameID: gameID)
    }

    /// Deletes the saves and save copies FGplay keeps for a game that has
    /// already left the library. A linked game's own folder is never touched.
    public func removeSaveData(gameID: UUID) async throws {
        guard try await !libraryStore.load().contains(where: { $0.id == gameID }) else {
            throw NSError(
                domain: "GameLibraryCoordinator",
                code: 47,
                userInfo: [NSLocalizedDescriptionKey: "El juego sigue en la biblioteca; quítalo antes de borrar sus partidas."]
            )
        }
        let fileManager = FileManager.default
        for url in try saveDataURLs(for: gameID) where fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    /// Every app-owned folder that can hold a game's saves, including the
    /// places earlier builds used and the copies made before restoring.
    private func saveDataURLs(for gameID: UUID) throws -> [URL] {
        let id = gameID.uuidString
        let saves = try appPaths.savesDirectoryURL
        return [
            saves.appendingPathComponent(id, isDirectory: true),
            saves.appendingPathComponent("_Quarantine", isDirectory: true)
                .appendingPathComponent(id, isDirectory: true),
            appPaths.rootURL.appendingPathComponent(id, isDirectory: true),
            appPaths.rootURL.appendingPathComponent("LegacySaves", isDirectory: true)
                .appendingPathComponent(id, isDirectory: true),
            try appPaths.saveBackupsDirectoryURL.appendingPathComponent(id, isDirectory: true),
            GameSaveRecords(appPaths: appPaths).directoryURL(for: gameID),
        ]
    }

    // MARK: - Saves

    public func saveUploadSource(for record: GameRecord) async throws -> SaveUpkeep.UploadSource? {
        try await saveOwner(for: record).cloudIdentity.map {
            .init(savesDirectory: GameSaveRecords(appPaths: appPaths).savesURL(for: record.id), identity: $0)
        }
    }

    /// Whose saves are the ones of `record`; it also names their copies in iCloud.
    public func saveOwner(for record: GameRecord) async throws -> SaveOwner {
        let rootURL = try await resolveRootURL(for: record)
        return try Self.saveOwner(of: refreshRecord(record, rootURL: rootURL), rootURL: rootURL)
    }

    /// Brings into the game's save folder the saves that are still inside its own folder.
    public func bringSavesTogether(for record: GameRecord) async throws {
        _ = try await maintainImportedSaveArtifactsIfNeeded(for: record, rootURL: resolveRootURL(for: record))
    }

    /// Copies the saves of `record` unless one of its copies already has them. True if it
    /// made a copy.
    @discardableResult
    public func copySavesIfNeeded(for record: GameRecord, displayName: String? = nil) async throws -> Bool {
        let rootURL = try await resolveRootURL(for: record)
        return try await SaveBackupStore(appPaths: appPaths).createAutomaticIfNeeded(
            gameID: record.id,
            gameTitle: record.title,
            engine: record.engine,
            saveRoot: GameSaveRecords(appPaths: appPaths).savesURL(for: record.id),
            displayName: displayName,
            gameFingerprint: { try StableGameFingerprint.compute(record: record, rootURL: rootURL) }
        ) != nil
    }

    private static func saveOwner(of record: GameRecord, rootURL: URL) throws -> SaveOwner {
        let recipe: GameRuntimeRecipe
        var title = record.title
        switch record.runtimeKind {
        case .gm8:
            recipe = .gameMaker8
            if let own = GameMakerExecutable.playableExecutable(in: rootURL).flatMap(GameMakerExecutable.gameTitle) {
                title = own
            }
        case .html:
            recipe = GameRuntimeRecipe(genericXP: .ruby18)
        case .rgss:
            recipe = try GamePreparationResolver.resolve(
                detected: EngineDetector.detectGame(at: rootURL), rootURL: rootURL
            )
        }
        return SaveOwner(title: title, engine: record.engine, recipe: recipe, content: nil)
    }

    private func recordSaveOwner(of record: GameRecord, rootURL: URL) {
        guard let owner = try? Self.saveOwner(of: record, rootURL: rootURL) else { return }
        _ = try? GameSaveRecords(appPaths: appPaths).record(owner, of: record.id)
    }

    private func identifierLeftBy(
        _ detected: DetectedGame, at rootURL: URL, among records: [GameRecord]
    ) throws -> UUID? {
        let record = GameRecord(
            title: Self.libraryTitle(for: detected, folderName: rootURL.lastPathComponent),
            engine: detected.engine,
            runtimeKind: detected.runtimeKind,
            sourceMode: .external,
            sourceURL: rootURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: detected.engine),
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        guard let owner = try? Self.saveOwner(of: record, rootURL: rootURL),
              let id = try GameSaveRecords(appPaths: appPaths).identifier(
                  ofSavesFor: owner,
                  notIn: Set(records.map(\.id)),
                  content: { try GameContentIdentity.compute(engine: detected.engine, rootURL: rootURL) }
              ) else { return nil }
        // The copy of a removal that has not finished yet is still there.
        let folder = try appPaths.importsDirectoryURL.appendingPathComponent(id.uuidString, isDirectory: true)
        return FileManager.default.fileExists(atPath: folder.path) ? nil : id
    }

    public func setManualArtwork(gameID: UUID, sourceURL: URL) async throws -> GameRecord {
        try await artworkMutationGate.perform(gameID: gameID) { [self] in
            try await setManualArtworkExclusively(gameID: gameID, sourceURL: sourceURL)
        }
    }

    private func setManualArtworkExclusively(
        gameID: UUID,
        sourceURL: URL
    ) async throws -> GameRecord {
        try await recoverPendingGameRemovals()
        let records = try await libraryStore.load()
        guard let record = records.first(where: { $0.id == gameID }) else {
            throw NSError(
                domain: "GameLibraryCoordinator",
                code: 41,
                userInfo: [NSLocalizedDescriptionKey: "El juego ya no está en la biblioteca."]
            )
        }
        let rootURL = try await resolveRootURL(for: record)
        let accessedGame = rootURL.startAccessingSecurityScopedResource()
        let accessedImage = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessedImage { sourceURL.stopAccessingSecurityScopedResource() }
            if accessedGame { rootURL.stopAccessingSecurityScopedResource() }
        }
        let prepared = try await artworkStore.prepareManualArtwork(
            gameID: record.id,
            engine: record.engine,
            gameRootURL: rootURL,
            sourceURL: sourceURL,
            previousRecord: record.artwork
        )
        var libraryWasUpdated = false
        do {
            let updated = try await libraryStore.mutate(recordID: gameID) { current in
                var committed = current
                committed.artwork = prepared.result.record
                committed.iconURL = prepared.result.coverURL
                return committed
            }
            libraryWasUpdated = true
            guard try await artworkStore.commitPreparedArtworkChange(prepared) else {
                throw NSError(
                    domain: "GameLibraryCoordinator",
                    code: 44,
                    userInfo: [NSLocalizedDescriptionKey: "Otra operación de carátula ha sustituido este cambio antes de confirmarlo."]
                )
            }
            return updated
        } catch {
            var mayDiscardPreparedBytes = !libraryWasUpdated
            if libraryWasUpdated,
               let rolledBack = try? await libraryStore.mutate(recordID: gameID, { current in
                   guard current.artwork == prepared.result.record else { return current }
                   var restored = current
                   restored.artwork = record.artwork
                   restored.iconURL = record.iconURL
                   return restored
               }) {
                mayDiscardPreparedBytes = rolledBack.artwork != prepared.result.record
            }
            // If library rollback itself failed, keep the staged immutable
            // bytes: the persisted record may still point at them. A later
            // successful artwork commit will prune this harmless orphan.
            if mayDiscardPreparedBytes {
                try? await artworkStore.rollbackPreparedArtworkChange(prepared)
            }
            throw error
        }
    }

    public func restoreAutomaticArtwork(gameID: UUID) async throws -> GameRecord {
        try await artworkMutationGate.perform(gameID: gameID) { [self] in
            try await rescanArtworkExclusively(
                gameID: gameID,
                force: true,
                restoringAutomatic: true
            )
        }
    }

    public func rescanArtwork(gameID: UUID, force: Bool = true) async throws -> GameRecord {
        try await artworkMutationGate.perform(gameID: gameID) { [self] in
            try await rescanArtworkExclusively(
                gameID: gameID,
                force: force,
                restoringAutomatic: false
            )
        }
    }

    private func rescanArtworkExclusively(
        gameID: UUID,
        force: Bool,
        restoringAutomatic: Bool
    ) async throws -> GameRecord {
        try await recoverPendingGameRemovals()
        let records = try await libraryStore.load()
        guard let record = records.first(where: { $0.id == gameID }) else {
            throw NSError(
                domain: "GameLibraryCoordinator",
                code: 42,
                userInfo: [NSLocalizedDescriptionKey: "El juego ya no está en la biblioteca."]
            )
        }
        let rootURL = try await resolveRootURL(for: record)
        let didAccess = rootURL.startAccessingSecurityScopedResource()
        defer { if didAccess { rootURL.stopAccessingSecurityScopedResource() } }
        if restoringAutomatic {
            guard let prepared = try await artworkStore.prepareAutomaticArtworkRestoration(
                gameID: record.id,
                engine: record.engine,
                gameRootURL: rootURL,
                previousRecord: record.artwork
            ) else {
                throw NSError(
                    domain: "GameLibraryCoordinator",
                    code: 43,
                    userInfo: [NSLocalizedDescriptionKey: "No se ha encontrado una carátula automática adecuada; se conserva la personalizada."]
                )
            }
            var libraryWasUpdated = false
            do {
                let updated = try await libraryStore.mutate(recordID: gameID) { current in
                    var committed = current
                    committed.artwork = prepared.result.record
                    committed.iconURL = prepared.result.coverURL
                    return committed
                }
                libraryWasUpdated = true
                guard try await artworkStore.commitPreparedArtworkChange(prepared) else {
                    throw NSError(
                        domain: "GameLibraryCoordinator",
                        code: 45,
                        userInfo: [NSLocalizedDescriptionKey: "Otra operación de carátula ha sustituido esta restauración antes de confirmarla."]
                    )
                }
                return updated
            } catch {
                var mayDiscardPreparedBytes = !libraryWasUpdated
                if libraryWasUpdated,
                   let rolledBack = try? await libraryStore.mutate(recordID: gameID, { current in
                       guard current.artwork == prepared.result.record else { return current }
                       var restored = current
                       restored.artwork = record.artwork
                       restored.iconURL = record.iconURL
                       return restored
                   }) {
                    mayDiscardPreparedBytes = rolledBack.artwork != prepared.result.record
                }
                if mayDiscardPreparedBytes {
                    try? await artworkStore.rollbackPreparedArtworkChange(prepared)
                }
                throw error
            }
        }

        guard let prepared = try await artworkStore.prepareAutomaticArtwork(
            gameID: record.id,
            engine: record.engine,
            gameRootURL: rootURL,
            force: force,
            previousRecord: record.artwork
        ) else {
            return try await libraryStore.load().first(where: { $0.id == gameID }) ?? record
        }
        var libraryWasUpdated = false
        do {
            let updated = try await libraryStore.mutate(recordID: gameID) { current in
                var committed = current
                committed.artwork = prepared.result.record
                committed.iconURL = prepared.result.coverURL
                return committed
            }
            libraryWasUpdated = true
            guard try await artworkStore.commitPreparedArtworkChange(prepared) else {
                throw NSError(
                    domain: "GameLibraryCoordinator",
                    code: 48,
                    userInfo: [NSLocalizedDescriptionKey: "Otra operación ha sustituido el reanálisis automático antes de confirmar su caché."]
                )
            }
            return updated
        } catch {
            var mayDiscardPreparedBytes = !libraryWasUpdated
            if libraryWasUpdated,
               let rolledBack = try? await libraryStore.mutate(recordID: gameID, { current in
                   guard current.artwork == prepared.result.record else { return current }
                   var restored = current
                   restored.artwork = record.artwork
                   restored.iconURL = record.iconURL
                   return restored
               }) {
                mayDiscardPreparedBytes = rolledBack.artwork != prepared.result.record
            }
            if mayDiscardPreparedBytes {
                try? await artworkStore.rollbackPreparedArtworkChange(prepared)
            }
            throw error
        }
    }

    /// Managed deletion uses a journal that lives beside, rather than inside,
    /// the staged payload. If recursive cleanup is interrupted, the journal is
    /// therefore still available on the next launch. Once the library record
    /// has been removed, recovery only finishes deletion; it never restores a
    /// payload that may already be partially deleted.
    private func removeManagedGame(
        _ record: GameRecord,
        expectedURL: URL,
        fileManager: FileManager
    ) async throws {
        let transactionID = UUID()
        activeGameRemovalTransactions.insert(transactionID)
        defer { activeGameRemovalTransactions.remove(transactionID) }
        let stagingRoot = removalStagingRootURL
        do {
            try validateRemovalStagingTarget(stagingRoot, fileManager: fileManager)
        } catch {
            throw GameLibraryRemovalError.rollbackFailed(error.localizedDescription)
        }
        try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        do {
            try validateRemovalStagingTarget(stagingRoot, fileManager: fileManager)
            try validateManagedImportTarget(expectedURL, fileManager: fileManager)
        } catch {
            throw GameLibraryRemovalError.rollbackFailed(error.localizedDescription)
        }
        let journalURL = removalJournalURL(for: transactionID)
        let payloadURL = removalPayloadURL(for: transactionID)
        do {
            try validateRemovalStagingTarget(journalURL, fileManager: fileManager)
            try validateRemovalStagingTarget(payloadURL, fileManager: fileManager)
        } catch {
            throw GameLibraryRemovalError.rollbackFailed(error.localizedDescription)
        }
        var journal = GameRemovalJournal(
            schemaVersion: GameRemovalJournal.schemaVersion,
            transactionID: transactionID,
            gameID: record.id,
            expectedManagedPath: expectedURL.path,
            payloadWasPresent: Self.removalNodeExists(at: expectedURL, fileManager: fileManager),
            createdAt: Date(),
            state: .prepared,
            failureDescription: nil
        )
        try persistRemovalJournal(journal, to: journalURL)
        try gameRemovalFaultInjector?(.afterJournalPersisted)

        do {
            if journal.payloadWasPresent {
                try validateManagedImportTarget(expectedURL, fileManager: fileManager)
                try validateRemovalStagingTarget(payloadURL, fileManager: fileManager)
                try fileManager.moveItem(at: expectedURL, to: payloadURL)
            }
            journal.state = .payloadStaged
            try persistRemovalJournal(journal, to: journalURL)
        } catch {
            do {
                try restoreRemovalTransaction(
                    journal,
                    journalURL: journalURL,
                    payloadURL: payloadURL,
                    fileManager: fileManager
                )
            } catch let rollbackError {
                throw GameLibraryRemovalError.rollbackFailed(
                    "\(error.localizedDescription) · rollback: \(rollbackError.localizedDescription)"
                )
            }
            throw error
        }
        try gameRemovalFaultInjector?(.afterPayloadStaged)

        do {
            _ = try await libraryStore.remove(recordID: record.id)
        } catch {
            let removalError = error
            let recordsAfterFailure: [GameRecord]
            do {
                recordsAfterFailure = try await libraryStore.load()
            } catch let inspectionError {
                throw GameLibraryRemovalError.rollbackFailed(
                    "no se pudo confirmar el registro tras el fallo: \(inspectionError.localizedDescription)"
                )
            }
            if recordsAfterFailure.contains(where: { $0.id == record.id }) {
                do {
                    try restoreRemovalTransaction(
                        journal,
                        journalURL: journalURL,
                        payloadURL: payloadURL,
                        fileManager: fileManager
                    )
                } catch let rollbackError {
                    throw GameLibraryRemovalError.rollbackFailed(
                        "\(removalError.localizedDescription) · rollback: \(rollbackError.localizedDescription)"
                    )
                }
                throw removalError
            }
            // Atomic library persistence may have committed even if a later
            // filesystem operation reported an error. The absent record is the
            // commit boundary, so the payload must never be restored from here.
        }

        journal.state = .recordRemoved
        do {
            try persistRemovalJournal(journal, to: journalURL)
        } catch {
            throw GameLibraryRemovalError.cleanupPending(error.localizedDescription)
        }
        try gameRemovalFaultInjector?(.afterRecordRemoved)

        do {
            try gameRemovalFaultInjector?(.beforePayloadCleanup)
            try cleanupRemovalTransaction(
                journalURL: journalURL,
                payloadURL: payloadURL,
                fileManager: fileManager
            )
        } catch {
            journal.state = .cleanupPending
            journal.failureDescription = error.localizedDescription
            try? persistRemovalJournal(journal, to: journalURL)
            throw GameLibraryRemovalError.cleanupPending(error.localizedDescription)
        }
    }

    private func recoverPendingGameRemovals() async throws {
        if let gameRemovalRecoveryTask {
            try await gameRemovalRecoveryTask.value
            return
        }
        let task = Task { try await self.performPendingGameRemovalRecovery() }
        gameRemovalRecoveryTask = task
        do {
            try await task.value
            gameRemovalRecoveryTask = nil
        } catch {
            gameRemovalRecoveryTask = nil
            throw error
        }
    }

    private func performPendingGameRemovalRecovery() async throws {
        let fileManager = FileManager.default
        let stagingRoot = removalStagingRootURL
        guard Self.removalNodeExists(at: stagingRoot, fileManager: fileManager) else { return }
        do {
            try validateRemovalStagingTarget(stagingRoot, fileManager: fileManager)
            let rootValues = try stagingRoot.resourceValues(forKeys: [.isDirectoryKey])
            guard rootValues.isDirectory == true else {
                throw GameLibraryRemovalError.rollbackFailed(
                    "RemovalStaging no es una carpeta administrada válida."
                )
            }
        } catch let error as GameLibraryRemovalError {
            throw error
        } catch {
            throw GameLibraryRemovalError.rollbackFailed(error.localizedDescription)
        }

        let journalURLs = try fileManager.contentsOfDirectory(
            at: stagingRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !journalURLs.isEmpty else { return }

        let records = try await libraryStore.load()
        for journalURL in journalURLs {
            guard Self.removalNodeExists(at: journalURL, fileManager: fileManager) else {
                continue
            }
            if let fileTransactionID = UUID(
                uuidString: journalURL.deletingPathExtension().lastPathComponent
            ), activeGameRemovalTransactions.contains(fileTransactionID) {
                continue
            }
            let journal = try loadAndValidateRemovalJournal(
                at: journalURL,
                fileManager: fileManager
            )
            // The coordinator actor is reentrant while it awaits the library
            // store. Never let a concurrent load recover the transaction that
            // `removeManagedGame` is still advancing toward its commit point.
            guard !activeGameRemovalTransactions.contains(journal.transactionID) else {
                continue
            }
            let payloadURL = removalPayloadURL(for: journal.transactionID)
            let recordStillExists = records.contains(where: { $0.id == journal.gameID })

            switch journal.state {
            case .prepared, .payloadStaged:
                if recordStillExists {
                    try restoreRemovalTransaction(
                        journal,
                        journalURL: journalURL,
                        payloadURL: payloadURL,
                        fileManager: fileManager
                    )
                } else {
                    try cleanupRemovalTransaction(
                        journalURL: journalURL,
                        payloadURL: payloadURL,
                        fileManager: fileManager
                    )
                }
            case .recordRemoved, .cleanupPending:
                guard !recordStillExists else {
                    throw GameLibraryRemovalError.rollbackFailed(
                        "el journal \(journal.transactionID.uuidString) marca el registro como eliminado, pero la biblioteca todavía lo contiene; se ha preservado el staging para revisión."
                    )
                }
                try cleanupRemovalTransaction(
                    journalURL: journalURL,
                    payloadURL: payloadURL,
                    fileManager: fileManager
                )
            }
        }
    }

    private var removalStagingRootURL: URL {
        appPaths.rootURL.appendingPathComponent("RemovalStaging", isDirectory: true)
    }

    private func removalJournalURL(for transactionID: UUID) -> URL {
        removalStagingRootURL.appendingPathComponent(
            "\(transactionID.uuidString.lowercased()).json",
            isDirectory: false
        )
    }

    private func removalPayloadURL(for transactionID: UUID) -> URL {
        removalStagingRootURL.appendingPathComponent(
            "\(transactionID.uuidString.lowercased()).payload",
            isDirectory: true
        )
    }

    private func persistRemovalJournal(_ journal: GameRemovalJournal, to journalURL: URL) throws {
        do {
            try validateRemovalStagingTarget(journalURL, fileManager: .default)
        } catch {
            throw GameLibraryRemovalError.rollbackFailed(error.localizedDescription)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(journal).write(to: journalURL, options: .atomic)
    }

    private func loadAndValidateRemovalJournal(
        at journalURL: URL,
        fileManager: FileManager
    ) throws -> GameRemovalJournal {
        do {
            try validateRemovalStagingTarget(journalURL, fileManager: fileManager)
        } catch {
            throw GameLibraryRemovalError.rollbackFailed(error.localizedDescription)
        }
        let values = try journalURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let fileTransactionID = UUID(uuidString: journalURL.deletingPathExtension().lastPathComponent) else {
            throw GameLibraryRemovalError.rollbackFailed(
                "journal de eliminación no válido: \(journalURL.lastPathComponent)"
            )
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let journal: GameRemovalJournal
        do {
            journal = try decoder.decode(GameRemovalJournal.self, from: Data(contentsOf: journalURL))
        } catch {
            throw GameLibraryRemovalError.rollbackFailed(
                "journal dañado \(journalURL.lastPathComponent): \(error.localizedDescription)"
            )
        }
        let expectedURL = try appPaths.importsDirectoryURL
            .appendingPathComponent(journal.gameID.uuidString, isDirectory: true)
            .standardizedFileURL
        guard journal.schemaVersion == GameRemovalJournal.schemaVersion,
              journal.transactionID == fileTransactionID,
              URL(fileURLWithPath: journal.expectedManagedPath).standardizedFileURL.path == expectedURL.path else {
            throw GameLibraryRemovalError.rollbackFailed(
                "el journal \(journalURL.lastPathComponent) no pertenece a una ruta administrada."
            )
        }
        return journal
    }

    private func restoreRemovalTransaction(
        _ journal: GameRemovalJournal,
        journalURL: URL,
        payloadURL: URL,
        fileManager: FileManager
    ) throws {
        let expectedURL = URL(fileURLWithPath: journal.expectedManagedPath).standardizedFileURL
        do {
            try validateManagedImportTarget(expectedURL, fileManager: fileManager)
            try validateRemovalStagingTarget(payloadURL, fileManager: fileManager)
            try validateRemovalStagingTarget(journalURL, fileManager: fileManager)
        } catch {
            throw GameLibraryRemovalError.rollbackFailed(error.localizedDescription)
        }
        let payloadExists = Self.removalNodeExists(at: payloadURL, fileManager: fileManager)
        let expectedExists = Self.removalNodeExists(at: expectedURL, fileManager: fileManager)
        if payloadExists {
            guard !expectedExists else {
                throw GameLibraryRemovalError.rollbackFailed(
                    "existen simultáneamente el destino administrado y su payload en staging."
                )
            }
            try fileManager.moveItem(at: payloadURL, to: expectedURL)
        } else if journal.payloadWasPresent && !expectedExists {
            throw GameLibraryRemovalError.rollbackFailed(
                "faltan tanto el juego administrado como su payload de recuperación."
            )
        }
        if Self.removalNodeExists(at: journalURL, fileManager: fileManager) {
            try validateRemovalStagingTarget(journalURL, fileManager: fileManager)
            try fileManager.removeItem(at: journalURL)
        }
    }

    private func cleanupRemovalTransaction(
        journalURL: URL,
        payloadURL: URL,
        fileManager: FileManager
    ) throws {
        do {
            try validateRemovalStagingTarget(payloadURL, fileManager: fileManager)
            try validateRemovalStagingTarget(journalURL, fileManager: fileManager)
        } catch {
            throw GameLibraryRemovalError.rollbackFailed(error.localizedDescription)
        }
        if Self.removalNodeExists(at: payloadURL, fileManager: fileManager) {
            try validateRemovalStagingTarget(payloadURL, fileManager: fileManager)
            try fileManager.removeItem(at: payloadURL)
        }
        if Self.removalNodeExists(at: journalURL, fileManager: fileManager) {
            try validateRemovalStagingTarget(journalURL, fileManager: fileManager)
            try fileManager.removeItem(at: journalURL)
        }
    }

    private func validateManagedImportTarget(
        _ targetURL: URL,
        fileManager: FileManager
    ) throws {
        let importsRoot = try appPaths.importsDirectoryURL.standardizedFileURL
        try Self.validateManagedHierarchy(
            from: appPaths.rootURL,
            through: importsRoot,
            fileManager: fileManager
        )
        try Self.validateManagedHierarchy(
            from: importsRoot,
            through: targetURL,
            fileManager: fileManager
        )
    }

    private func validateRemovalStagingTarget(
        _ targetURL: URL,
        fileManager: FileManager
    ) throws {
        let stagingRoot = removalStagingRootURL.standardizedFileURL
        try Self.validateManagedHierarchy(
            from: appPaths.rootURL,
            through: stagingRoot,
            fileManager: fileManager
        )
        try Self.validateManagedHierarchy(
            from: stagingRoot,
            through: targetURL,
            fileManager: fileManager
        )
    }

    /// Performs both lexical and physical containment checks, while rejecting
    /// symbolic links in every application-managed component. Calling this
    /// immediately before each move/remove narrows the unavoidable path-based
    /// filesystem TOCTOU window without following an attacker-controlled root.
    private static func validateManagedHierarchy(
        from managedRootURL: URL,
        through targetURL: URL,
        fileManager: FileManager
    ) throws {
        let managedRoot = managedRootURL.standardizedFileURL
        let target = targetURL.standardizedFileURL
        let managedRootPath = managedRoot.path
        let targetPath = target.path
        guard targetPath == managedRootPath || targetPath.hasPrefix(managedRootPath + "/") else {
            throw ManagedRemovalPathValidationError.outsideManagedRoot(
                path: targetPath,
                root: managedRootPath
            )
        }

        var candidates = [managedRoot]
        if targetPath != managedRootPath {
            let relativePath = String(targetPath.dropFirst(managedRootPath.count + 1))
            var cursor = managedRoot
            for component in relativePath.split(separator: "/").map(String.init) {
                cursor.appendPathComponent(component)
                candidates.append(cursor)
            }
        }
        for candidate in candidates where removalNodeExists(at: candidate, fileManager: fileManager) {
            if (try? fileManager.destinationOfSymbolicLink(atPath: candidate.path)) != nil {
                throw ManagedRemovalPathValidationError.symbolicLink(path: candidate.path)
            }
        }

        let physicalRoot = managedRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let physicalTarget = target.resolvingSymlinksInPath().standardizedFileURL.path
        guard physicalTarget == physicalRoot || physicalTarget.hasPrefix(physicalRoot + "/") else {
            throw ManagedRemovalPathValidationError.outsideManagedRoot(
                path: physicalTarget,
                root: physicalRoot
            )
        }
    }

    private static func removalNodeExists(at url: URL, fileManager: FileManager) -> Bool {
        fileManager.fileExists(atPath: url.path) ||
            (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    public func resolveLaunchRequest(for record: GameRecord) async throws -> LaunchRequest {
        try await resolveLaunchContext(for: record).request
    }

    public func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        try await recoverPendingGameRemovals()
        let rootURL = try await resolveRootURL(for: record)
        var effectiveRecord = try refreshRecord(record, rootURL: rootURL)
        effectiveRecord = try reconcileCertificationState(for: effectiveRecord, rootURL: rootURL)
        let saveURL = try await maintainImportedSaveArtifactsIfNeeded(for: effectiveRecord, rootURL: rootURL)
        recordSaveOwner(of: effectiveRecord, rootURL: rootURL)
        // HTMLRuntimeKit persists web saves in the app-owned HTMLSaveStore.
        // Returning `.alongsideGame` here makes backup/restore treat the whole
        // externally linked game folder as if it were a save directory.
        let shouldUseSandboxedSaves = effectiveRecord.runtimeBackend == .nativeMKXP
            || effectiveRecord.runtimeKind != .rgss
        let saveLocation: SaveLocation = effectiveRecord.sourceMode == .external && !shouldUseSandboxedSaves
            ? .alongsideGame(rootURL)
            : .sandbox(saveURL)

        let request = LaunchRequest(
            gameID: effectiveRecord.id,
            gameTitle: effectiveRecord.title,
            engine: effectiveRecord.engine,
            runtimeKind: effectiveRecord.runtimeKind,
            resolvedRootURL: rootURL,
            entrypointURL: entryPointURL(for: effectiveRecord, rootURL: rootURL),
            runtimeProfile: effectiveRecord.runtimeProfile,
            runtimeSelectionMode: effectiveRecord.runtimeSelectionMode,
            runtimeBackend: effectiveRecord.runtimeBackend,
            detectedBundledRubyVersion: effectiveRecord.detectedBundledRubyVersion,
            recommendedRubyVersion: effectiveRecord.recommendedRubyVersion,
            runtimeRecommendationReason: effectiveRecord.runtimeRecommendationReason,
            compatibilityProfile: effectiveRecord.compatibilityProfile,
            rtpURL: importedRTPURL(rootURL: rootURL, runtimeKind: effectiveRecord.runtimeKind),
            saveLocation: saveLocation
        )

        // refreshRecord has already moved a stored nativeXP backend to
        // nativeMKXP (RuntimeBackend.normalized).
        let launchRequest = request

        if effectiveRecord != record, !Self.isTransientNativeXPDebugOverride(record) {
            _ = try await libraryStore.upsert(effectiveRecord)
            if effectiveRecord.runtimeBackend == .nativeMKXP,
               effectiveRecord.certificationState == .certified,
               record.runtimeBackend != .nativeMKXP,
               let certifiedProfile = try? Self.certifiedCompatibilityProfile(rootURL: rootURL) {
                for diagnostic in Self.certifiedRuntimeDiagnostics(for: certifiedProfile, rootURL: rootURL) {
                    try await diagnosticsStore.append(diagnostic, for: effectiveRecord.id)
                }
            }
        }

        return (record: effectiveRecord, request: launchRequest)
    }


    private func maintainImportedSaveArtifactsIfNeeded(for record: GameRecord, rootURL: URL) async throws -> URL {
        let saveURL = try appPaths.savesDirectoryURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
        try AppPaths.ensureDirectoryExists(at: saveURL)
        try await diagnosticsStore.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Auditando saves aislados para \(record.title) en \(saveURL.path(percentEncoded: false)).",
                source: "save_audit_started"
            ),
            for: record.id
        )

        bringKeyBindingsSavedBeside(saveURL)
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: saveURL.path))
        if let layout = Self.saveLayout(of: record) {
            try await bringSavesFromGameFolder(of: record, rootURL: rootURL, layout: layout)
        }
        if record.runtimeKind == .gm8 { return saveURL }

        let shouldNormalizeLegacyLocation = record.sourceMode == .imported || record.runtimeBackend == .nativeMKXP
        if try hasPendingSaveMigration(
            for: record,
            rootURL: rootURL,
            canonicalURL: saveURL,
            shouldNormalizeLegacyLocation: shouldNormalizeLegacyLocation
        ) {
            let transaction = try SaveMigrationTransaction(
                gameID: record.id,
                appPaths: appPaths,
                targets: try saveMigrationTargets(
                    for: record.id,
                    rootURL: rootURL,
                    canonicalURL: saveURL,
                    includeImportedRoot: record.sourceMode == .imported
                )
            )
            var migrationDiagnostics: [RuntimeDiagnostics] = []
            do {
                // What was already there, or this game left beside itself, is its own
                // whatever its texts say.
                let own = try FileManager.default.contentsOfDirectory(atPath: saveURL.path).filter {
                    before.contains($0) || !isBundledImportedSaveArtifact(saveURL.appendingPathComponent($0))
                }
                migrationDiagnostics += try normalizeCanonicalSaveMarkerIfNeeded(for: record.id, canonicalURL: saveURL)
                if shouldNormalizeLegacyLocation {
                    migrationDiagnostics += try normalizeSandboxSaveLocation(for: record.id, canonicalURL: saveURL)
                }
                if record.sourceMode == .imported {
                    migrationDiagnostics += try normalizeBundledImportedSaveArtifacts(
                        for: record.id,
                        rootURL: rootURL,
                        canonicalURL: saveURL
                    )
                }
                migrationDiagnostics += try auditArrivedSavePayloads(for: record, canonicalURL: saveURL, leavingOut: Set(own))
                try transaction.commit()
            } catch {
                do {
                    try transaction.rollback(after: error)
                    try? await diagnosticsStore.append(
                        RuntimeDiagnostics(
                            phase: .preparingLaunch,
                            severity: .error,
                            message: "La migración de saves falló y se restauró íntegramente el estado anterior: \(error.localizedDescription)",
                            source: "save_migration_rolled_back"
                        ),
                        for: record.id
                    )
                } catch let rollbackError {
                    try? await diagnosticsStore.append(
                        RuntimeDiagnostics(
                            phase: .preparingLaunch,
                            severity: .error,
                            message: "Fallaron la migración y su rollback. El staging se conserva para recuperación: \(rollbackError.localizedDescription)",
                            source: "save_migration_rollback_failed"
                        ),
                        for: record.id
                    )
                }
                throw error
            }
            for diagnostic in migrationDiagnostics {
                try await diagnosticsStore.append(diagnostic, for: record.id)
            }
            try await diagnosticsStore.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Migración transaccional de saves confirmada con backup previo para \(record.title).",
                    source: "save_migration_committed"
                ),
                for: record.id
            )
        }
        try await diagnosticsStore.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Save root aislado listo para \(record.title).",
                source: "save_audit_ok"
            ),
            for: record.id
        )
        return saveURL
    }

    /// How the engine sends to the save folder what the game saves in its own; nil if it does not.
    private static func saveLayout(of record: GameRecord) -> GameMakerSaveStore.Layout? {
        if record.runtimeKind == .gm8 { return .gameMaker }
        return record.runtimeKind == .rgss && record.runtimeBackend == .nativeMKXP ? .rpgMaker : nil
    }

    /// The save files that come inside a new copy of the game, or a new version, must not
    /// replace the player's.
    private func acceptBundledSaves(of record: GameRecord, at rootURL: URL) throws {
        guard let layout = Self.saveLayout(of: record) else { return }
        try GameMakerSaveStore.acceptNewCopy(
            rootURL, at: GameSaveRecords(appPaths: appPaths).locations(for: record.id, layout: layout), layout: layout
        )
    }

    /// Until build 37 the engine left the player's key bindings beside the save folder, with
    /// both names run together.
    private func bringKeyBindingsSavedBeside(_ saveURL: URL) {
        let fileManager = FileManager.default
        let parent = saveURL.deletingLastPathComponent()
        for name in (try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? []
        where name.hasPrefix(saveURL.lastPathComponent + "keybindings.mkxp") {
            // It fails, and changes nothing, if the player already has newer ones inside.
            try? fileManager.moveItem(
                at: parent.appendingPathComponent(name),
                to: saveURL.appendingPathComponent(String(name.dropFirst(saveURL.lastPathComponent.count)))
            )
        }
    }

    /// Until build 37 the games that name their saves in their own folder left them there.
    private func bringSavesFromGameFolder(
        of record: GameRecord, rootURL: URL, layout: GameMakerSaveStore.Layout
    ) async throws {
        let report = try GameMakerSaveStore.bringSaves(
            from: rootURL,
            to: GameSaveRecords(appPaths: appPaths).locations(for: record.id, layout: layout),
            importedAt: nil,
            layout: layout
        )
        let moved = report.copied.count + report.replaced.count
        guard moved > 0 else { return }
        try await diagnosticsStore.append(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Se han pasado \(moved) archivos de partida de la carpeta del juego a la de partidas.",
                source: "save_migration_committed"
            ),
            for: record.id
        )
    }

    public func diagnostics(for gameID: UUID) async throws -> [RuntimeDiagnostics] {
        try await diagnosticsStore.load(for: gameID)
    }

    public func diagnosticsTail(for gameID: UUID, limit: Int = 200) async throws -> [RuntimeDiagnostics] {
        try await diagnosticsStore.tailLatestSession(for: gameID, limit: limit)
    }

    public func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary {
        try await diagnosticsStore.summaryLatestSession(for: gameID)
    }

    public func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {
        try await diagnosticsStore.append(diagnostic, for: gameID)
    }

    public func certificationReport(for gameID: UUID) async throws -> GameCertificationReport? {
        try loadCertificationReport(for: gameID)
    }

    public func currentCertificationFingerprint(for record: GameRecord) async throws -> GameCertificationFingerprint {
        let rootURL = try await resolveRootURL(for: record)
        return try certificationFingerprintProvider(record, rootURL)
    }

    /// Exports the exact canonical profile and current artifact fingerprint
    /// needed to assemble external smoke/manual evidence later.
    @discardableResult
    public func exportCertificationCampaignSeed(
        for gameID: UUID,
        to directoryURL: URL,
        campaignID: UUID,
        createdAt: Date
    ) async throws -> URL {
        let records = try await libraryStore.load()
        guard let record = records.first(where: { $0.id == gameID }) else {
            throw GameCertificationAssemblyError.invalidManifest("gameID no encontrado en la biblioteca")
        }
        let rootURL = try await resolveRootURL(for: record)
        guard let resourceRoot = Bundle.main.resourceURL else {
            throw GameCertificationAssemblyError.missingArtifact("Resources/MKXP")
        }
        let helperRoot = GameCertificationArtifactHasher.helperVariantRoot(
            rubyVersion: record.runtimeProfile.rubyVersion,
            resourceRootURL: resourceRoot
        )
        let appBundleURL = Bundle.main.bundleURL
        let appIdentity = try GameCertificationArtifactHasher.appIdentity(bundleURL: appBundleURL)

        try AppPaths.ensureDirectoryExists(at: directoryURL)
        let profileURL = directoryURL.appendingPathComponent("profile-payload.json", isDirectory: false)
        try GameCertificationArtifactHasher.profilePayload(record: record).write(to: profileURL, options: .atomic)
        let fingerprint = GameCertificationFingerprint(
            game: try GameCertificationArtifactHasher.game(rootURL: rootURL, engine: record.engine),
            profile: try GameCertificationArtifactHasher.profile(payloadURL: profileURL),
            helper: try GameCertificationArtifactHasher.helper(variantRootURL: helperRoot),
            app: try GameCertificationArtifactHasher.app(bundleURL: appBundleURL)
        )
        let seed = GameCertificationCampaignSeed(
            campaignID: campaignID,
            createdAt: createdAt,
            appVersion: appIdentity.version,
            appBuild: appIdentity.build,
            gameID: record.id,
            gameTitle: record.title,
            expectedFingerprint: fingerprint,
            artifacts: CertificationArtifactPaths(
                gameRootPath: rootURL.path(percentEncoded: false),
                profilePayloadPath: profileURL.path(percentEncoded: false),
                helperVariantPath: helperRoot.path(percentEncoded: false),
                appBundlePath: appBundleURL.path(percentEncoded: false)
            )
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let seedURL = directoryURL.appendingPathComponent("certification-seed.json", isDirectory: false)
        try encoder.encode(seed).write(to: seedURL, options: .atomic)
        return seedURL
    }

    /// Product entry point for evidence produced outside the launcher. The
    /// assembler must finish successfully before anything is persisted, and
    /// the selected game ID prevents importing valid evidence into a different
    /// library row by mistake. `submitCertificationReport` then performs the
    /// second, current-state fingerprint check before authorizing certification.
    @discardableResult
    public func importCertificationManifest(
        at manifestURL: URL,
        for selectedGameID: UUID
    ) async throws -> GameRecord {
        let report = try GameCertificationReportAssembler().assemble(manifestURL: manifestURL)
        guard report.gameID == selectedGameID else {
            throw GameCertificationAssemblyError.invalidManifest(
                "el gameID no coincide con el juego seleccionado"
            )
        }
        return try await submitCertificationReport(report)
    }

    /// Persists certification evidence and derives the record state from that
    /// evidence. Directly setting `GameRecord.certificationState` is never
    /// sufficient to certify a game.
    @discardableResult
    public func submitCertificationReport(_ report: GameCertificationReport) async throws -> GameRecord {
        let records = try await libraryStore.load()
        guard var record = records.first(where: { $0.id == report.gameID }) else {
            throw NSError(
                domain: "GameLibraryCoordinator",
                code: 30,
                userInfo: [NSLocalizedDescriptionKey: "La certificación no corresponde a ningún juego de la biblioteca."]
            )
        }

        let rootURL = try await resolveRootURL(for: record)
        let currentFingerprint = try certificationFingerprintProvider(record, rootURL)
        var persistedReport = report
        if report.gameTitle != record.title {
            persistedReport.gameTitle = record.title
        }
        if report.result == .passed && !report.authorizesCertification(currentFingerprint: currentFingerprint) {
            persistedReport = report.invalidated(
                reason: report.fingerprint == currentFingerprint
                    ? "La evidencia o las métricas no cumplen todos los umbrales de certificación."
                    : "El fingerprint del juego, perfil, helper o build no coincide con el estado actual."
            )
            persistedReport.gameTitle = record.title
        }
        try saveCertificationReport(persistedReport)

        record.certificationState = persistedReport.authorizesCertification(currentFingerprint: currentFingerprint)
            ? .certified
            : .candidate
        _ = try await libraryStore.upsert(record)
        return record
    }

    public func removeCertificationReport(for gameID: UUID) async throws {
        let url = try appPaths.certificationFileURL(for: gameID)
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: url)
        }
        let records = try await libraryStore.load()
        if var record = records.first(where: { $0.id == gameID }) {
            record.certificationState = .candidate
            _ = try await libraryStore.upsert(record)
        }
    }

    private func reconcileCertificationState(for record: GameRecord, rootURL: URL) throws -> GameRecord {
        var updated = record
        guard var report = try loadCertificationReport(for: record.id) else {
            if updated.certificationState == .certified {
                updated.certificationState = updated.runtimeRecommendationReason?.contains("candidato") == true
                    ? .candidate
                    : .uncertified
            }
            return updated
        }

        guard report.result == .passed else {
            updated.certificationState = .candidate
            return updated
        }

        let currentFingerprint = try certificationFingerprintProvider(updated, rootURL)
        if report.fingerprint != currentFingerprint {
            report = report.invalidated(
                reason: "Certificación invalidada automáticamente: ha cambiado el juego, perfil, helper o build."
            )
            try saveCertificationReport(report)
        }
        updated.certificationState = report.authorizesCertification(currentFingerprint: currentFingerprint)
            ? .certified
            : .candidate
        return updated
    }

    private func loadCertificationReport(for gameID: UUID) throws -> GameCertificationReport? {
        let url = try appPaths.certificationFileURL(for: gameID)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(GameCertificationReport.self, from: Data(contentsOf: url))
    }

    private func saveCertificationReport(_ report: GameCertificationReport) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = try appPaths.certificationFileURL(for: report.gameID)
        try encoder.encode(report).write(to: url, options: .atomic)
    }

    private func resolveRootURL(for record: GameRecord) async throws -> URL {
        if let importedURL = record.importedURL {
            return importedURL
        }

        // A bookmark another build or tool created cannot always be resolved;
        // outside the sandbox the saved path still opens the folder.
        if let resolvedBookmark = try? await bookmarkStore.resolveURL(for: record.id) {
            return resolvedBookmark
        }

        if let sourceURL = record.sourceURL {
            return sourceURL
        }

        throw NSError(
            domain: "GameLibraryCoordinator",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "No se ha podido resolver la carpeta del juego."]
        )
    }

    private func saveMigrationTargets(
        for gameID: UUID,
        rootURL: URL,
        canonicalURL: URL,
        includeImportedRoot: Bool
    ) throws -> [URL] {
        let expectedCanonicalURL = try appPaths.savesDirectoryURL
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
            .standardizedFileURL
        guard canonicalURL.standardizedFileURL == expectedCanonicalURL else {
            throw NSError(
                domain: "GameLibraryCoordinator.SaveMigration",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "El save root no pertenece al gameID de la migración."]
            )
        }

        var targets = [
            canonicalURL,
            appPaths.rootURL.appendingPathComponent(gameID.uuidString, isDirectory: true),
            appPaths.rootURL
                .appendingPathComponent("LegacySaves", isDirectory: true)
                .appendingPathComponent(gameID.uuidString, isDirectory: true),
            try appPaths.savesDirectoryURL
                .appendingPathComponent("_Quarantine", isDirectory: true)
                .appendingPathComponent(gameID.uuidString, isDirectory: true)
        ]
        guard includeImportedRoot, FileManager.default.fileExists(atPath: filesystemPath(for: rootURL)) else {
            return targets
        }

        let rootItems = try FileManager.default.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        targets += rootItems.filter(isBundledImportedSaveArtifact)
        let rootMarkerURL = rootURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        if !targets.contains(where: { $0.standardizedFileURL == rootMarkerURL.standardizedFileURL }) {
            targets.append(rootMarkerURL)
        }
        return targets
    }

    private func hasPendingSaveMigration(
        for record: GameRecord,
        rootURL: URL,
        canonicalURL: URL,
        shouldNormalizeLegacyLocation: Bool
    ) throws -> Bool {
        let fm = FileManager.default
        let canonicalItems = try fm.contentsOfDirectory(
            at: canonicalURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )

        let canonicalHasPayload = canonicalItems.contains {
            isBundledImportedSavePayloadArtifact($0) && !isSymbolicLink($0)
        }
        let canonicalMarkerURL = canonicalURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        let canonicalMarkerExists = nodeExists(at: canonicalMarkerURL)
        if !canonicalHasPayload && canonicalMarkerExists {
            return true
        }

        if shouldNormalizeLegacyLocation {
            let legacyURL = appPaths.rootURL.appendingPathComponent(record.id.uuidString, isDirectory: true)
            if let destination = try? fm.destinationOfSymbolicLink(atPath: filesystemPath(for: legacyURL)) {
                let resolved = URL(
                    fileURLWithPath: destination,
                    relativeTo: legacyURL.deletingLastPathComponent()
                ).standardizedFileURL
                if resolved != canonicalURL.standardizedFileURL {
                    return true
                }
            } else {
                return true
            }
        }

        guard record.sourceMode == .imported,
              fm.fileExists(atPath: filesystemPath(for: rootURL)) else {
            return false
        }
        let rootItems = try fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        if rootItems.contains(where: { isBundledImportedSaveArtifact($0) && !isSymbolicLink($0) }) {
            return true
        }

        let rootMarkerURL = rootURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        let rootMarkerExists = nodeExists(at: rootMarkerURL)
        guard canonicalHasPayload && canonicalMarkerExists else {
            return rootMarkerExists
        }
        if let destination = try? fm.destinationOfSymbolicLink(atPath: filesystemPath(for: rootMarkerURL)) {
            let resolved = URL(
                fileURLWithPath: destination,
                relativeTo: rootMarkerURL.deletingLastPathComponent()
            ).standardizedFileURL
            return resolved != canonicalMarkerURL.standardizedFileURL
        }
        // Existing regular markers are intentionally preserved by the legacy
        // compatibility contract; only an absent marker needs an alias.
        return !rootMarkerExists
    }

    private func nodeExists(at url: URL) -> Bool {
        let path = filesystemPath(for: url)
        return FileManager.default.fileExists(atPath: path) ||
            (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
    }

    private func normalizeSandboxSaveLocation(for gameID: UUID, canonicalURL: URL) throws -> [RuntimeDiagnostics] {
        let fm = FileManager.default
        let appSupportURL = appPaths.rootURL
        let legacyURL = appSupportURL.appendingPathComponent(gameID.uuidString, isDirectory: true)
        let archiveRootURL = appSupportURL.appendingPathComponent("LegacySaves", isDirectory: true)

        guard legacyURL.standardizedFileURL != canonicalURL.standardizedFileURL else {
            return []
        }

        let legacyPath = filesystemPath(for: legacyURL)
        guard fm.fileExists(atPath: legacyPath) else {
            try createSaveSymlinkIfNeeded(from: legacyURL, to: canonicalURL)
            return []
        }

        if let destination = try? fm.destinationOfSymbolicLink(atPath: legacyPath) {
            let resolved = URL(fileURLWithPath: destination, relativeTo: legacyURL.deletingLastPathComponent()).standardizedFileURL
            if resolved == canonicalURL.standardizedFileURL {
                return []
            }
            try removeItemIfPresent(at: legacyURL)
            try createSaveSymlinkIfNeeded(from: legacyURL, to: canonicalURL)
            return []
        }

        let canonicalIsEmpty = try isDirectoryEffectivelyEmpty(at: canonicalURL)
        let legacyItems = try fm.contentsOfDirectory(
            at: legacyURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        var archivedArtifacts: [String] = []
        let archiveURL = archiveRootURL.appendingPathComponent(gameID.uuidString, isDirectory: true)
        if !legacyItems.isEmpty {
            try AppPaths.ensureDirectoryExists(at: archiveURL)
        }

        for itemURL in legacyItems {
            if canonicalIsEmpty && isLegacySaveArtifact(itemURL) {
                let destinationURL = uniqueDestination(for: itemURL, in: archiveURL)
                try fm.moveItem(at: itemURL, to: destinationURL)
                try saveMigrationCheckpoint(.afterMove)
                archivedArtifacts.append(itemURL.lastPathComponent)
            } else {
                let destinationURL = uniqueDestination(for: itemURL, in: canonicalURL)
                try fm.moveItem(at: itemURL, to: destinationURL)
                try saveMigrationCheckpoint(.afterMove)
            }
        }

        try removeItemIfPresent(at: legacyURL)
        try createSaveSymlinkIfNeeded(from: legacyURL, to: canonicalURL)

        if !archivedArtifacts.isEmpty {
            return [
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .warning,
                    message: "Se han puesto en cuarentena saves heredados fuera del sandbox actual: \(archivedArtifacts.joined(separator: ", ")).",
                    source: "legacy_save_quarantined"
                )
            ]
        }
        return []
    }

    private func normalizeBundledImportedSaveArtifacts(for gameID: UUID, rootURL: URL, canonicalURL: URL) throws -> [RuntimeDiagnostics] {
        let fm = FileManager.default
        let rootPath = filesystemPath(for: rootURL)
        guard fm.fileExists(atPath: rootPath) else {
            return []
        }

        let rootItems = try fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        let bundledArtifacts = rootItems.filter { artifactURL in
            isBundledImportedSaveArtifact(artifactURL) && !isSymbolicLink(artifactURL)
        }

        if bundledArtifacts.isEmpty {
            let canonicalHasPayload = try hasSavePayloadArtifacts(at: canonicalURL)
            let rootMarkerState = try syncImportedSaveMarker(rootURL: rootURL, canonicalURL: canonicalURL, shouldExist: canonicalHasPayload)
            var diagnostics: [RuntimeDiagnostics] = []
            if rootMarkerState.created {
                diagnostics.append(
                    RuntimeDiagnostics(
                        phase: .preparingLaunch,
                        severity: .info,
                        message: "Se ha normalizado LastSave.dat en la carpeta importada para que apunte al sandbox actual.",
                        source: "save_root_normalized"
                    )
                )
            }
            if rootMarkerState.removed {
                diagnostics.append(
                    RuntimeDiagnostics(
                        phase: .preparingLaunch,
                        severity: .info,
                        message: "Se ha retirado LastSave.dat de la carpeta importada porque no existe ninguna partida real en el sandbox actual.",
                        source: "save_root_marker_removed"
                    )
                )
            }
            return diagnostics
        }

        let payloadArtifacts = bundledArtifacts.filter { isBundledImportedSavePayloadArtifact($0) }
        let appSupportURL = appPaths.rootURL
        let bundledArchiveURL = appSupportURL
            .appendingPathComponent("LegacySaves", isDirectory: true)
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
            .appendingPathComponent("BundledImportedSaves", isDirectory: true)

        if payloadArtifacts.isEmpty {
            try AppPaths.ensureDirectoryExists(at: bundledArchiveURL)
            var quarantined: [String] = []
            for artifactURL in bundledArtifacts {
                let destinationURL = uniqueDestination(for: artifactURL, in: bundledArchiveURL)
                try fm.moveItem(at: artifactURL, to: destinationURL)
                try saveMigrationCheckpoint(.afterMove)
                quarantined.append(artifactURL.lastPathComponent)
            }
            let rootMarkerStateAfterArchive = try syncImportedSaveMarker(rootURL: rootURL, canonicalURL: canonicalURL, shouldExist: false)
            var diagnostics: [RuntimeDiagnostics] = []
            if !quarantined.isEmpty {
                diagnostics.append(
                    RuntimeDiagnostics(
                        phase: .preparingLaunch,
                        severity: .warning,
                        message: "Se han puesto en cuarentena marcadores de save incluidos en la carpeta importada: \(quarantined.joined(separator: ", ")).",
                        source: "bundled_save_marker_archived"
                    )
                )
            }
            if rootMarkerStateAfterArchive.removed || quarantined.contains(where: { $0.caseInsensitiveCompare("LastSave.dat") == .orderedSame }) {
                diagnostics.append(
                    RuntimeDiagnostics(
                        phase: .preparingLaunch,
                        severity: .info,
                        message: "Se ha retirado LastSave.dat de la carpeta importada porque no existe ninguna partida real en el sandbox actual.",
                        source: "save_root_marker_removed"
                    )
                )
            }
            return diagnostics
        }

        var relocated: [String] = []
        for artifactURL in bundledArtifacts {
            let destinationURL = canonicalURL.appendingPathComponent(artifactURL.lastPathComponent, isDirectory: false)
            if !nodeExists(at: destinationURL) {
                try fm.moveItem(at: artifactURL, to: destinationURL)
            } else if fm.contentsEqual(atPath: filesystemPath(for: artifactURL), andPath: filesystemPath(for: destinationURL)) {
                try fm.removeItem(at: artifactURL)
            } else {
                // The save folder already has the one that counts: this one is only put away.
                try AppPaths.ensureDirectoryExists(at: bundledArchiveURL)
                try fm.moveItem(at: artifactURL, to: uniqueDestination(for: artifactURL, in: bundledArchiveURL))
            }
            try saveMigrationCheckpoint(.afterMove)
            try createArtifactSymlinkIfNeeded(from: artifactURL, to: destinationURL)
            relocated.append(artifactURL.lastPathComponent)
        }

        var diagnostics: [RuntimeDiagnostics] = []
        if !relocated.isEmpty {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Se han reubicado saves incluidos en la carpeta importada al sandbox actual: \(relocated.joined(separator: ", ")).",
                    source: "bundled_save_payload_relocated"
                )
            )
        }
        let rootMarkerStateAfterRelocation = try syncImportedSaveMarker(rootURL: rootURL, canonicalURL: canonicalURL, shouldExist: true)
        if rootMarkerStateAfterRelocation.created || relocated.contains(where: { $0.caseInsensitiveCompare("LastSave.dat") == .orderedSame }) {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Se ha normalizado LastSave.dat en la carpeta importada para que apunte al sandbox actual.",
                    source: "save_root_normalized"
                )
            )
        }
        return diagnostics
    }

    private func normalizeCanonicalSaveMarkerIfNeeded(for gameID: UUID, canonicalURL: URL) throws -> [RuntimeDiagnostics] {
        let fm = FileManager.default
        let canonicalPath = filesystemPath(for: canonicalURL)
        guard fm.fileExists(atPath: canonicalPath) else {
            return []
        }

        let saveItems = try fm.contentsOfDirectory(
            at: canonicalURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        let payloadArtifacts = saveItems.filter { isBundledImportedSavePayloadArtifact($0) && !isSymbolicLink($0) }
        guard payloadArtifacts.isEmpty else {
            return []
        }

        let markerURL = canonicalURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        let markerPath = filesystemPath(for: markerURL)
        guard fm.fileExists(atPath: markerPath) || isSymbolicLink(markerURL) else {
            return []
        }

        let archiveURL = appPaths.rootURL
            .appendingPathComponent("LegacySaves", isDirectory: true)
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
            .appendingPathComponent("CanonicalSaveMarkers", isDirectory: true)
        try AppPaths.ensureDirectoryExists(at: archiveURL)

        let destinationURL = uniqueDestination(for: markerURL, in: archiveURL)
        try fm.moveItem(at: markerURL, to: destinationURL)
        try saveMigrationCheckpoint(.afterMove)
        return [
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .warning,
                message: "Se ha archivado LastSave.dat porque no existía ninguna partida real en el sandbox actual.",
                source: "sandbox_save_marker_archived"
            )
        ]
    }

    private func hasSavePayloadArtifacts(at directoryURL: URL) throws -> Bool {
        let fm = FileManager.default
        let directoryPath = filesystemPath(for: directoryURL)
        guard fm.fileExists(atPath: directoryPath) else {
            return false
        }

        let saveItems = try fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        return saveItems.contains { isBundledImportedSavePayloadArtifact($0) && !isSymbolicLink($0) }
    }

    /// Saves that came with the game's folder and name another game go to quarantine.
    private func auditArrivedSavePayloads(
        for record: GameRecord, canonicalURL: URL, leavingOut own: Set<String>
    ) throws -> [RuntimeDiagnostics] {
        let fm = FileManager.default
        let canonicalPath = filesystemPath(for: canonicalURL)
        guard fm.fileExists(atPath: canonicalPath) else {
            return []
        }

        let saveItems = try fm.contentsOfDirectory(
            at: canonicalURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        let saveArtifacts = saveItems.filter { isSaveAuditArtifact($0) && !own.contains($0.lastPathComponent) }
        guard !saveArtifacts.isEmpty else {
            return []
        }

        var blockedReason: String?
        for artifactURL in saveArtifacts where !isSymbolicLink(artifactURL) {
            if let reason = crossGameSaveReason(for: artifactURL, record: record) {
                blockedReason = reason
                break
            }
        }

        guard let blockedReason else {
            return []
        }

        let quarantineURL = try appPaths.savesDirectoryURL
            .appendingPathComponent("_Quarantine", isDirectory: true)
            .appendingPathComponent(record.id.uuidString, isDirectory: true)
            .appendingPathComponent(Self.quarantineTimestamp(), isDirectory: true)
        try AppPaths.ensureDirectoryExists(at: quarantineURL)

        var quarantined: [String] = []
        for artifactURL in saveArtifacts {
            let destinationURL = uniqueDestination(for: artifactURL, in: quarantineURL)
            try fm.moveItem(at: artifactURL, to: destinationURL)
            try saveMigrationCheckpoint(.afterMove)
            quarantined.append(artifactURL.lastPathComponent)
        }

        return [
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .error,
                message: "Se ha bloqueado un save incompatible para \(record.title) (\(blockedReason)). Cuarentena: \(quarantined.joined(separator: ", ")).",
                source: "save_cross_game_blocked"
            )
        ]
    }

    private func isSaveAuditArtifact(_ url: URL) -> Bool {
        isBundledImportedSaveArtifact(url) || isLegacySaveArtifact(url)
    }

    private func crossGameSaveReason(for url: URL, record: GameRecord) -> String? {
        guard let snippet = readSaveSnippet(at: url), !snippet.isEmpty else {
            return nil
        }
        let normalizedSnippet = Self.normalizedSaveAuditText(snippet)
        let currentTitle = Self.normalizedSaveAuditText(record.title)
        let otherGameNames = [
            "Pokemon Z",
            "Pokemon Anil",
            "Pokemon Iberia",
            "Pokemon Opalo",
            "Pokemon Titan"
        ]
        for gameName in otherGameNames {
            let normalizedName = Self.normalizedSaveAuditText(gameName)
            guard normalizedName != currentTitle,
                  !currentTitle.contains(normalizedName),
                  !normalizedName.contains(currentTitle) else {
                continue
            }
            if Self.mentions(normalizedName, in: normalizedSnippet) {
                return "contiene marcador de \(gameName)"
            }
        }
        return nil
    }

    /// The whole name: "Pokemon Zorua" is not "Pokemon Z".
    private static func mentions(_ name: String, in text: String) -> Bool {
        var rest = text[...]
        while let found = rest.range(of: name) {
            rest = rest[found.upperBound...]
            guard let next = rest.first, next.isLetter || next.isNumber else { return true }
        }
        return false
    }

    private func readSaveSnippet(at url: URL, limit: Int = 1_048_576) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: limit)
        return String(decoding: data, as: UTF8.self)
    }

    private static func normalizedSaveAuditText(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    private static func quarantineTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private func saveMigrationCheckpoint(_ point: SaveMigrationFaultPoint) throws {
        try saveMigrationFaultInjector?(point)
    }

    private func createSaveSymlinkIfNeeded(from legacyURL: URL, to canonicalURL: URL) throws {
        let fm = FileManager.default
        let legacyPath = filesystemPath(for: legacyURL)
        if fm.fileExists(atPath: legacyPath) {
            return
        }
        try fm.createSymbolicLink(
            atPath: legacyPath,
            withDestinationPath: filesystemPath(for: canonicalURL)
        )
        try saveMigrationCheckpoint(.afterAlias)
    }

    private func createArtifactSymlinkIfNeeded(from sourceURL: URL, to destinationURL: URL) throws {
        let fm = FileManager.default
        let sourcePath = filesystemPath(for: sourceURL)
        if fm.fileExists(atPath: sourcePath) || (try? fm.destinationOfSymbolicLink(atPath: sourcePath)) != nil {
            return
        }
        try fm.createSymbolicLink(
            atPath: sourcePath,
            withDestinationPath: filesystemPath(for: destinationURL)
        )
        try saveMigrationCheckpoint(.afterAlias)
    }

    private func syncImportedSaveMarker(rootURL: URL, canonicalURL: URL, shouldExist: Bool) throws -> (created: Bool, removed: Bool) {
        let fm = FileManager.default
        let rootMarkerURL = rootURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        let canonicalMarkerURL = canonicalURL.appendingPathComponent("LastSave.dat", isDirectory: false)
        let rootMarkerPath = filesystemPath(for: rootMarkerURL)
        let canonicalMarkerPath = filesystemPath(for: canonicalMarkerURL)

        if !shouldExist {
            if fm.fileExists(atPath: rootMarkerPath) || (try? fm.destinationOfSymbolicLink(atPath: rootMarkerPath)) != nil {
                try fm.removeItem(at: rootMarkerURL)
                return (created: false, removed: true)
            }
            return (created: false, removed: false)
        }

        guard fm.fileExists(atPath: canonicalMarkerPath) || (try? fm.destinationOfSymbolicLink(atPath: canonicalMarkerPath)) != nil else {
            if fm.fileExists(atPath: rootMarkerPath) || (try? fm.destinationOfSymbolicLink(atPath: rootMarkerPath)) != nil {
                try fm.removeItem(at: rootMarkerURL)
                return (created: false, removed: true)
            }
            return (created: false, removed: false)
        }

        if let destination = try? fm.destinationOfSymbolicLink(atPath: rootMarkerPath) {
            let resolved = URL(fileURLWithPath: destination, relativeTo: rootMarkerURL.deletingLastPathComponent()).standardizedFileURL
            if resolved == canonicalMarkerURL.standardizedFileURL {
                return (created: false, removed: false)
            }
            try fm.removeItem(at: rootMarkerURL)
        } else if fm.fileExists(atPath: rootMarkerPath) {
            return (created: false, removed: false)
        }
        try createArtifactSymlinkIfNeeded(from: rootMarkerURL, to: canonicalMarkerURL)
        return (created: true, removed: false)
    }

    private func removeItemIfPresent(at url: URL) throws {
        let fm = FileManager.default
        let path = filesystemPath(for: url)
        if fm.fileExists(atPath: path) || (try? fm.destinationOfSymbolicLink(atPath: path)) != nil {
            try fm.removeItem(at: url)
        }
    }

    private func filesystemPath(for url: URL) -> String {
        let rawPath = url.path(percentEncoded: false)
        guard rawPath.count > 1, rawPath.hasSuffix("/") else {
            return rawPath
        }
        return String(rawPath.dropLast())
    }

    private func isDirectoryEffectivelyEmpty(at url: URL) throws -> Bool {
        let contents = try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        return contents.isEmpty
    }

    private func isLegacySaveArtifact(_ url: URL) -> Bool {
        let filename = url.lastPathComponent.lowercased()
        let pathExtension = url.pathExtension.lowercased()
        if pathExtension == "rxdata" || pathExtension == "sav" {
            return true
        }
        if pathExtension == "bak" {
            return true
        }
        return filename.contains("save") || filename.contains("partida")
    }

    private func isSymbolicLink(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
        return values?.isSymbolicLink == true
    }

    private func isBundledImportedSaveArtifact(_ url: URL) -> Bool {
        let filename = url.lastPathComponent.lowercased()
        if filename == "lastsave.dat" {
            return true
        }
        return isBundledImportedSavePayloadArtifact(url)
    }

    private func isBundledImportedSavePayloadArtifact(_ url: URL) -> Bool {
        let filename = url.lastPathComponent.lowercased()
        if filename == "game.rxdata" || filename == "game_autosave.rxdata" {
            return true
        }
        if filename.hasPrefix("game_") && (filename.hasSuffix(".rxdata") || filename.hasSuffix("_autosave.rxdata")) {
            return true
        }
        if filename == "game.rxdata.bak" || filename == "game_autosave.rxdata.bak" {
            return true
        }
        if filename.hasPrefix("game_") && (filename.hasSuffix(".rxdata.bak") || filename.hasSuffix("_autosave.rxdata.bak")) {
            return true
        }
        return false
    }

    private func uniqueDestination(for sourceURL: URL, in directory: URL) -> URL {
        let fm = FileManager.default
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let pathExtension = sourceURL.pathExtension

        func makeURL(_ suffix: String?) -> URL {
            let filename: String
            if let suffix {
                filename = pathExtension.isEmpty ? "\(baseName)\(suffix)" : "\(baseName)\(suffix).\(pathExtension)"
            } else {
                filename = sourceURL.lastPathComponent
            }
            return directory.appendingPathComponent(filename, isDirectory: false)
        }

        var destinationURL = makeURL(nil)
        var attempt = 1
        while fm.fileExists(atPath: destinationURL.path(percentEncoded: false)) {
            destinationURL = makeURL(".legacy-\(attempt)")
            attempt += 1
        }
        return destinationURL
    }

    private func entryPointURL(for record: GameRecord, rootURL: URL) -> URL? {
        switch record.engine {
        case .rmmv, .rmmz:
            return rootURL.appendingPathComponent("index.html")
        case .rgssXP, .rgssVX, .rgssVXAce:
            return nil
        case .gameMaker8:
            return GameMakerExecutable.playableExecutable(in: rootURL)
        }
    }

    private func rollbackPublishedImport(
        _ publication: ImportedGamePublication,
        gameID: UUID,
        failure: Error
    ) throws {
        let expected = try appPaths.importsDirectoryURL
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
            .standardizedFileURL
        guard publication.rootURL.standardizedFileURL == expected else { return }
        try validateManagedImportTarget(expected, fileManager: .default)
        if FileManager.default.fileExists(atPath: expected.path) {
            try validateManagedImportTarget(expected, fileManager: .default)
            try FileManager.default.removeItem(at: expected)
        }
        let manifest = try appPaths.importManifestsDirectoryURL
            .appendingPathComponent("\(gameID.uuidString).json")
        try? FileManager.default.removeItem(at: manifest)
        let failureURL = try appPaths.importsDirectoryURL
            .appendingPathComponent(".staging", isDirectory: true)
            .appendingPathComponent(publication.manifest.transactionID.uuidString, isDirectory: true)
        try validateManagedImportTarget(failureURL, fileManager: .default)
        try FileManager.default.createDirectory(at: failureURL, withIntermediateDirectories: true)
        let payload = [
            "transactionID": publication.manifest.transactionID.uuidString,
            "gameID": gameID.uuidString,
            "error": failure.localizedDescription,
            "stage": "library-persistence"
        ]
        try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            .write(to: failureURL.appendingPathComponent("failure.json"), options: .atomic)
    }

    /// Removes only the just-published UUID and manifest. Duplicate admission
    /// is an expected rejection, so it deliberately leaves no failure marker.
    private func discardPublishedImport(
        _ publication: ImportedGamePublication,
        gameID: UUID
    ) throws {
        let expected = try appPaths.importsDirectoryURL
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
            .standardizedFileURL
        guard publication.rootURL.standardizedFileURL == expected else { return }
        try validateManagedImportTarget(expected, fileManager: .default)
        if FileManager.default.fileExists(atPath: expected.path) {
            try validateManagedImportTarget(expected, fileManager: .default)
            try FileManager.default.removeItem(at: expected)
        }
        let manifestURL = try appPaths.importManifestsDirectoryURL
            .appendingPathComponent("\(gameID.uuidString).json", isDirectory: false)
        if FileManager.default.fileExists(atPath: manifestURL.path) {
            try FileManager.default.removeItem(at: manifestURL)
        }
    }

    private func existingDuplicate(
        for publication: ImportedGamePublication,
        identity: GameContentIdentity,
        among records: [GameRecord]
    ) -> GameRecord? {
        let signature = try? GameContentIdentity.inventorySignature(rootURL: publication.rootURL)
        for record in records where record.engine == publication.detected.engine {
            if record.sourceMode == .imported,
               let manifest = try? stagedGameImporter.loadManifest(gameID: record.id) {
                if manifest.contentFingerprint == publication.manifest.contentFingerprint {
                    return record
                }
                // Import manifests intentionally describe the byte-for-byte
                // publication, including bundled saves and OS metadata. Those
                // mutable files must not turn the same immutable game build
                // into a second library entry, so a mismatch falls through to
                // the canonical v2 identity comparison below.
            }

            guard let rootURL = record.importedURL ?? record.sourceURL,
                  identity.matchesContent(ofGameAt: rootURL, signature: signature) else {
                continue
            }
            return record
        }
        return nil
    }

    private static func locationsMatch(_ existingURL: URL?, _ candidateURL: URL) -> Bool {
        guard let existingURL else { return false }
        return existingURL.standardizedFileURL.resolvingSymlinksInPath().path ==
            candidateURL.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private func refreshRecords(_ records: [GameRecord]) async throws -> [GameRecord] {
        var refreshed = records
        for index in refreshed.indices {
            guard let rootURL = try? await resolveRootURL(for: refreshed[index]) else {
                continue
            }
            refreshed[index] = try refreshRecord(refreshed[index], rootURL: rootURL)
            refreshed[index] = try reconcileCertificationState(for: refreshed[index], rootURL: rootURL)
            refreshed[index] = await refreshingArtwork(for: refreshed[index], rootURL: rootURL)
            // Saves that cannot be moved now (no space) must not hide the whole library: the
            // game says so when it is opened or removed.
            _ = try? await maintainImportedSaveArtifactsIfNeeded(for: refreshed[index], rootURL: rootURL)
            recordSaveOwner(of: refreshed[index], rootURL: rootURL)
        }
        return refreshed
    }

    private func refreshingArtwork(
        for record: GameRecord,
        rootURL: URL,
        force: Bool = false
    ) async -> GameRecord {
        let artworkStore = artworkStore
        let artworkPrecommitDelay = artworkPrecommitDelay
        return await artworkMutationGate.perform(gameID: record.id) {
            var updated = record
            let didAccess = rootURL.startAccessingSecurityScopedResource()
            defer { if didAccess { rootURL.stopAccessingSecurityScopedResource() } }
            do {
                if let authoritativeRecord = record.artwork {
                    do {
                        let authoritative = try await artworkStore.reconcileAuthoritativeArtwork(
                            gameID: record.id,
                            record: authoritativeRecord
                        )
                        updated.artwork = authoritative.record
                        updated.iconURL = authoritative.coverURL
                    } catch {
                        // Missing/corrupt automatic bytes can be regenerated
                        // transactionally below. Manual is user-owned: retain
                        // its durable record and never auto-replace it.
                        if authoritativeRecord.selection == .manual {
                            return updated
                        }
                    }
                    if authoritativeRecord.selection == .manual {
                        return updated
                    }
                }
                guard let prepared = try await artworkStore.prepareAutomaticArtwork(
                    gameID: record.id,
                    engine: record.engine,
                    gameRootURL: rootURL,
                    force: force,
                    previousRecord: updated.artwork
                ) else { return updated }
                var libraryWasUpdated = false
                do {
                    if artworkPrecommitDelay > .zero {
                        try await Task.sleep(for: artworkPrecommitDelay)
                    }
                    let persisted = try await libraryStore.mutate(recordID: record.id) { current in
                        guard current.artwork == record.artwork else { return current }
                        var committed = current
                        committed.artwork = prepared.result.record
                        committed.iconURL = prepared.result.coverURL
                        return committed
                    }
                    guard persisted.artwork == prepared.result.record else {
                        try? await artworkStore.rollbackPreparedArtworkChange(prepared)
                        updated.artwork = persisted.artwork
                        updated.iconURL = persisted.iconURL
                        return updated
                    }
                    libraryWasUpdated = true
                    guard try await artworkStore.commitPreparedArtworkChange(prepared) else {
                        throw NSError(
                            domain: "GameLibraryCoordinator",
                            code: 47,
                            userInfo: [NSLocalizedDescriptionKey: "La actualización automática fue sustituida antes de confirmar su caché."]
                        )
                    }
                    updated.artwork = prepared.result.record
                    updated.iconURL = prepared.result.coverURL
                } catch {
                    var mayDiscardPreparedBytes = !libraryWasUpdated
                    if libraryWasUpdated,
                       let rolledBack = try? await libraryStore.mutate(recordID: record.id, { current in
                           guard current.artwork == prepared.result.record else { return current }
                           var restored = current
                           restored.artwork = record.artwork
                           restored.iconURL = record.iconURL
                           return restored
                       }) {
                        mayDiscardPreparedBytes = rolledBack.artwork != prepared.result.record
                    }
                    if mayDiscardPreparedBytes {
                        try? await artworkStore.rollbackPreparedArtworkChange(prepared)
                    }
                    return updated
                }
            } catch is CancellationError {
                return updated
            } catch {
                // Keep the preceding cover on disk and in the record. Artwork
                // is an enhancement and must never make a working game unavailable.
            }
            return updated
        }
    }

    private func refreshRecord(_ record: GameRecord, rootURL: URL) throws -> GameRecord {
        let detected = try EngineDetector.detectGame(at: rootURL)
        let preserveTransientNativeXPDebugOverride = Self.isTransientNativeXPDebugOverride(record)
        var updated = record
        // A game that declares no title of its own (MV/MZ, or a Game.ini
        // without Title) falls back to its folder's name: the game's ID for a
        // managed copy, a shortened name for a linked folder. Keep the import
        // title then.
        if Self.declaresOwnTitle(detected) {
            updated.title = detected.title
        }
        updated.engine = detected.engine
        updated.runtimeKind = detected.runtimeKind
        if let artwork = record.artwork {
            // The detector only knows about files inside the game directory.
            // App-owned covers live in Artwork/<game-id>, so a launch refresh
            // must re-resolve that durable record instead of replacing it with
            // the detector's usually-nil legacy icon.
            updated.iconURL = artworkStore.coverURL(for: artwork, gameID: record.id)
        } else {
            updated.iconURL = detected.iconURL
        }
        updated.version = detected.version
        updated.detectedBundledRubyVersion = detected.bundledRubyVersion
        updated.recommendedRubyVersion = detected.recommendedRubyVersion
        if !preserveTransientNativeXPDebugOverride {
            updated.runtimeRecommendationReason = detected.runtimeRecommendationReason
        }
        updated.runtimeBackend = updated.runtimeBackend.normalized(for: detected.engine, runtimeKind: detected.runtimeKind)
        updated.runtimeProfile = normalizedManagedRGSSRuntimeProfile(
            updated.runtimeProfile,
            engine: detected.engine,
            runtimeKind: detected.runtimeKind,
            compatibilityProfile: updated.compatibilityProfile
        )

        if updated.runtimeBackend.usesNativeXPFoundation {
            if updated.normalizationStatus == .notRequired {
                updated.normalizationStatus = .pending
            }
            if updated.certificationState == .uncertified {
                updated.certificationState = .candidate
            }
        } else {
            updated.normalizationStatus = .notRequired
        }

        if updated.runtimeSelectionMode == .automatic {
            let defaultRubyVersion = RuntimeProfile.default(for: detected.engine).rubyVersion
            updated.runtimeProfile.rubyVersion = detected.recommendedRubyVersion
                ?? Self.automaticPreparation(for: detected)?.rubyVersion
                ?? defaultRubyVersion
        }

        if let certifiedProfile = try Self.certifiedCompatibilityProfile(detected: detected, rootURL: rootURL),
           !preserveTransientNativeXPDebugOverride {
            Self.applyCandidateCompatibilityRuntime(certifiedProfile, to: &updated)
        }

        return updated
    }

    /// The name the library gives a new game: the title it declares
    /// (Game.ini, or System.json for MV/MZ), else its folder's full name.
    /// The detector's own fallback drops what follows the last dot of the
    /// folder, as if it were an extension ("Pokemon Z V2.18" → "Pokemon Z V2").
    nonisolated static func libraryTitle(for detected: DetectedGame, folderName: String) -> String {
        if detected.runtimeKind == .html, let title = htmlGameTitle(rootURL: detected.rootURL) {
            return title
        }
        return declaresOwnTitle(detected) ? detected.title : folderName
    }

    /// The same detection under another title.
    nonisolated private static func detection(_ detected: DetectedGame, titled title: String) -> DetectedGame {
        DetectedGame(
            title: title,
            engine: detected.engine,
            runtimeKind: detected.runtimeKind,
            rootURL: detected.rootURL,
            entrypointURL: detected.entrypointURL,
            version: detected.version,
            iconURL: detected.iconURL,
            pokemonEssentialsLikely: detected.pokemonEssentialsLikely,
            bundledRubyVersion: detected.bundledRubyVersion,
            bundledRubyLibraryURL: detected.bundledRubyLibraryURL,
            recommendedRubyVersion: detected.recommendedRubyVersion,
            runtimeRecommendationReason: detected.runtimeRecommendationReason,
            projectDescriptor: detected.projectDescriptor
        )
    }

    nonisolated private static func declaresOwnTitle(_ detected: DetectedGame) -> Bool {
        let title = detected.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty && title != detected.rootURL.deletingPathExtension().lastPathComponent
    }

    /// `gameTitle` from an MV/MZ project's System.json.
    nonisolated private static func htmlGameTitle(rootURL: URL) -> String? {
        for path in ["data/System.json", "www/data/System.json"] {
            guard let url = EngineDetector.resolveCaseInsensitively(path, in: rootURL),
                  let data = try? Data(contentsOf: url), data.count <= 8_388_608,
                  let system = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let title = (system["gameTitle"] as? String)?
                      .trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else { continue }
            return title
        }
        return nil
    }

    private static func isTransientNativeXPDebugOverride(_ record: GameRecord) -> Bool {
        record.runtimeBackend == .nativeXP &&
            (record.runtimeRecommendationReason?.contains("Override temporal de debug") == true)
    }

    /// The imported RTP (`<app folder>/RTP`, laid out as on iPhone and iPad)
    /// matching the RTP the game's Game.ini declares.
    private func importedRTPURL(rootURL: URL, runtimeKind: RuntimeKind) -> URL? {
        guard runtimeKind == .rgss, let detected = try? EngineDetector.detectGame(at: rootURL) else { return nil }
        return appPaths.rtpLibrary.paths(forDeclared: GameAutoProfiler.declaredRTPs(detected)).first
    }

    /// What FGplay reads from an RGSS game to prepare it without a known
    /// profile (shared with iOS through PlayerCore).
    private static func automaticPreparation(for detected: DetectedGame) -> GameAutoProfile? {
        guard detected.runtimeKind == .rgss else { return nil }
        return GameAutoProfiler.profile(detected)
    }

    private static func certifiedCompatibilityProfile(rootURL: URL) throws -> CertifiedXPGameProfile? {
        let detected = try EngineDetector.detectGame(at: rootURL)
        return try certifiedCompatibilityProfile(detected: detected, rootURL: rootURL)
    }

    private static func certifiedCompatibilityProfile(detected: DetectedGame, rootURL: URL) throws -> CertifiedXPGameProfile? {
        guard detected.engine == .rgssXP, detected.runtimeKind == .rgss else {
            return nil
        }

        // Ambiguous recognition must never install the first game's shims.
        return try GamePreparationResolver.resolve(detected: detected, rootURL: rootURL).knownProfile
    }

    private static func applyCandidateCompatibilityRuntime(_ profile: CertifiedXPGameProfile, to record: inout GameRecord) {
        record.runtimeBackend = .nativeMKXP
        record.normalizationStatus = .notRequired
        record.certificationState = .candidate
        record.recommendedRubyVersion = profile.rubyVersion
        record.runtimeRecommendationReason = "\(profile.displayName) candidato: perfil mkxp-z pendiente de certificación verificable."
        record.runtimeSelectionMode = .automatic

        record.runtimeProfile.rubyVersion = profile.rubyVersion
        record.runtimeProfile.screenSize = profile.screenSize
        record.runtimeProfile.useDownscale = false
        record.runtimeProfile.preferMetalRenderer = profile != .pokemonZ
        record.runtimeProfile.integerScalingActive = false
        record.runtimeProfile.integerScalingLastMile = true
        record.runtimeProfile.fixedAspectRatio = true
        switch profile {
        case .pokemonZ, .pokemonUranium, .pokemonRejuvenation, .pokemonReminiscencia:
            record.runtimeProfile.rgssFramePacingMode = .engineDefault
        default:
            record.runtimeProfile.rgssFramePacingMode = .custom
        }
        record.runtimeProfile.customFixedFramerate = profile.customFixedFramerate
        record.runtimeProfile.customSyncToRefreshrate = false
        record.runtimeProfile.customVSync = false
        record.runtimeProfile.customFrameSkip = profile.customFrameSkip

        if profile == .pokemonZ {
            record.compatibilityProfile.pokemonEssentialsFixes = false
            record.compatibilityProfile.pokemonEssentialsParityOverlay = false
            record.compatibilityProfile.pokemonInputOverride = false
            record.compatibilityProfile.inoriTilemapFix = false
        } else {
            record.compatibilityProfile.pokemonEssentialsFixes = true
            record.compatibilityProfile.pokemonEssentialsParityOverlay = true
            record.compatibilityProfile.pokemonInputOverride = true
            record.compatibilityProfile.inoriTilemapFix = true
        }
    }

    private static func certifiedRuntimeDiagnostics(
        for profile: CertifiedXPGameProfile,
        rootURL: URL
    ) -> [RuntimeDiagnostics] {
        var diagnostics = [
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "\(profile.displayName) candidato: se usará el perfil mkxp-z para pruebas; la certificación requiere informe, métricas y recorrido manual. Perfil=\(profile.identifier) Ruby=\(profile.rubyVersion.rawValue) Pantalla=\(profile.screenSize.width)x\(profile.screenSize.height). Root: \(rootURL.path(percentEncoded: false)).",
                source: "pokemon_candidate_runtime_selected"
            )
        ]
        if profile == .pokemonZ {
            diagnostics.append(
                RuntimeDiagnostics(
                    phase: .preparingLaunch,
                    severity: .info,
                    message: "Pokemon Z candidato: se usará el perfil mkxp-z standalone parity para pruebas; NativeXP queda reservado para diagnóstico experimental. Root: \(rootURL.path(percentEncoded: false)).",
                    source: "pokemon_z_candidate_runtime_selected"
                )
            )
        }
        return diagnostics
    }

    private func normalizedManagedRGSSRuntimeProfile(
        _ profile: RuntimeProfile,
        engine: EngineKind,
        runtimeKind: RuntimeKind,
        compatibilityProfile: CompatibilityProfile
    ) -> RuntimeProfile {
        guard runtimeKind == .rgss else {
            return profile
        }

        var normalized = profile
        let managedDefault = RuntimeProfile.default(for: engine)
        normalized.fontHeightReporting = managedDefault.fontHeightReporting
        return normalized
    }

    private func detectionSummary(for detected: DetectedGame) -> String {
        var parts = ["Juego detectado como \(detected.engine.displayName)."]
        if let recommendedRubyVersion = detected.recommendedRubyVersion {
            parts.append("Runtime recomendado: \(recommendedRubyVersion.rawValue).")
        }
        if let runtimeRecommendationReason = detected.runtimeRecommendationReason {
            parts.append(runtimeRecommendationReason)
        }
        return parts.joined(separator: " ")
    }

    private static func defaultCertificationFingerprint(
        record: GameRecord,
        rootURL: URL
    ) throws -> GameCertificationFingerprint {
        let game = try gameFingerprint(rootURL: rootURL, engine: record.engine)
        let profile = try GameCertificationArtifactHasher.profile(record: record)
        let helper = helperFingerprint(for: record.runtimeProfile.rubyVersion)
        let app = try GameCertificationArtifactHasher.app(bundleURL: Bundle.main.bundleURL)
        return GameCertificationFingerprint(game: game, profile: profile, helper: helper, app: app)
    }

    private static func gameFingerprint(rootURL: URL, engine: EngineKind) throws -> String {
        try GameCertificationArtifactHasher.game(rootURL: rootURL, engine: engine)
    }

    private static func helperFingerprint(for rubyVersion: RGSSRubyVersion) -> String {
        guard let resourceRoot = Bundle.main.resourceURL else {
            return "missing:\(rubyVersion.rawValue)"
        }
        let variantRoot = GameCertificationArtifactHasher.helperVariantRoot(
            rubyVersion: rubyVersion,
            resourceRootURL: resourceRoot
        )
        return (try? GameCertificationArtifactHasher.helper(variantRootURL: variantRoot)) ??
            "missing:\(rubyVersion.rawValue)"
    }
}
