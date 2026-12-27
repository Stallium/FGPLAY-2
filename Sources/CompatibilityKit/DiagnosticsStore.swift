import Foundation

public actor DiagnosticsStore {
    public struct RetentionPolicy: Hashable, Sendable {
        public static let production = RetentionPolicy(
            maximumBytesPerGame: 20 * 1024 * 1024,
            maximumLaunchSessionsPerGame: 20
        )

        public let maximumBytesPerGame: Int
        public let maximumLaunchSessionsPerGame: Int

        public init(
            maximumBytesPerGame: Int,
            maximumLaunchSessionsPerGame: Int
        ) {
            self.maximumBytesPerGame = max(4 * 1024, maximumBytesPerGame)
            self.maximumLaunchSessionsPerGame = max(1, maximumLaunchSessionsPerGame)
        }
    }

    public struct ReadIssue: Codable, Hashable, Sendable, Identifiable {
        public let lineNumber: Int
        public let errorDescription: String
        public let linePreview: String

        public var id: String { "\(lineNumber):\(errorDescription)" }

        public init(lineNumber: Int, errorDescription: String, linePreview: String) {
            self.lineNumber = lineNumber
            self.errorDescription = errorDescription
            self.linePreview = linePreview
        }
    }

    private struct ReadResult {
        let diagnostics: [RuntimeDiagnostics]
        let issues: [ReadIssue]
    }

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let retentionPolicy: RetentionPolicy
    private let directoryURL: URL?
    private let lineSeparator = Data([0x0A])
    private var lastRetentionLaunchIDByGame: [UUID: UUID] = [:]
    private static let latestSessionSummaryScanLimit = 2_000
    private static let tailReadChunkSize = 64 * 1024

    public init(
        retentionPolicy: RetentionPolicy = .production,
        directoryURL: URL? = nil
    ) {
        self.retentionPolicy = retentionPolicy
        self.directoryURL = directoryURL
        encoder = JSONEncoder()
        decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    public func append(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) throws {
        try appendBatch([diagnostic], for: gameID)
    }

    public func appendBatch(_ diagnostics: [RuntimeDiagnostics], for gameID: UUID) throws {
        let aggregated = Self.aggregateConsecutive(diagnostics)
        guard !aggregated.isEmpty else { return }

        try ensureMigratedIfNeeded(for: gameID)
        let url = try ndjsonURL(for: gameID)
        if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil)
        }

        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()

        for diagnostic in aggregated {
            try handle.write(contentsOf: try encodedNDJSONLine(for: diagnostic))
        }
        try handle.synchronize()

        let newestLaunchID = aggregated.reversed().compactMap(\.launchID).first
        try enforceRetentionIfNeeded(
            for: gameID,
            at: url,
            newestLaunchID: newestLaunchID
        )
    }

    public func load(for gameID: UUID) throws -> [RuntimeDiagnostics] {
        try ensureMigratedIfNeeded(for: gameID)
        return try readNDJSON(for: gameID).diagnostics
    }

    public func tail(for gameID: UUID, limit: Int) throws -> [RuntimeDiagnostics] {
        guard limit > 0 else { return [] }
        return try readNDJSONTail(for: gameID, limit: limit).diagnostics
    }

    public func loadLatestSession(for gameID: UUID) throws -> [RuntimeDiagnostics] {
        try latestSessionDiagnostics(from: load(for: gameID))
    }

    public func tailLatestSession(for gameID: UUID, limit: Int) throws -> [RuntimeDiagnostics] {
        guard limit > 0 else { return [] }
        let scanLimit = max(limit, Self.latestSessionSummaryScanLimit)
        let diagnostics = try readNDJSONTail(for: gameID, limit: scanLimit).diagnostics
        guard let latestLaunchID = diagnostics.reversed().compactMap(\.launchID).first else {
            return Array(diagnostics.suffix(limit))
        }

        let latestDiagnostics = diagnostics.filter { $0.launchID == latestLaunchID }
        return Array(latestDiagnostics.suffix(limit))
    }

    public func summary(for gameID: UUID, topCount: Int = 3) throws -> RuntimeDiagnosticsSummary {
        let diagnostics = try load(for: gameID)
        return summarize(diagnostics, topCount: topCount)
    }

    public func summaryLatestSession(for gameID: UUID, topCount: Int = 3) throws -> RuntimeDiagnosticsSummary {
        let diagnostics = try tailLatestSession(for: gameID, limit: Self.latestSessionSummaryScanLimit)
        return summarize(diagnostics, topCount: topCount)
    }

    public func readIssues(for gameID: UUID) throws -> [ReadIssue] {
        try ensureMigratedIfNeeded(for: gameID)
        return try readNDJSON(for: gameID).issues
    }

    private func summarize(_ diagnostics: [RuntimeDiagnostics], topCount: Int) -> RuntimeDiagnosticsSummary {
        guard !diagnostics.isEmpty else {
            return RuntimeDiagnosticsSummary()
        }

        var totalEvents = 0
        var warningEvents = 0
        var errorEvents = 0
        var launchID: UUID?
        var lastTimestamp: Date?
        var topCounts: [String: RuntimeDiagnosticsSummary.TopMessage] = [:]

        for diagnostic in diagnostics {
            totalEvents += diagnostic.occurrences
            switch diagnostic.severity {
            case .info:
                break
            case .warning:
                warningEvents += diagnostic.occurrences
            case .error:
                errorEvents += diagnostic.occurrences
            }
            if let currentLast = lastTimestamp {
                lastTimestamp = max(currentLast, diagnostic.lastTimestamp)
            } else {
                lastTimestamp = diagnostic.lastTimestamp
            }
            launchID = diagnostic.launchID ?? launchID

            let key = "\(diagnostic.severity.rawValue)|\(diagnostic.source)|\(Self.normalizedTopMessageKey(diagnostic.message))"
            if var existing = topCounts[key] {
                existing.occurrences += diagnostic.occurrences
                topCounts[key] = existing
            } else {
                topCounts[key] = RuntimeDiagnosticsSummary.TopMessage(
                    source: diagnostic.source,
                    severity: diagnostic.severity,
                    message: diagnostic.message,
                    occurrences: diagnostic.occurrences
                )
            }
        }

        let topMessages = topCounts.values
            .sorted {
                if $0.occurrences == $1.occurrences {
                    return $0.message < $1.message
                }
                return $0.occurrences > $1.occurrences
            }
            .prefix(topCount)

        return RuntimeDiagnosticsSummary(
            totalEvents: totalEvents,
            warningEvents: warningEvents,
            errorEvents: errorEvents,
            launchID: launchID,
            lastTimestamp: lastTimestamp,
            topMessages: Array(topMessages)
        )
    }

    private func ensureMigratedIfNeeded(for gameID: UUID) throws {
        let ndjsonURL = try ndjsonURL(for: gameID)
        if FileManager.default.fileExists(atPath: ndjsonURL.path(percentEncoded: false)) {
            return
        }

        let legacyURL = try legacyJSONURL(for: gameID)
        guard FileManager.default.fileExists(atPath: legacyURL.path(percentEncoded: false)) else {
            return
        }

        let data = try Data(contentsOf: legacyURL)
        let decoded = try decoder.decode([RuntimeDiagnostics].self, from: data)
        let aggregated = Self.aggregateConsecutive(decoded)

        // Publish only a complete, bounded replacement. An interrupted or failed
        // migration leaves the legacy evidence available for the next attempt.
        let stagingURL = ndjsonURL.deletingLastPathComponent()
            .appendingPathComponent(".diagnostics-migration-\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: stagingURL.path(percentEncoded: false), contents: nil)
        defer { try? FileManager.default.removeItem(at: stagingURL) }
        let handle = try FileHandle(forWritingTo: stagingURL)
        defer { try? handle.close() }
        for diagnostic in aggregated {
            try handle.write(contentsOf: try encodedNDJSONLine(for: diagnostic))
        }
        try handle.synchronize()
        try handle.close()
        try enforceRetentionIfNeeded(for: gameID, at: stagingURL,
            newestLaunchID: aggregated.reversed().compactMap(\.launchID).first, force: true)
        try FileManager.default.moveItem(at: stagingURL, to: ndjsonURL)
        try? FileManager.default.removeItem(at: legacyURL)
    }

    private func readNDJSON(for gameID: UUID) throws -> ReadResult {
        let url = try ndjsonURL(for: gameID)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return ReadResult(diagnostics: [], issues: [])
        }

        try enforceRetentionIfNeeded(for: gameID, at: url, newestLaunchID: nil)
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else {
            return ReadResult(diagnostics: [], issues: [])
        }

        let lines = data
            .split(separator: 0x0A, omittingEmptySubsequences: true)
            .map { slice -> Data in
                var line = Data(slice)
                if line.last == 0x0D {
                    line.removeLast()
                }
                return line
            }
            .filter { !$0.isEmpty }

        var diagnostics: [RuntimeDiagnostics] = []
        var issues: [ReadIssue] = []
        diagnostics.reserveCapacity(lines.count)
        issues.reserveCapacity(4)

        for (lineOffset, line) in lines.enumerated() {
            do {
                let decoded = try decoder.decode(RuntimeDiagnostics.self, from: line)
                diagnostics.append(decoded)
            } catch {
                let preview = String(decoding: line.prefix(240), as: UTF8.self)
                issues.append(
                    ReadIssue(
                        lineNumber: lineOffset + 1,
                        errorDescription: error.localizedDescription,
                        linePreview: preview
                    )
                )
                continue
            }
        }

        return ReadResult(
            diagnostics: Self.aggregateConsecutive(diagnostics),
            issues: issues
        )
    }

    private func readNDJSONTail(for gameID: UUID, limit: Int) throws -> ReadResult {
        guard limit > 0 else {
            return ReadResult(diagnostics: [], issues: [])
        }

        try ensureMigratedIfNeeded(for: gameID)
        let url = try ndjsonURL(for: gameID)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return ReadResult(diagnostics: [], issues: [])
        }

        try enforceRetentionIfNeeded(for: gameID, at: url, newestLaunchID: nil)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let fileSize = try handle.seekToEnd()
        guard fileSize > 0 else {
            return ReadResult(diagnostics: [], issues: [])
        }

        var offset = fileSize
        var buffer = Data()
        var newlineCount = 0
        while offset > 0 && newlineCount <= limit {
            let chunkSize = Int(min(UInt64(Self.tailReadChunkSize), offset))
            offset -= UInt64(chunkSize)
            try handle.seek(toOffset: offset)
            let chunk = handle.readData(ofLength: chunkSize)
            buffer.insert(contentsOf: chunk, at: 0)
            newlineCount = buffer.reduce(into: 0) { count, byte in
                if byte == 0x0A {
                    count += 1
                }
            }
        }

        var lines = buffer
            .split(separator: 0x0A, omittingEmptySubsequences: true)
            .map { slice -> Data in
                var line = Data(slice)
                if line.last == 0x0D {
                    line.removeLast()
                }
                return line
            }
            .filter { !$0.isEmpty }

        if offset > 0, !lines.isEmpty {
            lines.removeFirst()
        }
        if lines.count > limit {
            lines = Array(lines.suffix(limit))
        }

        var diagnostics: [RuntimeDiagnostics] = []
        var issues: [ReadIssue] = []
        diagnostics.reserveCapacity(lines.count)

        for (lineOffset, line) in lines.enumerated() {
            do {
                diagnostics.append(try decoder.decode(RuntimeDiagnostics.self, from: line))
            } catch {
                let preview = String(decoding: line.prefix(240), as: UTF8.self)
                issues.append(
                    ReadIssue(
                        lineNumber: lineOffset + 1,
                        errorDescription: error.localizedDescription,
                        linePreview: preview
                    )
                )
            }
        }

        return ReadResult(
            diagnostics: Self.aggregateConsecutive(diagnostics),
            issues: issues
        )
    }

    private func encodedNDJSONLine(for diagnostic: RuntimeDiagnostics) throws -> Data {
        // A single huge error previously survived byte retention because it
        // always kept at least one line. Keep its identity, severity and dates,
        // but bound text before sanitizing/JSON escaping it. Never split a UTF-8
        // scalar or persist a broken JSON suffix just to satisfy the quota.
        let maximum = retentionPolicy.maximumBytesPerGame
        var textBudget = maximum
        while true {
            var bounded = diagnostic
            bounded.message = Self.boundedDiagnosticText(diagnostic.message, bytes: textBudget)
            bounded.source = Self.boundedDiagnosticText(diagnostic.source, bytes: textBudget)
            var data = try encoder.encode(persistableDiagnostic(bounded))
            data.append(lineSeparator)
            if data.count <= maximum { return data }
            // Metadata without text fits the policy's minimum 4 KiB. If that
            // ever changes, fail explicitly instead of writing an oversized row.
            guard textBudget > 0 else { throw CocoaError(.fileWriteOutOfSpace) }
            textBudget /= 2
        }
    }

    private static func boundedDiagnosticText(_ value: String, bytes maximum: Int) -> String {
        // utf8.count can be O(n); the bounded index stops after the permitted
        // prefix instead of scanning an unbounded log line on every attempt.
        guard let limit = value.utf8.index(value.utf8.startIndex, offsetBy: maximum,
                                          limitedBy: value.utf8.endIndex),
              limit != value.utf8.endIndex else { return value }
        var prefix = ""
        var bytes = 0
        for scalar in value.unicodeScalars {
            let code = scalar.value
            let count = code <= 0x7f ? 1 : code <= 0x7ff ? 2 : code <= 0xffff ? 3 : 4
            if count > maximum - bytes { break }
            prefix.unicodeScalars.append(scalar)
            bytes += count
        }
        return prefix + " [… texto recortado por el límite de diagnóstico]"
    }

    private func enforceRetentionIfNeeded(
        for gameID: UUID,
        at url: URL,
        newestLaunchID: UUID?,
        force: Bool = false
    ) throws {
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let launchChanged = newestLaunchID.map { lastRetentionLaunchIDByGame[gameID] != $0 } ?? false
        guard force || fileSize > retentionPolicy.maximumBytesPerGame || launchChanged else {
            return
        }

        let sourceData = try retentionSourceData(from: url, fileSize: fileSize)
        let diagnostics = decodedDiagnostics(from: sourceData)
        guard !diagnostics.isEmpty else {
            if fileSize > retentionPolicy.maximumBytesPerGame {
                try boundedRawTail(from: sourceData).write(to: url, options: .atomic)
            }
            lastRetentionLaunchIDByGame[gameID] = newestLaunchID
            return
        }

        var orderedLaunchIDs: [UUID] = []
        var seenLaunchIDs: Set<UUID> = []
        for diagnostic in diagnostics {
            guard let launchID = diagnostic.launchID, seenLaunchIDs.insert(launchID).inserted else {
                continue
            }
            orderedLaunchIDs.append(launchID)
        }

        let retainedLaunchIDs = Set(orderedLaunchIDs.suffix(retentionPolicy.maximumLaunchSessionsPerGame))
        let earliestRetainedTimestamp = diagnostics
            .filter { diagnostic in
                diagnostic.launchID.map(retainedLaunchIDs.contains) ?? false
            }
            .map(\.firstTimestamp)
            .min()

        let retainedDiagnostics = diagnostics.filter { diagnostic in
            if let launchID = diagnostic.launchID {
                return retainedLaunchIDs.contains(launchID)
            }
            guard let earliestRetainedTimestamp else {
                return true
            }
            return diagnostic.lastTimestamp >= earliestRetainedTimestamp
        }

        var encodedLines = try retainedDiagnostics.map(encodedNDJSONLine(for:))
        var encodedByteCount = encodedLines.reduce(0) { $0 + $1.count }
        while encodedLines.count > 1,
              encodedByteCount > retentionPolicy.maximumBytesPerGame {
            encodedByteCount -= encodedLines.removeFirst().count
        }

        let compacted = encodedLines.reduce(into: Data()) { result, line in
            result.append(line)
        }
        try compacted.write(to: url, options: .atomic)
        lastRetentionLaunchIDByGame[gameID] = newestLaunchID
    }

    private func retentionSourceData(from url: URL, fileSize: Int) throws -> Data {
        guard fileSize > retentionPolicy.maximumBytesPerGame else {
            return try Data(contentsOf: url)
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let requestedBytes = min(
            fileSize,
            retentionPolicy.maximumBytesPerGame + Self.tailReadChunkSize
        )
        try handle.seek(toOffset: UInt64(max(0, fileSize - requestedBytes)))
        var data = handle.readData(ofLength: requestedBytes)
        if requestedBytes < fileSize,
           let firstNewline = data.firstIndex(of: 0x0A) {
            data.removeSubrange(data.startIndex ... firstNewline)
        }
        return data
    }

    private func decodedDiagnostics(from data: Data) -> [RuntimeDiagnostics] {
        data
            .split(separator: 0x0A, omittingEmptySubsequences: true)
            .compactMap { slice in
                try? decoder.decode(RuntimeDiagnostics.self, from: Data(slice))
            }
    }

    private func boundedRawTail(from data: Data) -> Data {
        guard data.count > retentionPolicy.maximumBytesPerGame else {
            return data
        }
        var tail = Data(data.suffix(retentionPolicy.maximumBytesPerGame))
        if let firstNewline = tail.firstIndex(of: 0x0A) {
            tail.removeSubrange(tail.startIndex ... firstNewline)
        }
        return tail
    }

    private func persistableDiagnostic(_ diagnostic: RuntimeDiagnostics) -> RuntimeDiagnostics {
        RuntimeDiagnostics(
            id: diagnostic.id,
            phase: diagnostic.phase,
            severity: diagnostic.severity,
            message: sanitizeNDJSONField(diagnostic.message),
            source: sanitizeNDJSONField(diagnostic.source),
            launchID: diagnostic.launchID,
            timestamp: diagnostic.lastTimestamp,
            occurrences: diagnostic.occurrences,
            firstTimestamp: diagnostic.firstTimestamp,
            lastTimestamp: diagnostic.lastTimestamp
        )
    }

    private func sanitizeNDJSONField(_ value: String) -> String {
        var sanitized = ""
        sanitized.reserveCapacity(value.count)

        var previousWasCarriageReturn = false
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x0A:
                if previousWasCarriageReturn {
                    previousWasCarriageReturn = false
                    continue
                }
                sanitized.append(#"\n"#)
            case 0x0D:
                sanitized.append(#"\n"#)
                previousWasCarriageReturn = true
            case 0x85, 0x2028, 0x2029:
                sanitized.append(#"\n"#)
                previousWasCarriageReturn = false
            case 0x09:
                sanitized.append(#"\t"#)
                previousWasCarriageReturn = false
            case 0x00 ... 0x08, 0x0B, 0x0C, 0x0E ... 0x1F:
                sanitized.append(" ")
                previousWasCarriageReturn = false
            default:
                sanitized.append(String(scalar))
                previousWasCarriageReturn = false
            }
        }

        return sanitized
    }

    private func ndjsonURL(for gameID: UUID) throws -> URL {
        try diagnosticsDirectory().appendingPathComponent("\(gameID.uuidString).ndjson")
    }

    private func legacyJSONURL(for gameID: UUID) throws -> URL {
        try diagnosticsDirectory().appendingPathComponent("\(gameID.uuidString).json")
    }

    private func diagnosticsDirectory() throws -> URL {
        if let directoryURL {
            try AppPaths.ensureDirectoryExists(at: directoryURL)
            return directoryURL
        }
        return try AppPaths.diagnosticsDirectory
    }

    private static func aggregateConsecutive(_ diagnostics: [RuntimeDiagnostics]) -> [RuntimeDiagnostics] {
        var aggregated: [RuntimeDiagnostics] = []
        aggregated.reserveCapacity(diagnostics.count)

        for diagnostic in diagnostics {
            if let last = aggregated.last, last.canAggregate(with: diagnostic) {
                aggregated[aggregated.count - 1] = last.aggregated(with: diagnostic)
            } else {
                aggregated.append(diagnostic)
            }
        }

        return aggregated
    }

    private static func normalizedTopMessageKey(_ message: String) -> String {
        var normalized = message
        let replacements = [
            (#"raw_snapshot_frame=\d+"#, "raw_snapshot_frame=*"),
            (#"\bframe=\d+\b"#, "frame=*"),
            (#"\bframes=\d+\b"#, "frames=*"),
            (#"\bcount=\d+\b"#, "count=*"),
            (#"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#, "<uuid>")
        ]
        for (pattern, replacement) in replacements {
            normalized = normalized.replacingOccurrences(
                of: pattern,
                with: replacement,
                options: .regularExpression
            )
        }
        return normalized
    }

    private func latestSessionDiagnostics(from diagnostics: [RuntimeDiagnostics]) throws -> [RuntimeDiagnostics] {
        guard let latestLaunchID = diagnostics.reversed().compactMap(\.launchID).first else {
            return diagnostics
        }

        return diagnostics.filter { $0.launchID == latestLaunchID }
    }
}
