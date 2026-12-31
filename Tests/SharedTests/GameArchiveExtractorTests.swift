@testable import PlayerCore
import XCTest

/// The three formats go through the same checks, so most tests run on all.
final class GameArchiveExtractorTests: XCTestCase {
    private var workspace: URL!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        workspace = fileManager.temporaryDirectory
            .appendingPathComponent("FGplay-Archive-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: workspace)
    }

    private var destination: URL { workspace.appendingPathComponent("salida", isDirectory: true) }

    /// Kinds this build can unpack: .rar needs the archive library.
    private var kinds: [ArchiveFixture.Kind] {
        ArchiveFixture.Kind.allCases.filter { $0 == .zip || GameArchiveExtractor.canExtract(.rar) }
    }

    private func write(_ fixture: ArchiveFixture, _ kind: ArchiveFixture.Kind, name: String = "juego") throws -> URL {
        try write(fixture.data(kind), "\(name).\(kind.fileExtension)")
    }

    private func write(_ data: Data, _ name: String) throws -> URL {
        let url = workspace.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func requireSevenZip() throws {
        try XCTSkipUnless(GameArchiveExtractor.canExtract(.sevenZip), "This build has no .7z reader")
    }

    /// Relative path → content of every file written.
    private func files(in root: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for path in try fileManager.subpathsOfDirectory(atPath: root.path) {
            let url = root.appendingPathComponent(path)
            let type = try fileManager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
            XCTAssertNotEqual(type, .typeSymbolicLink, path)
            if type == .typeRegular {
                result[path.precomposedStringWithCanonicalMapping] = try Data(contentsOf: url)
            }
        }
        return result
    }

    private func assertIsTheGame(_ root: URL, _ message: String) throws {
        let found = try files(in: root)
        XCTAssertEqual(Set(found.keys), [
            "Aventura/Game.ini", "Aventura/Data/Scripts.rxdata", "Aventura/Audio/Canción ÁÉÍ.ogg", "Aventura/vacio.txt",
        ], message)
        XCTAssertEqual(found["Aventura/Data/Scripts.rxdata"]?.count, 20_000, message)
        XCTAssertEqual(found["Aventura/Audio/Canción ÁÉÍ.ogg"], Data("canción".utf8), message)
        XCTAssertEqual(try EngineDetector.detectGame(in: root).title, "Aventura ñandú", message)
    }

    private func assertRefused(
        _ url: URL, _ message: String = "", _ check: (GameArchiveError) -> Bool
    ) {
        XCTAssertThrowsError(try GameArchiveExtractor.extract(url, to: destination), message) { error in
            guard let failure = error as? GameArchiveError else {
                return XCTFail("\(message): unexpected \(error)")
            }
            XCTAssertTrue(check(failure), "\(message): \(failure)")
            XCTAssertFalse(failure.localizedDescription.isEmpty)
        }
        XCTAssertFalse(fileManager.fileExists(atPath: destination.path), "\(message): left files behind")
    }

    // MARK: - Healthy archives

    func testUnpacksTheSameGameFromEveryFormat() throws {
        for kind in kinds {
            var last: GameArchiveExtractor.Progress?
            let url = try write(.game(), kind)
            XCTAssertTrue(GameArchiveExtractor.isCompleteArchive(url))
            XCTAssertEqual(try GameArchiveExtractor.extract(url, to: destination) { last = $0 }, 4, "\(kind)")
            try assertIsTheGame(destination, "\(kind)")
            XCTAssertEqual(last?.completedBytes, last?.totalBytes)
            XCTAssertGreaterThan(last?.totalBytes ?? 0, 20_000)
            try fileManager.removeItem(at: destination)
        }
    }

    func testTheContentDecidesTheFormatWhateverTheNameSays() throws {
        // Some authors publish a .rar whose name ends in .zip.
        let url = try write(ArchiveFixture.game().data(.rar4), "juego.zip")
        guard GameArchiveExtractor.canExtract(.rar) else {
            return assertRefused(url) { $0 == .formatUnavailable(.rar) }
        }
        try GameArchiveExtractor.extract(url, to: destination)
        try assertIsTheGame(destination, "a .rar named .zip")
    }

    func testUnpacksEveryKindOfSevenZip() throws {
        try requireSevenZip()
        let fixtures = [
            ("lzma2", SevenZipFixtures.lzma2), ("lzma", SevenZipFixtures.lzma),
            ("ppmd", SevenZipFixtures.ppmd), ("link", SevenZipFixtures.link),
        ]
        for (name, data) in fixtures {
            let url = try write(data, "\(name).7z")
            XCTAssertTrue(GameArchiveExtractor.isCompleteArchive(url), name)
            XCTAssertEqual(try GameArchiveExtractor.extract(url, to: destination), 4, name)
            try assertIsTheGame(destination, name)
            try fileManager.removeItem(at: destination)
        }
    }

    func testUnpacksRARFilesWhoseLastBlockIsEmpty() throws {
        try XCTSkipUnless(GameArchiveExtractor.canExtract(.rar), "This build has no .rar reader")
        var fixture = ArchiveFixture()
        let sound = (0..<17_920).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) }
        fixture.items.append(.init(name: "Juego/Audio/golpe.wav", content: sound, isCompressed: true))
        fixture.add("Juego/Game.ini", "[Game]")
        try GameArchiveExtractor.extract(try write(fixture, .rar5), to: destination)
        XCTAssertEqual(try files(in: destination), [
            "Juego/Audio/golpe.wav": Data(sound), "Juego/Game.ini": Data("[Game]".utf8),
        ])
    }

    func testReadsNamesInOldWindowsEncodings() throws {
        let western = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosLatin1.rawValue)))
        let games: [(String.Encoding, [String])] = [
            (western, ["Axón/Game.ini", "Axón/Fogs/Pueblo Cándido.png", "Axón/máquina .png"]),
            (western, ["Juego/Pokémon Animados/Anís.png"]),
            (western, ["POKÉMON/CANCIÓN.ogg", "POKÉMON/ÉPÉE.png", "POKÉMON/crème.png", "POKÉMON/château.png"]),
            (.shiftJIS, ["ゲーム/Game.ini", "ゲーム/音楽/テスト.ogg"]),
            (.shiftJIS, ["Game/剣.png"]),
            (.shiftJIS, ["Game/ＢＧＭ/テスト.ogg"]),
        ]
        for (encoding, names) in games {
            for kind in kinds where kind != .rar5 {
                var fixture = ArchiveFixture()
                for name in names {
                    fixture.items.append(.init(
                        name: name, content: Array(name.utf8), legacyName: Array(name.data(using: encoding)!)))
                }
                try GameArchiveExtractor.extract(try write(fixture, kind), to: destination)
                XCTAssertEqual(
                    try files(in: destination),
                    Dictionary(uniqueKeysWithValues: names.map { ($0, Data($0.utf8)) }), "\(kind)")
                try fileManager.removeItem(at: destination)
            }
        }
    }

    func testReadsTheUnicodeNameKeptBesideTheOldOne() throws {
        let old = Array("Juego/__.ogg".utf8)
        var fixture = ArchiveFixture()
        fixture.items = [
            .init(name: "Juego/予兆.ogg", content: [1], legacyName: old, unicodeNameOwner: old),
            // The entry was renamed afterwards by a program that ignores it.
            .init(name: "Juego/antes.ogg", content: [2], legacyName: Array("Juego/ahora.ogg".utf8),
                  unicodeNameOwner: Array("Juego/antes.ogg".utf8)),
        ]
        try GameArchiveExtractor.extract(try write(fixture, .zip), to: destination)
        XCTAssertEqual(try files(in: destination), ["Juego/予兆.ogg": Data([1]), "Juego/ahora.ogg": Data([2])])
    }

    func testUnpacksTheUnicodeNamesOfOldRARs() {
        for name in ["Canción ÁÉÍ.ogg", "Audio\\BGM\\テスト曲 v2.ogg", "Données\\Œuvre – 終.txt", "a", "ñ"] {
            XCTAssertEqual(
                RARArchiveDirectory.decodeVersion4Name(ArchiveFixture.rar4UnicodeName(name), hasUnicode: true), name)
        }
    }

    func testRepeatedFilesOfARARAreCopied() throws {
        try XCTSkipUnless(GameArchiveExtractor.canExtract(.rar), "This build has no .rar reader")
        var fixture = ArchiveFixture.game()
        fixture.items.append(.init(name: "Aventura/Data/Copia.rxdata", copyOf: "Aventura/Data/Scripts.rxdata"))
        XCTAssertEqual(try GameArchiveExtractor.extract(try write(fixture, .rar5), to: destination), 5)
        XCTAssertEqual(try files(in: destination)["Aventura/Data/Copia.rxdata"]?.count, 20_000)
    }

    // MARK: - Hostile archives

    func testNothingIsWrittenOutsideTheDestination() throws {
        for evil in ["../fuera.txt", "/tmp/fuera.txt", "juego/../../fuera.txt", "C:/Windows/fuera.dll", "..\\fuera.txt"] {
            for kind in kinds {
                var fixture = ArchiveFixture.game()
                fixture.add(evil, "x")
                assertRefused(try write(fixture, kind), "\(kind) \(evil)") {
                    if case .unsafePath = $0 { true } else { false }
                }
            }
        }
        if GameArchiveExtractor.canExtract(.sevenZip) {
            assertRefused(try write(SevenZipFixtures.escaping, "malo.7z")) { $0 == .unsafePath("../fuera.txt") }
        }
        XCTAssertEqual(
            Set(try fileManager.contentsOfDirectory(atPath: workspace.path)).subtracting(["juego.zip", "juego.rar", "malo.7z"]),
            [])
    }

    func testLinksAreNeverCreatedNorFollowed() throws {
        for kind in kinds {
            var fixture = ArchiveFixture()
            fixture.items.append(.init(name: "Aventura", content: kind == .rar5 ? [] : Array("/etc".utf8), isLink: true))
            fixture.items.append(contentsOf: ArchiveFixture.game().items)
            XCTAssertEqual(try GameArchiveExtractor.extract(try write(fixture, kind), to: destination), 4, "\(kind)")
            try assertIsTheGame(destination, "\(kind)")
            try fileManager.removeItem(at: destination)
        }
    }

    func testNamesThatWindowsTreatsAsTheSameFileAreMerged() throws {
        for kind in kinds {
            var fixture = ArchiveFixture()
            fixture.add("Juego/Data/Map.rxdata", "viejo")
            fixture.add("juego/data/MAP.RXDATA", "nuevo")
            fixture.add("Juego/Canción.ogg", "una")
            fixture.add("Juego/Cancio\u{301}n.ogg", "otra")
            XCTAssertEqual(try GameArchiveExtractor.extract(try write(fixture, kind), to: destination), 2, "\(kind)")
            XCTAssertEqual(try files(in: destination), [
                "Juego/Data/Map.rxdata": Data("nuevo".utf8), "Juego/Canción.ogg": Data("otra".utf8),
            ], "\(kind)")
            try fileManager.removeItem(at: destination)
        }
    }

    func testAFileCannotAlsoBeAFolder() throws {
        for kind in kinds {
            var fixture = ArchiveFixture()
            fixture.add("Juego/Data", "archivo")
            fixture.add("Juego/data/Map.rxdata", "x")
            assertRefused(try write(fixture, kind), "\(kind)") { if case .corrupt = $0 { true } else { false } }
        }
    }

    func testArchivesThatWouldGrowOutOfProportionAreRefused() throws {
        for kind in kinds {
            var fixture = ArchiveFixture.game()
            for index in 0..<4 {
                fixture.items.append(.init(name: "relleno\(index)", content: [0], declaredSize: 4_000_000_000))
            }
            assertRefused(try write(fixture, kind), "\(kind)") {
                if case .suspiciousSize(let bytes) = $0 { bytes > 16_000_000_000 } else { false }
            }
        }
    }

    func testContentNeverOutgrowsTheDeclaredSize() throws {
        for kind in kinds {
            for declared in [3, 30] as [UInt64] {
                var fixture = ArchiveFixture.game()
                fixture.items.append(.init(
                    name: "Aventura/mentira.bin", content: Array("diez bytes".utf8), declaredSize: declared))
                assertRefused(try write(fixture, kind), "\(kind) \(declared)") {
                    if case .corrupt = $0 { true } else { false }
                }
            }
        }
    }

    // MARK: - Damaged, protected and split archives

    func testDetectsChangedContent() throws {
        for kind in kinds {
            var fixture = ArchiveFixture.game()
            fixture.items[1].corruptCRC = true
            assertRefused(try write(fixture, kind), "\(kind)") { if case .corrupt = $0 { true } else { false } }
        }
        try requireSevenZip()
        var data = SevenZipFixtures.lzma2
        data[60] ^= 0x55
        assertRefused(try write(data, "tocado.7z")) { if case .corrupt = $0 { true } else { false } }
    }

    func testCutDownloadsAreRefusedAndLeaveNothingBehind() throws {
        var samples = kinds.map { (ArchiveFixture.game().data($0), "corte.\($0.fileExtension)") }
        if GameArchiveExtractor.canExtract(.sevenZip) { samples.append((SevenZipFixtures.lzma2, "corte.7z")) }
        for (data, name) in samples {
            for length in stride(from: 9, to: data.count - 20, by: max(data.count / 40, 1)) {
                let url = try write(data.prefix(length), name)
                XCTAssertFalse(GameArchiveExtractor.isCompleteArchive(url), "\(name) \(length)")
                assertRefused(url, "\(name) \(length)") { if case .corrupt = $0 { true } else { false } }
            }
        }
    }

    /// Nothing an archive says may crash FGplay or escape the destination.
    func testRandomDamageNeverCrashes() throws {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random(_ bound: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(bound))
        }
        var samples = ArchiveFixture.Kind.allCases.map { ArchiveFixture.game().data($0) }
        samples += [SevenZipFixtures.lzma2, SevenZipFixtures.ppmd]
        for (index, sample) in samples.enumerated() {
            for _ in 0..<150 {
                var damaged = sample
                for _ in 0...random(6) {
                    // Half of the hits go to the headers, at both ends.
                    let position = random(2) == 0 ? random(damaged.count)
                        : random(2) == 0 ? random(min(120, damaged.count)) : damaged.count - 1 - random(min(300, damaged.count))
                    damaged[position] = UInt8(random(256))
                }
                let url = try write(damaged, "azar-\(index)")
                _ = GameArchiveExtractor.isCompleteArchive(url)
                _ = try? GameArchiveSummary.read(url)
                do {
                    try GameArchiveExtractor.extract(url, to: destination)
                    try fileManager.removeItem(at: destination)
                } catch {
                    XCTAssertTrue(error is GameArchiveError, "\(error)")
                    XCTAssertFalse(fileManager.fileExists(atPath: destination.path))
                }
            }
        }
        XCTAssertEqual(
            try fileManager.contentsOfDirectory(atPath: workspace.path).filter { !$0.hasPrefix("azar-") }, [])
    }

    func testProtectedArchivesAskForAnUnpackedFolder() throws {
        for kind in ArchiveFixture.Kind.allCases {
            var fixture = ArchiveFixture.game()
            fixture.items[1].isEncrypted = true
            let url = try write(fixture, kind)
            XCTAssertThrowsError(try GameArchiveSummary.read(url), "\(kind)") {
                XCTAssertEqual($0 as? GameArchiveError, .encrypted)
            }
            guard kind != .zip else { continue }
            fixture = .game()
            fixture.hasEncryptedNames = true
            XCTAssertThrowsError(try GameArchiveSummary.read(try write(fixture, kind)), "\(kind)") {
                XCTAssertEqual($0 as? GameArchiveError, .encrypted)
            }
        }
        try requireSevenZip()
        assertRefused(try write(SevenZipFixtures.password, "clave.7z")) { $0 == .encrypted }
        assertRefused(try write(SevenZipFixtures.hiddenNames, "oculto.7z")) { $0 == .encrypted }
    }

    func testPartsOfASplitArchiveAreNamedAsSuch() throws {
        for kind in ArchiveFixture.Kind.allCases {
            var fixture = ArchiveFixture.game()
            fixture.isVolume = true
            XCTAssertThrowsError(try GameArchiveSummary.read(try write(fixture, kind)), "\(kind)") {
                XCTAssertEqual($0 as? GameArchiveError, .multiPart, "\(kind)")
            }
        }
        for name in ["juego.part2.rar", "juego.r01", "juego.z01", "juego.7z.002", "juego.zip.003"] {
            let url = try write(Data("trozo sin firma".utf8), name)
            XCTAssertThrowsError(try GameArchiveSummary.read(url), name) {
                XCTAssertEqual($0 as? GameArchiveError, .multiPart, name)
            }
        }
        for name in ["juego.rar", "juego v1.02.rar", "partida.zip"] {
            XCTAssertFalse(GameArchiveFormat.isPartName(name), name)
        }
    }

    func testOtherFilesGetTheirOwnMessage() throws {
        let program = try write(Data([0x4D, 0x5A, 0x90, 0x00, 0x03, 0, 0, 0, 0]), "Setup.zip")
        assertRefused(program) { $0 == .windowsProgram }
        let text = try write(Data("<html>404 Not Found</html>".utf8), "juego.rar")
        assertRefused(text) { $0 == .notAnArchive }
        XCTAssertFalse(GameArchiveExtractor.isCompleteArchive(text))
        assertRefused(try write(Data(), "vacio.7z")) { $0 == .notAnArchive }
    }

    func testOldSolidRARsAreRefusedBeforeWritingAnything() throws {
        var fixture = ArchiveFixture.game()
        fixture.isSolid = true
        assertRefused(try write(fixture, .rar4)) { $0 == .unsupportedVariant(.rar) }
    }

    func testBuildsWithoutTheReaderSaySo() throws {
        guard !GameArchiveExtractor.canExtract(.rar) else { return }
        assertRefused(try write(.game(), .rar5)) { $0 == .formatUnavailable(.rar) }
        assertRefused(try write(SevenZipFixtures.lzma2, "juego.7z")) { $0 == .formatUnavailable(.sevenZip) }
    }

    // MARK: - Space and cancellation

    func testChecksTheFreeSpaceBeforeWriting() throws {
        for kind in kinds {
            let url = try write(.game(), kind)
            XCTAssertThrowsError(try GameArchiveExtractor.extract(
                url, to: destination, availableBytes: GameArchiveExtractor.spaceMargin + 20_000
            )) {
                guard case GameArchiveError.insufficientSpace(let needed)? = $0 as? GameArchiveError else {
                    return XCTFail("\($0)")
                }
                XCTAssertGreaterThan(needed, GameArchiveExtractor.spaceMargin + 20_000)
            }
            XCTAssertFalse(fileManager.fileExists(atPath: destination.path))
        }
    }

    func testDisksOtherThanTheSystemsAreNotTakenForFull() {
        XCTAssertEqual(GameImportSpace.available(forImportantUsage: 0, now: 112_713_728), 112_713_728)
        XCTAssertEqual(GameImportSpace.available(forImportantUsage: 0, now: 4_096), 4_096)
        XCTAssertEqual(GameImportSpace.available(forImportantUsage: 900, now: 100), 900)
        XCTAssertNil(GameImportSpace.available(forImportantUsage: nil, now: nil))
    }

    func testCancellingStopsAndDeletesWhatWasUnpacked() async throws {
        for kind in kinds {
            var fixture = ArchiveFixture.game()
            for index in 0..<12 {
                fixture.items.append(.init(name: "Aventura/grande\(index)", content: [UInt8](repeating: 7, count: 2_000_000)))
            }
            let url = try write(fixture, kind)
            let target = destination
            let work = Task.detached {
                try GameArchiveExtractor.extract(url, to: target) { progress in
                    if progress.completedBytes < progress.totalBytes { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            do {
                _ = try await work.value
                XCTFail("\(kind): not cancelled")
            } catch {
                XCTAssertTrue(error is CancellationError, "\(kind): \(error)")
            }
            XCTAssertFalse(fileManager.fileExists(atPath: destination.path), "\(kind)")
        }
    }

    func testAFailureKeepsAFolderThatAlreadyExisted() throws {
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("mío".utf8).write(to: destination.appendingPathComponent("nota.txt"))
        var fixture = ArchiveFixture.game()
        fixture.items[1].corruptCRC = true
        XCTAssertThrowsError(try GameArchiveExtractor.extract(try write(fixture, .zip), to: destination))
        XCTAssertEqual(try files(in: destination)["nota.txt"], Data("mío".utf8))
    }

    // MARK: - What the player is shown before adding a game

    func testSummaryNamesTheGameAndItsSize() throws {
        for kind in ArchiveFixture.Kind.allCases {
            let summary = try GameArchiveSummary.read(try write(.game(), kind, name: "descarga"))
            XCTAssertEqual(summary.content, .game(.rgssXP), "\(kind)")
            XCTAssertEqual(summary.fileCount, 4)
            XCTAssertGreaterThan(summary.expandedBytes, 20_000)
            XCTAssertGreaterThan(summary.archiveBytes, summary.expandedBytes)
            XCTAssertNil(summary.problem)
            // Without the archive library the names are still readable.
            let canRead = kind == .zip || GameArchiveExtractor.canExtract(.rar)
            XCTAssertEqual(summary.title, canRead ? "Aventura ñandú" : "Aventura", "\(kind)")
        }
        try requireSevenZip()
        let summary = try GameArchiveSummary.read(try write(SevenZipFixtures.lzma2, "descarga.7z"))
        XCTAssertEqual(summary.title, "Aventura ñandú")
        XCTAssertEqual(summary.content, .game(.rgssXP))
        XCTAssertEqual(summary.expandedBytes, 20_062)
    }

    func testSummaryFallsBackToTheFolderAndFileNames() throws {
        var fixture = ArchiveFixture()
        fixture.add("Mi Juego v1.2/Game.rgss3a", "x")
        XCTAssertEqual(try GameArchiveSummary.read(try write(fixture, .zip)).title, "Mi Juego v1.2")
        XCTAssertEqual(try GameArchiveSummary.read(try write(fixture, .zip)).content, .game(.rgssVXAce))
        fixture = ArchiveFixture()
        fixture.add("data/scripts.rvdata", "x")
        XCTAssertEqual(try GameArchiveSummary.read(try write(fixture, .zip, name: "Otro Juego")).title, "Otro Juego")
    }

    func testSummaryReadsTheTitleOfAProgramWithAnotherName() throws {
        var fixture = ArchiveFixture()
        fixture.add("Descarga 132/Aventura.rgssad", "x")
        fixture.add("Descarga 132/ajustes.ini", "[Pantalla]\r\nTitle=No es el juego\r\n")
        fixture.add("Descarga 132/Aventura.ini", "[Game]\r\nLibrary=RGSS102E.dll\r\nTitle=Aventura\r\n")
        XCTAssertEqual(try GameArchiveSummary.read(try write(fixture, .zip)).title, "Aventura")
    }

    func testSummaryExplainsWhatIsNotAGame() throws {
        func content(_ names: [String]) throws -> GameArchiveSummary {
            var fixture = ArchiveFixture()
            for name in names { fixture.add(name, "x") }
            return try GameArchiveSummary.read(try write(fixture, .zip))
        }
        let installer = try content(["Instalador/Setup_Juego.exe", "Instalador/LEEME.txt"])
        XCTAssertEqual(installer.content, .installer("Setup_Juego.exe"))
        XCTAssertTrue(try XCTUnwrap(installer.problem).contains("instalador"))
        let nested = try content(["Juego.rar", "LEEME.txt"])
        XCTAssertEqual(nested.content, .nestedArchive("Juego.rar"))
        XCTAssertTrue(try XCTUnwrap(nested.problem).contains("Juego.rar"))
        let nothing = try content(["Fotos/playa.jpg"])
        XCTAssertEqual(nothing.content, .noGame)
        XCTAssertNotNil(nothing.problem)
        // It may be a GameMaker 8 game: worth trying.
        let program = try content(["Juego/Juego.exe", "Juego/musica.ogg"])
        XCTAssertEqual(program.content, .windowsProgram("Juego.exe"))
        XCTAssertNil(program.problem)
    }

    func testSummarySaysWhichConsoleAGameIsFor() throws {
        func content(_ names: [String], _ kind: ArchiveFixture.Kind = .zip) throws -> GameArchiveSummary {
            var fixture = ArchiveFixture()
            for name in names { fixture.add(name, "x") }
            return try GameArchiveSummary.read(try write(fixture, kind))
        }
        for (name, console) in [("Aventura.NDS", "Nintendo DS"), ("a/Aventura (Es).gba", "Game Boy Advance"), ("Aventura.gb", "Game Boy"),
                                ("Aventura.gbc", "Game Boy Color"), ("Aventura.3ds", "Nintendo 3DS"), ("Aventura.cia", "Nintendo 3DS"),
                                ("Aventura.nes", "NES"), ("Aventura.sfc", "Super Nintendo"), ("Aventura.smc", "Super Nintendo"),
                                ("Aventura.n64", "Nintendo 64"), ("Aventura.z64", "Nintendo 64")] {
            let summary = try content(["LEEME.txt", name, "extras.zip"])
            XCTAssertEqual(summary.content, .consoleGame(try XCTUnwrap(ConsoleGameFile(name: (name as NSString).lastPathComponent))), name)
            let problem = try XCTUnwrap(summary.problem)
            XCTAssertTrue(problem.contains("un juego de \(console) («\((name as NSString).lastPathComponent)»)"), problem)
            XCTAssertTrue(problem.contains("juegos de PC"), problem)
        }
        XCTAssertNotNil(try content(["Aventura.nds"], .rar4).problem?.range(of: "Nintendo DS"))

        // A PC game may bring one along: it is still a PC game.
        XCTAssertEqual(try content(["Juego/Data/Scripts.rxdata", "Juego/Extra/Aventura.gba", "Aventura.gba"]).content, .game(.rgssXP))
        XCTAssertEqual(try content(["Juego/www/js/rpg_core.js", "Aventura.nds"]).content, .game(.rmmv))
        XCTAssertEqual(try content(["Juego/Juego.exe", "Aventura.nds"]).content, .windowsProgram("Juego.exe"))
        XCTAssertNil(try content(["Juego/Juego.exe", "Aventura.nds"]).problem)
        // Neither what a Mac adds beside a file nor other names are games.
        XCTAssertEqual(try content(["__MACOSX/._Aventura.nds", "notas.md", "disco.iso"]).content, .noGame)
    }

    func testAConsoleGameOnItsOwnIsExplained() throws {
        let url = workspace.appendingPathComponent("Aventura.nds")
        try Data([0x41, 0x56, 0x45, 0x4E, 0x54, 0x55, 0x52, 0x41]).write(to: url)
        XCTAssertThrowsError(try GameArchiveSummary.read(url)) { error in
            XCTAssertEqual(error.localizedDescription,
                           "Es un juego de Nintendo DS. FGplay abre juegos de PC hechos con RPG Maker o GameMaker 8, no juegos de consola.")
        }
        // The name of a folder says nothing.
        let folder = workspace.appendingPathComponent("Mi juego.gba", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertNil(ConsoleGameFile(url: folder))
        XCTAssertFalse(IncomingGameFiles.recognizes(folder))
        XCTAssertTrue(IncomingGameFiles.recognizes(url))
    }

    func testAFolderWithOnlyAConsoleGameIsExplained() throws {
        let folder = workspace.appendingPathComponent("Descargas", isDirectory: true)
        let inner = folder.appendingPathComponent("Aventura", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: inner.appendingPathComponent("Aventura.gba"))
        XCTAssertThrowsError(try EngineDetector.detectGame(in: folder)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Game Boy Advance («Aventura.gba»)"), error.localizedDescription)
        }
        // With a PC game beside it, the PC game is what counts.
        let game = folder.appendingPathComponent("Juego/Data", isDirectory: true)
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
        try Data("[Game]\r\nLibrary=RGSS104E.dll\r\nScripts=Data\\Scripts.rxdata\r\n".utf8)
            .write(to: folder.appendingPathComponent("Juego/Game.ini"))
        try Data("x".utf8).write(to: game.appendingPathComponent("Scripts.rxdata"))
        XCTAssertEqual(try EngineDetector.detectGame(in: folder).engine, .rgssXP)
    }

    func testRecognisesTheSameGameInAnotherVersion() {
        let same = [
            ("Pokemon Z V2.18", "Pokémon Z v2.20"), ("Reborn-19.5.0-windows", "Reborn 19.6"),
            ("Pokémon Añil", "POKEMON AÑIL v1.03b"), ("Realidea V4.1", "Realidea"),
            ("Pokemon_World_Frontier_v1.0.0_Windows_Linux", "Pokemon World Frontier"),
            ("Pokemon Titan (2)", "Pokemon Titan"),
        ]
        for (first, second) in same { XCTAssertTrue(GameTitleMatcher.isSameGame(first, second), "\(first) = \(second)") }
        let different = [
            ("Pokemon Reloaded", "Pokemon Reloaded 2"), ("Pokemon Z", "Pokemon X"), ("", ""),
            ("Pokemon Titan", "Pokemon Opalo V2.11"),
        ]
        for (first, second) in different {
            XCTAssertFalse(GameTitleMatcher.isSameGame(first, second), "\(first) ≠ \(second)")
        }
    }
}
