import Foundation
import IOSRuntimeKit
import PlayerCore
import SwiftUI
import XCTest

/// A phone that opens: closed, opened flat and half open, upright and
/// sideways. The sizes are the ones iOS reports, in points.
@MainActor
final class IOSFoldTests: XCTestCase {
    private static let upright = CGSize(width: 669, height: 951)
    private static let sideways = CGSize(width: 951, height: 669)

    private static func shape(_ size: CGSize, isHalfOpen: Bool) -> FGScreenShape {
        let hinge = size.width > size.height
            ? CGRect(x: 455.5, y: 0, width: 40, height: 669) : CGRect(x: 0, y: 455.5, width: 669, height: 40)
        return FGScreenShape(size: size, fold: FGFold(frame: hinge, isHalfOpen: isHalfOpen))
    }

    private static let closedUpright = FGScreenShape(
        size: CGSize(width: 466, height: 678), occlusions: [CGRect(x: 382, y: 0, width: 84, height: 174)])
    private static func closedSideways(cameraAtBottom: Bool) -> FGScreenShape {
        FGScreenShape(size: CGSize(width: 678, height: 466), occlusions: [
            cameraAtBottom ? CGRect(x: 594, y: 384, width: 84, height: 82) : CGRect(x: 0, y: 0, width: 84, height: 82)
        ])
    }

    private func context(_ size: CGSize, isHalfOpen: Bool, game: CGSize, keepsGameClear: Bool = true) -> IOSControlArrangementContext {
        IOSControlArrangementContext(
            container: size, safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
            gameSize: game, keepsGameClear: keepsGameClear, isPad: false, framesGame: true, hasMagnifierButton: true,
            shape: Self.shape(size, isHalfOpen: isHalfOpen))
    }

    /// The buttons of a game, with a few or many keys.
    private func elements(extras: Int, variant: IOSControlLayoutVariant) -> [IOSControlElement] {
        var layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: variant, includeHostTurbo: true)
        layout.elements.removeAll { $0.slot == .extra }
        layout.elements += (0..<extras).map {
            var element = IOSControlElement(kind: .button, label: "\($0)", key: .a, center: .init(x: 0.5, y: 0.5), size: 44)
            element.slot = .extra
            return element
        }
        return layout.visibleElements
    }

    private func frames(_ arrangement: IOSControlArrangement) -> [CGRect] {
        var frames = arrangement.placements.values.map { placement in
            CGRect(x: placement.center.x - (placement.width ?? placement.size) / 2, y: placement.center.y - placement.size / 2,
                   width: placement.width ?? placement.size, height: placement.size)
        }
        for button in [arrangement.pause, arrangement.magnifier] {
            frames.append(CGRect(x: button.center.x - button.size / 2, y: button.center.y - button.size / 2, width: button.size, height: button.size))
        }
        return frames
    }

    // MARK: Postures

    func testEachWayOfHoldingThePhoneHasItsOwnButtons() {
        XCTAssertEqual(IOSControlLayoutVariant.current(size: Self.upright, shape: Self.shape(Self.upright, isHalfOpen: false)), .openPortrait)
        XCTAssertEqual(IOSControlLayoutVariant.current(size: Self.upright, shape: Self.shape(Self.upright, isHalfOpen: true)), .tabletop)
        XCTAssertEqual(IOSControlLayoutVariant.current(size: Self.sideways, shape: Self.shape(Self.sideways, isHalfOpen: false)), .openLandscape)
        XCTAssertEqual(IOSControlLayoutVariant.current(size: Self.sideways, shape: Self.shape(Self.sideways, isHalfOpen: true)), .book)
        // Closed, it is the phone it always was.
        XCTAssertEqual(IOSControlLayoutVariant.current(size: Self.closedUpright.size, shape: Self.closedUpright), .current(isLandscape: false))
        XCTAssertEqual(IOSControlLayoutVariant.current(size: CGSize(width: 678, height: 466), shape: Self.closedSideways(cameraAtBottom: true)),
                       .current(isLandscape: true))
        XCTAssertEqual(Set(IOSControlLayoutVariant.allCases.map(\.rawValue)).count, IOSControlLayoutVariant.allCases.count)
    }

    func testMeasuresOfThePreviousScreenAreIgnoredWhileThePhoneTurnsOrOpens() {
        let shape = Self.shape(Self.upright, isHalfOpen: true)
        XCTAssertNotNil(shape.matching(Self.upright).fold)
        XCTAssertNil(shape.matching(Self.sideways).fold)
        XCTAssertNil(shape.matching(Self.closedUpright.size).fold)
        // The new size with the hinge of the old one.
        var turning = shape
        turning.size = Self.sideways
        XCTAssertNil(turning.matching(Self.sideways).fold)
        XCTAssertTrue(Self.closedUpright.matching(CGSize(width: 678, height: 466)).occlusions.isEmpty)
    }

    func testWithNoWordFromIOSTheHingeItselfTellsHowThePhoneIsHeld() throws {
        // The strip iOS gives for each way of holding the inner screen.
        for (size, frame) in [(CGSize(width: 669, height: 951), CGRect(x: 0, y: 455.5, width: 669, height: 40)),
                              (CGSize(width: 951, height: 669), CGRect(x: 455.5, y: 0, width: 40, height: 669))] {
            let silent = FGScreenShape(size: size)
            XCTAssertEqual(silent.completed(by: .halfOpen).fold, FGFold(frame: frame, isHalfOpen: true))
            XCTAssertEqual(silent.completed(by: .flat).pose, .flat)
            XCTAssertEqual(silent.completed(by: nil), silent, "a device without a hinge")
            // What iOS says wins.
            let told = FGScreenShape(size: size, fold: FGFold(frame: frame, isHalfOpen: false))
            XCTAssertEqual(told.completed(by: .halfOpen), told)
        }
        // The outer screen, also lit while the phone is ajar, and the corner
        // where iOS puts its camera in each direction.
        for (size, safe, camera) in [
            (CGSize(width: 466, height: 678), EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84), CGRect(x: 382, y: 0, width: 84, height: 174)),
            (CGSize(width: 678, height: 466), EdgeInsets(top: 0, leading: 84, bottom: 34, trailing: 0), CGRect(x: 0, y: 0, width: 84, height: 84)),
            (CGSize(width: 678, height: 466), EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84), CGRect(x: 594, y: 382, width: 84, height: 84)),
        ] {
            for hinge in [FGHinge.closed, .halfOpen] {
                let shape = FGScreenShape(size: size).completed(by: hinge, safeArea: safe)
                XCTAssertNil(shape.fold)
                XCTAssertEqual(shape.occlusions, [camera])
            }
            XCTAssertTrue(FGScreenShape(size: size).completed(by: nil, safeArea: safe).occlusions.isEmpty)
        }
    }

    func testOpeningThePhoneIsNoticedEvenInsideASmallWindow() {
        // Opened on its side with a game locked upright, iOS leaves the app in
        // a small window with nothing else to tell it apart.
        let banded = FGScreenShape(size: CGSize(width: 469, height: 669))
        XCTAssertTrue(banded.completed(by: .flat).isUnfolded(hinge: .flat))
        XCTAssertTrue(banded.completed(by: .halfOpen).isUnfolded(hinge: .halfOpen))
        XCTAssertNil(banded.completed(by: .flat).fold)
        // The outer screen, closed and ajar.
        let outer = FGScreenShape(size: CGSize(width: 466, height: 678), occlusions: [CGRect(x: 382, y: 0, width: 84, height: 174)])
        XCTAssertFalse(outer.isUnfolded(hinge: .closed))
        XCTAssertFalse(outer.isUnfolded(hinge: .halfOpen))
        // Devices without a hinge.
        XCTAssertFalse(FGScreenShape(size: CGSize(width: 402, height: 874)).isUnfolded(hinge: nil))
        XCTAssertFalse(FGScreenShape(size: CGSize(width: 834, height: 1210)).isUnfolded(hinge: nil))
    }

    func testThePausedPictureGoesToItsNewPlaceWhole() {
        // Closed, the picture is on top; opened, in the middle of a bigger
        // view.
        let held = IOSHeldPicture(drawn: CGRect(x: 8, y: 2, width: 364, height: 273),
                                  wanted: CGRect(x: 152, y: 96, width: 640, height: 480),
                                  surface: CGSize(width: 382, height: 644))
        let bounds = CGRect(x: 0, y: 0, width: 951, height: 669)
        let affine = CATransform3DGetAffineTransform(held.transform(in: bounds))
        func shown(_ rect: CGRect) -> CGRect {
            rect.offsetBy(dx: -bounds.midX, dy: -bounds.midY).applying(affine).offsetBy(dx: bounds.midX, dy: bounds.midY)
        }
        let placed = shown(held.drawn)
        XCTAssertEqual(placed.midX, held.wanted.midX, accuracy: 0.01)
        XCTAssertEqual(placed.midY, held.wanted.midY, accuracy: 0.01)
        XCTAssertEqual(placed.width, 640, accuracy: 0.01)
        XCTAssertEqual(placed.height, 480, accuracy: 0.01)
        // A place of another shape never cuts nor stretches it.
        let narrow = IOSHeldPicture(drawn: held.drawn, wanted: CGRect(x: 0, y: 0, width: 200, height: 480), surface: held.surface)
        XCTAssertEqual(narrow.scale, 200.0 / 364, accuracy: 0.001)
        XCTAssertTrue(CATransform3DIsIdentity(IOSHeldPicture(drawn: .zero, wanted: held.wanted, surface: held.surface).transform(in: bounds)))
    }

    /// A game stopped by its own message lets its layer take the size of the
    /// new screen, and the frame it shows is stretched with it.
    func testAPictureStretchedWithItsLayerStillGoesToItsPlaceWhole() {
        let held = IOSHeldPicture(drawn: CGRect(x: 44, y: 10, width: 580, height: 435), wanted: CGRect(x: 0, y: 0, width: 378, height: 283.5),
                                  surface: CGSize(width: 669, height: 917))
        let bounds = CGRect(x: 0, y: 0, width: 378, height: 283.5)
        let stretched = held.drawn.applying(CGAffineTransform(scaleX: 378.0 / 669, y: 283.5 / 917))
        for (layer, frame) in [(held.surface, held.drawn), (bounds.size, stretched)] {
            let affine = CATransform3DGetAffineTransform(held.transform(in: bounds, layer: layer))
            let placed = frame.offsetBy(dx: -bounds.midX, dy: -bounds.midY).applying(affine).offsetBy(dx: bounds.midX, dy: bounds.midY)
            XCTAssertEqual(placed.midX, held.wanted.midX, accuracy: 0.01)
            XCTAssertEqual(placed.midY, held.wanted.midY, accuracy: 0.01)
            XCTAssertEqual(placed.width, 378, accuracy: 0.01)
            XCTAssertEqual(placed.height, 283.5, accuracy: 0.01)
        }
    }

    /// Turning the phone while a game starts can ask for the held picture and
    /// take it back within one frame. What stays is the last word.
    func testAPictureHeldForOneFrameIsLetGo() async throws {
        let handle = IOSGameSurfaceHandle()
        let game = TurningGame()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 526, height: 402))
        window.rootViewController = UIHostingController(rootView: TurningPlayer(game: game, handle: handle))
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let surface = try XCTUnwrap(window.firstDescendant(of: IOSGameSurfaceHostView.self))
        for turn in 1...3 {
            game.place = turn
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertGreaterThanOrEqual(game.timesHeld, turn, "The picture was never held: this proves nothing")
            XCTAssertTrue(CATransform3DIsIdentity(surface.layer.sublayerTransform), "Turn \(turn) left the picture stretched")
        }
    }

    func testTheHingeLeavesTwoHalvesWithNothingBetweenThem() throws {
        for size in [Self.upright, Self.sideways] {
            let fold = try XCTUnwrap(Self.shape(size, isHalfOpen: true).fold)
            let panes = fold.panes(in: size)
            XCTAssertFalse(panes.first.intersects(fold.frame))
            XCTAssertFalse(panes.second.intersects(fold.frame))
            XCTAssertEqual(panes.first.width * panes.first.height, panes.second.width * panes.second.height, accuracy: 1)
        }
    }

    // MARK: The console

    func testNoControlIsOnTheHingeNorOutsideNorOverAnotherOne() {
        for size in [Self.upright, Self.sideways] {
            for isHalfOpen in [false, true] {
                for game in [CGSize(width: 512, height: 384), CGSize(width: 480, height: 270), CGSize(width: 640, height: 480)] {
                    for extras in [0, 2, 9, 14] {
                        let context = context(size, isHalfOpen: isHalfOpen, game: game)
                        let variant = IOSControlLayoutVariant.current(size: size, shape: context.shape)
                        let elements = elements(extras: extras, variant: variant)
                        let arrangement = IOSControlArranger.arrange(elements, context: context)
                        let name = "\(variant.rawValue) \(game) \(extras)"
                        XCTAssertEqual(Set(arrangement.placements.keys), Set(elements.map(\.id)), name)
                        let frames = frames(arrangement), screen = CGRect(origin: .zero, size: size)
                        for (index, frame) in frames.enumerated() {
                            XCTAssertTrue(screen.contains(frame), "\(name): \(frame) outside")
                            if isHalfOpen { XCTAssertFalse(frame.intersects(context.fold!.frame), "\(name): \(frame) on the hinge") }
                            for other in frames[(index + 1)...] {
                                XCTAssertFalse(IOSControlPlacementResolver.overlaps(frame, other), "\(name): \(frame) over \(other)")
                            }
                        }
                    }
                }
            }
        }
    }

    func testHalfOpenTheWholeGameIsOnOneSideAndTheControlsLeaveItClear() throws {
        for size in [Self.upright, Self.sideways] {
            for game in [CGSize(width: 512, height: 384), CGSize(width: 480, height: 270)] {
                let context = context(size, isHalfOpen: true, game: game)
                let fold = try XCTUnwrap(context.fold)
                let arrangement = IOSControlArranger.arrange(elements(extras: 9, variant: .tabletop), context: context)
                XCTAssertTrue(fold.panes(in: size).first.contains(arrangement.gameFrame), "\(arrangement.gameFrame)")
                XCTAssertEqual(arrangement.gameFrame.width / arrangement.gameFrame.height, game.width / game.height, accuracy: 0.02)
                for frame in frames(arrangement) { XCTAssertFalse(frame.intersects(arrangement.gameFrame)) }
            }
        }
        // Standing on a table every button is on the lower half.
        let context = context(Self.upright, isHalfOpen: true, game: CGSize(width: 512, height: 384))
        let lower = try XCTUnwrap(context.fold).panes(in: Self.upright).second
        for frame in frames(IOSControlArranger.arrange(elements(extras: 9, variant: .tabletop), context: context)) {
            XCTAssertTrue(lower.contains(frame))
        }
    }

    func testStandingThePhoneOnATableMovesNoButton() {
        let game = CGSize(width: 512, height: 384), elements = elements(extras: 6, variant: .openPortrait)
        let flat = IOSControlArranger.arrange(elements, context: context(Self.upright, isHalfOpen: false, game: game))
        let standing = IOSControlArranger.arrange(elements, context: context(Self.upright, isHalfOpen: true, game: game))
        XCTAssertEqual(flat.placements, standing.placements)
        XCTAssertEqual(flat.pause.center, standing.pause.center)
    }

    /// Where RPG Maker's renderer draws in a surface: it fits the game between
    /// the insets, but sideways it does not look at the top and bottom ones.
    private func drawn(game: CGSize, surface: CGRect, insets: EdgeInsets) -> CGRect {
        let isUpright = surface.width < surface.height
        let area = CGRect(x: surface.minX + insets.leading, y: surface.minY + (isUpright ? insets.top : 0),
                          width: surface.width - insets.leading - insets.trailing,
                          height: surface.height - (isUpright ? insets.top + insets.bottom : 0))
        return IOSControlArranger.fittedGameFrame(gameSize: game, in: area, portrait: isUpright)
    }

    func testTheRendererDrawsExactlyTheImageTheConsoleFrames() {
        for size in [Self.upright, Self.sideways] {
            for isHalfOpen in [false, true] {
                for game in [CGSize(width: 512, height: 384), CGSize(width: 480, height: 270), CGSize(width: 320, height: 240), CGSize(width: 480, height: 320)] {
                    for keepsGameClear in [true, false] {
                        let context = context(size, isHalfOpen: isHalfOpen, game: game, keepsGameClear: keepsGameClear)
                        let arrangement = IOSControlArranger.arrange(elements(extras: 4, variant: .book), context: context)
                        // Sideways the surface bleeds under the home indicator;
                        // upright it stops above it.
                        let bottom = size.width > size.height ? size.height : size.height - context.safeArea.bottom
                        var surface = CGRect(x: 0, y: 0, width: size.width, height: bottom)
                        surface.origin.y = IOSGameSurfacePlacement.verticalShift(picture: arrangement.gameFrame, surface: surface, displayScale: 3)
                        let picture = drawn(game: game, surface: surface, insets: arrangement.reservedInsets)
                        let name = "\(size) \(isHalfOpen) \(game) \(keepsGameClear)"
                        XCTAssertEqual(picture.minX, arrangement.gameFrame.minX, accuracy: 1, name)
                        XCTAssertEqual(picture.maxX, arrangement.gameFrame.maxX, accuracy: 1, name)
                        XCTAssertEqual(picture.minY, arrangement.gameFrame.minY, accuracy: 1, name)
                        XCTAssertEqual(picture.maxY, arrangement.gameFrame.maxY, accuracy: 1, name)
                    }
                }
            }
        }
    }

    func testWhoeverPrefersTheWholeScreenGetsALargerImageInEveryPosture() {
        for size in [Self.upright, Self.sideways] {
            for isHalfOpen in [false, true] {
                let game = CGSize(width: 512, height: 384), elements = elements(extras: 4, variant: .openLandscape)
                let beside = IOSControlArranger.arrange(elements, context: context(size, isHalfOpen: isHalfOpen, game: game))
                let whole = IOSControlArranger.arrange(elements, context: context(size, isHalfOpen: isHalfOpen, game: game, keepsGameClear: false))
                XCTAssertGreaterThan(whole.gameFrame.width, beside.gameFrame.width)
                // Sideways the buttons leave the middle of it free.
                guard size == Self.sideways else { continue }
                let middle = CGRect(x: size.width * 0.3, y: 0, width: size.width * 0.4, height: size.height)
                for frame in frames(whole) { XCTAssertFalse(frame.intersects(middle), "\(frame)") }
            }
        }
    }

    func testTheHingeIsDrawnOnlyHalfOpenAndNeverOverTheImage() throws {
        let fold = try XCTUnwrap(Self.shape(Self.upright, isHalfOpen: true).fold)
        let picture = CGRect(x: 10, y: 10, width: 560, height: 420)
        let console = FGOpenedShell(picture: picture, size: Self.upright, fold: fold)
        let hinge = try XCTUnwrap(console.hinge)
        XCTAssertFalse(hinge.intersects(picture))
        for value in [hinge.minY, hinge.height] {
            XCTAssertEqual(value.truncatingRemainder(dividingBy: fgPixel), 0, "on the drawing grid")
        }
        XCTAssertTrue(console.plastic.allSatisfy { !$0.intersects(hinge.insetBy(dx: 1, dy: 1)) })
        XCTAssertNil(FGOpenedShell(picture: picture, size: Self.upright, fold: FGFold(frame: fold.frame, isHalfOpen: false)).hinge)
        XCTAssertNil(FGOpenedShell(picture: CGRect(x: 0, y: 0, width: 669, height: 502), size: Self.upright, fold: fold).hinge)
    }

    // MARK: Closed

    func testClosedNoControlIsUnderTheCamera() {
        for (shape, safe) in [
            (Self.closedUpright, EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)),
            (Self.closedSideways(cameraAtBottom: true), EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)),
            (Self.closedSideways(cameraAtBottom: false), EdgeInsets(top: 0, leading: 84, bottom: 34, trailing: 0)),
        ] {
            for extras in [0, 4, 9] {
                let context = IOSControlArrangementContext(
                    container: shape.size, safeArea: safe, gameSize: CGSize(width: 512, height: 384), keepsGameClear: true, isPad: false,
                    framesGame: true, hasMagnifierButton: true, shape: shape)
                let variant: IOSControlLayoutVariant = shape.size.width > shape.size.height ? .phoneLandscape : .phonePortrait
                for frame in frames(IOSControlArranger.arrange(elements(extras: extras, variant: variant), context: context)) {
                    XCTAssertFalse(frame.intersects(shape.occlusions[0]), "\(shape.size) \(extras): \(frame)")
                    XCTAssertTrue(CGRect(origin: .zero, size: shape.size).contains(frame), "\(shape.size) \(extras): \(frame)")
                }
            }
        }
    }

    func testClosedAndSidewaysTheButtonsStayBesideTheImage() {
        func arrangement(_ shape: FGScreenShape, _ safe: EdgeInsets, game: CGSize, keepsGameClear: Bool) -> IOSControlArrangement {
            let variant: IOSControlLayoutVariant = shape.size.width > shape.size.height ? .phoneLandscape : .phonePortrait
            return IOSControlArranger.arrange(elements(extras: 2, variant: variant), context: IOSControlArrangementContext(
                container: shape.size, safeArea: safe, gameSize: game, keepsGameClear: keepsGameClear, isPad: false,
                framesGame: true, hasMagnifierButton: true, shape: shape))
        }
        for game in [CGSize(width: 512, height: 384), CGSize(width: 640, height: 480), CGSize(width: 544, height: 416)] {
            let upright = arrangement(Self.closedUpright, EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84), game: game, keepsGameClear: true)
            for cameraAtBottom in [true, false] {
                let safe = EdgeInsets(top: 0, leading: cameraAtBottom ? 0 : 84, bottom: 34, trailing: cameraAtBottom ? 84 : 0)
                let shape = Self.closedSideways(cameraAtBottom: cameraAtBottom)
                let beside = arrangement(shape, safe, game: game, keepsGameClear: true)
                XCTAssertFalse(frames(beside).contains { $0.intersects(beside.gameFrame) }, "\(game) \(cameraAtBottom)")
                XCTAssertGreaterThan(beside.gameFrame.width, upright.gameFrame.width, "turning the phone never makes the game smaller")
                // Who prefers it over the image has the whole height.
                let over = arrangement(shape, safe, game: game, keepsGameClear: false)
                XCTAssertGreaterThan(over.gameFrame.width, beside.gameFrame.width * 1.3)
            }
        }
    }

    // MARK: Each posture remembers its buttons

    func testMovingTheButtonsOnTheOpenPhoneLeavesTheClosedOneAsItWas() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FGplay-Fold-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = GameRuntimeRecipe(genericXP: .ruby18), gameID = UUID()
        func store(_ variant: IOSControlLayoutVariant) -> IOSControlLayoutStore {
            IOSControlLayoutStore(gameID: gameID, profile: profile, variant: variant, rootURL: root)
        }

        // The player's own layout of the closed phone, from before.
        let closed = store(.phoneLandscape)
        var mine = closed.layout
        let moved = try XCTUnwrap(mine.elements.firstIndex { $0.kind == .button })
        mine.elements[moved].center = .init(x: 0.31, y: 0.42)
        mine.elements[moved].label = "Mío"
        mine.elements.append(IOSControlElement(kind: .button, label: "Mapa", key: .m, center: .init(x: 0.5, y: 0.5), size: 50))
        try closed.save(mine)
        let file = root.appendingPathComponent("phoneLandscape.json")
        let bytes = try Data(contentsOf: file)

        // Opened for the first time: the same buttons, placed for this screen,
        // and nothing written until something is moved.
        let open = store(.phoneLandscape)
        for variant in [IOSControlLayoutVariant.openLandscape, .book, .openPortrait, .tabletop] {
            open.switchVariant(to: variant)
            XCTAssertEqual(open.layout.variant, variant)
            let labels = open.layout.elements.map(\.label)
            XCTAssertTrue(labels.contains("Mío") && labels.contains("Mapa"), variant.rawValue)
            // Looking at the settings and leaving them as they were.
            try open.save(open.layout)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("\(variant.rawValue).json").path))
            XCTAssertTrue(open.layout.isPlacedByFGplay)
        }
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("placedByFGplay"), "older files gain nothing")

        // Another way to walk, chosen while standing on the table: FGplay
        // still places the buttons, here and next time.
        var standing = open.layout
        standing.setMovementMode(.both)
        try open.save(standing)
        XCTAssertTrue(open.layout.isPlacedByFGplay)
        XCTAssertTrue(store(.tabletop).layout.isPlacedByFGplay)
        XCTAssertEqual(store(.tabletop).layout.movementMode, .both)

        // Moved: from now on they are where the player left them.
        standing = open.layout
        let index = try XCTUnwrap(standing.elements.firstIndex { $0.label == "Mío" })
        standing.elements[index].center = .init(x: 0.7, y: 0.8)
        try open.save(standing)
        XCTAssertFalse(store(.tabletop).layout.isPlacedByFGplay)
        XCTAssertEqual(try Data(contentsOf: file), bytes, "the closed phone keeps its file to the byte")
        let again = store(.phoneLandscape)
        XCTAssertEqual(again.layout.elements.first { $0.label == "Mío" }?.center, .init(x: 0.31, y: 0.42))
        // Flat it is the same screen, so it starts from there.
        XCTAssertEqual(store(.openPortrait).layout.elements.first { $0.label == "Mío" }?.center, .init(x: 0.7, y: 0.8))
        XCTAssertEqual(store(.tabletop).layout.elements.first { $0.label == "Mío" }?.center, .init(x: 0.7, y: 0.8))
    }

    func testButtonsBorrowedFromTheClosedPhoneStayOffTheHinge() throws {
        let layout = IOSControlLayout.preset(for: .pokemonIberia, variant: .phoneLandscape, includeHostTurbo: true)
        for variant in [IOSControlLayoutVariant.tabletop, .book] {
            let placed = layout.placed(for: variant, preset: .preset(for: .pokemonIberia, variant: variant))
            XCTAssertEqual(placed.elements.map(\.key), layout.elements.map(\.key))
            // Until the player moves one, FGplay places them for the image
            // that is shown.
            XCTAssertTrue(placed.isPlacedByFGplay)
            let whole = self.context(IOSControlArrangementContext.nominal(for: variant).container, isHalfOpen: true,
                                     game: CGSize(width: 640, height: 360), keepsGameClear: false)
            let scene = IOSControlScene.make(layout: placed, context: whole, pauseName: "Pausa", fastForwardName: "x2")
            let arranged = IOSControlArranger.arrange(placed.visibleElements, context: whole).applied(to: placed.visibleElements, in: whole.container)
            XCTAssertEqual(scene.elements, arranged)
            let context = IOSControlArrangementContext.nominal(for: variant)
            let hinge = try XCTUnwrap(context.fold).frame
            for element in placed.visibleElements {
                XCTAssertFalse(IOSControlPlacementResolver.frame(for: element, in: context.container).intersects(hinge), "\(variant) \(element.label)")
            }
        }
    }

    func testAButtonLeftOnTheFoldOfTheFlatPhoneStepsAsideWhenItBends() throws {
        for (flat, bent) in [(IOSControlLayoutVariant.openPortrait, IOSControlLayoutVariant.tabletop), (.openLandscape, .book)] {
            var layout = IOSControlLayout.preset(for: .pokemonIberia, variant: flat)
            let context = IOSControlArrangementContext.nominal(for: bent)
            let hinge = try XCTUnwrap(context.fold).frame, size = context.container
            let index = try XCTUnwrap(layout.elements.firstIndex { $0.kind == .button })
            layout.elements[index].center = .init(x: hinge.midX / size.width, y: hinge.midY / size.height)
            let moved = layout.clearOfHinge(for: bent)
            for (before, after) in zip(layout.elements, moved.elements) {
                let frame = IOSControlPlacementResolver.frame(for: after, in: size)
                XCTAssertFalse(frame.intersects(hinge), "\(bent) \(after.label)")
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(frame), "\(bent) \(after.label)")
                if !IOSControlPlacementResolver.frame(for: before, in: size).intersects(hinge) { XCTAssertEqual(before, after) }
            }
            XCTAssertEqual(layout.clearOfHinge(for: flat), layout, "flat there is nothing to avoid")
        }
    }

    func testArrangingTheButtonsWhileFoldingSavesEachPostureInItsOwnPlace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FGplay-Fold-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = GameRuntimeRecipe(genericXP: .ruby18), gameID = UUID()
        func store(_ variant: IOSControlLayoutVariant) -> IOSControlLayoutStore {
            IOSControlLayoutStore(gameID: gameID, profile: profile, variant: variant, rootURL: root)
        }
        // The editor was opened with the phone open and saved once closed.
        let layouts = store(.openPortrait)
        var open = layouts.layout
        open.arrangement = .custom
        open.elements[0].center = .init(x: 0.6, y: 0.7)
        layouts.switchVariant(to: .phonePortrait)
        var closed = layouts.layout
        closed.arrangement = .custom
        closed.elements[0].center = .init(x: 0.2, y: 0.9)
        try layouts.save([.openPortrait: open, .phonePortrait: closed])

        XCTAssertEqual(layouts.variant, .phonePortrait, "the player still sees the closed phone")
        XCTAssertEqual(layouts.layout.elements[0].center, .init(x: 0.2, y: 0.9))
        XCTAssertEqual(store(.phonePortrait).layout.elements[0].center, .init(x: 0.2, y: 0.9))
        XCTAssertEqual(store(.openPortrait).layout.elements[0].center, .init(x: 0.6, y: 0.7))
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("phone") || $0.hasPrefix("open") }
        XCTAssertEqual(Set(files), ["phonePortrait.json", "openPortrait.json"])
    }

    /// A game with two rows of buttons under the rest: the lower one is nearer
    /// the edge than a button can be on other screens.
    func testAGameWithManyButtonsKeepsItsRowsWhenItIsSaved() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FGplay-Fold-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = GameRuntimeRecipe(genericXP: .ruby18), gameID = UUID()
        func store(_ variant: IOSControlLayoutVariant) -> IOSControlLayoutStore {
            IOSControlLayoutStore(gameID: gameID, profile: profile, variant: variant, rootURL: root)
        }
        let layouts = store(.phoneLandscape)
        var mine = layouts.layout
        for (index, key) in [IOSInputKey.b, .v, .d, .f, .e, .m, .w, .q].enumerated() where !mine.elements.contains(where: { $0.key == key }) {
            mine.elements.append(IOSControlElement(kind: .button, label: key.rawValue, key: key,
                                                   center: .init(x: 0.1 + 0.1 * Double(index), y: 0.5), size: 46))
        }
        try layouts.save(mine)

        for variant in [IOSControlLayoutVariant.tabletop, .openPortrait, .book, .openLandscape] {
            layouts.switchVariant(to: variant)
            let placed = layouts.layout, file = root.appendingPathComponent("\(variant.rawValue).json")
            if variant == .tabletop { XCTAssertGreaterThan(placed.elements.map(\.center.y).max() ?? 0, 0.92) }

            // Settings hand back the same way to walk when they close.
            var same = placed
            same.setMovementMode(placed.movementMode)
            try layouts.save(same)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), variant.rawValue)
            XCTAssertEqual(layouts.layout, placed, variant.rawValue)

            // Moving one button leaves every other one where it was.
            var moved = placed
            moved.elements[0].center = .init(x: 0.5, y: 0.5)
            try layouts.save(moved)
            let saved = store(variant).layout
            XCTAssertFalse(saved.isPlacedByFGplay, variant.rawValue)
            XCTAssertEqual(saved.elements.map(\.center), moved.elements.map(\.center), variant.rawValue)
        }
    }

    // MARK: Turning and folding while playing

    func testTheOpenPhoneTurnsFreelyAndClosingItAppliesTheGamesPreferenceAgain() {
        let controller = IOSOrientationController(requestsGeometryUpdates: false, userInterfaceIdiomProvider: { .phone })
        controller.applyGameplayPreference(.preferLandscape)
        let locked = controller.requestedOrientations
        XCTAssertEqual(locked, .landscape)
        controller.setUnfolded(true)
        XCTAssertEqual(controller.requestedOrientations, .all)
        XCTAssertEqual(controller.gameplayPreference, .preferLandscape, "opening the phone changes no setting")
        XCTAssertNil(controller.lastErrorDescription)
        controller.setUnfolded(false)
        XCTAssertEqual(controller.requestedOrientations, locked)
        controller.setUnfolded(true)
        controller.leaveGameplay()
        controller.setUnfolded(false)
        XCTAssertEqual(controller.requestedOrientations, .allButUpsideDown)
    }

    // MARK: Library and pages

    private func library(_ shape: FGScreenShape, insets: EdgeInsets, isLargeText: Bool = false) -> FGLibraryLayout {
        FGLibraryLayout(size: CGSize(width: shape.size.width - insets.leading - insets.trailing, height: shape.size.height - insets.top - insets.bottom),
                        insets: insets, isLargeText: isLargeText, shape: shape)
    }

    func testTheHingeFallsBetweenTwoCartridgesAndBetweenTheTelevisionAndItsText() throws {
        let shape = Self.shape(Self.sideways, isHalfOpen: true), hinge = try XCTUnwrap(shape.fold).frame
        for (trailing, isLargeText) in [(84.0, false), (0.0, false), (84.0, true)] {
            let layout = library(shape, insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: trailing), isLargeText: isLargeText)
            XCTAssertTrue(layout.hasPages && layout.isWide)
            var x = layout.leading
            for column in 0..<layout.columns {
                x += layout.gap(before: column)
                XCTAssertFalse(x < hinge.maxX && x + layout.cell > hinge.minX, "column \(column)")
                x += layout.cell + (column == layout.columns - 1 ? 0 : layout.columnSpacing)
            }
            XCTAssertLessThanOrEqual(x, shape.size.width - layout.trailing + 0.5)
            let stage = layout.stage, television = layout.television.sprite.size.width * fgPixel
            XCTAssertGreaterThanOrEqual(stage.television, 0)
            XCTAssertLessThanOrEqual(stage.television + television, hinge.minX)
            XCTAssertGreaterThanOrEqual(stage.text, hinge.maxX)
            XCTAssertLessThanOrEqual(stage.text + stage.width, shape.size.width - trailing)
        }
    }

    func testStandingOnATableTheMeadowIsOverTheHinge() throws {
        let shape = Self.shape(Self.upright, isHalfOpen: true), hinge = try XCTUnwrap(shape.fold).frame
        let layout = library(shape, insets: EdgeInsets(top: 82, leading: 0, bottom: 34, trailing: 0))
        XCTAssertTrue(layout.hasDecks && layout.keepsMeadow)
        let foot = layout.top + 58 + layout.skyGap + layout.television.sprite.size.height * fgPixel
        XCTAssertLessThanOrEqual(foot, hinge.minY)
        XCTAssertLessThanOrEqual(layout.stage.text + layout.stage.width, shape.size.width)
        XCTAssertFalse(library(Self.shape(Self.upright, isHalfOpen: false), insets: EdgeInsets(top: 82, leading: 0, bottom: 34, trailing: 0)).keepsMeadow)
    }

    func testLikeABookTheSearchAndItsButtonsShareTheSecondPage() throws {
        for isHalfOpen in [true, false] {
            let shape = Self.shape(Self.sideways, isHalfOpen: isHalfOpen), hinge = try XCTUnwrap(shape.fold).frame
            let layout = library(shape, insets: EdgeInsets(top: 24, leading: 0, bottom: 34, trailing: 84))
            let buttons = 3 * (layout.header.button + layout.header.gap)
            XCTAssertGreaterThanOrEqual(shape.size.width - layout.trailing - buttons - layout.searchWidth, hinge.maxX)
            XCTAssertGreaterThanOrEqual(layout.searchWidth, 150, "«Buscar juego» can be read")
        }
    }

    func testClosedTheButtonsOfThePageGoUnderTheCamera() throws {
        let upright = library(Self.closedUpright, insets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84))
        XCTAssertEqual(try XCTUnwrap(upright.rail).minY, 184)
        for cameraAtBottom in [true, false] {
            let shape = Self.closedSideways(cameraAtBottom: cameraAtBottom)
            let layout = library(shape, insets: EdgeInsets(top: 0, leading: cameraAtBottom ? 0 : 84, bottom: 34, trailing: cameraAtBottom ? 84 : 0))
            let rail = try XCTUnwrap(layout.rail)
            XCTAssertFalse(rail.intersects(shape.occlusions[0]))
            XCTAssertGreaterThanOrEqual(rail.height, 4 * layout.header.button + 3 * 12, "four buttons fit")
            XCTAssertEqual(layout.header.title, 2, "they leave the line to the title")
            XCTAssertTrue(layout.isWide, "the big button is in sight beside the television")
        }
        // Any other phone keeps its header.
        XCTAssertNil(FGLibraryLayout(size: CGSize(width: 734, height: 381), insets: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59),
                                     isLargeText: false).rail)
    }

    func testThePagesOfSettingsEndAsLevelAsTheyCanInReadingOrder() {
        XCTAssertEqual(FGPagesLayout.turn([100, 100, 100, 100], spacing: 20), 2)
        XCTAssertEqual(FGPagesLayout.turn([400, 100, 100], spacing: 20), 1)
        XCTAssertEqual(FGPagesLayout.turn([50, 50, 400], spacing: 20), 2)
        XCTAssertEqual(FGPagesLayout.turn([300], spacing: 20), 1)
    }

    func testASheetOverTheGameKnowsWhereTheHingeCrossesIt() throws {
        let sheet = CGRect(x: 150, y: 9, width: Self.sideways.width - 300, height: Self.sideways.height - 9)
        let book = Self.shape(Self.sideways, isHalfOpen: true).inside(sheet: sheet)
        let fold = try XCTUnwrap(book.matching(sheet.size).fold)
        XCTAssertEqual(fold.frame.midX, sheet.width / 2)
        XCTAssertEqual(fold.pose, .book)
        // Flat, on a table or closed, a sheet is one plain page.
        XCTAssertNil(Self.shape(Self.sideways, isHalfOpen: false).inside(sheet: sheet).fold)
        let upright = CGSize(width: Self.sideways.height, height: Self.sideways.width)
        XCTAssertNil(Self.shape(upright, isHalfOpen: true).inside(sheet: CGRect(origin: .zero, size: upright)).fold)
        XCTAssertNil(FGScreenShape(size: Self.sideways).inside(sheet: sheet).fold)
    }

    func testTheReadoutKeepsOffTheHingeAndTheButtonsBesideTheImage() throws {
        let content = CGSize(width: 330, height: 106), size = CGSize(width: 951, height: 635)
        for isHalfOpen in [false, true] {
            let fold = try XCTUnwrap(Self.shape(Self.sideways, isHalfOpen: isHalfOpen).fold)
            let frame = try XCTUnwrap(IOSPerformanceHUDPlacementResolver.frame(contentSize: content, in: size, preferred: .topTrailing, fold: fold))
            if isHalfOpen {
                XCTAssertFalse(frame.intersects(fold.frame))
                let context = context(Self.sideways, isHalfOpen: true, game: CGSize(width: 512, height: 384))
                let controls = frames(IOSControlArranger.arrange(elements(extras: 4, variant: .book), context: context))
                for control in controls { XCTAssertFalse(control.intersects(frame), "\(control) \(frame)") }
            } else {
                XCTAssertEqual(frame.midX, size.width / 2)
            }
            XCTAssertTrue(CGRect(origin: .zero, size: Self.sideways).contains(frame))
        }
    }
}

@MainActor
private final class TurningGame: ObservableObject {
    @Published var place = 0
    var timesHeld = 0
}

/// As the player does: the picture is held while the place it was drawn for is
/// not the one there is now, and the screen is measured more than once before
/// that is known, all within one frame.
private struct TurningPlayer: View {
    @ObservedObject var game: TurningGame
    let handle: IOSGameSurfaceHandle
    @State private var measured = 0
    @State private var measuredAgain = 0
    @State private var drawnPlace = 0

    var body: some View {
        IOSGameSurface(handle: handle, heldPicture: held)
            .fgOnChange(of: game.place) { _, place in measured = place }
            .fgOnChange(of: measured) { _, place in measuredAgain = place }
            .fgOnChange(of: measuredAgain) { _, place in drawnPlace = place }
    }

    private var held: IOSHeldPicture? {
        guard game.place != drawnPlace else { return nil }
        game.timesHeld += 1
        let width = CGFloat(300 + (measured + measuredAgain) * 20)
        return IOSHeldPicture(drawn: CGRect(x: 0, y: 0, width: 526, height: 402),
                              wanted: CGRect(x: 0, y: 0, width: width, height: 402),
                              surface: CGSize(width: 402, height: 778))
    }
}

private extension UIView {
    func firstDescendant<V: UIView>(of type: V.Type) -> V? {
        for view in subviews {
            if let match = view as? V ?? view.firstDescendant(of: type) { return match }
        }
        return nil
    }
}
