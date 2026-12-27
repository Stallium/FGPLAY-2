import CompatibilityKit
import Combine
import Foundation
import HTMLRuntimeKit
import PlayerCore
import RGSSRuntimeKit
import SwiftUI

protocol LibraryViewModelCoordinating: Actor {
    func loadGames() async throws -> [GameRecord]
    func loadCachedGames() async throws -> [GameRecord]
    func verificationUpdates(for records: [GameRecord]) async -> AsyncStream<GameLibraryVerificationEvent>
    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord
    func addGame(
        from sourceURL: URL,
        mode: GameSourceMode,
        progress: (@Sendable (GameImportProgress) -> Void)?
    ) async throws -> GameRecord
    func updateGame(
        gameID: UUID,
        from sourceURL: URL,
        progress: (@Sendable (GameImportProgress) -> Void)?
    ) async throws -> GameRecord
    func copyLibrary(from folderURL: URL, progress: (@Sendable (_ title: String) -> Void)?) async throws -> CopiedLibrary
    func update(_ record: GameRecord) async throws
    func remove(gameID: UUID) async throws
    func remove(gameID: UUID, keepingSaves: Bool) async throws
    func saveUploadSource(for record: GameRecord) async throws -> SaveUpkeep.UploadSource?
    func bringSavesTogether(for record: GameRecord) async throws
    func copySavesIfNeeded(for record: GameRecord, displayName: String?) async throws -> Bool
    func removeSaveData(gameID: UUID) async throws
    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest)
    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics]
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws
    func certificationReport(for gameID: UUID) async throws -> GameCertificationReport?
    func importCertificationManifest(at manifestURL: URL, for selectedGameID: UUID) async throws -> GameRecord
    func exportCertificationCampaignSeed(
        for gameID: UUID,
        to directoryURL: URL,
        campaignID: UUID,
        createdAt: Date
    ) async throws -> URL
    func setManualArtwork(gameID: UUID, sourceURL: URL) async throws -> GameRecord
    func restoreAutomaticArtwork(gameID: UUID) async throws -> GameRecord
    func rescanArtwork(gameID: UUID, force: Bool) async throws -> GameRecord
}

extension GameLibraryCoordinator: LibraryViewModelCoordinating {}

extension LibraryViewModelCoordinating {
    func remove(gameID: UUID, keepingSaves _: Bool) async throws { try await remove(gameID: gameID) }
    func saveUploadSource(for _: GameRecord) async throws -> SaveUpkeep.UploadSource? { nil }
    func bringSavesTogether(for _: GameRecord) async throws {}
    func copySavesIfNeeded(for _: GameRecord, displayName _: String?) async throws -> Bool { false }

    func addGame(
        from sourceURL: URL,
        mode: GameSourceMode,
        progress _: (@Sendable (GameImportProgress) -> Void)?
    ) async throws -> GameRecord {
        try await addGame(from: sourceURL, mode: mode)
    }

    func loadCachedGames() async throws -> [GameRecord] {
        try await loadGames()
    }

    func removeSaveData(gameID _: UUID) async throws {}

    func verificationUpdates(for records: [GameRecord]) async -> AsyncStream<GameLibraryVerificationEvent> {
        AsyncStream { $0.finish() }
    }

    func certificationReport(for gameID: UUID) async throws -> GameCertificationReport? {
        nil
    }

    func importCertificationManifest(at manifestURL: URL, for selectedGameID: UUID) async throws -> GameRecord {
        throw NSError(
            domain: "LibraryViewModelCoordinating",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Este coordinador no admite importar certificaciones."]
        )
    }

    func exportCertificationCampaignSeed(
        for gameID: UUID,
        to directoryURL: URL,
        campaignID: UUID,
        createdAt: Date
    ) async throws -> URL {
        throw NSError(
            domain: "LibraryViewModelCoordinating",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "Este coordinador no admite exportar campañas de certificación."]
        )
    }

    func setManualArtwork(gameID _: UUID, sourceURL _: URL) async throws -> GameRecord {
        throw NSError(
            domain: "LibraryViewModelCoordinating",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "Este coordinador no admite cambiar carátulas."]
        )
    }

    func restoreAutomaticArtwork(gameID _: UUID) async throws -> GameRecord {
        throw NSError(
            domain: "LibraryViewModelCoordinating",
            code: 4,
            userInfo: [NSLocalizedDescriptionKey: "Este coordinador no admite restaurar carátulas."]
        )
    }

    func rescanArtwork(gameID _: UUID, force _: Bool) async throws -> GameRecord {
        throw NSError(
            domain: "LibraryViewModelCoordinating",
            code: 5,
            userInfo: [NSLocalizedDescriptionKey: "Este coordinador no admite analizar carátulas."]
        )
    }
}

/// Initialization failure is recoverable, but never redirects application data
/// to a temporary or empty catalog. Each retry uses the same factory/root.
struct MacStorageInitializationError: LocalizedError {
    let detail: String

    init(_ error: Error) {
        let nsError = error as NSError
        var details = [nsError.localizedDescription, "\(nsError.domain) (\(nsError.code))"]
        if let path = nsError.userInfo[NSFilePathErrorKey] as? String {
            details.append(path)
        } else if let url = nsError.userInfo[NSURLErrorKey] as? URL {
            details.append(url.path)
        }
        detail = details.joined(separator: "\n")
    }

    var errorDescription: String? {
        "No se pudo abrir el almacenamiento de la app. Comprueba el espacio y los permisos y vuelve a intentarlo.\n\(detail)"
    }
}

actor RecoverableLibraryCoordinator: LibraryViewModelCoordinating {
    private let factory: @Sendable () throws -> any LibraryViewModelCoordinating
    private var instance: (any LibraryViewModelCoordinating)?

    init(factory: @escaping @Sendable () throws -> any LibraryViewModelCoordinating) {
        self.factory = factory
    }

    private func resolved() throws -> any LibraryViewModelCoordinating {
        if let instance { return instance }
        do {
            let coordinator = try factory()
            instance = coordinator
            return coordinator
        } catch {
            throw MacStorageInitializationError(error)
        }
    }

    func loadGames() async throws -> [GameRecord] { try await resolved().loadGames() }
    func loadCachedGames() async throws -> [GameRecord] { try await resolved().loadCachedGames() }
    func verificationUpdates(for records: [GameRecord]) async -> AsyncStream<GameLibraryVerificationEvent> {
        // Verification follows a successful load; never initializes silently.
        guard let instance else { return AsyncStream { $0.finish() } }
        return await instance.verificationUpdates(for: records)
    }
    func addGame(from url: URL, mode: GameSourceMode) async throws -> GameRecord {
        try await resolved().addGame(from: url, mode: mode)
    }
    func addGame(from url: URL, mode: GameSourceMode, progress: (@Sendable (GameImportProgress) -> Void)?) async throws -> GameRecord {
        try await resolved().addGame(from: url, mode: mode, progress: progress)
    }
    func updateGame(gameID: UUID, from url: URL, progress: (@Sendable (GameImportProgress) -> Void)?) async throws -> GameRecord {
        try await resolved().updateGame(gameID: gameID, from: url, progress: progress)
    }
    func copyLibrary(from folderURL: URL, progress: (@Sendable (_ title: String) -> Void)?) async throws -> CopiedLibrary {
        try await resolved().copyLibrary(from: folderURL, progress: progress)
    }
    func update(_ record: GameRecord) async throws { try await resolved().update(record) }
    func remove(gameID: UUID) async throws { try await resolved().remove(gameID: gameID) }
    func remove(gameID: UUID, keepingSaves: Bool) async throws {
        try await resolved().remove(gameID: gameID, keepingSaves: keepingSaves)
    }
    func saveUploadSource(for record: GameRecord) async throws -> SaveUpkeep.UploadSource? {
        try await resolved().saveUploadSource(for: record)
    }
    func bringSavesTogether(for record: GameRecord) async throws {
        try await resolved().bringSavesTogether(for: record)
    }
    func copySavesIfNeeded(for record: GameRecord, displayName: String?) async throws -> Bool {
        try await resolved().copySavesIfNeeded(for: record, displayName: displayName)
    }
    func removeSaveData(gameID: UUID) async throws { try await resolved().removeSaveData(gameID: gameID) }
    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        try await resolved().resolveLaunchContext(for: record)
    }
    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary {
        try await resolved().diagnosticsSummary(for: gameID)
    }
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] {
        try await resolved().diagnosticsTail(for: gameID, limit: limit)
    }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {
        try await resolved().appendDiagnostic(diagnostic, for: gameID)
    }
    func certificationReport(for gameID: UUID) async throws -> GameCertificationReport? {
        try await resolved().certificationReport(for: gameID)
    }
    func importCertificationManifest(at url: URL, for selectedGameID: UUID) async throws -> GameRecord {
        try await resolved().importCertificationManifest(at: url, for: selectedGameID)
    }
    func exportCertificationCampaignSeed(for gameID: UUID, to url: URL, campaignID: UUID, createdAt: Date) async throws -> URL {
        try await resolved().exportCertificationCampaignSeed(for: gameID, to: url, campaignID: campaignID, createdAt: createdAt)
    }
    func setManualArtwork(gameID: UUID, sourceURL: URL) async throws -> GameRecord {
        try await resolved().setManualArtwork(gameID: gameID, sourceURL: sourceURL)
    }
    func restoreAutomaticArtwork(gameID: UUID) async throws -> GameRecord {
        try await resolved().restoreAutomaticArtwork(gameID: gameID)
    }
    func rescanArtwork(gameID: UUID, force: Bool) async throws -> GameRecord {
        try await resolved().rescanArtwork(gameID: gameID, force: force)
    }
}

@MainActor
final class LibraryViewModel: ObservableObject {
    enum GameExperienceSection: String, Equatable {
        case display
        case controller
        case hud
        case turbo
        case backups
        case info
    }

    enum ArtworkOperationState: Equatable {
        case analyzing
        case applyingManual
        case restoringAutomatic
        case ready
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .analyzing, .applyingManual, .restoringAutomatic: true
            case .ready, .failed: false
            }
        }

        var accessibilityLabel: String {
            switch self {
            case .analyzing: "Analizando carátula automática"
            case .applyingManual: "Preparando carátula personalizada"
            case .restoringAutomatic: "Restaurando carátula automática"
            case .ready: "Carátula actualizada"
            case .failed(let message): "Error de carátula: \(message)"
            }
        }
    }
    enum LaunchStep: Equatable {
        case save
        case resolve
        case prepare
        case present
        case start
    }

    enum LaunchDestination: Identifiable {
        case html(LaunchRequest)
        case rgss(RGSSLaunchSession)
        case gameMaker8(LaunchRequest)

        var id: String {
            switch self {
            case .html(let request), .gameMaker8(let request):
                return request.gameID.uuidString
            case .rgss(let session):
                return session.id.uuidString
            }
        }
    }

    @Published var games: [GameRecord] = [] {
        didSet { refreshDisplayNames() }
    }
    @Published var selectedGameID: UUID?
    @Published var gameExperienceSection: GameExperienceSection = .display
    @Published var isBusy = false { didSet { keepWorkingWhileNeeded() } }
    @Published var errorMessage: String?
    @Published var activeLaunch: LaunchDestination? {
        didSet { finishSheetPlaySessionIfEnded(previous: oldValue) }
    }
    @Published var diagnostics: [RuntimeDiagnostics] = []
    @Published var diagnosticsSummary = RuntimeDiagnosticsSummary()
    @Published private(set) var isLoadingLibrary = true
    @Published private(set) var libraryLoadErrorMessage: String?
    @Published private(set) var selectedCertificationReport: GameCertificationReport?
    @Published private(set) var certificationImportMessage: String?
    @Published private(set) var activeRGSSSession: RGSSLaunchSession?
    /// The GameMaker game on screen; its panel keeps it.
    weak var gameMakerPlayer: GM8MacPlayerModel?
    @Published private(set) var libraryVerificationStates: [UUID: LibraryVerificationUpdate] = [:]
    @Published private(set) var gameImportProgress: GameImportProgress?
    @Published private(set) var isGameImportInProgress = false
    @Published private(set) var pendingPokemonAnilUpdateGameID: UUID?
    @Published private(set) var pokemonAnilUpdateProgress: PokemonAnilUpdateProgress?
    @Published private(set) var isPokemonAnilUpdateInProgress = false { didSet { keepWorkingWhileNeeded() } }
    @Published private(set) var pokemonAnilUpdateErrorMessage: String?
    @Published private(set) var artworkOperationStates: [UUID: ArtworkOperationState] = [:]
    /// Names the player gave to games (GameDisplayNameStore). The records keep
    /// the game's own title; views ask `displayTitle(for:)`.
    @Published private(set) var customDisplayNames: [UUID: String] = [:]
    /// The game whose files are being replaced by a newer version.
    private(set) var updatingGameID: UUID?
    /// True while a compressed game is being unpacked, before the normal folder import.
    @Published private(set) var isExtractingGameArchive = false

    /// Held while FGplay copies or updates a game. Without it macOS slows the
    /// app down as soon as another window covers it (App Nap), and may sleep.
    private(set) var longWork: NSObjectProtocol?

    private func keepWorkingWhileNeeded() {
        let isNeeded = isBusy || isPokemonAnilUpdateInProgress
        if isNeeded, longWork == nil {
            longWork = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "FGplay copia un juego")
        } else if !isNeeded, let work = longWork {
            ProcessInfo.processInfo.endActivity(work)
            longWork = nil
        }
    }

    /// Play time and favourites, shared with the iPhone and iPad libraries.
    let playStats: GamePlayStatsStore

    var isPokemonAnilMaintenanceActive: Bool {
        pendingPokemonAnilUpdateGameID != nil
            || isPokemonAnilUpdateInProgress
    }

    private let coordinator: any LibraryViewModelCoordinating
    private let rgssLaunchSessionFactory: (LaunchRequest) -> RGSSLaunchSession
    private let yieldForLaunchPresentation: @Sendable () async -> Void
    private let selectionRuntimeStopBarrier: @Sendable () async -> Void
    private let launchStepObserver: @MainActor (LaunchStep) -> Void
    private let pokemonAnilVersionChecker: @Sendable (
        GameOnlineConsentPreferences
    ) async throws -> PokemonAnilVersionReport
    private var activeRGSSStateCancellable: AnyCancellable?
    private var launchTask: Task<Void, Never>?
    private var launchGeneration: UUID?
    private var launchTaskGameID: UUID?
    private var selectionGeneration: UUID?
    private var removingGameIDs: Set<UUID> = []
    private var gamesRestoringSaves: Set<UUID> = []
    private var libraryVerificationTask: Task<Void, Never>?
    private var gameImportTask: Task<Void, Never>?
    private var gameImportGeneration: UUID?
    private var activeLibraryLoadCount = 0
    private var libraryLoadGeneration: UUID?
    private var pokemonAnilUpdateTask: Task<Void, Never>?
    /// Finishes the copies and iCloud uploads that a session left pending.
    private(set) lazy var saveUpkeep = SaveUpkeep(ledger: saveUploadLedger) { [weak self] in
        guard let self else { return [] }
        return self.games.map { self.saveUpkeepGame(for: $0) }
    }
    private let saveUploadLedger: SaveUploadLedger
    private var isTerminating = false
    private var isStoppingForManualCloudOperation = false
    private let displayNameDefaults: UserDefaults
    private let archiveExtractionRoot: URL
    private let playClock: @MainActor () -> Date
    private var activePlaySession: PlaySessionTiming?
    private var playStatsCancellable: AnyCancellable?

    /// Wall time of the game the launcher started, from a successful start
    /// until its runtime ends (helper exit, window closed or replaced).
    private struct PlaySessionTiming {
        let gameID: UUID
        let runtimeID: String
        let startedAt: Date
    }

    init(
        coordinator: (any LibraryViewModelCoordinating)? = nil,
        rgssLaunchSessionFactory: ((LaunchRequest) -> RGSSLaunchSession)? = nil,
        yieldForLaunchPresentation: @escaping @Sendable () async -> Void = { await Task.yield() },
        selectionRuntimeStopBarrier: @escaping @Sendable () async -> Void = {},
        launchStepObserver: @escaping @MainActor (LaunchStep) -> Void = { _ in },
        pokemonAnilVersionChecker: (@Sendable (
            GameOnlineConsentPreferences
        ) async throws -> PokemonAnilVersionReport)? = nil,
        coordinatorFactory: (@Sendable () throws -> any LibraryViewModelCoordinating)? = nil,
        playStats: GamePlayStatsStore? = nil,
        displayNameDefaults: UserDefaults = .standard,
        saveUploadLedger: SaveUploadLedger = .standard,
        archiveExtractionRoot: URL? = nil,
        playClock: @escaping @MainActor () -> Date = { Date() }
    ) {
        let diagnosticsStore = DiagnosticsStore()
        self.playStats = playStats ?? GamePlayStatsStore.shared
        self.displayNameDefaults = displayNameDefaults
        self.saveUploadLedger = saveUploadLedger
        self.archiveExtractionRoot = archiveExtractionRoot ?? FileManager.default.temporaryDirectory
        self.playClock = playClock

        if let coordinator {
            self.coordinator = coordinator
        } else {
            self.coordinator = RecoverableLibraryCoordinator(factory: coordinatorFactory ?? {
                try GameLibraryCoordinator(diagnosticsStore: diagnosticsStore)
            })
        }

        let runtimeSession = RGSSRuntimeSession()
        self.rgssLaunchSessionFactory = rgssLaunchSessionFactory ?? { request in
            RGSSLaunchSession(
                request: request,
                runtimeSession: runtimeSession,
                diagnosticsStore: diagnosticsStore
            )
        }
        self.yieldForLaunchPresentation = yieldForLaunchPresentation
        self.selectionRuntimeStopBarrier = selectionRuntimeStopBarrier
        self.launchStepObserver = launchStepObserver
        self.pokemonAnilVersionChecker = pokemonAnilVersionChecker ?? { consent in
            try await GameOnlineServiceCoordinator()
                .checkPokemonAnilVersion(consent: consent)
        }
        // Favourites and play time live in their own store; republish its
        // changes so every library view refreshes through this model.
        playStatsCancellable = self.playStats.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    func load() async {
        let generation = UUID()
        libraryLoadGeneration = generation
        libraryVerificationTask?.cancel()
        libraryVerificationTask = nil
        let previousLoadError = libraryLoadErrorMessage
        activeLibraryLoadCount += 1
        isLoadingLibrary = true
        defer {
            activeLibraryLoadCount -= 1
            isLoadingLibrary = activeLibraryLoadCount > 0
        }

        do {
            let loadedGames = try await coordinator.loadCachedGames()
            guard libraryLoadGeneration == generation else { return }
            games = loadedGames
            libraryLoadErrorMessage = nil
            if errorMessage == previousLoadError { errorMessage = nil }
            libraryVerificationStates = Dictionary(uniqueKeysWithValues: games.map { game in
                (game.id, LibraryVerificationUpdate(gameID: game.id, state: .cached))
            })
            if let selectedGameID,
               !games.contains(where: { $0.id == selectedGameID }) {
                self.selectedGameID = games.first?.id
            } else {
                self.selectedGameID = self.selectedGameID ?? games.first?.id
            }
            if let selectedGameID, !isDiagnosticsRefreshSuspended(for: selectedGameID) {
                let summary = try await coordinator.diagnosticsSummary(for: selectedGameID)
                guard libraryLoadGeneration == generation else { return }
                let report = try await coordinator.certificationReport(for: selectedGameID)
                guard libraryLoadGeneration == generation else { return }
                diagnosticsSummary = summary
                selectedCertificationReport = report
                diagnostics = []
            } else {
                selectedCertificationReport = nil
            }
            startLibraryVerification(for: games, generation: generation)
        } catch {
            guard libraryLoadGeneration == generation else { return }
            libraryLoadErrorMessage = error.localizedDescription
            errorMessage = error.localizedDescription
        }
    }

    func verificationState(for gameID: UUID) -> LibraryVerificationUpdate? {
        libraryVerificationStates[gameID]
    }

    private func startLibraryVerification(for cachedGames: [GameRecord], generation: UUID) {
        libraryVerificationTask?.cancel()
        guard !cachedGames.isEmpty else { return }
        let coordinator = self.coordinator
        libraryVerificationTask = Task { @MainActor [weak self] in
            let stream = await coordinator.verificationUpdates(for: cachedGames)
            guard !Task.isCancelled, self?.libraryLoadGeneration == generation else { return }
            for await event in stream {
                guard !Task.isCancelled, let self, self.libraryLoadGeneration == generation else { return }
                self.libraryVerificationStates[event.update.gameID] = event.update
                if let verifiedRecord = event.verifiedRecord {
                    self.mergeLocalRecord(verifiedRecord)
                }
            }
            guard !Task.isCancelled, let self, self.libraryLoadGeneration == generation else { return }
            self.saveUpkeep.catchUp()
        }
    }

    func addGame(from url: URL, mode: GameSourceMode) {
        addGames(from: [url], mode: mode)
    }

    /// Imports folders and compressed games one after another (several can be
    /// dropped on the window at once). A game that fails does not stop the
    /// rest. With `replacing`, the only file is a newer version of that game.
    func addGames(from urls: [URL], mode: GameSourceMode, replacing gameID: UUID? = nil) {
        guard !isPokemonAnilMaintenanceActive, !urls.isEmpty, gameID == nil || urls.count == 1 else { return }
        gameImportTask?.cancel()
        let generation = UUID()
        gameImportGeneration = generation
        isBusy = true
        isGameImportInProgress = true
        updatingGameID = gameID
        // The progress panel shows the first game's step straight away.
        let firstIsArchive = MacGameArchiveImport.isArchive(urls[0])
        isExtractingGameArchive = firstIsArchive
        gameImportProgress = firstIsArchive || mode == .imported ? GameImportProgress(phase: .inventory) : nil
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.gameImportGeneration == generation {
                    self.isBusy = false
                    self.isGameImportInProgress = false
                    self.isExtractingGameArchive = false
                    self.updatingGameID = nil
                    self.gameImportProgress = nil
                    self.gameImportGeneration = nil
                    self.gameImportTask = nil
                }
            }
            var failures: [String] = []
            for url in urls {
                do {
                    try await self.importGame(from: url, mode: mode, replacing: gameID, generation: generation)
                    try Task.checkCancellation()
                    await self.load()
                } catch is CancellationError {
                    // Cancellation is user initiated and the staged importer rolls
                    // back its private transaction before control returns here.
                    break
                } catch {
                    failures.append(urls.count == 1
                        ? error.localizedDescription
                        : "\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            if !failures.isEmpty {
                self.errorMessage = failures.joined(separator: "\n\n")
            }
        }
        gameImportTask = task
    }

    /// Brings the games and saves of another FGplay from its data folder.
    func copyLibrary(from folder: URL, onGame: @escaping @MainActor (_ title: String) -> Void) async throws -> CopiedLibrary {
        isBusy = true
        defer { isBusy = false }
        let result = try await coordinator.copyLibrary(from: folder) { title in
            Task { @MainActor in onGame(title) }
        }
        refreshDisplayNames()
        await load()
        return result
    }

    private func importGame(
        from url: URL, mode: GameSourceMode, replacing gameID: UUID?, generation: UUID
    ) async throws {
        let isArchive = MacGameArchiveImport.isArchive(url)
        // It is unpacked into a temporary folder that is deleted afterwards,
        // so it can only become a copy managed by FGplay, never a linked folder.
        let effectiveMode: GameSourceMode = isArchive ? .imported : mode
        try Task.checkCancellation()
        if gameImportGeneration == generation {
            isExtractingGameArchive = isArchive
            gameImportProgress = effectiveMode == .imported ? GameImportProgress(phase: .inventory) : nil
        }
        var extraction: MacGameArchiveImport.Extraction?
        do {
            var sourceURL = url
            if isArchive {
                let extracted = try await MacGameArchiveImport.extract(
                    url,
                    into: archiveExtractionRoot,
                    progress: { [weak self] progress in
                        Task { @MainActor [weak self] in
                            guard let self,
                                  self.gameImportGeneration == generation,
                                  self.isExtractingGameArchive else { return }
                            self.gameImportProgress = GameImportProgress(
                                phase: .copying,
                                completedBytes: progress.completedBytes,
                                totalBytes: progress.totalBytes
                            )
                        }
                    }
                )
                extraction = extracted
                try Task.checkCancellation()
                sourceURL = extracted.gameRootURL
                if gameImportGeneration == generation {
                    isExtractingGameArchive = false
                    gameImportProgress = GameImportProgress(phase: .inventory)
                }
            }
            let reportProgress: @Sendable (GameImportProgress) -> Void = { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard self?.gameImportGeneration == generation else { return }
                    self?.gameImportProgress = progress
                }
            }
            if let gameID {
                _ = try await coordinator.updateGame(gameID: gameID, from: sourceURL, progress: reportProgress)
            } else {
                _ = try await coordinator.addGame(from: sourceURL, mode: effectiveMode, progress: reportProgress)
            }
        } catch {
            if let extraction { await MacGameArchiveImport.discard(extraction) }
            throw error
        }
        if let extraction { await MacGameArchiveImport.discard(extraction) }
    }

    func cancelGameImport() {
        gameImportTask?.cancel()
    }

    func presentPokemonAnilUpdateRequest(for gameID: UUID) async {
        guard games.contains(where: { $0.id == gameID }),
              !isPokemonAnilUpdateInProgress,
              pendingPokemonAnilUpdateGameID == nil else { return }
        guard !isGameImportInProgress,
              removingGameIDs.isEmpty,
              !artworkOperationStates.values.contains(where: \.isBusy) else {
            pokemonAnilUpdateErrorMessage =
                "Termina o cancela la importación, eliminación o análisis en curso antes de actualizar Pokémon Añil."
            return
        }
        // Both entry points are already explicit user decisions: the native
        // bridge fires only after Añil invokes its updater executable, and the
        // settings button says “Comprobar e instalar”. Mark the request before
        // dismissing the runtime so the intent survives the sheet transition.
        pendingPokemonAnilUpdateGameID = gameID
        // Cancel and drain launch preparation as well as any already presented
        // runtime. A task that has resolved the old managed path must be fully
        // gone before the updater is allowed to replace that directory.
        let launchToDrain = launchTask
        launchTask?.cancel()
        if let launchToDrain {
            await launchToDrain.value
        }
        await stopActiveRuntimeForManualCloudOperation()
        guard pendingPokemonAnilUpdateGameID == gameID,
              games.contains(where: { $0.id == gameID }) else {
            pendingPokemonAnilUpdateGameID = nil
            return
        }
        installPendingPokemonAnilUpdate()
    }

    private func installPendingPokemonAnilUpdate() {
        guard let gameID = pendingPokemonAnilUpdateGameID,
              let game = games.first(where: { $0.id == gameID }),
              !isPokemonAnilUpdateInProgress else { return }
        pendingPokemonAnilUpdateGameID = nil
        pokemonAnilUpdateTask?.cancel()
        isPokemonAnilUpdateInProgress = true
        pokemonAnilUpdateErrorMessage = nil
        pokemonAnilUpdateProgress = .init(phase: .checking, detail: "Comprobando release oficial")
        pokemonAnilUpdateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isPokemonAnilUpdateInProgress = false
                self.pokemonAnilUpdateTask = nil
            }
            do {
                let consentStore = GameOnlineConsentStore(gameID: game.id)
                consentStore.setEnabled(true, service: .pokemonAnilVersionCheck)
                consentStore.setEnabled(true, service: .pokemonAnilUpdater)
                let report = try await self.pokemonAnilVersionChecker(
                    consentStore.preferences
                )
                let context = try await self.coordinator.resolveLaunchContext(for: game)
                let fingerprint = try StableGameFingerprint.compute(
                    record: context.record,
                    rootURL: context.request.resolvedRootURL
                )
                await self.stopActiveRuntime(reason: .userClosedGame)
                let updater = try PokemonAnilUpdateCoordinator()
                _ = try await updater.install(
                    report: report,
                    game: context.record,
                    saveRoot: context.request.saveLocation.url,
                    gameFingerprint: fingerprint,
                    progress: { [weak self] progress in
                        guard progress.phase != .completed else { return }
                        Task { @MainActor in
                            guard self?.isPokemonAnilUpdateInProgress == true else { return }
                            self?.pokemonAnilUpdateProgress = progress
                        }
                    }
                )
                let shouldRelaunch = !Task.isCancelled
                await self.load()
                self.selectedGameID = game.id
                self.pokemonAnilUpdateProgress = .init(
                    phase: .completed,
                    detail: shouldRelaunch
                        ? "Actualización completada; iniciando Pokémon Añil"
                        : "Actualización completada; inicio automático cancelado"
                )
                if shouldRelaunch,
                   !Task.isCancelled,
                   let updated = self.games.first(where: { $0.id == game.id }) {
                    self.startLaunch(
                        updated,
                        persistOverrides: true,
                        allowsPokemonAnilMaintenance: true
                    )
                }
            } catch is CancellationError {
                self.pokemonAnilUpdateProgress = .init(phase: .cancelled, detail: "Actualización cancelada")
            } catch {
                self.pokemonAnilUpdateErrorMessage = error.localizedDescription
                self.pokemonAnilUpdateProgress = nil
            }
        }
    }

    func cancelPokemonAnilUpdate() {
        pokemonAnilUpdateTask?.cancel()
    }

    func dismissPokemonAnilUpdateError() {
        pokemonAnilUpdateErrorMessage = nil
    }

    func setManualArtwork(for gameID: UUID, from sourceURL: URL) async {
        guard !isPokemonAnilMaintenanceActive else { return }
        await performArtworkOperation(gameID: gameID, state: .applyingManual) {
            try await self.coordinator.setManualArtwork(gameID: gameID, sourceURL: sourceURL)
        }
    }

    func restoreAutomaticArtwork(for gameID: UUID) async {
        guard !isPokemonAnilMaintenanceActive else { return }
        await performArtworkOperation(gameID: gameID, state: .restoringAutomatic) {
            try await self.coordinator.restoreAutomaticArtwork(gameID: gameID)
        }
    }

    func rescanArtwork(for gameID: UUID) async {
        guard !isPokemonAnilMaintenanceActive else { return }
        await performArtworkOperation(gameID: gameID, state: .analyzing) {
            try await self.coordinator.rescanArtwork(gameID: gameID, force: true)
        }
    }

    func isArtworkBusy(for gameID: UUID) -> Bool {
        artworkOperationStates[gameID]?.isBusy == true
    }

    private func performArtworkOperation(
        gameID: UUID,
        state: ArtworkOperationState,
        operation: () async throws -> GameRecord
    ) async {
        guard artworkOperationStates[gameID]?.isBusy != true else { return }
        artworkOperationStates[gameID] = state
        do {
            let updated = try await operation()
            mergeLocalRecord(updated)
            artworkOperationStates[gameID] = .ready
        } catch {
            artworkOperationStates[gameID] = .failed(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    func removeSelectedGame() {
        guard let selected = selectedGame else { return }
        removeGame(selected)
    }

    /// Removes a game; its saves stay in FGplay's folder unless
    /// `deletingSaves` is true, as on iPhone and iPad.
    func removeGame(_ selected: GameRecord, deletingSaves: Bool = false) {
        guard !isPokemonAnilMaintenanceActive, !isRestoringSaves(of: selected.id),
              updatingGameID != selected.id else { return }
        guard removingGameIDs.insert(selected.id).inserted else { return }
        // A selection request can be suspended while an active runtime closes.
        // Invalidate it synchronously so deleting its target can never publish
        // that now-missing ID after the coordinator finishes the removal.
        selectionGeneration = UUID()
        let pendingLaunchToCancel: Task<Void, Never>?
        if launchTaskGameID == selected.id {
            pendingLaunchToCancel = launchTask
            launchTask?.cancel()
            launchGeneration = nil
            launchTask = nil
            launchTaskGameID = nil
        } else {
            pendingLaunchToCancel = nil
        }
        isBusy = true
        Task {
            defer {
                removingGameIDs.remove(selected.id)
                isBusy = false
            }
            do {
                if let pendingLaunchToCancel {
                    await pendingLaunchToCancel.value
                }
                if activeLaunchGameID == selected.id {
                    await stopActiveRuntime(reason: .gameRemoved)
                }
                try await coordinator.remove(gameID: selected.id, keepingSaves: !deletingSaves)
                if deletingSaves { saveUpkeep.forget(selected.id) }
                forgetLibraryMetadata(for: selected.id)
                removeLocalRecord(gameID: selected.id)
                await load()
            } catch {
                errorMessage = error.localizedDescription
                return
            }
            if deletingSaves {
                do {
                    try await coordinator.removeSaveData(gameID: selected.id)
                } catch {
                    errorMessage = "Se ha quitado el juego, pero no se han podido borrar sus partidas: \(error.localizedDescription)"
                }
            }
        }
    }

    func launchSelectedGame() {
        guard let selected = selectedGame else { return }
        launch(selected)
    }

    func launch(_ record: GameRecord, persistOverrides: Bool = true) {
        startLaunch(
            record,
            persistOverrides: persistOverrides,
            allowsPokemonAnilMaintenance: false
        )
    }

    private func startLaunch(
        _ record: GameRecord,
        persistOverrides: Bool,
        allowsPokemonAnilMaintenance: Bool
    ) {
        guard (allowsPokemonAnilMaintenance || !isPokemonAnilMaintenanceActive),
              !isRestoringSaves(of: record.id),
              !removingGameIDs.contains(record.id),
              updatingGameID != record.id,
              games.contains(where: { $0.id == record.id }) else { return }
        launchTask?.cancel()
        let generation = UUID()
        launchGeneration = generation
        launchTaskGameID = record.id
        isBusy = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.launchGeneration == generation {
                    self.isBusy = false
                    self.launchGeneration = nil
                    self.launchTask = nil
                    self.launchTaskGameID = nil
                }
            }
            do {
                try Task.checkCancellation()
                if self.selectedGameID != record.id {
                    guard await self.selectGame(record.id) else { return }
                }
                let launchRecord: GameRecord
                if persistOverrides {
                    launchRecord = try await self.persistLaunchRecordIfNeeded(record)
                } else {
                    launchRecord = record
                    await self.appendLaunchDiagnostic(
                        "Aplicando override transitorio de lanzamiento sin persistir cambios en la biblioteca.",
                        for: record.id
                    )
                }
                try Task.checkCancellation()
                self.observeLaunchStep(.resolve)
                await self.appendLaunchDiagnostic(
                    "Resolviendo el LaunchRequest final para \(launchRecord.title).",
                    for: launchRecord.id
                )
                let bundlePath = Bundle.main.bundleURL.path(percentEncoded: false)
                let executablePath = Bundle.main.executableURL?.path(percentEncoded: false) ?? "desconocido"
                await self.appendLaunchDiagnostic(
                    "Launcher binario activo: bundle=\(bundlePath) | executable=\(executablePath)",
                    for: launchRecord.id
                )
                let context = try await self.coordinator.resolveLaunchContext(for: launchRecord)
                try Task.checkCancellation()
                if persistOverrides {
                    self.mergeLocalRecord(context.record)
                }

                await self.stopActiveRuntime(reason: .sessionReplacement)
                try Task.checkCancellation()

                self.saveUpkeep.gameStarted(context.record.id)
                switch context.record.runtimeKind {
                case .html:
                    self.activeLaunch = .html(context.request)
                    self.beginPlaySession(
                        gameID: context.record.id,
                        runtimeID: Self.htmlPlayRuntimeID(context.request)
                    )
                    await self.recordSuccessfulLaunch(context.record)
                case .gm8:
                    self.activeLaunch = .gameMaker8(context.request)
                    self.beginPlaySession(
                        gameID: context.record.id,
                        runtimeID: Self.gameMakerPlayRuntimeID(context.request)
                    )
                    await self.recordSuccessfulLaunch(context.record)
                case .rgss:

                    // Reading a game's controls the first time takes a couple of
                    // seconds; the game starts meanwhile and gets them when ready.
                    let controllerProfile = Task {
                        await MacGameControls.prepareControllerProfile(for: context.request)
                    }
                    let launchSession = self.rgssLaunchSessionFactory(context.request)
                    self.trackActiveRGSSSession(launchSession)
                    Task { @MainActor [weak self, weak launchSession] in
                        guard let profile = await controllerProfile.value,
                              let launchSession,
                              self?.activeRGSSSession === launchSession
                        else { return }
                        launchSession.applyControllerProfile(profile)
                    }

                    self.observeLaunchStep(.prepare)
                    await self.appendLaunchDiagnostic(
                        "Preparando sesion RGSS antes de presentar la sheet.",
                        for: context.record.id
                    )
                    try await launchSession.prepareIfNeeded()
                    try Task.checkCancellation()

                    self.observeLaunchStep(.present)
                    await self.appendLaunchDiagnostic(
                        "Presentando la sheet del runtime RGSS.",
                        for: context.record.id
                    )
                    self.activeLaunch = .rgss(launchSession)

                    self.observeLaunchStep(.start)
                    await self.yieldForLaunchPresentation()
                    try Task.checkCancellation()
                    await self.appendLaunchDiagnostic(
                        "Arrancando helper RGSS tras ceder un ciclo a SwiftUI.",
                        for: context.record.id
                    )
                    await launchSession.startIfNeeded()
                    if self.activeRGSSSession === launchSession {
                        self.beginPlaySession(
                            gameID: context.record.id,
                            runtimeID: launchSession.id.uuidString
                        )
                    }
                    await self.recordSuccessfulLaunch(context.record)
                }
            } catch is CancellationError {
                // A newer launch or application shutdown owns cleanup.
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
        launchTask = task
    }

    private func recordSuccessfulLaunch(_ record: GameRecord) async {
        var updated = mergingLiveArtwork(into: record)
        updated.lastPlayedAt = Date()
        do {
            try await coordinator.update(updated)
            mergeLocalRecord(updated)
        } catch {
            await appendLaunchDiagnostic(
                "El juego se inició, pero no se pudo guardar su fecha de actividad: \(error.localizedDescription)",
                for: record.id
            )
        }
    }

    func save(_ record: GameRecord) {
        guard !isPokemonAnilMaintenanceActive else { return }
        Task {
            do {
                _ = try await persistRecord(mergingLiveArtwork(into: record))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    var selectedGame: GameRecord? {
        guard let selectedGameID else { return games.first }
        return games.first(where: { $0.id == selectedGameID }) ?? games.first
    }

    @discardableResult
    func selectGame(_ gameID: UUID?) async -> Bool {
        let generation = UUID()
        selectionGeneration = generation
        if selectedGameID != gameID {
            if let activeLaunchGameID, activeLaunchGameID != gameID {
                await stopActiveRuntime(reason: .gameSelectionChanged)
                await selectionRuntimeStopBarrier()
            }
            guard selectionGeneration == generation else { return false }
            guard gameID == nil || games.contains(where: { $0.id == gameID }) else {
                return false
            }
            selectedGameID = gameID
        }
        guard selectionGeneration == generation else { return false }
        certificationImportMessage = nil
        if let gameID {
            let report = try? await coordinator.certificationReport(for: gameID)
            guard selectionGeneration == generation else { return false }
            selectedCertificationReport = report
        } else {
            selectedCertificationReport = nil
        }
        return true
    }

    func refreshCertificationReport() async {
        guard let selectedGameID else {
            selectedCertificationReport = nil
            return
        }
        selectedCertificationReport = try? await coordinator.certificationReport(for: selectedGameID)
    }

    func importCertificationManifest(from manifestURL: URL) async {
        guard !isPokemonAnilMaintenanceActive else { return }
        guard let selectedGameID else {
            errorMessage = "Selecciona el juego al que pertenece el manifiesto de certificación."
            return
        }
        isBusy = true
        certificationImportMessage = nil
        let accessedSecurityScope = manifestURL.startAccessingSecurityScopedResource()
        defer {
            if accessedSecurityScope {
                manifestURL.stopAccessingSecurityScopedResource()
            }
            isBusy = false
        }

        do {
            let updated = try await coordinator.importCertificationManifest(
                at: manifestURL,
                for: selectedGameID
            )
            mergeLocalRecord(updated)
            selectedCertificationReport = try await coordinator.certificationReport(for: selectedGameID)
            if updated.certificationState == .certified,
               selectedCertificationReport?.result == .passed {
                certificationImportMessage = "Manifiesto validado y certificación aplicada."
            } else {
                certificationImportMessage = "Manifiesto validado, pero no autoriza certificar el estado actual. El juego continúa como candidato."
            }
        } catch {
            certificationImportMessage = "Importación rechazada: \(error.localizedDescription)"
            errorMessage = error.localizedDescription
        }
    }

    func exportCertificationCampaignSeedIfRequested(environment: [String: String]) async {
        guard let rawDirectory = environment["RPGMR_CERTIFICATION_SEED_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !rawDirectory.isEmpty,
            let rawGameID = environment["RPGMR_AUTOLAUNCH_GAME_ID"],
            let gameID = UUID(uuidString: rawGameID),
            let rawCampaignID = environment["RPGMR_CERTIFICATION_CAMPAIGN_ID"],
            let campaignID = UUID(uuidString: rawCampaignID),
            let rawCreatedAt = environment["RPGMR_CERTIFICATION_CAMPAIGN_CREATED_AT"],
            let createdAt = certificationCampaignDate(rawCreatedAt) else {
            return
        }
        do {
            _ = try await coordinator.exportCertificationCampaignSeed(
                for: gameID,
                to: URL(fileURLWithPath: rawDirectory, isDirectory: true),
                campaignID: campaignID,
                createdAt: createdAt
            )
        } catch {
            errorMessage = "No se pudo exportar el seed de certificación: \(error.localizedDescription)"
        }
    }

    private func certificationCampaignDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let wholeSeconds = ISO8601DateFormatter()
        wholeSeconds.formatOptions = [.withInternetDateTime]
        return wholeSeconds.date(from: value)
    }

    func refreshDiagnosticsSummary() async {
        guard let selectedGameID else {
            diagnosticsSummary = RuntimeDiagnosticsSummary()
            diagnostics = []
            return
        }
        guard !isDiagnosticsRefreshSuspended(for: selectedGameID) else { return }

        do {
            diagnosticsSummary = try await coordinator.diagnosticsSummary(for: selectedGameID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadDiagnosticsTail(limit: Int = 200) async {
        guard let selectedGameID else {
            diagnostics = []
            return
        }
        guard !isDiagnosticsRefreshSuspended(for: selectedGameID) else {
            diagnostics = []
            return
        }

        do {
            diagnostics = try await coordinator.diagnosticsTail(for: selectedGameID, limit: limit)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearLoadedDiagnostics() {
        diagnostics = []
    }

    func hasActiveRGSSSession(for gameID: UUID?) -> Bool {
        guard let gameID, let activeRGSSSession else { return false }
        return activeRGSSSession.request.gameID == gameID && activeRGSSSession.isSessionActive
    }

    func hasActiveNativeXPSession(for gameID: UUID?) -> Bool {
        false
    }

    func hasActiveRuntime(for gameID: UUID?) -> Bool {
        hasActiveRGSSSession(for: gameID) || hasActiveNativeXPSession(for: gameID)
            || gameMakerPlayer(for: gameID) != nil
    }

    /// The GameMaker game of that record while it is open.
    func gameMakerPlayer(for gameID: UUID?) -> GM8MacPlayerModel? {
        guard case .gameMaker8(let request) = activeLaunch, request.gameID == gameID,
              gameMakerPlayer?.gameID == gameID else { return nil }
        return gameMakerPlayer
    }


    func dismissActiveRGSSLaunch(for sessionID: UUID) async {
        guard case .rgss(let session) = activeLaunch,
              session.id == sessionID else { return }
        await stopActiveRuntime(reason: .launchSheetDismissed)
    }

    /// Opens again a game that stopped by itself.
    func retryActiveRGSSLaunch(for sessionID: UUID) async {
        guard case .rgss(let session) = activeLaunch, session.id == sessionID,
              let record = games.first(where: { $0.id == session.request.gameID }) else { return }
        await stopActiveRuntime(reason: .launchSheetDismissed)
        launch(record)
    }

    func stopActiveRuntime(reason: RGSSStopReason) async {

        let rgssSession = activeRGSSSession ?? {
            if case .rgss(let session) = activeLaunch { return session }
            return nil
        }()
        let launchIDToStop = activeLaunch?.id

        if let rgssSession {
            await rgssSession.stop(reason: reason)
            saveSessionEnded(gameID: rgssSession.request.gameID)
        }

        if activeRGSSSession === rgssSession {
            disconnectActiveRGSSSession()
        }
        // Its panel may be on the way out already, with `activeLaunch` empty.
        gameMakerPlayer?.stop()
        if activeLaunch?.id == launchIDToStop {
            activeLaunch = nil
        }
        // A GameMaker game may be writing a save while its thread winds down.
        await GM8MacRunningGames.waitUntilStopped(timeout: .seconds(3))
    }

    /// Stops the current game before an explicit iCloud upload/restore. The automatic upload
    /// waits for the next occasion, so the two never upload the same save in parallel.
    /// Closes `gameID` and keeps it closed, here and in the library, while `restore` changes
    /// its saves: a game that is open would go on with the old ones and save over the new.
    func keepingClosed(_ gameID: UUID, while restore: () async -> Void) async {
        guard gamesRestoringSaves.insert(gameID).inserted else { return }
        defer { gamesRestoringSaves.remove(gameID) }
        if launchTaskGameID == gameID, let pending = launchTask {
            pending.cancel()
            await pending.value
        }
        if activeLaunchGameID == gameID || hasActiveRuntime(for: gameID) {
            await stopActiveRuntimeForManualCloudOperation()
        }
        await restore()
    }

    /// True, telling the player, while the saves of `gameID` are being restored.
    private func isRestoringSaves(of gameID: UUID) -> Bool {
        guard gamesRestoringSaves.contains(gameID) else { return false }
        errorMessage = "Se está restaurando una partida de este juego. Espera a que termine."
        return true
    }

    func stopActiveRuntimeForManualCloudOperation() async {
        isStoppingForManualCloudOperation = true
        defer { isStoppingForManualCloudOperation = false }
        await stopActiveRuntime(reason: .userClosedGame)
    }

    func prepareForApplicationTermination() async {
        // What is left to upload stays written down for the next launch.
        isTerminating = true
        launchTask?.cancel()
        if let launchTask {
            await launchTask.value
        }
        launchTask = nil
        launchGeneration = nil
        launchTaskGameID = nil
        isBusy = false
        await stopActiveRuntime(reason: .applicationTermination)
    }

    /// Closes the open game as its own button would, sheet included: every game
    /// has one while it plays, and macOS refuses to quit while a sheet is open.
    func closeGameToQuit() async {
        if case .rgss = activeLaunch {
            // It runs in a process of its own; the sheet goes once it has closed.
            await stopActiveRuntime(reason: .applicationTermination)
            return
        }
        // Now, not when the panel notices that it is gone: the game may be writing a save.
        gameMakerPlayer?.stop()
        activeLaunch = nil
    }

    /// The launcher runs MV/MZ and GameMaker 8 games itself, in its own window.
    var isPlayingInSheet: Bool {
        switch activeLaunch {
        case .html, .gameMaker8:
            true
        default:
            false
        }
    }

    private func persistLaunchRecordIfNeeded(_ record: GameRecord) async throws -> GameRecord {
        let mergedRecord = mergingLiveArtwork(into: record)
        guard games.first(where: { $0.id == mergedRecord.id }) != mergedRecord else {
            return mergedRecord
        }

        observeLaunchStep(.save)
        await appendLaunchDiagnostic(
            "Persistiendo el perfil final antes del lanzamiento.",
            for: mergedRecord.id
        )
        return try await persistRecord(mergedRecord)
    }

    /// Detail screens intentionally keep an editable runtime draft. Artwork
    /// is refreshed independently in the background, so a later profile save
    /// must not put an older cover selection back into the library.
    private func mergingLiveArtwork(into draft: GameRecord) -> GameRecord {
        guard let live = games.first(where: { $0.id == draft.id }) else { return draft }
        var merged = draft
        merged.artwork = live.artwork
        merged.iconURL = live.iconURL
        return merged
    }

    private func persistRecord(_ record: GameRecord) async throws -> GameRecord {
        try await coordinator.update(record)
        mergeLocalRecord(record)
        return record
    }

    private func mergeLocalRecord(_ record: GameRecord) {
        if let index = games.firstIndex(where: { $0.id == record.id }) {
            games[index] = record
        } else {
            games.append(record)
        }
        if selectedGameID == nil {
            selectedGameID = record.id
        }
    }

    private func removeLocalRecord(gameID: UUID) {
        games.removeAll { $0.id == gameID }
        libraryVerificationStates.removeValue(forKey: gameID)
        artworkOperationStates.removeValue(forKey: gameID)
        if pendingPokemonAnilUpdateGameID == gameID {
            pendingPokemonAnilUpdateGameID = nil
        }
        guard selectedGameID == gameID else { return }
        selectedGameID = games.first?.id
        selectedCertificationReport = nil
        certificationImportMessage = nil
        diagnostics = []
        diagnosticsSummary = RuntimeDiagnosticsSummary()
    }


    private func appendLaunchDiagnostic(_ message: String, for gameID: UUID) async {
        try? await coordinator.appendDiagnostic(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: message,
                source: "launch_orchestration"
            ),
            for: gameID
        )
    }

    /// The game no longer runs: whatever its session could not copy or upload is done now,
    /// or the next time FGplay opens.
    func saveSessionEnded(gameID: UUID) {
        guard !isTerminating else { return }
        saveUpkeep.gameEnded(gameID, isCopied: false, catchesUp: !isStoppingForManualCloudOperation)
    }

    private func saveUpkeepGame(for record: GameRecord) -> SaveUpkeep.Game {
        let coordinator = coordinator
        return SaveUpkeep.Game(
            gameID: record.id,
            recipe: record.engine == .gameMaker8 ? .gameMaker8 : GameRuntimeRecipe(genericXP: .ruby18),
            uploadSource: { try await coordinator.saveUploadSource(for: record) },
            bringTogether: { try await coordinator.bringSavesTogether(for: record) },
            copyIfNeeded: { _ = try await coordinator.copySavesIfNeeded(for: record, displayName: nil) }
        )
    }

    /// What a GameMaker game played in the launcher needs for its saves.
    func gameMakerSaves(for request: LaunchRequest, title: String) -> GM8MacSaves {
        let coordinator = coordinator
        let record = games.first { $0.id == request.gameID }
        return GM8MacSaves(
            automatic: AutomaticSaveBackup(savesDirectory: request.saveLocation.url) {
                guard let record else { return false }
                return try await coordinator.copySavesIfNeeded(
                    for: record, displayName: "Automática durante la partida"
                )
            },
            createCopy: { [weak self] in try await self?.createManualSaveCopy(for: request, title: title) },
            didEnd: { [weak self] in self?.saveSessionEnded(gameID: request.gameID) }
        )
    }

    /// "Copia" in the pause menu: a copy of the saves as they are now.
    func createManualSaveCopy(for request: LaunchRequest, title: String) async throws {
        guard let record = games.first(where: { $0.id == request.gameID }) else {
            throw SaveBackupStoreError.sourceMissing
        }
        _ = try await SaveBackupStore(appPaths: AppPaths()).createBackup(
            gameID: request.gameID,
            gameFingerprint: StableGameFingerprint.compute(record: record, rootURL: request.resolvedRootURL),
            gameTitle: title,
            engine: record.engine,
            saveRoot: request.saveLocation.url,
            kind: .manual,
            displayName: "Manual · \(Date().formatted(date: .abbreviated, time: .shortened))"
        )
    }

    private func observeLaunchStep(_ step: LaunchStep) {
        launchStepObserver(step)
    }

    private func trackActiveRGSSSession(_ session: RGSSLaunchSession) {
        activeRGSSStateCancellable?.cancel()
        activeRGSSSession = session
        activeRGSSStateCancellable = session.$state.sink { [weak self, weak session] state in
            guard let self, let session else { return }
            switch state {
            case .exited:
                Task {
                    await Task.yield()
                    guard self.activeRGSSSession === session else { return }
                    self.saveSessionEnded(gameID: session.request.gameID)
                    self.disconnectActiveRGSSSession()
                    await self.refreshDiagnosticsSummary()
                    self.relaunchIfRetryingWithOtherRuby(session)
                }
            case .failed:
                Task {
                    await Task.yield()
                    guard self.activeRGSSSession === session else { return }
                    self.saveSessionEnded(gameID: session.request.gameID)
                    self.disconnectActiveRGSSSession()
                    await self.refreshDiagnosticsSummary()
                    self.relaunchIfRetryingWithOtherRuby(session)
                }
            case .idle, .launching, .running, .stalled, .stopping:
                break
            }
        }
    }


    /// The game stopped on a Ruby syntax error before its first frame and
    /// FGplay saved the other Ruby for it: open it again, once.
    private func relaunchIfRetryingWithOtherRuby(_ session: RGSSLaunchSession) {
        guard session.rubyRetryMessage != nil,
              let record = games.first(where: { $0.id == session.request.gameID })
        else { return }
        launch(record)
    }

    private func disconnectActiveRGSSSession() {
        if let session = activeRGSSSession {
            finishPlaySession(runtimeID: session.id.uuidString)
        }
        activeRGSSStateCancellable?.cancel()
        activeRGSSStateCancellable = nil
        activeRGSSSession = nil
    }


    private var activeLaunchGameID: UUID? {
        switch activeLaunch {
        case .html(let request), .gameMaker8(let request):
            request.gameID
        case .rgss(let session):
            session.request.gameID
        case nil:
            activeRGSSSession?.request.gameID
        }
    }

    private func isDiagnosticsRefreshSuspended(for gameID: UUID) -> Bool {
        hasActiveRGSSSession(for: gameID) || hasActiveNativeXPSession(for: gameID)
    }
}

// MARK: - Library parity with iPhone and iPad (names, favourites, play time)

extension LibraryViewModel {
    /// The name the library shows: the player's custom name, or the game's own.
    func displayTitle(for game: GameRecord) -> String {
        customDisplayNames[game.id] ?? game.title
    }

    func hasCustomDisplayName(_ gameID: UUID) -> Bool {
        customDisplayNames[gameID] != nil
    }

    /// Shows the game under a name the player chose; nil, blank or the game's
    /// own title restore the original. The game's files are never modified.
    func renameGame(_ gameID: UUID, to name: String?) {
        guard let game = games.first(where: { $0.id == gameID }) else { return }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        GameDisplayNameStore.setCustomName(
            trimmed == game.title ? nil : trimmed,
            for: gameID,
            defaults: displayNameDefaults
        )
        refreshDisplayNames()
    }

    func isFavorite(_ gameID: UUID) -> Bool {
        playStats.isFavorite(gameID)
    }

    func toggleFavorite(_ gameID: UUID) {
        guard games.contains(where: { $0.id == gameID }) else { return }
        playStats.toggleFavorite(gameID: gameID)
    }

    func totalPlaySeconds(for gameID: UUID) -> TimeInterval {
        playStats.stats(for: gameID).totalPlaySeconds
    }

    /// The game the "Continuar" card offers.
    var continueGame: GameRecord? {
        MacContinueSelection.mostRecent(in: games)
    }

    func refreshDisplayNames() {
        var names: [UUID: String] = [:]
        for game in games {
            if let custom = GameDisplayNameStore.customName(for: game.id, defaults: displayNameDefaults) {
                names[game.id] = custom
            }
        }
        if names != customDisplayNames {
            customDisplayNames = names
        }
    }

    func forgetLibraryMetadata(for gameID: UUID) {
        playStats.forget(gameID: gameID)
        GameDisplayNameStore.setCustomName(nil, for: gameID, defaults: displayNameDefaults)
        customDisplayNames.removeValue(forKey: gameID)
        GM8MacWindowPlace.forget(gameID, in: displayNameDefaults)
    }

    // MARK: Play sessions

    static func htmlPlayRuntimeID(_ request: LaunchRequest) -> String {
        "html-\(request.gameID.uuidString)"
    }

    static func gameMakerPlayRuntimeID(_ request: LaunchRequest) -> String {
        "gm8-\(request.gameID.uuidString)"
    }

    func beginPlaySession(gameID: UUID, runtimeID: String) {
        finishPlaySession(runtimeID: nil)
        activePlaySession = PlaySessionTiming(
            gameID: gameID,
            runtimeID: runtimeID,
            startedAt: playClock()
        )
    }

    /// Records the running session in the play-time store. `runtimeID` limits
    /// it to that runtime, so a late callback from an older one is ignored.
    func finishPlaySession(runtimeID: String?) {
        guard let session = activePlaySession,
              runtimeID == nil || runtimeID == session.runtimeID else { return }
        activePlaySession = nil
        playStats.recordSession(
            gameID: session.gameID,
            seconds: playClock().timeIntervalSince(session.startedAt)
        )
    }

    var isPlaySessionRunning: Bool {
        activePlaySession != nil
    }

    /// The launcher runs MV/MZ and GameMaker 8 games itself: their session
    /// ends when their sheet goes away.
    func finishSheetPlaySessionIfEnded(previous: LaunchDestination?) {
        guard let previous, activeLaunch?.id != previous.id else { return }
        switch previous {
        case .html(let request):
            finishPlaySession(runtimeID: Self.htmlPlayRuntimeID(request))
            saveSessionEnded(gameID: request.gameID)
        case .gameMaker8(let request):
            finishPlaySession(runtimeID: Self.gameMakerPlayRuntimeID(request))
        default:
            break
        }
    }
}

/// Imports a game distributed as a .zip, .rar or .7z: it is unpacked into a private
/// temporary folder, the game inside it (at the top or one or more folders
/// deep) is imported as a normal copy, and the temporary folder is deleted.
enum MacGameArchiveImport {
    struct Extraction: Sendable, Equatable {
        /// Temporary folder owned by the import; deleted when it finishes.
        let containerURL: URL
        /// The game's own folder inside the archive.
        let gameRootURL: URL
    }

    static let temporaryFolderPrefix = "FGplay-Archive-"

    static func isArchive(_ url: URL) -> Bool {
        GameArchiveFormat.isArchiveName(url)
    }

    /// Unpacks `archiveURL` below `temporaryRoot` and finds the game in it.
    /// On failure or cancellation nothing is left behind.
    static func extract(
        _ archiveURL: URL,
        into temporaryRoot: URL,
        progress: @escaping @Sendable (GameArchiveExtractor.Progress) -> Void = { _ in }
    ) async throws -> Extraction {
        let containerURL = temporaryRoot.appendingPathComponent(
            "\(temporaryFolderPrefix)\(UUID().uuidString)",
            isDirectory: true
        )
        // The game's title comes from its folder, so a game stored at the top
        // of the archive takes the archive's name instead of a random one.
        let extractedURL = containerURL.appendingPathComponent(
            folderName(for: archiveURL),
            isDirectory: true
        )
        let throttle = ProgressThrottle(report: progress)
        let work = Task.detached(priority: .userInitiated) { () throws -> URL in
            let didAccess = archiveURL.startAccessingSecurityScopedResource()
            defer { if didAccess { archiveURL.stopAccessingSecurityScopedResource() } }
            do {
                // The index already tells when there is no game to play here;
                // unpacking gigabytes to find out would only make them wait.
                if let reason = try GameArchiveSummary.read(archiveURL).problem {
                    throw GameArchiveError.nothingToPlay(reason)
                }
                try GameArchiveExtractor.extract(archiveURL, to: extractedURL) { value in
                    throttle.offer(value)
                }
                try Task.checkCancellation()
                return try EngineDetector.detectGame(in: extractedURL).rootURL
            } catch {
                try? FileManager.default.removeItem(at: containerURL)
                throw error
            }
        }
        let gameRootURL = try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
        return Extraction(containerURL: containerURL, gameRootURL: gameRootURL)
    }

    /// Deletes the temporary folder off the main thread.
    static func discard(_ extraction: Extraction) async {
        let containerURL = extraction.containerURL
        await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: containerURL)
        }.value
    }

    static func folderName(for archiveURL: URL) -> String {
        let invalid = CharacterSet(charactersIn: "/:\0")
            .union(.newlines)
            .union(.controlCharacters)
        let name = archiveURL.deletingPathExtension().lastPathComponent
            .components(separatedBy: invalid)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != ".." else { return "Juego importado" }
        return name
    }

    /// Forwards about one update per percent instead of one per data chunk.
    private final class ProgressThrottle: @unchecked Sendable {
        private let lock = NSLock()
        private var lastReported: Int64 = -1
        private let report: @Sendable (GameArchiveExtractor.Progress) -> Void

        init(report: @escaping @Sendable (GameArchiveExtractor.Progress) -> Void) {
            self.report = report
        }

        func offer(_ value: GameArchiveExtractor.Progress) {
            let stride = max(1, value.totalBytes / 100)
            lock.lock()
            let shouldReport = value.completedBytes >= value.totalBytes
                || lastReported < 0
                || value.completedBytes - lastReported >= stride
            if shouldReport { lastReported = value.completedBytes }
            lock.unlock()
            if shouldReport { report(value) }
        }
    }
}
