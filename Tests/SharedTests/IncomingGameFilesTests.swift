@testable import PlayerCore
import XCTest

@MainActor
final class IncomingGameFilesTests: XCTestCase {
    private var workspace: URL!
    private var inbox: URL { workspace.appendingPathComponent("Inbox", isDirectory: true) }

    override func setUp() async throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplay-Incoming-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: workspace)
    }

    private func makeGame(_ name: String, in folder: URL, title: String = "Aventura") throws -> URL {
        var fixture = ArchiveFixture()
        fixture.add("Game.ini", "[Game]\r\nLibrary=RGSS104E.dll\r\nTitle=\(title)\r\n")
        fixture.add("Data/Scripts.rxdata", "scripts")
        let url = folder.appendingPathComponent(name)
        try fixture.data(.zip).write(to: url)
        return url
    }

    private func summary(_ incoming: IncomingGameFiles) async throws -> GameArchiveSummary {
        for _ in 0..<500 {
            if case .ready(let summary) = incoming.offer?.state { return summary }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The file was never read: \(String(describing: incoming.offer))")
        throw CancellationError()
    }

    func testOffersOneFileAtATimeAndSaysWhatItIs() async throws {
        let incoming = IncomingGameFiles(temporaryCopyFolders: [inbox])
        let first = try makeGame("Uno.zip", in: inbox, title: "Uno")
        let second = try makeGame("Dos.zip", in: workspace, title: "Dos")
        incoming.receive([first, second])
        // iOS may hand over at launch what is also waiting in the inbox.
        incoming.receive([first])
        incoming.receiveLeftovers()

        let found = try await summary(incoming)
        XCTAssertEqual(found.title, "Uno")
        XCTAssertEqual(found.engine, .rgssXP)
        XCTAssertGreaterThan(found.expandedBytes, 0)

        XCTAssertEqual(incoming.accept(), first)
        XCTAssertNil(incoming.offer, "The next file waits until this one is imported")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path), "Still needed by the import")
        incoming.finish(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path), "The system's copy is no longer needed")

        let next = try await summary(incoming)
        XCTAssertEqual(next.title, "Dos")
        incoming.decline()
        XCTAssertNil(incoming.offer)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path), "The player's own file is never deleted")
    }

    func testDecliningDeletesTheSystemsCopy() throws {
        let incoming = IncomingGameFiles(temporaryCopyFolders: [inbox])
        let url = try makeGame("Uno.zip", in: inbox)
        incoming.receive([url])
        incoming.decline()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testOffersWhatAnEarlierLaunchLeftUnanswered() async throws {
        _ = try makeGame("Olvidado.zip", in: inbox, title: "Olvidado")
        try Data("nada".utf8).write(to: inbox.appendingPathComponent("notas.txt"))
        let incoming = IncomingGameFiles(temporaryCopyFolders: [inbox])
        incoming.receiveLeftovers()
        let found = try await summary(incoming)
        XCTAssertEqual(found.title, "Olvidado")
        incoming.decline()
        XCTAssertNil(incoming.offer, "Only compressed games are offered")
    }

    func testExplainsAFileThatCannotBeOpened() async throws {
        let url = workspace.appendingPathComponent("roto.zip")
        try Data("esto no es un zip".utf8).write(to: url)
        let incoming = IncomingGameFiles(temporaryCopyFolders: [])
        incoming.receive([url])
        for _ in 0..<500 where incoming.offer?.state == .reading {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(
            incoming.offer?.state,
            .failed(try XCTUnwrap(GameArchiveError.notAnArchive.errorDescription))
        )
    }

    func testAGameInTheLibraryIsRecognisedByAnyOfItsNames() throws {
        let archive = try makeGame("Pokemon Z v2.20.zip", in: workspace, title: "Pokémon Z")
        let found = try GameArchiveSummary.read(archive)
        func installed(_ names: [String], _ engine: EngineKind = .rgssXP) -> [InstalledGameName] {
            [InstalledGameName(id: UUID(), names: ["Otro"], engine: .rgssXP),
             InstalledGameName(id: UUID(), names: names, engine: engine)]
        }
        let byTitle = installed(["Pokemon Z V2.18"])
        XCTAssertEqual(found.installedVersion(in: byTitle), byTitle[1].id)
        let renamed = installed(["El favorito", "Pokemon Z v2.18"])
        XCTAssertEqual(found.installedVersion(in: renamed), renamed[1].id)
        XCTAssertNil(found.installedVersion(in: installed(["Pokémon Z"], .rgssVXAce)), "Another engine, another game")
        XCTAssertNil(found.installedVersion(in: installed(["Pokémon Zafiro"])))
    }

    func testTitlesLeftUnchangedByTheAuthorDoNotMatch() throws {
        let archive = try makeGame("Reminiscencia.zip", in: workspace, title: "Pokemon Essentials")
        let found = try GameArchiveSummary.read(archive)
        XCTAssertNil(found.installedVersion(in: [
            InstalledGameName(id: UUID(), names: ["Pokemon Essentials", "Titan"], engine: .rgssXP),
        ]))
    }
}
