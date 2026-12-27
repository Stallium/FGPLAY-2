import Foundation
import PlayerCore
import XCTest

final class IOSControlPlacementTests: XCTestCase {
    func testKeyboardReducedCanvasKeepsEveryGenericCommandBelowToolbarAndInsideBounds() {
        let stored = IOSControlLayout.preset(for: .init(genericXP: .ruby18),
                                           variant: .phoneLandscape).visibleElements
        let original = stored
        // Actual 54a screenshot: landscape canvas contracts above the keyboard.
        for size in [CGSize(width: 874, height: 402), CGSize(width: 874, height: 238)] {
            let resolved = IOSControlPlacementResolver.elements(from: stored, in: size)
            XCTAssertEqual(resolved.map(\.id), stored.map(\.id))
            XCTAssertEqual(resolved.map(\.key), stored.map(\.key))
            let frames = resolved.map { IOSControlPlacementResolver.frame(for: $0, in: size) }
            for (index, frame) in frames.enumerated() {
                XCTAssertGreaterThanOrEqual(frame.minY, IOSControlPlacementResolver.topReservedHeight - 0.001)
                XCTAssertGreaterThanOrEqual(frame.minX, 7.999)
                XCTAssertLessThanOrEqual(frame.maxX, size.width - 7.999)
                XCTAssertLessThanOrEqual(frame.maxY, size.height - 7.999)
                for other in frames.indices where other > index {
                    XCTAssertFalse(IOSControlPlacementResolver.overlaps(frame, frames[other]), stored[index].label)
                }
            }
        }
        XCTAssertEqual(stored, original, "Geometry must never rewrite a saved layout")
    }

    func testRoundControlsKeepTheirPlaceUntilTheirCirclesTouch() {
        let size = CGSize(width: 874, height: 402)
        func button(_ x: CGFloat, _ y: CGFloat) -> IOSControlElement {
            IOSControlElement(kind: .button, label: "\(x)", key: .a, center: .init(x: x / size.width, y: y / size.height), size: 50)
        }
        // Their frames overlap at a corner; the circles do not touch.
        let near = [button(400, 200), button(436, 238)]
        XCTAssertEqual(IOSControlPlacementResolver.elements(from: near, in: size, top: 8), near)
        let touching = [button(400, 200), button(430, 225)]
        XCTAssertNotEqual(IOSControlPlacementResolver.elements(from: touching, in: size, top: 8), touching)
        // Nothing is kept clear at the top but the inset asked for.
        let high = [button(400, 40)]
        XCTAssertEqual(IOSControlPlacementResolver.elements(from: high, in: size, top: 8), high)
        XCTAssertNotEqual(IOSControlPlacementResolver.elements(from: high, in: size), high)
    }

    func testDisplacedControlAvoidsAnUnchangedCustomControlAndReturnsOnExpansion() {
        let page = IOSControlElement(kind: .button, label: "R/W", key: .w,
                                    center: .init(x: 0.93, y: 0.16), size: 50)
        let custom = IOSControlElement(kind: .button, label: "Custom", key: .a,
                                      center: .init(x: 0.93, y: 0.46), size: 58)
        let stored = [page, custom]
        let compact = CGSize(width: 874, height: 238)
        let resolved = IOSControlPlacementResolver.elements(from: stored, in: compact)
        let first = IOSControlPlacementResolver.frame(for: resolved[0], in: compact)
        let second = IOSControlPlacementResolver.frame(for: resolved[1], in: compact)
        XCTAssertFalse(first.intersects(second))
        XCTAssertEqual(resolved[1], custom)
        let expanded = IOSControlPlacementResolver.elements(from: stored, in: CGSize(width: 874, height: 900))
        XCTAssertEqual(expanded, stored)
        XCTAssertEqual(IOSControlPlacementResolver.elements(from: stored, in: compact), resolved)
    }

    func testLargeMovementControlFitsKeyboardCanvasWithoutDroppingAnyCommands() {
        let stored = IOSControlLayout.preset(for: .pokemonIberia, variant: .padLandscape).visibleElements
        let size = CGSize(width: 1_194, height: 250)
        let resolved = IOSControlPlacementResolver.elements(from: stored, in: size)
        XCTAssertEqual(resolved.map(\.id), stored.map(\.id))
        for element in resolved {
            XCTAssertGreaterThanOrEqual(element.size, 44)
            let frame = IOSControlPlacementResolver.frame(for: element, in: size)
            XCTAssertGreaterThanOrEqual(frame.minY, 75.999)
            XCTAssertLessThanOrEqual(frame.maxY, size.height - 7.999)
        }
        XCTAssertLessThan(resolved[0].size, stored[0].size)
        XCTAssertEqual(stored[0].size, 176)
    }

    func testEveryPresetKeepsCommandIdentityAndAvoidsNewCollisionsAtKeyboardHeight() {
        let size = CGSize(width: 874, height: 238)
        for profile in GameRuntimeRecipe.allCases + [.init(genericXP: .ruby18)] {
            let stored = IOSControlLayout.preset(for: profile, variant: .phoneLandscape, includeHostTurbo: true).visibleElements
            let resolved = IOSControlPlacementResolver.elements(from: stored, in: size)
            XCTAssertEqual(resolved.map(\.key), stored.map(\.key))
            for index in resolved.indices {
                let frame = IOSControlPlacementResolver.frame(for: resolved[index], in: size)
                XCTAssertGreaterThanOrEqual(frame.minY, 75.999, profile.identifier)
                XCTAssertLessThanOrEqual(frame.maxY, size.height - 7.999, profile.identifier)
                for other in resolved.indices where other > index {
                    let originalA = IOSControlPlacementResolver.frame(for: stored[index], in: size)
                    let originalB = IOSControlPlacementResolver.frame(for: stored[other], in: size)
                    if !originalA.intersects(originalB) {
                        XCTAssertFalse(frame.intersects(IOSControlPlacementResolver.frame(for: resolved[other], in: size)),
                                       "\(profile.identifier): \(stored[index].label) / \(stored[other].label)")
                    }
                }
            }
        }
    }

    func testEditableTurboUsesEffectiveControlGeometryWhenKeyboardMovesControls() throws {
        let stored = IOSControlLayout.preset(for: .init(genericXP: .ruby18),
                                           variant: .phoneLandscape, includeHostTurbo: true).visibleElements
        let size = CGSize(width: 874, height: 238)
        let resolved = IOSControlPlacementResolver.elements(from: stored, in: size)
        XCTAssertEqual(resolved.map(\.id), stored.map(\.id))
        XCTAssertEqual(resolved.map(\.key), stored.map(\.key))
        let host = try XCTUnwrap(resolved.first { $0.kind == .hostTurbo })
        let frame = IOSControlPlacementResolver.frame(for: host, in: size)
        XCTAssertNil(host.key)
        for element in resolved where element.kind != .hostTurbo {
            XCTAssertFalse(frame.intersects(IOSControlPlacementResolver.frame(for: element, in: size)), element.label)
        }
        XCTAssertGreaterThanOrEqual(frame.minY, 75.999)
        XCTAssertLessThanOrEqual(frame.maxY, size.height - 7.999)
        XCTAssertFalse(frame.intersects(CGRect(x: 12, y: 8, width: 170, height: 58)))
        XCTAssertFalse(frame.intersects(CGRect(x: size.width - 132, y: 8, width: 120, height: 58)))
    }
}
