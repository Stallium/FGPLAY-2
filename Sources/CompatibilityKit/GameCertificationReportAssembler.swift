import CryptoKit
import Foundation

public struct CertificationArtifactPaths: Codable, Hashable, Sendable {
    public let gameRootPath: String
    public let profilePayloadPath: String
    public let helperVariantPath: String
    public let appBundlePath: String

    public init(gameRootPath: String, profilePayloadPath: String, helperVariantPath: String, appBundlePath: String) {
        self.gameRootPath = gameRootPath
        self.profilePayloadPath = profilePayloadPath
        self.helperVariantPath = helperVariantPath
        self.appBundlePath = appBundlePath
    }
}

public struct CertificationSmokeArtifact: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String
    public let stableGameplaySeconds: TimeInterval
    public let bindingValidation: CertificationHashedArtifact
    public let campaignSeed: CertificationHashedArtifact
    public let profilePayload: CertificationHashedArtifact

    public init(
        path: String,
        sha256: String,
        stableGameplaySeconds: TimeInterval,
        bindingValidation: CertificationHashedArtifact,
        campaignSeed: CertificationHashedArtifact,
        profilePayload: CertificationHashedArtifact
    ) {
        self.path = path
        self.sha256 = sha256
        self.stableGameplaySeconds = stableGameplaySeconds
        self.bindingValidation = bindingValidation
        self.campaignSeed = campaignSeed
        self.profilePayload = profilePayload
    }
}

public struct CertificationHashedArtifact: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String

    public init(path: String, sha256: String) {
        self.path = path
        self.sha256 = sha256
    }
}

public struct CertificationAutomationQuality: Codable, Hashable, Sendable {
    public let framesOver33Milliseconds: Int
    public let framesOver50Milliseconds: Int
    public let framesOver100Milliseconds: Int
    public let inputLatencyP95Frames: Double
    public let sustainedMemoryGrowth: Bool
    public let busyWaitRegression: Bool

    public init(
        framesOver33Milliseconds: Int,
        framesOver50Milliseconds: Int,
        framesOver100Milliseconds: Int,
        inputLatencyP95Frames: Double,
        sustainedMemoryGrowth: Bool,
        busyWaitRegression: Bool
    ) {
        self.framesOver33Milliseconds = framesOver33Milliseconds
        self.framesOver50Milliseconds = framesOver50Milliseconds
        self.framesOver100Milliseconds = framesOver100Milliseconds
        self.inputLatencyP95Frames = inputLatencyP95Frames
        self.sustainedMemoryGrowth = sustainedMemoryGrowth
        self.busyWaitRegression = busyWaitRegression
    }
}

public struct CertificationAutomationManifest: Codable, Hashable, Sendable {
    public let smokeReports: [CertificationSmokeArtifact]
    public let gameplayReport: CertificationHashedArtifact
    public let quality: CertificationAutomationQuality

    public init(
        smokeReports: [CertificationSmokeArtifact],
        gameplayReport: CertificationHashedArtifact,
        quality: CertificationAutomationQuality
    ) {
        self.smokeReports = smokeReports
        self.gameplayReport = gameplayReport
        self.quality = quality
    }
}

public struct GameCertificationAssemblyManifest: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public let gameID: UUID
    public let gameTitle: String
    public let expectedFingerprint: GameCertificationFingerprint
    public let campaignSeed: CertificationHashedArtifact
    public let artifacts: CertificationArtifactPaths
    public let automation: CertificationAutomationManifest
    public let manualManifestPath: String

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        gameID: UUID,
        gameTitle: String,
        expectedFingerprint: GameCertificationFingerprint,
        campaignSeed: CertificationHashedArtifact,
        artifacts: CertificationArtifactPaths,
        automation: CertificationAutomationManifest,
        manualManifestPath: String
    ) {
        self.schemaVersion = schemaVersion
        self.gameID = gameID
        self.gameTitle = gameTitle
        self.expectedFingerprint = expectedFingerprint
        self.campaignSeed = campaignSeed
        self.artifacts = artifacts
        self.automation = automation
        self.manualManifestPath = manualManifestPath
    }
}

/// Product-generated bridge between a library row and an external
/// certification campaign. It exports the exact canonical profile bytes and
/// current artifact locations, avoiding hand-authored fingerprints.
public struct GameCertificationCampaignSeed: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public let campaignID: UUID
    public let createdAt: Date
    public let appVersion: String
    public let appBuild: String
    public let gameID: UUID
    public let gameTitle: String
    public let expectedFingerprint: GameCertificationFingerprint
    public let artifacts: CertificationArtifactPaths

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        campaignID: UUID,
        createdAt: Date,
        appVersion: String,
        appBuild: String,
        gameID: UUID,
        gameTitle: String,
        expectedFingerprint: GameCertificationFingerprint,
        artifacts: CertificationArtifactPaths
    ) {
        self.schemaVersion = schemaVersion
        self.campaignID = campaignID
        self.createdAt = createdAt
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.gameID = gameID
        self.gameTitle = gameTitle
        self.expectedFingerprint = expectedFingerprint
        self.artifacts = artifacts
    }
}

public struct CertificationManualDiagnosticArtifact: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String
    public let launchIDs: [String]

    public init(path: String, sha256: String, launchIDs: [String]) {
        self.path = path
        self.sha256 = sha256
        self.launchIDs = launchIDs
    }
}

public struct CertificationManualScreenshot: Codable, Hashable, Sendable {
    public let checkpoint: String
    public let path: String
    public let sha256: String
    public let launchID: String
    public let capturedAt: Date

    public init(checkpoint: String, path: String, sha256: String, launchID: String, capturedAt: Date) {
        self.checkpoint = checkpoint
        self.path = path
        self.sha256 = sha256
        self.launchID = launchID
        self.capturedAt = capturedAt
    }
}

public struct GameCertificationManualManifest: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public let campaignID: UUID
    public let campaignSeedSHA256: String
    public let expectedFingerprint: GameCertificationFingerprint
    public let gameID: UUID
    public let gameTitle: String
    public let passed: Bool
    public let startedAt: Date
    public let endedAt: Date
    public let gameplaySeconds: TimeInterval
    public let launchIDs: [String]
    public let checkpoints: Set<String>
    public let screenshots: [CertificationManualScreenshot]
    public let diagnostics: [CertificationManualDiagnosticArtifact]
    public let notes: String?

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        campaignID: UUID,
        campaignSeedSHA256: String,
        expectedFingerprint: GameCertificationFingerprint,
        gameID: UUID,
        gameTitle: String,
        passed: Bool,
        startedAt: Date,
        endedAt: Date,
        gameplaySeconds: TimeInterval,
        launchIDs: [String],
        checkpoints: Set<String>,
        screenshots: [CertificationManualScreenshot],
        diagnostics: [CertificationManualDiagnosticArtifact],
        notes: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.campaignID = campaignID
        self.campaignSeedSHA256 = campaignSeedSHA256
        self.expectedFingerprint = expectedFingerprint
        self.gameID = gameID
        self.gameTitle = gameTitle
        self.passed = passed
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.gameplaySeconds = gameplaySeconds
        self.launchIDs = launchIDs
        self.checkpoints = checkpoints
        self.screenshots = screenshots
        self.diagnostics = diagnostics
        self.notes = notes
    }
}

public enum GameCertificationAssemblyError: Error, Equatable, LocalizedError {
    case missingArtifact(String)
    case unreadableArtifact(String)
    case invalidManifest(String)
    case hashMismatch(String)
    case fingerprintMismatch
    case insufficientAutomatedEvidence(String)
    case insufficientManualEvidence(String)
    case insufficientMetrics(String)

    public var errorDescription: String? {
        switch self {
        case let .missingArtifact(path): "No existe el artefacto de certificacion: \(path)"
        case let .unreadableArtifact(path): "No se puede leer el artefacto de certificacion: \(path)"
        case let .invalidManifest(reason): "Manifiesto de certificacion invalido: \(reason)"
        case let .hashMismatch(path): "El hash declarado no coincide con el contenido: \(path)"
        case .fingerprintMismatch: "Los fingerprints recalculados no coinciden con los esperados"
        case let .insufficientAutomatedEvidence(reason): "Evidencia automatizada insuficiente: \(reason)"
        case let .insufficientManualEvidence(reason): "Evidencia manual insuficiente: \(reason)"
        case let .insufficientMetrics(reason): "Metricas insuficientes: \(reason)"
        }
    }
}

public enum GameCertificationArtifactHasher {
    public static let gameFingerprintAlgorithm = GameContentIdentity.algorithm
    private struct ProfilePayload: Encodable {
        let engine: EngineKind
        let backend: RuntimeBackend
        let runtimeProfile: RuntimeProfile
        let compatibilityProfile: CompatibilityProfile
        let recommendedRubyVersion: RGSSRubyVersion?
    }

    public static func sha256(data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256(fileURL: URL) throws -> String {
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
            throw GameCertificationAssemblyError.missingArtifact(fileURL.path(percentEncoded: false))
        }
        do {
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            var digest = SHA256()
            while true {
                let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
                guard !chunk.isEmpty else { break }
                digest.update(data: chunk)
            }
            return digest.finalize().map { String(format: "%02x", $0) }.joined()
        } catch {
            throw GameCertificationAssemblyError.unreadableArtifact(fileURL.path(percentEncoded: false))
        }
    }

    /// Complete, versioned payload identity shared by seed, assembly and live
    /// reconciliation. Its v2 domain invalidates old partial-tree reports.
    /// Detecting the real descriptor supports alternate INI/archive names;
    /// callers that already know the engine may supply it explicitly.
    public static func game(rootURL: URL, engine: EngineKind? = nil) throws -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: rootURL.path(percentEncoded: false)) else {
            throw GameCertificationAssemblyError.missingArtifact(rootURL.path(percentEncoded: false))
        }
        let resolvedEngine = try engine ?? EngineDetector.detectGame(at: rootURL).engine
        return try GameContentIdentity.compute(engine: resolvedEngine, rootURL: rootURL).digest
    }

    public static func profile(payloadURL: URL) throws -> String {
        try sha256(fileURL: payloadURL)
    }

    /// Canonical bytes used by both the running launcher and an exported
    /// certification campaign. Keeping this in the shared hasher prevents a
    /// valid assembled report from being rejected by a different product-side
    /// profile algorithm.
    public static func profilePayload(record: GameRecord) throws -> Data {
        let payload = ProfilePayload(
            engine: record.engine,
            backend: record.runtimeBackend,
            runtimeProfile: record.runtimeProfile,
            compatibilityProfile: record.compatibilityProfile,
            recommendedRubyVersion: record.recommendedRubyVersion
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(payload)
    }

    public static func profile(record: GameRecord) throws -> String {
        sha256(data: try profilePayload(record: record))
    }

    public static func helperVariantRoot(
        rubyVersion: RGSSRubyVersion,
        resourceRootURL: URL
    ) -> URL {
        resourceRootURL
            .appendingPathComponent("MKXP", isDirectory: true)
            .appendingPathComponent(rubyVersion.rawValue, isDirectory: true)
    }

    public static func helper(variantRootURL: URL) throws -> String {
        struct Metadata: Decodable {
            let actualExecutable: String
            let sourceStamp: String?
        }
        let metadataURL = variantRootURL.appendingPathComponent("metadata.json", isDirectory: false)
        let data: Data
        do {
            data = try Data(contentsOf: metadataURL)
        } catch {
            if !FileManager.default.fileExists(atPath: metadataURL.path(percentEncoded: false)) {
                throw GameCertificationAssemblyError.missingArtifact(metadataURL.path(percentEncoded: false))
            }
            throw GameCertificationAssemblyError.unreadableArtifact(metadataURL.path(percentEncoded: false))
        }
        guard let metadata = try? JSONDecoder().decode(Metadata.self, from: data),
              !metadata.actualExecutable.isEmpty,
              metadata.actualExecutable == URL(fileURLWithPath: metadata.actualExecutable).lastPathComponent else {
            throw GameCertificationAssemblyError.invalidManifest("metadata.json del helper no es valido")
        }
        let executableURL = variantRootURL
            .appendingPathComponent("mkxp-z.app/Contents/MacOS", isDirectory: true)
            .appendingPathComponent(metadata.actualExecutable, isDirectory: false)
        guard FileManager.default.isExecutableFile(atPath: executableURL.path(percentEncoded: false)) else {
            throw GameCertificationAssemblyError.missingArtifact(executableURL.path(percentEncoded: false))
        }
        guard metadata.sourceStamp?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            throw GameCertificationAssemblyError.invalidManifest("metadata.json del helper no contiene sourceStamp")
        }
        return try contentTreeDigest(rootURL: variantRootURL, roots: [variantRootURL])
    }

    public static func app(bundleURL: URL) throws -> String {
        let infoURL = bundleURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        let info = try appInfo(bundleURL: bundleURL)
        guard
              let executableName = info["CFBundleExecutable"] as? String,
              !executableName.isEmpty else {
            throw GameCertificationAssemblyError.missingArtifact(infoURL.path(percentEncoded: false))
        }
        let executableURL = bundleURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent(executableName, isDirectory: false)
        guard FileManager.default.isExecutableFile(atPath: executableURL.path(percentEncoded: false)) else {
            throw GameCertificationAssemblyError.missingArtifact(executableURL.path(percentEncoded: false))
        }
        return try contentTreeDigest(rootURL: bundleURL, roots: [bundleURL])
    }

    public static func appIdentity(bundleURL: URL) throws -> (version: String, build: String) {
        let info = try appInfo(bundleURL: bundleURL)
        guard let version = info["CFBundleShortVersionString"] as? String,
              !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let build = info["CFBundleVersion"] as? String,
              !build.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GameCertificationAssemblyError.invalidManifest("la app no declara version y build")
        }
        return (version, build)
    }

    private static func appInfo(bundleURL: URL) throws -> [String: Any] {
        let infoURL = bundleURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        guard let infoData = try? Data(contentsOf: infoURL),
              let info = try? PropertyListSerialization.propertyList(
                  from: infoData,
                  format: nil
              ) as? [String: Any] else {
            throw GameCertificationAssemblyError.missingArtifact(infoURL.path(percentEncoded: false))
        }
        return info
    }

    private static func contentTreeDigest(rootURL: URL, roots: [URL]) throws -> String {
        let fm = FileManager.default
        let canonicalRoot = rootURL.standardizedFileURL
        var nodes: [URL] = []
        for root in roots {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: root.path(percentEncoded: false), isDirectory: &isDirectory) else {
                continue
            }
            nodes.append(root)
            if isDirectory.boolValue {
                var enumerationError: Error?
                let enumerator = fm.enumerator(
                    at: root,
                    includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey],
                    options: [],
                    errorHandler: { _, error in
                        enumerationError = error
                        return false
                    }
                )
                nodes.append(contentsOf: enumerator?.compactMap { $0 as? URL } ?? [])
                if enumerationError != nil {
                    throw GameCertificationAssemblyError.unreadableArtifact(root.path(percentEncoded: false))
                }
            }
        }

        let uniqueNodes = Dictionary(grouping: nodes, by: { $0.standardizedFileURL.path(percentEncoded: false) })
            .compactMap(\.value.first)
            .filter { $0.lastPathComponent != ".DS_Store" }
            .sorted { relativePath(of: $0, rootURL: canonicalRoot) < relativePath(of: $1, rootURL: canonicalRoot) }

        var entries: [String] = []
        for url in uniqueNodes {
            let relative = relativePath(of: url, rootURL: canonicalRoot)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                let destination = try fm.destinationOfSymbolicLink(atPath: url.path(percentEncoded: false))
                entries.append("L|\(relative)|\(destination)")
            } else if values.isDirectory == true {
                entries.append("D|\(relative)")
            } else if values.isRegularFile == true {
                entries.append("F|\(relative)|\(try sha256(fileURL: url))")
            }
        }
        return sha256(data: Data(entries.joined(separator: "\n").utf8))
    }

    private static func relativePath(of url: URL, rootURL: URL) -> String {
        let rootPath = rootURL.path(percentEncoded: false)
        let path = url.standardizedFileURL.path(percentEncoded: false)
        if path == rootPath { return "." }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}

public struct GameCertificationReportAssembler: Sendable {
    private struct CertifiedSmokeContract: Sendable {
        let targetFPS: Double
        let requiresContinuousScrollEvidence: Bool
    }

    private static let certifiedSmokeContracts: [UUID: CertifiedSmokeContract] = [
        UUID(uuidString: "987C702A-313C-4771-BD13-638CF31B35D3")!: .init(
            targetFPS: 60,
            requiresContinuousScrollEvidence: false
        ),
        UUID(uuidString: "12331747-D3AB-450A-882B-5A2E03C45834")!: .init(
            targetFPS: 40,
            requiresContinuousScrollEvidence: true
        ),
        UUID(uuidString: "A6561B99-0CFE-4E66-ABBE-723A123E9F73")!: .init(
            targetFPS: 40,
            requiresContinuousScrollEvidence: true
        ),
        UUID(uuidString: "6D22C85B-3132-4BDD-A5E5-289C2DD74F89")!: .init(
            targetFPS: 40,
            requiresContinuousScrollEvidence: true
        ),
        UUID(uuidString: "580E7623-7994-41B1-9F2A-67411B3EAE8C")!: .init(
            targetFPS: 60,
            requiresContinuousScrollEvidence: false
        )
    ]

    public init() {}

    public func assemble(manifestURL: URL) throws -> GameCertificationReport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifestData = try readRequiredFile(manifestURL)
        let manifest: GameCertificationAssemblyManifest
        do {
            manifest = try decoder.decode(GameCertificationAssemblyManifest.self, from: manifestData)
        } catch {
            throw GameCertificationAssemblyError.invalidManifest("assembly JSON: \(error.localizedDescription)")
        }
        guard manifest.schemaVersion == GameCertificationAssemblyManifest.currentSchemaVersion else {
            throw GameCertificationAssemblyError.invalidManifest("schemaVersion no soportado")
        }
        guard !manifest.gameTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              manifest.expectedFingerprint.isComplete else {
            throw GameCertificationAssemblyError.invalidManifest("juego o fingerprint incompleto")
        }

        let baseURL = manifestURL.deletingLastPathComponent()
        let campaignSeedURL = resolve(manifest.campaignSeed.path, relativeTo: baseURL)
        let campaignSeedData = try readRequiredFile(campaignSeedURL)
        let campaignSeedSHA256 = GameCertificationArtifactHasher.sha256(data: campaignSeedData)
        guard isSHA256(manifest.campaignSeed.sha256),
              campaignSeedSHA256 == manifest.campaignSeed.sha256 else {
            throw GameCertificationAssemblyError.hashMismatch(campaignSeedURL.path(percentEncoded: false))
        }
        let campaignSeed: GameCertificationCampaignSeed
        do {
            campaignSeed = try decoder.decode(GameCertificationCampaignSeed.self, from: campaignSeedData)
        } catch {
            throw GameCertificationAssemblyError.invalidManifest("campaign seed JSON: \(error.localizedDescription)")
        }
        guard campaignSeed.schemaVersion == GameCertificationCampaignSeed.currentSchemaVersion,
              campaignSeed.gameID == manifest.gameID,
              campaignSeed.gameTitle == manifest.gameTitle,
              campaignSeed.expectedFingerprint == manifest.expectedFingerprint,
              !campaignSeed.appVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !campaignSeed.appBuild.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GameCertificationAssemblyError.invalidManifest(
                "el seed no coincide con juego, fingerprint o identidad de la campaña"
            )
        }

        let gameRootURL = resolve(manifest.artifacts.gameRootPath, relativeTo: baseURL)
        let profileURL = resolve(manifest.artifacts.profilePayloadPath, relativeTo: baseURL)
        let helperURL = resolve(manifest.artifacts.helperVariantPath, relativeTo: baseURL)
        let appURL = resolve(manifest.artifacts.appBundlePath, relativeTo: baseURL)
        guard pathsEquivalent(gameRootURL, resolve(campaignSeed.artifacts.gameRootPath, relativeTo: campaignSeedURL.deletingLastPathComponent())),
              pathsEquivalent(profileURL, resolve(campaignSeed.artifacts.profilePayloadPath, relativeTo: campaignSeedURL.deletingLastPathComponent())),
              pathsEquivalent(helperURL, resolve(campaignSeed.artifacts.helperVariantPath, relativeTo: campaignSeedURL.deletingLastPathComponent())),
              pathsEquivalent(appURL, resolve(campaignSeed.artifacts.appBundlePath, relativeTo: campaignSeedURL.deletingLastPathComponent())) else {
            throw GameCertificationAssemblyError.invalidManifest("el manifiesto altera las rutas selladas por el seed")
        }
        let actualFingerprint = GameCertificationFingerprint(
            game: try GameCertificationArtifactHasher.game(rootURL: gameRootURL),
            profile: try GameCertificationArtifactHasher.profile(payloadURL: profileURL),
            helper: try GameCertificationArtifactHasher.helper(variantRootURL: helperURL),
            app: try GameCertificationArtifactHasher.app(bundleURL: appURL)
        )
        guard actualFingerprint == manifest.expectedFingerprint else {
            throw GameCertificationAssemblyError.fingerprintMismatch
        }
        let appIdentity = try GameCertificationArtifactHasher.appIdentity(bundleURL: appURL)
        guard appIdentity.version == campaignSeed.appVersion,
              appIdentity.build == campaignSeed.appBuild else {
            throw GameCertificationAssemblyError.invalidManifest("version o build de la app no coincide con el seed")
        }

        let manualURL = resolve(manifest.manualManifestPath, relativeTo: baseURL)
        let manualData = try readRequiredFile(manualURL)
        let manual: GameCertificationManualManifest
        do {
            manual = try decoder.decode(GameCertificationManualManifest.self, from: manualData)
        } catch {
            throw GameCertificationAssemblyError.invalidManifest("manual JSON: \(error.localizedDescription)")
        }

        var artifactDigests = [
            GameCertificationArtifactDigest(role: "game", name: gameRootURL.lastPathComponent, sha256: actualFingerprint.game),
            GameCertificationArtifactDigest(role: "profile", name: profileURL.lastPathComponent, sha256: actualFingerprint.profile),
            GameCertificationArtifactDigest(role: "helper", name: helperURL.lastPathComponent, sha256: actualFingerprint.helper),
            GameCertificationArtifactDigest(role: "app", name: appURL.lastPathComponent, sha256: actualFingerprint.app),
            GameCertificationArtifactDigest(role: "campaign-seed", name: campaignSeedURL.lastPathComponent, sha256: campaignSeedSHA256),
            GameCertificationArtifactDigest(role: "manual-manifest", name: manualURL.lastPathComponent, sha256: GameCertificationArtifactHasher.sha256(data: manualData))
        ]
        let manualValidation = try validateManual(
            manual,
            manualURL: manualURL,
            gameID: manifest.gameID,
            gameTitle: manifest.gameTitle,
            campaignSeed: campaignSeed,
            campaignSeedSHA256: campaignSeedSHA256,
            currentFingerprint: actualFingerprint,
            artifactDigests: &artifactDigests
        )

        let smokeResult = try readSmokeReports(
            manifest.automation.smokeReports,
            baseURL: baseURL,
            gameID: manifest.gameID,
            gameTitle: manifest.gameTitle,
            gameRootURL: gameRootURL,
            profileSHA256: actualFingerprint.profile,
            campaignSeed: campaignSeed,
            campaignSeedBaseURL: campaignSeedURL.deletingLastPathComponent(),
            artifactDigests: &artifactDigests
        )
        try validateGameplayReport(
            manifest.automation.gameplayReport,
            baseURL: baseURL,
            gameID: manifest.gameID,
            gameTitle: manifest.gameTitle,
            currentFingerprint: actualFingerprint,
            campaignSeed: campaignSeed,
            artifactDigests: &artifactDigests
        )
        let metrics = try assembleMetrics(smokeResult.reports, artifacts: manifest.automation.smokeReports, quality: manifest.automation.quality)

        for screenshot in manual.screenshots {
            let url = resolve(screenshot.path, relativeTo: manualURL.deletingLastPathComponent())
            let actualHash = try GameCertificationArtifactHasher.sha256(fileURL: url)
            guard isSHA256(screenshot.sha256), actualHash == screenshot.sha256 else {
                throw GameCertificationAssemblyError.hashMismatch(url.path(percentEncoded: false))
            }
            artifactDigests.append(.init(
                role: "screenshot:\(screenshot.checkpoint)",
                name: url.lastPathComponent,
                sha256: actualHash
            ))
        }

        let audit = GameCertificationArtifactAudit(
            campaignID: campaignSeed.campaignID,
            campaignCreatedAt: campaignSeed.createdAt,
            appVersion: campaignSeed.appVersion,
            appBuild: campaignSeed.appBuild,
            campaignSeedSHA256: campaignSeedSHA256,
            automatedLaunchIDs: smokeResult.reports.map(\.launchID),
            manualLaunchIDs: manualValidation.launchIDs,
            longestAutomatedGameplaySeconds: manifest.automation.smokeReports.map(\.stableGameplaySeconds).max() ?? 0,
            manualStartedAt: manualValidation.startedAt,
            manualEndedAt: manualValidation.endedAt,
            artifacts: artifactDigests
        )
        guard audit.isComplete else {
            throw GameCertificationAssemblyError.invalidManifest("la auditoria de artefactos no quedo completa")
        }

        return GameCertificationReport(
            campaignID: campaignSeed.campaignID,
            createdAt: campaignSeed.createdAt,
            appVersion: campaignSeed.appVersion,
            appBuild: campaignSeed.appBuild,
            gameID: manifest.gameID,
            gameTitle: manifest.gameTitle,
            fingerprint: actualFingerprint,
            evidence: GameCertificationEvidence(
                coldLaunchesPassed: smokeResult.reports.count,
                automatedSmokePassed: true,
                manualPassed: manual.passed,
                manualGameplaySeconds: manualValidation.gameplaySeconds,
                manualCheckpoints: manual.checkpoints,
                screenshotNames: manual.screenshots.map(\.path),
                notes: manual.notes
            ),
            metrics: metrics,
            result: .passed,
            testedAt: manual.endedAt,
            artifactAudit: audit,
            behaviorParity: manifest.gameID == BehaviorParityMetrics.canonicalPokemonZGameID
                ? smokeResult.reports.flatMap(\.behaviorParity)
                : nil
        )
    }

    private struct SmokeReport: Decodable {
        let schemaVersion: Int
        let gameID: String
        let gameTitle: String
        let run: Int
        let launchID: String?
        let passed: Bool
        let failureReasons: [String]
        let firstFramePresented: Bool
        let visualContentVerified: Bool
        let visualProgressionVerified: Bool
        let targetFPS: Double
        let effectiveFPS: Double?
        let pacingWindowCount: Int
        let stablePacingDurationSeconds: Double?
        let stableGameplaySceneSeconds: Double?
        let measurementWindowStartedAt: String?
        let measurementWindowEndedAt: String?
        let p50FrameTimeMilliseconds: Double?
        let p95FrameTimeMilliseconds: Double?
        let p99FrameTimeMilliseconds: Double?
        let hitch33: Int
        let hitch50: Int
        let hitch100: Int
        let frameClockResetCount: Int
        let frameClockResetEvidenceComplete: Bool
        let producerClockEvidenceComplete: Bool
        let producerClockMonotonic: Bool
        let unexpectedGameplayClockGapCount: Int
        let measurementProducerStartedMicroseconds: UInt64
        let measurementProducerEndedMicroseconds: UInt64
        let inputLatencyP95Frames: Double?
        let sustainedMemoryGrowth: Bool?
        let busyWaitRegression: Bool
        let automatedQualityComplete: Bool
        let continuousScrollEvidenceRequired: Bool
        let continuousScrollEvidenceComplete: Bool
        let strictFinalInputVisualProgressionRequired: Bool
        let strictFinalInputVisualProgressionComplete: Bool
        let strictFinalInputAckSerial: Int?
        let strictFinalInputVisualProbeCount: Int
        let strictFinalInputVisualSignatureCount: Int
        let strictWalkProbeAttemptCount: Int
        let strictWalkProbeVisibleAckCount: Int
        let strictInputMeasurementBaselineSerial: Int?
        let strictInputMeasurementBaselinePresent: Bool
        let walkMovementVisibleAckCorrelationCount: Int
        let walkMovementTemporalMatchCount: Int
        let walkMovementPairCount: Int
        let walkMovementDirectionMatchCount: Int
        let walkMovementUnmatchedProbeCount: Int
        let walkMovementEvidenceRequired: Bool
        let walkMovementEvidenceComplete: Bool
        let strictDashProbeAttemptCount: Int
        let strictDashProbeVisibleAckCount: Int
        let dashInputActiveProbeCount: Int
        let dashEffectiveProbeCount: Int
        let dashMovementPairCount: Int
        let dashTemporalMatchCount: Int
        let dashVisibleAckCorrelationCount: Int
        let dashFastReleaseCount: Int
        let dashDirectionMatchCount: Int
        let dashSpeedTransitionCount: Int
        let dashUnmatchedStateProbeCount: Int
        let dashStateEvidenceRequired: Bool
        let dashStateEvidenceComplete: Bool
        let behaviorParity: [BehaviorParityMetrics]?
    }

    private struct SmokeBindingValidation: Decodable {
        let schemaVersion: Int
        let campaignID: String
        let campaignCreatedAt: String
        let gameID: String
        let gameTitle: String
        let gameRootPath: String
        let launchStartedEpoch: Double
        let seedMtimeEpoch: Double
        let profileMtimeEpoch: Double
        let seedSHA256: String
        let profileSHA256: String
        let expectedFingerprint: GameCertificationFingerprint
        let launchID: String
        let measurementStartedAt: String
        let measurementEndedAt: String
        let measurementProducerStartedMicroseconds: UInt64
        let measurementProducerEndedMicroseconds: UInt64
        let smokeReportSHA256: String
        let passed: Bool
    }

    private struct ValidatedSmokeReport {
        let run: Int
        let launchID: String
        let targetFPS: Double
        let effectiveFPS: Double
        let stablePacingDurationSeconds: TimeInterval
        let stableGameplaySceneSeconds: TimeInterval
        let measurementStartedAt: Date
        let measurementEndedAt: Date
        let p50: Double
        let p95: Double
        let p99: Double
        let hitch33: Int
        let hitch50: Int
        let hitch100: Int
        let inputLatencyP95Frames: Double?
        let sustainedMemoryGrowth: Bool?
        let busyWaitRegression: Bool
        let automatedQualityComplete: Bool
        let behaviorParity: [BehaviorParityMetrics]
    }

    private struct GameplayReport: Decodable {
        struct Launch: Decodable { let phase: String; let launchID: String }
        struct Input: Decodable { let injectedKeyEvents: Int; let failedKeyEvents: Int }
        struct Saves: Decodable {
            let createdOrChangedAfterSavePhase: Bool
            let persistedBeforeReload: Bool
            let presentAfterReload: Bool
        }
        struct Shutdown: Decodable {
            let normalShutdown: Bool
            let appExitObserved: Bool
            let orphanCount: Int
        }
        struct ExternalState: Decodable { let unchanged: Bool }
        struct CampaignBinding: Decodable {
            let campaignID: String
            let campaignCreatedAt: String
            let seedSHA256: String
            let profilePayloadSHA256: String
            let saveLaunchDigest: String
            let reloadLaunchDigest: String
            let consistent: Bool
        }
        struct Expectation: Decodable {
            let phase: String
            let kind: String
            let expected: String
            let policy: String
            let telemetryAvailable: Bool
            let passed: Bool
        }

        let schemaVersion: Int
        let reportKind: String
        let certificationClaim: Bool
        let gameID: String
        let gameTitle: String
        let fingerprint: GameCertificationFingerprint
        let campaignBinding: CampaignBinding
        let passed: Bool
        let failureReasons: [String]
        let launches: [Launch]
        let input: Input
        let checkpoints: [String: [String]]
        let expectations: [Expectation]
        let saves: Saves
        let shutdown: [String: Shutdown]
        let externalState: ExternalState
        let fatalDiagnostics: [String]
    }

    private func validateGameplayReport(
        _ artifact: CertificationHashedArtifact,
        baseURL: URL,
        gameID: UUID,
        gameTitle: String,
        currentFingerprint: GameCertificationFingerprint,
        campaignSeed: GameCertificationCampaignSeed,
        artifactDigests: inout [GameCertificationArtifactDigest]
    ) throws {
        let url = resolve(artifact.path, relativeTo: baseURL)
        let data = try readRequiredFile(url)
        let actualHash = GameCertificationArtifactHasher.sha256(data: data)
        guard isSHA256(artifact.sha256), actualHash == artifact.sha256 else {
            throw GameCertificationAssemblyError.hashMismatch(url.path(percentEncoded: false))
        }
        let report: GameplayReport
        do {
            report = try JSONDecoder().decode(GameplayReport.self, from: data)
        } catch {
            throw GameCertificationAssemblyError.invalidManifest("gameplay report: \(error.localizedDescription)")
        }
        var launches: [String: String] = [:]
        for launch in report.launches {
            guard launches.updateValue(launch.launchID, forKey: launch.phase) == nil else {
                throw GameCertificationAssemblyError.insufficientAutomatedEvidence(
                    "el gameplay report repite una fase de lanzamiento"
                )
            }
        }
        let shutdownOK = ["save", "reload"].allSatisfy { phase in
            guard let status = report.shutdown[phase] else { return false }
            return status.normalShutdown && status.appExitObserved && status.orphanCount == 0
        }
        let requiredAudioEvidence = [
            (phase: "save", expected: "bgm"),
            (phase: "save", expected: "se"),
            (phase: "reload", expected: "bgm")
        ].allSatisfy { requirement in
            report.expectations.contains { expectation in
                expectation.phase == requirement.phase &&
                    expectation.kind == "audio" &&
                    expectation.expected == requirement.expected &&
                    expectation.policy == "required" &&
                    expectation.telemetryAvailable &&
                    expectation.passed
            }
        }
        let expectedBindingDigest = "\(report.campaignBinding.seedSHA256):\(report.campaignBinding.profilePayloadSHA256)"
        let gameplayCampaignCreatedAt = parseISO8601(report.campaignBinding.campaignCreatedAt)
        let campaignBindingOK = report.campaignBinding.consistent &&
            UUID(uuidString: report.campaignBinding.campaignID) == campaignSeed.campaignID &&
            gameplayCampaignCreatedAt == campaignSeed.createdAt &&
            isSHA256(report.campaignBinding.seedSHA256) &&
            isSHA256(report.campaignBinding.profilePayloadSHA256) &&
            report.campaignBinding.profilePayloadSHA256 == report.fingerprint.profile &&
            report.campaignBinding.saveLaunchDigest == expectedBindingDigest &&
            report.campaignBinding.reloadLaunchDigest == expectedBindingDigest
        guard report.schemaVersion == 2,
              report.reportKind == "nativeMKXP-gameplay-harness",
              report.certificationClaim == false,
              UUID(uuidString: report.gameID) == gameID,
              report.gameTitle == gameTitle,
              report.fingerprint == currentFingerprint,
              campaignBindingOK,
              report.passed, report.failureReasons.isEmpty,
              launches["save"]?.isEmpty == false,
              launches["reload"]?.isEmpty == false,
              launches["save"] != launches["reload"],
              report.input.injectedKeyEvents > 0,
              report.input.failedKeyEvents == 0,
              report.checkpoints["save"]?.contains("new_or_load_requested") == true,
              report.checkpoints["save"]?.contains("movement_requested") == true,
              report.checkpoints["save"]?.contains("menu_requested") == true,
              report.checkpoints["save"]?.contains("save_requested") == true,
              report.checkpoints["reload"]?.contains("reload_requested") == true,
              !report.expectations.isEmpty,
              report.expectations.allSatisfy(\.passed),
              requiredAudioEvidence,
              report.saves.createdOrChangedAfterSavePhase,
              report.saves.persistedBeforeReload,
              report.saves.presentAfterReload,
              shutdownOK,
              report.externalState.unchanged,
              report.fatalDiagnostics.isEmpty else {
            throw GameCertificationAssemblyError.insufficientAutomatedEvidence(
                "el gameplay harness no prueba input, menu, audio BGM/SE, save/reload, cierre limpio y expectativas"
            )
        }
        artifactDigests.append(.init(role: "gameplay-report", name: url.lastPathComponent, sha256: actualHash))
    }

    private func readSmokeReports(
        _ artifacts: [CertificationSmokeArtifact],
        baseURL: URL,
        gameID: UUID,
        gameTitle: String,
        gameRootURL: URL,
        profileSHA256: String,
        campaignSeed: GameCertificationCampaignSeed,
        campaignSeedBaseURL: URL,
        artifactDigests: inout [GameCertificationArtifactDigest]
    ) throws -> (reports: [ValidatedSmokeReport], launchIDs: Set<String>) {
        guard artifacts.count >= 3 else {
            throw GameCertificationAssemblyError.insufficientAutomatedEvidence("se requieren al menos tres arranques frios")
        }
        let decoder = JSONDecoder()
        var reports: [ValidatedSmokeReport] = []
        guard let certifiedContract = Self.certifiedSmokeContracts[gameID] else {
            throw GameCertificationAssemblyError.insufficientAutomatedEvidence(
                "el juego no tiene un contrato automatizado de certificacion"
            )
        }
        for artifact in artifacts {
            let url = resolve(artifact.path, relativeTo: baseURL)
            let data = try readRequiredFile(url)
            let actualHash = GameCertificationArtifactHasher.sha256(data: data)
            guard isSHA256(artifact.sha256), actualHash == artifact.sha256 else {
                throw GameCertificationAssemblyError.hashMismatch(url.path(percentEncoded: false))
            }
            let report: SmokeReport
            do {
                report = try decoder.decode(SmokeReport.self, from: data)
            } catch {
                throw GameCertificationAssemblyError.invalidManifest("smoke report \(url.lastPathComponent): \(error.localizedDescription)")
            }
            guard let measurementStartedAtText = report.measurementWindowStartedAt,
                  let measurementEndedAtText = report.measurementWindowEndedAt,
                  let measurementStartedAt = parseISO8601(measurementStartedAtText),
                  let measurementEndedAt = parseISO8601(measurementEndedAtText) else {
                throw GameCertificationAssemblyError.insufficientAutomatedEvidence(
                    "smoke sin timestamps de medicion: \(url.lastPathComponent)"
                )
            }
            let measuredDuration = measurementEndedAt.timeIntervalSince(measurementStartedAt)
            let probeCountsAreWellFormed = report.strictWalkProbeAttemptCount >= 0 &&
                report.strictWalkProbeVisibleAckCount >= 0 &&
                report.strictWalkProbeVisibleAckCount <= report.strictWalkProbeAttemptCount &&
                report.strictDashProbeAttemptCount >= 0 &&
                report.strictDashProbeVisibleAckCount >= 0 &&
                report.strictDashProbeVisibleAckCount <= report.strictDashProbeAttemptCount &&
                report.dashInputActiveProbeCount >= 0 &&
                report.dashEffectiveProbeCount >= 0 &&
                report.dashMovementPairCount >= 0 &&
                report.dashTemporalMatchCount >= 0 &&
                report.dashVisibleAckCorrelationCount >= 0 &&
                report.dashFastReleaseCount >= 0 &&
                report.dashDirectionMatchCount >= 0 &&
                report.dashSpeedTransitionCount >= 0 &&
                report.dashUnmatchedStateProbeCount >= 0
            let requiredWalkDashEvidenceIsComplete: Bool
            let requiredWalkMovementEvidenceIsComplete: Bool
            let requiredDashStateEvidenceIsComplete: Bool
            let requiredFinalInputVisualEvidenceIsComplete: Bool
            if certifiedContract.requiresContinuousScrollEvidence {
                requiredWalkDashEvidenceIsComplete = report.strictWalkProbeAttemptCount == 60 &&
                    report.strictWalkProbeVisibleAckCount == 60 &&
                    report.strictDashProbeAttemptCount == 40 &&
                    report.strictDashProbeVisibleAckCount == 40
                requiredWalkMovementEvidenceIsComplete = report.walkMovementEvidenceRequired &&
                    report.walkMovementEvidenceComplete &&
                    report.walkMovementVisibleAckCorrelationCount == report.strictWalkProbeAttemptCount &&
                    report.walkMovementTemporalMatchCount == report.strictWalkProbeAttemptCount &&
                    report.walkMovementPairCount == report.strictWalkProbeAttemptCount &&
                    report.walkMovementDirectionMatchCount == report.strictWalkProbeAttemptCount &&
                    report.walkMovementUnmatchedProbeCount == 0
                requiredDashStateEvidenceIsComplete = report.dashStateEvidenceRequired &&
                    report.dashStateEvidenceComplete &&
                    report.dashInputActiveProbeCount == 40 &&
                    report.dashInputActiveProbeCount == report.strictDashProbeAttemptCount &&
                    report.dashEffectiveProbeCount == report.strictDashProbeAttemptCount &&
                    report.dashMovementPairCount == report.strictDashProbeAttemptCount &&
                    report.dashTemporalMatchCount == report.strictDashProbeAttemptCount &&
                    report.dashVisibleAckCorrelationCount == report.strictDashProbeAttemptCount &&
                    report.dashFastReleaseCount == report.strictDashProbeAttemptCount &&
                    report.dashDirectionMatchCount == report.strictDashProbeAttemptCount &&
                    report.dashSpeedTransitionCount == report.strictDashProbeAttemptCount &&
                    report.dashUnmatchedStateProbeCount == 0
                requiredFinalInputVisualEvidenceIsComplete = report.strictFinalInputVisualProgressionRequired &&
                    report.strictFinalInputVisualProgressionComplete &&
                    (report.strictFinalInputAckSerial ?? 0) > 0 &&
                    report.strictFinalInputVisualProbeCount >= 2 &&
                    report.strictFinalInputVisualSignatureCount >= 2
            } else {
                requiredWalkDashEvidenceIsComplete = report.strictDashProbeAttemptCount == 0 &&
                    report.strictDashProbeVisibleAckCount == 0
                requiredWalkMovementEvidenceIsComplete = !report.walkMovementEvidenceRequired &&
                    report.walkMovementEvidenceComplete &&
                    report.walkMovementVisibleAckCorrelationCount == 0 &&
                    report.walkMovementTemporalMatchCount == 0 &&
                    report.walkMovementPairCount == 0 &&
                    report.walkMovementDirectionMatchCount == 0 &&
                    report.walkMovementUnmatchedProbeCount == 0
                requiredDashStateEvidenceIsComplete = !report.dashStateEvidenceRequired &&
                    report.dashStateEvidenceComplete &&
                    report.dashInputActiveProbeCount == 0 &&
                    report.dashEffectiveProbeCount == 0 &&
                    report.dashMovementPairCount == 0 &&
                    report.dashTemporalMatchCount == 0 &&
                    report.dashVisibleAckCorrelationCount == 0 &&
                    report.dashFastReleaseCount == 0 &&
                    report.dashDirectionMatchCount == 0 &&
                    report.dashSpeedTransitionCount == 0 &&
                    report.dashUnmatchedStateProbeCount == 0
                requiredFinalInputVisualEvidenceIsComplete = !report.strictFinalInputVisualProgressionRequired &&
                    report.strictFinalInputVisualProgressionComplete &&
                    report.strictFinalInputAckSerial == nil &&
                    report.strictFinalInputVisualProbeCount == 0 &&
                    report.strictFinalInputVisualSignatureCount == 0
            }
            let expectedSchemaVersion = gameID == BehaviorParityMetrics.canonicalPokemonZGameID ? 13 : 12
            let parityEvidence = report.behaviorParity ?? []
            guard report.schemaVersion == expectedSchemaVersion,
                  UUID(uuidString: report.gameID) == gameID,
                  report.gameTitle == gameTitle,
                  report.run > 0,
                  let launchID = report.launchID, !launchID.isEmpty,
                  report.passed, report.failureReasons.isEmpty,
                  report.firstFramePresented, report.visualContentVerified, report.visualProgressionVerified,
                  report.pacingWindowCount > 0,
                  let observedStableSeconds = report.stablePacingDurationSeconds,
                  observedStableSeconds.isFinite,
                  let observedGameplaySeconds = report.stableGameplaySceneSeconds,
                  observedGameplaySeconds.isFinite,
                  observedGameplaySeconds >= artifact.stableGameplaySeconds,
                  artifact.stableGameplaySeconds >= 10 * 60,
                  measuredDuration >= 10 * 60,
                  measurementStartedAt >= campaignSeed.createdAt,
                  report.targetFPS.isFinite,
                  abs(report.targetFPS - certifiedContract.targetFPS) < 0.0001,
                  report.continuousScrollEvidenceRequired == certifiedContract.requiresContinuousScrollEvidence,
                  report.continuousScrollEvidenceComplete,
                  report.strictInputMeasurementBaselinePresent,
                  report.strictInputMeasurementBaselineSerial != nil,
                  probeCountsAreWellFormed,
                  requiredWalkDashEvidenceIsComplete,
                  requiredWalkMovementEvidenceIsComplete,
                  requiredDashStateEvidenceIsComplete,
                  requiredFinalInputVisualEvidenceIsComplete,
                  let effectiveFPS = report.effectiveFPS, effectiveFPS.isFinite,
                  let p50 = report.p50FrameTimeMilliseconds, p50.isFinite, p50 >= 0,
                  let p95 = report.p95FrameTimeMilliseconds, p95.isFinite, p95 >= 0,
                  let p99 = report.p99FrameTimeMilliseconds, p99.isFinite, p99 >= 0,
                  report.hitch33 >= 0, report.hitch50 >= 0, report.hitch100 >= 0,
                  report.hitch33 >= report.hitch50, report.hitch50 >= report.hitch100,
                  report.frameClockResetCount == 0,
                  report.frameClockResetEvidenceComplete,
                  report.producerClockEvidenceComplete,
                  report.producerClockMonotonic,
                  report.unexpectedGameplayClockGapCount == 0,
                  report.measurementProducerEndedMicroseconds > report.measurementProducerStartedMicroseconds,
                  report.measurementProducerEndedMicroseconds - report.measurementProducerStartedMicroseconds >= 600_000_000,
                  artifact.stableGameplaySeconds.isFinite, artifact.stableGameplaySeconds > 0 else {
                throw GameCertificationAssemblyError.insufficientAutomatedEvidence("smoke report incompleto o fallido: \(url.lastPathComponent)")
            }
            let bindingURL = resolve(artifact.bindingValidation.path, relativeTo: baseURL)
            let bindingData = try readRequiredFile(bindingURL)
            let bindingSHA256 = GameCertificationArtifactHasher.sha256(data: bindingData)
            guard isSHA256(artifact.bindingValidation.sha256),
                  bindingSHA256 == artifact.bindingValidation.sha256 else {
                throw GameCertificationAssemblyError.hashMismatch(bindingURL.path(percentEncoded: false))
            }
            let binding: SmokeBindingValidation
            do {
                binding = try decoder.decode(SmokeBindingValidation.self, from: bindingData)
            } catch {
                throw GameCertificationAssemblyError.invalidManifest(
                    "smoke binding \(bindingURL.lastPathComponent): \(error.localizedDescription)"
                )
            }

            let perRunSeedURL = resolve(artifact.campaignSeed.path, relativeTo: baseURL)
            let perRunSeedData = try readRequiredFile(perRunSeedURL)
            let perRunSeedSHA256 = GameCertificationArtifactHasher.sha256(data: perRunSeedData)
            guard isSHA256(artifact.campaignSeed.sha256),
                  perRunSeedSHA256 == artifact.campaignSeed.sha256 else {
                throw GameCertificationAssemblyError.hashMismatch(perRunSeedURL.path(percentEncoded: false))
            }
            let perRunSeed: GameCertificationCampaignSeed
            do {
                let seedDecoder = JSONDecoder()
                seedDecoder.dateDecodingStrategy = .iso8601
                perRunSeed = try seedDecoder.decode(GameCertificationCampaignSeed.self, from: perRunSeedData)
            } catch {
                throw GameCertificationAssemblyError.invalidManifest(
                    "smoke seed \(perRunSeedURL.lastPathComponent): \(error.localizedDescription)"
                )
            }

            let perRunProfileURL = resolve(artifact.profilePayload.path, relativeTo: baseURL)
            let perRunProfileSHA256 = try GameCertificationArtifactHasher.sha256(fileURL: perRunProfileURL)
            guard isSHA256(artifact.profilePayload.sha256),
                  perRunProfileSHA256 == artifact.profilePayload.sha256,
                  perRunProfileSHA256 == profileSHA256 else {
                throw GameCertificationAssemblyError.hashMismatch(perRunProfileURL.path(percentEncoded: false))
            }
            guard perRunSeed.schemaVersion == GameCertificationCampaignSeed.currentSchemaVersion,
                  perRunSeed.campaignID == campaignSeed.campaignID,
                  perRunSeed.createdAt == campaignSeed.createdAt,
                  perRunSeed.appVersion == campaignSeed.appVersion,
                  perRunSeed.appBuild == campaignSeed.appBuild,
                  perRunSeed.gameID == campaignSeed.gameID,
                  perRunSeed.gameTitle == campaignSeed.gameTitle,
                  perRunSeed.expectedFingerprint == campaignSeed.expectedFingerprint,
                  pathsEquivalent(
                      resolve(perRunSeed.artifacts.gameRootPath, relativeTo: perRunSeedURL.deletingLastPathComponent()),
                      resolve(campaignSeed.artifacts.gameRootPath, relativeTo: campaignSeedBaseURL)
                  ),
                  pathsEquivalent(
                      resolve(perRunSeed.artifacts.helperVariantPath, relativeTo: perRunSeedURL.deletingLastPathComponent()),
                      resolve(campaignSeed.artifacts.helperVariantPath, relativeTo: campaignSeedBaseURL)
                  ),
                  pathsEquivalent(
                      resolve(perRunSeed.artifacts.appBundlePath, relativeTo: perRunSeedURL.deletingLastPathComponent()),
                      resolve(campaignSeed.artifacts.appBundlePath, relativeTo: campaignSeedBaseURL)
                  ),
                  pathsEquivalent(
                      resolve(perRunSeed.artifacts.profilePayloadPath, relativeTo: perRunSeedURL.deletingLastPathComponent()),
                      perRunProfileURL
                  ) else {
                throw GameCertificationAssemblyError.insufficientAutomatedEvidence(
                    "el seed del smoke no pertenece a la campaña o altera sus artefactos"
                )
            }

            let bindingCampaignCreatedAt = parseISO8601(binding.campaignCreatedAt)
            let bindingMeasurementStartedAt = parseISO8601(binding.measurementStartedAt)
            let bindingMeasurementEndedAt = parseISO8601(binding.measurementEndedAt)
            let launchStartedAt = Date(timeIntervalSince1970: binding.launchStartedEpoch)
            guard binding.schemaVersion == 2,
                  binding.passed,
                  UUID(uuidString: binding.campaignID) == campaignSeed.campaignID,
                  bindingCampaignCreatedAt == campaignSeed.createdAt,
                  UUID(uuidString: binding.gameID) == gameID,
                  binding.gameTitle == gameTitle,
                  pathsEquivalent(URL(fileURLWithPath: binding.gameRootPath), gameRootURL),
                  binding.launchStartedEpoch.isFinite,
                  binding.seedMtimeEpoch.isFinite,
                  binding.profileMtimeEpoch.isFinite,
                  binding.seedMtimeEpoch >= binding.launchStartedEpoch,
                  binding.profileMtimeEpoch >= binding.launchStartedEpoch,
                  launchStartedAt >= campaignSeed.createdAt,
                  binding.seedSHA256 == perRunSeedSHA256,
                  binding.profileSHA256 == profileSHA256,
                  binding.expectedFingerprint == campaignSeed.expectedFingerprint,
                  binding.launchID == launchID,
                  bindingMeasurementStartedAt == measurementStartedAt,
                  bindingMeasurementEndedAt == measurementEndedAt,
                  binding.measurementProducerStartedMicroseconds == report.measurementProducerStartedMicroseconds,
                  binding.measurementProducerEndedMicroseconds == report.measurementProducerEndedMicroseconds,
                  measurementStartedAt >= launchStartedAt,
                  binding.smokeReportSHA256 == actualHash else {
                throw GameCertificationAssemblyError.insufficientAutomatedEvidence(
                    "el binding del smoke no pertenece a esta campaña, launch o ventana"
                )
            }
            reports.append(.init(
                run: report.run,
                launchID: launchID,
                targetFPS: report.targetFPS,
                effectiveFPS: effectiveFPS,
                stablePacingDurationSeconds: observedStableSeconds,
                stableGameplaySceneSeconds: observedGameplaySeconds,
                measurementStartedAt: measurementStartedAt,
                measurementEndedAt: measurementEndedAt,
                p50: p50,
                p95: p95,
                p99: p99,
                hitch33: report.hitch33,
                hitch50: report.hitch50,
                hitch100: report.hitch100,
                inputLatencyP95Frames: report.inputLatencyP95Frames,
                sustainedMemoryGrowth: report.sustainedMemoryGrowth,
                busyWaitRegression: report.busyWaitRegression,
                automatedQualityComplete: report.automatedQualityComplete,
                behaviorParity: parityEvidence
            ))
            artifactDigests.append(.init(role: "smoke-report", name: url.lastPathComponent, sha256: actualHash))
            artifactDigests.append(.init(role: "smoke-binding", name: bindingURL.lastPathComponent, sha256: bindingSHA256))
            artifactDigests.append(.init(role: "smoke-seed", name: perRunSeedURL.lastPathComponent, sha256: perRunSeedSHA256))
            artifactDigests.append(.init(role: "smoke-profile", name: perRunProfileURL.lastPathComponent, sha256: perRunProfileSHA256))
        }
        let launchIDs = Set(reports.map(\.launchID))
        let runs = Set(reports.map(\.run))
        guard launchIDs.count == reports.count, runs.count == reports.count else {
            throw GameCertificationAssemblyError.insufficientAutomatedEvidence("launchID y run deben ser unicos")
        }
        guard artifacts.allSatisfy({ $0.stableGameplaySeconds >= 10 * 60 }) else {
            throw GameCertificationAssemblyError.insufficientAutomatedEvidence("cada sesion debe contener 10 minutos continuos")
        }
        if gameID == BehaviorParityMetrics.canonicalPokemonZGameID {
            guard BehaviorParityMetrics.certifiesPokemonZ(
                reports.flatMap(\.behaviorParity),
                profileFingerprint: profileSHA256
            ) else {
                throw GameCertificationAssemblyError.insufficientAutomatedEvidence(
                    "Pokemon Z carece de paridad temporal iOS/standalone/Runner a 60 Hz y refresco alternativo"
                )
            }
        }
        return (reports, launchIDs)
    }

    private func assembleMetrics(
        _ reports: [ValidatedSmokeReport],
        artifacts: [CertificationSmokeArtifact],
        quality: CertificationAutomationQuality
    ) throws -> GameCertificationMetrics {
        guard let target = reports.first?.targetFPS,
              reports.allSatisfy({ abs($0.targetFPS - target) < 0.0001 }),
              let effective = reports.map(\.effectiveFPS).min(),
              let p50 = reports.map(\.p50).max(),
              let p95 = reports.map(\.p95).max(),
              let p99 = reports.map(\.p99).max() else {
            throw GameCertificationAssemblyError.insufficientMetrics("targets o percentiles ausentes/incompatibles")
        }
        let qualityReports = reports.filter {
            $0.automatedQualityComplete && $0.stableGameplaySceneSeconds >= 10 * 60
        }
        guard !qualityReports.isEmpty else {
            throw GameCertificationAssemblyError.insufficientMetrics("ningun smoke de 600 s contiene calidad automatizada completa")
        }
        let measuredHitch33 = qualityReports.reduce(0) { $0 + $1.hitch33 }
        let measuredHitch50 = qualityReports.reduce(0) { $0 + $1.hitch50 }
        let measuredHitch100 = qualityReports.reduce(0) { $0 + $1.hitch100 }
        let measuredInputLatency = qualityReports.compactMap(\.inputLatencyP95Frames).max()
        let measuredMemoryGrowth = qualityReports.compactMap(\.sustainedMemoryGrowth)
        let measuredBusyWait = qualityReports.contains(where: \.busyWaitRegression)
        guard let measuredInputLatency,
              measuredMemoryGrowth.count == qualityReports.count,
              quality.framesOver33Milliseconds >= 0,
              quality.framesOver50Milliseconds >= 0,
              quality.framesOver100Milliseconds >= 0,
              quality.framesOver33Milliseconds >= quality.framesOver50Milliseconds,
              quality.framesOver50Milliseconds >= quality.framesOver100Milliseconds,
              quality.framesOver33Milliseconds == measuredHitch33,
              quality.framesOver50Milliseconds == measuredHitch50,
              quality.framesOver100Milliseconds == measuredHitch100,
              abs(quality.inputLatencyP95Frames - measuredInputLatency) < 0.0001,
              quality.sustainedMemoryGrowth == measuredMemoryGrowth.contains(true),
              quality.busyWaitRegression == measuredBusyWait,
              quality.inputLatencyP95Frames.isFinite, quality.inputLatencyP95Frames >= 0 else {
            throw GameCertificationAssemblyError.insufficientMetrics("contadores de frames o latencia inconsistentes")
        }
        let metrics = GameCertificationMetrics(
            targetFPS: target,
            effectiveFPS: effective,
            p50FrameTimeMilliseconds: p50,
            p95FrameTimeMilliseconds: p95,
            p99FrameTimeMilliseconds: p99,
            framesOver33Milliseconds: quality.framesOver33Milliseconds,
            framesOver50Milliseconds: quality.framesOver50Milliseconds,
            framesOver100Milliseconds: quality.framesOver100Milliseconds,
            inputLatencyP95Frames: quality.inputLatencyP95Frames,
            stableGameplaySeconds: artifacts.map(\.stableGameplaySeconds).max() ?? 0,
            sustainedMemoryGrowth: quality.sustainedMemoryGrowth,
            busyWaitRegression: quality.busyWaitRegression
        )
        guard metrics.meetsStrictThresholds else {
            throw GameCertificationAssemblyError.insufficientMetrics("no se cumplen los umbrales estrictos")
        }
        return metrics
    }

    private struct ManualValidation {
        let launchIDs: [String]
        let startedAt: Date
        let endedAt: Date
        let gameplaySeconds: TimeInterval
    }

    private struct DiagnosticLaunchSpan {
        var startedAt: Date
        var endedAt: Date
    }

    private func validateManual(
        _ manual: GameCertificationManualManifest,
        manualURL: URL,
        gameID: UUID,
        gameTitle: String,
        campaignSeed: GameCertificationCampaignSeed,
        campaignSeedSHA256: String,
        currentFingerprint: GameCertificationFingerprint,
        artifactDigests: inout [GameCertificationArtifactDigest]
    ) throws -> ManualValidation {
        guard manual.schemaVersion == GameCertificationManualManifest.currentSchemaVersion,
              manual.campaignID == campaignSeed.campaignID,
              manual.campaignSeedSHA256 == campaignSeedSHA256,
              manual.expectedFingerprint == currentFingerprint,
              manual.gameID == gameID, manual.gameTitle == gameTitle else {
            throw GameCertificationAssemblyError.invalidManifest("el manifiesto manual pertenece a otro juego o schema")
        }
        let wallSeconds = manual.endedAt.timeIntervalSince(manual.startedAt)
        guard manual.passed,
              manual.startedAt >= campaignSeed.createdAt,
              manual.gameplaySeconds.isFinite,
              manual.gameplaySeconds >= 20 * 60,
              wallSeconds >= 20 * 60,
              manual.gameplaySeconds <= wallSeconds + 1 else {
            throw GameCertificationAssemblyError.insufficientManualEvidence("se requieren 20 minutos reales y estado passed")
        }
        let launchIDs = Set(manual.launchIDs)
        guard !manual.launchIDs.isEmpty, launchIDs.count == manual.launchIDs.count,
              !launchIDs.contains("") else {
            throw GameCertificationAssemblyError.insufficientManualEvidence("faltan launch IDs manuales unicos")
        }

        guard !manual.diagnostics.isEmpty else {
            throw GameCertificationAssemblyError.insufficientManualEvidence("faltan diagnosticos manuales sellados")
        }
        var describedLaunchIDs = Set<String>()
        var launchSpans: [String: DiagnosticLaunchSpan] = [:]
        var diagnosticPaths = Set<String>()
        for diagnostic in manual.diagnostics {
            let diagnosticIDs = Set(diagnostic.launchIDs)
            guard !diagnostic.launchIDs.isEmpty,
                  diagnosticIDs.count == diagnostic.launchIDs.count,
                  !diagnosticIDs.contains(""),
                  describedLaunchIDs.isDisjoint(with: diagnosticIDs) else {
                throw GameCertificationAssemblyError.insufficientManualEvidence(
                    "diagnostico con launch IDs vacios, duplicados o repetidos"
                )
            }
            describedLaunchIDs.formUnion(diagnosticIDs)
            let url = resolve(diagnostic.path, relativeTo: manualURL.deletingLastPathComponent())
            guard diagnosticPaths.insert(url.standardizedFileURL.path(percentEncoded: false)).inserted else {
                throw GameCertificationAssemblyError.insufficientManualEvidence("diagnostico manual repetido")
            }
            let data = try readRequiredFile(url)
            let actualHash = GameCertificationArtifactHasher.sha256(data: data)
            guard isSHA256(diagnostic.sha256), actualHash == diagnostic.sha256 else {
                throw GameCertificationAssemblyError.hashMismatch(url.path(percentEncoded: false))
            }
            try collectDiagnosticSpans(
                data: data,
                launchIDs: diagnosticIDs,
                campaignCreatedAt: campaignSeed.createdAt,
                spans: &launchSpans
            )
            artifactDigests.append(.init(
                role: "manual-diagnostics",
                name: url.lastPathComponent,
                sha256: actualHash
            ))
        }
        guard describedLaunchIDs == launchIDs,
              Set(launchSpans.keys) == launchIDs else {
            throw GameCertificationAssemblyError.insufficientManualEvidence(
                "los launch IDs manuales no estan respaldados por diagnosticos"
            )
        }

        let observedIntervals = launchSpans.values.compactMap { span -> ClosedRange<Date>? in
            let lower = max(span.startedAt, manual.startedAt)
            let upper = min(span.endedAt, manual.endedAt)
            return upper >= lower ? lower ... upper : nil
        }
        let derivedGameplaySeconds = mergedDuration(of: observedIntervals)
        guard let observedStart = launchSpans.values.map(\.startedAt).min(),
              let observedEnd = launchSpans.values.map(\.endedAt).max(),
              observedStart <= manual.startedAt,
              observedEnd >= manual.endedAt,
              derivedGameplaySeconds >= 20 * 60,
              manual.gameplaySeconds <= derivedGameplaySeconds + 1 else {
            throw GameCertificationAssemblyError.insufficientManualEvidence(
                "los timestamps NDJSON no demuestran 20 minutos manuales reales"
            )
        }
        guard manual.checkpoints.isSuperset(of: GameCertificationEvidence.requiredManualCheckpoints) else {
            throw GameCertificationAssemblyError.insufficientManualEvidence("faltan checkpoints obligatorios")
        }
        let requiredScreenshotCheckpoints: Set<String> = ["title", "map", "menu", "battle_or_event"]
        guard Set(manual.screenshots.map(\.checkpoint)).isSuperset(of: requiredScreenshotCheckpoints),
              Set(manual.screenshots.map(\.path)).count == manual.screenshots.count,
              Set(manual.screenshots.map(\.sha256)).count >= requiredScreenshotCheckpoints.count else {
            throw GameCertificationAssemblyError.insufficientManualEvidence("faltan capturas de titulo, mapa, menu o combate/evento")
        }
        for screenshot in manual.screenshots {
            let launchSpan = launchSpans[screenshot.launchID]
            guard requiredScreenshotCheckpoints.contains(screenshot.checkpoint),
                  launchIDs.contains(screenshot.launchID),
                  screenshot.capturedAt >= manual.startedAt,
                  screenshot.capturedAt <= manual.endedAt,
                  launchSpan.map({ screenshot.capturedAt >= $0.startedAt && screenshot.capturedAt <= $0.endedAt }) == true,
                  isSHA256(screenshot.sha256) else {
                throw GameCertificationAssemblyError.insufficientManualEvidence("captura sin checkpoint, launch ID, fecha o hash valido")
            }
        }
        return ManualValidation(
            launchIDs: manual.launchIDs,
            startedAt: manual.startedAt,
            endedAt: manual.endedAt,
            gameplaySeconds: derivedGameplaySeconds
        )
    }

    private func collectDiagnosticSpans(
        data: Data,
        launchIDs: Set<String>,
        campaignCreatedAt: Date,
        spans: inout [String: DiagnosticLaunchSpan]
    ) throws {
        guard let text = String(data: data, encoding: .utf8) else {
            throw GameCertificationAssemblyError.insufficientManualEvidence("diagnostico NDJSON no es UTF-8")
        }
        for line in text.split(whereSeparator: \.isNewline) {
            guard let lineData = String(line).data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                throw GameCertificationAssemblyError.insufficientManualEvidence("diagnostico NDJSON malformado")
            }
            guard let launchID = object["launchID"] as? String,
                  launchIDs.contains(launchID) else {
                continue
            }
            guard let timestamp = object["timestamp"] as? String,
                  let date = parseISO8601(timestamp),
                  date >= campaignCreatedAt else {
                throw GameCertificationAssemblyError.insufficientManualEvidence(
                    "diagnostico manual sin timestamp real posterior a la campaña"
                )
            }
            if var span = spans[launchID] {
                span.startedAt = min(span.startedAt, date)
                span.endedAt = max(span.endedAt, date)
                spans[launchID] = span
            } else {
                spans[launchID] = DiagnosticLaunchSpan(startedAt: date, endedAt: date)
            }
        }
    }

    private func mergedDuration(of intervals: [ClosedRange<Date>]) -> TimeInterval {
        let sorted = intervals.sorted { $0.lowerBound < $1.lowerBound }
        guard var current = sorted.first else { return 0 }
        var total: TimeInterval = 0
        for interval in sorted.dropFirst() {
            if interval.lowerBound <= current.upperBound {
                current = current.lowerBound ... max(current.upperBound, interval.upperBound)
            } else {
                total += current.upperBound.timeIntervalSince(current.lowerBound)
                current = interval
            }
        }
        return total + current.upperBound.timeIntervalSince(current.lowerBound)
    }

    private func readRequiredFile(_ url: URL) throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw GameCertificationAssemblyError.missingArtifact(url.path(percentEncoded: false))
        }
        do {
            return try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw GameCertificationAssemblyError.unreadableArtifact(url.path(percentEncoded: false))
        }
    }

    private func resolve(_ path: String, relativeTo baseURL: URL) -> URL {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path).standardizedFileURL
        }
        return URL(fileURLWithPath: path, relativeTo: baseURL).standardizedFileURL
    }

    private func pathsEquivalent(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false) ==
            rhs.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
    }

    private func parseISO8601(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let wholeSeconds = ISO8601DateFormatter()
        wholeSeconds.formatOptions = [.withInternetDateTime]
        return wholeSeconds.date(from: value)
    }

    private func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
