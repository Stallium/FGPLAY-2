import CloudKit
import CryptoKit
import Darwin
import Foundation
import Security

/// Authenticated save-package primitives shared by the local export transport
/// and the private CloudKit transport. Cross-device certification still requires
/// signed apps, the production CloudKit schema, and two iCloud devices.
public enum SaveSyncConflictStrategy: String, Codable, CaseIterable, Hashable, Sendable {
    case newestWins
    case preferLocal
    case preferIncoming
    case keepBoth
    case manualReview
}

public enum CloudSaveSyncPreferences {
    public static let automaticUploadKey = "saveSync.automaticUploadAfterExit"

    public static func automaticUploadIsEnabled(
        defaults: UserDefaults = .standard
    ) -> Bool {
        guard defaults.object(forKey: automaticUploadKey) != nil else { return true }
        return defaults.bool(forKey: automaticUploadKey)
    }
}

public struct CloudSaveSyncStatus: Codable, Hashable, Sendable {
    public var lastSuccessfulUploadAt: Date?
    public var pendingSince: Date?
    public var lastErrorMessage: String?

    public var isPending: Bool { pendingSince != nil }
}

public enum CloudSaveOperationStage: String, CaseIterable, Hashable, Sendable {
    case preparing
    case downloading
    case verifying
    case creatingRecovery
    case publishing
    case refreshing
    case completed

    public var localizedTitle: String {
        switch self {
        case .preparing: "Preparando…"
        case .downloading: "Descargando desde iCloud…"
        case .verifying: "Verificando la copia…"
        case .creatingRecovery: "Creando recuperación…"
        case .publishing: "Publicando la partida…"
        case .refreshing: "Actualizando las copias…"
        case .completed: "Completado"
        }
    }

    public var canCancelSafely: Bool {
        switch self {
        case .preparing, .downloading, .verifying, .creatingRecovery, .refreshing:
            true
        case .publishing, .completed:
            false
        }
    }
}

public struct CloudSaveRetryPolicy: Hashable, Sendable {
    public var maximumAttempts: Int
    public var timeoutPerAttempt: TimeInterval
    public var baseRetryDelay: TimeInterval

    public init(
        maximumAttempts: Int = 3,
        timeoutPerAttempt: TimeInterval = 60,
        baseRetryDelay: TimeInterval = 1
    ) {
        self.maximumAttempts = max(1, maximumAttempts)
        self.timeoutPerAttempt = max(0.01, timeoutPerAttempt)
        self.baseRetryDelay = max(0, baseRetryDelay)
    }

    public static let restoreDefault = CloudSaveRetryPolicy()
    public static let mutationDefault = CloudSaveRetryPolicy(
        maximumAttempts: 1,
        timeoutPerAttempt: 60,
        baseRetryDelay: 0
    )
}

/// Small durable receipt shown by both apps. Automatic sync must never look
/// successful merely because its toggle remains enabled after a failed upload.
public enum CloudSaveSyncStatusStore {
    private static let prefix = "saveSync.status.v1."

    public static func status(
        for identity: GameContentIdentity,
        defaults: UserDefaults = .standard
    ) -> CloudSaveSyncStatus? {
        guard let data = defaults.data(forKey: key(for: identity)) else { return nil }
        return try? JSONDecoder().decode(CloudSaveSyncStatus.self, from: data)
    }

    public static func recordSuccess(
        for identity: GameContentIdentity,
        at date: Date = Date(),
        defaults: UserDefaults = .standard
    ) {
        persist(
            CloudSaveSyncStatus(
                lastSuccessfulUploadAt: date,
                pendingSince: nil,
                lastErrorMessage: nil
            ),
            for: identity,
            defaults: defaults
        )
    }

    public static func recordFailure(
        _ error: Error,
        for identity: GameContentIdentity,
        at date: Date = Date(),
        defaults: UserDefaults = .standard
    ) {
        let previous = status(for: identity, defaults: defaults)
        persist(
            CloudSaveSyncStatus(
                lastSuccessfulUploadAt: previous?.lastSuccessfulUploadAt,
                pendingSince: previous?.pendingSince ?? date,
                lastErrorMessage: CloudSaveSyncErrorPresenter.localizedDescription(for: error)
            ),
            for: identity,
            defaults: defaults
        )
    }

    /// The saves here were not uploaded so as not to push out newer ones.
    public static func recordNewerCopiesElsewhere(
        for identity: GameContentIdentity,
        at date: Date = Date(),
        defaults: UserDefaults = .standard
    ) {
        persist(
            CloudSaveSyncStatus(
                lastSuccessfulUploadAt: status(for: identity, defaults: defaults)?.lastSuccessfulUploadAt,
                pendingSince: date,
                lastErrorMessage: "iCloud ya guarda copias más nuevas de otros dispositivos y la partida de este no se ha subido. Si la quieres allí, pulsa «Subir partida actual»."
            ),
            for: identity,
            defaults: defaults
        )
    }

    private static func persist(
        _ status: CloudSaveSyncStatus,
        for identity: GameContentIdentity,
        defaults: UserDefaults
    ) {
        guard let data = try? JSONEncoder().encode(status) else { return }
        defaults.set(data, forKey: key(for: identity))
    }

    private static func key(for identity: GameContentIdentity) -> String {
        prefix + identity.engine.rawValue + "." + identity.digest.lowercased()
    }
}

public enum CloudSaveSyncErrorPresenter {
    public static func isRetryable(_ error: Error) -> Bool {
        CloudSaveSyncFailureInspection.retryDelay(
            for: error,
            attempt: 1,
            policy: .restoreDefault
        ) != nil
    }

    public static func diagnosticCode(for error: Error) -> String {
        if let saveError = CloudSaveSyncFailureInspection.firstSaveError(in: error) {
            return "SaveSyncError.\(String(describing: saveError))"
        }
        if let cloudError = CloudSaveSyncFailureInspection.firstCloudError(in: error) {
            return "CKError.\(cloudError.code.rawValue)"
        }
        let nsError = error as NSError
        return "\(nsError.domain).\(nsError.code)"
    }

    public static func localizedDescription(for error: Error) -> String {
        if error is CancellationError ||
            CloudSaveSyncFailureInspection.containsSaveError(.operationCancelled, in: error) {
            return "La operación se ha cancelado de forma segura. La partida local no se ha modificado."
        }
        if let saveError = CloudSaveSyncFailureInspection.firstSaveError(in: error) {
            return saveError.localizedDescription
        }
        if CloudSaveSyncFailureInspection.containsDiskError(in: error) {
            return "No hay espacio local suficiente o iOS no permite escribir la recuperación. Libera espacio y vuelve a intentarlo."
        }
        guard let cloudError = CloudSaveSyncFailureInspection.firstCloudError(in: error) else {
            return "No se ha podido sincronizar con iCloud. La partida local no se ha modificado; vuelve a intentarlo."
        }
        switch cloudError.code {
        case .notAuthenticated:
            return "Inicia sesión en iCloud y activa iCloud Drive para sincronizar partidas."
        case .networkUnavailable, .networkFailure:
            return "No hay conexión con iCloud. La sincronización queda pendiente y puedes reintentarlo cuando vuelva la red."
        case .quotaExceeded:
            return "Tu espacio de iCloud está lleno. Libera espacio y vuelve a intentarlo."
        case .serviceUnavailable, .zoneBusy, .requestRateLimited:
            return "iCloud está temporalmente ocupado. La sincronización queda pendiente; vuelve a intentarlo en unos minutos."
        case .permissionFailure:
            return "Esta firma no tiene permiso para usar el contenedor de iCloud de la app."
        case .unknownItem:
            return "La copia ya no existe en iCloud o todavía no está completa. Actualiza la lista y elige otra copia."
        case .assetFileNotFound, .assetFileModified:
            return "El paquete de iCloud está incompleto. La partida local no se ha modificado."
        case .partialFailure:
            return "iCloud solo completó una parte de la operación. La partida local permanece intacta; actualiza la lista y vuelve a intentarlo."
        default:
            return "iCloud no ha podido completar la operación. Tu partida local sigue intacta; vuelve a intentarlo."
        }
    }
}

private enum CloudSaveSyncFailureInspection {
    private static let maximumDepth = 12

    static func firstSaveError(in error: Error) -> SaveSyncError? {
        flattened(error).compactMap { $0 as? SaveSyncError }.first
    }

    static func containsSaveError(_ expected: SaveSyncError, in error: Error) -> Bool {
        flattened(error).contains { ($0 as? SaveSyncError) == expected }
    }

    static func firstCloudError(in error: Error) -> CKError? {
        let errors = flattened(error).compactMap { $0 as? CKError }
        return errors.first { $0.code != .partialFailure } ?? errors.first
    }

    static func containsDiskError(in error: Error) -> Bool {
        flattened(error).contains { candidate in
            let nsError = candidate as NSError
            guard nsError.domain == NSCocoaErrorDomain else { return false }
            switch nsError.code {
            case NSFileWriteOutOfSpaceError,
                 NSFileWriteNoPermissionError,
                 NSFileWriteVolumeReadOnlyError,
                 NSFileWriteUnknownError:
                return true
            default:
                return false
            }
        }
    }

    static func retryDelay(
        for error: Error,
        attempt: Int,
        policy: CloudSaveRetryPolicy
    ) -> TimeInterval? {
        if error is CancellationError ||
            containsSaveError(.operationCancelled, in: error) {
            return nil
        }
        if containsSaveError(.operationTimedOut, in: error) {
            return policy.baseRetryDelay * Double(max(1, attempt))
        }
        let cloudErrors = flattened(error).compactMap { $0 as? CKError }
        guard !cloudErrors.isEmpty else { return nil }
        var retryAfter: TimeInterval?
        for cloudError in cloudErrors {
            switch cloudError.code {
            case .networkUnavailable, .networkFailure, .serviceUnavailable,
                 .zoneBusy, .requestRateLimited:
                if let explicit = cloudError.userInfo[CKErrorRetryAfterKey] as? NSNumber {
                    retryAfter = max(retryAfter ?? 0, explicit.doubleValue)
                }
            case .partialFailure:
                continue
            default:
                return nil
            }
        }
        return max(retryAfter ?? 0, policy.baseRetryDelay * Double(max(1, attempt)))
    }

    private static func flattened(_ root: Error) -> [Error] {
        var result: [Error] = []
        var queue: [(Error, Int)] = [(root, 0)]
        var visited = Set<ObjectIdentifier>()
        while let (current, depth) = queue.first {
            queue.removeFirst()
            guard depth <= maximumDepth else { continue }
            let nsError = current as NSError
            let identifier = ObjectIdentifier(nsError)
            guard visited.insert(identifier).inserted else { continue }
            result.append(current)
            if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
                queue.append((underlying, depth + 1))
            }
            if let cloudError = current as? CKError,
               let partialErrors = cloudError.partialErrorsByItemID {
                queue.append(contentsOf: partialErrors.values.map { ($0, depth + 1) })
            }
        }
        return result
    }
}

/// A snapshot must only be captured after the game runtime has released its
/// save files. Requiring this assertion at the call site prevents a provider
/// from silently packaging a partially-written save.
public enum SaveSyncSnapshotSourceState: Hashable, Sendable {
    case runtimeStopped
}

public struct SaveSyncFileEntry: Codable, Hashable, Identifiable, Sendable {
    public var relativePath: String
    public var byteCount: Int64
    public var modificationDate: Date
    public var sha256: String

    public var id: String { relativePath }

    public init(
        relativePath: String,
        byteCount: Int64,
        modificationDate: Date,
        sha256: String
    ) {
        self.relativePath = relativePath
        self.byteCount = byteCount
        self.modificationDate = modificationDate
        self.sha256 = sha256
    }
}

public struct SaveSyncSnapshotManifest: Codable, Hashable, Identifiable, Sendable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var gameIdentity: GameContentIdentity
    public var createdAt: Date
    public var conflictStrategy: SaveSyncConflictStrategy
    public var files: [SaveSyncFileEntry]
    public var totalByteCount: Int64

    public init(
        schemaVersion: Int = Self.schemaVersion,
        id: UUID = UUID(),
        gameIdentity: GameContentIdentity,
        createdAt: Date = Date(),
        conflictStrategy: SaveSyncConflictStrategy = .manualReview,
        files: [SaveSyncFileEntry],
        totalByteCount: Int64
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.gameIdentity = gameIdentity
        self.createdAt = createdAt
        self.conflictStrategy = conflictStrategy
        self.files = files
        self.totalByteCount = totalByteCount
    }
}

public struct SaveSyncDecodedSnapshot: Sendable {
    public let manifest: SaveSyncSnapshotManifest
    public let files: [String: Data]

    public init(manifest: SaveSyncSnapshotManifest, files: [String: Data]) {
        self.manifest = manifest
        self.files = files
    }
}

/// Immutable, fully verified local bytes captured before any CloudKit wait.
/// Keeping this distinct from a decoded remote package makes the upload order
/// explicit: the stopped runtime is observed first, then networking may begin.
public struct SaveSyncCapturedSnapshot: Sendable {
    public let manifest: SaveSyncSnapshotManifest
    public let files: [String: Data]

    public init(manifest: SaveSyncSnapshotManifest, files: [String: Data]) {
        self.manifest = manifest
        self.files = files
    }
}

public struct SaveSyncEncodedPackage: Sendable {
    public let manifest: SaveSyncSnapshotManifest
    public let data: Data

    public init(manifest: SaveSyncSnapshotManifest, data: Data) {
        self.manifest = manifest
        self.data = data
    }
}

public struct SaveSyncPackageLimits: Hashable, Sendable {
    public var maximumFileCount: Int
    public var maximumNodeCount: Int
    public var maximumDirectoryDepth: Int
    public var maximumFileByteCount: Int64
    public var maximumSnapshotByteCount: Int64
    public var maximumPackageByteCount: Int
    public var maximumRelativePathByteCount: Int

    public init(
        maximumFileCount: Int = 2_048,
        maximumNodeCount: Int = 4_096,
        maximumDirectoryDepth: Int = 16,
        maximumFileByteCount: Int64 = 16 * 1_024 * 1_024,
        maximumSnapshotByteCount: Int64 = 16 * 1_024 * 1_024,
        maximumPackageByteCount: Int = 32 * 1_024 * 1_024,
        maximumRelativePathByteCount: Int = 512
    ) {
        self.maximumFileCount = maximumFileCount
        self.maximumNodeCount = maximumNodeCount
        self.maximumDirectoryDepth = maximumDirectoryDepth
        self.maximumFileByteCount = maximumFileByteCount
        self.maximumSnapshotByteCount = maximumSnapshotByteCount
        self.maximumPackageByteCount = maximumPackageByteCount
        self.maximumRelativePathByteCount = maximumRelativePathByteCount
    }

    fileprivate var isValid: Bool {
        maximumFileCount > 0 &&
            maximumNodeCount >= maximumFileCount &&
            maximumDirectoryDepth > 0 &&
            maximumFileByteCount > 0 &&
            maximumSnapshotByteCount > 0 &&
            maximumPackageByteCount > 0 &&
            maximumRelativePathByteCount > 0
    }
}

public enum SaveSyncError: LocalizedError, Equatable, Sendable {
    case invalidEncryptionKey
    case invalidLimits
    case malformedPackage
    case unsupportedPackageVersion(Int)
    case unsupportedManifestVersion(Int)
    case unsupportedIdentityVersion(Int)
    case unsupportedAlgorithm(String)
    case authenticationFailed
    case packageTooLarge
    case invalidSavesDirectory
    case gameDirectoryRejected(String)
    case symbolicLinkRejected(String)
    case unsupportedFileType(String)
    case tooManyFiles
    case tooManyNodes
    case directoryTooDeep(String)
    case fileTooLarge(String)
    case snapshotTooLarge
    case invalidRelativePath(String)
    case duplicateRelativePath(String)
    case metadataMismatch(String)
    case identityMismatch
    case transportObjectMissing(UUID)
    case transportObjectCollision(UUID)
    case cloudCapabilityUnavailable
    case cloudAccountUnavailable
    case cloudKeyNotSynchronized
    case cloudKeyMismatch
    case noSaveFiles
    case cloudRecordInvalid(UUID)
    case keychainFailure(OSStatus)
    case sourceChangedDuringCapture
    case restoreDestinationRejected
    case restoreFailed(URL?)
    case savesChangedBeforeRestore
    case operationTimedOut
    case operationCancelled

    public var errorDescription: String? {
        switch self {
        case .invalidEncryptionKey:
            return "La clave de sincronización debe contener exactamente 256 bits."
        case .invalidLimits:
            return "Los límites de seguridad del paquete no son válidos."
        case .malformedPackage:
            return "El paquete de partidas no tiene un formato válido."
        case let .unsupportedPackageVersion(version):
            return "La versión \(version) del paquete de partidas no está soportada."
        case let .unsupportedManifestVersion(version):
            return "La versión \(version) del manifiesto de partidas no está soportada."
        case let .unsupportedIdentityVersion(version):
            return "La versión \(version) de la identidad portable no está soportada."
        case let .unsupportedAlgorithm(algorithm):
            return "El algoritmo \(algorithm) del paquete no está soportado."
        case .authenticationFailed:
            return "El paquete está dañado, fue modificado o se cifró con otra clave."
        case .packageTooLarge:
            return "El paquete supera el límite de tamaño permitido."
        case .invalidSavesDirectory:
            return "Debe indicarse una carpeta real dedicada únicamente a partidas."
        case let .gameDirectoryRejected(marker):
            return "La carpeta contiene \(marker) y parece ser una carpeta de juego, no de partidas."
        case let .symbolicLinkRejected(path):
            return "No se admiten enlaces simbólicos en las partidas: \(path)."
        case let .unsupportedFileType(path):
            return "La entrada \(path) no es un archivo o una carpeta normal."
        case .tooManyFiles:
            return "La instantánea contiene demasiados archivos."
        case .tooManyNodes:
            return "La carpeta de partidas contiene demasiadas entradas."
        case let .directoryTooDeep(path):
            return "La carpeta de partidas supera la profundidad permitida en \(path)."
        case let .fileTooLarge(path):
            return "El archivo \(path) supera el límite permitido."
        case .snapshotTooLarge:
            return "La instantánea de partidas supera el límite total permitido."
        case let .invalidRelativePath(path):
            return "La ruta relativa \(path) no es segura."
        case let .duplicateRelativePath(path):
            return "La ruta \(path) está duplicada o colisiona por mayúsculas/minúsculas."
        case let .metadataMismatch(path):
            return "El contenido de \(path) no coincide con su tamaño o hash declarado."
        case .identityMismatch:
            return "La instantánea pertenece a otra identidad de juego."
        case let .transportObjectMissing(id):
            return "No existe el paquete local \(id.uuidString)."
        case let .transportObjectCollision(id):
            return "Ya existe otro paquete local con el identificador \(id.uuidString)."
        case .cloudCapabilityUnavailable:
            return "Esta copia de la app no está firmada con los permisos de iCloud y Keychain compartido necesarios. La sincronización permanece desactivada de forma segura."
        case .cloudAccountUnavailable:
            return "Inicia sesión en iCloud y activa iCloud Drive para sincronizar partidas."
        case .cloudKeyNotSynchronized:
            return "La clave cifrada de iCloud todavía no ha llegado a este dispositivo. Mantén iCloud Keychain activado y vuelve a intentarlo en unos minutos."
        case .cloudKeyMismatch:
            return "La clave local no coincide con la identidad cifrada de esta nube. No se ha subido ni restaurado nada para evitar mezclar claves."
        case .noSaveFiles:
            return "Todavía no hay archivos de partida que se puedan sincronizar. Guarda dentro del juego y vuelve a intentarlo."
        case let .cloudRecordInvalid(id):
            return "El paquete de iCloud \(id.uuidString) está incompleto o no supera la validación."
        case let .keychainFailure(status):
            return "No se ha podido acceder a la clave cifrada de iCloud Keychain (código \(status))."
        case .sourceChangedDuringCapture:
            return "Las partidas cambiaron mientras se preparaba la instantánea. Se ha cancelado la sincronización para no mezclar archivos."
        case .savesChangedBeforeRestore:
            return "Las partidas han cambiado mientras llegaba la copia de iCloud. No se ha sustituido nada: cierra el juego y vuelve a restaurarla."
        case .restoreDestinationRejected:
            return "La carpeta de partidas no es un destino seguro para restaurar."
        case let .restoreFailed(recoveryURL):
            if let recoveryURL {
                return "No se ha podido publicar la partida sincronizada. La recuperación local se conserva en \(recoveryURL.lastPathComponent)."
            }
            return "No se ha podido preparar la partida sincronizada; la partida local no se ha sustituido."
        case .operationTimedOut:
            return "iCloud ha agotado el tiempo de espera. La partida local no se ha modificado; vuelve a intentarlo."
        case .operationCancelled:
            return "La operación se ha cancelado de forma segura. La partida local no se ha modificado."
        }
    }
}

public struct SaveSyncPackageCodec: Sendable {
    public static let schemaVersion = 1
    public static let algorithm = "AES-256-GCM"
    public static let authenticatedFormatIdentifier = "com.codex.rpgmaker.save-sync.package.v1"

    private let key: SymmetricKey?
    public let limits: SaveSyncPackageLimits

    public init(key: SymmetricKey, limits: SaveSyncPackageLimits = .init()) throws {
        guard key.bitCount == 256 else { throw SaveSyncError.invalidEncryptionKey }
        guard limits.isValid else { throw SaveSyncError.invalidLimits }
        self.key = key
        self.limits = limits
    }

    private init(captureLimits limits: SaveSyncPackageLimits) throws {
        guard limits.isValid else { throw SaveSyncError.invalidLimits }
        key = nil
        self.limits = limits
    }

    /// Captures and cross-checks the complete save set without waiting for a
    /// key or network operation. A second full pass rejects cross-file mixes;
    /// callers may safely encrypt the returned immutable bytes later.
    public static func captureSnapshot(
        fromSavesDirectory savesDirectory: URL,
        gameIdentity: GameContentIdentity,
        sourceState: SaveSyncSnapshotSourceState,
        conflictStrategy: SaveSyncConflictStrategy = .manualReview,
        snapshotID: UUID = UUID(),
        createdAt: Date = Date(),
        limits: SaveSyncPackageLimits = .init(),
        leavingOut isLeftOut: @Sendable (String) -> Bool = { _ in false }
    ) throws -> SaveSyncCapturedSnapshot {
        try Self(captureLimits: limits).captureSnapshot(
            fromSavesDirectory: savesDirectory,
            gameIdentity: gameIdentity,
            sourceState: sourceState,
            conflictStrategy: conflictStrategy,
            snapshotID: snapshotID,
            createdAt: createdAt,
            leavingOut: isLeftOut
        )
    }

    /// Reads only descendants of the explicitly supplied saves directory. A
    /// directory containing common game-root markers is rejected defensively.
    public func encodeSnapshot(
        fromSavesDirectory savesDirectory: URL,
        gameIdentity: GameContentIdentity,
        sourceState: SaveSyncSnapshotSourceState,
        conflictStrategy: SaveSyncConflictStrategy = .manualReview,
        snapshotID: UUID = UUID(),
        createdAt: Date = Date()
    ) throws -> SaveSyncEncodedPackage {
        let captured = try captureSnapshot(
            fromSavesDirectory: savesDirectory,
            gameIdentity: gameIdentity,
            sourceState: sourceState,
            conflictStrategy: conflictStrategy,
            snapshotID: snapshotID,
            createdAt: createdAt
        )
        return try encodeSnapshot(captured)
    }

    public func encodeSnapshot(
        _ captured: SaveSyncCapturedSnapshot
    ) throws -> SaveSyncEncodedPackage {
        guard let key else { throw SaveSyncError.invalidEncryptionKey }
        let manifest = captured.manifest
        let payloads = captured.files
            .map { FilePayload(relativePath: $0.key, data: $0.value) }
            .sorted { $0.relativePath < $1.relativePath }
        let plaintext = PlaintextEnvelope(
            schemaVersion: Self.schemaVersion,
            manifest: manifest,
            payloads: payloads
        )
        _ = try validate(plaintext, expectedGameIdentity: manifest.gameIdentity)

        guard Self.estimatedPackageByteCount(
            entries: manifest.files,
            totalPayloadByteCount: manifest.totalByteCount
        ) <= limits.maximumPackageByteCount else {
            throw SaveSyncError.packageTooLarge
        }

        let plaintextData = try Self.encoder().encode(plaintext)
        let sealedBox = try AES.GCM.seal(
            plaintextData,
            using: key,
            authenticating: Self.authenticationData
        )
        guard let combined = sealedBox.combined else {
            throw SaveSyncError.malformedPackage
        }
        let container = EncryptedContainer(
            schemaVersion: Self.schemaVersion,
            algorithm: Self.algorithm,
            sealedBox: combined
        )
        let package = try Self.encoder().encode(container)
        guard package.count <= limits.maximumPackageByteCount else {
            throw SaveSyncError.packageTooLarge
        }
        return SaveSyncEncodedPackage(manifest: manifest, data: package)
    }

    private func captureSnapshot(
        fromSavesDirectory savesDirectory: URL,
        gameIdentity: GameContentIdentity,
        sourceState: SaveSyncSnapshotSourceState,
        conflictStrategy: SaveSyncConflictStrategy,
        snapshotID: UUID,
        createdAt: Date,
        leavingOut isLeftOut: @Sendable (String) -> Bool = { _ in false }
    ) throws -> SaveSyncCapturedSnapshot {
        _ = sourceState
        try validate(gameIdentity)
        let collected = try collectFiles(fromSavesDirectory: savesDirectory, leavingOut: isLeftOut)
        let verification = try collectFiles(fromSavesDirectory: savesDirectory, leavingOut: isLeftOut)
        guard collected.entries == verification.entries else {
            throw SaveSyncError.sourceChangedDuringCapture
        }
        let manifest = SaveSyncSnapshotManifest(
            id: snapshotID,
            gameIdentity: gameIdentity,
            createdAt: Self.millisecondPrecision(createdAt),
            conflictStrategy: conflictStrategy,
            files: collected.entries,
            totalByteCount: collected.totalByteCount
        )
        guard Self.estimatedPackageByteCount(
            entries: collected.entries,
            totalPayloadByteCount: collected.totalByteCount
        ) <= limits.maximumPackageByteCount else {
            throw SaveSyncError.packageTooLarge
        }
        return SaveSyncCapturedSnapshot(
            manifest: manifest,
            files: Dictionary(uniqueKeysWithValues: collected.payloads.map {
                ($0.relativePath, $0.data)
            })
        )
    }

    /// Authenticates and fully validates an encrypted snapshot before exposing
    /// any file bytes to a caller. This method never writes to disk.
    public func decodePackage(
        _ package: Data,
        expectedGameIdentity: GameContentIdentity
    ) throws -> SaveSyncDecodedSnapshot {
        guard !package.isEmpty, package.count <= limits.maximumPackageByteCount else {
            throw SaveSyncError.packageTooLarge
        }
        let container: EncryptedContainer
        do {
            container = try Self.decoder().decode(EncryptedContainer.self, from: package)
        } catch {
            throw SaveSyncError.malformedPackage
        }
        guard container.schemaVersion == Self.schemaVersion else {
            throw SaveSyncError.unsupportedPackageVersion(container.schemaVersion)
        }
        guard container.algorithm == Self.algorithm else {
            throw SaveSyncError.unsupportedAlgorithm(container.algorithm)
        }

        let plaintextData: Data
        do {
            guard let key else { throw SaveSyncError.invalidEncryptionKey }
            let sealedBox = try AES.GCM.SealedBox(combined: container.sealedBox)
            plaintextData = try AES.GCM.open(
                sealedBox,
                using: key,
                authenticating: Self.authenticationData
            )
        } catch {
            throw SaveSyncError.authenticationFailed
        }

        let envelope: PlaintextEnvelope
        do {
            envelope = try Self.decoder().decode(PlaintextEnvelope.self, from: plaintextData)
        } catch {
            throw SaveSyncError.malformedPackage
        }
        guard envelope.schemaVersion == Self.schemaVersion else {
            throw SaveSyncError.unsupportedPackageVersion(envelope.schemaVersion)
        }
        return try validate(envelope, expectedGameIdentity: expectedGameIdentity)
    }

    private func collectFiles(
        fromSavesDirectory rootURL: URL,
        leavingOut isLeftOut: (String) -> Bool
    ) throws -> CollectedFiles {
        let fileManager = FileManager.default
        let root = rootURL.standardizedFileURL
        let rootValues: URLResourceValues
        do {
            rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        } catch {
            throw SaveSyncError.invalidSavesDirectory
        }
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw SaveSyncError.invalidSavesDirectory
        }

        let children: [URL]
        do {
            children = try fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: []
            )
        } catch {
            throw SaveSyncError.invalidSavesDirectory
        }
        let gameMarkers = Set([
            "game.ini", "game.rgssad", "game.rgss2a", "game.rgss3a",
            "index.html", "package.json"
        ])
        if let marker = children
            .map(\.lastPathComponent)
            .first(where: { gameMarkers.contains($0.lowercased()) }) {
            throw SaveSyncError.gameDirectoryRejected(marker)
        }

        var entries: [SaveSyncFileEntry] = []
        var payloads: [FilePayload] = []
        var totalByteCount: Int64 = 0
        var visitedNodeCount = 0

        func visit(directory: URL, relativeComponents: [String]) throws {
            let urls = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [
                    .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
                    .fileSizeKey, .contentModificationDateKey,
                ],
                options: []
            ).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

            for url in urls {
                try Task.checkCancellation()
                visitedNodeCount += 1
                guard visitedNodeCount <= limits.maximumNodeCount else {
                    throw SaveSyncError.tooManyNodes
                }
                let components = relativeComponents + [url.lastPathComponent]
                let relativePath = components.joined(separator: "/")
                try validateRelativePath(relativePath)
                let values = try url.resourceValues(forKeys: [
                    .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
                    .fileSizeKey, .contentModificationDateKey,
                ])
                if values.isSymbolicLink == true {
                    throw SaveSyncError.symbolicLinkRejected(relativePath)
                }
                if values.isDirectory == true {
                    guard components.count <= limits.maximumDirectoryDepth else {
                        throw SaveSyncError.directoryTooDeep(relativePath)
                    }
                    try validateDirectoryForTraversal(url, relativePath: relativePath)
                    try visit(directory: url, relativeComponents: components)
                    continue
                }
                guard values.isRegularFile == true else {
                    throw SaveSyncError.unsupportedFileType(relativePath)
                }
                guard !isLeftOut(relativePath) else { continue }
                guard entries.count < limits.maximumFileCount else {
                    throw SaveSyncError.tooManyFiles
                }
                let stableFile = try readStableRegularFile(at: url, relativePath: relativePath)
                let declaredByteCount = stableFile.byteCount
                let (newTotal, overflow) = totalByteCount.addingReportingOverflow(declaredByteCount)
                guard !overflow, newTotal <= limits.maximumSnapshotByteCount else {
                    throw SaveSyncError.snapshotTooLarge
                }
                entries.append(
                    SaveSyncFileEntry(
                        relativePath: relativePath,
                        byteCount: declaredByteCount,
                        modificationDate: stableFile.modificationDate,
                        sha256: Self.sha256(stableFile.data)
                    )
                )
                payloads.append(FilePayload(relativePath: relativePath, data: stableFile.data))
                totalByteCount = newTotal
            }
        }

        try visit(directory: root, relativeComponents: [])
        entries.sort { $0.relativePath < $1.relativePath }
        payloads.sort { $0.relativePath < $1.relativePath }
        try validateUniquePaths(entries.map(\.relativePath))
        return CollectedFiles(entries: entries, payloads: payloads, totalByteCount: totalByteCount)
    }

    private func validateDirectoryForTraversal(_ url: URL, relativePath: String) throws {
        let descriptor = Darwin.open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ELOOP {
                throw SaveSyncError.symbolicLinkRejected(relativePath)
            }
            throw SaveSyncError.unsupportedFileType(relativePath)
        }
        defer { Darwin.close(descriptor) }

        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0,
              metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw SaveSyncError.unsupportedFileType(relativePath)
        }
    }

    /// Opens without following a final symlink, bounds every read, and verifies
    /// the inode metadata again after EOF. This catches replacement or mutation
    /// while a snapshot is being captured instead of encrypting mixed bytes.
    private func readStableRegularFile(
        at url: URL,
        relativePath: String
    ) throws -> (data: Data, byteCount: Int64, modificationDate: Date) {
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ELOOP {
                throw SaveSyncError.symbolicLinkRejected(relativePath)
            }
            throw SaveSyncError.metadataMismatch(relativePath)
        }
        defer { Darwin.close(descriptor) }

        var before = stat()
        guard fstat(descriptor, &before) == 0 else {
            throw SaveSyncError.metadataMismatch(relativePath)
        }
        guard before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw SaveSyncError.unsupportedFileType(relativePath)
        }
        let byteCount = Int64(before.st_size)
        guard byteCount >= 0, byteCount <= limits.maximumFileByteCount,
              let capacity = Int(exactly: byteCount) else {
            throw SaveSyncError.fileTooLarge(relativePath)
        }

        var data = Data()
        data.reserveCapacity(capacity)
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while true {
            let bytesRead = buffer.withUnsafeMutableBytes { rawBuffer -> Int in
                Darwin.read(descriptor, rawBuffer.baseAddress, rawBuffer.count)
            }
            if bytesRead == 0 { break }
            if bytesRead < 0 {
                if errno == EINTR { continue }
                throw SaveSyncError.metadataMismatch(relativePath)
            }
            guard data.count <= capacity - bytesRead else {
                throw SaveSyncError.metadataMismatch(relativePath)
            }
            data.append(contentsOf: buffer.prefix(bytesRead))
        }

        var after = stat()
        guard fstat(descriptor, &after) == 0,
              data.count == capacity,
              before.st_dev == after.st_dev,
              before.st_ino == after.st_ino,
              before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else {
            throw SaveSyncError.metadataMismatch(relativePath)
        }
        let modificationDate = Self.millisecondPrecision(Date(
            timeIntervalSince1970: TimeInterval(before.st_mtimespec.tv_sec) +
                (TimeInterval(before.st_mtimespec.tv_nsec) / 1_000_000_000)
        ))
        return (data, byteCount, modificationDate)
    }

    private func validate(
        _ envelope: PlaintextEnvelope,
        expectedGameIdentity: GameContentIdentity
    ) throws -> SaveSyncDecodedSnapshot {
        let manifest = envelope.manifest
        guard manifest.schemaVersion == SaveSyncSnapshotManifest.schemaVersion else {
            throw SaveSyncError.unsupportedManifestVersion(manifest.schemaVersion)
        }
        try validate(manifest.gameIdentity)
        try validate(expectedGameIdentity)
        guard manifest.gameIdentity == expectedGameIdentity else {
            throw SaveSyncError.identityMismatch
        }
        guard manifest.files.count == envelope.payloads.count,
              manifest.files.count <= limits.maximumFileCount else {
            throw manifest.files.count > limits.maximumFileCount
                ? SaveSyncError.tooManyFiles
                : SaveSyncError.malformedPackage
        }

        try validateUniquePaths(manifest.files.map(\.relativePath))
        try validateUniquePaths(envelope.payloads.map(\.relativePath))
        let payloads = Dictionary(uniqueKeysWithValues: envelope.payloads.map { ($0.relativePath, $0.data) })
        var totalByteCount: Int64 = 0
        for entry in manifest.files {
            guard entry.byteCount >= 0,
                  entry.byteCount <= limits.maximumFileByteCount,
                  Self.isSHA256(entry.sha256),
                  let data = payloads[entry.relativePath],
                  Int64(data.count) == entry.byteCount,
                  Self.sha256(data) == entry.sha256.lowercased() else {
                throw SaveSyncError.metadataMismatch(entry.relativePath)
            }
            let (newTotal, overflow) = totalByteCount.addingReportingOverflow(entry.byteCount)
            guard !overflow, newTotal <= limits.maximumSnapshotByteCount else {
                throw SaveSyncError.snapshotTooLarge
            }
            totalByteCount = newTotal
        }
        guard totalByteCount == manifest.totalByteCount else {
            throw SaveSyncError.metadataMismatch("manifest.totalByteCount")
        }
        return SaveSyncDecodedSnapshot(manifest: manifest, files: payloads)
    }

    private func validate(_ identity: GameContentIdentity) throws {
        guard identity.schemaVersion == GameContentIdentity.schemaVersion else {
            throw SaveSyncError.unsupportedIdentityVersion(identity.schemaVersion)
        }
        guard identity.algorithm == GameContentIdentity.saveCompatibilityAlgorithm else {
            throw SaveSyncError.unsupportedAlgorithm(identity.algorithm)
        }
        guard Self.isSHA256(identity.digest) else {
            throw SaveSyncError.malformedPackage
        }
    }

    private func validateUniquePaths(_ paths: [String]) throws {
        var canonicalPaths = Set<String>()
        for path in paths {
            try validateRelativePath(path)
            let canonical = path.precomposedStringWithCanonicalMapping.lowercased()
            guard canonicalPaths.insert(canonical).inserted else {
                throw SaveSyncError.duplicateRelativePath(path)
            }
        }
    }

    private func validateRelativePath(_ path: String) throws {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        let containsControlCharacter = path.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0)
        }
        guard !path.isEmpty,
              path.utf8.count <= limits.maximumRelativePathByteCount,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              !containsControlCharacter,
              !components.isEmpty,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              components.joined(separator: "/") == path else {
            throw SaveSyncError.invalidRelativePath(path)
        }
    }

    /// Conservative preflight for the two base64 expansions in the JSON
    /// package (payloads inside plaintext, then the sealed box outside). It is
    /// intentionally evaluated before JSONEncoder duplicates the payload data.
    private static func estimatedPackageByteCount(
        entries: [SaveSyncFileEntry],
        totalPayloadByteCount: Int64
    ) -> Int {
        guard let payloadBytes = Int(exactly: totalPayloadByteCount),
              let payloadBase64Bytes = base64EncodedByteCount(payloadBytes) else {
            return .max
        }

        var plaintextEstimate = 64 * 1_024
        guard addWithoutOverflow(payloadBase64Bytes, to: &plaintextEstimate) else {
            return .max
        }
        for entry in entries {
            let (pathBytes, pathOverflow) = entry.relativePath.utf8.count.multipliedReportingOverflow(by: 2)
            guard !pathOverflow,
                  addWithoutOverflow(pathBytes, to: &plaintextEstimate),
                  addWithoutOverflow(768, to: &plaintextEstimate) else {
                return .max
            }
        }

        guard addWithoutOverflow(64, to: &plaintextEstimate),
              let sealedBoxBase64Bytes = base64EncodedByteCount(plaintextEstimate) else {
            return .max
        }
        var packageEstimate = sealedBoxBase64Bytes
        guard addWithoutOverflow(1_024, to: &packageEstimate) else {
            return .max
        }
        return packageEstimate
    }

    private static func base64EncodedByteCount(_ byteCount: Int) -> Int? {
        let (padded, overflow) = byteCount.addingReportingOverflow(2)
        guard !overflow else { return nil }
        let groups = padded / 3
        let (encoded, multiplicationOverflow) = groups.multipliedReportingOverflow(by: 4)
        return multiplicationOverflow ? nil : encoded
    }

    private static func addWithoutOverflow(_ amount: Int, to value: inout Int) -> Bool {
        let (result, overflow) = value.addingReportingOverflow(amount)
        guard !overflow else { return false }
        value = result
        return true
    }

    private static var authenticationData: Data {
        Data(authenticatedFormatIdentifier.utf8)
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func millisecondPrecision(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1_000).rounded() / 1_000)
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102)
        }
    }
}

public enum SaveSyncConflictResolution: Equatable, Sendable {
    case identical
    case useLocal
    case useIncoming
    case keepBoth(incomingRelativePath: String)
    case manualReview
}

public struct SaveSyncConflictDecision: Equatable, Sendable {
    public let relativePath: String
    public let resolution: SaveSyncConflictResolution

    public init(relativePath: String, resolution: SaveSyncConflictResolution) {
        self.relativePath = relativePath
        self.resolution = resolution
    }
}

public enum SaveSyncConflictResolver {
    /// Produces deterministic, non-destructive decisions. A file missing from
    /// one side is retained; absence is not treated as a deletion tombstone.
    public static func decisions(
        local: SaveSyncSnapshotManifest,
        incoming: SaveSyncSnapshotManifest,
        strategy: SaveSyncConflictStrategy = .manualReview
    ) throws -> [SaveSyncConflictDecision] {
        try validateForResolution(local)
        try validateForResolution(incoming)
        guard local.gameIdentity == incoming.gameIdentity else {
            throw SaveSyncError.identityMismatch
        }
        // The incoming manifest records its creator's preference for display
        // only. Applying it here would let an untrusted peer choose overwrite
        // behavior, so resolution always uses this caller-supplied local policy.
        let policy = strategy
        let localFiles = Dictionary(uniqueKeysWithValues: local.files.map { ($0.relativePath, $0) })
        let incomingFiles = Dictionary(uniqueKeysWithValues: incoming.files.map { ($0.relativePath, $0) })
        let occupiedPaths = Set(localFiles.keys).union(incomingFiles.keys)
        let allPaths = Set(localFiles.keys).union(incomingFiles.keys).sorted()

        return allPaths.map { path in
            guard let localEntry = localFiles[path] else {
                return SaveSyncConflictDecision(relativePath: path, resolution: .useIncoming)
            }
            guard let incomingEntry = incomingFiles[path] else {
                return SaveSyncConflictDecision(relativePath: path, resolution: .useLocal)
            }
            if localEntry.byteCount == incomingEntry.byteCount,
               localEntry.sha256.lowercased() == incomingEntry.sha256.lowercased() {
                return SaveSyncConflictDecision(relativePath: path, resolution: .identical)
            }

            let resolution: SaveSyncConflictResolution
            switch policy {
            case .preferLocal:
                resolution = .useLocal
            case .preferIncoming:
                resolution = .useIncoming
            case .manualReview:
                resolution = .manualReview
            case .newestWins:
                if localEntry.modificationDate > incomingEntry.modificationDate {
                    resolution = .useLocal
                } else if incomingEntry.modificationDate > localEntry.modificationDate {
                    resolution = .useIncoming
                } else {
                    resolution = .manualReview
                }
            case .keepBoth:
                resolution = .keepBoth(
                    incomingRelativePath: availableConflictPath(
                        for: path,
                        snapshotID: incoming.id,
                        occupiedPaths: occupiedPaths
                    )
                )
            }
            return SaveSyncConflictDecision(relativePath: path, resolution: resolution)
        }
    }

    private static func availableConflictPath(
        for path: String,
        snapshotID: UUID,
        occupiedPaths: Set<String>
    ) -> String {
        let nsPath = path as NSString
        let directory = nsPath.deletingLastPathComponent
        let filename = nsPath.lastPathComponent as NSString
        let fileExtension = filename.pathExtension
        let stem = filename.deletingPathExtension
        let snapshotSuffix = String(snapshotID.uuidString.lowercased().prefix(8))
        let canonicalOccupiedPaths = Set(occupiedPaths.map {
            $0.precomposedStringWithCanonicalMapping.lowercased()
        })
        var counter = 1

        while true {
            let numericSuffix = counter == 1 ? "" : "-\(counter)"
            let alternateName = fileExtension.isEmpty
                ? "\(stem)-sync-\(snapshotSuffix)\(numericSuffix)"
                : "\(stem)-sync-\(snapshotSuffix)\(numericSuffix).\(fileExtension)"
            let candidate = directory.isEmpty ? alternateName : "\(directory)/\(alternateName)"
            let canonicalCandidate = candidate.precomposedStringWithCanonicalMapping.lowercased()
            if !canonicalOccupiedPaths.contains(canonicalCandidate) {
                return candidate
            }
            counter += 1
        }
    }

    private static func validateForResolution(_ manifest: SaveSyncSnapshotManifest) throws {
        guard manifest.schemaVersion == SaveSyncSnapshotManifest.schemaVersion else {
            throw SaveSyncError.unsupportedManifestVersion(manifest.schemaVersion)
        }
        try rejectDuplicatePaths(in: manifest.files)
        var totalByteCount: Int64 = 0
        for file in manifest.files {
            let path = file.relativePath
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            let hasControlCharacter = path.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0)
            }
            guard !path.isEmpty,
                  !path.hasPrefix("/"),
                  !path.contains("\\"),
                  !hasControlCharacter,
                  components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  components.joined(separator: "/") == path else {
                throw SaveSyncError.invalidRelativePath(path)
            }
            guard file.byteCount >= 0,
                  file.sha256.utf8.count == 64,
                  file.sha256.utf8.allSatisfy({
                      ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102)
                  }) else {
                throw SaveSyncError.metadataMismatch(path)
            }
            let (newTotal, overflow) = totalByteCount.addingReportingOverflow(file.byteCount)
            guard !overflow else {
                throw SaveSyncError.metadataMismatch("manifest.totalByteCount")
            }
            totalByteCount = newTotal
        }
        guard totalByteCount == manifest.totalByteCount else {
            throw SaveSyncError.metadataMismatch("manifest.totalByteCount")
        }
    }

    private static func rejectDuplicatePaths(in files: [SaveSyncFileEntry]) throws {
        var paths = Set<String>()
        for file in files {
            let canonicalPath = file.relativePath.precomposedStringWithCanonicalMapping.lowercased()
            guard paths.insert(canonicalPath).inserted else {
                throw SaveSyncError.duplicateRelativePath(file.relativePath)
            }
        }
    }
}

/// Minimal provider abstraction. A future CloudKit implementation can conform
/// without changing the authenticated package format.
public protocol SaveSyncPackageTransport: Sendable {
    func store(package: Data, id: UUID) throws
    func load(id: UUID) throws -> Data
    func listPackageIDs() throws -> [UUID]
}

/// Local-folder transport for development, export, and deterministic tests.
/// It does not imply iCloud availability or successful cross-device delivery.
public struct LocalFolderSaveSyncTransport: SaveSyncPackageTransport, Sendable {
    public static let fileExtension = "rpgmrsync"

    public let rootDirectory: URL
    public let maximumPackageByteCount: Int

    public init(
        rootDirectory: URL,
        maximumPackageByteCount: Int = SaveSyncPackageLimits().maximumPackageByteCount
    ) throws {
        guard maximumPackageByteCount > 0 else { throw SaveSyncError.invalidLimits }
        self.rootDirectory = rootDirectory.standardizedFileURL
        self.maximumPackageByteCount = maximumPackageByteCount
        try prepareRootDirectory()
    }

    public func store(package: Data, id: UUID) throws {
        guard !package.isEmpty, package.count <= maximumPackageByteCount else {
            throw SaveSyncError.packageTooLarge
        }
        try prepareRootDirectory()
        let destination = packageURL(for: id)
        if FileManager.default.fileExists(atPath: destination.path) {
            let existing = try readValidatedPackage(at: destination, id: id)
            guard existing == package else {
                throw SaveSyncError.transportObjectCollision(id)
            }
            return
        }
        let temporary = rootDirectory.appendingPathComponent(
            ".save-sync-\(UUID().uuidString.lowercased()).tmp",
            isDirectory: false
        )
        defer { try? FileManager.default.removeItem(at: temporary) }
        try package.write(to: temporary, options: [.atomic])
        do {
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch CocoaError.fileWriteFileExists {
            let existing = try readValidatedPackage(at: destination, id: id)
            guard existing == package else {
                throw SaveSyncError.transportObjectCollision(id)
            }
        }
    }

    public func load(id: UUID) throws -> Data {
        try prepareRootDirectory()
        let source = packageURL(for: id)
        guard FileManager.default.isReadableFile(atPath: source.path) else {
            throw SaveSyncError.transportObjectMissing(id)
        }
        return try readValidatedPackage(at: source, id: id)
    }

    public func listPackageIDs() throws -> [UUID] {
        try prepareRootDirectory()
        return try FileManager.default.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).compactMap { url in
            guard url.pathExtension.lowercased() == Self.fileExtension,
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true else {
                return nil
            }
            return UUID(uuidString: url.deletingPathExtension().lastPathComponent)
        }.sorted { $0.uuidString < $1.uuidString }
    }

    private func packageURL(for id: UUID) -> URL {
        rootDirectory.appendingPathComponent(
            "\(id.uuidString.lowercased()).\(Self.fileExtension)",
            isDirectory: false
        )
    }

    private func readValidatedPackage(at source: URL, id: UUID) throws -> Data {
        // Check the directory entry before allocating, then open the exact inode
        // without following symlinks and verify it again after the bounded read.
        let values: URLResourceValues
        do {
            values = try source.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
            ])
        } catch {
            throw SaveSyncError.transportObjectMissing(id)
        }
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw SaveSyncError.transportObjectMissing(id)
        }
        guard let resourceSize = values.fileSize,
              resourceSize > 0,
              resourceSize <= maximumPackageByteCount else {
            throw SaveSyncError.packageTooLarge
        }

        let descriptor = Darwin.open(source.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw SaveSyncError.transportObjectMissing(id)
        }
        defer { Darwin.close(descriptor) }

        var before = stat()
        guard fstat(descriptor, &before) == 0,
              before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw SaveSyncError.transportObjectMissing(id)
        }
        let byteCount = Int64(before.st_size)
        guard byteCount > 0,
              byteCount <= Int64(maximumPackageByteCount),
              let capacity = Int(exactly: byteCount) else {
            throw SaveSyncError.packageTooLarge
        }

        var package = Data()
        package.reserveCapacity(capacity)
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while true {
            let bytesRead = buffer.withUnsafeMutableBytes { rawBuffer -> Int in
                Darwin.read(descriptor, rawBuffer.baseAddress, rawBuffer.count)
            }
            if bytesRead == 0 { break }
            if bytesRead < 0 {
                if errno == EINTR { continue }
                throw SaveSyncError.malformedPackage
            }
            guard package.count <= capacity - bytesRead else {
                throw SaveSyncError.packageTooLarge
            }
            package.append(contentsOf: buffer.prefix(bytesRead))
        }

        var after = stat()
        guard fstat(descriptor, &after) == 0,
              package.count == capacity,
              before.st_dev == after.st_dev,
              before.st_ino == after.st_ino,
              before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else {
            throw SaveSyncError.malformedPackage
        }
        return package
    }

    private func prepareRootDirectory() throws {
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: rootDirectory.path) {
            try fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        }
        let values = try rootDirectory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw SaveSyncError.invalidSavesDirectory
        }
    }
}

/// Async transport used by remote providers. Keeping it separate from the
/// synchronous local transport prevents accidental blocking on CloudKit calls.
public protocol AsyncSaveSyncPackageTransport: Sendable {
    func store(
        package: Data,
        id: UUID,
        gameIdentity: GameContentIdentity,
        createdAt: Date
    ) async throws
    func load(id: UUID) async throws -> Data
    func listPackageIDs() async throws -> [UUID]
}

/// A 256-bit key shared only through the user's end-to-end encrypted iCloud
/// Keychain. CloudKit receives the already encrypted package, never this key.
public struct ICloudKeychainSaveSyncKeyStore: Sendable {
    public static let service = "com.alvarito.fgplay2.save-sync"
    public static let account = "package-encryption-key-v1"
    private static let candidateAccount = "package-encryption-candidate-v1"
    public static let accessGroup = "LW2LT28Z7R.com.alvarito.fgplay2.shared"

    public init() {}

    fileprivate func loadExistingKey() throws -> SymmetricKey? {
        guard let data = try loadKeyData(query: synchronizedQuery) else { return nil }
        return try validatedKey(from: data)
    }

    /// A first-device candidate is kept in the local data-protection Keychain
    /// until CloudKit has atomically elected its fingerprint. This avoids both
    /// losing the winning key after a transient SecItemAdd failure and syncing
    /// a losing candidate to other devices.
    fileprivate func loadOrCreateLocalCandidateData() throws -> Data {
        if let data = try loadKeyData(query: candidateQuery) {
            _ = try validatedKey(from: data)
            return data
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        let randomStatus = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard randomStatus == errSecSuccess else {
            throw SaveSyncError.keychainFailure(randomStatus)
        }
        let keyData = Data(bytes)
        var query = candidateQuery
        query[kSecValueData] = keyData
        query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(query as CFDictionary, nil)
        if addStatus == errSecDuplicateItem,
           let racedData = try loadKeyData(query: candidateQuery) {
            _ = try validatedKey(from: racedData)
            return racedData
        }
        guard addStatus == errSecSuccess else {
            throw SaveSyncError.keychainFailure(addStatus)
        }
        return keyData
    }

    fileprivate func promoteCandidateToSynchronizedKey(_ candidate: Data) throws -> SymmetricKey {
        _ = try validatedKey(from: candidate)
        if let existing = try loadExistingKey() { return existing }
        var query = synchronizedQuery
        query[kSecValueData] = candidate
        query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem, let existing = try loadExistingKey() {
            return existing
        }
        guard status == errSecSuccess else { throw SaveSyncError.keychainFailure(status) }
        return SymmetricKey(data: candidate)
    }

    fileprivate func discardLocalCandidate() throws {
        let status = SecItemDelete(candidateQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SaveSyncError.keychainFailure(status)
        }
    }

    private var commonQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.service,
            kSecAttrAccessGroup: Self.accessGroup,
            kSecUseDataProtectionKeychain: kCFBooleanTrue as Any,
        ]
    }

    private var synchronizedQuery: [CFString: Any] {
        var query = commonQuery
        query[kSecAttrAccount] = Self.account
        query[kSecAttrSynchronizable] = kCFBooleanTrue
        return query
    }

    private var candidateQuery: [CFString: Any] {
        var query = commonQuery
        query[kSecAttrAccount] = Self.candidateAccount
        query[kSecAttrSynchronizable] = kCFBooleanFalse
        return query
    }

    private func loadKeyData(query baseQuery: [CFString: Any]) throws -> Data? {
        var query = baseQuery
        query[kSecReturnData] = kCFBooleanTrue
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw SaveSyncError.keychainFailure(status)
        }
        guard let data = result as? Data else {
            throw SaveSyncError.invalidEncryptionKey
        }
        return data
    }

    private func validatedKey(from data: Data) throws -> SymmetricKey {
        guard data.count == 32 else { throw SaveSyncError.invalidEncryptionKey }
        return SymmetricKey(data: data)
    }
}

public struct CloudKitSaveSyncRecord: Hashable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let byteCount: Int
    public let sha256: String
    public let gameIdentity: GameContentIdentity

    public init(
        id: UUID,
        createdAt: Date,
        byteCount: Int,
        sha256: String,
        gameIdentity: GameContentIdentity
    ) {
        self.id = id
        self.createdAt = createdAt
        self.byteCount = byteCount
        self.sha256 = sha256
        self.gameIdentity = gameIdentity
    }
}

public struct CloudSnapshotRetentionPlan: Equatable, Sendable {
    public let retainedIDs: [UUID]
    public let deletedIDs: [UUID]

    public init(retainedIDs: [UUID], deletedIDs: [UUID]) {
        self.retainedIDs = retainedIDs
        self.deletedIDs = deletedIDs
    }
}

/// `CKContainer(identifier:)` can raise an Objective-C exception (not a Swift
/// error) when a build lacks its CloudKit entitlement. Verify the immutable
/// code-signing entitlements before constructing any CloudKit object so local,
/// test and mis-provisioned builds fail closed instead of terminating the app.
public enum CloudKitSaveSyncAvailability {
    public static var hasRequiredEntitlements: Bool {
        #if os(macOS)
        // A library moved elsewhere (AppPaths' RPGMR_APP_SUPPORT_ROOT, used by
        // test runs) is not the player's: it never uploads to or restores from
        // their iCloud.
        if ProcessInfo.processInfo.environment["RPGMR_APP_SUPPORT_ROOT"]?.isEmpty == false {
            return false
        }
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let containerKey = "com.apple.developer.icloud-container-identifiers" as CFString
        let groupKey = "keychain-access-groups" as CFString
        guard let containers = SecTaskCopyValueForEntitlement(task, containerKey, nil) as? [String],
              containers.contains(CloudKitSaveSyncTransport.containerIdentifier),
              let groups = SecTaskCopyValueForEntitlement(task, groupKey, nil) as? [String],
              groups.contains(ICloudKeychainSaveSyncKeyStore.accessGroup) else {
            return false
        }
        return true
        #else
        if let entitlements = embeddedProvisioningEntitlements(),
           provisioningEntitlementsAllowCloudSync(entitlements) {
            return true
        }
        #if !DEBUG
        // App Store and TestFlight remove embedded.mobileprovision. Their
        // signed receipt lives at the standard bundle-relative location; the
        // mirrored identifiers keep an unrelated distribution build from
        // enabling this CloudKit container accidentally.
        let receipt = Bundle.main.bundleURL
            .appendingPathComponent("_MASReceipt", isDirectory: true)
            .appendingPathComponent("receipt", isDirectory: false)
        if FileManager.default.fileExists(atPath: receipt.path),
           Bundle.main.object(forInfoDictionaryKey: "RPGMRCloudKitContainerIdentifier") as? String
                == CloudKitSaveSyncTransport.containerIdentifier,
           Bundle.main.object(forInfoDictionaryKey: "RPGMRCloudKeychainAccessGroup") as? String
                == ICloudKeychainSaveSyncKeyStore.accessGroup {
            return true
        }
        #endif
        return false
        #endif
    }

    #if !os(macOS)
    private static func provisioningEntitlementsAllowCloudSync(
        _ entitlements: [String: Any]
    ) -> Bool {
        guard
              let containers = entitlements[
                "com.apple.developer.icloud-container-identifiers"
              ] as? [String],
              containers.contains(CloudKitSaveSyncTransport.containerIdentifier),
              let groups = entitlements["keychain-access-groups"] as? [String],
              groups.contains(where: {
                  entitlementValue($0, allows: ICloudKeychainSaveSyncKeyStore.accessGroup)
              }) else {
            return false
        }
        return true
    }

    /// Development and ad-hoc device builds carry the signed provisioning
    /// payload inside the app. Reading its plist is safe and avoids invoking
    /// CKContainer in unsigned simulator builds. Store/TestFlight releases use
    /// the separately gated signed-receipt path above.
    private static func embeddedProvisioningEntitlements() -> [String: Any]? {
        guard let profileURL = Bundle.main.url(
            forResource: "embedded",
            withExtension: "mobileprovision"
        ),
        let data = try? Data(contentsOf: profileURL, options: .mappedIfSafe),
        let xmlStart = data.range(of: Data("<?xml".utf8))?.lowerBound,
        let plistEndRange = data.range(of: Data("</plist>".utf8), options: .backwards) else {
            return nil
        }
        let end = plistEndRange.upperBound
        guard xmlStart < end,
              let object = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: xmlStart..<end),
                options: [],
                format: nil
              ),
              let profile = object as? [String: Any] else {
            return nil
        }
        return profile["Entitlements"] as? [String: Any]
    }

    private static func entitlementValue(_ provisioned: String, allows required: String) -> Bool {
        if provisioned == required { return true }
        guard provisioned.hasSuffix(".*") else { return false }
        return required.hasPrefix(String(provisioned.dropLast()))
    }
    #endif
}

/// Private-database CloudKit transport. Every object is content-addressed by
/// metadata as well as its UUID so truncated or replaced CKAssets are rejected.
public actor CloudKitSaveSyncTransport: AsyncSaveSyncPackageTransport {
    public static let containerIdentifier = "iCloud.com.alvarito.fgplay2"
    public static let zoneName = "RPGMakerRunnerSaveSync"
    public static let recordType = "RPGMRSaveSnapshot"
    public static let keyAnchorRecordType = "RPGMRSaveSyncKeyAnchor"
    public static let retentionIndexRecordType = "RPGMRSaveRetentionIndex"
    public static let maximumSnapshotsPerGame = 8

    private enum Field {
        static let package = "package"
        static let byteCount = "byteCount"
        static let sha256 = "sha256"
        static let schemaVersion = "schemaVersion"
        static let createdAt = "createdAt"
        static let identitySchemaVersion = "identitySchemaVersion"
        static let identityAlgorithm = "identityAlgorithm"
        static let identityEngine = "identityEngine"
        static let identityDigest = "identityDigest"
    }

    private enum KeyAnchorField {
        static let fingerprint = "fingerprint"
        static let schemaVersion = "schemaVersion"
    }

    private enum RetentionIndexField {
        static let schemaVersion = "schemaVersion"
        static let snapshotIDs = "snapshotIDs"
        static let identitySchemaVersion = "identitySchemaVersion"
        static let identityAlgorithm = "identityAlgorithm"
        static let identityEngine = "identityEngine"
        static let identityDigest = "identityDigest"
    }

    private let container: CKContainer
    private let database: CKDatabase
    private let zoneID: CKRecordZone.ID
    private let maximumPackageByteCount: Int
    private var zoneIsReady = false

    public init(
        containerIdentifier: String = CloudKitSaveSyncTransport.containerIdentifier,
        maximumPackageByteCount: Int = SaveSyncPackageLimits().maximumPackageByteCount
    ) throws {
        guard maximumPackageByteCount > 0 else { throw SaveSyncError.invalidLimits }
        guard CloudKitSaveSyncAvailability.hasRequiredEntitlements else {
            throw SaveSyncError.cloudCapabilityUnavailable
        }
        let container = CKContainer(identifier: containerIdentifier)
        self.container = container
        self.database = container.privateCloudDatabase
        self.zoneID = CKRecordZone.ID(
            zoneName: Self.zoneName,
            ownerName: CKCurrentUserDefaultName
        )
        self.maximumPackageByteCount = maximumPackageByteCount
    }

    public func accountIsAvailable() async throws -> Bool {
        try await container.accountStatus() == .available
    }

    /// Atomically elects the fingerprint for the end-to-end encryption key.
    /// The key itself remains exclusively in iCloud Keychain. A caller without
    /// an existing key may create this anchor only when no snapshots exist.
    public func claimOrReadKeyFingerprint(
        candidateFingerprint: String,
        allowCreation: Bool
    ) async throws -> String {
        guard Self.isSHA256(candidateFingerprint) else {
            throw SaveSyncError.invalidEncryptionKey
        }
        try await requireAvailableAccount()
        try await ensureZone()
        if let existing = try await existingKeyAnchorFingerprint() {
            return existing
        }
        guard allowCreation else { throw SaveSyncError.cloudKeyNotSynchronized }

        let recordID = keyAnchorRecordID
        let record = CKRecord(recordType: Self.keyAnchorRecordType, recordID: recordID)
        record[KeyAnchorField.fingerprint] = candidateFingerprint.lowercased() as CKRecordValue
        record[KeyAnchorField.schemaVersion] = NSNumber(value: 1)
        do {
            let result = try await database.modifyRecords(
                saving: [record],
                deleting: [],
                savePolicy: .ifServerRecordUnchanged,
                atomically: true
            )
            guard let saveResult = result.saveResults[recordID] else {
                throw SaveSyncError.cloudKeyNotSynchronized
            }
            _ = try saveResult.get()
            return candidateFingerprint.lowercased()
        } catch {
            if let elected = try? await existingKeyAnchorFingerprint() {
                return elected
            }
            throw error
        }
    }

    public func store(
        package: Data,
        id: UUID,
        gameIdentity: GameContentIdentity,
        createdAt: Date
    ) async throws {
        guard !package.isEmpty, package.count <= maximumPackageByteCount else {
            throw SaveSyncError.packageTooLarge
        }
        try Self.validate(gameIdentity)
        try await requireAvailableAccount()
        try await ensureZone()

        let expectedHash = Self.sha256(package)
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rpgmr-cloudkit-\(UUID().uuidString.lowercased())",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let assetURL = temporaryDirectory.appendingPathComponent("snapshot.rpgmrsync")
        try package.write(to: assetURL, options: [.atomic])

        let recordID = cloudRecordID(for: id)
        var lastConflict: Error?
        for attempt in 0..<6 {
            do {
                let existingSnapshot = try await existingRecord(id: id)
                if let existingSnapshot {
                    let info = try metadata(from: existingSnapshot)
                    guard info.byteCount == package.count,
                          info.sha256 == expectedHash,
                          info.gameIdentity == gameIdentity else {
                        throw SaveSyncError.transportObjectCollision(id)
                    }
                }

                // The deterministic index is the optimistic-lock record for
                // one game lineage. Saving it with its change tag serializes
                // Mac/iPhone/iPad writers; the snapshot insertion, index
                // update and overflow deletions then commit as one batch.
                let existingIndex = try await existingRetentionIndex(for: gameIdentity)
                let existingOrder = try existingIndex.map {
                    try retentionSnapshotIDs(from: $0, expectedIdentity: gameIdentity)
                } ?? []
                let records = try await reconciledRetentionRecords(
                    try await listRecords(),
                    matching: gameIdentity,
                    indexedIDs: existingIndex == nil ? nil : Set(existingOrder)
                )
                let plan = CloudKitSaveSyncClient.retentionPlan(
                    in: records,
                    matching: gameIdentity,
                    existingOrder: existingOrder,
                    inserting: id,
                    limit: Self.maximumSnapshotsPerGame,
                    includesUnindexedRecords: true
                )
                let indexRecord = existingIndex ?? CKRecord(
                    recordType: Self.retentionIndexRecordType,
                    recordID: retentionIndexRecordID(for: gameIdentity)
                )
                configureRetentionIndex(
                    indexRecord,
                    snapshotIDs: plan.retainedIDs,
                    gameIdentity: gameIdentity
                )

                var recordsToSave = [indexRecord]
                if existingSnapshot == nil {
                    recordsToSave.append(snapshotRecord(
                        recordID: recordID,
                        assetURL: assetURL,
                        byteCount: package.count,
                        sha256: expectedHash,
                        gameIdentity: gameIdentity,
                        createdAt: createdAt
                    ))
                }
                let recordIDsToDelete = try await verifiedRecordIDsToDelete(
                    plan.deletedIDs,
                    expectedIdentity: gameIdentity
                )
                let result = try await database.modifyRecords(
                    saving: recordsToSave,
                    deleting: recordIDsToDelete,
                    savePolicy: .ifServerRecordUnchanged,
                    atomically: true
                )
                for savedRecord in recordsToSave {
                    guard let saveResult = result.saveResults[savedRecord.recordID] else {
                        throw SaveSyncError.cloudRecordInvalid(id)
                    }
                    _ = try saveResult.get()
                }
                for deletedRecordID in recordIDsToDelete {
                    guard let deleteResult = result.deleteResults[deletedRecordID] else {
                        throw SaveSyncError.cloudRecordInvalid(id)
                    }
                    _ = try deleteResult.get()
                }
                return
            } catch {
                // A lost response after an atomic commit must not turn a
                // confirmed upload into a false failure or duplicate retry.
                if let existing = try? await existingRecord(id: id),
                   let info = try? metadata(from: existing),
                   info.byteCount == package.count,
                   info.sha256 == expectedHash,
                   info.gameIdentity == gameIdentity,
                   let index = try? await existingRetentionIndex(for: gameIdentity),
                   let indexedIDs = try? retentionSnapshotIDs(
                       from: index,
                       expectedIdentity: gameIdentity
                   ),
                   indexedIDs.contains(id),
                   indexedIDs.count <= Self.maximumSnapshotsPerGame {
                    return
                }
                guard attempt < 5, Self.isRetryableRetentionConflict(error) else {
                    throw error
                }
                lastConflict = error
                await Task.yield()
            }
        }
        throw lastConflict ?? SaveSyncError.cloudRecordInvalid(id)
    }

    public func load(id: UUID) async throws -> Data {
        try await requireAvailableAccount()
        try await ensureZone()
        guard let record = try await existingRecord(id: id) else {
            throw SaveSyncError.transportObjectMissing(id)
        }
        let info = try metadata(from: record)
        guard let asset = record[Field.package] as? CKAsset,
              let assetURL = asset.fileURL else {
            throw SaveSyncError.cloudRecordInvalid(id)
        }
        let package = try Self.readValidatedAsset(
            at: assetURL,
            expectedByteCount: info.byteCount,
            maximumByteCount: maximumPackageByteCount,
            id: id
        )
        guard Self.sha256(package) == info.sha256 else {
            throw SaveSyncError.cloudRecordInvalid(id)
        }
        return package
    }

    /// Removes one encrypted snapshot from the user's private database. The
    /// operation is idempotent so two devices pruning the same oldest record
    /// cannot turn a successful retention pass into a false sync failure.
    public func delete(
        id: UUID,
        gameIdentity: GameContentIdentity
    ) async throws {
        try Self.validate(gameIdentity)
        try await requireAvailableAccount()
        try await ensureZone()
        var lastConflict: Error?

        for attempt in 0..<6 {
            do {
                let existingSnapshot = try await existingRecord(id: id)
                if let existingSnapshot,
                   try metadata(from: existingSnapshot).gameIdentity != gameIdentity {
                    throw SaveSyncError.identityMismatch
                }
                let existingIndex = try await existingRetentionIndex(for: gameIdentity)
                if existingSnapshot == nil, existingIndex == nil { return }

                let existingOrder = try existingIndex.map {
                    try retentionSnapshotIDs(from: $0, expectedIdentity: gameIdentity)
                        .filter { $0 != id }
                } ?? []
                let records = try await reconciledRetentionRecords(
                    (try await listRecords()).filter { $0.id != id },
                    matching: gameIdentity,
                    indexedIDs: existingIndex == nil ? nil : Set(existingOrder)
                )
                let plan = CloudKitSaveSyncClient.retentionPlan(
                    in: records,
                    matching: gameIdentity,
                    existingOrder: existingOrder,
                    inserting: nil,
                    limit: Self.maximumSnapshotsPerGame,
                    includesUnindexedRecords: true
                )
                let indexRecord = existingIndex ?? CKRecord(
                    recordType: Self.retentionIndexRecordType,
                    recordID: retentionIndexRecordID(for: gameIdentity)
                )
                configureRetentionIndex(
                    indexRecord,
                    snapshotIDs: plan.retainedIDs,
                    gameIdentity: gameIdentity
                )
                let deletionIDs = (existingSnapshot == nil ? [] : [id]) + plan.deletedIDs
                let deletedRecordIDs = try await verifiedRecordIDsToDelete(
                    deletionIDs,
                    expectedIdentity: gameIdentity
                )
                let result = try await database.modifyRecords(
                    saving: [indexRecord],
                    deleting: deletedRecordIDs,
                    savePolicy: .ifServerRecordUnchanged,
                    atomically: true
                )
                guard let saveResult = result.saveResults[indexRecord.recordID] else {
                    throw SaveSyncError.cloudRecordInvalid(id)
                }
                _ = try saveResult.get()
                for deletedRecordID in deletedRecordIDs {
                    guard let deleteResult = result.deleteResults[deletedRecordID] else {
                        throw SaveSyncError.cloudRecordInvalid(id)
                    }
                    _ = try deleteResult.get()
                }
                return
            } catch {
                // If the response was lost, confirm both halves of the desired
                // atomic state before reporting a false failure.
                do {
                    if try await existingRecord(id: id) == nil {
                        guard let index = try await existingRetentionIndex(for: gameIdentity) else {
                            return
                        }
                        let indexedIDs = try retentionSnapshotIDs(
                            from: index,
                            expectedIdentity: gameIdentity
                        )
                        if !indexedIDs.contains(id) { return }
                    }
                } catch {
                    // A failed confirmation fetch is not evidence that the
                    // destructive operation committed; retry/propagate the
                    // original CloudKit result instead.
                }
                guard attempt < 5, Self.isRetryableRetentionConflict(error) else {
                    throw error
                }
                lastConflict = error
                await Task.yield()
            }
        }
        throw lastConflict ?? SaveSyncError.cloudRecordInvalid(id)
    }

    public func listPackageIDs() async throws -> [UUID] {
        try await listRecords().map(\.id)
    }

    public func listRecords() async throws -> [CloudKitSaveSyncRecord] {
        try await requireAvailableAccount()
        try await ensureZone()
        let desiredKeys = [
            Field.byteCount, Field.sha256, Field.schemaVersion, Field.createdAt,
            Field.identitySchemaVersion, Field.identityAlgorithm,
            Field.identityEngine, Field.identityDigest,
        ]
        // A CKQuery requires server-side indexes, even for TRUE predicates in
        // a private custom zone. Enumerating the zone change stream works in a
        // brand-new Development container and in Production without making
        // recordName queryable, and it also discovers the fixed key anchor.
        var token: CKServerChangeToken?
        var recordsByID: [CKRecord.ID: CKRecord] = [:]
        var moreComing = true
        while moreComing {
            let page = try await database.recordZoneChanges(
                inZoneWith: zoneID,
                since: token,
                desiredKeys: desiredKeys,
                resultsLimit: 200
            )
            for (recordID, result) in page.modificationResultsByID {
                let record = try result.get().record
                guard record.recordID == recordID else {
                    throw SaveSyncError.malformedPackage
                }
                if record.recordType == Self.recordType {
                    recordsByID[recordID] = record
                }
            }
            for deletion in page.deletions where deletion.recordType == Self.recordType {
                recordsByID.removeValue(forKey: deletion.recordID)
            }
            token = page.changeToken
            moreComing = page.moreComing
        }
        var records: [CloudKitSaveSyncRecord] = []
        for (recordID, record) in recordsByID {
            records.append(contentsOf: try validatedMetadata(
                from: [(recordID, .success(record))]
            ))
        }
        return records.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func requireAvailableAccount() async throws {
        guard try await accountIsAvailable() else {
            throw SaveSyncError.cloudAccountUnavailable
        }
    }

    private func ensureZone() async throws {
        guard !zoneIsReady else { return }
        let zones = try await database.recordZones(for: [zoneID])
        if let result = zones[zoneID], (try? result.get()) != nil {
            zoneIsReady = true
            return
        }
        let result = try await database.modifyRecordZones(
            saving: [CKRecordZone(zoneID: zoneID)],
            deleting: []
        )
        guard let saveResult = result.saveResults[zoneID] else {
            throw SaveSyncError.cloudAccountUnavailable
        }
        _ = try saveResult.get()
        zoneIsReady = true
    }

    private func existingRecord(id: UUID) async throws -> CKRecord? {
        let recordID = cloudRecordID(for: id)
        let results = try await database.records(for: [recordID])
        guard let result = results[recordID] else { return nil }
        do {
            return try result.get()
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    private func existingRetentionIndex(
        for gameIdentity: GameContentIdentity
    ) async throws -> CKRecord? {
        let recordID = retentionIndexRecordID(for: gameIdentity)
        let results = try await database.records(for: [recordID])
        guard let result = results[recordID] else { return nil }
        do {
            let record = try result.get()
            guard record.recordID == recordID,
                  record.recordType == Self.retentionIndexRecordType else {
                throw SaveSyncError.malformedPackage
            }
            _ = try retentionSnapshotIDs(from: record, expectedIdentity: gameIdentity)
            return record
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    private var keyAnchorRecordID: CKRecord.ID {
        CKRecord.ID(recordName: "save-sync-key-anchor-v1", zoneID: zoneID)
    }

    private func existingKeyAnchorFingerprint() async throws -> String? {
        let recordID = keyAnchorRecordID
        let results = try await database.records(for: [recordID])
        guard let result = results[recordID] else { return nil }
        let record: CKRecord
        do {
            record = try result.get()
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
        guard record.recordID == recordID,
              record.recordType == Self.keyAnchorRecordType,
              let schema = record[KeyAnchorField.schemaVersion] as? NSNumber,
              schema.intValue == 1,
              let fingerprint = record[KeyAnchorField.fingerprint] as? String,
              Self.isSHA256(fingerprint) else {
            throw SaveSyncError.cloudKeyMismatch
        }
        return fingerprint.lowercased()
    }

    private func cloudRecordID(for id: UUID) -> CKRecord.ID {
        CKRecord.ID(recordName: id.uuidString.lowercased(), zoneID: zoneID)
    }

    private func retentionIndexRecordID(
        for gameIdentity: GameContentIdentity
    ) -> CKRecord.ID {
        let material = [
            String(gameIdentity.schemaVersion),
            gameIdentity.algorithm,
            gameIdentity.engine.rawValue,
            gameIdentity.digest.lowercased(),
        ].joined(separator: "|")
        let digest = Self.sha256(Data(material.utf8))
        return CKRecord.ID(recordName: "retention-v1-\(digest)", zoneID: zoneID)
    }

    private func retentionSnapshotIDs(
        from record: CKRecord,
        expectedIdentity: GameContentIdentity
    ) throws -> [UUID] {
        guard let schema = record[RetentionIndexField.schemaVersion] as? NSNumber,
              schema.intValue == 1,
              let identitySchema = record[RetentionIndexField.identitySchemaVersion] as? NSNumber,
              identitySchema.intValue == expectedIdentity.schemaVersion,
              let algorithm = record[RetentionIndexField.identityAlgorithm] as? String,
              algorithm == expectedIdentity.algorithm,
              let engine = record[RetentionIndexField.identityEngine] as? String,
              engine == expectedIdentity.engine.rawValue,
              let digest = record[RetentionIndexField.identityDigest] as? String,
              digest.caseInsensitiveCompare(expectedIdentity.digest) == .orderedSame,
              let rawIDs = record[RetentionIndexField.snapshotIDs] as? [String] else {
            throw SaveSyncError.malformedPackage
        }
        let ids = try rawIDs.map { value -> UUID in
            guard let id = UUID(uuidString: value) else {
                throw SaveSyncError.malformedPackage
            }
            return id
        }
        guard ids.count <= Self.maximumSnapshotsPerGame,
              Set(ids).count == ids.count else {
            throw SaveSyncError.malformedPackage
        }
        return ids
    }

    private func configureRetentionIndex(
        _ record: CKRecord,
        snapshotIDs: [UUID],
        gameIdentity: GameContentIdentity
    ) {
        record[RetentionIndexField.schemaVersion] = NSNumber(value: 1)
        record[RetentionIndexField.snapshotIDs] = snapshotIDs.map {
            $0.uuidString.lowercased()
        } as CKRecordValue
        record[RetentionIndexField.identitySchemaVersion] = NSNumber(
            value: gameIdentity.schemaVersion
        )
        record[RetentionIndexField.identityAlgorithm] = gameIdentity.algorithm as CKRecordValue
        record[RetentionIndexField.identityEngine] = gameIdentity.engine.rawValue as CKRecordValue
        record[RetentionIndexField.identityDigest] = gameIdentity.digest.lowercased() as CKRecordValue
    }

    private func snapshotRecord(
        recordID: CKRecord.ID,
        assetURL: URL,
        byteCount: Int,
        sha256: String,
        gameIdentity: GameContentIdentity,
        createdAt: Date
    ) -> CKRecord {
        let record = CKRecord(recordType: Self.recordType, recordID: recordID)
        record[Field.package] = CKAsset(fileURL: assetURL)
        record[Field.byteCount] = NSNumber(value: byteCount)
        record[Field.sha256] = sha256 as CKRecordValue
        record[Field.schemaVersion] = NSNumber(value: SaveSyncPackageCodec.schemaVersion)
        record[Field.createdAt] = createdAt as CKRecordValue
        record[Field.identitySchemaVersion] = NSNumber(value: gameIdentity.schemaVersion)
        record[Field.identityAlgorithm] = gameIdentity.algorithm as CKRecordValue
        record[Field.identityEngine] = gameIdentity.engine.rawValue as CKRecordValue
        record[Field.identityDigest] = gameIdentity.digest.lowercased() as CKRecordValue
        return record
    }

    private func verifiedRecordIDsToDelete(
        _ ids: [UUID],
        expectedIdentity: GameContentIdentity
    ) async throws -> [CKRecord.ID] {
        var seen = Set<UUID>()
        var verified: [CKRecord.ID] = []
        for id in ids where seen.insert(id).inserted {
            guard let record = try await existingRecord(id: id) else { continue }
            guard try metadata(from: record).gameIdentity == expectedIdentity else {
                throw SaveSyncError.identityMismatch
            }
            verified.append(record.recordID)
        }
        return verified
    }

    /// Reconciles snapshots created by clients predating the retention index.
    /// Zone change streams can also briefly contain a deleted record, so every
    /// matching unindexed UUID is fetched directly before it can be adopted or
    /// pruned. A failed fetch is propagated; only a confirmed missing record is
    /// omitted as a stale tombstone.
    private func reconciledRetentionRecords(
        _ records: [CloudKitSaveSyncRecord],
        matching gameIdentity: GameContentIdentity,
        indexedIDs: Set<UUID>?
    ) async throws -> [CloudKitSaveSyncRecord] {
        guard let indexedIDs else { return records }

        var reconciled: [CloudKitSaveSyncRecord] = []
        reconciled.reserveCapacity(records.count)
        for record in records {
            guard record.gameIdentity == gameIdentity,
                  !indexedIDs.contains(record.id) else {
                reconciled.append(record)
                continue
            }
            guard let currentRecord = try await existingRecord(id: record.id) else {
                continue
            }
            let currentMetadata = try metadata(from: currentRecord)
            guard currentMetadata.gameIdentity == gameIdentity else {
                throw SaveSyncError.identityMismatch
            }
            reconciled.append(currentMetadata)
        }
        return reconciled
    }

    private static func isRetryableRetentionConflict(_ error: Error) -> Bool {
        guard let cloudError = error as? CKError else { return false }
        switch cloudError.code {
        case .serverRecordChanged, .unknownItem, .batchRequestFailed:
            return true
        case .partialFailure:
            return cloudError.partialErrorsByItemID?.values.contains(where: {
                isRetryableRetentionConflict($0)
            }) == true
        default:
            return false
        }
    }

    private func validatedMetadata(
        from results: [(CKRecord.ID, Result<CKRecord, Error>)]
    ) throws -> [CloudKitSaveSyncRecord] {
        try results.map { recordID, result in
            let record = try result.get()
            guard record.recordID == recordID,
                  let id = UUID(uuidString: recordID.recordName) else {
                throw SaveSyncError.malformedPackage
            }
            let info = try metadata(from: record)
            return CloudKitSaveSyncRecord(
                id: id,
                createdAt: info.createdAt,
                byteCount: info.byteCount,
                sha256: info.sha256,
                gameIdentity: info.gameIdentity
            )
        }
    }

    private func metadata(from record: CKRecord) throws -> CloudKitSaveSyncRecord {
        guard let id = UUID(uuidString: record.recordID.recordName),
              let byteCountNumber = record[Field.byteCount] as? NSNumber,
              let byteCount = Int(exactly: byteCountNumber.int64Value),
              byteCount > 0,
              byteCount <= maximumPackageByteCount,
              let hash = record[Field.sha256] as? String,
              Self.isSHA256(hash),
              let schemaNumber = record[Field.schemaVersion] as? NSNumber,
              schemaNumber.intValue == SaveSyncPackageCodec.schemaVersion,
              let createdAt = record[Field.createdAt] as? Date,
              let identitySchemaNumber = record[Field.identitySchemaVersion] as? NSNumber,
              let identityAlgorithm = record[Field.identityAlgorithm] as? String,
              let identityEngineRaw = record[Field.identityEngine] as? String,
              let identityEngine = EngineKind(rawValue: identityEngineRaw),
              let identityDigest = record[Field.identityDigest] as? String else {
            let fallbackID = UUID(uuidString: record.recordID.recordName) ?? UUID()
            throw SaveSyncError.cloudRecordInvalid(fallbackID)
        }
        let identity = GameContentIdentity(
            schemaVersion: identitySchemaNumber.intValue,
            algorithm: identityAlgorithm,
            engine: identityEngine,
            digest: identityDigest.lowercased()
        )
        do {
            try Self.validate(identity)
        } catch {
            throw SaveSyncError.cloudRecordInvalid(id)
        }
        return CloudKitSaveSyncRecord(
            id: id,
            createdAt: createdAt,
            byteCount: byteCount,
            sha256: hash.lowercased(),
            gameIdentity: identity
        )
    }

    private static func readValidatedAsset(
        at url: URL,
        expectedByteCount: Int,
        maximumByteCount: Int,
        id: UUID
    ) throws -> Data {
        guard expectedByteCount > 0,
              expectedByteCount <= maximumByteCount else {
            throw SaveSyncError.cloudRecordInvalid(id)
        }
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
        ])
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              values.fileSize == expectedByteCount else {
            throw SaveSyncError.cloudRecordInvalid(id)
        }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw SaveSyncError.cloudRecordInvalid(id) }
        defer { Darwin.close(descriptor) }

        var before = stat()
        guard fstat(descriptor, &before) == 0,
              before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              before.st_size == expectedByteCount else {
            throw SaveSyncError.cloudRecordInvalid(id)
        }
        var data = Data()
        data.reserveCapacity(expectedByteCount)
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while true {
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                throw SaveSyncError.cloudRecordInvalid(id)
            }
            guard data.count <= expectedByteCount - count else {
                throw SaveSyncError.cloudRecordInvalid(id)
            }
            data.append(contentsOf: buffer.prefix(count))
        }
        var after = stat()
        guard data.count == expectedByteCount,
              fstat(descriptor, &after) == 0,
              before.st_dev == after.st_dev,
              before.st_ino == after.st_ino,
              before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else {
            throw SaveSyncError.cloudRecordInvalid(id)
        }
        return data
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102)
        }
    }


    private static func validate(_ identity: GameContentIdentity) throws {
        guard identity.schemaVersion == GameContentIdentity.schemaVersion else {
            throw SaveSyncError.unsupportedIdentityVersion(identity.schemaVersion)
        }
        guard identity.algorithm == GameContentIdentity.saveCompatibilityAlgorithm else {
            throw SaveSyncError.unsupportedAlgorithm(identity.algorithm)
        }
        guard isSHA256(identity.digest) else {
            throw SaveSyncError.malformedPackage
        }
    }
}

/// End-to-end path used by both apps: capture a stopped runtime, encrypt with
/// the synchronizable key, then persist only the ciphertext in private CloudKit.
public actor CloudKitSaveSyncClient {
    /// Cloud history is intentionally short: enough checkpoints to recover
    /// from a bad save without allowing automatic uploads to grow forever.
    public nonisolated static let maximumSnapshotsPerGame =
        CloudKitSaveSyncTransport.maximumSnapshotsPerGame

    private let keyStore: ICloudKeychainSaveSyncKeyStore
    private let transport: CloudKitSaveSyncTransport
    private let limits: SaveSyncPackageLimits

    public init(
        keyStore: ICloudKeychainSaveSyncKeyStore = .init(),
        transport: CloudKitSaveSyncTransport? = nil,
        limits: SaveSyncPackageLimits = .init()
    ) throws {
        self.keyStore = keyStore
        self.transport = try transport ?? CloudKitSaveSyncTransport(
            maximumPackageByteCount: limits.maximumPackageByteCount
        )
        self.limits = limits
    }

    public func accountIsAvailable() async throws -> Bool {
        try await transport.accountIsAvailable()
    }

    @discardableResult
    public func uploadSnapshot(
        fromSavesDirectory savesDirectory: URL,
        gameIdentity: GameContentIdentity,
        sourceState: SaveSyncSnapshotSourceState,
        conflictStrategy: SaveSyncConflictStrategy = .manualReview
    ) async throws -> SaveSyncSnapshotManifest {
        // Capture synchronously before the first suspension point. The caller's
        // runtime-stopped assertion therefore cannot go stale while CloudKit or
        // synchronizable Keychain resolves the elected encryption key.
        let captured = try SaveSyncPackageCodec.captureSnapshot(
            fromSavesDirectory: savesDirectory,
            gameIdentity: gameIdentity,
            sourceState: sourceState,
            conflictStrategy: conflictStrategy,
            limits: limits
        )
        guard !captured.manifest.files.isEmpty else {
            throw SaveSyncError.noSaveFiles
        }
        return try await uploadSnapshot(captured)
    }

    /// Uploads a snapshot captured before. Snapshots are only ever added: the ones
    /// other devices uploaded stay as they are.
    @discardableResult
    public func uploadSnapshot(
        _ captured: SaveSyncCapturedSnapshot
    ) async throws -> SaveSyncSnapshotManifest {
        let codec = try SaveSyncPackageCodec(
            key: try await resolvedEncryptionKey(),
            limits: limits
        )
        let encoded = try codec.encodeSnapshot(captured)
        try await transport.store(
            package: encoded.data,
            id: encoded.manifest.id,
            gameIdentity: encoded.manifest.gameIdentity,
            createdAt: encoded.manifest.createdAt
        )
        return encoded.manifest
    }

    public func listSnapshots(
        matching gameIdentity: GameContentIdentity? = nil
    ) async throws -> [CloudKitSaveSyncRecord] {
        let records = try await transport.listRecords()
        guard let gameIdentity else { return records }
        return records
            .filter { $0.gameIdentity == gameIdentity }
            .prefix(Self.maximumSnapshotsPerGame)
            .map { $0 }
    }

    /// Deletes only after resolving the record and validating its portable
    /// game identity. A stale or forged UI identifier can therefore never
    /// remove a snapshot belonging to another game lineage.
    public func deleteSnapshot(
        id: UUID,
        expectedGameIdentity: GameContentIdentity
    ) async throws {
        // The transport fetches the UUID directly, validates its identity and
        // repairs a stale retention index even when the zone stream has not
        // delivered the record or its deletion yet.
        try await transport.delete(id: id, gameIdentity: expectedGameIdentity)
    }

    /// Deterministic retention selector shared by production and tests. The
    /// newly uploaded record is ranked first even if two devices have slightly
    /// different clocks, then the remaining records are ordered newest first.
    public nonisolated static func snapshotIDsExceedingRetentionLimit(
        in records: [CloudKitSaveSyncRecord],
        matching gameIdentity: GameContentIdentity,
        preserving preservedID: UUID? = nil
    ) -> [UUID] {
        retentionPlan(
            in: records,
            matching: gameIdentity,
            existingOrder: [],
            inserting: preservedID,
            limit: Self.maximumSnapshotsPerGame
        ).deletedIDs
    }

    /// Produces the ordered membership written to CloudKit's optimistic-lock
    /// record. `existingOrder` is server-authoritative, so a second device that
    /// retries after a change-tag conflict keeps the first device's upload even
    /// when their clocks disagree.
    public nonisolated static func retentionPlan(
        in records: [CloudKitSaveSyncRecord],
        matching gameIdentity: GameContentIdentity,
        existingOrder: [UUID],
        inserting insertedID: UUID?,
        limit: Int = CloudKitSaveSyncTransport.maximumSnapshotsPerGame,
        includesUnindexedRecords: Bool = true
    ) -> CloudSnapshotRetentionPlan {
        let matchingRecords = records.filter { $0.gameIdentity == gameIdentity }
        var seen = Set<UUID>()
        var ordered: [UUID] = []

        func appendUnique(_ id: UUID) {
            guard !seen.contains(id) else { return }
            seen.insert(id)
            ordered.append(id)
        }

        if let insertedID { appendUnique(insertedID) }
        // Keep the server-indexed order even if the zone change stream is a
        // fraction behind the direct index fetch. A genuinely deleted stale ID
        // can temporarily under-fill the history, but can never let it exceed
        // the limit; later uploads naturally age that ID out.
        existingOrder.forEach(appendUnique)
        let orderedMatchingIDs = matchingRecords.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }.map(\.id)
        if includesUnindexedRecords {
            orderedMatchingIDs.forEach(appendUnique)
        }

        let retainedIDs = Array(ordered.prefix(max(0, limit)))
        let retained = Set(retainedIDs)
        var deletionCandidates: [UUID] = []
        var deletionSeen = Set<UUID>()
        let candidateOrder = includesUnindexedRecords
            ? orderedMatchingIDs + existingOrder
            : existingOrder
        for id in candidateOrder where deletionSeen.insert(id).inserted {
            deletionCandidates.append(id)
        }
        let deletedIDs = deletionCandidates.filter { !retained.contains($0) }
        return CloudSnapshotRetentionPlan(
            retainedIDs: retainedIDs,
            deletedIDs: deletedIDs
        )
    }

    public func downloadSnapshot(
        id: UUID,
        expectedGameIdentity: GameContentIdentity
    ) async throws -> SaveSyncDecodedSnapshot {
        let codec = try SaveSyncPackageCodec(
            key: try await resolvedEncryptionKey(),
            limits: limits
        )
        return try codec.decodePackage(
            try await transport.load(id: id),
            expectedGameIdentity: expectedGameIdentity
        )
    }

    private func resolvedEncryptionKey() async throws -> SymmetricKey {
        if let existing = try keyStore.loadExistingKey() {
            let fingerprint = Self.fingerprint(of: existing)
            let elected = try await transport.claimOrReadKeyFingerprint(
                candidateFingerprint: fingerprint,
                allowCreation: true
            )
            guard elected == fingerprint else { throw SaveSyncError.cloudKeyMismatch }
            try? keyStore.discardLocalCandidate()
            return existing
        }

        // If ciphertext already exists, only an already-synchronized key is
        // allowed to establish a missing legacy anchor. Generating a fresh key
        // here would make those snapshots permanently ambiguous.
        let existingRecords = try await transport.listRecords()
        let hasExistingSnapshots = !existingRecords.isEmpty
        let candidate = try keyStore.loadOrCreateLocalCandidateData()
        let candidateKey = SymmetricKey(data: candidate)
        let candidateFingerprint = Self.fingerprint(of: candidateKey)
        let elected = try await transport.claimOrReadKeyFingerprint(
            candidateFingerprint: candidateFingerprint,
            allowCreation: !hasExistingSnapshots
        )
        guard elected == candidateFingerprint else {
            try? keyStore.discardLocalCandidate()
            throw SaveSyncError.cloudKeyNotSynchronized
        }

        let promoted = try keyStore.promoteCandidateToSynchronizedKey(candidate)
        guard Self.fingerprint(of: promoted) == elected else {
            throw SaveSyncError.cloudKeyMismatch
        }
        try keyStore.discardLocalCandidate()
        return promoted
    }

    private static func fingerprint(of key: SymmetricKey) -> String {
        key.withUnsafeBytes { bytes in
            SHA256.hash(data: Data(bytes))
                .map { String(format: "%02x", $0) }
                .joined()
        }
    }
}

public protocol CloudSaveSyncServicing: Sendable {
    func listSnapshots(
        matching gameIdentity: GameContentIdentity?
    ) async throws -> [CloudKitSaveSyncRecord]

    func downloadSnapshot(
        id: UUID,
        expectedGameIdentity: GameContentIdentity
    ) async throws -> SaveSyncDecodedSnapshot

    func deleteSnapshot(
        id: UUID,
        expectedGameIdentity: GameContentIdentity
    ) async throws
}

extension CloudKitSaveSyncClient: CloudSaveSyncServicing {}

public enum CloudSaveOperationExecutor {
    public static func run<Value: Sendable>(
        policy: CloudSaveRetryPolicy = .restoreDefault,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        var attempt = 1
        while true {
            do {
                try Task.checkCancellation()
                return try await withTimeout(
                    seconds: policy.timeoutPerAttempt,
                    operation: operation
                )
            } catch is CancellationError {
                throw SaveSyncError.operationCancelled
            } catch {
                guard attempt < policy.maximumAttempts,
                      let delay = CloudSaveSyncFailureInspection.retryDelay(
                        for: error,
                        attempt: attempt,
                        policy: policy
                      ) else {
                    throw error
                }
                attempt += 1
                do {
                    try await Task.sleep(
                        nanoseconds: UInt64(delay * 1_000_000_000)
                    )
                } catch {
                    throw SaveSyncError.operationCancelled
                }
            }
        }
    }

    private static func withTimeout<Value: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let gate = CloudSaveOperationCompletionGate<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.install(continuation)
                let operationTask = Task {
                    do {
                        gate.resolve(.success(try await operation()))
                    } catch is CancellationError {
                        gate.resolve(.failure(SaveSyncError.operationCancelled))
                    } catch {
                        gate.resolve(.failure(error))
                    }
                }
                let timeoutTask = Task {
                    do {
                        try await Task.sleep(
                            nanoseconds: UInt64(seconds * 1_000_000_000)
                        )
                        gate.resolve(.failure(SaveSyncError.operationTimedOut))
                    } catch {
                        return
                    }
                }
                gate.attach(operationTask: operationTask, timeoutTask: timeoutTask)
            }
        } onCancel: {
            gate.resolve(.failure(SaveSyncError.operationCancelled))
        }
    }
}

private final class CloudSaveOperationCompletionGate<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var operationTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var result: Result<Value, Error>?

    func install(_ continuation: CheckedContinuation<Value, Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(with: result)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func attach(
        operationTask: Task<Void, Never>,
        timeoutTask: Task<Void, Never>
    ) {
        lock.lock()
        if result == nil {
            self.operationTask = operationTask
            self.timeoutTask = timeoutTask
            lock.unlock()
            return
        }
        lock.unlock()
        operationTask.cancel()
        timeoutTask.cancel()
    }

    func resolve(_ result: Result<Value, Error>) {
        lock.lock()
        guard self.result == nil else {
            lock.unlock()
            return
        }
        self.result = result
        let continuation = continuation
        self.continuation = nil
        let operationTask = operationTask
        let timeoutTask = timeoutTask
        self.operationTask = nil
        self.timeoutTask = nil
        lock.unlock()

        operationTask?.cancel()
        timeoutTask?.cancel()
        continuation?.resume(with: result)
    }
}

public struct SaveSyncRestoreResult: Hashable, Sendable {
    public let restoredFileCount: Int
    public let recoveryDirectoryURL: URL?

    public init(restoredFileCount: Int, recoveryDirectoryURL: URL?) {
        self.restoredFileCount = restoredFileCount
        self.recoveryDirectoryURL = recoveryDirectoryURL
    }
}

/// Publishes a fully authenticated snapshot with an atomic directory swap.
/// The caller must stop the game and create its normal verified backup first; with the
/// `SaveFolderSignature` it had then, nothing written since is ever replaced.
public struct SaveSyncSnapshotRestorer: Sendable {
    private let limits: SaveSyncPackageLimits

    public init(limits: SaveSyncPackageLimits = .init()) {
        self.limits = limits
    }

    public func restore(
        _ snapshot: SaveSyncDecodedSnapshot,
        toSavesDirectory savesDirectory: URL,
        sourceState: SaveSyncSnapshotSourceState,
        backedUpAs signature: String? = nil,
        keepingLocal isKept: @Sendable (String) -> Bool = { _ in false }
    ) throws -> SaveSyncRestoreResult {
        _ = sourceState
        let fileManager = FileManager.default
        try validate(snapshot)
        let destination = savesDirectory.standardizedFileURL
        let parent = destination.deletingLastPathComponent()
        guard !destination.lastPathComponent.isEmpty,
              destination != parent,
              try safeDirectory(parent),
              try safeExistingDirectoryOrMissing(destination) else {
            throw SaveSyncError.restoreDestinationRejected
        }

        let transactionID = UUID().uuidString.lowercased()
        let staging = parent.appendingPathComponent(
            ".rpgmr-sync-staging-\(transactionID)",
            isDirectory: true
        )
        let recovery = parent.appendingPathComponent(
            ".rpgmr-sync-recovery-\(transactionID)",
            isDirectory: true
        )
        guard !fileManager.fileExists(atPath: staging.path),
              !fileManager.fileExists(atPath: recovery.path) else {
            throw SaveSyncError.restoreDestinationRejected
        }

        do {
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
            for entry in snapshot.manifest.files {
                guard let data = snapshot.files[entry.relativePath],
                      Int64(data.count) == entry.byteCount else {
                    throw SaveSyncError.metadataMismatch(entry.relativePath)
                }
                let components = entry.relativePath.split(separator: "/").map(String.init)
                let fileURL = components.reduce(staging) { partial, component in
                    partial.appendingPathComponent(component, isDirectory: false)
                }
                let directoryURL = fileURL.deletingLastPathComponent()
                try fileManager.createDirectory(
                    at: directoryURL,
                    withIntermediateDirectories: true
                )
                try data.write(to: fileURL, options: .atomic)
                try fileManager.setAttributes(
                    [.modificationDate: entry.modificationDate],
                    ofItemAtPath: fileURL.path
                )
            }

            try verifyPublishedDestination(staging, against: snapshot.manifest)
            try Task.checkCancellation()
            let destinationExisted = fileManager.fileExists(atPath: destination.path)
            if let signature, try SaveFolderSignature.quick(of: destination) != signature {
                throw SaveSyncError.savesChangedBeforeRestore
            }
            if destinationExisted {
                try atomicExchange(destination, staging)
            } else {
                try fileManager.moveItem(at: staging, to: destination)
            }
            do {
                try verifyPublishedDestination(
                    destination,
                    against: snapshot.manifest
                )
            } catch {
                if destinationExisted {
                    do {
                        try atomicExchange(destination, staging)
                    } catch {
                        // The prior save remains in `staging` if a second
                        // exchange cannot be completed. Preserve that exact
                        // path for manual or next-launch recovery.
                        throw SaveSyncError.restoreFailed(staging)
                    }
                } else if !destinationExisted,
                          fileManager.fileExists(atPath: destination.path) {
                    try? fileManager.removeItem(at: destination)
                }
                throw error
            }
            var retainedRecoveryURL: URL?
            if destinationExisted {
                keepLocalFiles(from: staging, in: destination, where: isKept)
                do {
                    // After the atomic exchange, staging contains the complete
                    // previous save. Give it an explicit recovery name before
                    // cleanup so an interrupted cleanup is self-describing.
                    try fileManager.moveItem(at: staging, to: recovery)
                    try fileManager.removeItem(at: recovery)
                } catch {
                    retainedRecoveryURL = fileManager.fileExists(atPath: recovery.path)
                        ? recovery
                        : staging
                }
            }
            return SaveSyncRestoreResult(
                restoredFileCount: snapshot.manifest.files.count,
                recoveryDirectoryURL: retainedRecoveryURL
            )
        } catch let error as SaveSyncError {
            if case let .restoreFailed(retainedURL) = error,
               retainedURL?.standardizedFileURL == staging.standardizedFileURL {
                // A failed rollback can leave the complete previous save here.
                // Never delete the only recovery copy.
            } else {
                try? fileManager.removeItem(at: staging)
            }
            throw error
        } catch is CancellationError {
            try? fileManager.removeItem(at: staging)
            throw SaveSyncError.operationCancelled
        } catch {
            try? fileManager.removeItem(at: staging)
            let recoveryExists = fileManager.fileExists(atPath: recovery.path)
            throw SaveSyncError.restoreFailed(recoveryExists ? recovery : nil)
        }
    }

    /// What the snapshot leaves out on purpose stays as it was on this device.
    private func keepLocalFiles(from previous: URL, in destination: URL, where isKept: (String) -> Bool) {
        let fileManager = FileManager.default
        for case let path as String in fileManager.enumerator(atPath: previous.path) ?? .init() where isKept(path) {
            let target = destination.appendingPathComponent(path)
            guard !fileManager.fileExists(atPath: target.path) else { continue }
            try? fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fileManager.copyItem(at: previous.appendingPathComponent(path), to: target)
        }
    }

    private func atomicExchange(_ first: URL, _ second: URL) throws {
        let result = first.path.withCString { firstPath in
            second.path.withCString { secondPath in
                renameatx_np(
                    AT_FDCWD,
                    firstPath,
                    AT_FDCWD,
                    secondPath,
                    UInt32(RENAME_SWAP)
                )
            }
        }
        guard result == 0 else {
            throw CocoaError(
                .fileWriteUnknown,
                userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(errno))]
            )
        }
    }

    private func validate(_ snapshot: SaveSyncDecodedSnapshot) throws {
        guard limits.isValid else { throw SaveSyncError.invalidLimits }
        let manifest = snapshot.manifest
        guard manifest.schemaVersion == SaveSyncSnapshotManifest.schemaVersion,
              !manifest.files.isEmpty,
              manifest.files.count == snapshot.files.count else {
            throw SaveSyncError.malformedPackage
        }
        guard manifest.files.count <= limits.maximumFileCount else {
            throw SaveSyncError.tooManyFiles
        }
        var canonicalPaths = Set<String>()
        var totalByteCount: Int64 = 0
        for entry in manifest.files {
            let path = entry.relativePath
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            let containsControlCharacter = path.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0)
            }
            guard !path.isEmpty,
                  path.utf8.count <= limits.maximumRelativePathByteCount,
                  !path.hasPrefix("/"),
                  !path.contains("\\"),
                  !containsControlCharacter,
                  components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  components.joined(separator: "/") == path else {
                throw SaveSyncError.invalidRelativePath(path)
            }
            let canonical = path.precomposedStringWithCanonicalMapping.lowercased()
            guard canonicalPaths.insert(canonical).inserted else {
                throw SaveSyncError.duplicateRelativePath(path)
            }
            guard entry.byteCount >= 0,
                  entry.byteCount <= limits.maximumFileByteCount,
                  let data = snapshot.files[path],
                  Int64(data.count) == entry.byteCount,
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined()
                    == entry.sha256.lowercased() else {
                throw SaveSyncError.metadataMismatch(path)
            }
            let sum = totalByteCount.addingReportingOverflow(entry.byteCount)
            guard !sum.overflow, sum.partialValue <= limits.maximumSnapshotByteCount else {
                throw SaveSyncError.snapshotTooLarge
            }
            totalByteCount = sum.partialValue
        }
        guard totalByteCount == manifest.totalByteCount else {
            throw SaveSyncError.metadataMismatch("manifest.totalByteCount")
        }
    }

    private func safeDirectory(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    private func safeExistingDirectoryOrMissing(_ url: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        return try safeDirectory(url)
    }

    private func verifyPublishedDestination(
        _ destination: URL,
        against manifest: SaveSyncSnapshotManifest
    ) throws {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
        ]
        guard let enumerator = fileManager.enumerator(
            at: destination,
            includingPropertiesForKeys: keys,
            // Capture includes hidden files, so staging and publication must too.
            options: []
        ) else {
            throw SaveSyncError.restoreFailed(nil)
        }
        let rootComponents = destination.standardizedFileURL.pathComponents
        var published: [String: (Int64, String)] = [:]
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: Set(keys))
            guard values.isSymbolicLink != true else {
                throw SaveSyncError.symbolicLinkRejected(url.lastPathComponent)
            }
            guard values.isRegularFile == true else { continue }
            let components = url.standardizedFileURL.pathComponents
            guard components.count > rootComponents.count,
                  Array(components.prefix(rootComponents.count)) == rootComponents else {
                throw SaveSyncError.restoreDestinationRejected
            }
            let path = components.dropFirst(rootComponents.count).joined(separator: "/")
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            published[path] = (
                Int64(values.fileSize ?? data.count),
                SHA256.hash(data: data)
                    .map { String(format: "%02x", $0) }
                    .joined()
            )
        }
        guard published.count == manifest.files.count else {
            throw SaveSyncError.metadataMismatch("published.fileCount")
        }
        for entry in manifest.files {
            guard let value = published[entry.relativePath],
                  value.0 == entry.byteCount,
                  value.1 == entry.sha256.lowercased() else {
                throw SaveSyncError.metadataMismatch(entry.relativePath)
            }
        }
    }
}

/// Serializes authenticated publication and keeps filesystem hashing, staging,
/// verification and directory swaps away from UI actors.
public actor SaveSyncRestoreWorker {
    private let restorer: SaveSyncSnapshotRestorer

    public init(limits: SaveSyncPackageLimits = .init()) {
        restorer = SaveSyncSnapshotRestorer(limits: limits)
    }

    public func restore(
        _ snapshot: SaveSyncDecodedSnapshot,
        toSavesDirectory savesDirectory: URL,
        sourceState: SaveSyncSnapshotSourceState,
        backedUpAs signature: String? = nil,
        keepingLocal isKept: @Sendable (String) -> Bool = { _ in false }
    ) throws -> SaveSyncRestoreResult {
        try restorer.restore(
            snapshot,
            toSavesDirectory: savesDirectory,
            sourceState: sourceState,
            backedUpAs: signature,
            keepingLocal: isKept
        )
    }
}

private struct EncryptedContainer: Codable {
    let schemaVersion: Int
    let algorithm: String
    let sealedBox: Data
}

private struct PlaintextEnvelope: Codable {
    let schemaVersion: Int
    let manifest: SaveSyncSnapshotManifest
    let payloads: [FilePayload]
}

private struct FilePayload: Codable {
    let relativePath: String
    let data: Data
}

private struct CollectedFiles {
    let entries: [SaveSyncFileEntry]
    let payloads: [FilePayload]
    let totalByteCount: Int64
}
