import PlayerCore
import SwiftUI
import XCTest

/// What the hero and the critter wear in each place.
@MainActor
final class OutfitTests: XCTestCase {
    override func setUp() async throws {
        FGPixelCache.bundle = Bundle(for: Self.self)
    }

    override func tearDown() async throws {
        FGPixelCache.bundle = .main
        FGPixelCache.removeAll()
    }

    // MARK: Which one

    func testEveryPlaceHasClothesOfItsOwn() {
        var seen = Set<FGSprite>()
        for scenery in AppScenery.places {
            // The same all day long.
            let outfits = Set(AppLandscape.allCases.map { scenery.look($0).outfit })
            XCTAssertEqual(outfits.count, 1, "\(scenery)")
            XCTAssertTrue(seen.isDisjoint(with: outfits), "\(scenery) wears what another place does")
            XCTAssertEqual(outfits.contains(.outfitClassic), scenery == .valley, "\(scenery)")
            seen.formUnion(outfits)
        }
        // And no outfit is left without a place.
        XCTAssertEqual(seen, Set(FGSprite.allCases.filter { $0.rawValue.contains("Outfit") }))
    }

    func testTheirOwnClothesOverThePlayersBackground() throws {
        let photo = try XCTUnwrap(FGPixelCanvas(width: 2, height: 2).image)
        for scenery in AppScenery.places {
            var values = EnvironmentValues()
            values.fgScenery = scenery
            XCTAssertEqual(values.fgOutfit, scenery.look(values.fgLandscape).outfit, "\(scenery)")
            for backdrop: FGBackdropSource in [.picture(photo), .color(.red), .gradient(.red, .blue), .scene("CrystalGrotto"), .clear] {
                values.fgBackdrop = backdrop
                XCTAssertEqual(values.fgOutfit, .outfitClassic, "\(scenery) \(backdrop)")
            }
        }
        // Where nobody chose a place either.
        XCTAssertEqual(EnvironmentValues().fgOutfit, .outfitClassic)
    }

    func testTheSurpriseWearsWhatThePlaceOfTheDayDoes() {
        for day in 0..<30 {
            let place = AppScenery.surprise.resolved(at: Date(timeIntervalSince1970: 1_790_000_000 + Double(day) * 86_400))
            XCTAssertNotEqual(place, .surprise)
            var values = EnvironmentValues()
            values.fgScenery = place
            XCTAssertEqual(values.fgOutfit, place.look(.day).outfit)
        }
    }

    // MARK: The drawings

    func testEveryPostureIsDrawnInEveryPlace() throws {
        for scenery in AppScenery.places {
            let outfit = scenery.look(.day).outfit
            for posture in FGPosture.allCases {
                let name = "\(scenery) \(posture)", drawing = try pixels(posture, in: outfit)
                XCTAssertEqual(CGSize(width: drawing.width, height: drawing.height), posture.cell.size, name)
                XCTAssertGreaterThan(drawing.solid, 200, "\(name) is empty")
                // They stand on the same line as ever.
                XCTAssertTrue(drawing.rows(from: drawing.height - 1).contains { $0 > 0 }, "\(name) floats")
            }
        }
    }

    func testTheOutfitNeverComesOffWhileTheyMove() throws {
        for scenery in AppScenery.places where scenery != .valley {
            let outfit = scenery.look(.day).outfit
            for posture in FGPosture.allCases {
                let dressed = try pixels(posture, in: outfit), classic = try pixels(posture, in: .outfitClassic)
                let changed = stride(from: 0, to: dressed.bytes.count, by: 4).count { dressed.bytes[$0..<$0 + 4] != classic.bytes[$0..<$0 + 4] }
                XCTAssertGreaterThan(changed, 60, "\(scenery) \(posture) looks as in the valley")
            }
            // It is understood from behind and by its shape, not by a colour.
            for posture in [FGPosture.heroSit, .heroStand, .moss] {
                let dressed = try pixels(posture, in: outfit), classic = try pixels(posture, in: .outfitClassic)
                let outline = stride(from: 3, to: dressed.bytes.count, by: 4).count { (dressed.bytes[$0] > 0) != (classic.bytes[$0] > 0) }
                XCTAssertGreaterThan(outline, 24, "\(scenery) \(posture)")
            }
        }
    }

    func testTheClassicOneIsTheHeroOfTheLogo() throws {
        let logo = try pixels(XCTUnwrap(FGSprite.hero.image)), stand = try pixels(.heroStand, in: .outfitClassic)
        XCTAssertEqual(FGPosture.heroStand.place, FGSprite.hero.size)
        let left = (stand.width - logo.width) / 2, top = stand.height - logo.height
        for y in 0..<logo.height {
            let row = (y * logo.width) * 4, same = ((y + top) * stand.width + left) * 4
            XCTAssertEqual(logo.bytes[row..<row + logo.width * 4], stand.bytes[same..<same + logo.width * 4], "row \(y)")
        }
    }

    func testBubblesLeaveRoomForTheHat() throws {
        for scenery in AppScenery.places {
            let outfit = scenery.look(.day).outfit, drawing = try pixels(.heroStand, in: outfit)
            let first = try XCTUnwrap(drawing.rows(from: 0).firstIndex { $0 > 0 })
            let over = CGFloat(drawing.height - first) - FGPosture.heroStand.place.height
            XCTAssertEqual(outfit.headroom, max(0, over), "\(scenery)")
        }
    }

    /// Wings and lanterns too: the words of the cartridge scene begin after them.
    func testNoCostumeReachesTheWordsOfTheCartridgeScene() throws {
        for scenery in AppScenery.places {
            for posture in [FGPosture.moss, .mossUp, .mossGlad, .mossGladUp, .mossWow] {
                let drawing = try pixels(posture, in: scenery.look(.day).outfit)
                let last = try XCTUnwrap((0..<drawing.width).last { x in
                    (0..<drawing.height).contains { drawing.bytes[($0 * drawing.width + x) * 4 + 3] > 0 }
                })
                let right = 118 + (posture.place.width - CGFloat(drawing.width)) / 2 + CGFloat(last + 1)
                XCTAssertLessThanOrEqual(right, FGCartridgeLaunch<Color>.Place.crowd, "\(scenery) \(posture)")
            }
        }
    }

    // MARK: Helpers

    private struct Drawing {
        let width, height: Int
        let bytes: [UInt8]
        var solid: Int { rows(from: 0).reduce(0, +) }

        /// How many pixels of each row are painted.
        func rows(from first: Int) -> [Int] {
            (first..<height).map { y in (0..<width).count { bytes[(y * width + $0) * 4 + 3] > 0 } }
        }
    }

    private func pixels(_ posture: FGPosture, in outfit: FGSprite) throws -> Drawing {
        try pixels(XCTUnwrap(FGWardrobe.image(posture, in: outfit), "\(outfit.rawValue) \(posture)"))
    }

    private func pixels(_ image: CGImage) throws -> Drawing {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return Drawing(width: width, height: height, bytes: bytes)
    }
}
