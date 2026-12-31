import Combine
import Foundation

/// Compressed games that reach the app from outside: opened or shared from
/// Files, Safari, Discord or the Finder, or chosen with the "+" button. They
/// are offered one at a time and nothing is added until the player says so.
@MainActor
public final class IncomingGameFiles: ObservableObject {
    public struct Offer: Identifiable, Equatable, Sendable {
        public enum State: Equatable, Sendable {
            case reading
            case ready(GameArchiveSummary)
            case failed(String)
        }

        public let id = UUID()
        public let url: URL
        /// Chosen inside the app to be added, so a new game needs no further
        /// question.
        public let wasPicked: Bool
        public internal(set) var state = State.reading
    }

    public static let shared = IncomingGameFiles(temporaryCopyFolders: temporaryCopyFolders)

    /// The file on offer. The next one waits until `finish` is called for it.
    @Published public private(set) var offer: Offer?

    private var waiting: [Offer] = []
    private var accepted: URL?
    private let temporaryCopyFolders: [URL]
    private let read: @Sendable (URL) throws -> GameArchiveSummary

    public init(
        temporaryCopyFolders: [URL],
        read: @escaping @Sendable (URL) throws -> GameArchiveSummary = IncomingGameFiles.read
    ) {
        self.temporaryCopyFolders = temporaryCopyFolders
        self.read = read
    }

    /// Files that are offered: compressed games, and the console games that
    /// only get an explanation.
    public nonisolated static func recognizes(_ url: URL) -> Bool {
        GameArchiveFormat.isArchiveName(url) || ConsoleGameFile(url: url) != nil
    }

    public func receive(_ urls: [URL], picked: Bool = false) {
        for url in urls where url.isFileURL {
            let known = [offer?.url, accepted].compactMap { $0 } + waiting.map(\.url)
            guard !known.contains(where: { Self.path($0) == Self.path(url) }) else { continue }
            waiting.append(Offer(url: url, wasPicked: picked))
        }
        offerNext()
    }

    /// Files the system copied for the app that nobody answered about because
    /// it was closed first. Without this they would take space forever.
    public func receiveLeftovers() {
        let leftovers = temporaryCopyFolders.flatMap { folder in
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        }
        receive(leftovers.filter(Self.recognizes).sorted { $0.path < $1.path })
    }

    /// The player wants the file on offer: the caller imports it and then
    /// calls `finish`.
    public func accept() -> URL? {
        guard let url = offer?.url else { return nil }
        accepted = url
        offer = nil
        return url
    }

    public func decline() {
        guard let url = offer?.url else { return }
        offer = nil
        finish(url)
    }

    /// Done with a file, imported or not: its copy goes if the system made one
    /// for the app. The player's own file is never touched.
    public func finish(_ url: URL) {
        if isTemporaryCopy(url) { try? FileManager.default.removeItem(at: url) }
        if accepted == url { accepted = nil }
        offerNext()
    }

    func isTemporaryCopy(_ url: URL) -> Bool {
        temporaryCopyFolders.contains { Self.path(url).hasPrefix(Self.path($0) + "/") }
    }

    private func offerNext() {
        guard offer == nil, accepted == nil, !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        offer = next
        let read = read
        Task { [weak self] in
            let state = await Task.detached(priority: .userInitiated) { () -> Offer.State in
                do {
                    return .ready(try read(next.url))
                } catch {
                    return .failed(error.localizedDescription)
                }
            }.value
            // It may have been declined while a slow file was downloading.
            guard let self, self.offer?.id == next.id else { return }
            self.offer?.state = state
        }
    }

    /// Reads the index through file coordination, so that a file still in
    /// iCloud Drive is downloaded first.
    public nonisolated static func read(_ url: URL) throws -> GameArchiveSummary {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<GameArchiveSummary, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: url, options: [.withoutChanges], error: &coordinationError
        ) { readableURL in
            result = Result {
                let summary = try GameArchiveSummary.read(readableURL)
                guard GameArchiveExtractor.canExtract(summary.format) else {
                    throw GameArchiveError.formatUnavailable(summary.format)
                }
                return summary
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    /// Where iOS leaves the copies it makes when an app hands over a file. On
    /// the Mac the app always gets the player's own file.
    private static var temporaryCopyFolders: [URL] {
        #if os(iOS)
        [FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox", isDirectory: true)]
        #else
        []
        #endif
    }

    private nonisolated static func path(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
