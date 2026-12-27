import IOSRuntimeKit
import PlayerCore
import SwiftUI

// In-game pieces in the FGplay style: the icon's d-pad and the slate chips
// of the top bar.

/// A plus-shaped d-pad outline.
struct FGDpadShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let arm = side * 0.36
        let x0 = rect.midX - side / 2, y0 = rect.midY - side / 2
        let a = (side - arm) / 2
        var p = Path()
        p.move(to: CGPoint(x: x0 + a, y: y0))
        p.addLine(to: CGPoint(x: x0 + a + arm, y: y0))
        p.addLine(to: CGPoint(x: x0 + a + arm, y: y0 + a))
        p.addLine(to: CGPoint(x: x0 + side, y: y0 + a))
        p.addLine(to: CGPoint(x: x0 + side, y: y0 + a + arm))
        p.addLine(to: CGPoint(x: x0 + a + arm, y: y0 + a + arm))
        p.addLine(to: CGPoint(x: x0 + a + arm, y: y0 + side))
        p.addLine(to: CGPoint(x: x0 + a, y: y0 + side))
        p.addLine(to: CGPoint(x: x0 + a, y: y0 + a + arm))
        p.addLine(to: CGPoint(x: x0, y: y0 + a + arm))
        p.addLine(to: CGPoint(x: x0, y: y0 + a))
        p.addLine(to: CGPoint(x: x0 + a, y: y0 + a))
        p.closeSubpath()
        return p
    }
}

/// The d-pad drawn like the one on the FGplay icon; held directions light up.
struct FGDpadView: View {
    var activeKeys: Set<IOSInputKey>
    var opacity: Double = 1
    var skin: AppControlSkin = .fgplay

    var body: some View {
        if let picture = skin.artwork?.dpad {
            pictureBody(picture)
        } else {
            drawnBody
        }
    }

    /// An illustrated d-pad; held directions glow over the picture.
    private func pictureBody(_ picture: String) -> some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let offset = side * 0.33
            ZStack {
                Image(picture)
                    .resizable()
                    .interpolation(skin.artwork?.interpolation ?? .high)
                    .scaledToFit()
                ForEach([(IOSInputKey.up, CGSize(width: 0, height: -offset)),
                         (.right, CGSize(width: offset, height: 0)),
                         (.down, CGSize(width: 0, height: offset)),
                         (.left, CGSize(width: -offset, height: 0))], id: \.0) { key, shift in
                    Circle()
                        .fill(RadialGradient(colors: [.white.opacity(0.75), .white.opacity(0)],
                                             center: .center, startRadius: 0, endRadius: side * 0.17))
                        .frame(width: side * 0.34, height: side * 0.34)
                        .offset(shift)
                        .opacity(activeKeys.contains(key) ? 1 : 0)
                        .blendMode(.plusLighter)
                }
            }
            .frame(width: side, height: side)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .opacity(opacity)
        }
        .accessibilityHidden(true)
    }

    private var drawnBody: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let arm = side * 0.36
            let offset = side * 0.34
            let look = skin.stick
            ZStack {
                FGDpadShape()
                    .fill(LinearGradient(colors: [look.top, look.bottom], startPoint: .top, endPoint: .bottom))
                FGDpadShape()
                    .fill(LinearGradient(colors: [.white.opacity(look.gloss), .clear], startPoint: .top, endPoint: .center))
                    .padding(3)
                FGDpadShape().stroke(look.rim, lineWidth: look.rimWidth + 1)
                    .shadow(color: look.glow ?? .clear, radius: look.glow == nil ? 0 : 6)
                Circle()
                    .fill(look.bottom)
                    .frame(width: arm * 0.45, height: arm * 0.45)
                arrow(.up, rotation: 0).offset(y: -offset)
                arrow(.right, rotation: 90).offset(x: offset)
                arrow(.down, rotation: 180).offset(y: offset)
                arrow(.left, rotation: 270).offset(x: -offset)
            }
            .frame(width: side, height: side)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .opacity(opacity)
        }
        .accessibilityHidden(true)
    }

    private func arrow(_ key: IOSInputKey, rotation: Double) -> some View {
        Image(systemName: "arrowtriangle.up.fill")
            .font(.system(size: 13, weight: .black))
            .foregroundStyle(activeKeys.contains(key) ? skin.stick.activeArrow : skin.stick.arrow)
            .rotationEffect(.degrees(rotation))
    }
}

// MARK: - Control skins

/// How one face button looks in a control skin.
struct FGControlFace {
    var fill: Color
    var pressedFill: Color
    var rim: Color
    var rimWidth: CGFloat
    /// Opacity of the glossy top half.
    var gloss: Double
    var symbol: Color
    var pressedSymbol: Color
    var glow: Color?
}

/// The pictures of an illustrated control skin. Buttons come blank: FGplay
/// writes each control's own label on them.
struct FGControlArtwork {
    var dpad: String?
    /// A round stick base; without one the stick gets a drawn base.
    var base: String?
    /// The stick's cap; without one it uses the first button.
    var knob: String?
    /// The main button first; the other buttons share the rest.
    var faces: [String]
    /// Labels in dark ink on light buttons.
    var darkSymbol: Bool
    var isPixelArt: Bool

    var interpolation: Image.Interpolation { isPixelArt ? .medium : .high }

    func face(label: String, isMain: Bool) -> String {
        guard faces.count > 1, !isMain else { return faces[0] }
        let others = faces.dropFirst()
        let index = label.unicodeScalars.reduce(0) { $0 &+ Int($1.value) } % others.count
        return others[others.startIndex + index]
    }

    var symbol: Color { darkSymbol ? FG.ink : .white }
    var symbolShadow: Color { darkSymbol ? .white.opacity(0.8) : .black.opacity(0.85) }
}

/// How the d-pad, the stick and their arrows look in a control skin.
struct FGControlStick {
    var top: Color
    var bottom: Color
    var rim: Color
    var rimWidth: CGFloat
    var gloss: Double
    var arrow: Color
    var activeArrow: Color
    var glow: Color?
}

extension AppControlSkin {
    var displayName: String {
        switch self {
        case .fgplay: "FGplay"
        case .round: "FGplay clásico"
        case .pocket: "Portátil"
        case .super16: "16 bits"
        case .glass: "Cristal"
        case .neon: "Neón"
        case .minimal: "Mínimo"
        case .classicRed: "Clásico rojo"
        case .crystalBlue: "Cristal azul"
        case .eightBit: "8 bits"
        case .rainbow16: "Arcoíris 16"
        case .holo: "Holográfico"
        case .arcade: "Recreativa"
        case .bronze: "Bronce"
        case .snow: "Nieve"
        case .neonBlue: "Neón azul"
        case .arcadeOrange: "Recreativa naranja"
        case .galaxy: "Galaxia"
        case .pastel: "Pastel"
        case .copper: "Cobre"
        case .emerald: "Esmeralda"
        case .pearl: "Perla"
        case .family: "Familiar"
        }
    }

    /// Whether its buttons take the colours chosen in Appearance.
    var takesPlayerColors: Bool { self == .fgplay || self == .round }

    /// The pictures of an illustrated skin; nil for the drawn ones.
    var artwork: FGControlArtwork? {
        switch self {
        case .fgplay, .round, .pocket, .super16, .glass, .neon, .minimal: nil
        case .classicRed: FGControlArtwork(dpad: "FGSkinClassicRedDpad", base: nil, knob: nil, faces: ["FGSkinClassicRedFace1", "FGSkinClassicRedFace2"], darkSymbol: false, isPixelArt: true)
        case .crystalBlue: FGControlArtwork(dpad: "FGSkinCrystalBlueDpad", base: nil, knob: nil, faces: ["FGSkinCrystalBlueFace1", "FGSkinCrystalBlueFace2"], darkSymbol: false, isPixelArt: false)
        case .eightBit: FGControlArtwork(dpad: "FGSkinEightBitDpad", base: nil, knob: nil, faces: ["FGSkinEightBitFace1", "FGSkinEightBitFace2"], darkSymbol: false, isPixelArt: true)
        case .rainbow16: FGControlArtwork(dpad: "FGSkinRainbow16Dpad", base: nil, knob: nil, faces: ["FGSkinRainbow16Face1", "FGSkinRainbow16Face2", "FGSkinRainbow16Face3", "FGSkinRainbow16Face4"], darkSymbol: false, isPixelArt: true)
        case .holo: FGControlArtwork(dpad: nil, base: "FGSkinHoloBase", knob: nil, faces: ["FGSkinHoloFace1", "FGSkinHoloFace2"], darkSymbol: false, isPixelArt: false)
        case .arcade: FGControlArtwork(dpad: nil, base: nil, knob: "FGSkinArcadeKnob", faces: ["FGSkinArcadeFace1"], darkSymbol: false, isPixelArt: false)
        case .bronze: FGControlArtwork(dpad: "FGSkinBronzeDpad", base: nil, knob: nil, faces: ["FGSkinBronzeFace1", "FGSkinBronzeFace2"], darkSymbol: false, isPixelArt: false)
        case .snow: FGControlArtwork(dpad: "FGSkinSnowDpad", base: nil, knob: nil, faces: ["FGSkinSnowFace1", "FGSkinSnowFace2"], darkSymbol: true, isPixelArt: false)
        case .neonBlue: FGControlArtwork(dpad: "FGSkinNeonBlueDpad", base: nil, knob: nil, faces: ["FGSkinNeonBlueFace1"], darkSymbol: false, isPixelArt: false)
        case .arcadeOrange: FGControlArtwork(dpad: nil, base: nil, knob: "FGSkinArcadeOrangeKnob", faces: ["FGSkinArcadeOrangeFace1"], darkSymbol: false, isPixelArt: false)
        case .galaxy: FGControlArtwork(dpad: "FGSkinGalaxyDpad", base: nil, knob: nil, faces: ["FGSkinGalaxyFace1", "FGSkinGalaxyFace2"], darkSymbol: false, isPixelArt: false)
        case .pastel: FGControlArtwork(dpad: "FGSkinPastelDpad", base: nil, knob: nil, faces: ["FGSkinPastelFace1", "FGSkinPastelFace2", "FGSkinPastelFace3", "FGSkinPastelFace4"], darkSymbol: true, isPixelArt: false)
        case .copper: FGControlArtwork(dpad: "FGSkinCopperDpad", base: nil, knob: nil, faces: ["FGSkinCopperFace1"], darkSymbol: false, isPixelArt: false)
        case .emerald: FGControlArtwork(dpad: "FGSkinEmeraldDpad", base: nil, knob: nil, faces: ["FGSkinEmeraldFace1", "FGSkinEmeraldFace2"], darkSymbol: false, isPixelArt: false)
        case .pearl: FGControlArtwork(dpad: "FGSkinPearlDpad", base: "FGSkinPearlBase", knob: nil, faces: ["FGSkinPearlFace1"], darkSymbol: true, isPixelArt: false)
        case .family: FGControlArtwork(dpad: "FGSkinFamilyDpad", base: nil, knob: nil, faces: ["FGSkinFamilyFace1", "FGSkinFamilyFace2"], darkSymbol: false, isPixelArt: true)
        }
    }

    /// `userFill` and `userSymbol` are the colours chosen in Appearance; the
    /// FGplay skins use them, the others have their own.
    func face(label: String, userFill: Color, userSymbol: Color) -> FGControlFace {
        switch self {
        case .fgplay, .round:
            return FGControlFace(fill: userFill, pressedFill: FG.sun, rim: FG.ink, rimWidth: 2.5, gloss: 0.30,
                                 symbol: userSymbol, pressedSymbol: FG.ink, glow: nil)
        case .pocket:
            return FGControlFace(fill: Color(rgb: 0x9C2A5C), pressedFill: Color(rgb: 0xC74E86), rim: Color(rgb: 0x2A0F1C),
                                 rimWidth: 2.5, gloss: 0.28, symbol: .white, pressedSymbol: .white, glow: nil)
        case .super16:
            let color: UInt32
            switch label.trimmingCharacters(in: .whitespaces).uppercased() {
            case "A": color = 0xD8343F
            case "B": color = 0xF2C230
            case "X": color = 0x2E6BD8
            case "Y": color = 0x3EAA5A
            default: color = 0x8C8C99
            }
            let symbol: Color = color == 0xF2C230 ? Color(rgb: 0x1E1B2E) : .white
            return FGControlFace(fill: Color(rgb: color), pressedFill: Color(rgb: color).opacity(0.7),
                                 rim: Color(rgb: 0x1E1B2E), rimWidth: 2.5, gloss: 0.32,
                                 symbol: symbol, pressedSymbol: symbol, glow: nil)
        case .glass:
            return FGControlFace(fill: .white.opacity(0.16), pressedFill: .white.opacity(0.45), rim: .white.opacity(0.75),
                                 rimWidth: 1.5, gloss: 0.35, symbol: .white, pressedSymbol: .white, glow: nil)
        case .neon:
            let cyan = Color(rgb: 0x5FE3FF)
            return FGControlFace(fill: .black.opacity(0.28), pressedFill: cyan.opacity(0.55), rim: cyan,
                                 rimWidth: 2.5, gloss: 0, symbol: cyan, pressedSymbol: .white, glow: cyan)
        case .minimal:
            return FGControlFace(fill: .black.opacity(0.08), pressedFill: .white.opacity(0.3), rim: .white.opacity(0.6),
                                 rimWidth: 1.5, gloss: 0, symbol: .white.opacity(0.85), pressedSymbol: .white, glow: nil)
        default:
            // Illustrated skins draw pictures; these colours only back them up.
            let symbol: Color = artwork?.darkSymbol == true ? FG.ink : .white
            return FGControlFace(fill: .black.opacity(0.25), pressedFill: .white.opacity(0.35), rim: .white.opacity(0.7),
                                 rimWidth: 2, gloss: 0.2, symbol: symbol, pressedSymbol: symbol, glow: nil)
        }
    }

    var stick: FGControlStick {
        switch self {
        case .fgplay, .round:
            FGControlStick(top: FG.slate, bottom: FG.slateDeep, rim: FG.ink, rimWidth: 2.5, gloss: 0.22,
                           arrow: .white.opacity(0.9), activeArrow: FG.sun, glow: nil)
        case .pocket:
            FGControlStick(top: Color(rgb: 0x2B2B2B), bottom: Color(rgb: 0x121212), rim: .black, rimWidth: 2.5,
                           gloss: 0.15, arrow: Color(rgb: 0x9A9A9A), activeArrow: Color(rgb: 0xC74E86), glow: nil)
        case .super16:
            FGControlStick(top: Color(rgb: 0x5E5E6B), bottom: Color(rgb: 0x3A3A44), rim: Color(rgb: 0x1E1B2E),
                           rimWidth: 2.5, gloss: 0.2, arrow: Color(rgb: 0xC9C9D3), activeArrow: Color(rgb: 0xF2C230),
                           glow: nil)
        case .glass:
            FGControlStick(top: .white.opacity(0.24), bottom: .white.opacity(0.1), rim: .white.opacity(0.75),
                           rimWidth: 1.5, gloss: 0.3, arrow: .white.opacity(0.85), activeArrow: .white, glow: nil)
        case .neon:
            FGControlStick(top: .black.opacity(0.3), bottom: .black.opacity(0.3), rim: Color(rgb: 0x5FE3FF),
                           rimWidth: 2.5, gloss: 0, arrow: Color(rgb: 0x5FE3FF), activeArrow: .white,
                           glow: Color(rgb: 0x5FE3FF))
        case .minimal:
            FGControlStick(top: .clear, bottom: .black.opacity(0.08), rim: .white.opacity(0.6), rimWidth: 1.5,
                           gloss: 0, arrow: .white.opacity(0.8), activeArrow: .white, glow: nil)
        default:
            FGControlStick(top: Color(rgb: 0x3A3A44), bottom: Color(rgb: 0x16161C), rim: .black, rimWidth: 2.5,
                           gloss: 0.2, arrow: .white.opacity(0.85), activeArrow: FG.sun, glow: nil)
        }
    }
}
