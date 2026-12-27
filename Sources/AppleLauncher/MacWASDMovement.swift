import Foundation
import PlayerCore

/// Moving with W A S D as well as the arrows. The engine binds those letters
/// to RPG Maker buttons (W R, A X, S Y, D Z), and many games use them: A, S
/// and D are Curar, Vuelo and Radar in Pokémon Z. So a game that reads none
/// of them moves with them from the start, and one that does keeps its
/// letters until the player turns the switch on in «Botones del juego»; its
/// functions then move to free keys, so none is left without one.
enum MacWASDMovement {
    static let letters: [GameKeyboardKey] = [.w, .a, .s, .d]

    static let direction: [GameKeyboardKey: GameKeyboardKey] = [
        .w: .up, .a: .left, .s: .down, .d: .right
    ]

    /// Where a game's function on one of the letters goes, in this order,
    /// skipping keys the game reads and keys the engine binds by default.
    static let spareKeys: [GameKeyboardKey] = [
        .j, .k, .l, .u, .i, .o, .h, .n, .m, .b, .v, .g, .t, .y, .r, .f, .e, .p,
        .digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9
    ]

    /// The engine's own keyboard bindings besides the letters (confirm, back,
    /// run, page keys): never handed a moved function.
    private static let engineKeys: Set<GameKeyboardKey> = [
        .z, .x, .c, .q, .w, .a, .s, .d, .space, .enter, .escape, .leftShift
    ]

    /// The letters the game reads, from its control plan.
    static func usedLetters(in plan: GameControlPlan?) -> [GameKeyboardKey] {
        guard let plan else { return [] }
        let keys = Set(plan.buttons.map(\.key))
        return letters.filter(keys.contains)
    }

    /// On for a game that reads none of the letters. A game whose controls
    /// could not be read keeps them, to be safe.
    static func isOnByDefault(plan: GameControlPlan?) -> Bool {
        guard let plan, plan.source != .defaults else { return false }
        return usedLetters(in: plan).isEmpty
    }

    static func isOn(_ profile: ControllerProfile, plan: GameControlPlan?) -> Bool {
        profile.moveWithWASD ?? isOnByDefault(plan: plan)
    }

    /// Letter the game reads → the key that presses it while W A S D move.
    static func movedKeys(plan: GameControlPlan?) -> [GameKeyboardKey: GameKeyboardKey] {
        guard let plan else { return [:] }
        let taken = Set(plan.buttons.map(\.key)).union(engineKeys)
        var free = spareKeys.filter { !taken.contains($0) }
        var moved: [GameKeyboardKey: GameKeyboardKey] = [:]
        for letter in usedLetters(in: plan) where !free.isEmpty {
            moved[letter] = free.removeFirst()
        }
        return moved
    }

    /// What the engine reads: W A S D press the arrows, and each moved key
    /// presses the letter the game reads. Nil when W A S D do not move.
    static func remaps(plan: GameControlPlan?, enabled: Bool) -> [ControllerKeyRemap]? {
        guard enabled else { return nil }
        var remaps = letters.compactMap { letter in
            direction[letter].map { ControllerKeyRemap(from: letter, to: $0) }
        }
        let moved = movedKeys(plan: plan)
        for letter in letters {
            if let key = moved[letter] {
                remaps.append(ControllerKeyRemap(from: key, to: letter))
            }
        }
        return remaps
    }

    /// GameMaker games run in FGplay itself, which reads the keyboard: the
    /// same remaps as GameMaker key codes (W 87 → the up arrow, 38).
    static func gameMakerKeyRemap(
        plan: GameControlPlan?, profile: ControllerProfile = ControllerProfile()
    ) -> [NSNumber: NSNumber]? {
        guard let remaps = remaps(plan: plan, enabled: isOn(profile, plan: plan)) else { return nil }
        var codes: [NSNumber: NSNumber] = [:]
        for remap in remaps {
            guard let from = GM8MacControllerLayout.virtualKey(for: remap.from),
                  let to = GM8MacControllerLayout.virtualKey(for: remap.to) else { continue }
            codes[NSNumber(value: from)] = NSNumber(value: to)
        }
        return codes
    }

    /// The profile with its key remaps brought up to date.
    static func applying(to profile: ControllerProfile, plan: GameControlPlan?) -> ControllerProfile {
        var updated = profile
        updated.keyRemaps = remaps(plan: plan, enabled: isOn(profile, plan: plan))
        return updated
    }
}
