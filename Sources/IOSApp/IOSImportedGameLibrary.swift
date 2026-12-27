import Combine
import Foundation
import IOSRuntimeKit
import PlayerCore

struct IOSGameImportProgress: Hashable, Sendable {
    enum Phase: String, Hashable, Sendable {
        case preparing
        case copying
        case extracting
        case validating
        case publishing
    }

    var phase: Phase
    var completedBytes: Int64
    var totalBytes: Int64

    init(phase: Phase, completedBytes: Int64 = 0, totalBytes: Int64 = 0) {
        self.phase = phase
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
    }
}

struct IOSImportedGame: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    /// The game's own title, whatever name the player gave it: its saves go by this one.
    let ownTitle: String
    /// Published folder owned by the library. Keep this boundary for manifests,
    /// atomic replacement and recovery even when the project is nested.
    let rootURL: URL
    let gameRelativePath: String?
    let profile: GameRuntimeRecipe
    let engine: EngineKind
    let version: String?
    let artwork: GameArtworkRecord?
    let artworkURL: URL?
    let lastPlayedAt: Date?
    let isAutomationFixture: Bool
    let preparationRecord: GamePreparationRecord?

    init(
        id: UUID = UUID(),
        title: String,
        ownTitle: String? = nil,
        rootURL: URL,
        gameRelativePath: String? = nil,
        profile: GameRuntimeRecipe,
        engine: EngineKind,
        version: String?,
        artwork: GameArtworkRecord? = nil,
        artworkURL: URL? = nil,
        lastPlayedAt: Date? = nil,
        isAutomationFixture: Bool = false,
        preparationRecord: GamePreparationRecord? = nil
    ) {
        self.id = id
        self.title = title
        self.ownTitle = ownTitle ?? title
        self.rootURL = rootURL
        self.gameRelativePath = gameRelativePath
        self.profile = profile
        self.engine = engine
        self.version = version
        self.artwork = artwork
        self.artworkURL = artworkURL
        self.lastPlayedAt = lastPlayedAt
        self.isAutomationFixture = isAutomationFixture
        self.preparationRecord = preparationRecord
    }

    var storageKey: String {
        id.uuidString.lowercased()
    }

    var gameDirectoryURL: URL {
        gameRelativePath.map { rootURL.appendingPathComponent($0, isDirectory: true) } ?? rootURL
    }

    func saves(documentsURL: URL? = nil, applicationSupportURL: URL? = nil) -> IOSGameSaves {
        IOSGameSaves(
            gameID: id,
            owner: SaveOwner(
                title: ownTitle, engine: engine, recipe: profile, content: preparationRecord?.contentIdentity
            ),
            profile: profile,
            gameDirectoryURL: gameDirectoryURL,
            importedAt: preparationRecord?.createdAt,
            documentsURL: documentsURL,
            applicationSupportURL: applicationSupportURL
        )
    }
}

enum IOSGameArtworkOperationState: Equatable, Sendable {
    case analyzing
    case applyingManual
    case restoringAutomatic
    case failed(String)

    var isWorking: Bool {
        switch self {
        case .analyzing, .applyingManual, .restoringAutomatic: true
        case .failed: false
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .analyzing: "Analizando carátula"
        case .applyingManual: "Preparando carátula manual"
        case .restoringAutomatic: "Restaurando carátula automática"
        case .failed(let message): "Error de carátula: \(message)"
        }
    }
}

/// Serializes compare-before-write manifest operations without putting file
/// I/O on the main actor. Artwork generation has its own actor and never runs
/// inside this gate.
private actor IOSLibraryManifestMutationGate {
    private var artworkGenerations: [UUID: UUID] = [:]

    func perform<T: Sendable>(
        _ operation: @Sendable () throws -> T
    ) rethrows -> T {
        try operation()
    }

    func beginArtworkOperation(_ generation: UUID, gameID: UUID) {
        artworkGenerations[gameID] = generation
    }

    func performArtworkCommit(
        gameID: UUID,
        generation: UUID,
        _ operation: @Sendable () throws -> Void
    ) throws -> Bool {
        guard artworkGenerations[gameID] == generation else { return false }
        try operation()
        return true
    }

    /// Publishes every still-current automatic result with one manifest
    /// compare-and-swap. User operations that started while artwork was being
    /// prepared win per game and are omitted from the batch.
    func performArtworkBatchCommit(
        generations: [UUID: UUID],
        _ operation: @Sendable (Set<UUID>) throws -> Void
    ) throws -> Set<UUID> {
        let currentGameIDs = Set(generations.compactMap { gameID, generation in
            artworkGenerations[gameID] == generation ? gameID : nil
        })
        guard !currentGameIDs.isEmpty else { return [] }
        try operation(currentGameIDs)
        return currentGameIDs
    }
}

struct IOSImportedGameIssue: Identifiable, Equatable, Error, Sendable {
    let id: String
    let folderName: String
    let message: String

    init(url: URL, message: String) {
        self.id = url.standardizedFileURL.path
        self.folderName = url.lastPathComponent
        self.message = message
    }
}

enum IOSImportedGameLibraryError: LocalizedError, Equatable, Sendable {
    case importAlreadyInProgress
    case sourceOverlapsLibrary(URL)
    case sourcePermissionDenied(String)
    case unsupportedGame(String)
    case duplicateGame(String)
    case ambiguousPokemonAnilUpdate
    case pokemonAnilUpdateVersionUnknown
    case pokemonAnilUpdateNotNewer(current: String, requested: String)
    case pokemonAnilUpdatePublicationFailed
    case pokemonAnilUpdateRollbackFailed(URL)
    case gameToUpdateMissing
    case updateBelongsToAnotherGame(installed: String)
    case updateLooksLikePatch(installed: String)
    case gameUpdateFailed(String)
    case gameUpdateRollbackFailed(URL)
    case importPublicationFailed(recoveryURL: URL, reason: String)
    case importPublicationRecoveryFailed(URL)
    case importRefreshFailed(URL)
    case libraryManifestInvalid(String)

    var errorDescription: String? {
        message(showingTechnicalDetails: FGplayDeveloperMode.isEnabled())
    }

    /// Internal folder paths and file names only help bug reports, so they
    /// are appended in developer mode; players get the plain sentence.
    func message(showingTechnicalDetails: Bool) -> String {
        func detail(_ text: String) -> String {
            showingTechnicalDetails ? " (\(text))" : ""
        }
        switch self {
        case .importAlreadyInProgress:
            return "Ya hay una importación en curso."
        case .sourceOverlapsLibrary:
            return "No se puede importar una carpeta que ya pertenece a la biblioteca."
        case .sourcePermissionDenied(let folderName):
            return "iOS no ha podido leer todos los archivos de \(folderName). Vuelve a seleccionar su carpeta raíz desde Archivos. Si está en iCloud o en una unidad externa, espera a que termine de descargarse y prueba de nuevo."
        case .unsupportedGame(let message):
            return message
        case .duplicateGame(let existingTitle):
            return "Ya tienes esta misma versión de «\(existingTitle)». No hace falta volver a añadirla."
        case .ambiguousPokemonAnilUpdate:
            return "Hay varias copias de Pokémon Añil. Selecciona primero en la biblioteca la copia que quieres actualizar y vuelve a importar la carpeta nueva."
        case .pokemonAnilUpdateVersionUnknown:
            return "No se ha podido verificar la versión de Pokémon Añil en ambas carpetas; no se ha reemplazado nada."
        case let .pokemonAnilUpdateNotNewer(current, requested):
            return "La carpeta seleccionada contiene Pokémon Añil \(requested), que no es posterior a la versión instalada (\(current)); no se ha reemplazado nada."
        case .pokemonAnilUpdatePublicationFailed:
            return "No se ha podido publicar la actualización de Pokémon Añil. La versión anterior se ha restaurado."
        case .pokemonAnilUpdateRollbackFailed(let recoveryURL):
            return "No se ha podido restaurar automáticamente Pokémon Añil. La versión anterior sigue guardada a salvo dentro de FGplay.\(detail(recoveryURL.path))"
        case .gameToUpdateMissing:
            return "El juego que querías actualizar ya no está en la biblioteca. Añade el archivo como juego nuevo."
        case .updateBelongsToAnotherGame(let installed):
            return "El archivo no parece una versión de «\(installed)»: está hecho con otro motor. No se ha cambiado nada; puedes añadirlo como juego nuevo."
        case .updateLooksLikePatch(let installed):
            return "El archivo ocupa mucho menos que «\(installed)» y parece un parche, no el juego completo. No se ha cambiado nada. Descarga la versión completa, o añádelo como juego nuevo si lo es."
        case .gameUpdateFailed(let installed):
            return "No se ha podido actualizar «\(installed)». Sigues teniendo la versión anterior, con tus partidas."
        case .gameUpdateRollbackFailed(let recoveryURL):
            return "No se ha podido terminar la actualización ni recuperar la versión anterior. Sus archivos siguen guardados dentro de FGplay.\(detail(recoveryURL.path))"
        case let .importPublicationFailed(recoveryURL, reason):
            return "No se ha podido terminar la importación: \(reason) FGplay ha guardado aparte los archivos copiados para que no se pierdan.\(detail(recoveryURL.path))"
        case .importPublicationRecoveryFailed(let url):
            return "No se ha podido terminar la importación porque la carpeta «\(url.lastPathComponent)» ha cambiado o no se ha podido apartar. No se ha borrado ni sustituido nada: revísala en Archivos › FGplay › ImportedGames.\(detail(url.path))"
        case .importRefreshFailed(let url):
            return "El juego se ha importado, pero la biblioteca no se ha podido actualizar. Vuelve a cargarla; el juego está guardado en la carpeta «\(url.lastPathComponent)».\(detail(url.path))"
        case .libraryManifestInvalid(let reason):
            return "No se puede actualizar la biblioteca porque su índice de juegos no es válido. No se ha cambiado nada.\(detail(".rpgmr-library.json: " + reason))"
        }
    }
}

/// Owns the visibility boundary for auxiliary library work. Only the catalog
/// is allowed to discover and generate automatic artwork; detail, launch,
/// gameplay and background phases keep that work fully suspended.
enum IOSLibraryActivityPhase: Equatable, Sendable {
    case libraryVisible
    case detailVisible
    case launching
    case gameplay
    case background

    var permitsAutomaticArtworkWork: Bool {
        self == .libraryVisible
    }
}

/// iOS-owned game library. Imported content is always copied into the app's
/// Documents/ImportedGames directory; security-scoped access is held only for
/// the duration of that copy.
@MainActor
final class IOSImportedGameLibrary: ObservableObject {
    // Test hooks. A delivery has none of them: with an empty name, no variable matches.
#if DEBUG
    nonisolated static let importedGamesRootEnvironmentKey = "RPGMR_IOS_IMPORTED_GAMES_ROOT"
    nonisolated static let artworkStorageRootEnvironmentKey = "RPGMR_IOS_ARTWORK_STORAGE_ROOT"
    nonisolated static let fixtureGamePathEnvironmentKey = "RPGMR_IOS_FIXTURE_GAME_PATH"
    nonisolated static let fixtureProfileEnvironmentKey = "RPGMR_IOS_FIXTURE_PROFILE"
    nonisolated static let fixtureAutoLaunchEnvironmentKey =
        "RPGMR_IOS_AUTOMATION_FIXTURE_AUTOLAUNCH"
    nonisolated static let fixtureLibraryCountEnvironmentKey = "RPGMR_IOS_AUTOMATION_LIBRARY_COUNT"
#else
    nonisolated static let importedGamesRootEnvironmentKey = ""
    nonisolated static let artworkStorageRootEnvironmentKey = ""
    nonisolated static let fixtureGamePathEnvironmentKey = ""
    nonisolated static let fixtureProfileEnvironmentKey = ""
    nonisolated static let fixtureAutoLaunchEnvironmentKey = ""
    nonisolated static let fixtureLibraryCountEnvironmentKey = ""
#endif
    nonisolated static let gameImportWorkerPriority = TaskPriority.utility

    @Published private(set) var games: [IOSImportedGame]
    @Published private(set) var scanIssues: [IOSImportedGameIssue]
    @Published private(set) var isRefreshing = false
    @Published private(set) var isImporting = false
    @Published private(set) var importProgress: IOSGameImportProgress?
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var artworkOperationStates: [UUID: IOSGameArtworkOperationState] = [:]

    let importedGamesRootURL: URL
    let artworkStorageRootURL: URL

    private let environment: [String: String]
    private let refreshCommitDelay: Duration
    private let artworkPrecommitDelay: Duration
    private let artworkLimits: GameArtworkLimits
    private let artworkStore: GameArtworkStore
    private let gameStorageDocumentsURL: URL?
    private let gameStorageApplicationSupportURL: URL?
    private let manifestMutationGate = IOSLibraryManifestMutationGate()
    private var importWorker: Task<ImportPublication, Error>?
    private var importGeneration: UUID?
    // Internal fault-injection seam; production leaves it nil. Runs inside
    // the synchronous mutation gate immediately before the new-row commit.
    var importPrecommitTestHook: (@Sendable (URL, UUID) throws -> Void)?
    private var refreshTask: Task<Void, Never>?
    private var refreshRequested = false
    // Games dropped into ImportedGames with the Files app (see the
    // "Games dropped in with the Files app" extension below).
    private var droppedGamesWatcher: DispatchSourceFileSystemObject?
    private var droppedGamesDebounce: Task<Void, Never>?
    private var droppedGamesSnapshot: Set<String> = []
    private var isAdoptingDroppedGames = false
    private var refreshDeferred = false
    private var deferredRefreshTask: Task<Void, Never>?
    private var automaticArtworkRefreshTask: Task<Void, Never>?
    private var automaticArtworkRefreshGeneration: UUID?
    private var automaticArtworkRefreshRequested = false
    private var automaticArtworkRefreshDeferred = false
    private var automaticArtworkResumeTask: Task<Void, Never>?
    private(set) var activityPhase: IOSLibraryActivityPhase = .libraryVisible
    /// Finishes the copies and iCloud uploads that a session left pending.
    private(set) lazy var saveUpkeep = SaveUpkeep(
        extraTime: { IOSBackgroundTask(name: $0).end }
    ) { [weak self] in
        guard let self else { return [] }
        return games.filter { !$0.isAutomationFixture }.map { self.saves(of: $0).upkeep }
    }
    private var artworkOperationGenerations: [UUID: UUID] = [:]

    var shouldAutoLaunchRuntimeFixture: Bool {
        guard
            Self.nonEmptyEnvironmentValue(
                environment[Self.fixtureGamePathEnvironmentKey]
            ) != nil
        else {
            return false
        }
#if DEBUG
        // UI tests need to reproduce the human Library → Play transition
        // before SDL_main takes ownership of the process main thread. The
        // default remains auto-launch so production and existing physical
        // fixture campaigns keep their current behavior.
        return environment[Self.fixtureAutoLaunchEnvironmentKey] != "0"
#else
        return true
#endif
    }

    private struct PreparedAutomaticArtworkBatchItem: Sendable {
        let game: IOSImportedGame
        let generation: UUID
        let change: GameArtworkPreparedChange
    }

    private struct PreparedGameImport: Sendable {
        let stagingContainerURL: URL
        let stagedGameURL: URL
        let baseName: String
        let gameRelativePath: String?
        let detected: DetectedGame
        let profile: GameRuntimeRecipe
        let identity: GameContentIdentity
    }

    private struct ImportPublication: Sendable {
        let game: IOSImportedGame
        let preservedGameID: UUID?
        let backupURL: URL?
        let directoryWitness: ImportDirectoryWitness?
    }

    private struct ImportDirectoryWitness: Equatable, Sendable {
        let device: UInt64
        let inode: UInt64
    }

    convenience init(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        let rootURL: URL
        if let override = Self.nonEmptyEnvironmentValue(
            environment[Self.importedGamesRootEnvironmentKey]
        ) {
            rootURL = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            let documentsURL = FileManager.default.urls(
                for: .documentDirectory,
                in: .userDomainMask
            ).first ?? FileManager.default.temporaryDirectory
            rootURL = documentsURL.appendingPathComponent(
                "ImportedGames",
                isDirectory: true
            )
        }
        let artworkRootURL: URL?
        if let override = Self.nonEmptyEnvironmentValue(
            environment[Self.artworkStorageRootEnvironmentKey]
        ) {
            artworkRootURL = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            artworkRootURL = Self.defaultArtworkStorageRootURL()
        }
        self.init(
            importedGamesRootURL: rootURL,
            artworkStorageRootURL: artworkRootURL,
            environment: environment
        )
    }

    init(
        importedGamesRootURL: URL,
        artworkStorageRootURL: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        refreshCommitDelay: Duration = .zero,
        artworkPrecommitDelay: Duration = .zero,
        artworkLimits: GameArtworkLimits = .default,
        gameStorageDocumentsURL: URL? = nil,
        gameStorageApplicationSupportURL: URL? = nil
    ) {
        let standardizedImportedGamesRootURL = importedGamesRootURL.standardizedFileURL
        self.importedGamesRootURL = standardizedImportedGamesRootURL
        // Explicit roots are overwhelmingly test/preview roots. Keep their
        // default artwork sibling isolated from both ImportedGames and the
        // user's real Application Support. Production enters through the
        // convenience initializer and supplies the canonical app-support URL.
        let defaultArtworkRoot = standardizedImportedGamesRootURL
            .deletingLastPathComponent()
            .appendingPathComponent("RPGMakerRunner-Artwork", isDirectory: true)
        self.artworkStorageRootURL = (artworkStorageRootURL ?? defaultArtworkRoot)
            .standardizedFileURL
        artworkStore = GameArtworkStore(
            storageRootURL: self.artworkStorageRootURL,
            limits: artworkLimits
        )
        self.artworkLimits = artworkLimits
        self.environment = environment
        self.refreshCommitDelay = refreshCommitDelay
        self.artworkPrecommitDelay = artworkPrecommitDelay
        self.gameStorageDocumentsURL = gameStorageDocumentsURL?.standardizedFileURL
        self.gameStorageApplicationSupportURL = gameStorageApplicationSupportURL?.standardizedFileURL

        // Launch must never synchronously inspect a full imported game. The
        // small manifest provides the first library paint; `refresh()` then
        // verifies every entry on a utility task.
        let manifestState = Self.loadManifest(at: self.importedGamesRootURL)
        games = Self.cachedGames(
            from: manifestState,
            at: self.importedGamesRootURL,
            artworkStorageRootURL: self.artworkStorageRootURL,
            maximumArtworkFileBytes: artworkLimits.maximumFileBytes
        )
        if let countText = Self.nonEmptyEnvironmentValue(
            environment[Self.fixtureLibraryCountEnvironmentKey]
        ), let requestedCount = Int(countText) {
            games = Self.automationCatalogFixtures(
                count: max(0, min(requestedCount, 60)),
                rootURL: self.importedGamesRootURL
            )
        }
        scanIssues = []
        lastErrorMessage = manifestState.error?.localizedDescription
    }

    func refresh() async {
        guard activityPhase.permitsAutomaticArtworkWork else {
            refreshDeferred = true
            return
        }
        refreshRequested = true
        if let refreshTask {
            await refreshTask.value
            if refreshRequested, self.refreshTask == nil,
               activityPhase.permitsAutomaticArtworkWork {
                await refresh()
            }
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runRefreshLoop()
        }
        refreshTask = task
        await task.value
    }

    private func runRefreshLoop() async {
        isRefreshing = true
        defer {
            isRefreshing = false
            refreshTask = nil
            if activityPhase.permitsAutomaticArtworkWork,
               refreshDeferred || refreshRequested {
                scheduleDeferredLibraryRefresh()
            }
        }

        repeat {
            guard !Task.isCancelled, activityPhase.permitsAutomaticArtworkWork else {
                refreshDeferred = true
                return
            }
            refreshRequested = false
            _ = await performRefreshPass()
        } while !Task.isCancelled && refreshRequested
    }

    @discardableResult
    private func performRefreshPass(publishesWhenHidden: Bool = false) async -> Bool {
        let rootURL = importedGamesRootURL
        let artworkRootURL = artworkStorageRootURL
        let maximumArtworkFileBytes = artworkLimits.maximumFileBytes
        let environment = environment
        let refreshCommitDelay = refreshCommitDelay
        let manifestMutationGate = manifestMutationGate
        let gameStorageDocumentsURL = gameStorageDocumentsURL
        do {
            if refreshCommitDelay > .zero {
                try await Task.sleep(for: refreshCommitDelay)
            }
            let result = try await manifestMutationGate.perform {
                try Task.checkCancellation()
                IOSPerformanceTrace.mark("ArtworkScan", message: "library")
                IOSPerformanceTrace.beginWork("library-scan")
                defer { IOSPerformanceTrace.endWork("library-scan") }
                let result = try Self.scanLibrary(
                    at: rootURL,
                    artworkStorageRootURL: artworkRootURL,
                    maximumArtworkFileBytes: maximumArtworkFileBytes,
                    gameStorageDocumentsURL: gameStorageDocumentsURL,
                    environment: environment
                )
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(
                    atPath: rootURL.path,
                    isDirectory: &isDirectory
                ), isDirectory.boolValue {
                    try Task.checkCancellation()
                    IOSPerformanceTrace.mark("ManifestCommit", message: "library")
                    IOSPerformanceTrace.beginWork("manifest-commit")
                    defer { IOSPerformanceTrace.endWork("manifest-commit") }
                    try Self.writeManifest(
                        result.manifest,
                        at: rootURL,
                        replacing: result.sourceManifestData
                    )
                    Self.pruneResolvedUpdateBackups(
                        at: rootURL,
                        verifiedGames: result.games
                    )
                    for game in result.games where !game.isAutomationFixture {
                        IOSGameStorageCoordinator.recordOwnerIfPlayed(
                            game.saves().owner, gameID: game.id, documentsURL: gameStorageDocumentsURL
                        )
                    }
                }
                return result
            }
            guard !Task.isCancelled,
                  publishesWhenHidden || activityPhase.permitsAutomaticArtworkWork else {
                refreshDeferred = true
                return false
            }
            games = result.games
            scanIssues = result.issues
            lastErrorMessage = nil
            if activityPhase.permitsAutomaticArtworkWork {
                scheduleAutomaticArtworkRefresh()
            } else {
                automaticArtworkRefreshDeferred = true
            }
            return true
        } catch is CancellationError {
            refreshDeferred = true
            return false
        } catch {
            lastErrorMessage = error.localizedDescription
            return false
        }
    }

    /// An import is an explicit user mutation rather than an automatic
    /// library refresh. It must publish its already-durable result even while
    /// the dedicated Import section is visible; automatic artwork remains
    /// deferred until the catalog returns.
    @discardableResult
    private func refreshAfterExplicitMutation() async -> Bool {
        let previousRefresh = refreshTask
        previousRefresh?.cancel()
        await previousRefresh?.value
        isRefreshing = true
        defer { isRefreshing = false }
        return await performRefreshPass(publishesWhenHidden: true)
    }

    func clearLastError() {
        lastErrorMessage = nil
    }

    /// Moves the library across a strict activity boundary. Cancelling the
    /// automatic worker is safe because prepared artwork transactions already
    /// roll back on cancellation. A single delayed pass reconciles any dirty
    /// request once the catalog becomes visible again.
    func setActivityPhase(_ phase: IOSLibraryActivityPhase) {
        guard activityPhase != phase else { return }
        activityPhase = phase

        automaticArtworkResumeTask?.cancel()
        automaticArtworkResumeTask = nil
        deferredRefreshTask?.cancel()
        deferredRefreshTask = nil

        guard phase.permitsAutomaticArtworkWork else {
            refreshDeferred = refreshDeferred || refreshRequested || refreshTask != nil
            refreshRequested = false
            refreshTask?.cancel()
            automaticArtworkRefreshDeferred = automaticArtworkRefreshDeferred ||
                automaticArtworkRefreshRequested || automaticArtworkRefreshTask != nil
            automaticArtworkRefreshRequested = false
            automaticArtworkRefreshTask?.cancel()
            return
        }

        if refreshDeferred {
            scheduleDeferredLibraryRefresh()
        }
        if automaticArtworkRefreshDeferred {
            scheduleDeferredAutomaticArtworkRefresh()
        }
    }

    /// Cancels nonessential work and gives prepared transactions a short,
    /// bounded window to roll back before the native engine is presented.
    func prepareForGameplayTransition() async {
        guard !Task.isCancelled else { return }
        setActivityPhase(.launching)
        for _ in 0..<4 where refreshTask != nil ||
                automaticArtworkRefreshTask != nil ||
                artworkOperationStates.values.contains(where: \.isWorking) {
            do {
                try await Task.sleep(for: .milliseconds(10))
            } catch {
                return
            }
        }
    }

    func artworkOperationState(for gameID: UUID) -> IOSGameArtworkOperationState? {
        artworkOperationStates[gameID]
    }

    func reportArtworkPickerFailure(gameID: UUID, error: Error) async {
        let generation = UUID()
        artworkOperationGenerations[gameID] = generation
        await manifestMutationGate.beginArtworkOperation(generation, gameID: gameID)
        artworkOperationStates[gameID] = .failed(error.localizedDescription)
    }

    /// Rebuilds an automatic cover on demand. A manual selection is never
    /// replaced by this operation; the explicit restore action is the sole
    /// transition from manual back to automatic.
    func rescanArtwork(gameID: UUID, force: Bool = true) async {
        guard let game = games.first(where: { $0.id == gameID }),
              !game.isAutomationFixture else { return }
        if game.artwork?.selection == .manual {
            artworkOperationStates.removeValue(forKey: gameID)
            return
        }
        await runAutomaticArtworkOperation(for: game, force: force, reportsMissingResult: force)
    }

    func setManualArtwork(gameID: UUID, from securityScopedSourceURL: URL) async {
        guard let game = games.first(where: { $0.id == gameID }),
              !game.isAutomationFixture else { return }
        let generation = await beginArtworkOperation(.applyingManual, gameID: gameID)
        var prepared: GameArtworkPreparedChange?
        var libraryWasUpdated = false
        let didAccess = securityScopedSourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                securityScopedSourceURL.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let change = try await artworkStore.prepareManualArtwork(
                gameID: game.id,
                engine: game.engine,
                gameRootURL: game.gameDirectoryURL,
                sourceURL: securityScopedSourceURL,
                previousRecord: game.artwork
            )
            prepared = change
            try Task.checkCancellation()
            guard isCurrentArtworkOperation(generation, gameID: gameID) else {
                try? await artworkStore.rollbackPreparedArtworkChange(change)
                return
            }
            try await waitBeforeArtworkCommitIfNeeded()
            try Task.checkCancellation()
            guard isCurrentArtworkOperation(generation, gameID: gameID) else {
                try? await artworkStore.rollbackPreparedArtworkChange(change)
                return
            }
            guard try await applyArtworkResult(change.result, to: gameID, generation: generation) else {
                try? await artworkStore.rollbackPreparedArtworkChange(change)
                return
            }
            libraryWasUpdated = true
            guard try await artworkStore.commitPreparedArtworkChange(change) else {
                throw IOSImportedGameLibraryError.libraryManifestInvalid(
                    "otra operación sustituyó la carátula antes de confirmar su caché."
                )
            }
            prepared = nil
            finishArtworkOperation(generation, gameID: gameID)
        } catch is CancellationError {
            if let prepared {
                await recoverFailedPreparedArtworkChange(
                    prepared,
                    previousGame: game,
                    generation: generation,
                    libraryWasUpdated: libraryWasUpdated
                )
            }
            finishArtworkOperation(generation, gameID: gameID)
        } catch {
            if let prepared {
                await recoverFailedPreparedArtworkChange(
                    prepared,
                    previousGame: game,
                    generation: generation,
                    libraryWasUpdated: libraryWasUpdated
                )
            }
            failArtworkOperation(error, generation: generation, gameID: gameID)
        }
    }

    func restoreAutomaticArtwork(gameID: UUID) async {
        guard let game = games.first(where: { $0.id == gameID }),
              !game.isAutomationFixture else { return }
        let generation = await beginArtworkOperation(.restoringAutomatic, gameID: gameID)
        var prepared: GameArtworkPreparedChange?
        var libraryWasUpdated = false
        do {
            guard let change = try await artworkStore.prepareAutomaticArtworkRestoration(
                gameID: game.id,
                engine: game.engine,
                gameRootURL: game.gameDirectoryURL,
                previousRecord: game.artwork
            ) else {
                throw IOSImportedGameLibraryError.unsupportedGame(
                    "No se ha encontrado una imagen adecuada dentro de \(game.title)."
                )
            }
            prepared = change
            try Task.checkCancellation()
            guard isCurrentArtworkOperation(generation, gameID: gameID) else {
                try? await artworkStore.rollbackPreparedArtworkChange(change)
                return
            }
            try await waitBeforeArtworkCommitIfNeeded()
            try Task.checkCancellation()
            guard isCurrentArtworkOperation(generation, gameID: gameID) else {
                try? await artworkStore.rollbackPreparedArtworkChange(change)
                return
            }
            guard try await applyArtworkResult(change.result, to: gameID, generation: generation) else {
                try? await artworkStore.rollbackPreparedArtworkChange(change)
                return
            }
            libraryWasUpdated = true
            guard try await artworkStore.commitPreparedArtworkChange(change) else {
                throw IOSImportedGameLibraryError.libraryManifestInvalid(
                    "otra operación sustituyó la restauración antes de confirmar su caché."
                )
            }
            prepared = nil
            finishArtworkOperation(generation, gameID: gameID)
        } catch is CancellationError {
            if let prepared {
                await recoverFailedPreparedArtworkChange(
                    prepared,
                    previousGame: game,
                    generation: generation,
                    libraryWasUpdated: libraryWasUpdated
                )
            }
            finishArtworkOperation(generation, gameID: gameID)
        } catch {
            if let prepared {
                await recoverFailedPreparedArtworkChange(
                    prepared,
                    previousGame: game,
                    generation: generation,
                    libraryWasUpdated: libraryWasUpdated
                )
            }
            failArtworkOperation(error, generation: generation, gameID: gameID)
        }
    }

    private func refreshAutomaticArtworkForCurrentGames() async {
        guard activityPhase.permitsAutomaticArtworkWork else {
            automaticArtworkRefreshDeferred = true
            return
        }
        var candidates: [IOSImportedGame] = []
        var reconciledResults: [UUID: GameArtworkResult] = [:]
        var expectedRecords: [UUID: GameArtworkRecord] = [:]
        // The library manifest is durable and authoritative. Reconcile every
        // recorded cover (manual and automatic) before automatic cache lookup;
        // otherwise a crash-diverged internal manifest can resurrect the
        // losing selection on the next launch.
        for snapshot in games {
            guard !Task.isCancelled else { return }
            guard activityPhase.permitsAutomaticArtworkWork else {
                automaticArtworkRefreshDeferred = true
                return
            }
            guard !snapshot.isAutomationFixture,
                  artworkOperationStates[snapshot.id]?.isWorking != true else { continue }
            var current = games.first(where: { $0.id == snapshot.id }) ?? snapshot
            if let authoritativeRecord = current.artwork {
                do {
                    let reconciled = try await artworkStore.reconcileAuthoritativeArtwork(
                        gameID: current.id,
                        record: authoritativeRecord
                    )
                    guard artworkOperationStates[current.id]?.isWorking != true else { continue }
                    guard let index = games.firstIndex(where: { $0.id == current.id }),
                          games[index].artwork == authoritativeRecord else { continue }
                    let latest = games[index]
                    let reconciledGame = IOSImportedGame(
                        id: latest.id,
                        title: latest.title,
                        ownTitle: latest.ownTitle,
                        rootURL: latest.rootURL,
                        gameRelativePath: latest.gameRelativePath,
                        profile: latest.profile,
                        engine: latest.engine,
                        version: latest.version,
                        artwork: reconciled.record,
                        artworkURL: reconciled.coverURL,
                        lastPlayedAt: latest.lastPlayedAt,
                        isAutomationFixture: latest.isAutomationFixture,
                preparationRecord: latest.preparationRecord
                    )
                    if latest != reconciledGame {
                        reconciledResults[current.id] = reconciled
                        expectedRecords[current.id] = authoritativeRecord
                    }
                    current = reconciledGame
                } catch {
                    // Manual is user-owned even when its bytes are currently
                    // missing/corrupt. Automatic is recoverable: feed it into
                    // the normal prepared transaction below.
                    if authoritativeRecord.selection == .manual { continue }
                    candidates.append(current)
                    continue
                }
                if authoritativeRecord.selection == .manual { continue }
                if (try? await artworkStore.selectedAutomaticArtworkSourcesAreCurrent(
                    record: current.artwork ?? authoritativeRecord,
                    gameRootURL: current.gameDirectoryURL
                )) == true {
                    continue
                }
            }
            candidates.append(current)
        }
        var currentReconciledResults: [UUID: GameArtworkResult] = [:]
        for (gameID, result) in reconciledResults {
            guard let expectedRecord = expectedRecords[gameID],
                  games.first(where: { $0.id == gameID })?.artwork == expectedRecord,
                  artworkOperationStates[gameID]?.isWorking != true else { continue }
            currentReconciledResults[gameID] = result
        }
        guard !Task.isCancelled, activityPhase.permitsAutomaticArtworkWork else {
            automaticArtworkRefreshDeferred = true
            return
        }
        publishArtworkResultsToMemory(currentReconciledResults)
        await runAutomaticArtworkBatch(for: candidates)
    }

    /// Automatic launch-time work is prepared per game but published as one
    /// durable manifest transaction. This removes the visible read/write
    /// staircase that previously stalled the library once for every cover.
    /// Explicit user actions keep the single-game transaction path below.
    private func runAutomaticArtworkBatch(for candidates: [IOSImportedGame]) async {
        var preparedItems: [PreparedAutomaticArtworkBatchItem] = []

        for candidate in candidates {
            guard !Task.isCancelled else { break }
            guard activityPhase.permitsAutomaticArtworkWork else {
                automaticArtworkRefreshDeferred = true
                break
            }
            guard artworkOperationStates[candidate.id]?.isWorking != true else { continue }
            let game = games.first(where: { $0.id == candidate.id }) ?? candidate
            let generation = await beginBackgroundArtworkOperation(gameID: game.id)
            var preparedChange: GameArtworkPreparedChange?
            do {
                IOSPerformanceTrace.mark("ArtworkScan", message: game.title)
                IOSPerformanceTrace.beginWork("artwork-scan")
                defer { IOSPerformanceTrace.endWork("artwork-scan") }
                let change = try await artworkStore.prepareAutomaticArtwork(
                    gameID: game.id,
                    engine: game.engine,
                    gameRootURL: game.gameDirectoryURL,
                    force: false,
                    previousRecord: game.artwork
                )
                try Task.checkCancellation()
                guard let change else {
                    finishBackgroundArtworkOperation(generation, gameID: game.id)
                    continue
                }
                preparedChange = change
                if game.artwork == change.result.record,
                   game.artworkURL == change.result.coverURL,
                   await artworkStore.discardPreparedArtworkChangeIfUnchanged(change) {
                    preparedChange = nil
                    finishBackgroundArtworkOperation(generation, gameID: game.id)
                    continue
                }
                guard isCurrentArtworkOperation(generation, gameID: game.id) else {
                    try? await artworkStore.rollbackPreparedArtworkChange(change)
                    preparedChange = nil
                    continue
                }
                try await waitBeforeArtworkCommitIfNeeded()
                try Task.checkCancellation()
                guard isCurrentArtworkOperation(generation, gameID: game.id) else {
                    try? await artworkStore.rollbackPreparedArtworkChange(change)
                    preparedChange = nil
                    continue
                }
                preparedItems.append(PreparedAutomaticArtworkBatchItem(
                    game: game,
                    generation: generation,
                    change: change
                ))
                preparedChange = nil
            } catch is CancellationError {
                if let preparedChange {
                    try? await artworkStore.rollbackPreparedArtworkChange(preparedChange)
                }
                finishBackgroundArtworkOperation(generation, gameID: game.id)
                break
            } catch {
                if let preparedChange {
                    try? await artworkStore.rollbackPreparedArtworkChange(preparedChange)
                }
                failArtworkOperation(error, generation: generation, gameID: game.id)
            }
        }

        if Task.isCancelled || !activityPhase.permitsAutomaticArtworkWork {
            automaticArtworkRefreshDeferred = true
            for item in preparedItems {
                try? await artworkStore.rollbackPreparedArtworkChange(item.change)
                finishBackgroundArtworkOperation(item.generation, gameID: item.game.id)
            }
            return
        }
        guard !preparedItems.isEmpty else { return }
        let rootURL = importedGamesRootURL
        let recordsByGameID = Dictionary(uniqueKeysWithValues: preparedItems.map {
            ($0.game.id, $0.change.result.record)
        })
        let generationsByGameID = Dictionary(uniqueKeysWithValues: preparedItems.map {
            ($0.game.id, $0.generation)
        })

        let committedGameIDs: Set<UUID>
        do {
            IOSPerformanceTrace.mark("ManifestCommit", message: "artwork-batch")
            IOSPerformanceTrace.beginWork("manifest-commit")
            defer { IOSPerformanceTrace.endWork("manifest-commit") }
            committedGameIDs = try await manifestMutationGate.performArtworkBatchCommit(
                generations: generationsByGameID
            ) { currentGameIDs in
                try Task.checkCancellation()
                let state = Self.loadManifest(at: rootURL)
                guard case .valid(let manifest, let sourceData) = state,
                      currentGameIDs.allSatisfy({ gameID in
                          manifest.entries.contains(where: { $0.id == gameID })
                      }) else {
                    if let error = state.error { throw error }
                    throw IOSImportedGameLibraryError.libraryManifestInvalid(
                        "no contiene todos los juegos cuyas carátulas se acaban de generar."
                    )
                }
                let updated = LibraryManifest(
                    schemaVersion: LibraryManifest.currentSchemaVersion,
                    entries: manifest.entries.map { entry in
                        guard currentGameIDs.contains(entry.id),
                              let record = recordsByGameID[entry.id] else { return entry }
                        return entry.recordingArtwork(record)
                    }
                )
                try Task.checkCancellation()
                try Self.writeManifest(updated, at: rootURL, replacing: sourceData)
            }
        } catch {
            for item in preparedItems {
                try? await artworkStore.rollbackPreparedArtworkChange(item.change)
                failArtworkOperation(
                    error,
                    generation: item.generation,
                    gameID: item.game.id
                )
            }
            return
        }

        if !Task.isCancelled, activityPhase.permitsAutomaticArtworkWork {
            publishArtworkResultsToMemory(
                Dictionary(uniqueKeysWithValues: preparedItems.compactMap { item in
                    committedGameIDs.contains(item.game.id)
                        ? (item.game.id, item.change.result)
                        : nil
                })
            )
        } else {
            // The manifest commit is already authoritative. Avoid rebuilding
            // the hidden SwiftUI grid; one coalesced pass will reconcile the
            // in-memory array when the catalog becomes visible again.
            automaticArtworkRefreshDeferred = true
        }

        for item in preparedItems {
            guard committedGameIDs.contains(item.game.id) else {
                try? await artworkStore.rollbackPreparedArtworkChange(item.change)
                finishBackgroundArtworkOperation(item.generation, gameID: item.game.id)
                continue
            }
            do {
                if try await artworkStore.commitPreparedArtworkChange(item.change) {
                    finishBackgroundArtworkOperation(item.generation, gameID: item.game.id)
                } else {
                    finishBackgroundArtworkOperation(item.generation, gameID: item.game.id)
                }
            } catch {
                // The library manifest is authoritative and already points to
                // valid prepared bytes. Keep them for reconciliation rather
                // than rolling back into a dangling record.
                failArtworkOperation(
                    error,
                    generation: item.generation,
                    gameID: item.game.id
                )
            }
        }
    }

    private func scheduleAutomaticArtworkRefresh() {
        // Coalesce repeated refresh requests into one worker instead of
        // building an unbounded chain of expensive tasks.
        guard activityPhase.permitsAutomaticArtworkWork else {
            automaticArtworkRefreshDeferred = true
            return
        }
        automaticArtworkRefreshRequested = true
        guard automaticArtworkRefreshTask == nil else { return }
        let generation = UUID()
        automaticArtworkRefreshGeneration = generation
        automaticArtworkRefreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.automaticArtworkRefreshGeneration == generation {
                    self.automaticArtworkRefreshTask = nil
                    self.automaticArtworkRefreshGeneration = nil
                    if self.activityPhase.permitsAutomaticArtworkWork,
                       self.automaticArtworkRefreshDeferred ||
                        self.automaticArtworkRefreshRequested {
                        self.automaticArtworkRefreshDeferred = true
                        self.scheduleDeferredAutomaticArtworkRefresh()
                    }
                }
            }
            repeat {
                guard self.activityPhase.permitsAutomaticArtworkWork else {
                    self.automaticArtworkRefreshDeferred = true
                    return
                }
                self.automaticArtworkRefreshRequested = false
                await self.refreshAutomaticArtworkForCurrentGames()
            } while !Task.isCancelled && self.automaticArtworkRefreshRequested
        }
    }

    private func scheduleDeferredAutomaticArtworkRefresh() {
        automaticArtworkResumeTask?.cancel()
        automaticArtworkResumeTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
            } catch {
                return
            }
            guard let self,
                  self.activityPhase.permitsAutomaticArtworkWork else { return }
            self.automaticArtworkResumeTask = nil
            self.automaticArtworkRefreshDeferred = false
            self.scheduleAutomaticArtworkRefresh()
        }
    }

    private func scheduleDeferredLibraryRefresh() {
        deferredRefreshTask?.cancel()
        deferredRefreshTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
            } catch {
                return
            }
            guard let self,
                  self.activityPhase.permitsAutomaticArtworkWork else { return }
            self.deferredRefreshTask = nil
            self.refreshDeferred = false
            await self.refresh()
        }
    }

    /// Awaitable seam used by tests and by callers that explicitly need the
    /// generated cover before continuing. Normal library refresh deliberately
    /// does not wait for this auxiliary work.
    func waitForAutomaticArtworkRefresh() async {
        await automaticArtworkRefreshTask?.value
    }

    private func runAutomaticArtworkOperation(
        for game: IOSImportedGame,
        force: Bool,
        reportsMissingResult: Bool
    ) async {
        let generation = await beginArtworkOperation(.analyzing, gameID: game.id)
        var prepared: GameArtworkPreparedChange?
        var libraryWasUpdated = false
        do {
            let change = try await artworkStore.prepareAutomaticArtwork(
                gameID: game.id,
                engine: game.engine,
                gameRootURL: game.gameDirectoryURL,
                force: force,
                previousRecord: game.artwork
            )
            try Task.checkCancellation()
            guard let change else {
                if reportsMissingResult {
                    throw IOSImportedGameLibraryError.unsupportedGame(
                        "No se ha encontrado una imagen adecuada dentro de \(game.title)."
                    )
                }
                finishArtworkOperation(generation, gameID: game.id)
                return
            }
            prepared = change
            guard isCurrentArtworkOperation(generation, gameID: game.id) else {
                try? await artworkStore.rollbackPreparedArtworkChange(change)
                return
            }
            do {
                try await waitBeforeArtworkCommitIfNeeded()
                try Task.checkCancellation()
                guard isCurrentArtworkOperation(generation, gameID: game.id) else {
                    try? await artworkStore.rollbackPreparedArtworkChange(change)
                    return
                }
                guard try await applyArtworkResult(
                    change.result,
                    to: game.id,
                    generation: generation
                ) else {
                    try? await artworkStore.rollbackPreparedArtworkChange(change)
                    return
                }
                libraryWasUpdated = true
                guard try await artworkStore.commitPreparedArtworkChange(change) else {
                    throw IOSImportedGameLibraryError.libraryManifestInvalid(
                        "otra operación sustituyó la actualización automática antes de confirmar su caché."
                    )
                }
                prepared = nil
            }
            finishArtworkOperation(generation, gameID: game.id)
        } catch is CancellationError {
            if let prepared {
                await recoverFailedPreparedArtworkChange(
                    prepared,
                    previousGame: game,
                    generation: generation,
                    libraryWasUpdated: libraryWasUpdated
                )
            }
            finishArtworkOperation(generation, gameID: game.id)
        } catch {
            if let prepared {
                await recoverFailedPreparedArtworkChange(
                    prepared,
                    previousGame: game,
                    generation: generation,
                    libraryWasUpdated: libraryWasUpdated
                )
            }
            failArtworkOperation(error, generation: generation, gameID: game.id)
        }
    }

    private func beginArtworkOperation(
        _ state: IOSGameArtworkOperationState,
        gameID: UUID
    ) async -> UUID {
        let generation = UUID()
        artworkOperationGenerations[gameID] = generation
        await manifestMutationGate.beginArtworkOperation(generation, gameID: gameID)
        artworkOperationStates[gameID] = state
        return generation
    }

    /// Launch-time validation participates in the same compare-and-swap as a
    /// visible user operation, but a cache hit should not flash a badge or
    /// publish an otherwise unchanged state for every game.
    private func beginBackgroundArtworkOperation(gameID: UUID) async -> UUID {
        let generation = UUID()
        artworkOperationGenerations[gameID] = generation
        await manifestMutationGate.beginArtworkOperation(generation, gameID: gameID)
        return generation
    }

    private func waitBeforeArtworkCommitIfNeeded() async throws {
        guard artworkPrecommitDelay > .zero else { return }
        try await Task.sleep(for: artworkPrecommitDelay)
    }

    private func isCurrentArtworkOperation(_ generation: UUID, gameID: UUID) -> Bool {
        artworkOperationGenerations[gameID] == generation
    }

    private func finishArtworkOperation(_ generation: UUID, gameID: UUID) {
        guard isCurrentArtworkOperation(generation, gameID: gameID) else { return }
        artworkOperationGenerations.removeValue(forKey: gameID)
        artworkOperationStates.removeValue(forKey: gameID)
    }

    private func finishBackgroundArtworkOperation(_ generation: UUID, gameID: UUID) {
        guard isCurrentArtworkOperation(generation, gameID: gameID) else { return }
        artworkOperationGenerations.removeValue(forKey: gameID)
    }

    private func failArtworkOperation(
        _ error: Error,
        generation: UUID,
        gameID: UUID
    ) {
        guard isCurrentArtworkOperation(generation, gameID: gameID) else { return }
        artworkOperationGenerations.removeValue(forKey: gameID)
        artworkOperationStates[gameID] = .failed(error.localizedDescription)
    }

    private func applyArtworkResult(
        _ result: GameArtworkResult,
        to gameID: UUID,
        generation: UUID
    ) async throws -> Bool {
        let rootURL = importedGamesRootURL
        let manifestMutationGate = manifestMutationGate
        let didCommit = try await manifestMutationGate.performArtworkCommit(
            gameID: gameID,
            generation: generation
        ) {
            let state = Self.loadManifest(at: rootURL)
            guard case .valid(let manifest, let sourceData) = state,
                  manifest.entries.contains(where: { $0.id == gameID }) else {
                if let error = state.error { throw error }
                throw IOSImportedGameLibraryError.libraryManifestInvalid(
                    "no contiene el juego cuya carátula se acaba de generar."
                )
            }
            let updated = LibraryManifest(
                schemaVersion: LibraryManifest.currentSchemaVersion,
                entries: manifest.entries.map {
                    $0.id == gameID ? $0.recordingArtwork(result.record) : $0
                }
            )
            try Self.writeManifest(updated, at: rootURL, replacing: sourceData)
        }
        guard didCommit else { return false }
        publishArtworkResultToMemory(result, gameID: gameID)
        return true
    }

    private func publishArtworkResultToMemory(
        _ result: GameArtworkResult,
        gameID: UUID
    ) {
        publishArtworkResultsToMemory([gameID: result])
    }

    /// One array publication avoids rebuilding the complete SwiftUI grid once
    /// per cover after the durable batch manifest has already been committed.
    private func publishArtworkResultsToMemory(
        _ resultsByGameID: [UUID: GameArtworkResult]
    ) {
        guard !resultsByGameID.isEmpty else { return }
        let updatedGames = games.map { game in
            guard let result = resultsByGameID[game.id],
                  game.artwork != result.record || game.artworkURL != result.coverURL else {
                return game
            }
            return IOSImportedGame(
                id: game.id,
                title: game.title,
                ownTitle: game.ownTitle,
                rootURL: game.rootURL,
                gameRelativePath: game.gameRelativePath,
                profile: game.profile,
                engine: game.engine,
                version: game.version,
                artwork: result.record,
                artworkURL: result.coverURL,
                lastPlayedAt: game.lastPlayedAt,
                isAutomationFixture: game.isAutomationFixture,
                preparationRecord: game.preparationRecord
            )
        }
        guard updatedGames != games else { return }
        games = updatedGames
    }

    /// Reverts the durable iOS manifest before discarding prepared bytes. If
    /// the compare-and-swap is no longer ours (or persistence itself fails),
    /// the bytes stay in place so an already-persisted record can never become
    /// a dangling path. A later successful commit prunes that safe orphan.
    private func recoverFailedPreparedArtworkChange(
        _ change: GameArtworkPreparedChange,
        previousGame: IOSImportedGame,
        generation: UUID,
        libraryWasUpdated: Bool
    ) async {
        var mayDiscardPreparedBytes = !libraryWasUpdated
        if libraryWasUpdated {
            mayDiscardPreparedBytes = (try? await revertArtworkResult(
                change.result,
                to: previousGame,
                generation: generation
            )) == true
        }
        if mayDiscardPreparedBytes {
            try? await artworkStore.rollbackPreparedArtworkChange(change)
        }
    }

    private func revertArtworkResult(
        _ failedResult: GameArtworkResult,
        to previousGame: IOSImportedGame,
        generation: UUID
    ) async throws -> Bool {
        let gameID = previousGame.id
        let rootURL = importedGamesRootURL
        let previousEntry = ManifestEntry(game: previousGame)
        let didCommit = try await manifestMutationGate.performArtworkCommit(
            gameID: gameID,
            generation: generation
        ) {
            let state = Self.loadManifest(at: rootURL)
            guard case .valid(let manifest, let sourceData) = state,
                  manifest.entries.contains(where: { $0.id == gameID }) else {
                if let error = state.error { throw error }
                throw IOSImportedGameLibraryError.libraryManifestInvalid(
                    "no contiene el juego cuya carátula se iba a revertir."
                )
            }
            let updated = LibraryManifest(
                schemaVersion: LibraryManifest.currentSchemaVersion,
                entries: manifest.entries.map { entry in
                    guard entry.id == gameID,
                          entry.artwork == failedResult.record else { return entry }
                    return entry.restoringArtwork(from: previousEntry)
                }
            )
            try Self.writeManifest(updated, at: rootURL, replacing: sourceData)
        }
        guard didCommit else { return false }

        if let index = games.firstIndex(where: { $0.id == gameID }),
           games[index].artwork == failedResult.record {
            let current = games[index]
            games[index] = IOSImportedGame(
                id: current.id,
                title: current.title,
                ownTitle: current.ownTitle,
                rootURL: current.rootURL,
                gameRelativePath: current.gameRelativePath,
                profile: current.profile,
                engine: current.engine,
                version: current.version,
                artwork: previousGame.artwork,
                artworkURL: previousGame.artworkURL,
                lastPlayedAt: current.lastPlayedAt,
                isAutomationFixture: current.isAutomationFixture,
                preparationRecord: current.preparationRecord
            )
        }
        return true
    }

    /// Persists history only after the native runtime reports a rendered
    /// frame. Compare-before-write prevents this small update from replacing a
    /// concurrently changed library manifest.
    func recordSuccessfulLaunch(gameID: UUID, at date: Date = Date()) async {
        let rootURL = importedGamesRootURL
        let manifestMutationGate = manifestMutationGate
        do {
            try await manifestMutationGate.perform {
                let state = Self.loadManifest(at: rootURL)
                guard case .valid(let manifest, let sourceData) = state,
                      manifest.entries.contains(where: { $0.id == gameID }) else {
                    if let error = state.error { throw error }
                    throw IOSImportedGameLibraryError.libraryManifestInvalid(
                        "no contiene el juego que acaba de iniciarse."
                    )
                }
                let updated = LibraryManifest(
                    schemaVersion: LibraryManifest.currentSchemaVersion,
                    entries: manifest.entries.map {
                        $0.id == gameID ? $0.recordingLaunch(at: date) : $0
                    }
                )
                try Self.writeManifest(updated, at: rootURL, replacing: sourceData)
            }

            guard let index = games.firstIndex(where: { $0.id == gameID }) else { return }
            let game = games[index]
            games[index] = IOSImportedGame(
                id: game.id,
                title: game.title,
                ownTitle: game.ownTitle,
                rootURL: game.rootURL,
                gameRelativePath: game.gameRelativePath,
                profile: game.profile,
                engine: game.engine,
                version: game.version,
                artwork: game.artwork,
                artworkURL: game.artworkURL,
                lastPlayedAt: date,
                isAutomationFixture: game.isAutomationFixture,
                preparationRecord: game.preparationRecord
            )
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    /// Shows the game under a name the player chose; nil restores its own title.
    func renameGame(gameID: UUID, to name: String?) async {
        guard games.contains(where: { $0.id == gameID }) else { return }
        GameDisplayNameStore.setCustomName(name, for: gameID)
        if let custom = GameDisplayNameStore.customName(for: gameID),
           let index = games.firstIndex(where: { $0.id == gameID }) {
            games[index] = games[index].withTitle(custom)
        } else {
            await refresh()
        }
    }

    /// Removes a game from the library. Its saves stay in Archivos › FGplay ›
    /// GameData, and come back when the game is imported again, unless
    /// `deletingSaves` is true. The folder leaves the library
    /// before the manifest changes, and comes back if the manifest cannot be
    /// written, so a failure never leaves an entry pointing nowhere.
    func removeGame(gameID: UUID, deletingSaves: Bool) async {
        guard let game = games.first(where: { $0.id == gameID }), !game.isAutomationFixture else { return }
        if !deletingSaves {
            // Some games keep saves in their own folder, which is about to go.
            let saves = saves(of: game)
            do {
                try await Task.detached(priority: .userInitiated) { _ = try saves.bringTogether() }.value
            } catch {
                lastErrorMessage = "No se ha eliminado el juego porque no se han podido guardar aparte sus partidas. \(error.localizedDescription)"
                return
            }
        }
        let rootURL = importedGamesRootURL
        let gameFolderURL = game.rootURL
        do {
            try await manifestMutationGate.perform {
                let fileManager = FileManager.default
                let state = Self.loadManifest(at: rootURL)
                let manifest: LibraryManifest
                let sourceData: Data?
                switch state {
                case .valid(let loaded, let data):
                    manifest = loaded
                    sourceData = data
                case .missing:
                    manifest = .empty
                    sourceData = nil
                case .invalid(let error, _):
                    throw error
                }
                let trashURL = fileManager.temporaryDirectory
                    .appendingPathComponent("FGplay-Removed-\(UUID().uuidString)", isDirectory: true)
                try fileManager.moveItem(at: gameFolderURL, to: trashURL)
                let updated = LibraryManifest(
                    schemaVersion: LibraryManifest.currentSchemaVersion,
                    entries: manifest.entries.filter { $0.id != gameID }
                )
                do {
                    _ = try Self.writeManifest(updated, at: rootURL, replacing: sourceData)
                } catch {
                    try? fileManager.moveItem(at: trashURL, to: gameFolderURL)
                    throw error
                }
                try? fileManager.removeItem(at: trashURL)
            }
        } catch {
            lastErrorMessage = error.localizedDescription
            return
        }
        games.removeAll { $0.id == gameID }
        if deletingSaves {
            let roots = IOSGameStorageCoordinator.roots(
                gameID: gameID,
                profile: game.profile,
                documentsURL: gameStorageDocumentsURL,
                applicationSupportURL: gameStorageApplicationSupportURL
            )
            // Legacy per-profile saves can be shared with a re-imported copy.
            if !roots.isUsingLegacyUserData {
                try? FileManager.default.removeItem(at: roots.userDataURL.deletingLastPathComponent())
            }
            try? FileManager.default.removeItem(at: roots.runtimeURL.deletingLastPathComponent())
            GameLaunchAdjustmentStore.setAdjustments([], for: gameID)
            saveUpkeep.forget(gameID)
        }
        GameDisplayNameStore.setCustomName(nil, for: gameID)
        GamePlayStatsStore.shared.forget(gameID: gameID)
        lastErrorMessage = nil
    }

    func saves(of game: IOSImportedGame) -> IOSGameSaves {
        game.saves(
            documentsURL: gameStorageDocumentsURL,
            applicationSupportURL: gameStorageApplicationSupportURL
        )
    }

    @discardableResult
    func importGame(
        from securityScopedSourceURL: URL,
        preferredUpdateGameID: UUID? = nil,
        replacingGameID: UUID? = nil
    ) async throws -> IOSImportedGame {
        guard !isImporting else {
            throw IOSImportedGameLibraryError.importAlreadyInProgress
        }
        if let manifestError = Self.loadManifest(at: importedGamesRootURL).error {
            lastErrorMessage = manifestError.localizedDescription
            throw manifestError
        }
        isImporting = true
        let generation = UUID()
        importGeneration = generation
        importProgress = IOSGameImportProgress(phase: .preparing)
        lastErrorMessage = nil
        defer {
            importWorker?.cancel()
            importWorker = nil
            importGeneration = nil
            importProgress = nil
            isImporting = false
        }

        // Keep the exact URL returned by fileImporter. Creating a standardized
        // URL before starting access can discard its sandbox extension.
        let didAccessSecurityScopedResource = securityScopedSourceURL
            .startAccessingSecurityScopedResource()
        defer {
            if didAccessSecurityScopedResource {
                securityScopedSourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let rootURL = importedGamesRootURL
        let artworkRootURL = artworkStorageRootURL
        let maximumArtworkFileBytes = artworkLimits.maximumFileBytes
        let environment = environment
        let gameStorageDocumentsURL = gameStorageDocumentsURL
        let gameStorageApplicationSupportURL = gameStorageApplicationSupportURL
        let manifestMutationGate = manifestMutationGate
        let importPrecommitTestHook = importPrecommitTestHook
        let installedGames = games
        let progressChannel = AsyncStream<IOSGameImportProgress>.makeStream()
        let progressObserver = Task { @MainActor [weak self] in
            for await update in progressChannel.stream {
                guard self?.importGeneration == generation else { return }
                self?.importProgress = update
            }
        }
        defer {
            progressChannel.continuation.finish()
            progressObserver.cancel()
        }
        do {
            let progressContinuation = progressChannel.continuation
            // A game import is long-running file I/O with visible progress, not
            // latency-critical interaction. Utility QoS also lets File
            // Provider's default-QoS coordination finish without a priority
            // inversion while this detached worker keeps MainActor responsive.
            let worker = Task.detached(priority: Self.gameImportWorkerPriority) {
                let prepared = try Self.prepareImport(
                    from: securityScopedSourceURL,
                    into: rootURL,
                    progress: { progressContinuation.yield($0) }
                )
                defer {
                    try? FileManager.default.removeItem(
                        at: prepared.stagingContainerURL
                    )
                }
                if let replacingGameID, let replacement = try? Self.requestedReplacement(
                    replacingGameID, for: prepared, managedGames: installedGames, importedGamesRootURL: rootURL
                ), replacement.profile != .pokemonAnil {
                    try await Self.copySavesAside(
                        of: replacement,
                        documentsURL: gameStorageDocumentsURL,
                        applicationSupportURL: gameStorageApplicationSupportURL
                    )
                }
                return try await manifestMutationGate.perform {
                    try Task.checkCancellation()
                    // Resolve the candidate from durable state only after all
                    // preceding refresh/artwork mutations have left the gate.
                    // A snapshot captured before a long copy could otherwise
                    // miss an installation discovered during that copy and
                    // publish a second UUID instead of updating it in place.
                    let currentLibrary = try Self.scanLibrary(
                        at: rootURL,
                        artworkStorageRootURL: artworkRootURL,
                        maximumArtworkFileBytes: maximumArtworkFileBytes,
                        gameStorageDocumentsURL: gameStorageDocumentsURL,
                        environment: environment
                    )
                    var publicationBaseline = currentLibrary.sourceManifestData
                    var isDirectory: ObjCBool = false
                    if FileManager.default.fileExists(
                        atPath: rootURL.path,
                        isDirectory: &isDirectory
                    ), isDirectory.boolValue {
                        publicationBaseline = try Self.writeManifest(
                            currentLibrary.manifest,
                            at: rootURL,
                            replacing: currentLibrary.sourceManifestData
                        )
                        Self.pruneResolvedUpdateBackups(
                            at: rootURL,
                            verifiedGames: currentLibrary.games
                        )
                    }
                    try Task.checkCancellation()
                    let publication = try Self.publishPreparedImport(
                        prepared,
                        into: rootURL,
                        managedGames: currentLibrary.games.filter {
                            !$0.isAutomationFixture
                        },
                        preferredUpdateGameID: preferredUpdateGameID,
                        replacingGameID: replacingGameID,
                        libraryIDs: Set(currentLibrary.manifest.entries.map(\.id)),
                        gameStorageDocumentsURL: gameStorageDocumentsURL,
                        gameStorageApplicationSupportURL: gameStorageApplicationSupportURL,
                        progress: { update in
                            progressContinuation.yield(update)
                        }
                    )
                    if publication.preservedGameID != nil, publication.game.profile != .pokemonAnil {
                        // The new receipt dates this version's files: the next
                        // update tells what the game wrote from what it brought.
                        try? Self.writeManifest(
                            LibraryManifest(
                                schemaVersion: LibraryManifest.currentSchemaVersion,
                                entries: currentLibrary.manifest.entries.map {
                                    $0.id == publication.game.id ? ManifestEntry(game: publication.game) : $0
                                }
                            ),
                            at: rootURL,
                            replacing: publicationBaseline
                        )
                    }
                    if publication.preservedGameID == nil {
                        do {
                            try importPrecommitTestHook?(publication.game.rootURL, publication.game.id)
                            try Task.checkCancellation()
                            guard Self.isSafeDirectory(publication.game.rootURL, directlyBelow: rootURL),
                                  try Self.importDirectoryWitness(at: publication.game.rootURL) == publication.directoryWitness else {
                                throw IOSImportedGameLibraryError.libraryManifestInvalid("la carpeta recién publicada ha cambiado.")
                            }
                            let entry = ManifestEntry(game: publication.game)
                            guard !currentLibrary.manifest.entries.contains(where: {
                                $0.id == entry.id || $0.folderName == entry.folderName
                            }) else {
                                throw IOSImportedGameLibraryError.libraryManifestInvalid("la importación colisiona con una entrada existente.")
                            }
                            let committed = LibraryManifest(
                                schemaVersion: LibraryManifest.currentSchemaVersion,
                                entries: currentLibrary.manifest.entries + [entry]
                            )
                            // The same gate owns the move, definitive UUID and
                            // CAS. After this write nothing may roll it back.
                            try Self.writeManifest(committed, at: rootURL, replacing: publicationBaseline)
                        } catch {
                            let recoveryURL = try Self.quarantineUncommittedImport(publication, below: rootURL)
                            throw IOSImportedGameLibraryError.importPublicationFailed(
                                recoveryURL: recoveryURL,
                                reason: error.localizedDescription
                            )
                        }
                    }
                    return publication
                }
            }
            importWorker = worker
            let publication = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            let refreshSucceeded = await refreshAfterExplicitMutation()

            if let preservedGameID = publication.preservedGameID {
                guard lastErrorMessage == nil,
                      let updated = games.first(where: {
                          $0.id == preservedGameID &&
                              $0.rootURL.standardizedFileURL ==
                              publication.game.rootURL.standardizedFileURL
                      }) else {
                    do {
                        try Self.restoreImportPublication(
                            publication,
                            fileManager: .default
                        )
                        await refreshAfterExplicitMutation()
                        throw Self.updateFailure(publication.game)
                    } catch let error as IOSImportedGameLibraryError {
                        throw error
                    } catch {
                        throw Self.updateRollbackFailure(
                            publication.game,
                            recoveryURL: publication.backupURL ?? publication.game.rootURL
                        )
                    }
                }
                if let backupURL = publication.backupURL {
                    try? FileManager.default.removeItem(at: backupURL)
                }
                if let expectedAutomaticRecord = updated.artwork,
                   expectedAutomaticRecord.selection == .automatic {
                    // Let the lightweight launch-time worker leave its CAS
                    // before starting the one deep scan owned by this update.
                    // A manual selection that starts during the wait wins.
                    await automaticArtworkRefreshTask?.value
                    guard let current = games.first(where: { $0.id == updated.id }),
                          current.artwork == expectedAutomaticRecord,
                          current.artwork?.selection == .automatic,
                          artworkOperationGenerations[current.id] == nil,
                          artworkOperationStates[current.id]?.isWorking != true else {
                        return games.first(where: { $0.id == updated.id }) ?? updated
                    }
                    // Managed updates discover newly added title assets once
                    // here. Direct edits through Files remain available via
                    // the explicit "Volver a analizar" action.
                    await runAutomaticArtworkOperation(
                        for: current,
                        force: true,
                        reportsMissingResult: false
                    )
                }
                return games.first(where: { $0.id == updated.id }) ?? updated
            }

            guard refreshSucceeded, let imported = games.first(where: {
                $0.id == publication.game.id &&
                    $0.rootURL.standardizedFileURL ==
                    publication.game.rootURL.standardizedFileURL
            }) else {
                // Publication is already durable. A refresh failure must not
                // delete the installation or undo another writer's manifest.
                throw IOSImportedGameLibraryError.importRefreshFailed(publication.game.rootURL)
            }
            return imported
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let presentedError: Error
            if Self.containsPermissionFailure(error) {
                presentedError = IOSImportedGameLibraryError.sourcePermissionDenied(
                    securityScopedSourceURL.lastPathComponent
                )
            } else {
                presentedError = error
            }
            lastErrorMessage = presentedError.localizedDescription
            throw presentedError
        }
    }

    func cancelImport() {
        importWorker?.cancel()
    }

    nonisolated private static func prepareImport(
        from sourceURL: URL,
        into importedGamesRootURL: URL,
        progress: @escaping @Sendable (IOSGameImportProgress) -> Void
    ) throws -> PreparedGameImport {
        // Do not replace sourceURL: it is the security-scoped instance from
        // Files. Standardized variants are only used for path comparison.
        let standardizedSourceURL = sourceURL.standardizedFileURL
        let importedGamesRootURL = importedGamesRootURL.standardizedFileURL

        let sourcePath = standardizedSourceURL.path
        let libraryPath = importedGamesRootURL.resolvingSymlinksInPath().path
        guard !pathsOverlap(sourcePath, libraryPath) else {
            throw IOSImportedGameLibraryError.sourceOverlapsLibrary(sourceURL)
        }

        let fileManager = FileManager.default
        try IOSStorageCoordinator.ensureDirectory(
            at: importedGamesRootURL,
            fileManager: fileManager
        )

        // A downloaded .zip, .rar or .7z is extracted straight into staging;
        // everything after that (detection, identity, publication) is the
        // folder path.
        let isArchive = GameArchiveFormat.isArchiveName(sourceURL)
        let baseName = sanitizedFolderName(
            isArchive ? sourceURL.deletingPathExtension().lastPathComponent : sourceURL.lastPathComponent
        )
        let stagingContainerURL = importedGamesRootURL.appendingPathComponent(
            ".import-\(UUID().uuidString)",
            isDirectory: true
        )
        let stagedGameURL = stagingContainerURL.appendingPathComponent(
            baseName,
            isDirectory: true
        )
        try fileManager.createDirectory(
            at: stagingContainerURL,
            withIntermediateDirectories: false
        )
        do {
            try Task.checkCancellation()
            if isArchive {
                try extractCoordinatedArchive(sourceURL, to: stagedGameURL) { extracted in
                    progress(IOSGameImportProgress(
                        phase: .extracting,
                        completedBytes: extracted.completedBytes,
                        totalBytes: extracted.totalBytes
                    ))
                }
            } else {
                try IOSCoordinatedDirectoryCopy.copy(
                    from: sourceURL,
                    to: stagedGameURL,
                    fileManager: fileManager,
                    progress: { copyProgress in
                        progress(IOSGameImportProgress(
                            phase: .copying,
                            completedBytes: copyProgress.completedBytes,
                            totalBytes: copyProgress.totalBytes
                        ))
                    }
                )
            }
            try Task.checkCancellation()
            progress(IOSGameImportProgress(phase: .validating))

            let detected: DetectedGame
            do {
                detected = try EngineDetector.detectGame(in: stagedGameURL)
            } catch {
                throw IOSImportedGameLibraryError.unsupportedGame(
                    error.localizedDescription
                )
            }
            if let reason = unsupportedEngineReason(detected.engine, title: detected.title) {
                throw IOSImportedGameLibraryError.unsupportedGame(reason)
            }
            // Validate every fallible path conversion before publication so an
            // invalid internal name cannot leave a moved, unregistered game.
            let gameRelativePath = try relativeGamePath(detected.rootURL, below: stagedGameURL)
            let profile = try GamePreparationResolver.resolve(
                detected: detected, rootURL: detected.rootURL
            )

            let identity = try GameContentIdentity.compute(
                engine: detected.engine,
                rootURL: detected.rootURL,
                fileManager: fileManager
            )
            return PreparedGameImport(
                stagingContainerURL: stagingContainerURL,
                stagedGameURL: stagedGameURL,
                baseName: baseName,
                gameRelativePath: gameRelativePath,
                detected: detected,
                profile: profile,
                identity: identity
            )
        } catch {
            try? fileManager.removeItem(at: stagingContainerURL)
            throw error
        }
    }

    nonisolated private static func publishPreparedImport(
        _ prepared: PreparedGameImport,
        into importedGamesRootURL: URL,
        managedGames: [IOSImportedGame],
        preferredUpdateGameID: UUID?,
        replacingGameID: UUID?,
        libraryIDs: Set<UUID>,
        gameStorageDocumentsURL: URL?,
        gameStorageApplicationSupportURL: URL?,
        progress: @escaping @Sendable (IOSGameImportProgress) -> Void
    ) throws -> ImportPublication {
        try Task.checkCancellation()
        let fileManager = FileManager.default
        if let duplicateURL = duplicateGameURL(
            in: importedGamesRootURL,
            matching: prepared.identity,
            signature: try? GameContentIdentity.inventorySignature(rootURL: prepared.detected.rootURL),
            fileManager: fileManager
        ) {
            let owner = managedGames.first {
                $0.rootURL.standardizedFileURL.path == duplicateURL.standardizedFileURL.path
            }
            throw IOSImportedGameLibraryError.duplicateGame(owner?.title ?? duplicateURL.lastPathComponent)
        }

        let anilReplacement = try pokemonAnilReplacementCandidate(
            for: prepared,
            managedGames: managedGames,
            preferredUpdateGameID: preferredUpdateGameID ?? replacingGameID,
            importedGamesRootURL: importedGamesRootURL,
            fileManager: fileManager
        )
        if let replacement = try anilReplacement ?? replacingGameID.map({
            try requestedReplacement(
                $0, for: prepared, managedGames: managedGames, importedGamesRootURL: importedGamesRootURL
            )
        }) {
            let updatesPokemonAnil = anilReplacement != nil
            if updatesPokemonAnil {
                guard let currentVersion = try pokemonAnilVersion(
                    at: replacement.gameDirectoryURL,
                    fileManager: fileManager
                ), let requestedVersion = try pokemonAnilVersion(
                    at: prepared.detected.rootURL,
                    fileManager: fileManager
                ) else {
                    throw IOSImportedGameLibraryError
                        .pokemonAnilUpdateVersionUnknown
                }
                guard isVersion(requestedVersion, newerThan: currentVersion) else {
                    throw IOSImportedGameLibraryError.pokemonAnilUpdateNotNewer(
                        current: currentVersion,
                        requested: requestedVersion
                    )
                }
            }

            let storageRoots = try replacement.saves(
                documentsURL: gameStorageDocumentsURL,
                applicationSupportURL: gameStorageApplicationSupportURL
            ).bringTogether()
            try Task.checkCancellation()
            // The selected update folder is content, never a save authority.
            // Downloading or re-extracting an old bundled save gives it a new
            // mtime, so publishing that sidecar could otherwise overwrite the
            // UUID-owned canonical progress on the next launch.
            try IOSGameStorageCoordinator.removeLegacySaveSidecars(
                from: prepared.detected.rootURL
            )
            if !updatesPokemonAnil {
                try IOSGameStorageCoordinator.removeSaves(
                    from: prepared.detected.rootURL, alreadyIn: storageRoots.userDataURL
                )
                try GameUpdateFiles.carryOver(
                    from: replacement.gameDirectoryURL,
                    to: prepared.detected.rootURL,
                    engine: replacement.engine,
                    importedAt: replacement.preparationRecord?.createdAt
                )
            }
            // Last, with the new version as it will be installed: whatever could pass for a
            // save the player put there does not replace the ones in UserData.
            try IOSGameStorageCoordinator.handOverSaves(
                of: replacement.id,
                profile: replacement.profile,
                toCopyAt: prepared.detected.rootURL,
                documentsURL: gameStorageDocumentsURL,
                applicationSupportURL: gameStorageApplicationSupportURL
            )
            try Task.checkCancellation()

            let backupPrefix = updatesPokemonAnil ? pokemonAnilBackupPrefix : updateBackupPrefix
            let backupName = "\(backupPrefix)\(replacement.id.uuidString)-\(UUID().uuidString)"
            let backupURL = importedGamesRootURL.appendingPathComponent(
                backupName,
                isDirectory: true
            )
            let originalWitness = try importDirectoryWitness(at: replacement.rootURL)
            try Task.checkCancellation()
            progress(IOSGameImportProgress(phase: .publishing))
            do {
                _ = try fileManager.replaceItemAt(
                    replacement.rootURL,
                    withItemAt: prepared.stagedGameURL,
                    backupItemName: backupName,
                    options: [.withoutDeletingBackupItem]
                )
                let published = try EngineDetector.detectGame(
                    in: replacement.rootURL
                )
                let isExpectedGame = updatesPokemonAnil
                    ? certifiedProfile(for: published, rootURL: published.rootURL) == .pokemonAnil
                    : published.engine == prepared.detected.engine
                guard isExpectedGame else {
                    throw IOSImportedGameLibraryError.unsupportedGame(
                        "La carpeta publicada ya no coincide con «\(replacement.title)»."
                    )
                }
            } catch {
                if fileManager.fileExists(atPath: backupURL.path) {
                    do {
                        try restoreManagedDirectory(
                            destinationURL: replacement.rootURL,
                            backupURL: backupURL,
                            fileManager: fileManager
                        )
                    } catch {
                        throw updateRollbackFailure(replacement, recoveryURL: backupURL)
                    }
                } else {
                    // Nothing was swapped if the original folder is in place.
                    guard (try? importDirectoryWitness(at: replacement.rootURL)) == originalWitness else {
                        throw updateRollbackFailure(replacement, recoveryURL: backupURL)
                    }
                }
                throw updateFailure(replacement)
            }
            GameLaunchAdjustmentStore.gameWasUpdated(replacement.id)

            return ImportPublication(
                game: IOSImportedGame(
                    id: replacement.id,
                    title: prepared.detected.title,
                    rootURL: replacement.rootURL,
                    gameRelativePath: prepared.gameRelativePath,
                    profile: prepared.profile,
                    engine: prepared.detected.engine,
                    version: prepared.detected.version,
                    artwork: replacement.artwork,
                    artworkURL: replacement.artworkURL,
                    lastPlayedAt: replacement.lastPlayedAt,
                    // Preserve the durable receipt of the original import as
                    // history. The update removes bundled saves after staging;
                    // its pre-sanitization identity cannot attest this payload.
                    preparationRecord: updatesPokemonAnil
                        ? replacement.preparationRecord
                        : GamePreparationRecord(recipe: prepared.profile, contentIdentity: prepared.identity)
                ),
                preservedGameID: replacement.id,
                backupURL: backupURL,
                directoryWitness: nil
            )
        }

        // Saves kept when this game was removed, this version or another, go on from here.
        let keptSaves = KeptSaves.best(
            for: SaveOwner(
                title: prepared.detected.ownTitle,
                engine: prepared.detected.engine,
                recipe: prepared.profile,
                content: prepared.identity
            ),
            in: IOSGameStorageCoordinator.keptSaves(notIn: libraryIDs, documentsURL: gameStorageDocumentsURL)
        )
        if let keptSaves {
            try IOSGameStorageCoordinator.handOverSaves(
                of: keptSaves.gameID,
                profile: prepared.profile,
                toCopyAt: prepared.detected.rootURL,
                documentsURL: gameStorageDocumentsURL,
                applicationSupportURL: gameStorageApplicationSupportURL
            )
        }

        let destinationURL = uniqueDestination(
            named: prepared.baseName,
            in: importedGamesRootURL,
            fileManager: fileManager
        )
        try Task.checkCancellation()
        progress(IOSGameImportProgress(phase: .publishing))
        let directoryWitness = try importDirectoryWitness(at: prepared.stagedGameURL)
        try fileManager.moveItem(
            at: prepared.stagedGameURL,
            to: destinationURL
        )

        return ImportPublication(
            game: IOSImportedGame(
                id: keptSaves?.gameID ?? UUID(),
                title: prepared.detected.title,
                rootURL: destinationURL,
                gameRelativePath: prepared.gameRelativePath,
                profile: prepared.profile,
                engine: prepared.detected.engine,
                version: prepared.detected.version,
                artworkURL: rebase(
                    prepared.detected.iconURL,
                    from: prepared.stagedGameURL,
                    to: destinationURL
                ),
                preparationRecord: GamePreparationRecord(recipe: prepared.profile, contentIdentity: prepared.identity)
            ),
            preservedGameID: nil,
            backupURL: nil,
            directoryWitness: directoryWitness
        )
    }

    /// A copy the player can go back to if the new version spoils the saves.
    nonisolated private static func copySavesAside(
        of game: IOSImportedGame, documentsURL: URL?, applicationSupportURL: URL?
    ) async throws {
        let roots = try IOSGameStorageCoordinator.prepare(
            gameID: game.id, profile: game.profile,
            documentsURL: documentsURL, applicationSupportURL: applicationSupportURL
        )
        try IOSGameStorageCoordinator.reconcileLegacySaveFiles(
            from: game.gameDirectoryURL, into: roots.userDataURL, policy: .preferNewerSource
        )
        _ = try await IOSSaveBackupStore(
            userDataURL: roots.userDataURL, backupsRootURL: roots.backupsURL
        ).createRecoveryIfNeeded(name: "Antes de actualizar")
    }

    nonisolated private static func importDirectoryWitness(at url: URL) throws -> ImportDirectoryWitness {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else {
            throw CocoaError(.fileReadUnknown)
        }
        return ImportDirectoryWitness(device: device.uint64Value, inode: inode.uint64Value)
    }

    /// Preserve failed payloads outside the visible catalog. Never delete a
    /// published directory; an inode mismatch leaves a replacement untouched.
    nonisolated private static func quarantineUncommittedImport(
        _ publication: ImportPublication,
        below root: URL
    ) throws -> URL {
        let fm = FileManager.default
        let destination = publication.game.rootURL
        guard isSafeDirectory(destination, directlyBelow: root),
              let witness = publication.directoryWitness,
              (try? importDirectoryWitness(at: destination)) == witness else {
            throw IOSImportedGameLibraryError.importPublicationRecoveryFailed(destination)
        }
        let recovery = root.appendingPathComponent(".rpgmr-import-recovery-\(publication.game.id.uuidString)-\(UUID())", isDirectory: true)
        do {
            try fm.moveItem(at: destination, to: recovery)
        } catch {
            throw IOSImportedGameLibraryError.importPublicationRecoveryFailed(destination)
        }
        return recovery
    }

    nonisolated private static let pokemonAnilBackupPrefix = ".rpgmr-anil-import-backup-"
    nonisolated private static let updateBackupPrefix = ".rpgmr-update-backup-"

    /// The game the player chose to update, once the new files are known to
    /// be a whole version of a game of the same engine.
    nonisolated private static func requestedReplacement(
        _ gameID: UUID,
        for prepared: PreparedGameImport,
        managedGames: [IOSImportedGame],
        importedGamesRootURL: URL
    ) throws -> IOSImportedGame {
        guard let installed = managedGames.first(where: { $0.id == gameID }),
              isSafeDirectory(installed.rootURL, directlyBelow: importedGamesRootURL) else {
            throw IOSImportedGameLibraryError.gameToUpdateMissing
        }
        guard installed.engine == prepared.detected.engine else {
            throw IOSImportedGameLibraryError.updateBelongsToAnotherGame(installed: installed.title)
        }
        guard try !GameUpdateFiles.looksLikePatch(
            installed: GameContentIdentity.inventorySignature(rootURL: installed.gameDirectoryURL),
            updated: GameContentIdentity.inventorySignature(rootURL: prepared.detected.rootURL)
        ) else {
            throw IOSImportedGameLibraryError.updateLooksLikePatch(installed: installed.title)
        }
        return installed
    }

    nonisolated private static func updateFailure(_ game: IOSImportedGame) -> IOSImportedGameLibraryError {
        game.profile == .pokemonAnil ? .pokemonAnilUpdatePublicationFailed : .gameUpdateFailed(game.title)
    }

    nonisolated private static func updateRollbackFailure(
        _ game: IOSImportedGame, recoveryURL: URL
    ) -> IOSImportedGameLibraryError {
        game.profile == .pokemonAnil
            ? .pokemonAnilUpdateRollbackFailed(recoveryURL) : .gameUpdateRollbackFailed(recoveryURL)
    }

    nonisolated private static func pokemonAnilReplacementCandidate(
        for prepared: PreparedGameImport,
        managedGames: [IOSImportedGame],
        preferredUpdateGameID: UUID?,
        importedGamesRootURL: URL,
        fileManager: FileManager
    ) throws -> IOSImportedGame? {
        guard prepared.profile == .pokemonAnil else { return nil }
        let candidates = managedGames.filter { game in
            guard game.profile == .pokemonAnil,
                  isSafeDirectory(
                      game.rootURL,
                      directlyBelow: importedGamesRootURL
                  ), fileManager.fileExists(atPath: game.rootURL.path) else {
                return false
            }
            guard let detected = try? EngineDetector.detectGame(
                at: game.gameDirectoryURL
            ) else { return false }
            return certifiedProfile(
                for: detected,
                rootURL: game.gameDirectoryURL
            ) == .pokemonAnil
        }
        if let preferredUpdateGameID,
           let preferred = candidates.first(where: {
               $0.id == preferredUpdateGameID
           }) {
            return preferred
        }
        if candidates.count == 1 { return candidates[0] }
        if candidates.count > 1 {
            throw IOSImportedGameLibraryError.ambiguousPokemonAnilUpdate
        }
        return nil
    }

    nonisolated private static func pokemonAnilVersion(
        at rootURL: URL,
        fileManager: FileManager
    ) throws -> String? {
        let configURL = rootURL.appendingPathComponent(
            "pu_config",
            isDirectory: false
        )
        guard fileManager.fileExists(atPath: configURL.path) else { return nil }
        let values = try configURL.resourceValues(forKeys: [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
        ])
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let byteCount = values.fileSize,
              byteCount <= 65_536 else { return nil }
        let data = try Data(contentsOf: configURL, options: [.mappedIfSafe])
        guard let source = String(data: data, encoding: .utf8) else {
            return nil
        }
        let matches = source.split(whereSeparator: \.isNewline).compactMap {
            line -> String? in
            let text = String(line).trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            let prefix = "CURRENT_GAME_VERSION="
            guard text.hasPrefix(prefix) else { return nil }
            return String(text.dropFirst(prefix.count))
        }
        guard matches.count == 1,
              numericVersion(matches[0]) != nil else { return nil }
        return matches[0]
    }

    nonisolated private static func isVersion(
        _ requested: String,
        newerThan current: String
    ) -> Bool {
        guard let requested = numericVersion(requested),
              let current = numericVersion(current) else { return false }
        let count = max(requested.count, current.count)
        for index in 0..<count {
            let lhs = index < requested.count ? requested[index] : 0
            let rhs = index < current.count ? current[index] : 0
            if lhs != rhs { return lhs > rhs }
        }
        return false
    }

    nonisolated private static func numericVersion(
        _ value: String
    ) -> [Int]? {
        var normalized = value.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        if normalized.lowercased().hasPrefix("v") {
            normalized.removeFirst()
        }
        let components = normalized.split(
            separator: ".",
            omittingEmptySubsequences: false
        )
        guard !components.isEmpty, components.count <= 8 else { return nil }
        var result: [Int] = []
        for component in components {
            guard !component.isEmpty,
                  component.allSatisfy(\.isNumber),
                  component.count <= 9,
                  let number = Int(component) else { return nil }
            result.append(number)
        }
        return result
    }

    nonisolated private static func restoreImportPublication(
        _ publication: ImportPublication,
        fileManager: FileManager
    ) throws {
        guard let backupURL = publication.backupURL else { return }
        try restoreManagedDirectory(
            destinationURL: publication.game.rootURL,
            backupURL: backupURL,
            fileManager: fileManager
        )
    }

    /// A termination immediately after an atomic replacement can leave its
    /// hidden recovery directory behind. Only prune it after a later scan has
    /// re-certified and persisted the matching UUID. Missing or invalid
    /// destinations deliberately retain their backup for manual recovery.
    nonisolated private static func pruneResolvedUpdateBackups(
        at importedGamesRootURL: URL,
        verifiedGames: [IOSImportedGame],
        fileManager: FileManager = .default
    ) {
        let verifiedAnilIDs = Set(
            verifiedGames.lazy
                .filter { $0.profile == .pokemonAnil }
                .map(\.id)
        )
        let verifiedIDs = Set(verifiedGames.map(\.id))
        guard !verifiedIDs.isEmpty,
              let items = try? fileManager.contentsOfDirectory(
                  at: importedGamesRootURL,
                  includingPropertiesForKeys: [
                      .isDirectoryKey,
                      .isSymbolicLinkKey,
                  ],
                  options: []
              ) else { return }

        for item in items {
            let isAnil = item.lastPathComponent.hasPrefix(pokemonAnilBackupPrefix)
            guard isAnil || item.lastPathComponent.hasPrefix(updateBackupPrefix) else { continue }
            let prefix = isAnil ? pokemonAnilBackupPrefix : updateBackupPrefix
            let suffix = item.lastPathComponent.dropFirst(prefix.count)
            guard suffix.count > 36,
                  suffix[suffix.index(suffix.startIndex, offsetBy: 36)] == "-",
                  let gameID = UUID(uuidString: String(suffix.prefix(36))),
                  (isAnil ? verifiedAnilIDs : verifiedIDs).contains(gameID),
                  let values = try? item.resourceValues(forKeys: [
                      .isDirectoryKey,
                      .isSymbolicLinkKey,
                  ]),
                  values.isDirectory == true,
                  values.isSymbolicLink != true,
                  isSafeDirectory(
                      item,
                      directlyBelow: importedGamesRootURL
                  ) else { continue }
            try? fileManager.removeItem(at: item)
        }
    }

    nonisolated private static func restoreManagedDirectory(
        destinationURL: URL,
        backupURL: URL,
        fileManager: FileManager
    ) throws {
        guard fileManager.fileExists(atPath: backupURL.path) else {
            throw IOSImportedGameLibraryError
                .pokemonAnilUpdateRollbackFailed(backupURL)
        }
        if fileManager.fileExists(atPath: destinationURL.path) {
            _ = try fileManager.replaceItemAt(
                destinationURL,
                withItemAt: backupURL,
                backupItemName: nil,
                options: []
            )
        } else {
            try fileManager.moveItem(at: backupURL, to: destinationURL)
        }
    }

    /// Hashing every installed game of the same engine read gigabytes on a
    /// full library (and closed FGplay on iPhone right after a big ZIP was
    /// extracted). The file count and total size are compared first; only a
    /// game that matches them is hashed.
    nonisolated private static func duplicateGameURL(
        in importedGamesRootURL: URL,
        matching identity: GameContentIdentity,
        signature: GameContentIdentity.InventorySignature?,
        fileManager: FileManager
    ) -> URL? {
        let candidates = (try? fileManager.contentsOfDirectory(
            at: importedGamesRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        for candidateURL in candidates {
            let isDuplicate = autoreleasepool { () -> Bool in
                guard (try? candidateURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                      let detected = try? EngineDetector.detectGame(in: candidateURL),
                      detected.engine == identity.engine else { return false }
                return identity.matchesContent(
                    ofGameAt: detected.rootURL,
                    signature: signature,
                    fileManager: fileManager
                )
            }
            if isDuplicate { return candidateURL }
        }
        return nil
    }

    nonisolated private static func relativeGamePath(_ gameURL: URL, below containerURL: URL) throws -> String? {
        let game = gameURL.standardizedFileURL.path
        let container = containerURL.standardizedFileURL.path
        if game == container { return nil }
        guard game.hasPrefix(container + "/") else {
            throw IOSImportedGameLibraryError.libraryManifestInvalid("la carpeta del juego sale de su instalación.")
        }
        let relative = String(game.dropFirst(container.count + 1))
        guard isSafeManifestRelativePath(relative), relative.split(separator: "/").count <= 4 else {
            throw IOSImportedGameLibraryError.libraryManifestInvalid("la ruta interna del juego no es válida.")
        }
        return relative
    }

    nonisolated private static func rebase(_ url: URL?, from oldRoot: URL, to newRoot: URL) -> URL? {
        guard let url else { return nil }
        let oldPath = oldRoot.standardizedFileURL.path
        let itemPath = url.standardizedFileURL.path
        guard itemPath == oldPath || itemPath.hasPrefix(oldPath + "/") else { return nil }
        let relative = String(itemPath.dropFirst(oldPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return relative.isEmpty ? newRoot.standardizedFileURL : newRoot.appendingPathComponent(relative)
    }

    nonisolated private static func scanLibrary(
        at importedGamesRootURL: URL,
        artworkStorageRootURL: URL,
        maximumArtworkFileBytes: Int,
        gameStorageDocumentsURL: URL?,
        environment: [String: String]
    ) throws -> ScanResult {
        try Task.checkCancellation()
        let fileManager = FileManager.default
        var games: [IOSImportedGame] = []
        var issues: [IOSImportedGameIssue] = []
        // Keep durable UUID/save ownership separate from launch eligibility.
        // A temporarily invalid game must recover its existing saves when fixed.
        var manifestEntries: [ManifestEntry] = []
        let previousManifest: LibraryManifest
        let sourceManifestData: Data?
        switch loadManifest(at: importedGamesRootURL) {
        case .missing:
            previousManifest = .empty
            sourceManifestData = nil
        case .valid(let manifest, let data):
            previousManifest = manifest
            sourceManifestData = data
        case .invalid(let error, _):
            throw error
        }
        var previousEntries: [String: ManifestEntry] = [:]
        for entry in previousManifest.entries {
            previousEntries[entry.folderName] = entry
        }

        let directoryURLs: [URL]
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(
            atPath: importedGamesRootURL.path,
            isDirectory: &isDirectory
        ) {
            let rootValues = try importedGamesRootURL.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey
            ])
            guard isDirectory.boolValue,
                  rootValues.isDirectory == true,
                  rootValues.isSymbolicLink != true else {
                throw IOSImportedGameLibraryError.libraryManifestInvalid(
                    "la ruta de la biblioteca no es una carpeta segura."
                )
            }
            directoryURLs = try fileManager.contentsOfDirectory(
                at: importedGamesRootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        } else {
            directoryURLs = []
        }

        // A folder the library does not know may be a game it does: one renamed in the Files
        // app, or copied there again after removing it. It goes on with its own saves.
        let folderNames = Set(directoryURLs.map(\.lastPathComponent))
        var knownIDs = Set(previousManifest.entries.filter { folderNames.contains($0.folderName) }.map(\.id))
        var keptSaves = folderNames.isSubset(of: previousEntries.keys)
            ? [] : IOSGameStorageCoordinator.keptSaves(notIn: knownIDs, documentsURL: gameStorageDocumentsURL)

        // The known ones first: one of them may turn out to be another game.
        let sortedURLs = directoryURLs.sorted(by: fileNameSort)
        for candidateURL in sortedURLs.filter({ previousEntries[$0.lastPathComponent] != nil })
            + sortedURLs.filter({ previousEntries[$0.lastPathComponent] == nil }) {
            try Task.checkCancellation()
            var previousEntry = previousEntries[candidateURL.lastPathComponent]
            guard isSafeDirectory(candidateURL, directlyBelow: importedGamesRootURL) else {
                if let previousEntry { manifestEntries.append(previousEntry) }
                continue
            }
            func inspect(as entry: ManifestEntry?, id: UUID) -> Result<IOSImportedGame, IOSImportedGameIssue> {
                inspectGame(
                    at: candidateURL,
                    id: id,
                    lastPlayedAt: entry?.lastPlayedAt,
                    artwork: entry?.artwork,
                    legacyArtworkRelativePath: entry?.artworkRelativePath,
                    artworkStorageRootURL: artworkStorageRootURL,
                    maximumArtworkFileBytes: maximumArtworkFileBytes,
                    profileOverride: nil,
                    isFixture: false,
                    preparationRecord: entry?.preparationRecord
                )
            }
            var inspected = inspect(as: previousEntry, id: previousEntry?.id ?? UUID())
            if let entry = previousEntry, case .success(let game) = inspected,
               let owner = IOSGameStorageCoordinator.savesOwner(of: entry.id, documentsURL: gameStorageDocumentsURL),
               game.saves().owner.hasUnrelatedTitle(to: owner),
               let content = try? GameContentIdentity.compute(engine: game.engine, rootURL: game.gameDirectoryURL),
               content.digest != owner.contentDigest {
                // Another game was put in the Files app under this folder's name: the saves
                // wait for theirs, wherever it is now.
                previousEntry = nil
                knownIDs.remove(entry.id)
                keptSaves = IOSGameStorageCoordinator.keptSaves(notIn: knownIDs, documentsURL: gameStorageDocumentsURL)
                inspected = inspect(as: nil, id: UUID())
            }
            if previousEntry == nil, case .success(let game) = inspected,
               let kept = KeptSaves.best(for: game.saves().owner, in: keptSaves) {
                try IOSGameStorageCoordinator.handOverSaves(
                    of: kept.gameID,
                    profile: game.profile,
                    toCopyAt: game.gameDirectoryURL,
                    documentsURL: gameStorageDocumentsURL
                )
                keptSaves.removeAll { $0.gameID == kept.gameID }
                knownIDs.insert(kept.gameID)
                inspected = inspect(
                    as: previousManifest.entries.first { $0.id == kept.gameID }, id: kept.gameID
                )
            }
            switch inspected {
            case .success(let game):
                games.append(game)
                manifestEntries.append(ManifestEntry(game: game))
            case .failure(let issue):
                issues.append(issue)
                if let previousEntry { manifestEntries.append(previousEntry) }
            }
        }

        if let fixturePath = nonEmptyEnvironmentValue(
            environment[fixtureGamePathEnvironmentKey]
        ) {
            try Task.checkCancellation()
            let requestedFixtureURL = URL(
                fileURLWithPath: fixturePath,
                isDirectory: true
            ).standardizedFileURL
            // Reinstalling a development build can change the opaque data
            // container prefix while preserving Documents. Resolve a fixture
            // by its imported folder name when that happens so device tests do
            // not depend on a stale container UUID.
            let fixtureURL: URL
            if fileManager.fileExists(atPath: requestedFixtureURL.path) {
                fixtureURL = requestedFixtureURL
            } else {
                fixtureURL = importedGamesRootURL.appendingPathComponent(
                    requestedFixtureURL.lastPathComponent,
                    isDirectory: true
                ).standardizedFileURL
            }
            let profileOverride = environment[fixtureProfileEnvironmentKey]
                .flatMap(profileFromEnvironment(_:))

            // Keep the automation entry separate even when the fixture points
            // at a game that is already present in ImportedGames. The regular
            // entry remains the user's persistent library item; the duplicate
            // fixture identity is intentionally ephemeral and lets physical
            // launch tests open that exact game deterministically.
            switch inspectGame(
                at: fixtureURL,
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
                lastPlayedAt: nil,
                artwork: nil,
                legacyArtworkRelativePath: nil,
                artworkStorageRootURL: artworkStorageRootURL,
                maximumArtworkFileBytes: maximumArtworkFileBytes,
                profileOverride: profileOverride,
                isFixture: true
            ) {
            case .success(let fixture):
                games.append(fixture)
            case .failure(let issue):
                if !issues.contains(where: { $0.id == issue.id }) {
                    issues.append(issue)
                }
            }
        }

        if let countText = nonEmptyEnvironmentValue(
            environment[fixtureLibraryCountEnvironmentKey]
        ), let requestedCount = Int(countText) {
            try Task.checkCancellation()
            games = automationCatalogFixtures(
                count: max(0, min(requestedCount, 60)),
                rootURL: importedGamesRootURL
            )
            issues = []
        }

        games.sort {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        issues.sort {
            $0.folderName.localizedStandardCompare($1.folderName) == .orderedAscending
        }
        let manifest = LibraryManifest(
            schemaVersion: LibraryManifest.currentSchemaVersion,
            entries: manifestEntries
        )
        return ScanResult(
            games: games,
            issues: issues,
            manifest: manifest,
            sourceManifestData: sourceManifestData
        )
    }

    nonisolated private static func automationCatalogFixtures(
        count: Int,
        rootURL: URL
    ) -> [IOSImportedGame] {
        let profiles = GameRuntimeRecipe.allCases
        return (0..<count).compactMap { index in
            guard let id = UUID(uuidString: String(
                format: "00000000-0000-4000-8000-%012llx",
                Int64(index + 1)
            )) else { return nil }
            let profile = profiles[index % profiles.count]
            // Optional image fixtures live in the isolated UI-test library.
            // No game assets or user-library paths are needed for visual QA.
            let cover = rootURL.appendingPathComponent("Covers/\(index + 1).png")
            return IOSImportedGame(
                id: id,
                title: "Juego de prueba \(index + 1)",
                rootURL: rootURL.appendingPathComponent("Automation-\(index + 1)", isDirectory: true),
                profile: profile,
                engine: .rgssXP,
                version: "fixture",
                artworkURL: FileManager.default.fileExists(atPath: cover.path) ? cover : nil,
                lastPlayedAt: index.isMultiple(of: 3)
                    ? Date(timeIntervalSince1970: TimeInterval(1_700_000_000 + index))
                    : nil,
                isAutomationFixture: true
            )
        }
    }

    nonisolated private static func inspectGame(
        at rootURL: URL,
        id: UUID,
        lastPlayedAt: Date?,
        artwork: GameArtworkRecord?,
        legacyArtworkRelativePath: String?,
        artworkStorageRootURL: URL,
        maximumArtworkFileBytes: Int,
        profileOverride: GameRuntimeRecipe?,
        isFixture: Bool,
        preparationRecord: GamePreparationRecord? = nil
    ) -> Result<IOSImportedGame, IOSImportedGameIssue> {
        do {
            guard isSafeDirectory(rootURL) else {
                return .failure(IOSImportedGameIssue(
                    url: rootURL,
                    message: "La carpeta del juego no es una carpeta segura."
                ))
            }
            let detected = try EngineDetector.detectGame(in: rootURL)
            let gameRootURL = detected.rootURL
            let gameRelativePath = try relativeGamePath(gameRootURL, below: rootURL)
            guard detected.runtimeKind == .rgss || detected.runtimeKind == .gm8 else {
                return .failure(IOSImportedGameIssue(
                    url: rootURL,
                    message: "\(detected.engine.displayName) todavía no se puede jugar en iPhone y iPad."
                ))
            }
            let profile = try profileOverride ?? GamePreparationResolver.resolve(
                detected: detected, rootURL: gameRootURL
            )
            let appOwnedArtworkURL = validatedAppOwnedArtworkURL(
                record: artwork,
                gameID: id,
                artworkStorageRootURL: artworkStorageRootURL,
                maximumFileBytes: maximumArtworkFileBytes
            )
            let legacyArtworkURL = legacyArtworkRelativePath.flatMap {
                validatedRegularFile(
                    rootURL.appendingPathComponent($0, isDirectory: false),
                    below: rootURL,
                    maximumFileBytes: maximumArtworkFileBytes
                )
            }
            let detectedIconURL = detected.iconURL.flatMap {
                validatedRegularFile(
                    $0,
                    below: rootURL,
                    maximumFileBytes: maximumArtworkFileBytes
                )
            }
            // A manual selection remains authoritative even when its rendered
            // file is temporarily unavailable or corrupt. Only the explicit
            // restore action may transition it back to automatic.
            let retainedArtwork = artwork?.selection == .manual
                ? artwork
                : (appOwnedArtworkURL == nil ? nil : artwork)
            return .success(IOSImportedGame(
                id: id,
                title: GameDisplayNameStore.customName(for: id) ?? detected.title,
                ownTitle: detected.ownTitle,
                rootURL: rootURL.standardizedFileURL,
                gameRelativePath: gameRelativePath,
                profile: profile,
                engine: detected.engine,
                version: detected.version,
                artwork: retainedArtwork,
                artworkURL: appOwnedArtworkURL ?? legacyArtworkURL ?? detectedIconURL,
                lastPlayedAt: lastPlayedAt,
                isAutomationFixture: isFixture,
                // This receipt describes the initial durable import. Keep its
                // history even when redetection selects a different recipe;
                // applicability requires a freshly computed content identity.
                preparationRecord: preparationRecord
            ))
        } catch {
            return .failure(IOSImportedGameIssue(
                url: rootURL,
                message: error.localizedDescription
            ))
        }
    }

    nonisolated private static func certifiedProfile(
        for detected: DetectedGame,
        rootURL: URL
    ) -> GameRuntimeRecipe? {
        guard let recipe = try? GamePreparationResolver.resolve(detected: detected, rootURL: rootURL),
              recipe.knownProfile != nil else { return nil }
        return recipe
    }

    nonisolated private static func profileFromEnvironment(
        _ value: String
    ) -> GameRuntimeRecipe? {
        if let exact = GameRuntimeRecipe(rawValue: value) {
            return exact
        }
        let normalized = value
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            .lowercased()
            .filter(\.isLetter)
        return GameRuntimeRecipe.allCases.first {
            let raw = $0.rawValue.lowercased().filter(\.isLetter)
            let display = $0.displayName
                .folding(
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: Locale(identifier: "en_US_POSIX")
                )
                .lowercased()
                .filter(\.isLetter)
            return normalized == raw || normalized == display
        }
    }

    nonisolated private static func pathsOverlap(_ lhs: String, _ rhs: String) -> Bool {
        lhs == rhs || lhs.hasPrefix(rhs + "/") || rhs.hasPrefix(lhs + "/")
    }

    nonisolated private static func isSafeDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey
        ]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    nonisolated private static func isSafeDirectory(
        _ candidateURL: URL,
        directlyBelow rootURL: URL
    ) -> Bool {
        let root = rootURL.standardizedFileURL
        let candidate = candidateURL.standardizedFileURL
        guard isSafeDirectory(root),
              candidate.deletingLastPathComponent().path == root.path,
              isSafeDirectory(candidate) else { return false }
        let resolvedRootPath = root.resolvingSymlinksInPath().path
        let resolvedCandidatePath = candidate.resolvingSymlinksInPath().path
        return resolvedCandidatePath.hasPrefix(resolvedRootPath + "/")
    }

    nonisolated private static func validatedAppOwnedArtworkURL(
        record: GameArtworkRecord?,
        gameID: UUID,
        artworkStorageRootURL: URL,
        maximumFileBytes: Int
    ) -> URL? {
        guard let record,
              let coverURL = GameArtworkStore.coverURL(
                  for: record,
                  gameID: gameID,
                  storageRootURL: artworkStorageRootURL
              ) else { return nil }
        let gameDirectoryURL = artworkStorageRootURL.standardizedFileURL
            .appendingPathComponent(gameID.uuidString, isDirectory: true)
        guard isSafeDirectory(gameDirectoryURL, directlyBelow: artworkStorageRootURL),
              coverURL.standardizedFileURL.deletingLastPathComponent().path
                == gameDirectoryURL.standardizedFileURL.path else { return nil }
        return validatedRegularFile(
            coverURL,
            below: artworkStorageRootURL,
            maximumFileBytes: maximumFileBytes
        )
    }

    nonisolated private static func validatedRegularFile(
        _ candidateURL: URL,
        below rootURL: URL,
        maximumFileBytes: Int
    ) -> URL? {
        let root = rootURL.standardizedFileURL
        let candidate = candidateURL.standardizedFileURL
        let rootPath = root.path
        let candidatePath = candidate.path
        guard isSafeDirectory(root),
              candidatePath.hasPrefix(rootPath + "/") else { return nil }

        let relativePath = String(candidatePath.dropFirst(rootPath.count + 1))
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            return nil
        }

        var current = root
        for (index, component) in components.enumerated() {
            current.appendPathComponent(
                String(component),
                isDirectory: index < components.count - 1
            )
            guard let values = try? current.resourceValues(forKeys: [
                .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
            ]),
            values.isSymbolicLink != true else { return nil }
            if index < components.count - 1 {
                guard values.isDirectory == true else { return nil }
            } else {
                guard values.isRegularFile == true,
                      let fileSize = values.fileSize,
                      fileSize > 0,
                      fileSize <= max(1, maximumFileBytes) else { return nil }
            }
        }

        let resolvedRootPath = root.resolvingSymlinksInPath().path
        let resolvedCandidatePath = candidate.resolvingSymlinksInPath().path
        guard resolvedCandidatePath.hasPrefix(resolvedRootPath + "/"),
              FileManager.default.isReadableFile(atPath: candidate.path) else { return nil }
        return candidate
    }

    nonisolated private static func containsPermissionFailure(_ error: Error) -> Bool {
        var currentError = error as NSError
        let cocoaPermissionCodes = [
            CocoaError.Code.fileReadNoPermission.rawValue,
            CocoaError.Code.fileWriteNoPermission.rawValue,
        ]
        for _ in 0..<6 {
            if currentError.domain == NSCocoaErrorDomain,
               cocoaPermissionCodes.contains(currentError.code) {
                return true
            }
            if currentError.domain == NSPOSIXErrorDomain,
               currentError.code == 1 || currentError.code == 13 {
                return true
            }
            guard let underlyingError = currentError.userInfo[NSUnderlyingErrorKey] as? NSError else {
                return false
            }
            currentError = underlyingError
        }
        return false
    }

    /// Reads the archive under file coordination so a File Provider (iCloud
    /// Drive, network shares) downloads it before extraction starts.
    nonisolated private static func extractCoordinatedArchive(
        _ archiveURL: URL,
        to destinationURL: URL,
        progress: @escaping (GameArchiveExtractor.Progress) -> Void
    ) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error> = .failure(IOSCoordinatedDirectoryCopyError.coordinationDidNotRun)
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: archiveURL,
            options: [.withoutChanges],
            error: &coordinationError
        ) { readableURL in
            result = Result {
                // The index already tells when there is no game to play here;
                // unpacking gigabytes to find out would only make them wait.
                let summary = try GameArchiveSummary.read(readableURL)
                if let reason = summary.problem { throw GameArchiveError.nothingToPlay(reason) }
                if let engine = summary.engine,
                   let reason = unsupportedEngineReason(engine, title: summary.title) {
                    throw IOSImportedGameLibraryError.unsupportedGame(reason)
                }
                try GameArchiveExtractor.extract(readableURL, to: destinationURL, progress: progress)
            }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }

    /// Why a game of this engine cannot be added on iPhone and iPad, nil when
    /// it can.
    nonisolated static func unsupportedEngineReason(_ engine: EngineKind, title: String) -> String? {
        guard engine.runtimeKind != .rgss, engine.runtimeKind != .gm8 else { return nil }
        return "\(title) está hecho con \(engine.displayName). En iPhone y iPad FGplay juega RPG Maker XP, VX y VX Ace; \(engine.displayName) llegará más adelante."
    }

    nonisolated private static func sanitizedFolderName(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\0")
            .union(.newlines)
            .union(.controlCharacters)
        let sanitized = value
            .components(separatedBy: invalid)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            // A folder that starts with a dot is hidden: the library would not list it.
            .drop { $0 == "." || $0 == " " }
        return sanitized.isEmpty ? "Juego importado" : String(sanitized)
    }

    nonisolated private static func uniqueDestination(
        named baseName: String,
        in rootURL: URL,
        fileManager: FileManager
    ) -> URL {
        var suffix = 1
        var candidate = rootURL.appendingPathComponent(baseName, isDirectory: true)
        while fileManager.fileExists(atPath: candidate.path) {
            suffix += 1
            candidate = rootURL.appendingPathComponent(
                "\(baseName) \(suffix)",
                isDirectory: true
            )
        }
        return candidate
    }

    nonisolated private static func fileNameSort(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
    }

    nonisolated private static func nonEmptyEnvironmentValue(
        _ value: String?
    ) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    nonisolated private static func defaultArtworkStorageRootURL() -> URL {
        FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first?
            .appendingPathComponent("RPGMakerRunner", isDirectory: true)
            .appendingPathComponent("Artwork", isDirectory: true)
            ?? FileManager.default.temporaryDirectory
                .appendingPathComponent("RPGMakerRunner-Artwork", isDirectory: true)
    }

    nonisolated private static func cachedGames(
        from state: ManifestLoadState,
        at rootURL: URL,
        artworkStorageRootURL: URL,
        maximumArtworkFileBytes: Int
    ) -> [IOSImportedGame] {
        let manifest: LibraryManifest
        switch state {
        case .missing:
            return []
        case .valid(let loadedManifest, _):
            manifest = loadedManifest
        case .invalid(_, let recoverableManifest):
            guard let recoverableManifest else { return [] }
            manifest = recoverableManifest
        }

        return manifest.entries.compactMap { entry in
            let gameRootURL = rootURL.appendingPathComponent(
                entry.folderName,
                isDirectory: true
            )
            if FileManager.default.fileExists(atPath: gameRootURL.path),
               !isSafeDirectory(gameRootURL, directlyBelow: rootURL) {
                return nil
            }
            if let gamePath = entry.gameRelativePath {
                var cursor = gameRootURL
                for component in gamePath.split(separator: "/") {
                    let child = cursor.appendingPathComponent(String(component), isDirectory: true)
                    guard isSafeDirectory(child, directlyBelow: cursor) else { return nil }
                    cursor = child
                }
            }
            let appOwnedArtworkURL = validatedAppOwnedArtworkURL(
                record: entry.artwork,
                gameID: entry.id,
                artworkStorageRootURL: artworkStorageRootURL,
                maximumFileBytes: maximumArtworkFileBytes
            )
            let legacyArtworkURL = entry.artworkRelativePath.flatMap {
                validatedRegularFile(
                    gameRootURL.appendingPathComponent($0, isDirectory: false),
                    below: gameRootURL,
                    maximumFileBytes: maximumArtworkFileBytes
                )
            }
            let retainedArtwork = entry.artwork?.selection == .manual
                ? entry.artwork
                : (appOwnedArtworkURL == nil ? nil : entry.artwork)
            return IOSImportedGame(
                id: entry.id,
                title: entry.title,
                ownTitle: entry.ownTitle,
                rootURL: gameRootURL,
                gameRelativePath: entry.gameRelativePath,
                profile: entry.profile,
                engine: entry.engine,
                version: entry.version,
                artwork: retainedArtwork,
                artworkURL: appOwnedArtworkURL ?? legacyArtworkURL,
                lastPlayedAt: entry.lastPlayedAt,
                preparationRecord: entry.preparationRecord
            )
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    nonisolated private static func loadManifest(at rootURL: URL) -> ManifestLoadState {
        let url = rootURL.appendingPathComponent(LibraryManifest.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .missing
        }
        guard let values = try? url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
        ]),
        values.isRegularFile == true,
        values.isSymbolicLink != true,
        let fileSize = values.fileSize,
        fileSize > 0,
        fileSize <= LibraryManifest.maximumFileBytes else {
            return .invalid(
                .libraryManifestInvalid("no es un archivo regular seguro o supera el tamaño permitido."),
                recoverableManifest: nil
            )
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            return .invalid(
                .libraryManifestInvalid("no se ha podido leer (\(error.localizedDescription))."),
                recoverableManifest: nil
            )
        }
        let manifest: LibraryManifest
        do {
            manifest = try JSONDecoder().decode(LibraryManifest.self, from: data)
        } catch {
            return .invalid(
                .libraryManifestInvalid("el JSON está dañado o incompleto."),
                recoverableManifest: nil
            )
        }

        if let validationFailure = manifestValidationFailure(manifest) {
            return .invalid(
                .libraryManifestInvalid(validationFailure),
                recoverableManifest: nil
            )
        }
        guard manifest.schemaVersion >= LibraryManifest.minimumSupportedSchemaVersion,
              manifest.schemaVersion <= LibraryManifest.currentSchemaVersion else {
            let relation = manifest.schemaVersion > LibraryManifest.currentSchemaVersion
                ? "una versión futura"
                : "una versión no compatible"
            return .invalid(
                .libraryManifestInvalid(
                    "usa \(relation) del esquema (\(manifest.schemaVersion)) y esta app admite \(LibraryManifest.currentSchemaVersion)."
                ),
                // A structurally safe future manifest can still provide a
                // read-only first paint. Refresh remains blocked so its IDs
                // and bytes can never be replaced by this older app.
                recoverableManifest: manifest
            )
        }
        return .valid(manifest, sourceData: data)
    }

    nonisolated private static func manifestValidationFailure(
        _ manifest: LibraryManifest
    ) -> String? {
        var folderNames: Set<String> = []
        var identifiers: Set<UUID> = []
        for entry in manifest.entries {
            guard isSafeManifestPathComponent(entry.folderName) else {
                return "contiene un nombre de carpeta no válido."
            }
            // Exact names: "Axon" and "Axón" are two folders, so two games.
            guard folderNames.insert(entry.folderName).inserted else {
                return "contiene folderName duplicado (\(entry.folderName))."
            }
            guard identifiers.insert(entry.id).inserted else {
                return "contiene un UUID duplicado (\(entry.id.uuidString))."
            }
            if let gamePath = entry.gameRelativePath,
               !isSafeManifestRelativePath(gamePath) || gamePath.split(separator: "/").count > 4 {
                return "contiene una ruta interna de juego no válida."
            }
            if let artworkPath = entry.artworkRelativePath,
               !isSafeManifestRelativePath(artworkPath) {
                return "contiene una ruta de portada no válida."
            }
            if let artwork = entry.artwork {
                guard artwork.schemaVersion == GameArtworkRecord.currentSchemaVersion,
                      isSafeManifestPathComponent(artwork.coverFileName) else {
                    return "contiene metadatos de portada no válidos."
                }
            }
        }
        return nil
    }

    nonisolated private static func isSafeManifestPathComponent(_ value: String) -> Bool {
        !value.isEmpty
            && value != "."
            && value != ".."
            && !value.hasPrefix(".")
            && !value.contains("/")
            && URL(fileURLWithPath: value).lastPathComponent == value
    }

    nonisolated private static func isSafeManifestRelativePath(_ value: String) -> Bool {
        guard !value.isEmpty, !value.hasPrefix("/"), !value.contains("\\") else {
            return false
        }
        return value.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
        }
    }

    @discardableResult
    nonisolated private static func writeManifest(
        _ manifest: LibraryManifest,
        at rootURL: URL,
        replacing sourceData: Data?
    ) throws -> Data {
        // Never leave on disk what the next launch would refuse to read.
        if let reason = manifestValidationFailure(manifest) {
            throw IOSImportedGameLibraryError.libraryManifestInvalid(reason)
        }
        let manifestURL = rootURL.appendingPathComponent(LibraryManifest.fileName)
        let currentData: Data?
        if FileManager.default.fileExists(atPath: manifestURL.path) {
            let values = try manifestURL.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
            ])
            guard values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  let fileSize = values.fileSize,
                  fileSize > 0,
                  fileSize <= LibraryManifest.maximumFileBytes else {
                throw IOSImportedGameLibraryError.libraryManifestInvalid(
                    "no es un archivo regular seguro o supera el tamaño permitido."
                )
            }
            currentData = try Data(contentsOf: manifestURL, options: [.mappedIfSafe])
        } else {
            currentData = nil
        }
        guard currentData == sourceData else {
            throw IOSImportedGameLibraryError.libraryManifestInvalid(
                "ha cambiado durante la exploración."
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(manifest)
        guard data.count <= LibraryManifest.maximumFileBytes else {
            throw IOSImportedGameLibraryError.libraryManifestInvalid("el manifiesto resultante supera el tamaño permitido.")
        }
        try IOSStorageCoordinator.writeIfChanged(
            data,
            to: manifestURL
        )
        return data
    }

    private enum ManifestLoadState: Sendable {
        case missing
        case valid(LibraryManifest, sourceData: Data)
        case invalid(
            IOSImportedGameLibraryError,
            recoverableManifest: LibraryManifest?
        )

        var error: IOSImportedGameLibraryError? {
            if case .invalid(let error, _) = self {
                return error
            }
            return nil
        }
    }

    private struct LibraryManifest: Codable, Sendable {
        static let minimumSupportedSchemaVersion = 1
        static let currentSchemaVersion = 2
        static let fileName = ".rpgmr-library.json"
        static let maximumFileBytes = 4 * 1_024 * 1_024
        static let empty = LibraryManifest(
            schemaVersion: currentSchemaVersion,
            entries: []
        )

        let schemaVersion: Int
        let entries: [ManifestEntry]
    }

    private struct ManifestEntry: Codable, Sendable {
        let id: UUID
        let folderName: String
        let gameRelativePath: String?
        let title: String
        /// Only for games the player renamed.
        let ownTitle: String?
        let profile: GameRuntimeRecipe
        let engine: EngineKind
        let version: String?
        let artwork: GameArtworkRecord?
        let artworkRelativePath: String?
        let lastPlayedAt: Date?
        let preparationRecord: GamePreparationRecord?

        init(game: IOSImportedGame) {
            id = game.id
            folderName = game.rootURL.lastPathComponent
            gameRelativePath = game.gameRelativePath
            title = game.title
            ownTitle = game.ownTitle == game.title ? nil : game.ownTitle
            profile = game.profile
            engine = game.engine
            version = game.version
            artwork = game.artwork
            lastPlayedAt = game.lastPlayedAt
            preparationRecord = game.preparationRecord
            if game.artwork == nil, let artworkURL = game.artworkURL {
                let rootPath = game.rootURL.standardizedFileURL.path
                let artworkPath = artworkURL.standardizedFileURL.path
                artworkRelativePath = artworkPath.hasPrefix(rootPath + "/")
                    ? String(artworkPath.dropFirst(rootPath.count + 1))
                    : nil
            } else {
                artworkRelativePath = nil
            }
        }

        private init(
            id: UUID,
            folderName: String,
            gameRelativePath: String?,
            title: String,
            ownTitle: String?,
            profile: GameRuntimeRecipe,
            engine: EngineKind,
            version: String?,
            artwork: GameArtworkRecord?,
            artworkRelativePath: String?,
            lastPlayedAt: Date?,
            preparationRecord: GamePreparationRecord?
        ) {
            self.id = id
            self.folderName = folderName
            self.gameRelativePath = gameRelativePath
            self.title = title
            self.ownTitle = ownTitle
            self.profile = profile
            self.engine = engine
            self.version = version
            self.artwork = artwork
            self.artworkRelativePath = artworkRelativePath
            self.lastPlayedAt = lastPlayedAt
            self.preparationRecord = preparationRecord
        }

        func recordingLaunch(at date: Date) -> Self {
            Self(
                id: id,
                folderName: folderName,
                gameRelativePath: gameRelativePath,
                title: title,
                ownTitle: ownTitle,
                profile: profile,
                engine: engine,
                version: version,
                artwork: artwork,
                artworkRelativePath: artworkRelativePath,
                lastPlayedAt: date,
                preparationRecord: preparationRecord
            )
        }

        func recordingArtwork(_ artwork: GameArtworkRecord) -> Self {
            Self(
                id: id,
                folderName: folderName,
                gameRelativePath: gameRelativePath,
                title: title,
                ownTitle: ownTitle,
                profile: profile,
                engine: engine,
                version: version,
                artwork: artwork,
                artworkRelativePath: nil,
                lastPlayedAt: lastPlayedAt,
                preparationRecord: preparationRecord
            )
        }

        func restoringArtwork(from previous: Self) -> Self {
            Self(
                id: id,
                folderName: folderName,
                gameRelativePath: gameRelativePath,
                title: title,
                ownTitle: ownTitle,
                profile: profile,
                engine: engine,
                version: version,
                artwork: previous.artwork,
                artworkRelativePath: previous.artworkRelativePath,
                lastPlayedAt: lastPlayedAt,
                preparationRecord: preparationRecord
            )
        }
    }

    private struct ScanResult: Sendable {
        let games: [IOSImportedGame]
        let issues: [IOSImportedGameIssue]
        let manifest: LibraryManifest
        let sourceManifestData: Data?
    }
}


extension IOSImportedGame {
    /// The same game shown under another name.
    func withTitle(_ newTitle: String) -> IOSImportedGame {
        IOSImportedGame(
            id: id,
            title: newTitle,
            ownTitle: ownTitle,
            rootURL: rootURL,
            gameRelativePath: gameRelativePath,
            profile: profile,
            engine: engine,
            version: version,
            artwork: artwork,
            artworkURL: artworkURL,
            lastPlayedAt: lastPlayedAt,
            isAutomationFixture: isAutomationFixture,
            preparationRecord: preparationRecord
        )
    }
}

// MARK: - Games dropped in with the Files app

/// The Files app shows Documents/ImportedGames, so people copy games straight
/// into it. Folders only need a rescan (refresh() lists every folder there);
/// .zip, .rar and .7z files are imported exactly like the "+" button does,
/// with its progress panel, and removed once the game is extracted, verified
/// and published.
extension IOSImportedGameLibrary {
    nonisolated static let failedDroppedZIPsDefaultsKey = "fgplay.droppedZIPs.failed"

    /// Starts watching ImportedGames for changes made from outside the app.
    /// Safe to call repeatedly.
    func startWatchingForDroppedGames() {
        guard droppedGamesWatcher == nil else { return }
        droppedGamesSnapshot = visibleEntryNames()
        let descriptor = open(importedGamesRootURL.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleDroppedGamesCheck() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        droppedGamesWatcher = source
    }

    /// Runs `adoptDroppedGames` only when ImportedGames changed since the
    /// last look (coming back from the Files app, or a watcher event).
    func checkForDroppedGames() async {
        guard visibleEntryNames() != droppedGamesSnapshot ||
              !droppedZIPs().isEmpty else { return }
        await adoptDroppedGames()
    }

    /// Picks up anything new in ImportedGames: rescans for folders (unless
    /// the caller just did) and imports complete ZIPs, one at a time. Never
    /// runs during a game.
    func adoptDroppedGames(rescan: Bool = true) async {
        guard !isAdoptingDroppedGames, !isImporting,
              activityPhase == .libraryVisible || activityPhase == .detailVisible else { return }
        isAdoptingDroppedGames = true
        defer {
            isAdoptingDroppedGames = false
            droppedGamesSnapshot = visibleEntryNames()
        }
        restoreInterruptedDroppedZIPs()
        removeAbandonedImportStaging()
        if rescan { await refresh() }
        for zipURL in droppedZIPs() {
            guard !isImporting,
                  activityPhase == .libraryVisible || activityPhase == .detailVisible else { return }
            await adoptDroppedZIP(zipURL)
        }
    }

    /// A compressed game of ImportedGames opened by hand from the Files app:
    /// imported even if an earlier attempt failed.
    func adoptOpenedArchive(_ url: URL) async {
        let fingerprint = Self.droppedZIPFingerprint(url)
        let failed = UserDefaults.standard.stringArray(forKey: Self.failedDroppedZIPsDefaultsKey) ?? []
        UserDefaults.standard.set(failed.filter { $0 != fingerprint }, forKey: Self.failedDroppedZIPsDefaultsKey)
        await adoptDroppedGames()
    }

    private func scheduleDroppedGamesCheck() {
        droppedGamesDebounce?.cancel()
        droppedGamesDebounce = Task { @MainActor [weak self] in
            // A copy from Files arrives as a burst of changes; settle first.
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            // Our own imports and manifest commits touch only hidden entries,
            // so they do not trigger a rescan here.
            await self.checkForDroppedGames()
        }
    }

    private func visibleEntryNames() -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: importedGamesRootURL.path)) ?? []
        return Set(names.filter { !$0.hasPrefix(".") })
    }

    /// Where a dropped ZIP waits while it is imported. It must leave
    /// ImportedGames (the importer refuses sources inside the library) and a
    /// rename inside the app container is instant.
    private var droppedZIPHoldingURL: URL {
        (gameStorageApplicationSupportURL
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
            .appendingPathComponent("FGplayDroppedImports", isDirectory: true)
    }

    private func droppedZIPs() -> [URL] {
        let failed = Set(UserDefaults.standard.stringArray(forKey: Self.failedDroppedZIPsDefaultsKey) ?? [])
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: importedGamesRootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return urls
            .filter { GameArchiveFormat.isArchiveName($0) }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .filter { !failed.contains(Self.droppedZIPFingerprint($0)) }
            .filter { GameArchiveExtractor.isCompleteArchive($0) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func adoptDroppedZIP(_ zipURL: URL) async {
        let fileManager = FileManager.default
        let fingerprint = Self.droppedZIPFingerprint(zipURL)
        let holding = droppedZIPHoldingURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let held = holding.appendingPathComponent(zipURL.lastPathComponent)
        do {
            try fileManager.createDirectory(at: holding, withIntermediateDirectories: true)
            try fileManager.moveItem(at: zipURL, to: held)
        } catch {
            rmdir(holding.path)
            return
        }
        do {
            _ = try await importGame(from: held)
            // The game is extracted, CRC-checked and published: the ZIP is
            // now only a duplicate taking space.
            try? fileManager.removeItem(at: holding)
        } catch {
            // Leave it where the user put it and do not retry it on its own
            // (a cancelled, duplicate or unsupported ZIP would loop forever).
            let returned = returnHeldArchive(held)
            var failed = UserDefaults.standard.stringArray(forKey: Self.failedDroppedZIPsDefaultsKey) ?? []
            failed.append(returned.map(Self.droppedZIPFingerprint) ?? fingerprint)
            UserDefaults.standard.set(Array(failed.suffix(50)), forKey: Self.failedDroppedZIPsDefaultsKey)
        }
    }

    /// An import extracts into a hidden ImportedGames/.import-<UUID> folder
    /// and moves the game out when it is published; a successful or failed
    /// import removes the folder. One that is still there when no import is
    /// running belongs to an import the system interrupted (the app was
    /// closed), holds nothing the library uses, and can be a whole game's
    /// size: deleted in the background.
    private func removeAbandonedImportStaging() {
        guard !isImporting else { return }
        let fileManager = FileManager.default
        let abandoned = ((try? fileManager.contentsOfDirectory(atPath: importedGamesRootURL.path)) ?? [])
            .filter { name in
                name.hasPrefix(".import-") && UUID(uuidString: String(name.dropFirst(".import-".count))) != nil
            }
            .map { importedGamesRootURL.appendingPathComponent($0, isDirectory: true) }
        guard !abandoned.isEmpty else { return }
        Task.detached(priority: .utility) {
            for url in abandoned {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// A ZIP left in the holding folder by an interrupted import goes back to
    /// ImportedGames so it is tried again instead of silently disappearing.
    private func restoreInterruptedDroppedZIPs() {
        let fileManager = FileManager.default
        let holdingRoot = droppedZIPHoldingURL
        guard let batches = try? fileManager.contentsOfDirectory(
            at: holdingRoot, includingPropertiesForKeys: nil
        ) else { return }
        for batch in batches {
            let items = (try? fileManager.contentsOfDirectory(at: batch, includingPropertiesForKeys: nil)) ?? []
            for item in items { returnHeldArchive(item) }
            rmdir(batch.path)
        }
    }

    /// Moves an archive back to ImportedGames, beside whatever took its name
    /// meanwhile, and returns its new place. It can be the player's only copy:
    /// if it cannot be moved it stays held for the next time, and `rmdir`
    /// deletes its folder only once nothing is left inside.
    @discardableResult
    private func returnHeldArchive(_ held: URL) -> URL? {
        let fileManager = FileManager.default
        let name = held.deletingPathExtension().lastPathComponent
        var destination = importedGamesRootURL.appendingPathComponent(held.lastPathComponent)
        var suffix = 1
        while fileManager.fileExists(atPath: destination.path) {
            suffix += 1
            destination = importedGamesRootURL.appendingPathComponent("\(name) \(suffix)")
                .appendingPathExtension(held.pathExtension)
        }
        do {
            try fileManager.moveItem(at: held, to: destination)
        } catch {
            return nil
        }
        rmdir(held.deletingLastPathComponent().path)
        return destination
    }

    nonisolated static func droppedZIPFingerprint(_ url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values?.fileSize ?? -1
        let modified = Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        return "\(url.lastPathComponent)|\(size)|\(modified)"
    }
}
