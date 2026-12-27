import AppKit
import CompatibilityKit
import ImageIO
import PlayerCore
import SwiftUI

// A game's own page on the Mac, and the pictures taken while playing it.

// MARK: - What the saves say

/// When the game last saved and when that reached iCloud. Reads the folders
/// as they are; it never creates or moves anything.
struct MacGameSaveSummary: Sendable, Equatable {
    var lastSavedAt: Date?
    var lastUploadedAt: Date?

    static func read(for game: GameRecord, appRoot: URL? = (try? AppPaths())?.rootURL) -> MacGameSaveSummary {
        var summary = MacGameSaveSummary()
        if let appRoot {
            let folder = appRoot
                .appendingPathComponent("Saves", isDirectory: true)
                .appendingPathComponent(game.id.uuidString, isDirectory: true)
            summary.lastSavedAt = lastSave(in: folder)
        }
        if CloudKitSaveSyncAvailability.hasRequiredEntitlements,
           let root = game.importedURL ?? game.sourceURL,
           let detected = try? EngineDetector.detectGame(at: root),
           let profile = CertifiedXPGameProfile.allCases.first(where: { $0.matches(detected: detected, rootURL: root) }),
           let identity = try? GameContentIdentity.saveCompatibilityIdentity(
               engine: game.engine, stableGameIdentifier: "certified:\(profile.identifier)"
           ) {
            summary.lastUploadedAt = CloudSaveSyncStatusStore.status(for: identity)?.lastSuccessfulUploadAt
        }
        return summary
    }

    static func lastSave(in folder: URL) -> Date? {
        let extensions: Set<String> = ["rxdata", "rvdata", "rvdata2", "sav", "save", "rpgsave", "rmmzsave"]
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        guard let files = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return nil }
        var latest: Date?
        for case let file as URL in files where extensions.contains(file.pathExtension.lowercased()) {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let date = values.contentModificationDate else { continue }
            latest = max(latest ?? date, date)
        }
        return latest
    }
}

// MARK: - Page

struct MacValleyGameScreen: View {
    @EnvironmentObject private var model: LibraryViewModel
    let game: GameRecord
    let shelves: MacValleyShelves
    let actions: MacGameActions
    let onBack: () -> Void

    @Environment(\.macIsCovered) private var isCovered
    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false
    @AppStorage(MacFastForwardPreferenceKey.speed) private var fastForwardSpeed = GameTimeScale.x200
    @State private var saves = MacGameSaveSummary()
    @State private var photoCount = 0

    private var artworkState: LibraryViewModel.ArtworkOperationState? { model.artworkOperationStates[game.id] }
    private var isRunning: Bool { model.hasActiveRuntime(for: game.id) }
    private var isManualArtwork: Bool { game.artwork?.selection == .manual }

    var body: some View {
        FGValleyGamePage(
            summary: summary,
            playTitle: isRunning ? "Jugando" : game.lastPlayedAt == nil ? "Jugar" : "Continuar",
            isPlayEnabled: !isRunning && !model.isPokemonAnilMaintenanceActive,
            onBack: onBack,
            onPlay: { actions.play(game.id) },
            onShelf: { shelves.stats.setShelf($0, gameID: game.id) },
            artwork: { MacGameCover(game: game, maximumPixelSize: 1_024, state: artworkState) },
            manage: { MacGameMenu(game: game, shelves: shelves, actions: actions) },
            notice: { notices },
            below: { isWide in
                VStack(spacing: 24) {
                    if isWide {
                        HStack(alignment: .top, spacing: 28) {
                            settings
                            information
                        }
                    } else {
                        settings
                        information
                    }
                    if developerMode {
                        MacGameDeveloperWindows(game: game).id(game.id)
                    }
                }
            }
        )
        .background { FGSceneBackground() }
        .background { keys }
        // Coming back from the game may bring a new save or a new picture.
        .task(id: "\(game.id)-\(isRunning)") { await readFolders() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac.game")
    }

    /// Return plays and Escape goes back to the shelves, as in the library.
    private var keys: some View {
        Group {
            Button("Jugar") { actions.play(game.id) }
                .keyboardShortcut(isCovered ? nil : .defaultAction)
                .disabled(isRunning || model.isPokemonAnilMaintenanceActive)
            Button("Biblioteca", action: onBack)
                .keyboardShortcut(isCovered ? nil : .cancelAction)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private var summary: FGValleyGameSummary {
        let seconds = model.totalPlaySeconds(for: game.id)
        var facts: [(name: String, value: String)] = []
        if let time = GamePlayStatsStore.formattedPlayTime(seconds) {
            facts.append(("Jugado", time))
        } else if game.lastPlayedAt == nil {
            facts.append(("Jugado", "Aún nada"))
        }
        if let date = game.lastPlayedAt { facts.append(("Última vez", FGWhen.text(date))) }
        if let date = saves.lastSavedAt { facts.append(("Guardado", FGWhen.text(date))) }
        return FGValleyGameSummary(
            title: model.displayTitle(for: game),
            plastic: shelves.preferences.cartridgePlastic(accent: game.artwork?.palette.accent, id: game.id),
            facts: facts,
            cloud: saves.lastUploadedAt.map { "Copia en iCloud: \(FGWhen.text($0, inSentence: true))" },
            shelf: shelves.shelf(of: game),
            isFavorite: model.isFavorite(game.id),
            hasBeenPlayed: shelves.hasBeenPlayed(game),
            playSeconds: seconds
        )
    }

    private func readFolders() async {
        let game = game, title = model.displayTitle(for: game)
        let result = await Task.detached(priority: .userInitiated) {
            (MacGameSaveSummary.read(for: game), MacGamePhotos.photos(gameTitle: title).count)
        }.value
        guard !Task.isCancelled else { return }
        saves = result.0
        photoCount = result.1
    }

    // MARK: Things to attend to

    @ViewBuilder
    private var notices: some View {
        if let verification = model.verificationState(for: game.id),
           MacLibraryIssue.problemStates.contains(verification.state) {
            FGWindow(title: "No puedo abrirlo", tab: FG.berry) {
                Text(MacLibraryIssue(game: game, verification: verification).explanation)
                    .fgText(.small)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if case .failed(let message) = artworkState {
            FGWindow(title: "La carátula", tab: FG.berry) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(message).fgText().fixedSize(horizontal: false, vertical: true)
                    Button(isManualArtwork ? "Elegir otra imagen" : "Probar otra vez") {
                        if isManualArtwork { actions.chooseArtwork(game.id) } else { rescanArtwork() }
                    }
                    .fgText()
                    .buttonStyle(FGPixelButtonStyle(face: .paper))
                }
            }
        }
    }

    private func rescanArtwork() {
        Task { await model.rescanArtwork(for: game.id) }
    }

    // MARK: Windows in the earth

    /// How to pause; MV/MZ games have their button on screen.
    static func pauseHint(for runtime: RuntimeKind) -> String? {
        switch runtime {
        case .rgss, .gm8: "Mientras juegas, F1 abre el menú de pausa."
        default: nil
        }
    }

    private var settings: some View {
        FGSection(title: "Este juego", footer: Self.pauseHint(for: game.runtimeKind)) {
            FGLinkRow(
                title: "Copias de partida", systemImage: "archivebox.fill",
                subtitle: "Haz una, súbela a iCloud o recupera otra."
            ) { actions.settings(game.id, .backups) }
                .accessibilityIdentifier("mac.game.backups")
            FGLinkRow(title: "Pantalla", systemImage: "display", subtitle: "Tamaño, pantalla completa y contador.") {
                actions.settings(game.id, .display)
            }
            FGLinkRow(title: "Teclado y mando", systemImage: "gamecontroller.fill", subtitle: "Qué hace cada tecla y cada botón.") {
                actions.settings(game.id, .controller)
            }
            FGLinkRow(
                title: "Avance rápido", systemImage: "forward.fill",
                value: fastForwardSpeed.displayName
            ) { actions.settings(game.id, .turbo) }
            if photoCount > 0 {
                FGLinkRow(title: "Fotos", systemImage: "camera.fill", value: "\(photoCount)") { actions.showPhotos(game.id) }
                    .accessibilityIdentifier("mac.game.photos")
            }
            artworkRow
        }
    }

    private var artworkRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            FGRowLabel(
                title: "Carátula", systemImage: "photo.fill",
                subtitle: artworkState.flatMap { $0.isBusy ? $0.accessibilityLabel : nil }
                    ?? (isManualArtwork ? "La que tú elegiste." : "La que he encontrado en el juego.")
            )
            FGFlowLayout(spacing: 8, lineSpacing: 8) {
                Button { actions.chooseArtwork(game.id) } label: { Text("Elegir imagen…").fgText() }
                if isManualArtwork {
                    Button { Task { await model.restoreAutomaticArtwork(for: game.id) } } label: { Text("La automática").fgText() }
                } else {
                    Button(action: rescanArtwork) { Text("Buscar otra vez").fgText() }
                }
            }
            .buttonStyle(FGChipStyle(isSelected: false))
            .disabled(model.isArtworkBusy(for: game.id))
        }
        .padding(.vertical, 8)
    }

    private var information: some View {
        FGSection(title: "Por dentro", tab: Color(rgb: 0x8A5037)) {
            FGValueRow(title: "Motor", systemImage: "cpu.fill", value: game.engine.displayName)
            FGValueRow(
                title: "Origen", systemImage: "folder.fill",
                value: game.sourceMode == .imported ? "Copia en FGplay" : "Carpeta vinculada"
            )
            if let version = game.version {
                FGValueRow(title: "Versión", systemImage: "tag.fill", value: version)
            }
            if model.hasCustomDisplayName(game.id) {
                FGValueRow(title: "Nombre original", systemImage: "character.cursor.ibeam", value: game.title)
            }
            FGNote(game.engine == .gameMaker8
                ? "Este juego de GameMaker 8 funciona con el motor propio de FGplay y guarda sus partidas en su propia carpeta."
                : "FGplay prepara el juego cada vez que lo abres. Sus archivos originales no se tocan.")
        }
        .accessibilityIdentifier("mac.game.information")
    }
}

// MARK: - Pictures

/// The pictures of a game, in Pictures › FGplay 2 › <game>. Only looks:
/// the folder is made when the first picture is taken.
enum MacGamePhotos {
    static func folder(gameTitle: String) -> URL? {
        let environment = ProcessInfo.processInfo.environment
        let root: URL
        if let override = environment["RPGMR_SCREENSHOT_ROOT"], !override.isEmpty {
            root = URL(fileURLWithPath: override, isDirectory: true)
        } else if let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first {
            root = pictures.appendingPathComponent("FGplay 2", isDirectory: true)
        } else {
            return nil
        }
        return root.appendingPathComponent(MacGameScreenshot.fileSafe(gameTitle), isDirectory: true)
    }

    struct Photo: Identifiable, Sendable {
        let url: URL
        let takenAt: Date
        var id: URL { url }
    }

    /// The newest first.
    static func photos(gameTitle: String) -> [Photo] {
        guard let folder = folder(gameTitle: gameTitle) else { return [] }
        return photos(in: folder)
    }

    static func photos(in folder: URL) -> [Photo] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles
        )) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "png" }
            .map { Photo(url: $0, takenAt: (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
            .sorted { $0.takenAt > $1.takenAt }
    }

    static func hasPhotos(gameTitle: String) -> Bool { !photos(gameTitle: gameTitle).isEmpty }
}

/// The album of a game: its pictures pinned to the wall of the house.
struct MacGamePhotosScreen: View {
    let title: String
    let onBack: () -> Void
    @State private var photos: [MacGamePhotos.Photo] = []
    @State private var isLoaded = false

    var body: some View {
        MacHousePage(title: "Fotos", maximumWidth: 1_040, onBack: onBack) {
            HStack(alignment: .firstTextBaseline) {
                FGHangingSign(title: title, count: photos.isEmpty ? nil : photos.count)
                Spacer(minLength: 12)
                if let folder = MacGamePhotos.folder(gameTitle: title), !photos.isEmpty {
                    Button("Abrir la carpeta") { NSWorkspace.shared.open(folder) }
                        .fgText()
                        .buttonStyle(FGPixelButtonStyle(face: .paper))
                }
            }
            if photos.isEmpty, isLoaded {
                FGWindow(title: "Aún no hay fotos", tab: FG.sky) {
                    Text("Mientras juegas, F1 abre el menú: ahí puedes hacer una foto.").fgText()
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 22)], spacing: 26) {
                ForEach(photos) { photo in
                    Button { NSWorkspace.shared.open(photo.url) } label: {
                        FGPolaroid(caption: FGWhen.text(photo.takenAt)) { MacPhotoThumbnail(url: photo.url) }
                            .modifier(FGHoverLift())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Abrir") { NSWorkspace.shared.open(photo.url) }
                        Button("Mostrar en el Finder") { NSWorkspace.shared.activateFileViewerSelecting([photo.url]) }
                    }
                    .onDrag { NSItemProvider(contentsOf: photo.url) ?? NSItemProvider() }
                    .accessibilityLabel("Foto de \(FGWhen.text(photo.takenAt, inSentence: true))")
                    .accessibilityHint("Abre la foto")
                }
            }
        }
        .task {
            let title = title
            photos = await Task.detached(priority: .userInitiated) { MacGamePhotos.photos(gameTitle: title) }.value
            isLoaded = true
        }
        .accessibilityIdentifier("mac.photos")
    }
}

private struct MacPhotoThumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color(rgb: 0x1D1230)
            if let image {
                // The game's own pixels stay sharp when the picture is enlarged.
                Image(decorative: image, scale: 1).resizable().interpolation(.medium).scaledToFill()
            }
        }
        .task(id: url) {
            let url = url
            image = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 640,
                ] as CFDictionary)
            }.value
        }
    }
}
