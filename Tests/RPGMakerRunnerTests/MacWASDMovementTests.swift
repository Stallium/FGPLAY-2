@testable import FGplay
import Foundation
import PlayerCore
import XCTest

final class MacWASDMovementTests: XCTestCase {
    func testAGameThatReadsNoneOfTheLettersMovesWithThemFromTheStart() throws {
        let plan = GameControlPlan(source: .scripts, buttons: [
            .init(id: "rgss:C", key: .enter, label: "OK", role: .confirm, slot: .center, uses: 9),
            .init(id: "rgss:B", key: .escape, label: "Atrás", role: .cancel, slot: .ring, uses: 9)
        ])
        let profile = MacWASDMovement.applying(to: ControllerProfile.default(for: .rgssXP, plan: plan), plan: plan)

        XCTAssertTrue(MacWASDMovement.isOn(profile, plan: plan))
        XCTAssertNil(profile.moveWithWASD)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any])
        XCTAssertEqual(json["keyRemaps"] as? [[String: String]], [
            ["from": "w", "to": "up"], ["from": "a", "to": "left"],
            ["from": "s", "to": "down"], ["from": "d", "to": "right"]
        ])
        XCTAssertEqual(MacWASDMovement.gameMakerKeyRemap(plan: plan), [87: 38, 65: 37, 83: 40, 68: 39])
    }

    func testAGameThatReadsTheLettersKeepsThemUntilTheSwitchMovesThemToFreeKeys() {
        // Pokémon Z: A, S and D are Curar, Vuelo and Radar; J is the game's too.
        let plan = GameControlPlan(source: .scripts, buttons: [
            .init(id: "rgss:C", key: .enter, label: "OK", role: .confirm, slot: .center, uses: 9),
            .init(id: "key:a", key: .a, label: "Curar", role: nil, slot: .ring, uses: 4),
            .init(id: "key:s", key: .s, label: "Vuelo", role: nil, slot: .ring, uses: 4),
            .init(id: "key:d", key: .d, label: "Radar", role: nil, slot: .ring, uses: 4),
            .init(id: "key:j", key: .j, label: "Diario", role: nil, slot: .extra, uses: 1)
        ])
        var profile = MacWASDMovement.applying(to: ControllerProfile.default(for: .rgssXP, plan: plan), plan: plan)
        XCTAssertFalse(MacWASDMovement.isOn(profile, plan: plan))
        XCTAssertNil(profile.keyRemaps)
        XCTAssertNil(MacWASDMovement.gameMakerKeyRemap(plan: plan))

        profile.moveWithWASD = true
        profile = MacWASDMovement.applying(to: profile, plan: plan)
        XCTAssertEqual(MacWASDMovement.movedKeys(plan: plan), [.a: .k, .s: .l, .d: .u])
        XCTAssertEqual(profile.keyRemaps, [
            ControllerKeyRemap(from: .w, to: .up), ControllerKeyRemap(from: .a, to: .left),
            ControllerKeyRemap(from: .s, to: .down), ControllerKeyRemap(from: .d, to: .right),
            ControllerKeyRemap(from: .k, to: .a), ControllerKeyRemap(from: .l, to: .s),
            ControllerKeyRemap(from: .u, to: .d)
        ])
        // GameMaker reads the same: W A S D the arrows, and K L U what they were.
        XCTAssertEqual(MacWASDMovement.gameMakerKeyRemap(plan: plan, profile: profile), [
            87: 38, 65: 37, 83: 40, 68: 39, 75: 65, 76: 83, 85: 68
        ])
    }

    func testControlsThatCouldNotBeReadKeepTheLetters() throws {
        let plan = GameControlAnalyzer.defaultGameMakerPlan()
        XCTAssertFalse(MacWASDMovement.isOnByDefault(plan: GameControlPlan(source: .defaults, buttons: plan.buttons)))
        XCTAssertFalse(MacWASDMovement.isOnByDefault(plan: nil))

        let older = try JSONDecoder().decode(ControllerProfile.self, from: Data(#"{"schemaVersion":4}"#.utf8))
        XCTAssertNil(older.moveWithWASD)
        XCTAssertNil(older.keyRemaps)
    }
}
