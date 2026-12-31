import Combine
import UIKit

public enum IOSVirtualControl: String, CaseIterable, Hashable, Sendable {
    case up
    case down
    case left
    case right
    case actionA
    case actionB
    case actionX
    case actionY
    case leftShoulder
    case rightShoulder
    case menu
}

public enum IOSVirtualInputPhase: Hashable, Sendable {
    case pressed
    case released
}

public enum IOSInputKey: String, CaseIterable, Codable, Identifiable, Sendable {
    case a, b, c, d, e, f, g, h, i, j, k, l, m
    case n, o, p, q, r, s, t, u, v, w, x, y, z
    case digit0, digit1, digit2, digit3, digit4
    case digit5, digit6, digit7, digit8, digit9
    case up, down, left, right
    case returnKey, escape, space, tab, backspace, delete, insert
    case home, end, pageUp, pageDown, capsLock
    case shift, rightShift, control, rightControl, alt, rightAlt
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
    case grave, minus, equal, leftBracket, rightBracket, backslash
    case semicolon, apostrophe, comma, period, slash
    case numpad0, numpad1, numpad2, numpad3, numpad4
    case numpad5, numpad6, numpad7, numpad8, numpad9
    case numpadDivide, numpadMultiply, numpadMinus, numpadPlus
    case numpadEnter, numpadPeriod

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .returnKey: "Enter"
        case .escape: "Escape"
        case .space: "Espacio"
        case .tab: "Tab"
        case .backspace: "Retroceso"
        case .delete: "Suprimir"
        case .insert: "Insertar"
        case .home: "Inicio"
        case .end: "Fin"
        case .pageUp: "Re Pág"
        case .pageDown: "Av Pág"
        case .capsLock: "Bloq Mayús"
        case .shift: "Shift"
        case .rightShift: "Shift derecho"
        case .control: "Ctrl"
        case .rightControl: "Ctrl derecho"
        case .alt: "Alt"
        case .rightAlt: "Alt derecho"
        case .up: "Arriba"
        case .down: "Abajo"
        case .left: "Izquierda"
        case .right: "Derecha"
        default: rawValue.uppercased()
        }
    }

    public var scancode: NativeScancode {
        switch self {
        case .a: .a
        case .b: .b
        case .c: .c
        case .d: .d
        case .e: .e
        case .f: .f
        case .g: .g
        case .h: .h
        case .i: .i
        case .j: .j
        case .k: .k
        case .l: .l
        case .m: .m
        case .n: .n
        case .o: .o
        case .p: .p
        case .q: .q
        case .r: .r
        case .s: .s
        case .t: .t
        case .u: .u
        case .v: .v
        case .w: .w
        case .x: .x
        case .y: .y
        case .z: .z
        case .digit1: .digit1
        case .digit2: .digit2
        case .digit3: .digit3
        case .digit4: .digit4
        case .digit5: .digit5
        case .digit6: .digit6
        case .digit7: .digit7
        case .digit8: .digit8
        case .digit9: .digit9
        case .digit0: .digit0
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .returnKey: .returnKey
        case .escape: .escape
        case .space: .space
        case .tab: .tab
        case .backspace: .backspace
        case .delete: .delete
        case .insert: .insert
        case .home: .home
        case .end: .end
        case .pageUp: .pageUp
        case .pageDown: .pageDown
        case .capsLock: .capsLock
        case .shift: .leftShift
        case .rightShift: .rightShift
        case .control: .leftControl
        case .rightControl: .rightControl
        case .alt: .leftAlt
        case .rightAlt: .rightAlt
        case .f1: .f1
        case .f2: .f2
        case .f3: .f3
        case .f4: .f4
        case .f5: .f5
        case .f6: .f6
        case .f7: .f7
        case .f8: .f8
        case .f9: .f9
        case .f10: .f10
        case .f11: .f11
        case .f12: .f12
        case .grave: .grave
        case .minus: .minus
        case .equal: .equal
        case .leftBracket: .leftBracket
        case .rightBracket: .rightBracket
        case .backslash: .backslash
        case .semicolon: .semicolon
        case .apostrophe: .apostrophe
        case .comma: .comma
        case .period: .period
        case .slash: .slash
        case .numpad0: .numpad0
        case .numpad1: .numpad1
        case .numpad2: .numpad2
        case .numpad3: .numpad3
        case .numpad4: .numpad4
        case .numpad5: .numpad5
        case .numpad6: .numpad6
        case .numpad7: .numpad7
        case .numpad8: .numpad8
        case .numpad9: .numpad9
        case .numpadDivide: .numpadDivide
        case .numpadMultiply: .numpadMultiply
        case .numpadMinus: .numpadMinus
        case .numpadPlus: .numpadPlus
        case .numpadEnter: .numpadEnter
        case .numpadPeriod: .numpadPeriod
        }
    }

    public var isDirection: Bool {
        self == .up || self == .down || self == .left || self == .right
    }
}

public struct IOSVirtualInputEvent: Hashable, Sendable {
    public let control: IOSVirtualControl
    public let phase: IOSVirtualInputPhase

    public init(control: IOSVirtualControl, phase: IOSVirtualInputPhase) {
        self.control = control
        self.phase = phase
    }
}

public struct IOSKeyInputEvent: Hashable, Sendable {
    public let key: IOSInputKey
    public let scancode: NativeScancode
    public let phase: IOSVirtualInputPhase

    public init(key: IOSInputKey, phase: IOSVirtualInputPhase) {
        self.key = key
        self.scancode = key.scancode
        self.phase = phase
    }
}

/// Which arrows a thumb means from where it is on a D-pad or a joystick.
public enum IOSDigitalDirectionResolver {
    /// Degrees off an arrow at which the next one joins in. An arrow is twice
    /// as wide as a diagonal: a game that moves in four directions turns
    /// towards the newest of two arrows, so a tilted thumb must not add one.
    private static let diagonalFrom = 30.0
    /// How much farther than the border a thumb has to go to change what it
    /// already holds.
    private static let slack = 3.0

    public static func keys(
        location: CGPoint,
        size: CGSize,
        deadZoneFraction: CGFloat,
        eightWay: Bool,
        holding held: Set<IOSInputKey> = []
    ) -> Set<IOSInputKey> {
        let dx = location.x - size.width / 2
        let dy = location.y - size.height / 2
        let radius = max(min(size.width, size.height) / 2, 1)
        guard hypot(dx, dy) >= radius * deadZoneFraction * (held.isEmpty ? 1 : 0.8) else { return [] }

        let horizontal: IOSInputKey = dx < 0 ? .left : .right
        let vertical: IOSInputKey = dy < 0 ? .up : .down
        // 0 along the horizontal arrow, 90 along the vertical one.
        let angle = atan2(abs(dy), abs(dx)) * 180 / .pi
        func isHeld(_ keys: Set<IOSInputKey>) -> Bool { held == keys }

        guard eightWay else {
            let border = isHeld([horizontal]) ? 45 + slack : isHeld([vertical]) ? 45 - slack : 45
            return [angle < border ? horizontal : vertical]
        }
        let isDiagonal = isHeld([horizontal, vertical])
        if angle < diagonalFrom + (isDiagonal ? -slack : isHeld([horizontal]) ? slack : 0) { return [horizontal] }
        if angle > 90 - diagonalFrom - (isDiagonal ? -slack : isHeld([vertical]) ? slack : 0) { return [vertical] }
        return [horizontal, vertical]
    }
}

/// The directions one movement control holds down.
public struct IOSHeldDirections: Equatable {
    public private(set) var keys: Set<IOSInputKey> = []

    public init() {}

    /// Every arrow is told each time: the router knows which ones are really
    /// down, also after it let them all go behind the control's back.
    @MainActor
    public mutating func hold(_ keys: Set<IOSInputKey>, through router: IOSVirtualInputRouter, source: String) {
        for key in [IOSInputKey.up, .down, .left, .right] where !keys.contains(key) {
            router.setPressed(false, key: key, sourceID: "\(source)-\(key.rawValue)")
        }
        for key in [IOSInputKey.up, .down, .left, .right] where keys.contains(key) {
            router.setPressed(true, key: key, sourceID: "\(source)-\(key.rawValue)")
        }
        self.keys = keys
    }
}

#if DEBUG
/// Times a touch on its way to the game: `RPGMR_TOUCH_TRACE=1` prints when
/// iOS saw the finger and when each key left for the engine.
public enum IOSTouchTrace {
    private static let isOn = ProcessInfo.processInfo.environment["RPGMR_TOUCH_TRACE"] == "1"

    static func touch(_ time: TimeInterval, _ phase: IOSTouchSurface.Event.Phase) {
        guard isOn else { return }
        let late = (ProcessInfo.processInfo.systemUptime - time) * 1000
        print("RPGMR_TOUCH_TRACE touch=\(phase) late=\(String(format: "%.1f", late)) now=\(Date().timeIntervalSince1970)")
    }

    static func key(_ event: IOSKeyInputEvent) {
        guard isOn else { return }
        print("RPGMR_TOUCH_TRACE key=\(event.key.rawValue) phase=\(event.phase) now=\(Date().timeIntervalSince1970)")
    }
}
#endif

/// Platform-neutral handoff point between SwiftUI controls and SDL events.
/// The native bridge can install `eventHandler` without the UI linking SDL.
@MainActor
public final class IOSVirtualInputRouter: ObservableObject {
    @Published public private(set) var pressedControls: Set<IOSVirtualControl> = []
    @Published public private(set) var pressedKeys: Set<IOSInputKey> = []
    /// Keys a toggle button switched on, by that button's source. Each stays
    /// down until the button is tapped again or every latch is let go.
    @Published public private(set) var latchedKeys: [String: IOSInputKey] = [:]

    public var eventHandler: ((IOSVirtualInputEvent) -> Void)?
    public var keyEventHandler: ((IOSKeyInputEvent) -> Void)?
    public var hapticsEnabled = true

    private var feedbackGenerator: UIImpactFeedbackGenerator?
    private var keySources: [IOSInputKey: Set<String>] = [:]

    public init() {}

    public func setPressed(_ pressed: Bool, control: IOSVirtualControl) {
        if pressed {
            guard pressedControls.insert(control).inserted else { return }
            eventHandler?(IOSVirtualInputEvent(control: control, phase: .pressed))
            emitHapticIfEnabled()
        } else {
            guard pressedControls.remove(control) != nil else { return }
            eventHandler?(IOSVirtualInputEvent(control: control, phase: .released))
        }
    }

    public func setPressed(
        _ pressed: Bool,
        key: IOSInputKey,
        sourceID: String
    ) {
        if pressed {
            var sources = keySources[key, default: []]
            guard sources.insert(sourceID).inserted else { return }
            keySources[key] = sources
            if sources.count == 1 {
                pressedKeys.insert(key)
                send(IOSKeyInputEvent(key: key, phase: .pressed))
            }
            emitHapticIfEnabled()
        } else {
            guard var sources = keySources[key], sources.remove(sourceID) != nil else { return }
            if sources.isEmpty {
                keySources.removeValue(forKey: key)
                pressedKeys.remove(key)
                send(IOSKeyInputEvent(key: key, phase: .released))
            } else {
                keySources[key] = sources
            }
        }
    }

    public func releaseAll(sourceID: String) {
        latchedKeys.removeValue(forKey: sourceID)
        let keys = keySources.compactMap { key, sources in
            sources.contains(sourceID) ? key : nil
        }
        for key in keys {
            setPressed(false, key: key, sourceID: sourceID)
        }
    }

    public func isLatched(sourceID: String) -> Bool {
        latchedKeys[sourceID] != nil
    }

    /// One tap of a toggle button: its key goes down if it was up and up if
    /// it was down. Other sources holding the same key keep it down.
    public func toggleLatch(key: IOSInputKey, sourceID: String) {
        if latchedKeys[sourceID] != nil {
            releaseLatch(sourceID: sourceID)
            emitHapticIfEnabled()
        } else {
            latchedKeys[sourceID] = key
            setPressed(true, key: key, sourceID: sourceID)
        }
    }

    public func releaseLatch(sourceID: String) {
        guard let key = latchedKeys.removeValue(forKey: sourceID) else { return }
        setPressed(false, key: key, sourceID: sourceID)
    }

    /// Lets go of every key a toggle button left down (pause, background, a
    /// controller taking over…). Keys under a finger stay down.
    public func releaseLatchedKeys() {
        for sourceID in Array(latchedKeys.keys) {
            releaseLatch(sourceID: sourceID)
        }
    }

    public func releaseAll() {
        latchedKeys.removeAll()
        let controls = pressedControls
        pressedControls.removeAll()
        for control in controls {
            eventHandler?(IOSVirtualInputEvent(control: control, phase: .released))
        }

        let keys = pressedKeys
        pressedKeys.removeAll()
        keySources.removeAll()
        for key in keys {
            send(IOSKeyInputEvent(key: key, phase: .released))
        }
    }

    /// Releases Core Haptics resources when gameplay is no longer interactive.
    /// A generator is intentionally created only after a real user gesture.
    public func releaseHapticResources() {
        feedbackGenerator = nil
    }

    private func send(_ event: IOSKeyInputEvent) {
        #if DEBUG
        IOSTouchTrace.key(event)
        #endif
        keyEventHandler?(event)
    }

    private func emitHapticIfEnabled() {
        guard hapticsEnabled else { return }
        let generator = feedbackGenerator ?? UIImpactFeedbackGenerator(style: .light)
        feedbackGenerator = generator
        generator.impactOccurred(intensity: 0.65)
        // Awake for the next press, which often follows at once.
        generator.prepare()
    }
}
