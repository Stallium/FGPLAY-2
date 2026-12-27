import CoreGraphics
import CoreText
import PlayerCore
import SwiftUI

// The pieces every screen is made of: FGplay's own lettering, cream windows
// with a title tab, thick buttons, wooden signs and speech bubbles.

// MARK: - Lettering

/// «Cartel», FGplay's own typeface (Scripts/brand/valley/make_font.py).
enum FGFont {
    static let regular = "FGplayCartel-Regular"
    static let bold = "FGplayCartel-Bold"
    /// Rows of pixels in one line of text; the font's em.
    static let rows: CGFloat = 12

    /// Registers both weights once, before the first letter is drawn.
    static let isReady: Bool = {
        for name in [regular, bold] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { return false }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return true
    }()

    /// The nearest size whose pixels are whole on this screen.
    static func snapped(_ size: CGFloat, displayScale: CGFloat) -> CGFloat {
        let scale = max(displayScale, 1)
        let pixels = size * scale / rows
        // A standard-resolution screen has no whole step between 12 and 24 pt.
        guard scale >= 2 || abs(pixels - pixels.rounded()) < 0.2 else { return size }
        return max(1, pixels.rounded()) * rows / scale
    }
}

enum FGTextStyle {
    /// The word on the main button.
    case hero
    case title, body, small

    var points: CGFloat {
        switch self {
        case .hero: 48
        case .title: 32
        case .body: 24
        case .small: 17
        }
    }

    var textStyle: Font.TextStyle {
        switch self {
        case .hero: .largeTitle
        case .title: .title2
        case .body: .body
        case .small: .footnote
        }
    }
}

private struct FGTextModifier: ViewModifier {
    let style: FGTextStyle
    let isBold: Bool
    @ScaledMetric private var size: CGFloat
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(style: FGTextStyle, isBold: Bool) {
        self.style = style
        self.isBold = isBold
        _size = ScaledMetric(wrappedValue: style.points, relativeTo: style.textStyle)
    }

    func body(content: Content) -> some View {
        // The largest sizes read better in the system font.
        if dynamicTypeSize.isAccessibilitySize || !FGFont.isReady {
            content.font(.system(style.textStyle, design: .rounded).weight(isBold ? .heavy : .medium))
        } else {
            content.font(.custom(
                isBold ? FGFont.bold : FGFont.regular,
                fixedSize: FGFont.snapped(size, displayScale: displayScale)
            ))
        }
    }
}

extension View {
    /// FGplay's lettering. It follows Dynamic Type like any other text.
    func fgText(_ style: FGTextStyle = .body, bold: Bool = false) -> some View {
        modifier(FGTextModifier(style: style, isBold: bold))
    }
}

extension FG {
    /// Coral of title tabs and cursors.
    static var coral: Color { berry }
    /// Secondary text on paper.
    static var inkSoft: Color { Color(rgb: inkSoftRGB) }
    /// Paper of the chosen row.
    static var highlight: Color { Color(rgb: FGPalette.current.sun.fgMixed(with: FGPalette.current.paper, 0.6)) }
    static let wood = Color(rgb: 0xA8683F)
    static let plum = Color(rgb: 0x6A4FA0)
    static let bark = Color(rgb: 0x8A5037)

    static var inkSoftRGB: UInt32 { FGPalette.current.ink.fgMixed(with: FGPalette.current.paper, 0.33) }
}

/// Big raised lettering, like the title on a cartridge.
struct FGRaisedTitle: View {
    let text: String
    var scale = 2
    var fill: UInt32?
    @Environment(\.fgPalette) private var palette

    init(_ text: String, scale: Int = 2, fill: UInt32? = nil) {
        self.text = text
        self.scale = scale
        self.fill = fill
    }

    var body: some View {
        if let image = Self.image(text, scale: scale, fill: fill ?? palette.sun, palette: palette) {
            Image(image, scale: 1, label: Text(text))
                .resizable()
                .interpolation(.none)
                .frame(width: CGFloat(image.width) * fgPixel, height: CGFloat(image.height) * fgPixel)
        } else {
            Text(text).fgText(.title, bold: true).foregroundStyle(.white)
        }
    }

    private static func image(_ text: String, scale s: Int, fill: UInt32, palette: FGPalette) -> CGImage? {
        guard FGFont.isReady else { return nil }
        return FGPixelCache.image("title/\(text)/\(s)/\(fill)/\(palette.ink)/\(palette.sunDeep)") {
            let mask = FGLetterMask(text)
            guard mask.width > 0 else { return nil }
            let canvas = FGPixelCanvas(width: mask.width * s + 2, height: mask.height * s + 5)
            let cells = mask.cells.map { (x: $0.x * s + 1, y: $0.y * s + 1) }
            for depth in 0..<4 {
                for cell in cells { canvas.rect(cell.x - 1, cell.y - 1 + depth, s + 2, s + 2, palette.ink) }
            }
            for cell in cells { canvas.rect(cell.x, cell.y + 2, s, s, palette.sunDeep) }
            for cell in cells { canvas.rect(cell.x, cell.y, s, s, fill) }
            for cell in mask.cells where cell.y < 4 && !mask.isFilled(cell.x, cell.y - 1) {
                canvas.rect(cell.x * s + 1, cell.y * s + 1, s, 1, 0xFFF6DF)
            }
            return canvas.image
        }
    }
}

/// The pixels of a line of text in the bold weight.
struct FGLetterMask {
    private(set) var cells: [(x: Int, y: Int)] = []
    private(set) var width = 0
    private(set) var height = 0
    private var filled: Set<Int> = []

    init(_ text: String) {
        guard FGFont.isReady else { return }
        let font = CTFontCreateWithName(FGFont.bold as CFString, FGFont.rows, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
        let columns = Int(CTLineGetTypographicBounds(line, nil, nil, nil).rounded(.up)), rows = Int(FGFont.rows)
        guard columns > 0, columns < 2_000 else { return }
        var bytes = [UInt8](repeating: 0, count: columns * rows)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            context.setShouldAntialias(false)
            context.setFillColor(gray: 1, alpha: 1)
            context.textPosition = CGPoint(x: 0, y: 2)
            CTLineDraw(line, context)
        }
        for index in bytes.indices where bytes[index] > 127 {
            cells.append((index % columns, index / columns))
        }
        let top = cells.map(\.y).min() ?? 0, bottom = cells.map(\.y).max() ?? 0
        cells = cells.map { ($0.x, $0.y - top) }
        width = (cells.map(\.x).max() ?? -1) + 1
        height = bottom - top + 1
        filled = Set(cells.map { $0.y * 4_096 + $0.x })
    }

    func isFilled(_ x: Int, _ y: Int) -> Bool { y >= 0 && filled.contains(y * 4_096 + x) }
}

// MARK: - Windows

enum FGWindowStyle: String {
    /// Cream paper with a green line.
    case paper
    /// Night blue with a gold line.
    case night

    var text: Color { self == .paper ? FG.ink : FG.paper }
    var softText: Color { self == .paper ? FG.inkSoft : Color(rgb: 0xB9BEE6) }
    var accent: Color { self == .paper ? FG.skyDeep : FG.sun }
}

/// The frame of every window: ink outline, an inner line and four corner
/// ornaments.
struct FGWindowFrame: View {
    var style: FGWindowStyle = .paper
    @Environment(\.fgPalette) private var palette

    var body: some View {
        FGStretchedImage(image: Self.image(style, palette), edge: 9)
    }

    private static func image(_ style: FGWindowStyle, _ palette: FGPalette) -> CGImage? {
        let isPaper = style == .paper
        let paper = isPaper ? palette.paper : palette.night, line = isPaper ? palette.sky : palette.sun
        let shade = isPaper ? palette.paper.fgMixed(with: palette.sunDeep, 0.2) : palette.nightDeep
        let n = 22
        return FGPixelCache.painted("window/\(paper)/\(line)/\(palette.ink)/\(shade)", width: n, height: n) { a in
            a.rect(2, 0, n - 4, n, palette.ink); a.rect(0, 2, n, n - 4, palette.ink); a.rect(1, 1, n - 2, n - 2, palette.ink)
            a.rect(2, 2, n - 4, n - 4, paper); a.rect(2, n - 4, n - 4, 2, shade)
            a.rect(4, 3, n - 8, 1, line); a.rect(4, n - 4, n - 8, 1, line)
            a.rect(3, 4, 1, n - 8, line); a.rect(n - 4, 4, 1, n - 8, line)
            for (x, y) in [(3, 3), (n - 6, 3), (3, n - 6), (n - 6, n - 6)] {
                a.rect(x, y, 3, 3, line); a.pixel(x + 1, y + 1, paper)
            }
        }
    }
}

/// The coloured tab with a window's title, over its top edge.
struct FGWindowTab: View {
    let title: String
    var color: Color = FG.coral
    @Environment(\.fgPalette) private var palette

    var body: some View {
        let rgb = color.fgRGB, ink = palette.ink
        Text(title)
            .fgText(.body, bold: true)
            .foregroundStyle(Color(rgb: 0xFFF6DF))
            .shadow(color: Color(rgb: rgb.fgMixed(with: ink, 0.6)), radius: 0, x: fgPixel, y: fgPixel)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            // Smaller for a long title, never for a tall window.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 7 * fgPixel)
            .padding(.vertical, 2 * fgPixel)
            .background {
                FGStretchedImage(image: FGPixelCache.painted("tab/\(rgb)/\(ink)", width: 15, height: 15) { a in
                    a.rect(1, 0, 13, 15, ink); a.rect(0, 1, 15, 13, ink); a.rect(1, 1, 13, 13, rgb)
                    a.rect(2, 2, 11, 1, rgb.fgMixed(with: 0xFFFFFF, 0.4)); a.rect(1, 12, 13, 2, rgb.fgMixed(with: ink, 0.35))
                }, edge: 5)
            }
            .accessibilityAddTraits(.isHeader)
    }
}

/// A window with its content and, over the top edge, a coloured title tab.
struct FGWindow<Content: View>: View {
    var title: String?
    var tab: Color = FG.coral
    var style: FGWindowStyle = .paper
    var padding = EdgeInsets(top: 12, leading: 18, bottom: 16, trailing: 18)
    @ViewBuilder var content: () -> Content
    @Environment(\.fgPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // In the flow of the window, so the content starts below it
            // however large its letters are.
            if let title {
                FGWindowTab(title: title, color: tab).padding(.horizontal, 14).zIndex(1)
            }
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .foregroundStyle(style.text)
            .tint(style.accent)
            .padding(padding)
            .padding(.top, title == nil ? 0 : -6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { FGWindowFrame(style: style).padding(.top, title == nil ? 0 : -16) }
        }
        .accessibilityElement(children: .contain)
    }
}

/// «Jugado ....... 52 min»: a name and its value, joined by dots.
struct FGDottedRow: View {
    let name: String
    let value: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            Text(name).foregroundStyle(FG.inkSoft).layoutPriority(1)
            if !dynamicTypeSize.isAccessibilitySize {
                FGHorizontalRule()
                    .stroke(FG.ink.opacity(0.28), style: StrokeStyle(lineWidth: 2, dash: [2, 4]))
                    .frame(height: 2)
                    .accessibilityHidden(true)
            }
            Text(value).multilineTextAlignment(.trailing).layoutPriority(2)
        }
        .fgText(.body)
        .accessibilityElement(children: .combine)
    }
}

struct FGHorizontalRule: Shape {
    func path(in rect: CGRect) -> Path {
        Path { $0.move(to: CGPoint(x: rect.minX, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
    }
}

/// What the hero says, in a bubble that points down at them.
struct FGSpeechBubble: View {
    let text: String
    /// A second line in another colour, for how something is going.
    var note: String?
    var noteColor: Color = FG.skyDeep
    var style: FGTextStyle = .body
    /// Distance of the tail from the left edge.
    var tail: CGFloat = 48
    @Environment(\.fgPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text).foregroundStyle(FG.ink)
            if let note { Text(note).foregroundStyle(noteColor) }
        }
            .fgText(style)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                FGStretchedImage(image: FGPixelCache.painted("bubble/\(palette.paper)/\(palette.ink)", width: 12, height: 12) { a in
                    a.rect(1, 0, 10, 12, palette.ink); a.rect(0, 1, 12, 10, palette.ink); a.rect(1, 1, 10, 10, palette.paper)
                    a.rect(1, 9, 10, 2, palette.paper.fgMixed(with: palette.sunDeep, 0.2))
                }, edge: 4)
            }
            .overlay(alignment: .bottomLeading) {
                if let image = FGPixelCache.painted("tail/\(palette.paper)/\(palette.ink)", width: 9, height: 7, { a in
                    for row in 0..<5 {
                        a.rect(1, row, 7 - row, 1, palette.paper); a.pixel(0, row, palette.ink); a.pixel(8 - row, row, palette.ink)
                    }
                    a.rect(1, 5, 2, 1, palette.ink)
                }) {
                    Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
                        .offset(x: tail, y: 6 * fgPixel)
                }
            }
            .padding(.bottom, 5 * fgPixel)
    }
}

// MARK: - Buttons

enum FGButtonFace: String {
    case sun, paper, sky, night, coral

    var colors: (face: UInt32, light: UInt32, shade: UInt32, text: UInt32) {
        let palette = FGPalette.current
        switch self {
        case .sun: return (palette.sun, palette.sun.fgMixed(with: 0xFFFFFF, 0.45), palette.sunDeep, palette.ink)
        case .paper: return (palette.paper, 0xFFFFFF, palette.paper.fgMixed(with: 0x8A6A3A, 0.32), palette.ink)
        case .sky: return (palette.sky, palette.sky.fgMixed(with: 0xFFFFFF, 0.45), palette.skyDeep, 0xFFF6DF)
        case .night: return (palette.night.fgMixed(with: 0xFFFFFF, 0.08), palette.night.fgMixed(with: 0xFFFFFF, 0.3),
                             palette.nightDeep.fgMixed(with: palette.night, 0.4), 0xFFF6DF)
        case .coral: return (palette.berry, palette.berry.fgMixed(with: 0xFFFFFF, 0.4), palette.berryDeep, 0xFFF6DF)
        }
    }

    var textColor: Color { Color(rgb: colors.text) }
}

/// The body of a button: a lit face over a thick lower edge.
struct FGButtonFrame: View {
    var face: FGButtonFace
    var isPressed = false
    @Environment(\.fgPalette) private var palette

    var body: some View {
        FGStretchedImage(image: Self.image(face, isPressed, ink: palette.ink), edge: 9)
    }

    private static func image(_ face: FGButtonFace, _ pressed: Bool, ink: UInt32) -> CGImage? {
        let c = face.colors, n = 22, top = pressed ? 2 : 0, lip = pressed ? 1 : 3
        return FGPixelCache.painted("button/\(c)/\(ink)/\(pressed)", width: n, height: n) { a in
            a.rect(2, top, n - 4, n - top, ink); a.rect(0, top + 2, n, n - top - 4, ink); a.rect(1, top + 1, n - 2, n - top - 2, ink)
            a.rect(2, top + 1, n - 4, n - top - 2, c.shade); a.rect(1, top + 2, n - 2, n - top - 4, c.shade)
            a.rect(2, top + 1, n - 4, n - top - 2 - lip, c.face); a.rect(1, top + 2, n - 2, n - top - 4 - lip, c.face)
            a.rect(3, top + 2, n - 6, 1, c.light); a.rect(2, top + 3, 1, n - top - 6 - lip, c.light)
            a.rect(n - 8, top + 3, 3, 1, c.light); a.pixel(n - 5, top + 4, c.light)
        }
    }
}

/// A label on a button that sinks under the finger. Shared by the styles.
struct FGButtonBody<Label: View>: View {
    let label: Label
    var face: FGButtonFace = .sun
    var isPressed = false
    var minWidth: CGFloat?
    var minHeight: CGFloat = 48
    var fullWidth = false
    var horizontalPadding: CGFloat = 16
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.fgPalette) private var palette

    var body: some View {
        label
            // A plain title; labels with their own lettering keep it.
            .fgText(.body, bold: true)
            .foregroundStyle(face.textColor)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 5)
            .padding(.bottom, 11)
            .frame(minWidth: minWidth, maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight)
            .offset(y: isPressed ? 2 * fgPixel : 0)
            .background(FGButtonFrame(face: face, isPressed: isPressed))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.55)
    }
}

struct FGPixelButtonStyle: ButtonStyle {
    var face: FGButtonFace = .sun
    var minWidth: CGFloat?
    var minHeight: CGFloat = 48
    var fullWidth = false
    var horizontalPadding: CGFloat = 16
    var sound = FGSoundEffect.move

    func makeBody(configuration: Configuration) -> some View {
        FGButtonBody(
            label: configuration.label, face: face, isPressed: configuration.isPressed, minWidth: minWidth,
            minHeight: minHeight, fullWidth: fullWidth, horizontalPadding: horizontalPadding
        )
        .fgPressSound(configuration.isPressed, sound)
    }
}

/// A square button with one icon.
struct FGSquareButton: View {
    let icon: FGSprite
    let label: String
    var face: FGButtonFace = .paper
    var width: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button(action: action) { FGPixelIcon(icon) }
            .buttonStyle(FGPixelButtonStyle(face: face, minWidth: width, horizontalPadding: 4))
            .accessibilityLabel(label)
    }
}

/// The main button: ▶ and one big word.
struct FGPlayButton: View {
    let title: String
    var symbol = "▶"
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isBusy {
                    ProgressView().tint(FG.ink)
                } else {
                    Text(verbatim: symbol).accessibilityHidden(true)
                }
                Text(title).lineLimit(1).minimumScaleFactor(0.5)
            }
            .fgText(.hero, bold: true)
        }
        .buttonStyle(FGPixelButtonStyle(face: .sun, minHeight: 64, fullWidth: true, sound: .accept))
    }
}

// MARK: - Wood

/// A wooden sign hanging from two chains.
struct FGHangingSign: View {
    let title: String
    var count: Int?
    @Environment(\.fgPalette) private var palette
    @Environment(\.fgLook) private var look

    var body: some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(Color(rgb: look.sign.text))
            if let count { Text(count, format: .number).foregroundStyle(Color(rgb: look.sign.count)) }
        }
        .fgText(.body, bold: true)
        .shadow(color: Color(rgb: look.sign.shadow), radius: 0, x: fgPixel, y: fgPixel)
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .background {
            FGWoodBoard(drawing: look.sign.board)
        }
        .background(alignment: .top) {
            HStack {
                chain
                Spacer(minLength: 0)
                chain
            }
            .padding(.horizontal, 14)
            .offset(y: -16)
        }
        .padding(.top, 16)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var chain: some View {
        if let image = FGPixelCache.painted("chain/\(palette.ink)/\(look.sign.chain)", width: 3, height: 8, { a in
            for row in stride(from: 0, to: 8, by: 2) {
                a.rect(0, row, 2, 1, look.sign.chain); a.pixel((row / 2) % 2, row + 1, palette.ink)
            }
        }) {
            Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
        }
    }
}

/// A plank with an ink outline, cut to any size.
struct FGWoodBoard: View {
    var drawing: FGSprite = .plank
    @Environment(\.fgPalette) private var palette

    var body: some View {
        ZStack {
            PixelRoundedRect(step: fgPixel, steps: 1).fill(Color(rgb: palette.ink))
            FGTiledSprite(drawing).padding(fgPixel)
        }
        .accessibilityHidden(true)
    }
}

/// A photo pinned to the wall, with a line of handwriting.
struct FGPolaroid<Picture: View>: View {
    let caption: String
    @ViewBuilder var picture: () -> Picture
    @Environment(\.fgPalette) private var palette

    var body: some View {
        VStack(spacing: 5) {
            Color.clear.aspectRatio(4.0 / 3.0, contentMode: .fit).overlay { picture() }.clipped()
            Text(caption).fgText(.small).foregroundStyle(FG.ink).lineLimit(1)
        }
        .padding(6)
        .padding(.bottom, 3)
        .background {
            ZStack {
                Rectangle().fill(FG.ink)
                Rectangle().fill(Color(rgb: 0xFFF6DF)).padding(fgPixel)
            }
        }
        .overlay(alignment: .top) {
            if let image = FGPixelCache.painted("pin/\(palette.ink)", width: 5, height: 5, { a in
                a.rect(1, 0, 3, 5, palette.ink); a.rect(0, 1, 5, 3, palette.ink); a.rect(1, 1, 3, 3, 0xF26B3A); a.pixel(1, 1, 0xFFC9A8)
            }) {
                Image(decorative: image, scale: 1 / fgPixel).interpolation(.none).offset(y: -5)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
