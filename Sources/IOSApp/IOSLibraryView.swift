import IOSRuntimeKit
import ImageIO
import CoreTransferable
import OSLog
import PlayerCore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct IOSLibraryView: View {
    @ObservedObject var launchCoordinator: IOSLaunchCoordinator
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @EnvironmentObject private var performance: AppPerformancePreferencesStore
    @EnvironmentObject private var lifecycle: IOSPlatformLifecycleController
    @StateObject private var library = IOSImportedGameLibrary()
    @ObservedObject private var incomingGames = IncomingGameFiles.shared
    @State private var selectedGameID: UUID?
    @State private var isDocumentImporterPresented = false
    @State private var documentImportRequest = IOSDocumentImportRequest.gameFolder(
        preferredUpdateGameID: nil
    )
    @State private var pendingArtworkGameID: UUID?
    @State private var selectedArtworkPhoto: PhotosPickerItem?
    @State private var activeGame: IOSImportedGame?
    /// The settings over the library, or only their page of places.
    @State private var openedSettings: SettingsEntry?
    /// Someone with a background of their own has not heard of the places.
    @State private var tellsNewPlaces = false
    @State private var isShowingWelcome = false
    @AppStorage("fgplay.hasSeenWelcome") private var hasSeenWelcome = false
    @State private var fileImporterErrorMessage: String?
    /// The game whose page is on screen, over the library.
    @State private var presentedGameID: UUID?
    @State private var padLaunchingGameID: UUID?
    @State private var padLaunchTask: Task<Void, Never>?
    @State private var padLaunchGeneration: UUID?
    @State private var padArtworkTask: Task<Void, Never>?
    @State private var padArtworkGeneration: UUID?
    @State private var padArtworkGameID: UUID?
    @State private var librarySearchText = ""
    @StateObject private var artworkMemoryPressure = IOSArtworkMemoryPressureCoordinator.shared
    @State private var artworkMemoryPressureGeneration: UInt64 = 0
    @State private var artworkMemoryWarningCount = 0
    @State private var lastArtworkMemoryWarningAt: Date?
    @State private var artworkResumeTask: Task<Void, Never>?
    @State private var isApplicationInBackground = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum SettingsEntry: String, Identifiable {
        case home, places
        var id: String { rawValue }
    }

    private var isShowingSettings: Bool { openedSettings != nil }

    var body: some View {
        libraryAndPlayerShell
        .fileImporter(
            isPresented: $isDocumentImporterPresented,
            allowedContentTypes: documentImportRequest.allowedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            handleDocumentImportResult(result, request: documentImportRequest)
        }
        .fullScreenCover(item: $openedSettings) { entry in
            Group {
                switch entry {
                case .home: IOSSettingsHub(appearance: appearance, performance: performance)
                case .places: IOSSceneryScreen(store: appearance)
                }
            }
            .fgAppearance(appearance.preferences)
            .preferredColorScheme(appearance.preferences.colorScheme)
        }
        .fullScreenCover(isPresented: $isShowingWelcome) {
            IOSWelcomeView(
                onImport: {
                    // Let the cover finish dismissing before Files appears.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        // Unless a file opened with FGplay is already waiting.
                        if incomingGames.offer == nil { beginGameFolderImport() }
                    }
                },
                onDismiss: {
                    hasSeenWelcome = true
                    isShowingWelcome = false
                }
            )
        }
        .onAppear {
            // Automated runs (fixtures, UI tests) start straight in the library.
            let isAutomated = ProcessInfo.processInfo.environment.keys.contains {
                $0.hasPrefix("RPGMR_") || $0 == "XCTestConfigurationFilePath"
            }
            guard !isAutomated else { return }
            tellsNewPlaces = FGNewPlaces.isDue(for: appearance.preferences, hasSeenWelcome: hasSeenWelcome)
            if !hasSeenWelcome { isShowingWelcome = true }
        }
        .overlay(alignment: .bottom) {
            if library.isImporting {
                IOSGameImportProgressPanel(
                    progress: library.importProgress,
                    onCancel: library.cancelImport
                )
                .padding(16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(
            allowsInterfaceAnimations
                ? .easeInOut(duration: 0.2)
                : nil,
            value: library.isImporting
        )
        .overlay {
            IOSIncomingGameLayer(
                incoming: incomingGames,
                games: library.games,
                importedGamesRootURL: library.importedGamesRootURL,
                isPlaying: activeGame != nil,
                isBusy: library.isImporting || padLaunchingGameID != nil,
                onAccept: { url, gameID in
                    importGame(from: url, preferredUpdateGameID: selectedGameID, replacingGameID: gameID)
                },
                onOpenDropped: { url in Task { await library.adoptOpenedArchive(url) } }
            )
        }
        .overlay {
            // After whatever the library has in hand.
            if tellsNewPlaces, incomingGames.offer == nil, !library.isImporting, activeGame == nil, padLaunchingGameID == nil {
                IOSNewPlacesLayer(
                    onSee: { stopTellingNewPlaces(); openedSettings = .places },
                    onKeep: stopTellingNewPlaces
                )
                .transition(.opacity)
            }
        }
        .animation(allowsInterfaceAnimations ? .easeInOut(duration: 0.2) : nil, value: tellsNewPlaces)
        .fgOnChange(of: incomingGames.offer?.id) { _, offerID in
            // The question shows over the library, so nothing may cover it.
            if offerID != nil { openedSettings = nil }
        }
        .preferredColorScheme(appearance.preferences.colorScheme)
        .tint(appearance.preferences.resolvedAccent.color)
        .background {
            appearance.preferences.appBackground.ignoresSafeArea()
        }
        .alert(
            "No se ha añadido el juego",
            isPresented: Binding(
                get: { fileImporterErrorMessage != nil || library.lastErrorMessage != nil },
                set: {
                    if !$0 {
                        fileImporterErrorMessage = nil
                        library.clearLastError()
                    }
                }
            )
        ) {
            Button("Aceptar") {
                fileImporterErrorMessage = nil
                library.clearLastError()
            }
        } message: {
            Text(fileImporterErrorMessage ?? library.lastErrorMessage ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didReceiveMemoryWarningNotification
        )) { _ in
            purgeArtworkCache()
            IOSAppearanceImages.shared.releaseMemory()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didEnterBackgroundNotification
        )) { _ in
            // UIKit's notification is the authoritative cancellation edge.
            // SwiftUI's scene phase can transiently lag behind system UI and
            // UI-test activation changes.
            isApplicationInBackground = true
            cancelPendingPadLaunch()
            cancelPadArtworkOperation()
            library.setActivityPhase(.background)
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.willEnterForegroundNotification
        )) { _ in
            isApplicationInBackground = false
            synchronizeLibraryActivityPhase()
            resumeArtworkAfterMemoryPressure()
            // Back from the Files app: pick up games dropped in meanwhile.
            Task { await library.checkForDroppedGames() }
        }
        .fgValleySound(isPlaying: activeGame != nil || lifecycle.isGameplayActive || lifecycle.isEngineTeardownInProgress)
        .fgSound(.window, closing: .back, while: isShowingSettings || presentedGameID != nil || tellsNewPlaces)
        .fgSound(.notice, while: fileImporterErrorMessage != nil || library.lastErrorMessage != nil)
        .fgArrivalSound(library.games.map(\.id), isImporting: library.isImporting)
        .fgOnChange(of: isShowingSettings) { _, isShowing in
            if isShowing { cancelPendingPadLaunch() }
            synchronizeLibraryActivityPhase()
            if !isShowing { resumeArtworkAfterMemoryPressure() }
        }
        .fgOnChange(of: presentedGameID) { _, gameID in
            // Leaving a game's page while it opens is a way of saying no.
            if gameID == nil { cancelPendingPadLaunch() }
            synchronizeLibraryActivityPhase()
            if gameID == nil { resumeArtworkAfterMemoryPressure() }
        }
        .fgOnChange(of: library.games.map(\.id)) { _, gameIDs in
            if let presentedGameID, !gameIDs.contains(presentedGameID) { self.presentedGameID = nil }
            if let selectedGameID, !gameIDs.contains(selectedGameID) { self.selectedGameID = nil }
        }
        .fgOnChange(of: activeGame?.id) { _, _ in
            if activeGame != nil {
                cancelPadArtworkOperation()
            }
            synchronizeLibraryActivityPhase()
        }
        .fgOnChange(of: padLaunchingGameID) { _, _ in
            synchronizeLibraryActivityPhase()
        }
        .fgOnChange(of: lifecycle.applicationState, initial: true) { _, state in
            // SwiftUI's own scenePhase never changes in this UIKit-hosted app.
            // `.inactive` is also emitted for short-lived system UI changes
            // (for example, dismissing the search keyboard). Treat only a
            // real background transition as launch cancellation; otherwise a
            // valid Play tap can be discarded before the cover is mounted.
            if state == .background {
                cancelPendingPadLaunch()
                cancelPadArtworkOperation()
            } else if state == .active, launchCoordinator.phase == .ready {
                library.saveUpkeep.catchUp()
            }
            synchronizeLibraryActivityPhase()
        }
        .fgOnChange(of: selectedArtworkPhoto) { _, item in
            guard let item, let gameID = pendingArtworkGameID else { return }
            beginPadArtworkOperation(for: gameID) {
                do {
                    guard let transferred = try await item.loadTransferable(
                        type: IOSArtworkPhotoTransfer.self
                    ) else {
                        throw GameArtworkError.unsupportedImage
                    }
                    defer { try? FileManager.default.removeItem(at: transferred.url) }
                    try Task.checkCancellation()
                    await library.setManualArtwork(gameID: gameID, from: transferred.url)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    await library.reportArtworkPickerFailure(gameID: gameID, error: error)
                }
            }
        }
        .task {
            launchCoordinator.transition(to: .loadingManifest)
            await Task.yield()
            launchCoordinator.transition(to: .preparingLibrary)
            launchCoordinator.markLibraryInteractive()
            launchCoordinator.transition(to: .verifyingGames)
            await library.refresh()
#if DEBUG
            // Simulator checks of the landscape library (no hardware rotation).
            // "1" turns the interface landscape right, "left" the other way
            // (the camera housing then sits on the right).
            if let side = ProcessInfo.processInfo.environment["RPGMR_IOS_AUTOMATION_LANDSCAPE"],
               side == "1" || side == "left",
               let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
                let orientations: UIInterfaceOrientationMask = side == "left" ? .landscapeLeft : .landscapeRight
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { error in
                    print("RPGMR_AUTOMATION_LANDSCAPE_FAILED \(error.localizedDescription)")
                }
            }
            // Runs the real importer (detection + automatic preparation) on a
            // folder, so simulator tests cover the same path as the Files picker.
            if let importPath = ProcessInfo.processInfo.environment[
                "RPGMR_IOS_AUTOMATION_IMPORT_PATH"
            ] {
                let source = URL(fileURLWithPath: importPath, isDirectory: true)
                if !library.games.contains(where: { $0.title == source.lastPathComponent }) {
                    do {
                        _ = try await library.importGame(from: source)
                    } catch {
                        print("RPGMR_AUTOMATION_IMPORT_FAILED \(error.localizedDescription)")
                    }
                }
            }
#endif
            // Games copied into ImportedGames from the Files app.
            library.startWatchingForDroppedGames()
            await library.adoptDroppedGames(rescan: false)
            incomingGames.receiveLeftovers()
            launchCoordinator.transition(to: .ready)
            // Copies and uploads that a session cut short did not finish.
            library.saveUpkeep.catchUp()
            if library.shouldAutoLaunchRuntimeFixture,
               let fixture = library.games.first(where: \.isAutomationFixture) {
                open(fixture)
            } else if let automationProfileIdentifier,
                      let game = library.games.first(where: {
                          $0.profile.identifier == automationProfileIdentifier
                      }) {
                openGamePage(game.id)
                if shouldAutoPlayCertifiedGameForAutomation {
                    await Task.yield()
                    beginGameplay(game)
                }
            } else if shouldOpenFirstGameForAutomation,
                      let firstGame = library.games.first {
                openGamePage(firstGame.id)
            }
        }
        .task(id: performanceResolution.workload) {
            let workload = performanceResolution.workload
            await IOSGameArtworkCache.shared.configure(
                maximumConcurrentDecodes: workload.artworkMaximumConcurrentDecodes,
                maximumCount: workload.artworkMaximumCachedImages,
                maximumCost: workload.artworkMaximumDecodedBytes
            )
        }
    }

    private var libraryAndPlayerShell: some View {
        ZStack {
            libraryShell

            if let activeGame, activeGame.engine == .gameMaker8 {
                IOSGM8PlayerView(
                    game: activeGame,
                    onSuccessfulLaunch: {
                        guard !activeGame.isAutomationFixture else { return }
                        Task {
                            await library.recordSuccessfulLaunch(
                                gameID: activeGame.id
                            )
                        }
                    },
                    onDismissPlayer: dismissActiveGame
                )
                .id(activeGame.id)
                .zIndex(1)
            } else if let activeGame {
                IOSGamePlayerView(
                    game: activeGame,
                    onSuccessfulLaunch: {
                        guard !activeGame.isAutomationFixture else { return }
                        Task {
                            await library.recordSuccessfulLaunch(
                                gameID: activeGame.id
                            )
                        }
                    },
                    onDismissPlayer: dismissActiveGame,
                    onRequestRelaunch: { relaunchGame(activeGame.id) }
                )
                .id(activeGame.id)
                .zIndex(1)
            }
        }
    }

    @ViewBuilder
    private var libraryShell: some View {
        if activeGame != nil {
            // Keep the library, detail and artwork tree completely unmounted
            // while gameplay occupies the app-owned root controller.
            Color.black.ignoresSafeArea()
        } else {
            NavigationStack(path: gamePagePath) {
                IOSValleyLibraryScreen(
                    games: library.games,
                    scanIssues: library.scanIssues,
                    isRefreshing: library.isRefreshing,
                    isImporting: library.isImporting,
                    isEngineAvailable: !lifecycle.hasCompletedEngineSession,
                    launchingGameID: padLaunchingGameID,
                    artworkMaximumPixelSize: performanceResolution.workload.thumbnailMaximumPixelDimension,
                    artworkPrefetchCount: performanceResolution.workload.artworkPrefetchCount,
                    artworkState: library.artworkOperationState(for:),
                    searchText: $librarySearchText,
                    onOpen: openGamePage,
                    onContinue: playDirectly,
                    onImport: beginGameFolderImport,
                    onSettings: { openedSettings = .home },
                    onRefresh: { await library.refresh() },
                    onChooseArtwork: beginArtworkFileSelection(for:),
                    onRestoreAutomaticArtwork: restoreAutomaticArtwork,
                    onRescanArtwork: rescanArtwork
                )
                .navigationTitle("Biblioteca")
                // The valley carries the title and its buttons.
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: UUID.self) { gamePage(for: $0) }
            }
        }
    }

    /// The library at the root and, over it, at most one game's page.
    private var gamePagePath: Binding<[UUID]> {
        Binding(
            get: { presentedGameID.map { [$0] } ?? [] },
            set: { presentedGameID = $0.last }
        )
    }

    @ViewBuilder
    private func gamePage(for gameID: UUID) -> some View {
        if let game = library.games.first(where: { $0.id == gameID }) {
            IOSValleyGameScreen(
                game: game,
                isEngineAvailable: canLaunch(game),
                artworkMaximumPixelSize: performanceResolution.workload.thumbnailMaximumPixelDimension,
                artworkState: library.artworkOperationState(for: game.id),
                isLaunching: padLaunchingGameID == game.id,
                isArtworkSelectionPending: padArtworkGameID == game.id,
                artworkPhotoSelection: Binding(
                    get: { selectedArtworkPhoto },
                    set: { item in
                        if item != nil { pendingArtworkGameID = game.id }
                        selectedArtworkPhoto = item
                    }
                ),
                onPlay: {
                    guard canLaunch(game) else { return }
                    beginGameplay(game)
                },
                onBack: { presentedGameID = nil },
                onChooseArtworkFile: { beginArtworkFileSelection(for: game.id) },
                onRestoreAutomaticArtwork: { restoreAutomaticArtwork(game.id) },
                onRescanArtwork: { rescanArtwork(game.id) },
                onRename: { name in renameGame(game.id, to: name) },
                onDelete: { deletingSaves in removeGame(game.id, deletingSaves: deletingSaves) }
            )
        } else {
            FGUnavailableView(
                "El juego ya no está disponible",
                systemImage: "questionmark.folder",
                description: Text("Vuelve a la biblioteca y actualiza la lista.")
            )
        }
    }

    private func openGamePage(_ gameID: UUID) {
        IOSPerformanceTrace.mark("CardTapToDetail", message: gameID.uuidString)
        selectedGameID = gameID
        presentedGameID = gameID
    }

    private func restoreAutomaticArtwork(_ gameID: UUID) {
        beginPadArtworkOperation(for: gameID) {
            await library.restoreAutomaticArtwork(gameID: gameID)
        }
    }

    private func rescanArtwork(_ gameID: UUID) {
        beginPadArtworkOperation(for: gameID) {
            await library.rescanArtwork(gameID: gameID)
        }
    }

    private var performanceResolution: AppPerformanceResolution {
        performance.resolution(
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalSeverity: AppThermalSeverity(
                processInfoThermalState: ProcessInfo.processInfo.thermalState
            ),
            capabilityTier: currentIOSPerformanceCapabilityTier
        )
    }

    private var allowsInterfaceAnimations: Bool {
        performanceResolution.workload.allowsNonessentialInterfaceAnimations && !reduceMotion
    }

    private var shouldOpenFirstGameForAutomation: Bool {
#if DEBUG
        ProcessInfo.processInfo.environment[
            "RPGMR_IOS_AUTOMATION_OPEN_FIRST_LIBRARY_GAME"
        ] == "1"
#else
        false
#endif
    }

    private var automationProfileIdentifier: String? {
#if DEBUG
        ProcessInfo.processInfo.environment[
            "RPGMR_IOS_AUTOMATION_CERTIFIED_PROFILE"
        ]
#else
        nil
#endif
    }

    private var shouldAutoPlayCertifiedGameForAutomation: Bool {
#if DEBUG
        ProcessInfo.processInfo.environment[
            "RPGMR_IOS_AUTOMATION_CERTIFIED_GAME_AUTOPLAY"
        ] == "1"
#else
        false
#endif
    }

    private func beginArtworkFileSelection(for gameID: UUID) {
        pendingArtworkGameID = gameID
        documentImportRequest = .artwork(gameID)
        isDocumentImporterPresented = true
    }

    private func beginGameFolderImport() {
        documentImportRequest = .gameFolder(preferredUpdateGameID: selectedGameID)
        isDocumentImporterPresented = true
    }

    /// mkxp-z can run once per process; GameMaker games use their own runtime.
    private func canLaunch(_ game: IOSImportedGame) -> Bool {
        game.engine == .gameMaker8 || !lifecycle.hasCompletedEngineSession
    }

    private func beginGameplay(_ game: IOSImportedGame) {
        guard activeGame == nil,
              padLaunchingGameID == nil,
              isGameplaySelectionCurrent(game.id),
              padArtworkTask == nil,
              !library.isImporting,
              library.artworkOperationState(for: game.id)?.isWorking != true else { return }

        let tapToCoverSignpost = IOSPerformanceTrace.beginInterval(
            "PlayTapToCover",
            message: game.title
        )
        cancelPadArtworkOperation()
        padLaunchingGameID = game.id
        padLaunchTask?.cancel()
        let launchGeneration = UUID()
        padLaunchGeneration = launchGeneration
        padLaunchTask = Task { @MainActor in
            var didCompleteTapToCoverSignpost = false
            defer {
                if !didCompleteTapToCoverSignpost {
                    IOSPerformanceTrace.endInterval(
                        "PlayTapToCover",
                        identifier: tapToCoverSignpost,
                        message: "cancelled"
                    )
                }
                if padLaunchGeneration == launchGeneration {
                    if padLaunchingGameID == game.id {
                        padLaunchingGameID = nil
                    }
                    padLaunchGeneration = nil
                    padLaunchTask = nil
                    if activeGame?.id != game.id {
                        scheduleArtworkResume(after: .zero)
                    }
                }
            }
#if DEBUG
            if let delayText = ProcessInfo.processInfo.environment[
                "RPGMR_IOS_AUTOMATION_LAUNCH_DELAY_MS"
            ], let delayMilliseconds = Int(delayText), delayMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            }
#endif
            guard !Task.isCancelled else { return }
            await library.prepareForGameplayTransition()
            guard !Task.isCancelled,
                  padLaunchGeneration == launchGeneration,
                  padLaunchingGameID == game.id,
                  isGameplaySelectionCurrent(game.id) else { return }
            // The library goes away in a moment, covers and all: emptying them
            // now would only flash their stand-ins.
            artworkMemoryPressure.suppress(keepingShownCovers: true)
            _ = await IOSGameArtworkCache.shared.suspendForGameplay()
            guard !Task.isCancelled,
                  padLaunchGeneration == launchGeneration,
                  padLaunchingGameID == game.id,
                  isGameplaySelectionCurrent(game.id),
                  canLaunch(game) else { return }
            IOSPerformanceTrace.endInterval(
                "PlayTapToCover",
                identifier: tapToCoverSignpost,
                message: "cover-presented"
            )
            didCompleteTapToCoverSignpost = true
            open(game)
        }
    }

    private func open(_ game: IOSImportedGame) {
        if !game.isAutomationFixture { library.saveUpkeep.gameStarted(game.id) }
        activeGame = game
    }

    private func dismissActiveGame() {
        guard let game = activeGame else { return }
        activeGame = nil
        if !game.isAutomationFixture { library.saveUpkeep.gameEnded(game.id, isCopied: true) }
        padLaunchingGameID = nil
        synchronizeLibraryActivityPhase()
        resumeArtworkAfterMemoryPressure()
    }

    /// Opens a game again once the previous session has fully closed, used
    /// when FGplay retries a launch with an automatic correction.
    private func relaunchGame(_ gameID: UUID) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            playDirectly(gameID)
        }
    }

    private func renameGame(_ gameID: UUID, to name: String?) {
        Task { await library.renameGame(gameID: gameID, to: name) }
    }

    private func removeGame(_ gameID: UUID, deletingSaves: Bool) {
        guard activeGame == nil else { return }
        if presentedGameID == gameID { presentedGameID = nil }
        if selectedGameID == gameID { selectedGameID = nil }
        Task { await library.removeGame(gameID: gameID, deletingSaves: deletingSaves) }
    }

    /// Starts a game from outside its detail page ("Continuar", retries).
    private func playDirectly(_ gameID: UUID) {
        guard activeGame == nil,
              let game = library.games.first(where: { $0.id == gameID }),
              canLaunch(game) else { return }
        // Select it exactly as a tap would, so the launch guards accept it.
        selectedGameID = gameID
        beginGameplay(game)
    }

    private func cancelPendingPadLaunch() {
        padLaunchTask?.cancel()
        padLaunchTask = nil
        padLaunchGeneration = nil
        padLaunchingGameID = nil
        scheduleArtworkResume(after: .zero)
    }

    private func stopTellingNewPlaces() {
        FGNewPlaces.markAsTold()
        tellsNewPlaces = false
    }

    private func isGameplaySelectionCurrent(_ gameID: UUID) -> Bool {
        selectedGameID == gameID && !isShowingSettings
    }

    private func beginPadArtworkOperation(
        for gameID: UUID,
        _ operation: @escaping @MainActor () async -> Void
    ) {
        guard activeGame == nil,
              padLaunchingGameID == nil,
              !isApplicationInBackground else { return }
        cancelPadArtworkOperation()
        let generation = UUID()
        padArtworkGeneration = generation
        padArtworkGameID = gameID
        let task = Task { @MainActor in
            defer {
                if padArtworkGeneration == generation {
                    padArtworkGeneration = nil
                    padArtworkGameID = nil
                    padArtworkTask = nil
                }
            }
            await operation()
        }
        padArtworkTask = task
    }

    private func cancelPadArtworkOperation() {
        padArtworkTask?.cancel()
        padArtworkTask = nil
        padArtworkGeneration = nil
        padArtworkGameID = nil
        pendingArtworkGameID = nil
        selectedArtworkPhoto = nil
    }

    private func synchronizeLibraryActivityPhase() {
        let phase: IOSLibraryActivityPhase
        if isApplicationInBackground {
            phase = .background
        } else if activeGame != nil {
            phase = .gameplay
        } else if padLaunchingGameID != nil {
            phase = .launching
        } else if presentedGameID != nil || isShowingSettings {
            phase = .detailVisible
        } else {
            phase = .libraryVisible
        }
        library.setActivityPhase(phase)
    }

    private func handleDocumentImportResult(
        _ result: Result<[URL], Error>,
        request: IOSDocumentImportRequest
    ) {
        switch result {
        case .success(let urls):
            guard let sourceURL = urls.first else { return }
            switch request {
            case .gameFolder(let preferredUpdateGameID):
                if IncomingGameFiles.recognizes(sourceURL) {
                    incomingGames.receive([sourceURL], picked: true)
                } else {
                    importGame(from: sourceURL, preferredUpdateGameID: preferredUpdateGameID)
                }
            case .artwork(let gameID):
                beginPadArtworkOperation(for: gameID) {
                    guard !Task.isCancelled else { return }
                    await library.setManualArtwork(gameID: gameID, from: sourceURL)
                }
            }
        case .failure(let error):
            if case .artwork(let gameID) = request,
               pendingArtworkGameID == gameID {
                pendingArtworkGameID = nil
            }
            let cocoaError = error as NSError
            guard cocoaError.code != NSUserCancelledError else { return }
            switch request {
            case .gameFolder:
                fileImporterErrorMessage = error.localizedDescription
            case .artwork(let gameID):
                beginPadArtworkOperation(for: gameID) {
                    guard !Task.isCancelled else { return }
                    await library.reportArtworkPickerFailure(gameID: gameID, error: error)
                }
            }
        }
    }

    private func importGame(from sourceURL: URL, preferredUpdateGameID: UUID?, replacingGameID: UUID? = nil) {
        Task {
            // Only deletes the copy iOS made for the app, if there is one.
            defer { incomingGames.finish(sourceURL) }
            do {
                let imported = try await library.importGame(
                    from: sourceURL,
                    preferredUpdateGameID: preferredUpdateGameID,
                    replacingGameID: replacingGameID
                )
                openGamePage(imported.id)
                // The page opens straight away and the library, which looks for
                // covers on its own, stays behind it.
                await library.rescanArtwork(gameID: imported.id, force: false)
            } catch is CancellationError {
                return
            } catch {
                fileImporterErrorMessage = error.localizedDescription
            }
        }
    }

    private func purgeArtworkCache() {
        let now = Date()
        if let lastArtworkMemoryWarningAt,
           now.timeIntervalSince(lastArtworkMemoryWarningAt) > 60 {
            artworkMemoryWarningCount = 0
        }
        lastArtworkMemoryWarningAt = now
        artworkMemoryWarningCount += 1
        artworkMemoryPressureGeneration &+= 1
        artworkMemoryPressure.suppress()
        artworkResumeTask?.cancel()
        Task { @MainActor in
            await IOSGameArtworkCache.shared.removeAll()
        }
        let backoffSeconds = min(
            60,
            8 * (1 << min(max(artworkMemoryWarningCount - 1, 0), 3))
        )
        scheduleArtworkResume(after: .seconds(backoffSeconds))
    }

    private func resumeArtworkAfterMemoryPressure() {
        scheduleArtworkResume(after: .zero)
    }

    private func scheduleArtworkResume(after delay: Duration) {
        guard artworkMemoryPressure.isSuppressed else { return }
        artworkResumeTask?.cancel()
        let generation = artworkMemoryPressureGeneration
        artworkResumeTask = Task { @MainActor in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            await IOSGameArtworkCache.shared.waitUntilReady()
            guard generation == artworkMemoryPressureGeneration,
                  artworkMemoryPressure.isSuppressed,
                  activeGame == nil,
                  padLaunchingGameID == nil,
                  !isApplicationInBackground else { return }
            artworkMemoryPressure.resume()
            artworkResumeTask = nil
        }
    }
}

private enum IOSDocumentImportRequest {
    case gameFolder(preferredUpdateGameID: UUID?)
    case artwork(UUID)

    var allowedContentTypes: [UTType] {
        switch self {
        case .gameFolder: [.folder] + GameArchiveFormat.contentTypes + ConsoleGameFile.contentTypes
        case .artwork: [.image]
        }
    }
}

/// Covers already on screen, readable synchronously when a card is built.
/// NSCache is thread-safe and gives memory back on its own under pressure.
enum IOSArtworkMemoryMirror {
    // NSCache is internally synchronized.
    nonisolated(unsafe) private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 32
        return cache
    }()

    static func image(path: String, maximumPixelSize: Int) -> CGImage? {
        cache.object(forKey: key(path, maximumPixelSize))
    }

    static func store(_ image: CGImage, path: String, maximumPixelSize: Int) {
        cache.setObject(image, forKey: key(path, maximumPixelSize))
    }

    static func removeAll() {
        cache.removeAllObjects()
    }

    private static func key(_ path: String, _ size: Int) -> NSString {
        "\(size)|\(path)" as NSString
    }
}

@MainActor
private final class IOSArtworkMemoryPressureCoordinator: ObservableObject {
    static let shared = IOSArtworkMemoryPressureCoordinator()

    @Published private(set) var isSuppressed = false
    @Published private(set) var reloadGeneration: UInt64 = 0
    private(set) var keepsShownCovers = false

    private init() {}

    func suppress(keepingShownCovers: Bool = false) {
        keepsShownCovers = keepingShownCovers
        isSuppressed = true
    }

    func resume() {
        guard isSuppressed else { return }
        isSuppressed = false
        reloadGeneration &+= 1
    }
}

struct IOSGameArtworkView: View {
    let url: URL
    let maximumPixelSize: Int
    /// Shows the pixel-world stand-in until the cover is ready, instead of
    /// drawing it permanently underneath.
    var showsPlaceholder = false

    @State private var image: CGImage?
    @State private var displayedPath: String?
    /// Pixel size `image` was decoded at.
    @State private var displayedSize: Int?

    init(url: URL, maximumPixelSize: Int, showsPlaceholder: Bool = false) {
        self.url = url
        self.maximumPixelSize = maximumPixelSize
        self.showsPlaceholder = showsPlaceholder
        // A cover decoded before appears in the first frame, without a
        // placeholder flash when cards scroll back into view.
        let path = url.standardizedFileURL.path
        if let cached = IOSArtworkMemoryMirror.image(path: path, maximumPixelSize: maximumPixelSize) {
            _image = State(initialValue: cached)
            _displayedPath = State(initialValue: path)
            _displayedSize = State(initialValue: maximumPixelSize)
        }
    }

    @ObservedObject private var memoryPressure = IOSArtworkMemoryPressureCoordinator.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Request: Hashable {
        let path: String
        let maximumPixelSize: Int
        let reloadGeneration: UInt64
    }

    private var request: Request {
        Request(
            path: url.standardizedFileURL.path,
            maximumPixelSize: maximumPixelSize,
            reloadGeneration: memoryPressure.reloadGeneration
        )
    }

    var body: some View {
        // Keep a concrete node mounted while the asynchronous decode starts.
        // A conditional-only Group is an empty view when `image` is nil, so
        // SwiftUI may never attach its task and the cover remains in a
        // self-sustaining placeholder state even though the PNG is valid.
        ZStack {
            Color.clear
            if image == nil, showsPlaceholder {
                FGArtworkPlaceholder()
            }
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .accessibilityHidden(true)
        .task(id: request) {
            guard !memoryPressure.isSuppressed else { return }
            let requestedURL = url
            let requestedPixelSize = maximumPixelSize
            if displayedPath != request.path {
                image = nil
                displayedPath = request.path
            }
            // Already showing this cover at this size (from memory).
            if image != nil, displayedSize == requestedPixelSize { return }
            guard !Task.isCancelled else { return }
            let decoded = await IOSGameArtworkCache.shared.image(
                at: requestedURL,
                maximumPixelSize: requestedPixelSize
            )
            guard !Task.isCancelled, !memoryPressure.isSuppressed else { return }
            image = decoded
            displayedSize = requestedPixelSize
            if let decoded {
                IOSArtworkMemoryMirror.store(decoded, path: request.path, maximumPixelSize: requestedPixelSize)
            }
        }
        .fgOnChange(of: memoryPressure.isSuppressed) { _, isSuppressed in
            guard isSuppressed else { return }
            IOSArtworkMemoryMirror.removeAll()
            // New and already mounted cards now share the same central state,
            // so none can restart decoding until the coordinated cooldown ends.
            if !memoryPressure.keepsShownCovers { image = nil }
        }
    }
}

private struct IOSArtworkPhotoTransfer: Transferable, Sendable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let sourceURL = received.file
            let suffix = sourceURL.pathExtension.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            let destinationURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "RPGMR-Artwork-\(UUID().uuidString)",
                    isDirectory: false
                )
                .appendingPathExtension(suffix.isEmpty ? "image" : suffix)
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            return IOSArtworkPhotoTransfer(url: destinationURL)
        }
    }
}

private enum PendingSaveAction: Identifiable, Equatable {
    case restoreLocal(UUID)
    case deleteLocal(UUID)
    case restoreCloud(UUID)
    case deleteCloud(UUID)

    var id: String {
        switch self {
        case let .restoreLocal(id): "local-restore-\(id.uuidString)"
        case let .deleteLocal(id): "local-delete-\(id.uuidString)"
        case let .restoreCloud(id): "cloud-restore-\(id.uuidString)"
        case let .deleteCloud(id): "cloud-delete-\(id.uuidString)"
        }
    }

    var message: String {
        switch self {
        case .restoreLocal:
            "Antes de restaurar se creará automáticamente una copia de recuperación de la partida actual."
        case .deleteLocal:
            "Se eliminará solo esta copia del dispositivo. La partida actual no se modificará."
        case .restoreCloud:
            "La copia se descargará y verificará por completo antes de crear una recuperación local y sustituir la partida."
        case .deleteCloud:
            "Se eliminará solo esta copia cifrada. La partida actual del dispositivo no se modificará."
        }
    }

    var confirmationTitle: String {
        switch self {
        case .restoreLocal:
            "Restaurar y conservar recuperación"
        case .restoreCloud:
            "Restaurar desde iCloud"
        case .deleteLocal, .deleteCloud:
            "Eliminar definitivamente"
        }
    }

    func title(
        localBackups: [IOSSaveBackupMetadata],
        cloudSnapshots: [CloudKitSaveSyncRecord]
    ) -> String {
        switch self {
        case let .restoreLocal(id):
            let name = localBackups.first { $0.id == id }?.name ?? "esta copia"
            return "¿Restaurar \(name)?"
        case let .deleteLocal(id):
            let name = localBackups.first { $0.id == id }?.name ?? "esta copia"
            return "¿Eliminar \(name)?"
        case let .restoreCloud(id):
            guard cloudSnapshots.contains(where: { $0.id == id }) else {
                return "Esta copia ya no está disponible"
            }
            return "¿Restaurar esta partida desde iCloud?"
        case let .deleteCloud(id):
            guard cloudSnapshots.contains(where: { $0.id == id }) else {
                return "Esta copia ya no está disponible"
            }
            return "¿Eliminar esta copia de iCloud?"
        }
    }
}

private enum IOSSaveSyncDiagnostics {
    static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "RPGMakerRunnerIOS",
        category: "CloudSaveRestore"
    )
    static let signposter = OSSignposter(
        subsystem: Bundle.main.bundleIdentifier ?? "RPGMakerRunnerIOS",
        category: "CloudSaveRestore"
    )

    static func startMainActorPauseMonitor(operationID: UUID) -> Task<Void, Never> {
        Task.detached(priority: .utility) {
            let clock = ContinuousClock()
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    return
                }
                let scheduledAt = clock.now
                await MainActor.run {}
                let pause = scheduledAt.duration(to: clock.now)
                if pause > .milliseconds(100) {
                    logger.error(
                        "Main actor pause during cloud restore \(operationID.uuidString, privacy: .public): \(String(describing: pause), privacy: .public)"
                    )
                }
            }
        }
    }
}

struct IOSSaveBackupsView: View {
    let game: IOSImportedGame

    @Environment(\.dismiss) private var dismiss
    /// The hinge crosses this sheet when the phone is held like a book.
    @Environment(\.fgScreenShape) private var screenShape
    @EnvironmentObject private var lifecycle: IOSPlatformLifecycleController
    @AppStorage(CloudSaveSyncPreferences.automaticUploadKey)
    private var automaticCloudUpload = true
    @State private var store: IOSSaveBackupStore?
    @State private var saveRoot: URL?
    /// Where this game's copies go in iCloud, and other names earlier versions used.
    @State private var gameContentIdentity: GameContentIdentity?
    @State private var earlierIdentities: [GameContentIdentity] = []
    @State private var backups: [IOSSaveBackupMetadata] = []
    @State private var cloudSnapshots: [CloudKitSaveSyncRecord] = []
    @State private var cloudStatus: CloudSaveSyncStatus?
    @State private var editedNames: [UUID: String] = [:]
    @State private var pendingSaveAction: PendingSaveAction?
    @State private var isWorking = false
    @State private var cloudOperationStage: CloudSaveOperationStage?
    @State private var cloudOperationID: UUID?
    @State private var cloudRestoreTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var failedCloudRestoreSnapshotID: UUID?
    @State private var successMessage: String?
    private let restoreCoordinator = IOSCloudSaveRestoreCoordinator()

    private func restoreButton(_ backup: IOSSaveBackupMetadata, fullWidth: Bool = false) -> some View {
        Button {
            pendingSaveAction = .restoreLocal(backup.id)
        } label: {
            Label("Restaurar", systemImage: "arrow.counterclockwise")
                .fgText()
                .foregroundStyle(FG.ink)
                .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .buttonStyle(FGChipStyle(isSelected: true))
        .accessibilityLabel("Restaurar esta copia")
        .accessibilityIdentifier("save.local.restore.\(backup.id.uuidString)")
        .disabled(isWorking)
    }

    private func deleteButton(_ backup: IOSSaveBackupMetadata, fullWidth: Bool = false) -> some View {
        Button {
            pendingSaveAction = .deleteLocal(backup.id)
        } label: {
            Label("Eliminar", systemImage: "trash")
                .fgText()
                .foregroundStyle(FG.berryDeep)
                .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .buttonStyle(FGChipStyle(isSelected: false))
        .disabled(isWorking)
    }

    var body: some View {
        let hinge = screenShape.fold?.frame
        let windows = hinge.map { AnyLayout(FGPagesLayout(fold: $0, isHalfOpen: true, insets: EdgeInsets(), spacing: 22)) }
            ?? AnyLayout(VStackLayout(alignment: .leading, spacing: 22))
        // A plain header instead of a navigation bar: inside this sheet a
        // NavigationStack bar can be laid out with zero width.
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                // Beside the camera, or on a small phone, the short name
                // leaves the way out its room.
                ViewThatFits(in: .horizontal) {
                    PixelText("Copias de partida", size: .title, tone: .white)
                    PixelText("Copias", size: .title, tone: .white)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Copias de partida")
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Hecho") { dismiss() }
                    .fgText()
                    .foregroundStyle(FG.ink)
                    .buttonStyle(FGChipStyle(isSelected: true))
                    .fixedSize()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            ScrollView {
                windows {
                FGSection(
                    footer: "Cada copia guarda la última partida que guardaste dentro del juego; el progreso sin guardar no se incluye."
                ) {
                    FGButtonRow(
                        title: "Crear copia manual",
                        systemImage: "archivebox.fill",
                        tint: FG.sunDeep,
                        subtitle: "Guarda ahora mismo tu partida actual."
                    ) {
                        Task { await createManualBackup() }
                    }
                    .disabled(isWorking)
                }

                FGSection(
                    title: "iCloud",
                    footer: "Es opcional: la partida se cifra en el dispositivo y solo el paquete cifrado se guarda en la base privada de tu cuenta de iCloud. Se conservan como máximo las 8 copias más recientes de cada juego. Si al cerrar el juego no hay conexión, la subida queda pendiente hasta que la haya."
                ) {
                    FGToggleRow(
                        title: "Sincronizar al cerrar el juego",
                        systemImage: "icloud.fill",
                        tint: FG.sky,
                        isOn: $automaticCloudUpload
                    )
                    .disabled(
                        !CloudKitSaveSyncAvailability.hasRequiredEntitlements ||
                            game.saves().owner.cloudIdentity == nil
                    )
                    FGButtonRow(title: "Subir partida actual", systemImage: "icloud.and.arrow.up.fill", tint: FG.sky) {
                        Task { await uploadCloudSnapshot() }
                    }
                    .disabled(
                        isWorking || !CloudKitSaveSyncAvailability.hasRequiredEntitlements ||
                            saveRoot == nil || gameContentIdentity == nil
                    )
                    FGButtonRow(title: "Actualizar lista", systemImage: "arrow.clockwise.icloud.fill", tint: FG.grass) {
                        Task { await refreshCloudSnapshots(reportSuccess: true) }
                    }
                    .disabled(
                        isWorking || !CloudKitSaveSyncAvailability.hasRequiredEntitlements ||
                            gameContentIdentity == nil
                    )
                    if game.saves().owner.cloudIdentity == nil {
                        FGNote("Las partidas de este juego se guardan en este dispositivo. Para sincronizarlas con iCloud el juego necesita un título en su Game.ini.")
                    } else if !CloudKitSaveSyncAvailability.hasRequiredEntitlements {
                        FGNote("iCloud no está disponible en esta versión de la app.")
                    } else if let status = cloudStatus {
                        if status.isPending {
                            FGNote(status.lastErrorMessage ?? "La sincronización está pendiente.")
                        } else if let date = status.lastSuccessfulUploadAt {
                            FGNote("Última subida correcta: \(date.formatted(date: .abbreviated, time: .shortened))")
                        }
                    }
                    ForEach(cloudSnapshots) { snapshot in
                        IOSCloudSnapshotRow(
                            snapshot: snapshot,
                            isWorking: isWorking,
                            onRestore: {
                                pendingSaveAction = .restoreCloud(snapshot.id)
                            },
                            onDelete: {
                                pendingSaveAction = .deleteCloud(snapshot.id)
                            }
                        )
                    }
                }

                if backups.isEmpty, !isWorking {
                    FGSection(title: "Copias disponibles") {
                        FGRowLabel(
                            title: "Todavía no hay copias",
                            systemImage: "archivebox",
                            tint: FG.slate,
                            subtitle: "Guarda dentro del juego y crea aquí una copia manual, o espera a la próxima copia automática."
                        )
                        .padding(.vertical, 12)
                    }
                } else {
                    FGSection(title: "Copias disponibles") {
                        ForEach(backups) { backup in
                            VStack(alignment: .leading, spacing: 9) {
                                HStack {
                                    TextField(
                                        "Nombre",
                                        text: Binding(
                                            get: { editedNames[backup.id] ?? backup.name },
                                            set: { editedNames[backup.id] = $0 }
                                        )
                                    )
                                    .fgText(.body, bold: true)
                                    .foregroundStyle(FG.ink)
                                    .onSubmit {
                                        Task { await rename(backup) }
                                    }
                                    Button("Guardar nombre", systemImage: "checkmark.circle.fill") {
                                        Task { await rename(backup) }
                                    }
                                    .labelStyle(.iconOnly)
                                    .foregroundStyle(FG.grassDeep)
                                }
                                Text("\(backup.kind.displayName) · \(backup.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                    .fgText()
                                    .foregroundStyle(FG.ink.opacity(0.7))
                                Text("\(ByteCountFormatter.string(fromByteCount: backup.sizeInBytes, countStyle: .file)) · \(saveFileCount(backup.fileCount))")
                                    .fgText(.small)
                                    .foregroundStyle(FG.ink.opacity(0.6))
                                // On a narrow page they go one above the
                                // other before a word is cut in two.
                                ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 10) {
                                        restoreButton(backup)
                                        Spacer(minLength: 0)
                                        deleteButton(backup)
                                    }
                                    VStack(spacing: 8) {
                                        restoreButton(backup, fullWidth: true)
                                        deleteButton(backup, fullWidth: true)
                                    }
                                }
                            }
                            .padding(.vertical, 10)
                        }
                    }
                }
                }
                .padding(.horizontal, hinge == nil ? 16 : 0)
                .padding(.top, hinge == nil ? 0 : 10)
                .padding(.bottom, 36)
                .frame(maxWidth: hinge == nil ? 680 : .infinity)
                .frame(maxWidth: .infinity)
            }
            .overlay {
                if isWorking {
                    VStack(spacing: 12) {
                        ProgressView(
                            cloudOperationStage?.localizedTitle ?? "Verificando archivos…"
                        )
                        .tint(FG.ink)
                        .foregroundStyle(FG.ink)
                        if cloudOperationStage?.canCancelSafely == true {
                            Button("Cancelar operación", role: .cancel) {
                                cancelCloudRestore()
                            }
                            .buttonStyle(FGButtonStyle(kind: .secondary, fullWidth: false))
                            .accessibilityIdentifier("save.cloud.cancel")
                        }
                    }
                    .padding(18)
                    .background(FGPanelBackground(style: .paper))
                    .frame(maxWidth: hinge?.minX ?? .infinity)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background { FGHouseBackdrop() }
        .task { await load() }
        .alert(item: $pendingSaveAction) { action in
            Alert(
                title: Text(action.title(
                    localBackups: backups,
                    cloudSnapshots: cloudSnapshots
                )),
                message: Text(action.message),
                primaryButton: .destructive(Text(action.confirmationTitle)) {
                    executePendingSaveAction(action)
                },
                secondaryButton: .cancel(Text("Cancelar"))
            )
        }
        .alert("No se ha podido completar la operación", isPresented: Binding(
            get: { errorMessage != nil },
            set: {
                if !$0 {
                    errorMessage = nil
                    failedCloudRestoreSnapshotID = nil
                }
            }
        )) {
            if let snapshotID = failedCloudRestoreSnapshotID {
                Button("Reintentar") {
                    errorMessage = nil
                    failedCloudRestoreSnapshotID = nil
                    startCloudRestore(snapshotID: snapshotID)
                }
            }
            Button("Aceptar", role: .cancel) {
                errorMessage = nil
                failedCloudRestoreSnapshotID = nil
            }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("Operación completada", isPresented: Binding(
            get: { successMessage != nil },
            set: { if !$0 { successMessage = nil } }
        )) {
            Button("Aceptar") { successMessage = nil }
        } message: {
            Text(successMessage ?? "")
        }
        .fgOnChange(of: lifecycle.applicationState) { _, state in
            guard state == .background else { return }
            cancelCloudRestore()
        }
        .onDisappear {
            cancelCloudRestore()
        }
    }

    private func load() async {
        isWorking = true
        defer { isWorking = false }
        do {
            let saves = game.saves()
            let roots = try saves.prepareFolders()
            let resolvedStore = saves.backupStore()
            store = resolvedStore
            saveRoot = roots.userDataURL
            do {
                try await Task.detached(priority: .userInitiated) { _ = try saves.bringTogether() }.value
            } catch {
                // The copies there are can still be restored.
                errorMessage = error.localizedDescription
            }
            // Generic recipes configure many unrelated games: their namespace
            // comes from the game's own title, never from the shared recipe.
            gameContentIdentity = saves.owner.cloudIdentity
            // Until build 37 it came from the name the player gave the game.
            earlierIdentities = [
                SaveOwner(title: game.title, engine: game.engine, recipe: game.profile, content: nil).cloudIdentity
            ].compactMap { $0 }.filter { $0 != gameContentIdentity }
            cloudStatus = gameContentIdentity.flatMap { CloudSaveSyncStatusStore.status(for: $0) }
            backups = try await resolvedStore.list()
            editedNames = Dictionary(uniqueKeysWithValues: backups.map { ($0.id, $0.name) })
#if DEBUG
            if let gameContentIdentity,
               let automationCount = ProcessInfo.processInfo.environment[
                "RPGMR_IOS_AUTOMATION_CLOUD_SNAPSHOT_COUNT"
               ].flatMap(Int.init),
               automationCount > 0 {
                cloudSnapshots = (0..<automationCount).map { index in
                    CloudKitSaveSyncRecord(
                        id: UUID(
                            uuidString: String(
                                format: "00000000-0000-0000-0000-%012d",
                                index + 1
                            )
                        )!,
                        createdAt: Date(timeIntervalSince1970: 1_800_000_000 - Double(index)),
                        byteCount: 260 * 1_024,
                        sha256: String(repeating: "a", count: 64),
                        gameIdentity: gameContentIdentity
                    )
                }
                return
            }
#endif
            await refreshCloudSnapshots(reportSuccess: false)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createManualBackup() async {
        guard let store else { return }
        await perform {
            _ = try await store.create(kind: .manual)
            successMessage = "La copia manual se ha verificado y guardado."
        }
    }

    private func rename(_ backup: IOSSaveBackupMetadata) async {
        guard let store else { return }
        await perform {
            _ = try await store.rename(id: backup.id, to: editedNames[backup.id] ?? backup.name)
        }
    }

    private func delete(_ backup: IOSSaveBackupMetadata) async {
        guard let store else { return }
        await perform {
            try await store.delete(id: backup.id)
        }
    }

    private func restore(_ backup: IOSSaveBackupMetadata) async {
        guard let store else { return }
        await perform {
            _ = try await store.restore(id: backup.id)
            successMessage = "La partida se ha restaurado y se ha conservado una copia de recuperación."
        }
    }

    private func executePendingSaveAction(_ action: PendingSaveAction) {
        guard !isWorking else { return }
        pendingSaveAction = nil
        switch action {
        case let .restoreLocal(id):
            guard let backup = backups.first(where: { $0.id == id }) else {
                errorMessage = "La copia local ya no está disponible. Actualiza la lista."
                return
            }
            Task { await restore(backup) }
        case let .deleteLocal(id):
            guard let backup = backups.first(where: { $0.id == id }) else {
                errorMessage = "La copia local ya no está disponible. Actualiza la lista."
                return
            }
            Task { await delete(backup) }
        case let .restoreCloud(id):
            startCloudRestore(snapshotID: id)
        case let .deleteCloud(id):
            guard let snapshot = cloudSnapshots.first(where: { $0.id == id }) else {
                errorMessage = "La copia de iCloud ya no está disponible. Actualiza la lista."
                return
            }
            Task { await deleteCloudSnapshot(snapshot) }
        }
    }

    private func uploadCloudSnapshot() async {
        guard let saveRoot, let gameContentIdentity else { return }
        await perform(presentCloudErrors: true, refreshLocalBackups: false) {
            // The view is only reachable while the game runtime is stopped.
            // Reconcile again immediately before capture so a newer sidecar
            // delivered through Files cannot make a manual upload stale.
            let saves = game.saves()
            try await Task.detached(priority: .userInitiated) { _ = try saves.bringTogether() }.value
            let client = try CloudKitSaveSyncClient()
            let fileCount: Int
            do {
                let outcome = try await CloudSaveOperationExecutor.run(
                    policy: .mutationDefault
                ) {
                    try await SaveUploader().upload(
                        gameID: saves.gameID,
                        savesDirectory: saveRoot,
                        identity: gameContentIdentity,
                        recipe: saves.profile,
                        isRequested: true,
                        using: client
                    )
                }
                guard case .uploaded(let files) = outcome else { throw SaveSyncError.noSaveFiles }
                fileCount = files
            } catch {
                CloudSaveSyncStatusStore.recordFailure(error, for: gameContentIdentity)
                cloudStatus = CloudSaveSyncStatusStore.status(for: gameContentIdentity)
                throw error
            }
            CloudSaveSyncStatusStore.recordSuccess(for: gameContentIdentity)
            cloudStatus = CloudSaveSyncStatusStore.status(for: gameContentIdentity)
            successMessage = "La partida se ha cifrado y sincronizado (\(saveFileCount(fileCount)))."
            do {
                cloudSnapshots = try await listCloudSnapshots(with: client)
            } catch {
                successMessage = "La partida se subió correctamente. No se pudo refrescar la lista todavía: \(CloudSaveSyncErrorPresenter.localizedDescription(for: error))"
            }
        }
    }

    private func listCloudSnapshots(with client: CloudKitSaveSyncClient) async throws -> [CloudKitSaveSyncRecord] {
        let identities = [gameContentIdentity].compactMap { $0 } + earlierIdentities
        return try await CloudSaveOperationExecutor.run {
            var found: [CloudKitSaveSyncRecord] = []
            for identity in identities {
                found += try await client.listSnapshots(matching: identity)
            }
            return found.sorted { $0.createdAt > $1.createdAt }
        }
    }

    private func isOfThisGame(_ snapshot: CloudKitSaveSyncRecord) -> Bool {
        snapshot.gameIdentity == gameContentIdentity || earlierIdentities.contains(snapshot.gameIdentity)
    }

    private func refreshCloudSnapshots(reportSuccess: Bool) async {
        guard gameContentIdentity != nil else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let client = try CloudKitSaveSyncClient()
            cloudSnapshots = try await listCloudSnapshots(with: client)
            if reportSuccess {
                successMessage = cloudSnapshots.isEmpty
                    ? "No hay partidas de este juego en iCloud."
                    : "La lista de iCloud está actualizada."
            }
        } catch {
            if reportSuccess {
                errorMessage = CloudSaveSyncErrorPresenter.localizedDescription(for: error)
            }
        }
    }

    private func startCloudRestore(snapshotID: UUID) {
        guard cloudRestoreTask == nil, !isWorking else { return }
        isWorking = true
        errorMessage = nil
        failedCloudRestoreSnapshotID = nil
        successMessage = nil
        let operationID = UUID()
        cloudOperationID = operationID
        cloudOperationStage = .preparing
        cloudRestoreTask = Task {
            await restoreCloudSnapshot(snapshotID: snapshotID, operationID: operationID)
        }
    }

    private func restoreCloudSnapshot(snapshotID: UUID, operationID: UUID) async {
        let signpostID = IOSSaveSyncDiagnostics.signposter.makeSignpostID()
        let interval = IOSSaveSyncDiagnostics.signposter.beginInterval(
            "CloudSaveRestore",
            id: signpostID
        )
        let pauseMonitor = IOSSaveSyncDiagnostics.startMainActorPauseMonitor(
            operationID: operationID
        )
        let startedAt = ContinuousClock.now
        var recoveryBackupID: UUID?
        var publicationStarted = false
        defer {
            IOSSaveSyncDiagnostics.signposter.endInterval(
                "CloudSaveRestore",
                interval
            )
            pauseMonitor.cancel()
            if cloudOperationID == operationID {
                cloudOperationID = nil
                cloudOperationStage = nil
                cloudRestoreTask = nil
                isWorking = false
            }
        }

        guard let store, let saveRoot,
              let snapshot = cloudSnapshots.first(where: { $0.id == snapshotID }),
              isOfThisGame(snapshot) else {
            errorMessage = "La copia de iCloud ya no coincide con este juego. Actualiza la lista."
            return
        }

        do {
            setCloudOperationStage(
                .preparing,
                operationID: operationID,
                snapshotID: snapshotID,
                signpostID: signpostID
            )
            let initialSignature = try await restoreCoordinator.contentSignature(
                at: saveRoot
            )
            try Task.checkCancellation()

            setCloudOperationStage(
                .downloading,
                operationID: operationID,
                snapshotID: snapshotID,
                signpostID: signpostID
            )
            let client = try CloudKitSaveSyncClient()
            let decoded = try await CloudSaveOperationExecutor.run {
                try await client.downloadSnapshot(
                    id: snapshotID,
                    expectedGameIdentity: snapshot.gameIdentity
                )
            }
            try Task.checkCancellation()

            setCloudOperationStage(
                .verifying,
                operationID: operationID,
                snapshotID: snapshotID,
                signpostID: signpostID
            )
            guard decoded.manifest.id == snapshotID,
                  decoded.manifest.gameIdentity == snapshot.gameIdentity else {
                throw SaveSyncError.identityMismatch
            }
            let signatureAfterDownload = try await restoreCoordinator.contentSignature(
                at: saveRoot
            )
            guard signatureAfterDownload == initialSignature else {
                throw SaveSyncError.sourceChangedDuringCapture
            }
            try Task.checkCancellation()

            setCloudOperationStage(
                .creatingRecovery,
                operationID: operationID,
                snapshotID: snapshotID,
                signpostID: signpostID
            )
            let recovery = try await store.createRecoveryIfNeeded(
                name: "Antes de restaurar iCloud"
            )
            recoveryBackupID = recovery?.id
            let signatureBeforePublication = try await restoreCoordinator.contentSignature(
                at: saveRoot
            )
            guard signatureBeforePublication == initialSignature else {
                if let recovery { try? await store.delete(id: recovery.id) }
                recoveryBackupID = nil
                throw SaveSyncError.sourceChangedDuringCapture
            }
            try Task.checkCancellation()

            publicationStarted = true
            setCloudOperationStage(
                .publishing,
                operationID: operationID,
                snapshotID: snapshotID,
                signpostID: signpostID
            )
            let backgroundTask = UIApplication.shared.beginBackgroundTask(
                withName: "RPGMR.CloudSavePublication",
                expirationHandler: nil
            )
            let result: SaveSyncRestoreResult
            do {
                result = try await restoreCoordinator.publish(
                    decoded,
                    toSavesDirectory: saveRoot,
                    recipe: game.profile
                )
            } catch {
                if backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                }
                throw error
            }
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
            }

            setCloudOperationStage(
                .refreshing,
                operationID: operationID,
                snapshotID: snapshotID,
                signpostID: signpostID
            )
            var refreshNotices: [String] = []
            do {
                backups = try await store.list()
                editedNames = Dictionary(uniqueKeysWithValues: backups.map { ($0.id, $0.name) })
            } catch {
                refreshNotices.append("la lista local se actualizará al volver a abrir Copias")
                IOSSaveSyncDiagnostics.logger.notice(
                    "Cloud restore \(operationID.uuidString, privacy: .public) published; local refresh failed with code \(CloudSaveSyncErrorPresenter.diagnosticCode(for: error), privacy: .public)"
                )
            }
            do {
                cloudSnapshots = try await listCloudSnapshots(with: client)
            } catch {
                refreshNotices.append("la lista de iCloud no ha podido refrescarse todavía")
                IOSSaveSyncDiagnostics.logger.notice(
                    "Cloud restore \(operationID.uuidString, privacy: .public) published; cloud refresh failed with code \(CloudSaveSyncErrorPresenter.diagnosticCode(for: error), privacy: .public)"
                )
            }
            setCloudOperationStage(
                .completed,
                operationID: operationID,
                snapshotID: snapshotID,
                signpostID: signpostID
            )
            if let retained = result.recoveryDirectoryURL {
                successMessage = "Partida restaurada (\(result.restoredFileCount) archivos). iOS conservó además \(retained.lastPathComponent)."
            } else {
                successMessage = "Partida de iCloud restaurada y verificada (\(result.restoredFileCount) archivos)."
            }
            if !refreshNotices.isEmpty {
                successMessage = [successMessage, refreshNotices.joined(separator: " y ") + "."]
                    .compactMap { $0 }
                    .joined(separator: " ")
            }
            let duration = startedAt.duration(to: .now)
            IOSSaveSyncDiagnostics.logger.notice(
                "Cloud restore \(operationID.uuidString, privacy: .public) completed for \(game.profile.identifier, privacy: .public), snapshot \(snapshotID.uuidString, privacy: .public), bytes \(snapshot.byteCount, privacy: .public), duration \(String(describing: duration), privacy: .public)"
            )
        } catch {
            if !publicationStarted, let recoveryBackupID {
                try? await store.delete(id: recoveryBackupID)
            }
            successMessage = nil
            if !(error is CancellationError),
               error as? SaveSyncError != .operationCancelled,
               CloudSaveSyncErrorPresenter.isRetryable(error) {
                failedCloudRestoreSnapshotID = snapshotID
            }
            errorMessage = CloudSaveSyncErrorPresenter.localizedDescription(for: error)
            IOSSaveSyncDiagnostics.logger.error(
                "Cloud restore \(operationID.uuidString, privacy: .public) failed at \(cloudOperationStage?.rawValue ?? "unknown", privacy: .public) for \(game.profile.identifier, privacy: .public), snapshot \(snapshotID.uuidString, privacy: .public), code \(CloudSaveSyncErrorPresenter.diagnosticCode(for: error), privacy: .public)"
            )
        }
    }

    private func deleteCloudSnapshot(_ snapshot: CloudKitSaveSyncRecord) async {
        guard isOfThisGame(snapshot) else { return }
        await perform(presentCloudErrors: true, refreshLocalBackups: false) {
            let client = try CloudKitSaveSyncClient()
            try await CloudSaveOperationExecutor.run(policy: .mutationDefault) {
                try await client.deleteSnapshot(
                    id: snapshot.id,
                    expectedGameIdentity: snapshot.gameIdentity
                )
            }
            SaveUploadLedger.standard.forgetUploads(of: snapshot.gameIdentity)
            cloudSnapshots.removeAll { $0.id == snapshot.id }
            successMessage = "La copia cifrada se ha eliminado de iCloud."
            do {
                cloudSnapshots = try await listCloudSnapshots(with: client)
            } catch {
                successMessage = "La copia se eliminó correctamente. No se pudo refrescar el resto de la lista todavía: \(CloudSaveSyncErrorPresenter.localizedDescription(for: error))"
            }
        }
    }

    private func cancelCloudRestore() {
        guard cloudOperationStage?.canCancelSafely == true else { return }
        cloudRestoreTask?.cancel()
    }

    private func setCloudOperationStage(
        _ stage: CloudSaveOperationStage,
        operationID: UUID,
        snapshotID: UUID,
        signpostID: OSSignpostID
    ) {
        guard cloudOperationID == operationID else { return }
        cloudOperationStage = stage
        switch stage {
        case .downloading:
            IOSSaveSyncDiagnostics.signposter.emitEvent(
                "CloudSaveDownload",
                id: signpostID
            )
        case .verifying:
            IOSSaveSyncDiagnostics.signposter.emitEvent(
                "CloudSaveDecryptVerify",
                id: signpostID
            )
        case .creatingRecovery:
            IOSSaveSyncDiagnostics.signposter.emitEvent(
                "CloudSaveRecovery",
                id: signpostID
            )
        case .publishing:
            IOSSaveSyncDiagnostics.signposter.emitEvent(
                "CloudSavePublish",
                id: signpostID
            )
        case .refreshing:
            IOSSaveSyncDiagnostics.signposter.emitEvent(
                "CloudSaveRefresh",
                id: signpostID
            )
        case .preparing, .completed:
            break
        }
        IOSSaveSyncDiagnostics.logger.debug(
            "Cloud restore \(operationID.uuidString, privacy: .public), snapshot \(snapshotID.uuidString, privacy: .public), stage \(stage.rawValue, privacy: .public)"
        )
    }

    private func perform(
        presentCloudErrors: Bool = false,
        refreshLocalBackups: Bool = true,
        _ operation: () async throws -> Void
    ) async {
        isWorking = true
        errorMessage = nil
        successMessage = nil
        defer { isWorking = false }
        do {
            try await operation()
            if refreshLocalBackups {
                backups = try await store?.list() ?? []
                editedNames = Dictionary(uniqueKeysWithValues: backups.map { ($0.id, $0.name) })
            }
        } catch {
            successMessage = nil
            errorMessage = presentCloudErrors
                ? CloudSaveSyncErrorPresenter.localizedDescription(for: error)
                : error.localizedDescription
        }
    }
}

private struct IOSCloudSnapshotRow: View {
    let snapshot: CloudKitSaveSyncRecord
    let isWorking: Bool
    let onRestore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(snapshot.createdAt.formatted(date: .abbreviated, time: .shortened))
                .fgText(.body, bold: true)
                .foregroundStyle(FG.ink)
            Text(ByteCountFormatter.string(
                fromByteCount: Int64(snapshot.byteCount),
                countStyle: .file
            ))
            .fgText(.small)
            .foregroundStyle(FG.ink.opacity(0.6))
            HStack(spacing: 10) {
                Button(action: onRestore) {
                    Label("Restaurar desde iCloud", systemImage: "icloud.and.arrow.down")
                        .fgText()
                        .foregroundStyle(FG.ink)
                }
                .buttonStyle(FGChipStyle(isSelected: true))
                .accessibilityIdentifier("save.cloud.restore.\(snapshot.id.uuidString)")
                .disabled(isWorking)
                Spacer(minLength: 0)
                Button(action: onDelete) {
                    Label("Eliminar de iCloud", systemImage: "trash")
                        .labelStyle(.iconOnly)
                        .fgText()
                        .foregroundStyle(FG.berryDeep)
                }
                .buttonStyle(FGChipStyle(isSelected: false))
                .accessibilityIdentifier("save.cloud.delete.\(snapshot.id.uuidString)")
                .disabled(isWorking)
            }
        }
        .padding(.vertical, 10)
    }
}
