import Foundation
import PlayerCore
import XCTest
import zlib

/// Builds small ZIP archives in memory (stored or raw-deflate entries).
private struct ZIPFixtureBuilder {
    struct Item {
        var nameBytes: [UInt8]
        var content: [UInt8]
        var deflate: Bool
        var utf8Flag = true
        var corruptCRC = false
    }

    var items: [Item] = []

    mutating func add(_ name: String, _ text: String, deflate: Bool = true) {
        items.append(Item(nameBytes: Array(name.utf8), content: Array(text.utf8), deflate: deflate))
    }

    func build() -> Data {
        var archive: [UInt8] = []
        var directory: [UInt8] = []
        for item in items {
            let crc = UInt32(item.content.withUnsafeBufferPointer {
                zlib.crc32(0, $0.baseAddress, uInt($0.count))
            }) ^ (item.corruptCRC ? 0xDEAD_BEEF : 0)
            let payload = item.deflate ? Self.rawDeflate(item.content) : item.content
            let method: UInt16 = item.deflate ? 8 : 0
            let flags: UInt16 = item.utf8Flag ? 0x0800 : 0
            let offset = UInt32(archive.count)
            archive += le32(0x0403_4B50) + le16(20) + le16(flags) + le16(method) + le16(0) + le16(0)
            archive += le32(crc) + le32(UInt32(payload.count)) + le32(UInt32(item.content.count))
            archive += le16(UInt16(item.nameBytes.count)) + le16(0) + item.nameBytes + payload
            directory += le32(0x0201_4B50) + le16(0x0314) + le16(20) + le16(flags) + le16(method)
            directory += le16(0) + le16(0) + le32(crc) + le32(UInt32(payload.count))
            directory += le32(UInt32(item.content.count)) + le16(UInt16(item.nameBytes.count))
            directory += le16(0) + le16(0) + le16(0) + le16(0) + le32(0o100644 << 16) + le32(offset)
            directory += item.nameBytes
        }
        let directoryOffset = UInt32(archive.count)
        archive += directory
        archive += le32(0x0605_4B50) + le16(0) + le16(0) + le16(UInt16(items.count))
        archive += le16(UInt16(items.count)) + le32(UInt32(directory.count)) + le32(directoryOffset) + le16(0)
        return Data(archive)
    }

    static func rawDeflate(_ input: [UInt8]) -> [UInt8] {
        var stream = z_stream()
        deflateInit2_(&stream, Z_BEST_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY,
                      ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        defer { deflateEnd(&stream) }
        var source = input
        var output = [UInt8](repeating: 0, count: input.count + 1024)
        source.withUnsafeMutableBufferPointer { inBuffer in
            output.withUnsafeMutableBufferPointer { outBuffer in
                stream.next_in = inBuffer.baseAddress
                stream.avail_in = uInt(inBuffer.count)
                stream.next_out = outBuffer.baseAddress
                stream.avail_out = uInt(outBuffer.count)
                _ = zlib.deflate(&stream, Z_FINISH)
            }
        }
        return Array(output.prefix(Int(stream.total_out)))
    }

    private func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
    private func le32(_ value: UInt32) -> [UInt8] { le16(UInt16(value & 0xFFFF)) + le16(UInt16(value >> 16)) }
}

final class ZIPArchiveExtractorTests: XCTestCase {
    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplay-ZIP-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workspace)
    }

    private func write(_ builder: ZIPFixtureBuilder) throws -> URL {
        let url = workspace.appendingPathComponent("game.zip")
        try builder.build().write(to: url)
        return url
    }

    func testExtractsStoredAndDeflatedEntriesInsideAWrapperFolder() throws {
        var builder = ZIPFixtureBuilder()
        let ini = "[Game]\r\nLibrary=RGSS104E.dll\r\nTitle=Aventura\r\n"
        builder.add("Aventura/Game.ini", ini, deflate: false)
        builder.add("Aventura/Data/Scripts.rxdata", String(repeating: "RGSS ", count: 4_000))
        builder.add("Aventura/Graphics/", "", deflate: false)
        builder.add("__MACOSX/Aventura/._Game.ini", "metadata", deflate: false)
        let archive = try write(builder)
        XCTAssertTrue(GameArchiveExtractor.isCompleteArchive(archive))

        let destination = workspace.appendingPathComponent("out", isDirectory: true)
        var lastProgress: GameArchiveExtractor.Progress?
        let count = try GameArchiveExtractor.extract(archive, to: destination) { lastProgress = $0 }
        XCTAssertEqual(count, 2)
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("Aventura/Game.ini"), encoding: .utf8), ini)
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent("Aventura/Data/Scripts.rxdata")).count,
            20_000
        )
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: destination.appendingPathComponent("Aventura/Graphics").path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("__MACOSX").path))
        XCTAssertEqual(lastProgress?.completedBytes, lastProgress?.totalBytes)
    }

    func testDecodesShiftJISNamesFromJapaneseWindowsArchives() throws {
        var builder = ZIPFixtureBuilder()
        let name = "ゲーム/Game.ini"
        builder.items.append(.init(
            nameBytes: Array(name.data(using: .shiftJIS)!),
            content: Array("[Game]".utf8),
            deflate: false,
            utf8Flag: false
        ))
        let destination = workspace.appendingPathComponent("out", isDirectory: true)
        try GameArchiveExtractor.extract(try write(builder), to: destination)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent(name).path))
    }

    func testWindowsSpanishNamesStayInOneFolderWithTheirAccents() throws {
        // Explorer on Spanish Windows writes CP850 names without the UTF-8
        // flag. Most of them also decode as Shift-JIS ("ó" -> "｢"), which used
        // to split "Axón-Beta 4.06" into two folders and mangle the names.
        let western = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosLatin1.rawValue)))
        let names = [
            "Axón-Beta 4.06/Game.ini",
            "Axón-Beta 4.06/Graphics/Fogs/Pueblo Cándido.png",
            "Axón-Beta 4.06/Graphics/Characters/máquina broca .png",
            "Axón-Beta 4.06/Audio/BGM/Canción ÁÉÍ.ogg",
        ]
        var builder = ZIPFixtureBuilder()
        for name in names {
            builder.items.append(.init(
                nameBytes: Array(name.data(using: western)!),
                content: Array(name.utf8),
                deflate: true,
                utf8Flag: false
            ))
        }
        let destination = workspace.appendingPathComponent("out", isDirectory: true)
        XCTAssertEqual(try GameArchiveExtractor.extract(try write(builder), to: destination), names.count)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: destination.path),
            ["Axón-Beta 4.06"]
        )
        for name in names {
            XCTAssertEqual(
                try String(contentsOf: destination.appendingPathComponent(name), encoding: .utf8),
                name
            )
        }
    }

    func testEntriesLargerThanOneChunkAreCopiedExactly() throws {
        // Several 256 KB chunks per entry, stored and deflated, with data that
        // barely compresses.
        var state: UInt32 = 0x1234_5678
        func noise(_ count: Int) -> [UInt8] {
            (0..<count).map { _ in
                state = state &* 1_664_525 &+ 1_013_904_223
                return UInt8(truncatingIfNeeded: state >> 24)
            }
        }
        let deflated = noise(1_300_000)
        let stored = noise(700_001)
        var builder = ZIPFixtureBuilder()
        builder.items.append(.init(nameBytes: Array("Game/Data/Big.rxdata".utf8), content: deflated, deflate: true))
        builder.items.append(.init(nameBytes: Array("Game/Audio/Big.ogg".utf8), content: stored, deflate: false))
        let destination = workspace.appendingPathComponent("out", isDirectory: true)
        var reports: [GameArchiveExtractor.Progress] = []
        try GameArchiveExtractor.extract(try write(builder), to: destination) { reports.append($0) }
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent("Game/Data/Big.rxdata")),
            Data(deflated)
        )
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent("Game/Audio/Big.ogg")),
            Data(stored)
        )
        XCTAssertEqual(reports.last?.completedBytes, Int64(deflated.count + stored.count))
        XCTAssertEqual(reports.last?.totalBytes, Int64(deflated.count + stored.count))
        XCTAssertLessThanOrEqual(reports.count, 3, "progress is throttled to one report per 4 MB")
    }

    func testInventorySignatureSeparatesGamesWithoutReadingThem() throws {
        let fileManager = FileManager.default
        func makeGame(_ name: String, extra: String?) throws -> URL {
            let root = workspace.appendingPathComponent(name, isDirectory: true)
            try fileManager.createDirectory(
                at: root.appendingPathComponent("Data"), withIntermediateDirectories: true)
            try Data("[Game]\r\nLibrary=RGSS104E.dll\r\n".utf8).write(to: root.appendingPathComponent("Game.ini"))
            try Data(repeating: 7, count: 3_000).write(to: root.appendingPathComponent("Data/Scripts.rxdata"))
            try Data("ds".utf8).write(to: root.appendingPathComponent(".DS_Store"))
            if let extra { try Data(extra.utf8).write(to: root.appendingPathComponent("Data/\(extra)")) }
            return root
        }
        let a = try GameContentIdentity.inventorySignature(rootURL: try makeGame("A", extra: nil))
        let b = try GameContentIdentity.inventorySignature(rootURL: try makeGame("B", extra: nil))
        let c = try GameContentIdentity.inventorySignature(rootURL: try makeGame("C", extra: "Map001.rxdata"))
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        // The same files compute hashes (.DS_Store is excluded from both).
        XCTAssertEqual(a.fileCount, 2)
        XCTAssertEqual(a.totalBytes, Int64("[Game]\r\nLibrary=RGSS104E.dll\r\n".utf8.count + 3_000))
    }

    func testRefusesPathsThatEscapeTheDestination() throws {
        for evil in ["../outside.txt", "/etc/passwd", "game/../../outside.txt", "C:/Windows/evil.dll"] {
            var builder = ZIPFixtureBuilder()
            builder.add(evil, "x", deflate: false)
            let destination = workspace.appendingPathComponent("out-\(UUID().uuidString)", isDirectory: true)
            XCTAssertThrowsError(try GameArchiveExtractor.extract(try write(builder), to: destination), evil) {
                guard case GameArchiveError.unsafePath = $0 else {
                    return XCTFail("\(evil): unexpected \($0)")
                }
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("outside.txt").path))
        }
    }

    func testDetectsCorruptionAndNonArchives() throws {
        var builder = ZIPFixtureBuilder()
        builder.items.append(.init(nameBytes: Array("Game.ini".utf8), content: Array("[Game]".utf8),
                                   deflate: true, corruptCRC: true))
        let destination = workspace.appendingPathComponent("out", isDirectory: true)
        XCTAssertThrowsError(try GameArchiveExtractor.extract(try write(builder), to: destination)) {
            XCTAssertEqual($0 as? GameArchiveError, .corrupt("Game.ini"))
        }

        let notZIP = workspace.appendingPathComponent("readme.zip")
        try Data("just text".utf8).write(to: notZIP)
        XCTAssertFalse(GameArchiveExtractor.isCompleteArchive(notZIP))
        XCTAssertThrowsError(try GameArchiveExtractor.extract(notZIP, to: destination)) {
            XCTAssertEqual($0 as? GameArchiveError, .notAnArchive)
        }
    }

    func testDisplayNamesAreTrimmedAndRestorable() {
        let suite = "FGplay-Names-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let gameID = UUID()
        XCTAssertNil(GameDisplayNameStore.customName(for: gameID, defaults: defaults))
        GameDisplayNameStore.setCustomName("  Mi aventura  ", for: gameID, defaults: defaults)
        XCTAssertEqual(GameDisplayNameStore.customName(for: gameID, defaults: defaults), "Mi aventura")
        GameDisplayNameStore.setCustomName("   ", for: gameID, defaults: defaults)
        XCTAssertNil(GameDisplayNameStore.customName(for: gameID, defaults: defaults))
    }
}
