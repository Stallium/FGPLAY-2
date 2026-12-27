import Foundation

public enum SaveBackupKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case automatic
    case manual
    case recovery
    case imported
    /// Per-launch safety point created only after an exact Turbo EXP consent
    /// has been revalidated and before a private content lease is built.
    case experimentalTurboSafety
    /// In-session recovery point required before the uncertified universal
    /// Turbo lane can be armed on macOS.
    case universalTurboSafety

    public var id: String { rawValue }
}

public struct SaveBackupFileMetadata: Codable, Hashable, Sendable, Identifiable {
    public var relativePath: String
    public var byteCount: Int64
    public var sha256: String
    public var symbolicLinkDestination: String?

    public var id: String { relativePath }

    public init(
        relativePath: String,
        byteCount: Int64,
        sha256: String,
        symbolicLinkDestination: String? = nil
    ) {
        self.relativePath = relativePath
        self.byteCount = byteCount
        self.sha256 = sha256
        self.symbolicLinkDestination = symbolicLinkDestination
    }
}

public struct SaveBackupManifest: Codable, Hashable, Sendable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var files: [SaveBackupFileMetadata]
    public var totalByteCount: Int64
    public var contentFingerprint: String

    public init(
        schemaVersion: Int = Self.schemaVersion,
        files: [SaveBackupFileMetadata],
        totalByteCount: Int64,
        contentFingerprint: String
    ) {
        self.schemaVersion = schemaVersion
        self.files = files
        self.totalByteCount = totalByteCount
        self.contentFingerprint = contentFingerprint
    }
}

public struct SaveBackupMetadata: Codable, Hashable, Sendable, Identifiable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var gameID: UUID
    public var gameFingerprint: String
    public var gameTitle: String
    public var engine: EngineKind
    public var kind: SaveBackupKind
    public var displayName: String
    public var createdAt: Date
    public var integrityVerifiedAt: Date?
    public var manifest: SaveBackupManifest

    public init(
        schemaVersion: Int = Self.schemaVersion,
        id: UUID = UUID(),
        gameID: UUID,
        gameFingerprint: String,
        gameTitle: String,
        engine: EngineKind,
        kind: SaveBackupKind,
        displayName: String,
        createdAt: Date = Date(),
        integrityVerifiedAt: Date? = nil,
        manifest: SaveBackupManifest
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.gameID = gameID
        self.gameFingerprint = gameFingerprint
        self.gameTitle = gameTitle
        self.engine = engine
        self.kind = kind
        self.displayName = displayName
        self.createdAt = createdAt
        self.integrityVerifiedAt = integrityVerifiedAt
        self.manifest = manifest
    }
}

public struct SaveBackupPackageMetadata: Codable, Hashable, Sendable {
    public static let schemaVersion = 1
    public static let fileExtension = "rpgmrsave"

    public var schemaVersion: Int
    public var exportedAt: Date
    public var applicationIdentifier: String
    public var backup: SaveBackupMetadata

    public init(
        schemaVersion: Int = Self.schemaVersion,
        exportedAt: Date = Date(),
        applicationIdentifier: String = "com.codex.rpgmaker.AppleLauncher",
        backup: SaveBackupMetadata
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.applicationIdentifier = applicationIdentifier
        self.backup = backup
    }
}
