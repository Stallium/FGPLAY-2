import Combine
import CryptoKit
import Foundation

public enum GameOnlineServiceError: LocalizedError, Equatable {
    case consentRequired
    case disallowedURL
    case invalidResponse
    case responseTooLarge
    case invalidManifest
    case snapshotMissing(String)
    case snapshotHashMismatch(String)
    case missingReleaseDigest
    case releaseAssetMismatch
    case redistributionLicenseNotVerified

    public var errorDescription: String? {
        switch self {
        case .consentRequired:
            "El servicio requiere activación explícita para este juego."
        case .disallowedURL:
            "La dirección del servicio no usa HTTPS o no pertenece a un dominio permitido."
        case .invalidResponse:
            "El servidor devolvió una respuesta no válida."
        case .responseTooLarge:
            "La respuesta supera el límite de seguridad permitido."
        case .invalidManifest:
            "El manifiesto del servicio no es válido."
        case let .snapshotMissing(name):
            "Falta el recurso verificado \(name)."
        case let .snapshotHashMismatch(name):
            "El recurso \(name) no coincide con su hash certificado."
        case .missingReleaseDigest:
            "La release oficial no publica todavía un SHA-256 verificable."
        case .releaseAssetMismatch:
            "El paquete anunciado no coincide con la release oficial."
        case .redistributionLicenseNotVerified:
            "El snapshot online no puede usarse hasta verificar su licencia de redistribución."
        }
    }
}

public struct UraniumOnlineSnapshotEntry: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var url: URL
    public var sha256: String
    public var byteCount: Int

    public var id: String { name }

    public init(name: String, url: URL, sha256: String, byteCount: Int) {
        self.name = name
        self.url = url
        self.sha256 = sha256
        self.byteCount = byteCount
    }
}

public struct UraniumOnlineSnapshotManifest: Codable, Hashable, Sendable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var capturedAt: Date
    public var sourceHost: String
    public var redistributionLicenseVerified: Bool
    public var entries: [UraniumOnlineSnapshotEntry]

    public init(
        schemaVersion: Int = Self.schemaVersion,
        capturedAt: Date,
        sourceHost: String,
        redistributionLicenseVerified: Bool,
        entries: [UraniumOnlineSnapshotEntry]
    ) {
        self.schemaVersion = schemaVersion
        self.capturedAt = capturedAt
        self.sourceHost = sourceHost
        self.redistributionLicenseVerified = redistributionLicenseVerified
        self.entries = entries
    }

    public static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(Self.self, from: data)
        guard manifest.schemaVersion == schemaVersion,
              manifest.sourceHost.lowercased() == "pokemonuranium.org",
              manifest.redistributionLicenseVerified,
              !manifest.entries.isEmpty,
              Set(manifest.entries.map(\.name)).count == manifest.entries.count,
              manifest.entries.allSatisfy({ entry in
                  entry.url.scheme?.lowercased() == "https" &&
                      entry.url.host?.lowercased() == manifest.sourceHost.lowercased() &&
                      !entry.name.isEmpty &&
                      !entry.name.contains("/") &&
                      !entry.name.contains("\\") &&
                      entry.sha256.count == 64 &&
                      entry.byteCount > 0
              }) else {
            throw GameOnlineServiceError.invalidManifest
        }
        return manifest
    }

    /// Validates a build-time snapshot. Runtime downloads are intentionally
    /// unsupported: a new script set must be reviewed and shipped in a build.
    public func verifySnapshot(at rootURL: URL) throws {
        guard redistributionLicenseVerified else {
            throw GameOnlineServiceError.redistributionLicenseNotVerified
        }
        let root = rootURL.standardizedFileURL
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        for entry in entries {
            let fileURL = root.appendingPathComponent(entry.name, isDirectory: false).standardizedFileURL
            guard fileURL.path.hasPrefix(rootPrefix) else {
                throw GameOnlineServiceError.invalidManifest
            }
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  values.fileSize == entry.byteCount else {
                throw GameOnlineServiceError.snapshotMissing(entry.name)
            }
            let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest == entry.sha256.lowercased() else {
                throw GameOnlineServiceError.snapshotHashMismatch(entry.name)
            }
        }
    }
}

public struct RejuvenationVersionReport: Codable, Hashable, Sendable {
    public var latestSeries: String
    public var currentVersion: String
    public var mkxpVersion: String?
    public var checkedAt: Date

    public init(latestSeries: String, currentVersion: String, mkxpVersion: String?, checkedAt: Date) {
        self.latestSeries = latestSeries
        self.currentVersion = currentVersion
        self.mkxpVersion = mkxpVersion
        self.checkedAt = checkedAt
    }
}

public struct PokemonAnilReleaseAsset: Codable, Hashable, Sendable {
    public var name: String
    public var downloadURL: URL
    public var byteCount: Int64
    public var sha256: String

    public init(name: String, downloadURL: URL, byteCount: Int64, sha256: String) {
        self.name = name
        self.downloadURL = downloadURL
        self.byteCount = byteCount
        self.sha256 = sha256
    }
}

public struct PokemonAnilVersionReport: Codable, Hashable, Sendable {
    public var latestVersion: String
    public var forcesUpdate: Bool
    public var asset: PokemonAnilReleaseAsset
    public var checkedAt: Date

    public init(
        latestVersion: String,
        forcesUpdate: Bool,
        asset: PokemonAnilReleaseAsset,
        checkedAt: Date
    ) {
        self.latestVersion = latestVersion
        self.forcesUpdate = forcesUpdate
        self.asset = asset
        self.checkedAt = checkedAt
    }
}

public struct PokemonAnilManifestDescriptor: Codable, Hashable, Sendable {
    public var version: String
    public var forcesUpdate: Bool
    public var announcedDownloadURL: URL

    public init(version: String, forcesUpdate: Bool, announcedDownloadURL: URL) {
        self.version = version
        self.forcesUpdate = forcesUpdate
        self.announcedDownloadURL = announcedDownloadURL
    }
}

public enum PokemonAnilUpdatePhase: String, Codable, Hashable, Sendable {
    case checking
    case downloading
    case verifying
    case preparingBackup
    case extracting
    case publishing
    case completed
    case cancelled
    case rollingBack
}

public struct PokemonAnilUpdateProgress: Codable, Hashable, Sendable {
    public var phase: PokemonAnilUpdatePhase
    public var completedBytes: Int64
    public var totalBytes: Int64
    public var detail: String

    public init(
        phase: PokemonAnilUpdatePhase,
        completedBytes: Int64 = 0,
        totalBytes: Int64 = 0,
        detail: String = ""
    ) {
        self.phase = phase
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
        self.detail = detail
    }

    public var fractionCompleted: Double? {
        guard totalBytes > 0 else { return nil }
        return min(1, max(0, Double(completedBytes) / Double(totalBytes)))
    }
}

public actor GameOnlineServiceCoordinator {
    public static let rejuvenationManifestURL = URL(
        string: "https://www.rebornevo.com/downloads/rebornremote/Rejuvenation_14.0/versions.yaml"
    )!
    public static let pokemonAnilManifestURL = URL(
        string: "https://pastebin.com/raw/utcX3CyV"
    )!

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let size: Int64
            let browserDownloadURL: URL
            let digest: String?

            enum CodingKeys: String, CodingKey {
                case name, size, digest
                case browserDownloadURL = "browser_download_url"
            }
        }

        let tagName: String
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case assets
        }
    }

    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration)
    }

    public func checkRejuvenationVersion(consent: GameOnlineConsentPreferences) async throws -> RejuvenationVersionReport {
        guard consent.enabledServices.contains(.rejuvenationVersionCheck) else {
            throw GameOnlineServiceError.consentRequired
        }
        let data = try await fetch(
            Self.rejuvenationManifestURL,
            allowedHosts: ["www.rebornevo.com"],
            maximumByteCount: 64 * 1024
        )
        guard let yaml = String(data: data, encoding: .utf8),
              let latest = yamlValue(named: "latest", in: yaml),
              let version = yamlValue(named: "version", in: yaml) else {
            throw GameOnlineServiceError.invalidResponse
        }
        return RejuvenationVersionReport(
            latestSeries: latest,
            currentVersion: version,
            mkxpVersion: yamlValue(named: "mkxp-z", in: yaml),
            checkedAt: Date()
        )
    }

    public func checkPokemonAnilVersion(
        consent: GameOnlineConsentPreferences
    ) async throws -> PokemonAnilVersionReport {
        guard consent.enabledServices.contains(.pokemonAnilVersionCheck) ||
              consent.enabledServices.contains(.pokemonAnilUpdater) else {
            throw GameOnlineServiceError.consentRequired
        }

        let manifestData = try await fetch(
            Self.pokemonAnilManifestURL,
            allowedHosts: ["pastebin.com"],
            maximumByteCount: 32 * 1024
        )
        guard let manifest = String(data: manifestData, encoding: .utf8) else {
            throw GameOnlineServiceError.invalidManifest
        }
        let descriptor = try Self.parsePokemonAnilManifest(manifest)

        let releaseURL = URL(
            string: "https://api.github.com/repos/Pokemon-Fan-Games/AnilReleases/releases/tags/v\(descriptor.version)"
        )!
        let releaseData = try await fetch(
            releaseURL,
            allowedHosts: ["api.github.com"],
            maximumByteCount: 1024 * 1024
        )
        return try Self.validatePokemonAnilRelease(
            descriptor: descriptor,
            releaseData: releaseData
        )
    }

    public nonisolated static func parsePokemonAnilManifest(
        _ source: String
    ) throws -> PokemonAnilManifestDescriptor {
        guard let version = assignment(named: "GAME_VERSION", in: source),
              version.range(of: #"^[0-9]+(?:\.[0-9]+){1,3}$"#, options: .regularExpression) != nil,
              let announcedURLString = assignment(named: "DOWNLOAD_URL", in: source),
              let announcedURL = URL(string: announcedURLString),
              announcedURL.scheme?.lowercased() == "https",
              announcedURL.host?.lowercased() == "github.com",
              announcedURL.lastPathComponent == "POKEMON_ANIL.zip",
              isAllowedPokemonAnilAnnouncementPath(announcedURL.path, version: version) else {
            throw GameOnlineServiceError.invalidManifest
        }
        return PokemonAnilManifestDescriptor(
            version: version,
            forcesUpdate: assignment(named: "FORCE_UPDATE", in: source)?.lowercased() == "true",
            announcedDownloadURL: announcedURL
        )
    }

    public nonisolated static func validatePokemonAnilRelease(
        descriptor: PokemonAnilManifestDescriptor,
        releaseData: Data,
        checkedAt: Date = Date()
    ) throws -> PokemonAnilVersionReport {
        let release = try JSONDecoder().decode(GitHubRelease.self, from: releaseData)
        guard release.tagName == "v\(descriptor.version)",
              let asset = release.assets.first(where: { $0.name == "POKEMON_ANIL.zip" }),
              asset.size > 0,
              asset.browserDownloadURL.scheme?.lowercased() == "https",
              asset.browserDownloadURL.host?.lowercased() == "github.com",
              asset.browserDownloadURL.path.hasPrefix(
                "/Pokemon-Fan-Games/AnilReleases/releases/download/v\(descriptor.version)/"
              ),
              descriptor.announcedDownloadURL.lastPathComponent == asset.name,
              isAllowedPokemonAnilAnnouncementPath(
                descriptor.announcedDownloadURL.path,
                version: descriptor.version
              ) else {
            throw GameOnlineServiceError.releaseAssetMismatch
        }
        guard let digest = asset.digest?.lowercased(), digest.hasPrefix("sha256:"),
              digest.dropFirst(7).count == 64,
              digest.dropFirst(7).allSatisfy({ $0.isHexDigit }) else {
            throw GameOnlineServiceError.missingReleaseDigest
        }

        return PokemonAnilVersionReport(
            latestVersion: descriptor.version,
            forcesUpdate: descriptor.forcesUpdate,
            asset: PokemonAnilReleaseAsset(
                name: asset.name,
                downloadURL: asset.browserDownloadURL,
                byteCount: asset.size,
                sha256: String(digest.dropFirst(7))
            ),
            checkedAt: checkedAt
        )
    }

    public func fetch(
        _ url: URL,
        allowedHosts: Set<String>,
        maximumByteCount: Int
    ) async throws -> Data {
        guard maximumByteCount > 0,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              allowedHosts.map({ $0.lowercased() }).contains(host) else {
            throw GameOnlineServiceError.disallowedURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(
            "application/vnd.github+json, application/json, text/plain, application/yaml",
            forHTTPHeaderField: "Accept"
        )
        request.setValue("RPGMakerRunner-VersionCheck/1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              http.url?.scheme?.lowercased() == "https",
              let finalHost = http.url?.host?.lowercased(),
              allowedHosts.map({ $0.lowercased() }).contains(finalHost) else {
            throw GameOnlineServiceError.invalidResponse
        }
        guard data.count <= maximumByteCount else {
            throw GameOnlineServiceError.responseTooLarge
        }
        return data
    }

    /// Returns a normalized message suitable for diagnostics. It never
    /// includes URLs, tokens, account names, save data or response bodies.
    public nonisolated static func redactedDiagnostic(for error: Error) -> String {
        if let known = error as? GameOnlineServiceError {
            return "online_service_error=\(String(describing: known))"
        }
        if let urlError = error as? URLError {
            return "online_transport_error=\(urlError.code.rawValue)"
        }
        return "online_service_error=unknown"
    }

    private func yamlValue(named key: String, in yaml: String) -> String? {
        let prefix = key + ":"
        guard let line = yaml.split(whereSeparator: \Character.isNewline).first(where: {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix)
        }) else { return nil }
        let value = line.trimmingCharacters(in: .whitespaces).dropFirst(prefix.count)
            .trimmingCharacters(in: .whitespaces)
        return value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    private nonisolated static func assignment(named key: String, in source: String) -> String? {
        for rawLine in source.split(whereSeparator: \Character.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.hasPrefix("#"), let separator = line.firstIndex(of: "=") else { continue }
            let name = line[..<separator].trimmingCharacters(in: .whitespaces)
            guard name == key else { continue }
            return line[line.index(after: separator)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return nil
    }

    private nonisolated static func isAllowedPokemonAnilAnnouncementPath(
        _ path: String,
        version: String
    ) -> Bool {
        path == "/Pokemon-Fan-Games/AnilReleases/releases/latest/download/POKEMON_ANIL.zip" ||
            path == "/Pokemon-Fan-Games/AnilReleases/releases/download/v\(version)/POKEMON_ANIL.zip"
    }
}

// MARK: - Internet access for a game's own online features

/// What the player decided about a game using the internet by itself (a
/// gacha, mystery gifts, online battles...). No decision means FGplay asks the
/// first time the game tries to connect.
public enum GameInternetPermission: String, Codable, Sendable, CaseIterable {
    case allowed
    case denied
}

/// One decision per game, kept in UserDefaults.
public struct GameInternetPermissionStore: @unchecked Sendable {
    public static let keyPrefix = "fgplay.internet-permission.v1."

    // UserDefaults is thread-safe; it is just not marked Sendable.
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func permission(for gameID: UUID) -> GameInternetPermission? {
        defaults.string(forKey: key(for: gameID)).flatMap(GameInternetPermission.init(rawValue:))
    }

    /// `nil` forgets the decision, so the game asks again.
    public func setPermission(_ permission: GameInternetPermission?, for gameID: UUID) {
        if let permission {
            defaults.set(permission.rawValue, forKey: key(for: gameID))
        } else {
            defaults.removeObject(forKey: key(for: gameID))
        }
    }

    private func key(for gameID: UUID) -> String {
        Self.keyPrefix + gameID.uuidString.lowercased()
    }
}

@MainActor
public final class GameOnlineConsentStore: ObservableObject {
    @Published public var preferences: GameOnlineConsentPreferences {
        didSet { persist() }
    }

    private let defaults: UserDefaults
    private let key: String

    public init(gameID: UUID, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = "rpgmr.online-consent.v1.\(gameID.uuidString.lowercased())"
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(GameOnlineConsentPreferences.self, from: data),
           decoded.schemaVersion == GameOnlineConsentPreferences.schemaVersion {
            preferences = decoded
        } else {
            preferences = GameOnlineConsentPreferences()
        }
    }

    public func isEnabled(_ service: GameExternalService) -> Bool {
        preferences.enabledServices.contains(service)
    }

    public func setEnabled(_ enabled: Bool, service: GameExternalService) {
        if enabled {
            preferences.enabledServices.insert(service)
        } else {
            preferences.enabledServices.remove(service)
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: key)
    }
}
