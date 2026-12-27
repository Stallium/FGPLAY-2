import Foundation

public enum RuntimeKind: String, Codable, Sendable, CaseIterable {
    case rgss
    case html
    /// FGplay's native GameMaker 8 runtime (GM8Runtime).
    case gm8
}

public enum EngineKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case rgssXP
    case rgssVX
    case rgssVXAce
    case rmmv
    case rmmz
    case gameMaker8

    public var id: String { rawValue }

    public var runtimeKind: RuntimeKind {
        switch self {
        case .rgssXP, .rgssVX, .rgssVXAce:
            return .rgss
        case .rmmv, .rmmz:
            return .html
        case .gameMaker8:
            return .gm8
        }
    }

    public var displayName: String {
        switch self {
        case .rgssXP:
            return "RPG Maker XP"
        case .rgssVX:
            return "RPG Maker VX"
        case .rgssVXAce:
            return "RPG Maker VX Ace"
        case .rmmv:
            return "RPG Maker MV"
        case .rmmz:
            return "RPG Maker MZ"
        case .gameMaker8:
            return "GameMaker 8"
        }
    }
}

public enum GameSourceMode: String, Codable, Sendable, CaseIterable {
    case external
    case imported
}

public enum RGSSRubyVersion: String, Codable, Sendable, CaseIterable, Identifiable {
    case ruby18
    case ruby19
    case ruby30

    public var id: String { rawValue }
}

public enum RuntimeSelectionMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case automatic
    case manual

    public var id: String { rawValue }
}

public enum RGSSFramePacingMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case legacyFixed
    case engineDefault
    case displayRefresh
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .legacyFixed:
            return "Legado"
        case .engineDefault:
            return "Compatibilidad"
        case .displayRefresh:
            return "Suavidad pantalla"
        case .custom:
            return "Personalizado"
        }
    }
}

public struct ScreenSize: Codable, Hashable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public static func defaultForEngine(_ engine: EngineKind) -> ScreenSize {
        switch engine {
        case .rgssXP, .rgssVX, .rgssVXAce:
            return ScreenSize(width: 640, height: 480)
        case .rmmv, .rmmz:
            return ScreenSize(width: 816, height: 624)
        case .gameMaker8:
            return ScreenSize(width: 640, height: 480)
        }
    }
}
