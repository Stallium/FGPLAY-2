import Darwin
import Foundation

public struct IOSFrameIncidentRetentionError: Equatable, Sendable {
    public let path: String
    public let message: String
}

public struct IOSFrameIncidentRetentionSummary: Equatable, Sendable {
    public let removedReportCount: Int
    public let removedBytes: Int64
    public let remainingReportCount: Int
    public let remainingBytes: Int64
    public let errors: [IOSFrameIncidentRetentionError]
}

/// Prunes only finalized reports in GameData/<UUID>/Runtime. Writers must close
/// their .partial file before atomically renaming it to frame-incidents-*.jsonl.
/// Byte totals use logical file sizes; partials and other files are excluded.
public actor IOSFrameIncidentRetention {
    public static let shared = IOSFrameIncidentRetention()
    public static let reportsPerGame = 3
    public static let maximumTotalBytes: Int64 = 100 * 1024 * 1024

    private static let worker = DispatchQueue(
        label: "com.alvarito.fgplay2.frame-incident-retention",
        qos: .utility
    )

    private init() {}

    public func prune(gameDataRoot: URL) async -> IOSFrameIncidentRetentionSummary {
        await withCheckedContinuation { continuation in
            Self.worker.async {
                continuation.resume(returning: Self.pruneOnWorker(gameDataRoot))
            }
        }
    }

    private struct RuntimeDirectory {
        let gameName: String
        let gameDescriptor: Int32
        let gameStatus: stat
        let descriptor: Int32
        let status: stat
    }

    private struct Report {
        let directory: Int
        let name: String
        let status: stat
        let relativePath: String
        var bytes: Int64 { max(0, Int64(status.st_size)) }
    }

    private static func pruneOnWorker(_ root: URL) -> IOSFrameIncidentRetentionSummary {
        precondition(!Thread.isMainThread)
        var errors: [IOSFrameIncidentRetentionError] = []
        var reports: [Report] = []
        var directories: [RuntimeDirectory] = []
        let rootDescriptor = root.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        }
        guard rootDescriptor >= 0 else {
            // An unused installation may not have created GameData yet.
            if errno != ENOENT {
                errors.append(failure(root.path, errno))
            }
            return summary(reports: [], removedCount: 0, removedBytes: 0, errors: errors)
        }
        defer {
            for directory in directories {
                Darwin.close(directory.descriptor)
                Darwin.close(directory.gameDescriptor)
            }
            Darwin.close(rootDescriptor)
        }

        for gameName in names(in: rootDescriptor, path: root.path, errors: &errors).sorted() {
            guard UUID(uuidString: gameName) != nil,
                  let gameStatus = status(in: rootDescriptor, name: gameName),
                  kind(gameStatus) == S_IFDIR else { continue }
            let gameDescriptor = openDirectory(in: rootDescriptor, name: gameName)
            guard gameDescriptor >= 0 else {
                errors.append(failure(gameName, errno))
                continue
            }
            var openedGame = stat()
            guard fstat(gameDescriptor, &openedGame) == 0,
                  sameObject(gameStatus, openedGame) else {
                Darwin.close(gameDescriptor)
                errors.append(changed(gameName))
                continue
            }
            guard let runtimeStatus = status(in: gameDescriptor, name: "Runtime"),
                  kind(runtimeStatus) == S_IFDIR else {
                Darwin.close(gameDescriptor)
                continue
            }
            let runtimeDescriptor = openDirectory(in: gameDescriptor, name: "Runtime")
            guard runtimeDescriptor >= 0 else {
                errors.append(failure("\(gameName)/Runtime", errno))
                Darwin.close(gameDescriptor)
                continue
            }
            var openedRuntime = stat()
            guard fstat(runtimeDescriptor, &openedRuntime) == 0,
                  sameObject(runtimeStatus, openedRuntime) else {
                Darwin.close(runtimeDescriptor)
                Darwin.close(gameDescriptor)
                errors.append(changed("\(gameName)/Runtime"))
                continue
            }
            let index = directories.count
            directories.append(RuntimeDirectory(
                gameName: gameName, gameDescriptor: gameDescriptor,
                gameStatus: openedGame, descriptor: runtimeDescriptor,
                status: openedRuntime
            ))
            let relativeRuntime = "\(gameName)/Runtime"
            for name in names(in: runtimeDescriptor, path: relativeRuntime, errors: &errors) {
                guard isFinalReport(name),
                      let fileStatus = status(in: runtimeDescriptor, name: name),
                      kind(fileStatus) == S_IFREG else { continue }
                reports.append(Report(
                    directory: index, name: name, status: fileStatus,
                    relativePath: "\(relativeRuntime)/\(name)"
                ))
            }
        }

        let sorted = reports.sorted(by: oldestFirst)
        var removed: Set<String> = []
        var removedBytes: Int64 = 0
        func remove(_ report: Report) {
            let directory = directories[report.directory]
            guard let currentGame = status(in: rootDescriptor, name: directory.gameName),
                  sameObject(currentGame, directory.gameStatus),
                  let currentRuntime = status(in: directory.gameDescriptor, name: "Runtime"),
                  sameObject(currentRuntime, directory.status),
                  let current = status(in: directory.descriptor, name: report.name),
                  sameObject(current, report.status),
                  current.st_size == report.status.st_size,
                  current.st_mtimespec.tv_sec == report.status.st_mtimespec.tv_sec,
                  current.st_mtimespec.tv_nsec == report.status.st_mtimespec.tv_nsec else {
                errors.append(changed(report.relativePath))
                return
            }
            let result = report.name.withCString {
                Darwin.unlinkat(directory.descriptor, $0, 0)
            }
            if result == 0 {
                removed.insert(report.relativePath)
                removedBytes += report.bytes
            } else {
                errors.append(failure(report.relativePath, errno))
            }
        }

        // Remove oldest reports beyond each game's count before enforcing the
        // global cap. A failed removal never subtracts bytes from the total.
        for index in directories.indices {
            let gameReports = sorted.filter { $0.directory == index }
            for report in gameReports.prefix(max(0, gameReports.count - reportsPerGame)) {
                remove(report)
            }
        }
        var remainingBytes = reports.reduce(Int64(0)) { $0 + $1.bytes } - removedBytes
        for report in sorted where !removed.contains(report.relativePath) {
            guard remainingBytes > maximumTotalBytes else { break }
            let before = removedBytes
            remove(report)
            remainingBytes -= removedBytes - before
        }
        return summary(
            reports: reports.filter { !removed.contains($0.relativePath) },
            removedCount: removed.count, removedBytes: removedBytes, errors: errors
        )
    }

    private static func isFinalReport(_ name: String) -> Bool {
        name.hasPrefix("frame-incidents-") && name.hasSuffix(".jsonl") &&
            name.count > "frame-incidents-.jsonl".count &&
            !name.lowercased().contains("partial")
    }

    private static func oldestFirst(_ lhs: Report, _ rhs: Report) -> Bool {
        let left = lhs.status.st_mtimespec
        let right = rhs.status.st_mtimespec
        if left.tv_sec != right.tv_sec { return left.tv_sec < right.tv_sec }
        if left.tv_nsec != right.tv_nsec { return left.tv_nsec < right.tv_nsec }
        return lhs.relativePath < rhs.relativePath
    }

    private static func summary(
        reports: [Report], removedCount: Int, removedBytes: Int64,
        errors: [IOSFrameIncidentRetentionError]
    ) -> IOSFrameIncidentRetentionSummary {
        IOSFrameIncidentRetentionSummary(
            removedReportCount: removedCount, removedBytes: removedBytes,
            remainingReportCount: reports.count,
            remainingBytes: reports.reduce(Int64(0)) { $0 + $1.bytes }, errors: errors
        )
    }

    private static func openDirectory(in descriptor: Int32, name: String) -> Int32 {
        name.withCString {
            Darwin.openat(descriptor, $0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        }
    }

    private static func status(in descriptor: Int32, name: String) -> stat? {
        var value = stat()
        guard name.withCString({
            Darwin.fstatat(descriptor, $0, &value, AT_SYMLINK_NOFOLLOW)
        }) == 0 else { return nil }
        return value
    }

    private static func kind(_ value: stat) -> mode_t { value.st_mode & S_IFMT }

    private static func sameObject(_ lhs: stat, _ rhs: stat) -> Bool {
        lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino && kind(lhs) == kind(rhs)
    }

    private static func failure(_ path: String, _ code: Int32) -> IOSFrameIncidentRetentionError {
        IOSFrameIncidentRetentionError(path: path, message: String(cString: strerror(code)))
    }

    private static func changed(_ path: String) -> IOSFrameIncidentRetentionError {
        IOSFrameIncidentRetentionError(path: path, message: "La ruta o el informe cambió durante la retención; se conserva.")
    }

    private static func names(
        in descriptor: Int32, path: String, errors: inout [IOSFrameIncidentRetentionError]
    ) -> [String] {
        let duplicate = dup(descriptor)
        guard duplicate >= 0 else {
            errors.append(failure(path, errno))
            return []
        }
        guard let stream = fdopendir(duplicate) else {
            let code = errno
            Darwin.close(duplicate)
            errors.append(failure(path, code))
            return []
        }
        defer { closedir(stream) }
        var result: [String] = []
        errno = 0
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                    String(cString: $0)
                }
            }
            if name != ".", name != ".." { result.append(name) }
            errno = 0
        }
        if errno != 0 { errors.append(failure(path, errno)) }
        return result
    }
}
