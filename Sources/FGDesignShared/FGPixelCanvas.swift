import CoreGraphics
import CoreText
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// Whole-pixel drawing. Windows, buttons and landscapes are painted here at
// one image pixel per drawing pixel and shown enlarged without smoothing, so
// every line of the app sits on the same grid.

/// Points per drawing pixel everywhere in the app.
let fgPixel: CGFloat = 2

/// A small bitmap painted with rectangles and drawings; (0, 0) is the top left.
final class FGPixelCanvas {
    let width: Int
    let height: Int
    private let context: CGContext?

    init(width: Int, height: Int) {
        self.width = max(1, width)
        self.height = max(1, height)
        context = CGContext(
            data: nil, width: self.width, height: self.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.interpolationQuality = .none
        context?.setShouldAntialias(false)
    }

    func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: UInt32, alpha: CGFloat = 1) {
        guard w > 0, h > 0 else { return }
        context?.setFillColor(CGColor(
            srgbRed: CGFloat((color >> 16) & 0xFF) / 255, green: CGFloat((color >> 8) & 0xFF) / 255,
            blue: CGFloat(color & 0xFF) / 255, alpha: alpha
        ))
        context?.fill(CGRect(x: x, y: height - y - h, width: w, height: h))
    }

    func pixel(_ x: Int, _ y: Int, _ color: UInt32) { rect(x, y, 1, 1, color) }

    func draw(_ image: CGImage?, x: Int, y: Int) {
        guard let image else { return }
        context?.draw(image, in: CGRect(x: x, y: height - y - image.height, width: image.width, height: image.height))
    }

    func draw(_ sprite: FGSprite, x: Int, y: Int) { draw(sprite.image, x: x, y: y) }

    /// Repeats a drawing over an area, starting at its top-left corner.
    func tile(_ sprite: FGSprite, x: Int = 0, y: Int, width: Int? = nil, height tileHeight: Int? = nil) {
        guard let image = sprite.image else { return }
        let right = x + (width ?? self.width - x), bottom = y + (tileHeight ?? height - y)
        context?.saveGState()
        context?.clip(to: CGRect(x: x, y: height - bottom, width: right - x, height: bottom - y))
        for top in stride(from: y, to: bottom, by: image.height) {
            for left in stride(from: x, to: right, by: image.width) { draw(image, x: left, y: top) }
        }
        context?.restoreGState()
    }

    /// A soft light in five dithered steps, like the lamps of old games.
    func glow(x: Int, y: Int, radius: Int, color: UInt32, strength: CGFloat) {
        let bayer: [[CGFloat]] = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
        // A lamp outside the drawing still lights the part that shows.
        for row in (y - radius..<y + radius).clamped(to: 0..<height) {
            for column in (x - radius..<x + radius).clamped(to: 0..<width) {
                let dx = CGFloat(column - x), dy = CGFloat(row - y) * 1.1
                let level = 1 - (dx * dx + dy * dy).squareRoot() / CGFloat(radius)
                guard level > 0 else { continue }
                let step = (level * 5 + bayer[row & 3][column & 3] / 16 * 0.9).rounded(.down) / 5 * strength
                if step > 0 { rect(column, row, 1, 1, color, alpha: step) }
            }
        }
    }

    var image: CGImage? { context?.makeImage() }
}

/// Painted pieces, kept while memory allows and shared by every screen.
enum FGPixelCache {
    private final class Box { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.totalCostLimit = 24 << 20
        return cache
    }()

    /// Where the drawings are: the app, or the tests when there is no app around.
    nonisolated(unsafe) static var bundle = Bundle.main

    static func image(_ key: String, _ paint: () -> CGImage?) -> CGImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit.image }
        guard let image = paint() else { return nil }
        cache.setObject(Box(image), forKey: key as NSString, cost: image.width * image.height * 4)
        return image
    }

    /// The pieces in sight are painted again when they are needed.
    static func removeAll() { cache.removeAllObjects() }

    static func painted(_ key: String, width: Int, height: Int, _ paint: (FGPixelCanvas) -> Void) -> CGImage? {
        image(key) {
            let canvas = FGPixelCanvas(width: width, height: height)
            paint(canvas)
            return canvas.image
        }
    }
}

extension FGSprite {
    /// The drawing at one image pixel per drawing pixel.
    var image: CGImage? {
        FGPixelCache.image(rawValue) { load() }
    }

    /// The same, straight from the app and without keeping it.
    func load() -> CGImage? {
        #if canImport(UIKit)
        UIImage(named: rawValue, in: FGPixelCache.bundle, with: nil)?.cgImage
        #else
        NSImage(named: rawValue)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }
}

// MARK: - Colours

extension UInt32 {
    /// This colour with a part of another one, channel by channel.
    /// How light a colour looks, from 0 to 1.
    var fgLuminance: Double {
        (0.299 * Double(self >> 16 & 0xFF) + 0.587 * Double(self >> 8 & 0xFF) + 0.114 * Double(self & 0xFF)) / 255
    }

    func fgMixed(with other: UInt32, _ amount: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let a = Double((self >> shift) & 0xFF), b = Double((other >> shift) & 0xFF)
            return UInt32((a + (b - a) * amount).rounded()) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }
}

extension Color {
    /// The colour as 0xRRGGBB, for painted pieces.
    var fgRGB: UInt32 {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        #if canImport(UIKit)
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #else
        NSColor(self).usingColorSpace(.sRGB)?.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #endif
        func byte(_ value: CGFloat) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return byte(red) << 16 | byte(green) << 8 | byte(blue)
    }
}

// MARK: - Showing drawings

/// One drawing of the valley, enlarged on the pixel grid. Decorative.
struct FGSpriteView: View {
    let sprite: FGSprite
    var scale: CGFloat = fgPixel

    init(_ sprite: FGSprite, scale: CGFloat = fgPixel) {
        self.sprite = sprite
        self.scale = scale
    }

    var body: some View {
        Image(sprite.rawValue)
            .resizable()
            .interpolation(.none)
            .frame(width: sprite.size.width * scale, height: sprite.size.height * scale)
            .accessibilityHidden(true)
    }
}

/// A pixel icon in the colour of the text around it.
struct FGPixelIcon: View {
    let icon: FGSprite
    var scale: CGFloat = fgPixel
    @ScaledMetric(relativeTo: .body) private var dynamicScale: CGFloat = 1

    init(_ icon: FGSprite, scale: CGFloat = fgPixel) {
        self.icon = icon
        self.scale = scale
    }

    var body: some View {
        // Whole steps only, or the icon loses its grid. Twice its size reads
        // well beside the largest letters; more leaves no room for them.
        let scale = self.scale * min(2, max(1, dynamicScale.rounded()))
        Image(icon.rawValue)
            .renderingMode(.template)
            .resizable()
            .interpolation(.none)
            .frame(width: icon.size.width * scale, height: icon.size.height * scale)
            .accessibilityHidden(true)
    }
}

/// Any system symbol on the app's grid: FGplay's own drawing when there is
/// one, otherwise the symbol cut into whole pixels.
struct FGPixelSymbol: View {
    let systemName: String

    var body: some View {
        if let icon = Self.own[systemName] {
            FGPixelIcon(icon)
        } else if let image = Self.pixelated(systemName) {
            Image(decorative: image, scale: 1 / fgPixel)
                .renderingMode(.template)
                .interpolation(.none)
        } else {
            Image(systemName: systemName).font(.system(size: 18, weight: .bold)).accessibilityHidden(true)
        }
    }

    private static let own: [String: FGSprite] = [
        "gamecontroller": .iconPad, "gamecontroller.fill": .iconPad, "forward.fill": .iconFast, "paintbrush.fill": .iconBrush,
        "paintpalette.fill": .iconBrush, "network": .iconGlobe, "globe": .iconGlobe, "icloud.fill": .iconCloud, "icloud": .iconCloud,
        "archivebox.fill": .iconSave, "archivebox": .iconSave, "shippingbox.fill": .iconBox, "info.circle.fill": .iconInfo, "info.circle": .iconInfo,
        "camera.fill": .iconCamera, "magnifyingglass": .iconSearch, "plus.magnifyingglass": .iconMagnifier, "door.left.hand.open": .iconExit,
        "star.fill": .iconStar, "star": .iconStar, "heart.fill": .iconHeart, "trophy.fill": .iconTrophy, "clock": .iconClock, "hourglass": .iconClock,
        "gearshape.fill": .iconGear, "gear": .iconGear, "gearshape": .iconGear, "gearshape.2.fill": .iconGear, "plus": .iconPlus, "ellipsis": .iconMore,
        "display": .iconScreen, "tv.fill": .iconScreen, "square.grid.2x2": .iconGrid, "square.grid.2x2.fill": .iconGrid, "flag.fill": .iconFlag,
    ]

    private static func pixelated(_ name: String) -> CGImage? {
        FGPixelCache.image("symbol/\(name)") {
            // Fifteen pixels across, each the average of eight by eight.
            let side = 15, sample = 8
            #if canImport(UIKit)
            let configuration = UIImage.SymbolConfiguration(pointSize: 96, weight: .heavy)
            guard let symbol = UIImage(systemName: name, withConfiguration: configuration)?.withTintColor(.black, renderingMode: .alwaysOriginal) else { return nil }
            #else
            let configuration = NSImage.SymbolConfiguration(pointSize: 96, weight: .heavy)
            guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return nil }
            #endif
            let fit = CGFloat(side) / max(symbol.size.width, symbol.size.height)
            let width = max(1, Int((symbol.size.width * fit).rounded())), height = max(1, Int((symbol.size.height * fit).rounded()))
            let columns = width * sample, rows = height * sample
            var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
            pixels.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return }
                let frame = CGRect(x: 0, y: 0, width: columns, height: rows)
                #if canImport(UIKit)
                context.translateBy(x: 0, y: CGFloat(rows))
                context.scaleBy(x: 1, y: -1)
                UIGraphicsPushContext(context)
                symbol.draw(in: frame)
                UIGraphicsPopContext()
                #else
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                symbol.draw(in: frame)
                NSGraphicsContext.restoreGraphicsState()
                #endif
            }
            let canvas = FGPixelCanvas(width: width, height: height)
            for y in 0..<height {
                for x in 0..<width {
                    var sum = 0
                    for row in 0..<sample {
                        for column in 0..<sample { sum += Int(pixels[((y * sample + row) * columns + x * sample + column) * 4 + 3]) }
                    }
                    if sum > 112 * sample * sample { canvas.pixel(x, y, 0x000000) }
                }
            }
            return canvas.image
        }
    }
}

/// A drawing repeated in both directions from the top left.
struct FGTiledSprite: View {
    let sprite: FGSprite

    init(_ sprite: FGSprite) { self.sprite = sprite }

    var body: some View {
        if let image = sprite.image {
            Image(decorative: image, scale: 1 / fgPixel)
                .resizable(resizingMode: .tile)
                .interpolation(.none)
        }
    }
}

/// A painted piece whose corners keep their size while the middle stretches.
struct FGStretchedImage: View {
    let image: CGImage?
    /// Drawing pixels kept on each side.
    let edge: CGFloat

    var body: some View {
        if let image {
            let inset = edge * fgPixel
            Image(decorative: image, scale: 1 / fgPixel)
                .resizable(
                    capInsets: EdgeInsets(top: inset, leading: inset, bottom: inset, trailing: inset),
                    resizingMode: .stretch
                )
                .interpolation(.none)
        }
    }
}
