import CompatibilityKit
import PlayerCore
import SwiftUI

// The library of the Mac: the wooden board with its sections and the valley
// with the shelves of the chosen one (FGValleySidebar, FGValleyLibrary).

// MARK: - Sections

extension MacLibrarySidebarDestination {
    /// The ones that show games, in the order of the sidebar.
    static let shelves: [Self] = [.library, .playing, .pending, .finished]

    var icon: FGSprite {
        switch self {
        case .library: .iconGrid
        case .playing: .iconPad
        case .pending: .iconEgg
        case .finished: .iconTrophy
        case .favorites: .iconHeart
        case .settings: .iconGear
        }
    }

    /// The sign over the shelves.
    var shelfTitle: String {
        self == .library ? "Todos los juegos" : title
    }

    /// What an empty section says, and how a game gets there.
    var emptyNote: String {
        switch self {
        case .library, .settings: "Aquí verás todos tus juegos."
        case .playing: "Aquí verás los juegos que tengas a medias."
        case .pending: "Ya has probado todos tus juegos. ¡Menudo ritmo!"
        case .finished: "Cuando termines un juego, abre su ficha y elige «Fin». Lo guardaremos aquí."
        case .favorites: "Abre la ficha de un juego y márcalo como favorito para tenerlo siempre a mano."
        }
    }
}

/// The games of each section, from the library and what is known of them.
@MainActor
struct MacValleyShelves {
    let games: [GameRecord]
    let stats: GamePlayStatsStore
    let preferences: AppAppearancePreferences
    let sortOrder: MacGameCatalogSortOrder
    var displayTitle: (GameRecord) -> String = { $0.title }

    func games(in section: MacLibrarySidebarDestination) -> [GameRecord] {
        games.filter { game in
            switch section {
            case .library, .settings: true
            case .playing: shelf(of: game) == .playing
            case .pending: shelf(of: game) == .pending
            case .finished: shelf(of: game) == .finished
            case .favorites: stats.isFavorite(game.id)
            }
        }
    }

    /// One shelf with the games of the section; a search looks at them all.
    func shelves(in section: MacLibrarySidebarDestination, matching search: String) -> [FGValleyShelf<UUID>] {
        let isSearching = !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let visible = MacLibraryPresentation.visibleGames(
            isSearching ? games : games(in: section),
            query: search,
            sortOrder: sortOrder,
            displayTitle: displayTitle,
            isFavorite: stats.isFavorite
        )
        guard !visible.isEmpty else { return [] }
        return [FGValleyShelf(title: isSearching ? "Resultados" : section.shelfTitle, games: visible.map(card))]
    }

    func shelf(of game: GameRecord) -> GameShelf {
        stats.shelf(for: game.id, hasBeenPlayed: hasBeenPlayed(game))
    }

    func hasBeenPlayed(_ game: GameRecord) -> Bool {
        game.lastPlayedAt != nil || stats.stats(for: game.id).totalPlaySeconds > 0
    }

    private func card(_ game: GameRecord) -> FGValleyGame<UUID> {
        FGValleyGame(
            id: game.id,
            title: displayTitle(game),
            plastic: preferences.cartridgePlastic(accent: game.artwork?.palette.accent, id: game.id),
            playTime: GamePlayStatsStore.formattedPlayTime(stats.stats(for: game.id).totalPlaySeconds),
            isFavorite: stats.isFavorite(game.id),
            badge: shelf(of: game) == .finished ? .finished : hasBeenPlayed(game) ? nil : .new
        )
    }
}

// MARK: - The hero's bubble

/// How the saves of all the games stand in iCloud, from the receipt each
/// upload leaves behind.
struct MacCloudSummary: Equatable {
    var uploaded = 0
    var pending = 0

    static func read(from defaults: UserDefaults = .standard) -> MacCloudSummary {
        var summary = MacCloudSummary()
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix("saveSync.status.v1.") {
            guard let data = value as? Data,
                  let status = try? JSONDecoder().decode(CloudSaveSyncStatus.self, from: data) else { continue }
            if status.isPending {
                summary.pending += 1
            } else if status.lastSuccessfulUploadAt != nil {
                summary.uploaded += 1
            }
        }
        return summary
    }
}

/// What the hero of the sidebar can talk about: only things that are true.
struct MacSidebarFacts: Equatable {
    var gameCount = 0
    var isImporting = false
    var isPlaying = false
    var isCloudAvailable = false
    var uploadsAutomatically = true
    var cloud = MacCloudSummary()

    var remark: FGSidebarRemark {
        if isImporting { return FGSidebarRemark(first: "Copiando", second: "un juego", tone: .waiting) }
        if isPlaying { return FGSidebarRemark(first: "¡Dale!", second: "Te miro") }
        if gameCount == 0 { return FGSidebarRemark(first: "¡Hola!", second: "¿Jugamos?") }
        guard isCloudAvailable else {
            return FGSidebarRemark(first: gameCount == 1 ? "1 juego" : "\(gameCount) juegos", second: "en total")
        }
        if !uploadsAutomatically { return FGSidebarRemark(first: "iCloud", second: "apagado", tone: .waiting) }
        if cloud.pending > 0 { return FGSidebarRemark(first: "iCloud", second: "por subir", tone: .wrong) }
        return FGSidebarRemark(first: "iCloud", second: cloud.uploaded > 0 ? "al día" : "listo")
    }
}

struct MacValleySidebar: View {
    @EnvironmentObject private var model: LibraryViewModel
    let shelves: MacValleyShelves
    let selection: MacLibrarySidebarDestination
    let onSelect: (MacLibrarySidebarDestination) -> Void

    @AppStorage(CloudSaveSyncPreferences.automaticUploadKey) private var uploadsAutomatically = true
    @State private var cloud = MacCloudSummary()
    @State private var isCloudAvailable = false

    var body: some View {
        FGValleySidebar(
            groups: [
                FGSidebarGroup(items: zip(MacLibrarySidebarDestination.shelves, ["1", "2", "3", "4"]).map { section, key in
                    item(section, key: KeyEquivalent(Character(key)))
                }),
                FGSidebarGroup(title: "Colecciones", items: [item(.favorites, key: "5")]),
            ],
            footer: [FGSidebarItem(id: .settings, title: MacLibrarySidebarDestination.settings.title, icon: .iconGear, help: MacLibrarySidebarDestination.settings.helpText)],
            selection: selection,
            remark: facts.remark,
            onSelect: onSelect
        )
        // An upload finishes a while after the game closes.
        .task(id: model.isPlayingAnything) { readCloud() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            readCloud()
        }
    }

    private var facts: MacSidebarFacts {
        MacSidebarFacts(
            gameCount: model.games.count,
            isImporting: model.isGameImportInProgress,
            isPlaying: model.isPlayingAnything,
            isCloudAvailable: isCloudAvailable,
            uploadsAutomatically: uploadsAutomatically,
            cloud: cloud
        )
    }

    private func readCloud() {
        let isAvailable = CloudKitSaveSyncAvailability.hasRequiredEntitlements
        if isAvailable != isCloudAvailable { isCloudAvailable = isAvailable }
        guard isAvailable else { return }
        let summary = MacCloudSummary.read()
        if summary != cloud { cloud = summary }
    }

    private func item(_ section: MacLibrarySidebarDestination, key: KeyEquivalent) -> FGSidebarItem<MacLibrarySidebarDestination> {
        FGSidebarItem(
            id: section,
            title: section == .library ? "Todos" : section.title,
            icon: section.icon,
            count: shelves.games(in: section).count,
            help: section.helpText,
            key: key
        )
    }
}

extension LibraryViewModel {
    /// A game is open, in its own window or in this one.
    var isPlayingAnything: Bool {
        games.contains { hasActiveRuntime(for: $0.id) } || isPlayingInSheet
    }
}

// MARK: - Library

/// A game's cover, with what is happening to it.
struct MacGameCover: View {
    let game: GameRecord?
    let maximumPixelSize: Int
    var state: LibraryViewModel.ArtworkOperationState?

    var body: some View {
        ZStack {
            MacGameArtworkView(iconURL: game?.iconURL, maximumPixelSize: maximumPixelSize, title: game?.title ?? "")
            switch state {
            case .analyzing, .applyingManual, .restoringAutomatic: badge("hourglass", color: FG.ink)
            case .failed: badge("exclamationmark.triangle.fill", color: FG.coral)
            case .ready, nil: EmptyView()
            }
        }
    }

    private func badge(_ symbol: String, color: Color) -> some View {
        FGPixelSymbol(systemName: symbol)
            .foregroundStyle(color)
            .padding(6)
            .background(PixelRoundedRect(step: fgPixel, steps: 1).fill(FG.paper))
            .accessibilityLabel(state?.accessibilityLabel ?? "")
    }
}

/// What can be done with a game, for its context menu and its page.
struct MacGameActions {
    var play: (UUID) -> Void
    var open: (UUID) -> Void
    var rename: (UUID) -> Void
    var settings: (UUID, LibraryViewModel.GameExperienceSection) -> Void
    var chooseArtwork: (UUID) -> Void
    var showPhotos: (UUID) -> Void
    var remove: (UUID) -> Void
}

struct MacValleyLibraryScreen: View {
    @EnvironmentObject private var model: LibraryViewModel
    let section: MacLibrarySidebarDestination
    let shelves: MacValleyShelves
    @Binding var searchText: String
    @Binding var sortOrder: MacGameCatalogSortOrder
    var searchRequest = 0
    /// The game whose page was open last.
    var lastOpenedID: UUID?
    let artworkMaximumPixelSize: Int
    let actions: MacGameActions
    let onImport: () -> Void
    let onEarlierLibrary: () -> Void

    @State private var featureHasPhotos = false

    private var issues: [MacLibraryIssue] {
        model.games.compactMap { game in
            guard let verification = model.verificationState(for: game.id),
                  MacLibraryIssue.problemStates.contains(verification.state) else { return nil }
            return MacLibraryIssue(game: game, verification: verification)
        }
    }

    /// Adds the sample game, while there are no others.
    private var sample: (() -> Void)? {
        guard model.games.isEmpty, let url = FGSampleGame.url else { return nil }
        return { IncomingGameFiles.shared.receive([url], picked: true) }
    }

    var body: some View {
        let byID = Dictionary(model.games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let visible = shelves.shelves(in: section, matching: searchText)
        let issues = issues
        let feature = feature(issues: issues)
        FGValleyLibrary(
            showsTitle: false,
            shelves: visible,
            feature: feature,
            selectedID: lastOpenedID,
            isLoading: model.isLoadingLibrary && model.games.isEmpty,
            isImporting: model.isGameImportInProgress,
            emptyMessage: "Trae la carpeta de un fangame, o su \(GameArchiveFormat.readableNames), y lo ponemos en la tele. También puedes arrastrarlo aquí.",
            searchText: $searchText,
            onOpen: actions.open,
            onContinue: actions.play,
            onImport: onImport,
            onSample: sample,
            onPhotos: featureHasPhotos ? actions.showPhotos : nil,
            searchRequest: searchRequest,
            artwork: { id in
                MacGameCover(game: byID[id], maximumPixelSize: artworkMaximumPixelSize, state: model.artworkOperationStates[id])
            },
            menu: { id in
                if let game = byID[id] { MacGameMenu(game: game, shelves: shelves, actions: actions, showsPlay: true) }
            },
            sortMenu: { sortMenu },
            footer: { footer(isEmpty: visible.isEmpty, issues: issues) }
        )
        .background { FGSceneBackground() }
        .task(id: feature?.id) {
            let title = feature?.title
            featureHasPhotos = await Task.detached(priority: .utility) {
                title.map { MacGamePhotos.hasPhotos(gameTitle: $0) } ?? false
            }.value
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac.library")
    }

    private func feature(issues: [MacLibraryIssue]) -> FGValleyFeature<UUID>? {
        let sorted = shelves.shelves(in: .library, matching: "").first?.games ?? []
        guard let id = model.continueGame?.id ?? sorted.first?.id,
              let game = model.games.first(where: { $0.id == id }) else { return nil }
        let isRunning = model.hasActiveRuntime(for: id)
        let issue = issues.first { $0.id == id }
        let message: String
        if isRunning {
            message = "Lo tienes abierto en su ventana."
        } else if issue != nil {
            message = "No puedo abrir su carpeta. Mira los avisos de abajo."
        } else {
            message = FGContinueMessage.text(lastPlayedAt: game.lastPlayedAt)
        }
        return FGValleyFeature(
            id: id,
            title: model.displayTitle(for: game),
            message: message,
            detail: GamePlayStatsStore.formattedPlayTime(model.totalPlaySeconds(for: id)).map { "\($0) de aventura" },
            buttonTitle: isRunning ? "Jugando" : game.lastPlayedAt == nil ? "Jugar" : "Continuar",
            isEnabled: !isRunning && issue == nil && !model.isPokemonAnilMaintenanceActive,
            hasCover: game.iconURL != nil
        )
    }

    private var sortMenu: some View {
        Menu {
            Picker("Ordenar por", selection: $sortOrder) {
                ForEach(MacGameCatalogSortOrder.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            FGSortLabel(title: sortOrder.title)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Ordenar los juegos")
        .accessibilityLabel("Ordenar por")
        .accessibilityValue(sortOrder.title)
    }

    // MARK: Notes in the earth

    @ViewBuilder
    private func footer(isEmpty: Bool, issues: [MacLibraryIssue]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if let message = model.libraryLoadErrorMessage {
                FGWindow(title: "No he podido abrir la biblioteca", tab: FG.berry) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(message).fgText(.small).fixedSize(horizontal: false, vertical: true)
                        Button("Probar otra vez") { Task { await model.load() } }
                            .fgText(.body, bold: true)
                            .buttonStyle(FGPixelButtonStyle(face: .paper))
                    }
                }
            } else if isEmpty, !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                FGWindow(title: "Resultados", tab: FG.sky) {
                    Text("No tengo ningún juego que se llame así.").fgText()
                }
            } else if isEmpty, !model.games.isEmpty {
                FGWindow(title: section.title, tab: FG.sky) {
                    Text(section.emptyNote).fgText().fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.games.isEmpty, !model.isLoadingLibrary, MacEarlierLibrary.isOffered, MacEarlierLibrary.exists {
                FGWindow(title: MacEarlierLibrary.title, tab: FG.sky) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Veo otro FGplay en este Mac. Puedo copiar aquí sus juegos y sus partidas.")
                            .fgText().fixedSize(horizontal: false, vertical: true)
                        Button("Traerlos", action: onEarlierLibrary)
                            .fgText(.body, bold: true)
                            .buttonStyle(FGPixelButtonStyle(face: .paper))
                            .accessibilityIdentifier("library.earlierLibrary")
                    }
                }
            }
            if !issues.isEmpty {
                MacIssueWindow(issues: issues, displayTitle: model.displayTitle(for:), onOpen: actions.open, onRemove: actions.remove)
            }
        }
        .frame(maxWidth: 620, alignment: .leading)
        .environment(\.colorScheme, .light)
    }
}

/// The games FGplay cannot open, each with what went wrong and what to do.
private struct MacIssueWindow: View {
    let issues: [MacLibraryIssue]
    let displayTitle: (GameRecord) -> String
    let onOpen: (UUID) -> Void
    let onRemove: (UUID) -> Void

    var body: some View {
        FGWindow(title: "Carpetas con problemas", tab: FG.berry) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(issues) { issue in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(displayTitle(issue.game)).fgText(.body, bold: true)
                        Text(issue.explanation).fgText(.small).foregroundStyle(FG.inkSoft)
                        if let path = issue.folderPath, issue.game.sourceMode == .external {
                            Text(path)
                                .fgText(.small)
                                .foregroundStyle(FG.inkSoft)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        HStack(spacing: 8) {
                            Button("Ficha") { onOpen(issue.id) }
                            Button(issue.game.sourceMode == .imported ? "Eliminar…" : "Desvincular…") { onRemove(issue.id) }
                        }
                        .fgText()
                        .buttonStyle(FGChipStyle(isSelected: false))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .contain)
                }
            }
        }
    }
}

/// The menu of a game: right click on its cartridge or "…" on its page.
struct MacGameMenu: View {
    @EnvironmentObject private var model: LibraryViewModel
    let game: GameRecord
    let shelves: MacValleyShelves
    let actions: MacGameActions
    var showsPlay = false

    var body: some View {
        let isFavorite = model.isFavorite(game.id)
        if showsPlay {
            Button("Jugar", systemImage: "play.fill") { actions.play(game.id) }
                .disabled(model.isPokemonAnilMaintenanceActive || model.hasActiveRuntime(for: game.id))
            Button("Ver su ficha", systemImage: "info.circle") { actions.open(game.id) }
            Divider()
        }
        Button(
            isFavorite ? "Quitar de favoritos" : "Añadir a favoritos", systemImage: isFavorite ? "heart.slash" : "heart"
        ) {
            model.toggleFavorite(game.id)
            if !isFavorite { FGValleySound.shared.play(.favourite) }
        }
        if showsPlay {
            Picker("Poner en", systemImage: "square.stack", selection: Binding(
                get: { shelves.shelf(of: game) },
                set: { shelves.stats.setShelf($0, gameID: game.id) }
            )) {
                Text("Pendiente").tag(GameShelf.pending)
                Text("Jugando").tag(GameShelf.playing)
                Text("Terminado").tag(GameShelf.finished)
            }
            .pickerStyle(.menu)
        }
        Button("Cambiar nombre…", systemImage: "pencil") { actions.rename(game.id) }
        Button("Cambiar carátula…", systemImage: "photo") { actions.chooseArtwork(game.id) }
            .disabled(model.isArtworkBusy(for: game.id))
        Button("Pantalla, mando y copias…", systemImage: "slider.horizontal.3") { actions.settings(game.id, .display) }
        if let folder = game.sourceURL ?? game.importedURL {
            Button("Mostrar en el Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            }
        }
        Divider()
        Button(
            game.sourceMode == .imported ? "Eliminar juego…" : "Desvincular…", systemImage: "trash", role: .destructive
        ) {
            actions.remove(game.id)
        }
        .disabled(model.isPokemonAnilMaintenanceActive)
    }
}

// MARK: - Adding a game

/// The two ways to bring a game, over the library.
struct MacAddGameWindow: View {
    let onChoose: (GameSourceMode) -> Void
    let onClose: () -> Void

    var body: some View {
        MacDialog(title: "Añade un juego", onClose: onClose) {
            VStack(alignment: .leading, spacing: 14) {
                Text("¿Cómo lo traemos?").fgText()
                choice(
                    "Hacer una copia", "Elige la carpeta del juego o su \(GameArchiveFormat.readableNames). Lo guardo dentro de FGplay.",
                    face: .sun, mode: .imported
                )
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("library.add.copy")
                choice(
                    "Vincular su carpeta", "Se juega desde donde está, sin ocupar más espacio.",
                    face: .paper, mode: .external
                )
                .accessibilityIdentifier("library.add.link")
                Text("También puedes arrastrarlo a la ventana.").fgText(.small).foregroundStyle(FG.inkSoft)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choice(_ title: String, _ detail: String, face: FGButtonFace, mode: GameSourceMode) -> some View {
        Button { onChoose(mode) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).fgText(.body, bold: true)
                Text(detail).fgText(.small).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(FGPixelButtonStyle(face: face, minHeight: 64, fullWidth: true))
    }
}

/// A window over the rest, dimmed: Escape and the × close it.
struct MacDialog<Content: View>: View {
    let title: String
    var tab: Color = FG.coral
    var width: CGFloat = 460
    var onClose: (() -> Void)?
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            FG.ink.opacity(0.45)
                .contentShape(Rectangle())
                .onTapGesture { onClose?() }
                .accessibilityHidden(true)
            FGWindow(title: title, tab: tab, content: content)
                .overlay(alignment: .topTrailing) {
                    if let onClose {
                        Button(action: onClose) {
                            Text(verbatim: "×").fgText(.title, bold: true).foregroundStyle(FG.coral)
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Cerrar")
                        .padding(.top, 20)
                        .padding(.trailing, 8)
                    }
                }
                .frame(maxWidth: width)
                .padding(24)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// Shown while folders or compressed games are dragged over the window.
struct MacImportDropHint: View {
    var body: some View {
        ZStack {
            FG.ink.opacity(0.45)
            VStack(spacing: 0) {
                FGSpeechBubble(text: "¡Suéltalo, que lo cojo!", tail: 40)
                FGActorPicture(.heroStand, hasCompany: true)
                FGWindow(title: "Suelta para importar", tab: FG.sky) {
                    Text("Carpetas de juegos o archivos \(GameArchiveFormat.readableNames).").fgText()
                }
                .frame(width: 360)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .light)
        .accessibilityHidden(true)
    }
}

/// Long work in a window at the foot of the library.
struct MacProgressWindow: View {
    let title: String
    let detail: String
    let fraction: Double?
    var isCancelDisabled = false
    let onCancel: () -> Void

    var body: some View {
        FGWindow(title: title, tab: FG.sky) {
            VStack(alignment: .leading, spacing: 8) {
                Text(detail).fgText().fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    if let fraction {
                        FGProgressBar(value: fraction)
                    } else {
                        MacFGIndeterminateBar()
                    }
                    Button("Cancelar", role: .cancel, action: onCancel)
                        .fgText()
                        .buttonStyle(FGPixelButtonStyle(face: .paper, minHeight: 44))
                        .disabled(isCancelDisabled)
                }
            }
        }
        .frame(maxWidth: 520)
        .environment(\.colorScheme, .light)
    }
}

struct GameImportProgressPanel: View {
    let progress: GameImportProgress?
    var isExtractingArchive = false
    let onCancel: () -> Void

    var body: some View {
        MacProgressWindow(title: title, detail: detail, fraction: fraction, onCancel: onCancel)
    }

    private var fraction: Double? {
        guard let progress, progress.totalBytes > 0 else { return nil }
        return Double(progress.completedBytes) / Double(progress.totalBytes)
    }

    private var title: String {
        if isExtractingArchive { return "Descomprimiendo el juego" }
        return switch progress?.phase {
        case .copying: "Copiando el juego"
        case .validating: "Comprobando la copia"
        case .publishing: "Poniéndolo en la balda"
        case .inventory, nil: "Preparando el juego"
        }
    }

    private var detail: String {
        if progress?.phase == .publishing { return "Ya casi está. No cierres la app." }
        guard let progress, progress.totalBytes > 0 else { return "Puedes cancelar sin tocar la carpeta original." }
        return "\(progress.completedBytes.formatted(.byteCount(style: .file))) de \(progress.totalBytes.formatted(.byteCount(style: .file)))"
    }
}
