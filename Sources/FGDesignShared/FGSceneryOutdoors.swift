import PlayerCore
import SwiftUI

// What the open-air places share: the sky with its sun, clouds and stars, and
// the way things stand beside the television.

extension FGPixelCanvas {
    /// Flat bands with a woven edge, stretched from the top to `height`; the
    /// last one goes on below.
    func sky(_ bands: [UInt32], to height: Int) {
        let height = max(1, height)
        let weave: [[Double]] = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
        // The weave repeats every four pixels, and so does the sky.
        let strip = FGPixelCanvas(width: 4, height: height)
        for y in 0..<height {
            let position = Double(y) / Double(height) * Double(bands.count), band = Int(position)
            let edge = (position - Double(band) - 0.62) / 0.38
            for x in 0..<4 {
                let next = edge > weave[y & 3][x] / 16 + 1.0 / 32 ? 1 : 0
                strip.pixel(x, y, bands[min(band + next, bands.count - 1)])
            }
        }
        rect(0, 0, width, self.height, bands[bands.count - 1])
        for x in stride(from: 0, to: width, by: 4) { draw(strip.image, x: x, y: 0) }
    }

    /// Loose stars down to `height`; one in ten twinkles.
    func stars(to height: Int, seed: Int, tones: [UInt32] = [0xFFF6DF, 0xB9BEE6, 0x8A90CC], apart: Int = 190) {
        guard height > 4 else { return }
        var dice = FGDice(seed)
        for index in 0..<(width * height / apart) {
            let x = dice.roll(width), y = dice.roll(height), tone = tones[dice.roll(tones.count)]
            if index % 10 == 0 {
                rect(x - 1, y, 3, 1, 0x8A90CC); rect(x, y - 1, 1, 3, 0x8A90CC); pixel(x, y, 0xFFFFFF)
            } else {
                pixel(x, y, tone)
            }
        }
    }

    /// Clouds at their own height, never the same distance apart, clear of
    /// the sun and of `taken`.
    func clouds(_ hour: AppLandscape, from top: Int, to bottom: Int, seed: Int, taken: [Range<Int>] = []) {
        let kinds: [FGSprite] = [
            hour.pick(.skyCloudMediumDay, .skyCloudMediumDusk, .skyCloudMediumNight), hour.pick(.skyCloudSmallDay, .skyCloudSmallDusk, .skyCloudSmallNight),
            hour.pick(.skyCloudLargeDay, .skyCloudLargeDusk, .skyCloudLargeNight),
        ]
        guard bottom - top >= 12 else { return }
        var dice = FGDice(seed), x = dice.roll(24) - 12, index = dice.roll(3)
        while x < width {
            let cloud = kinds[index % 3], size = cloud.size, end = x + Int(size.width)
            let room = bottom - top - Int(size.height)
            if room >= 0, !taken.contains(where: { $0.overlaps(x..<end) }) { draw(cloud, x: x, y: top + dice.roll(room + 1)) }
            x = end + 14 + dice.roll(46)
            index += 1 + dice.roll(2)
        }
    }

    /// The path of light of the sun, or the moon, over the water.
    func glitter(x middle: Int, from horizon: Int, to bottom: Int, color: UInt32, seed: Int) {
        guard bottom > horizon + 3 else { return }
        var dice = FGDice(seed)
        for y in stride(from: horizon + 1, to: bottom, by: 2) {
            let spread = 5 + (y - horizon) / 5
            for _ in 0..<2 {
                let length = 2 + dice.roll(5 + (y - horizon) / 14)
                rect(middle - spread + dice.roll(max(1, spread * 2 - length)), y, length, 1, color, alpha: 0.85)
            }
        }
    }
}

extension FGSprite {
    /// The sun by day, the moon at night.
    static func orb(_ hour: AppLandscape) -> FGSprite { hour.pick(.skyOrbDay, .skyOrbDusk, .skyOrbNight) }
}

/// Something on the ground: `depth` rows in front of `FGSceneFrame.floor`.
struct FGStanding {
    var sprite: FGSprite
    var x: Int
    var depth: Int
    var maxX: Int { x + Int(sprite.size.width) }
}

extension FGPixelCanvas {
    /// From the farthest to the nearest, each one with the shade of its foot:
    /// a palm tree only touches the ground with its trunk.
    func stand(_ things: [FGStanding], floor: Int) {
        for thing in things.sorted(by: { $0.depth < $1.depth }) {
            let bottom = floor + thing.depth, foot = thing.sprite.foot
            shade(x: thing.x + foot.lowerBound, y: bottom - 3, width: foot.count + 5)
            draw(thing.sprite, x: thing.x, y: bottom - Int(thing.sprite.size.height))
        }
    }
}

extension FGSprite {
    /// The columns where the drawing touches the ground.
    var foot: Range<Int> {
        let width = Int(size.width), height = Int(size.height), rows = min(3, height)
        var alpha = [UInt8](repeating: 0, count: width * rows)
        alpha.withUnsafeMutableBytes { bytes in
            guard let image, let context = CGContext(
                data: bytes.baseAddress, width: width, height: rows, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            ) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let columns = alpha.indices.filter { alpha[$0] > 0 }.map { $0 % width }
        guard let first = columns.min(), let last = columns.max() else { return 0..<width }
        return first..<last + 1
    }
}

extension FGSceneFrame {
    /// Columns free on each side of the television and of the text box.
    var sides: (left: Range<Int>, right: Range<Int>) {
        guard let television else { return (0..<0, width..<width) }
        let end = isWide ? (column?.maxX ?? television.maxX) : television.maxX
        return (0..<max(0, television.x), min(width, end)..<width)
    }

    /// Fills a side from the television outwards with as many things as fit
    /// whole; `depths` go round.
    func row(_ sprites: [FGSprite], in side: Range<Int>, fromRight: Bool, air: Int = 8, depths: [Int] = [4, 9, 6]) -> [FGStanding] {
        var things: [FGStanding] = [], x = fromRight ? side.upperBound - air : side.lowerBound + air
        for (index, sprite) in sprites.enumerated() {
            let width = Int(sprite.size.width)
            guard fromRight ? x - width >= side.lowerBound : x + width <= side.upperBound else { continue }
            things.append(FGStanding(sprite: sprite, x: fromRight ? x - width : x, depth: depths[index % depths.count]))
            x += (width + air) * (fromRight ? -1 : 1)
        }
        return things
    }

    /// Rows of floor between the buttons of a phone and the edge.
    var roomUnderButtons: Int {
        guard kind == .library, !isWide, let column else { return 0 }
        return front - 3 - column.maxY - 2
    }

    /// One thing at each side under the buttons of a phone: the first two that
    /// are seen whole there, or none.
    func underButtons(_ sprites: [FGSprite]) -> [FGStanding] {
        let fitting = sprites.filter { Int($0.size.height) <= roomUnderButtons }, depth = front - floor - 3
        guard let column, let first = fitting.first else { return [] }
        var things = [FGStanding(sprite: first, x: max(6, column.x + 10), depth: depth)]
        if fitting.count > 1 {
            things.append(FGStanding(sprite: fitting[1], x: min(width - Int(fitting[1].size.width) - 12, column.maxX - 44), depth: depth))
        }
        return things
    }

    /// Small things on the floor in front of the television, where neither
    /// the words nor the buttons cover them.
    func clutter(_ sprites: [FGSprite]) -> [FGStanding] {
        guard let television, !isShort, !sprites.isEmpty else { return [] }
        let front = self.front - floor - 3
        func thing(_ index: Int, _ x: Int, _ depth: Int) -> FGStanding? {
            index < sprites.count ? FGStanding(sprite: sprites[index], x: x, depth: depth) : nil
        }
        if kind == .launch {
            guard front >= 150 else { return [] }
            return [thing(0, television.x + 8, 116), thing(1, television.maxX - 44, 126)].compactMap { $0 }
        }
        if isWide {
            guard let column, front >= 26 else { return [] }
            let middle = sprites.count > 1 ? television.midX + min(6, 44 - Int(sprites[1].size.width)) : 0
            // The last one, short of the stall: with no room beside the
            // critter, at its feet.
            let last = sprites.count > 2 ? min(television.maxX - 6, column.x - Int(sprites[2].size.width) - 3) : 0
            let depth = sprites.count > 2 && last < television.maxX - 10 ? 24 + Int(sprites[2].size.height) : 32
            return [thing(0, television.x + 4, min(front, 38)), thing(1, middle, min(front, 34)), thing(2, last, min(front, depth))].compactMap { $0 }
        }
        return underButtons(sprites)
    }

    /// The television hides the horizon: what is far away goes to its right,
    /// when it leaves room there.
    var hidesHorizon: Bool {
        guard isLivingRoom, let television else { return false }
        return horizon > television.y + 17
    }

    /// The line where the land, or the sea, meets the sky.
    var horizon: Int {
        switch kind {
        case .library, .launch:
            guard let television else { return floor - 60 }
            return min(floor - 40, isWide || television.y < 40 ? max(sky + header + 26, television.y + 46) : television.y + 3)
        case .page: return min(floor - 40, (stage?.y ?? floor - 90) + 26)
        case .search: return floor - 26
        case .backdrop: return isLow ? floor - max(10, floor / 3) : floor - 74
        }
    }

    /// A clear place for the sun, or the moon, over the horizon.
    var sun: (x: Int, y: Int) {
        let size = 31
        switch kind {
        case .library, .launch:
            let top = sky + header
            if !isWide, hidesHorizon {
                let side = sides.right
                return (side.lowerBound + max(0, side.count * 3 / 4 - size / 2), max(6, horizon - 46))
            }
            if isWide {
                let x = gap.map { ($0.lowerBound + $0.upperBound - size) / 2 + 18 } ?? (self.width - 84)
                return (min(x, width - 40), min(top + 2, horizon - 26))
            }
            // Between the header and the horizon, always whole.
            return (television.map { $0.midX + $0.width / 5 - size / 2 } ?? 100, max(top - 1, horizon - size - 6))
        case .page: return ((stage?.maxX ?? width) - 80, max(sky + 32, horizon - 50))
        case .search: return (width - 60, horizon - 22)
        case .backdrop: return (width * 3 / 5, isLow ? horizon - 18 : horizon - 58)
        }
    }
}
