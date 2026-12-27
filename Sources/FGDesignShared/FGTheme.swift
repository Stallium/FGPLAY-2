import PlayerCore
import SwiftUI

// Console themes: the same pixel design language in the colours of classic
// consoles. Every FG colour reads `FGPalette.current`, which the app sets
// from the player's appearance (AppConsoleTheme).

struct FGPalette: Equatable {
    var sky: UInt32
    var skyDeep: UInt32
    var grass: UInt32
    var grassDeep: UInt32
    /// Primary buttons and highlights (ink text on top).
    var sun: UInt32
    var sunDeep: UInt32
    /// Console plastic for chips and toolbars.
    var slate: UInt32
    var slateDeep: UInt32
    /// Outlines and text on light surfaces.
    var ink: UInt32
    var berry: UInt32
    var berryDeep: UInt32
    var night: UInt32
    var nightDeep: UInt32
    /// Text boxes and button faces (ink text on top).
    var paper: UInt32
    /// Plastics for game cartridges.
    var cartridges: [UInt32]

    func color(_ keyPath: KeyPath<FGPalette, UInt32>) -> Color {
        Color(rgb: self[keyPath: keyPath])
    }

    func rgba(_ keyPath: KeyPath<FGPalette, UInt32>) -> PixelTextRenderer.RGBA {
        let value = self[keyPath: keyPath]
        return .init(UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF))
    }

    /// A lighter version for pixel-text highlights.
    func lightRGBA(_ keyPath: KeyPath<FGPalette, UInt32>) -> PixelTextRenderer.RGBA {
        let value = self[keyPath: keyPath]
        func mix(_ channel: UInt32) -> UInt8 { UInt8(min(255, Int(channel) + (255 - Int(channel)) * 45 / 100)) }
        return .init(mix((value >> 16) & 0xFF), mix((value >> 8) & 0xFF), mix(value & 0xFF))
    }

    /// The palette everything draws with. Main thread only; set by the app
    /// when the appearance changes.
    nonisolated(unsafe) static var current = FGPalette.fgplay

    static func forTheme(_ theme: AppConsoleTheme) -> FGPalette {
        switch theme {
        case .fgplay: .fgplay
        case .pocketGreen: .pocketGreen
        case .pocketColor: .pocketColor
        case .classic8: .classic8
        case .super16: .super16
        case .advance: .advance
        case .mega16: .mega16
        case .grey32: .grey32
        case .virtualRed: .virtualRed
        }
    }

    /// The valley: ink plum, sunflower yellow, coral and lake green.
    static let fgplay = FGPalette(
        sky: 0x2E9E96, skyDeep: 0x1F746F, grass: 0x54B04A, grassDeep: 0x2C7A3C,
        sun: 0xFFC02E, sunDeep: 0xD98A12, slate: 0x5A3A5E, slateDeep: 0x3A2440,
        ink: 0x2B1D3A, berry: 0xE95F30, berryDeep: 0xB93F22, night: 0x2B2A5E, nightDeep: 0x17143A,
        paper: 0xFFF6DF,
        cartridges: [0xC2624A, 0x3F87C4, 0x4F9A5A, 0xB27A1E, 0x8E6CC6, 0x2E9E96]
    )

    /// The green-screen brick handheld of 1989.
    static let pocketGreen = FGPalette(
        sky: 0x306230, skyDeep: 0x0F380F, grass: 0x8BAC0F, grassDeep: 0x306230,
        sun: 0x9BBC0F, sunDeep: 0x6B8C0F, slate: 0x4A5A48, slateDeep: 0x2E3A2C,
        ink: 0x0F380F, berry: 0x9C2A5C, berryDeep: 0x641536, night: 0x1E3B1E, nightDeep: 0x0F2A12,
        paper: 0xDCE8B0,
        cartridges: [0x8A8C88, 0x6B8C0F, 0x306230, 0x9C2A5C, 0x4A5A48, 0xA6A89E]
    )

    /// The colour handheld: teal, berry, kiwi and dandelion shells.
    static let pocketColor = FGPalette(
        sky: 0x21A6B5, skyDeep: 0x137582, grass: 0x9BD13B, grassDeep: 0x5F8F1E,
        sun: 0xFFD23F, sunDeep: 0xD9A51C, slate: 0x5B2C83, slateDeep: 0x3B1A57,
        ink: 0x1A1430, berry: 0xE83A6B, berryDeep: 0xA5204A, night: 0x2A1A4F, nightDeep: 0x170E2E,
        paper: 0xFFF8EC,
        cartridges: [0xE83A6B, 0x21A6B5, 0x9BD13B, 0xFFD23F, 0x7A3FB0, 0xF2763A]
    )

    /// The grey-and-red 8-bit console.
    static let classic8 = FGPalette(
        sky: 0x2C6BD9, skyDeep: 0x1A4AA8, grass: 0x3FA34D, grassDeep: 0x237A31,
        sun: 0xE85A48, sunDeep: 0x9E2A20, slate: 0x4D4D4D, slateDeep: 0x2A2A2A,
        ink: 0x111111, berry: 0xC62828, berryDeep: 0x8A1A1A, night: 0x202024, nightDeep: 0x121214,
        paper: 0xEDEDED,
        cartridges: [0x9E9E9E, 0x5A5A5A, 0xD63A2E, 0x2C6BD9, 0x3FA34D, 0xC9A227]
    )

    /// The 16-bit console with the four coloured face buttons.
    static let super16 = FGPalette(
        sky: 0x6A5ACD, skyDeep: 0x4B3F9A, grass: 0x3EAA5A, grassDeep: 0x26803E,
        sun: 0xF2C230, sunDeep: 0xC08E14, slate: 0x8C8C99, slateDeep: 0x5E5E6B,
        ink: 0x1E1B2E, berry: 0xD8343F, berryDeep: 0x9C1F28, night: 0x2B2645, nightDeep: 0x17142A,
        paper: 0xECEBF2,
        cartridges: [0x9C9CA8, 0x6A5ACD, 0xD8343F, 0xF2C230, 0x3EAA5A, 0x2E6BD8]
    )

    /// The indigo widescreen handheld.
    static let advance = FGPalette(
        sky: 0x6F66D8, skyDeep: 0x4A41B0, grass: 0x59C9A5, grassDeep: 0x2E8F70,
        sun: 0xF7C548, sunDeep: 0xCC9520, slate: 0x3E3A7A, slateDeep: 0x26234F,
        ink: 0x15122E, berry: 0xEF5D8A, berryDeep: 0xB03762, night: 0x1F1A4A, nightDeep: 0x110E2B,
        paper: 0xF4F2FF,
        cartridges: [0x4A41B0, 0x8F86E8, 0xEF5D8A, 0x59C9A5, 0xF7C548, 0x2C2A3A]
    )

    /// The black 16-bit console with gold and red.
    static let mega16 = FGPalette(
        sky: 0x2F6FE0, skyDeep: 0x1C4AA8, grass: 0x3DBE5A, grassDeep: 0x237A39,
        sun: 0xF0B429, sunDeep: 0xB57F12, slate: 0x2A2A2E, slateDeep: 0x141416,
        ink: 0x0A0A0C, berry: 0xE0312B, berryDeep: 0xA11F1A, night: 0x141418, nightDeep: 0x08080A,
        paper: 0xEFEFEF,
        cartridges: [0x2A2A2E, 0x3A3A40, 0xE0312B, 0x2F6FE0, 0xF0B429, 0x6B6B73]
    )

    /// The grey 32-bit console and its four symbols.
    static let grey32 = FGPalette(
        sky: 0x3E7FD6, skyDeep: 0x285CA8, grass: 0x2EB872, grassDeep: 0x1E8452,
        sun: 0xE58BB4, sunDeep: 0xA8547C, slate: 0x8E8C88, slateDeep: 0x5F5D59,
        ink: 0x1C1C1E, berry: 0xE04A4A, berryDeep: 0xA32E2E, night: 0x26262A, nightDeep: 0x141416,
        paper: 0xF5F4F0,
        cartridges: [0x1C1C1E, 0x8E8C88, 0x3E7FD6, 0x2EB872, 0xE04A4A, 0xE58BB4]
    )

    /// The red-on-black stereoscopic console.
    static let virtualRed = FGPalette(
        sky: 0xD11A1A, skyDeep: 0x8E0B0B, grass: 0xE05050, grassDeep: 0x9E1E1E,
        sun: 0xFF4A4A, sunDeep: 0xA80F0F, slate: 0x2A0505, slateDeep: 0x140202,
        ink: 0x000000, berry: 0xFF6B6B, berryDeep: 0xB02020, night: 0x1A0000, nightDeep: 0x0A0000,
        paper: 0xFFDCDC,
        cartridges: [0xD11A1A, 0x8E0B0B, 0x3A0A0A, 0xFF5A5A, 0x600505, 0xB01515]
    )
}

private struct FGPaletteKey: EnvironmentKey {
    static let defaultValue = FGPalette.fgplay
}

extension EnvironmentValues {
    /// The active palette. Pixel pieces read it so they redraw when the
    /// player switches console theme (their colours come from FG/current).
    var fgPalette: FGPalette {
        get { self[FGPaletteKey.self] }
        set { self[FGPaletteKey.self] = newValue }
    }
}

extension FGPalette {
    /// Makes `palette` the one FG colours resolve to. Returns nothing so a
    /// view body can call it before its children draw.
    @discardableResult
    static func activate(_ palette: FGPalette) -> Bool {
        if current != palette { current = palette }
        return true
    }
}

extension AppConsoleTheme {
    var displayName: String {
        switch self {
        case .fgplay: "FGplay"
        case .pocketGreen: "Ladrillo verde"
        case .pocketColor: "Portátil color"
        case .classic8: "Clásica 8 bits"
        case .super16: "Sobremesa 16 bits"
        case .advance: "Portátil avanzada"
        case .mega16: "Negra 16 bits"
        case .grey32: "Gris 32 bits"
        case .virtualRed: "Rojo virtual"
        }
    }

    var palette: FGPalette { FGPalette.forTheme(self) }
}

// MARK: - Backdrop

/// What FGSceneBackground paints behind the library and settings.
enum FGBackdropSource: Equatable {
    /// The icon's world: day in light mode, night in dark mode.
    case pixelWorld
    /// A bundled pixel scene ("Meadow" draws FGPixelMeadow / FGPixelMeadowWide).
    case scene(String)
    /// A picture the player chose.
    case picture(CGImage)
    case color(Color)
    case gradient(Color, Color)
    case clear

    static func == (lhs: FGBackdropSource, rhs: FGBackdropSource) -> Bool {
        switch (lhs, rhs) {
        case (.pixelWorld, .pixelWorld), (.clear, .clear): true
        case let (.scene(a), .scene(b)): a == b
        case let (.picture(a), .picture(b)): a === b
        case let (.color(a), .color(b)): a == b
        case let (.gradient(a1, a2), .gradient(b1, b2)): a1 == b1 && a2 == b2
        default: false
        }
    }
}

private struct FGBackdropKey: EnvironmentKey {
    static let defaultValue: FGBackdropSource = .pixelWorld
}

/// The bundled pixel scenes, in gallery order.
enum FGPixelScene: String, CaseIterable, Identifiable {
    case meadow = "Meadow", starLake = "StarLake", forest = "Forest", beach = "Beach"
    case snow = "Snow", desert = "Desert", neon = "Neon", crystal = "Crystal"
    case space = "Space", ocean = "Ocean", autumn = "Autumn", volcano = "Volcano"
    case crystalGrotto = "CrystalGrotto", moonCastle = "MoonCastle", lavaRealm = "LavaRealm"
    case forestRuins = "ForestRuins", skyIslands = "SkyIslands", mushroomVillage = "MushroomVillage"
    case aurora = "Aurora", desertTemple = "DesertTemple", skySanctuary = "SkySanctuary"
    case sunkenCity = "SunkenCity"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .meadow: "Pradera al atardecer"
        case .starLake: "Lago estrellado"
        case .forest: "Bosque profundo"
        case .beach: "Playa tropical"
        case .snow: "Cumbres nevadas"
        case .desert: "Desierto dorado"
        case .neon: "Ciudad neón"
        case .crystal: "Cueva de cristal"
        case .space: "Espacio profundo"
        case .ocean: "Bajo el mar"
        case .autumn: "Otoño"
        case .volcano: "Volcán"
        case .crystalGrotto: "Gruta de cristal"
        case .moonCastle: "Castillo nocturno"
        case .lavaRealm: "Reino de lava"
        case .forestRuins: "Ruinas del bosque"
        case .skyIslands: "Islas del cielo"
        case .mushroomVillage: "Aldea de las setas"
        case .aurora: "Aurora boreal"
        case .desertTemple: "Templo del desierto"
        case .skySanctuary: "Santuario celeste"
        case .sunkenCity: "Ciudad sumergida"
        }
    }

    /// The picture of a scene that is not painted by `FGVista`.
    func pictureName(wide: Bool) -> String { "FGPixel\(rawValue)\(wide ? "Wide" : "")" }
}

extension EnvironmentValues {
    var fgBackdrop: FGBackdropSource {
        get { self[FGBackdropKey.self] }
        set { self[FGBackdropKey.self] = newValue }
    }
}

// MARK: - Cartridges

private struct FGCartridgeLookKey: EnvironmentKey {
    static let defaultValue = FGCartridgeLook()
}

/// How FGCartridgeShell draws a game: its shape and, optionally, a picture
/// the player chose as plastic.
struct FGCartridgeLook: Equatable {
    var style: AppCartridgeStyle = .classic
    var texture: CGImage?

    static func == (lhs: FGCartridgeLook, rhs: FGCartridgeLook) -> Bool {
        lhs.style == rhs.style && lhs.texture === rhs.texture
    }
}

extension EnvironmentValues {
    var fgCartridgeLook: FGCartridgeLook {
        get { self[FGCartridgeLookKey.self] }
        set { self[FGCartridgeLookKey.self] = newValue }
    }
}

extension AppCartridgeStyle {
    var displayName: String {
        switch self {
        case .classic: "Clásico FGplay"
        case .pocket: "Portátil"
        case .super16: "Sobremesa 16 bits"
        case .console64: "Consola 64"
        case .advance: "Portátil avanzada"
        case .disc: "Disco en caja"
        case .cassette: "Casete"
        default: illustratedName ?? rawValue
        }
    }
}
