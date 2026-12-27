import CompatibilityKit
import Foundation
import GameController
import PlayerCore

// The controls of a GameMaker game: the same profile, editor and rules as an
// RPG Maker game, turned here into the keys GameMaker reads.

extension GM8MacControllerLayout {
    /// The button each control has in a controller profile.
    static let profileButtons: [(Control, Int)] = [
        (.a, 0), (.b, 1), (.x, 2), (.y, 3), (.leftShoulder, 9), (.rightShoulder, 10), (.menu, 6), (.options, 4)
    ]

    /// The layout as the profile the settings edit.
    var profile: ControllerProfile {
        func stick(_ axis: Int, _ direction: ControllerAxisDirection) -> ControllerInputSource {
            .axis(index: axis, direction: direction, deadZone: 0.2, threshold: 0.5, inverted: false)
        }
        func arrow(_ key: GameKeyboardKey, axis: Int, _ direction: ControllerAxisDirection) -> ControllerKeyBinding {
            ControllerKeyBinding(key: key, sources: [stick(axis, direction), .hat(index: axis, direction: direction)])
        }
        var keyBindings = [
            arrow(.left, axis: 0, .negative), arrow(.right, axis: 0, .positive),
            arrow(.up, axis: 1, .negative), arrow(.down, axis: 1, .positive)
        ]
        for (control, button) in Self.profileButtons {
            guard let key = key(for: control) else { continue }
            if let index = keyBindings.firstIndex(where: { $0.key == key }) {
                keyBindings[index].sources.append(.button(index: button))
            } else {
                keyBindings.append(ControllerKeyBinding(key: key, sources: [.button(index: button)]))
            }
        }
        return ControllerProfile(
            // An empty list would mean that the game has no profile yet.
            baseBindings: GameInputAction.actions(for: .gameMaker8).map { ControllerActionBinding(action: $0, sources: []) },
            baseKeyBindings: keyBindings,
            baseHostBindings: [ControllerHostBinding(action: .appTurbo, sources: [ControllerProfile.defaultFastForwardSource])]
        )
    }

    /// The player's own profile, or the layout made from the keys the game
    /// reads. Earlier versions saved RPG Maker's buttons for these games, which
    /// never read them: the keys the player had set go on top of the layout.
    static func profile(stored: ControllerProfile?, plan: GameControlPlan?) -> ControllerProfile {
        let automatic = GM8MacControllerLayout(plan: plan).profile
        guard let stored, !stored.baseBindings.isEmpty else {
            return MacWASDMovement.applying(to: automatic, plan: plan)
        }
        let isFromEarlierVersion = stored.baseBindings.contains { !$0.sources.isEmpty }
        guard isFromEarlierVersion else {
            return MacWASDMovement.applying(to: stored.addingDefaultFastForward(), plan: plan)
        }
        var profile = automatic
        profile.selectedDeviceGUID = stored.selectedDeviceGUID
        profile.toggleTargets = stored.toggleTargets
        profile.moveWithWASD = stored.moveWithWASD
        for binding in stored.baseKeyBindings {
            for source in binding.sources { profile.assign(source, to: .key(binding.key)) }
        }
        for binding in stored.baseHostBindings {
            for source in binding.sources { profile.assign(source, to: .host(binding.action)) }
        }
        return MacWASDMovement.applying(to: profile, plan: plan)
    }
}

extension ControllerProfile {
    /// The keys set to "Alternar", as GameMaker reads them.
    var toggledGameMakerKeys: Set<Int32> {
        Set(toggleTargets.compactMap { $0.key.flatMap(GM8MacControllerLayout.virtualKey) })
    }
}

/// What the player chose for a game: its picture, its counter and its controls.
struct GM8MacGameSettings: Equatable {
    var presentation = GamePresentationPreferences.default
    var hud = PerformanceHUDPreferences.default
    var profile: ControllerProfile

    static func load(for gameID: UUID, plan: GameControlPlan?) async -> GM8MacGameSettings {
        let store = try? GameExperienceSettingsStore()
        let experience = try? await store?.effectiveExperience(for: gameID)
        return GM8MacGameSettings(
            presentation: experience?.presentation ?? .default,
            hud: experience?.performanceHUD ?? .default,
            profile: GM8MacControllerLayout.profile(
                stored: try? await store?.loadControllerProfile(for: gameID), plan: plan
            )
        )
    }
}

/// Keys set to "Alternar": one press holds them and the next lets them go,
/// from the keyboard and the controller alike.
@MainActor
final class GM8MacKeyToggles {
    /// Presses or releases a GameMaker key in the game.
    var press: (Int32, Bool) -> Void = { _, _ in }
    private(set) var keys: Set<Int32> = []
    private(set) var latched: Set<Int32> = []

    func use(_ keys: Set<Int32>) {
        releaseAll()
        self.keys = keys
    }

    func flip(_ key: Int32) {
        if latched.remove(key) == nil { latched.insert(key) }
        press(key, latched.contains(key))
    }

    /// The keyboard's: true when the key is one of these, whose own press and
    /// release never reach the game.
    func takes(_ key: Int32, down: Bool) -> Bool {
        guard keys.contains(key) else { return false }
        if down { flip(key) }
        return true
    }

    func releaseAll() {
        for key in latched { press(key, false) }
        latched = []
    }
}

/// What a controller's pressed buttons do in a GameMaker game.
struct GM8MacControlBindings {
    private let keys: [(source: ControllerInputSource, key: Int32)]
    private let fastForward: [ControllerInputSource]

    init(profile: ControllerProfile, deviceGUID: String?) {
        keys = profile.keyBindings(for: deviceGUID).flatMap { binding in
            GM8MacControllerLayout.virtualKey(for: binding.key).map { key in binding.sources.map { ($0, key) } } ?? []
        }
        fastForward = profile.sources(for: .host(.appTurbo), deviceGUID: deviceGUID)
    }

    func pressedKeys(_ live: [ControllerInputSource: Double]) -> Set<Int32> {
        Set(keys.lazy.filter { Self.isActive($0.source, in: live) }.map(\.key))
    }

    func isFastForwardPressed(_ live: [ControllerInputSource: Double]) -> Bool {
        fastForward.contains { Self.isActive($0, in: live) }
    }

    /// The engine of RPG Maker games has the same rule: a stick counts past
    /// its threshold or its dead zone, whichever is larger.
    static func isActive(_ source: ControllerInputSource, in live: [ControllerInputSource: Double]) -> Bool {
        guard case let .axis(index, direction, deadZone, threshold, inverted) = source else {
            return (live[source] ?? 0) >= 0.5
        }
        let wanted: ControllerAxisDirection = inverted ? (direction == .negative ? .positive : .negative) : direction
        let limit = min(max(threshold, deadZone, 0.05), 1)
        return live.contains { entry, value in
            guard case let .axis(liveIndex, liveDirection, _, _, _) = entry else { return false }
            return liveIndex == index && liveDirection == wanted && value > limit
        }
    }
}

/// Plays a GameMaker game with the controller its profile chooses, or the
/// first one. While the pause menu is up it drives the menu instead, and away
/// from the game's window it does nothing.
@MainActor
final class GM8MacControllerInput {
    var onControllerChanged: ((String?) -> Void)?
    var onFastForward: ((Bool) -> Void)?
    var onPauseChord: (() -> Void)?
    var onMenuInput: ((MacMenuInput) -> Void)?
    /// Presses or releases a GameMaker key in the game.
    var press: (Int32, Bool) -> Void = { _, _ in }
    let toggles: GM8MacKeyToggles

    /// The pause menu is up: no key reaches the game.
    var isMenuMode = false {
        didSet { if isMenuMode != oldValue { letGo() } }
    }
    /// The game's window has the keyboard.
    var isInFront = true {
        didSet { if isInFront != oldValue { letGo() } }
    }

    /// Start + Select this long opens the menu, as in RPG Maker games.
    static let pauseChord: Set<ControllerInputSource> = [.button(index: 6), .button(index: 4)]
    var pauseChordDuration = Duration.seconds(1)

    private var profile = ControllerProfile()
    private var bindings = GM8MacControlBindings(profile: ControllerProfile(), deviceGUID: nil)
    private var controller: GCController?
    private var live: [ControllerInputSource: Double] = [:]
    /// Pressed since before the game had the controller: they count once
    /// they are let go and pressed again.
    private var stale: Set<ControllerInputSource> = []
    private var held: Set<Int32> = []
    private var pressedToggles: Set<Int32> = []
    private var isFastForwardPressed = false
    private var chordTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init(toggles: GM8MacKeyToggles) {
        self.toggles = toggles
    }

    func attach(profile: ControllerProfile) {
        detach()
        self.profile = profile
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.adoptController() }
            })
        }
        adoptController(always: true)
    }

    func use(_ profile: ControllerProfile) {
        self.profile = profile
        adoptController(always: true)
    }

    func detach() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        adopt(nil)
    }

    private func adoptController(always: Bool = false) {
        let pads = GCController.controllers().filter { $0.extendedGamepad != nil }
        let chosen = pads.first { Self.profileGUID(of: $0) == profile.selectedDeviceGUID } ?? pads.first
        guard always || chosen !== controller else { return }
        adopt(chosen)
    }

    private static func profileGUID(of controller: GCController) -> String {
        ControllerConfigurationMonitor.stableModelID(name: controller.vendorName ?? controller.productCategory)
    }

    private func adopt(_ next: GCController?) {
        controller?.extendedGamepad?.valueChangedHandler = nil
        read([:])
        controller = next
        bindings = GM8MacControlBindings(profile: profile, deviceGUID: next.map(Self.profileGUID))
        // GameController calls the handler on its handler queue, the main queue.
        next?.extendedGamepad?.valueChangedHandler = { [weak self] pad, _ in
            MainActor.assumeIsolated {
                self?.read(ControllerConfigurationMonitor.sources(of: pad, includingMenuButtons: true))
            }
        }
        onControllerChanged?(next.map { $0.vendorName ?? $0.productCategory })
    }

    private func isPressed(_ source: ControllerInputSource, in values: [ControllerInputSource: Double]) -> Bool {
        GM8MacControlBindings.isActive(source, in: values)
    }

    /// Everything the controller has pressed right now.
    func read(_ values: [ControllerInputSource: Double]) {
        let before = live
        live = values
        stale = stale.filter { values[$0, default: 0] >= 0.5 }

        let fast = bindings.isFastForwardPressed(values)
        if fast != isFastForwardPressed {
            isFastForwardPressed = fast
            if !fast || isInFront { onFastForward?(fast) }
        }
        guard isInFront else { return }
        if isMenuMode {
            if let input = Self.menuInput(from: before, to: values) { onMenuInput?(input) }
            return
        }
        play()
    }

    private func play() {
        var values = live.filter { !stale.contains($0.key) }
        if Self.pauseChord.allSatisfy({ isPressed($0, in: values) }) {
            // Neither reaches the game while both are held.
            for source in Self.pauseChord { values[source] = nil }
            startChord()
        } else {
            chordTask?.cancel()
            chordTask = nil
        }
        let pressed = bindings.pressedKeys(values)
        for key in pressed.intersection(toggles.keys).subtracting(pressedToggles) { toggles.flip(key) }
        pressedToggles = pressed.intersection(toggles.keys)
        hold(pressed.subtracting(toggles.keys))
    }

    private func startChord() {
        guard chordTask == nil else { return }
        chordTask = Task { @MainActor [weak self, pauseChordDuration] in
            try? await Task.sleep(for: pauseChordDuration)
            guard !Task.isCancelled else { return }
            self?.onPauseChord?()
        }
    }

    /// The game lost the controller, to the menu or to another window, or has
    /// it back: nothing stays pressed in the game.
    private func letGo() {
        hold([])
        toggles.releaseAll()
        pressedToggles = []
        chordTask?.cancel()
        chordTask = nil
        stale = Set(live.filter { $0.value >= 0.5 }.keys)
    }

    private func hold(_ keys: Set<Int32>) {
        for key in held.subtracting(keys) { press(key, false) }
        for key in keys.subtracting(held) { press(key, true) }
        held = keys
    }

    /// The menu's cursor: the pad or the stick, A chooses, B or Start goes back.
    private static func menuInput(
        from before: [ControllerInputSource: Double], to now: [ControllerInputSource: Double]
    ) -> MacMenuInput? {
        func stick(_ axis: Int, _ direction: ControllerAxisDirection) -> ControllerInputSource {
            .axis(index: axis, direction: direction, deadZone: 0.2, threshold: 0.6, inverted: false)
        }
        let inputs: [(MacMenuInput, [ControllerInputSource])] = [
            (.up, [.hat(index: 1, direction: .negative), stick(1, .negative)]),
            (.down, [.hat(index: 1, direction: .positive), stick(1, .positive)]),
            (.left, [.hat(index: 0, direction: .negative), stick(0, .negative)]),
            (.right, [.hat(index: 0, direction: .positive), stick(0, .positive)]),
            (.select, [.button(index: 0)]),
            (.back, [.button(index: 1), .button(index: 6)])
        ]
        return inputs.first { _, sources in
            sources.contains { GM8MacControlBindings.isActive($0, in: now) }
                && !sources.contains { GM8MacControlBindings.isActive($0, in: before) }
        }?.0
    }
}
