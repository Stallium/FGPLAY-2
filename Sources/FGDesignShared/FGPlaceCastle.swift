import PlayerCore
import SwiftUI

/// The dungeon of the castle on its day off: torches, tapestries, a suit of
/// armour that blinks when nobody looks and, below, the last boss knitting.
struct FGCastle: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: hour.pick(0x8D87A3, 0x93708F, 0x5B5794), bottom: hour.pick(0x423D58, 0x42314B, 0x272442), buttonFace: hour.buttonFace,
            ground: hour.pick(.keepUnderDay, .keepUnderDusk, .keepUnderNight), edge: hour.pick(.keepEdgeDay, .keepEdgeDusk, .keepEdgeNight),
            shelf: hour == .night ? .keepShelfNight : .keepShelf, light: .keepShade,
            name: 0xFFFFFF, time: 0xFFD98A,
            sign: .init(board: .keepBoard, text: 0xFFF6DF, count: 0xFFE08A, shadow: 0x3A231B, chain: 0x949DB4),
            besideSign: [.keepShield, .keepSwords], lamp: .keepLamp, atEnd: [.keepKeys, .keepShield],
            trinkets: loot, finale: 2 * 62 * fgPixel,
            stall: .init(
                awning: .keepAwning, inside: hour.pick(0x3A3350, 0x3A2A44, 0x1F1C3A), stripe: hour.pick(0x443C5C, 0x44324F, 0x272346),
                board: .keepBoard, counter: .keepCounter, name: 0xFFFFFF, time: 0xFFE08A, shadow: 0x3A231B
            ),
            pedestal: .keepAltar, boards: .keepSide, outfit: .outfitCastle
        )
    }

    private static let loot: [FGSprite] = [
        .keepPotionRed, .keepTome, .keepCrown, .keepPotionBlue, .keepSkull, .keepSword, .keepDie, .keepOrb, .keepHam, .keepScroll, .keepEgg, .keepPotionGreen,
    ]

    static let hasDepths = true

    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let boss = FGSprite.keepBoss.size, x = (canvas.width - Int(boss.width)) / 2, bottom = min(canvas.height - 6, 116)
        let coffer: FGSprite = hour == .night ? .keepCofferOpenNight : .keepCofferOpen, candles: FGSprite = hour == .night ? .keepCandlesNight : .keepCandles
        canvas.glow(x: canvas.width / 2, y: bottom - 48, radius: 96, color: 0xFFA84A, strength: hour.pick(0.24, 0.26, 0.32))
        for (sprite, left) in [(candles, x - 34), (candles, x + 164), (coffer, x + 200), (coffer, x - 94)] where left > -14 && left < canvas.width - 14 {
            let size = sprite.size
            if sprite == candles { canvas.glow(x: left + 14, y: bottom - 52, radius: 30, color: 0xFFD98A, strength: 0.32) }
            canvas.draw(sprite, x: left, y: bottom - Int(size.height))
        }
        canvas.draw(.keepBoss, x: x, y: bottom - Int(boss.height))
    }

    private var floor: Int { frame.floor }
    private var isNight: Bool { hour == .night }

    // MARK: Where things go

    private var windowSprite: FGSprite { hour.pick(.keepWindowDay, .keepWindowDusk, .keepWindowNight) }
    private var red: FGSprite { hour.pick(.keepBannerRedDay, .keepBannerRedDusk, .keepBannerRedNight) }
    private var blue: FGSprite { hour.pick(.keepBannerBlueDay, .keepBannerBlueDusk, .keepBannerBlueNight) }
    private var armour: FGSprite { isNight ? .keepArmourNight : .keepArmour }
    private var cell: FGSprite { isNight ? .keepCellNight : .keepCell }
    private var coffer: FGSprite { isNight ? .keepCofferNight : .keepCoffer }
    private var barrels: FGSprite { isNight ? .keepBarrelsNight : .keepBarrels }
    private var candles: FGSprite { isNight ? .keepCandlesNight : .keepCandles }

    /// Everything that hangs is arranged around this column.
    private var middle: Int? {
        switch frame.kind {
        case .search: return nil
        case .backdrop: return frame.isLow ? nil : frame.width / 2
        case .page: return frame.width >= 300 ? nil : frame.width - 58
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return nil }
            return television.midX
        }
    }

    /// Where the hangings begin.
    private var top: Int {
        switch frame.kind {
        case .backdrop: max(6, floor - 132)
        case .page: max(frame.sky + 34, floor - 138)
        case .search: 0
        case .library, .launch: frame.sky + (frame.isWide ? 5 : frame.header + 5)
        }
    }

    /// Whether the wall above the set is tall enough for the window.
    private var isTall: Bool {
        guard let television = frame.television else { return true }
        return television.y + 17 - top >= 46
    }

    private var window: (x: Int, y: Int)? {
        guard let middle, isTall else { return nil }
        guard frame.isWide, let title = frame.title, let column = frame.column, title.maxX > middle - 30, title.maxY > top else { return (middle - 29, top) }
        // Beside the name, if there is wall between it and the words.
        return column.x - title.maxX >= 74 ? ((title.maxX + column.x) / 2 - 29, top) : nil
    }

    private var hangings: [(sprite: FGSprite, x: Int, y: Int)] {
        if frame.kind == .page {
            guard let stage = frame.stage else { return [] }
            if frame.width >= 300 { return [(red, stage.x + 6, max(frame.sky + 6, stage.y - 54)), (blue, stage.maxX - 58, max(frame.sky + 6, stage.y - 54))] }
            return [(red, stage.x + 14, max(frame.sky + 30, stage.y - 36))]
        }
        guard let middle else { return [] }
        if frame.isWide {
            var all: [(FGSprite, Int, Int)] = []
            let y = max(top, (frame.title?.maxY ?? 0) + 4)
            if window?.x == middle - 29 { all = [(red, middle - 98, top), (blue, middle + 52, top)] }
            let right = frame.sides.right
            if right.count >= 64 { all.append((red, right.lowerBound + right.count / 2 - 23, max(y, floor - 170))) }
            return all
        }
        return [(red, middle - 98, top), (blue, middle + 52, top)]
    }

    /// The torches; the fire burns seven columns to the right of each.
    private var torches: [(x: Int, y: Int)] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            return frame.width >= 300 ? [(stage.midX - 12, max(frame.sky + 24, stage.y - 40))] : [(stage.x + 72, stage.y - 27)]
        case .backdrop:
            guard let middle else { return [] }
            return [(middle - 50, top + 36), (middle + 34, top + 36)]
        case .library, .launch:
            guard let television = frame.television else { return [] }
            if let gap = frame.gap { return [((gap.lowerBound + gap.upperBound) / 2 - 8, max((frame.title?.maxY ?? 0) + 26, floor - 142))] }
            if frame.isWide {
                if frame.isShort {
                    let sides = [frame.sides.left, frame.sides.right].filter { $0.count >= 24 }
                    return sides.map { (($0.lowerBound + $0.upperBound) / 2 - 8, television.y + 34) }
                }
                return window.map { [($0.x + 64, top + 30)] } ?? []
            }
            guard let middle else { return [] }
            guard isTall else {
                // Farther out than the tapestries.
                return [(middle - 124, television.y + 24), (middle + 108, television.y + 24)].filter { $0.0 >= 4 && $0.0 + 20 <= frame.width }
            }
            return [(middle - 50, min(top + 30, television.y - 24)), (middle + 34, min(top + 30, television.y - 24))]
        }
    }

    /// The left of the armour, which stands guard where it is seen whole.
    private var guardian: Int? {
        switch frame.kind {
        case .search: return nil
        case .page: return nil
        case .backdrop: return frame.isLow ? nil : frame.width / 2 + 106
        case .library, .launch:
            guard let television = frame.television, !frame.isShort || frame.kind == .launch else { return nil }
            if let gap = frame.gap { return (gap.lowerBound + gap.upperBound) / 2 - 24 }
            if frame.isWide { return nil }
            return frame.sides.right.count >= 54 ? frame.sides.right.lowerBound + 4 : television.maxX - 26
        }
    }

    private var furniture: [FGStanding] {
        var things: [FGStanding] = guardian.map { [.init(sprite: armour, x: $0, depth: 5)] } ?? []
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            if stage.x >= 34 { things.append(.init(sprite: candles, x: stage.x - 32, depth: 4)) }
            if frame.width >= 300 { things.append(.init(sprite: coffer, x: stage.maxX - 54, depth: 5)) }
            return things
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            things += [.init(sprite: coffer, x: middle - 26, depth: 30)]
            if middle >= 200 { things += [.init(sprite: barrels, x: middle + 164, depth: 14)] }
            return things
        case .library, .launch:
            guard let television = frame.television else { return [] }
            let sides = frame.sides
            guard frame.isWide || television.x >= 40 else { return things + [.init(sprite: barrels, x: television.x - 58, depth: 4)] }
            let left = frame.row([candles, barrels, coffer], in: sides.left, fromRight: true, air: 5, depths: [5, 10, 14])
            things += left.isEmpty ? [.init(sprite: candles, x: television.x - 22, depth: 2)] : left
            if let column = frame.column, let depth = frame.corner(for: 58) {
                things.append(.init(sprite: coffer, x: column.maxX - 60, depth: depth))
                if column.width >= 200 { things.append(.init(sprite: barrels, x: column.maxX - 132, depth: depth - 5)) }
            }
            let used = guardian.map { $0 + 56 } ?? sides.right.lowerBound, right = frame.isWide ? sides.right : min(used, sides.right.upperBound)..<sides.right.upperBound
            things += frame.row([barrels, candles, coffer], in: right, fromRight: false, air: 6, depths: [8, 5, 14])
            return things
        }
    }

    /// Somebody lives behind bars, but only where there is wall to spare.
    private var den: Int? {
        switch frame.kind {
        case .search, .page: return nil
        case .backdrop: return frame.isLow ? nil : frame.width / 2 - 182
        case .library, .launch:
            if let column = frame.column, let depth = frame.corner(for: 58), depth > 0 { return column.x + 14 }
            return nil
        }
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.tile(hour.pick(.keepWallDay, .keepWallDusk, .keepWallNight), y: 0, height: floor)
        // The ceiling is far, and dark.
        for row in 0..<max(0, min(40, floor / 3)) where frame.kind != .search {
            canvas.rect(0, row, frame.width, 1, 0x120E22, alpha: 0.42 * CGFloat(40 - row) / 40)
        }
        let foot = hour.pick(FGSprite.keepPlinthDay, .keepPlinthDusk, .keepPlinthNight), height = Int(foot.size.height)
        canvas.tile(foot, y: floor - height, height: height)
        canvas.tile(hour.pick(.keepFlagsDay, .keepFlagsDusk, .keepFlagsNight), y: floor)
        for row in 0..<3 { canvas.rect(0, floor + row, frame.width, 1, 0x1D1230, alpha: 0.3 - 0.1 * CGFloat(row)) }
        for x in pillars { paintPillar(at: x, on: canvas) }
        for torch in torches { canvas.glow(x: torch.x + 8, y: torch.y - 6, radius: hour.pick(46, 56, 72), color: 0xFFA23C, strength: hour.pick(0.26, 0.34, 0.46)) }
        if let window { canvas.draw(windowSprite, x: window.x, y: window.y) }
        for piece in hangings { canvas.draw(piece.sprite, x: piece.x, y: piece.y) }
        if let den { canvas.draw(cell, x: den, y: floor + 1 - Int(cell.size.height)) }
        for torch in torches {
            canvas.draw(isNight ? .keepBracketNight : .keepBracket, x: torch.x, y: torch.y)
            if frame.kind == .backdrop { canvas.draw(.keepFire1, x: torch.x + 1, y: torch.y - 19) }
        }
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        for thing in furniture where thing.sprite == candles {
            canvas.glow(x: thing.x + 14, y: floor + thing.depth - 52, radius: 30, color: 0xFFD98A, strength: hour.pick(0.2, 0.28, 0.38))
        }
        canvas.stand(furniture, floor: floor)
        guard let television = frame.television, let dais else { return }
        canvas.shade(x: dais.x + 4, y: television.maxY + 6, width: Int(dais.sprite.size.width) - 4, alpha: 0.36)
        canvas.draw(dais.sprite, x: dais.x, y: dais.y)
        canvas.stand(frame.clutter([.keepPotionRed, .keepTome, .keepCrown]), floor: floor)
    }

    /// Columns where the wall is long enough to need them.
    private var pillars: [Int] {
        switch frame.kind {
        case .search, .page: return []
        case .backdrop: return frame.isLow || frame.width < 500 ? [] : [frame.width / 2 - 240, frame.width / 2 + 236]
        case .library, .launch:
            var all: [Int] = []
            if frame.sides.left.count >= 150 { all.append(max(-10, frame.sides.left.lowerBound - 12)) }
            if frame.sides.right.count >= 150 { all.append(frame.width - 30) }
            return all
        }
    }

    private func paintPillar(at x: Int, on canvas: FGPixelCanvas) {
        let shaft = hour.pick(FGSprite.keepPillarDay, .keepPillarDusk, .keepPillarNight), foot = hour.pick(FGSprite.keepPillarFootDay, .keepPillarFootDusk, .keepPillarFootNight)
        canvas.tile(shaft, x: x + 6, y: floor - 256, width: 34, height: 256)
        canvas.draw(foot, x: x, y: floor + 3 - Int(foot.size.height))
    }

    private var dais: (sprite: FGSprite, x: Int, y: Int)? {
        isNight ? frame.platform(.keepDaisSmallNight, .keepDaisMediumNight, .keepDaisLargeNight) : frame.platform(.keepDaisSmall, .keepDaisMedium, .keepDaisLarge)
    }

    // MARK: What moves

    var ornaments: [FGOrnament] {
        guard frame.kind != .backdrop, frame.kind != .search else { return [] }
        var all: [FGOrnament] = []
        let fire: [FGSprite] = [.keepFire1, .keepFire2, .keepFire3, .keepFire4]
        for (index, torch) in torches.enumerated() {
            // Each one burns at its own pace.
            let steps = (0..<4).map { FGOrnament.Step(sprite: fire[($0 + index * 2) % 4], seconds: 0.26) }
            all.append(FGOrnament(id: "torch\(index)", x: torch.x + 1, y: torch.y - 19, steps: steps))
        }
        // Behind a phone's television only its arm is seen.
        if let guardian, frame.television.map({ guardian + 12 >= $0.maxX }) ?? true {
            all.append(FGOrnament(id: "stare", x: guardian + 14, y: floor + 5 - Int(armour.size.height) + 21, steps: [
                .init(sprite: nil, seconds: 5.2), .init(sprite: .keepStare2, seconds: 0.2), .init(sprite: .keepStare1, seconds: 1.7), .init(sprite: .keepStare1, x: 2, seconds: 1.1), .init(sprite: .keepStare2, seconds: 0.2),
            ]))
        }
        if let window, frame.isLivingRoom {
            // Past the window, now and then.
            let steps = (0..<9).map { step in FGOrnament.Step(sprite: step % 2 == 0 ? .keepBat1 : .keepBat2, x: 84 - step * 11, y: [4, 0, 5, 8, 4, 0, 3, 7, 2][step], seconds: 0.16) }
            all.append(FGOrnament(id: "bat", x: window.x - 28, y: window.y + 18, steps: [.init(sprite: nil, seconds: 7)] + steps))
        }
        return all
    }
}
