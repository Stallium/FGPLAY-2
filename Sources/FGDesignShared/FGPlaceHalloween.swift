import PlayerCore
import SwiftUI

/// The night the pumpkins wake up: a field under an enormous moon, a crooked
/// house on its hill, a ghost that is only curious and, below, purple earth
/// where another one sleeps in its bed.
struct FGHalloween: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: sky(hour)[0], bottom: hour.pick(0x4B3560, 0x432B55, 0x2C1D45), buttonFace: hour.buttonFace,
            ground: hour.pick(.spookUnderDay, .spookUnderDusk, .spookUnderNight), edge: hour.pick(.spookEdgeDay, .spookEdgeDusk, .spookEdgeNight), isMirrored: true,
            shelf: hour == .night ? .spookShelfNight : .spookShelf, light: .spookShade,
            name: 0xFFFFFF, time: 0xFFC07A,
            sign: .init(board: .spookBoard, text: 0xFFFFFF, count: 0xFFC766, shadow: 0x2E1A45, chain: 0x94789A),
            besideSign: [.spookGarland, .spookWeb], lamp: .spookLamp, atEnd: [.spookWeb, .spookGarland],
            trinkets: treats, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .spookAwning, inside: hour.pick(0x2B1E3C, 0x281937, 0x1A1130), stripe: hour.pick(0x352649, 0x312043, 0x21173B),
                board: .spookBoard, counter: .spookCounter, name: 0xFFFFFF, time: 0xFFC766, shadow: 0x2E1A45
            ),
            pedestal: .spookCrate, boards: .spookSide, outfit: .outfitHalloween
        )
    }

    private static let treats: [FGSprite] = [
        .spookCandies, .spookWitchHat, .spookPotion, .spookCat, .spookJack, .spookBook, .spookLolly, .spookOwl, .spookCandles, .spookSkull, .spookBroom,
        .spookSpider, .spookPotionPink,
    ]

    private static func sky(_ hour: AppLandscape) -> [UInt32] {
        hour.pick(
            [0xA595D8, 0xBFA5DC, 0xDDB6D4, 0xF5C9B6, 0xFFDFAE], [0x4A2F74, 0x7A3F80, 0xB4527C, 0xE6755E, 0xFFA856], [0x150F33, 0x21164A, 0x33205E, 0x4A2C6E, 0x653B78]
        )
    }

    static let hasDepths = true

    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let den = FGSprite.spookDen.size, x = (canvas.width - Int(den.width)) / 2, bottom = min(canvas.height - 6, 108)
        let isNight = hour == .night
        canvas.glow(x: canvas.width / 2 + 40, y: bottom - 22, radius: 86, color: 0xFFB24A, strength: hour.pick(0.18, 0.2, 0.26))
        for (sprite, left) in [
            (isNight ? FGSprite.spookCauldronNight : .spookCauldron, x - 84), (isNight ? .spookHeapNight : .spookHeap, x + Int(den.width) + 14),
        ] where left > -14 && left < canvas.width - 14 {
            canvas.draw(sprite, x: left, y: bottom - Int(sprite.size.height))
        }
        canvas.draw(.spookDen, x: x, y: bottom - Int(den.height))
    }

    private var floor: Int { frame.floor }
    private var isNight: Bool { hour == .night }
    private var set: Int? { frame.television.map { $0.y + 17 } }

    // MARK: The sky and the hill

    /// The top left of the moon, 150 across.
    private var moon: (x: Int, y: Int)? {
        switch frame.kind {
        case .search: return nil
        case .backdrop: return frame.isLow ? (frame.width / 2 - 60, 10) : (frame.width / 2 - (frame.width >= 300 ? 150 : 104), max(20, hill - 150))
        // Right behind the tallest roof.
        case .page: return house.map { ($0.x - 18, $0.base - 134) }
        case .library, .launch:
            guard let television = frame.television, let set else { return nil }
            if frame.isShort { return (television.x + 12, -46) }
            let limit = frame.sky + (frame.isWide ? 4 : frame.header - 2)
            if let middle = clearing { return (middle - 104, limit) }
            return (television.midX - (television.width >= 200 ? 112 : 92), max(limit, set - 62))
        }
    }

    /// The middle of what is seen between the name and the words.
    private var clearing: Int? {
        guard frame.isWide, !frame.isShort, let television = frame.television, let title = frame.title, let column = frame.column, title.maxX > television.midX - 30 else { return nil }
        return max(television.midX, (title.maxX + column.x) / 2)
    }

    /// The left of the house and the ground it stands on.
    private var house: (x: Int, base: Int)? {
        switch frame.kind {
        case .search: return nil
        case .backdrop: return frame.isLow ? nil : (frame.width / 2 - (frame.width >= 300 ? 20 : 34), hill + 14)
        case .page: return frame.stage.map { ($0.maxX - 88, floor - 18) }
        case .library, .launch:
            guard let television = frame.television, let set, !frame.isShort else { return nil }
            if let clearing { return (clearing - 40, max(hill + 14, frame.sky + 140)) }
            return (television.midX - (television.width >= 200 ? 14 : 8), max(frame.sky + (frame.isWide ? 6 : frame.header + 2), set - 46) + 128)
        }
    }

    /// The top of the hills.
    private var hill: Int {
        switch frame.kind {
        case .search: return -20
        case .backdrop: return floor - (frame.isLow ? floor / 4 : 74)
        case .page: return floor - 66
        case .library, .launch: return floor - (frame.isShort ? 70 : 92)
        }
    }

    // MARK: In the field

    private var heap: FGSprite { isNight ? .spookHeapNight : .spookHeap }
    private var lantern: FGSprite { isNight ? .spookLanternNight : .spookLantern }
    private var tree: FGSprite { isNight ? .spookTreeNight : .spookTree }
    private var scarecrow: FGSprite { isNight ? .spookScarecrowNight : .spookScarecrow }
    private var cauldron: FGSprite { isNight ? .spookCauldronNight : .spookCauldron }
    private var stones: FGSprite { isNight ? .spookStonesNight : .spookStones }

    private var furniture: [FGStanding] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            var things: [FGStanding] = stage.x >= 44 ? [.init(sprite: lantern, x: stage.x - 42, depth: 6)] : []
            if frame.width >= 300 { things.append(.init(sprite: .spookCandies, x: stage.x + 118, depth: 9)) }
            return things
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            var things: [FGStanding] = [.init(sprite: heap, x: middle - 98, depth: 34), .init(sprite: scarecrow, x: middle + 22, depth: 16)]
            if middle >= 200 { things += [.init(sprite: tree, x: middle - 230, depth: 8), .init(sprite: cauldron, x: middle + 108, depth: 36), .init(sprite: stones, x: middle + 172, depth: 10)] }
            return things
        case .library, .launch:
            let sides = frame.sides
            if frame.isShort { return sides.left.count >= 30 ? [.init(sprite: lantern, x: sides.left.upperBound - 40, depth: 6)] : [] }
            var things = frame.row([scarecrow, heap, tree, stones], in: sides.left, fromRight: true, air: 5, depths: [5, 14, 3, 8])
            if let gap = frame.gap { things.append(.init(sprite: scarecrow, x: (gap.lowerBound + gap.upperBound) / 2 - 35, depth: 4)) }
            if let column = frame.column, let depth = frame.corner(for: 56) {
                things.append(.init(sprite: heap, x: column.maxX - 112, depth: depth))
                if column.width >= 200, floor + depth - 60 >= column.maxY - 3 { things.append(.init(sprite: cauldron, x: column.x + 34, depth: depth - 2)) }
            }
            things += frame.row([tree, stones, heap, cauldron], in: sides.right, fromRight: false, air: 6, depths: [3, 8, 14, 12])
            return things
        }
    }

    /// What has a candle inside.
    private var candles: [(glint: FGSprite, x: Int, y: Int)] {
        furniture.compactMap { thing in
            let y = floor + thing.depth - Int(thing.sprite.size.height)
            if thing.sprite == heap { return (.spookHeapGlint, thing.x, y) }
            return thing.sprite == lantern ? (.spookLanternGlint, thing.x, y) : nil
        }
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.sky(Self.sky(hour), to: max(8, frame.kind == .search ? floor : hill + 24))
        if isNight { canvas.stars(to: max(20, hill), seed: 31, tones: [0xFFF6DF, 0xC9B9F0, 0x8A78C0], apart: 240) }
        if let moon {
            canvas.glow(x: moon.x + 75, y: moon.y + 75, radius: 116, color: 0xFFD98A, strength: hour.pick(0.24, 0.3, 0.3))
            canvas.draw(.spookMoon, x: moon.x, y: moon.y)
        }
        if frame.kind != .search { canvas.clouds(hour, from: max(4, frame.sky / 2), to: hill - 30, seed: 9, taken: [house.map { $0.x + 20..<$0.x + 100 }, moon.map { $0.x + 6..<$0.x + 144 }].compactMap(\.self)) }
        let hills = hour.pick(FGSprite.spookHillsDay, .spookHillsDusk, .spookHillsNight), mansion = hour.pick(FGSprite.spookHouseDay, .spookHouseDusk, .spookHouseNight)
        // The house has its own hill when it stands higher than the others.
        if let house { canvas.draw(mansion, x: house.x, y: house.base - Int(mansion.size.height)) }
        if frame.kind != .search {
            canvas.tile(hills, y: hill, height: min(floor - hill, Int(hills.size.height)))
            if let house, house.base > hill + 6 { canvas.draw(mansion, x: house.x, y: house.base - Int(mansion.size.height)) }
        }
        let fence = hour.pick(FGSprite.spookFenceDay, .spookFenceDusk, .spookFenceNight)
        canvas.tile(hour.pick(.spookFieldDay, .spookFieldDusk, .spookFieldNight), y: floor - (frame.isLow ? 2 : 0))
        if !frame.isLow { canvas.tile(fence, y: floor + 6 - Int(fence.size.height), height: Int(fence.size.height)) }
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        for candle in candles {
            canvas.glow(x: candle.x + Int(candle.glint.size.width) / 2, y: candle.y + 26, radius: 46, color: 0xFFB24A, strength: hour.pick(0.1, 0.24, 0.4))
        }
        if !isMoving, let ghost { canvas.draw(.spookGhost1, x: ghost.x, y: ghost.y) }
        canvas.stand(furniture, floor: floor)
        guard let television = frame.television, let stage else { return }
        canvas.shade(x: stage.x + 4, y: television.maxY + 13, width: Int(stage.sprite.size.width) - 4, alpha: 0.36)
        canvas.draw(stage.sprite, x: stage.x, y: stage.y)
        canvas.stand(frame.clutter([.spookCandies, .spookWitchHat, .spookJack]), floor: floor)
    }

    private var stage: (sprite: FGSprite, x: Int, y: Int)? {
        isNight ? frame.platform(.spookBalesSmallNight, .spookBalesMediumNight, .spookBalesLargeNight) : frame.platform(.spookBalesSmall, .spookBalesMedium, .spookBalesLarge)
    }

    // MARK: What moves

    private var isMoving: Bool { frame.isLivingRoom || frame.kind == .page }

    /// Where the ghost floats: over the set when there is nothing else.
    private var ghost: (x: Int, y: Int)? {
        switch frame.kind {
        case .search: return nil
        case .backdrop: return frame.isLow ? nil : (frame.width / 2 + (frame.width >= 300 ? 100 : 40), hill - 40)
        case .page: return frame.width >= 300 ? frame.stage.map { (max(4, $0.x - 40), $0.y - 34) } : nil
        case .library, .launch:
            guard let television = frame.television, let set else { return nil }
            if frame.isShort { return frame.sides.right.count >= 44 ? (frame.width - 42, 70) : nil }
            if let gap = frame.gap, frame.title == nil { return ((gap.lowerBound + gap.upperBound) / 2 - 22, max(frame.sky + 6, set - 30)) }
            if frame.sides.right.count >= 130 { return (frame.sides.right.upperBound - 60, hill - 24) }
            // Looking over the set, to see what is on.
            return (television.maxX - 52, max(set - 31, frame.sky + (frame.isWide ? 0 : frame.header + 3)))
        }
    }

    var ornaments: [FGOrnament] {
        guard isMoving else { return [] }
        var all: [FGOrnament] = []
        if let moon, !frame.isShort {
            // Two that cross in front of the moon, and nothing for a while.
            let left = moon.x - 10, top = moon.y + 16
            all.append(FGOrnament(id: "bats", x: left, y: top, steps: (0..<22).map { step in
                .init(sprite: step % 2 == 0 ? .spookBat1 : .spookBat2, x: step * 7, y: [0, 2, 5, 6, 5, 2, 0, -2][step % 8] - step / 3, seconds: 0.16)
            } + [.init(sprite: nil, seconds: 6.5)], still: frame.kind == .page ? 15 : 9))
        }
        if let ghost {
            let floats: [(FGSprite, Int)] = [(.spookGhost1, 0), (.spookGhost2, 2), (.spookGhost3, 4), (.spookGhost4, 5), (.spookGhost1, 6), (.spookGhost2, 5), (.spookGhost3, 3), (.spookGhost4, 1)]
            all.append(FGOrnament(id: "ghost", x: ghost.x, y: ghost.y, steps: floats.map { .init(sprite: $0.0, y: $0.1, seconds: 0.45) }))
        }
        for (index, candle) in candles.enumerated() {
            let times = index % 2 == 0 ? [1.4, 0.12, 0.3, 0.16, 2.1, 0.2] : [0.7, 0.16, 1.9, 0.12, 0.24, 0.18]
            all.append(FGOrnament(id: "candle\(index)", x: candle.x, y: candle.y, steps: times.enumerated().map { .init(sprite: $0.offset % 2 == 0 ? nil : candle.glint, seconds: $0.element) }))
        }
        return all
    }
}
