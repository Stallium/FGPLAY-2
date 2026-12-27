import Foundation
internal import FGArchiveReader
import os
import zlib

/// Unpacks the .zip, .rar and .7z files fangames are handed out in, so a
/// download can be added without unpacking it first.
///
/// The archive is read as a stream through fixed buffers, never loaded into
/// memory. The free space is checked before starting, nothing is ever written
/// outside the destination or beyond the size the archive declares, and a
/// failed or cancelled extraction leaves nothing behind. `GameArchivePlan`
/// holds the rules the three formats share.
public enum GameArchiveExtractor {
    public struct Progress: Sendable, Equatable {
        public let completedBytes: Int64
        public let totalBytes: Int64
    }

    /// Free space left untouched after unpacking.
    static let spaceMargin: Int64 = 64 * 1024 * 1024
    static let chunk = 256 * 1024

    /// Formats this build can unpack.
    public static func canExtract(_ format: GameArchiveFormat) -> Bool {
        format == .zip || FGArchiveReaderIsAvailable()
    }

    /// True once the whole archive is on disk. One still being copied by the
    /// Files app fails this check.
    public static func isCompleteArchive(_ url: URL) -> Bool {
        switch GameArchiveFormat.signature(of: url) {
        case .archive(.zip):
            return ZIPArchiveExtractor.isCompleteArchive(url)
        case .archive(.rar):
            guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
            defer { try? handle.close() }
            do {
                return try !RARArchiveDirectory.read(handle).items.isEmpty
            } catch GameArchiveError.encrypted, GameArchiveError.multiPart {
                // Whole, but it cannot be opened: importing it explains why.
                return true
            } catch {
                return false
            }
        case .archive(.sevenZip):
            guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
            defer { try? handle.close() }
            return (try? checkSevenZipIndex(ArchiveBytes(handle))) != nil
        case .windowsProgram, .splitZIP, .unknown:
            return false
        }
    }

    /// Unpacks `archiveURL` into `destination`, created if needed. Returns the
    /// number of files written. When it fails or is cancelled, a destination
    /// created by this call is deleted.
    @discardableResult
    public static func extract(
        _ archiveURL: URL,
        to destination: URL,
        progress: ((Progress) -> Void)? = nil
    ) throws -> Int {
        try extract(archiveURL, to: destination, availableBytes: nil, progress: progress)
    }

    static func extract(
        _ archiveURL: URL,
        to destination: URL,
        availableBytes: Int64?,
        progress: ((Progress) -> Void)? = nil
    ) throws -> Int {
        let archive = try OpenArchive(archiveURL)
        guard canExtract(archive.format) else { throw GameArchiveError.formatUnavailable(archive.format) }
        let plan = try GameArchivePlan(items: archive.items, archiveBytes: archive.byteCount)
        let fileManager = FileManager.default
        let existed = fileManager.fileExists(atPath: destination.path)
        do {
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
            if let available = availableBytes ?? GameImportSpace.available(at: destination),
               plan.totalBytes > available - spaceMargin {
                throw GameArchiveError.insufficientSpace(neededBytes: plan.totalBytes + spaceMargin)
            }
            let writer = GameArchiveWriter(destination: destination, totalBytes: plan.totalBytes, progress: progress)
            try archive.unpack(plan, writer: writer)
            writer.finish()
            return writer.fileCount
        } catch {
            if !existed { try? fileManager.removeItem(at: destination) }
            throw error
        }
    }

    /// The .7z index sits at the end of the file; the first 32 bytes say where
    /// and carry its checksum.
    static func checkSevenZipIndex(_ input: ArchiveBytes) throws {
        let header = try input.bytes(at: 0, count: 32)
        let sum = header[12...].withUnsafeBufferPointer {
            UInt32(zlib.crc32(0, $0.baseAddress, uInt($0.count)))
        }
        guard sum == ZIPArchiveExtractor.le32(header, 8) else { throw GameArchiveError.corrupt("índice") }
        let offset = ZIPArchiveExtractor.le64(header, 12)
        let size = ZIPArchiveExtractor.le64(header, 20)
        let (start, overflow) = offset.addingReportingOverflow(32)
        guard !overflow, start <= input.size, size <= input.size - start else {
            throw GameArchiveError.corrupt("faltan datos")
        }
        guard size > 0, size <= 256 * 1024 * 1024 else { throw GameArchiveError.corrupt("índice") }
        var crc = zlib.crc32(0, nil, 0)
        var position: UInt64 = 0
        while position < size {
            let count = Int(min(UInt64(chunk), size - position))
            let bytes = try input.bytes(at: start + position, count: count)
            crc = bytes.withUnsafeBufferPointer { zlib.crc32(crc, $0.baseAddress, uInt(count)) }
            position += UInt64(count)
        }
        guard UInt32(crc) == ZIPArchiveExtractor.le32(header, 28) else {
            throw GameArchiveError.corrupt("índice")
        }
    }
}

/// An archive with its list of entries read. The file closes with it.
final class OpenArchive {
    let format: GameArchiveFormat
    let byteCount: Int64
    let items: [GameArchiveItem]
    /// Reading one file means unpacking the ones before it.
    let isSolid: Bool

    private let handle: FileHandle
    private var zipEntries: [ZIPArchiveExtractor.Entry] = []

    init(_ url: URL) throws {
        format = try GameArchiveFormat.detect(url)
        handle = try FileHandle(forReadingFrom: url)
        let input = ArchiveBytes(handle)
        byteCount = Int64(clamping: input.size)
        switch format {
        case .zip:
            zipEntries = try ZIPArchiveExtractor.readCentralDirectory(handle)
            items = zipEntries.map(\.item)
            isSolid = false
        case .rar:
            let directory = try RARArchiveDirectory.read(handle)
            items = directory.items
            isSolid = directory.isSolid
            if directory.isSolid, directory.isLegacyFormat {
                throw GameArchiveError.unsupportedVariant(.rar)
            }
        case .sevenZip:
            try GameArchiveExtractor.checkSevenZipIndex(input)
            items = try StreamReader(handle, format: .sevenZip).list()
            isSolid = true
        }
    }

    func unpack(_ plan: GameArchivePlan, writer: GameArchiveWriter) throws {
        if format == .zip {
            var buffers = ZIPArchiveExtractor.Buffers()
            for (index, step) in plan.steps.enumerated() {
                try writer.perform(step, crc32: items[index].crc32) { output in
                    try ZIPArchiveExtractor.copyEntry(
                        self.zipEntries[index], from: self.handle, buffers: &buffers, to: output
                    )
                }
            }
            return
        }
        let reader = try StreamReader(handle, format: format)
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: GameArchiveExtractor.chunk, alignment: 16)
        defer { buffer.deallocate() }
        for (index, step) in plan.steps.enumerated() {
            try Task.checkCancellation()
            try reader.advance(expecting: items[index])
            try writer.perform(step, crc32: items[index].crc32) { output in
                while let bytes = try reader.read(into: buffer) { try output(bytes) }
            }
        }
    }

    /// The content of one small file, nil when getting to it would take
    /// unpacking more than `budget` bytes.
    func contents(ofItemAt index: Int, limit: Int, budget: Int64) throws -> Data? {
        guard items.indices.contains(index), items[index].kind == .file, !items[index].isEncrypted,
              let size = items[index].size, size > 0, size <= UInt64(limit) else { return nil }
        var result = Data()
        let collect: (UnsafeBufferPointer<UInt8>) throws -> Void = { bytes in
            guard result.count + bytes.count <= limit else { throw GameArchiveError.corrupt("tamaño") }
            result.append(bytes)
        }
        if format == .zip {
            var buffers = ZIPArchiveExtractor.Buffers()
            try ZIPArchiveExtractor.copyEntry(zipEntries[index], from: handle, buffers: &buffers, to: collect)
            return result
        }
        guard GameArchiveExtractor.canExtract(format) else { return nil }
        if isSolid {
            let before = items[..<index].reduce(Int64(0)) {
                $0.addingReportingOverflow(Int64(clamping: $1.size ?? 0)).partialValue
            }
            guard before >= 0, before <= budget else { return nil }
        }
        let reader = try StreamReader(handle, format: format)
        for item in items[...index] {
            try Task.checkCancellation()
            try reader.advance(expecting: item)
        }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 64 * 1024, alignment: 16)
        defer { buffer.deallocate() }
        while let bytes = try reader.read(into: buffer) { try collect(bytes) }
        return result
    }
}

/// Writes the files of an archive below one folder. It is the only code that
/// creates files, so its limits hold for every format.
final class GameArchiveWriter {
    private let destination: URL
    private let totalBytes: Int64
    private let progress: ((GameArchiveExtractor.Progress) -> Void)?
    private var createdDirectories: Set<String> = []
    private var completedBytes: Int64 = 0
    private var lastReported: Int64 = -1
    private(set) var fileCount = 0

    init(destination: URL, totalBytes: Int64, progress: ((GameArchiveExtractor.Progress) -> Void)?) {
        self.destination = destination
        self.totalBytes = totalBytes
        self.progress = progress
    }

    /// Carries out one step; `produce` hands over the content of a file.
    func perform(
        _ step: GameArchivePlan.Step,
        crc32 expectedCRC: UInt32?,
        produce: ((UnsafeBufferPointer<UInt8>) throws -> Void) throws -> Void
    ) throws {
        try Task.checkCancellation()
        try autoreleasepool {
            switch step {
            case .skip:
                break
            case .directory(let path):
                try createDirectory(path)
            case .copy(let source, let path, let size):
                try createDirectory((path as NSString).deletingLastPathComponent)
                do {
                    try? FileManager.default.removeItem(at: url(path))
                    try FileManager.default.copyItem(at: url(source), to: url(path))
                } catch {
                    throw Self.writeFailure(error, name: path, size: size)
                }
                completedBytes += size
                fileCount += 1
                report(completedBytes)
            case .file(let path, let size):
                try writeFile(path, size: size, expectedCRC: expectedCRC, produce: produce)
            }
        }
    }

    func finish() {
        report(totalBytes)
    }

    private func writeFile(
        _ path: String,
        size: Int64,
        expectedCRC: UInt32?,
        produce: ((UnsafeBufferPointer<UInt8>) throws -> Void) throws -> Void
    ) throws {
        try createDirectory((path as NSString).deletingLastPathComponent)
        // O_NOFOLLOW: a link planted at this name is never written through.
        let output = open(url(path).path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0o644)
        guard output >= 0 else {
            throw Self.isDiskFull(errno)
                ? GameArchiveError.insufficientSpace(neededBytes: size) : GameArchiveError.corrupt(path)
        }
        defer { close(output) }
        var written: Int64 = 0
        var crc = zlib.crc32(0, nil, 0)
        try produce { bytes in
            guard let base = bytes.baseAddress, !bytes.isEmpty else { return }
            try Task.checkCancellation()
            // Never write more than the archive declared.
            guard Int64(bytes.count) <= size - written else { throw GameArchiveError.corrupt(path) }
            if expectedCRC != nil { crc = zlib.crc32(crc, base, uInt(bytes.count)) }
            var offset = 0
            while offset < bytes.count {
                let result = write(output, base + offset, bytes.count - offset)
                if result < 0 {
                    if errno == EINTR { continue }
                    throw Self.isDiskFull(errno)
                        ? GameArchiveError.insufficientSpace(neededBytes: size) : GameArchiveError.corrupt(path)
                }
                offset += result
            }
            written += Int64(bytes.count)
            self.report(self.completedBytes + written)
        }
        guard written == size, expectedCRC == nil || UInt32(crc) == expectedCRC else {
            throw GameArchiveError.corrupt(path)
        }
        completedBytes += size
        fileCount += 1
    }

    /// Progress is reported at most every 4 MB, so the interface is not
    /// flooded with one update per chunk.
    private func report(_ value: Int64) {
        guard value - lastReported >= 4 * 1024 * 1024 || (value == totalBytes && value != lastReported) else { return }
        lastReported = value
        progress?(GameArchiveExtractor.Progress(completedBytes: value, totalBytes: totalBytes))
    }

    private func createDirectory(_ path: String) throws {
        guard !path.isEmpty, createdDirectories.insert(path).inserted else { return }
        do {
            try FileManager.default.createDirectory(at: url(path), withIntermediateDirectories: true)
        } catch {
            throw Self.writeFailure(error, name: path, size: 0)
        }
    }

    private func url(_ path: String) -> URL {
        destination.appendingPathComponent(path)
    }

    private static func isDiskFull(_ code: Int32) -> Bool {
        code == ENOSPC || code == EDQUOT
    }

    private static func writeFailure(_ error: Error, name: String, size: Int64) -> Error {
        let cocoa = error as NSError
        let underlying = cocoa.userInfo[NSUnderlyingErrorKey] as? NSError
        if cocoa.code == NSFileWriteOutOfSpaceError || isDiskFull(Int32(truncatingIfNeeded: underlying?.code ?? 0)) {
            return GameArchiveError.insufficientSpace(neededBytes: size)
        }
        return GameArchiveError.corrupt(name)
    }
}

/// Reads a .rar or .7z from start to end with the archive library.
private final class StreamReader {
    private let format: GameArchiveFormat
    private let reader: OpaquePointer

    init(_ handle: FileHandle, format: GameArchiveFormat) throws {
        self.format = format
        guard FGArchiveReaderIsAvailable() else { throw GameArchiveError.formatUnavailable(format) }
        // The library reads from the current position of the file.
        try handle.seek(toOffset: 0)
        var opened: OpaquePointer?
        let status = FGArchiveReaderOpen(
            handle.fileDescriptor,
            format == .rar ? FGArchiveKindRAR : FGArchiveKindSevenZip,
            Self.memoryLimit,
            &opened
        )
        guard status == FGArchiveStatusOK, let opened else {
            throw Self.error(status, format: format, name: "índice")
        }
        reader = opened
    }

    deinit { FGArchiveReaderClose(reader) }

    /// Most memory the decoder may take: half of what the system still lets
    /// the app use on iPhone and iPad, a generous fixed amount on a Mac.
    private static var memoryLimit: UInt64 {
        #if os(iOS)
        let available = UInt64(os_proc_available_memory())
        // 0 in the simulator, which has no limit of its own.
        return available == 0 ? 1_536 * 1024 * 1024 : max(available / 2, 64 * 1024 * 1024)
        #else
        return 1_536 * 1024 * 1024
        #endif
    }

    /// Every entry, without unpacking.
    func list() throws -> [GameArchiveItem] {
        var items: [GameArchiveItem] = []
        while let item = try next() {
            items.append(item)
            guard items.count <= GameArchivePlan.maximumItemCount else {
                throw GameArchiveError.suspiciousSize(expandedBytes: .max)
            }
        }
        return items
    }

    /// Moves to the next entry, which must be the one the plan was made for.
    func advance(expecting expected: GameArchiveItem) throws {
        guard let item = try next() else { throw GameArchiveError.corrupt(expected.name) }
        if expected.kind == .file, let size = expected.size, let actual = item.size, size != actual {
            throw GameArchiveError.corrupt(expected.name)
        }
    }

    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> UnsafeBufferPointer<UInt8>? {
        let count = FGArchiveReaderRead(reader, buffer.baseAddress, buffer.count)
        if count == 0 { return nil }
        guard count > 0 else {
            throw Self.error(FGArchiveStatus(rawValue: Int32(count)), format: format, name: currentName)
        }
        return UnsafeRawBufferPointer(rebasing: buffer[..<Int(count)]).bindMemory(to: UInt8.self)
    }

    private var currentName = "índice"

    private func next() throws -> GameArchiveItem? {
        var entry = FGArchiveEntry()
        let status = FGArchiveReaderNext(reader, &entry)
        if status == FGArchiveStatusEnd { return nil }
        guard status == FGArchiveStatusOK else { throw Self.error(status, format: format, name: currentName) }
        guard let name = entry.name.map({ String(cString: $0) }) else { throw GameArchiveError.corrupt("nombres") }
        currentName = name
        let kind: GameArchiveItem.Kind = switch entry.type {
        case FGArchiveEntryDirectory: .directory
        case FGArchiveEntryFile: .file
        default: .link
        }
        return GameArchiveItem(
            name: name,
            kind: kind,
            size: entry.size >= 0 ? UInt64(entry.size) : kind == .file ? 0 : nil,
            crc32: nil,
            isEncrypted: entry.encrypted
        )
    }

    private static func error(
        _ status: FGArchiveStatus, format: GameArchiveFormat, name: String
    ) -> GameArchiveError {
        switch status {
        case FGArchiveStatusUnavailable: .formatUnavailable(format)
        case FGArchiveStatusEncrypted: .encrypted
        case FGArchiveStatusUnsupported: .unsupportedVariant(format)
        case FGArchiveStatusOutOfMemory: .tooMuchMemory
        default: .corrupt(name)
        }
    }
}
