import PlayerCore
import SwiftUI

/// Christmas in the workshop where the presents are wrapped: a belt that goes
/// by over the television, a tree up to the ceiling and, below, a jumper of
/// wool where a reindeer sleeps with the lights on.
struct FGChristmas: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: hour.pick(0x3C7561, 0x415D58, 0x2E4052), bottom: hour.pick(0xA8303D, 0x8C2A40, 0x5B2142), buttonFace: hour.buttonFace,
            ground: hour.pick(.workUnderDay, .workUnderDusk, .workUnderNight), edge: hour.pick(.workEdgeDay, .workEdgeDusk, .workEdgeNight),
            shelf: hour == .night ? .workShelfNight : .workShelf, light: .workShade,
            name: 0xFFFFFF, time: 0xFFE9A6,
            sign: .init(board: .workBoard, text: 0xFFF6DF, count: 0xFFE08A, shadow: 0x123B33, chain: 0xF6C95C),
            besideSign: [.workBell, .workStocking], lamp: .workLamp, atEnd: [.workBaubleBlue, .workBell],
            trinkets: toys, finale: 2 * 64 * fgPixel,
            stall: .init(
                awning: .workAwning, inside: hour.pick(0x7C1F31, 0x631A31, 0x3B1330), stripe: hour.pick(0x8A2838, 0x70223A, 0x471A39),
                board: .workBoard, counter: .workCounter, name: 0xFFFFFF, time: 0xFFE08A, shadow: 0x123B33
            ),
            pedestal: .workPresent, boards: .workSide, outfit: .outfitChristmas
        )
    }

    private static let toys: [FGSprite] = [
        .workTeddy, .workGiftRed, .workGingerbread, .workBauble, .workEngine, .workGiftBlue, .workPoinsettia, .workDrum, .workCookies, .workBell,
        .workGiftGreen, .workSweets, .workStocking, .workLetter, .workBaubleBlue,
    ]

    static let hasDepths = true

    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let deer = FGSprite.workReindeer.size, x = (canvas.width - Int(deer.width)) / 2, bottom = min(canvas.height - 6, 118)
        let isNight = hour == .night
        for (sprite, left) in [
            (isNight ? FGSprite.workHorseNight : .workHorse, x - 78), (isNight ? .workSackNight : .workSack, x + 178), (.workGiftBlue, x - 104), (.workGiftGreen, x + 254),
        ] where left > -14 && left < canvas.width - 14 {
            canvas.draw(sprite, x: left, y: bottom - Int(sprite.size.height))
        }
        canvas.glow(x: x + 46, y: bottom - Int(deer.height) + 24, radius: 54, color: 0xFFE08A, strength: hour.pick(0.2, 0.24, 0.34))
        canvas.draw(.workReindeer, x: x, y: bottom - Int(deer.height))
    }

    private var floor: Int { frame.floor }
    private var isNight: Bool { hour == .night }

    // MARK: Where things go

    private var windowSprite: FGSprite { hour.pick(.workWindowDay, .workWindowDusk, .workWindowNight) }
    private var soldier: FGSprite { isNight ? .workSoldierNight : .workSoldier }
    private var horse: FGSprite { isNight ? .workHorseNight : .workHorse }
    private var sack: FGSprite { isNight ? .workSackNight : .workSack }
    private var bench: FGSprite { isNight ? .workBenchNight : .workBench }
    private var machine: FGSprite { isNight ? .workMachineNight : .workMachine }

    /// Where the wall begins, under the header.
    private var top: Int {
        switch frame.kind {
        case .backdrop: max(8, floor - 150)
        case .page: frame.sky + frame.header
        case .search: 0
        case .library, .launch: frame.sky + (frame.isWide ? 2 : frame.header)
        }
    }

    /// The top of the belt that goes by over the television, where the
    /// presents fit between the header and the set.
    private var belt: Int? {
        switch frame.kind {
        case .search, .page: return nil
        case .backdrop: return frame.isLow ? nil : floor - 34
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return nil }
            // The set begins 17 rows below its aerials.
            let set = television.y + 17, ceiling = max(top, frame.isWide ? frame.title?.maxY ?? 0 : 0)
            if set - ceiling >= 44 { return set - 11 }
            return set - ceiling >= 31 ? set + 1 : nil
        }
    }

    /// The belt never goes behind the words: before them it enters a tunnel,
    /// whose left edge this is.
    private var tunnel: Int? {
        guard let belt, let column = frame.column, frame.isWide, column.y < belt + 14 else { return nil }
        return column.x - 36
    }

    private var beltWidth: Int { tunnel.map { $0 + 8 } ?? frame.width }

    private var window: (x: Int, y: Int)? {
        switch frame.kind {
        case .search: return nil
        case .page: return frame.window(windowSprite)
        case .backdrop: return frame.isLow ? nil : (frame.width / 2 - 31, max(top + 14, floor - 136))
        case .library, .launch:
            guard let television = frame.television, !frame.isShort, television.y + 17 - top >= 50 else { return nil }
            let middle = television.midX
            guard frame.isWide, let title = frame.title, let column = frame.column, title.maxX > middle - 34 else { return (middle - 31, top + 4) }
            // Beside the name, if there is wall between it and the words.
            return column.x - title.maxX >= 80 ? ((title.maxX + column.x) / 2 - 31, top) : nil
        }
    }

    /// The tree, whole beside the set or looking out from behind it.
    private var tree: (isSmall: Bool, x: Int, depth: Int)? {
        switch frame.kind {
        case .search, .page: return nil
        case .backdrop:
            guard !frame.isLow else { return nil }
            return (false, min(frame.width - 90, frame.width / 2 + 58), 12)
        case .library, .launch:
            guard let television = frame.television else { return nil }
            // Up to the ceiling, never through it.
            let isLow = floor - 164 < frame.sky + 2
            if frame.isShort {
                let side = frame.sides.left
                return side.count >= 30 ? (true, side.upperBound - 62, 5) : nil
            }
            if let gap = frame.gap { return gap.count >= 80 && !isLow ? (false, (gap.lowerBound + gap.upperBound) / 2 - 47, 6) : (true, gap.upperBound - 77, 6) }
            let right = frame.sides.right
            if frame.isWide { return right.count >= 100 ? (isLow, right.lowerBound + 6, 6) : nil }
            if right.count >= 96 { return (isLow, right.lowerBound + 2, 5) }
            return isLow ? (true, min(frame.width - 60, television.maxX - 10), 5) : (false, min(frame.width - 62, television.maxX + right.count / 2 - 50), 5)
        }
    }

    private func treeTop(_ tree: (isSmall: Bool, x: Int, depth: Int)) -> Int {
        floor + tree.depth - Int((tree.isSmall ? FGSprite.workTreeSmall : .workTree).size.height)
    }

    private var hangings: [(sprite: FGSprite, x: Int, y: Int)] {
        let pegs: FGSprite = isNight ? .workPegsNight : .workPegs, calendar: FGSprite = isNight ? .workCalendarNight : .workCalendar
        let wreath: FGSprite = isNight ? .workWreathNight : .workWreath
        switch frame.kind {
        case .search: return []
        case .page:
            return []
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2, y = max(top + 18, floor - 128)
            return [(wreath, middle - 88, y), (pegs, middle - 196, y + 8), (calendar, middle + 176, y + 4)]
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return [] }
            let sides = frame.sides, y = (belt ?? television.y + 10) + 26
            var all: [(FGSprite, Int, Int)] = []
            if sides.left.count >= 150 { all.append((pegs, sides.left.upperBound - 134, y)) }
            if sides.left.count >= 210 { all.append((calendar, sides.left.upperBound - 176, y + 4)) }
            let used = tree.map { $0.x + 100 } ?? 0, right = max(sides.right.lowerBound, frame.isWide ? 0 : used)
            if sides.right.upperBound - right >= 60 { all.append((wreath, right + 8, y)) }
            if sides.right.upperBound - right >= 150 { all.append((pegs, right + 64, y + 2)) }
            return all
        }
    }

    private var furniture: [FGStanding] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            var things: [FGStanding] = stage.x >= 48 ? [.init(sprite: soldier, x: stage.x - 46, depth: 5)] : []
            // At the foot of the cartridge.
            if frame.width >= 300 { things += [.init(sprite: .workGiftBlue, x: stage.x + 120, depth: 9), .init(sprite: .workGiftGreen, x: stage.x - 2, depth: 12)] }
            return things
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            var things: [FGStanding] = [.init(sprite: sack, x: middle - 92, depth: 22), .init(sprite: horse, x: middle - 6, depth: 40)]
            if middle >= 200 { things += [.init(sprite: machine, x: middle - 230, depth: 10), .init(sprite: soldier, x: middle + 176, depth: 14)] }
            return things
        case .library, .launch:
            let sides = frame.sides
            if frame.isShort {
                return sides.right.count >= 40 ? [.init(sprite: soldier, x: sides.right.lowerBound + 2, depth: 5)] : []
            }
            // The post of the belt has its own columns.
            let left = min(sides.left.upperBound, belt == nil ? 0 : 20)..<sides.left.upperBound
            var things = frame.row([soldier, sack, machine, horse], in: left, fromRight: true, air: 5, depths: [5, 12, 4, 14])
            if let column = frame.column, let depth = frame.corner(for: 62) {
                things.append(.init(sprite: bench, x: column.x + 22, depth: depth - 5))
                if column.width >= 220 { things.append(.init(sprite: horse, x: column.maxX - 70, depth: depth)) }
            }
            let used = frame.isWide ? sides.right.lowerBound : tree.map { $0.x + 98 } ?? 0
            things += frame.row([sack, machine, soldier], in: min(used, sides.right.upperBound)..<sides.right.upperBound, fromRight: false, air: 7, depths: [12, 4, 6])
            return things
        }
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.tile(hour.pick(.workWallDay, .workWallDusk, .workWallNight), y: 0, height: floor)
        for row in 0..<max(0, min(36, floor / 3)) where frame.kind != .search {
            canvas.rect(0, row, frame.width, 1, 0x0C2420, alpha: 0.34 * CGFloat(36 - row) / 36)
        }
        let foot = hour.pick(FGSprite.workFootDay, .workFootDusk, .workFootNight), height = min(floor, Int(foot.size.height))
        canvas.tile(foot, y: floor - height, height: height)
        canvas.tile(hour.pick(.workFloorDay, .workFloorDusk, .workFloorNight), y: floor)
        for row in 0..<3 { canvas.rect(0, floor + row, frame.width, 1, 0x3A1820, alpha: 0.3 - 0.1 * CGFloat(row)) }
        if let window {
            canvas.glow(x: window.x + 31, y: window.y + 30, radius: 54, color: hour.pick(0xE6FFF6, 0xFFB48A, 0x8FA4F0), strength: 0.16)
            canvas.draw(windowSprite, x: window.x, y: window.y)
        }
        paintGarland(on: canvas)
        for piece in hangings { canvas.draw(piece.sprite, x: piece.x, y: piece.y) }
        paintBelt(on: canvas)
        guard frame.kind != .page else {
            canvas.stand(furniture, floor: floor)
            if let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
            return
        }
        if !Self.isMoving(frame) { paintFront(on: canvas) }
    }

    /// In a background nothing moves, and it is painted at once.
    private static func isMoving(_ frame: FGSceneFrame) -> Bool { frame.isLivingRoom }
    static let hasFront = true

    /// What the presents go behind.
    func paintFront(on canvas: FGPixelCanvas) {
        guard frame.kind != .page, frame.kind != .search else { return }
        if let tree {
            let sprite: FGSprite = tree.isSmall ? (isNight ? .workTreeSmallNight : .workTreeSmall) : (isNight ? .workTreeNight : .workTree), top = treeTop(tree)
            canvas.glow(x: tree.x + Int(sprite.size.width) / 2, y: top + 70, radius: 64, color: 0xFFD98A, strength: hour.pick(0.14, 0.24, 0.36))
            canvas.stand([.init(sprite: sprite, x: tree.x, depth: tree.depth)], floor: floor)
        }
        canvas.stand(furniture, floor: floor)
        if let tunnel, let belt {
            let sprite: FGSprite = isNight ? .workTunnelNight : .workTunnel
            canvas.draw(sprite, x: tunnel, y: belt + 17 - Int(sprite.size.height))
        }
        guard let television = frame.television, let sleigh else { return }
        canvas.shade(x: sleigh.x + 8, y: television.maxY + 14, width: Int(sleigh.sprite.size.width) - 12, alpha: 0.34)
        canvas.draw(sleigh.sprite, x: sleigh.x, y: sleigh.y)
        canvas.stand(frame.clutter([.workGiftRed, .workDrum, .workGiftGreen]), floor: floor)
    }

    private func paintGarland(on canvas: FGPixelCanvas) {
        let sprite: FGSprite = isNight ? .workGarlandNight : .workGarland
        let y: Int
        switch frame.kind {
        case .search: y = -4
        case .backdrop: y = frame.isLow ? -4 : top
        case .page: y = top
        case .library: y = frame.isWide ? -6 : top - 9
        case .launch: y = frame.sky - 6
        }
        canvas.tile(sprite, x: 0, y: y, width: frame.width, height: Int(sprite.size.height))
    }

    private func paintBelt(on canvas: FGPixelCanvas) {
        guard let belt else { return }
        let sprite: FGSprite = isNight ? .workBeltNight : .workBelt
        for x in posts {
            let cane: FGSprite = isNight ? .workCaneNight : .workCane, foot: FGSprite = isNight ? .workCaneFootNight : .workCaneFoot
            canvas.tile(cane, x: x, y: belt + 12, width: 16, height: floor - belt - 14)
            canvas.draw(foot, x: x - 4, y: floor - 10)
        }
        canvas.tile(sprite, x: 0, y: belt, width: beltWidth, height: Int(sprite.size.height))
        // Where nothing moves, they wait.
        if !Self.isMoving(frame) { canvas.tile(.workParade, x: 0, y: belt + 1 - Int(FGSprite.workParade.size.height), width: frame.width, height: Int(FGSprite.workParade.size.height)) }
    }

    /// The posts of the belt, made of sugar.
    private var posts: [Int] {
        guard frame.isLivingRoom else { return [] }
        let sides = frame.sides, left = sides.left.count
        var all: [Int] = left >= 66 ? [2] : left >= 17 ? [(left - 16) / 2] : []
        if !frame.isWide, sides.right.count >= 130 { all.append(frame.width - 24) }
        return all
    }

    private var sleigh: (sprite: FGSprite, x: Int, y: Int)? {
        isNight ? frame.platform(.workSleighSmallNight, .workSleighMediumNight, .workSleighLargeNight) : frame.platform(.workSleighSmall, .workSleighMedium, .workSleighLarge)
    }

    // MARK: What moves

    var ornaments: [FGOrnament] {
        guard Self.isMoving(frame) else { return [] }
        var all: [FGOrnament] = []
        if let belt {
            let size = FGSprite.workParade.size
            all.append(FGOrnament(
                id: "parade", x: 0, y: belt - Int(size.height) + 1,
                steps: (0..<Int(size.width) / 2).map { .init(sprite: .workParade, x: $0 * 2, seconds: 0.3) }, width: beltWidth, isPassingBy: true
            ))
        }
        if let tree {
            let bulbs: [FGSprite] = tree.isSmall ? [.workLightsSmall1, .workLightsSmall2] : [.workLights1, .workLights2]
            all.append(FGOrnament(id: "bulbs", x: tree.x, y: treeTop(tree), steps: bulbs.map { .init(sprite: $0, seconds: 0.9) }, isInFront: true))
        }
        return all
    }
}
