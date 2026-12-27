import Darwin
import Foundation
import PlayerCore
import UIKit

/// One game's saves on this device, whatever its engine.
public struct IOSGameSaves: Sendable {
    public let gameID: UUID
    public let owner: SaveOwner
    public let profile: GameRuntimeRecipe
    public let gameDirectoryURL: URL
    /// When the game's files were put in the library; nil if unknown.
    public let importedAt: Date?
    private let documentsURL: URL?
    private let applicationSupportURL: URL?

    public init(
        gameID: UUID,
        owner: SaveOwner,
        profile: GameRuntimeRecipe,
        gameDirectoryURL: URL,
        importedAt: Date?,
        documentsURL: URL? = nil,
        applicationSupportURL: URL? = nil
    ) {
        self.gameID = gameID
        self.owner = owner
        self.profile = profile
        self.gameDirectoryURL = gameDirectoryURL
        self.importedAt = importedAt
        self.documentsURL = documentsURL
        self.applicationSupportURL = applicationSupportURL
    }

    public var roots: IOSGameStorageRoots {
        IOSGameStorageCoordinator.roots(
            gameID: gameID, profile: profile,
            documentsURL: documentsURL, applicationSupportURL: applicationSupportURL
        )
    }

    /// Creates the game's folders without looking inside the game.
    public func prepareFolders() throws -> IOSGameStorageRoots {
        let roots = try IOSGameStorageCoordinator.prepare(
            gameID: gameID, profile: profile,
            documentsURL: documentsURL, applicationSupportURL: applicationSupportURL
        )
        try? IOSGameStorageCoordinator.recordOwner(owner, gameID: gameID, documentsURL: documentsURL)
        return roots
    }

    /// Creates the folders and brings in every save that is still inside the game's folder.
    /// Throws if one could not be copied: until it is, the game's folder must not go away.
    @discardableResult
    public func bringTogether() throws -> IOSGameStorageRoots {
        let roots = try prepareFolders()
        try IOSGameStorageCoordinator.bringSaves(
            from: gameDirectoryURL, to: roots, profile: profile, importedAt: importedAt
        )
        return roots
    }

    public func backupStore() -> IOSSaveBackupStore {
        let roots = roots
        return IOSSaveBackupStore(userDataURL: roots.userDataURL, backupsRootURL: roots.backupsURL)
    }
}

public extension IOSGameSaves {
    /// Keeps automatic copies of these saves while the game is played.
    @MainActor
    func automaticBackup(in store: IOSSaveBackupStore) -> AutomaticSaveBackup {
        AutomaticSaveBackup(
            savesDirectory: roots.userDataURL,
            extraTime: { IOSBackgroundTask(name: $0).end },
            copyIfNeeded: { try await store.createAutomaticIfNeeded() != nil }
        )
    }

    var upkeep: SaveUpkeep.Game {
        SaveUpkeep.Game(
            gameID: gameID,
            recipe: profile,
            uploadSource: {
                owner.cloudIdentity.map { .init(savesDirectory: roots.userDataURL, identity: $0) }
            },
            bringTogether: { try bringTogether() },
            copyIfNeeded: { _ = try await backupStore().createAutomaticIfNeeded() }
        )
    }
}

extension IOSGameStorageCoordinator {
    /// Up to build 37 the engine gave games the path of their data folder without its final
    /// separator. A game that adds a file name to it (Essentials 21: DIRECTORY + "Game.rxdata")
    /// saved as `UserDataGame.rxdata`, beside UserData: without copies and without iCloud.
    /// Puts those files where the game looks for them now. The newer of two stays, and the other
    /// one is kept in LegacyReconciliationBackups.
    static func bringFilesSavedBeside(_ userDataURL: URL) throws {
        let fileManager = FileManager.default
        let folder = userDataURL.deletingLastPathComponent()
        let prefix = userDataURL.lastPathComponent
        // "UserData 2", "UserData.zip" or "UserData-old" are the player's own, made in Files.
        let glued = ((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []).filter {
            $0.hasPrefix(prefix) && $0.dropFirst(prefix.count).first.map { $0.isLetter || $0.isNumber } == true
        }
        guard !glued.isEmpty else { return }
        let displaced = folder
            .appendingPathComponent("LegacyReconciliationBackups", isDirectory: true)
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        for name in glued.sorted() {
            try bringItem(
                at: folder.appendingPathComponent(name),
                to: userDataURL.appendingPathComponent(String(name.dropFirst(prefix.count))),
                displaced: displaced.appendingPathComponent(String(name.dropFirst(prefix.count)))
            )
        }
    }

    private static func bringItem(at source: URL, to destination: URL, displaced: URL) throws {
        let fileManager = FileManager.default
        func attributes(_ url: URL) -> [FileAttributeKey: Any]? {
            try? fileManager.attributesOfItem(atPath: url.path)
        }
        func move(_ item: URL, to target: URL) throws {
            try fileManager.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: item, to: target)
        }
        guard let found = attributes(source),
              let type = found[.type] as? FileAttributeType,
              type == .typeDirectory || type == .typeRegular else { return }
        guard let existing = attributes(destination) else {
            return try move(source, to: destination)
        }
        if type == .typeDirectory, existing[.type] as? FileAttributeType == .typeDirectory {
            for name in try fileManager.contentsOfDirectory(atPath: source.path).sorted() {
                try bringItem(
                    at: source.appendingPathComponent(name),
                    to: destination.appendingPathComponent(name),
                    displaced: displaced.appendingPathComponent(name)
                )
            }
            if try fileManager.contentsOfDirectory(atPath: source.path).isEmpty {
                try fileManager.removeItem(at: source)
            }
            return
        }
        if type == .typeRegular, existing[.type] as? FileAttributeType == .typeRegular,
           fileManager.contentsEqual(atPath: source.path, andPath: destination.path) {
            return try fileManager.removeItem(at: source)
        }
        let isNewer = (found[.modificationDate] as? Date ?? .distantPast)
            > (existing[.modificationDate] as? Date ?? .distantPast)
        guard isNewer else {
            return try move(source, to: displaced)
        }
        try move(destination, to: displaced)
        try move(source, to: destination)
    }
}

/// One UIKit background task, ended exactly once: when the work finishes or
/// when the system's time runs out, whichever comes first.
@MainActor
public final class IOSBackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    public init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    public func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
