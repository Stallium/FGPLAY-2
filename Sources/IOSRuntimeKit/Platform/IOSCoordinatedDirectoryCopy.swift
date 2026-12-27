import Foundation

public enum IOSCoordinatedDirectoryCopyError: LocalizedError, Equatable, Sendable {
    case sourceIsNotDirectory(URL)
    case destinationAlreadyExists(URL)
    case coordinationDidNotRun
    case itemEscapesSource(String)
    case symbolicLinkNotSupported(String)

    public var errorDescription: String? {
        switch self {
        case .sourceIsNotDirectory(let url):
            return "La fuente no es una carpeta: \(url.lastPathComponent)."
        case .destinationAlreadyExists(let url):
            return "La carpeta de destino ya existe: \(url.lastPathComponent)."
        case .coordinationDidNotRun:
            return "El proveedor de archivos no permitió iniciar la lectura coordinada."
        case .itemEscapesSource(let path):
            return "La carpeta contiene una ruta no válida: \(path)."
        case .symbolicLinkNotSupported(let path):
            return "La carpeta contiene un enlace simbólico no permitido: \(path)."
        }
    }
}

public struct IOSDirectoryCopyProgress: Hashable, Sendable {
    public var completedItems: Int
    public var totalItems: Int
    public var completedBytes: Int64
    public var totalBytes: Int64

    public init(
        completedItems: Int,
        totalItems: Int,
        completedBytes: Int64,
        totalBytes: Int64
    ) {
        self.completedItems = completedItems
        self.totalItems = totalItems
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
    }
}

/// Copies a directory returned by Files while respecting File Provider
/// coordination. Directories are recreated instead of copied wholesale so a
/// provider's read-only POSIX metadata cannot make the destination unwritable
/// before its children have been imported.
public enum IOSCoordinatedDirectoryCopy {
    public static func copy(
        from sourceURL: URL,
        to destinationURL: URL,
        fileManager: FileManager = .default,
        progress: (@Sendable (IOSDirectoryCopyProgress) -> Void)? = nil
    ) throws {
        guard !fileManager.fileExists(atPath: destinationURL.path) else {
            throw IOSCoordinatedDirectoryCopyError.destinationAlreadyExists(destinationURL)
        }

        var coordinationError: NSError?
        var accessorResult: Result<Void, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            readingItemAt: sourceURL,
            options: [],
            error: &coordinationError
        ) { coordinatedSourceURL in
            accessorResult = Result {
                try copyContents(
                    from: coordinatedSourceURL,
                    to: destinationURL,
                    fileManager: fileManager,
                    progress: progress
                )
            }
        }

        if let coordinationError {
            throw coordinationError
        }
        guard let accessorResult else {
            throw IOSCoordinatedDirectoryCopyError.coordinationDidNotRun
        }
        try accessorResult.get()
    }

    private static func copyContents(
        from sourceURL: URL,
        to destinationURL: URL,
        fileManager: FileManager,
        progress: (@Sendable (IOSDirectoryCopyProgress) -> Void)?
    ) throws {
        try Task.checkCancellation()
        let sourceValues = try sourceURL.resourceValues(forKeys: [
            .isDirectoryKey,
            .isSymbolicLinkKey,
        ])
        guard sourceValues.isDirectory == true else {
            throw IOSCoordinatedDirectoryCopyError.sourceIsNotDirectory(sourceURL)
        }
        guard sourceValues.isSymbolicLink != true else {
            throw IOSCoordinatedDirectoryCopyError.symbolicLinkNotSupported(
                sourceURL.lastPathComponent
            )
        }
        let resourceKeys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
        ]
        var enumerationError: Error?
        guard let enumerator = fileManager.enumerator(
            at: sourceURL,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [],
            errorHandler: { _, error in
                enumerationError = error
                return false
            }
        ) else {
            throw CocoaError(.fileReadUnknown)
        }

        struct CopyItem {
            let sourceURL: URL
            let relativeComponents: [String]
            let isDirectory: Bool
            let byteCount: Int64
        }

        let sourceComponents = sourceURL.standardizedFileURL.pathComponents
        var items: [CopyItem] = []
        while let itemURL = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try itemURL.resourceValues(forKeys: resourceKeys)
            let relativeComponents = try relativePathComponents(
                for: itemURL,
                sourceComponents: sourceComponents
            )
            let relativePath = relativeComponents.joined(separator: "/")
            if values.isSymbolicLink == true {
                throw IOSCoordinatedDirectoryCopyError.symbolicLinkNotSupported(relativePath)
            }

            items.append(CopyItem(
                sourceURL: itemURL,
                relativeComponents: Array(relativeComponents),
                isDirectory: values.isDirectory == true,
                byteCount: values.isDirectory == true ? 0 : Int64(values.fileSize ?? 0)
            ))
        }

        if let enumerationError {
            throw enumerationError
        }

        try Task.checkCancellation()
        try fileManager.createDirectory(
            at: destinationURL,
            withIntermediateDirectories: false
        )
        let totalBytes = items.reduce(Int64(0)) { $0 + $1.byteCount }
        progress?(IOSDirectoryCopyProgress(
            completedItems: 0,
            totalItems: items.count,
            completedBytes: 0,
            totalBytes: totalBytes
        ))
        var completedBytes: Int64 = 0
        var lastReportedBytes: Int64 = 0
        var lastReportedItems = 0
        let reportingStride = max(1, min(16 * 1_024 * 1_024, max(1, totalBytes / 100)))

        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            let destinationItemURL = item.relativeComponents.reduce(destinationURL) {
                $0.appendingPathComponent($1)
            }
            if item.isDirectory {
                try fileManager.createDirectory(
                    at: destinationItemURL,
                    withIntermediateDirectories: true
                )
            } else {
                try fileManager.copyItem(at: item.sourceURL, to: destinationItemURL)
            }
            completedBytes += item.byteCount
            let completedItems = index + 1
            if completedItems == items.count ||
                completedItems - lastReportedItems >= 100 ||
                completedBytes - lastReportedBytes >= reportingStride {
                lastReportedItems = completedItems
                lastReportedBytes = completedBytes
                progress?(IOSDirectoryCopyProgress(
                    completedItems: completedItems,
                    totalItems: items.count,
                    completedBytes: completedBytes,
                    totalBytes: totalBytes
                ))
            }
        }
    }

    private static func relativePathComponents(
        for itemURL: URL,
        sourceComponents: [String]
    ) throws -> ArraySlice<String> {
        let itemComponents = itemURL.standardizedFileURL.pathComponents
        guard itemComponents.count > sourceComponents.count,
              Array(itemComponents.prefix(sourceComponents.count)) == sourceComponents else {
            throw IOSCoordinatedDirectoryCopyError.itemEscapesSource(itemURL.path)
        }
        return itemComponents.dropFirst(sourceComponents.count)
    }
}
