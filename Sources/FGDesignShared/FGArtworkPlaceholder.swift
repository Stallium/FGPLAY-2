import SwiftUI

/// The label of a game without artwork: its name in pixel letters over rays
/// in a colour of its own. Without a name, only the rays.
struct FGArtworkPlaceholder: View {
    var title = ""

    var body: some View {
        // Takes the proposed size, whatever the drawing measures.
        GeometryReader { proxy in
            let width = Int((proxy.size.width / fgPixel).rounded(.up)), height = Int((proxy.size.height / fgPixel).rounded(.up))
            if let image = Self.label(title, width: width, height: height) {
                Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    static func label(_ title: String, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, width <= 1_200, height <= 1_200 else { return nil }
        let name = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return FGPixelCache.painted("label/\(width)x\(height)/\(name)", width: width, height: height) { canvas in
            // The same game has the same colour everywhere, always.
            let seed = name.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31 &+ $1.value) & 0xFFFFFF }
            let hue = Double(seed % 12) * 30 + 15
            let dark = FGPlastic.rgb(lightness: 0.42, chroma: 0.10, hue: hue), light = FGPlastic.rgb(lightness: 0.52, chroma: 0.12, hue: hue)
            canvas.rect(0, 0, width, height, dark)
            let centerX = Double(width) / 2, centerY = Double(height) * 1.05
            for y in 0..<height {
                var start = 0, wasLight = false
                for x in 0...width {
                    let angle = atan2(centerY - Double(y), Double(x) + 0.5 - centerX) / .pi * 14
                    let isLight = x < width && Int(angle.rounded(.down)) % 2 == 0
                    if isLight == wasLight { continue }
                    if wasLight { canvas.rect(start, y, x - start, 1, light) }
                    start = x
                    wasLight = isLight
                }
            }
            write(name, on: canvas)
        }
    }

    /// The whole name as large as it fits; on a small label, its initials.
    private static func write(_ name: String, on canvas: FGPixelCanvas) {
        let words = name.uppercased().split(separator: " ").map(String.init), row = 12
        guard !words.isEmpty else { return }
        let width = canvas.width - 6, height = canvas.height - 6
        for scale in [4, 3, 2, 1] {
            guard let lines = lines(words, width: width / scale), lines.count * row * scale <= height + 2 * scale else { continue }
            let top = (canvas.height - (lines.count * row - 2) * scale) / 2
            for (index, line) in lines.enumerated() { draw(line, scale: scale, bottom: top + (index * row + 10) * scale, on: canvas) }
            return
        }
        let initials = FGLetterMask(words.filter { $0.first?.isLetter == true || $0.first?.isNumber == true }.prefix(3).map { String($0.prefix(1)) }.joined())
        for scale in [4, 3, 2, 1] where initials.width * scale <= width && initials.height * scale <= height {
            return draw(initials, scale: scale, bottom: (canvas.height + initials.height * scale) / 2, on: canvas)
        }
    }

    private static func lines(_ words: [String], width: Int) -> [FGLetterMask]? {
        var lines: [FGLetterMask] = [], current = ""
        for word in words {
            let longer = current.isEmpty ? word : "\(current) \(word)"
            if FGLetterMask(longer).width <= width {
                current = longer
            } else {
                guard !current.isEmpty, FGLetterMask(word).width <= width else { return nil }
                lines.append(FGLetterMask(current))
                current = word
            }
        }
        return lines + [FGLetterMask(current)]
    }

    private static func draw(_ mask: FGLetterMask, scale: Int, bottom: Int, on canvas: FGPixelCanvas) {
        let left = (canvas.width - mask.width * scale) / 2, top = bottom - mask.height * scale
        for (x, y) in mask.cells {
            canvas.rect(left + x * scale - 1, top + y * scale - 1, scale + 2, scale + 3, 0x1D1230)
        }
        for (x, y) in mask.cells { canvas.rect(left + x * scale, top + y * scale, scale, scale, 0xFFF6DF) }
    }
}
