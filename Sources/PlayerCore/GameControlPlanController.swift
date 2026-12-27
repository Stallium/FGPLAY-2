import Foundation

/// Controller defaults built from what a game reads (`GameControlPlan`): each
/// button presses the same key the keyboard does, so a game reading its keys
/// directly (Win32 key state) works as well as one reading RPG Maker's buttons.
extension ControllerProfile {
    /// Pad slots, in the order buttons are handed out once OK, Atrás and the
    /// page buttons have theirs: face buttons, shoulders, left trigger, stick
    /// clicks. Back stays free (Start + Back opens the pause menu) and the
    /// right trigger fast-forwards.
    static let planSlots: [ControllerInputSource] = [
        .button(index: 2), .button(index: 3), .button(index: 9), .button(index: 10),
        .axis(index: 4, direction: .positive, deadZone: 0.2, threshold: 0.5, inverted: false),
        .button(index: 7), .button(index: 8)
    ]

    /// The right trigger (R2) fast-forwards every game, as on iPhone and iPad.
    public static let defaultFastForwardSource = ControllerInputSource.axis(
        index: 5,
        direction: .positive,
        deadZone: 0.2,
        threshold: 0.5,
        inverted: false
    )

    public static func `default`(for engine: EngineKind, plan: GameControlPlan) -> ControllerProfile {
        var keyBindings: [ControllerKeyBinding] = []
        var used = Set<String>()
        func bind(_ key: GameKeyboardKey, _ sources: [ControllerInputSource]) {
            let free = sources.filter { !used.contains($0.physicalIdentity) }
            guard !free.isEmpty else { return }
            used.formUnion(free.map(\.physicalIdentity))
            if let index = keyBindings.firstIndex(where: { $0.key == key }) {
                keyBindings[index].sources += free
            } else {
                keyBindings.append(ControllerKeyBinding(key: key, sources: free))
            }
        }
        func stick(_ axis: Int, _ direction: ControllerAxisDirection) -> ControllerInputSource {
            .axis(index: axis, direction: direction, deadZone: 0.2, threshold: 0.5, inverted: false)
        }

        // The stick and the pad press the arrow keys.
        bind(.left, [stick(0, .negative), .hat(index: 0, direction: .negative)])
        bind(.right, [stick(0, .positive), .hat(index: 0, direction: .positive)])
        bind(.up, [stick(1, .negative), .hat(index: 1, direction: .negative)])
        bind(.down, [stick(1, .positive), .hat(index: 1, direction: .positive)])

        let center = plan.center
        let cancel = plan.buttons.first { $0.role == .cancel }
        if let center { bind(center.key, [.button(index: 0)]) }
        if let cancel { bind(cancel.key, [.button(index: 1)]) }
        // Start opens the game's menu: its own menu key, or Atrás, which
        // opens it in RPG Maker games.
        let menu = plan.buttons.first { $0.role == .menu && $0.key != cancel?.key }
        if let start = menu ?? cancel { bind(start.key, [.button(index: 6)]) }

        var placed = Set([center?.key, cancel?.key, menu?.key].compactMap { $0 })
        // Page and scroll buttons go on the shoulders: up/left on L, down/right on R.
        for button in plan.buttons where !placed.contains(button.key) {
            guard let shoulder = Self.shoulder(forPageLabel: button.label),
                  !used.contains(shoulder.physicalIdentity) else { continue }
            bind(button.key, [shoulder])
            placed.insert(button.key)
        }
        var slots = planSlots.filter { !used.contains($0.physicalIdentity) }
        for button in plan.ring + plan.extras where !placed.contains(button.key) {
            guard !slots.isEmpty else { break }
            bind(button.key, [slots.removeFirst()])
            placed.insert(button.key)
        }

        // Every RPG Maker button stays listed, with nothing on it: the keys
        // above already reach the game.
        let actions = GameInputAction.actions(for: engine).map {
            ControllerActionBinding(action: $0, sources: [])
        }
        return ControllerProfile(
            appliedPresetRevision: GameInputPreset().revision,
            baseBindings: actions,
            baseKeyBindings: keyBindings,
            baseHostBindings: [ControllerHostBinding(action: .appTurbo, sources: [defaultFastForwardSource])]
        )
    }

    /// "Pág. ↑", "Desp. ↓", "Pág. ←"… → the shoulder for that direction.
    static func shoulder(forPageLabel label: String) -> ControllerInputSource? {
        guard label.hasPrefix("Pág.") || label.hasPrefix("Desp.") else { return nil }
        if label.hasSuffix("↑") || label.hasSuffix("←") { return .button(index: 9) }
        if label.hasSuffix("↓") || label.hasSuffix("→") { return .button(index: 10) }
        return nil
    }

    /// Adds R2 to fast-forward where the player never set that action (a
    /// cleared choice is kept) and where R2 does nothing else.
    public func addingDefaultFastForward() -> ControllerProfile {
        func withDefault(
            _ hostBindings: [ControllerHostBinding],
            bindings: [ControllerActionBinding],
            keyBindings: [ControllerKeyBinding]
        ) -> [ControllerHostBinding] {
            guard !hostBindings.contains(where: { $0.action == .appTurbo }) else { return hostBindings }
            let usedSources = Set((bindings.flatMap(\.sources) + keyBindings.flatMap(\.sources)
                + hostBindings.flatMap(\.sources)).map(\.physicalIdentity))
            guard !usedSources.contains(Self.defaultFastForwardSource.physicalIdentity) else { return hostBindings }
            return hostBindings + [ControllerHostBinding(action: .appTurbo, sources: [Self.defaultFastForwardSource])]
        }
        var result = self
        result.baseHostBindings = withDefault(result.baseHostBindings, bindings: result.baseBindings,
                                              keyBindings: result.baseKeyBindings)
        for index in result.deviceOverrides.indices {
            let device = result.deviceOverrides[index]
            result.deviceOverrides[index].hostBindings = withDefault(device.hostBindings, bindings: device.bindings,
                                                                    keyBindings: device.keyBindings)
        }
        return result
    }

    /// Essential RPG Maker buttons that nothing on the controller reaches,
    /// either as the button itself or as a key the keyboard uses for it.
    public func missingEssentialControls(for engine: EngineKind, deviceGUID: String? = nil) -> Set<GameInputAction> {
        let keys = Set(keyBindings(for: deviceGUID).filter { !$0.sources.isEmpty }.map(\.key))
        return missingEssentialActions(for: engine, deviceGUID: deviceGUID).filter { action in
            keys.isDisjoint(with: Self.keyboardKeys(for: action))
        }
    }

    /// Keys that press an RPG Maker button on the keyboard.
    static func keyboardKeys(for action: GameInputAction) -> Set<GameKeyboardKey> {
        switch action {
        case .up: [.up]
        case .down: [.down]
        case .left: [.left]
        case .right: [.right]
        case .rgssC, .accept: [.enter, .space, .c, .z]
        case .rgssB, .cancel: [.escape, .x]
        default: []
        }
    }
}
