import CoreGraphics
import ImageIO
import PlayerCore
import UniformTypeIdentifiers
import XCTest

/// Covers of games that keep every picture inside one file.
final class GamePackedTitlesTests: XCTestCase {
    private var root: URL!
    private var game: URL { root.appendingPathComponent("Game", isDirectory: true) }
    private var covers: URL { root.appendingPathComponent("Covers", isDirectory: true) }
    private let gameID = UUID()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("packed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        GameExecutableTitle.reader = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func image(_ width: Int, _ height: Int, _ color: CGColor, margin: Int = 0) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color)
        context.fill(CGRect(x: margin, y: margin, width: width - margin * 2, height: height - margin * 2))
        return context.makeImage()!
    }

    private func png(_ image: CGImage) -> [UInt8] {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return Array(data as Data)
    }

    /// The colour in the middle, or at a tenth from the corner.
    private func color(of url: URL, atCorner: Bool) throws -> [UInt8] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let spot = atCorner ? CGPoint(x: image.width / 10, y: image.height / 10) : CGPoint(x: image.width / 2, y: image.height / 2)
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(origin: spot, size: CGSize(width: 1, height: 1))))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return bytes
    }

    private let blue = CGColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1), red = CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)

    func testTheCoverComesOutOfTheEncryptedArchive() async throws {
        let noise = image(640, 480, red)
        try RGSSFixtureBuilder.archiveVersion1([
            ("Data\\Scripts.rxdata", [1, 2, 3]), ("Graphics\\Characters\\hero.png", png(noise)),
            ("Graphics\\Titles\\titulo.png", png(image(640, 480, blue))),
        ]).write(to: game.appendingPathComponent("Game.rgssad"))
        let store = GameArtworkStore(storageRootURL: covers)
        let made = try await store.ensureAutomaticArtwork(gameID: gameID, engine: .rgssXP, gameRootURL: game)
        let first = try XCTUnwrap(made)
        XCTAssertEqual(first.record.sourceRelativePaths, ["Game.rgssad"])
        let middle = try color(of: first.coverURL, atCorner: false)
        XCTAssertGreaterThan(middle[2], 200)
        XCTAssertLessThan(middle[0], 60)
        // Nothing of what was taken out stays.
        let left = try FileManager.default.subpathsOfDirectory(atPath: covers.path)
        XCTAssertFalse(left.contains { $0.contains("titles-") }, "\(left)")

        let again = try await store.ensureAutomaticArtwork(gameID: gameID, engine: .rgssXP, gameRootURL: game)
        XCTAssertEqual(again?.didRegenerate, false)
        XCTAssertEqual(again?.record.sourceFingerprint, first.record.sourceFingerprint)

        // A new version of the game.
        try RGSSFixtureBuilder.archiveVersion1([("Graphics/Titles/titulo.png", png(noise))]).write(to: game.appendingPathComponent("Game.rgssad"))
        let updated = try await store.ensureAutomaticArtwork(gameID: gameID, engine: .rgssXP, gameRootURL: game)
        XCTAssertEqual(updated?.didRegenerate, true)
        XCTAssertGreaterThan(try color(of: XCTUnwrap(updated).coverURL, atCorner: false)[0], 200)
    }

    func testAnArchiveWithoutTitlesGivesNoCover() async throws {
        try RGSSFixtureBuilder.archiveVersion1([
            ("Graphics/Characters/title.png", png(image(640, 480, red))), ("../Graphics/Titles/out.png", png(image(640, 480, red))),
        ]).write(to: game.appendingPathComponent("Game.rgssad"))
        let made = try await GameArtworkStore(storageRootURL: covers).ensureAutomaticArtwork(gameID: gameID, engine: .rgssXP, gameRootURL: game)
        XCTAssertNil(made)
        XCTAssertFalse(FileManager.default.fileExists(atPath: covers.appendingPathComponent("Graphics").path))
    }

    private func write(_ image: CGImage, to path: String) throws {
        let url = game.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(png(image)).write(to: url)
    }

    /// The game looks in its archive before its folder.
    func testThePicturesOfTheArchiveGoFirst() async throws {
        try write(image(640, 480, red), to: "Graphics/System/Title.png")
        try RGSSFixtureBuilder.archiveVersion1([("Graphics\\System\\title.png", png(image(640, 480, blue)))]).write(to: game.appendingPathComponent("Game.rgss2a"))
        let store = GameArtworkStore(storageRootURL: covers)
        let made = try await store.ensureAutomaticArtwork(gameID: gameID, engine: .rgssVX, gameRootURL: game)
        XCTAssertEqual(made?.record.sourceRelativePaths, ["Game.rgss2a"])
        XCTAssertGreaterThan(try color(of: XCTUnwrap(made).coverURL, atCorner: false)[2], 200)
        let again = try await store.ensureAutomaticArtwork(gameID: gameID, engine: .rgssVX, gameRootURL: game)
        XCTAssertEqual(again?.didRegenerate, false)
    }

    /// What the folder has left may be a pattern of its menus.
    func testALoosePatternDoesNotHideTheTitleOfTheArchive() async throws {
        try write(image(768, 768, red), to: "Graphics/System/Save_Background.png")
        try RGSSFixtureBuilder.archiveVersion1([("Graphics/Titles1/Title0.png", png(image(640, 480, blue)))]).write(to: game.appendingPathComponent("Game.rgss2a"))
        let made = try await GameArtworkStore(storageRootURL: covers).ensureAutomaticArtwork(gameID: gameID, engine: .rgssVX, gameRootURL: game)
        XCTAssertGreaterThan(try color(of: XCTUnwrap(made).coverURL, atCorner: false)[2], 200)
    }

    func testTheFolderGivesTheTitleTheArchiveDoesNotHave() async throws {
        try write(image(640, 480, blue), to: "Graphics/Titles/title.png")
        let archive = game.appendingPathComponent("Game.rgssad")
        try RGSSFixtureBuilder.archiveVersion1([("Graphics/Pictures/background.png", png(image(200, 150, red)))]).write(to: archive)
        let store = GameArtworkStore(storageRootURL: covers)
        let made = try await store.ensureAutomaticArtwork(gameID: gameID, engine: .rgssXP, gameRootURL: game)
        let first = try XCTUnwrap(made)
        XCTAssertEqual(first.record.sourceRelativePaths, ["Graphics/Titles/title.png"])
        XCTAssertGreaterThan(try color(of: first.coverURL, atCorner: false)[2], 200)
        let again = try await store.ensureAutomaticArtwork(gameID: gameID, engine: .rgssXP, gameRootURL: game)
        XCTAssertEqual(again?.didRegenerate, false)

        // An update that puts the title in the archive.
        try RGSSFixtureBuilder.archiveVersion1([("Graphics/Titles/title.png", png(image(640, 480, red)))]).write(to: archive)
        let updated = try await store.ensureAutomaticArtwork(gameID: gameID, engine: .rgssXP, gameRootURL: game)
        XCTAssertGreaterThan(try color(of: XCTUnwrap(updated).coverURL, atCorner: false)[0], 200)
    }

    func testAGameMakerGameShowsItsTitleScreenWithTheLogoInTheMiddle() async throws {
        // What tells its executable from any other.
        var executable = Data(count: 2_000_016)
        executable.replaceSubrange(0..<2, with: [0x4d, 0x5a])
        executable.replaceSubrange(2_000_000..<2_000_008, with: [0x91, 0xd5, 0x12, 0x00, 0x20, 0x03, 0x00, 0x00])
        try executable.write(to: game.appendingPathComponent("Aventura.exe"))
        try Data("MZ".utf8).write(to: game.appendingPathComponent("Config.exe"))
        let picture = image(320, 240, blue), logo = image(200, 80, red)
        GameExecutableTitle.reader = { url in
            url.lastPathComponent == "Aventura.exe" ? .init(picture: picture, logo: logo) : nil
        }
        let store = GameArtworkStore(storageRootURL: covers)
        let made = try await store.ensureAutomaticArtwork(gameID: gameID, engine: .gameMaker8, gameRootURL: game)
        let cover = try XCTUnwrap(made)
        XCTAssertEqual(cover.record.sourceRelativePaths, ["Aventura.exe"])
        XCTAssertGreaterThan(try color(of: cover.coverURL, atCorner: false)[0], 200)
        XCTAssertGreaterThan(try color(of: cover.coverURL, atCorner: true)[2], 180)
        let again = try await store.ensureAutomaticArtwork(gameID: gameID, engine: .gameMaker8, gameRootURL: game)
        XCTAssertEqual(again?.didRegenerate, false)
    }
}
