import AppKit
import CompatibilityKit
import Foundation
import ImageIO
import PlayerCore
import SwiftUI

/// The sections of the main window. The raw values are stored: the window
/// opens on the one it showed last.
enum MacLibrarySidebarDestination: String, CaseIterable, Identifiable, Sendable {
    case library
    case playing
    case pending
    case finished
    case favorites
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .library: "Todos"
        case .playing: "Jugando"
        case .pending: "Sin empezar"
        case .finished: "Terminados"
        case .favorites: "Favoritos"
        case .settings: "Ajustes"
        }
    }

    var helpText: String {
        switch self {
        case .library: "Todos tus juegos"
        case .playing: "Los que tienes a medias"
        case .pending: "Los que te esperan"
        case .finished: "Los que ya has terminado"
        case .favorites: "Los que has marcado con un corazón"
        case .settings: "El avance rápido, el paisaje, iCloud y lo demás"
        }
    }
}

enum MacGameCatalogSortOrder: String, CaseIterable, Identifiable, Sendable {
    case recentlyPlayed
    case title

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyPlayed: "Recientes"
        case .title: "Nombre"
        }
    }

    /// Where the player's choice is kept, as on iPhone and iPad.
    static let storageKey = "fgplay.library.sortOrder"
}

// MARK: - FGplay pieces for the Mac (see FGDesign.swift)

/// An HP-style bar for work whose length is unknown: a block runs along it.
struct MacFGIndeterminateBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            GeometryReader { proxy in
                let shape = PixelRoundedRect(step: 2, steps: 1)
                let blockWidth = max(24, proxy.size.width * 0.28)
                let travel = max(0, proxy.size.width - blockWidth - 6)
                let phase = reduceMotion
                    ? 0.5
                    : (sin(context.date.timeIntervalSinceReferenceDate * 2.2) + 1) / 2
                ZStack(alignment: .leading) {
                    shape.fill(FG.slateDeep)
                    shape.inset(by: 3)
                        .fill(FG.grass)
                        .frame(width: blockWidth)
                        .offset(x: travel * phase)
                    shape.strokeBorder(FG.ink, lineWidth: 2)
                }
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// Picks the game the "Continuar" card offers: the most recently played one.
enum MacContinueSelection {
    static func mostRecent(in games: [GameRecord]) -> GameRecord? {
        games.filter { $0.lastPlayedAt != nil }
            .max { ($0.lastPlayedAt ?? .distantPast) < ($1.lastPlayedAt ?? .distantPast) }
    }
}

/// Pure presentation rules of the Mac library, kept apart from the views so
/// they can be tested.
enum MacLibraryPresentation {
    /// Filters by the shown name (or the game's own title) and orders the
    /// catalog, favourites first within the chosen order.
    static func visibleGames(
        _ games: [GameRecord],
        query: String,
        sortOrder: MacGameCatalogSortOrder,
        displayTitle: (GameRecord) -> String = { $0.title },
        isFavorite: (UUID) -> Bool = { _ in false }
    ) -> [GameRecord] {
        var titles: [UUID: String] = [:]
        var favorites: Set<UUID> = []
        for game in games {
            titles[game.id] = displayTitle(game)
            if isFavorite(game.id) { favorites.insert(game.id) }
        }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = trimmedQuery.isEmpty
            ? games
            : games.filter { game in
                // "anil" finds «Añil», whatever the accents and the case.
                (titles[game.id] ?? game.title).localizedStandardContains(trimmedQuery)
                    || game.title.localizedStandardContains(trimmedQuery)
            }

        func titleComesFirst(_ left: GameRecord, _ right: GameRecord) -> Bool {
            let comparison = (titles[left.id] ?? left.title)
                .localizedStandardCompare(titles[right.id] ?? right.title)
            if comparison == .orderedSame {
                return left.id.uuidString < right.id.uuidString
            }
            return comparison == .orderedAscending
        }

        return filtered.sorted { left, right in
            let leftIsFavorite = favorites.contains(left.id)
            if leftIsFavorite != favorites.contains(right.id) { return leftIsFavorite }
            switch sortOrder {
            case .title:
                return titleComesFirst(left, right)
            case .recentlyPlayed:
                switch (left.lastPlayedAt, right.lastPlayedAt) {
                case let (leftDate?, rightDate?) where leftDate != rightDate:
                    return leftDate > rightDate
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return titleComesFirst(left, right)
                }
            }
        }
    }

    /// "14 oct · 5 h 12 min" from the last session and the total play time;
    /// nil when the game was never played.
    static func playedSummary(lastPlayedAt: Date?, playSeconds: TimeInterval) -> String? {
        var parts: [String] = []
        if let lastPlayedAt {
            parts.append(lastPlayedAt.formatted(
                .dateTime.day().month(.abbreviated).locale(spanish)
            ))
        }
        if let time = GamePlayStatsStore.formattedPlayTime(playSeconds) {
            parts.append(time)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Hace 2 horas · 5 h 12 min jugados" for the "Continuar" card.
    static func continueDetail(
        lastPlayedAt: Date?,
        playSeconds: TimeInterval,
        now: Date = Date()
    ) -> String? {
        var parts: [String] = []
        if let lastPlayedAt {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = spanish
            formatter.unitsStyle = .full
            let relative = formatter.localizedString(for: min(lastPlayedAt, now), relativeTo: now)
            parts.append(relative.prefix(1).uppercased() + relative.dropFirst())
        }
        if let time = GamePlayStatsStore.formattedPlayTime(playSeconds) {
            parts.append("\(time) jugados")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static let spanish = Locale(identifier: "es")
}

/// A game the library lists but cannot open: its folder is gone, unreadable
/// or no longer holds a game.
struct MacLibraryIssue: Identifiable {
    static let problemStates: Set<LibraryVerificationState> = [.missing, .invalid, .permissionRequired]

    let game: GameRecord
    let verification: LibraryVerificationUpdate

    var id: UUID { game.id }

    var explanation: String {
        switch verification.state {
        case .missing:
            return game.sourceMode == .external
                ? "No se encuentra la carpeta vinculada. Puede que se haya movido, renombrado o borrado, o que esté en un disco desconectado."
                : "No se encuentra la copia del juego en la carpeta de datos de FGplay."
        case .permissionRequired:
            return "FGplay no puede abrir la carpeta vinculada. Desvincúlala y vuelve a vincularla para darle permiso."
        default:
            let detail = verification.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return detail.isEmpty ? "La carpeta ya no contiene un juego compatible." : detail
        }
    }

    var folderPath: String? {
        (game.sourceURL ?? game.importedURL).map { $0.path(percentEncoded: false) }
    }
}

struct MacGameArtworkView: View {
    let iconURL: URL?
    let maximumPixelSize: Int
    var title = ""

    @State private var image: CGImage?
    @State private var cannotBeRead = false

    init(iconURL: URL?, maximumPixelSize: Int, title: String = "") {
        self.iconURL = iconURL
        self.maximumPixelSize = maximumPixelSize
        self.title = title
        // Seen a moment ago: the shelf changes its order without a blink.
        _image = State(initialValue: iconURL.flatMap { MacGameArtworkMemory.image(at: $0, maximumPixelSize: maximumPixelSize) })
    }

    var body: some View {
        ZStack {
            if image == nil {
                if iconURL == nil || cannotBeRead {
                    FGArtworkPlaceholder(title: title)
                } else {
                    // For an instant, while it is read.
                    Color(rgb: 0x1A1026)
                }
            }

            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: ArtworkRequestID(url: iconURL, maximumPixelSize: maximumPixelSize)) {
            await loadArtwork()
        }
    }

    @MainActor
    private func loadArtwork() async {
        image = iconURL.flatMap { MacGameArtworkMemory.image(at: $0, maximumPixelSize: maximumPixelSize) }
        guard let iconURL else { return }

        let image = await MacGameArtworkCache.shared.image(
            for: iconURL,
            maximumPixelSize: maximumPixelSize
        )
        guard !Task.isCancelled else { return }

        MacGameArtworkMemory.keep(image, at: iconURL, maximumPixelSize: maximumPixelSize)
        self.image = image
        cannotBeRead = image == nil
    }

    private struct ArtworkRequestID: Hashable {
        let url: URL?
        let maximumPixelSize: Int
    }
}

/// The covers last shown, at hand without waiting.
private enum MacGameArtworkMemory {
    // NSCache is internally synchronized.
    nonisolated(unsafe) private static let covers: NSCache<NSString, CGImage> = {
        let covers = NSCache<NSString, CGImage>()
        covers.countLimit = 48
        return covers
    }()

    static func image(at url: URL, maximumPixelSize: Int) -> CGImage? {
        covers.object(forKey: key(url, maximumPixelSize))
    }

    static func keep(_ image: CGImage?, at url: URL, maximumPixelSize: Int) {
        if let image {
            covers.setObject(image, forKey: key(url, maximumPixelSize))
        } else {
            covers.removeObject(forKey: key(url, maximumPixelSize))
        }
    }

    private static func key(_ url: URL, _ size: Int) -> NSString { "\(size)|\(url.path)" as NSString }
}

/// Bounded LRU cache containing only decoded, downsampled artwork. The detached
/// ImageIO task performs file I/O and decoding away from the main actor; the
/// SwiftUI view receives a ready-to-draw `CGImage` after awaiting it.
private actor MacGameArtworkCache {
    static let shared = MacGameArtworkCache()

    private struct FileSignature: Hashable, Sendable {
        let modifiedAt: Date?
        let fileSize: Int?

        nonisolated static func read(from url: URL) -> FileSignature {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return FileSignature(modifiedAt: values?.contentModificationDate, fileSize: values?.fileSize)
        }
    }

    private struct Key: Hashable, Sendable {
        let url: URL
        let maximumPixelSize: Int
        let fileSignature: FileSignature
    }

    private struct Entry: Sendable {
        let image: CGImage?
        let byteCost: Int
        let expiresAt: Date?
        var lastAccess: UInt64
    }

    private struct InFlight: Sendable {
        let generation: UUID
        let task: Task<CGImage?, Never>
        var consumers: Set<UUID>
        var didStoreResult: Bool
    }

    private let maximumItemCount = 48
    private let maximumByteCost = 24 * 1_024 * 1_024
    private let failedEntryLifetime: TimeInterval = 20
    private var entries: [Key: Entry] = [:]
    private var inFlight: [Key: InFlight] = [:]
    private var byteCost = 0
    private var accessClock: UInt64 = 0

    func image(for url: URL, maximumPixelSize: Int) async -> CGImage? {
        let standardizedURL = url.standardizedFileURL
        let signature = await Task.detached(priority: .utility) {
            FileSignature.read(from: standardizedURL)
        }.value
        guard !Task.isCancelled else { return nil }

        let key = Key(
            url: standardizedURL,
            maximumPixelSize: maximumPixelSize,
            fileSignature: signature
        )
        accessClock &+= 1

        if var cached = entries[key] {
            if let expiresAt = cached.expiresAt, expiresAt <= Date() {
                byteCost -= cached.byteCost
                entries.removeValue(forKey: key)
            } else {
                cached.lastAccess = accessClock
                entries[key] = cached
                return cached.image
            }
        }

        let consumerID = UUID()
        let generation: UUID
        let task: Task<CGImage?, Never>
        if var existing = inFlight[key] {
            existing.consumers.insert(consumerID)
            inFlight[key] = existing
            generation = existing.generation
            task = existing.task
        } else {
            let newGeneration = UUID()
            let scheduler = MacGameArtworkDecodeScheduler.shared
            let newTask = Task(priority: .utility) {
                await scheduler.decodeImage(at: key.url, maximumPixelSize: key.maximumPixelSize)
            }
            inFlight[key] = InFlight(
                generation: newGeneration,
                task: newTask,
                consumers: [consumerID],
                didStoreResult: false
            )
            generation = newGeneration
            task = newTask
        }

        return await withTaskCancellationHandler {
            let decodedImage = await task.value
            return completeRequest(
                for: key,
                generation: generation,
                consumerID: consumerID,
                image: decodedImage
            )
        } onCancel: {
            Task {
                await self.cancelRequest(
                    for: key,
                    generation: generation,
                    consumerID: consumerID
                )
            }
        }
    }

    private func completeRequest(
        for key: Key,
        generation: UUID,
        consumerID: UUID,
        image: CGImage?
    ) -> CGImage? {
        guard var load = inFlight[key],
              load.generation == generation,
              load.consumers.remove(consumerID) != nil else {
            return nil
        }

        if !load.didStoreResult {
            store(image, for: key)
            load.didStoreResult = true
        }

        if load.consumers.isEmpty {
            inFlight.removeValue(forKey: key)
        } else {
            inFlight[key] = load
        }
        return image
    }

    private func cancelRequest(for key: Key, generation: UUID, consumerID: UUID) {
        guard var load = inFlight[key],
              load.generation == generation,
              load.consumers.remove(consumerID) != nil else {
            return
        }

        if load.consumers.isEmpty {
            load.task.cancel()
            inFlight.removeValue(forKey: key)
        } else {
            inFlight[key] = load
        }
    }

    private func store(_ image: CGImage?, for key: Key) {
        accessClock &+= 1
        let imageByteCost = image.map { $0.bytesPerRow * $0.height } ?? 0
        let expiration = image == nil ? Date().addingTimeInterval(failedEntryLifetime) : nil
        if let replaced = entries.updateValue(
            Entry(
                image: image,
                byteCost: imageByteCost,
                expiresAt: expiration,
                lastAccess: accessClock
            ),
            forKey: key
        ) {
            byteCost -= replaced.byteCost
        }
        byteCost += imageByteCost
        trimIfNeeded()
    }

    private func trimIfNeeded() {
        while entries.count > maximumItemCount || byteCost > maximumByteCost {
            guard let leastRecentlyUsed = entries.min(by: { $0.value.lastAccess < $1.value.lastAccess }) else {
                break
            }
            byteCost -= leastRecentlyUsed.value.byteCost
            entries.removeValue(forKey: leastRecentlyUsed.key)
        }
    }
}

/// Serializes ImageIO work independently of view lifetime and caps expensive
/// decoding to three concurrent operations for base Apple Silicon machines.
private actor MacGameArtworkDecodeScheduler {
    static let shared = MacGameArtworkDecodeScheduler(maximumConcurrentDecodes: 3)

    private struct PendingRequest {
        let id: UUID
        let url: URL
        let maximumPixelSize: Int
        let continuation: CheckedContinuation<CGImage?, Never>
    }

    private struct RunningRequest {
        let task: Task<CGImage?, Never>
        let continuation: CheckedContinuation<CGImage?, Never>
    }

    private let maximumConcurrentDecodes: Int
    private var pending: [PendingRequest] = []
    private var running: [UUID: RunningRequest] = [:]
    private var cancelledBeforeEnqueue: Set<UUID> = []

    init(maximumConcurrentDecodes: Int) {
        self.maximumConcurrentDecodes = max(1, maximumConcurrentDecodes)
    }

    func decodeImage(at url: URL, maximumPixelSize: Int) async -> CGImage? {
        let requestID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                enqueue(
                    PendingRequest(
                        id: requestID,
                        url: url,
                        maximumPixelSize: maximumPixelSize,
                        continuation: continuation
                    )
                )
            }
        } onCancel: {
            Task { await self.cancel(requestID) }
        }
    }

    private func enqueue(_ request: PendingRequest) {
        if cancelledBeforeEnqueue.remove(request.id) != nil {
            request.continuation.resume(returning: nil)
            return
        }
        pending.append(request)
        startPendingWork()
    }

    private func startPendingWork() {
        while running.count < maximumConcurrentDecodes, !pending.isEmpty {
            let request = pending.removeFirst()
            let task = Task.detached(priority: .utility) { () -> CGImage? in
                guard !Task.isCancelled else { return nil }
                return autoreleasepool {
                    guard !Task.isCancelled else { return nil }
                    return Self.downsampledImage(
                        at: request.url,
                        maximumPixelSize: request.maximumPixelSize
                    )
                }
            }
            running[request.id] = RunningRequest(task: task, continuation: request.continuation)

            Task {
                let result = await task.value
                finish(request.id, result: task.isCancelled ? nil : result)
            }
        }
    }

    private func cancel(_ requestID: UUID) {
        if let index = pending.firstIndex(where: { $0.id == requestID }) {
            let request = pending.remove(at: index)
            request.continuation.resume(returning: nil)
            return
        }
        if let request = running[requestID] {
            request.task.cancel()
            return
        }
        cancelledBeforeEnqueue.insert(requestID)
    }

    private func finish(_ requestID: UUID, result: CGImage?) {
        guard let request = running.removeValue(forKey: requestID) else { return }
        request.continuation.resume(returning: result)
        startPendingWork()
    }

    nonisolated private static func downsampledImage(at url: URL, maximumPixelSize: Int) -> CGImage? {
        guard maximumPixelSize > 0,
              let source = CGImageSourceCreateWithURL(url as CFURL, [
                  kCGImageSourceShouldCache: false
              ] as CFDictionary) else {
            return nil
        }

        guard !Task.isCancelled else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
