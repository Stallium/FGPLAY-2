import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum GameArtworkSelection: String, Codable, Hashable, Sendable {
    case automatic
    case manual
}

public struct GameArtworkPalette: Codable, Hashable, Sendable {
    public var background: AppRGBAColor
    public var surface: AppRGBAColor
    public var accent: AppRGBAColor
    public var onBackground: AppRGBAColor
    public var onSurface: AppRGBAColor
    public var onAccent: AppRGBAColor

    public init(
        background: AppRGBAColor,
        surface: AppRGBAColor,
        accent: AppRGBAColor,
        onBackground: AppRGBAColor,
        onSurface: AppRGBAColor,
        onAccent: AppRGBAColor
    ) {
        self.background = background
        self.surface = surface
        self.accent = accent
        self.onBackground = onBackground
        self.onSurface = onSurface
        self.onAccent = onAccent
    }

    public static let fallback = GameArtworkPalette(
        background: AppRGBAColor(red: 0.055, green: 0.075, blue: 0.10),
        surface: AppRGBAColor(red: 0.085, green: 0.11, blue: 0.15),
        accent: AppRGBAColor(red: 0.32, green: 0.68, blue: 0.98),
        onBackground: .white,
        onSurface: .white,
        onAccent: .black
    )

    public static func contrastRatio(_ lhs: AppRGBAColor, _ rhs: AppRGBAColor) -> Double {
        let first = relativeLuminance(lhs)
        let second = relativeLuminance(rhs)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    private static func relativeLuminance(_ color: AppRGBAColor) -> Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }
}

public struct GameArtworkRecord: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1
    public static let currentGeneratorVersion = 5

    public var schemaVersion: Int
    public var generatorVersion: Int
    public var selection: GameArtworkSelection
    public var coverFileName: String
    public var sourceFingerprint: String
    public var sourceRelativePaths: [String]
    /// Cheap fingerprint of the candidate directory layout. Automatic cache
    /// hits compare this before decoding every possible title image; the
    /// selected source files are still content-hashed byte for byte.
    public var discoveryFingerprint: String?
    public var palette: GameArtworkPalette
    public var generatedAt: Date

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        generatorVersion: Int = Self.currentGeneratorVersion,
        selection: GameArtworkSelection,
        coverFileName: String,
        sourceFingerprint: String,
        sourceRelativePaths: [String],
        discoveryFingerprint: String? = nil,
        palette: GameArtworkPalette,
        generatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.generatorVersion = generatorVersion
        self.selection = selection
        self.coverFileName = coverFileName
        self.sourceFingerprint = sourceFingerprint
        self.sourceRelativePaths = sourceRelativePaths
        self.discoveryFingerprint = discoveryFingerprint
        self.palette = palette
        self.generatedAt = generatedAt
    }
}

/// A cache change whose previous cover remains available until the owning
/// library record has been persisted. This lets coordinators commit or roll
/// back a manual-to-automatic transition without losing the user's image.
public struct GameArtworkPreparedChange: Sendable {
    public let result: GameArtworkResult
    public let gameID: UUID
    public let token: UUID
    fileprivate let previousRecord: GameArtworkRecord?

    fileprivate init(
        result: GameArtworkResult,
        gameID: UUID,
        token: UUID,
        previousRecord: GameArtworkRecord?
    ) {
        self.result = result
        self.gameID = gameID
        self.token = token
        self.previousRecord = previousRecord
    }
}

public struct GameArtworkResult: Hashable, Sendable {
    public let record: GameArtworkRecord
    public let coverURL: URL
    public let didRegenerate: Bool

    public init(record: GameArtworkRecord, coverURL: URL, didRegenerate: Bool) {
        self.record = record
        self.coverURL = coverURL
        self.didRegenerate = didRegenerate
    }
}

public struct GameArtworkLimits: Hashable, Sendable {
    public var maximumCandidates: Int
    public var maximumFileBytes: Int
    public var maximumDimension: Int
    public var maximumPixelCount: Int
    public var outputWidth: Int
    public var outputHeight: Int

    public init(
        maximumCandidates: Int = 256,
        maximumFileBytes: Int = 32 * 1_024 * 1_024,
        maximumDimension: Int = 8_192,
        maximumPixelCount: Int = 40_000_000,
        outputWidth: Int = 1_024,
        outputHeight: Int = 768
    ) {
        self.maximumCandidates = max(1, maximumCandidates)
        self.maximumFileBytes = max(1_024, maximumFileBytes)
        self.maximumDimension = min(max(64, maximumDimension), 16_384)
        self.maximumPixelCount = min(max(4_096, maximumPixelCount), 100_000_000)
        self.outputWidth = min(max(320, outputWidth), 4_096)
        self.outputHeight = min(max(240, outputHeight), 4_096)
    }

    public static let `default` = GameArtworkLimits()
}

public enum GameArtworkError: LocalizedError, Equatable, Sendable {
    case invalidStorageRoot
    case invalidGameIdentifier
    case unsafeSource(String)
    case unsupportedImage
    case imageTooLarge
    case renderingFailed
    case cacheCorrupted

    public var errorDescription: String? {
        switch self {
        case .invalidStorageRoot: "La carpeta de carátulas no es segura."
        case .invalidGameIdentifier: "El identificador del juego no es válido."
        case .unsafeSource(let name): "La imagen \(name) no se puede leer de forma segura."
        case .unsupportedImage: "El archivo seleccionado no contiene una imagen compatible."
        case .imageTooLarge: "La imagen supera los límites seguros de tamaño o resolución."
        case .renderingFailed: "No se ha podido generar la carátula 4:3."
        case .cacheCorrupted: "La caché de carátulas está dañada."
        }
    }
}

/// Generates immutable, app-owned 4:3 covers. Source game directories are
/// strictly read-only: every manifest, manual copy and rendered image lives
/// below `storageRootURL/<game UUID>`.
public actor GameArtworkStore {
    public nonisolated let storageRootURL: URL
    public nonisolated let limits: GameArtworkLimits

    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var preparedGenerations: [UUID: UUID] = [:]

    public init(
        storageRootURL: URL,
        limits: GameArtworkLimits = .default,
        fileManager: FileManager = .default
    ) {
        self.storageRootURL = storageRootURL.standardizedFileURL
        self.limits = limits
        self.fileManager = fileManager
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    public nonisolated func coverURL(for record: GameArtworkRecord, gameID: UUID) -> URL? {
        Self.coverURL(for: record, gameID: gameID, storageRootURL: storageRootURL)
    }

    public nonisolated static func coverURL(
        for record: GameArtworkRecord,
        gameID: UUID,
        storageRootURL: URL
    ) -> URL? {
        guard isSafeLeafName(record.coverFileName) else { return nil }
        return storageRootURL.standardizedFileURL
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
            .appendingPathComponent(record.coverFileName, isDirectory: false)
    }

    public func cachedArtwork(gameID: UUID) throws -> GameArtworkResult? {
        let directoryURL = try gameDirectoryURL(for: gameID, create: false)
        let manifestURL = directoryURL.appendingPathComponent("manifest.json", isDirectory: false)
        guard fileManager.fileExists(atPath: manifestURL.path) else { return nil }
        let manifestValues = try manifestURL.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
        ])
        guard manifestValues.isRegularFile == true,
              manifestValues.isSymbolicLink != true,
              let manifestSize = manifestValues.fileSize,
              manifestSize > 0,
              manifestSize <= 1_048_576 else {
            throw GameArtworkError.cacheCorrupted
        }
        let record = try decoder.decode(GameArtworkRecord.self, from: Data(contentsOf: manifestURL))
        guard record.schemaVersion == GameArtworkRecord.currentSchemaVersion,
              let coverURL = coverURL(for: record, gameID: gameID),
              isSafeDescendant(coverURL, of: directoryURL) else {
            throw GameArtworkError.cacheCorrupted
        }
        let coverValues = try coverURL.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
        ])
        guard coverValues.isRegularFile == true,
              coverValues.isSymbolicLink != true,
              let coverSize = coverValues.fileSize,
              coverSize > 0,
              coverSize <= limits.maximumFileBytes,
              let imageSource = CGImageSourceCreateWithURL(coverURL as CFURL, nil),
              CGImageSourceGetCount(imageSource) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width == limits.outputWidth,
              height == limits.outputHeight,
              CGImageSourceGetStatus(imageSource) == .statusComplete,
              CGImageSourceGetStatusAtIndex(imageSource, 0) == .statusComplete else {
            throw GameArtworkError.cacheCorrupted
        }
        return GameArtworkResult(record: record, coverURL: coverURL, didRegenerate: false)
    }

    /// Makes the small internal cache manifest agree with a record that has
    /// already been durably persisted by the owning library. This is the
    /// post-crash recovery boundary: only an existing, fully validated cover
    /// inside this store's per-game directory can become authoritative.
    @discardableResult
    public func reconcileAuthoritativeArtwork(
        gameID: UUID,
        record: GameArtworkRecord
    ) throws -> GameArtworkResult {
        guard record.schemaVersion == GameArtworkRecord.currentSchemaVersion else {
            throw GameArtworkError.cacheCorrupted
        }
        let directoryURL = try gameDirectoryURL(for: gameID, create: false)
        let coverURL = try validatedCachedCoverURL(
            for: record,
            gameID: gameID,
            directoryURL: directoryURL
        )
        let manifestData = try encoder.encode(record)
        // Return/write the exact ISO-8601 representation used on disk.
        let persistedRecord = try decoder.decode(GameArtworkRecord.self, from: manifestData)
        if (try? internalRecord(in: directoryURL)) != persistedRecord {
            try manifestData.write(
                to: directoryURL.appendingPathComponent("manifest.json", isDirectory: false),
                options: .atomic
            )
        }
        try removeOrphanedCovers(in: directoryURL, keeping: persistedRecord.coverFileName)
        return GameArtworkResult(
            record: persistedRecord,
            coverURL: coverURL,
            didRegenerate: false
        )
    }

    /// Cheap launch-time validation for a durable automatic selection. It
    /// touches only the one or two source images that produced the current
    /// cover, avoiding a full traversal and thumbnail decode of every image in
    /// large game directories on every visit to the library.
    public func selectedAutomaticArtworkSourcesAreCurrent(
        record: GameArtworkRecord,
        gameRootURL: URL
    ) throws -> Bool {
        guard record.selection == .automatic,
              record.generatorVersion == GameArtworkRecord.currentGeneratorVersion,
              record.discoveryFingerprint != nil else { return false }
        let rootURL = gameRootURL.standardizedFileURL
        return try cachedAutomaticSourcesAreUnchanged(
            record,
            rootURL: rootURL
        )
    }

    public func ensureAutomaticArtwork(
        gameID: UUID,
        engine: EngineKind,
        gameRootURL: URL,
        force: Bool = false
    ) async throws -> GameArtworkResult? {
        try await automaticArtwork(
            gameID: gameID,
            engine: engine,
            gameRootURL: gameRootURL,
            force: force,
            allowsReplacingManual: false,
            removesPreviousCovers: true,
            preparedToken: nil
        )
    }

    /// Prepares a normal automatic refresh without ever crossing a durable
    /// manual library selection. Cache hits are represented too, so
    /// coordinators keep persist-then-commit without another render cost.
    public func prepareAutomaticArtwork(
        gameID: UUID,
        engine: EngineKind,
        gameRootURL: URL,
        force: Bool = false,
        previousRecord: GameArtworkRecord?
    ) async throws -> GameArtworkPreparedChange? {
        let token = UUID()
        guard let result = try await automaticArtwork(
            gameID: gameID,
            engine: engine,
            gameRootURL: gameRootURL,
            force: force,
            // The durable library is authoritative. If it says automatic, an
            // internal manual manifest can only be stale crash residue and
            // must not block regeneration. A durable/manual previous record
            // still retains the normal no-crossing guarantee.
            allowsReplacingManual: previousRecord?.selection == .automatic,
            removesPreviousCovers: false,
            preparedToken: token
        ), result.record.selection == .automatic else {
            return nil
        }
        preparedGenerations[gameID] = token
        return GameArtworkPreparedChange(
            result: result,
            gameID: gameID,
            token: token,
            previousRecord: previousRecord
        )
    }

    private func automaticArtwork(
        gameID: UUID,
        engine: EngineKind,
        gameRootURL: URL,
        force: Bool,
        allowsReplacingManual: Bool,
        removesPreviousCovers: Bool,
        preparedToken: UUID?
    ) async throws -> GameArtworkResult? {
        try Task.checkCancellation()
        let cached = try? cachedArtwork(gameID: gameID)
        // `force` means rebuild an automatic cover, never change the user's
        // selection. Only the explicit restoration API crosses this boundary.
        if let cached, cached.record.selection == .manual, !allowsReplacingManual {
            return cached
        }

        let rootURL = gameRootURL.standardizedFileURL
        let discovery = try discoverCandidateFiles(engine: engine, rootURL: rootURL)
        let packages = GamePackedTitles.find(engine: engine, rootURL: rootURL, fileManager: fileManager)
        let seen = fingerprint(of: discovery, packages: packages)
        try Task.checkCancellation()
        if !force,
           let cached,
           cached.record.selection == .automatic,
           cached.record.generatorVersion == GameArtworkRecord.currentGeneratorVersion,
           cached.record.discoveryFingerprint == seen,
           try cachedAutomaticSourcesAreUnchanged(cached.record, rootURL: rootURL) {
            return cached
        }

        func publish(_ plan: Plan) throws -> GameArtworkResult {
            let fingerprint = try sourceFingerprint(
                for: plan.sources,
                selection: .automatic,
                planDescriptor: plan.fingerprintDescriptor
            )
            if !force,
               let cached,
               cached.record.selection == .automatic,
               cached.record.generatorVersion == GameArtworkRecord.currentGeneratorVersion,
               cached.record.sourceFingerprint == fingerprint {
                return cached
            }
            return try self.publish(
                image: render(plan: plan),
                selection: .automatic,
                fingerprint: fingerprint,
                relativePaths: plan.sources.map(\.relativePath),
                discoveryFingerprint: seen,
                gameID: gameID,
                removesPreviousCovers: removesPreviousCovers,
                preparedToken: preparedToken
            )
        }
        func publish(_ image: CGImage, from package: GamePackedTitles) throws -> GameArtworkResult {
            try self.publish(
                image: image,
                selection: .automatic,
                fingerprint: packedFingerprint(package),
                relativePaths: [package.relativePath],
                discoveryFingerprint: seen,
                gameID: gameID,
                removesPreviousCovers: removesPreviousCovers,
                preparedToken: preparedToken
            )
        }

        // An RPG Maker game looks in its archive before its folder, where the
        // pictures left are at times the ones every new project starts with.
        if engine != .gameMaker8 {
            for package in packages {
                try Task.checkCancellation()
                let made = try withTitles(of: package, engine: engine, gameID: gameID) { packed -> GameArtworkResult? in
                    let inside = Set(packed.files.map { $0.relativePath.lowercased() })
                    let files = packed.files + discovery.files.filter { !inside.contains($0.relativePath.lowercased()) }
                    let candidates = try validatedCandidates(from: files, systemHints: discovery.systemHints)
                    guard let plan = choosePlan(from: candidates) else { return nil }
                    let own = Set(packed.files.map(\.url))
                    return try plan.sources.contains { own.contains($0.url) } ? publish(render(plan: plan), from: package) : publish(plan)
                }
                if let made { return made }
            }
        }
        let candidates = try validatedCandidates(from: discovery.files, systemHints: discovery.systemHints)
        if let plan = choosePlan(from: candidates) { return try publish(plan) }
        if engine == .gameMaker8 {
            for package in packages {
                try Task.checkCancellation()
                if !force, let cached, cached.record.selection == .automatic, cached.record.sourceFingerprint == packedFingerprint(package) { return cached }
                guard let layers = GameExecutableTitle.reader?(package.fileURL) else { continue }
                return try publish(render(background: enlarged(layers.picture), logo: layers.logo.map(enlarged)), from: package)
            }
        }
        return allowsReplacingManual ? nil : cached
    }

    private func packedFingerprint(_ package: GamePackedTitles) -> String {
        "\(package.fingerprint)-v\(GameArtworkRecord.currentGeneratorVersion)"
    }

    /// The loose pictures and the files that keep others inside.
    private func fingerprint(of discovery: CandidateDiscovery, packages: [GamePackedTitles]) -> String {
        guard !packages.isEmpty else { return discovery.fingerprint }
        let text = ([discovery.fingerprint] + packages.map(\.fingerprint)).joined(separator: "|")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// A copy of the title pictures of an archive with the folders they have
    /// there, so they are chosen by the same rules as the loose ones. It only
    /// lives while the cover is drawn. Nil when there are none.
    private func withTitles<T>(
        of package: GamePackedTitles,
        engine: EngineKind,
        gameID: UUID,
        _ body: (CandidateDiscovery) throws -> T?
    ) throws -> T? {
        let folderURL = try gameDirectoryURL(for: gameID, create: true)
            .appendingPathComponent("titles-\(UUID().uuidString.lowercased())", isDirectory: true)
        defer { try? fileManager.removeItem(at: folderURL) }
        let folders = Dictionary(
            searchDirectories(for: engine).map { ($0.components.joined(separator: "/").lowercased(), $0.broad) },
            uniquingKeysWith: { first, _ in first }
        )
        let extensions = supportedExtensions
        guard (try? package.unpackPictures(into: folderURL, fileManager: fileManager, isWanted: { folder, file in
            guard let broad = folders[folder], extensions.contains((file as NSString).pathExtension) else { return false }
            return !broad || isPositiveBroadName((file as NSString).deletingPathExtension, hints: [])
        })) == true else { return nil }
        return try body(discoverCandidateFiles(engine: engine, rootURL: folderURL))
    }

    /// Pictures of a few hundred pixels keep their square edges.
    private func enlarged(_ image: CGImage) -> CGImage {
        let times = max(1, min(8, limits.outputWidth / max(1, image.width)))
        guard times > 1, let context = CGContext(
            data: nil, width: image.width * times, height: image.height * times, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return context.makeImage() ?? image
    }

    public func setManualArtwork(
        gameID: UUID,
        engine: EngineKind,
        gameRootURL: URL,
        sourceURL: URL
    ) async throws -> GameArtworkResult {
        let previousRecord = try? cachedArtwork(gameID: gameID)?.record
        let prepared = try await prepareManualArtwork(
            gameID: gameID,
            engine: engine,
            gameRootURL: gameRootURL,
            sourceURL: sourceURL,
            previousRecord: previousRecord
        )
        guard try commitPreparedArtworkChange(prepared) else {
            try? rollbackPreparedArtworkChange(prepared)
            throw GameArtworkError.cacheCorrupted
        }
        return prepared.result
    }

    public func prepareManualArtwork(
        gameID: UUID,
        engine _: EngineKind,
        gameRootURL _: URL,
        sourceURL: URL,
        previousRecord: GameArtworkRecord?
    ) async throws -> GameArtworkPreparedChange {
        try Task.checkCancellation()
        let token = UUID()
        let source = try validatedImage(at: sourceURL, relativePath: sourceURL.lastPathComponent)
        let fingerprint = try sourceFingerprint(
            for: [source],
            selection: .manual,
            planDescriptor: "manual-standalone"
        )
        let image = try render(plan: .standalone(source))
        let result = try publish(
            image: image,
            selection: .manual,
            fingerprint: fingerprint,
            relativePaths: [sourceURL.lastPathComponent],
            discoveryFingerprint: nil,
            gameID: gameID,
            removesPreviousCovers: false,
            preparedToken: token
        )
        preparedGenerations[gameID] = token
        return GameArtworkPreparedChange(
            result: result,
            gameID: gameID,
            token: token,
            previousRecord: previousRecord
        )
    }

    public func restoreAutomaticArtwork(
        gameID: UUID,
        engine: EngineKind,
        gameRootURL: URL
    ) async throws -> GameArtworkResult? {
        let previousRecord = try? cachedArtwork(gameID: gameID)?.record
        guard let prepared = try await prepareAutomaticArtworkRestoration(
            gameID: gameID,
            engine: engine,
            gameRootURL: gameRootURL,
            previousRecord: previousRecord
        ) else { return nil }
        guard try commitPreparedArtworkChange(prepared) else {
            try? rollbackPreparedArtworkChange(prepared)
            throw GameArtworkError.cacheCorrupted
        }
        return prepared.result
    }

    public func prepareAutomaticArtworkRestoration(
        gameID: UUID,
        engine: EngineKind,
        gameRootURL: URL,
        previousRecord: GameArtworkRecord?
    ) async throws -> GameArtworkPreparedChange? {
        let token = UUID()
        guard let result = try await automaticArtwork(
            gameID: gameID,
            engine: engine,
            gameRootURL: gameRootURL,
            force: true,
            allowsReplacingManual: true,
            removesPreviousCovers: false,
            preparedToken: token
        ), result.record.selection == .automatic else {
            return nil
        }
        preparedGenerations[gameID] = token
        return GameArtworkPreparedChange(
            result: result,
            gameID: gameID,
            token: token,
            previousRecord: previousRecord
        )
    }

    @discardableResult
    public func commitPreparedArtworkChange(_ change: GameArtworkPreparedChange) throws -> Bool {
        let gameID = try gameID(for: change.result.coverURL)
        guard gameID == change.gameID,
              preparedGenerations[gameID] == change.token else { return false }
        let directoryURL = change.result.coverURL.deletingLastPathComponent()
        _ = try validatedCachedCoverURL(
            for: change.result.record,
            gameID: gameID,
            directoryURL: directoryURL
        )
        let manifestURL = directoryURL.appendingPathComponent("manifest.json", isDirectory: false)
        try encoder.encode(change.result.record).write(to: manifestURL, options: .atomic)
        preparedGenerations.removeValue(forKey: gameID)
        try? removeOrphanedCovers(
            in: directoryURL,
            keeping: change.result.record.coverFileName
        )
        return true
    }

    /// Closes a prepared cache hit without rewriting its already authoritative
    /// cache manifest. Regenerated or record-changing operations must still use
    /// the normal commit/rollback transaction.
    @discardableResult
    public func discardPreparedArtworkChangeIfUnchanged(
        _ change: GameArtworkPreparedChange
    ) -> Bool {
        guard preparedGenerations[change.gameID] == change.token,
              !change.result.didRegenerate,
              change.previousRecord == change.result.record else {
            return false
        }
        preparedGenerations.removeValue(forKey: change.gameID)
        return true
    }

    public func rollbackPreparedArtworkChange(_ change: GameArtworkPreparedChange) throws {
        let gameID = try gameID(for: change.result.coverURL)
        guard gameID == change.gameID else { throw GameArtworkError.invalidGameIdentifier }
        let directoryURL = change.result.coverURL.deletingLastPathComponent()
        let manifestURL = directoryURL.appendingPathComponent("manifest.json", isDirectory: false)
        let ownsGeneration = preparedGenerations[gameID] == change.token
        if ownsGeneration {
            if let previousRecord = change.previousRecord {
                guard let previousURL = coverURL(for: previousRecord, gameID: gameID),
                      previousURL.deletingLastPathComponent().standardizedFileURL
                        == directoryURL.standardizedFileURL,
                      isSafeDescendant(previousURL, of: directoryURL) else {
                    throw GameArtworkError.cacheCorrupted
                }
                try encoder.encode(previousRecord).write(to: manifestURL, options: .atomic)
            } else if fileManager.fileExists(atPath: manifestURL.path) {
                try fileManager.removeItem(at: manifestURL)
            }
            preparedGenerations.removeValue(forKey: gameID)
        }

        let committedRecord = try? internalRecord(in: directoryURL)
        if committedRecord != change.result.record,
           fileManager.fileExists(atPath: change.result.coverURL.path) {
            try fileManager.removeItem(at: change.result.coverURL)
        }
    }

    public func removeArtwork(gameID: UUID) throws {
        let directoryURL = try gameDirectoryURL(for: gameID, create: false)
        guard isSafeDescendant(directoryURL, of: storageRootURL),
              directoryURL.lastPathComponent == gameID.uuidString else {
            throw GameArtworkError.invalidGameIdentifier
        }
        if fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.removeItem(at: directoryURL)
        }
    }

    // MARK: Discovery

    private struct Candidate: Sendable {
        let url: URL
        let relativePath: String
        let width: Int
        let height: Int
        let fileSize: Int
        let modifiedAt: Date
        let metrics: ImageMetrics
        let nameScore: Int
        let backgroundScore: Double
        let logoScore: Double
        let standaloneScore: Double
        /// A backdrop for another scene. Alone it says nothing about the game.
        let isBackdrop: Bool

        private var fileName: String {
            url.deletingPathExtension().lastPathComponent.lowercased()
        }

        private var isInTitles: Bool { relativePath.lowercased().contains("/titles/") }

        private var fillsTheScreen: Bool {
            let ratio = Double(width) / Double(height)
            return metrics.alphaCoverage > 0.9 && ratio > 1.1 && ratio < 1.95 && min(width, height) >= 200
        }

        /// The whole title screen in one picture, as the game shows it.
        var isTitlePicture: Bool {
            isInTitles && fileName == "title" && fillsTheScreen && !metrics.isStockTitle
        }

        /// Older games keep the same picture under the name "splash". The
        /// numbered ones are the credits that go by before the title.
        var isSplashPicture: Bool {
            isInTitles && ["splash", "splash0"].contains(fileName) && fillsTheScreen && !metrics.isStockTitle
        }

        /// Any other colourful full screen the author put with the titles.
        /// Credits are plain text over black, so colour tells them apart.
        var isColourfulTitleArt: Bool {
            isInTitles && fillsTheScreen && !isBackdrop && !metrics.isStockTitle
                && nameScore >= 0 && metrics.chroma > 0.06
        }

        var colourScore: Double { metrics.chroma * 200 + metrics.entropy * 100 }
    }

    private struct CandidateFile: Sendable {
        let url: URL
        let relativePath: String
        let preliminaryNameScore: Int
        let fileSize: Int
        let modifiedAt: Date
    }

    private struct CandidateDiscovery: Sendable {
        let files: [CandidateFile]
        let systemHints: Set<String>
        let fingerprint: String
    }

    private struct ImageMetrics: Sendable {
        let alphaCoverage: Double
        let chroma: Double
        let entropy: Double
        /// The picture every new project starts with, not this game's own.
        let isStockTitle: Bool
    }

    private enum Plan: Sendable {
        case standalone(Candidate)
        /// `subtitle` is the second half of a logo saved in two layers.
        case composite(background: Candidate, logo: Candidate, subtitle: Candidate?)

        var sources: [Candidate] {
            switch self {
            case .standalone(let source): [source]
            case .composite(let background, let logo, let subtitle): [background, logo] + (subtitle.map { [$0] } ?? [])
            }
        }

        var fingerprintDescriptor: String {
            switch self {
            case .standalone:
                "standalone"
            case .composite(let background, let logo, let subtitle):
                "composite|background=\(background.relativePath)|logo=\(logo.relativePath)"
                    + (subtitle.map { "|subtitle=\($0.relativePath)" } ?? "")
            }
        }
    }

    private struct SearchDirectory: Sendable {
        let components: [String]
        let recursivelyOneLevel: Bool
        let broad: Bool
    }

    private func discoverCandidateFiles(engine: EngineKind, rootURL: URL) throws -> CandidateDiscovery {
        guard fileManager.fileExists(atPath: rootURL.path),
              let rootValues = try? rootURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              rootValues.isDirectory == true,
              rootValues.isSymbolicLink != true else {
            throw GameArtworkError.unsafeSource(rootURL.lastPathComponent)
        }
        let systemHints = systemTitleHints(engine: engine, rootURL: rootURL)
        var filesByPath: [String: CandidateFile] = [:]

        for directory in searchDirectories(for: engine) {
            try Task.checkCancellation()
            guard let directoryURL = resolveCaseInsensitiveDirectory(
                components: directory.components,
                below: rootURL
            ) else { continue }
            let children = try fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )
            var files = children
            if directory.recursivelyOneLevel {
                for child in children {
                    let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
                    let nested = (try? fileManager.contentsOfDirectory(
                        at: child,
                        includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
                        options: [.skipsHiddenFiles]
                    )) ?? []
                    files.append(contentsOf: nested)
                }
            }
            for url in files {
                let name = url.deletingPathExtension().lastPathComponent.lowercased()
                guard supportedExtensions.contains(url.pathExtension.lowercased()),
                      (!directory.broad || isPositiveBroadName(name, hints: systemHints)) else { continue }
                let relative = relativePath(of: url, below: rootURL)
                let values = try? url.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey
                ])
                guard let relative,
                      values?.isRegularFile == true,
                      values?.isSymbolicLink != true else { continue }
                let preliminary = preliminaryNameScore(name: name, relativePath: relative, hints: systemHints)
                let key = url.standardizedFileURL.path
                if preliminary > (filesByPath[key]?.preliminaryNameScore ?? Int.min) {
                    filesByPath[key] = CandidateFile(
                        url: url,
                        relativePath: relative,
                        preliminaryNameScore: preliminary,
                        fileSize: values?.fileSize ?? 0,
                        modifiedAt: values?.contentModificationDate ?? .distantPast
                    )
                }
            }
        }

        let rankedFiles = Array(filesByPath.values.sorted {
            if $0.preliminaryNameScore != $1.preliminaryNameScore {
                return $0.preliminaryNameScore > $1.preliminaryNameScore
            }
            return $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }.prefix(limits.maximumCandidates))

        var fingerprintHasher = SHA256()
        fingerprintHasher.update(data: Data("discovery-v1|\(engine.rawValue)\n".utf8))
        for file in rankedFiles.sorted(by: { $0.relativePath < $1.relativePath }) {
            fingerprintHasher.update(data: Data(
                "\(file.relativePath)|\(file.preliminaryNameScore)|\(file.fileSize)|\(file.modifiedAt.timeIntervalSinceReferenceDate.bitPattern)\n".utf8
            ))
        }
        let fingerprint = fingerprintHasher.finalize()
            .map { String(format: "%02x", $0) }
            .joined()

        return CandidateDiscovery(
            files: rankedFiles,
            systemHints: systemHints,
            fingerprint: fingerprint
        )
    }

    private func validatedCandidates(
        from files: [CandidateFile],
        systemHints: Set<String>
    ) throws -> [Candidate] {
        var candidates: [Candidate] = []
        for file in files {
            try Task.checkCancellation()
            if let candidate = try? validatedImage(
                at: file.url,
                relativePath: file.relativePath,
                preliminaryNameScore: file.preliminaryNameScore,
                systemHints: systemHints
            ) {
                candidates.append(candidate)
            }
        }
        return candidates
    }

    private func searchDirectories(for engine: EngineKind) -> [SearchDirectory] {
        switch engine {
        case .rgssXP, .rgssVX, .rgssVXAce:
            return [
                SearchDirectory(components: ["Graphics", "Titles"], recursivelyOneLevel: false, broad: false),
                SearchDirectory(components: ["Graphics", "Titles1"], recursivelyOneLevel: false, broad: false),
                SearchDirectory(components: ["Graphics", "Titles2"], recursivelyOneLevel: false, broad: false),
                // Useful XP candidates live at this root. Descending into its
                // Battle/UI trees would enumerate thousands of unrelated art.
                SearchDirectory(components: ["Graphics", "Pictures"], recursivelyOneLevel: false, broad: true),
                SearchDirectory(components: ["Graphics", "UI", "Load"], recursivelyOneLevel: false, broad: false),
                SearchDirectory(components: ["Graphics", "Kurokun_UI", "Load"], recursivelyOneLevel: false, broad: false),
                SearchDirectory(components: ["Graphics", "System"], recursivelyOneLevel: false, broad: true)
            ]
        case .gameMaker8:
            // GameMaker keeps its title art inside the executable; loose images
            // live in data/image in many fangames.
            return [
                SearchDirectory(components: ["data", "image"], recursivelyOneLevel: false, broad: true),
                SearchDirectory(components: ["data"], recursivelyOneLevel: false, broad: true)
            ]
        case .rmmv, .rmmz:
            return ["", "www"].flatMap { prefix -> [SearchDirectory] in
                let base = prefix.isEmpty ? [] : [prefix]
                return [
                    SearchDirectory(components: base + ["img", "titles1"], recursivelyOneLevel: false, broad: false),
                    SearchDirectory(components: base + ["img", "titles2"], recursivelyOneLevel: false, broad: false),
                    SearchDirectory(components: base + ["img", "pictures"], recursivelyOneLevel: false, broad: true),
                    SearchDirectory(components: base + ["img", "system"], recursivelyOneLevel: false, broad: true)
                ]
            }
        }
    }

    private var supportedExtensions: Set<String> { ["png", "jpg", "jpeg", "gif", "webp"] }

    private func isPositiveBroadName(_ name: String, hints: Set<String>) -> Bool {
        if hints.contains(name) { return true }
        let positives = ["logo", "title", "titulo", "intro", "cover", "boxart", "keyart", "background", "splash"]
        return positives.contains { name.contains($0) }
    }

    private func preliminaryNameScore(name: String, relativePath: String, hints: Set<String>) -> Int {
        var score = 0
        let path = relativePath.lowercased()
        if path.contains("/titles1/") || path.contains("/titles2/") { score += 100 }
        else if path.contains("/titles/") { score += 90 }
        else if path.contains("/pictures/") { score += 35 }
        else if path.contains("/ui/load/") { score += 80 }
        if hints.contains(name) { score += 220 }
        if name.contains("armatitulo") || name.contains("pu-intro2") { score += 260 }
        if name.contains("introbg") { score += 180 }
        if name.contains("pokelogo") || name == "logo" || name.hasPrefix("logo") { score += 150 }
        if name == "title" || name.contains("title") || name.contains("titulo") { score += 110 }
        if name.contains("cover") || name.contains("boxart") || name.contains("keyart") { score += 170 }
        if name.contains("background") || name == "bg" { score += 90 }
        for negative in ["credit", "start", "button", "cursor", "particle", "shine", "effect", "battle", "map", "character", "overlay"] where name.contains(negative) {
            score -= 180
        }
        if name.contains("splash") || name.contains("custom_background") || name.contains("custom_pokelogo") {
            score -= 70
        }
        for leftover in ["low res", "lowres", "preview", "antiguo", "copia", "copy", ".old", "_old", "-old"]
        where name.contains(leftover) {
            score -= 190
        }
        return score
    }

    private func validatedImage(
        at url: URL,
        relativePath: String,
        preliminaryNameScore: Int? = nil,
        systemHints: Set<String> = []
    ) throws -> Candidate {
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey
        ])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw GameArtworkError.unsafeSource(url.lastPathComponent)
        }
        let size = values.fileSize ?? 0
        guard size > 0, size <= limits.maximumFileBytes else { throw GameArtworkError.imageTooLarge }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw GameArtworkError.unsupportedImage }
        guard width <= limits.maximumDimension,
              height <= limits.maximumDimension,
              height > 0,
              width <= limits.maximumPixelCount / height else {
            throw GameArtworkError.imageTooLarge
        }
        let metrics = try imageMetrics(source: source)
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        let nameScore = preliminaryNameScore ?? self.preliminaryNameScore(
            name: name,
            relativePath: relativePath,
            hints: systemHints
        )
        let ratio = Double(width) / Double(height)
        let aspectScore = max(0, 38 - abs(ratio - (4.0 / 3.0)) * 65)
        let areaScore = min(32, log2(max(Double(width) * Double(height), 1)) * 1.8)
        let tinyPenalty = min(width, height) < 120 ? 220.0 : 0
        let extremePenalty = ratio > 3.2 || ratio < 0.45 ? 180.0 : 0
        let path = relativePath.lowercased()
        let explicitStandalone = name.contains("armatitulo") || name.contains("pu-intro2") || name.contains("intrologo") || name.contains("cover") || name.contains("boxart") || name.contains("keyart")
        let isBackdrop = name.contains("introbg") || (path.contains("/pictures/") && name.contains("background"))
        let isOverlay = metrics.alphaCoverage < 0.86
        // "label" and a see-through "title" or "splash" are the logo of the
        // games that draw it over a moving scene.
        let logoName = !isBackdrop && (name.contains("logo") || path.contains("/titles2/")
            || (isOverlay && path.contains("/titles/") && ["label", "title", "splash"].contains(name)))
        let backgroundName = name.contains("introbg") || name.contains("background") || name == "bg" || path.contains("/titles1/") || name == "title"
        let quality = metrics.chroma * 30 + metrics.entropy * 18

        let backgroundScore = Double(nameScore)
            + (backgroundName ? 145 : 0)
            + (metrics.alphaCoverage > 0.88 ? 45 : -30)
            + aspectScore + areaScore + quality
            - tinyPenalty - extremePenalty
            - (explicitStandalone ? 170 : 0)
            - (metrics.isStockTitle ? 400 : 0)
        let logoScore = Double(nameScore)
            + (logoName ? 170 : 0)
            + (metrics.alphaCoverage > 0.02 && metrics.alphaCoverage < 0.86 ? 65 : 0)
            + metrics.chroma * 95 + metrics.entropy * 24 + areaScore
            - tinyPenalty - extremePenalty
            - (name.contains("custom_pokelogo") ? 170 : 0)
            - (isBackdrop ? 260 : 0)
            // logo2, logo3… are the shine and the outline of the first one.
            - (logoName && (name.last.map { "23456789".contains($0) } ?? false) ? 90 : 0)
        let standaloneScore = Double(nameScore)
            + (explicitStandalone ? 240 : 0)
            + (ratio > 1.08 && ratio < 1.75 ? 80 : 0)
            + aspectScore + areaScore + quality
            - tinyPenalty - extremePenalty
            - (name.contains("splash") ? 130 : 0)
            - (isBackdrop ? 170 : 0)

        return Candidate(
            url: url,
            relativePath: relativePath,
            width: width,
            height: height,
            fileSize: size,
            modifiedAt: values.contentModificationDate ?? .distantPast,
            metrics: metrics,
            nameScore: nameScore,
            backgroundScore: backgroundScore,
            logoScore: logoScore,
            standaloneScore: standaloneScore,
            isBackdrop: isBackdrop
        )
    }

    private func choosePlan(from candidates: [Candidate]) -> Plan? {
        guard !candidates.isEmpty else { return nil }
        let standalone = candidates.max { lhs, rhs in
            scoreOrder(lhs.standaloneScore, lhs.relativePath, rhs.standaloneScore, rhs.relativePath)
        }
        let background = candidates.max { lhs, rhs in
            scoreOrder(lhs.backgroundScore, lhs.relativePath, rhs.backgroundScore, rhs.relativePath)
        }
        let logo = candidates.max { lhs, rhs in
            scoreOrder(lhs.logoScore, lhs.relativePath, rhs.logoScore, rhs.relativePath)
        }

        if let standalone, standalone.standaloneScore >= 520 {
            return .standalone(standalone)
        }
        let drawnLogo = logo.flatMap { $0.logoScore >= 290 ? $0 : nil }
        if let title = candidates.first(where: \.isTitlePicture) {
            guard let drawnLogo, drawnLogo.url != title.url, !shows(drawnLogo, in: title) else {
                return .standalone(title)
            }
            return .composite(background: title, logo: drawnLogo, subtitle: subtitle(of: drawnLogo, among: candidates))
        }
        if let background, let drawnLogo,
           background.url != drawnLogo.url,
           background.backgroundScore >= 250 {
            return .composite(
                background: background,
                logo: drawnLogo,
                subtitle: subtitle(of: drawnLogo, among: candidates)
            )
        }
        if let splash = candidates.first(where: \.isSplashPicture) {
            return .standalone(splash)
        }
        if let art = candidates.filter(\.isColourfulTitleArt).max(by: {
            scoreOrder($0.colourScore, $0.relativePath, $1.colourScore, $1.relativePath)
        }) {
            return .standalone(art)
        }
        if let standalone, standalone.standaloneScore >= 180 {
            return .standalone(standalone)
        }
        if let background, background.backgroundScore >= 180 {
            return .standalone(background)
        }
        if let logo, logo.logoScore >= 220 {
            return .standalone(logo)
        }
        return nil
    }

    /// Many games save "Pokémon" and their own name as two layers of the same
    /// size, meant to be drawn one over the other.
    private func subtitle(of logo: Candidate, among candidates: [Candidate]) -> Candidate? {
        guard logo.url.deletingPathExtension().lastPathComponent.lowercased() == "pokelogo",
              let second = candidates.first(where: {
                  $0.url.deletingLastPathComponent() == logo.url.deletingLastPathComponent()
                      && $0.url.deletingPathExtension().lastPathComponent.lowercased() == "pokelogo2"
              }),
              second.width == logo.width, second.height == logo.height,
              let below = try? decodedImage(logo.url), let above = try? decodedImage(second.url),
              let belowPixels = rgbaSamples(image: below, width: 96, height: 72),
              let abovePixels = rgbaSamples(image: above, width: 96, height: 72) else { return nil }
        let drawn = abovePixels.count { $0.a > 60 }
        let shared = zip(belowPixels, abovePixels).count { $0.a > 60 && $1.a > 60 }
        // A second layer that covers the first is another version of it.
        return drawn > 0 && Double(shared) / Double(drawn) < 0.35 ? second : nil
    }

    /// Whether the title picture already has this logo drawn, at any size, so
    /// the cover does not show it twice.
    private func shows(_ logo: Candidate, in title: Candidate) -> Bool {
        guard let titleImage = try? decodedImage(title.url),
              let decodedLogo = try? decodedImage(logo.url) else { return false }
        let logoImage = croppedToVisibleAlpha(decodedLogo) ?? decodedLogo
        let width = 128
        let height = max(1, width * titleImage.height / titleImage.width)
        guard let canvas = rgbaSamples(image: titleImage, width: width, height: height) else { return false }
        for logoWidth in stride(from: 40, through: 120, by: 4) {
            let logoHeight = logoWidth * logoImage.height / logoImage.width
            guard logoHeight >= 8, logoHeight <= height,
                  let pixels = rgbaSamples(image: logoImage, width: logoWidth, height: logoHeight) else { continue }
            let solid = pixels.enumerated().compactMap { index, pixel -> (x: Int, y: Int, pixel: Pixel)? in
                pixel.a > 230 && index % 3 == 0 ? (index % logoWidth, index / logoWidth, pixel) : nil
            }
            guard solid.count > 40 else { continue }
            let limit = solid.count * 3 * 26
            for y in stride(from: 0, through: height - logoHeight, by: 1) {
                for x in stride(from: 0, through: width - logoWidth, by: 1) {
                    var difference = 0
                    for sample in solid {
                        let pixel = canvas[(y + sample.y) * width + x + sample.x]
                        difference += abs(Int(pixel.r) - Int(sample.pixel.r))
                            + abs(Int(pixel.g) - Int(sample.pixel.g))
                            + abs(Int(pixel.b) - Int(sample.pixel.b))
                        if difference > limit { break }
                    }
                    if difference <= limit { return true }
                }
            }
        }
        return false
    }

    private func scoreOrder(_ leftScore: Double, _ leftPath: String, _ rightScore: Double, _ rightPath: String) -> Bool {
        if leftScore != rightScore { return leftScore < rightScore }
        return leftPath.localizedStandardCompare(rightPath) == .orderedDescending
    }

    // MARK: Rendering and palette

    private func render(plan: Plan) throws -> CGImage {
        switch plan {
        case .standalone(let candidate):
            return try render(background: decodedImage(candidate.url), logo: nil)
        case .composite(let background, let logo, let subtitle):
            let backgroundImage = try decodedImage(background.url), firstLayer = try decodedImage(logo.url)
            return try render(
                background: backgroundImage,
                logo: subtitle.flatMap { try stacked(firstLayer, below: decodedImage($0.url)) } ?? firstLayer
            )
        }
    }

    private func render(background backgroundImage: CGImage, logo decodedLogo: CGImage?) throws -> CGImage {
        guard let context = CGContext(
            data: nil,
            width: limits.outputWidth,
            height: limits.outputHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw GameArtworkError.renderingFailed }
        context.setFillColor(CGColor(red: 0.045, green: 0.06, blue: 0.09, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: limits.outputWidth, height: limits.outputHeight))
        context.interpolationQuality = .high

        context.draw(backgroundImage, in: aspectFillRect(image: backgroundImage))
        if let decodedLogo {
            let logoImage = croppedToVisibleAlpha(decodedLogo) ?? decodedLogo
            // A see-through picture that reaches every edge is the whole title
            // screen with a hole for the scene, so it goes where it was drawn.
            if logoImage.width * 10 >= backgroundImage.width * 9,
               logoImage.height * 10 >= backgroundImage.height * 9 {
                context.draw(decodedLogo, in: aspectFillRect(image: decodedLogo))
                guard let image = context.makeImage() else { throw GameArtworkError.renderingFailed }
                return image
            }
            let maximumWidth = CGFloat(limits.outputWidth) * 0.76
            let maximumHeight = CGFloat(limits.outputHeight) * 0.50
            let scale = min(maximumWidth / CGFloat(logoImage.width), maximumHeight / CGFloat(logoImage.height))
            let width = CGFloat(logoImage.width) * scale
            let height = CGFloat(logoImage.height) * scale
            let rect = CGRect(
                x: (CGFloat(limits.outputWidth) - width) / 2,
                y: (CGFloat(limits.outputHeight) - height) / 2,
                width: width,
                height: height
            )
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: CGColor(gray: 0, alpha: 0.60))
            context.draw(logoImage, in: rect)
            context.restoreGState()
        }
        guard let image = context.makeImage() else { throw GameArtworkError.renderingFailed }
        return image
    }

    private func stacked(_ below: CGImage, below above: CGImage) -> CGImage? {
        guard let context = CGContext(
            data: nil,
            width: below.width,
            height: below.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let area = CGRect(x: 0, y: 0, width: below.width, height: below.height)
        context.draw(below, in: area)
        context.draw(above, in: area)
        return context.makeImage()
    }

    private func decodedImage(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw GameArtworkError.unsupportedImage
        }
        let maximum = max(limits.outputWidth, limits.outputHeight) * 2
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw GameArtworkError.unsupportedImage
        }
        return image
    }

    private func aspectFillRect(image: CGImage) -> CGRect {
        let targetWidth = CGFloat(limits.outputWidth)
        let targetHeight = CGFloat(limits.outputHeight)
        let scale = max(targetWidth / CGFloat(image.width), targetHeight / CGFloat(image.height))
        let width = CGFloat(image.width) * scale
        let height = CGFloat(image.height) * scale
        return CGRect(x: (targetWidth - width) / 2, y: (targetHeight - height) / 2, width: width, height: height)
    }

    private func imageMetrics(source: CGImageSource) throws -> ImageMetrics {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 96,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let samples = rgbaSamples(image: image, width: 64, height: 64) else {
            throw GameArtworkError.unsupportedImage
        }
        var visible = 0
        var chroma = 0.0
        var histogram = [Int](repeating: 0, count: 16)
        for pixel in samples {
            guard pixel.a > 20 else { continue }
            visible += 1
            let high = max(pixel.r, pixel.g, pixel.b)
            let low = min(pixel.r, pixel.g, pixel.b)
            chroma += Double(high - low) / 255.0
            let luminance = (54 * Int(pixel.r) + 183 * Int(pixel.g) + 19 * Int(pixel.b)) / 256
            histogram[min(15, luminance / 16)] += 1
        }
        guard visible > 0 else {
            return ImageMetrics(alphaCoverage: 0, chroma: 0, entropy: 0, isStockTitle: false)
        }
        var entropy = 0.0
        for count in histogram where count > 0 {
            let probability = Double(count) / Double(visible)
            entropy -= probability * log2(probability)
        }
        return ImageMetrics(
            alphaCoverage: Double(visible) / Double(max(samples.count, 1)),
            chroma: chroma / Double(visible),
            entropy: entropy / 4.0,
            isStockTitle: visible == samples.count && isStockTitle(samples)
        )
    }

    /// The title pictures that come with the kits most fan games start from.
    /// Each one is an 8×8 grid of its average colours, four bits per channel,
    /// so a different version number or compression still matches.
    private static let stockTitles: [[Int]] = [
        "54065176186376475264154002723898688777898758805813a03a35949babbaabadd18c14a15b29c8ccbccdddcee29d"
            + "24a25a18c7b9cc8eeecee2ad23924916b6ca9cabee8ee29c000000000000000000000000431431430650650650650650",
        "1323433543674673651441437776679868877779878866777ab79b67989a89a67a79a7ab777aa8a98cbbbbaa98aa8777"
            + "355876d96db6db6d96876355345355677ba7a96677355345000111555666555555111000153153243243243243153153",
        "1cd1de2de4ef4ef5efaddbcc2ef4ef7efaffbffdffcdcabbaffcffcffdffeffddcdccbbadeefffeffeffeffbccccbcba"
            + "888fffffffffeeecddccb987888eeeffffffdeddeecdcbaacbbeeeffffffeeefffefeeddffefffffffffffffffffffff"
    ].map { $0.compactMap(\.hexDigitValue) }

    private func isStockTitle(_ samples: [Pixel]) -> Bool {
        var grid = [Int](repeating: 0, count: 8 * 8 * 3)
        for (index, pixel) in samples.enumerated() {
            let cell = (index / 64 / 8 * 8 + index % 64 / 8) * 3
            grid[cell] += Int(pixel.r)
            grid[cell + 1] += Int(pixel.g)
            grid[cell + 2] += Int(pixel.b)
        }
        return Self.stockTitles.contains { stock in
            let difference = zip(grid, stock).reduce(0) { $0 + abs($1.0 / 64 - ($1.1 * 16 + 8)) }
            return difference < 12 * stock.count
        }
    }

    private struct Pixel {
        let r: UInt8
        let g: UInt8
        let b: UInt8
        let a: UInt8
    }

    private func rgbaSamples(image: CGImage, width: Int, height: Int) -> [Pixel]? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 0, to: bytes.count, by: 4).map {
            Pixel(r: bytes[$0], g: bytes[$0 + 1], b: bytes[$0 + 2], a: bytes[$0 + 3])
        }
    }

    private func croppedToVisibleAlpha(_ image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              width <= limits.maximumPixelCount / height,
              let pixels = rgbaSamples(image: image, width: width, height: height) else { return nil }
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x].a > 12 {
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let rect = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        return image.cropping(to: rect)
    }

    private func palette(for image: CGImage) -> GameArtworkPalette {
        guard let pixels = rgbaSamples(image: image, width: 64, height: 48) else { return .fallback }
        var histogram: [Int: (count: Int, red: Double, green: Double, blue: Double)] = [:]
        for pixel in pixels where pixel.a > 160 {
            let r = Int(pixel.r) >> 4
            let g = Int(pixel.g) >> 4
            let b = Int(pixel.b) >> 4
            let key = (r << 8) | (g << 4) | b
            var bucket = histogram[key] ?? (0, 0, 0, 0)
            bucket.count += 1
            bucket.red += Double(pixel.r) / 255
            bucket.green += Double(pixel.g) / 255
            bucket.blue += Double(pixel.b) / 255
            histogram[key] = bucket
        }
        guard !histogram.isEmpty else { return .fallback }
        let dominant = histogram.values.max { $0.count < $1.count }!
        let background = AppRGBAColor(
            red: dominant.red / Double(dominant.count),
            green: dominant.green / Double(dominant.count),
            blue: dominant.blue / Double(dominant.count)
        )
        let rankedAccent = histogram.values.max { left, right in
            accentWeight(left) < accentWeight(right)
        } ?? dominant
        var accent = AppRGBAColor(
            red: rankedAccent.red / Double(rankedAccent.count),
            green: rankedAccent.green / Double(rankedAccent.count),
            blue: rankedAccent.blue / Double(rankedAccent.count)
        )
        let surface = mixed(background, with: preferredText(on: background) == .white ? .white : .black, amount: 0.10)
        if GameArtworkPalette.contrastRatio(accent, surface) < 3 {
            let whiteCandidate = mixed(accent, with: .white, amount: 0.42)
            let blackCandidate = mixed(accent, with: .black, amount: 0.42)
            accent = GameArtworkPalette.contrastRatio(whiteCandidate, surface) >= GameArtworkPalette.contrastRatio(blackCandidate, surface)
                ? whiteCandidate : blackCandidate
        }
        if GameArtworkPalette.contrastRatio(accent, surface) < 3 {
            accent = GameArtworkPalette.contrastRatio(.white, surface) >= 3 ? .white : .black
        }
        return GameArtworkPalette(
            background: background,
            surface: surface,
            accent: accent,
            onBackground: preferredText(on: background),
            onSurface: preferredText(on: surface),
            onAccent: preferredText(on: accent)
        )
    }

    private func accentWeight(_ bucket: (count: Int, red: Double, green: Double, blue: Double)) -> Double {
        let divisor = Double(max(bucket.count, 1))
        let r = bucket.red / divisor
        let g = bucket.green / divisor
        let b = bucket.blue / divisor
        let saturation = max(r, g, b) - min(r, g, b)
        let brightness = max(r, g, b)
        let usableBrightness = brightness > 0.12 && brightness < 0.95 ? 1.0 : 0.25
        return saturation * usableBrightness * log2(Double(bucket.count) + 2)
    }

    private func mixed(_ color: AppRGBAColor, with other: AppRGBAColor, amount: Double) -> AppRGBAColor {
        AppRGBAColor(
            red: color.red * (1 - amount) + other.red * amount,
            green: color.green * (1 - amount) + other.green * amount,
            blue: color.blue * (1 - amount) + other.blue * amount
        )
    }

    private func preferredText(on color: AppRGBAColor) -> AppRGBAColor {
        GameArtworkPalette.contrastRatio(.white, color) >= GameArtworkPalette.contrastRatio(.black, color) ? .white : .black
    }

    // MARK: Persistence and safety

    private func publish(
        image: CGImage,
        selection: GameArtworkSelection,
        fingerprint: String,
        relativePaths: [String],
        discoveryFingerprint: String?,
        gameID: UUID,
        removesPreviousCovers: Bool,
        preparedToken: UUID?
    ) throws -> GameArtworkResult {
        let directoryURL = try gameDirectoryURL(for: gameID, create: true)
        let prefix = selection == .automatic ? "automatic" : "manual"
        // Prepared files are intentionally unique. A second picker operation
        // must never overwrite the first operation's staged bytes before the
        // coordinator has performed its compare-and-swap.
        let preparedSuffix = preparedToken.map { "-prepared-\($0.uuidString.lowercased())" } ?? ""
        let coverFileName = "\(prefix)-\(fingerprint.prefix(20))\(preparedSuffix).png"
        let coverURL = directoryURL.appendingPathComponent(coverFileName, isDirectory: false)
        guard isSafeDescendant(coverURL, of: directoryURL) else { throw GameArtworkError.invalidStorageRoot }
        // Cache hits return before publication. A regeneration therefore
        // always replaces a same-named corrupt output atomically.
        let pngData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            pngData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { throw GameArtworkError.renderingFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw GameArtworkError.renderingFailed }
        try (pngData as Data).write(to: coverURL, options: .atomic)
        let record = GameArtworkRecord(
            selection: selection,
            coverFileName: coverFileName,
            sourceFingerprint: fingerprint,
            sourceRelativePaths: relativePaths,
            discoveryFingerprint: discoveryFingerprint,
            palette: palette(for: image)
        )
        let manifestURL = directoryURL.appendingPathComponent("manifest.json", isDirectory: false)
        let manifestData = try encoder.encode(record)
        // Return the exact representation persisted on disk. ISO-8601 encoding
        // has coarser precision than `Date`, so returning the in-memory value
        // would make a cache miss and its immediately following cache hit differ.
        let persistedRecord = try decoder.decode(GameArtworkRecord.self, from: manifestData)
        // A prepared change publishes immutable bytes only. The internal
        // manifest and old covers remain authoritative until the owning
        // library record has been durably persisted and explicitly commits.
        if preparedToken == nil {
            try manifestData.write(to: manifestURL, options: .atomic)
            if removesPreviousCovers {
                try? removeOrphanedCovers(in: directoryURL, keeping: coverFileName)
            }
        }
        return GameArtworkResult(record: persistedRecord, coverURL: coverURL, didRegenerate: true)
    }

    private func internalRecord(in directoryURL: URL) throws -> GameArtworkRecord? {
        let manifestURL = directoryURL.appendingPathComponent("manifest.json", isDirectory: false)
        guard fileManager.fileExists(atPath: manifestURL.path) else { return nil }
        let values = try manifestURL.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
        ])
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let size = values.fileSize,
              size > 0,
              size <= 1_048_576 else {
            throw GameArtworkError.cacheCorrupted
        }
        return try decoder.decode(GameArtworkRecord.self, from: Data(contentsOf: manifestURL))
    }

    private func removeOrphanedCovers(in directoryURL: URL, keeping coverFileName: String) throws {
        let entries = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        for entry in entries {
            let name = entry.lastPathComponent
            guard name != coverFileName,
                  name != "manifest.json",
                  (name.hasPrefix("automatic-") || name.hasPrefix("manual-")),
                  name.hasSuffix(".png"),
                  isSafeDescendant(entry, of: directoryURL),
                  let values = try? entry.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true else { continue }
            try? fileManager.removeItem(at: entry)
        }
    }

    private func gameDirectoryURL(for gameID: UUID, create: Bool) throws -> URL {
        let rootURL = storageRootURL.standardizedFileURL
        if create {
            try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        }
        if let rootValues = try? rootURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
           rootValues.isSymbolicLink == true || (create && rootValues.isDirectory != true) {
            throw GameArtworkError.invalidStorageRoot
        }
        let directoryURL = rootURL.appendingPathComponent(gameID.uuidString, isDirectory: true)
        guard directoryURL.lastPathComponent == gameID.uuidString else {
            throw GameArtworkError.invalidGameIdentifier
        }
        guard isSafeDescendant(directoryURL, of: rootURL) else {
            throw GameArtworkError.invalidStorageRoot
        }
        if create, !fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: false)
        }
        if fileManager.fileExists(atPath: directoryURL.path) {
            let values = try directoryURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw GameArtworkError.invalidStorageRoot
            }
        }
        return directoryURL
    }

    private func gameID(for coverURL: URL) throws -> UUID {
        let directoryURL = coverURL.deletingLastPathComponent().standardizedFileURL
        guard isSafeDescendant(directoryURL, of: storageRootURL),
              let gameID = UUID(uuidString: directoryURL.lastPathComponent),
              directoryURL == storageRootURL.standardizedFileURL
                .appendingPathComponent(gameID.uuidString, isDirectory: true) else {
            throw GameArtworkError.invalidGameIdentifier
        }
        return gameID
    }

    private func validatedCachedCoverURL(
        for record: GameArtworkRecord,
        gameID: UUID,
        directoryURL: URL
    ) throws -> URL {
        guard let coverURL = coverURL(for: record, gameID: gameID),
              coverURL.deletingLastPathComponent().standardizedFileURL == directoryURL.standardizedFileURL,
              isSafeDescendant(coverURL, of: directoryURL) else {
            throw GameArtworkError.cacheCorrupted
        }
        let values = try coverURL.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
        ])
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let size = values.fileSize,
              size > 0,
              size <= limits.maximumFileBytes,
              let imageSource = CGImageSourceCreateWithURL(coverURL as CFURL, nil),
              CGImageSourceGetCount(imageSource) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width == limits.outputWidth,
              height == limits.outputHeight,
              CGImageSourceGetStatus(imageSource) == .statusComplete,
              CGImageSourceGetStatusAtIndex(imageSource, 0) == .statusComplete else {
            throw GameArtworkError.cacheCorrupted
        }
        return coverURL
    }

    private func sourceFingerprint(
        for sources: [Candidate],
        selection: GameArtworkSelection,
        planDescriptor: String
    ) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data(
            "artwork-v\(GameArtworkRecord.currentGeneratorVersion)|\(selection.rawValue)|\(planDescriptor)\n".utf8
        ))
        for source in sources.sorted(by: { $0.relativePath < $1.relativePath }) {
            hasher.update(data: Data("\(source.relativePath)|\(source.fileSize)|\(source.width)x\(source.height)\n".utf8))
            let handle = try FileHandle(forReadingFrom: source.url)
            defer { try? handle.close() }
            while let data = try handle.read(upToCount: 64 * 1_024), !data.isEmpty {
                try Task.checkCancellation()
                hasher.update(data: data)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func cachedAutomaticSourcesAreUnchanged(
        _ record: GameArtworkRecord,
        rootURL: URL
    ) throws -> Bool {
        guard record.selection == .automatic,
              record.sourceRelativePaths.count == 1 || record.sourceRelativePaths.count == 2 else {
            return false
        }
        if let first = record.sourceRelativePaths.first, record.sourceRelativePaths.count == 1,
           let package = GamePackedTitles(relativePath: first, below: rootURL) {
            return record.sourceFingerprint == packedFingerprint(package)
        }
        var sources: [Candidate] = []
        for relativePath in record.sourceRelativePaths {
            try Task.checkCancellation()
            let candidateURL = rootURL.appendingPathComponent(relativePath, isDirectory: false)
            guard self.relativePath(of: candidateURL, below: rootURL) == relativePath,
                  let candidate = try? validatedImage(
                    at: candidateURL,
                    relativePath: relativePath
                  ) else {
                return false
            }
            sources.append(candidate)
        }
        let descriptor: String
        if sources.count == 1 {
            descriptor = "standalone"
        } else {
            descriptor = "composite|background=\(sources[0].relativePath)|logo=\(sources[1].relativePath)"
        }
        return try sourceFingerprint(
            for: sources,
            selection: .automatic,
            planDescriptor: descriptor
        ) == record.sourceFingerprint
    }

    private func systemTitleHints(engine: EngineKind, rootURL: URL) -> Set<String> {
        guard engine == .rmmv || engine == .rmmz else { return [] }
        for components in [["data", "System.json"], ["www", "data", "System.json"]] {
            guard let url = resolveCaseInsensitiveFile(components: components, below: rootURL),
                  let resourceValues = try? url.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
                  ]),
                  resourceValues.isRegularFile == true,
                  resourceValues.isSymbolicLink != true,
                  let size = resourceValues.fileSize,
                  size > 0,
                  size <= 1_048_576,
                  let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let titleValues = [object["title1Name"] as? String, object["title2Name"] as? String]
            let hints = Set(titleValues.compactMap { value in
                value?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).lowercased()
            }.filter { !$0.isEmpty })
            if !hints.isEmpty { return hints }
        }
        return []
    }

    private func resolveCaseInsensitiveDirectory(components: [String], below rootURL: URL) -> URL? {
        var current = rootURL.standardizedFileURL
        for component in components {
            guard let match = (try? fileManager.contentsOfDirectory(
                at: current,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ))?.first(where: { $0.lastPathComponent.compare(component, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }),
            let values = try? match.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
            values.isDirectory == true, values.isSymbolicLink != true,
            isSafeDescendant(match, of: rootURL) else { return nil }
            current = match
        }
        return current
    }

    private func resolveCaseInsensitiveFile(components: [String], below rootURL: URL) -> URL? {
        guard let fileName = components.last,
              let directory = resolveCaseInsensitiveDirectory(components: Array(components.dropLast()), below: rootURL) else { return nil }
        return (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ))?.first(where: {
            $0.lastPathComponent.compare(fileName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        })
    }

    private func relativePath(of url: URL, below rootURL: URL) -> String? {
        let root = rootURL.standardizedFileURL.resolvingSymlinksInPath().path
        let candidate = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard candidate.hasPrefix(root + "/") else { return nil }
        return String(candidate.dropFirst(root.count + 1))
    }

    private nonisolated static func isSafeLeafName(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && !value.contains("/") && !value.contains("\\")
            && URL(fileURLWithPath: value).lastPathComponent == value
    }

    private func isSafeDescendant(_ candidateURL: URL, of rootURL: URL) -> Bool {
        let root = rootURL.standardizedFileURL.resolvingSymlinksInPath().path
        let candidate = candidateURL.standardizedFileURL.resolvingSymlinksInPath().path
        return candidate == root || candidate.hasPrefix(root + "/")
    }
}
