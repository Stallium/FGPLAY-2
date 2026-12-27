import Foundation
import PlayerCore

/// Resolves every application-owned path from one injectable root.
///
/// Production callers normally use the static compatibility properties. Tests
/// and command-line smoke runs should create an instance with an explicit root
/// (or set `RPGMR_APP_SUPPORT_ROOT`) and inject it into their coordinator.
public struct AppPaths: Hashable, Sendable {
    public static let appFolderName = "FGplay2"
    public static let applicationSupportRootEnvironmentKey = "RPGMR_APP_SUPPORT_ROOT"

    public let rootURL: URL
    /// True for the real `Application Support/FGplay2` folder, false for an
    /// explicit root, `RPGMR_APP_SUPPORT_ROOT` or a test folder.
    public let isDefaultLocation: Bool

    public init(
        applicationSupportRoot: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) throws {
        let resolvedRoot: URL
        var isDefaultLocation = false
        if let applicationSupportRoot {
            resolvedRoot = applicationSupportRoot
        } else if let override = environment[Self.applicationSupportRootEnvironmentKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !override.isEmpty {
            resolvedRoot = URL(fileURLWithPath: override, isDirectory: true)
        } else if Self.isRunningUnderXCTest(environment: environment) {
            // A number of older tests still use the static compatibility
            // properties below.  Make that surface safe by construction: an
            // XCTest process must never fall back to the user's real
            // Application Support directory, even when a test forgot to
            // inject AppPaths explicitly.
            resolvedRoot = fileManager.temporaryDirectory
                .appendingPathComponent(
                    "RPGMakerRunner-XCTest-\(ProcessInfo.processInfo.processIdentifier)",
                    isDirectory: true
                )
        } else {
            let base = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            resolvedRoot = base.appendingPathComponent(Self.appFolderName, isDirectory: true)
            isDefaultLocation = true
        }

        rootURL = resolvedRoot.standardizedFileURL
        self.isDefaultLocation = isDefaultLocation
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    public var importsDirectoryURL: URL { get throws { try childDirectory(named: "ImportedGames") } }
    public var savesDirectoryURL: URL { get throws { try childDirectory(named: "Saves") } }
    public var diagnosticsDirectoryURL: URL { get throws { try childDirectory(named: "Diagnostics") } }
    public var runtimeDirectoryURL: URL { get throws { try childDirectory(named: "Runtime") } }
    public var normalizedBundlesDirectoryURL: URL { get throws { try childDirectory(named: "NormalizedXPBundles") } }
    public var certificationsDirectoryURL: URL { get throws { try childDirectory(named: "Certifications") } }
    public var settingsDirectoryURL: URL { get throws { try childDirectory(named: "Settings") } }
    public var gameSettingsDirectoryURL: URL { get throws { try settingsDirectoryURL.appendingDirectory(named: "Games") } }
    public var artworkDirectoryURL: URL { get throws { try childDirectory(named: "Artwork") } }
    public var controllerProfilesDirectoryURL: URL { get throws { try childDirectory(named: "ControllerProfiles") } }
    public var saveBackupsDirectoryURL: URL { get throws { try childDirectory(named: "SaveBackups") } }
    public var importManifestsDirectoryURL: URL { get throws { try childDirectory(named: "ImportManifests") } }
    public var behaviorParityDirectoryURL: URL { get throws { try certificationsDirectoryURL.appendingDirectory(named: "BehaviorParity") } }
    public var libraryFileURL: URL { rootURL.appendingPathComponent("library.json", isDirectory: false) }
    public var bookmarksFileURL: URL { rootURL.appendingPathComponent("bookmarks.json", isDirectory: false) }

    public func certificationFileURL(for gameID: UUID) throws -> URL {
        try certificationsDirectoryURL.appendingPathComponent("\(gameID.uuidString).json", isDirectory: false)
    }

    /// The RTPs the player imported, shared by every game: `<root>/RTP`.
    public var rtpLibrary: RTPLibrary {
        RTPLibrary(rootURL: rootURL.appendingPathComponent("RTP", isDirectory: true))
    }

    /// Where earlier Mac builds kept the RTPs: `Application Support/FGplay/RTP`,
    /// outside this app's folder. Only the real data folder looks there.
    public var legacyRTPRootURL: URL? {
        guard isDefaultLocation else { return nil }
        return rootURL.deletingLastPathComponent()
            .appendingPathComponent("FGplay", isDirectory: true)
            .appendingPathComponent("RTP", isDirectory: true)
    }

    /// Moves each RTP from `legacyRoot` that `rtpLibrary` does not have yet;
    /// one it already has stays where it was, so nothing is overwritten or
    /// lost. Empty legacy folders are removed. Returns the RTPs moved.
    @discardableResult
    public func migrateRTPs(from legacyRoot: URL?, fileManager: FileManager = .default) throws -> [RTPKind] {
        guard let legacyRoot else { return [] }
        let legacy = RTPLibrary(rootURL: legacyRoot)
        let current = rtpLibrary
        var moved: [RTPKind] = []
        for kind in legacy.installed where !current.isInstalled(kind) {
            try fileManager.createDirectory(at: current.rootURL, withIntermediateDirectories: true)
            try fileManager.moveItem(at: legacy.url(for: kind), to: current.url(for: kind))
            moved.append(kind)
        }
        for folder in [legacyRoot, legacyRoot.deletingLastPathComponent()] {
            let contents = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? ["?"]
            guard contents.allSatisfy({ $0 == ".DS_Store" }) else { break }
            try? fileManager.removeItem(at: folder)
        }
        return moved
    }

    private func childDirectory(named name: String) throws -> URL {
        let url = rootURL.appendingPathComponent(name, isDirectory: true)
        try Self.ensureDirectoryExists(at: url)
        return url
    }

    // MARK: - Static compatibility surface

    public static var applicationSupportDirectory: URL { get throws { try AppPaths().rootURL } }
    public static var importsDirectory: URL { get throws { try AppPaths().importsDirectoryURL } }
    public static var savesDirectory: URL { get throws { try AppPaths().savesDirectoryURL } }
    public static var diagnosticsDirectory: URL { get throws { try AppPaths().diagnosticsDirectoryURL } }
    public static var runtimeDirectory: URL { get throws { try AppPaths().runtimeDirectoryURL } }
    public static var normalizedBundlesDirectory: URL { get throws { try AppPaths().normalizedBundlesDirectoryURL } }
    public static var certificationsDirectory: URL { get throws { try AppPaths().certificationsDirectoryURL } }
    public static var settingsDirectory: URL { get throws { try AppPaths().settingsDirectoryURL } }
    public static var artworkDirectory: URL { get throws { try AppPaths().artworkDirectoryURL } }
    public static var controllerProfilesDirectory: URL { get throws { try AppPaths().controllerProfilesDirectoryURL } }
    public static var saveBackupsDirectory: URL { get throws { try AppPaths().saveBackupsDirectoryURL } }
    public static var libraryFile: URL { get throws { try AppPaths().libraryFileURL } }
    public static var bookmarksFile: URL { get throws { try AppPaths().bookmarksFileURL } }

    public static func ensureDirectoryExists(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private static func isRunningUnderXCTest(environment: [String: String]) -> Bool {
        let markers = [
            "XCTestConfigurationFilePath",
            "XCTestBundlePath",
            "XCTestSessionIdentifier",
            "XCInjectBundleInto"
        ]
        return markers.contains { key in
            guard let value = environment[key] else { return false }
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

private extension URL {
    func appendingDirectory(named name: String) throws -> URL {
        let url = appendingPathComponent(name, isDirectory: true)
        try AppPaths.ensureDirectoryExists(at: url)
        return url
    }
}
