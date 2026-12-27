import CryptoKit
import Foundation

// MARK: - Presentation

public enum GamePresentationMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case fit
    case fill
    /// Every game pixel takes a whole number of device pixels.
    case wholePixels

    public var id: String { rawValue }
}

public enum GamePresentationAspect: String, Codable, Sendable, CaseIterable, Identifiable {
    case original
    case fourThree
    case sixteenNine

    public var id: String { rawValue }

    public func ratio(originalSize: PresentationSize) -> Double {
        switch self {
        case .original:
            return originalSize.height > 0 ? originalSize.width / originalSize.height : 4.0 / 3.0
        case .fourThree:
            return 4.0 / 3.0
        case .sixteenNine:
            return 16.0 / 9.0
        }
    }
}

public enum GamePresentationScale: String, Codable, Sendable, CaseIterable, Identifiable {
    case automatic
    case one
    case two
    case three
    case four

    public var id: String { rawValue }

    public var multiplier: Int? {
        switch self {
        case .automatic: nil
        case .one: 1
        case .two: 2
        case .three: 3
        case .four: 4
        }
    }
}

public struct PresentationPoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct PresentationSize: Codable, Hashable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public init(_ screenSize: ScreenSize) {
        self.init(width: Double(screenSize.width), height: Double(screenSize.height))
    }
}

public struct PresentationRect: Codable, Hashable, Sendable {
    public var origin: PresentationPoint
    public var size: PresentationSize

    public init(origin: PresentationPoint, size: PresentationSize) {
        self.origin = origin
        self.size = size
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.init(
            origin: PresentationPoint(x: x, y: y),
            size: PresentationSize(width: width, height: height)
        )
    }

    public func contains(_ point: PresentationPoint) -> Bool {
        point.x >= origin.x && point.y >= origin.y &&
            point.x <= origin.x + size.width && point.y <= origin.y + size.height
    }
}

public struct GamePresentationPreferences: Codable, Hashable, Sendable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var mode: GamePresentationMode
    public var aspect: GamePresentationAspect
    public var scale: GamePresentationScale
    public var isFullScreen: Bool
    public var lastWindowFrame: PresentationRect?

    public init(
        schemaVersion: Int = Self.schemaVersion,
        mode: GamePresentationMode = .fit,
        aspect: GamePresentationAspect = .original,
        scale: GamePresentationScale = .automatic,
        isFullScreen: Bool = false,
        lastWindowFrame: PresentationRect? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.mode = mode
        self.aspect = aspect
        self.scale = scale
        self.isFullScreen = isFullScreen
        self.lastWindowFrame = lastWindowFrame
    }

    public static let `default` = GamePresentationPreferences()
}

public struct GamePresentationOverrides: Codable, Hashable, Sendable {
    public var mode: GamePresentationMode?
    public var aspect: GamePresentationAspect?
    public var scale: GamePresentationScale?
    public var isFullScreen: Bool?
    public var lastWindowFrame: PresentationRect?

    public init(
        mode: GamePresentationMode? = nil,
        aspect: GamePresentationAspect? = nil,
        scale: GamePresentationScale? = nil,
        isFullScreen: Bool? = nil,
        lastWindowFrame: PresentationRect? = nil
    ) {
        self.mode = mode
        self.aspect = aspect
        self.scale = scale
        self.isFullScreen = isFullScreen
        self.lastWindowFrame = lastWindowFrame
    }

    public func resolving(over defaults: GamePresentationPreferences) -> GamePresentationPreferences {
        GamePresentationPreferences(
            mode: mode ?? defaults.mode,
            aspect: aspect ?? defaults.aspect,
            scale: scale ?? defaults.scale,
            isFullScreen: isFullScreen ?? defaults.isFullScreen,
            lastWindowFrame: lastWindowFrame ?? defaults.lastWindowFrame
        )
    }
}

public struct PresentationGeometry: Codable, Hashable, Sendable {
    public var viewport: PresentationRect
    public var framebuffer: PresentationRect
    public var effectiveWindowScale: Int

    public init(viewport: PresentationRect, framebuffer: PresentationRect, effectiveWindowScale: Int) {
        self.viewport = viewport
        self.framebuffer = framebuffer
        self.effectiveWindowScale = effectiveWindowScale
    }

    public static func calculate(
        container: PresentationSize,
        logicalSize: PresentationSize,
        preferences: GamePresentationPreferences,
        visibleScreenSize: PresentationSize? = nil
    ) -> PresentationGeometry {
        let safeContainer = PresentationSize(
            width: max(container.width, 1),
            height: max(container.height, 1)
        )
        let safeLogical = PresentationSize(
            width: max(logicalSize.width, 1),
            height: max(logicalSize.height, 1)
        )
        let targetRatio = preferences.aspect.ratio(originalSize: safeLogical)
        let containerRatio = safeContainer.width / safeContainer.height
        let viewportSize: PresentationSize
        if containerRatio > targetRatio {
            viewportSize = PresentationSize(
                width: safeContainer.height * targetRatio,
                height: safeContainer.height
            )
        } else {
            viewportSize = PresentationSize(
                width: safeContainer.width,
                height: safeContainer.width / targetRatio
            )
        }
        let viewport = PresentationRect(
            x: (safeContainer.width - viewportSize.width) / 2,
            y: (safeContainer.height - viewportSize.height) / 2,
            width: viewportSize.width,
            height: viewportSize.height
        )
        let scaleX = viewportSize.width / safeLogical.width
        let scaleY = viewportSize.height / safeLogical.height
        let framebufferScale = preferences.mode == .fill ? max(scaleX, scaleY) : min(scaleX, scaleY)
        let framebufferSize = PresentationSize(
            width: safeLogical.width * framebufferScale,
            height: safeLogical.height * framebufferScale
        )
        let framebuffer = PresentationRect(
            x: viewport.origin.x + (viewportSize.width - framebufferSize.width) / 2,
            y: viewport.origin.y + (viewportSize.height - framebufferSize.height) / 2,
            width: framebufferSize.width,
            height: framebufferSize.height
        )
        let scaleBoundary = visibleScreenSize ?? safeContainer
        let maximumFittingScale = max(
            1,
            min(4, Int(floor(min(
                scaleBoundary.width / safeLogical.width,
                scaleBoundary.height / safeLogical.height
            ))))
        )
        let requestedScale = preferences.scale.multiplier ?? maximumFittingScale
        return PresentationGeometry(
            viewport: viewport,
            framebuffer: framebuffer,
            effectiveWindowScale: min(requestedScale, maximumFittingScale)
        )
    }

    /// Converts a host-window point back into logical game coordinates. Points
    /// outside the selected viewport are ignored; fill-mode crop is handled by
    /// the framebuffer origin, so mouse and touch remain aligned.
    public func logicalPoint(
        forWindowPoint point: PresentationPoint,
        logicalSize: PresentationSize
    ) -> PresentationPoint? {
        guard viewport.contains(point), framebuffer.size.width > 0, framebuffer.size.height > 0 else {
            return nil
        }
        let x = (point.x - framebuffer.origin.x) * logicalSize.width / framebuffer.size.width
        let y = (point.y - framebuffer.origin.y) * logicalSize.height / framebuffer.size.height
        return PresentationPoint(
            x: min(max(x, 0), logicalSize.width),
            y: min(max(y, 0), logicalSize.height)
        )
    }
}

// MARK: - Performance HUD

public enum PerformanceHUDMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case compact
    case detailed

    public var id: String { rawValue }
}

public enum PerformanceHUDPosition: String, Codable, Sendable, CaseIterable, Identifiable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    public var id: String { rawValue }
}

public enum PerformanceHUDInterval: Double, Codable, Sendable, CaseIterable, Identifiable {
    case halfSecond = 0.5
    case oneSecond = 1.0
    case twoSeconds = 2.0

    public var id: Double { rawValue }
}

public struct PerformanceHUDPreferences: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var mode: PerformanceHUDMode
    public var position: PerformanceHUDPosition
    public var opacity: Double
    public var interval: PerformanceHUDInterval
    public var constrainsViewport: Bool

    public init(
        isEnabled: Bool = false,
        mode: PerformanceHUDMode = .compact,
        position: PerformanceHUDPosition = .topLeading,
        opacity: Double = 0.82,
        interval: PerformanceHUDInterval = .oneSecond,
        constrainsViewport: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.mode = mode
        self.position = position
        self.opacity = min(max(opacity, 0.2), 1.0)
        self.interval = interval
        self.constrainsViewport = constrainsViewport
    }

    public static let `default` = PerformanceHUDPreferences()
}

public struct PerformanceHUDOverrides: Codable, Hashable, Sendable {
    public var isEnabled: Bool?
    public var mode: PerformanceHUDMode?
    public var position: PerformanceHUDPosition?
    public var opacity: Double?
    public var interval: PerformanceHUDInterval?
    public var constrainsViewport: Bool?

    public init(
        isEnabled: Bool? = nil,
        mode: PerformanceHUDMode? = nil,
        position: PerformanceHUDPosition? = nil,
        opacity: Double? = nil,
        interval: PerformanceHUDInterval? = nil,
        constrainsViewport: Bool? = nil
    ) {
        self.isEnabled = isEnabled
        self.mode = mode
        self.position = position
        self.opacity = opacity
        self.interval = interval
        self.constrainsViewport = constrainsViewport
    }

    public func resolving(over defaults: PerformanceHUDPreferences) -> PerformanceHUDPreferences {
        PerformanceHUDPreferences(
            isEnabled: isEnabled ?? defaults.isEnabled,
            mode: mode ?? defaults.mode,
            position: position ?? defaults.position,
            opacity: opacity ?? defaults.opacity,
            interval: interval ?? defaults.interval,
            constrainsViewport: constrainsViewport ?? defaults.constrainsViewport
        )
    }
}

// MARK: - Controllers

public enum ControllerFamily: String, Codable, Sendable, CaseIterable, Identifiable {
    case xbox
    case playStation
    case nintendo
    case generic

    public var id: String { rawValue }
}

public enum ControllerDiscoveryState: Equatable, Sendable {
    case idle
    case preparing
    case searching(startedAt: Date)
    case connected(deviceName: String)
    case cancelled
    case exhausted
    case error(message: String)

    public var isActive: Bool {
        switch self {
        case .preparing, .searching: true
        default: false
        }
    }
}

public enum GameInputAction: String, Codable, Sendable, CaseIterable, Identifiable {
    case up, down, left, right
    case rgssA, rgssB, rgssC, rgssX, rgssY, rgssZ, rgssL, rgssR
    case accept, cancel, menu, shift, pageUp, pageDown

    public var id: String { rawValue }

    public static func actions(for engine: EngineKind) -> [GameInputAction] {
        switch engine.runtimeKind {
        case .rgss, .gm8:
            return [.up, .down, .left, .right, .rgssA, .rgssB, .rgssC, .rgssX, .rgssY, .rgssZ, .rgssL, .rgssR]
        case .html:
            return [.up, .down, .left, .right, .accept, .cancel, .menu, .shift, .pageUp, .pageDown]
        }
    }

    public static func essentialActions(for engine: EngineKind) -> Set<GameInputAction> {
        switch engine.runtimeKind {
        case .rgss, .gm8: [.up, .down, .left, .right, .rgssB, .rgssC]
        case .html: [.up, .down, .left, .right, .accept, .cancel, .menu]
        }
    }
}

/// A portable keyboard key catalogue shared by the macOS SDL helper, the
/// in-process iOS runtime and the MV/MZ JavaScript adapter. Raw values are
/// stable persistence identifiers; `sdlScancode` deliberately uses SDL's USB
/// usage based scancodes, which are also consumed by the mobile native bridge.
public enum GameKeyboardKey: String, Codable, Sendable, CaseIterable, Identifiable {
    case a, b, c, d, e, f, g, h, i, j, k, l, m
    case n, o, p, q, r, s, t, u, v, w, x, y, z
    case digit0, digit1, digit2, digit3, digit4
    case digit5, digit6, digit7, digit8, digit9
    case up, down, left, right
    case enter, escape, space, tab, backspace, delete, insert
    case home, end, pageUp, pageDown, capsLock
    case leftShift, rightShift, leftControl, rightControl, leftAlt, rightAlt
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
    case grave, minus, equal, leftBracket, rightBracket, backslash
    case semicolon, apostrophe, comma, period, slash
    case numpad0, numpad1, numpad2, numpad3, numpad4
    case numpad5, numpad6, numpad7, numpad8, numpad9
    case numpadDivide, numpadMultiply, numpadMinus, numpadPlus
    case numpadEnter, numpadPeriod

    public var id: String { rawValue }

    public enum Category: String, Codable, Sendable, CaseIterable, Identifiable {
        case letters, numbers, navigation, modifiers, function, punctuation, numericKeypad
        public var id: String { rawValue }
    }

    public var category: Category {
        switch self {
        case .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m,
             .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z:
            .letters
        case .digit0, .digit1, .digit2, .digit3, .digit4,
             .digit5, .digit6, .digit7, .digit8, .digit9:
            .numbers
        case .up, .down, .left, .right, .enter, .escape, .space, .tab,
             .backspace, .delete, .insert, .home, .end, .pageUp, .pageDown,
             .capsLock:
            .navigation
        case .leftShift, .rightShift, .leftControl, .rightControl, .leftAlt, .rightAlt:
            .modifiers
        case .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12:
            .function
        case .grave, .minus, .equal, .leftBracket, .rightBracket, .backslash,
             .semicolon, .apostrophe, .comma, .period, .slash:
            .punctuation
        case .numpad0, .numpad1, .numpad2, .numpad3, .numpad4,
             .numpad5, .numpad6, .numpad7, .numpad8, .numpad9,
             .numpadDivide, .numpadMultiply, .numpadMinus, .numpadPlus,
             .numpadEnter, .numpadPeriod:
            .numericKeypad
        }
    }

    public var displayName: String {
        switch self {
        case .digit0, .numpad0: "0"
        case .digit1, .numpad1: "1"
        case .digit2, .numpad2: "2"
        case .digit3, .numpad3: "3"
        case .digit4, .numpad4: "4"
        case .digit5, .numpad5: "5"
        case .digit6, .numpad6: "6"
        case .digit7, .numpad7: "7"
        case .digit8, .numpad8: "8"
        case .digit9, .numpad9: "9"
        case .up: "Arriba"
        case .down: "Abajo"
        case .left: "Izquierda"
        case .right: "Derecha"
        case .enter: "Enter"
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
        case .leftShift: "Shift izquierdo"
        case .rightShift: "Shift derecho"
        case .leftControl: "Ctrl izquierdo"
        case .rightControl: "Ctrl derecho"
        case .leftAlt: "Alt izquierdo"
        case .rightAlt: "Alt derecho"
        case .grave: "`"
        case .minus, .numpadMinus: "-"
        case .equal: "="
        case .leftBracket: "["
        case .rightBracket: "]"
        case .backslash: "\\"
        case .semicolon: ";"
        case .apostrophe: "'"
        case .comma: ","
        case .period, .numpadPeriod: "."
        case .slash, .numpadDivide: "/"
        case .numpadMultiply: "*"
        case .numpadPlus: "+"
        case .numpadEnter: "Enter numérico"
        default: rawValue.uppercased()
        }
    }

    public var sdlScancode: Int32 {
        switch self {
        case .a: 4; case .b: 5; case .c: 6; case .d: 7; case .e: 8
        case .f: 9; case .g: 10; case .h: 11; case .i: 12; case .j: 13
        case .k: 14; case .l: 15; case .m: 16; case .n: 17; case .o: 18
        case .p: 19; case .q: 20; case .r: 21; case .s: 22; case .t: 23
        case .u: 24; case .v: 25; case .w: 26; case .x: 27; case .y: 28; case .z: 29
        case .digit1: 30; case .digit2: 31; case .digit3: 32; case .digit4: 33
        case .digit5: 34; case .digit6: 35; case .digit7: 36; case .digit8: 37
        case .digit9: 38; case .digit0: 39
        case .enter: 40; case .escape: 41; case .backspace: 42; case .tab: 43; case .space: 44
        case .minus: 45; case .equal: 46; case .leftBracket: 47; case .rightBracket: 48
        case .backslash: 49; case .semicolon: 51; case .apostrophe: 52; case .grave: 53
        case .comma: 54; case .period: 55; case .slash: 56; case .capsLock: 57
        case .f1: 58; case .f2: 59; case .f3: 60; case .f4: 61; case .f5: 62; case .f6: 63
        case .f7: 64; case .f8: 65; case .f9: 66; case .f10: 67; case .f11: 68; case .f12: 69
        case .insert: 73; case .home: 74; case .pageUp: 75; case .delete: 76
        case .end: 77; case .pageDown: 78; case .right: 79; case .left: 80; case .down: 81; case .up: 82
        case .numpadDivide: 84; case .numpadMultiply: 85; case .numpadMinus: 86
        case .numpadPlus: 87; case .numpadEnter: 88; case .numpad1: 89; case .numpad2: 90
        case .numpad3: 91; case .numpad4: 92; case .numpad5: 93; case .numpad6: 94
        case .numpad7: 95; case .numpad8: 96; case .numpad9: 97; case .numpad0: 98; case .numpadPeriod: 99
        case .leftControl: 224; case .leftShift: 225; case .leftAlt: 226
        case .rightControl: 228; case .rightShift: 229; case .rightAlt: 230
        }
    }
}

/// Actions consumed by FGplay itself. They never become keyboard,
/// SDL or RGSS input, so assigning one cannot trigger a similarly named
/// control implemented by the game.
public enum HostControlAction: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case appTurbo

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appTurbo: "Avance rápido"
        }
    }
}

public enum ControllerBindingTarget: Codable, Hashable, Sendable, Identifiable {
    case action(GameInputAction)
    case key(GameKeyboardKey)
    case host(HostControlAction)

    public var id: String {
        switch self {
        case let .action(action): "action:\(action.rawValue)"
        case let .key(key): "key:\(key.rawValue)"
        case let .host(action): "host:\(action.rawValue)"
        }
    }
}

public enum ControllerAxisDirection: String, Codable, Sendable, CaseIterable {
    case negative
    case positive
}

public enum ControllerInputSource: Codable, Hashable, Sendable {
    case button(index: Int)
    case axis(index: Int, direction: ControllerAxisDirection, deadZone: Double, threshold: Double, inverted: Bool)
    case hat(index: Int, direction: ControllerAxisDirection)

    public var physicalIdentity: String {
        switch self {
        case let .button(index): "button:\(index)"
        case let .axis(index, direction, _, _, _): "axis:\(index):\(direction.rawValue)"
        case let .hat(index, direction): "hat:\(index):\(direction.rawValue)"
        }
    }
}

public struct ControllerActionBinding: Codable, Hashable, Sendable, Identifiable {
    public var action: GameInputAction
    public var sources: [ControllerInputSource]

    public var id: GameInputAction { action }

    public init(action: GameInputAction, sources: [ControllerInputSource]) {
        self.action = action
        self.sources = sources
    }
}

public struct ControllerKeyBinding: Codable, Hashable, Sendable, Identifiable {
    public var key: GameKeyboardKey
    public var sources: [ControllerInputSource]

    public var id: GameKeyboardKey { key }

    public init(key: GameKeyboardKey, sources: [ControllerInputSource]) {
        self.key = key
        self.sources = sources
    }
}

public struct ControllerHostBinding: Codable, Hashable, Sendable, Identifiable {
    public var action: HostControlAction
    public var sources: [ControllerInputSource]

    public var id: HostControlAction { action }

    public init(
        action: HostControlAction,
        sources: [ControllerInputSource]
    ) {
        self.action = action
        self.sources = sources
    }
}

/// A game control that one press switches on and the next one off
/// ("Alternar"), instead of acting only while it is held. Controller inputs
/// assigned to it latch, and so does the keyboard key itself.
public struct ControllerToggleTarget: Codable, Hashable, Sendable {
    public var action: GameInputAction?
    public var key: GameKeyboardKey?

    /// App actions (fast-forward) have their own on/off setting.
    public init?(_ target: ControllerBindingTarget) {
        switch target {
        case let .action(action): self.action = action
        case let .key(key): self.key = key
        case .host: return nil
        }
    }

    public var target: ControllerBindingTarget? {
        if let action { return .action(action) }
        if let key { return .key(key) }
        return nil
    }
}

public struct ControllerDeviceOverride: Codable, Hashable, Sendable, Identifiable {
    public var deviceGUID: String
    public var modelName: String?
    public var family: ControllerFamily
    public var bindings: [ControllerActionBinding]
    public var keyBindings: [ControllerKeyBinding]
    public var hostBindings: [ControllerHostBinding]

    public var id: String { deviceGUID }

    public init(
        deviceGUID: String,
        modelName: String? = nil,
        family: ControllerFamily = .generic,
        bindings: [ControllerActionBinding] = [],
        keyBindings: [ControllerKeyBinding] = [],
        hostBindings: [ControllerHostBinding] = []
    ) {
        self.deviceGUID = deviceGUID
        self.modelName = modelName
        self.family = family
        self.bindings = bindings
        self.keyBindings = keyBindings
        self.hostBindings = hostBindings
    }

    private enum CodingKeys: String, CodingKey {
        case deviceGUID, modelName, family, bindings, keyBindings, hostBindings
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deviceGUID = try container.decode(String.self, forKey: .deviceGUID)
        modelName = try container.decodeIfPresent(String.self, forKey: .modelName)
        family = try container.decodeIfPresent(ControllerFamily.self, forKey: .family) ?? .generic
        bindings = try container.decodeIfPresent([ControllerActionBinding].self, forKey: .bindings) ?? []
        keyBindings = try container.decodeIfPresent([ControllerKeyBinding].self, forKey: .keyBindings) ?? []
        hostBindings = try container.decodeIfPresent(
            [ControllerHostBinding].self,
            forKey: .hostBindings
        ) ?? []
    }
}

/// Versioned, game-owned defaults. These are shared by GameController on iOS
/// and SDL on macOS; only the final scancode injection differs per platform.
public struct GameInputPreset: Hashable, Sendable {
    public let revision: Int
    public let actionBindings: [ControllerActionBinding]
    public let keyBindings: [ControllerKeyBinding]
    public let recommendedTouchKeys: [GameKeyboardKey]

    public init(
        revision: Int = 1,
        actionBindings: [ControllerActionBinding] = [],
        keyBindings: [ControllerKeyBinding] = [],
        recommendedTouchKeys: [GameKeyboardKey] = []
    ) {
        self.revision = revision
        self.actionBindings = actionBindings
        self.keyBindings = keyBindings
        self.recommendedTouchKeys = recommendedTouchKeys
    }

    public static func preset(for profile: CertifiedXPGameProfile) -> GameInputPreset {
        func action(_ value: GameInputAction, _ source: ControllerInputSource) -> ControllerActionBinding {
            ControllerActionBinding(action: value, sources: [source])
        }
        func key(_ value: GameKeyboardKey, _ sources: [ControllerInputSource] = []) -> ControllerKeyBinding {
            ControllerKeyBinding(key: value, sources: sources)
        }
        let extendedLegacyKeys: [GameKeyboardKey] = [
            .s, .d, .leftShift, .a, .z, .q, .w, .tab, .m,
            .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12
        ]

        switch profile {
        case .pokemonNova:
            return GameInputPreset(
                actionBindings: [
                    action(.rgssC, .button(index: 0)), action(.rgssB, .button(index: 1)),
                    action(.rgssA, .button(index: 2)), action(.rgssX, .button(index: 9)),
                    action(.rgssY, .button(index: 10)),
                    ControllerActionBinding(action: .rgssL, sources: []),
                    ControllerActionBinding(action: .rgssR, sources: [])
                ],
                keyBindings: [.z, .a, .s].map { key($0) },
                recommendedTouchKeys: [.z, .a, .s]
            )
        case .pokemonRealidea:
            return GameInputPreset(
                actionBindings: [
                    action(.rgssC, .button(index: 0)), action(.rgssB, .button(index: 1)),
                    action(.rgssA, .button(index: 2)), action(.rgssZ, .button(index: 3)),
                    action(.rgssL, .button(index: 9)), action(.rgssR, .button(index: 10)),
                    action(.rgssX, .axis(index: 4, direction: .positive, deadZone: 0.2, threshold: 0.5, inverted: false)),
                    action(.rgssY, .axis(index: 5, direction: .positive, deadZone: 0.2, threshold: 0.5, inverted: false))
                ],
                keyBindings: [
                    key(.m, [.button(index: 6)]), key(.f, [.button(index: 7)]),
                    key(.v, [.button(index: 8)]), key(.leftControl), key(.leftAlt),
                    key(.f5), key(.f6), key(.f7), key(.f8), key(.f9),
                    key(.numpadMinus), key(.numpadPlus)
                ],
                recommendedTouchKeys: [
                    .leftShift, .a, .s, .d, .q, .w, .m, .f, .v,
                    .leftControl, .leftAlt, .f5, .f6, .f7, .numpadMinus, .numpadPlus
                ]
            )
        case .pokemonRelict:
            return GameInputPreset(
                actionBindings: [
                    action(.rgssC, .button(index: 0)), action(.rgssB, .button(index: 1)),
                    action(.rgssA, .button(index: 2)), action(.rgssZ, .button(index: 3)),
                    action(.rgssX, .button(index: 9)), action(.rgssY, .button(index: 10)),
                    action(.rgssL, .axis(index: 4, direction: .positive, deadZone: 0.2, threshold: 0.5, inverted: false)),
                    action(.rgssR, .axis(index: 5, direction: .positive, deadZone: 0.2, threshold: 0.5, inverted: false))
                ],
                keyBindings: [key(.leftAlt, [.button(index: 6)])] +
                    [.leftShift, .a, .s, .d, .q, .w].map { key($0) },
                recommendedTouchKeys: [.leftShift, .a, .s, .d, .q, .w, .leftAlt]
            )
        case .pokemonUranium, .pokemonReminiscencia:
            return GameInputPreset(
                keyBindings: extendedLegacyKeys.map { key($0) },
                recommendedTouchKeys: [.leftShift, .f5, .q, .w]
            )
        case .pokemonRejuvenation:
            return GameInputPreset(
                keyBindings: (extendedLegacyKeys + [.e, .f]).map { key($0) },
                recommendedTouchKeys: [.leftShift, .a, .s, .d, .q, .w, .tab]
            )
        case .pokemonZ, .pokemonAnil, .pokemonIberia, .pokemonOpalo,
             .pokemonTitan, .pokemonAfricanvs:
            return GameInputPreset()
        }
    }
}

/// A keyboard key that presses another key instead of itself. On Mac:
/// moving with W A S D, and the game's own keys moved off those letters.
public struct ControllerKeyRemap: Codable, Hashable, Sendable {
    public var from: GameKeyboardKey
    public var to: GameKeyboardKey

    public init(from: GameKeyboardKey, to: GameKeyboardKey) {
        self.from = from
        self.to = to
    }
}

public struct ControllerProfile: Codable, Hashable, Sendable {
    public static let schemaVersion = 4

    public var schemaVersion: Int
    public var appliedPresetRevision: Int?
    public var selectedDeviceGUID: String?
    public var baseBindings: [ControllerActionBinding]
    public var baseKeyBindings: [ControllerKeyBinding]
    public var baseHostBindings: [ControllerHostBinding]
    public var deviceOverrides: [ControllerDeviceOverride]
    /// Controls set to "Alternar"; the rest act while held. Shared by every
    /// controller model, like the game itself.
    public var toggleTargets: [ControllerToggleTarget]
    /// Mac: whether W A S D also move the player. Nil follows the game: on
    /// when it reads none of those letters.
    public var moveWithWASD: Bool?
    /// Keys that press another key instead, read by the engine. The Mac
    /// writes them from `moveWithWASD` and the game's controls.
    public var keyRemaps: [ControllerKeyRemap]?

    public init(
        schemaVersion: Int = Self.schemaVersion,
        appliedPresetRevision: Int? = nil,
        selectedDeviceGUID: String? = nil,
        baseBindings: [ControllerActionBinding] = [],
        baseKeyBindings: [ControllerKeyBinding] = [],
        baseHostBindings: [ControllerHostBinding] = [],
        deviceOverrides: [ControllerDeviceOverride] = [],
        toggleTargets: [ControllerToggleTarget] = [],
        moveWithWASD: Bool? = nil,
        keyRemaps: [ControllerKeyRemap]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.appliedPresetRevision = appliedPresetRevision
        self.selectedDeviceGUID = selectedDeviceGUID
        self.baseBindings = baseBindings
        self.baseKeyBindings = baseKeyBindings
        self.baseHostBindings = baseHostBindings
        self.deviceOverrides = deviceOverrides
        self.toggleTargets = toggleTargets
        self.moveWithWASD = moveWithWASD
        self.keyRemaps = keyRemaps
    }

    public func isToggled(_ target: ControllerBindingTarget) -> Bool {
        toggleTargets.contains { $0.target == target }
    }

    public mutating func setToggled(_ toggled: Bool, for target: ControllerBindingTarget) {
        toggleTargets.removeAll { $0.target == target }
        if toggled, let entry = ControllerToggleTarget(target) {
            toggleTargets.append(entry)
        }
    }

    public func bindings(for deviceGUID: String?) -> [ControllerActionBinding] {
        guard let deviceGUID,
              let override = deviceOverrides.first(where: { $0.deviceGUID == deviceGUID }) else {
            return baseBindings
        }
        return override.bindings
    }

    public func keyBindings(for deviceGUID: String?) -> [ControllerKeyBinding] {
        guard let deviceGUID,
              let override = deviceOverrides.first(where: { $0.deviceGUID == deviceGUID }) else {
            return baseKeyBindings
        }
        return override.keyBindings
    }

    public func hostBindings(for deviceGUID: String?) -> [ControllerHostBinding] {
        guard let deviceGUID,
              let override = deviceOverrides.first(where: {
                  $0.deviceGUID == deviceGUID
              })
        else {
            return baseHostBindings
        }
        return override.hostBindings
    }

    public func sources(for target: ControllerBindingTarget, deviceGUID: String? = nil) -> [ControllerInputSource] {
        switch target {
        case let .action(action):
            bindings(for: deviceGUID).first(where: { $0.action == action })?.sources ?? []
        case let .key(key):
            keyBindings(for: deviceGUID).first(where: { $0.key == key })?.sources ?? []
        case let .host(action):
            hostBindings(for: deviceGUID).first(where: {
                $0.action == action
            })?.sources ?? []
        }
    }

    public func conflicts(for bindings: [ControllerActionBinding]? = nil) -> [String: [GameInputAction]] {
        var owners: [String: [GameInputAction]] = [:]
        for binding in bindings ?? baseBindings {
            for source in binding.sources {
                owners[source.physicalIdentity, default: []].append(binding.action)
            }
        }
        return owners.filter { Set($0.value).count > 1 }
    }

    public func targetConflicts(deviceGUID: String? = nil) -> [String: [ControllerBindingTarget]] {
        var owners: [String: [ControllerBindingTarget]] = [:]
        for binding in bindings(for: deviceGUID) {
            for source in binding.sources {
                owners[source.physicalIdentity, default: []].append(.action(binding.action))
            }
        }
        for binding in keyBindings(for: deviceGUID) {
            for source in binding.sources {
                owners[source.physicalIdentity, default: []].append(.key(binding.key))
            }
        }
        for binding in hostBindings(for: deviceGUID) {
            for source in binding.sources {
                owners[source.physicalIdentity, default: []].append(
                    .host(binding.action)
                )
            }
        }
        return owners.filter { Set($0.value).count > 1 }
    }

    public func missingEssentialActions(for engine: EngineKind, deviceGUID: String? = nil) -> Set<GameInputAction> {
        let assigned = Set(bindings(for: deviceGUID).filter { !$0.sources.isEmpty }.map(\.action))
        return GameInputAction.essentialActions(for: engine).subtracting(assigned)
    }

    public static func `default`(for engine: EngineKind) -> ControllerProfile {
        let directions: [ControllerActionBinding] = [
            ControllerActionBinding(action: .left, sources: [
                .axis(index: 0, direction: .negative, deadZone: 0.2, threshold: 0.5, inverted: false),
                .hat(index: 0, direction: .negative)
            ]),
            ControllerActionBinding(action: .right, sources: [
                .axis(index: 0, direction: .positive, deadZone: 0.2, threshold: 0.5, inverted: false),
                .hat(index: 0, direction: .positive)
            ]),
            ControllerActionBinding(action: .up, sources: [
                .axis(index: 1, direction: .negative, deadZone: 0.2, threshold: 0.5, inverted: false),
                .hat(index: 1, direction: .negative)
            ]),
            ControllerActionBinding(action: .down, sources: [
                .axis(index: 1, direction: .positive, deadZone: 0.2, threshold: 0.5, inverted: false),
                .hat(index: 1, direction: .positive)
            ])
        ]
        switch engine.runtimeKind {
        case .rgss, .gm8:
            // GameMaker games open their menu with Enter (rgssZ), so it sits on Start/Menu
            // instead of the Guide button, which iOS often keeps for itself.
            let menuButton = engine.runtimeKind == .gm8 ? 6 : 5
            return ControllerProfile(baseBindings: directions + [
                ControllerActionBinding(action: .rgssA, sources: [.button(index: 2)]),
                ControllerActionBinding(action: .rgssB, sources: [.button(index: 1)]),
                ControllerActionBinding(action: .rgssC, sources: [.button(index: 0)]),
                ControllerActionBinding(action: .rgssX, sources: [.button(index: 3)]),
                ControllerActionBinding(action: .rgssY, sources: [.button(index: 4)]),
                ControllerActionBinding(action: .rgssZ, sources: [.button(index: menuButton)]),
                ControllerActionBinding(action: .rgssL, sources: [.button(index: 9)]),
                ControllerActionBinding(action: .rgssR, sources: [.button(index: 10)])
            ])
        case .html:
            return ControllerProfile(baseBindings: directions + [
                ControllerActionBinding(action: .accept, sources: [.button(index: 0)]),
                ControllerActionBinding(action: .cancel, sources: [.button(index: 1)]),
                ControllerActionBinding(action: .menu, sources: [.button(index: 3)]),
                ControllerActionBinding(action: .shift, sources: [.button(index: 2)]),
                ControllerActionBinding(action: .pageUp, sources: [.button(index: 9)]),
                ControllerActionBinding(action: .pageDown, sources: [.button(index: 10)])
            ])
        }
    }

    public static func `default`(
        for engine: EngineKind,
        gameProfile: CertifiedXPGameProfile?
    ) -> ControllerProfile {
        var profile = Self.default(for: engine)
        guard let gameProfile else { return profile }
        let preset = GameInputPreset.preset(for: gameProfile)
        for recommended in preset.actionBindings {
            if let index = profile.baseBindings.firstIndex(where: { $0.action == recommended.action }) {
                profile.baseBindings[index] = recommended
            } else {
                profile.baseBindings.append(recommended)
            }
        }
        profile.baseKeyBindings = preset.keyBindings
        profile.appliedPresetRevision = preset.revision
        return profile
    }

    /// Applies a newer recommendation only to missing or empty targets. This
    /// deliberately leaves every existing non-empty mapping untouched.
    public func applyingRecommendedPreset(for gameProfile: CertifiedXPGameProfile?) -> ControllerProfile {
        guard let gameProfile else { return self }
        let preset = GameInputPreset.preset(for: gameProfile)
        guard (appliedPresetRevision ?? 0) < preset.revision else { return self }
        var result = self

        var ownedSources = Set((
            result.baseBindings.flatMap(\.sources) +
                result.baseKeyBindings.flatMap(\.sources) +
                result.baseHostBindings.flatMap(\.sources)
        ).map(\.physicalIdentity))
        for recommended in preset.actionBindings {
            if let index = result.baseBindings.firstIndex(where: { $0.action == recommended.action }) {
                guard result.baseBindings[index].sources.isEmpty else { continue }
                let available = recommended.sources.filter { !ownedSources.contains($0.physicalIdentity) }
                result.baseBindings[index].sources = available
                ownedSources.formUnion(available.map(\.physicalIdentity))
            } else {
                let available = recommended.sources.filter { !ownedSources.contains($0.physicalIdentity) }
                result.baseBindings.append(.init(action: recommended.action, sources: available))
                ownedSources.formUnion(available.map(\.physicalIdentity))
            }
        }
        for recommended in preset.keyBindings {
            if let index = result.baseKeyBindings.firstIndex(where: { $0.key == recommended.key }) {
                guard result.baseKeyBindings[index].sources.isEmpty else { continue }
                let available = recommended.sources.filter { !ownedSources.contains($0.physicalIdentity) }
                result.baseKeyBindings[index].sources = available
                ownedSources.formUnion(available.map(\.physicalIdentity))
            } else {
                let available = recommended.sources.filter { !ownedSources.contains($0.physicalIdentity) }
                result.baseKeyBindings.append(.init(key: recommended.key, sources: available))
                ownedSources.formUnion(available.map(\.physicalIdentity))
            }
        }
        result.schemaVersion = Self.schemaVersion
        result.appliedPresetRevision = preset.revision
        return result
    }

    /// Rebinds one physical input and, by default, removes it from any other
    /// action so a conflict can never be persisted silently.
    public mutating func assign(
        _ source: ControllerInputSource,
        to action: GameInputAction,
        deviceGUID: String? = nil,
        replacingConflicts: Bool = true
    ) {
        func updated(_ bindings: [ControllerActionBinding]) -> [ControllerActionBinding] {
            var result = bindings
            if replacingConflicts {
                for index in result.indices {
                    result[index].sources.removeAll { $0.physicalIdentity == source.physicalIdentity }
                }
            }
            if let index = result.firstIndex(where: { $0.action == action }) {
                if !result[index].sources.contains(source) {
                    result[index].sources.append(source)
                }
            } else {
                result.append(ControllerActionBinding(action: action, sources: [source]))
            }
            return result
        }

        if let deviceGUID,
           let index = deviceOverrides.firstIndex(where: { $0.deviceGUID == deviceGUID }) {
            deviceOverrides[index].bindings = updated(deviceOverrides[index].bindings)
        } else {
            baseBindings = updated(baseBindings)
        }
    }

    public mutating func assign(
        _ source: ControllerInputSource,
        to target: ControllerBindingTarget,
        deviceGUID: String? = nil,
        replacingConflicts: Bool = true
    ) {
        switch target {
        case let .action(action):
            assign(source, to: action, deviceGUID: deviceGUID, replacingConflicts: replacingConflicts)
            if replacingConflicts {
                removeSourceFromKeyBindings(source, deviceGUID: deviceGUID)
                removeSourceFromHostBindings(source, deviceGUID: deviceGUID)
            }

        case let .key(key):
            func updated(
                _ bindings: [ControllerKeyBinding]
            ) -> [ControllerKeyBinding] {
                var result = bindings
                if replacingConflicts {
                    for index in result.indices {
                        result[index].sources.removeAll {
                            $0.physicalIdentity == source.physicalIdentity
                        }
                    }
                }
                if let index = result.firstIndex(where: { $0.key == key }) {
                    if !result[index].sources.contains(source) {
                        result[index].sources.append(source)
                    }
                } else {
                    result.append(ControllerKeyBinding(
                        key: key,
                        sources: [source]
                    ))
                }
                return result
            }

            if replacingConflicts {
                removeSourceFromActionBindings(source, deviceGUID: deviceGUID)
                removeSourceFromHostBindings(source, deviceGUID: deviceGUID)
            }
            if let deviceGUID,
               let index = deviceOverrides.firstIndex(where: {
                   $0.deviceGUID == deviceGUID
               }) {
                deviceOverrides[index].keyBindings = updated(
                    deviceOverrides[index].keyBindings
                )
            } else {
                baseKeyBindings = updated(baseKeyBindings)
            }

        case let .host(action):
            func updated(
                _ bindings: [ControllerHostBinding]
            ) -> [ControllerHostBinding] {
                var result = bindings
                if replacingConflicts {
                    for index in result.indices {
                        result[index].sources.removeAll {
                            $0.physicalIdentity == source.physicalIdentity
                        }
                    }
                }
                if let index = result.firstIndex(where: {
                    $0.action == action
                }) {
                    if !result[index].sources.contains(source) {
                        result[index].sources.append(source)
                    }
                } else {
                    result.append(ControllerHostBinding(
                        action: action,
                        sources: [source]
                    ))
                }
                return result
            }

            if replacingConflicts {
                removeSourceFromActionBindings(source, deviceGUID: deviceGUID)
                removeSourceFromKeyBindings(source, deviceGUID: deviceGUID)
            }
            if let deviceGUID,
               let index = deviceOverrides.firstIndex(where: {
                   $0.deviceGUID == deviceGUID
               }) {
                deviceOverrides[index].hostBindings = updated(
                    deviceOverrides[index].hostBindings
                )
            } else {
                baseHostBindings = updated(baseHostBindings)
            }
        }
    }

    /// Removes one physical source from an action without disturbing the
    /// remaining sources assigned to that action or any device-specific map.
    public mutating func remove(
        _ source: ControllerInputSource,
        from action: GameInputAction,
        deviceGUID: String? = nil
    ) {
        func updated(_ bindings: [ControllerActionBinding]) -> [ControllerActionBinding] {
            var result = bindings
            guard let index = result.firstIndex(where: { $0.action == action }) else {
                return result
            }
            result[index].sources.removeAll {
                $0.physicalIdentity == source.physicalIdentity
            }
            return result
        }

        if let deviceGUID,
           let index = deviceOverrides.firstIndex(where: { $0.deviceGUID == deviceGUID }) {
            deviceOverrides[index].bindings = updated(deviceOverrides[index].bindings)
        } else {
            baseBindings = updated(baseBindings)
        }
    }

    public mutating func remove(
        _ source: ControllerInputSource,
        from target: ControllerBindingTarget,
        deviceGUID: String? = nil
    ) {
        switch target {
        case let .action(action):
            remove(source, from: action, deviceGUID: deviceGUID)

        case let .key(key):
            func updated(
                _ bindings: [ControllerKeyBinding]
            ) -> [ControllerKeyBinding] {
                var result = bindings
                guard let index = result.firstIndex(where: {
                    $0.key == key
                }) else {
                    return result
                }
                result[index].sources.removeAll {
                    $0.physicalIdentity == source.physicalIdentity
                }
                return result
            }
            if let deviceGUID,
               let index = deviceOverrides.firstIndex(where: {
                   $0.deviceGUID == deviceGUID
               }) {
                deviceOverrides[index].keyBindings = updated(
                    deviceOverrides[index].keyBindings
                )
            } else {
                baseKeyBindings = updated(baseKeyBindings)
            }

        case let .host(action):
            func updated(
                _ bindings: [ControllerHostBinding]
            ) -> [ControllerHostBinding] {
                var result = bindings
                guard let index = result.firstIndex(where: {
                    $0.action == action
                }) else {
                    return result
                }
                result[index].sources.removeAll {
                    $0.physicalIdentity == source.physicalIdentity
                }
                return result
            }
            if let deviceGUID,
               let index = deviceOverrides.firstIndex(where: {
                   $0.deviceGUID == deviceGUID
               }) {
                deviceOverrides[index].hostBindings = updated(
                    deviceOverrides[index].hostBindings
                )
            } else {
                baseHostBindings = updated(baseHostBindings)
            }
        }
    }

    private mutating func removeSourceFromActionBindings(_ source: ControllerInputSource, deviceGUID: String?) {
        if let deviceGUID,
           let index = deviceOverrides.firstIndex(where: { $0.deviceGUID == deviceGUID }) {
            for bindingIndex in deviceOverrides[index].bindings.indices {
                deviceOverrides[index].bindings[bindingIndex].sources.removeAll {
                    $0.physicalIdentity == source.physicalIdentity
                }
            }
        } else {
            for index in baseBindings.indices {
                baseBindings[index].sources.removeAll { $0.physicalIdentity == source.physicalIdentity }
            }
        }
    }

    private mutating func removeSourceFromKeyBindings(_ source: ControllerInputSource, deviceGUID: String?) {
        if let deviceGUID,
           let index = deviceOverrides.firstIndex(where: { $0.deviceGUID == deviceGUID }) {
            for bindingIndex in deviceOverrides[index].keyBindings.indices {
                deviceOverrides[index].keyBindings[bindingIndex].sources.removeAll {
                    $0.physicalIdentity == source.physicalIdentity
                }
            }
        } else {
            for index in baseKeyBindings.indices {
                baseKeyBindings[index].sources.removeAll { $0.physicalIdentity == source.physicalIdentity }
            }
        }
    }

    private mutating func removeSourceFromHostBindings(
        _ source: ControllerInputSource,
        deviceGUID: String?
    ) {
        if let deviceGUID,
           let index = deviceOverrides.firstIndex(where: {
               $0.deviceGUID == deviceGUID
           }) {
            for bindingIndex in deviceOverrides[index].hostBindings.indices {
                deviceOverrides[index].hostBindings[bindingIndex]
                    .sources.removeAll {
                        $0.physicalIdentity == source.physicalIdentity
                    }
            }
        } else {
            for index in baseHostBindings.indices {
                baseHostBindings[index].sources.removeAll {
                    $0.physicalIdentity == source.physicalIdentity
                }
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case appliedPresetRevision
        case selectedDeviceGUID
        case baseBindings
        case baseKeyBindings
        case baseHostBindings
        case deviceOverrides
        case toggleTargets
        case moveWithWASD
        case keyRemaps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSchema = try container.decodeIfPresent(
            Int.self,
            forKey: .schemaVersion
        ) ?? 1
        guard (1...Self.schemaVersion).contains(decodedSchema) else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription:
                    "Unsupported controller profile schema \(decodedSchema)"
            )
        }
        schemaVersion = Self.schemaVersion
        appliedPresetRevision = try container.decodeIfPresent(Int.self, forKey: .appliedPresetRevision)
        selectedDeviceGUID = try container.decodeIfPresent(String.self, forKey: .selectedDeviceGUID)
        baseBindings = try container.decodeIfPresent([ControllerActionBinding].self, forKey: .baseBindings) ?? []
        baseKeyBindings = try container.decodeIfPresent([ControllerKeyBinding].self, forKey: .baseKeyBindings) ?? []
        baseHostBindings = try container.decodeIfPresent(
            [ControllerHostBinding].self,
            forKey: .baseHostBindings
        ) ?? []
        deviceOverrides = try container.decodeIfPresent([ControllerDeviceOverride].self, forKey: .deviceOverrides) ?? []
        toggleTargets = try container.decodeIfPresent([ControllerToggleTarget].self, forKey: .toggleTargets) ?? []
        moveWithWASD = try container.decodeIfPresent(Bool.self, forKey: .moveWithWASD)
        keyRemaps = try container.decodeIfPresent([ControllerKeyRemap].self, forKey: .keyRemaps)
    }
}

// MARK: - Certified runtime time scaling

public enum GameTimeScale: Int, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case normal = 1000
    case x125 = 1250
    case x150 = 1500
    case x200 = 2000
    case x300 = 3000
    case x400 = 4000

    public var id: Int { rawValue }
    public var multiplier: Double { Double(rawValue) / 1000 }

    public var displayName: String {
        switch self {
        case .normal: "×1"
        case .x125: "×1,25"
        case .x150: "×1,5"
        case .x200: "×2"
        case .x300: "×3"
        case .x400: "×4"
        }
    }

    /// The speeds offered by "Avance rápido", as on iPhone and iPad.
    public static let fastForwardSpeeds: [GameTimeScale] = [.x200, .x300, .x400]
}

public enum TurboInteractionMode: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case hold
    case toggle

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hold: "Mantener pulsado"
        case .toggle: "Alternar"
        }
    }
}

public enum TurboAudioPolicy: String, Codable, Hashable, Sendable {
    /// The engine keeps decoding in real time but ramps the listener to
    /// silence while turbo is effective. This avoids pitch-shift, clipping and
    /// stream reinitialization; certification must still prove that the game
    /// does not use audio timing as gameplay state.
    case mutedOutput

    /// Available only to a certification that proves the title tolerates its
    /// ordinary audio clock continuing while the logical clock is accelerated.
    case normalOutput
}

public struct TurboPreferences: Codable, Hashable, Sendable {
    /// Schema 2 makes the new-game control match an in-session on/off button:
    /// x2 with toggle interaction. Existing schema-1 selections and
    /// interaction modes are decoded and preserved verbatim.
    /// Enabling Turbo remains a separate, per-game consent because a speed
    /// preference is not permission to alter a running game.
    public static let schemaVersion = 2

    public var schemaVersion: Int
    public var selectedScale: GameTimeScale
    public var interactionMode: TurboInteractionMode
    public var audioPolicy: TurboAudioPolicy

    public init(
        schemaVersion: Int = Self.schemaVersion,
        selectedScale: GameTimeScale = .x200,
        interactionMode: TurboInteractionMode = .toggle,
        audioPolicy: TurboAudioPolicy = .mutedOutput
    ) {
        self.schemaVersion = schemaVersion
        self.selectedScale = selectedScale == .normal ? .x200 : selectedScale
        self.interactionMode = interactionMode
        self.audioPolicy = audioPolicy
    }

    public static let `default` = TurboPreferences()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case selectedScale
        case interactionMode
        case audioPolicy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSchema = try container.decode(
            Int.self,
            forKey: .schemaVersion
        )
        guard (1...Self.schemaVersion).contains(decodedSchema) else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription:
                    "Unsupported turbo-preferences schema \(decodedSchema)"
            )
        }
        let decodedScale = try container.decode(
            GameTimeScale.self,
            forKey: .selectedScale
        )
        guard decodedScale != .normal else {
            throw DecodingError.dataCorruptedError(
                forKey: .selectedScale,
                in: container,
                debugDescription:
                    "Turbo preference must select a non-normal factor"
            )
        }
        schemaVersion = Self.schemaVersion
        selectedScale = decodedScale
        interactionMode = try container.decode(
            TurboInteractionMode.self,
            forKey: .interactionMode
        )
        audioPolicy = try container.decode(
            TurboAudioPolicy.self,
            forKey: .audioPolicy
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.schemaVersion, forKey: .schemaVersion)
        try container.encode(selectedScale, forKey: .selectedScale)
        try container.encode(interactionMode, forKey: .interactionMode)
        try container.encode(audioPolicy, forKey: .audioPolicy)
    }
}

public enum TurboRuntimePlatform: String, Codable, Hashable, Sendable {
    case iOS
    case macOS
}

public enum TurboRuntimeBackend: String, Codable, Hashable, Sendable {
    case linkedMKXP
    case helperMKXP
}

public enum TurboNativeControlStrategy: String, Codable, Hashable, Sendable {
    /// The certified game/version has no independent speed-up mechanism.
    case hostOnly
    /// Reserved for a future game adapter that can prove both controls never
    /// become active together. It remains fail-closed in contract revision 1.
    case mutuallyExclusive
    /// Reserved for a profile-specific adapter that replaces the game's key.
    case hostReplacesGameControl
    /// The host must never offer turbo for this certificate.
    case unsupportedCombination
}

/// Stable, installation-independent identity of the timing-relevant runtime
/// configuration that was actually prepared for a certified launch. Callers
/// must omit paths, UUIDs and display titles and include every field capable of
/// changing script execution, pacing, renderer selection or turbo audio.
public enum TurboRuntimeConfigurationIdentity {
    public static let algorithm = "rpgmr-turbo-runtime-config-v1"

    public static func fingerprint(
        fields: [String: String]
    ) -> String {
        var material = Data()
        append(algorithm, to: &material)
        let ordered = fields.sorted { left, right in
            left.key.precomposedStringWithCanonicalMapping <
                right.key.precomposedStringWithCanonicalMapping
        }
        append(String(ordered.count), to: &material)
        for (key, value) in ordered {
            append(
                key.precomposedStringWithCanonicalMapping,
                to: &material
            )
            append(
                value.precomposedStringWithCanonicalMapping,
                to: &material
            )
        }
        return SHA256.hash(data: material)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func append(
        _ value: String,
        to material: inout Data
    ) {
        let bytes = Data(value.utf8)
        precondition(bytes.count <= Int(UInt32.max))
        var length = UInt32(bytes.count).bigEndian
        withUnsafeBytes(of: &length) {
            material.append(contentsOf: $0)
        }
        material.append(bytes)
    }
}

/// A separate, fail-closed attestation. A profile name never grants turbo:
/// the exact game, engine, host and effective runtime configuration
/// fingerprints, platform, backend and factor must all match.
private enum TurboCertificationJSONValidator {
    private static let maximumByteCount = 65_536
    private static let maximumDepth = 64

    static func validate(_ data: Data) throws {
        guard data.count <= maximumByteCount else {
            throw failure(
                "Turbo certificate exceeds \(maximumByteCount) bytes",
                offset: 0
            )
        }
        var parser = Parser(bytes: Array(data))
        try parser.parseDocument()
    }

    private static func failure(
        _ description: String,
        offset: Int
    ) -> DecodingError {
        DecodingError.dataCorrupted(
            DecodingError.Context(
                codingPath: [],
                debugDescription:
                    "\(description) at JSON byte offset \(offset)"
            )
        )
    }

    private struct Parser {
        let bytes: [UInt8]
        var offset = 0

        mutating func parseDocument() throws {
            skipWhitespace()
            try parseValue(depth: 0)
            skipWhitespace()
            guard offset == bytes.count else {
                throw error("Unexpected trailing JSON content")
            }
        }

        private mutating func parseValue(depth: Int) throws {
            guard depth <= TurboCertificationJSONValidator.maximumDepth,
                  let byte = current
            else {
                throw error(
                    current == nil
                        ? "Unexpected end of JSON"
                        : "JSON nesting limit exceeded"
                )
            }
            switch byte {
            case 0x7B:
                try parseObject(depth: depth)
            case 0x5B:
                try parseArray(depth: depth)
            case 0x22:
                _ = try parseString()
            case 0x74:
                try consumeLiteral([0x74, 0x72, 0x75, 0x65])
            case 0x66:
                try consumeLiteral([0x66, 0x61, 0x6C, 0x73, 0x65])
            case 0x6E:
                try consumeLiteral([0x6E, 0x75, 0x6C, 0x6C])
            case 0x2D, 0x30...0x39:
                try parseNumber()
            default:
                throw error("Invalid JSON value")
            }
        }

        private mutating func parseObject(depth: Int) throws {
            consume(0x7B)
            skipWhitespace()
            if consumeIfPresent(0x7D) {
                return
            }
            var keys = Set<String>()
            while true {
                guard current == 0x22 else {
                    throw error("JSON object key must be a string")
                }
                let key = try parseString()
                guard keys.insert(key).inserted else {
                    throw error("Duplicate JSON object key '\(key)'")
                }
                skipWhitespace()
                guard consumeIfPresent(0x3A) else {
                    throw error("Missing colon after JSON object key")
                }
                skipWhitespace()
                try parseValue(depth: depth + 1)
                skipWhitespace()
                if consumeIfPresent(0x7D) {
                    return
                }
                guard consumeIfPresent(0x2C) else {
                    throw error("Missing comma between JSON object members")
                }
                skipWhitespace()
            }
        }

        private mutating func parseArray(depth: Int) throws {
            consume(0x5B)
            skipWhitespace()
            if consumeIfPresent(0x5D) {
                return
            }
            while true {
                try parseValue(depth: depth + 1)
                skipWhitespace()
                if consumeIfPresent(0x5D) {
                    return
                }
                guard consumeIfPresent(0x2C) else {
                    throw error("Missing comma between JSON array values")
                }
                skipWhitespace()
            }
        }

        private mutating func parseString() throws -> String {
            let start = offset
            consume(0x22)
            while let byte = current {
                switch byte {
                case 0x22:
                    offset += 1
                    let encoded = Data(bytes[start..<offset])
                    do {
                        return try JSONDecoder().decode(
                            String.self,
                            from: encoded
                        )
                    } catch {
                        throw self.error("Invalid JSON string")
                    }
                case 0x5C:
                    offset += 1
                    guard let escape = current else {
                        throw error("Unterminated JSON escape")
                    }
                    switch escape {
                    case 0x22, 0x2F, 0x5C, 0x62, 0x66, 0x6E, 0x72, 0x74:
                        offset += 1
                    case 0x75:
                        offset += 1
                        for _ in 0..<4 {
                            guard let hex = current,
                                  isHexDigit(hex)
                            else {
                                throw error("Invalid JSON Unicode escape")
                            }
                            offset += 1
                        }
                    default:
                        throw error("Invalid JSON escape")
                    }
                case 0x00...0x1F:
                    throw error("Unescaped control byte in JSON string")
                default:
                    offset += 1
                }
            }
            throw error("Unterminated JSON string")
        }

        private mutating func parseNumber() throws {
            _ = consumeIfPresent(0x2D)
            guard let first = current else {
                throw error("Incomplete JSON number")
            }
            if first == 0x30 {
                offset += 1
                if let next = current,
                   isDecimalDigit(next)
                {
                    throw error("Leading zero in JSON number")
                }
            } else {
                guard first >= 0x31, first <= 0x39 else {
                    throw error("Invalid JSON number")
                }
                repeat {
                    offset += 1
                } while current.map(isDecimalDigit) == true
            }

            if consumeIfPresent(0x2E) {
                guard current.map(isDecimalDigit) == true else {
                    throw error("Missing JSON fractional digits")
                }
                repeat {
                    offset += 1
                } while current.map(isDecimalDigit) == true
            }

            if current == 0x65 || current == 0x45 {
                offset += 1
                if current == 0x2B || current == 0x2D {
                    offset += 1
                }
                guard current.map(isDecimalDigit) == true else {
                    throw error("Missing JSON exponent digits")
                }
                repeat {
                    offset += 1
                } while current.map(isDecimalDigit) == true
            }
        }

        private mutating func consumeLiteral(
            _ literal: [UInt8]
        ) throws {
            guard offset + literal.count <= bytes.count,
                  Array(bytes[offset..<(offset + literal.count)]) == literal
            else {
                throw error("Invalid JSON literal")
            }
            offset += literal.count
        }

        private mutating func skipWhitespace() {
            while let byte = current,
                  byte == 0x20 ||
                    byte == 0x09 ||
                    byte == 0x0A ||
                    byte == 0x0D
            {
                offset += 1
            }
        }

        private var current: UInt8? {
            offset < bytes.count ? bytes[offset] : nil
        }

        private mutating func consume(_ expected: UInt8) {
            precondition(current == expected)
            offset += 1
        }

        private mutating func consumeIfPresent(
            _ expected: UInt8
        ) -> Bool {
            guard current == expected else {
                return false
            }
            offset += 1
            return true
        }

        private func isDecimalDigit(_ byte: UInt8) -> Bool {
            byte >= 0x30 && byte <= 0x39
        }

        private func isHexDigit(_ byte: UInt8) -> Bool {
            isDecimalDigit(byte) ||
                (byte >= 0x41 && byte <= 0x46) ||
                (byte >= 0x61 && byte <= 0x66)
        }

        private func error(_ description: String) -> DecodingError {
            TurboCertificationJSONValidator.failure(
                description,
                offset: offset
            )
        }
    }
}

public struct TurboCertificationPolicy: Codable, Hashable, Sendable {
    public static let schemaVersion = 2

    public var schemaVersion: Int
    public var profileIdentifier: String
    public var platform: TurboRuntimePlatform
    public var backend: TurboRuntimeBackend
    public var gameContentFingerprint: String
    public var engineSourceFingerprint: String
    public var hostBuildFingerprint: String
    public var runtimeConfigurationAlgorithm: String
    public var runtimeConfigurationFingerprint: String
    public var allowedScales: Set<GameTimeScale>
    public var audioPolicy: TurboAudioPolicy
    public var nativeControlStrategy: TurboNativeControlStrategy
    public var certifiesWholeRuntime: Bool
    public var evidenceSHA256: String
    public var certifiedAt: Date

    public init(
        schemaVersion: Int = Self.schemaVersion,
        profileIdentifier: String,
        platform: TurboRuntimePlatform,
        backend: TurboRuntimeBackend,
        gameContentFingerprint: String,
        engineSourceFingerprint: String,
        hostBuildFingerprint: String,
        runtimeConfigurationAlgorithm: String =
            TurboRuntimeConfigurationIdentity.algorithm,
        runtimeConfigurationFingerprint: String,
        allowedScales: Set<GameTimeScale>,
        audioPolicy: TurboAudioPolicy = .mutedOutput,
        nativeControlStrategy: TurboNativeControlStrategy = .unsupportedCombination,
        certifiesWholeRuntime: Bool = false,
        evidenceSHA256: String,
        certifiedAt: Date
    ) {
        self.schemaVersion = schemaVersion
        self.profileIdentifier = profileIdentifier
        self.platform = platform
        self.backend = backend
        self.gameContentFingerprint = gameContentFingerprint
        self.engineSourceFingerprint = engineSourceFingerprint
        self.hostBuildFingerprint = hostBuildFingerprint
        self.runtimeConfigurationAlgorithm =
            runtimeConfigurationAlgorithm
        self.runtimeConfigurationFingerprint =
            runtimeConfigurationFingerprint
        self.allowedScales = allowedScales
        self.audioPolicy = audioPolicy
        self.nativeControlStrategy = nativeControlStrategy
        self.certifiesWholeRuntime = certifiesWholeRuntime
        self.evidenceSHA256 = evidenceSHA256
        self.certifiedAt = certifiedAt
    }

    public func allows(
        _ scale: GameTimeScale,
        profileIdentifier: String,
        platform: TurboRuntimePlatform,
        backend: TurboRuntimeBackend,
        gameContentFingerprint: String,
        engineSourceFingerprint: String,
        hostBuildFingerprint: String,
        runtimeConfigurationFingerprint: String
    ) -> Bool {
        schemaVersion == Self.schemaVersion &&
            Self.isValidProfileIdentifier(profileIdentifier) &&
            Self.isSHA256(evidenceSHA256) &&
            self.profileIdentifier == profileIdentifier &&
            self.platform == platform &&
            self.backend == backend &&
            Self.isSHA256(gameContentFingerprint) &&
            self.gameContentFingerprint == gameContentFingerprint &&
            Self.isSHA256(engineSourceFingerprint) &&
            self.engineSourceFingerprint == engineSourceFingerprint &&
            Self.isSHA256(hostBuildFingerprint) &&
            self.hostBuildFingerprint == hostBuildFingerprint &&
            runtimeConfigurationAlgorithm ==
                TurboRuntimeConfigurationIdentity.algorithm &&
            Self.isSHA256(runtimeConfigurationFingerprint) &&
            self.runtimeConfigurationFingerprint ==
                runtimeConfigurationFingerprint &&
            audioPolicy == .mutedOutput &&
            nativeControlStrategy == .hostOnly &&
            certifiesWholeRuntime &&
            certifiedAt <= Date().addingTimeInterval(300) &&
            !allowedScales.isEmpty &&
            !allowedScales.contains(.normal) &&
            allowedScales.contains(scale)
    }

    public static func isValidProfileIdentifier(_ value: String) -> Bool {
        !value.isEmpty &&
            value.utf8.count <= 128 &&
            value.utf8.allSatisfy {
                ($0 >= 48 && $0 <= 57) ||
                    ($0 >= 97 && $0 <= 122) ||
                    $0 == 45 ||
                    $0 == 95
            }
    }

    private static func isSHA256(_ value: String) -> Bool {
        value != String(repeating: "0", count: 64) &&
            value.utf8.count == 64 &&
            value.utf8.allSatisfy {
                ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102)
            }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion
        case profileIdentifier
        case platform
        case backend
        case gameContentFingerprint
        case engineSourceFingerprint
        case hostBuildFingerprint
        case runtimeConfigurationAlgorithm
        case runtimeConfigurationFingerprint
        case allowedScales
        case audioPolicy
        case nativeControlStrategy
        case certifiesWholeRuntime
        case evidenceSHA256
        case certifiedAt
    }

    private struct AnyCodingKey: CodingKey {
        let stringValue: String
        let intValue: Int?

        init?(stringValue: String) {
            self.stringValue = stringValue
            intValue = nil
        }

        init?(intValue: Int) {
            stringValue = String(intValue)
            self.intValue = intValue
        }
    }

    /// Decodes a bundled certificate without allowing Foundation to collapse
    /// repeated object keys before the schema can reject them.
    public static func decodeStrict(from data: Data) throws -> Self {
        try TurboCertificationJSONValidator.validate(data)
        return try JSONDecoder().decode(Self.self, from: data)
    }

    public init(from decoder: Decoder) throws {
        let discovered = try decoder.container(
            keyedBy: AnyCodingKey.self
        )
        let observedKeys = Set(
            discovered.allKeys.map(\.stringValue)
        )
        let requiredKeys = Set(
            CodingKeys.allCases.map(\.rawValue)
        )
        guard observedKeys == requiredKeys else {
            let missing = requiredKeys.subtracting(observedKeys).sorted()
            let unknown = observedKeys.subtracting(requiredKeys).sorted()
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription:
                        "Turbo certificate key mismatch; " +
                        "missing=\(missing), unknown=\(unknown)"
                )
            )
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSchemaVersion = try container.decode(
            Int.self,
            forKey: .schemaVersion
        )
        guard decodedSchemaVersion == Self.schemaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription:
                    "Unsupported turbo certificate schema " +
                    "\(decodedSchemaVersion)"
            )
        }
        let decodedProfileIdentifier = try container.decode(
            String.self,
            forKey: .profileIdentifier
        )
        guard Self.isValidProfileIdentifier(decodedProfileIdentifier) else {
            throw DecodingError.dataCorruptedError(
                forKey: .profileIdentifier,
                in: container,
                debugDescription:
                    "Invalid turbo certificate profile identifier"
            )
        }
        let decodedPlatform = try container.decode(
            TurboRuntimePlatform.self,
            forKey: .platform
        )
        let decodedBackend = try container.decode(
            TurboRuntimeBackend.self,
            forKey: .backend
        )
        guard (decodedPlatform == .iOS &&
               decodedBackend == .linkedMKXP) ||
                (decodedPlatform == .macOS &&
                 decodedBackend == .helperMKXP)
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .backend,
                in: container,
                debugDescription:
                    "Turbo certificate platform/backend mismatch"
            )
        }
        let decodedGameContentFingerprint = try container.decode(
            String.self,
            forKey: .gameContentFingerprint
        )
        let decodedEngineSourceFingerprint = try container.decode(
            String.self,
            forKey: .engineSourceFingerprint
        )
        let decodedHostBuildFingerprint = try container.decode(
            String.self,
            forKey: .hostBuildFingerprint
        )
        let decodedRuntimeConfigurationAlgorithm = try container.decode(
            String.self,
            forKey: .runtimeConfigurationAlgorithm
        )
        let decodedRuntimeConfigurationFingerprint = try container.decode(
            String.self,
            forKey: .runtimeConfigurationFingerprint
        )
        guard decodedRuntimeConfigurationAlgorithm ==
                TurboRuntimeConfigurationIdentity.algorithm
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .runtimeConfigurationAlgorithm,
                in: container,
                debugDescription:
                    "Unsupported turbo runtime configuration algorithm"
            )
        }
        let fingerprints = [
            decodedGameContentFingerprint,
            decodedEngineSourceFingerprint,
            decodedHostBuildFingerprint,
            decodedRuntimeConfigurationFingerprint,
        ]
        guard fingerprints.allSatisfy(Self.isSHA256) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription:
                        "Turbo certificate fingerprints must be " +
                        "non-zero lowercase SHA-256 values"
                )
            )
        }
        let decodedAllowedScales = try container.decode(
            [GameTimeScale].self,
            forKey: .allowedScales
        )
        let uniqueAllowedScales = Set(decodedAllowedScales)
        guard !decodedAllowedScales.isEmpty,
              uniqueAllowedScales.count == decodedAllowedScales.count,
              !uniqueAllowedScales.contains(.normal)
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .allowedScales,
                in: container,
                debugDescription:
                    "Turbo scales must be a unique non-empty subset " +
                    "of 1250, 1500 and 2000"
            )
        }
        let decodedAudioPolicy = try container.decode(
            TurboAudioPolicy.self,
            forKey: .audioPolicy
        )
        guard decodedAudioPolicy == .mutedOutput else {
            throw DecodingError.dataCorruptedError(
                forKey: .audioPolicy,
                in: container,
                debugDescription:
                    "Turbo certification requires muted output"
            )
        }
        let decodedNativeControlStrategy = try container.decode(
            TurboNativeControlStrategy.self,
            forKey: .nativeControlStrategy
        )
        guard decodedNativeControlStrategy == .hostOnly else {
            throw DecodingError.dataCorruptedError(
                forKey: .nativeControlStrategy,
                in: container,
                debugDescription:
                    "Turbo certification requires host-only control"
            )
        }
        let decodedCertifiesWholeRuntime = try container.decode(
            Bool.self,
            forKey: .certifiesWholeRuntime
        )
        guard decodedCertifiesWholeRuntime else {
            throw DecodingError.dataCorruptedError(
                forKey: .certifiesWholeRuntime,
                in: container,
                debugDescription:
                    "Turbo certificate must cover the whole runtime"
            )
        }
        let decodedEvidenceSHA256 = try container.decode(
            String.self,
            forKey: .evidenceSHA256
        )
        guard Self.isSHA256(decodedEvidenceSHA256) else {
            throw DecodingError.dataCorruptedError(
                forKey: .evidenceSHA256,
                in: container,
                debugDescription:
                    "Turbo evidence fingerprint must be a " +
                    "non-zero lowercase SHA-256"
            )
        }
        let certifiedAtText = try container.decode(
            String.self,
            forKey: .certifiedAt
        )
        let canonicalTimestampPattern =
            #"\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?Z\z"#
        guard certifiedAtText.range(
            of: canonicalTimestampPattern,
            options: .regularExpression
        ) != nil else {
            throw DecodingError.dataCorruptedError(
                forKey: .certifiedAt,
                in: container,
                debugDescription:
                    "certifiedAt must be canonical ISO-8601 UTC ending in Z"
            )
        }
        let wholeSeconds = ISO8601DateFormatter()
        wholeSeconds.formatOptions = [.withInternetDateTime]
        let fractionalSeconds = ISO8601DateFormatter()
        fractionalSeconds.formatOptions = [
            .withInternetDateTime,
            .withFractionalSeconds,
        ]
        guard let certifiedAt =
            wholeSeconds.date(from: certifiedAtText) ??
            fractionalSeconds.date(from: certifiedAtText)
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .certifiedAt,
                in: container,
                debugDescription: "certifiedAt is not a real ISO-8601 date"
            )
        }
        guard certifiedAt <= Date().addingTimeInterval(300) else {
            throw DecodingError.dataCorruptedError(
                forKey: .certifiedAt,
                in: container,
                debugDescription:
                    "certifiedAt must not be more than five minutes " +
                    "in the future"
            )
        }
        self.init(
            schemaVersion: decodedSchemaVersion,
            profileIdentifier: decodedProfileIdentifier,
            platform: decodedPlatform,
            backend: decodedBackend,
            gameContentFingerprint: decodedGameContentFingerprint,
            engineSourceFingerprint: decodedEngineSourceFingerprint,
            hostBuildFingerprint: decodedHostBuildFingerprint,
            runtimeConfigurationAlgorithm:
                decodedRuntimeConfigurationAlgorithm,
            runtimeConfigurationFingerprint:
                decodedRuntimeConfigurationFingerprint,
            allowedScales: uniqueAllowedScales,
            audioPolicy: decodedAudioPolicy,
            nativeControlStrategy: decodedNativeControlStrategy,
            certifiesWholeRuntime: decodedCertifiesWholeRuntime,
            evidenceSHA256: decodedEvidenceSHA256,
            certifiedAt: certifiedAt
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(profileIdentifier, forKey: .profileIdentifier)
        try container.encode(platform, forKey: .platform)
        try container.encode(backend, forKey: .backend)
        try container.encode(
            gameContentFingerprint,
            forKey: .gameContentFingerprint
        )
        try container.encode(
            engineSourceFingerprint,
            forKey: .engineSourceFingerprint
        )
        try container.encode(
            hostBuildFingerprint,
            forKey: .hostBuildFingerprint
        )
        try container.encode(
            runtimeConfigurationAlgorithm,
            forKey: .runtimeConfigurationAlgorithm
        )
        try container.encode(
            runtimeConfigurationFingerprint,
            forKey: .runtimeConfigurationFingerprint
        )
        try container.encode(
            allowedScales.sorted { $0.rawValue < $1.rawValue },
            forKey: .allowedScales
        )
        try container.encode(audioPolicy, forKey: .audioPolicy)
        try container.encode(
            nativeControlStrategy,
            forKey: .nativeControlStrategy
        )
        try container.encode(
            certifiesWholeRuntime,
            forKey: .certifiesWholeRuntime
        )
        try container.encode(evidenceSHA256, forKey: .evidenceSHA256)
        try container.encode(
            ISO8601DateFormatter().string(from: certifiedAt),
            forKey: .certifiedAt
        )
    }
}

// MARK: - Global defaults and per-game inheritance

public struct GameExperienceDefaults: Codable, Hashable, Sendable {
    public static let schemaVersion = 2

    public var schemaVersion: Int
    public var presentation: GamePresentationPreferences
    public var performanceHUD: PerformanceHUDPreferences
    public var turbo: TurboPreferences

    public init(
        schemaVersion: Int = Self.schemaVersion,
        presentation: GamePresentationPreferences = .default,
        performanceHUD: PerformanceHUDPreferences = .default,
        turbo: TurboPreferences = .default
    ) {
        self.schemaVersion = schemaVersion
        self.presentation = presentation
        self.performanceHUD = performanceHUD
        self.turbo = turbo
    }

    public static let `default` = GameExperienceDefaults()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, presentation, performanceHUD, turbo
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSchema = try container.decodeIfPresent(
            Int.self,
            forKey: .schemaVersion
        ) ?? 1
        guard (1...Self.schemaVersion).contains(decodedSchema) else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription:
                    "Unsupported experience-defaults schema \(decodedSchema)"
            )
        }
        schemaVersion = Self.schemaVersion
        presentation = try container.decodeIfPresent(
            GamePresentationPreferences.self,
            forKey: .presentation
        ) ?? .default
        performanceHUD = try container.decodeIfPresent(
            PerformanceHUDPreferences.self,
            forKey: .performanceHUD
        ) ?? .default
        turbo = try container.decodeIfPresent(
            TurboPreferences.self,
            forKey: .turbo
        ) ?? .default
    }
}

public struct GameExperienceOverrides: Codable, Hashable, Sendable {
    public static let schemaVersion = 2

    public var schemaVersion: Int
    public var presentation: GamePresentationOverrides
    public var performanceHUD: PerformanceHUDOverrides
    public var turbo: TurboPreferences?

    public init(
        schemaVersion: Int = Self.schemaVersion,
        presentation: GamePresentationOverrides = GamePresentationOverrides(),
        performanceHUD: PerformanceHUDOverrides = PerformanceHUDOverrides(),
        turbo: TurboPreferences? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.presentation = presentation
        self.performanceHUD = performanceHUD
        self.turbo = turbo
    }

    public func resolving(over defaults: GameExperienceDefaults) -> EffectiveGameExperience {
        EffectiveGameExperience(
            presentation: presentation.resolving(over: defaults.presentation),
            performanceHUD: performanceHUD.resolving(over: defaults.performanceHUD),
            turbo: turbo ?? defaults.turbo
        )
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, presentation, performanceHUD, turbo
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSchema = try container.decodeIfPresent(
            Int.self,
            forKey: .schemaVersion
        ) ?? 1
        guard (1...Self.schemaVersion).contains(decodedSchema) else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription:
                    "Unsupported experience-overrides schema \(decodedSchema)"
            )
        }
        schemaVersion = Self.schemaVersion
        presentation = try container.decodeIfPresent(
            GamePresentationOverrides.self,
            forKey: .presentation
        ) ?? GamePresentationOverrides()
        performanceHUD = try container.decodeIfPresent(
            PerformanceHUDOverrides.self,
            forKey: .performanceHUD
        ) ?? PerformanceHUDOverrides()
        turbo = try container.decodeIfPresent(
            TurboPreferences.self,
            forKey: .turbo
        )
    }
}

// MARK: - App appearance

public enum AppAppearanceMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case system, dark, light
    public var id: String { rawValue }
}

public enum AppAppearanceAccent: String, Codable, Sendable, CaseIterable, Identifiable {
    case fgplay, emerald, blue, violet, rose, orange, monochrome, custom
    public var id: String { rawValue }
}

public enum AppBackgroundStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    /// `scene`: a pixel landscape (`AppAppearancePreferences.sceneID`; by
    /// default FGplay's valley, which follows the hour).
    /// `custom`: a picture the player chose.
    case system, solid, softGradient, scene, custom
    public var id: String { rawValue }
}

/// The palette of FGplay's interface, after classic consoles.
public enum AppConsoleTheme: String, Codable, Sendable, CaseIterable, Identifiable {
    case fgplay, pocketGreen, pocketColor, classic8, super16, advance, mega16, grey32, virtualRed
    public var id: String { rawValue }
}

/// How games are drawn in the library.
public enum AppCartridgeStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case classic, pocket, super16, console64, advance, disc, cassette
    /// Illustrated cartridges: a picture frame with the artwork in its window.
    case pixelPocket, pixelEightBit, pixelSuper, pixelCard, pixelAdvance, pixelRedCard, pixelSixtyFour
    case realSuper, realFamily, realBlack, realPocket, realGrape, realCrystal, realTeal, realGold
    public var id: String { rawValue }
}

/// Where a cartridge's plastic colour comes from.
public enum AppCartridgeColorMode: String, Codable, Sendable, CaseIterable, Identifiable {
    /// The game's artwork, falling back to a stable colour per game.
    case artwork
    /// The console theme's plastics.
    case theme
    /// One colour the player chose.
    case custom
    public var id: String { rawValue }
}

/// The look of the on-screen game controls.
public enum AppControlSkin: String, Codable, Sendable, CaseIterable, Identifiable {
    /// `fgplay` is the console's pixel buttons; `round` the translucent
    /// circles FGplay had before them.
    case fgplay, round, pocket, super16, glass, neon, minimal
    /// Illustrated skins: pictures for the d-pad, the stick and the buttons.
    case classicRed, crystalBlue, eightBit, rainbow16, holo, arcade, bronze, snow
    case neonBlue, arcadeOrange, galaxy, pastel, copper, emerald, pearl, family
    public var id: String { rawValue }
}

/// What fills the screen around the game picture. `console` is a handheld's
/// shell in the colour of the game's cartridge.
public enum AppGameBackdrop: String, Codable, Sendable, CaseIterable, Identifiable {
    case console, black, scene, custom
    public var id: String { rawValue }
}

/// The logos the player can choose: the icon of the app and the mark inside it.
public enum AppLogo: String, Codable, Sendable, CaseIterable, Identifiable {
    case hero, grass, letters
    public var id: String { rawValue }
}

/// The hour of FGplay's valley: the real one, or always the same.
public enum AppLandscape: String, Codable, Sendable, CaseIterable, Identifiable {
    case automatic, day, dusk, night
    public var id: String { rawValue }

    /// Day from seven to seven, sunset until nine, then night.
    public static func current(at date: Date = Date(), calendar: Calendar = .current) -> AppLandscape {
        switch calendar.component(.hour, from: date) {
        case 7..<19: .day
        case 19..<21: .dusk
        default: .night
        }
    }

    /// The landscape to draw: never `automatic`.
    public func resolved(at date: Date = Date(), calendar: Calendar = .current) -> AppLandscape {
        self == .automatic ? Self.current(at: date, calendar: calendar) : self
    }
}

/// The place drawn around the library: FGplay's valley or another one.
public enum AppScenery: String, Codable, Sendable, CaseIterable, Identifiable {
    case valley, bedroom, arcade, beach, cabin, camp, rooftop, spaceship, seabed, garden, castle
    /// The places of a celebration, open all year for whoever chooses them.
    case christmas, newYear, valentine, halloween
    /// A different place every day.
    case surprise
    public var id: String { rawValue }

    /// The dates of a celebration, in the Gregorian calendar. They may go
    /// past the end of a year.
    public struct Season: Hashable, Sendable {
        /// A day of the year, as `month * 100 + day`; both are included.
        public let first: Int
        public let last: Int

        public init(first: Int, last: Int) {
            self.first = first
            self.last = last
        }

        public func contains(month: Int, day: Int) -> Bool {
            let today = month * 100 + day
            return first <= last ? (first...last).contains(today) : today >= first || today <= last
        }
    }

    /// When a celebration comes up by itself. These are the only dates of the
    /// app: everything else asks here.
    public var season: Season? {
        switch self {
        case .christmas: Season(first: 12_23, last: 12_26)
        case .newYear: Season(first: 12_31, last: 1_01)
        case .valentine: Season(first: 2_13, last: 2_14)
        case .halloween: Season(first: 10_30, last: 11_01)
        default: nil
        }
    }

    /// Every place that can be drawn, in gallery order.
    public static let places = allCases.filter { $0 != .surprise }
    /// The ones for any day of the year.
    public static let everyday = places.filter { $0.season == nil }
    public static let celebrations = places.filter { $0.season != nil }

    /// What is celebrated on that day where the player lives, whatever their
    /// own calendar is.
    public static func celebration(at date: Date = Date(), calendar: Calendar = .current) -> AppScenery? {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let today = gregorian.dateComponents([.month, .day], from: date)
        guard let month = today.month, let day = today.day else { return nil }
        return celebrations.first { $0.season?.contains(month: month, day: day) == true }
    }

    /// The place to draw: never `surprise`, which is a celebration only on its
    /// dates. The rest of the year two days in a row are never the same, and
    /// every place comes up before any of them repeats.
    public func resolved(at date: Date = Date(), calendar: Calendar = .current) -> AppScenery {
        guard self == .surprise else { return self }
        if let celebration = Self.celebration(at: date, calendar: calendar) { return celebration }
        let days = calendar.dateComponents(
            [.day], from: Date(timeIntervalSinceReferenceDate: 0), to: calendar.startOfDay(for: date)
        ).day ?? 0
        let count = Self.everyday.count
        return Self.everyday[((days * Self.stride) % count + count) % count]
    }

    /// Days apart jump to places that are not next to each other in the
    /// gallery; it shares no factor with their number.
    private static let stride: Int = {
        func shared(_ a: Int, _ b: Int) -> Int { b == 0 ? a : shared(b, a % b) }
        let count = everyday.count
        return (max(1, count * 2 / 5)...max(1, count)).first { shared($0, count) == 1 } ?? 1
    }()
}

public enum AppContrastMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case standard, high
    public var id: String { rawValue }
}

public struct AppRGBAColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    public static let emerald = AppRGBAColor(red: 0.10, green: 0.72, blue: 0.49)
    /// FGplay brand palette.
    public static let fgplayMint = AppRGBAColor(red: 0.27, green: 0.86, blue: 0.76)
    /// Deep enough for controls on light glass.
    public static let fgplaySky = AppRGBAColor(red: 0.09, green: 0.44, blue: 0.80)
    public static let fgplayNight = AppRGBAColor(red: 0.047, green: 0.043, blue: 0.15)
    public static let fgplayGold = AppRGBAColor(red: 1.0, green: 0.78, blue: 0.22)
    public static let white = AppRGBAColor(red: 1, green: 1, blue: 1)
    public static let black = AppRGBAColor(red: 0, green: 0, blue: 0)
}

public struct AppAppearancePreferences: Codable, Hashable, Sendable {
    /// 2 is the FGplay pixel world and 3 the console around the game; see
    /// `migratedToCurrentSchema()`.
    public static let schemaVersion = 3

    public var schemaVersion: Int
    public var mode: AppAppearanceMode
    public var accent: AppAppearanceAccent
    public var customAccent: AppRGBAColor
    public var background: AppBackgroundStyle
    public var backgroundColor: AppRGBAColor
    public var contrast: AppContrastMode
    public var touchControlColor: AppRGBAColor
    public var touchControlFillColor: AppRGBAColor
    public var touchControlOpacity: Double
    public var hudColor: AppRGBAColor
    public var hudFillColor: AppRGBAColor
    public var hudOpacity: Double
    /// Interface palette.
    public var theme: AppConsoleTheme
    /// Pixel landscape shown when `background == .scene`: `pixelWorld` is
    /// FGplay's valley, otherwise one of the bundled scenes.
    public var sceneID: String
    /// File name (in the app's appearance folder) of the player's picture
    /// for `background == .custom`.
    public var customBackgroundFile: String?
    public var cartridgeStyle: AppCartridgeStyle
    public var cartridgeColorMode: AppCartridgeColorMode
    public var cartridgeColor: AppRGBAColor
    /// Optional picture the player chose as cartridge plastic.
    public var customCartridgeFile: String?
    public var controlSkin: AppControlSkin
    public var gameBackdrop: AppGameBackdrop
    public var customGameBackdropFile: String?
    public var logo: AppLogo
    /// The hour drawn in the valley (`sceneID == pixelWorld`).
    public var landscape: AppLandscape
    /// The place drawn there, at that hour.
    public var scenery: AppScenery

    public static let pixelWorldSceneID = "pixelWorld"

    /// Moves to another place. The photo and the colours the player had stay
    /// saved, only out of sight.
    public mutating func move(to scenery: AppScenery) {
        self.scenery = scenery
        background = .scene
        sceneID = Self.pixelWorldSceneID
    }

    public init(
        schemaVersion: Int = Self.schemaVersion,
        mode: AppAppearanceMode = .system,
        accent: AppAppearanceAccent = .fgplay,
        customAccent: AppRGBAColor = .fgplaySky,
        background: AppBackgroundStyle = .scene,
        backgroundColor: AppRGBAColor = .fgplayNight,
        contrast: AppContrastMode = .standard,
        touchControlColor: AppRGBAColor = .white,
        touchControlFillColor: AppRGBAColor = .black,
        touchControlOpacity: Double = 0.78,
        hudColor: AppRGBAColor = .white,
        hudFillColor: AppRGBAColor = .black,
        hudOpacity: Double = 0.82,
        theme: AppConsoleTheme = .fgplay,
        sceneID: String = Self.pixelWorldSceneID,
        customBackgroundFile: String? = nil,
        cartridgeStyle: AppCartridgeStyle = .classic,
        cartridgeColorMode: AppCartridgeColorMode = .artwork,
        cartridgeColor: AppRGBAColor = AppRGBAColor(red: 0.84, green: 0.27, blue: 0.27),
        customCartridgeFile: String? = nil,
        controlSkin: AppControlSkin = .fgplay,
        gameBackdrop: AppGameBackdrop = .console,
        customGameBackdropFile: String? = nil,
        logo: AppLogo = .hero,
        landscape: AppLandscape = .automatic,
        scenery: AppScenery = .valley
    ) {
        self.schemaVersion = schemaVersion
        self.mode = mode
        self.accent = accent
        self.customAccent = customAccent
        self.background = background
        self.backgroundColor = backgroundColor
        self.contrast = contrast
        self.touchControlColor = touchControlColor
        self.touchControlFillColor = touchControlFillColor
        self.touchControlOpacity = min(max(touchControlOpacity, 0.2), 1)
        self.hudColor = hudColor
        self.hudFillColor = hudFillColor
        self.hudOpacity = min(max(hudOpacity, 0.2), 1)
        self.theme = theme
        self.sceneID = sceneID
        self.customBackgroundFile = customBackgroundFile
        self.cartridgeStyle = cartridgeStyle
        self.cartridgeColorMode = cartridgeColorMode
        self.cartridgeColor = cartridgeColor
        self.customCartridgeFile = customCartridgeFile
        self.controlSkin = controlSkin
        self.gameBackdrop = gameBackdrop
        self.customGameBackdropFile = customGameBackdropFile
        self.logo = logo
        self.landscape = landscape
        self.scenery = scenery
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, mode, accent, customAccent, background, backgroundColor, contrast
        case touchControlColor, touchControlFillColor, touchControlOpacity
        case hudColor, hudFillColor, hudOpacity
        case theme, sceneID, customBackgroundFile
        case cartridgeStyle, cartridgeColorMode, cartridgeColor, customCartridgeFile
        case controlSkin, gameBackdrop, customGameBackdropFile, logo, landscape, scenery
    }

    /// Every field falls back to its default, so a look saved by an older
    /// FGplay (or with a value this one does not know) keeps the rest of the
    /// player's choices instead of resetting them all.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AppAppearancePreferences()
        func value<T: Decodable>(_ key: CodingKeys, _ defaultValue: T) -> T {
            (try? values.decodeIfPresent(T.self, forKey: key)) ?? defaultValue
        }
        self.init(
            schemaVersion: value(.schemaVersion, 1),
            mode: value(.mode, fallback.mode),
            accent: value(.accent, fallback.accent),
            customAccent: value(.customAccent, fallback.customAccent),
            background: value(.background, fallback.background),
            backgroundColor: value(.backgroundColor, fallback.backgroundColor),
            contrast: value(.contrast, fallback.contrast),
            touchControlColor: value(.touchControlColor, fallback.touchControlColor),
            touchControlFillColor: value(.touchControlFillColor, fallback.touchControlFillColor),
            touchControlOpacity: value(.touchControlOpacity, fallback.touchControlOpacity),
            hudColor: value(.hudColor, fallback.hudColor),
            hudFillColor: value(.hudFillColor, fallback.hudFillColor),
            hudOpacity: value(.hudOpacity, fallback.hudOpacity),
            theme: value(.theme, fallback.theme),
            sceneID: value(.sceneID, fallback.sceneID),
            customBackgroundFile: value(.customBackgroundFile, fallback.customBackgroundFile),
            cartridgeStyle: value(.cartridgeStyle, fallback.cartridgeStyle),
            cartridgeColorMode: value(.cartridgeColorMode, fallback.cartridgeColorMode),
            cartridgeColor: value(.cartridgeColor, fallback.cartridgeColor),
            customCartridgeFile: value(.customCartridgeFile, fallback.customCartridgeFile),
            controlSkin: value(.controlSkin, fallback.controlSkin),
            gameBackdrop: value(.gameBackdrop, fallback.gameBackdrop),
            customGameBackdropFile: value(.customGameBackdropFile, fallback.customGameBackdropFile),
            logo: value(.logo, fallback.logo),
            landscape: value(.landscape, fallback.landscape),
            scenery: value(.scenery, fallback.scenery)
        )
    }

    public static let `default` = AppAppearancePreferences()

    /// Preferences saved before FGplay that still carry the untouched
    /// FGplay look adopt the FGplay palette; any colour the player
    /// actually chose is kept.
    public func adoptingBrandDefaultsIfUntouched() -> AppAppearancePreferences {
        let legacyBackground = AppRGBAColor(red: 0.035, green: 0.055, blue: 0.05)
        let untouchedRunner = accent == .emerald && background == .system
            && backgroundColor == legacyBackground
        // The first FGplay look (dark mode, night gradient) was a default too.
        let untouchedFirstFGplay = accent == .fgplay && background == .softGradient
            && backgroundColor == .fgplayNight && mode == .dark
        guard untouchedRunner || untouchedFirstFGplay else { return self }
        var upgraded = self
        upgraded.mode = .system
        upgraded.accent = .fgplay
        upgraded.background = .scene
        upgraded.backgroundColor = .fgplayNight
        return upgraded
    }

    /// Looks saved before the pixel world move to its scene and accent once,
    /// whatever was chosen then: the old palettes do not belong to the new
    /// design. Light or dark mode, contrast, touch controls and HUD colours
    /// stay as the player set them, and every later choice is respected.
    /// Black edges were what every game had, so they become the console once.
    public func migratedToCurrentSchema() -> AppAppearancePreferences {
        guard schemaVersion < Self.schemaVersion else { return self }
        var upgraded = self
        if schemaVersion < 2 {
            upgraded = adoptingBrandDefaultsIfUntouched()
            upgraded.accent = .fgplay
            upgraded.background = .scene
            upgraded.backgroundColor = .fgplayNight
        }
        if upgraded.gameBackdrop == .black { upgraded.gameBackdrop = .console }
        upgraded.schemaVersion = Self.schemaVersion
        return upgraded
    }

    public var resolvedAccent: AppRGBAColor {
        switch accent {
        case .fgplay: .fgplaySky
        case .emerald: .emerald
        case .blue: AppRGBAColor(red: 0.18, green: 0.52, blue: 0.96)
        case .violet: AppRGBAColor(red: 0.57, green: 0.35, blue: 0.93)
        case .rose: AppRGBAColor(red: 0.92, green: 0.28, blue: 0.48)
        case .orange: AppRGBAColor(red: 0.95, green: 0.47, blue: 0.14)
        case .monochrome: contrast == .high ? .white : AppRGBAColor(red: 0.70, green: 0.72, blue: 0.71)
        case .custom:
            // Accent controls must remain opaque. A translucent tint can make
            // SwiftUI composite a nominally light colour over a dark surface
            // while contrast calculations still see only its RGB channels.
            AppRGBAColor(
                red: customAccent.red,
                green: customAccent.green,
                blue: customAccent.blue,
                alpha: 1
            )
        }
    }
}

// MARK: - External game services

public enum GameExternalService: String, Codable, Sendable, CaseIterable, Identifiable {
    case uraniumOnlineCore
    case uraniumGTS
    case uraniumTrade
    case uraniumBattle
    case rejuvenationVersionCheck
    case rejuvenationUpdater
    case rejuvenationRichPresence
    case pokemonAnilVersionCheck
    case pokemonAnilUpdater
    public var id: String { rawValue }
}

public enum GameExternalServiceAvailability: String, Codable, Sendable, CaseIterable {
    case available
    case degraded
    case blockedByPolicy
    case requiresCredentials
    case serverUnavailable
}

public struct GameExternalServiceStatus: Codable, Hashable, Sendable, Identifiable {
    public var service: GameExternalService
    public var availability: GameExternalServiceAvailability
    public var message: String
    public var checkedAt: Date?

    public var id: GameExternalService { service }

    public init(
        service: GameExternalService,
        availability: GameExternalServiceAvailability,
        message: String,
        checkedAt: Date? = nil
    ) {
        self.service = service
        self.availability = availability
        self.message = message
        self.checkedAt = checkedAt
    }
}

public struct GameOnlineConsentPreferences: Codable, Hashable, Sendable {
    public static let schemaVersion = 1
    public var schemaVersion: Int
    public var enabledServices: Set<GameExternalService>

    public init(
        schemaVersion: Int = Self.schemaVersion,
        enabledServices: Set<GameExternalService> = []
    ) {
        self.schemaVersion = schemaVersion
        self.enabledServices = enabledServices
    }
}

public struct EffectiveGameExperience: Codable, Hashable, Sendable {
    public var presentation: GamePresentationPreferences
    public var performanceHUD: PerformanceHUDPreferences
    public var turbo: TurboPreferences

    public init(
        presentation: GamePresentationPreferences,
        performanceHUD: PerformanceHUDPreferences,
        turbo: TurboPreferences = .default
    ) {
        self.presentation = presentation
        self.performanceHUD = performanceHUD
        self.turbo = turbo
    }
}

// MARK: - Library verification and temporal parity

public enum LibraryVerificationState: String, Codable, Sendable, CaseIterable, Identifiable {
    case cached
    case verifying
    case available
    case changed
    case missing
    case invalid
    case permissionRequired

    public var id: String { rawValue }
}

public struct LibraryVerificationUpdate: Codable, Hashable, Sendable, Identifiable {
    public var gameID: UUID
    public var state: LibraryVerificationState
    public var checkedAt: Date
    public var message: String?

    public var id: UUID { gameID }

    public init(gameID: UUID, state: LibraryVerificationState, checkedAt: Date = Date(), message: String? = nil) {
        self.gameID = gameID
        self.state = state
        self.checkedAt = checkedAt
        self.message = message
    }
}

public struct BehaviorParityMetrics: Codable, Hashable, Sendable {
    public static let schemaVersion = 1
    public static let canonicalPokemonZGameID = UUID(
        uuidString: "580E7623-7994-41B1-9F2A-67411B3EAE8C"
    )!

    public enum ReferencePlatform: String, Codable, Sendable {
        case iOS
        case standaloneMac
        case runnerMac
    }

    public var schemaVersion: Int
    public var gameID: UUID
    public var capturedAt: Date
    public var platform: ReferencePlatform
    public var displayRefreshRate: Double
    public var targetFramesPerSecond: Double
    public var effectiveFramesPerSecond: Double
    public var frameTimeP95Milliseconds: Double
    public var maximumFrameTimeMilliseconds: Double
    public var logicTickP95Milliseconds: Double
    public var walkingTileMilliseconds: Double
    public var runningTileMilliseconds: Double
    public var timerRate: Double
    public var transitionDurationMilliseconds: Double
    public var audioDurationMilliseconds: Double
    public var inputLatencyP95Milliseconds: Double
    public var sampleDurationSeconds: Double
    public var sampleCount: Int
    public var profileFingerprint: String

    public init(
        schemaVersion: Int = Self.schemaVersion,
        gameID: UUID,
        capturedAt: Date = Date(),
        platform: ReferencePlatform,
        displayRefreshRate: Double,
        targetFramesPerSecond: Double,
        effectiveFramesPerSecond: Double,
        frameTimeP95Milliseconds: Double,
        maximumFrameTimeMilliseconds: Double,
        logicTickP95Milliseconds: Double,
        walkingTileMilliseconds: Double,
        runningTileMilliseconds: Double,
        timerRate: Double,
        transitionDurationMilliseconds: Double,
        audioDurationMilliseconds: Double,
        inputLatencyP95Milliseconds: Double,
        sampleDurationSeconds: Double,
        sampleCount: Int,
        profileFingerprint: String
    ) {
        self.schemaVersion = schemaVersion
        self.gameID = gameID
        self.capturedAt = capturedAt
        self.platform = platform
        self.displayRefreshRate = displayRefreshRate
        self.targetFramesPerSecond = targetFramesPerSecond
        self.effectiveFramesPerSecond = effectiveFramesPerSecond
        self.frameTimeP95Milliseconds = frameTimeP95Milliseconds
        self.maximumFrameTimeMilliseconds = maximumFrameTimeMilliseconds
        self.logicTickP95Milliseconds = logicTickP95Milliseconds
        self.walkingTileMilliseconds = walkingTileMilliseconds
        self.runningTileMilliseconds = runningTileMilliseconds
        self.timerRate = timerRate
        self.transitionDurationMilliseconds = transitionDurationMilliseconds
        self.audioDurationMilliseconds = audioDurationMilliseconds
        self.inputLatencyP95Milliseconds = inputLatencyP95Milliseconds
        self.sampleDurationSeconds = sampleDurationSeconds
        self.sampleCount = sampleCount
        self.profileFingerprint = profileFingerprint
    }

    public func temporalDeviation(from reference: BehaviorParityMetrics) -> BehaviorParityDeviation {
        BehaviorParityDeviation(
            walkingPercent: Self.percentDifference(walkingTileMilliseconds, reference.walkingTileMilliseconds),
            runningPercent: Self.percentDifference(runningTileMilliseconds, reference.runningTileMilliseconds),
            timerPercent: Self.percentDifference(timerRate, reference.timerRate),
            transitionPercent: Self.percentDifference(transitionDurationMilliseconds, reference.transitionDurationMilliseconds),
            audioPercent: Self.percentDifference(audioDurationMilliseconds, reference.audioDurationMilliseconds)
        )
    }

    /// Certification contract for Pokemon Z. Reference captures may be reused
    /// across the three cold runs, but Runner evidence must contain three
    /// actual samples and cover both 60 Hz and a distinct display refresh.
    public static func certifiesPokemonZ(
        _ evidence: [BehaviorParityMetrics],
        profileFingerprint: String
    ) -> Bool {
        let references = evidence.filter { $0.platform == .iOS }
        let standalone = evidence.filter { $0.platform == .standaloneMac }
        let runner = evidence.filter { $0.platform == .runnerMac }
        guard let reference = references.first,
              !standalone.isEmpty,
              runner.count >= 3,
              runner.contains(where: { abs($0.displayRefreshRate - 60) <= 1.0 }),
              runner.contains(where: { abs($0.displayRefreshRate - 60) >= 5.0 }) else {
            return false
        }

        let finiteAndPositive: (Double) -> Bool = { $0.isFinite && $0 > 0 }
        let allSamples = references + standalone + runner
        guard allSamples.allSatisfy({ sample in
            sample.schemaVersion == schemaVersion &&
                sample.gameID == canonicalPokemonZGameID &&
                sample.profileFingerprint == profileFingerprint &&
                finiteAndPositive(sample.displayRefreshRate) &&
                abs(sample.targetFramesPerSecond - 60) < 0.001 &&
                sample.effectiveFramesPerSecond >= 58.8 &&
                sample.frameTimeP95Milliseconds <= 20.83 &&
                sample.maximumFrameTimeMilliseconds <= 100 &&
                sample.logicTickP95Milliseconds <= 20.83 &&
                sample.inputLatencyP95Milliseconds <= (2.0 * 1_000.0 / 60.0) &&
                sample.sampleDurationSeconds >= 10 * 60 &&
                sample.sampleCount >= 300 &&
                finiteAndPositive(sample.walkingTileMilliseconds) &&
                finiteAndPositive(sample.runningTileMilliseconds) &&
                finiteAndPositive(sample.timerRate) &&
                finiteAndPositive(sample.transitionDurationMilliseconds) &&
                finiteAndPositive(sample.audioDurationMilliseconds)
        }) else {
            return false
        }

        return (standalone + runner).allSatisfy {
            $0.temporalDeviation(from: reference).satisfiesPokemonZThresholds
        }
    }

    private static func percentDifference(_ value: Double, _ reference: Double) -> Double {
        guard reference != 0 else { return value == 0 ? 0 : .infinity }
        return abs(value - reference) / abs(reference) * 100
    }
}

public struct BehaviorParityDeviation: Codable, Hashable, Sendable {
    public var walkingPercent: Double
    public var runningPercent: Double
    public var timerPercent: Double
    public var transitionPercent: Double
    public var audioPercent: Double

    public var satisfiesPokemonZThresholds: Bool {
        walkingPercent <= 3 && runningPercent <= 3 && timerPercent <= 2 &&
            transitionPercent <= 3 && audioPercent <= 3
    }

    public init(
        walkingPercent: Double,
        runningPercent: Double,
        timerPercent: Double,
        transitionPercent: Double,
        audioPercent: Double
    ) {
        self.walkingPercent = walkingPercent
        self.runningPercent = runningPercent
        self.timerPercent = timerPercent
        self.transitionPercent = transitionPercent
        self.audioPercent = audioPercent
    }
}
