import AppKit
@testable import CompatibilityKit
import CoreGraphics
@testable import FGplay
import Foundation
import ImageIO
import PlayerCore
import UniformTypeIdentifiers
import XCTest

/// The Mac library as on iPhone and iPad: games inside a wrapper folder,
/// titles from Game.ini, deleting saves, the RTP folder and the player's photos.
final class MacLibraryImportAndLookTests: XCTestCase {
    @MainActor
    func testEveryLogoHasItsMarkAndItsDockIcon() {
        for logo in AppLogo.allCases {
            XCTAssertNotNil(NSImage(named: logo.markImageName), logo.rawValue)
            guard let dockIcon = logo.dockIconName else {
                XCTAssertEqual(logo, .hero)
                continue
            }
            XCTAssertNotNil(NSImage(named: dockIcon), logo.rawValue)
        }
    }

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacLibraryImportAndLookTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testFolderImportFindsTheGameInsideAWrapperAndTakesItsGameINITitle() async throws {
        let wrapper = root.appendingPathComponent("Sources/Aventura v2.18", isDirectory: true)
        try writeXPGame(at: wrapper.appendingPathComponent("JUEGO", isDirectory: true), title: "Aventura Pixel")
        try Data("léeme".utf8).write(to: wrapper.appendingPathComponent("Leeme.txt"))
        let coordinator = try makeCoordinator()

        let copy = try await coordinator.addGame(from: wrapper, mode: .imported)
        XCTAssertEqual(copy.title, "Aventura Pixel")
        let importedURL = try XCTUnwrap(copy.importedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.appendingPathComponent("Game.ini").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: importedURL.appendingPathComponent("Leeme.txt").path),
                       "Only the game's own folder is copied")

        let linked = try await coordinator.addGame(from: wrapper, mode: .external)
        XCTAssertEqual(linked.title, "Aventura Pixel")
        XCTAssertEqual(linked.sourceURL?.lastPathComponent, "JUEGO")
    }

    func testGameWithoutTitleKeepsItsWholeFolderName() async throws {
        let source = root.appendingPathComponent("Sources/Aventura V2.18", isDirectory: true)
        try writeXPGame(at: source, title: nil)
        let coordinator = try makeCoordinator()

        let copy = try await coordinator.addGame(from: source, mode: .imported)
        XCTAssertEqual(copy.title, "Aventura V2.18")
        let linked = try await coordinator.addGame(from: source, mode: .external)
        XCTAssertEqual(linked.title, "Aventura V2.18")
    }

    func testRemovingSavesDeletesOnlyThatGamesFolders() async throws {
        let source = root.appendingPathComponent("Sources/Aventura", isDirectory: true)
        try writeXPGame(at: source, title: "Aventura")
        let paths = try AppPaths(applicationSupportRoot: root.appendingPathComponent("App", isDirectory: true))
        let coordinator = try GameLibraryCoordinator(appPaths: paths)
        let game = try await coordinator.addGame(from: source, mode: .imported)
        let otherID = UUID()
        let gameSaves = try paths.savesDirectoryURL.appendingPathComponent(game.id.uuidString, isDirectory: true)
        let gameBackups = try paths.saveBackupsDirectoryURL.appendingPathComponent(game.id.uuidString, isDirectory: true)
        let otherSaves = try paths.savesDirectoryURL.appendingPathComponent(otherID.uuidString, isDirectory: true)
        for folder in [gameSaves, gameBackups, otherSaves] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("partida".utf8).write(to: folder.appendingPathComponent("Save1.rxdata"))
        }

        do {
            try await coordinator.removeSaveData(gameID: game.id)
            XCTFail("Saves of a game still in the library must not be deleted")
        } catch {}
        XCTAssertTrue(FileManager.default.fileExists(atPath: gameSaves.path))

        try await coordinator.remove(gameID: game.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: gameSaves.path), "Removing a game keeps its saves")
        try await coordinator.removeSaveData(gameID: game.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: gameSaves.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: gameBackups.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: otherSaves.path))
    }

    func testRTPsMoveIntoTheAppFolderWithoutOverwritingAnything() throws {
        let paths = try AppPaths(applicationSupportRoot: root.appendingPathComponent("FGplay2", isDirectory: true))
        XCTAssertNil(paths.legacyRTPRootURL, "Only the real data folder looks for the old RTP folder")
        XCTAssertEqual(paths.rtpLibrary.rootURL, paths.rootURL.appendingPathComponent("RTP", isDirectory: true))

        let legacy = root.appendingPathComponent("FGplay/RTP", isDirectory: true)
        let legacyStandard = try writeRTP(.xpStandard, in: legacy, marker: "antiguo")
        let legacyAce = try writeRTP(.vxAce, in: legacy, marker: "antiguo")
        let currentAce = try writeRTP(.vxAce, in: paths.rtpLibrary.rootURL, marker: "actual")

        let moved = try paths.migrateRTPs(from: legacy)

        XCTAssertEqual(moved, [.xpStandard])
        XCTAssertTrue(paths.rtpLibrary.isInstalled(.xpStandard))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyStandard.path))
        XCTAssertEqual(try String(contentsOf: currentAce.appendingPathComponent("marker.txt"), encoding: .utf8), "actual")
        XCTAssertEqual(try String(contentsOf: legacyAce.appendingPathComponent("marker.txt"), encoding: .utf8), "antiguo",
                       "An RTP the app already has stays where it was")
        XCTAssertEqual(try paths.migrateRTPs(from: legacy), [])
    }

    @MainActor
    func testAppearancePhotosAreStoredDownscaledAndCanBeRemoved() throws {
        let folder = root.appendingPathComponent("Appearance", isDirectory: true)
        let images = MacAppearanceImages(folderURL: folder)
        let photo = root.appendingPathComponent("foto.png")
        try writePNG(width: 2_000, height: 1_000, to: photo)

        let name = try images.store(contentsOf: photo, kind: .cartridge, replacing: nil)
        let stored = try XCTUnwrap(images.image(name))
        XCTAssertEqual(max(stored.width, stored.height), 1_024)
        XCTAssertTrue(name.hasSuffix(".jpg"))

        let replacement = try images.store(contentsOf: photo, kind: .cartridge, replacing: name)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
        images.remove(replacement)
        XCTAssertNil(images.image(replacement))
    }

    // MARK: - Fixtures

    private func makeCoordinator() throws -> GameLibraryCoordinator {
        try GameLibraryCoordinator(
            appPaths: try AppPaths(applicationSupportRoot: root.appendingPathComponent("App", isDirectory: true))
        )
    }

    private func writeXPGame(at folder: URL, title: String?) throws {
        let ini = "[Game]\nLibrary=RGSS104E.dll\nScripts=Data\\Scripts.rxdata\n" + (title.map { "Title=\($0)\n" } ?? "")
        let files = ["Game.ini": Data(ini.utf8), "Data/Scripts.rxdata": Data()]
        for (path, bytes) in files {
            let target = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: target)
        }
    }

    private func writeRTP(_ kind: RTPKind, in rtpRoot: URL, marker: String) throws -> URL {
        let folder = RTPLibrary(rootURL: rtpRoot).url(for: kind)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(marker.utf8).write(to: folder.appendingPathComponent("marker.txt"))
        return folder
    }

    private func writePNG(width: Int, height: Int, to url: URL) throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
