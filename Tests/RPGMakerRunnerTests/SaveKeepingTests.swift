import Foundation
@testable import PlayerCore
import XCTest

/// What keeps a player's saves safe on every platform: bringing GameMaker saves out of the
/// game's folder, automatic copies and uploads that survive the app being closed.
final class SaveKeepingTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SaveKeeping-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suiteName = "SaveKeepingTests-\(UUID())"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - GameMaker saves

    func testGameMakerSavesLeaveTheGameFolderWithoutLosingAByte() throws {
        let game = try gameMakerFolder()
        try write("partida de 40 horas", to: "Saves/slot1.dat", in: game, at: imported + 5000)
        try write("ranura sin tocar", to: "Saves/slot2.dat", in: game, at: imported - 90000)
        try write("[opciones]", to: "config.ini", in: game, at: imported + 5000)
        let before = try contents(of: game)

        let report = try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: imported)

        XCTAssertEqual(report.copied, ["Saves/slot1.dat", "Saves/slot2.dat", "config.ini"])
        XCTAssertEqual(try contents(of: locations.saves), before.filter { report.copied.contains($0.key) })
        XCTAssertEqual(try contents(of: game), before, "The originals stay where they were")
        let date = try FileManager.default.attributesOfItem(
            atPath: locations.saves.appendingPathComponent("Saves/slot1.dat").path
        )[.modificationDate] as? Date
        XCTAssertEqual(try XCTUnwrap(date).timeIntervalSince(imported), 5000, accuracy: 1, "A copy keeps the save's date")
    }

    func testWithoutAnImportDateTheExecutableTellsWhatTheGameWrote() throws {
        let game = try gameMakerFolder()
        // Copying a game keeps its files' own dates; what the game writes is later than that.
        try write("progreso", to: "data/progreso.dat", in: game, at: Date(timeIntervalSinceNow: 60))
        let report = try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: nil)
        XCTAssertEqual(report.copied, ["data/progreso.dat"])
    }

    func testBringingSavesGoesOnAfterBeingInterrupted() throws {
        let game = try gameMakerFolder()
        for slot in 1...3 { try write("ranura \(slot)", to: "Saves/slot\(slot).sav", in: game, at: imported + 10) }
        // As left by a closed app: one file done and played since, another cut in half.
        try write("ranura 1 más avanzada", to: "Saves/slot1.sav", in: locations.saves, at: imported + 900)
        try write("ran", to: "Saves/slot2.sav.fgplay-new", in: locations.saves, at: imported + 900)

        let report = try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: imported)

        XCTAssertEqual(report.copied, ["Saves/slot2.sav", "Saves/slot3.sav"])
        XCTAssertEqual(try contents(of: locations.saves), [
            "Saves/slot1.sav": "ranura 1 más avanzada", "Saves/slot2.sav": "ranura 2", "Saves/slot3.sav": "ranura 3",
        ])
    }

    func testASaveThatCannotBeCopiedIsReportedAndTriedAgain() throws {
        let game = try gameMakerFolder()
        try write("ranura 1", to: "Saves/slot1.sav", in: game, at: imported + 10)
        try write("suelta", to: "otra.sav", in: game, at: imported + 10)
        // A file where the folder has to be.
        try write("estorbo", to: "Saves", in: locations.saves, at: imported)

        XCTAssertThrowsError(try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: imported))
        XCTAssertEqual(try contents(of: locations.saves)["otra.sav"], "suelta", "The others are not held back")
        XCTAssertFalse(FileManager.default.fileExists(atPath: locations.state.path), "It does not count as done")

        try FileManager.default.removeItem(at: locations.saves.appendingPathComponent("Saves"))
        XCTAssertEqual(
            try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: imported).copied, ["Saves/slot1.sav"]
        )
    }

    func testDeletedSavesStayDeleted() throws {
        let game = try gameMakerFolder()
        try write("borrada por el jugador", to: "Saves/Slot1.sav", in: game, at: imported + 10)
        try write("saves/slot1.sav\n", to: ".fgplay-deleted", in: locations.saves, at: imported + 20)
        XCTAssertEqual(try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: imported).copied, [])
    }

    func testASaveFromAComputerReplacesTheOneHereAndKeepsIt() throws {
        let game = try gameMakerFolder()
        try write("de aquí", to: "Saves/slot1.sav", in: game, at: imported + 10)
        try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: imported)
        try write("jugada aquí", to: "Saves/slot1.sav", in: locations.saves, at: imported + 500)
        XCTAssertEqual(try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: imported), .init(),
                       "The old file in the game folder never comes back")

        try write("traída del ordenador", to: "Saves/slot1.sav", in: game, at: imported + 300)
        let report = try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: imported)
        XCTAssertEqual(report.replaced, ["Saves/slot1.sav"])
        XCTAssertEqual(try contents(of: locations.saves)["Saves/slot1.sav"], "traída del ordenador")
        XCTAssertEqual(Array(try contents(of: locations.displaced).values), ["jugada aquí"])
    }

    func testAnUpdateThatIsNotInstalledDoesNotBringOldSavesBack() throws {
        for layout in [GameMakerSaveStore.Layout.gameMaker, .rpgMaker] {
            let folder = root.appendingPathComponent("\(layout)", isDirectory: true)
            let old = folder.appendingPathComponent("vieja", isDirectory: true)
            let new = folder.appendingPathComponent("nueva", isDirectory: true)
            let locations = GameMakerSaveStore.Locations(
                saves: folder.appendingPathComponent("saves", isDirectory: true),
                state: folder.appendingPathComponent("state.json"),
                displaced: folder.appendingPathComponent("displaced", isDirectory: true))
            let name = layout == .gameMaker ? "slot1.sav" : "Game.rxdata"
            try write("hora 1", to: name, in: old, at: imported + 10)
            try write("del autor", to: name, in: new, at: imported + 90_000)
            try GameMakerSaveStore.bringSaves(from: old, to: locations, importedAt: imported, layout: layout)
            try write("40 horas", to: name, in: locations.saves, at: imported + 500)

            try GameMakerSaveStore.acceptNewCopy(new, at: locations, layout: layout)
            for game in [old, new] {
                let report = try GameMakerSaveStore.bringSaves(
                    from: game, to: locations, importedAt: imported, layout: layout)
                XCTAssertEqual(report, .init(), "\(layout), \(game.lastPathComponent)")
                try GameMakerSaveStore.acceptNewCopy(new, at: locations, layout: layout)
            }
            XCTAssertEqual(try contents(of: locations.saves)[name], "40 horas")
        }
    }

    func testAnRPGMakerSaveFolderWithANameOfItsOwnIsBroughtToo() throws {
        for name in ["Save", "SaveData", "Save Data", "Guardar", "guardado", "Partidas", "Partidas Guardadas", "Saves",
                     "Saved Games", "savegame", "Save_Files", "Sauvegardes", "Salvataggi"] {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            let game = folder.appendingPathComponent("juego", isDirectory: true)
            let locations = GameMakerSaveStore.Locations(
                saves: folder.appendingPathComponent("saves", isDirectory: true),
                state: folder.appendingPathComponent("state.json"),
                displaced: folder.appendingPathComponent("displaced", isDirectory: true))
            try write("40 horas", to: "\(name)/Ranura 1.rxdata", in: game, at: imported + 10)
            try write("mapa", to: "Data/Map001.rxdata", in: game, at: imported + 10)
            try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: imported, layout: .rpgMaker)
            XCTAssertEqual(try contents(of: locations.saves), ["Ranura 1.rxdata": "40 horas"], name)
        }
    }

    func testANewCopyOfTheGameDoesNotReplaceTheSavesItFinds() throws {
        let game = try gameMakerFolder()
        try write("vieja", to: "Saves/slot1.sav", in: game, at: imported + 10)
        try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: imported)
        try write("40 horas", to: "Saves/slot1.sav", in: locations.saves, at: imported + 500)
        // The same game downloaded again, with a save of whoever packed it.
        try write("la del autor", to: "Saves/slot1.sav", in: game, at: Date())

        try GameMakerSaveStore.acceptNewCopy(game, at: locations)
        XCTAssertEqual(try GameMakerSaveStore.bringSaves(from: game, to: locations, importedAt: Date()), .init())
        XCTAssertEqual(try contents(of: locations.saves)["Saves/slot1.sav"], "40 horas")
    }

    // MARK: - Whose saves

    func testKeptSavesGoToTheSameGameAndPreferTheSameCopy() throws {
        func owner(_ title: String, _ engine: EngineKind = .rgssXP, content: String? = nil) -> SaveOwner {
            SaveOwner(title: title, engine: engine, recipe: GameRuntimeRecipe(genericXP: .ruby18), content: content.map {
                GameContentIdentity(algorithm: "test", engine: engine, digest: $0)
            })
        }
        let old = KeptSaves(gameID: UUID(), owner: owner("Aventura", content: "a"), lastSavedAt: imported)
        let played = KeptSaves(gameID: UUID(), owner: owner("Aventura", content: "b"), lastSavedAt: imported + 100)
        let other = KeptSaves(gameID: UUID(), owner: owner("Otra", content: "a"), lastSavedAt: imported + 900)
        let kept = [old, played, other]
        XCTAssertEqual(KeptSaves.best(for: owner("Aventura", content: "a"), in: kept), old)
        XCTAssertEqual(KeptSaves.best(for: owner("Aventura", content: "nueva versión"), in: kept), played)
        XCTAssertNil(KeptSaves.best(for: owner("Aventura", .gameMaker8), in: kept), "Another engine cannot read them")
        XCTAssertNil(KeptSaves.best(for: owner("Desconocida"), in: kept))
    }

    // MARK: - Automatic copies

    @MainActor
    func testLeavingRightAfterSavingStillCopiesThatSave() async throws {
        let copies = CopyRecorder(directory: locations.saves)
        try write("antes", to: "Game.rxdata", in: locations.saves, at: Date(timeIntervalSinceNow: -100))
        let session = AutomaticSaveBackup(savesDirectory: locations.saves) { try await copies.copyIfNeeded() }
        session.start()
        try await waitUntil { await copies.made == ["antes"] }

        try write("recién guardada", to: "Game.rxdata", in: locations.saves, at: Date())
        await session.finish().value  // well before the 3 s of quiet

        let made = await copies.made
        XCTAssertEqual(made, ["antes", "recién guardada"])
        XCTAssertTrue(session.hasSeenSave)
    }

    @MainActor
    func testTheNextSessionCopiesWhatThePreviousOneCouldNot() async throws {
        let copies = CopyRecorder(directory: locations.saves)
        try write("sin copia", to: "Game.rxdata", in: locations.saves, at: Date())
        // The app was closed at once: nothing ran after the save.
        let next = AutomaticSaveBackup(savesDirectory: locations.saves) { try await copies.copyIfNeeded() }
        next.start()
        try await waitUntil { await copies.made == ["sin copia"] }
        XCTAssertFalse(next.hasSeenSave)
        await next.finish().value
        let made = await copies.made
        XCTAssertEqual(made, ["sin copia"], "The same saves are not copied twice")
    }

    @MainActor
    func testTheLastCopyIsTriedAgainWhenItFails() async throws {
        let copies = CopyRecorder(directory: locations.saves, failures: 2)
        try write("partida", to: "Game.rxdata", in: locations.saves, at: Date())
        let session = AutomaticSaveBackup(savesDirectory: locations.saves) { try await copies.copyIfNeeded() }
        await session.finish().value
        let made = await copies.made
        XCTAssertEqual(made, ["partida"])
    }

    /// A game that stopped with an error can be opened again in the same window.
    @MainActor
    func testOpeningTheGameAgainKeepsCopyingItsSaves() async throws {
        let copies = CopyRecorder(directory: locations.saves)
        try write("antes", to: "Game.rxdata", in: locations.saves, at: Date(timeIntervalSinceNow: -100))
        let session = AutomaticSaveBackup(savesDirectory: locations.saves) { try await copies.copyIfNeeded() }
        session.start()
        await session.finish().value

        session.start()
        try write("tras reintentar", to: "Game.rxdata", in: locations.saves, at: Date())
        await session.finish().value
        let made = await copies.made
        XCTAssertEqual(made, ["antes", "tras reintentar"])
    }

    /// Reading the saves to copy them used to count as a new save, so the wait started over
    /// and no copy was ever made while playing.
    @MainActor
    func testReadingTheSavesIsNotAChangeAndWritingThemIs() async throws {
        let saves = root.appendingPathComponent("Partidas")
        try write("partida", to: "Save01.rxdata", in: saves, at: Date(timeIntervalSinceNow: -3600))
        let file = saves.appendingPathComponent("Save01.rxdata")
        let changes = ChangeCounter()
        let monitor = SaveChangeMonitor(rootURL: saves) { changes.add() }
        monitor.start()
        defer { monitor.stop() }
        try await Task.sleep(for: .milliseconds(300))

        for _ in 0..<3 {
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            XCTAssertEqual(data.reduce(0) { $0 &+ Int($1) }, Data("partida".utf8).reduce(0) { $0 &+ Int($1) })
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(changes.count, 0)

        // The same size and in place, as a game does.
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: Data("PARTIDA".utf8))
        try handle.close()
        try await waitUntil { changes.count > 0 }
    }

    func testAutomaticCopiesKeepTheLastOnesAndOneOfEachDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let today = calendar.startOfDay(for: imported).addingTimeInterval(20 * 3600)
        // 12 copies today, 3 on each of the 6 days before.
        var copies = (0..<12).map { (id: "hoy-\($0)", createdAt: today - Double($0) * 60) }
        for day in 1...6 {
            copies += (0..<3).map { (id: "\(day)-\($0)", createdAt: today - Double(day) * 86400 - Double($0) * 60) }
        }
        let kept = AutomaticSaveCopyRetention.kept(copies.shuffled(), calendar: calendar)
        XCTAssertEqual(kept, Set((0..<10).map { "hoy-\($0)" } + (1...4).map { "\($0)-0" }))
    }

    // MARK: - Uploads

    func testAnUploadStaysPendingUntilItIsDone() async throws {
        let ledger = SaveUploadLedger(defaults: defaults), cloud = CloudDouble(), game = UUID()
        let savedAt = Date(timeIntervalSinceNow: -7200)
        try write("partida", to: "Game.rxdata", in: locations.saves, at: savedAt)
        ledger.sessionStarted(gameID: game, at: savedAt - 100)
        cloud.setOnline(false)
        do {
            _ = try await upload(game, ledger, cloud)
            XCTFail("Without a connection it cannot finish")
        } catch {}
        // The app opens again.
        let reopened = SaveUploadLedger(defaults: defaults)
        XCTAssertTrue(reopened.mayNeedUpload(gameID: game))
        cloud.setOnline(true)
        let outcome = try await upload(game, reopened, cloud)
        XCTAssertEqual(outcome, .uploaded(files: 1))
        XCTAssertFalse(reopened.mayNeedUpload(gameID: game))
        XCTAssertEqual(cloud.snapshots.count, 1)
        XCTAssertEqual(cloud.snapshots[0].createdAt.timeIntervalSince(savedAt), 0, accuracy: 1,
                       "A late upload carries the date of the save, not today's")

        // As many times as copies iCloud keeps, so another device's would all be gone.
        for _ in 1...CloudKitSaveSyncClient.maximumSnapshotsPerGame {
            reopened.sessionStarted(gameID: game)
            let again = try await upload(game, reopened, cloud)
            XCTAssertEqual(again, .alreadyThere, "Playing without saving adds nothing")
        }
        XCTAssertEqual(cloud.snapshots.count, 1)
    }

    func testALateUploadNeverPushesOutNewerSavesFromAnotherDevice() async throws {
        let ledger = SaveUploadLedger(defaults: defaults), cloud = CloudDouble(), game = UUID()
        let savedAt = Date(timeIntervalSinceNow: -86400)
        try write("vieja", to: "Game.rxdata", in: locations.saves, at: savedAt)
        ledger.sessionStarted(gameID: game, at: savedAt)
        for hour in 1...CloudKitSaveSyncClient.maximumSnapshotsPerGame {
            cloud.add(createdAt: savedAt + Double(hour) * 3600, identity: identity)
        }
        let before = cloud.snapshots
        let outcome = try await upload(game, ledger, cloud)
        XCTAssertEqual(outcome, .newerOnesElsewhere)
        XCTAssertEqual(cloud.snapshots, before)
        XCTAssertFalse(ledger.mayNeedUpload(gameID: game))

        // With room left it is added, still below the newer one.
        cloud.keepNewest(1)
        ledger.sessionStarted(gameID: game, at: savedAt)
        ledger.forgetUploads(of: identity)
        let added = try await upload(game, ledger, cloud)
        XCTAssertEqual(added, .uploaded(files: 1))
        XCTAssertEqual(cloud.snapshots.max { $0.createdAt < $1.createdAt }, before.max { $0.createdAt < $1.createdAt })
    }

    func testPlayingAgainDuringAnUploadLeavesTheNewSessionPending() async throws {
        let ledger = SaveUploadLedger(defaults: defaults), cloud = CloudDouble(), game = UUID()
        try write("uno", to: "Game.rxdata", in: locations.saves, at: Date())
        ledger.sessionStarted(gameID: game, at: Date(timeIntervalSinceNow: -60))
        cloud.whileUploading { ledger.sessionStarted(gameID: game) }
        _ = try await upload(game, ledger, cloud)
        XCTAssertTrue(ledger.mayNeedUpload(gameID: game))
    }

    // MARK: - Upkeep

    @MainActor
    func testAClosedAppCopiesAndUploadsTheNextTimeItOpens() async throws {
        let copies = CopyRecorder(directory: locations.saves), cloud = CloudDouble(), game = UUID()
        let first = upkeep([game], copies, cloud)
        first.gameStarted(game)
        try write("partida", to: "Game.rxdata", in: locations.saves, at: Date())
        // Swiped away here: neither `gameEnded` nor anything else runs.

        let opened = upkeep([game], copies, cloud)
        await opened.catchUp().value
        let made = await copies.made
        XCTAssertEqual(made, ["partida"])
        XCTAssertEqual(cloud.snapshots.count, 1)
        await opened.catchUp().value
        XCTAssertEqual(cloud.snapshots.count, 1)
    }

    @MainActor
    func testNothingIsUploadedUnderAGameThatIsRunning() async throws {
        let copies = CopyRecorder(directory: locations.saves), cloud = CloudDouble(), game = UUID()
        try write("partida", to: "Game.rxdata", in: locations.saves, at: Date())
        let upkeep = upkeep([game], copies, cloud)
        upkeep.gameStarted(game)
        await upkeep.catchUp().value
        XCTAssertEqual(cloud.snapshots.count, 0)
        upkeep.gameEnded(game, isCopied: true)
        await upkeep.catchUp().value
        XCTAssertEqual(cloud.snapshots.count, 1)
    }

    @MainActor
    func testUploadsAreTriedAgainWhenTheConnectionReturns() async throws {
        let copies = CopyRecorder(directory: locations.saves), cloud = CloudDouble(), games = [UUID(), UUID()]
        try write("partida", to: "Game.rxdata", in: locations.saves, at: Date())
        let upkeep = upkeep(games, copies, cloud)
        cloud.setOnline(false)
        await upkeep.catchUp().value
        XCTAssertEqual(cloud.attempts, 1, "Without a connection the rest would fail too")
        cloud.setOnline(true)
        upkeep.networkDidReturn()
        await upkeep.catchUp().value
        XCTAssertEqual(cloud.snapshots.count, 2)
    }

    @MainActor
    func testAProblemWithOneGameDoesNotStopTheOthers() async throws {
        let copies = CopyRecorder(directory: locations.saves), cloud = CloudDouble(), games = [UUID(), UUID()]
        try write("partida", to: "Game.rxdata", in: locations.saves, at: Date())
        cloud.failNext(with: SaveSyncError.packageTooLarge)
        await upkeep(games, copies, cloud).catchUp().value
        XCTAssertEqual(cloud.attempts, 2)
        XCTAssertEqual(cloud.snapshots.count, 1)
    }

    // MARK: - Helpers

    private let imported = Date(timeIntervalSince1970: 1_790_000_000)
    private let identity = GameContentIdentity(
        algorithm: GameContentIdentity.saveCompatibilityAlgorithm,
        engine: .rgssXP,
        digest: String(repeating: "c", count: 64)
    )

    private var locations: GameMakerSaveStore.Locations {
        let folder = root.appendingPathComponent("player", isDirectory: true)
        return .init(
            saves: folder.appendingPathComponent("UserData", isDirectory: true),
            state: folder.appendingPathComponent("GameMakerSaves.json"),
            displaced: folder.appendingPathComponent("Displaced", isDirectory: true)
        )
    }

    /// A game as it comes, dated years before being imported.
    private func gameMakerFolder() throws -> URL {
        let game = root.appendingPathComponent("game", isDirectory: true)
        for path in ["Juego.exe", "data/mapa.txt", "Saves/fondo.png", "música.ogg"] {
            try write("original de \(path)", to: path, in: game, at: imported - 9_000_000)
        }
        return game
    }

    private func write(_ text: String, to path: String, in folder: URL, at date: Date) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    private func contents(of folder: URL) throws -> [String: String] {
        guard let files = FileManager.default.enumerator(atPath: folder.path) else { return [:] }
        var contents: [String: String] = [:]
        for case let path as String in files where files.fileAttributes?[.type] as? FileAttributeType == .typeRegular {
            contents[path] = try String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8)
        }
        return contents
    }

    private func upload(
        _ game: UUID, _ ledger: SaveUploadLedger, _ cloud: CloudDouble
    ) async throws -> SaveUploadOutcome {
        try await SaveUploader(ledger: ledger).upload(
            gameID: game, savesDirectory: locations.saves, identity: identity,
            recipe: GameRuntimeRecipe(genericXP: .ruby18), using: cloud
        )
    }

    @MainActor
    private func upkeep(_ games: [UUID], _ copies: CopyRecorder, _ cloud: CloudDouble) -> SaveUpkeep {
        let source = SaveUpkeep.UploadSource(savesDirectory: locations.saves, identity: identity)
        return SaveUpkeep(
            ledger: SaveUploadLedger(defaults: defaults), canUpload: { true }, makeClient: { cloud }
        ) {
            games.map {
                SaveUpkeep.Game(
                    gameID: $0, recipe: GameRuntimeRecipe(genericXP: .ruby18),
                    uploadSource: { source }, bringTogether: {},
                    copyIfNeeded: { _ = try await copies.copyIfNeeded() }
                )
            }
        }
    }

    @MainActor
    private func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
        for _ in 0..<500 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out")
    }
}

/// Copies like the real stores: only when no copy has these saves yet.
private actor CopyRecorder {
    private let url: URL
    private var failures: Int
    private(set) var made: [String] = []

    init(directory: URL, failures: Int = 0) {
        url = directory.appendingPathComponent("Game.rxdata")
        self.failures = failures
    }

    func copyIfNeeded() throws -> Bool {
        if failures > 0 {
            failures -= 1
            throw CocoaError(.fileWriteOutOfSpace)
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8), !made.contains(text) else { return false }
        made.append(text)
        return true
    }
}

/// iCloud's side of an upload: a history that keeps the newest snapshots.
private final class CloudDouble: SaveSnapshotUploading, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [CloudKitSaveSyncRecord] = []
    private var isOnline = true
    private var nextError: (any Error)?
    private var tries = 0
    private var during: (@Sendable () -> Void)?

    var snapshots: [CloudKitSaveSyncRecord] { lock.withLock { records } }
    var attempts: Int { lock.withLock { tries } }

    func setOnline(_ online: Bool) { lock.withLock { isOnline = online } }
    func failNext(with error: any Error) { lock.withLock { nextError = error } }
    func whileUploading(_ work: @escaping @Sendable () -> Void) { lock.withLock { during = work } }

    func add(createdAt: Date, identity: GameContentIdentity) {
        lock.withLock {
            records.append(.init(id: UUID(), createdAt: createdAt, byteCount: 1, sha256: "", gameIdentity: identity))
        }
    }

    func keepNewest(_ count: Int) {
        lock.withLock { records = Array(records.sorted { $0.createdAt > $1.createdAt }.prefix(count)) }
    }

    func listSnapshots(matching gameIdentity: GameContentIdentity?) async throws -> [CloudKitSaveSyncRecord] {
        try lock.withLock {
            guard isOnline else { throw URLError(.notConnectedToInternet) }
            return records.filter { gameIdentity == nil || $0.gameIdentity == gameIdentity }
        }
    }

    func uploadSnapshot(_ captured: SaveSyncCapturedSnapshot) async throws -> SaveSyncSnapshotManifest {
        let work = try lock.withLock {
            tries += 1
            guard isOnline else { throw URLError(.notConnectedToInternet) }
            if let error = nextError {
                nextError = nil
                throw error
            }
            return during
        }
        work?()
        add(createdAt: captured.manifest.createdAt, identity: captured.manifest.gameIdentity)
        keepNewest(CloudKitSaveSyncClient.maximumSnapshotsPerGame)
        return captured.manifest
    }
}

private final class ChangeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var changes = 0
    var count: Int { lock.withLock { changes } }
    func add() { lock.withLock { changes += 1 } }
}
