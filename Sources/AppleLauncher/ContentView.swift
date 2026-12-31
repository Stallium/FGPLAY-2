import AppKit
import CompatibilityKit
import Combine
import HTMLRuntimeKit
import RGSSRuntimeKit
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var model: LibraryViewModel
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @EnvironmentObject private var performance: AppPerformancePreferencesStore
    @Environment(\.openWindow) private var openWindow
    /// The game whose page is open; nil shows the shelves.
    @State private var openedGameID: UUID?
    @State private var lastOpenedGameID: UUID?
    /// The game whose album of pictures is open, over its page or the shelves.
    @State private var albumGameID: UUID?
    @State private var settingsPage = MacSettingsPage.home
    @State private var searchText = ""
    @State private var searchRequest = 0
    @State private var window: NSWindow?
    @AppStorage(MacGameCatalogSortOrder.storageKey) private var sortOrder = MacGameCatalogSortOrder.recentlyPlayed
    @State private var isAddingGame = false
    @State private var artworkGameID: UUID?
    /// The window opens on the section it showed last.
    @AppStorage("fgplay.mac.sidebarDestination") private var selectedDestination = MacLibrarySidebarDestination.library
    @State private var pendingRemovalGame: GameRecord?
    @State private var pendingRenameGame: GameRecord?
    @State private var renameText = ""
    @State private var isPresentingGameImporter = false
    @State private var pendingImportMode = GameSourceMode.external
    @State private var isDropTargeted = false
    @State private var isShowingWelcome = false
    /// Someone with a background of their own has not heard of the places.
    @State private var tellsNewPlaces = false
    @ObservedObject private var incomingGames = IncomingGameFiles.shared
    @AppStorage("fgplay.hasSeenWelcome") private var hasSeenWelcome = false

    var body: some View {
        importingLibrary
        .overlay(alignment: .bottom) {
            if model.isGameImportInProgress {
                GameImportProgressPanel(
                    progress: model.gameImportProgress,
                    isExtractingArchive: model.isExtractingGameArchive,
                    onCancel: model.cancelGameImport
                )
                .padding(20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(
            performanceResolution.workload.allowsNonessentialInterfaceAnimations
                ? .easeInOut(duration: 0.2)
                : nil,
            value: model.isGameImportInProgress
        )
        .confirmationDialog(
            removalDialogTitle,
            isPresented: Binding(
                get: { pendingRemovalGame != nil },
                set: { if !$0 { pendingRemovalGame = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(removalActionTitles.keepingSaves, role: .destructive) {
                confirmPendingRemoval(deletingSaves: false)
            }
            Button(removalActionTitles.deletingSaves, role: .destructive) {
                confirmPendingRemoval(deletingSaves: true)
            }
            Button("Cancelar", role: .cancel) { pendingRemovalGame = nil }
        } message: {
            Text(removalDialogMessage)
        }
        .alert(
            "Cambiar nombre",
            isPresented: Binding(
                get: { pendingRenameGame != nil },
                set: { if !$0 { pendingRenameGame = nil } }
            )
        ) {
            TextField("Nombre del juego", text: $renameText)
            Button("Guardar") { commitRename(renameText) }
            if let game = pendingRenameGame, model.hasCustomDisplayName(game.id) {
                Button("Usar el nombre original") { commitRename(nil) }
            }
            Button("Cancelar", role: .cancel) { pendingRenameGame = nil }
        } message: {
            Text(renameDialogMessage)
        }
        .tint(appearance.preferences.resolvedAccent.color)
        .preferredColorScheme(appearance.preferences.colorScheme)
        .background {
            appearance.preferences.appBackground.ignoresSafeArea()
        }
        .fgValleySound(isPlaying: model.activeLaunch != nil || model.isPlayingAnything)
        .fgSound(.window, closing: .back, while: openedGameID != nil || albumGameID != nil || selectedDestination == .settings || isTellingNewPlaces)
        .fgSound(.notice, while: model.errorMessage != nil || model.pokemonAnilUpdateErrorMessage != nil)
        .fgArrivalSound(model.games.map(\.id), isImporting: model.isGameImportInProgress)
        .alert("Aviso", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { isPresented in
                if !isPresented { model.errorMessage = nil }
            }
        )) {
            Button("Cerrar", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert("No se pudo actualizar Pokémon Añil", isPresented: Binding(
            get: { model.pokemonAnilUpdateErrorMessage != nil },
            set: { if !$0 { model.dismissPokemonAnilUpdateError() } }
        )) {
            Button("Cerrar", role: .cancel) { model.dismissPokemonAnilUpdateError() }
        } message: {
            Text(model.pokemonAnilUpdateErrorMessage ?? "")
        }
        .sheet(item: $model.activeLaunch) { destination in
            switch destination {
            case .html(let request):
                HTMLPlayerSheet(request: request, title: model.customDisplayNames[request.gameID] ?? request.gameTitle) {
                    model.activeLaunch = nil
                }
            case .gameMaker8(let request):
                let title = model.customDisplayNames[request.gameID] ?? request.gameTitle
                GM8MacPlayerView(
                    request: request,
                    title: title,
                    saves: model.gameMakerSaves(for: request, title: title)
                ) {
                    model.activeLaunch = nil
                }
            case .rgss(let session):
                MacGamePlayerPanel(
                    session: session,
                    closeSession: {
                        await model.dismissActiveRGSSLaunch(for: session.id)
                    },
                    retry: { await model.retryActiveRGSSLaunch(for: session.id) }
                )
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if model.isBusy, !model.isGameImportInProgress {
                FGSpeechBubble(text: "Un momento…", tail: 40)
                    .padding(24)
            }
        }
        .overlay {
            if isAddingGame {
                MacAddGameWindow(
                    onChoose: { mode in
                        isAddingGame = false
                        beginImport(mode)
                    },
                    onClose: { isAddingGame = false }
                )
                .transition(.opacity)
            }
        }
        .overlay {
            if model.isPokemonAnilMaintenanceActive {
                PokemonAnilUpdateBlockingOverlay(
                    progress: model.pokemonAnilUpdateProgress,
                    onCancel: model.cancelPokemonAnilUpdate
                )
            }
        }
        .overlay {
            if isTellingNewPlaces {
                ZStack {
                    FGLibraryVeil()
                    FGNewPlacesBox(
                        onSee: {
                            stopTellingNewPlaces()
                            show(.settings)
                            settingsPage = .scenery
                        },
                        onKeep: stopTellingNewPlaces
                    )
                }
                .transition(.opacity)
            }
        }
        .overlay {
            if isShowingWelcome {
                MacWelcomeView(
                    // Unless a file opened with FGplay is already waiting.
                    onImport: { if incomingGames.offer == nil { beginImport(.imported) } },
                    onDismiss: {
                        hasSeenWelcome = true
                        isShowingWelcome = false
                    }
                )
                .transition(.opacity)
            }
        }
        .onAppear {
            // Tests and automatic launches start straight in the library.
            let environment = ProcessInfo.processInfo.environment
            let isAutomated = environment["XCTestConfigurationFilePath"] != nil
                || environment.keys.contains { $0.hasPrefix("RPGMR_AUTOLAUNCH") }
            guard !isAutomated else { return }
            tellsNewPlaces = FGNewPlaces.isDue(for: appearance.preferences, hasSeenWelcome: hasSeenWelcome)
            if !hasSeenWelcome { isShowingWelcome = true }
        }
        .onChange(of: model.games.map(\.id)) { _, ids in
            // Its page has nothing to show once a game leaves the library.
            if let openedGameID, !ids.contains(openedGameID) { self.openedGameID = nil }
            if let albumGameID, !ids.contains(albumGameID) { self.albumGameID = nil }
        }
        .macLibraryCommands(MacLibraryCommands(
            isEnabled: model.activeLaunch == nil && !isShowingWelcome && !isTellingNewPlaces,
            canImport: canImport,
            openedGameID: openedGameID,
            add: beginImport,
            search: {
                show(selectedDestination == .settings ? .library : selectedDestination)
                searchRequest += 1
                window?.makeKeyAndOrderFront(nil)
            },
            settings: {
                show(.settings)
                window?.makeKeyAndOrderFront(nil)
            },
            gameSettings: { openGameExperience($0, .display) }
        ))
        .onReceive(NotificationCenter.default.publisher(for: .rpgmrOpenGameSettings)) { notification in
            model.gameExperienceSection = (notification.object as? String)
                .flatMap(LibraryViewModel.GameExperienceSection.init(rawValue:)) ?? .display
            openWindow(id: "game-experience")
        }
        .onReceive(NotificationCenter.default.publisher(for: .rgssRuntimeSettingsRequested)) { notification in
            // F1, ⌘P or Start + Select in the game window paused it. The
            // menu itself shows over the game window (MacGameOverlayWindow).
            if let gameID = notification.object as? UUID,
               model.games.contains(where: { $0.id == gameID }) {
                model.selectedGameID = gameID
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .rgssNetworkConsentRequested)) { notification in
            // Engines that give way ask over the game window instead
            // (MacGamePlayerPanel, MacGameOverlayWindow).
            if let session = notification.object as? RGSSLaunchSession,
               !session.helperCapabilities.contains(RGSSLaunchSession.networkConsentYieldCapability) {
                let record = model.games.first(where: { $0.id == session.request.gameID })
                MacGameInternetConsentAlert.present(
                    for: session,
                    gameTitle: record.map { model.displayTitle(for: $0) } ?? session.request.gameTitle
                )
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pokemonAnilUpdateRequested)) { notification in
            if let gameID = notification.object as? UUID {
                Task {
                    await model.presentPokemonAnilUpdateRequest(for: gameID)
                }
            }
        }
    }

    // MARK: - Shell

    /// A window of FGplay is over the library, which rests under it.
    private var isCovered: Bool {
        isAddingGame || isShowingWelcome || model.isPokemonAnilMaintenanceActive || incomingGames.offer != nil || isTellingNewPlaces
    }

    /// The news about the places wait for whatever the library has in hand.
    private var isTellingNewPlaces: Bool {
        tellsNewPlaces && !isShowingWelcome && !isAddingGame && incomingGames.offer == nil && !model.isGameImportInProgress
            && !model.isPokemonAnilMaintenanceActive && model.activeLaunch == nil && !model.isPlayingAnything
    }

    private func stopTellingNewPlaces() {
        FGNewPlaces.markAsTold()
        tellsNewPlaces = false
    }

    /// The library with every way of adding a game to it.
    private var importingLibrary: some View {
        libraryShell
        .environment(\.macIsCovered, isCovered)
        .background(MacWindowReader { if window !== $0 { window = $0 } })
        .fileImporter(
            isPresented: $isPresentingGameImporter,
            // A compressed game can only become a managed copy, so linking
            // accepts folders.
            allowedContentTypes: [.folder] + (pendingImportMode == .imported ? GameArchiveFormat.contentTypes + ConsoleGameFile.contentTypes : []),
            allowsMultipleSelection: pendingImportMode == .imported
        ) { result in
            switch result {
            case .success(let urls):
                addPicked(urls, mode: pendingImportMode)
            case .failure(let error):
                model.errorMessage = error.localizedDescription
            }
        }
        .background {
            // A view takes one file importer, so the covers have their own.
            Color.clear.fileImporter(
                isPresented: Binding(get: { artworkGameID != nil }, set: { if !$0 { artworkGameID = nil } }),
                allowedContentTypes: [.image]
            ) { result in
                guard let gameID = artworkGameID else { return }
                artworkGameID = nil
                switch result {
                case .success(let url): Task { await model.setManualArtwork(for: gameID, from: url) }
                case .failure(let error): model.errorMessage = error.localizedDescription
                }
            }
        }
        // Folders and compressed games dropped on the window are imported as
        // copies.
        .dropDestination(for: URL.self) { urls, _ in
            let items = urls.filter(\.isFileURL)
            guard !items.isEmpty, canImport else { return false }
            show(.library)
            addPicked(items, mode: .imported)
            return true
        } isTargeted: { isDropTargeted = $0 && canImport }
        .overlay {
            if isDropTargeted {
                MacImportDropHint()
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            MacIncomingGameLayer(
                incoming: incomingGames,
                isBusy: !canImport || isShowingWelcome || isAddingGame,
                onAccept: { url, gameID in
                    show(.library)
                    model.addGames(from: [url], mode: .imported, replacing: gameID)
                }
            )
        }
    }

    private var libraryShell: some View {
        HStack(spacing: 0) {
            MacValleySidebar(shelves: shelves, selection: selectedDestination, onSelect: show)
            // The traffic lights are over the sidebar, so these pages start higher.
            destinationContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaPadding(.top, 18)
                .ignoresSafeArea(.container, edges: .top)
        }
    }

    @ViewBuilder
    private var destinationContent: some View {
        if let album = game(albumGameID) {
            MacGamePhotosScreen(title: model.displayTitle(for: album)) { albumGameID = nil }
                .id(album.id)
        } else if let game = game(openedGameID) {
            MacValleyGameScreen(game: game, shelves: shelves, actions: gameActions) { openedGameID = nil }
                .id(game.id)
        } else if selectedDestination == .settings {
            MacSettingsScreen(page: $settingsPage)
        } else {
            MacValleyLibraryScreen(
                section: selectedDestination,
                shelves: shelves,
                searchText: $searchText,
                sortOrder: $sortOrder,
                searchRequest: searchRequest,
                lastOpenedID: lastOpenedGameID,
                artworkMaximumPixelSize: performanceResolution.workload.thumbnailMaximumPixelDimension,
                actions: gameActions,
                onImport: { if canImport { isAddingGame = true } },
                onEarlierLibrary: {
                    show(.settings)
                    settingsPage = .earlierLibrary
                }
            )
            .id(selectedDestination)
            .environment(\.fgStageRests, model.activeLaunch != nil)
        }
    }

    private var shelves: MacValleyShelves {
        MacValleyShelves(
            games: model.games,
            stats: model.playStats,
            preferences: appearance.preferences,
            sortOrder: sortOrder,
            displayTitle: model.displayTitle(for:)
        )
    }

    private var gameActions: MacGameActions {
        MacGameActions(
            play: launchGame,
            open: openGame,
            rename: { if let game = game($0) { beginRename(game) } },
            settings: openGameExperience,
            chooseArtwork: { artworkGameID = $0 },
            showPhotos: { albumGameID = $0 },
            remove: { gameID in
                guard !model.isPokemonAnilMaintenanceActive else { return }
                pendingRemovalGame = game(gameID)
            }
        )
    }

    /// A section of the sidebar, from its first screen.
    private func show(_ destination: MacLibrarySidebarDestination) {
        openedGameID = nil
        albumGameID = nil
        settingsPage = .home
        searchText = ""
        if selectedDestination != destination { lastOpenedGameID = nil }
        selectedDestination = destination
    }

    private func openGame(_ gameID: UUID) {
        openedGameID = gameID
        lastOpenedGameID = gameID
        Task { @MainActor in
            await Task.yield()
            _ = await model.selectGame(gameID)
        }
    }

    private func game(_ id: UUID?) -> GameRecord? {
        guard let id else { return nil }
        return model.games.first { $0.id == id }
    }

    private var performanceResolution: AppPerformanceResolution {
        performance.resolution(
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalSeverity: AppThermalSeverity(
                processInfoThermalState: ProcessInfo.processInfo.thermalState
            )
        )
    }

    private var canImport: Bool {
        !model.isGameImportInProgress && !model.isPokemonAnilMaintenanceActive
    }

    /// One compressed game may be a newer version of a game already here, so
    /// it is looked at first. Several at once are simply added.
    private func addPicked(_ urls: [URL], mode: GameSourceMode) {
        if urls.count == 1, IncomingGameFiles.recognizes(urls[0]) {
            incomingGames.receive(urls, picked: true)
        } else {
            model.addGames(from: urls, mode: mode)
        }
    }

    private func beginImport(_ mode: GameSourceMode) {
        pendingImportMode = mode
        isPresentingGameImporter = true
    }

    private func openGameExperience(_ gameID: UUID, _ section: LibraryViewModel.GameExperienceSection) {
        Task { @MainActor in
            guard await model.selectGame(gameID) else { return }
            model.gameExperienceSection = section
            openWindow(id: "game-experience")
        }
    }

    private var removalDialogTitle: String {
        guard let game = pendingRemovalGame else { return "Quitar juego" }
        let title = model.displayTitle(for: game)
        return game.sourceMode == .imported ? "¿Eliminar «\(title)»?" : "¿Desvincular «\(title)»?"
    }

    private var renameDialogMessage: String {
        guard let game = pendingRenameGame else { return "" }
        let base = "Solo cambia cómo aparece en FGplay; el juego no se modifica."
        return model.hasCustomDisplayName(game.id) ? "\(base) Nombre original: \(game.title)." : base
    }

    private func beginRename(_ game: GameRecord) {
        renameText = model.displayTitle(for: game)
        pendingRenameGame = game
    }

    private func commitRename(_ name: String?) {
        guard let game = pendingRenameGame else { return }
        pendingRenameGame = nil
        model.renameGame(game.id, to: name)
    }

    private func launchGame(_ gameID: UUID) {
        guard let game = model.games.first(where: { $0.id == gameID }) else { return }
        model.launch(game)
    }

    /// As on iPhone and iPad, the player decides whether the saves go too.
    private var removalActionTitles: (keepingSaves: String, deletingSaves: String) {
        pendingRemovalGame?.sourceMode == .imported
            ? ("Eliminar y conservar partidas", "Eliminar juego y partidas")
            : ("Desvincular y conservar partidas", "Desvincular y borrar partidas")
    }

    private var removalDialogMessage: String {
        guard let game = pendingRemovalGame else { return "" }
        if game.sourceMode == .imported {
            return "Se borra la copia del juego guardada en FGplay; la carpeta de la que la importaste no cambia. Si conservas las partidas, las recuperarás al volver a añadir el juego."
        }
        return "La carpeta del juego no se borra: solo deja de aparecer en la biblioteca. Las partidas que el juego guarde dentro de su carpeta tampoco se tocan."
    }

    private func confirmPendingRemoval(deletingSaves: Bool) {
        guard let game = pendingRemovalGame else { return }
        pendingRemovalGame = nil
        if openedGameID == game.id { openedGameID = nil }
        model.removeGame(game, deletingSaves: deletingSaves)
    }
}

// MARK: - Updating Pokémon Añil

struct PokemonAnilUpdateBlockingOverlay: View {
    let progress: PokemonAnilUpdateProgress?
    let onCancel: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.16)
                .ignoresSafeArea()
                .contentShape(Rectangle())
            PokemonAnilUpdateProgressPanel(progress: progress, onCancel: onCancel)
                .padding(20)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actualización de Pokémon Añil en curso")
    }
}

struct PokemonAnilUpdateProgressPanel: View {
    let progress: PokemonAnilUpdateProgress?
    let onCancel: () -> Void

    var body: some View {
        MacProgressWindow(
            title: "Actualizando Pokémon Añil",
            detail: progress?.detail ?? "Preparando actualización segura…",
            fraction: progress?.fractionCompleted,
            isCancelDisabled: progress == nil
                || progress?.phase == .publishing
                || progress?.phase == .rollingBack,
            onCancel: onCancel
        )
    }
}

// MARK: - MV and MZ games

private struct HTMLPlayerSheet: View {
    let request: LaunchRequest
    let title: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            MacPlayerBar(title: title, detail: request.engine.displayName) {
                Button("Salir", action: onClose)
                    .fgText()
                    .buttonStyle(FGPixelButtonStyle(face: .coral, minHeight: 36))
                    .keyboardShortcut("w", modifiers: .command)
                    .help("Cerrar el juego (⌘W)")
            }
            HTMLRuntimeView(request: request, onExit: onClose)
        }
        .frame(minWidth: 960, minHeight: 600)
    }
}

/// The wooden strip over a game that plays inside the app's window.
struct MacPlayerBar<Actions: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 12) {
            Text(title).fgText(.body, bold: true).lineLimit(1)
            if let detail {
                Text(detail).fgText(.small).foregroundStyle(Color(rgb: 0xE3B58F)).lineLimit(1)
            }
            Spacer(minLength: 12)
            actions()
        }
        .foregroundStyle(Color(rgb: 0xFFF6DF))
        .shadow(color: FG.ink, radius: 0, x: 1, y: 1)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background {
            ZStack(alignment: .bottom) {
                FGBoards()
                FG.ink.frame(height: 2 * fgPixel)
            }
        }
    }
}
