import CoreGraphics
import CoreText
import SwiftUI

// Playing is holding a console: a plastic shell in the colour of the game's
// cartridge, thick buttons that sink under the thumb and a cross-shaped pad.

// MARK: - Plastic

/// The shell's plastic: its face, its lit edge and two shades.
struct FGConsolePlastic: Hashable {
    let base: UInt32
    let light: UInt32
    let shade: UInt32
    let dark: UInt32

    init(base: UInt32, light: UInt32, shade: UInt32, dark: UInt32) {
        self.base = base
        self.light = light
        self.shade = shade
        self.dark = dark
    }

    /// The same calm plastic in the hue of any colour; greys stay grey.
    init(tint: UInt32) {
        let (hue, chroma) = FGPlastic.hueAndChroma(tint)
        let strength = min(1, chroma / 0.09)
        func tone(_ lightness: Double, _ amount: Double) -> UInt32 {
            FGPlastic.rgb(lightness: lightness, chroma: amount * strength, hue: hue)
        }
        self.init(base: tone(0.60, 0.085), light: tone(0.72, 0.0765), shade: tone(0.50, 0.085), dark: tone(0.38, 0.0765))
    }

    static let bezel: UInt32 = 0x372A48
    static let bezelDeep: UInt32 = 0x251A33
}

/// How a button of the console is coloured.
indirect enum FGConsoleFace: Hashable {
    /// The big confirm button.
    case main
    case back
    case dark
    case paper
    /// Fast-forward while it is on.
    case lit
    /// Another face with the colours the player chose; nil keeps its own.
    case painted(FGConsoleFace, fill: UInt32?, symbol: UInt32?, fillOpacity: Double, symbolOpacity: Double)

    var colors: (top: UInt32, light: UInt32, shade: UInt32, side: UInt32, text: UInt32, spark: UInt32) {
        let palette = FGPalette.current
        switch self {
        case .main:
            return (palette.sun, palette.sun.fgMixed(with: 0xFFFFFF, 0.45), palette.sunDeep,
                    palette.sunDeep.fgMixed(with: palette.ink, 0.3), palette.ink, 0xFFFFFF)
        case .back:
            return (palette.berry, palette.berry.fgMixed(with: 0xFFFFFF, 0.35), palette.berryDeep,
                    palette.berryDeep.fgMixed(with: palette.ink, 0.35), 0xFFF6DF, 0xFFFFFF)
        case .dark: return (0x4B3A5E, 0x6E5A86, 0x372A48, 0x251A33, 0xFFF6DF, 0x8D79A6)
        case .paper: return (0xFFF6DF, 0xFFFFFF, 0xD8C7A6, 0xA9967A, palette.ink, 0xFFFFFF)
        case .lit:
            return (palette.sky, palette.sky.fgMixed(with: 0xFFFFFF, 0.4), palette.skyDeep,
                    palette.skyDeep.fgMixed(with: palette.ink, 0.4), 0xFFF6DF, 0xFFFFFF)
        case .painted(let face, let fill, let symbol, _, _):
            var colors = face.colors
            if let fill {
                // A black button still needs edges that show, and a pale one
                // dark words.
                colors = (fill.fgMixed(with: 0xFFFFFF, 0.08), fill.fgMixed(with: 0xFFFFFF, 0.38), fill.fgMixed(with: 0x000000, 0.25),
                          fill.fgMixed(with: 0x000000, 0.45), fill.fgLuminance > 0.55 ? palette.ink : 0xFFFFFF,
                          fill.fgMixed(with: 0xFFFFFF, 0.7))
            }
            if let symbol { colors.text = symbol }
            return colors
        }
    }

    var textColor: Color { Color(rgb: colors.text) }

    var fillOpacity: Double { if case .painted(_, _, _, let opacity, _) = self { opacity } else { 1 } }
    var symbolOpacity: Double { if case .painted(_, _, _, _, let opacity) = self { opacity } else { 1 } }
}

// MARK: - Painting

private extension FGPixelCanvas {
    func disc(_ cx: Int, _ cy: Int, _ r: Int, _ color: UInt32) {
        guard r >= 0 else { return }
        for y in -r...r {
            let n = Int(((Double(r) + 0.4) * (Double(r) + 0.4) - Double(y * y)).squareRoot())
            rect(cx - n, cy + y, 2 * n + 1, 1, color)
        }
    }

    /// A quarter of a circle, from a little under the left to the top.
    func arc(_ cx: Int, _ cy: Int, _ r: Double, _ color: UInt32, from start: Double = 1.05, sweep: Double = 0.5) {
        for step in 0..<240 {
            let angle = Double.pi * (start + sweep * Double(step) / 240)
            pixel(Int((Double(cx) + cos(angle) * r).rounded()), Int((Double(cy) + sin(angle) * r).rounded()), color)
        }
    }

    /// Rows cut one pixel shorter at the corners.
    func plate(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: UInt32) {
        rect(x + 1, y, w - 2, h, color)
        rect(x, y + 1, w, h - 2, color)
    }
}

enum FGConsoleArt {
    /// A round button of radius `r`; its disc sits at the centre of the
    /// image, which is `2r + 7` wide and two pixels taller.
    static func round(_ r: Int, face: FGConsoleFace, socket: UInt32?, isPressed: Bool) -> CGImage? {
        let c = face.colors, ink = FGPalette.current.ink
        return FGPixelCache.painted("console/round/\(r)/\(c)/\(ink)/\(socket ?? 1)/\(isPressed)", width: 2 * r + 7, height: 2 * r + 9) { a in
            let x = r + 3, y = r + 3
            if let socket { a.disc(x, y + 2, r + 3, socket) }
            a.disc(x, y + 3, r + 1, ink)
            if !isPressed { a.disc(x, y, r + 1, ink) }
            a.disc(x, y + 3, r, c.side)
            if !isPressed { a.disc(x, y + 2, r, c.shade) }
            let down = isPressed ? 3 : 0
            a.disc(x, y + down, r, c.shade)
            a.disc(x, y - 1 + down, r - 1, c.top)
            a.arc(x, y - 1 + down, Double(r) - 2.4, c.light)
            a.rect(x - r / 2 - 1, y - r / 2 - 2 + down, r > 12 ? 3 : 2, 2, c.spark)
        }
    }

    /// A wide, low button. The image has two pixels of socket on each side.
    static func pill(_ w: Int, _ h: Int, face: FGConsoleFace, socket: UInt32?, isPressed: Bool) -> CGImage? {
        let c = face.colors, ink = FGPalette.current.ink
        return FGPixelCache.painted("console/pill/\(w)/\(h)/\(c)/\(ink)/\(socket ?? 1)/\(isPressed)", width: w + 4, height: h + 4) { a in
            if let socket { a.plate(0, 1, w + 4, h + 3, socket) }
            let x = 2, y = 1, down = isPressed ? 3 : 0, side = isPressed ? 1 : 4
            a.plate(x, y + down, w, h - down, ink)
            a.plate(x + 1, y + 1 + down, w - 2, h - 2 - down, c.side)
            a.plate(x + 1, y + 1 + down, w - 2, h - 2 - down - side / 2, c.shade)
            a.plate(x + 1, y + 1 + down, w - 2, h - 2 - down - side, c.top)
            a.rect(x + 3, y + 2 + down, w - 6, 1, c.light)
            a.rect(x + 2, y + 3 + down, 1, h - 9 - down, c.light)
            a.rect(x + w - 8, y + 3 + down, 3, 1, c.spark)
        }
    }

    enum Direction: Int, CaseIterable, Hashable { case up, down, left, right }

    /// The cross pad with arms of `length`, in an image `2 * length + 9` wide.
    static func cross(_ length: Int, face: FGConsoleFace, socket: UInt32?, socketEdge: UInt32?, held: Set<Direction>) -> CGImage? {
        let c = face.colors, ink = FGPalette.current.ink, sun = FGPalette.current.sun
        let half = max(6, Int((Double(length) * 0.32).rounded())), key = held.map(\.rawValue).sorted()
        return FGPixelCache.painted("console/cross/\(length)/\(c)/\(ink)/\(sun)/\(socket ?? 1)/\(key)", width: 2 * length + 9, height: 2 * length + 11) { a in
            let x = length + 4, y = length + 4, l = length
            if let socket {
                a.disc(x, y + 2, l + 4, socket)
                a.arc(x, y + 2, Double(l) + 3, socketEdge ?? socket, from: 1.0)
            }
            func arms(_ dy: Int, _ edge: Int, _ color: UInt32) {
                a.rect(x - half - edge, y - l - edge + dy, 2 * half + 1 + 2 * edge, 2 * l + 1 + 2 * edge, color)
                a.rect(x - l - edge, y - half - edge + dy, 2 * l + 1 + 2 * edge, 2 * half + 1 + 2 * edge, color)
            }
            arms(3, 1, ink); arms(0, 1, ink); arms(3, 0, c.side); arms(0, 0, c.top)
            let edge = c.spark, soft = c.light, dim = c.shade, w = 2 * half + 1, arm = l - half
            a.rect(x - half, y - l, w, 1, edge); a.rect(x - half, y - l, 1, arm, soft)
            a.rect(x - l, y - half, arm, 1, edge); a.rect(x + half + 1, y - half, arm, 1, edge)
            a.rect(x - l, y - half, 1, w, soft); a.rect(x - half, y + half + 1, 1, arm, soft)
            a.rect(x + half, y - l, 1, arm, dim); a.rect(x + half, y + half, 1, arm, dim)
            a.rect(x - l, y + half, arm, 1, dim); a.rect(x + half, y + half, arm, 1, dim); a.rect(x - half, y + l, w, 1, dim)
            a.disc(x, y, half - 2, dim)
            a.disc(x, y + 1, half - 3, c.top.fgMixed(with: dim, 0.4))
            for direction in Direction.allCases {
                let (dx, dy): (Int, Int) = switch direction {
                case .up: (0, -1)
                case .down: (0, 1)
                case .left: (-1, 0)
                case .right: (1, 0)
                }
                let isHeld = held.contains(direction)
                if isHeld {
                    // The arm under the thumb tilts away from the light.
                    let near = half + 2, far = l - 1
                    for depth in near...far {
                        a.rect(x + dx * depth - (dx == 0 ? half - 1 : 0), y + dy * depth - (dy == 0 ? half - 1 : 0),
                               dx == 0 ? w - 2 : 1, dy == 0 ? w - 2 : 1, dim)
                    }
                }
                for k in 0..<5 {
                    let q = l - 4 - k
                    for m in -k...k where abs(m) <= k {
                        a.pixel(x + dx * q + (dx == 0 ? m : 0), y + dy * q + (dy == 0 ? m : 0), isHeld ? sun : c.text)
                    }
                }
            }
        }
    }

    /// The well a thumb stick moves in.
    static func well(_ r: Int, socket: UInt32?) -> CGImage? {
        let ink = FGPalette.current.ink
        return FGPixelCache.painted("console/well/\(r)/\(ink)/\(socket ?? 1)", width: 2 * r + 7, height: 2 * r + 9) { a in
            let x = r + 3, y = r + 3
            if let socket { a.disc(x, y + 2, r + 3, socket) }
            a.disc(x, y + 1, r + 1, ink)
            a.disc(x, y + 1, r, FGConsolePlastic.bezel)
            a.disc(x, y + 2, r - 3, FGConsolePlastic.bezelDeep)
            a.arc(x, y + 1, Double(r) - 1, 0x6E5A86, from: 0.05)
        }
    }

    /// The cap of the thumb stick, with a ring of grip.
    static func cap(_ r: Int, face: FGConsoleFace) -> CGImage? {
        let c = face.colors, ink = FGPalette.current.ink
        return FGPixelCache.painted("console/cap/\(r)/\(c)/\(ink)", width: 2 * r + 3, height: 2 * r + 6) { a in
            let x = r + 1, y = r + 1
            a.disc(x, y + 3, r + 1, ink); a.disc(x, y, r + 1, ink); a.disc(x, y + 3, r, c.side)
            a.disc(x, y, r, c.shade); a.disc(x, y - 1, r - 1, c.top)
            a.arc(x, y - 1, Double(r) - 2.4, c.light)
            a.disc(x, y, r - 5, c.shade); a.disc(x, y, r - 6, c.top.fgMixed(with: c.shade, 0.35))
        }
    }

    /// Speckled plastic, repeated over the shell.
    static func speckle(_ plastic: FGConsolePlastic) -> CGImage? {
        FGPixelCache.painted("console/plastic/\(plastic)", width: 69, height: 69) { a in
            a.rect(0, 0, 69, 69, plastic.base)
            let grain = plastic.base.fgMixed(with: plastic.light, 0.5)
            for y in 0..<69 {
                for x in 0..<69 where (x * 3 + y * 7) % 23 == 0 && (x + y) % 3 == 0 { a.pixel(x, y, grain) }
            }
        }
    }

    static func screw(_ plastic: FGConsolePlastic) -> CGImage? {
        FGPixelCache.painted("console/screw/\(plastic)", width: 5, height: 5) { a in
            a.rect(1, 0, 3, 5, plastic.dark); a.rect(0, 1, 5, 3, plastic.dark)
            a.rect(1, 1, 3, 3, plastic.light); a.rect(1, 2, 3, 1, plastic.dark)
        }
    }

    /// Holes of the speaker.
    static func grille(_ plastic: FGConsolePlastic, columns: Int = 6, rows: Int = 3) -> CGImage? {
        FGPixelCache.painted("console/grille/\(plastic)/\(columns)/\(rows)", width: columns * 5 + 1, height: rows * 4) { a in
            for row in 0..<rows {
                for column in 0..<columns {
                    let x = column * 5 + (row % 2) * 2
                    a.rect(x, row * 4, 2, 2, plastic.dark); a.pixel(x, row * 4 + 2, plastic.light)
                }
            }
        }
    }

    /// A drawing cut out as a sticker, with a thick cream edge.
    static func sticker(_ sprite: FGSprite) -> CGImage? {
        FGPixelCache.image("console/sticker/\(sprite.rawValue)") {
            guard let image = sprite.image else { return nil }
            let w = image.width, h = image.height
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            bytes.withUnsafeMutableBytes { buffer in
                CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            let canvas = FGPixelCanvas(width: w + 4, height: h + 4)
            for y in 0..<h {
                for x in 0..<w where bytes[(y * w + x) * 4 + 3] > 127 {
                    canvas.rect(x + 1, y, 3, 5, 0xFFF6DF); canvas.rect(x, y + 1, 5, 3, 0xFFF6DF)
                }
            }
            canvas.draw(image, x: 2, y: 2)
            return canvas.image
        }
    }
}

// MARK: - Words on plastic

extension FGFont {
    nonisolated(unsafe) private static var measured: [String: Int] = [:]

    /// Pixels a word takes in the bold weight at one pixel per font pixel.
    static func columns(_ text: String) -> Int {
        if let known = measured[text] { return known }
        let value = max(1, FGLetterMask(text).width)
        if measured.count > 400 { measured.removeAll() }
        measured[text] = value
        return value
    }
}

/// A word as large as its room allows, always on whole pixels. It does not
/// follow Dynamic Type: it is printed on a button of a fixed size.
struct FGConsoleWord: View {
    let text: String
    let room: CGFloat
    var largest: CGFloat = 24
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let columns = CGFloat(FGFont.columns(text))
        let sizes = [48, 36, 24, 18, 12].map { FGFont.snapped($0, displayScale: displayScale) }.filter { $0 <= largest + 2 }
        let fitting = sizes.first { columns * $0 / FGFont.rows <= room }
        let size = fitting ?? sizes.last ?? 12
        // A long word on a small button is written in the narrower weight.
        Text(text)
            .font(FGFont.isReady ? .custom(fitting == nil ? FGFont.regular : FGFont.bold, fixedSize: size) : .system(size: size * 0.7, weight: .heavy, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            // The letters end two rows above the line's lower edge.
            .padding(.bottom, -size / FGFont.rows)
    }
}

/// Words cut into the shell, or painted over a picture.
struct FGEngravedLabel: View {
    let text: String
    /// Nil over the game or a photo.
    var plastic: FGConsolePlastic?
    var isBold = false
    var size: CGFloat = 24
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let points = FGFont.snapped(size, displayScale: displayScale)
        Text(text)
            .font(FGFont.isReady ? .custom(isBold ? FGFont.bold : FGFont.regular, fixedSize: points) : .system(size: points * 0.7, weight: .bold, design: .rounded))
            .foregroundStyle(plastic == nil ? Color(rgb: 0xFFF6DF) : isBold ? Color(rgb: plastic!.dark) : FG.ink)
            .shadow(color: plastic.map { Color(rgb: $0.light) } ?? FG.ink, radius: 0, x: plastic == nil ? 1 : 0, y: points / FGFont.rows)
            .lineLimit(1)
            .fixedSize()
    }
}

/// What a button says: one of FGplay's icons with its name, or only a word.
struct FGConsoleLegend: View {
    var icon: FGSprite?
    var systemImage: String?
    var text: String
    let size: CGSize

    var body: some View {
        let room = size.width - (size.width > size.height * 1.2 ? 12 : 12 + size.height * 0.08)
        VStack(spacing: 1) {
            if let icon {
                FGConsoleIcon(icon: icon)
            } else if let systemImage {
                FGPixelSymbol(systemName: systemImage)
            }
            if !text.isEmpty {
                if icon != nil || systemImage != nil {
                    if size.height >= 42 { FGConsoleWord(text: text, room: room, largest: 12) }
                } else {
                    FGConsoleWord(text: text, room: room, largest: size.height > 60 ? 48 : 24)
                }
            }
        }
    }
}

/// An icon at the console's fixed scale, whatever the text size.
struct FGConsoleIcon: View {
    let icon: FGSprite

    var body: some View {
        Image(icon.rawValue)
            .renderingMode(.template)
            .resizable()
            .interpolation(.none)
            .frame(width: icon.size.width * fgPixel, height: icon.size.height * fgPixel)
            .accessibilityHidden(true)
    }
}

// MARK: - Pieces

/// A button of the console. Round when its frame is square.
struct FGConsoleButton<Legend: View>: View {
    var face: FGConsoleFace
    let size: CGSize
    var isPressed = false
    /// The hollow in the shell; nil when the button floats over the game.
    var socket: UInt32?
    @ViewBuilder var legend: () -> Legend
    @Environment(\.fgPalette) private var palette

    var body: some View {
        // Read here so a new palette redraws the button.
        let _ = palette
        ZStack {
            if let image {
                Image(decorative: image, scale: 1 / fgPixel).interpolation(.none).opacity(face.fillOpacity)
            }
            legend()
                .foregroundStyle(face.textColor)
                .opacity(face.symbolOpacity)
                .offset(y: legendShift)
        }
        .frame(width: size.width, height: size.height)
    }

    private var isRound: Bool { abs(size.width - size.height) < 1 }
    /// The face sits a little above the middle of the frame until pressed.
    private var legendShift: CGFloat { (isPressed ? 3 : 0) * fgPixel - (isRound ? 1.5 : 1) * fgPixel }

    private var image: CGImage? {
        if isRound {
            FGConsoleArt.round(max(6, Int((size.width / fgPixel - 3) / 2)), face: face, socket: socket, isPressed: isPressed)
        } else {
            FGConsoleArt.pill(Int(size.width / fgPixel), Int((size.height - 4) / fgPixel), face: face, socket: socket, isPressed: isPressed)
        }
    }
}

/// The cross pad; the arms being held light their arrows.
struct FGConsoleCross: View {
    let side: CGFloat
    var face: FGConsoleFace = .dark
    var plastic: FGConsolePlastic?
    var held: Set<FGConsoleArt.Direction> = []
    @Environment(\.fgPalette) private var palette

    var body: some View {
        let _ = palette
        if let image = FGConsoleArt.cross(max(10, Int((side / fgPixel - 9) / 2)), face: face, socket: plastic?.shade, socketEdge: plastic?.dark, held: held) {
            Image(decorative: image, scale: 1 / fgPixel).interpolation(.none).frame(width: side, height: side)
                .opacity(max(0.3, face.fillOpacity))
        }
    }
}

/// The thumb stick, its cap moved by `offset`.
struct FGConsoleStick: View {
    let side: CGFloat
    var face: FGConsoleFace = .paper
    var plastic: FGConsolePlastic?
    var offset: CGSize = .zero
    @Environment(\.fgPalette) private var palette

    var body: some View {
        let _ = palette
        ZStack {
            if let well = FGConsoleArt.well(max(10, Int((side / fgPixel - 7) / 2)), socket: plastic?.shade) {
                Image(decorative: well, scale: 1 / fgPixel).interpolation(.none)
            }
            if let cap = FGConsoleArt.cap(max(8, Int(side * 0.23 / fgPixel)), face: face) {
                Image(decorative: cap, scale: 1 / fgPixel).interpolation(.none).opacity(max(0.3, face.fillOpacity)).offset(offset)
            }
        }
        .frame(width: side, height: side)
    }
}

// MARK: - Shell

/// The console around the game's picture. Nothing is drawn over `picture`,
/// so it can lie on top of the game's own black borders. It is built from
/// plain rectangles: a mask would cost the screen a pass on every frame.
struct FGConsoleShell: View {
    let plastic: FGConsolePlastic
    /// Where the game shows, in this view's points.
    let picture: CGRect
    /// Height of the dark rim under the picture when held upright.
    var rim: CGFloat = 28
    /// Controls the ornaments keep clear of.
    var controls: [CGRect] = []
    /// Where the camera housing is, also kept clear.
    var housing: CGRect?
    /// The hinge of a phone that opens: the shell is then one large console,
    /// in two pieces while it is half open.
    var fold: FGFold?

    nonisolated static let sideRim: CGFloat = 5 * fgPixel

    /// The parts of a screen where the coloured plastic shows.
    nonisolated static func plasticAreas(around picture: CGRect, in size: CGSize, rim: CGFloat, fold: FGFold? = nil) -> [CGRect] {
        if let fold { return FGOpenedShell(picture: picture, size: size, fold: fold).plastic }
        let game = picture.integral
        if size.width > size.height {
            // Wings too narrow for a button stay part of the dark rim.
            let left = game.minX - sideRim, right = size.width - game.maxX - sideRim
            return [left >= 60 ? CGRect(x: 0, y: 0, width: left, height: size.height) : nil,
                    right >= 60 ? CGRect(x: size.width - right, y: 0, width: right, height: size.height) : nil].compactMap { $0 }
        }
        let top = game.maxY + rim + 2 * fgPixel
        return top < size.height ? [CGRect(x: 0, y: top, width: size.width, height: size.height - top)] : []
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                if let fold { opened(FGOpenedShell(picture: picture, size: size, fold: fold)) }
                else if size.width > size.height { sideways(size) }
                else { upright(size) }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Held upright

    @ViewBuilder
    private func upright(_ size: CGSize) -> some View {
        let game = picture.integral, shell = min(size.height, game.maxY + rim + 2 * fgPixel)
        around(game, in: CGRect(x: 0, y: 0, width: size.width, height: min(size.height, game.maxY + rim)))
        block(CGRect(x: 0, y: game.maxY + rim - 2 * fgPixel, width: size.width, height: 2 * fgPixel), FGConsolePlastic.bezelDeep)
        block(CGRect(x: 0, y: game.maxY + rim, width: size.width, height: 2 * fgPixel), FGPalette.current.ink)
        if rim >= 26 {
            let middle = game.maxY + rim / 2 - 2
            block(CGRect(x: 18, y: middle - 3, width: 6, height: 6), FGPalette.current.berry)
            block(CGRect(x: 18, y: middle - 3, width: 2, height: 2), 0xFFC9A8)
            FGEngravedMark(color: 0x8D79A6).position(x: size.width / 2, y: middle)
            ForEach(0..<3, id: \.self) { block(CGRect(x: size.width - 50 + CGFloat($0) * 12, y: middle, width: 8, height: 2), 0x6E5A86) }
        }
        if shell < size.height {
            let area = CGRect(x: 0, y: shell, width: size.width, height: size.height - shell)
            self.shell(area)
            block(CGRect(x: 0, y: shell, width: size.width, height: 2 * fgPixel), plastic.light)
            ornament(FGConsoleArt.screw(plastic), at: CGPoint(x: 15, y: shell + 21))
            ornament(FGConsoleArt.screw(plastic), at: CGPoint(x: size.width - 15, y: shell + 21))
            ornament(FGConsoleArt.sticker(.critter), at: CGPoint(x: size.width / 2, y: shell + 40))
            ornament(FGConsoleArt.grille(plastic), at: CGPoint(x: size.width / 2, y: size.height - 20))
        }
    }

    // MARK: Held sideways

    @ViewBuilder
    private func sideways(_ size: CGSize) -> some View {
        let game = picture.integral
        let wings = Self.plasticAreas(around: picture, in: size, rim: rim)
        let left = wings.first { $0.minX == 0 }?.maxX ?? 0
        let right = wings.first { $0.minX > 0 }?.minX ?? size.width
        around(game, in: CGRect(x: left, y: 0, width: right - left, height: size.height))
        if left > 0 { wing(CGRect(x: 0, y: 0, width: left, height: size.height), innerEdge: left - fgPixel) }
        if right < size.width { wing(CGRect(x: right, y: 0, width: size.width - right, height: size.height), innerEdge: right) }
        if left > 0 { ornament(FGConsoleArt.sticker(.critter), at: CGPoint(x: left / 2 + 8, y: size.height * 0.36)) }
        if left > 0 { ornament(FGConsoleArt.grille(plastic, columns: 5), at: CGPoint(x: left / 2, y: size.height - 26)) }
        if right < size.width {
            let mark = CGPoint(x: (right + size.width) / 2, y: size.height - 24)
            if isFree(CGRect(x: mark.x - 40, y: mark.y - 10, width: 80, height: 20)) {
                FGEngravedMark(color: plastic.dark, light: plastic.light).position(mark)
            }
        }
    }

    @ViewBuilder
    private func wing(_ frame: CGRect, innerEdge: CGFloat) -> some View {
        shell(frame)
        block(CGRect(x: frame.minX, y: 0, width: frame.width, height: 2 * fgPixel), plastic.light)
        block(CGRect(x: frame.minX, y: frame.maxY - 3 * fgPixel, width: frame.width, height: 3 * fgPixel), plastic.shade)
        block(CGRect(x: innerEdge, y: 0, width: fgPixel, height: frame.height), plastic.shade)
    }

    // MARK: Opened

    @ViewBuilder
    private func opened(_ console: FGOpenedShell) -> some View {
        let size = console.size, bezel = console.bezel
        ForEach(Array(console.plastic.enumerated()), id: \.offset) { shell($1) }
        ForEach(Array(console.pieces.enumerated()), id: \.offset) { _, piece in
            block(CGRect(x: piece.minX, y: piece.minY, width: piece.width, height: 2 * fgPixel), plastic.light)
            block(CGRect(x: piece.minX, y: piece.maxY - 3 * fgPixel, width: piece.width, height: 3 * fgPixel), plastic.shade)
        }
        around(picture.integral, in: bezel)
        outline(bezel, in: size, hinge: console.hinge)
        if let hinge = console.hinge, let image = FGConsoleArt.hinge(plastic, length: Int(max(hinge.width, hinge.height) / fgPixel),
                                                                     isHorizontal: hinge.width > hinge.height) {
            Image(decorative: image, scale: 1 / fgPixel).interpolation(.none).offset(x: hinge.minX, y: hinge.minY)
        }
        ForEach(Array(console.screws.enumerated()), id: \.offset) { ornament(FGConsoleArt.screw(plastic), at: $1) }
        ornament(FGConsoleArt.sticker(.critter), at: console.sticker)
        ornament(FGConsoleArt.grille(plastic, columns: console.grilleColumns), at: console.grille)
        if isFree(CGRect(x: console.mark.x - 44, y: console.mark.y - 12, width: 88, height: 24)) {
            FGEngravedMark(color: plastic.dark, light: plastic.light).position(console.mark)
        }
    }

    /// An ink line round the bezel, with its corners cut like everything
    /// drawn here; none along the edges of the screen or the hinge.
    @ViewBuilder
    private func outline(_ bezel: CGRect, in size: CGSize, hinge: CGRect?) -> some View {
        let ink = FGPalette.current.ink
        let top = bezel.minY > 0, left = bezel.minX > 0, right = bezel.maxX < size.width && bezel.maxX != hinge?.minX
        let bottom = bezel.maxY < size.height && bezel.maxY != hinge?.minY
        if top { block(CGRect(x: bezel.minX, y: bezel.minY, width: bezel.width, height: 2), ink) }
        if bottom { block(CGRect(x: bezel.minX, y: bezel.maxY - 2, width: bezel.width, height: 2), ink) }
        if left { block(CGRect(x: bezel.minX, y: bezel.minY, width: 2, height: bezel.height), ink) }
        if right { block(CGRect(x: bezel.maxX - 2, y: bezel.minY, width: 2, height: bezel.height), ink) }
        let corners = [(bezel.minX, bezel.minY, left && top), (bezel.maxX - 4, bezel.minY, right && top),
                       (bezel.minX, bezel.maxY - 4, left && bottom), (bezel.maxX - 4, bezel.maxY - 4, right && bottom)]
        ForEach(Array(corners.enumerated()), id: \.offset) { _, corner in
            if corner.2 { block(CGRect(x: corner.0, y: corner.1, width: 4, height: 4), plastic.base) }
        }
    }

    // MARK: Parts

    /// The dark rim: `area` without the picture, and an ink line round it.
    @ViewBuilder
    private func around(_ game: CGRect, in area: CGRect) -> some View {
        let bezel = FGConsolePlastic.bezel, ink = FGPalette.current.ink
        block(CGRect(x: area.minX, y: area.minY, width: area.width, height: game.minY - area.minY), bezel)
        block(CGRect(x: area.minX, y: game.maxY, width: area.width, height: area.maxY - game.maxY), bezel)
        block(CGRect(x: area.minX, y: game.minY, width: game.minX - area.minX, height: game.height), bezel)
        block(CGRect(x: game.maxX, y: game.minY, width: area.maxX - game.maxX, height: game.height), bezel)
        if game.minY > area.minY { block(CGRect(x: game.minX - 2, y: game.minY - 2, width: game.width + 4, height: 2), ink) }
        if game.maxY < area.maxY { block(CGRect(x: game.minX - 2, y: game.maxY, width: game.width + 4, height: 2), ink) }
        if game.minX > area.minX { block(CGRect(x: game.minX - 2, y: game.minY, width: 2, height: game.height), ink) }
        if game.maxX < area.maxX { block(CGRect(x: game.maxX, y: game.minY, width: 2, height: game.height), ink) }
        if fold == nil {
            if area.minX > 0 { block(CGRect(x: area.minX, y: 0, width: 2, height: area.height), ink) }
            if area.width + area.minX < area.maxX + 1, area.minX > 0 { block(CGRect(x: area.maxX - 2, y: 0, width: 2, height: area.height), ink) }
        }
    }

    @ViewBuilder
    private func block(_ frame: CGRect, _ color: UInt32) -> some View {
        if frame.width > 0, frame.height > 0 {
            Rectangle().fill(Color(rgb: color)).frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
        }
    }

    @ViewBuilder
    private func shell(_ frame: CGRect) -> some View {
        if frame.width > 0, frame.height > 0, let image = FGConsoleArt.speckle(plastic) {
            Image(decorative: image, scale: 1 / fgPixel).resizable(resizingMode: .tile).interpolation(.none)
                .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
        }
    }

    private func isFree(_ frame: CGRect) -> Bool {
        !controls.contains { $0.insetBy(dx: -6, dy: -6).intersects(frame) } && housing.map { !$0.intersects(frame) } != false
            && !picture.intersects(frame)
    }

    /// Drawn only where no control is.
    @ViewBuilder
    private func ornament(_ image: CGImage?, at center: CGPoint) -> some View {
        if let image {
            let size = CGSize(width: CGFloat(image.width) * fgPixel, height: CGFloat(image.height) * fgPixel)
            let frame = CGRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(), width: size.width, height: size.height)
            if isFree(frame) {
                Image(decorative: image, scale: 1 / fgPixel).interpolation(.none).offset(x: frame.minX, y: frame.minY)
            }
        }
    }
}

/// The large console of a phone that opens: where its bezel, its plastic and
/// its hinge go around the picture.
struct FGOpenedShell: Equatable {
    let picture: CGRect
    let size: CGSize
    let fold: FGFold

    static let rim: CGFloat = 10

    /// The hinge on the drawing grid while the phone is half open. None is
    /// drawn over a picture that takes the whole screen.
    var hinge: CGRect? {
        guard fold.isHalfOpen, !picture.intersects(fold.frame.insetBy(dx: 0, dy: 1)) else { return nil }
        func grid(_ value: CGFloat) -> CGFloat { (value / fgPixel).rounded() * fgPixel }
        return fold.isHorizontal
            ? CGRect(x: 0, y: grid(fold.frame.minY), width: size.width, height: grid(fold.frame.height))
            : CGRect(x: grid(fold.frame.minX), y: 0, width: grid(fold.frame.width), height: size.height)
    }

    /// The halves on each side of the hinge, or the whole console.
    var pieces: [CGRect] {
        guard let hinge else { return [CGRect(origin: .zero, size: size)] }
        let panes = FGFold(frame: hinge, isHalfOpen: true).panes(in: size)
        return [panes.first, panes.second]
    }

    /// The dark edge round the picture. Where only a sliver of plastic would
    /// be left it reaches the end of its piece.
    var bezel: CGRect {
        let game = picture.integral
        let piece = pieces.first { $0.intersects(game) } ?? CGRect(origin: .zero, size: size)
        let edge = game.insetBy(dx: -Self.rim, dy: -Self.rim)
        let sliver: CGFloat = 14
        let minX = edge.minX - piece.minX < sliver ? piece.minX : edge.minX, minY = edge.minY - piece.minY < sliver ? piece.minY : edge.minY
        let maxX = piece.maxX - edge.maxX < sliver ? piece.maxX : edge.maxX, maxY = piece.maxY - edge.maxY < sliver ? piece.maxY : edge.maxY
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Where the coloured plastic shows.
    var plastic: [CGRect] {
        let bezel = bezel
        // Whole columns beside the picture of a console held sideways, whole
        // rows above and below it otherwise: each control lies on one.
        let inColumns = size.width > size.height && hinge == nil
        return pieces.flatMap { piece -> [CGRect] in
            guard piece.intersects(bezel) else { return [piece] }
            let columns = [CGRect(x: piece.minX, y: piece.minY, width: bezel.minX - piece.minX, height: piece.height),
                           CGRect(x: bezel.maxX, y: piece.minY, width: piece.maxX - bezel.maxX, height: piece.height)]
            let rows = [CGRect(x: piece.minX, y: piece.minY, width: piece.width, height: bezel.minY - piece.minY),
                        CGRect(x: piece.minX, y: bezel.maxY, width: piece.width, height: piece.maxY - bezel.maxY)]
            return inColumns
                ? columns + rows.map { CGRect(x: bezel.minX, y: $0.minY, width: bezel.width, height: $0.height) }
                : rows + columns.map { CGRect(x: $0.minX, y: bezel.minY, width: $0.width, height: bezel.height) }
        }.filter { $0.width > 0 && $0.height > 0 }
    }

    // MARK: Ornaments

    /// Where the buttons are: the lower half, the wings or the right page.
    private var desk: CGRect {
        let bezel = bezel
        if fold.isHorizontal {
            let top = hinge?.maxY ?? bezel.maxY
            return CGRect(x: 0, y: top, width: size.width, height: size.height - top)
        }
        if let hinge { return CGRect(x: hinge.maxX, y: 0, width: size.width - hinge.maxX, height: size.height) }
        return CGRect(origin: .zero, size: size)
    }

    var screws: [CGPoint] {
        let desk = desk
        var points = [CGPoint(x: desk.minX + 16, y: desk.minY + 30), CGPoint(x: desk.maxX - 16, y: desk.minY + 30)]
        if fold.isHorizontal, hinge != nil { points += [CGPoint(x: 16, y: bezel.maxY - 26), CGPoint(x: size.width - 16, y: bezel.maxY - 26)] }
        return points
    }

    var sticker: CGPoint {
        if fold.isHorizontal { return CGPoint(x: size.width / 2, y: desk.minY + desk.height * 0.42) }
        if hinge != nil { return CGPoint(x: desk.minX + 76, y: size.height * 0.68) }
        return CGPoint(x: bezel.minX / 2, y: size.height * 0.34)
    }

    var mark: CGPoint {
        if fold.isHorizontal { return CGPoint(x: size.width / 2, y: desk.minY + desk.height * 0.58) }
        if hinge != nil { return CGPoint(x: desk.minX + 76, y: size.height * 0.80) }
        return CGPoint(x: middle, y: (bezel.maxY + size.height) / 2)
    }

    /// The middle of the console or, half open, of the left page: over the
    /// bend it would break in two.
    private var middle: CGFloat { fold.isHalfOpen ? fold.frame.minX / 2 : size.width / 2 }

    var grille: CGPoint {
        // Under the picture, like the speaker of a handheld.
        if fold.isHorizontal { return CGPoint(x: size.width / 2, y: (bezel.maxY + (hinge?.minY ?? bezel.maxY + 40)) / 2) }
        if let hinge { return CGPoint(x: hinge.minX - 74, y: (bezel.maxY + size.height) / 2 + 40) }
        return CGPoint(x: middle, y: bezel.minY / 2)
    }

    var grilleColumns: Int { fold.isHorizontal || hinge == nil ? 9 : 7 }
}

extension FGConsoleArt {
    /// The hinge between the two halves of the console: three barrels on a
    /// steel axle, twenty pixels thick.
    static func hinge(_ plastic: FGConsolePlastic, length: Int, isHorizontal: Bool) -> CGImage? {
        let ink = FGPalette.current.ink, thickness = 20
        return FGPixelCache.painted("console/hinge/\(plastic)/\(ink)/\(length)/\(isHorizontal)",
                                    width: isHorizontal ? length : thickness, height: isHorizontal ? thickness : length) { a in
            func rect(_ along: Int, _ across: Int, _ w: Int, _ h: Int, _ color: UInt32) {
                isHorizontal ? a.rect(along, across, w, h, color) : a.rect(across, along, h, w, color)
            }
            rect(0, 0, length, thickness, FGConsolePlastic.bezelDeep)
            rect(0, 0, length, 1, ink)
            rect(0, thickness - 1, length, 1, ink)
            // The axle shows between the barrels.
            rect(0, 6, length, 8, ink)
            rect(0, 7, length, 6, 0x6E5A86)
            rect(0, 8, length, 1, 0xB9A7CF)
            rect(0, 11, length, 2, 0x4B3A5E)
            for (start, end) in [(0.05, 0.31), (0.355, 0.645), (0.69, 0.95)] {
                let x = Int(Double(length) * start), w = Int(Double(length) * end) - x
                rect(x + 1, 1, w - 2, 18, ink)
                rect(x, 2, w, 16, ink)
                rect(x + 1, 2, w - 2, 16, plastic.base)
                rect(x + 1, 3, w - 2, 2, plastic.light)
                rect(x + 1, 11, w - 2, 4, plastic.shade)
                rect(x + 1, 15, w - 2, 3, plastic.dark)
                // A ring at each end and grooves in the middle, for the grip.
                for ring in [x + 5, x + w - 7] {
                    rect(ring, 2, 2, 16, plastic.dark)
                    rect(ring + 2, 3, 1, 12, plastic.light)
                }
                let grooves = min(9, max(3, w / 16))
                for index in 0..<grooves {
                    let groove = x + w / 2 - grooves * 2 + index * 4
                    rect(groove, 7, 2, 6, plastic.dark)
                }
            }
        }
    }
}

/// «FGplay» pressed into the plastic.
private struct FGEngravedMark: View {
    let color: UInt32
    var light: UInt32?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Text(verbatim: "FGplay")
            .font(.custom(FGFont.isReady ? FGFont.bold : "", fixedSize: FGFont.snapped(24, displayScale: displayScale)))
            .foregroundStyle(Color(rgb: color))
            .shadow(color: light.map { Color(rgb: $0) } ?? .clear, radius: 0, x: 0, y: fgPixel)
            .fixedSize()
    }
}
