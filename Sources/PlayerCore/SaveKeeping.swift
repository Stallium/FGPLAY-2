import CryptoKit
import Darwin
import Foundation
import Network

/// "1 archivo", "3 archivos".
public func saveFileCount(_ count: Int) -> String {
    count == 1 ? "1 archivo" : "\(count) archivos"
}

/// Asks the system for time to finish a piece of work if the player leaves the app, and
/// returns how to give it back. Only iOS suspends apps.
public typealias SaveKeepingExtraTime = @MainActor (String) -> @MainActor () -> Void

/// Keeps automatic copies of one game's saves while it is played.
///
/// A copy is made shortly after the game saves, when the app goes to the background and when
/// the session ends. Whatever could not be copied (the app was closed first, there was no
/// space) is copied by the next session or the next time the app opens.
@MainActor
public final class AutomaticSaveBackup {
    private let savesDirectory: URL
    private let copyIfNeeded: @Sendable () async throws -> Bool
    private let extraTime: SaveKeepingExtraTime
    private let quietPeriod: Duration
    private let minimumInterval: Duration
    private var monitor: SaveChangeMonitor?
    private var waiting: Task<Void, Never>?
    private var ending: Task<Void, Never>?
    private var lastCopyAt: ContinuousClock.Instant?
    private var initialSignature: String?
    /// True once the game wrote something in this session.
    public private(set) var hasSeenSave = false
    /// The saved games the last copy holds; nil until there is one.
    public private(set) var copiedFiles: SavedGameFiles?

    /// `copyIfNeeded` copies the saves unless a copy already holds exactly these, and tells
    /// whether it made one.
    public init(
        savesDirectory: URL,
        quietPeriod: Duration = .seconds(3),
        minimumInterval: Duration = .seconds(30),
        extraTime: @escaping SaveKeepingExtraTime = { _ in {} },
        copyIfNeeded: @escaping @Sendable () async throws -> Bool
    ) {
        self.savesDirectory = savesDirectory
        self.copyIfNeeded = copyIfNeeded
        self.extraTime = extraTime
        self.quietPeriod = quietPeriod
        self.minimumInterval = minimumInterval
    }

    /// Starts with the saves found on disk: a previous session may have ended uncopied.
    /// The same game can start again after `finish()`, once its last copy is done.
    public func start() {
        guard monitor == nil else { return }
        let previous = ending
        ending = nil
        let monitor = SaveChangeMonitor(rootURL: savesDirectory) { [weak self] in
            Task { @MainActor [weak self] in self?.savesDidChange() }
        }
        self.monitor = monitor
        monitor.start()
        guard let previous else { return schedule(after: .zero) }
        Task { [weak self] in
            await previous.value
            guard let self, self.monitor != nil else { return }
            self.schedule(after: .zero)
        }
    }

    /// Copies what is not copied yet. False when it could not.
    @discardableResult
    public func copyNow() async -> Bool {
        await noticeChanges()
        let savesDirectory = savesDirectory
        // Looked at before copying: a save written meanwhile is not in this copy.
        let files = await Task.detached(priority: .utility) { SavedGameFiles(in: savesDirectory) }.value
        do {
            // Its own task: cancelling a wait never interrupts a copy.
            let copyIfNeeded = copyIfNeeded
            if try await Task(operation: { try await copyIfNeeded() }).value {
                lastCopyAt = .now
            }
            copiedFiles = files
            return true
        } catch {
#if DEBUG
            print("RPGMR_AUTOMATIC_BACKUP_ERROR \(error.localizedDescription)")
#endif
            return false
        }
    }

    /// The app is about to be suspended: iOS lets it finish the copy first.
    public func copyBeforeSuspension() {
        let giveBack = extraTime("FGplay.AutomaticSaveBackup")
        Task {
            await copyNow()
            giveBack()
        }
    }

    /// The game has closed. Leaving right after saving must not leave that save uncopied, so
    /// the last copy is made here, and iOS lets it finish if the player leaves the app.
    @discardableResult
    public func finish() -> Task<Void, Never> {
        if let ending { return ending }
        monitor?.stop()
        monitor = nil
        waiting?.cancel()
        waiting = nil
        let giveBack = extraTime("FGplay.FinalSaveBackup")
        let task = Task {
            for attempt in 0..<3 {
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(500)) }
                if await copyNow() { break }
            }
            giveBack()
        }
        ending = task
        return task
    }

    private func savesDidChange() {
        guard monitor != nil else { return }
        var delay = quietPeriod
        if let lastCopyAt { delay = max(delay, minimumInterval - (ContinuousClock.now - lastCopyAt)) }
        schedule(after: delay)
    }

    private func schedule(after delay: Duration) {
        waiting?.cancel()
        waiting = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            // A file still being written, or no space left: try again later.
            if await !self.copyNow(), !Task.isCancelled { self.schedule(after: self.minimumInterval) }
        }
    }

    private func noticeChanges() async {
        let url = savesDirectory
        guard let signature = try? await Task.detached(priority: .utility, operation: {
            try SaveFolderSignature.quick(of: url)
        }).value else { return }
        if let initialSignature {
            hasSeenSave = hasSeenSave || signature != initialSignature
        } else {
            initialSignature = signature
        }
    }
}

/// Recursive vnode monitor for the small per-game UserData tree. Directory
/// events rebuild the watch list so newly-created save files are included;
/// regular-file writes only notify `onChange`.
/// Attributes are left out: reading a save to copy it changes when it was last read, and that
/// is not a new save.
public final class SaveChangeMonitor: @unchecked Sendable {
    private let rootURL: URL
    private let queue = DispatchQueue(
        label: "com.alvarito.fgplay2.save-change-monitor",
        qos: .utility
    )
    private let onChange: @Sendable () -> Void
    private var sources: [DispatchSourceFileSystemObject] = []
    private var rebuildWorkItem: DispatchWorkItem?
    private var isStopped = false

    public init(rootURL: URL, onChange: @escaping @Sendable () -> Void) {
        self.rootURL = rootURL.standardizedFileURL
        self.onChange = onChange
    }

    public func start() {
        queue.async { [weak self] in
            self?.rebuildSources()
        }
    }

    public func stop() {
        queue.async { [self] in
            guard !isStopped else { return }
            isStopped = true
            rebuildWorkItem?.cancel()
            rebuildWorkItem = nil
            sources.forEach { $0.cancel() }
            sources.removeAll()
        }
    }

    private func rebuildSources() {
        guard !isStopped else { return }
        sources.forEach { $0.cancel() }
        sources.removeAll()

        var observedURLs: [(url: URL, isDirectory: Bool)] = [(rootURL, true)]
        if let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            while let url = enumerator.nextObject() as? URL {
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                observedURLs.append((url, values?.isDirectory == true))
            }
        }

        for observed in observedURLs {
            let url = observed.url
            let descriptor = open(url.path, O_EVTONLY | O_CLOEXEC)
            guard descriptor >= 0 else { continue }
            let eventMask: DispatchSource.FileSystemEvent = observed.isDirectory
                ? [.write, .rename, .delete]
                : [.write, .extend, .rename, .delete]
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: eventMask,
                queue: queue
            )
            source.setEventHandler { [weak self] in
                guard let self, !isStopped else { return }
                onChange()
                let events = source.data
                let topologyChanged = observed.isDirectory ||
                    !events.intersection([.rename, .delete]).isEmpty
                if topologyChanged {
                    scheduleRebuild()
                }
            }
            source.setCancelHandler {
                close(descriptor)
            }
            sources.append(source)
            source.resume()
        }
    }

    private func scheduleRebuild() {
        rebuildWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.rebuildSources()
        }
        rebuildWorkItem = workItem
        queue.asyncAfter(deadline: .now() + .seconds(1), execute: workItem)
    }
}

/// Which automatic copies stay. A game that saves by itself fills the limit in minutes, so the
/// last copy of each of the latest days played stays too, to go back to before something went
/// wrong.
public enum AutomaticSaveCopyRetention {
    public static let limit = 10
    public static let days = 5

    public static func kept<ID: Hashable>(
        _ copies: [(id: ID, createdAt: Date)], calendar: Calendar = .current
    ) -> Set<ID> {
        let newestFirst = copies.sorted { $0.createdAt > $1.createdAt }
        var kept = Set(newestFirst.prefix(limit).map(\.id))
        var seen: [Date] = []
        for copy in newestFirst where seen.count < days {
            let day = calendar.startOfDay(for: copy.createdAt)
            guard !seen.contains(day) else { continue }
            seen.append(day)
            kept.insert(copy.id)
        }
        return kept
    }
}

/// Tells whether a save folder changed without reading its files.
public enum SaveFolderSignature {
    public static func quick(of directory: URL) throws -> String {
        guard let files = FileManager.default.enumerator(atPath: directory.path) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        var entries: [String] = []
        while let path = files.nextObject() as? String {
            guard let attributes = files.fileAttributes,
                  attributes[.type] as? FileAttributeType != .typeDirectory else { continue }
            let changed = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            entries.append("\(path)\u{0}\((attributes[.size] as? NSNumber)?.int64Value ?? 0)\u{0}\(changed)")
        }
        return SHA256.hash(data: Data(entries.sorted().joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}

/// Looks after the saves of every game when none of them is on screen: makes the copies a
/// session could not finish and uploads to iCloud what is still pending. It runs when the app
/// opens or comes back, when a game closes and when the connection returns.
@MainActor
public final class SaveUpkeep {
    /// Where a game's saves are and the name of its copies in iCloud.
    public struct UploadSource: Sendable {
        let savesDirectory: URL
        let identity: GameContentIdentity

        public init(savesDirectory: URL, identity: GameContentIdentity) {
            self.savesDirectory = savesDirectory
            self.identity = identity
        }
    }

    /// One game of the library, whatever its engine and platform.
    public struct Game: Sendable {
        let gameID: UUID
        let recipe: GameRuntimeRecipe
        let uploadSource: @Sendable () async throws -> UploadSource?
        let bringTogether: @Sendable () async throws -> Void
        let copyIfNeeded: @Sendable () async throws -> Void

        /// `uploadSource` is nil for a game that iCloud could not tell from others;
        /// `bringTogether` brings in the saves that are still inside the game's own folder;
        /// `copyIfNeeded` makes an automatic copy of the saves no copy has yet.
        public init(
            gameID: UUID,
            recipe: GameRuntimeRecipe,
            uploadSource: @escaping @Sendable () async throws -> UploadSource?,
            bringTogether: @escaping @Sendable () async throws -> Void,
            copyIfNeeded: @escaping @Sendable () async throws -> Void
        ) {
            self.gameID = gameID
            self.recipe = recipe
            self.uploadSource = uploadSource
            self.bringTogether = bringTogether
            self.copyIfNeeded = copyIfNeeded
        }
    }

    private let games: () -> [Game]
    private let ledger: SaveUploadLedger
    private let canUpload: () -> Bool
    private let makeClient: @Sendable () throws -> any SaveSnapshotUploading
    private let extraTime: SaveKeepingExtraTime
    private var playing: UUID?
    private var copied: Set<UUID> = []
    private var work: Task<Void, Never>?
    private var isRequested = false
    private var network: NWPathMonitor?
    private var networkWasOnline: Bool?
    private var isWaitingForNetwork = false

    public init(
        ledger: SaveUploadLedger = .standard,
        canUpload: @escaping () -> Bool = {
            CloudSaveSyncPreferences.automaticUploadIsEnabled() && CloudKitSaveSyncAvailability.hasRequiredEntitlements
        },
        makeClient: @escaping @Sendable () throws -> any SaveSnapshotUploading = { try CloudKitSaveSyncClient() },
        extraTime: @escaping SaveKeepingExtraTime = { _ in {} },
        games: @escaping () -> [Game]
    ) {
        self.ledger = ledger
        self.canUpload = canUpload
        self.makeClient = makeClient
        self.extraTime = extraTime
        self.games = games
    }

    /// From here on the game may save, so its upload is pending until it is done: whatever
    /// happens to the app in between, the next launch knows.
    public func gameStarted(_ gameID: UUID) {
        playing = gameID
        ledger.sessionStarted(gameID: gameID)
    }

    /// `isCopied`: the session makes its own last copy, so what is left is the upload.
    public func gameEnded(_ gameID: UUID, isCopied: Bool, catchesUp: Bool = true) {
        if playing == gameID { playing = nil }
        if isCopied { copied.insert(gameID) } else { copied.remove(gameID) }
        if catchesUp { catchUp() }
    }

    public func forget(_ gameID: UUID) {
        ledger.forget(gameID: gameID)
    }

    @discardableResult
    public func catchUp() -> Task<Void, Never> {
        isRequested = true
        if let work { return work }
        let giveBack = extraTime("FGplay.SaveUpkeep")
        let task = Task {
            while isRequested {
                isRequested = false
                await run()
            }
            work = nil
            giveBack()
        }
        work = task
        return task
    }

    private func run() async {
        // Nothing of this runs under a game: closing it starts again.
        var pending: [Game] = []
        for game in games() {
            guard playing == nil else { return }
            let isPending = canUpload() && ledger.mayNeedUpload(gameID: game.gameID)
            if isPending || !copied.contains(game.gameID) { await protect(game, isPending: isPending) }
            if isPending { pending.append(game) }
        }
        for game in pending {
            guard playing == nil, await upload(game) else { return }
        }
    }

    private func protect(_ game: Game, isPending: Bool) async {
        let needsCopy = !copied.contains(game.gameID)
        let isDone = await Task.detached(priority: .utility) {
            do {
                // RPG Maker games already save outside their folder; looking into it again
                // is only worth it before an upload.
                if isPending || game.recipe.isGameMaker8 { try await game.bringTogether() }
                if needsCopy { try await game.copyIfNeeded() }
                return true
            } catch {
                return false
            }
        }.value
        if isDone { copied.insert(game.gameID) }
    }

    /// False when nothing else can be uploaded for now either.
    private func upload(_ game: Game) async -> Bool {
        guard let source = try? await game.uploadSource() else { return true }
        let identity = source.identity
        do {
            let client = try makeClient()
            let ledger = ledger
            let outcome = try await Task.detached(priority: .utility) {
                try await CloudSaveOperationExecutor.run(policy: .mutationDefault) {
                    try await SaveUploader(ledger: ledger).upload(
                        gameID: game.gameID,
                        savesDirectory: source.savesDirectory,
                        identity: identity,
                        recipe: game.recipe,
                        using: client
                    )
                }
            }.value
            switch outcome {
            case .uploaded:
                CloudSaveSyncStatusStore.recordSuccess(for: identity)
            case .alreadyThere:
                if CloudSaveSyncStatusStore.status(for: identity)?.isPending == true {
                    CloudSaveSyncStatusStore.recordSuccess(for: identity)
                }
            case .newerOnesElsewhere:
                CloudSaveSyncStatusStore.recordNewerCopiesElsewhere(for: identity)
            case .nothingSaved:
                break
            }
            return true
        } catch {
            CloudSaveSyncStatusStore.recordFailure(error, for: identity)
#if DEBUG
            print("RPGMR_CLOUD_AUTO_SYNC_FAILED game=\(game.gameID.uuidString) error=\(error.localizedDescription)")
#endif
            // A problem with this game's own saves says nothing about the others.
            guard Self.concernsEveryGame(error) else { return true }
            waitForNetwork()
            return false
        }
    }

    nonisolated static func concernsEveryGame(_ error: any Error) -> Bool {
        switch error as? SaveSyncError {
        case nil, .cloudCapabilityUnavailable, .cloudAccountUnavailable, .cloudKeyNotSynchronized,
             .cloudKeyMismatch, .keychainFailure, .operationTimedOut, .operationCancelled:
            true
        default:
            false
        }
    }

    private func waitForNetwork() {
        isWaitingForNetwork = true
        guard network == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isOnline = path.status == .satisfied
            MainActor.assumeIsolated {
                // Its first report is the state it starts in, not a change.
                if self?.networkWasOnline == false, isOnline { self?.networkDidReturn() }
                self?.networkWasOnline = isOnline
            }
        }
        monitor.start(queue: .main)
        network = monitor
    }

    func networkDidReturn() {
        guard isWaitingForNetwork else { return }
        isWaitingForNetwork = false
        catchUp()
    }
}
