import CryptoKit
import Foundation

/// Which games may have progress that iCloud does not have yet.
///
/// A game is written down when it starts, before it can save, and crossed out once its saves
/// are uploaded. Closing the app from the app switcher, a crash or a trip without network
/// therefore leave the upload pending for the next launch instead of lost.
public final class SaveUploadLedger: @unchecked Sendable {
    public static let standard = SaveUploadLedger()

    private struct Entry: Codable {
        /// The oldest session whose saves are still to be uploaded.
        var pendingSince: Date?
        /// The last session's start.
        var lastSessionAt: Date?
        var uploadedSaves: String?
        var identity: String?
    }

    private static let key = "saveSync.uploads.v1"
    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func sessionStarted(gameID: UUID, at date: Date = Date()) {
        update(gameID) { entry in
            entry.pendingSince = entry.pendingSince ?? date
            entry.lastSessionAt = date
        }
    }

    /// True for a game with an unfinished upload, and for one never seen here before: what it
    /// saved with an earlier version of the app may not have been uploaded.
    public func mayNeedUpload(gameID: UUID) -> Bool {
        guard let entry = entries()[gameID.uuidString] else { return true }
        return entry.pendingSince != nil
    }

    func isTracked(gameID: UUID) -> Bool { entries()[gameID.uuidString] != nil }

    func lastSessionDate(gameID: UUID) -> Date? {
        entries()[gameID.uuidString]?.lastSessionAt
    }

    /// Nothing left to upload of what was saved up to `session`; `saves` identifies what
    /// iCloud has now. A game opened again in the meantime stays pending.
    func finished(gameID: UUID, saves: String?, identity: GameContentIdentity, upTo session: Date?) {
        update(gameID) { entry in
            if entry.lastSessionAt == session { entry.pendingSince = nil }
            entry.uploadedSaves = saves
            entry.identity = identity.digest
        }
    }

    func hasUploaded(gameID: UUID, saves: String, identity: GameContentIdentity) -> Bool {
        guard let entry = entries()[gameID.uuidString] else { return false }
        return entry.uploadedSaves == saves && entry.identity == identity.digest
    }

    /// After deleting a copy from iCloud, the same saves may be uploaded again.
    public func forgetUploads(of identity: GameContentIdentity) {
        lock.withLock {
            var all = entriesUnlocked()
            for (id, entry) in all where entry.identity == identity.digest {
                all[id]?.uploadedSaves = nil
            }
            store(all)
        }
    }

    public func forget(gameID: UUID) {
        lock.withLock {
            var all = entriesUnlocked()
            all[gameID.uuidString] = nil
            store(all)
        }
    }

    private func update(_ gameID: UUID, _ change: (inout Entry) -> Void) {
        lock.withLock {
            var all = entriesUnlocked()
            var entry = all[gameID.uuidString] ?? Entry()
            change(&entry)
            all[gameID.uuidString] = entry
            store(all)
        }
    }

    private func entries() -> [String: Entry] { lock.withLock { entriesUnlocked() } }

    private func entriesUnlocked() -> [String: Entry] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    private func store(_ entries: [String: Entry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

/// The two things an upload needs from iCloud.
public protocol SaveSnapshotUploading: Sendable {
    func listSnapshots(matching gameIdentity: GameContentIdentity?) async throws -> [CloudKitSaveSyncRecord]
    @discardableResult
    func uploadSnapshot(_ captured: SaveSyncCapturedSnapshot) async throws -> SaveSyncSnapshotManifest
}

extension CloudKitSaveSyncClient: SaveSnapshotUploading {}

public enum SaveUploadOutcome: Equatable, Sendable {
    case uploaded(files: Int)
    /// iCloud already has these saves.
    case alreadyThere
    case nothingSaved
    /// Other devices filled the history with newer saves; adding this older one would
    /// push one of them out.
    case newerOnesElsewhere
}

/// Uploads a game's saves. Snapshots are only added, never replaced, and each one carries the
/// date it was saved, so one that goes up late does not pass for the newest.
public struct SaveUploader: Sendable {
    /// An upload this long after saving has to look at what other devices did meanwhile.
    static let lateness: TimeInterval = 600

    private let ledger: SaveUploadLedger
    private let limits: SaveSyncPackageLimits

    public init(ledger: SaveUploadLedger = .standard, limits: SaveSyncPackageLimits = .init()) {
        self.ledger = ledger
        self.limits = limits
    }

    /// `isRequested` is for the player's own "upload now", which always adds a copy.
    public func upload(
        gameID: UUID,
        savesDirectory: URL,
        identity: GameContentIdentity,
        recipe: GameRuntimeRecipe,
        isRequested: Bool = false,
        using client: some SaveSnapshotUploading,
        now: Date = Date()
    ) async throws -> SaveUploadOutcome {
        let session = ledger.lastSessionDate(gameID: gameID)
        let isTracked = ledger.isTracked(gameID: gameID)
        func finished(_ saves: String?) {
            ledger.finished(gameID: gameID, saves: saves, identity: identity, upTo: session)
        }
        func capture(createdAt date: Date) throws -> SaveSyncCapturedSnapshot {
            try SaveSyncPackageCodec.captureSnapshot(
                fromSavesDirectory: savesDirectory, gameIdentity: identity,
                sourceState: .runtimeStopped, createdAt: date, limits: limits,
                leavingOut: { recipe.isLeftOutOfCloud($0) }
            )
        }
        guard let newest = KeptSaves.lastSaved(in: savesDirectory, leavingOut: { recipe.isLeftOutOfCloud($0) }) else {
            if !isRequested { finished(nil) }
            return .nothingSaved
        }
        let savedAt = isRequested ? now : min(now, newest)
        let captured = try capture(createdAt: savedAt)
        let saves = Self.signature(of: captured.manifest)
        if !isRequested {
            guard !ledger.hasUploaded(gameID: gameID, saves: saves, identity: identity) else {
                finished(saves)
                return .alreadyThere
            }
            if now.timeIntervalSince(savedAt) > Self.lateness {
                let history = try await client.listSnapshots(matching: identity)
                // An earlier version of the app uploaded without writing it down.
                if !isTracked, history.contains(where: { $0.createdAt >= savedAt }) {
                    finished(saves)
                    return .alreadyThere
                }
                if history.count >= CloudKitSaveSyncClient.maximumSnapshotsPerGame,
                   history.allSatisfy({ $0.createdAt > savedAt }) {
                    finished(saves)
                    return .newerOnesElsewhere
                }
            }
        }
        try await client.uploadSnapshot(captured)
        finished(saves)
        return .uploaded(files: captured.manifest.files.count)
    }

    static func signature(of manifest: SaveSyncSnapshotManifest) -> String {
        let text = manifest.files.map { "\($0.relativePath)\u{0}\($0.sha256)" }.joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
