import Foundation

public struct GameImportFileMetadata: Codable, Hashable, Sendable, Identifiable {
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

public struct GameImportManifest: Codable, Hashable, Sendable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var transactionID: UUID
    public var gameID: UUID
    public var importedAt: Date
    public var engine: EngineKind
    public var files: [GameImportFileMetadata]
    public var totalByteCount: Int64
    public var contentFingerprint: String

    public init(
        schemaVersion: Int = Self.schemaVersion,
        transactionID: UUID,
        gameID: UUID,
        importedAt: Date = Date(),
        engine: EngineKind,
        files: [GameImportFileMetadata],
        totalByteCount: Int64,
        contentFingerprint: String
    ) {
        self.schemaVersion = schemaVersion
        self.transactionID = transactionID
        self.gameID = gameID
        self.importedAt = importedAt
        self.engine = engine
        self.files = files
        self.totalByteCount = totalByteCount
        self.contentFingerprint = contentFingerprint
    }

    public var keyFiles: [GameImportFileMetadata] {
        let names = Set([
            "game.ini", "game.rgssad", "game.rgss2a", "game.rgss3a",
            "data/scripts.rxdata", "data/scripts.rvdata", "data/scripts.rvdata2",
            "index.html", "js/rpg_core.js", "js/rmmz_core.js"
        ])
        return files.filter { names.contains($0.relativePath.lowercased()) }
    }
}
