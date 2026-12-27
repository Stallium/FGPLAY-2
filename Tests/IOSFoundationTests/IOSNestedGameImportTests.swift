import Foundation
import IOSRuntimeKit
import PlayerCore
import XCTest

@MainActor
final class IOSNestedGameImportTests: XCTestCase {
    func testStrictDetectorKeepsRootContractWhileDiscoveryFindsUniqueNestedXP() throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let wrapper = root.appendingPathComponent("NovaV2.0")
        let game = wrapper.appendingPathComponent("Nova")
        try makeXP(game)
        XCTAssertThrowsError(try EngineDetector.detectGame(at: wrapper))
        let detected = try EngineDetector.detectGame(in: wrapper)
        XCTAssertEqual(detected.rootURL.standardizedFileURL.path, game.standardizedFileURL.path)
        XCTAssertEqual(detected.engine, .rgssXP)
        XCTAssertEqual(detected.recommendedRubyVersion, .ruby30)
        XCTAssertEqual(try EngineDetector.detectGame(in: game).rootURL.path, game.path)
    }

    func testDiscoveryRejectsAmbiguousRootsAndDoesNotFollowExternalSymlink() throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let wrapper = root.appendingPathComponent("Package")
        try makeXP(wrapper.appendingPathComponent("First"))
        try makeXP(wrapper.appendingPathComponent("Second"))
        XCTAssertThrowsError(try EngineDetector.detectGame(in: wrapper), "Never silently pick one of two games")
        let linkWrapper = root.appendingPathComponent("OnlyLink")
        try FileManager.default.createDirectory(at: linkWrapper, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkWrapper.appendingPathComponent("Game"),
                                                   withDestinationURL: wrapper.appendingPathComponent("First"))
        XCTAssertThrowsError(try EngineDetector.detectGame(in: linkWrapper), "Discovery must not escape through a link")
    }

    func testManualNestedLibraryScanPreservesPublishedRootUUIDCacheAndSaveIdentity() async throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let imported = root.appendingPathComponent("ImportedGames")
        let wrapper = imported.appendingPathComponent("NovaV2.0")
        let nested = wrapper.appendingPathComponent("Nova")
        try makeXP(nested)
        let before = try Data(contentsOf: nested.appendingPathComponent("Game.ini"))
        let library = makeLibrary(imported, sandbox: root)
        await library.refresh()
        XCTAssertEqual(library.games.count, 1)
        XCTAssertTrue(library.scanIssues.isEmpty)
        let first = try XCTUnwrap(library.games.first)
        XCTAssertEqual(first.rootURL.path, wrapper.path)
        XCTAssertEqual(first.gameRelativePath, "Nova")
        XCTAssertEqual(first.gameDirectoryURL.path, nested.path)
        XCTAssertEqual(first.profile.rubyVersion, .ruby30)
        let roots = try IOSGameStorageCoordinator.prepare(gameID: first.id, profile: first.profile,
            documentsURL: root.appendingPathComponent("Documents"), applicationSupportURL: root.appendingPathComponent("Support"))
        try FileManager.default.createDirectory(at: roots.userDataURL, withIntermediateDirectories: true)
        let save = roots.userDataURL.appendingPathComponent("Save01.rxdata")
        try Data("UUID-owned save".utf8).write(to: save)
        let reloaded = makeLibrary(imported, sandbox: root)
        XCTAssertEqual(reloaded.games.first?.id, first.id, "Cached first paint must retain identity")
        XCTAssertEqual(reloaded.games.first?.gameDirectoryURL.path, nested.path)
        await reloaded.refresh()
        let again = try XCTUnwrap(reloaded.games.first)
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(again.rootURL.path, wrapper.path)
        XCTAssertEqual(again.gameRelativePath, "Nova")
        let next = try IOSGameStorageCoordinator.prepare(gameID: again.id, profile: again.profile,
            documentsURL: root.appendingPathComponent("Documents"), applicationSupportURL: root.appendingPathComponent("Support"))
        XCTAssertEqual(next.userDataURL.path, roots.userDataURL.path)
        XCTAssertEqual(try Data(contentsOf: save), Data("UUID-owned save".utf8))
        XCTAssertEqual(try Data(contentsOf: nested.appendingPathComponent("Game.ini")), before)
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: imported.appendingPathComponent(".rpgmr-library.json"))) as? [String: Any]
        let entries = try XCTUnwrap(manifest?["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?["folderName"] as? String, "NovaV2.0")
        XCTAssertEqual(entries.first?["gameRelativePath"] as? String, "Nova")
    }

    func testPickerImportCopiesWrapperWithoutChangingSourceAndRelaunchUsesInnerRoot() async throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("NovaV2.0")
        try makeXP(source.appendingPathComponent("Nova"))
        let readme = source.appendingPathComponent("README.txt")
        try Data("wrapper sentinel".utf8).write(to: readme)
        let sourceScripts = source.appendingPathComponent("Nova/Data/Scripts.rxdata")
        let before = try Data(contentsOf: sourceScripts)
        let imported = root.appendingPathComponent("ImportedGames")
        let library = makeLibrary(imported, sandbox: root)
        let game = try await library.importGame(from: source)
        XCTAssertEqual(game.rootURL.deletingLastPathComponent().path, imported.path)
        XCTAssertEqual(game.gameRelativePath, "Nova")
        XCTAssertEqual(game.gameDirectoryURL.path, game.rootURL.appendingPathComponent("Nova").path)
        XCTAssertEqual(try Data(contentsOf: game.gameDirectoryURL.appendingPathComponent("Data/Scripts.rxdata")), before)
        XCTAssertEqual(try Data(contentsOf: game.rootURL.appendingPathComponent("README.txt")), Data("wrapper sentinel".utf8))
        XCTAssertEqual(try Data(contentsOf: sourceScripts), before)
        let reloaded = makeLibrary(imported, sandbox: root)
        await reloaded.refresh()
        XCTAssertEqual(reloaded.games.first?.id, game.id)
        XCTAssertEqual(reloaded.games.first?.gameDirectoryURL.path, game.gameDirectoryURL.path)
    }

    func testNestedPathInManifestCannotEscapeOrTraverseSymbolicDirectory() async throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let imported = root.appendingPathComponent("ImportedGames")
        let wrapper = imported.appendingPathComponent("NovaV2.0")
        let inner = wrapper.appendingPathComponent("Nova")
        try makeXP(inner)
        let library = makeLibrary(imported, sandbox: root)
        await library.refresh()
        XCTAssertEqual(library.games.count, 1)
        let manifestURL = imported.appendingPathComponent(".rpgmr-library.json")
        let valid = try Data(contentsOf: manifestURL)
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: valid) as? [String: Any])
        var entries = try XCTUnwrap(manifest["entries"] as? [[String: Any]])
        entries[0]["gameRelativePath"] = "../../Outside"
        manifest["entries"] = entries
        let malicious = try JSONSerialization.data(withJSONObject: manifest)
        try malicious.write(to: manifestURL)
        let rejected = makeLibrary(imported, sandbox: root)
        XCTAssertTrue(rejected.games.isEmpty)
        XCTAssertNotNil(rejected.lastErrorMessage)
        XCTAssertEqual(try Data(contentsOf: manifestURL), malicious)
        try valid.write(to: manifestURL)
        let outside = root.appendingPathComponent("Outside")
        try FileManager.default.moveItem(at: inner, to: outside)
        try FileManager.default.createSymbolicLink(at: inner, withDestinationURL: outside)
        let linked = makeLibrary(imported, sandbox: root)
        XCTAssertTrue(linked.games.isEmpty, "Cached nested paths must not follow a replacement symlink")
        await linked.refresh()
        XCTAssertTrue(linked.games.isEmpty)
    }

    func testWrappedAnilUpdateChangesInternalPathWithoutChangingUUIDHistoryOrCanonicalSave() async throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let firstSource = root.appendingPathComponent("First Package")
        let secondSource = root.appendingPathComponent("Update Package")
        try makeAnil(firstSource.appendingPathComponent("Game"), payload: "v1", version: "4.0.0")
        try makeAnil(secondSource.appendingPathComponent("Anil"), payload: "v2", version: "4.0.1")
        let imported = root.appendingPathComponent("ImportedGames")
        let library = makeLibrary(imported, sandbox: root)
        let first = try await library.importGame(from: firstSource)
        XCTAssertEqual(first.profile.knownProfile, .pokemonAnil)
        let played = Date(timeIntervalSince1970: 1_820_000_000)
        await library.recordSuccessfulLaunch(gameID: first.id, at: played)
        let roots = try IOSGameStorageCoordinator.prepare(gameID: first.id, profile: first.profile,
            documentsURL: root.appendingPathComponent("Documents"), applicationSupportURL: root.appendingPathComponent("Support"))
        try FileManager.default.createDirectory(at: roots.userDataURL, withIntermediateDirectories: true)
        let save = roots.userDataURL.appendingPathComponent("Game.rxdata")
        try Data("canonical-save".utf8).write(to: save)
        try Data("stale-distribution-save".utf8).write(to: secondSource.appendingPathComponent("Anil/Game.rxdata"))
        let updated = try await library.importGame(from: secondSource, preferredUpdateGameID: first.id)
        XCTAssertEqual(updated.id, first.id)
        XCTAssertEqual(updated.rootURL.path, first.rootURL.path)
        XCTAssertEqual(updated.gameRelativePath, "Anil")
        XCTAssertEqual(updated.lastPlayedAt, played)
        XCTAssertEqual(try Data(contentsOf: updated.gameDirectoryURL.appendingPathComponent("Data/Scripts.rxdata")), Data("v2".utf8))
        XCTAssertEqual(try Data(contentsOf: save), Data("canonical-save".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: updated.gameDirectoryURL.appendingPathComponent("Game.rxdata").path))
        let reloaded = makeLibrary(imported, sandbox: root)
        await reloaded.refresh()
        XCTAssertEqual(reloaded.games.count, 1)
        XCTAssertEqual(reloaded.games.first?.id, first.id)
        XCTAssertEqual(reloaded.games.first?.gameRelativePath, "Anil")
        XCTAssertEqual(reloaded.games.first?.lastPlayedAt, played)
    }

    func testGameMakerDiagnosticRequiresBoundedValidPEResourcesAndNeverOverridesRPG() throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let markers = Data("Runner TRunnerForm created with a Release Candidate of Game Maker 8.0".utf8)
        let executable = root.appendingPathComponent("Synthetic.exe")
        try makePE(resources: markers).write(to: executable)
        XCTAssertThrowsError(try EngineDetector.detectGame(at: root)) { error in
            XCTAssertTrue(error.localizedDescription.contains("GameMaker"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("no admite"), error.localizedDescription)
        }
        try makeXP(root)
        XCTAssertEqual(try EngineDetector.detectGame(at: root).engine, .rgssXP,
                       "An unrelated Windows executable must not mask actual RPG data")
    }

    func testInvalidNestedPathRejectsNewImportBeforePublicationAndKeepsOriginalBytes() async throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Unsafe Package")
        let inner = source.appendingPathComponent("Nova\\bad-name")
        try makeXP(inner)
        let ini = try Data(contentsOf: inner.appendingPathComponent("Game.ini"))
        let scripts = try Data(contentsOf: inner.appendingPathComponent("Data/Scripts.rxdata"))
        let imported = root.appendingPathComponent("ImportedGames")
        let library = makeLibrary(imported, sandbox: root)
        do {
            _ = try await library.importGame(from: source)
            XCTFail("An unsafe relative game path must fail before a folder is published")
        } catch {}
        XCTAssertTrue(library.games.isEmpty)
        let entries = (try? FileManager.default.contentsOfDirectory(at: imported, includingPropertiesForKeys: nil, options: [])) ?? []
        XCTAssertTrue(entries.isEmpty, "No published orphan, staging payload or manifest may remain after rejection")
        XCTAssertEqual(try Data(contentsOf: inner.appendingPathComponent("Game.ini")), ini)
        XCTAssertEqual(try Data(contentsOf: inner.appendingPathComponent("Data/Scripts.rxdata")), scripts)
    }

    func testInvalidWrappedAnilUpdateLeavesPublishedFolderManifestUUIDHistoryAndSaveUntouched() async throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Anil Original")
        let update = root.appendingPathComponent("Anil Invalid Update")
        try makeAnil(source.appendingPathComponent("Game"), payload: "original-v1", version: "4.0.0")
        let invalidInner = update.appendingPathComponent("Anil\\bad-name")
        try makeAnil(invalidInner, payload: "invalid-v2", version: "4.0.1")
        let originalUpdateINI = try Data(contentsOf: invalidInner.appendingPathComponent("Game.ini"))
        let imported = root.appendingPathComponent("ImportedGames")
        let library = makeLibrary(imported, sandbox: root)
        let first = try await library.importGame(from: source)
        let played = Date(timeIntervalSince1970: 1_820_000_000)
        await library.recordSuccessfulLaunch(gameID: first.id, at: played)
        let priorGame = try XCTUnwrap(library.games.first)
        let manifestURL = imported.appendingPathComponent(".rpgmr-library.json")
        let manifestBytes = try Data(contentsOf: manifestURL)
        let scriptURL = first.gameDirectoryURL.appendingPathComponent("Data/Scripts.rxdata")
        let scriptBytes = try Data(contentsOf: scriptURL)
        let beforeEntries = try FileManager.default.contentsOfDirectory(at: imported, includingPropertiesForKeys: nil, options: []).map(\.lastPathComponent).sorted()
        let roots = try IOSGameStorageCoordinator.prepare(gameID: first.id, profile: first.profile,
            documentsURL: root.appendingPathComponent("Documents"), applicationSupportURL: root.appendingPathComponent("Support"))
        try FileManager.default.createDirectory(at: roots.userDataURL, withIntermediateDirectories: true)
        let save = roots.userDataURL.appendingPathComponent("Game.rxdata")
        let saveBytes = Data("canonical-save-v1".utf8)
        try saveBytes.write(to: save)
        do {
            _ = try await library.importGame(from: update, preferredUpdateGameID: first.id)
            XCTFail("Unsafe update must reject before replacing the published folder")
        } catch {}
        XCTAssertEqual(library.games, [priorGame])
        XCTAssertEqual(try Data(contentsOf: manifestURL), manifestBytes)
        XCTAssertEqual(try Data(contentsOf: scriptURL), scriptBytes)
        XCTAssertEqual(try Data(contentsOf: save), saveBytes)
        XCTAssertEqual(try Data(contentsOf: invalidInner.appendingPathComponent("Game.ini")), originalUpdateINI)
        let afterEntries = try FileManager.default.contentsOfDirectory(at: imported, includingPropertiesForKeys: nil, options: []).map(\.lastPathComponent).sorted()
        XCTAssertEqual(afterEntries, beforeEntries, "No orphan or backup folder may be published by rejected update")
        let reloaded = makeLibrary(imported, sandbox: root)
        XCTAssertEqual(reloaded.games.first?.id, first.id)
        XCTAssertEqual(reloaded.games.first?.lastPlayedAt, played)
        XCTAssertEqual(reloaded.games.first?.gameDirectoryURL.path, first.gameDirectoryURL.path)
    }

    func testNamesReadmeMZOnlyTruncationAndInvalidPEOffsetsCannotInventGameMaker() throws {
        let root = sandbox(); defer { try? FileManager.default.removeItem(at: root) }
        let markers = Data("TRunnerForm Game Maker".utf8)
        let valid = makePE(resources: markers)
        var outside = valid
        let section = 0x80 + 24 + 224
        outside.replaceSubrange((section + 20)..<(section + 24), with: [0xff, 0xff, 0xff, 0x7f])
        var huge = valid
        huge.replaceSubrange((section + 16)..<(section + 20), with: [0, 0, 0x40, 0])
        let variants: [(String, Data)] = [
            ("Name-only Pokemon Reloaded GameMaker", Data()),
            ("MZ-only", Data("MZ TRunnerForm Game Maker".utf8)),
            ("Truncated", Data(valid.prefix(0x80 + 24))),
            ("Offset-outside-file", outside),
            ("Resource-exceeds-bound", huge),
            ("Only-one-marker", makePE(resources: Data("Game Maker".utf8)))
        ]
        for (name, bytes) in variants {
            let folder = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try bytes.write(to: folder.appendingPathComponent("Pokemon Reloaded.exe"))
            try markers.write(to: folder.appendingPathComponent("README.txt"))
            XCTAssertThrowsError(try EngineDetector.detectGame(at: folder)) { error in
                XCTAssertFalse(error.localizedDescription.contains("usa GameMaker"), name + ": " + error.localizedDescription)
            }
        }
    }

    private func sandbox() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("RPGMR-Nested-\(UUID())", isDirectory: true)
    }
    private func makeLibrary(_ imported: URL, sandbox: URL) -> IOSImportedGameLibrary {
        IOSImportedGameLibrary(importedGamesRootURL: imported, artworkStorageRootURL: sandbox.appendingPathComponent("Artwork"),
            environment: [:], gameStorageDocumentsURL: sandbox.appendingPathComponent("Documents"),
            gameStorageApplicationSupportURL: sandbox.appendingPathComponent("Support"))
    }
    private func makeXP(_ root: URL) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Data"), withIntermediateDirectories: true)
        try Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\nTitle=Synthetic Nested XP\n".utf8).write(to: root.appendingPathComponent("Game.ini"))
        try Data("synthetic script archive sentinel, never evaluated".utf8).write(to: root.appendingPathComponent("Data/Scripts.rxdata"))
        try Data("Ruby ABI name fixture, never loaded".utf8).write(to: root.appendingPathComponent("x64-msvcrt-ruby310.dll"))
    }
    private func makeAnil(_ root: URL, payload: String, version: String) throws {
        try makeXP(root)
        try Data("[Game]\nLibrary=RGSS104E.dll\nScripts=Data/Scripts.rxdata\nTitle=Pokemon Anil\n".utf8).write(to: root.appendingPathComponent("Game.ini"))
        try Data(payload.utf8).write(to: root.appendingPathComponent("Data/Scripts.rxdata"))
        try Data("CURRENT_GAME_VERSION=\(version)\n".utf8).write(to: root.appendingPathComponent("pu_config"))
        for relative in ["Graphics/Titles/title.png", "Graphics/Titles/start.png", "Graphics/Titles/logo1.png"] {
            let file = root.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("synthetic art sentinel, no rendering".utf8).write(to: file)
        }
    }

    private func makePE(resources: Data) -> Data {
        // Structurally bounded synthetic header/resources; no executable code.
        var output = Data(repeating: 0, count: 512 + resources.count)
        func number(_ value: UInt32, at offset: Int, width: Int) {
            for index in 0..<width { output[offset + index] = UInt8(truncatingIfNeeded: value >> (8 * index)) }
        }
        output[0] = 0x4d; output[1] = 0x5a
        number(0x80, at: 60, width: 4)
        output.replaceSubrange(0x80..<(0x80 + 4), with: [0x50, 0x45, 0, 0])
        number(0x14c, at: 0x80 + 4, width: 2)
        number(1, at: 0x80 + 6, width: 2)
        number(224, at: 0x80 + 20, width: 2)
        number(0x10b, at: 0x80 + 24, width: 2)
        let section = 0x80 + 24 + 224
        output.replaceSubrange(section..<(section + 8), with: Array(".rsrc\0\0\0".utf8))
        number(UInt32(resources.count), at: section + 16, width: 4)
        number(512, at: section + 20, width: 4)
        output.replaceSubrange(512..<output.count, with: resources)
        return output
    }
}
