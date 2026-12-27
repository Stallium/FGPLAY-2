import PlayerCore
import SwiftUI

// Games as cartridges on a shelf.

/// Colours by lightness, strength and hue, so every plastic looks equally
/// bright whatever its colour.
enum FGPlastic {
    /// 0xRRGGBB for a lightness (0...1), a strength and a hue in degrees.
    static func rgb(lightness: Double, chroma: Double, hue: Double) -> UInt32 {
        let a = chroma * cos(hue * .pi / 180), b = chroma * sin(hue * .pi / 180)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.291485548 * b, 3)
        func byte(_ linear: Double) -> UInt32 {
            let value = min(max(linear, 0), 1)
            let encoded = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
            return UInt32((encoded * 255).rounded())
        }
        return byte(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s) << 16
            | byte(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s) << 8
            | byte(-0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s)
    }

    static func hueAndChroma(_ rgb: UInt32) -> (hue: Double, chroma: Double) {
        func linear(_ shift: UInt32) -> Double {
            let value = Double((rgb >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let r = linear(16), g = linear(8), b = linear(0)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
        let hue = atan2(bb, a) * 180 / .pi
        return (hue < 0 ? hue + 360 : hue, (a * a + bb * bb).squareRoot())
    }

    /// Face, lit edge and shaded edge of a plastic.
    static func shades(of color: UInt32) -> (face: UInt32, light: UInt32, shade: UInt32) {
        let (hue, chroma) = hueAndChroma(color)
        // Greys stay grey; everything else gets the same, calm strength.
        let strength = min(1, chroma / 0.09)
        return (
            rgb(lightness: 0.60, chroma: 0.125 * strength, hue: hue),
            rgb(lightness: 0.74, chroma: 0.12 * strength, hue: hue),
            rgb(lightness: 0.44, chroma: 0.11 * strength, hue: hue)
        )
    }
}

enum FGCartridgeBadge {
    case new, finished

    var title: String { self == .new ? "NUEVO" : "FIN" }
    var color: Color { self == .new ? Color(rgb: 0xE95F30) : Color(rgb: 0x3D8F3A) }
}

/// FGplay's own cartridge: a plastic shell with grip ridges and the artwork
/// as its shiny sticker.
struct FGValleyCartridge<Artwork: View>: View {
    let plastic: Color
    /// Width in points; the height follows a 4:3 sticker.
    var width: CGFloat = 112
    var isSelected = false
    /// The large one has a wider rim, more ridges and an arrow.
    var isLarge = false
    @ViewBuilder var artwork: () -> Artwork
    @Environment(\.fgCartridgeLook) private var look
    @Environment(\.fgPalette) private var palette

    var body: some View {
        let w = Int(width / fgPixel), rim = isLarge ? 8 : 5, top = isLarge ? 16 : 9
        let stickerWidth = w - rim * 2, stickerHeight = Int((Double(stickerWidth) * 0.75).rounded())
        let h = stickerHeight + (isLarge ? 30 : 16)
        ZStack(alignment: .topLeading) {
            if let image = Self.shell(w, h, sticker: stickerHeight, isLarge: isLarge, plastic: plastic.fgRGB, ink: palette.ink) {
                Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
            }
            if let texture = look.texture {
                // A picture as plastic keeps the outline and the sticker.
                Image(decorative: texture, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: CGFloat(w - 4) * fgPixel, height: CGFloat(h - 4) * fgPixel)
                    .clipped()
                    .offset(x: 3 * fgPixel, y: 2 * fgPixel)
            }
            artwork()
                .frame(width: CGFloat(stickerWidth) * fgPixel, height: CGFloat(stickerHeight) * fgPixel)
                .clipped()
                .overlay(FGStickerShine(isWide: isLarge))
                .offset(x: CGFloat(rim + (isLarge ? 2 : 1)) * fgPixel, y: CGFloat(top) * fgPixel)
        }
        .frame(width: CGFloat(w + (isLarge ? 4 : 2)) * fgPixel, height: CGFloat(h + (isLarge ? 4 : 2)) * fgPixel, alignment: .topLeading)
        .overlay {
            if isSelected {
                PixelRoundedRect(step: fgPixel, steps: 2).strokeBorder(FG.sun, lineWidth: 2 * fgPixel).padding(-fgPixel)
            }
        }
    }

    static func shell(_ w: Int, _ h: Int, sticker: Int, isLarge: Bool, plastic: UInt32, ink: UInt32) -> CGImage? {
        let c = FGPlastic.shades(of: plastic)
        guard isLarge else {
            return FGPixelCache.painted("cartridge/\(w)/\(plastic)/\(ink)", width: w + 2, height: h + 2) { a in
                a.rect(2, 1, w - 2, h, ink); a.rect(1, 3, w, h - 3, ink); a.rect(3, 0, w - 4, h, ink)
                a.rect(3, 1, w - 4, h - 1, c.face); a.rect(2, 3, w - 2, h - 4, c.face)
                a.rect(3, 1, w - 4, 1, c.light); a.rect(2, 3, 1, h - 5, c.light)
                a.rect(w - 1, 3, 1, h - 4, c.shade); a.rect(3, h - 2, w - 4, 2, c.shade)
                for i in 0..<6 { a.rect(w / 2 - 10 + i * 4, 3, 2, 4, c.shade); a.pixel(w / 2 - 10 + i * 4, 3, ink) }
                a.rect(5, 8, w - 8, h - 14, ink); a.rect(6, 9, w - 10, h - 16, 0x1A1026)
                a.rect(w / 2 - 2, h - 4, 6, 1, ink); a.rect(w / 2 - 1, h - 3, 4, 1, ink)
            }
        }
        return FGPixelCache.painted("cartridge+/\(w)/\(plastic)/\(ink)", width: w + 4, height: h + 4) { a in
            a.rect(4, 0, w - 6, h + 2, ink); a.rect(2, 2, w - 2, h, ink); a.rect(3, 1, w - 4, h, ink)
            a.rect(4, 1, w - 6, h - 1, c.face); a.rect(3, 3, w - 4, h - 4, c.face)
            a.rect(4, 1, w - 6, 2, c.light); a.rect(3, 3, 2, h - 6, c.light)
            a.rect(w - 1, 3, 1, h - 4, c.shade); a.rect(w - 2, 4, 1, h - 5, c.shade); a.rect(4, h - 3, w - 6, 3, c.shade)
            for i in 0..<9 { a.rect(w / 2 - 20 + i * 5, 5, 3, 5, c.shade); a.rect(w / 2 - 20 + i * 5, 5, 3, 1, ink) }
            a.rect(8, 13, w - 12, sticker + 6, ink); a.rect(9, 14, w - 14, sticker + 4, 0x1A1026)
            for k in 0..<5 { a.rect(w / 2 - 4 + k, h - 9 + k, 10 - 2 * k, 1, c.shade) }
        }
    }
}

/// The diagonal glint on a sticker, in whole pixels.
private struct FGStickerShine: View {
    let isWide: Bool

    var body: some View {
        FGStairDiagonal(step: fgPixel, thickness: isWide ? 5 : 3)
            .fill(.white.opacity(0.18))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct FGStairDiagonal: Shape {
    let step: CGFloat
    let thickness: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var row: CGFloat = 0
        while row * step < rect.height {
            let x = (rect.width * 0.62 / step).rounded() - row
            let left = max(0, x) * step, right = min(rect.width, (x + thickness) * step)
            if right > left {
                path.addRect(CGRect(x: rect.minX + left, y: rect.minY + row * step, width: right - left, height: step))
            }
            row += 1
        }
        return path
    }
}

/// A game on the shelf in the cartridge style the player chose. The name
/// goes on the shelf, not on the cartridge.
struct FGShelfCartridge<Artwork: View>: View {
    let plastic: Color
    var width: CGFloat = 112
    var isSelected = false
    var isFavorite = false
    var badge: FGCartridgeBadge?
    /// The big one of a game's own page.
    var isLarge = false
    @ViewBuilder var artwork: () -> Artwork
    @Environment(\.fgCartridgeLook) private var look

    var body: some View {
        cartridge
            .overlay(alignment: .topTrailing) {
                if let badge {
                    Text(badge.title)
                        .fgText(.body)
                        // A cartridge does not grow with the text: a larger
                        // label would hide its cover.
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .foregroundStyle(Color(rgb: 0xFFF6DF))
                        .padding(.horizontal, 6)
                        .background {
                            PixelRoundedRect(step: fgPixel, steps: 1).fill(badge.color)
                            PixelRoundedRect(step: fgPixel, steps: 1).strokeBorder(FG.ink, lineWidth: fgPixel)
                        }
                        .fixedSize()
                        .offset(x: 6, y: -7)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topLeading) {
                if isFavorite {
                    FGPixelIcon(.iconStar)
                        .foregroundStyle(FG.sun)
                        .shadow(color: FG.ink, radius: 0, x: fgPixel, y: fgPixel)
                        .offset(x: -4, y: -6)
                }
            }
    }

    @ViewBuilder
    private var cartridge: some View {
        if look.style == .classic {
            FGValleyCartridge(plastic: plastic, width: width, isSelected: isSelected, isLarge: isLarge, artwork: artwork)
        } else if let frame = look.style.frame {
            FGFramedCartridge(frame: frame, isSelected: isSelected, artwork: artwork)
                .frame(width: width)
        } else {
            FGCartridgeShell(plastic: plastic, isSelected: isSelected) {
                Color.clear
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .overlay { artwork() }
                    .clipShape(PixelRoundedRect(step: 2, steps: 1))
                    .overlay(PixelRoundedRect(step: 2, steps: 1).strokeBorder(FG.ink, lineWidth: 2))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
            }
            .frame(width: width)
        }
    }
}
