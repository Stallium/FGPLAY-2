import Foundation

/// Stores opaque diagnostic payloads in a dedicated directory. All methods are
/// serialized, including export, so a report never races this store's pruning.
/// Only recognized, regular, non-symlink files belong to the retention policy.
public final class DiagnosticArchiveStore: @unchecked Sendable {
    public enum Category: String, Codable, Sendable {
        case metric
        case diagnostic
    }

    public struct Policy: Sendable {
        public static let production = Policy(
            maximumBytes: 16 * 1024 * 1024, maximumFiles: 64,
            maximumPayloadBytes: 4 * 1024 * 1024,
            metricLifetime: 30 * 86_400, diagnosticLifetime: 90 * 86_400
        )
        public let maximumBytes: Int
        public let maximumFiles: Int
        public let maximumPayloadBytes: Int
        public let metricLifetime: TimeInterval
        public let diagnosticLifetime: TimeInterval

        public init(maximumBytes: Int, maximumFiles: Int, maximumPayloadBytes: Int,
                    metricLifetime: TimeInterval, diagnosticLifetime: TimeInterval) {
            self.maximumBytes = max(1, maximumBytes)
            self.maximumFiles = max(1, maximumFiles)
            self.maximumPayloadBytes = max(1, min(maximumBytes, maximumPayloadBytes))
            self.metricLifetime = max(0, metricLifetime)
            self.diagnosticLifetime = max(0, diagnosticLifetime)
        }
    }

    public enum ArchiveError: Error, LocalizedError {
        case oversizedPayload(actual: Int, maximum: Int)
        case unsafeDirectory
        case invalidDate

        public var errorDescription: String? {
            switch self {
            case let .oversizedPayload(actual, maximum):
                return "El informe ocupa \(actual) bytes y supera el límite de \(maximum)."
            case .unsafeDirectory:
                return "La carpeta de diagnósticos no es una carpeta local válida."
            case .invalidDate:
                return "La fecha del informe no es válida."
            }
        }
    }

    public struct RetentionResult: Sendable {
        public let retainedFiles: Int
        public let retainedBytes: Int
        public let removedFiles: Int
    }

    public struct AppendResult: Sendable {
        public let filename: String
        /// A routine metric may be dropped when the quota is held by incidents.
        public let retained: Bool
        public let retention: RetentionResult
    }

    private struct Entry {
        let url: URL
        let category: Category
        let timestamp: Date
        let bytes: Int
    }

    private let directory: URL
    private let policy: Policy
    private let lock = NSLock()
    private let files = FileManager.default
    // Accept previous MetricKit names as well as collision-resistant new names.
    // No enumeration of saves, native logs, subfolders or arbitrary JSON files.
    private static let ownedName = try! NSRegularExpression(
        pattern: "^(metric|diagnostic)-([0-9]{1,16})-([0-9]+|[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12})\\.json$"
    )

    public init(directory: URL, policy: Policy = .production) {
        // Foundation may shorten /private/var back to the OS alias /var when
        // standardizing, even after the caller resolved the path physically.
        self.directory = directory
        self.policy = policy
    }

    public func append(_ payload: Data, category: Category,
                       now: Date = Date()) throws -> AppendResult {
        lock.lock()
        defer { lock.unlock() }
        guard payload.count <= policy.maximumPayloadBytes else {
            throw ArchiveError.oversizedPayload(actual: payload.count, maximum: policy.maximumPayloadBytes)
        }
        let milliseconds = now.timeIntervalSince1970 * 1_000
        guard milliseconds.isFinite, milliseconds >= 0, milliseconds < 1e16 else {
            throw ArchiveError.invalidDate
        }
        try prepareDirectory()
        let name = "\(category.rawValue)-\(Int64(milliseconds))-\(UUID().uuidString).json"
        let destination = directory.appendingPathComponent(name, isDirectory: false)
        // If the write fails, existing evidence is untouched. Pruning runs only
        // after a durable atomic replacement; the transient extra space is at
        // most one bounded payload (plus Foundation's atomic-write temporary).
        try payload.write(to: destination, options: .atomic)
        let retention = try pruneUnlocked(now: now)
        return AppendResult(filename: name, retained: files.fileExists(atPath: destination.path), retention: retention)
    }

    @discardableResult
    public func prune(now: Date = Date()) throws -> RetentionResult {
        lock.lock()
        defer { lock.unlock() }
        try prepareDirectory()
        return try pruneUnlocked(now: now)
    }

    /// A local, self-contained JSON report. JSON payloads stay readable; damaged
    /// or opaque payloads are preserved as base64, never parsed as instructions.
    /// The caller explicitly decides where to save/share this returned data.
    public func exportReport(context: [String: String] = [:], now: Date = Date()) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        try prepareDirectory()
        _ = try pruneUnlocked(now: now)
        var payloads: [[String: Any]] = []
        for entry in try entries().sorted(by: { $0.url.lastPathComponent < $1.url.lastPathComponent }) {
            // Bounded by the archive quota. Do not silently produce an incomplete
            // report if an actual read fails (e.g. data protection or disk error).
            let data = try Data(contentsOf: entry.url)
            var item: [String: Any] = [
                "filename": entry.url.lastPathComponent,
                "category": entry.category.rawValue,
                "recordedAt": entry.timestamp.timeIntervalSince1970,
                "bytes": data.count
            ]
            if let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
                item["payload"] = json
            } else {
                item["payloadBase64"] = data.base64EncodedString()
                item["encoding"] = "base64"
            }
            payloads.append(item)
        }
        return try JSONSerialization.data(withJSONObject: [
            "schema": 1, "exportedAt": now.timeIntervalSince1970,
            "context": context, "payloads": payloads
        ], options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
    }

    private func prepareDirectory() throws {
        guard directory.isFileURL else { throw ArchiveError.unsafeDirectory }
        // Reject app/user symlink components, including an existing ancestor of
        // a not-yet created directory. Darwin's fixed /var and /tmp aliases are
        // the only exceptions, and only when they point to the expected path.
        var component = directory
        while component.path != "/" {
            if let attributes = try? files.attributesOfItem(atPath: component.path),
               attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                let path = component.path
                let target = try files.destinationOfSymbolicLink(atPath: path)
                let expected = path == "/var" ? "/private/var" : path == "/tmp" ? "/private/tmp" : nil
                guard let expected, target == expected || "/" + target == expected else {
                    throw ArchiveError.unsafeDirectory
                }
            }
            component.deleteLastPathComponent()
        }
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw ArchiveError.unsafeDirectory
        }
        var excludedDirectory = directory
        var excludedValues = URLResourceValues()
        excludedValues.isExcludedFromBackup = true
        try excludedDirectory.setResourceValues(excludedValues)
    }

    private func entries() throws -> [Entry] {
        let urls = try files.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey], options: [])
        return try urls.compactMap { url in
            let name = url.lastPathComponent
            let range = NSRange(name.startIndex..<name.endIndex, in: name)
            guard let match = Self.ownedName.firstMatch(in: name, range: range),
                  let categoryRange = Range(match.range(at: 1), in: name),
                  let timestampRange = Range(match.range(at: 2), in: name),
                  let category = Category(rawValue: String(name[categoryRange])),
                  let milliseconds = Double(name[timestampRange]) else { return nil }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return Entry(url: url, category: category,
                         timestamp: Date(timeIntervalSince1970: milliseconds / 1_000),
                         bytes: values.fileSize ?? 0)
        }
    }

    private func pruneUnlocked(now: Date) throws -> RetentionResult {
        guard now.timeIntervalSince1970.isFinite else { throw ArchiveError.invalidDate }
        // Incidents outrank metrics; newest entries win within their category.
        // The byte/count limits remain absolute even for incidents or legacy files.
        let candidates = try entries().sorted {
            if $0.category != $1.category { return $0.category == .diagnostic }
            if $0.timestamp != $1.timestamp { return $0.timestamp > $1.timestamp }
            return $0.url.lastPathComponent > $1.url.lastPathComponent
        }
        var bytes = 0, count = 0, removed = 0
        for entry in candidates {
            let lifetime = entry.category == .diagnostic ? policy.diagnosticLifetime : policy.metricLifetime
            let expired = now.timeIntervalSince(entry.timestamp) > lifetime
            if expired || count >= policy.maximumFiles || entry.bytes > policy.maximumBytes - bytes {
                try files.removeItem(at: entry.url)
                removed += 1
            } else {
                bytes += entry.bytes
                count += 1
            }
        }
        return RetentionResult(retainedFiles: count, retainedBytes: bytes, removedFiles: removed)
    }
}
