import Foundation
import PlayerCore
import SwiftUI
import XCTest
#if os(macOS)
@testable import FGplay
#endif

/// Whoever keeps a background of their own hears about the places once, and
/// nobody else does.
@MainActor
final class NewPlacesTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suiteName = "NewPlacesTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
#if os(iOS)
        // Without the app around, its drawings are in this bundle.
        FGPixelCache.bundle = Bundle(for: Self.self)
#endif
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
#if os(iOS)
        FGPixelCache.bundle = .main
#endif
        FGPixelCache.removeAll()
    }

    private func look(_ background: AppBackgroundStyle, scene: String = AppAppearancePreferences.pixelWorldSceneID) -> AppAppearancePreferences {
        var look = AppAppearancePreferences.default
        look.background = background
        look.sceneID = scene
        return look
    }

    private func isDue(_ look: AppAppearancePreferences, hasSeenWelcome: Bool = true) -> Bool {
        FGNewPlaces.isDue(for: look, hasSeenWelcome: hasSeenWelcome, in: defaults)
    }

    func testABackgroundOfTheirOwnIsToldAboutThePlacesUntilTheyAnswer() {
        let kept = [look(.scene, scene: "CrystalGrotto"), look(.custom), look(.solid), look(.softGradient), look(.system)]
        for look in kept {
            XCTAssertTrue(isDue(look), "\(look.background)")
            // Closing the app without an answer is not one.
            XCTAssertTrue(isDue(look), "\(look.background)")
        }
        FGNewPlaces.markAsTold(in: defaults)
        for look in kept { XCTAssertFalse(isDue(look), "\(look.background)") }
    }

    func testItIsNoNewsForWhoeverIsAlreadyInAPlace() {
        XCTAssertFalse(isDue(.default))
        // They know the places: a photo chosen later is not a reason to tell.
        XCTAssertFalse(isDue(look(.custom)))
    }

    func testWhoeverJustArrivedOnlySeesTheWelcome() {
        XCTAssertFalse(isDue(look(.custom), hasSeenWelcome: false))
        XCTAssertFalse(isDue(look(.custom)))
    }

    func testTheSamplesArePlacesOfAnyDayWithTheirOwnClothes() {
        let samples = FGNewPlaces.samples
        XCTAssertTrue(samples.allSatisfy(AppScenery.everyday.contains))
        XCTAssertFalse(samples.contains(.valley))
        XCTAssertEqual(Set(samples.map { $0.look(.day).outfit }).count, samples.count)
        XCTAssertTrue(FGNewPlacesBox.message.contains("\(AppScenery.places.count) sitios"))
    }

    func testItFitsWithoutScrollingOnTheSmallestScreens() throws {
#if os(macOS)
        // The smallest window.
        let sizes = [CGSize(width: 960, height: 600)]
#else
        // What the bars leave of an iPhone SE, upright and on its side, of an
        // iPhone 13 mini on its side and of a half of a foldable phone.
        let sizes = [CGSize(width: 375, height: 647), CGSize(width: 667, height: 375),
                     CGSize(width: 712, height: 354), CGSize(width: 616, height: 420)]
#endif
        for size in sizes {
            let isWide = FGNewPlacesBox.isWide(size)
            XCTAssertEqual(isWide, size.width > size.height, "\(size)")
            let width = min(size.width - 40, isWide ? 680 : 440)
            let renderer = ImageRenderer(content: FGNewPlacesBox(onSee: {}, onKeep: {}).content(isWide: isWide))
            renderer.proposedSize = ProposedViewSize(width: width, height: nil)
            let image = try XCTUnwrap(renderer.cgImage)
            XCTAssertLessThanOrEqual(CGFloat(image.width) / renderer.scale, width + 1, "\(size)")
            XCTAssertLessThanOrEqual(CGFloat(image.height) / renderer.scale, size.height - 24, "\(size)")
        }
    }
}
