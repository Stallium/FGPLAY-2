import Foundation

public actor SecurityScopedBookmarkStore {
    private let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(fileURL: URL? = nil) throws {
        self.fileURL = try fileURL ?? AppPaths.bookmarksFile
    }

    public func save(url: URL, for gameID: UUID) throws {
        var bookmarks = try loadBookmarks()
#if os(macOS)
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
#else
        let data = try url.bookmarkData()
#endif
        bookmarks[gameID.uuidString] = data.base64EncodedString()
        try persist(bookmarks)
    }

    public func resolveURL(for gameID: UUID) throws -> URL? {
        let bookmarks = try loadBookmarks()
        guard let encoded = bookmarks[gameID.uuidString], let data = Data(base64Encoded: encoded) else {
            return nil
        }

        var isStale = false
        #if os(macOS)
        let resolved = try URL(
            resolvingBookmarkData: data,
            options: [.withoutUI, .withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        #else
        let resolved = try URL(
            resolvingBookmarkData: data,
            options: [.withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        #endif

        if isStale {
            try save(url: resolved, for: gameID)
        }
        return resolved
    }

    public func remove(for gameID: UUID) throws {
        var bookmarks = try loadBookmarks()
        guard bookmarks.removeValue(forKey: gameID.uuidString) != nil else { return }
        try persist(bookmarks)
    }

    private func loadBookmarks() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
            return [:]
        }
        let data = try Data(contentsOf: fileURL)
        return try decoder.decode([String: String].self, from: data)
    }

    private func persist(_ bookmarks: [String: String]) throws {
        let data = try encoder.encode(bookmarks)
        try AppPaths.ensureDirectoryExists(at: fileURL.deletingLastPathComponent())
        try data.write(to: fileURL, options: .atomic)
    }
}
