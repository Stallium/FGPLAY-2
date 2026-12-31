import IOSRuntimeKit
import PlayerCore
import SwiftUI
import UIKit

enum IOSControlElementKind: String, Codable, CaseIterable, Sendable {
    case button
    case hostTurbo
    case joystick
    case directionalPad
    case hostKeyboard
    case hostMagnifier

    var isMovement: Bool { self == .joystick || self == .directionalPad }

    /// FGplay's own keyboard and magnifier buttons. Like Pausa they stay on
    /// screen while a controller hides the game's.
    static let hostButtons: [Self] = [.hostKeyboard, .hostMagnifier]
    var isHostButton: Bool { Self.hostButtons.contains(self) }
}

enum IOSMovementControlMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case joystick
    case directionalPad
    case both

    var id: String { rawValue }

    var title: String {
        switch self {
        case .joystick: "Joystick"
        case .directionalPad: "Cruceta"
        case .both: "Ambos"
        }
    }
}

/// How a button behaves: held down while touched, or switched on by one tap
/// and off by the next. Used by the fast-forward button (on screen and on the
/// controller) and by each game button.
enum IOSButtonMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case toggle
    case hold

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggle: "Pulsar para activar o desactivar"
        case .hold: "Mantener pulsado"
        }
    }
}

struct IOSNormalizedPoint: Codable, Equatable, Sendable {
    var x: Double
    var y: Double

    func clamped() -> Self {
        Self(x: min(max(x, 0.04), 0.96), y: min(max(y, 0.08), 0.92))
    }

    /// The inner screen of a phone that opens is large enough for a row of
    /// buttons nearer its edge.
    func clamped(for variant: IOSControlLayoutVariant) -> Self {
        guard variant.isOpen else { return clamped() }
        return Self(x: min(max(x, 0.02), 0.98), y: min(max(y, 0.02), 0.98))
    }
}

struct IOSControlElement: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var kind: IOSControlElementKind
    var label: String
    var iconName: String?
    var key: IOSInputKey?
    var center: IOSNormalizedPoint
    var size: Double
    var opacity: Double
    /// Where the automatic layout puts a button: the large confirm button,
    /// the circle around it, or the rows above. Nil for movement controls
    /// and for buttons from layouts saved before the automatic layout.
    var slot: GameControlPlan.Slot?
    /// Only `.toggle` is stored: a game button without it, as in every
    /// layout saved before the choice existed, is held.
    var buttonMode: IOSButtonMode?
    /// Width over height of a button wider than tall; nil for round ones.
    var aspect: Double?
    /// A keyboard or magnifier button the player has not moved: FGplay finds
    /// it a free place, also among buttons they arranged themselves.
    var followsFGplay: Bool?

    init(
        id: UUID = UUID(),
        kind: IOSControlElementKind,
        label: String,
        iconName: String? = nil,
        key: IOSInputKey? = nil,
        center: IOSNormalizedPoint,
        size: Double,
        opacity: Double = 0.76,
        slot: GameControlPlan.Slot? = nil,
        buttonMode: IOSButtonMode? = nil
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.iconName = iconName
        self.key = key
        self.center = center.clamped()
        self.size = min(max(size, 44), 220)
        self.opacity = min(max(opacity, 0.25), 1)
        self.slot = slot
        self.buttonMode = buttonMode == .toggle ? .toggle : nil
    }

    var frameSize: CGSize { CGSize(width: (size * min(max(aspect ?? 1, 1), 3)).rounded(), height: size) }

    /// Whether a tap switches the key on until the next tap.
    var latches: Bool { kind == .button && buttonMode == .toggle }
}

struct IOSControlLayout: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 5

    var schemaVersion: Int
    var appliedPresetRevision: Int?
    var variant: IOSControlLayoutVariant
    var usesEightWayMovement: Bool
    var movementMode: IOSMovementControlMode
    var elements: [IOSControlElement]
    /// Automatic layouts are rebuilt from the game's control plan for every
    /// screen; custom ones keep the positions saved in the editor. Layouts
    /// saved before this field existed are custom.
    var arrangement: IOSControlArrangementMode
    /// The player's buttons in a posture they have not arranged: FGplay keeps
    /// placing them, as in an automatic layout, until they move one.
    var isPlacedByFGplay: Bool {
        get { placedByFGplay == true }
        set { placedByFGplay = newValue ? true : nil }
    }
    /// Absent from every other layout, whose file stays as it was.
    private var placedByFGplay: Bool?

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case appliedPresetRevision
        case variant
        case usesEightWayMovement
        case movementMode
        case elements
        case arrangement
        case placedByFGplay
        case hostElements
    }

    init(
        schemaVersion: Int,
        appliedPresetRevision: Int? = nil,
        variant: IOSControlLayoutVariant,
        usesEightWayMovement: Bool,
        movementMode: IOSMovementControlMode,
        elements: [IOSControlElement],
        arrangement: IOSControlArrangementMode = .custom
    ) {
        self.schemaVersion = schemaVersion
        self.appliedPresetRevision = appliedPresetRevision
        self.variant = variant
        self.usesEightWayMovement = usesEightWayMovement
        self.movementMode = movementMode
        self.elements = elements
        self.arrangement = arrangement
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        appliedPresetRevision = try container.decodeIfPresent(Int.self, forKey: .appliedPresetRevision)
        variant = try container.decode(IOSControlLayoutVariant.self, forKey: .variant)
        usesEightWayMovement = try container.decode(
            Bool.self,
            forKey: .usesEightWayMovement
        )
        elements = try container.decode([IOSControlElement].self, forKey: .elements)
            + ((try? container.decodeIfPresent([IOSControlElement].self, forKey: .hostElements)) ?? [])
        movementMode = try container.decodeIfPresent(
            IOSMovementControlMode.self,
            forKey: .movementMode
        ) ?? Self.legacyMovementMode(elements: elements)
        arrangement = (try? container.decodeIfPresent(IOSControlArrangementMode.self, forKey: .arrangement))
            ?? .custom
        placedByFGplay = (try? container.decodeIfPresent(Bool.self, forKey: .placedByFGplay)) == true ? true : nil
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encodeIfPresent(appliedPresetRevision, forKey: .appliedPresetRevision)
        try container.encode(variant, forKey: .variant)
        try container.encode(usesEightWayMovement, forKey: .usesEightWayMovement)
        try container.encode(movementMode, forKey: .movementMode)
        try container.encode(arrangement, forKey: .arrangement)
        try container.encodeIfPresent(placedByFGplay, forKey: .placedByFGplay)
        try container.encode(elements.filter { !$0.kind.isHostButton }, forKey: .elements)
        // Apart, and only once the player changed them: a version that does
        // not know these buttons still reads the rest of the file.
        let changed = elements.filter { $0.kind.isHostButton && $0 != Self.hostButton($0.kind) }
        if !changed.isEmpty { try container.encode(changed, forKey: .hostElements) }
    }

    /// The game's touch controls. With a control plan (read from the game's
    /// controls script) exactly its buttons; with the engine defaults, those
    /// plus any key a certified profile needs; without one, the profile's
    /// hand-written set. Either way the layout is automatic: OK large, what
    /// the game uses while playing round it, the rest above.
    static func preset(
        for profile: GameRuntimeRecipe,
        variant: IOSControlLayoutVariant,
        includeHostTurbo: Bool = false,
        plan: GameControlPlan? = nil
    ) -> Self {
        let handPicked = handPickedPreset(for: profile, variant: variant, includeHostTurbo: includeHostTurbo)
        guard let plan, plan.center != nil else { return handPicked }
        let metrics = variant.isPad ? IOSControlArranger.Metrics.pad : .phone
        var elements: [IOSControlElement] = [
            IOSControlElement(id: .stableControlID("movement.pad"), kind: .directionalPad, label: "Cruceta",
                              center: .init(x: 0.17, y: 0.68), size: metrics.stick, opacity: 0.68)
        ]
        var keys = Set<IOSInputKey>()
        for button in plan.buttons {
            guard let key = IOSInputKey(planKey: button.key), !keys.contains(key) else { continue }
            keys.insert(key)
            elements.append(IOSControlElement(
                id: .stableControlID("button.\(button.id)"), kind: .button, label: button.label, key: key,
                center: .init(x: 0.85, y: 0.75),
                size: button.slot == .center ? metrics.center : button.slot == .ring ? metrics.ring : metrics.extra,
                opacity: button.slot == .center ? 0.86 : button.slot == .ring ? 0.78 : 0.72,
                slot: button.slot))
        }
        // A plan read from the game is its controls script: nothing is added
        // or renamed. A certified game whose code could not be read keeps
        // every key its hand-written set offered, and its wording.
        if profile.knownProfile != nil, plan.source == .defaults {
            for element in handPicked.elements where element.kind == .button {
                guard let key = element.key else { continue }
                if let index = elements.firstIndex(where: { $0.key == key }) {
                    let planButton = plan.buttons.first { IOSInputKey(planKey: $0.key) == key }
                    if planButton?.role == nil, element.label.count > 3 { elements[index].label = element.label }
                } else {
                    var kept = element
                    kept.slot = .extra
                    kept.id = .stableControlID("button.profile.\(key.rawValue)")
                    elements.append(kept)
                }
            }
        }
        if includeHostTurbo { elements.append(hostTurboElement(variant: variant)) }
        return Self(
            schemaVersion: currentSchemaVersion,
            appliedPresetRevision: GameInputPreset.preset(forRecipe: profile).revision,
            variant: variant,
            usesEightWayMovement: true,
            movementMode: .directionalPad,
            elements: elements,
            arrangement: .automatic
        ).arrangedForNominalScreen()
    }

    /// Stored centres for an automatic layout, computed for a typical screen
    /// of the variant: they are only used if the player later edits it.
    func arrangedForNominalScreen() -> Self {
        var value = self
        let context = IOSControlArrangementContext.nominal(for: variant)
        let arrangement = IOSControlArranger.arrange(visibleElements, context: context)
        // Only the centres are stored (within the editor's bounds); each
        // control keeps its own size for when the player customises it.
        let arranged = Dictionary(uniqueKeysWithValues: arrangement.applied(to: elements, in: context.container)
            .map { ($0.id, $0.center) })
        value.elements = elements.map { element in
            var element = element
            if let center = arranged[element.id] { element.center = center.clamped(for: variant) }
            return element
        }
        return value
    }

    /// The same layout rebuilt from a (new) plan, keeping the player's
    /// movement, fast-forward and button-mode choices and any key they added
    /// themselves.
    func rebuilt(profile: GameRuntimeRecipe, plan: GameControlPlan?) -> Self {
        var value = Self.preset(for: profile, variant: variant, includeHostTurbo: hasHostTurbo, plan: plan)
        value.usesEightWayMovement = usesEightWayMovement
        if movementMode != value.movementMode { value.setMovementMode(movementMode) }
        var keys = Set(value.elements.compactMap(\.key))
        for element in elements where element.kind == .button {
            guard let key = element.key, !keys.contains(key),
                  element.id == .stableControlID("button.kept.\(key.rawValue)") else { continue }
            value.elements.append(element)
            keys.insert(key)
        }
        value.elements += elements.filter(\.kind.isHostButton)
        return value.keepingButtonModes(of: self).arrangedForNominalScreen()
    }

    /// With FGplay's keyboard and magnifier buttons that `previous` shows, as
    /// they come and where FGplay puts them.
    func showingHostButtons(of previous: Self) -> Self {
        var value = self
        for kind in IOSControlElementKind.hostButtons {
            value.setHostButton(kind, visible: previous.has(kind))
        }
        return value
    }

    /// Each button switched to toggle in `previous` stays so here: found by
    /// its stable id, or by its key when a new plan gave the button another id.
    func keepingButtonModes(of previous: Self) -> Self {
        let toggled = previous.elements.filter(\.latches)
        guard !toggled.isEmpty else { return self }
        var value = self
        for index in value.elements.indices where value.elements[index].kind == .button {
            let element = value.elements[index]
            if let match = toggled.first(where: { $0.id == element.id })
                ?? toggled.first(where: { $0.key != nil && $0.key == element.key }) {
                value.elements[index].buttonMode = match.buttonMode
            }
        }
        return value
    }

    /// A layout saved before automatic placement existed, moved onto it:
    /// FGplay places the buttons, the player's movement and fast-forward
    /// choices stay, and keys the game's plan does not offer are kept above
    /// the circle.
    func adoptingAutomaticPlacement(profile: GameRuntimeRecipe, plan: GameControlPlan?) -> Self {
        var value = rebuilt(profile: profile, plan: plan)
        var keys = Set(value.elements.compactMap(\.key))
        for element in elements where element.kind == .button {
            guard let key = element.key, !keys.contains(key) else { continue }
            var kept = element
            kept.id = .stableControlID("button.kept.\(key.rawValue)")
            kept.slot = .extra
            value.elements.append(kept)
            keys.insert(key)
        }
        return value.arrangedForNominalScreen()
    }

    /// Each certified game's hand-written button set (and the generic sets
    /// used until the game's own code has been read).
    static func handPickedPreset(
        for profile: GameRuntimeRecipe,
        variant: IOSControlLayoutVariant,
        includeHostTurbo: Bool = false
    ) -> Self {
        let movementSize = variant.isPad ? 176.0 : 150.0
        let actionSize = variant.isPad ? 68.0 : 58.0
        let compactSize = variant.isPad ? 58.0 : 50.0
        var elements = [
            IOSControlElement(
                kind: .directionalPad,
                label: "Cruceta",
                center: .init(x: 0.17, y: 0.68),
                size: movementSize,
                opacity: 0.68
            ),
            IOSControlElement(
                id: .stableControlID("button.ok"),
                kind: .button,
                label: "OK",
                key: profile.isGameMaker8 ? .z : .returnKey,
                center: .init(x: 0.89, y: 0.76),
                size: actionSize,
                opacity: 0.86,
                slot: .center
            ),
            IOSControlElement(
                id: .stableControlID("button.back"),
                kind: .button,
                label: "Atrás",
                key: profile.isGameMaker8 ? .x : .escape,
                center: .init(x: 0.78, y: 0.82),
                size: actionSize - 6,
                opacity: 0.72,
                slot: .ring
            ),
        ]

        // Buttons drawn small or along the top edge were the rarely used
        // ones: they go to the rows above the circle.
        func addButton(
            _ label: String,
            key: IOSInputKey,
            x: Double,
            y: Double,
            size: Double? = nil,
            opacity: Double = 0.76,
            slot: GameControlPlan.Slot? = nil
        ) {
            elements.append(IOSControlElement(
                id: .stableControlID("button.\(key.rawValue)"),
                kind: .button,
                label: label,
                key: key,
                center: .init(x: x, y: y),
                size: size ?? compactSize,
                opacity: opacity,
                slot: slot ?? ((size ?? compactSize) <= 44 || y < 0.2 ? .extra : .ring)
            ))
        }

        func addPages() {
            addButton("L/Q", key: .q, x: 0.79, y: 0.16)
            addButton("R/W", key: .w, x: 0.93, y: 0.16)
        }

        func addClassicEssentialsActions() {
            addButton("Correr", key: .shift, x: 0.72, y: 0.62, size: compactSize + 4)
            addButton("Objeto", key: .f5, x: 0.70, y: 0.39, size: compactSize + 4)
            addPages()
        }

        // These sets come from each shipped project's input scripts, help
        // artwork and mkxp.json. Keeping the switch exhaustive makes a newly
        // certified game define its playable touch surface deliberately.
        switch profile.knownProfile {
        case .pokemonZ, .pokemonIberia, .pokemonTitan,
             .pokemonAfricanvs, .pokemonUranium, .pokemonReminiscencia:
            addClassicEssentialsActions()
        case .pokemonAnil:
            addButton("A", key: .a, x: 0.79, y: 0.59)
            addButton("S", key: .s, x: 0.88, y: 0.48)
            addButton("D", key: .d, x: 0.95, y: 0.58)
            addPages()
        case .pokemonOpalo:
            addClassicEssentialsActions()
            addButton("A", key: .a, x: 0.79, y: 0.52)
            addButton("S", key: .s, x: 0.87, y: 0.42)
            addButton("D", key: .d, x: 0.95, y: 0.52)
        case .pokemonRejuvenation:
            addButton("Correr", key: .shift, x: 0.72, y: 0.63, size: compactSize + 4)
            addButton("A", key: .a, x: 0.79, y: 0.54)
            addButton("S", key: .s, x: 0.88, y: 0.44)
            addButton("D", key: .d, x: 0.95, y: 0.54)
            addButton("Velocidad del juego", key: .tab, x: 0.70, y: 0.43, size: compactSize + 4, slot: .extra)
            addPages()
        case .pokemonNova:
            addButton("Acción", key: .z, x: 0.72, y: 0.62, size: compactSize + 4)
            addButton("Anterior", key: .a, x: 0.80, y: 0.52)
            addButton("Siguiente", key: .s, x: 0.89, y: 0.43)
        case .pokemonRelict:
            addButton("Correr", key: .shift, x: 0.70, y: 0.63, size: compactSize + 4)
            addButton("A", key: .a, x: 0.78, y: 0.54)
            addButton("S", key: .s, x: 0.87, y: 0.44)
            addButton("D", key: .d, x: 0.95, y: 0.54)
            addPages()
            addButton("Turbo", key: .alt, x: 0.69, y: 0.40, size: compactSize, slot: .extra)
        case nil where profile.isGameMaker8:
            // GameMaker fangames read the keyboard directly: Z/X are the usual
            // accept/cancel pair, Enter and Space open menus (or jump) and C/V
            // are secondary actions. Escape is often "quit game", so it is not
            // on screen; the keyboard button reaches every other key.
            addButton("Enter", key: .returnKey, x: 0.72, y: 0.62, size: compactSize + 4)
            addButton("Espacio", key: .space, x: 0.83, y: 0.56, size: compactSize + 4)
            addButton("C", key: .c, x: 0.79, y: 0.16)
            addButton("V", key: .v, x: 0.93, y: 0.16)
        case nil:
            // Games prepared automatically are mostly Pokémon Essentials
            // fangames: Shift runs and F5 uses the registered item, the same
            // surface as the classic certified Essentials games. Plain RPG
            // Maker games use Shift to dash too; every button stays editable.
            addClassicEssentialsActions()
        case .pokemonRealidea:
            addButton("Correr", key: .shift, x: 0.70, y: 0.63, size: compactSize + 4)
            addButton("A", key: .a, x: 0.78, y: 0.54)
            addButton("S", key: .s, x: 0.87, y: 0.44)
            addButton("D", key: .d, x: 0.95, y: 0.54)
            addPages()
            // Non-pausing secondary strip used by the phone, Morse and view
            // systems. Advanced keys remain normal editable controls too.
            addButton("M", key: .m, x: 0.42, y: 0.91, size: 44)
            addButton("F", key: .f, x: 0.50, y: 0.91, size: 44)
            addButton("V", key: .v, x: 0.58, y: 0.91, size: 44)
            addButton("Ctrl", key: .control, x: 0.37, y: 0.12, size: 44)
            addButton("Alt", key: .alt, x: 0.44, y: 0.12, size: 44)
            addButton("F5", key: .f5, x: 0.51, y: 0.12, size: 44)
            addButton("F6", key: .f6, x: 0.58, y: 0.12, size: 44)
            addButton("F7", key: .f7, x: 0.65, y: 0.12, size: 44)
            addButton("−", key: .numpadMinus, x: 0.30, y: 0.12, size: 44)
            addButton("+", key: .numpadPlus, x: 0.72, y: 0.12, size: 44)
        }
        elements[0].id = .stableControlID("movement.pad")
        if includeHostTurbo { elements.append(hostTurboElement(variant: variant)) }
        return Self(
            schemaVersion: currentSchemaVersion,
            appliedPresetRevision: GameInputPreset.preset(forRecipe: profile).revision,
            variant: variant,
            usesEightWayMovement: true,
            movementMode: .directionalPad,
            elements: elements,
            arrangement: .automatic
        ).arrangedForNominalScreen()
    }

    var visibleElements: [IOSControlElement] {
        elements.filter { element in
            switch element.kind {
            case .button, .hostTurbo, .hostKeyboard, .hostMagnifier:
                return true
            case .joystick:
                return movementMode == .joystick || movementMode == .both
            case .directionalPad:
                return movementMode == .directionalPad || movementMode == .both
            }
        }
    }

    mutating func setMovementMode(_ mode: IOSMovementControlMode) {
        self = normalized()
        let template = elements.first {
            $0.kind == .joystick || $0.kind == .directionalPad
        } ?? IOSControlElement(
            kind: .joystick,
            label: "Movimiento",
            center: .init(x: 0.17, y: 0.68),
            size: 150,
            opacity: 0.68
        )

        if (mode == .joystick || mode == .both),
           !elements.contains(where: { $0.kind == .joystick }) {
            elements.append(IOSControlElement(
                id: .stableControlID("movement.joystick"),
                kind: .joystick,
                label: "Movimiento",
                center: template.center,
                size: template.size,
                opacity: template.opacity
            ))
        }
        if (mode == .directionalPad || mode == .both),
           !elements.contains(where: { $0.kind == .directionalPad }) {
            let center = mode == .both
                ? IOSNormalizedPoint(x: min(template.center.x + 0.2, 0.48), y: template.center.y)
                : template.center
            elements.append(IOSControlElement(
                id: .stableControlID("movement.pad"),
                kind: .directionalPad,
                label: "Cruceta",
                center: center,
                size: template.size,
                opacity: template.opacity
            ))
        }
        movementMode = mode
        self = normalized()
    }

    func normalized() -> Self {
        var value = self
        value.schemaVersion = Self.currentSchemaVersion
        var foundJoystick = false
        var foundPad = false
        var foundHostTurbo = false
        var hostButtons: [IOSControlElement] = []
        value.elements = elements.compactMap { element in
            var normalizedElement = element
            normalizedElement.center = normalizedElement.center.clamped(for: variant)
            normalizedElement.size = min(max(normalizedElement.size, 44), 220)
            normalizedElement.opacity = min(max(normalizedElement.opacity, 0.25), 1)
            if !normalizedElement.latches { normalizedElement.buttonMode = nil }
            switch normalizedElement.kind {
            case .button:
                return normalizedElement
            case .hostTurbo:
                guard !foundHostTurbo else { return nil }
                foundHostTurbo = true
                normalizedElement.key = nil
                return normalizedElement
            case .hostKeyboard, .hostMagnifier:
                guard !hostButtons.contains(where: { $0.kind == normalizedElement.kind }) else { return nil }
                normalizedElement.key = nil
                if normalizedElement.followsFGplay == true {
                    let factory = Self.hostButton(normalizedElement.kind)
                    (normalizedElement.center, normalizedElement.size) = (factory.center, factory.size)
                }
                hostButtons.append(normalizedElement)
                return nil
            case .joystick:
                guard !foundJoystick else { return nil }
                foundJoystick = true
                return normalizedElement
            case .directionalPad:
                guard !foundPad else { return nil }
                foundPad = true
                return normalizedElement
            }
        }

        let needsJoystick = value.movementMode == .joystick || value.movementMode == .both
        let needsPad = value.movementMode == .directionalPad || value.movementMode == .both
        let template = value.elements.first {
            $0.kind == .joystick || $0.kind == .directionalPad
        }
        if needsJoystick && !foundJoystick {
            value.elements.append(Self.movementElement(
                kind: .joystick,
                template: template
            ))
        }
        if needsPad && !foundPad {
            value.elements.append(Self.movementElement(
                kind: .directionalPad,
                template: template
            ))
        }
        // Always last and in the same order, as they are read from the file.
        value.elements += hostButtons.sorted { $0.kind == .hostKeyboard && $1.kind != .hostKeyboard }
        return value
    }

    func has(_ kind: IOSControlElementKind) -> Bool { elements.contains { $0.kind == kind } }

    mutating func setHostButton(_ kind: IOSControlElementKind, visible: Bool) {
        if !visible {
            elements.removeAll { $0.kind == kind }
        } else if !has(kind) {
            elements.append(Self.hostButton(kind))
        }
    }

    /// FGplay's keyboard or magnifier button as it comes: the size of Pausa,
    /// wherever FGplay puts it.
    static func hostButton(_ kind: IOSControlElementKind) -> IOSControlElement {
        let isKeyboard = kind == .hostKeyboard
        var element = IOSControlElement(
            id: .stableControlID(isKeyboard ? "host.keyboard" : "host.magnifier"), kind: kind,
            label: isKeyboard ? "Teclado" : "Lupa", center: .init(x: 0.5, y: 0.5),
            size: IOSControlArranger.systemButton, opacity: 1)
        element.followsFGplay = true
        return element
    }

    var hasHostTurbo: Bool { elements.contains { $0.kind == .hostTurbo } }

    mutating func setHostTurboVisible(_ visible: Bool) {
        if visible && !hasHostTurbo {
            elements.append(Self.hostTurboElement(variant: variant))
        } else if !visible {
            elements.removeAll { $0.kind == .hostTurbo }
        }
    }

    /// The app's own fast-forward button ("Avance rápido"). The stored kind
    /// keeps its original name so saved layouts load unchanged.
    static func hostTurboElement(variant: IOSControlLayoutVariant) -> IOSControlElement {
        IOSControlElement(id: .stableControlID("host.fastForward"), kind: .hostTurbo, label: "Avance rápido",
                          iconName: "forward.fill",
                          center: .init(x: 0.58, y: 0.30),
                          size: variant.isPad ? 68 : 58, opacity: 0.82)
    }

    static func migratedFromV1(_ legacy: Self) -> Self {
        let joysticks = legacy.elements.filter { $0.kind == .joystick }
        let pads = legacy.elements.filter { $0.kind == .directionalPad }
        let buttons = legacy.elements.filter { $0.kind == .button }
        let isUnambiguousPad = joysticks.isEmpty && pads.count == 1
        let mode: IOSMovementControlMode = isUnambiguousPad ? .directionalPad : .joystick
        var movement: IOSControlElement? = isUnambiguousPad
            ? pads.first
            : (joysticks.first ?? pads.first)
        if movement == nil {
            movement = movementElement(kind: .joystick, template: nil)
        }
        if mode == .joystick { movement?.kind = .joystick; movement?.label = "Movimiento" }
        if mode == .directionalPad { movement?.kind = .directionalPad; movement?.label = "Cruceta" }
        return Self(
            schemaVersion: currentSchemaVersion,
            appliedPresetRevision: legacy.appliedPresetRevision,
            variant: legacy.variant,
            usesEightWayMovement: legacy.usesEightWayMovement,
            movementMode: mode,
            elements: buttons + [movement].compactMap { $0 }
        ).normalized()
    }

    /// Schema 2 shipped one universal A/S/D/Q/W button set. Replace it only
    /// when every visible property still matches that factory layout; a moved,
    /// renamed or otherwise edited button surface remains entirely untouched.
    func migratedFromV2(
        profile: GameRuntimeRecipe,
        variant: IOSControlLayoutVariant
    ) -> (layout: Self, didInstallRecommendedButtons: Bool) {
        guard matchesLegacyUniversalButtons(variant: variant) else {
            var preserved = normalized()
            preserved.variant = variant
            return (preserved, false)
        }

        let recommended = Self.preset(for: profile, variant: variant)
        let movement = elements.filter { $0.kind != .button }
        let buttons = recommended.elements.filter { $0.kind == .button }
        return (
            Self(
                schemaVersion: Self.currentSchemaVersion,
                appliedPresetRevision: recommended.appliedPresetRevision,
                variant: variant,
                usesEightWayMovement: usesEightWayMovement,
                movementMode: movementMode,
                elements: movement + buttons
            ).normalized(),
            true
        )
    }

    private func matchesLegacyUniversalButtons(
        variant: IOSControlLayoutVariant
    ) -> Bool {
        let actual = elements.filter { $0.kind == .button }
        let expected = Self.legacyUniversalButtons(variant: variant)
        guard actual.count == expected.count else { return false }
        return zip(actual, expected).allSatisfy { lhs, rhs in
            lhs.kind == rhs.kind
                && lhs.label == rhs.label
                && lhs.iconName == rhs.iconName
                && lhs.key == rhs.key
                && lhs.center == rhs.center
                && lhs.size == rhs.size
                && lhs.opacity == rhs.opacity
        }
    }

    private static func legacyUniversalButtons(
        variant: IOSControlLayoutVariant
    ) -> [IOSControlElement] {
        let actionSize = variant.isPad ? 68.0 : 58.0
        let compactSize = variant.isPad ? 58.0 : 50.0
        return [
            IOSControlElement(
                kind: .button, label: "OK", key: .returnKey,
                center: .init(x: 0.89, y: 0.76), size: actionSize, opacity: 0.86
            ),
            IOSControlElement(
                kind: .button, label: "Atrás", key: .escape,
                center: .init(x: 0.78, y: 0.82), size: actionSize - 6, opacity: 0.72
            ),
            IOSControlElement(
                kind: .button, label: "A", key: .a,
                center: .init(x: 0.79, y: 0.61), size: compactSize
            ),
            IOSControlElement(
                kind: .button, label: "S", key: .s,
                center: .init(x: 0.88, y: 0.53), size: compactSize
            ),
            IOSControlElement(
                kind: .button, label: "D", key: .d,
                center: .init(x: 0.94, y: 0.63), size: compactSize
            ),
            IOSControlElement(
                kind: .button, label: "L/Q", key: .q,
                center: .init(x: 0.79, y: 0.16), size: compactSize
            ),
            IOSControlElement(
                kind: .button, label: "R/W", key: .w,
                center: .init(x: 0.93, y: 0.16), size: compactSize
            ),
        ]
    }

    private static func legacyMovementMode(
        elements: [IOSControlElement]
    ) -> IOSMovementControlMode {
        let joystickCount = elements.count(where: { $0.kind == .joystick })
        let padCount = elements.count(where: { $0.kind == .directionalPad })
        if joystickCount == 0 && padCount == 1 { return .directionalPad }
        if joystickCount == 1 && padCount == 1 { return .both }
        return .joystick
    }

    private static func movementElement(
        kind: IOSControlElementKind,
        template: IOSControlElement?
    ) -> IOSControlElement {
        IOSControlElement(
            id: .stableControlID(kind == .joystick ? "movement.joystick" : "movement.pad"),
            kind: kind,
            label: kind == .joystick ? "Movimiento" : "Cruceta",
            center: template?.center ?? .init(x: 0.17, y: 0.68),
            size: template?.size ?? 150,
            opacity: template?.opacity ?? 0.68
        )
    }
}

@MainActor
final class IOSControlLayoutStore: ObservableObject {
    @Published private(set) var layout: IOSControlLayout
    @Published private(set) var lastErrorMessage: String?
    /// What FGplay read from the game's code; nil until it has been read.
    @Published private(set) var controlPlan: GameControlPlan?

    let gameID: UUID
    let profile: GameRuntimeRecipe
    @Published private(set) var variant: IOSControlLayoutVariant

    private let rootURL: URL
    private let legacyTurboEnabled: Bool
    private let defaults: UserDefaults
    private var invalidStoredLayoutURL: URL?

    init(
        gameID: UUID,
        profile: GameRuntimeRecipe,
        variant: IOSControlLayoutVariant = .current,
        rootURL: URL? = nil,
        legacyTurboEnabled: Bool = false,
        plan: GameControlPlan? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.defaults = defaults
        self.gameID = gameID
        self.profile = profile
        self.variant = variant
        self.legacyTurboEnabled = legacyTurboEnabled
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        self.rootURL = rootURL ?? applicationSupport
            .appendingPathComponent("ControlLayouts", isDirectory: true)
            .appendingPathComponent(gameID.uuidString.lowercased(), isDirectory: true)
        let plan = plan ?? Self.loadCachedPlan(rootURL: self.rootURL)
        controlPlan = plan

        let loaded = Self.loadLayout(
            profile: profile,
            rootURL: self.rootURL,
            variant: variant,
            legacyTurboEnabled: legacyTurboEnabled,
            plan: plan
        )
        layout = Self.showingOwnButtonsByDefault(loaded.layout, rootURL: self.rootURL, defaults: defaults)
        invalidStoredLayoutURL = loaded.invalidURL
        lastErrorMessage = loaded.errorMessage
    }

    func switchVariant(to newVariant: IOSControlLayoutVariant) {
        guard newVariant != variant else { return }
        variant = newVariant
        let loaded = Self.loadLayout(
            profile: profile,
            rootURL: rootURL,
            variant: newVariant,
            legacyTurboEnabled: legacyTurboEnabled,
            plan: controlPlan
        )
        layout = Self.showingOwnButtonsByDefault(loaded.layout, rootURL: rootURL, defaults: defaults)
        invalidStoredLayoutURL = loaded.invalidURL
        lastErrorMessage = loaded.errorMessage
    }

    // MARK: Fast-forward button

    /// Layout variant → whether the player shows FGplay's fast-forward button.
    private static let fastForwardChoiceFileName = "fast-forward-button.json"

    /// Whether the player chose to show the fast-forward button in this game
    /// and screen variant; nil while they have not touched it.
    static func fastForwardChoice(rootURL: URL, variant: IOSControlLayoutVariant) -> Bool? {
        fastForwardChoices(rootURL: rootURL)[variant.rawValue]
    }

    private static func fastForwardChoices(rootURL: URL) -> [String: Bool] {
        guard let data = try? Data(contentsOf: rootURL.appendingPathComponent(fastForwardChoiceFileName)) else {
            return [:]
        }
        return (try? JSONDecoder().decode([String: Bool].self, from: data)) ?? [:]
    }

    private func recordFastForwardChoice(_ visible: Bool) {
        var choices = Self.fastForwardChoices(rootURL: rootURL)
        choices[variant.rawValue] = visible
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(choices) else { return }
        try? IOSStorageCoordinator.writeIfChanged(data, to: rootURL.appendingPathComponent(Self.fastForwardChoiceFileName))
    }

    /// FGplay's fast-forward button is on screen (at the ×2 the setting
    /// starts at) unless the player hid it in this screen variant.
    static func showingFastForwardByDefault(_ layout: IOSControlLayout, rootURL: URL) -> IOSControlLayout {
        let choice = ([layout.variant] + layout.variant.relatives).lazy
            .compactMap { fastForwardChoice(rootURL: rootURL, variant: $0) }.first
        guard !layout.hasHostTurbo, choice != false else {
            return layout
        }
        var value = layout
        value.setHostTurboVisible(true)
        return value
    }

    // MARK: Keyboard and magnifier buttons

    /// Button → layout variant → whether the player shows it.
    private static let hostButtonsFileName = "host-buttons.json"

    /// Whether the player chose to show this button in this game and screen
    /// variant; nil while they have not touched it.
    static func hostButtonChoice(_ kind: IOSControlElementKind, rootURL: URL, variant: IOSControlLayoutVariant) -> Bool? {
        hostButtonChoices(rootURL: rootURL)[kind.rawValue]?[variant.rawValue]
    }

    private static func hostButtonChoices(rootURL: URL) -> [String: [String: Bool]] {
        guard let data = try? Data(contentsOf: rootURL.appendingPathComponent(hostButtonsFileName)) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: Bool]].self, from: data)) ?? [:]
    }

    private func recordHostButtonChoice(_ kind: IOSControlElementKind, visible: Bool) {
        var choices = Self.hostButtonChoices(rootURL: rootURL)
        choices[kind.rawValue, default: [:]][variant.rawValue] = visible
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(choices) else { return }
        try? IOSStorageCoordinator.writeIfChanged(data, to: rootURL.appendingPathComponent(Self.hostButtonsFileName))
    }

    /// Fast-forward, keyboard and magnifier are on screen unless the player
    /// took them away here. The magnifier's switch used to be one for every
    /// game: whoever turned it off then still has it off.
    static func showingOwnButtonsByDefault(_ layout: IOSControlLayout, rootURL: URL,
                                           defaults: UserDefaults = .standard) -> IOSControlLayout {
        var value = showingFastForwardByDefault(layout, rootURL: rootURL)
        for kind in IOSControlElementKind.hostButtons where !value.has(kind) {
            let choice = ([layout.variant] + layout.variant.relatives).lazy
                .compactMap { hostButtonChoice(kind, rootURL: rootURL, variant: $0) }.first
            let before = kind == .hostMagnifier
                ? defaults.object(forKey: IOSMagnifierPreferenceKey.showsButton) as? Bool : nil
            value.setHostButton(kind, visible: choice ?? before ?? true)
        }
        return value
    }

    func setHostButton(_ kind: IOSControlElementKind, visible: Bool) throws {
        recordHostButtonChoice(kind, visible: visible)
        var updated = layout
        updated.setHostButton(kind, visible: visible)
        try save(updated)
    }

    // MARK: Control plan

    private static let planFileName = "control-plan.json"

    static func loadCachedPlan(rootURL: URL) -> GameControlPlan? {
        guard let data = try? Data(contentsOf: rootURL.appendingPathComponent(planFileName)),
              let plan = try? JSONDecoder().decode(GameControlPlan.self, from: data),
              plan.rulesRevision == GameControlPlan.rulesRevision else { return nil }
        return plan
    }

    /// The plan read from the game. An automatic layout picks it up at once;
    /// a layout the player arranged keeps its buttons.
    func applyAnalyzedPlan(_ plan: GameControlPlan) {
        guard plan != controlPlan else { return }
        controlPlan = plan
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(plan) {
            try? IOSStorageCoordinator.writeIfChanged(data, to: rootURL.appendingPathComponent(Self.planFileName))
        }
        guard layout.arrangement == .automatic else { return }
        layout = layout.rebuilt(profile: profile, plan: plan)
    }

    /// Every layout saved before automatic placement (no `arrangement` in its
    /// file) moves onto it once; the file as it was is kept beside it.
    private static func loadLayout(
        profile: GameRuntimeRecipe,
        rootURL: URL,
        variant: IOSControlLayoutVariant,
        legacyTurboEnabled: Bool = false,
        plan: GameControlPlan? = nil
    ) -> (layout: IOSControlLayout, invalidURL: URL?, errorMessage: String?) {
        let url = layoutURL(in: rootURL, variant: variant)
        let original = try? Data(contentsOf: url)
        if original == nil, let borrowed = layoutFromRelatives(profile: profile, rootURL: rootURL, variant: variant,
                                                               legacyTurboEnabled: legacyTurboEnabled, plan: plan) {
            return (borrowed, nil, nil)
        }
        let result = loadStoredLayout(profile: profile, rootURL: rootURL, variant: variant,
                                      legacyTurboEnabled: legacyTurboEnabled, plan: plan)
        guard let original, result.invalidURL == nil,
              let fields = try? JSONSerialization.jsonObject(with: original) as? [String: Any],
              fields["arrangement"] == nil else {
            return result
        }
        let backupURL = rootURL.appendingPathComponent("\(variant.rawValue).pre-automatic-backup.json")
        if !FileManager.default.fileExists(atPath: backupURL.path) {
            try? original.write(to: backupURL, options: .atomic)
        }
        var adopted = result.layout.adoptingAutomaticPlacement(profile: profile, plan: plan)
        adopted.variant = variant
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(adopted) {
            try? IOSStorageCoordinator.writeIfChanged(data, to: url)
        }
        return (adopted, nil, result.errorMessage)
    }

    /// A posture without a layout of its own starts from what the player did
    /// in the closest one. Nothing is saved until they change something here.
    private static func layoutFromRelatives(
        profile: GameRuntimeRecipe,
        rootURL: URL,
        variant: IOSControlLayoutVariant,
        legacyTurboEnabled: Bool,
        plan: GameControlPlan?
    ) -> IOSControlLayout? {
        for relative in variant.relatives where FileManager.default.fileExists(atPath: layoutURL(in: rootURL, variant: relative).path) {
            let loaded = loadLayout(profile: profile, rootURL: rootURL, variant: relative,
                                    legacyTurboEnabled: legacyTurboEnabled, plan: plan)
            guard loaded.invalidURL == nil else { continue }
            var layout = loaded.layout
            layout.variant = variant
            if layout.arrangement == .automatic { return layout.rebuilt(profile: profile, plan: plan) }
            if variant.sharesScreen(with: relative) { return layout.clearOfHinge(for: variant) }
            return layout.placed(for: variant, preset: .preset(for: profile, variant: variant, plan: plan))
        }
        return nil
    }

    private static func loadStoredLayout(
        profile: GameRuntimeRecipe,
        rootURL: URL,
        variant: IOSControlLayoutVariant,
        legacyTurboEnabled: Bool = false,
        plan: GameControlPlan? = nil
    ) -> (layout: IOSControlLayout, invalidURL: URL?, errorMessage: String?) {
        let preset = IOSControlLayout.preset(for: profile, variant: variant,
                                            includeHostTurbo: legacyTurboEnabled, plan: plan)
        let url = layoutURL(in: rootURL, variant: variant)
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(IOSControlLayout.self, from: data)
            if decoded.schemaVersion == 1 {
                let backupURL = rootURL.appendingPathComponent(
                    "\(variant.rawValue).v1-backup.json",
                    isDirectory: false
                )
                if !FileManager.default.fileExists(atPath: backupURL.path) {
                    try FileManager.default.copyItem(at: url, to: backupURL)
                }
                var migrated = IOSControlLayout.migratedFromV1(decoded)
                migrated.variant = variant
                if legacyTurboEnabled { migrated.setHostTurboVisible(true) }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try IOSStorageCoordinator.writeIfChanged(encoder.encode(migrated), to: url)
                return (
                    migrated,
                    nil,
                    "Se ha reparado el diseño anterior de controles y se ha conservado una copia de seguridad."
                )
            }
            if decoded.schemaVersion == 2 {
                let backupURL = rootURL.appendingPathComponent(
                    "\(variant.rawValue).v2-backup.json",
                    isDirectory: false
                )
                if !FileManager.default.fileExists(atPath: backupURL.path) {
                    try FileManager.default.copyItem(at: url, to: backupURL)
                }
                var migration = decoded.migratedFromV2(
                    profile: profile,
                    variant: variant
                )
                if legacyTurboEnabled { migration.layout.setHostTurboVisible(true) }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try IOSStorageCoordinator.writeIfChanged(
                    encoder.encode(migration.layout),
                    to: url
                )
                let message = migration.didInstallRecommendedButtons
                    ? "Se han instalado los botones recomendados para este juego; el diseño anterior se conserva como copia de seguridad."
                    : "Se ha actualizado el diseño personalizado sin cambiar sus botones; se conserva una copia de seguridad."
                return (migration.layout, nil, message)
            }
            if decoded.schemaVersion == 3 || decoded.schemaVersion == 4 {
                let backupURL = rootURL.appendingPathComponent(
                    "\(variant.rawValue).v\(decoded.schemaVersion)-backup.json",
                    isDirectory: false
                )
                if !FileManager.default.fileExists(atPath: backupURL.path) {
                    try FileManager.default.copyItem(at: url, to: backupURL)
                }
                var migrated = decoded.normalized()
                migrated.variant = variant
                if legacyTurboEnabled { migrated.setHostTurboVisible(true) }
                // Preserve every existing game key and its custom geometry.
                // The old app-owned Turbo becomes an ordinary editable control
                // only for games where the user had enabled it already.
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try IOSStorageCoordinator.writeIfChanged(encoder.encode(migrated), to: url)
                return (
                    migrated,
                    nil,
                    "Se ha actualizado el formato del diseño sin cambiar tus botones; se conserva una copia de seguridad."
                )
            }
            guard decoded.schemaVersion == IOSControlLayout.currentSchemaVersion else {
                throw CocoaError(.coderReadCorrupt)
            }
            var normalized = decoded.normalized()
            normalized.variant = variant
            // FGplay owns an automatic layout's buttons: rebuild them from the
            // current plan, keeping only the player's movement and
            // fast-forward choices.
            if normalized.arrangement == .automatic {
                return (normalized.rebuilt(profile: profile, plan: plan), nil, nil)
            }
            return (normalized, nil, nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return (preset, nil, nil)
        } catch {
            return (
                preset,
                url,
                "El diseño guardado no se ha podido leer. Se ha cargado el preset sin borrar el archivo anterior."
            )
        }
    }

    /// Saves a layout. Adding, removing or relabelling buttons in an
    /// automatic layout makes it the player's own (custom).
    func save(_ newLayout: IOSControlLayout) throws {
        if newLayout.hasHostTurbo != layout.hasHostTurbo { recordFastForwardChoice(newLayout.hasHostTurbo) }
        for kind in IOSControlElementKind.hostButtons where newLayout.has(kind) != layout.has(kind) {
            recordHostButtonChoice(kind, visible: newLayout.has(kind))
        }
        var value = newLayout
        if value.arrangement == .automatic,
           Self.buttonSignature(value) != Self.buttonSignature(layout) {
            value.arrangement = .custom
        }
        if value.isPlacedByFGplay, Self.hasMoved(value, since: layout) { value.isPlacedByFGplay = false }
        try persist(value)
    }

    /// Whether the player moved or resized a control. One added or taken away
    /// moves nothing, and neither does another way to walk, which only makes
    /// room for its controls.
    private static func hasMoved(_ new: IOSControlLayout, since old: IOSControlLayout) -> Bool {
        // Both as they would be saved, so that tidying up is not a move.
        var old = old.normalized()
        let new = new.normalized()
        if old.movementMode != new.movementMode { old.setMovementMode(new.movementMode) }
        let before = Dictionary(old.elements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return new.elements.contains { element in
            element.followsFGplay != true && before[element.id].map { $0.center != element.center || $0.frameSize != element.frameSize } ?? false
        }
    }

    /// Saves what was edited for several screens, each in its own file.
    func save(_ edited: [IOSControlLayoutVariant: IOSControlLayout]) throws {
        let current = variant
        defer { switchVariant(to: current) }
        for variant in IOSControlLayoutVariant.allCases {
            guard let layout = edited[variant] else { continue }
            switchVariant(to: variant)
            try save(layout)
        }
    }

    /// What makes a layout the player's: its buttons, and a fast-forward
    /// button they renamed or re-iconed (showing or hiding it does not).
    private static func buttonSignature(_ layout: IOSControlLayout) -> [String] {
        let factory = IOSControlLayout.hostTurboElement(variant: layout.variant)
        return layout.elements.compactMap { element in
            switch element.kind {
            case .button:
                return "\(element.id.uuidString)|\(element.key?.rawValue ?? "-")|\(element.label)"
            case .hostTurbo where element.label != factory.label || element.iconName != factory.iconName:
                return "turbo|\(element.label)|\(element.iconName ?? "-")"
            default:
                return nil
            }
        }
    }

    private func persist(_ newLayout: IOSControlLayout) throws {
        let url = Self.layoutURL(in: rootURL, variant: variant)
        var didPreserveInvalidLayout = false
        if invalidStoredLayoutURL == url, FileManager.default.fileExists(atPath: url.path) {
            let preserved = rootURL.appendingPathComponent(
                "\(variant.rawValue).invalid-\(Int(Date().timeIntervalSince1970)).json"
            )
            try FileManager.default.moveItem(at: url, to: preserved)
            invalidStoredLayoutURL = nil
            didPreserveInvalidLayout = true
        }
        var normalized = newLayout.normalized()
        normalized.variant = variant
        if normalized == layout || (layout.isPlacedByFGplay && normalized == layout.normalized()), !didPreserveInvalidLayout {
            lastErrorMessage = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try IOSStorageCoordinator.writeIfChanged(encoder.encode(normalized), to: url)
        layout = normalized
        lastErrorMessage = nil
    }

    func setHostTurboVisible(_ visible: Bool) throws {
        recordFastForwardChoice(visible)
        var updated = layout
        updated.setHostTurboVisible(visible)
        try save(updated)
    }

    /// Back to FGplay's automatic layout from the game's plan. Buttons the
    /// player switched to toggle stay so.
    func reset() throws {
        try persist(IOSControlLayout.preset(for: profile, variant: variant, includeHostTurbo: layout.hasHostTurbo,
                                            plan: controlPlan).keepingButtonModes(of: layout).showingHostButtons(of: layout))
    }

    func storedLayout(for sourceVariant: IOSControlLayoutVariant) -> IOSControlLayout? {
        let loaded = Self.loadLayout(
            profile: profile,
            rootURL: rootURL,
            variant: sourceVariant,
            legacyTurboEnabled: legacyTurboEnabled,
            plan: controlPlan
        )
        guard loaded.invalidURL == nil else { return nil }
        var value = Self.showingOwnButtonsByDefault(loaded.layout, rootURL: rootURL, defaults: defaults)
        value.variant = variant
        value.isPlacedByFGplay = false
        return value
    }

    /// The other screens the player can copy buttons from: those of this
    /// device and any they arranged before.
    var otherVariants: [IOSControlLayoutVariant] {
        IOSControlLayoutVariant.allCases.filter { other in
            guard other != variant else { return false }
            return !other.isOpen || variant.isOpen
                || FileManager.default.fileExists(atPath: Self.layoutURL(in: rootURL, variant: other).path)
        }
    }

    private static func layoutURL(
        in rootURL: URL,
        variant: IOSControlLayoutVariant
    ) -> URL {
        rootURL.appendingPathComponent("\(variant.rawValue).json")
    }
}

struct IOSGameControlOverlay: View {
    @ObservedObject var router: IOSVirtualInputRouter
    @ObservedObject var layoutStore: IOSControlLayoutStore
    let isExiting: Bool
    let isInputEnabled: Bool
    /// A menu is over the game or the app is not in front: whatever a finger
    /// was holding goes up, and touches wait until the game goes on.
    var isPaused = false
    let fastForwardSpeed: IOSFastForwardSpeed
    let fastForwardButtonMode: IOSButtonMode
    let isFastForwardActive: Bool
    let isFastForwardAvailable: Bool
    let onFastForwardPressedChanged: (Bool) -> Void
    let onFastForwardToggle: () -> Void
    let onClose: () -> Void
    /// The keyboard and magnifier buttons.
    var isKeyboardOn = false
    var onKeyboard: () -> Void = {}
    var isMagnifierOn = false
    var onMagnifier: () -> Void = {}
    var reservedFrames: [CGRect] = []
    /// A connected controller takes over: the game's buttons step aside and
    /// only the console's own remain.
    var hidesGameControls = false
    /// Reports where each control sits so the game view underneath yields
    /// its touches there (see IOSGameSurfaceHandle.setControlRegion).
    var reportControlRegion: (String, CGRect?) -> Void = { _, _ in }
    /// The game's resolution and whether its image is kept clear: an
    /// automatic layout is arranged around it.
    var gameSize = CGSize(width: 640, height: 480)
    var keepsGameClear = false
    /// Where the camera housing sits on a landscape iPhone.
    var sensorHousing: IOSSensorHousingSide = .none

    /// The console around the game; nil with another kind of edges.
    var console: IOSConsoleLook?
    /// Before the game draws there is nothing to pause: the button leaves.
    var isGameRunning = true

    /// Over the game, the console's own buttons fade after a few idle
    /// seconds; any use brings them back.
    @State private var systemActivity = 0
    @State private var areSystemButtonsDimmed = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.fgScreenShape) private var screenShape

    var body: some View {
        GeometryReader { container in
            // The controls use the whole screen, the notch and home-indicator
            // strips included: they are fine to touch and keep the image big.
            // A layer that ignores the safe area reads no insets, so they are
            // measured from the player's (safe) container.
            let unsafeStrips = IOSControlArrangementContext.screenInsets(of: container)
            GeometryReader { screen in
                let scene = IOSControlScene.make(
                    layout: layoutStore.layout,
                    context: IOSControlArrangementContext(
                        container: screen.size,
                        safeArea: unsafeStrips,
                        gameSize: gameSize,
                        keepsGameClear: keepsGameClear,
                        isPad: UIDevice.current.userInterfaceIdiom == .pad,
                        sensorHousing: sensorHousing,
                        framesGame: console != nil,
                        shape: screenShape
                    ),
                    pauseName: pauseName,
                    fastForwardName: fastForwardSpeed.title,
                    hidesGameControls: hidesGameControls
                )
                ZStack {
                    ZStack {
                        ForEach(scene.elements) { element in
                            let frame = IOSControlPlacementResolver.frame(for: element, in: screen.size)
                            let margin = scene.touchMargin(of: element)
                            control(for: element, on: ground(for: frame, in: scene), hasLegend: scene.fastForwardLegend != nil,
                                    margin: margin)
                                .modifier(IOSControlRegionReporter(
                                    id: "control-\(element.id)",
                                    isActive: isInputEnabled && !hidesGameControls,
                                    margin: margin,
                                    report: reportControlRegion
                                ))
                                .position(x: frame.midX, y: frame.midY)
                        }
                        if let point = scene.fastForwardLegend {
                            FGEngravedLabel(text: fastForwardSpeed.title, plastic: console?.plastic, size: IOSControlScene.legendSize)
                                .position(point)
                                .accessibilityHidden(true)
                        }
                    }
                    .allowsHitTesting(isInputEnabled && !hidesGameControls)
                    .opacity(hidesGameControls ? 0 : 1)
                    .animation(.easeInOut(duration: 0.2), value: hidesGameControls)

                    systemButtons(in: scene)
                }
            }
            // The keyboard's strip too: without it the screen measured less
            // while someone was typing and lost its hinge.
            .ignoresSafeArea()
        }
        .task(id: systemActivity) {
            areSystemButtonsDimmed = false
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            areSystemButtonsDimmed = true
        }
    }

    /// Whether the game's own controls press anything now.
    private var takesTouches: Bool { isInputEnabled && !hidesGameControls && !isPaused }

    private var pauseName: String { isExiting ? "Saliendo…" : isGameRunning ? "Pausa" : "Salir" }

    @ViewBuilder
    private func systemButtons(in scene: IOSControlScene) -> some View {
        let pauseGround = ground(for: scene.pause, in: scene)
        Button(action: { noteActivity(); onClose() }) {
            FGConsoleIcon(icon: isExiting ? .iconClock : isGameRunning ? .iconPause : .iconExit)
        }
        .buttonStyle(IOSConsoleSystemButtonStyle(ground: pauseGround))
        .disabled(isExiting)
        .accessibilityLabel(pauseName)
        .accessibilityIdentifier("ios-game-exit")
        .modifier(IOSControlRegionReporter(id: "exit", report: reportControlRegion))
        .opacity(systemOpacity(on: pauseGround))
        .position(x: scene.pause.midX, y: scene.pause.midY)
        .animation(.easeInOut(duration: 0.35), value: areSystemButtonsDimmed)

        if let point = scene.pauseLegend {
            FGEngravedLabel(text: pauseName, plastic: console?.plastic, size: IOSControlScene.legendSize)
                .position(point)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }

        // They stay while a controller hides the game's own buttons.
        ForEach(scene.hostButtons) { element in
            let frame = IOSControlPlacementResolver.frame(for: element, in: scene.container)
            control(for: element, on: ground(for: frame, in: scene), hasLegend: false, margin: 0)
                .modifier(IOSControlRegionReporter(id: "control-\(element.id)", report: reportControlRegion))
                .position(x: frame.midX, y: frame.midY)
                .animation(.easeInOut(duration: 0.35), value: areSystemButtonsDimmed)
        }
    }

    private func hostButton(_ element: IOSControlElement, icon: FGSprite, name: String, identifier: String, isOn: Bool,
                            ground: IOSControlGround, action: @escaping () -> Void) -> some View {
        Button(action: { noteActivity(); action() }) { FGConsoleIcon(icon: icon) }
            .buttonStyle(IOSConsoleSystemButtonStyle(ground: ground, face: isOn ? .lit : .paper, side: element.size))
            .disabled(!isInputEnabled || isExiting)
            .accessibilityLabel(name)
            .accessibilityIdentifier(identifier)
            .opacity(systemOpacity(on: ground) * element.opacity)
    }

    private func systemOpacity(on ground: IOSControlGround) -> Double {
        ground.isClearOfGame || voiceOverEnabled || !areSystemButtonsDimmed ? 1 : 0.4
    }

    /// What lies under a control: the console's plastic, the game or the
    /// edges of another kind.
    private func ground(for frame: CGRect, in scene: IOSControlScene) -> IOSControlGround {
        if let console {
            return IOSControlGround(plastic: console.holds(frame) ? console.plastic : nil,
                                    isClearOfGame: !console.picture.intersects(frame))
        }
        return IOSControlGround(isClearOfGame: keepsGameClear && !scene.picture.intersects(frame))
    }

    private func noteActivity() {
        systemActivity &+= 1
    }

    /// The visible controls where they go on this screen (full-screen
    /// coordinates): arranged by FGplay for an automatic layout, as saved for
    /// a custom one. Only custom layouts need the overlap resolver; the
    /// automatic one is already clear, except of a keyboard covering it.
    nonisolated static func screenElements(
        from visible: [IOSControlElement],
        arrangement mode: IOSControlArrangementMode,
        context: IOSControlArrangementContext,
        avoiding reservedFrames: [CGRect] = []
    ) -> [IOSControlElement] {
        // Nothing covers the top any more: only the camera and the clock of
        // a phone held upright are left out.
        let top = max(IOSControlPlacementResolver.edgeInset, context.safeArea.top)
        guard mode == .automatic else {
            // Buttons the player put where the hinge or the camera is step
            // aside while it is there; what they saved does not change.
            return IOSControlPlacementResolver.elements(from: visible, in: context.container,
                                                        avoiding: reservedFrames + context.obstacles, top: top)
        }
        let arranged = IOSControlArranger.arrange(visible, context: context)
            .applied(to: visible, in: context.container)
        guard !reservedFrames.isEmpty else { return arranged }
        return IOSControlPlacementResolver.elements(from: arranged, in: context.container, avoiding: reservedFrames, top: top)
    }

    @ViewBuilder
    private func control(for element: IOSControlElement, on ground: IOSControlGround, hasLegend: Bool,
                         margin: CGFloat) -> some View {
        switch element.kind {
        case .button:
            if let key = element.key {
                IOSKeyPressControl(element: element, key: key, router: router,
                                   isEnabled: takesTouches, ground: ground)
            }
        case .hostTurbo:
            IOSFastForwardControl(
                element: element,
                speed: fastForwardSpeed,
                buttonMode: fastForwardButtonMode,
                isActive: isFastForwardActive,
                isEnabled: isInputEnabled && !isExiting && isFastForwardAvailable,
                isPaused: isPaused,
                onPressedChanged: onFastForwardPressedChanged,
                onToggle: onFastForwardToggle,
                ground: ground,
                showsSpeed: !hasLegend
            )
        case .joystick:
            IOSJoystickControl(
                element: element,
                eightWay: layoutStore.layout.usesEightWayMovement,
                router: router,
                isEnabled: takesTouches,
                margin: margin,
                ground: ground
            )
        case .directionalPad:
            IOSContinuousDirectionalPad(
                element: element,
                eightWay: layoutStore.layout.usesEightWayMovement,
                router: router,
                isEnabled: takesTouches,
                margin: margin,
                ground: ground
            )
        case .hostKeyboard:
            hostButton(element, icon: .iconKeys, name: isKeyboardOn ? "Ocultar teclado" : "Teclado",
                       identifier: "ios-game-keyboard-button", isOn: isKeyboardOn, ground: ground, action: onKeyboard)
        case .hostMagnifier:
            hostButton(element, icon: .iconMagnifier, name: isMagnifierOn ? "Quitar lupa" : "Lupa",
                       identifier: "ios-game-magnifier-button", isOn: isMagnifierOn, ground: ground, action: onMagnifier)
        }
    }
}

/// Resolves screen-only geometry. Stored centers/sizes remain untouched when
/// the keyboard or a compact window reduces the available player canvas.
enum IOSControlPlacementResolver {
    static let topReservedHeight: CGFloat = 76
    static let edgeInset: CGFloat = 8
    private static let gap: CGFloat = 6

    static func elements(
        from stored: [IOSControlElement],
        in container: CGSize,
        avoiding reservedFrames: [CGRect] = [],
        top: CGFloat = topReservedHeight
    ) -> [IOSControlElement] {
        guard container.width > 0, container.height > 0 else { return stored }
        var resolved = stored
        var fixedFrames: [CGRect] = reservedFrames
        var kept: [CGRect] = []
        var displaced: [Int] = []
        for index in stored.indices {
            let original = frame(for: stored[index], in: container)
            let diameter = min(
                stored[index].size,
                max(44, min(container.width - 2 * edgeInset,
                            container.height - top - edgeInset))
            )
            resolved[index].size = diameter
            let center = boundedCenter(original.center, size: resolved[index].frameSize, in: container, top: top)
            resolved[index].center = .init(
                x: center.x / container.width,
                y: center.y / container.height
            )
            let effective = frame(for: resolved[index], in: container)
            // A control keeps its stored place only while nothing already
            // placed (reserved areas included) overlaps it; in a shrunken
            // canvas two stored controls can otherwise end up on top of
            // each other.
            if abs(original.midX - effective.midX) < 0.001,
               abs(original.midY - effective.midY) < 0.001,
               original.width == effective.width,
               !reservedFrames.contains(where: { original.intersects($0.insetBy(dx: -gap, dy: -gap)) }),
               !kept.contains(where: { overlaps(original, $0) }) {
                resolved[index] = stored[index]
                kept.append(original)
                fixedFrames.append(original)
            } else {
                displaced.append(index)
            }
        }
        // Large movement controls get their required space first. Unaffected
        // custom placements are obstacles, rather than being rearranged.
        displaced.sort {
            if resolved[$0].size == resolved[$1].size { return $0 < $1 }
            return resolved[$0].size > resolved[$1].size
        }
        for index in displaced {
            let preferred = frame(for: resolved[index], in: container).center
            let center = nearestFreeCenter(
                to: preferred,
                size: resolved[index].frameSize,
                in: container,
                obstacles: fixedFrames,
                top: top
            )
            resolved[index].center = .init(
                x: center.x / container.width,
                y: center.y / container.height
            )
            fixedFrames.append(frame(for: resolved[index], in: container))
        }
        return resolved
    }

    static func frame(for element: IOSControlElement, in container: CGSize) -> CGRect {
        let size = element.frameSize
        return CGRect(
            x: container.width * element.center.x - size.width / 2,
            y: container.height * element.center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    /// Whether two controls touch: round ones by their circle, wide ones by
    /// their frame. Round buttons fit closer together than their frames.
    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        func core(_ frame: CGRect) -> (CGRect, CGFloat) {
            frame.width == frame.height ? (CGRect(origin: frame.center, size: .zero), frame.width / 2) : (frame, 0)
        }
        let (first, firstRadius) = core(a), (second, secondRadius) = core(b)
        let dx = max(0, first.minX - second.maxX, second.minX - first.maxX)
        let dy = max(0, first.minY - second.maxY, second.minY - first.maxY)
        return hypot(dx, dy) < firstRadius + secondRadius
    }

    private static func boundedCenter(
        _ preferred: CGPoint,
        size: CGSize,
        in container: CGSize,
        top: CGFloat
    ) -> CGPoint {
        let minX = edgeInset + size.width / 2
        let maxX = max(minX, container.width - edgeInset - size.width / 2)
        let minY = top + size.height / 2
        let maxY = max(minY, container.height - edgeInset - size.height / 2)
        return CGPoint(x: min(max(preferred.x, minX), maxX),
                       y: min(max(preferred.y, minY), maxY))
    }

    static func nearestFreeCenter(
        to preferred: CGPoint,
        size: CGSize,
        in container: CGSize,
        obstacles: [CGRect],
        top: CGFloat
    ) -> CGPoint {
        func isFree(_ center: CGPoint) -> Bool {
            let bounds = CGRect(x: center.x - size.width / 2,
                                y: center.y - size.height / 2,
                                width: size.width, height: size.height)
            return !obstacles.contains {
                bounds.intersects($0.insetBy(dx: -gap, dy: -gap))
            }
        }
        if isFree(preferred) { return preferred }
        let first = boundedCenter(.zero, size: size, in: container, top: top)
        let last = boundedCenter(CGPoint(x: container.width, y: container.height),
                                 size: size, in: container, top: top)
        var best: CGPoint?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        // A free rectangular slot starts at a canvas/obstacle edge. These
        // bounded candidates avoid a pixel grid on each input/HUD redraw.
        let halfWidth = size.width / 2, halfHeight = size.height / 2
        let xs = Array(Set([preferred.x, first.x, last.x] + obstacles.flatMap {
            [$0.minX - halfWidth - gap, $0.maxX + halfWidth + gap]
        })).filter { $0 >= first.x && $0 <= last.x }.sorted()
        let ys = Array(Set([preferred.y, first.y, last.y] + obstacles.flatMap {
            [$0.minY - halfHeight - gap, $0.maxY + halfHeight + gap]
        })).filter { $0 >= first.y && $0 <= last.y }.sorted()
        for y in ys {
            for x in xs {
                let point = CGPoint(x: x, y: y)
                guard isFree(point) else { continue }
                let distance = pow(x - preferred.x, 2) + pow(y - preferred.y, 2)
                if distance < bestDistance {
                    best = point
                    bestDistance = distance
                }
            }
        }
        // A physically overfilled custom layout still retains every command.
        return best ?? preferred
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

private struct IOSFastForwardControl: View {
    let element: IOSControlElement
    let speed: IOSFastForwardSpeed
    let buttonMode: IOSButtonMode
    let isActive: Bool
    let isEnabled: Bool
    var isPaused = false
    let onPressedChanged: (Bool) -> Void
    let onToggle: () -> Void
    var ground = IOSControlGround()
    /// Whether the speed is written on the button instead of beside it.
    var showsSpeed = true

    @State private var isPressed = false
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore

    /// The player's own name for the button, then what it does.
    private var accessibilityName: String {
        let name = element.label.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["", "Turbo", "Avance rápido"].contains(name) ? "Avance rápido" : "\(name), avance rápido"
    }

    var body: some View {
        Group {
            if buttonMode == .toggle {
                Button(action: onToggle) {
                    label
                }
                .buttonStyle(.plain)
            } else {
                label.overlay {
                    IOSTouchSurface(isEnabled: isEnabled && !isPaused, isRound: true) { event in
                        guard event.phase != .up else { return release() }
                        guard !isPressed else { return }
                        isPressed = true
                        onPressedChanged(true)
                    }
                }
            }
        }
        .opacity(isEnabled ? 1 : 0.45)
        .allowsHitTesting(isEnabled)
        .onDisappear(perform: release)
        .modifier(IOSReleaseOnFold(release: release))
        .fgOnChange(of: isEnabled && !isPaused) { _, enabled in if !enabled { release() } }
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(isActive ? "Activado, \(speed.title)" : "Desactivado")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(
            buttonMode == .hold
                ? "Mantén pulsado para acelerar el juego."
                : "Acelera el juego o vuelve a la velocidad normal."
        )
        .accessibilityIdentifier("ios-fast-forward")
    }

    @ViewBuilder
    private var label: some View {
        if appearance.preferences.controlSkin == .fgplay {
            let size = element.frameSize
            FGConsoleButton(face: isActive ? .lit : appearance.preferences.consoleFace(.paper), size: size,
                            isPressed: isActive || isPressed, socket: ground.plastic?.shade) {
                if let icon = element.fastForwardIconName {
                    FGConsoleLegend(icon: icon == "forward.fill" ? .iconFast : nil, systemImage: icon == "forward.fill" ? nil : icon,
                                    text: showsSpeed ? speed.title : "", size: size)
                } else {
                    FGConsoleLegend(text: element.label, size: size)
                }
            }
            .opacity(appearance.preferences.consoleOpacity(element, on: ground))
        } else {
            skinnedLabel
        }
    }

    private var skinnedLabel: some View {
        let face = appearance.preferences.controlSkin.face(
            label: "",
            userFill: appearance.preferences.touchControlFillColor.color,
            userSymbol: appearance.preferences.touchControlColor.color
        )
        let artwork = appearance.preferences.controlSkin.artwork
        return ZStack {
            if let artwork {
                Image(artwork.faces.last ?? artwork.faces[0])
                    .resizable()
                    .interpolation(artwork.interpolation)
                    .scaledToFit()
                    .opacity(max(0.35, element.opacity * appearance.preferences.touchControlOpacity))
                    .overlay {
                        if isActive { Circle().strokeBorder(Color.orange, lineWidth: 3) }
                    }
            } else {
            Circle()
                .fill((isActive ? Color.orange : face.fill)
                    .opacity(element.opacity * appearance.preferences.touchControlOpacity))
                .overlay {
                    Circle().strokeBorder(face.rim.opacity(0.72),
                        lineWidth: appearance.preferences.contrast == .high ? face.rimWidth : face.rimWidth * 0.6)
                }
            }
            if let icon = element.fastForwardIconName {
                VStack(spacing: 0) {
                    Image(systemName: icon).font(.title3.weight(.bold))
                    Text(speed.title)
                        .font(.system(.caption2, design: .rounded, weight: .heavy))
                }
            } else {
                Text(element.label)
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .minimumScaleFactor(0.55).lineLimit(1).padding(6)
            }
        }
        .shadow(color: artwork?.symbolShadow ?? .clear, radius: 0, x: 1, y: 1)
        .foregroundStyle(artwork?.symbol ?? face.symbol)
        .frame(width: element.size, height: element.size)
    }

    private func release() {
        guard isPressed else { return }
        isPressed = false
        onPressedChanged(false)
    }
}

extension IOSInputKey {
    var consoleDirection: FGConsoleArt.Direction? {
        switch self {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        default: nil
        }
    }
}

private extension IOSControlElement {
    /// A custom icon wins, then a name the player wrote; otherwise the
    /// fast-forward arrows.
    var fastForwardIconName: String? {
        if let iconName, !iconName.isEmpty, iconName != "forward.fill" { return iconName }
        return ["", "Turbo", "Avance rápido"].contains(label) ? "forward.fill" : nil
    }
}

/// Folding a phone that opens takes the game to its other screen, and the
/// touch that was holding a key ends there without a word: the key goes up. A
/// finger still on the button presses it again as soon as it moves.
private struct IOSReleaseOnFold: ViewModifier {
    let release: () -> Void
    @Environment(\.fgScreenShape) private var screenShape

    func body(content: Content) -> some View {
        content.fgOnChange(of: screenShape) { _, _ in release() }
    }
}

private struct IOSKeyPressControl: View {
    let element: IOSControlElement
    let key: IOSInputKey
    @ObservedObject var router: IOSVirtualInputRouter
    /// Off while the game is paused, closing or its controls are hidden:
    /// the key goes up then, whether held or switched on.
    let isEnabled: Bool
    var ground = IOSControlGround()
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore

    @State private var isPressed = false

    var body: some View {
        // A toggle button that is on stays down and lit.
        let isLatched = router.isLatched(sourceID: latchSourceID)
        let isRound = element.frameSize.width == element.frameSize.height
        Group {
            if appearance.preferences.controlSkin == .fgplay {
                FGConsoleButton(face: isLatched ? .lit : appearance.preferences.consoleFace(element.consoleFace),
                                size: element.frameSize, isPressed: isPressed || isLatched, socket: ground.plastic?.shade) {
                    IOSConsoleLegend(element: element)
                }
                .opacity(appearance.preferences.consoleOpacity(element, on: ground))
            } else {
                skinnedBody(isLatched: isLatched)
            }
        }
        .overlay {
            IOSTouchSurface(isEnabled: isEnabled, isRound: isRound) { event in
                switch event.phase {
                case .down: press()
                // Switched on and off by a new touch only.
                case .moved: if !element.latches { press() }
                case .up: release()
                }
            }
        }
        .onDisappear(perform: releaseEverything)
        .modifier(IOSReleaseOnFold(release: release))
        .fgOnChange(of: isEnabled) { _, enabled in if !enabled { releaseEverything() } }
        .fgOnChange(of: element.buttonMode) { _, _ in releaseEverything() }
        .fgOnChange(of: key) { _, _ in releaseEverything() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(element.label), tecla \(key.displayName)")
        .accessibilityValue(element.latches ? (isLatched ? "Activado" : "Desactivado") : "")
        .accessibilityHint(element.latches ? "Activa la tecla o vuelve a soltarla." : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("ios-key-\(key.rawValue)")
    }

    private func skinnedBody(isLatched: Bool) -> some View {
        let opacity = element.opacity * appearance.preferences.touchControlOpacity
        let face = appearance.preferences.controlSkin.face(
            label: element.label,
            userFill: appearance.preferences.touchControlFillColor.color,
            userSymbol: appearance.preferences.touchControlColor.color
        )
        let artwork = appearance.preferences.controlSkin.artwork
        let isLit = isPressed || isLatched
        return ZStack {
            if let artwork {
                // An illustrated button, darker while held.
                Image(artwork.face(label: element.label, isMain: element.slot == .center))
                    .resizable()
                    .interpolation(artwork.interpolation)
                    .scaledToFit()
                    .brightness(isLit ? -0.18 : 0)
                    .opacity(max(opacity, 0.35))
            } else {
            // A handheld face button in the chosen skin: rim, glossy top,
            // its pressed colour while held.
            Circle()
                .fill(isLit ? face.pressedFill.opacity(max(opacity, 0.85)) : face.fill.opacity(opacity))
            Circle().inset(by: 3)
                .fill(LinearGradient(colors: [.white.opacity(face.gloss * opacity), .clear],
                                     startPoint: .top, endPoint: .center))
            Circle().strokeBorder(face.rim.opacity(0.9 * max(opacity, 0.5)),
                                  lineWidth: appearance.preferences.contrast == .high ? face.rimWidth + 1 : face.rimWidth)
                .shadow(color: (face.glow ?? .clear).opacity(opacity), radius: face.glow == nil ? 0 : 6)
            }
            if appearance.preferences.controlSkin == .round {
                Circle().inset(by: 2.5).strokeBorder(
                    appearance.preferences.touchControlColor.color.opacity(0.5 * max(opacity, 0.5)),
                    lineWidth: 1
                )
            }
            if element.slot == .center {
                // The main button: a gold halo marks it at a glance.
                Circle().strokeBorder(FG.sun.opacity(0.9 * max(opacity, 0.6)), lineWidth: 2.5)
                    .padding(-5)
            }
            if isLatched {
                Circle().strokeBorder(Color.orange, lineWidth: 3)
            }
            if let iconName = element.iconName, !iconName.isEmpty {
                Image(systemName: iconName)
                    .font(.title3.weight(.black))
            } else {
                Text(element.label)
                    .font(.custom("Futura-Bold", size: element.slot == .center
                        ? min(24, max(14, element.size * 0.3))
                        : min(18, max(11, element.size * 0.25))))
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                    .padding(6)
                    .shadow(color: artwork?.symbolShadow ?? .clear, radius: 0, x: 1, y: 1)
            }
        }
        .foregroundStyle(artwork?.symbol ?? (isLit ? face.pressedSymbol : face.symbol))
        .frame(width: element.size, height: element.size)
        .frame(width: element.frameSize.width, height: element.frameSize.height)
        .scaleEffect(isPressed ? 0.9 : 1)
        .animation(.snappy(duration: 0.12), value: isPressed)
        .animation(.snappy(duration: 0.12), value: isLatched)
    }

    private var sourceID: String { element.id.uuidString }
    private var latchSourceID: String { "\(element.id.uuidString)-latch" }

    /// A toggle button acts as the finger lands, like a held one.
    private func press() {
        guard isEnabled, !isPressed else { return }
        isPressed = true
        if element.latches {
            router.toggleLatch(key: key, sourceID: latchSourceID)
        } else {
            router.setPressed(true, key: key, sourceID: sourceID)
        }
    }

    private func release() {
        guard isPressed else { return }
        isPressed = false
        router.setPressed(false, key: key, sourceID: sourceID)
    }

    private func releaseEverything() {
        release()
        router.releaseLatch(sourceID: latchSourceID)
    }
}

private struct IOSJoystickControl: View {
    let element: IOSControlElement
    let eightWay: Bool
    let router: IOSVirtualInputRouter
    let isEnabled: Bool
    /// How far round the drawing it still takes the thumb.
    var margin: CGFloat = 0
    var ground = IOSControlGround()
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore

    @State private var knobOffset: CGSize = .zero
    @State private var held = IOSHeldDirections()

    var body: some View {
        let opacity = element.opacity * appearance.preferences.touchControlOpacity
        let skin = appearance.preferences.controlSkin
        let stick = skin.stick
        let artwork = skin.artwork
        ZStack {
            if skin == .fgplay {
                FGConsoleStick(side: element.size, face: appearance.preferences.consoleFace(.paper), plastic: ground.plastic,
                               offset: knobOffset)
                    .opacity(appearance.preferences.consoleOpacity(element, on: ground))
            } else {
            if let base = artwork?.base {
                Image(base)
                    .resizable()
                    .interpolation(artwork?.interpolation ?? .high)
                    .scaledToFit()
                    .opacity(max(0.45, opacity))
            } else if artwork != nil {
                // Illustrated skins without a base: a dark well for the cap.
                Circle().fill(Color.black.opacity(0.35 * max(opacity, 0.6)))
                Circle().strokeBorder(Color.white.opacity(0.55 * max(opacity, 0.6)), lineWidth: 2.5)
                Circle().inset(by: element.size * 0.12)
                    .strokeBorder(Color.white.opacity(0.18 * max(opacity, 0.6)), lineWidth: 1.5)
            } else {
            Circle()
                .fill(skin == .round
                    ? appearance.preferences.touchControlFillColor.color.opacity(opacity * 0.9)
                    : stick.bottom.opacity(opacity * 0.6))
            Circle().strokeBorder(stick.rim.opacity(0.85 * max(opacity, 0.5)),
                                  lineWidth: appearance.preferences.contrast == .high ? stick.rimWidth + 1 : stick.rimWidth)
            if skin == .round {
                Circle().inset(by: 2.5).strokeBorder(
                    appearance.preferences.touchControlColor.color.opacity(0.45 * max(opacity, 0.5)),
                    lineWidth: 1
                )
            }
            }
            // Thumb stick: a cap in the skin's colours with a light top,
            // or the skin's own cap.
            ZStack {
                if let artwork, artwork.base == nil || artwork.knob != nil {
                    Image(artwork.knob ?? artwork.faces[0])
                        .resizable()
                        .interpolation(artwork.interpolation)
                        .scaledToFit()
                } else if artwork == nil {
                Circle().fill(LinearGradient(colors: [stick.top, stick.bottom], startPoint: .top, endPoint: .bottom))
                Circle().inset(by: 4)
                    .fill(LinearGradient(colors: [.white.opacity(stick.gloss + 0.1), .clear], startPoint: .top, endPoint: .center))
                Circle().strokeBorder(stick.rim, lineWidth: 3)
                    .shadow(color: stick.glow ?? .clear, radius: stick.glow == nil ? 0 : 6)
                } else {
                    // The base picture already shows a cap: a soft knob marks the thumb.
                    Circle().fill(.white.opacity(0.28))
                    Circle().strokeBorder(.white.opacity(0.7), lineWidth: 2)
                }
            }
            .opacity(max(0.55, opacity))
            .frame(width: element.size * 0.42, height: element.size * 0.42)
            .offset(knobOffset)
            }
        }
        .frame(width: element.size, height: element.size)
        .overlay {
            IOSTouchSurface(isEnabled: isEnabled, margin: margin) { event in
                event.phase == .up ? letGo() : steer(event.location)
            }
            .padding(-margin)
        }
        .onDisappear(perform: letGo)
        .modifier(IOSReleaseOnFold(release: letGo))
        .fgOnChange(of: isEnabled) { _, enabled in if !enabled { letGo() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Joystick de movimiento")
        .accessibilityIdentifier("ios-movement-joystick")
    }

    private func steer(_ location: CGPoint) {
        let dx = location.x - element.size / 2
        let dy = location.y - element.size / 2
        let maxDistance = element.size * 0.29
        let distance = max(hypot(dx, dy), 0.001)
        let scale = min(1, maxDistance / distance)
        knobOffset = CGSize(width: dx * scale, height: dy * scale)
        held.hold(IOSDigitalDirectionResolver.keys(
            location: location,
            size: element.frameSize,
            deadZoneFraction: 0.22,
            eightWay: eightWay,
            holding: held.keys
        ), through: router, source: element.id.uuidString)
    }

    private func letGo() {
        held.hold([], through: router, source: element.id.uuidString)
        knobOffset = .zero
    }
}

private struct IOSContinuousDirectionalPad: View {
    let element: IOSControlElement
    let eightWay: Bool
    let router: IOSVirtualInputRouter
    let isEnabled: Bool
    /// How far round the drawing it still takes the thumb.
    var margin: CGFloat = 0
    var ground = IOSControlGround()
    @EnvironmentObject private var appearance: AppAppearancePreferencesStore

    @State private var held = IOSHeldDirections()

    var body: some View {
        ZStack {
            if appearance.preferences.controlSkin == .fgplay {
                FGConsoleCross(side: element.size, face: appearance.preferences.consoleFace(.dark), plastic: ground.plastic,
                               held: Set(held.keys.compactMap(\.consoleDirection)))
                    .opacity(appearance.preferences.consoleOpacity(element, on: ground))
            } else {
            Circle()
                .fill(appearance.preferences.touchControlFillColor.color.opacity(
                    element.opacity * appearance.preferences.touchControlOpacity * 0.55
                ))
            FGDpadView(
                activeKeys: held.keys,
                opacity: max(0.45, element.opacity * appearance.preferences.touchControlOpacity),
                skin: appearance.preferences.controlSkin
            )
            .padding(element.size * 0.08)
            }
        }
        .frame(width: element.size, height: element.size)
        .overlay {
            IOSTouchSurface(isEnabled: isEnabled, margin: margin) { event in
                hold(event.phase == .up ? [] : IOSDigitalDirectionResolver.keys(
                    location: event.location,
                    size: element.frameSize,
                    deadZoneFraction: 0.12,
                    eightWay: eightWay,
                    holding: held.keys
                ))
            }
            .padding(-margin)
        }
        .onDisappear { hold([]) }
        .modifier(IOSReleaseOnFold(release: { hold([]) }))
        .fgOnChange(of: isEnabled) { _, enabled in if !enabled { hold([]) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cruceta continua")
        .accessibilityIdentifier("ios-movement-dpad")
    }

    private func hold(_ keys: Set<IOSInputKey>) {
        held.hold(keys, through: router, source: element.id.uuidString)
    }
}

/// The settings of the game being played, the same for every engine: a game
/// only misses a row its engine has nothing for.
struct IOSGameplaySettingsView: View {
    let game: IOSImportedGame
    let gameSize: CGSize
    let framesPerSecond: Int
    let thermalStateDescription: String
    let isLowPowerModeEnabled: Bool
    @ObservedObject var layoutStore: IOSControlLayoutStore
    @ObservedObject var presentationStore: IOSGamePresentationPreferencesStore
    @ObservedObject var directTouchStore: IOSDirectTouchPreferencesStore
    let directTouchStatus: String
    let isFastForwardAvailable: Bool
    @Binding var fastForwardSpeed: IOSFastForwardSpeed
    @Binding var fastForwardButtonMode: IOSButtonMode
    @ObservedObject var orientationController: IOSOrientationController
    @Binding var orientationPreference: IOSGameOrientationPreference
    let onOrientationChange: (IOSGameOrientationPreference) -> String?
    @ObservedObject var hudSettingsStore: IOSPerformanceHUDSettingsStore
    let performanceSnapshot: IOSPerformanceSnapshot?
    let buildIdentity: IOSRuntimeBuildIdentity?
    @ObservedObject var controllerManager: IOSGameControllerManager
    @Binding var hapticsEnabled: Bool
    @Binding var hidesTouchControlsWithController: Bool
    let onEditLayout: () -> Void
    /// Nil hides the row.
    let onCreateBackup: (() -> Void)?
    let onOpenSystemSettings: () -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false
    @State private var movementMode: IOSMovementControlMode
    @State private var usesEightWayMovement: Bool
    @State private var errorMessage: String?
    @StateObject private var onlineConsent: GameOnlineConsentStore
    @State private var onlineVersionReport: RejuvenationVersionReport?
    @State private var onlineAnilVersionReport: PokemonAnilVersionReport?
    @State private var onlineStatusMessage: String?
    @State private var isCheckingOnlineService = false

    init(
        game: IOSImportedGame,
        gameSize: CGSize,
        framesPerSecond: Int,
        thermalStateDescription: String,
        isLowPowerModeEnabled: Bool,
        layoutStore: IOSControlLayoutStore,
        presentationStore: IOSGamePresentationPreferencesStore,
        directTouchStore: IOSDirectTouchPreferencesStore,
        directTouchStatus: String,
        isFastForwardAvailable: Bool,
        fastForwardSpeed: Binding<IOSFastForwardSpeed>,
        fastForwardButtonMode: Binding<IOSButtonMode>,
        orientationController: IOSOrientationController,
        orientationPreference: Binding<IOSGameOrientationPreference>,
        onOrientationChange: @escaping (
            IOSGameOrientationPreference
        ) -> String?,
        hudSettingsStore: IOSPerformanceHUDSettingsStore,
        performanceSnapshot: IOSPerformanceSnapshot?,
        buildIdentity: IOSRuntimeBuildIdentity?,
        controllerManager: IOSGameControllerManager,
        hapticsEnabled: Binding<Bool>,
        hidesTouchControlsWithController: Binding<Bool>,
        onEditLayout: @escaping () -> Void,
        onCreateBackup: (() -> Void)?,
        onOpenSystemSettings: @escaping () -> Void
    ) {
        self.game = game
        self.gameSize = gameSize
        self.framesPerSecond = framesPerSecond
        self.thermalStateDescription = thermalStateDescription
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.layoutStore = layoutStore
        self.presentationStore = presentationStore
        self.directTouchStore = directTouchStore
        self.directTouchStatus = directTouchStatus
        self.isFastForwardAvailable = isFastForwardAvailable
        _fastForwardSpeed = fastForwardSpeed
        _fastForwardButtonMode = fastForwardButtonMode
        self.orientationController = orientationController
        _orientationPreference = orientationPreference
        self.onOrientationChange = onOrientationChange
        self.hudSettingsStore = hudSettingsStore
        self.performanceSnapshot = performanceSnapshot
        self.buildIdentity = buildIdentity
        self.controllerManager = controllerManager
        _hapticsEnabled = hapticsEnabled
        _hidesTouchControlsWithController = hidesTouchControlsWithController
        _onlineConsent = StateObject(wrappedValue: GameOnlineConsentStore(gameID: game.id))
        self.onEditLayout = onEditLayout
        self.onCreateBackup = onCreateBackup
        self.onOpenSystemSettings = onOpenSystemSettings
        _movementMode = State(initialValue: layoutStore.layout.movementMode)
        _usesEightWayMovement = State(initialValue: layoutStore.layout.usesEightWayMovement)
    }

    var body: some View {
        NavigationStack {
            FGPage(title: "Ajustes") {
                FGSection(
                    title: "Avance rápido",
                    footer: isFastForwardAvailable
                        ? "Acelera el juego mientras lo necesites. El sonido se silencia hasta que vuelvas a la velocidad normal. También está en el menú de pausa y en el gatillo derecho (R2) del mando."
                        : "Esta versión del motor no permite acelerar el juego."
                ) {
                    FGChoiceRow(
                        title: "Velocidad",
                        systemImage: "forward.fill",
                        tint: FG.sun,
                        selection: $fastForwardSpeed,
                        options: IOSFastForwardSpeed.allCases.map { ($0, $0.title) }
                    )
                    .accessibilityIdentifier("ios-fast-forward-speed")
                    FGMenuPickerRow(
                        title: "Botón",
                        systemImage: "hand.tap.fill",
                        tint: FG.sky,
                        selection: $fastForwardButtonMode,
                        options: IOSButtonMode.allCases.map { ($0, $0.title) }
                    )
                    FGToggleRow(
                        title: "Botón en pantalla",
                        systemImage: "circle.circle.fill",
                        tint: FG.grass,
                        isOn: Binding(
                            get: { layoutStore.layout.hasHostTurbo },
                            set: { visible in
                                do { try layoutStore.setHostTurboVisible(visible) }
                                catch { errorMessage = error.localizedDescription }
                            }
                        )
                    )
                    .accessibilityIdentifier("ios-fast-forward-button-visible")
                }

                FGSection(title: "Controles táctiles") {
                    FGToggleRow(
                        title: "Vibración",
                        systemImage: "iphone.radiowaves.left.and.right",
                        tint: FG.berry,
                        isOn: $hapticsEnabled
                    )
                    FGToggleRow(
                        title: "Ocultarlos con un mando conectado",
                        systemImage: "gamecontroller.fill",
                        tint: FG.sky,
                        isOn: $hidesTouchControlsWithController
                    )
                    FGToggleRow(
                        title: "Toque directo en el juego",
                        systemImage: "hand.point.up.left.fill",
                        tint: FG.grass,
                        isOn: Binding(
                            get: { directTouchStore.preferences.isEnabled },
                            set: { enabled in
                                do {
                                    try directTouchStore.setEnabled(enabled)
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }
                        )
                    )
                    FGValueRow(
                        title: "Estado del toque directo",
                        systemImage: "dot.radiowaves.left.and.right",
                        value: directTouchStatus
                    )
                    .accessibilityIdentifier(
                        "ios-direct-touch-status"
                    )
                    FGNote("Un dedo mueve, pulsa y arrastra como el botón izquierdo del ratón. Los controles en pantalla tienen prioridad.")
                    FGToggleRow(
                        title: "Botón de teclado en pantalla",
                        systemImage: "keyboard.fill",
                        tint: FG.sun,
                        isOn: hostButtonBinding(.hostKeyboard)
                    )
                    .accessibilityIdentifier("ios-keyboard-button-visible")
                    FGChoiceRow(
                        title: "Movimiento",
                        systemImage: "dpad.fill",
                        tint: FG.sky,
                        selection: $movementMode,
                        options: IOSMovementControlMode.allCases.map { ($0, $0.title) }
                    )
                    FGToggleRow(
                        title: "Ocho direcciones",
                        systemImage: "arrow.up.and.down.and.arrow.left.and.right",
                        tint: FG.sky,
                        isOn: $usesEightWayMovement
                    )
                    FGToggleRow(
                        title: "Controles junto a la imagen",
                        systemImage: "rectangle.split.3x1.fill",
                        tint: FG.sun,
                        isOn: Binding(
                            get: { presentationStore.preferences.keepsControlsBesideGame },
                            set: { value in
                                do { try presentationStore.update(keepsControlsBesideGame: value) }
                                catch { errorMessage = error.localizedDescription }
                            }
                        )
                    )
                    .accessibilityIdentifier("ios-controls-beside-game")
                    FGButtonRow(title: "Editar disposición", systemImage: "rectangle.3.group", tint: FG.sunDeep) {
                        persistMovementSettings()
                        dismiss()
                        onEditLayout()
                    }
                    if layoutStore.layout.arrangement == .custom {
                        FGButtonRow(title: "Volver a la colocación automática", systemImage: "wand.and.stars",
                                    tint: FG.grass) {
                            do { try layoutStore.reset() }
                            catch { errorMessage = error.localizedDescription }
                        }
                        .accessibilityIdentifier("ios-controls-automatic")
                    }
                    FGNote(presentationStore.preferences.keepsControlsBesideGame
                        ? "Los botones quedan a los lados de la imagen (abajo en vertical); si no caben, la imagen se reduce un poco."
                        : "Los botones se dibujan encima de la imagen, que ocupa toda la pantalla.")
                    if isGameMaker {
                        FGNote("El botón de teclado, en pantalla o en el menú de pausa, abre el teclado del sistema con una barra de teclas extra (Esc, Tab, F1–F12, Ctrl, Alt…). Los teclados físicos funcionan siempre.")
                    }
                    if let message = layoutStore.lastErrorMessage {
                        errorNote(message)
                    }
                    if let message = directTouchStore.lastErrorMessage {
                        errorNote(message)
                    }
                }

                IOSDetectedControlsSection(layout: layoutStore.layout, plan: layoutStore.controlPlan)

                FGSection(title: "Mando") {
                    if controllerManager.devices.isEmpty {
                        FGRowLabel(title: "No hay ningún mando conectado", systemImage: "gamecontroller", tint: FG.slate)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 10)
                    } else {
                        FGMenuPickerRow(
                            title: "Mando activo",
                            systemImage: "gamecontroller.fill",
                            tint: FG.sky,
                            selection: Binding(
                                get: { controllerManager.selectedDevicePickerID },
                                set: { value in
                                    controllerManager.selectDevice(
                                        runtimeID: value.isEmpty ? nil : value
                                    )
                                }
                            ),
                            options: [(value: "", title: "Ninguno")]
                                + controllerManager.devices.map { (value: $0.id, title: $0.name) }
                        )

                        if let input = controllerManager.lastInputDescription {
                            FGValueRow(title: "Última entrada", systemImage: "hand.point.up.fill", value: input)
                        }

                        FGNavigationRow(title: "Configurar botones", systemImage: "slider.horizontal.3", tint: FG.sky) {
                            IOSControllerConfigurationView(
                                engine: game.engine,
                                manager: controllerManager
                            )
                        }
                        .disabled(controllerManager.activeDeviceName == nil)
                    }

                    FGButtonRow(
                        title: controllerManager.isDiscovering ? "Cancelar búsqueda" : "Buscar mandos",
                        systemImage: controllerManager.isDiscovering
                            ? "xmark.circle"
                            : "plus.circle",
                        tint: FG.grass
                    ) {
                        if controllerManager.isDiscovering {
                            controllerManager.cancelDiscovery()
                        } else {
                            controllerManager.discoverControllers()
                        }
                    }

                    // Idle shows nothing; skip it so no empty row is drawn.
                    if controllerManager.discoveryState != .idle {
                        discoveryStatus
                            .fgText(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 10)
                    }

                    if isGameMaker {
                        FGNote("Por defecto: A = Z (aceptar), B = X (cancelar), X = C, Y = V, Menú = Intro, Vista = Espacio, LB = A, RB = S. Mantén Menú + Vista un segundo para pausar. Cualquier tecla se puede asignar en «Configurar botones».")
                    }

                    FGNote("Emparejamiento: Xbox, mantén el botón Pair; PlayStation, PS + Create; Nintendo, mantén Sync; genéricos, usa su botón Bluetooth. iOS mostrará el diálogo del sistema cuando el modelo lo admita.")

                    if controllerManager.activeDeviceName == nil {
                        FGButtonRow(title: "Abrir Ajustes y continuar en Bluetooth", systemImage: "gear", tint: FG.slate) {
                            onOpenSystemSettings()
                        }
                    }

                    FGNote("Apple no permite que una app de terceros abra directamente la página Bluetooth. El botón abre la única pantalla pública disponible: pulsa atrás hasta la lista principal, entra en Bluetooth y vuelve a FGplay. El juego se pausa antes de salir y el mando se detecta automáticamente al regresar.")

                    if let message = controllerManager.persistenceError {
                        errorNote(message)
                    }
                }

                if let onCreateBackup {
                    FGSection(title: "Copias de partida") {
                        FGButtonRow(title: "Crear copia manual", systemImage: "archivebox", tint: FG.sunDeep) {
                            onCreateBackup()
                        }
                        FGNote("Copia el último guardado real realizado dentro del juego; no captura progreso todavía sin guardar.")
                    }
                }

                // GameMaker 8 games have no way out to the internet.
                if !isGameMaker { onlineServicesSection }

                FGSection(title: "Pantalla") {
                    FGMenuPickerRow(
                        title: "Orientación",
                        systemImage: "rotate.right",
                        tint: FG.sky,
                        selection: Binding(
                            get: { orientationPreference },
                            set: { preference in
                                if let message = onOrientationChange(preference) {
                                    errorMessage = message
                                }
                            }
                        ),
                        options: IOSGameOrientationPreference.allCases.map { ($0, $0.displayName) }
                    )
                    if presentationStore.variant.isOpen {
                        FGNote("Con el iPhone abierto el juego gira contigo. Esta opción vale para la pantalla de fuera.")
                    }
                    if let message =
                        orientationController.lastErrorDescription {
                        errorNote(
                            "No se pudo aplicar la orientación: \(message)"
                        )
                    }

                    FGChoiceRow(
                        title: "Presentación",
                        systemImage: "aspectratio",
                        tint: FG.berry,
                        selection: Binding(
                            get: { presentationStore.effectiveDisplayMode },
                            set: { value in
                                do {
                                    try presentationStore.update(displayMode: value)
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }
                        ),
                        options: IOSGameDisplayMode.available(for: presentationStore.variant).map { ($0, $0.title) }
                    )
                    if presentationStore.variant.isOpen {
                        FGNote("Con el iPhone abierto el juego se muestra entero. Para verlo a toda pantalla, con los botones encima, apaga «Controles junto a la imagen».")
                    } else if presentationStore.variant.fitsInRenderer {
                        FGNote("En vertical y en iPad no se puede Rellenar: el juego se muestra entero y deja sitio a los controles.")
                    } else {
                        FGNote(presentationStore.effectiveDisplayMode.explanation)
                    }

                    if !presentationStore.variant.fitsInRenderer,
                       presentationStore.effectiveDisplayMode == .fill {
                        FGChoiceRow(
                            title: "Encuadre",
                            systemImage: "crop",
                            tint: FG.slate,
                            selection: Binding(
                                get: { presentationStore.preferences.verticalFraming },
                                set: { value in
                                    do {
                                        try presentationStore.update(verticalFraming: value)
                                    } catch {
                                        errorMessage = error.localizedDescription
                                    }
                                }
                            ),
                            options: IOSGameVerticalFraming.allCases.map { ($0, $0.title) }
                        )
                    }

                    if let message = presentationStore.lastErrorMessage {
                        errorNote(message)
                    }
                }

                IOSMagnifierSettingsSection(showsButton: hostButtonBinding(.hostMagnifier))

                FGSection {
                    FGNavigationRow(
                        title: "Ajustes avanzados",
                        systemImage: FGSymbol.named("gauge.with.dots.needle.67percent"),
                        tint: FG.grass
                    ) {
                        IOSAdvancedSettingsView(
                            store: hudSettingsStore,
                            snapshot: performanceSnapshot,
                            buildIdentity: buildIdentity
                        )
                    }
                }

                FGSection(title: "Juego") {
                    FGValueRow(title: "Perfil", systemImage: "tag.fill", tint: FG.sky, value: game.profile.displayName)
                    FGValueRow(
                        title: "Resolución",
                        systemImage: "aspectratio",
                        value: "\(Int(gameSize.width)) × \(Int(gameSize.height))"
                    )
                    FGValueRow(
                        title: "Rendimiento",
                        systemImage: "speedometer",
                        tint: FG.grass,
                        value: "\(framesPerSecond) FPS"
                    )
                    FGValueRow(
                        title: "Temperatura",
                        systemImage: "thermometer.medium",
                        tint: FG.berry,
                        value: thermalStateDescription
                    )
                    FGValueRow(
                        title: "Modo de bajo consumo",
                        systemImage: FGSymbol.named("battery.25percent"),
                        tint: FG.sun,
                        value: isLowPowerModeEnabled ? "Activado" : "Desactivado"
                    )
                    if developerMode {
                        FGNote("Para medir batería con precisión usa Profile/Release sin el depurador de Xcode conectado.")
                    }
                }
            }
            .toolbar {
                FGBarItem(placement: .confirmationAction) {
                    FGToolbarButton(title: "Hecho") {
                        persistMovementSettings()
                        dismiss()
                    }
                }
            }
        }
        .alert("No se han podido guardar los ajustes", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("Aceptar") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }

    }

    private func hostButtonBinding(_ kind: IOSControlElementKind) -> Binding<Bool> {
        Binding(
            get: { layoutStore.layout.has(kind) },
            set: { visible in
                do { try layoutStore.setHostButton(kind, visible: visible) }
                catch { errorMessage = error.localizedDescription }
            }
        )
    }

    private var isGameMaker: Bool { game.engine == .gameMaker8 }

    /// A save or apply error, in a warning colour that reads on the cream panel.
    private func errorNote(_ message: String) -> some View {
        Text(message)
            .fgText(.body)
            .foregroundStyle(FG.berryDeep)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
    }

    @ViewBuilder
    private var onlineServicesSection: some View {
        IOSGameInternetSection(gameID: game.id)
        switch game.profile {
        case .pokemonUranium:
            FGSection(title: "Servicios online") {
                FGValueRow(
                    title: "Estado",
                    systemImage: "wifi.slash",
                    tint: FG.sunDeep,
                    value: "No disponible"
                )
                FGNote("El GTS, los intercambios y los combates online de Uranium no funcionan: su servidor solo admite la versión 1.4.1, y lo mismo ocurre en PC.")
            }
        case .pokemonRejuvenation:
            FGSection(title: "Servicios online") {
                FGToggleRow(
                    title: "Permitir comprobar versiones",
                    systemImage: "checkmark.shield.fill",
                    tint: FG.grass,
                    isOn: onlineConsentBinding(.rejuvenationVersionCheck)
                )
                FGButtonRow(title: "Comprobar versión oficial", systemImage: "arrow.triangle.2.circlepath", tint: FG.sky) {
                    Task { await checkRejuvenationVersion() }
                }
                .disabled(!onlineConsent.isEnabled(.rejuvenationVersionCheck) || isCheckingOnlineService)
                if isCheckingOnlineService {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                if let report = onlineVersionReport {
                    FGValueRow(title: "Versión publicada", systemImage: "number", value: report.currentVersion)
                }
                if let onlineStatusMessage {
                    FGNote(onlineStatusMessage)
                }
                FGValueRow(title: "Actualizaciones", systemImage: "arrow.down.circle.fill", value: "Reimportación guiada")
                FGValueRow(title: "Discord", systemImage: "bubble.left.and.bubble.right.fill", value: "Requiere credenciales oficiales")
                FGNote("iOS no deja que la app descargue código nuevo del juego. Para actualizarlo, vuelve a importar la versión nueva.")
            }
        case .pokemonAnil:
            FGSection(title: "Actualización oficial") {
                FGToggleRow(
                    title: "Permitir comprobar versiones",
                    systemImage: "checkmark.shield.fill",
                    tint: FG.grass,
                    isOn: onlineConsentBinding(.pokemonAnilVersionCheck)
                )
                FGButtonRow(title: "Comprobar versión oficial", systemImage: "arrow.triangle.2.circlepath", tint: FG.sky) {
                    Task { await checkPokemonAnilVersion() }
                }
                .disabled(!onlineConsent.isEnabled(.pokemonAnilVersionCheck) || isCheckingOnlineService)
                if isCheckingOnlineService {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                if let report = onlineAnilVersionReport {
                    FGValueRow(title: "Versión publicada", systemImage: "number", value: report.latestVersion)
                    if developerMode {
                        FGValueRow(
                            title: "Integridad",
                            systemImage: "checkmark.seal.fill",
                            tint: FG.grass,
                            value: "SHA-256 oficial disponible"
                        )
                    }
                }
                if let onlineStatusMessage {
                    FGNote(onlineStatusMessage)
                }
                FGValueRow(title: "Instalación", systemImage: "square.and.arrow.down.fill", value: "Reimportación guiada")
                FGNote("FGplay comprueba si hay una versión nueva, pero no la instala por su cuenta. Descárgala en Archivos y vuelve a importarla; tus partidas se conservan.")
            }
        default:
            EmptyView()
        }
    }

    private func onlineConsentBinding(_ service: GameExternalService) -> Binding<Bool> {
        Binding(
            get: { onlineConsent.isEnabled(service) },
            set: { onlineConsent.setEnabled($0, service: service) }
        )
    }

    private func checkRejuvenationVersion() async {
        isCheckingOnlineService = true
        defer { isCheckingOnlineService = false }
        do {
            onlineVersionReport = try await GameOnlineServiceCoordinator()
                .checkRejuvenationVersion(consent: onlineConsent.preferences)
            onlineStatusMessage = "Comprobación hecha sin enviar datos personales ni de tu partida."
        } catch {
            onlineVersionReport = nil
            onlineStatusMessage = GameOnlineServiceCoordinator.redactedDiagnostic(for: error)
        }
    }

    private func checkPokemonAnilVersion() async {
        isCheckingOnlineService = true
        defer { isCheckingOnlineService = false }
        do {
            onlineAnilVersionReport = try await GameOnlineServiceCoordinator()
                .checkPokemonAnilVersion(consent: onlineConsent.preferences)
            onlineStatusMessage = "Versión oficial comprobada. Importa la versión nueva desde Archivos."
        } catch {
            onlineAnilVersionReport = nil
            onlineStatusMessage = GameOnlineServiceCoordinator.redactedDiagnostic(for: error)
        }
    }

    private var discoveryStatus: some View {
        IOSControllerDiscoveryStatusView(state: controllerManager.discoveryState)
    }

    private func persistMovementSettings() {
        var layout = layoutStore.layout
        layout.setMovementMode(movementMode)
        layout.usesEightWayMovement = usesEightWayMovement
        do {
            try layoutStore.save(layout)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension IOSGameOrientationPreference {
    var displayName: String {
        switch self {
        case .preferLandscape: "Preferir horizontal"
        case .preferPortrait: "Preferir vertical"
        case .followDevice: "Seguir dispositivo"
        }
    }
}

private struct IOSAdvancedSettingsView: View {
    @AppStorage(IOSRuntimeDiagnosticsPreferences.automaticCaptureKey)
    private var automaticFrameDiagnostics = true
    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false
    @ObservedObject var store: IOSPerformanceHUDSettingsStore
    let snapshot: IOSPerformanceSnapshot?
    let buildIdentity: IOSRuntimeBuildIdentity?

    @State private var draft: IOSPerformanceHUDSettings
    @State private var persistenceTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var didCopyReport = false

    init(
        store: IOSPerformanceHUDSettingsStore,
        snapshot: IOSPerformanceSnapshot?,
        buildIdentity: IOSRuntimeBuildIdentity?
    ) {
        self.store = store
        self.snapshot = snapshot
        self.buildIdentity = buildIdentity
        _draft = State(initialValue: store.settings)
    }

    var body: some View {
        FGPage(title: "Ajustes avanzados") {
            FGSection(title: "HUD de rendimiento") {
                FGToggleRow(
                    title: "Mostrar HUD",
                    systemImage: FGSymbol.named("gauge.with.dots.needle.67percent"),
                    tint: FG.grass,
                    isOn: binding(\.isEnabled)
                )
                FGChoiceRow(
                    title: "Detalle",
                    systemImage: "list.bullet.rectangle.fill",
                    tint: FG.sky,
                    selection: binding(\.mode),
                    options: IOSPerformanceHUDMode.allCases.map { ($0, $0.title) }
                )
                FGMenuPickerRow(
                    title: "Posición inicial",
                    systemImage: "arrow.up.and.down.and.arrow.left.and.right",
                    tint: FG.sky,
                    selection: Binding(
                        get: { draft.position },
                        set: { draft.position = $0; draft.customPositions = nil; schedulePersistence() }
                    ),
                    options: IOSPerformanceHUDPosition.allCases.map { ($0, $0.title) }
                )
                FGNote("Para moverlo, arrastra sus flechas durante la partida; el resto del HUD deja pasar los toques. La posición se guarda en cada juego y orientación.")
                if draft.customPositions?.isEmpty == false {
                    FGButtonRow(title: "Restablecer posición del HUD", systemImage: "arrow.counterclockwise", tint: FG.slate) {
                        draft.customPositions = nil
                        schedulePersistence()
                    }
                }
                FGChoiceRow(
                    title: "Actualización",
                    systemImage: "timer",
                    tint: FG.sun,
                    selection: binding(\.interval),
                    options: IOSPerformanceHUDInterval.allCases.map { ($0, $0.title) }
                )
                FGSliderRow(
                    title: "Opacidad",
                    systemImage: "circle.lefthalf.filled",
                    tint: FG.slate,
                    value: binding(\.opacity),
                    range: 0.35...1
                )
            }

            FGSection(title: "Diagnóstico automático") {
                FGToggleRow(
                    title: "Registrar tirones",
                    systemImage: "waveform.path.ecg",
                    tint: FG.berry,
                    isOn: $automaticFrameDiagnostics
                )
                .accessibilityIdentifier("ios-frame-diagnostics-enabled")
                FGNote("Guarda hasta tres episodios al salir del juego. Los informes permanecen en este dispositivo y no incluyen el texto que escribes.")
            }
            // Kept visible while it is on, so it can always be switched off.
            if developerMode || draft.showsViewportBounds {
                FGSection(title: "Diagnóstico visual") {
                    FGToggleRow(
                        title: "Mostrar límites de la imagen",
                        systemImage: "viewfinder",
                        tint: FG.sky,
                        isOn: binding(\.showsViewportBounds)
                    )
                    FGNote("Solo el asa del HUD captura el arrastre. El rendimiento se muestrea mientras está visible o mientras permanecen abiertos estos ajustes.")
                }
            }

            FGSection(title: "Lectura actual") {
                if let snapshot {
                    FGValueRow(
                        title: "FPS",
                        systemImage: "speedometer",
                        tint: FG.grass,
                        value: "\(snapshot.framesPerSecond.formatted(.number.precision(.fractionLength(1)))) / \(snapshot.targetFramesPerSecond)"
                    )
                    FGValueRow(
                        title: "CPU de la app",
                        systemImage: "cpu",
                        tint: FG.sky,
                        value: snapshot.cpuPercentage.formatted(
                            .number.precision(.fractionLength(1))
                        ) + "%"
                    )
                    FGValueRow(
                        title: "RAM",
                        systemImage: "memorychip",
                        value: IOSPerformanceSnapshot.memory(snapshot.residentMemoryBytes)
                    )
                    FGValueRow(
                        title: "Temperatura",
                        systemImage: "thermometer.medium",
                        tint: FG.berry,
                        value: snapshot.thermalState
                    )
                    FGValueRow(title: "Batería", systemImage: FGSymbol.named("battery.75percent"), tint: FG.sun, value: snapshot.batteryLevel.map {
                        "\(Int($0 * 100))% · \(snapshot.batteryState)"
                    } ?? "No disponible")
                    if developerMode {
                        FGValueRow(title: "Gráficos", systemImage: "cube.fill", value: "ANGLE/Metal")
                    }
                    FGButtonRow(
                        title: didCopyReport ? "Informe copiado" : "Copiar informe diagnóstico",
                        systemImage: didCopyReport ? "checkmark" : "doc.on.doc",
                        tint: didCopyReport ? FG.grass : FG.sky
                    ) {
                        UIPasteboard.general.string = [
                            snapshot.diagnosticReport,
                            buildIdentity?.diagnosticReport,
                        ].compactMap { $0 }.joined(separator: "\n\n")
                        didCopyReport = true
                    }
                } else {
                    FGNote("Activa el HUD o espera unos segundos a que el juego dé su primera lectura.")
                }
                if developerMode {
                    FGNote("iOS no ofrece una lectura instantánea fiable en vatios. Para energía real usa Instruments Energy Log en una compilación Release.")
                }
            }

            FGSection(title: "Informes guardados") {
                // The kit has no share row: a ShareLink with the kit's label.
                ShareLink(item: IOSDiagnosticReport(context: [
                    "runtime": snapshot?.diagnosticReport ?? "Sin muestra del motor",
                    "build": buildIdentity?.diagnosticReport ?? "Identidad no disponible",
                ]), preview: SharePreview("Diagnóstico de FGplay")) {
                    HStack(spacing: 10) {
                        FGRowLabel(title: "Exportar informe", systemImage: "square.and.arrow.up", tint: FG.sky)
                        Spacer(minLength: 8)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                FGNote("Reúne la lectura actual y los informes de cierres y de rendimiento que haya entregado iOS. Puedes guardarlo en Archivos o compartirlo para avisar de un problema.")
            }

            // Build hashes help bug reports, not players.
            if developerMode {
                FGSection(title: "Identidad de instalación") {
                    if let buildIdentity {
                        FGValueRow(
                            title: "Aplicación",
                            systemImage: "app.fill",
                            tint: FG.sky,
                            value: "\(buildIdentity.appVersion) (\(buildIdentity.buildNumber))"
                        )
                        FGValueRow(
                            title: "Código raíz",
                            systemImage: "chevron.left.forwardslash.chevron.right",
                            value: String(buildIdentity.rootCommit.prefix(7))
                        )
                        FGValueRow(
                            title: "Motor móvil",
                            systemImage: "gearshape.2.fill",
                            value: String(buildIdentity.mobileEngineCommit.prefix(7))
                        )
                        FGValueRow(
                            title: "Bindings",
                            systemImage: "link",
                            value: String(buildIdentity.bindingSourceFingerprint.prefix(12))
                        )
                        FGNote(buildIdentity.rootSourceState == "clean"
                               ? "Build reproducible desde un árbol limpio."
                               : "Build de desarrollo con cambios locales.")
                    } else {
                        FGNote("La identidad todavía no está disponible porque el motor no ha superado el arranque verificado.")
                    }
                }
            }

            FGSection {
                FGButtonRow(title: "Restaurar ajustes avanzados", systemImage: "arrow.counterclockwise", isDestructive: true) {
                    do {
                        try store.reset()
                        draft = store.settings
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
        }
        .onDisappear {
            persistenceTask?.cancel()
            persistDraft()
        }
        .alert("No se han podido guardar los ajustes", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("Aceptar") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func binding<Value>(
        _ keyPath: WritableKeyPath<IOSPerformanceHUDSettings, Value>
    ) -> Binding<Value> {
        Binding(
            get: { draft[keyPath: keyPath] },
            set: { value in
                draft[keyPath: keyPath] = value
                schedulePersistence()
            }
        )
    }

    private func schedulePersistence() {
        persistenceTask?.cancel()
        persistenceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            persistDraft()
        }
    }

    private func persistDraft() {
        do {
            try store.save(draft)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct IOSControlLayoutEditorView: View {
    let game: IOSImportedGame
    @ObservedObject var layoutStore: IOSControlLayoutStore
    let onCancel: () -> Void
    let onSave: () -> Void
    var reservedFrames: [CGRect] = []
    /// Same arrangement inputs as the overlay, so editing starts from the
    /// positions on screen.
    var gameSize = CGSize(width: 640, height: 480)
    var keepsGameClear = false
    var sensorHousing: IOSSensorHousingSide = .none
    var console: IOSConsoleLook?

    @EnvironmentObject private var appearance: AppAppearancePreferencesStore
    @Environment(\.fgScreenShape) private var screenShape
    @State private var draft: IOSControlLayout
    /// The screen `draft` belongs to, and what was edited for the others:
    /// turning or folding the phone never mixes their buttons.
    @State private var draftVariant: IOSControlLayoutVariant
    @State private var otherDrafts: [IOSControlLayoutVariant: Draft] = [:]
    @State private var didPlaceAutomaticLayout = false
    @State private var hasManualChanges = false
    @State private var gameFrame: CGRect?
    @State private var selectedID: UUID?
    @State private var undoStack: [IOSControlLayout] = []
    @State private var dragSnapshot: IOSControlLayout?
    @State private var isAddingControl = false
    @State private var keyPickerElementID: UUID?
    @State private var errorMessage: String?
    @FocusState private var isNaming: Bool
    @State private var inspectorHeight: CGFloat = 200
    /// Nobody listens to it: the buttons being edited press no key.
    @StateObject private var idleRouter = IOSVirtualInputRouter()
    @AppStorage(FGplayDeveloperMode.storageKey) private var developerMode = false
    @AppStorage(IOSFastForwardPreferenceKey.speed) private var fastForwardSpeed = IOSFastForwardSpeed.x2
    /// Where the keyboard and magnifier buttons nobody moved are drawn.
    @State private var hostButtonCenters: [UUID: IOSNormalizedPoint] = [:]

    init(
        game: IOSImportedGame,
        layoutStore: IOSControlLayoutStore,
        onCancel: @escaping () -> Void,
        onSave: @escaping () -> Void,
        reservedFrames: [CGRect] = [],
        gameSize: CGSize = CGSize(width: 640, height: 480),
        keepsGameClear: Bool = false,
        sensorHousing: IOSSensorHousingSide = .none,
        console: IOSConsoleLook? = nil
    ) {
        self.game = game
        self.layoutStore = layoutStore
        self.onCancel = onCancel
        self.onSave = onSave
        self.reservedFrames = reservedFrames
        self.gameSize = gameSize
        self.keepsGameClear = keepsGameClear
        self.sensorHousing = sensorHousing
        self.console = console
        _draft = State(initialValue: layoutStore.layout)
        _draftVariant = State(initialValue: layoutStore.variant)
    }

    private struct Draft {
        var layout: IOSControlLayout
        var undoStack: [IOSControlLayout]
        var hasManualChanges: Bool
        var didPlaceAutomaticLayout: Bool

        /// Anything moved or changed makes the layout the player's.
        var saved: IOSControlLayout {
            var saved = layout
            if hasManualChanges {
                saved.arrangement = .custom
                saved.isPlacedByFGplay = false
            }
            return saved
        }
    }

    private var currentDraft: Draft {
        Draft(layout: draft, undoStack: undoStack, hasManualChanges: hasManualChanges,
              didPlaceAutomaticLayout: didPlaceAutomaticLayout)
    }

    /// The phone was turned or folded with the editor open.
    private func switchDraft(to variant: IOSControlLayoutVariant) {
        guard variant != draftVariant else { return }
        // A drag cut short by the fold counts as made.
        if let dragSnapshot {
            undoStack.append(dragSnapshot)
            hasManualChanges = true
            self.dragSnapshot = nil
        }
        if !undoStack.isEmpty || hasManualChanges { otherDrafts[draftVariant] = currentDraft }
        let next = otherDrafts.removeValue(forKey: variant)
            ?? Draft(layout: layoutStore.layout, undoStack: [], hasManualChanges: false, didPlaceAutomaticLayout: false)
        draftVariant = variant
        draft = next.layout
        undoStack = next.undoStack
        hasManualChanges = next.hasManualChanges
        didPlaceAutomaticLayout = next.didPlaceAutomaticLayout
        selectedID = nil
        keyPickerElementID = nil
    }

    private func arrangementContext(_ proxy: GeometryProxy, unsafeStrips: EdgeInsets) -> IOSControlArrangementContext {
        IOSControlArrangementContext(
            container: proxy.size,
            safeArea: unsafeStrips,
            gameSize: gameSize,
            keepsGameClear: keepsGameClear,
            isPad: UIDevice.current.userInterfaceIdiom == .pad,
            sensorHousing: sensorHousing,
            framesGame: console != nil,
            shape: screenShape
        )
    }

    /// Where everything goes with the draft, Pausa included: it makes way
    /// for the buttons.
    private func scene(_ context: IOSControlArrangementContext) -> IOSControlScene {
        var layout = draft
        if didPlaceAutomaticLayout {
            layout.arrangement = .custom
            layout.isPlacedByFGplay = false
        }
        return .make(layout: layout, context: context, pauseName: "Pausa", fastForwardName: "")
    }

    /// An automatic layout opens with its buttons where they are on screen.
    private func placeAutomaticLayout(_ proxy: GeometryProxy, unsafeStrips: EdgeInsets) {
        let context = arrangementContext(proxy, unsafeStrips: unsafeStrips)
        let arrangement = IOSControlArranger.arrange(draft.visibleElements, context: context)
        gameFrame = keepsGameClear ? arrangement.gameFrame : nil
        // The camera and the safe area of a phone that has just been folded or
        // turned arrive a moment after its size: until a button is moved here,
        // they keep following them.
        guard !didPlaceAutomaticLayout || !hasManualChanges && dragSnapshot == nil else { return }
        didPlaceAutomaticLayout = true
        guard draft.arrangement == .automatic || draft.isPlacedByFGplay else { return }
        draft.elements = arrangement.applied(to: draft.elements, in: proxy.size)
    }

    var body: some View {
        GeometryReader { container in
        ZStack {
        // Same full-screen canvas as the controls layer of the overlay.
        let unsafeStrips = IOSControlArrangementContext.screenInsets(of: container)
        GeometryReader { proxy in
            let scene = scene(arrangementContext(proxy, unsafeStrips: unsafeStrips))
            ZStack {
                if console == nil { Color.black.opacity(0.28) }

                if let gameFrame = console?.picture ?? gameFrame {
                    // Where the game image is: the controls stay outside it.
                    Rectangle()
                        .strokeBorder(FG.sun.opacity(0.75), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                        .frame(width: gameFrame.width, height: gameFrame.height)
                        .position(x: gameFrame.midX, y: gameFrame.midY)
                        .allowsHitTesting(false)
                }

                // Pausa makes way for the buttons and is always there.
                IOSConsoleSystemPicture(icon: .iconPause)
                    .opacity(0.45)
                    .position(x: scene.pause.midX, y: scene.pause.midY)

                ForEach(scene.elements + scene.hostButtons) { element in
                    editorControl(element, in: proxy.size)
                        .position(
                            x: proxy.size.width * element.center.x,
                            y: proxy.size.height * element.center.y
                        )
                        .accessibilityIdentifier("ios-control-editor-" + (element.kind == .hostTurbo ? "turbo" : element.id.uuidString))
                        .onTapGesture { selectedID = element.id }
                        .gesture(
                            DragGesture(minimumDistance: 3, coordinateSpace: .named("control-editor-canvas"))
                                .onChanged { value in
                                    if dragSnapshot == nil { dragSnapshot = draft }
                                    updatePosition(
                                        element.id,
                                        location: value.location,
                                        canvas: proxy.size
                                    )
                                }
                                .onEnded { _ in
                                    if let dragSnapshot {
                                        undoStack.append(dragSnapshot)
                                        self.dragSnapshot = nil
                                        hasManualChanges = true
                                    }
                                }
                        )
                }
            }
            .coordinateSpace(name: "control-editor-canvas")
            .fgOnChange(of: Dictionary(uniqueKeysWithValues: scene.hostButtons.map { ($0.id, $0.center) }), initial: true) { _, centers in
                hostButtonCenters = centers
            }
            .onAppear { placeAutomaticLayout(proxy, unsafeStrips: unsafeStrips) }
            .fgOnChange(of: arrangementContext(proxy, unsafeStrips: unsafeStrips)) { _, _ in
                placeAutomaticLayout(proxy, unsafeStrips: unsafeStrips)
            }
            .fgOnChange(of: layoutStore.variant) { _, variant in
                switchDraft(to: variant)
                placeAutomaticLayout(proxy, unsafeStrips: unsafeStrips)
            }
        }
        .ignoresSafeArea()

        VStack(spacing: 10) {
            editorToolbar
            if let selectedID, draft.elements.contains(where: { $0.id == selectedID }) {
                inspector(for: selectedID)
            } else {
                FGSpeechlessNote(text: "Arrastra un botón para moverlo. Tócalo para cambiarlo.")
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: 400)
        .padding(12)
        // Half open like a book, on the page with the image.
        .frame(width: toolbarWidth(in: container), alignment: .center)
        .frame(maxWidth: .infinity, alignment: .leading)
        .offset(x: toolbarNudge(in: container))
        }
        }
        // The keyboard slides over the controls instead of moving them.
        .ignoresSafeArea(.keyboard)
        .confirmationDialog("Añadir control", isPresented: $isAddingControl) {
            Button("Botón") { addElement(.button) }
            Button("Avance rápido") { addElement(.hostTurbo) }
                .disabled(draft.hasHostTurbo)
            Button("Teclado") { addElement(.hostKeyboard) }
                .disabled(draft.has(.hostKeyboard))
            Button("Lupa") { addElement(.hostMagnifier) }
                .disabled(draft.has(.hostMagnifier))
            Button("Joystick") { addElement(.joystick) }
                .disabled(draft.elements.contains { $0.kind == .joystick })
            Button("Cruceta continua") { addElement(.directionalPad) }
                .disabled(draft.elements.contains { $0.kind == .directionalPad })
            Button("Cancelar", role: .cancel) {}
        }
        .sheet(isPresented: Binding(
            get: { keyPickerElementID != nil },
            set: { if !$0 { keyPickerElementID = nil } }
        )) {
            if let id = keyPickerElementID,
               let key = draft.elements.first(where: { $0.id == id })?.key {
                IOSInputKeyPickerView(selectedKey: key) { selectedKey in
                    selectKey(selectedKey, for: id)
                    keyPickerElementID = nil
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .alert("No se ha podido guardar el diseño", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("Aceptar") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func toolbarWidth(in container: GeometryProxy) -> CGFloat {
        guard let fold = screenShape.fold, fold.pose == .book else { return container.size.width }
        return min(container.size.width, fold.frame.minX - container.frame(in: .global).minX)
    }

    /// Closed and on its side a phone that opens keeps only the camera's edge
    /// clear: the middle between both wings of buttons is that of the screen.
    private func toolbarNudge(in container: GeometryProxy) -> CGFloat {
        guard screenShape.fold == nil, !screenShape.occlusions.isEmpty, container.size.width > container.size.height else { return 0 }
        return screenShape.size.width / 2 - container.frame(in: .global).midX
    }

    private var editorToolbar: some View {
        HStack(spacing: 6) {
            FGSquareButton(icon: .iconBack, label: "Cancelar", action: onCancel)
            Button {
                guard let previous = undoStack.popLast() else { return }
                draft = previous
                selectedID = nil
            } label: { FGPixelSymbol(systemName: "arrow.uturn.backward") }
                .buttonStyle(FGPixelButtonStyle(face: .paper, minWidth: 48, horizontalPadding: 4))
                .opacity(undoStack.isEmpty ? 0 : 1)
                .disabled(undoStack.isEmpty)
                .accessibilityLabel("Deshacer")
            FGSquareButton(icon: .iconPlus, label: "Añadir") { isAddingControl = true }
            Menu {
                Button("Volver a la colocación automática", systemImage: "wand.and.stars") {
                    pushUndo()
                    // Back to FGplay's automatic layout, shown in place.
                    draft = IOSControlLayout.preset(for: game.profile, variant: layoutStore.variant,
                                                    includeHostTurbo: draft.hasHostTurbo, plan: layoutStore.controlPlan)
                        .keepingButtonModes(of: draft)
                        .showingHostButtons(of: draft)
                    didPlaceAutomaticLayout = false
                    hasManualChanges = false
                    selectedID = nil
                }
                Menu("Copiar los botones de…") {
                    ForEach(layoutStore.otherVariants, id: \.rawValue) { variant in
                        Button(variant.displayName) {
                            guard let other = layoutStore.storedLayout(for: variant) else {
                                errorMessage = "No existe todavía un diseño guardado para \(variant.displayName)."
                                return
                            }
                            pushUndo()
                            draft = other
                            selectedID = nil
                        }
                    }
                }
            } label: { FGPixelIcon(.iconMore) }
                .menuStyle(.button)
                .buttonStyle(FGPixelButtonStyle(face: .paper, minWidth: 48, horizontalPadding: 4))
                .accessibilityLabel("Más opciones")
            Spacer(minLength: 0)
            Button("Guardar") {
                do {
                    var edited = otherDrafts.mapValues(\.saved)
                    // Where nothing was touched FGplay goes on placing them.
                    if !draft.isPlacedByFGplay || !undoStack.isEmpty { edited[draftVariant] = currentDraft.saved }
                    try layoutStore.save(edited)
                    onSave()
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .fgText(.body, bold: true)
            .buttonStyle(FGPixelButtonStyle(face: .sun))
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func editorControl(_ element: IOSControlElement, in canvas: CGSize) -> some View {
        let frame = IOSControlPlacementResolver.frame(for: element, in: canvas)
        let isSelected = selectedID == element.id
        let ground = IOSControlGround(plastic: console?.holds(frame) == true ? console?.plastic : nil,
                                      isClearOfGame: console.map { !$0.picture.intersects(frame) } ?? false)
        return editorPicture(element, ground: ground)
            .allowsHitTesting(false)
            .overlay {
                Rectangle()
                    .strokeBorder(isSelected ? FG.sun : Color(rgb: 0xFFF6DF).opacity(0.8),
                                  style: StrokeStyle(lineWidth: isSelected ? 4 : 2, dash: isSelected ? [] : [6, 4]))
                    .padding(-3)
            }
            .overlay(alignment: .topTrailing) {
                if element.latches {
                    // Marks the buttons that stay on until tapped again.
                    Circle().fill(FG.sky).overlay(Circle().strokeBorder(FG.ink, lineWidth: 2)).frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(element.label)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// The control as the game shows it, in the player's style and colours.
    @ViewBuilder
    private func editorPicture(_ element: IOSControlElement, ground: IOSControlGround) -> some View {
        switch element.kind {
        case .button:
            IOSKeyPressControl(element: element, key: element.key ?? .z, router: idleRouter, isEnabled: false, ground: ground)
        case .hostTurbo:
            IOSFastForwardControl(element: element, speed: fastForwardSpeed, buttonMode: .hold, isActive: false, isEnabled: true,
                                  onPressedChanged: { _ in }, onToggle: {}, ground: ground)
        case .joystick:
            IOSJoystickControl(element: element, eightWay: false, router: idleRouter, isEnabled: false, ground: ground)
        case .directionalPad:
            IOSContinuousDirectionalPad(element: element, eightWay: false, router: idleRouter, isEnabled: false, ground: ground)
        case .hostKeyboard, .hostMagnifier:
            IOSConsoleSystemPicture(icon: element.kind == .hostKeyboard ? .iconKeys : .iconMagnifier, side: element.size)
                .opacity(element.opacity)
        }
    }

    private func inspector(for id: UUID) -> some View {
        FGWindow(padding: EdgeInsets(top: 10, leading: 14, bottom: 14, trailing: 14)) {
            // One scroll view at every size: the name field must stay the same
            // view when the keyboard comes up, or it loses the cursor.
            ScrollView {
                inspectorRows(for: id)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { inspectorHeight = $0 }
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: inspectorHeight)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    @ViewBuilder
    private func inspectorRows(for id: UUID) -> some View {
        if let element = draft.elements.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if element.kind.isHostButton {
                        Text(element.label).fgText(.body, bold: true)
                    } else if !element.kind.isMovement {
                        // Fast-forward shows its arrows until it has a name.
                        TextField("Nombre", text: binding(for: id, keyPath: \.label, fallback: element.label),
                                  prompt: Text(element.kind == .hostTurbo ? "Avance rápido" : "Nombre").foregroundColor(FG.ink.opacity(0.45)))
                            .fgText(.body)
                            .foregroundStyle(FG.ink)
                            .tint(FG.berry)
                            .focused($isNaming)
                            .submitLabel(.done)
                            .onSubmit { isNaming = false }
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(Color.white)
                            .overlay(Rectangle().strokeBorder(isNaming ? FG.sky : FG.ink, lineWidth: isNaming ? 4 : 2))
                            .contentShape(Rectangle())
                            .onTapGesture { isNaming = true }
                    }
                    if element.kind == .button {
                        Button { keyPickerElementID = id } label: {
                            Text("Tecla \(element.key?.displayName ?? "—")").fgText(.body).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .buttonStyle(FGPixelButtonStyle(face: .paper, horizontalPadding: 10))
                    }
                    if element.kind.isMovement {
                        Text(element.kind == .joystick ? "Joystick" : "Cruceta").fgText(.body, bold: true)
                    }
                    Spacer(minLength: 0)
                    if element.kind == .button {
                        Button { duplicate(id) } label: { FGPixelSymbol(systemName: "square.on.square") }
                            .buttonStyle(FGPixelButtonStyle(face: .paper, minWidth: 48, horizontalPadding: 4))
                            .accessibilityLabel("Duplicar")
                    }
                    Button { deleteElement(id) } label: { FGPixelSymbol(systemName: "trash") }
                        .buttonStyle(FGPixelButtonStyle(face: .coral, minWidth: 48, horizontalPadding: 4))
                        .disabled(element.kind.isMovement && draft.movementMode != .both)
                        .accessibilityLabel("Eliminar")
                }
                if element.kind == .button {
                    HStack(spacing: 6) {
                        ForEach(IOSButtonMode.allCases) { mode in
                            let isSelected = (element.latches ? IOSButtonMode.toggle : .hold) == mode
                            Button { buttonModeBinding(for: id).wrappedValue = mode } label: {
                                Text(mode == .toggle ? "Tocar y se queda" : "Mantener pulsado")
                                    .fgText(.body).lineLimit(1).minimumScaleFactor(0.6)
                            }
                                .buttonStyle(FGPixelButtonStyle(face: isSelected ? .sky : .paper, minHeight: 42, fullWidth: true, horizontalPadding: 4))
                                .accessibilityLabel(mode.title)
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                        if appearance.preferences.controlSkin == .fgplay {
                            let isWide = element.frameSize.width > element.frameSize.height
                            Button {
                                binding(for: id, keyPath: \.aspect, fallback: element.aspect).wrappedValue = isWide ? nil : 1.4
                            } label: { FGPixelSymbol(systemName: isWide ? "circle.fill" : "rectangle.fill") }
                                .buttonStyle(FGPixelButtonStyle(face: .paper, minWidth: 48, minHeight: 42, horizontalPadding: 4))
                                .accessibilityLabel(isWide ? "Hacerlo redondo" : "Hacerlo ancho")
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("ios-control-editor-button-mode")
                }
                // Icons are typed as SF Symbol names, which only
                // developers know; players use the label instead.
                if developerMode, element.kind == .button || element.kind == .hostTurbo {
                    TextField("SF Symbol", text: iconBinding(for: id)).textFieldStyle(.roundedBorder)
                }
                inspectorSlider("Tamaño", id: id, keyPath: \.size, fallback: element.size, range: 44...220)
                inspectorSlider("Opacidad", id: id, keyPath: \.opacity, fallback: element.opacity, range: 0.25...1)
            }
        }
    }

    private func inspectorSlider(_ title: String, id: UUID, keyPath: WritableKeyPath<IOSControlElement, Double>,
                                 fallback: Double, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title).fgText(.body).frame(width: 96, alignment: .leading)
            FGPixelSlider(value: binding(for: id, keyPath: keyPath, fallback: fallback), range: range,
                          step: range.upperBound > 1 ? 2 : 0.05, label: title,
                          format: { range.upperBound > 1 ? String(Int($0)) : "\(Int(($0 * 100).rounded())) %" })
        }
    }

    private func addElement(_ kind: IOSControlElementKind) {
        if kind == .hostTurbo, draft.hasHostTurbo { return }
        if kind.isHostButton {
            guard !draft.has(kind) else { return }
            // Nothing else moves: an automatic layout stays so.
            pushUndo(movesControls: false)
            draft.setHostButton(kind, visible: true)
            selectedID = IOSControlLayout.hostButton(kind).id
            return
        }
        if kind == .joystick,
           draft.elements.contains(where: { $0.kind == .joystick }) { return }
        if kind == .directionalPad,
           draft.elements.contains(where: { $0.kind == .directionalPad }) { return }
        pushUndo()
        let element: IOSControlElement
        switch kind {
        case .hostTurbo:
            element = IOSControlLayout.hostTurboElement(variant: layoutStore.variant)
        case .button:
            element = IOSControlElement(
                kind: .button,
                label: "S",
                key: .s,
                center: .init(x: 0.5, y: 0.5),
                size: 58
            )
        case .joystick:
            element = IOSControlElement(
                kind: .joystick,
                label: "Movimiento",
                center: .init(x: 0.25, y: 0.55),
                size: 150
            )
        case .directionalPad:
            element = IOSControlElement(
                kind: .directionalPad,
                label: "Cruceta",
                center: .init(x: 0.25, y: 0.55),
                size: 150
            )
        case .hostKeyboard, .hostMagnifier:
            element = IOSControlLayout.hostButton(kind)
        }
        draft.elements.append(element)
        if kind == .joystick {
            draft.movementMode = draft.movementMode == .directionalPad ? .both : .joystick
        } else if kind == .directionalPad {
            draft.movementMode = draft.movementMode == .joystick ? .both : .directionalPad
        }
        selectedID = element.id
    }

    private func duplicate(_ id: UUID) {
        guard var copy = draft.elements.first(where: { $0.id == id }) else { return }
        guard copy.kind == .button else { return }
        pushUndo()
        copy.id = UUID()
        copy.center = IOSNormalizedPoint(
            x: min(copy.center.x + 0.06, 0.94),
            y: min(copy.center.y + 0.06, 0.9)
        )
        draft.elements.append(copy)
        selectedID = copy.id
    }

    private func deleteElement(_ id: UUID) {
        guard let element = draft.elements.first(where: { $0.id == id }) else { return }
        if element.kind.isMovement, draft.movementMode != .both { return }
        pushUndo(movesControls: !element.kind.isHostButton)
        draft.elements.removeAll { $0.id == id }
        if element.kind == .joystick { draft.movementMode = .directionalPad }
        if element.kind == .directionalPad { draft.movementMode = .joystick }
        draft = draft.normalized()
        selectedID = nil
    }

    private func updatePosition(_ id: UUID, location: CGPoint, canvas: CGSize) {
        guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
        draft.elements[index].center = IOSNormalizedPoint(
            x: location.x / max(canvas.width, 1),
            y: location.y / max(canvas.height, 1)
        ).clamped(for: draft.variant)
        draft.elements[index].followsFGplay = nil
        selectedID = id
    }

    /// A change that leaves every control where it is (a button's mode)
    /// keeps an automatic layout automatic.
    private func pushUndo(movesControls: Bool = true) {
        undoStack.append(draft)
        if undoStack.count > 30 { undoStack.removeFirst() }
        if movesControls { hasManualChanges = true }
    }

    private func buttonModeBinding(for id: UUID) -> Binding<IOSButtonMode> {
        Binding(
            get: { draft.elements.first(where: { $0.id == id })?.latches == true ? .toggle : .hold },
            set: { mode in
                guard let index = draft.elements.firstIndex(where: { $0.id == id }),
                      (draft.elements[index].buttonMode ?? .hold) != mode else { return }
                pushUndo(movesControls: false)
                draft.elements[index].buttonMode = mode == .toggle ? .toggle : nil
            }
        )
    }

    private func binding<Value: Equatable>(
        for id: UUID,
        keyPath: WritableKeyPath<IOSControlElement, Value>,
        fallback: Value
    ) -> Binding<Value> {
        Binding(
            get: {
                draft.elements.first { $0.id == id }?[keyPath: keyPath]
                    ?? fallback
            },
            set: { value in
                guard let index = draft.elements.firstIndex(where: { $0.id == id }),
                      draft.elements[index][keyPath: keyPath] != value else { return }
                // Fading the keyboard or the magnifier button moves nothing.
                pushUndo(movesControls: keyPath != \IOSControlElement.opacity || !draft.elements[index].kind.isHostButton)
                // Another size is the player's: from here on it stays put.
                if keyPath == \IOSControlElement.size, draft.elements[index].followsFGplay == true {
                    if let center = hostButtonCenters[id] { draft.elements[index].center = center }
                    draft.elements[index].followsFGplay = nil
                }
                draft.elements[index][keyPath: keyPath] = value
            }
        )
    }

    private func selectKey(_ value: IOSInputKey, for id: UUID) {
        guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
        let previousKey = draft.elements[index].key
        guard previousKey != value else { return }
        pushUndo()
        let shouldUpdateLabel = draft.elements[index].label.isEmpty ||
            draft.elements[index].label == previousKey?.displayName
        draft.elements[index].key = value
        if shouldUpdateLabel {
            draft.elements[index].label = value.displayName
        }
    }

    private func iconBinding(for id: UUID) -> Binding<String> {
        Binding(
            get: { draft.elements.first(where: { $0.id == id })?.iconName ?? "" },
            set: { value in
                guard let index = draft.elements.firstIndex(where: { $0.id == id }) else { return }
                pushUndo()
                draft.elements[index].iconName = value.isEmpty ? nil : value
            }
        )
    }
}

/// One line of help on a dark strip.
private struct FGSpeechlessNote: View {
    let text: String

    var body: some View {
        Text(text)
            .fgText(.body)
            .foregroundStyle(Color(rgb: 0xFFF6DF))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(rgb: 0x1D1B45).opacity(0.8))
            .allowsHitTesting(false)
    }
}

private struct IOSInputKeyPickerView: View {
    let selectedKey: IOSInputKey
    let onSelect: (IOSInputKey) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var visibleKeys: [IOSInputKey] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return IOSInputKey.allCases }
        return IOSInputKey.allCases.filter {
            $0.displayName.localizedCaseInsensitiveContains(query) ||
                $0.rawValue.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(visibleKeys) { key in
                    Button {
                        onSelect(key)
                    } label: {
                        HStack {
                            Text(key.displayName)
                                .foregroundStyle(.primary)
                            Spacer()
                            if key == selectedKey {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .id(key)
                }
                .onAppear {
                    Task { @MainActor in
                        await Task.yield()
                        proxy.scrollTo(selectedKey, anchor: .center)
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Buscar tecla")
            .navigationTitle("Asignar tecla")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
    }
}

/// Publishes where a control takes touches, in window points, to the game
/// view underneath, so they reach SwiftUI instead of the game's UIKit view.
struct IOSControlRegionReporter: ViewModifier {
    let id: String
    var isActive = true
    /// How far outside its drawing the control takes them.
    var margin: CGFloat = 0
    let report: (String, CGRect?) -> Void
    @State private var frame: CGRect?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { newFrame in
                frame = newFrame
                publish(newFrame, isActive: isActive, margin: margin)
            }
            .fgOnChange(of: isActive) { _, isActive in publish(frame, isActive: isActive, margin: margin) }
            .fgOnChange(of: margin) { _, margin in publish(frame, isActive: isActive, margin: margin) }
            .onDisappear { report(id, nil) }
    }

    private func publish(_ frame: CGRect?, isActive: Bool, margin: CGFloat) {
        report(id, isActive ? frame?.insetBy(dx: -margin, dy: -margin) : nil)
    }
}
