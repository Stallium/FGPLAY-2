import PlayerCore
import SwiftUI
import XCTest

/// The hero, the critter, the television and the cartridge going in.
final class ValleyActorsTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    func testEveryMomentEndsWithEverybodyInPlace() {
        for moment in FGMoment.allCases {
            let stills = moment.stills
            XCTAssertEqual(stills.last?.0, FGStill(), "\(moment)")
            for (still, seconds) in stills {
                // Fast enough to live, slow enough to cost nothing.
                XCTAssertGreaterThanOrEqual(seconds, 0.08, "\(moment)")
                XCTAssertLessThan(seconds, 2, "\(moment)")
                XCTAssertEqual(still.hero.posture.place, CGSize(width: 32, height: 38), "\(moment)")
                XCTAssertEqual(still.critter.posture.place, CGSize(width: 24, height: 26), "\(moment)")
            }
            XCTAssertLessThan(stills.reduce(0) { $0 + $1.1 }, 7, "\(moment)")
        }
    }

    func testMomentsDoNotRepeatAndAllComeUp() {
        for isNight in [false, true] {
            var dice = Dice(state: 7), last: FGMoment?, seen = Set<FGMoment>()
            for _ in 0..<2_000 {
                let next = FGMoment.next(after: last, isNight: isNight, using: &dice)
                XCTAssertNotEqual(next, last)
                seen.insert(next)
                last = next
            }
            // Nobody falls asleep in the middle of the day, and the aerial
            // has a time of its own.
            XCTAssertEqual(seen, Set(FGMoment.allCases).subtracting(isNight ? [] : [.doze]).subtracting([.interference, .flicker]))
        }
    }

    /// What tells the television from a window: it loses the picture often,
    /// but not all the time, and comes back to it.
    func testTheTelevisionLosesThePictureEveryFewSeconds() throws {
        for hasPicture in [true, false] {
            var dice = Dice(state: 3), programme = FGProgramme(isNight: false, hasPicture: hasPicture)
            var time = 0.0, failures: [Double] = [], snowing = 0.0
            while time < 600 {
                let moment = programme.next(at: time, using: &dice)
                if moment == .interference || moment == .flicker { failures.append(time) }
                for (still, seconds) in moment.stills {
                    if case .snow = still.signal { snowing += seconds }
                    time += seconds
                }
            }
            guard hasPicture else {
                XCTAssertEqual(failures, [])
                continue
            }
            XCTAssertLessThan(try XCTUnwrap(failures.first), 12)
            for (last, next) in zip(failures, failures.dropFirst()) {
                XCTAssertGreaterThan(next - last, 8)
                XCTAssertLessThan(next - last, 20)
            }
            XCTAssertGreaterThan(snowing / time, 0.04)
            XCTAssertLessThan(snowing / time, 0.2)
        }
    }

    @MainActor
    func testReducedMotionLeavesThemStill() async {
        let stage = FGStage()
        await stage.perform(isStill: true, isNight: false, hasPicture: true)
        XCTAssertEqual(stage.still, FGStill())
        await stage.perform(isStill: true, isNight: false, hasPicture: false)
        XCTAssertEqual(stage.still.signal, .snow(0))
    }

    @MainActor
    func testTouchingTheCritterCutsIn() async throws {
        let stage = FGStage()
        let show = Task { await stage.perform(isStill: false, isNight: false, hasPicture: true) }
        defer { show.cancel() }
        try await Task.sleep(nanoseconds: 100_000_000)
        stage.ask(for: .chat)
        for _ in 0..<60 where stage.still.hero.posture != .heroTurn { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(stage.still.hero.posture, .heroTurn)
    }

    func testTheCartridgeGoesDownIntoTheConsole() {
        XCTAssertNotNil(FGLaunchStill.at(0).cartridge)
        var last = -CGFloat.infinity, isInHand = false
        for step in 0..<Int(FGLaunchStill.click / 0.01) {
            let still = FGLaunchStill.at(Double(step) * 0.01)
            guard let cartridge = still.cartridge else { return XCTFail("The cartridge vanished at \(step)") }
            guard still.hero.posture != .heroHold else { continue }
            isInHand = true
            if cartridge.x == 0 {
                XCTAssertGreaterThanOrEqual(cartridge.y, last)
                last = cartridge.y
            }
        }
        XCTAssertTrue(isInHand)
        let click = FGLaunchStill.at(FGLaunchStill.click)
        XCTAssertNil(click.cartridge)
        XCTAssertEqual(click.deck, .deckPress)
    }

    func testTheTelevisionSnowsAndThenFindsThePicture() {
        XCTAssertNil(FGLaunchStill.at(FGLaunchStill.click).signal)
        guard case .snow = FGLaunchStill.at(FGLaunchStill.snow).signal else { return XCTFail("No snow") }
        guard case .tear = FGLaunchStill.at(FGLaunchStill.picture).signal else { return XCTFail("No torn rows") }
        XCTAssertEqual(FGLaunchStill.at(FGLaunchStill.end).signal, .clear)
        XCTAssertEqual(FGLaunchStill.at(60).signal, .clear)
    }

    /// The app may be busy from the click on: everything after it is painted.
    func testWhatFollowsTheClickIsPaintedBeforehand() throws {
        FGPixelCache.bundle = Bundle(for: Self.self)
        for hasPicture in [true, false] {
            let cast = FGLaunchShow.cast(hasPicture: hasPicture, in: .outfitClassic), signal = FGLaunchShow.signal(hasPicture: hasPicture)
            let opening = FGLaunchStill.end - FGLaunchStill.click
            for book in [cast, signal] {
                XCTAssertEqual(book.opening.reduce(0) { $0 + $1.seconds }, opening, accuracy: 0.04)
                XCTAssertGreaterThan(book.loop.reduce(0) { $0 + $1.seconds }, 1)
                XCTAssertGreaterThan(book.loop.count, 8)
            }
            XCTAssertTrue((cast.opening + cast.loop).allSatisfy { $0.image?.width == Int(FGLaunchShow.castSize.width) })
            // The dark screen, the snow and then the picture, if there is one.
            XCTAssertEqual(signal.opening.first?.image?.width, 1)
            XCTAssertEqual(signal.opening.last?.image == nil, hasPicture)
            XCTAssertEqual(signal.loop.contains { $0.image == nil }, hasPicture)
            let animation = try XCTUnwrap(FGFlipbookLayer.animation(signal.loop))
            XCTAssertEqual(animation.keyTimes?.count, signal.loop.count + 1)
            XCTAssertEqual(animation.values?.count, signal.loop.count)
        }
    }

    func testAGameWithoutACoverHasItsNameOnTheLabel() throws {
        let plain = try XCTUnwrap(FGArtworkPlaceholder.label("", width: 100, height: 75))
        let named = try XCTUnwrap(FGArtworkPlaceholder.label("Pokemon Tectonic", width: 100, height: 75))
        XCTAssertEqual(named.width, 100)
        XCTAssertEqual(named.height, 75)
        XCTAssertEqual(plain.height, 75)
        for name in ["¡!", "日本語", "a", String(repeating: "largo ", count: 60)] {
            XCTAssertNotNil(FGArtworkPlaceholder.label(name, width: 46, height: 34), name)
        }
        XCTAssertNil(FGArtworkPlaceholder.label("x", width: 0, height: 40))
    }

    func testTheScreenOfTheTelevisionFillsAnyWindow() {
        typealias Place = FGCartridgeLaunch<Color>.Place
        for size in [CGSize(width: 393, height: 852), CGSize(width: 852, height: 393), CGSize(width: 375, height: 667), CGSize(width: 667, height: 375),
                     CGSize(width: 834, height: 1_194), CGSize(width: 1_194, height: 834), CGSize(width: 1_440, height: 900)] {
            let place = Place(size: size, top: 47), unit = fgPixel * place.zoom
            let tv = place.television.sprite.size, screen = place.television.screen
            XCTAssertGreaterThanOrEqual(place.x, 0, "\(size)")
            XCTAssertLessThanOrEqual((place.x + tv.width) * unit, size.width, "\(size)")
            XCTAssertLessThanOrEqual(place.ground * unit, size.height, "\(size)")
            // Where the screen ends up once we are in it.
            let k = unit * place.closeUp
            let left = (place.x + 10) * k + place.entry.width, top = (place.y + 24) * k + place.entry.height
            XCTAssertLessThanOrEqual(left, 0, "\(size)")
            XCTAssertLessThanOrEqual(top, 0, "\(size)")
            XCTAssertGreaterThanOrEqual(left + screen.width * k, size.width, "\(size)")
            XCTAssertGreaterThanOrEqual(top + screen.height * k, size.height, "\(size)")
        }
    }

    /// On its side the words go at the right, wherever the camera is.
    func testTheWordsOfAPhoneOnItsSideCoverNobody() {
        typealias Place = FGCartridgeLaunch<Color>.Place
        for (width, height, leading, trailing) in [(678.0, 466.0, 84.0, 0.0), (678, 466, 0, 84), (667, 375, 0, 0), (852, 393, 59, 59), (956, 440, 62, 62)] {
            let place = Place(size: CGSize(width: width, height: height),
                              insets: EdgeInsets(top: 0, leading: leading, bottom: 21, trailing: trailing))
            let words = width - trailing - Place.wordsMargin - Place.shortWords
            XCTAssertLessThanOrEqual((place.x + Place.crowd) * fgPixel, words, "\(width) \(leading) \(trailing)")
            XCTAssertGreaterThanOrEqual(place.x * fgPixel, leading, "\(width) \(leading) \(trailing)")
        }
    }

    /// The two pages of a phone that opens: whoever is in the scene stays on
    /// the first one, and the words have the other.
    func testNobodyStandsOnTheHinge() throws {
        typealias Place = FGCartridgeLaunch<Color>.Place
        for (size, top) in [(CGSize(width: 669, height: 951), CGFloat(47)), (CGSize(width: 951, height: 669), 24)] {
            let fold = FGFold.middle(of: size, isHalfOpen: true), panes = fold.panes(in: size)
            let place = Place(size: size, top: top, fold: fold), unit = fgPixel * place.zoom, tv = place.television.sprite.size
            // From the television to the note over the critter, and down to
            // the shoes of the hero.
            let scene = CGRect(x: place.x, y: place.y, width: max(tv.width, 134 + FGSprite.balloonNote.size.width),
                               height: place.ground + 4 - place.y)
                .applying(CGAffineTransform(scaleX: unit, y: unit))
            XCTAssertTrue(panes.first.contains(scene), "\(size): \(scene)")
            XCTAssertGreaterThanOrEqual(scene.minY, top, "\(size)")
            XCTAssertEqual(place.wordsSide, panes.second, "\(size)")
            // Folding it further, or opening it flat, moves nothing.
            let flat = Place(size: size, top: top, fold: .middle(of: size, isHalfOpen: false))
            XCTAssertEqual(CGPoint(x: flat.x, y: flat.y), CGPoint(x: place.x, y: place.y), "\(size)")
            XCTAssertEqual(flat.wordsSide, place.wordsSide, "\(size)")
        }
    }
}
