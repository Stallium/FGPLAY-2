import CoreGraphics
import CoreText
import Foundation

/// Draws short labels as genuine pixel art, the way the FGplay icon spells
/// "FG": glyphs rendered without antialiasing at a tiny size, a one-pixel
/// dark outline and a lighter top half. The result has one image pixel per
/// text pixel; views scale it up with nearest-neighbour sampling. Only
/// system fonts are used, so nothing has to be licensed or bundled.
public enum PixelTextRenderer {
    public struct RGBA: Hashable, Sendable {
        public var red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8

        public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8 = 255) {
            self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
        }

        public static let white = RGBA(255, 255, 255)
        public static let ink = RGBA(27, 31, 42)
    }

    public struct Style: Hashable, Sendable {
        /// Font size in text pixels; 13 suits titles, 11 labels, 9 captions.
        public var size: CGFloat
        public var fontName: String
        public var fill: RGBA
        /// Upper half of each glyph (the icon's lighter letter tops).
        public var highlight: RGBA?
        public var outline: RGBA?
        /// Extra dark pixel row under the outline, like a cast shadow.
        public var dropShadow: Bool

        public init(size: CGFloat = 13, fontName: String = "Futura-Bold", fill: RGBA = .white,
                    highlight: RGBA? = nil, outline: RGBA? = .ink, dropShadow: Bool = false) {
            self.size = size; self.fontName = fontName; self.fill = fill
            self.highlight = highlight; self.outline = outline; self.dropShadow = dropShadow
        }
    }

    private final class Box { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 400
        return cache
    }()
    private static let lock = NSLock()

    /// The rendered label, cached by text and style.
    public static func image(_ text: String, style: Style) -> CGImage? {
        let key = "\(text)\u{1}\(style.hashValue)" as NSString
        lock.lock(); defer { lock.unlock() }
        if let hit = cache.object(forKey: key) { return hit.image }
        guard let image = render(text, style: style) else { return nil }
        cache.setObject(Box(image), forKey: key)
        return image
    }

    static func render(_ text: String, style: Style) -> CGImage? {
        guard !text.isEmpty else { return nil }
        let font = CTFontCreateWithName(style.fontName as CFString, style.size, nil)
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ])
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let lineWidth = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        let pad = 2
        let width = Int(ceil(lineWidth)) + pad * 2
        let height = Int(ceil(ascent + descent)) + pad * 2 + (style.dropShadow ? 1 : 0)
        guard width > pad * 2, height > pad * 2 else { return nil }

        // 1-bit glyph mask, rendered with every form of smoothing disabled.
        var glyphs = [UInt8](repeating: 0, count: width * height)
        let drawn = glyphs.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.setShouldAntialias(false)
            context.setAllowsAntialiasing(false)
            context.setShouldSmoothFonts(false)
            context.setAllowsFontSmoothing(false)
            context.setShouldSubpixelPositionFonts(false)
            context.setShouldSubpixelQuantizeFonts(false)
            context.setFillColor(gray: 1, alpha: 1)
            context.textPosition = CGPoint(x: CGFloat(pad), y: CGFloat(pad + (style.dropShadow ? 1 : 0)) + descent)
            CTLineDraw(line, context)
            return true
        }
        guard drawn else { return nil }

        func isGlyph(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && y >= 0 && x < width && y < height && glyphs[y * width + x] > 127
        }
        var top = height, bottom = 0
        for y in 0..<height { for x in 0..<width where isGlyph(x, y) { top = min(top, y); bottom = max(bottom, y) } }
        let split = top + (bottom - top) * 45 / 100

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        func put(_ x: Int, _ y: Int, _ color: RGBA) {
            let i = (y * width + x) * 4
            let a = UInt16(color.alpha)
            pixels[i] = UInt8(UInt16(color.red) * a / 255)
            pixels[i + 1] = UInt8(UInt16(color.green) * a / 255)
            pixels[i + 2] = UInt8(UInt16(color.blue) * a / 255)
            pixels[i + 3] = color.alpha
        }
        for y in 0..<height {
            for x in 0..<width {
                if isGlyph(x, y) {
                    put(x, y, y <= split ? (style.highlight ?? style.fill) : style.fill)
                } else if let outline = style.outline {
                    var touches = false
                    for dy in -1...1 { for dx in -1...1 where isGlyph(x + dx, y + dy) { touches = true } }
                    if style.dropShadow, !touches, isGlyph(x, y - 2) || isGlyph(x - 1, y - 2) { touches = true }
                    if touches { put(x, y, outline) }
                }
            }
        }
        return pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.makeImage()
        }
    }
}
