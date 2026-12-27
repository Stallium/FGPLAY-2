import Foundation
import CryptoKit
import PlayerCore

public enum GameExperienceSettingsRecoveryPolicy: Sendable, Equatable {
    case preserveAndUseDefaults
    /// Editing UIs must not mistake recovery defaults for preferences read from disk.
    case preserveAndThrow
}

public enum GameExperienceSettingsError: LocalizedError, Sendable {
    case unsupportedSchema(file: String, found: Int, supported: Int)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedSchema(file, found, supported):
            return "El archivo \(file) usa el esquema \(found), pero esta versión admite hasta \(supported)."
        }
    }
}

/// Versioned, atomic persistence for global defaults, per-game overrides and
/// controller profiles. A malformed or future-version file is preserved with
/// a timestamped diagnostic suffix before a safe default is returned.
public actor GameExperienceSettingsStore {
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
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    public func loadDefaults(recoveryPolicy: GameExperienceSettingsRecoveryPolicy = .preserveAndUseDefaults) throws -> GameExperienceDefaults {
        let url = try appPaths.settingsDirectoryURL.appendingPathComponent("global.json")
        return try loadPreservingInvalid(
            GameExperienceDefaults.self,
            from: url,
            supportedSchema: GameExperienceDefaults.schemaVersion,
            fallback: .default,
            schema: \GameExperienceDefaults.schemaVersion,
            recoveryPolicy: recoveryPolicy
        )
    }

    public func saveDefaults(_ defaults: GameExperienceDefaults) throws {
        try persist(defaults, to: try appPaths.settingsDirectoryURL.appendingPathComponent("global.json"))
    }

    public func loadOverrides(for gameID: UUID, recoveryPolicy: GameExperienceSettingsRecoveryPolicy = .preserveAndUseDefaults) throws -> GameExperienceOverrides {
        let url = try appPaths.gameSettingsDirectoryURL.appendingPathComponent("\(gameID.uuidString).json")
        return try loadPreservingInvalid(
            GameExperienceOverrides.self,
            from: url,
            supportedSchema: GameExperienceOverrides.schemaVersion,
            fallback: GameExperienceOverrides(),
            schema: \GameExperienceOverrides.schemaVersion,
            recoveryPolicy: recoveryPolicy
        )
    }

    public func saveOverrides(_ overrides: GameExperienceOverrides, for gameID: UUID) throws {
        let url = try appPaths.gameSettingsDirectoryURL.appendingPathComponent("\(gameID.uuidString).json")
        try persist(overrides, to: url)
    }

    public func effectiveExperience(for gameID: UUID) throws -> EffectiveGameExperience {
        try loadOverrides(for: gameID).resolving(over: loadDefaults())
    }

    public func loadControllerProfile(for gameID: UUID, recoveryPolicy: GameExperienceSettingsRecoveryPolicy = .preserveAndUseDefaults) throws -> ControllerProfile {
        let url = try appPaths.controllerProfilesDirectoryURL.appendingPathComponent("\(gameID.uuidString).json")
        return try loadPreservingInvalid(
            ControllerProfile.self,
            from: url,
            supportedSchema: ControllerProfile.schemaVersion,
            fallback: ControllerProfile(),
            schema: \ControllerProfile.schemaVersion,
            recoveryPolicy: recoveryPolicy
        )
    }

    public func saveControllerProfile(_ profile: ControllerProfile, for gameID: UUID) throws {
        let url = try appPaths.controllerProfilesDirectoryURL.appendingPathComponent("\(gameID.uuidString).json")
        try persist(profile, to: url)
    }

    public func preserveLegacyKeybindingsIfNeeded(gameID: UUID, searchRoots: [URL]) throws -> [URL] {
        let legacyRoot = try appPaths.controllerProfilesDirectoryURL
            .appendingPathComponent("Legacy", isDirectory: true)
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
        let marker = legacyRoot.appendingPathComponent(".imported-v1")
        guard !fileManager.fileExists(atPath: marker.path) else { return [] }
        try fileManager.createDirectory(at: legacyRoot, withIntermediateDirectories: true)

        var preserved: [URL] = []
        for root in searchRoots {
            let entries = (try? fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for source in entries where source.lastPathComponent.hasPrefix("keybindings.mkxp") {
                let destination = legacyRoot.appendingPathComponent(source.lastPathComponent)
                guard !fileManager.fileExists(atPath: destination.path) else { continue }
                try fileManager.copyItem(at: source, to: destination)
                preserved.append(destination)
            }
        }
        try Data("preserved=\(preserved.count)\n".utf8).write(to: marker, options: .atomic)
        return preserved
    }

    private func persist<T: Encodable>(_ value: T, to url: URL) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try encoder.encode(value)
#if os(iOS)
        // iOS data protection is meaningful and available to the app after the
        // first unlock. On macOS this option can create an unreadable file for
        // a locally signed process (NSPOSIXErrorDomain/EPERM), so the Mac store
        // relies on the same atomic replacement without applying iOS-only
        // protection semantics.
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
#else
        try data.write(to: url, options: .atomic)
#endif
    }

    private func loadPreservingInvalid<T: Decodable>(
        _ type: T.Type,
        from url: URL,
        supportedSchema: Int,
        fallback: T,
        schema: KeyPath<T, Int>,
        recoveryPolicy: GameExperienceSettingsRecoveryPolicy
    ) throws -> T {
        if recoveryPolicy == .preserveAndThrow {
            // Read failures are storage errors, never recoverable defaults.
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                return fallback
            }
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let found = object["schemaVersion"] as? Int, found > supportedSchema {
                try preserveStrictInvalidData(data, at: url, reason: "future-schema")
                throw GameExperienceSettingsError.unsupportedSchema(file: url.lastPathComponent, found: found, supported: supportedSchema)
            }
            do {
                let value = try decoder.decode(type, from: data)
                guard value[keyPath: schema] <= supportedSchema else {
                    try preserveStrictInvalidData(data, at: url, reason: "future-schema")
                    throw GameExperienceSettingsError.unsupportedSchema(file: url.lastPathComponent, found: value[keyPath: schema], supported: supportedSchema)
                }
                return value
            } catch let error as GameExperienceSettingsError {
                throw error
            } catch {
                try preserveStrictInvalidData(data, at: url, reason: "corrupt")
                throw error
            }
        }
        guard fileManager.fileExists(atPath: url.path) else { return fallback }
        do {
            let value = try decoder.decode(type, from: Data(contentsOf: url))
            guard value[keyPath: schema] <= supportedSchema else {
                try preserveInvalidFile(at: url, reason: "future-schema")
                throw GameExperienceSettingsError.unsupportedSchema(
                    file: url.lastPathComponent,
                    found: value[keyPath: schema],
                    supported: supportedSchema
                )
            }
            return value
        } catch let error as GameExperienceSettingsError {
            throw error
        } catch {
            try preserveInvalidFile(at: url, reason: "corrupt")
            return fallback
        }
    }

    /// Stable content-based names bound identical retries to one forensic copy.
    /// The original is never replaced, moved or deleted by a failed read.
    private func preserveStrictInvalidData(_ data: Data, at url: URL, reason: String) throws {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        var preserved = url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent).\(reason)-\(digest)")
        if fileManager.fileExists(atPath: preserved.path) {
            if (try? Data(contentsOf: preserved)) == data { return }
            preserved = preserved.appendingPathExtension(UUID().uuidString)
        }
        try data.write(to: preserved, options: .atomic)
    }

    private func preserveInvalidFile(at url: URL, reason: String) throws {
        let formatter = ISO8601DateFormatter()
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let preserved = url.deletingLastPathComponent().appendingPathComponent(
            "\(url.lastPathComponent).\(reason)-\(stamp)"
        )
        if !fileManager.fileExists(atPath: preserved.path) {
            try fileManager.copyItem(at: url, to: preserved)
        }
    }
}
