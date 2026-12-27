import PlayerCore
import SwiftUI

// FGplay's visual language: a valley drawn pixel by pixel, cream windows
// with an ink outline and FGplay's own lettering. Every screen builds from
// these pieces and those in FGValleyKit.swift. Shared by the iPhone/iPad and
// Mac apps, so it uses SwiftUI and PlayerCore only.

// MARK: - Palette

enum FG {
    // The active console theme's colours (see FGPalette). Read at render
    // time, so a theme change shows once the views redraw.
    static var sky: Color { FGPalette.current.color(\.sky) }
    static var skyDeep: Color { FGPalette.current.color(\.skyDeep) }
    static var grass: Color { FGPalette.current.color(\.grass) }
    static var grassDeep: Color { FGPalette.current.color(\.grassDeep) }
    static var sun: Color { FGPalette.current.color(\.sun) }
    static var sunDeep: Color { FGPalette.current.color(\.sunDeep) }
    static var slate: Color { FGPalette.current.color(\.slate) }
    static var slateDeep: Color { FGPalette.current.color(\.slateDeep) }
    static var ink: Color { FGPalette.current.color(\.ink) }
    static var berry: Color { FGPalette.current.color(\.berry) }
    static var berryDeep: Color { FGPalette.current.color(\.berryDeep) }
    static var night: Color { FGPalette.current.color(\.night) }
    static var nightDeep: Color { FGPalette.current.color(\.nightDeep) }
    static var paper: Color { FGPalette.current.color(\.paper) }

    /// Cartridge plastics, picked per game when it has no artwork colour.
    static var cartridgeColors: [Color] { FGPalette.current.cartridges.map { Color(rgb: $0) } }

    static func cartridgeColor(for id: UUID) -> Color {
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        let value = bytes.reduce(0) { $0 &+ Int($1) }
        let colors = cartridgeColors
        return colors[value % colors.count]
    }

    /// Plastic for a cartridge: the artwork's accent when it is colourful
    /// and dark enough for white titles, otherwise a stable colour per game.
    static func cartridgePlastic(accent: AppRGBAColor?, id: UUID) -> Color {
        guard let accent else { return cartridgeColor(for: id) }
        let maxChannel = max(accent.red, accent.green, accent.blue)
        let minChannel = min(accent.red, accent.green, accent.blue)
        let saturation = maxChannel > 0 ? (maxChannel - minChannel) / maxChannel : 0
        guard saturation > 0.35 else { return cartridgeColor(for: id) }
        let luminance = 0.2126 * accent.red + 0.7152 * accent.green + 0.0722 * accent.blue
        // White titles need a mid-dark plastic.
        let keep = luminance > 0.42 ? 1 - min(0.55, (luminance - 0.30) * 1.4) : 1
        return Color(red: accent.red * keep, green: accent.green * keep, blue: accent.blue * keep)
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}

// MARK: - Pixel text

/// A label drawn as real pixel art (see PixelTextRenderer). Use it for short
/// titles and buttons; body copy stays in the system font for legibility.
struct PixelText: View {
    enum Size {
        case display, title, headline, caption

        /// Points per text pixel before snapping to device pixels.
        var pointsPerPixel: CGFloat {
            switch self {
            case .display: 4
            case .title: 3
            case .headline: 2
            case .caption: 1.5
            }
        }

        var textStyle: FGTextStyle {
            switch self {
            case .display, .title: .title
            case .headline: .body
            case .caption: .small
            }
        }
    }

    enum Tone {
        case white, ink, sun, sky, grass, berry

        var fill: PixelTextRenderer.RGBA {
            let palette = FGPalette.current
            switch self {
            case .white: return .white
            case .ink: return palette.rgba(\.ink)
            case .sun: return palette.rgba(\.sun)
            case .sky: return palette.rgba(\.sky)
            case .grass: return palette.rgba(\.grass)
            case .berry: return palette.rgba(\.berry)
            }
        }

        /// The same tone for text without an outline, on paper.
        var plainColor: Color {
            switch self {
            case .white: .white
            case .ink: FG.ink
            case .sun: FG.sunDeep
            case .sky: FG.skyDeep
            case .grass: FG.grassDeep
            case .berry: FG.berryDeep
            }
        }

        var highlight: PixelTextRenderer.RGBA? {
            let palette = FGPalette.current
            switch self {
            case .white, .ink: return nil
            case .sun: return palette.lightRGBA(\.sun)
            case .sky: return palette.lightRGBA(\.sky)
            case .grass: return palette.lightRGBA(\.grass)
            case .berry: return palette.lightRGBA(\.berry)
            }
        }
    }

    let text: String
    var size: Size = .headline
    var tone: Tone = .white
    var outlined = true
    var shadow = false

    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.fgPalette) private var palette

    init(_ text: String, size: Size = .headline, tone: Tone = .white, outlined: Bool = true, shadow: Bool = false) {
        self.text = text
        self.size = size
        self.tone = tone
        self.outlined = outlined
        self.shadow = shadow
    }

    var body: some View {
        let style = PixelTextRenderer.Style(
            size: FGFont.rows,
            fontName: FGFont.bold,
            fill: tone.fill,
            highlight: tone.highlight,
            outline: outlined ? (tone == .ink ? .white : FGPalette.current.rgba(\.ink)) : nil,
            dropShadow: shadow
        )
        if dynamicTypeSize.isAccessibilitySize {
            // Large accessibility text reads better as real text.
            Text(text)
                .fgText(size.textStyle, bold: true)
                .foregroundStyle(tone == .ink ? FG.ink : .white)
        } else if FGFont.isReady, let image = PixelTextRenderer.image(text, style: style) {
            let scale = max(displayScale, 1)
            let points = max(1, (size.pointsPerPixel * scale).rounded()) / scale
            Image(image, scale: 1, label: Text(text))
                .resizable()
                .interpolation(.none)
                .frame(width: CGFloat(image.width) * points, height: CGFloat(image.height) * points)
        } else {
            Text(text).font(.headline)
        }
    }
}

// MARK: - Shapes

/// A rectangle whose corners are pixel staircases, like 8- and 16-bit UI.
struct PixelRoundedRect: InsettableShape {
    var step: CGFloat = 3
    var steps = 2
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let s = min(step, r.width / CGFloat(2 * steps + 1), r.height / CGFloat(2 * steps + 1))
        let n = steps
        var p = Path()
        p.move(to: CGPoint(x: r.minX + CGFloat(n) * s, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - CGFloat(n) * s, y: r.minY))
        for k in 0..<n {
            p.addLine(to: CGPoint(x: r.maxX - CGFloat(n - 1 - k) * s, y: r.minY + CGFloat(k) * s))
            p.addLine(to: CGPoint(x: r.maxX - CGFloat(n - 1 - k) * s, y: r.minY + CGFloat(k + 1) * s))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - CGFloat(n) * s))
        for k in 0..<n {
            p.addLine(to: CGPoint(x: r.maxX - CGFloat(k) * s, y: r.maxY - CGFloat(n - 1 - k) * s))
            p.addLine(to: CGPoint(x: r.maxX - CGFloat(k + 1) * s, y: r.maxY - CGFloat(n - 1 - k) * s))
        }
        p.addLine(to: CGPoint(x: r.minX + CGFloat(n) * s, y: r.maxY))
        for k in 0..<n {
            p.addLine(to: CGPoint(x: r.minX + CGFloat(n - 1 - k) * s, y: r.maxY - CGFloat(k) * s))
            p.addLine(to: CGPoint(x: r.minX + CGFloat(n - 1 - k) * s, y: r.maxY - CGFloat(k + 1) * s))
        }
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + CGFloat(n) * s))
        for k in 0..<n {
            p.addLine(to: CGPoint(x: r.minX + CGFloat(k) * s, y: r.minY + CGFloat(n - 1 - k) * s))
            p.addLine(to: CGPoint(x: r.minX + CGFloat(k + 1) * s, y: r.minY + CGFloat(n - 1 - k) * s))
        }
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> PixelRoundedRect {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

// MARK: - Panels

enum FGPanelStyle {
    /// Paper by day, night blue in the dark: for text in `.primary`.
    case glass, frost
    /// The cream text box of handheld RPGs.
    case paper
    /// Dark plum, for chips and captions with white text.
    case slate
}

struct FGPanelBackground: View {
    var style: FGPanelStyle = .glass
    var step: CGFloat = 3
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.fgPalette) private var palette

    var body: some View {
        let shape = PixelRoundedRect(step: step)
        let isNight = colorScheme == .dark && (style == .glass || style == .frost)
        // The inner line of the big windows, kept for panels with room.
        let line: Color = style == .slate ? .white.opacity(0.12) : (isNight ? FG.sun : FG.sky).opacity(step >= 3 ? 1 : 0)
        ZStack {
            switch style {
            case .paper:
                // Button faces and text boxes stay light by day and by night.
                shape.fill(FG.paper)
            case .slate:
                shape.fill(FG.slateDeep)
                shape.inset(by: step).fill(FG.slate)
            case .glass, .frost:
                shape.fill(colorScheme == .dark ? FG.night : FG.paper)
            }
            shape.inset(by: step).strokeBorder(line, lineWidth: 2)
            shape.strokeBorder(FG.ink, lineWidth: step)
        }
    }
}

extension View {
    /// Places the view on an FGplay panel with a pixel outline.
    func fgPanel(_ style: FGPanelStyle = .glass, step: CGFloat = 3) -> some View {
        background(FGPanelBackground(style: style, step: step))
    }
}

// MARK: - Buttons

/// Chunky buttons that sink under the finger, like a handheld's face buttons.
struct FGButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger, success }

    var kind: Kind = .primary
    var step: CGFloat = 3
    var fullWidth = true

    private var face: FGButtonFace {
        switch kind {
        case .primary: .sun
        case .secondary: .paper
        case .danger: .coral
        case .success: .sky
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        FGButtonBody(
            label: configuration.label, face: face, isPressed: configuration.isPressed, minHeight: 52, fullWidth: fullWidth
        )
    }
}

/// Square icon button for toolbars ("+", settings).
struct FGIconButtonStyle: ButtonStyle {
    var size: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        FGButtonBody(
            label: configuration.label.font(.system(size: 19, weight: .heavy)), face: .paper,
            isPressed: configuration.isPressed, minWidth: size, minHeight: size, horizontalPadding: 4
        )
    }
}

// MARK: - Background

/// The background the player chose (`fgBackdrop`): by default the valley at
/// its hour (`fgLandscape`).
struct FGSceneBackground: View {
    @Environment(\.fgBackdrop) private var backdrop
    @Environment(\.fgPalette) private var palette

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                switch backdrop {
                case .pixelWorld:
                    FGValleyBackground()
                case .scene(let id):
                    FG.nightDeep
                    if let scene = FGPixelScene(rawValue: id) { FGPixelSceneView(scene: scene) }
                case .picture(let image):
                    Color.black
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                    // A light veil keeps white titles readable on any photo.
                    Color.black.opacity(0.18)
                case .color(let color):
                    color
                case .gradient(let from, let to):
                    LinearGradient(colors: [from, to], startPoint: .topLeading, endPoint: .bottomTrailing)
                case .clear:
                    Color.clear
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Progress bar

/// A segmented, HP-style bar.
struct FGProgressBar: View {
    var value: Double
    var tint: Color = FG.grass
    @Environment(\.fgPalette) private var palette

    var body: some View {
        GeometryReader { proxy in
            let shape = PixelRoundedRect(step: 2, steps: 1)
            ZStack(alignment: .leading) {
                shape.fill(FG.slateDeep)
                shape.inset(by: 3)
                    .fill(tint)
                    .frame(width: max(0, proxy.size.width * min(max(value, 0), 1)))
                shape.strokeBorder(FG.ink, lineWidth: 2)
            }
        }
        .frame(height: 14)
        .accessibilityElement()
        .accessibilityValue(Text(value.formatted(.percent.precision(.fractionLength(0)))))
    }
}

// MARK: - Cartridge

/// A game shown as a retro cartridge: coloured plastic, the style's grip
/// and decorations, and the artwork as its label. The style and an optional
/// plastic picture come from `fgCartridgeLook`.
struct FGCartridgeShell<Label: View>: View {
    var plastic: Color
    var isSelected = false
    @ViewBuilder var label: () -> Label
    @Environment(\.fgCartridgeLook) private var look
    @Environment(\.fgPalette) private var palette

    var body: some View {
        let style = look.style.shellStyle
        let shape = FGCartridgeShape(style: style)
        VStack(spacing: 0) {
            FGCartridgeHeader(style: style)
                .accessibilityHidden(true)
            label()
                .padding(.leading, style == .disc ? 10 : 0)
        }
        .background {
            ZStack {
                if let texture = look.texture {
                    // The picture fills the cartridge and is cut to it; on
                    // its own, scaledToFill would spill over its neighbours.
                    Color.clear
                        .overlay {
                            Image(decorative: texture, scale: 1)
                                .resizable()
                                .scaledToFill()
                        }
                        .clipShape(shape)
                } else {
                    shape.fill(plastic)
                }
                shape.fill(LinearGradient(
                    colors: [.white.opacity(0.12), .clear, .black.opacity(0.22)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                if style == .disc {
                    // Jewel case: a dark spine on the left, clear plastic on top.
                    HStack(spacing: 0) {
                        Rectangle().fill(.black.opacity(0.35)).frame(width: 10)
                        Spacer(minLength: 0)
                    }
                    .clipShape(shape)
                    shape.fill(LinearGradient(
                        colors: [.white.opacity(0.35), .white.opacity(0.0), .white.opacity(0.18)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                } else {
                    shape.inset(by: 4).fill(LinearGradient(
                        colors: [.white.opacity(0.28), .white.opacity(0.0), .white.opacity(0.08)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                }
                shape.strokeBorder(isSelected ? FG.sun : FG.ink, lineWidth: isSelected ? 5 : 4)
            }
            // One flat layer instead of several shapes per card while scrolling.
            .drawingGroup()
        }
    }
}

/// The outline of each cartridge style.
struct FGCartridgeShape: InsettableShape {
    var style: AppCartridgeStyle
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        switch style {
        case .classic, .cassette:
            return PixelRoundedRect(step: 4, steps: 2).path(in: r)
        case .pocket:
            // Square body with the top-right corner cut away.
            let cut = min(r.width, r.height) * 0.16
            var p = Path()
            p.move(to: CGPoint(x: r.minX + 4, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - cut, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + cut))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 4))
            p.addLine(to: CGPoint(x: r.maxX - 4, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + 4, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - 4))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + 4))
            p.closeSubpath()
            return p
        case .super16:
            // Rounded top, square bottom with a notch on each side.
            let notch = r.height * 0.12
            var p = Path()
            let radius = min(14, r.width * 0.12)
            p.move(to: CGPoint(x: r.minX, y: r.minY + radius))
            p.addQuadCurve(to: CGPoint(x: r.minX + radius, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - radius, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + radius), control: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - notch * 2))
            p.addLine(to: CGPoint(x: r.maxX - 5, y: r.maxY - notch * 2))
            p.addLine(to: CGPoint(x: r.maxX - 5, y: r.maxY - notch))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - notch))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - notch))
            p.addLine(to: CGPoint(x: r.minX + 5, y: r.maxY - notch))
            p.addLine(to: CGPoint(x: r.minX + 5, y: r.maxY - notch * 2))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - notch * 2))
            p.closeSubpath()
            return p
        case .console64:
            // Slanted shoulders at the top.
            let shoulder = r.width * 0.12
            var p = Path()
            p.move(to: CGPoint(x: r.minX + shoulder, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - shoulder, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + shoulder * 0.8))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 6))
            p.addLine(to: CGPoint(x: r.maxX - 6, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + 6, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - 6))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + shoulder * 0.8))
            p.closeSubpath()
            return p
        case .advance:
            // A raised tab across the middle of the top edge.
            let tab = r.width * 0.5
            let tabHeight: CGFloat = 8
            var p = Path()
            p.move(to: CGPoint(x: r.minX + 4, y: r.minY + tabHeight))
            p.addLine(to: CGPoint(x: r.midX - tab / 2, y: r.minY + tabHeight))
            p.addLine(to: CGPoint(x: r.midX - tab / 2 + 4, y: r.minY))
            p.addLine(to: CGPoint(x: r.midX + tab / 2 - 4, y: r.minY))
            p.addLine(to: CGPoint(x: r.midX + tab / 2, y: r.minY + tabHeight))
            p.addLine(to: CGPoint(x: r.maxX - 4, y: r.minY + tabHeight))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + tabHeight + 4))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 4))
            p.addLine(to: CGPoint(x: r.maxX - 4, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + 4, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - 4))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + tabHeight + 4))
            p.closeSubpath()
            return p
        case .disc:
            return PixelRoundedRect(step: 2, steps: 1).path(in: r)
        default:
            return PixelRoundedRect(step: 4, steps: 2).path(in: r)
        }
    }

    func inset(by amount: CGFloat) -> FGCartridgeShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

/// The strip above the label: grip ridges, a tape window, a disc...
struct FGCartridgeHeader: View {
    var style: AppCartridgeStyle

    var body: some View {
        switch style {
        case .classic:
            ridges(count: 6, width: 4, height: 9)
                .padding(.top, 9)
                .padding(.bottom, 6)
        case .pocket:
            VStack(spacing: 3) {
                ForEach(0..<2, id: \.self) { _ in
                    Rectangle().fill(.black.opacity(0.2)).frame(height: 2)
                }
            }
            .padding(.horizontal, 14)
            .padding(.trailing, 14)
            .padding(.top, 10)
            .padding(.bottom, 8)
        case .super16:
            ridges(count: 11, width: 3, height: 11)
                .padding(.top, 8)
                .padding(.bottom, 6)
        case .console64:
            VStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    Rectangle().fill(.black.opacity(0.22)).frame(width: 46, height: 2)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 7)
        case .advance:
            ridges(count: 5, width: 3, height: 5)
                .padding(.top, 13)
                .padding(.bottom, 5)
        case .disc:
            // The disc peeking out of its case.
            ZStack {
                Circle()
                    .fill(AngularGradient(
                        colors: [Color(rgb: 0xDDE3EA), Color(rgb: 0xA9F0FF), Color(rgb: 0xF6C6FF),
                                 Color(rgb: 0xFFF2B0), Color(rgb: 0xDDE3EA)],
                        center: .center
                    ))
                    .overlay(Circle().fill(Color(rgb: 0x9AA3AE)).frame(width: 12, height: 12))
                    .overlay(Circle().strokeBorder(FG.ink, lineWidth: 2))
                    .frame(width: 44, height: 44)
                    .offset(y: 12)
            }
            .frame(height: 22)
            .clipped()
            .padding(.top, 6)
        case .cassette:
            HStack(spacing: 18) {
                reel
                reel
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background {
                PixelRoundedRect(step: 2, steps: 1)
                    .fill(.black.opacity(0.35))
                    .overlay(Rectangle().fill(Color(rgb: 0x5A3A22)).frame(height: 4))
                    .padding(.horizontal, 22)
            }
            .padding(.top, 8)
            .padding(.bottom, 6)
        default:
            ridges(count: 6, width: 4, height: 9)
                .padding(.top, 9)
                .padding(.bottom, 6)
        }
    }

    private func ridges(count: Int, width: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { _ in
                Rectangle().fill(.black.opacity(0.22)).frame(width: width, height: height)
            }
        }
    }

    private var reel: some View {
        ZStack {
            Circle().fill(.white.opacity(0.9))
            Circle().fill(FG.ink).frame(width: 6, height: 6)
            ForEach(0..<3, id: \.self) { index in
                Rectangle()
                    .fill(FG.ink)
                    .frame(width: 2, height: 12)
                    .rotationEffect(.degrees(Double(index) * 60))
            }
        }
        .frame(width: 16, height: 16)
        .overlay(Circle().strokeBorder(FG.ink, lineWidth: 1.5))
    }
}

extension Text {
    /// Text with a hard ink drop shadow, drawn as a second copy: `.shadow`
    /// costs an offscreen pass per view, which adds up in scrolling grids.
    func fgInkShadowed(_ color: Color = .white, offset: CGFloat = 1.5) -> some View {
        foregroundStyle(color)
            .background {
                foregroundStyle(FG.ink)
                    .offset(x: offset, y: offset)
                    .accessibilityHidden(true)
            }
    }
}

// MARK: - Dialog box

/// The handheld RPG text box: a paper window and a bouncing ▼.
struct FGDialogBox<Content: View>: View {
    var showsContinueArrow = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .foregroundStyle(FG.ink)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FGWindowFrame())
            .overlay(alignment: .bottomTrailing) {
                if showsContinueArrow { FGContinueArrow().padding(16) }
            }
    }
}

/// The ▼ of a text box that has more to say.
struct FGContinueArrow: View {
    @State private var isDown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(verbatim: "▼")
            .fgText(.body)
            .foregroundStyle(FG.coral)
            .offset(y: isDown ? 2 : -2)
            .accessibilityHidden(true)
            // Two positions, like the arrow of a cartridge game: easing between
            // them would redraw the whole window on every frame.
            .task(id: reduceMotion) {
                while !reduceMotion, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    guard !Task.isCancelled else { return }
                    isDown.toggle()
                }
            }
    }
}

// MARK: - Menu rows

/// A row of a handheld-style menu: a ▶ cursor marks the focused entry.
struct FGMenuRow: View {
    let title: String
    var systemImage: String?
    var tone: PixelText.Tone = .ink
    var isFocused = false
    @Environment(\.fgPalette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: "▶")
                .fgText(.body, bold: true)
                .foregroundStyle(FG.coral)
                .opacity(isFocused ? 1 : 0)
                .accessibilityHidden(true)
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(tone == .berry ? FG.berry : FG.ink)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            PixelText(title, size: .headline, tone: tone, outlined: tone != .ink)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}
