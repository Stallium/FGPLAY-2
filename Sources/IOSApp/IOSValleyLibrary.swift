import IOSRuntimeKit
import PhotosUI
import PlayerCore
import SwiftUI
import UIKit

/// A game's cover, with what is happening to it.
struct IOSGameCover: View {
    let game: IOSImportedGame?
    let maximumPixelSize: Int
    var state: IOSGameArtworkOperationState?

    var body: some View {
        ZStack {
            if let url = game?.artworkURL {
                IOSGameArtworkView(url: url, maximumPixelSize: maximumPixelSize, showsPlaceholder: true)
            } else {
                FGArtworkPlaceholder(title: game?.title ?? "")
            }
            switch state {
            case .analyzing, .applyingManual, .restoringAutomatic:
                FGPixelIcon(.iconClock)
                    .foregroundStyle(FG.ink)
                    .padding(6)
                    .background(PixelRoundedRect(step: fgPixel, steps: 1).fill(FG.paper))
                    .accessibilityLabel(state?.accessibilityLabel ?? "")
            case .failed:
                FGPixelSymbol(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(FG.coral)
                    .padding(6)
                    .background(PixelRoundedRect(step: fgPixel, steps: 1).fill(FG.paper))
                    .accessibilityLabel(state?.accessibilityLabel ?? "")
            case nil:
                EmptyView()
            }
        }
    }
}

// MARK: - Library

struct IOSValleyLibraryScreen: View {
    let games: [IOSImportedGame]
    let scanIssues: [IOSImportedGameIssue]
    let isRefreshing: Bool
    let isImporting: Bool
    let isEngineAvailable: Bool
    let launchingGameID: UUID?
    let artworkMaximumPixelSize: Int
    let artworkPrefetchCount: Int
    let artworkState: (UUID) -> IOSGameArtworkOperationState?
    @Binding var searchText: String
    let onOpen: (UUID) -> Void
    let onContinue: (UUID) -> Void
    let onImport: () -> Void
    let onSettings: () -> Void
    let onRefresh: () async -> Void
    let onChooseArtwork: (UUID) -> Void
    let onRestoreAutomaticArtwork: (UUID) -> Void
    let onRescanArtwork: (UUID) -> Void

    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @ObservedObject private var playStats = GamePlayStatsStore.shared
    @AppStorage(IOSLibrarySortOrder.storageKey) private var sortOrder = IOSLibrarySortOrder.recentlyPlayed

    /// Adds the sample game, while there are no others.
    private var sample: (() -> Void)? {
        guard games.isEmpty, let url = FGSampleGame.url else { return nil }
        return { IncomingGameFiles.shared.receive([url], picked: true) }
    }

    private var library: IOSLibraryShelves {
        IOSLibraryShelves(games: games, stats: playStats, preferences: appearance.preferences, sortOrder: sortOrder)
    }

    var body: some View {
        let library = library
        let byID = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        FGValleyLibrary(
            shelves: library.shelves(matching: searchText),
            feature: feature(library),
            isLoading: isRefreshing && games.isEmpty,
            isImporting: isImporting,
            emptyMessage: "Trae la carpeta de un fangame, o su \(GameArchiveFormat.readableNames), y lo ponemos en la tele.",
            searchText: $searchText,
            onOpen: onOpen,
            onContinue: onContinue,
            onImport: onImport,
            onSample: sample,
            onSettings: onSettings,
            artwork: { id in
                IOSGameCover(game: byID[id], maximumPixelSize: artworkMaximumPixelSize, state: artworkState(id))
            },
            menu: { id in
                if let game = byID[id] { menu(for: game) }
            },
            sortMenu: {
                Menu {
                    Picker("Ordenar por", selection: $sortOrder) {
                        ForEach(IOSLibrarySortOrder.allCases) { Text($0.displayName).tag($0) }
                    }
                } label: {
                    FGSortLabel(title: sortOrder.displayName)
                }
                .accessibilityLabel("Ordenar por")
                .accessibilityValue(sortOrder.displayName)
            },
            footer: {
                if !scanIssues.isEmpty { FGIssueList(issues: scanIssues) }
            }
        )
        .refreshable { await onRefresh() }
        .background { FGSceneBackground() }
        .task(id: library.sortedGames.compactMap(\.artworkURL)) {
            await IOSGameArtworkCache.shared.prefetch(
                urls: library.sortedGames.compactMap(\.artworkURL),
                maximumPixelSize: artworkMaximumPixelSize,
                limit: artworkPrefetchCount
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ipad.library.catalog")
    }

    private func feature(_ library: IOSLibraryShelves) -> FGValleyFeature<UUID>? {
        guard let game = IOSContinueSelection.mostRecent(in: games) ?? library.sortedGames.first else { return nil }
        let isNew = game.lastPlayedAt == nil
        return FGValleyFeature(
            id: game.id,
            title: game.title,
            message: isEngineAvailable
                ? FGContinueMessage.text(lastPlayedAt: game.lastPlayedAt)
                : "Cierra FGplay y ábrelo otra vez para seguir jugando.",
            detail: playStats.adventureTime(for: game.id).map { "\($0) de aventura" },
            buttonTitle: isNew ? "Jugar" : "Continuar",
            isEnabled: isEngineAvailable && !isImporting,
            isBusy: launchingGameID == game.id,
            hasCover: game.artworkURL != nil
        )
    }

    @ViewBuilder
    private func menu(for game: IOSImportedGame) -> some View {
        let isFavorite = playStats.isFavorite(game.id)
        Button(
            isFavorite ? "Quitar de favoritos" : "Añadir a favoritos", systemImage: isFavorite ? "heart.slash" : "heart"
        ) {
            playStats.toggleFavorite(gameID: game.id)
            if !isFavorite { FGValleySound.shared.play(.favourite) }
        }
        Button("Cambiar carátula…", systemImage: FGSymbol.named("photo.badge.plus")) { onChooseArtwork(game.id) }
        if game.artwork?.selection == .manual {
            Button("Volver a la carátula automática", systemImage: "arrow.counterclockwise") {
                onRestoreAutomaticArtwork(game.id)
            }
        } else {
            Button("Volver a analizar", systemImage: "sparkles") { onRescanArtwork(game.id) }
        }
    }
}

// MARK: - Game page

struct IOSValleyGameScreen: View {
    let game: IOSImportedGame
    let isEngineAvailable: Bool
    let artworkMaximumPixelSize: Int
    let artworkState: IOSGameArtworkOperationState?
    let isLaunching: Bool
    let isArtworkSelectionPending: Bool
    @Binding var artworkPhotoSelection: PhotosPickerItem?
    let onPlay: () -> Void
    let onBack: () -> Void
    let onChooseArtworkFile: () -> Void
    let onRestoreAutomaticArtwork: () -> Void
    let onRescanArtwork: () -> Void
    let onRename: (String?) -> Void
    let onDelete: (_ deletingSaves: Bool) -> Void

    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @ObservedObject private var playStats = GamePlayStatsStore.shared
    @Environment(\.fgScreenShape) private var screenShape
    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false
    @AppStorage(IOSFastForwardPreferenceKey.speed) private var fastForwardSpeed = IOSFastForwardSpeed.x2
    @State private var saves = IOSGameSaveSummary()
    @State private var isShowingBackups = false
    @State private var isRenaming = false
    @State private var renameText = ""
    @State private var isConfirmingDelete = false
    @State private var orientationPreference = IOSGameOrientationPreference.preferLandscape
    @State private var orientationErrorMessage: String?

    var body: some View {
        FGValleyGamePage(
            summary: summary,
            playTitle: playTitle,
            isBusy: isLaunching || isArtworkSelectionPending,
            isPlayEnabled: isEngineAvailable && artworkState?.isWorking != true,
            onBack: onBack,
            onPlay: onPlay,
            onShelf: { playStats.setShelf($0, gameID: game.id) },
            artwork: { IOSGameCover(game: game, maximumPixelSize: artworkMaximumPixelSize, state: artworkState) },
            manage: { manageMenu },
            notice: { artworkFailure },
            below: { isWide in
                if isWide {
                    HStack(alignment: .top, spacing: screenShape.fold.map { $0.frame.width + 16 } ?? 28) {
                        settings
                        information
                    }
                } else {
                    VStack(spacing: 22) {
                        settings
                        information
                    }
                }
            }
        )
        .background { FGSceneBackground() }
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle(game.title)
        .background { FGSwipeBack() }
        .sheet(isPresented: $isShowingBackups, onDismiss: readSaves) {
            IOSSaveBackupsView(game: game).fgSheetOnPages()
        }
        .alert("Cambiar nombre", isPresented: $isRenaming) {
            TextField("Nombre del juego", text: $renameText)
            Button("Guardar") { onRename(renameText) }
            if GameDisplayNameStore.customName(for: game.id) != nil {
                Button("Usar el nombre original") { onRename(nil) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Solo cambia cómo aparece en FGplay; el juego no se modifica.")
        }
        .confirmationDialog(
            "¿Eliminar «\(game.title)»?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Eliminar y conservar partidas", role: .destructive) { onDelete(false) }
            Button("Eliminar juego y partidas", role: .destructive) { onDelete(true) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Las partidas conservadas quedan en Archivos › FGplay › GameData.")
        }
        .task(id: game.id) {
            orientationPreference = IOSGameOrientationPreferenceStore.shared.preference(for: game.id)
            readSaves()
        }
    }

    private var summary: FGValleyGameSummary {
        let seconds = playStats.stats(for: game.id).totalPlaySeconds
        var facts: [(name: String, value: String)] = []
        if let time = GamePlayStatsStore.formattedPlayTime(seconds) {
            facts.append(("Jugado", time))
        } else if game.lastPlayedAt == nil {
            facts.append(("Jugado", "Aún nada"))
        }
        if let date = game.lastPlayedAt { facts.append(("Última vez", FGWhen.text(date))) }
        if let date = saves.lastSavedAt { facts.append(("Guardado", FGWhen.text(date))) }
        return FGValleyGameSummary(
            title: game.title,
            plastic: appearance.preferences.cartridgePlastic(accent: game.artwork?.palette.accent, id: game.id),
            facts: facts,
            cloud: saves.lastUploadedAt.map { "Copia en iCloud: \(FGWhen.text($0, inSentence: true))" },
            shelf: playStats.shelf(for: game.id, hasBeenPlayed: game.hasBeenPlayed(playStats)),
            isFavorite: playStats.isFavorite(game.id),
            hasBeenPlayed: game.hasBeenPlayed(playStats),
            playSeconds: seconds
        )
    }

    private var playTitle: String {
        if isLaunching { return "Iniciando…" }
        if isArtworkSelectionPending || artworkState?.isWorking == true { return "Un momento…" }
        if !isEngineAvailable { return "Reabre FGplay" }
        return game.lastPlayedAt == nil ? "Jugar" : "Continuar"
    }

    private func readSaves() {
        let game = game
        Task {
            let summary = await Task.detached(priority: .userInitiated) { IOSGameSaveSummary.read(for: game) }.value
            saves = summary
        }
    }

    @ViewBuilder
    private var manageMenu: some View {
        let isFavorite = playStats.isFavorite(game.id)
        Button(
            isFavorite ? "Quitar de favoritos" : "Añadir a favoritos", systemImage: isFavorite ? "heart.slash" : "heart"
        ) {
            playStats.toggleFavorite(gameID: game.id)
            if !isFavorite { FGValleySound.shared.play(.favourite) }
        }
        Button("Cambiar nombre…", systemImage: "pencil") {
            renameText = game.title
            isRenaming = true
        }
        Divider()
        Button("Eliminar juego…", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
    }

    @ViewBuilder
    private var artworkFailure: some View {
        if case .failed(let message) = artworkState {
            FGWindow(title: "La carátula", tab: FG.berry) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(message).fgText().fixedSize(horizontal: false, vertical: true)
                    let isManual = game.artwork?.selection == .manual
                    Button(isManual ? "Elegir otra imagen" : "Probar otra vez", action: isManual ? onChooseArtworkFile : onRescanArtwork)
                        .buttonStyle(FGPixelButtonStyle(face: .paper))
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    // MARK: Windows in the earth

    private var settings: some View {
        FGSection(
            title: "Este juego",
            footer: "Los botones y la imagen se cambian mientras juegas, desde el menú de pausa."
        ) {
            Button { isShowingBackups = true } label: {
                HStack(spacing: 10) {
                    FGRowLabel(
                        title: "Copias de partida", systemImage: "archivebox.fill",
                        subtitle: "Haz una, súbela a iCloud o recupera otra."
                    )
                    Spacer(minLength: 8)
                    FGChevron()
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copias de partida")
            .accessibilityIdentifier("ios-game-saves")
            FGMenuPickerRow(
                title: "Pantalla",
                systemImage: "display",
                subtitle: orientationErrorMessage,
                selection: Binding(get: { orientationPreference }, set: setOrientation),
                options: [
                    (.preferLandscape, "Horizontal"), (.preferPortrait, "Vertical"), (.followDevice, "Como el dispositivo"),
                ]
            )
            FGMenuPickerRow(
                title: "Avance rápido",
                systemImage: "forward.fill",
                subtitle: "Vale para todos los juegos.",
                selection: $fastForwardSpeed,
                options: IOSFastForwardSpeed.allCases.map { ($0, $0.title) }
            )
            artworkRow
        }
    }

    private var artworkRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            FGRowLabel(title: "Carátula", systemImage: "photo.fill")
            FGFlowLayout(spacing: 8, lineSpacing: 8) {
                PhotosPicker(selection: $artworkPhotoSelection, matching: .images) { Text("Fotos") }
                    .fgText()
                    .buttonStyle(FGChipStyle(isSelected: false))
                Button(action: onChooseArtworkFile) { Text("Archivos").fgText() }
                    .buttonStyle(FGChipStyle(isSelected: false))
                if game.artwork?.selection == .manual {
                    Button(action: onRestoreAutomaticArtwork) { Text("La automática").fgText() }
                        .buttonStyle(FGChipStyle(isSelected: false))
                } else {
                    Button(action: onRescanArtwork) { Text("Buscar otra vez").fgText() }
                        .buttonStyle(FGChipStyle(isSelected: false))
                }
            }
        }
        .padding(.vertical, 8)
        .disabled(artworkState?.isWorking == true)
    }

    private var information: some View {
        FGSection(title: "Por dentro", tab: Color(rgb: 0x8A5037)) {
            FGValueRow(title: "Motor", systemImage: "cpu.fill", value: game.engine.displayName)
            if game.profile.isGameMaker8 {
                FGNote("FGplay ejecuta este juego de GameMaker 8 con su motor nativo, leyendo directamente el ejecutable de Windows y sus datos.")
                    .accessibilityIdentifier("ios-game-automatic-preparation")
            } else if game.profile.isGeneric {
                // The real resolution, Ruby and Essentials tier come from
                // the launch plan; the recipe defaults would mislead.
                FGNote("FGplay prepara este juego automáticamente cada vez que lo abres: detecta su resolución y si está hecho con Pokémon Essentials.")
                    .accessibilityIdentifier("ios-game-automatic-preparation")
            } else {
                FGValueRow(
                    title: "Resolución", systemImage: "aspectratio",
                    value: "\(game.profile.screenSize.width) × \(game.profile.screenSize.height)"
                )
                FGValueRow(title: "Frecuencia", systemImage: "speedometer", value: "\(game.profile.targetFramesPerSecond) FPS")
            }
            if developerMode {
                FGValueRow(title: "Receta", systemImage: "list.bullet.rectangle", value: game.profile.displayName)
                if !game.profile.isGameMaker8 {
                    FGValueRow(title: "Ruby", systemImage: "diamond.fill", value: game.profile.rubyVersion.rawValue)
                }
            }
        }
        .accessibilityIdentifier("ios-game-information")
    }

    private func setOrientation(_ preference: IOSGameOrientationPreference) {
        do {
            try IOSGameOrientationPreferenceStore.shared.setPreference(preference, for: game.id)
            orientationPreference = preference
            orientationErrorMessage = nil
        } catch {
            orientationErrorMessage = error.localizedDescription
        }
    }
}

// MARK: - Import

/// What the import is doing, over the library.
struct IOSGameImportProgressPanel: View {
    let progress: IOSGameImportProgress?
    let onCancel: () -> Void

    var body: some View {
        FGWindow(title: title, tab: FG.sky) {
            VStack(alignment: .leading, spacing: 8) {
                Text(detail).fgText().fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    if let progress, progress.totalBytes > 0 {
                        FGProgressBar(value: Double(progress.completedBytes) / Double(progress.totalBytes))
                    } else {
                        ProgressView().tint(FG.sky)
                        Spacer(minLength: 0)
                    }
                    Button("Cancelar", role: .cancel, action: onCancel)
                        .buttonStyle(FGPixelButtonStyle(face: .paper, minHeight: 44))
                        .disabled(progress?.phase == .publishing)
                }
            }
        }
        .frame(maxWidth: 520)
        .environment(\.colorScheme, .light)
    }

    private var title: String {
        switch progress?.phase {
        case .preparing, nil: "Preparando el juego"
        case .copying: "Copiando el juego"
        case .extracting: "Descomprimiendo el juego"
        case .validating: "Comprobando la copia"
        case .publishing: "Poniéndolo en la balda"
        }
    }

    private var detail: String {
        if progress?.phase == .publishing { return "Ya casi está. No cierres la app." }
        guard let progress, progress.totalBytes > 0 else { return "Puedes cancelar sin tocar la carpeta original." }
        return "\(progress.completedBytes.formatted(.byteCount(style: .file))) de \(progress.totalBytes.formatted(.byteCount(style: .file)))"
    }
}

/// Folders the library could not read.
struct FGIssueList: View {
    let issues: [IOSImportedGameIssue]

    var body: some View {
        FGWindow(title: "Carpetas con problemas", tab: FG.berry) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(issues) { issue in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(issue.folderName).fgText(.body, bold: true)
                        Text(issue.message).fgText(.small).foregroundStyle(FG.inkSoft)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: 560)
    }
}
