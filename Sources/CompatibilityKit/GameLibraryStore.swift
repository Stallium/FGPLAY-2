import CoreData // CocoaError.validationMissingMandatoryProperty
import Foundation

public actor GameLibraryStore {
    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let saveFaultInjector: (@Sendable () throws -> Void)?

    public init(fileURL: URL? = nil) throws {
        self.fileURL = try fileURL ?? AppPaths.libraryFile
        saveFaultInjector = nil
        encoder = JSONEncoder()
        decoder = JSONDecoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    /// Internal persistence seam used to prove coordinator rollback behavior.
    /// Production callers always use the public initializer above.
    init(
        fileURL: URL,
        saveFaultInjector: @escaping @Sendable () throws -> Void
    ) {
        self.fileURL = fileURL
        self.saveFaultInjector = saveFaultInjector
        encoder = JSONEncoder()
        decoder = JSONDecoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    public func load() throws -> [GameRecord] {
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
            return []
        }
        let data = try Data(contentsOf: fileURL)
        return try decoder.decode([GameRecord].self, from: data)
    }

    public func save(_ records: [GameRecord]) throws {
        try saveFaultInjector?()
        let data = try encoder.encode(records.sorted { lhs, rhs in
            lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        })
        try AppPaths.ensureDirectoryExists(at: fileURL.deletingLastPathComponent())
        try data.write(to: fileURL, options: .atomic)
    }

    public func upsert(_ record: GameRecord) throws -> [GameRecord] {
        var current = try load()
        if let index = current.firstIndex(where: { $0.id == record.id }) {
            current[index] = record
        } else {
            current.append(record)
        }
        try save(current)
        return current
    }

    /// Atomically applies a field-level mutation to the latest persisted
    /// record. Callers that performed asynchronous work must use this instead
    /// of writing the stale snapshot they started with.
    public func mutate(
        recordID: UUID,
        _ mutation: @Sendable (GameRecord) throws -> GameRecord
    ) throws -> GameRecord {
        var current = try load()
        guard let index = current.firstIndex(where: { $0.id == recordID }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let updated = try mutation(current[index])
        guard updated.id == recordID else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        current[index] = updated
        try save(current)
        return updated
    }

    public func remove(recordID: UUID) throws -> [GameRecord] {
        let next = try load().filter { $0.id != recordID }
        try save(next)
        return next
    }
}
