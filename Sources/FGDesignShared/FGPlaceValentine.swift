import PlayerCore
import SwiftUI

/// The tunnel of love: a great heart of light bulbs over a canal, a hedge
/// full of roses, a swan that goes by on its own and, below, a box of
/// chocolates where two cats sleep with their tails together.
struct FGValentine: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: sky(hour)[0], bottom: hour.pick(0x7D2F52, 0x6C294F, 0x421B42), buttonFace: hour.buttonFace,
            ground: hour.pick(.loveUnderDay, .loveUnderDusk, .loveUnderNight), edge: hour.pick(.loveEdgeDay, .loveEdgeDusk, .loveEdgeNight),
            shelf: hour == .night ? .loveShelfNight : .loveShelf, light: .loveShade,
            name: 0xFFFFFF, time: 0xFFD3E0,
            sign: .init(board: .loveBoard, text: 0xFFFFFF, count: 0xFFE9A6, shadow: 0x651A38, chain: 0xE9C8D6),
            besideSign: [.loveGarland, .loveBow], lamp: .loveLamp, atEnd: [.lovePadlock, .loveGarland],
            trinkets: keepsakes, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .loveAwning, inside: hour.pick(0x4A1A36, 0x3F1633, 0x260F2A), stripe: hour.pick(0x572142, 0x4A1C3D, 0x311636),
                board: .loveBoard, counter: .loveCounter, name: 0xFFFFFF, time: 0xFFE9A6, shadow: 0x651A38
            ),
            pedestal: .loveBox, boards: .loveSide, outfit: .outfitValentine
        )
    }

    private static let keepsakes: [FGSprite] = [
        .loveBonbons, .loveVase, .loveLetter, .loveLolly, .loveMugs, .loveKite, .loveMixtape, .loveCupcake, .lovePadlock, .lovePhotos, .lovePerfume,
        .loveBow, .loveRing, .loveBerry,
    ]

    private static func sky(_ hour: AppLandscape) -> [UInt32] {
        hour.pick(
            [0xF7B4CC, 0xFBC6D4, 0xFFD8D9, 0xFFE8DE, 0xFFF3E4], [0xB0578F, 0xD06C94, 0xEC8A94, 0xFFAE94, 0xFFD2A0], [0x2C1C52, 0x3B2360, 0x4E2C6C, 0x693877, 0x87497F]
        )
    }

    static let hasDepths = true

    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let cats = FGSprite.loveCats.size, x = (canvas.width - Int(cats.width)) / 2, bottom = min(canvas.height - 6, 108)
        let isNight = hour == .night
        canvas.glow(x: canvas.width / 2, y: bottom - 48, radius: 88, color: 0xFFB0C8, strength: hour.pick(0.16, 0.18, 0.24))
        for (sprite, left) in [
            (isNight ? FGSprite.loveBarrowNight : .loveBarrow, x - 100), (isNight ? .lovePostNight : .lovePost, x + Int(cats.width) + 16),
        ] where left > -14 && left < canvas.width - 14 {
            canvas.draw(sprite, x: left, y: bottom - Int(sprite.size.height))
        }
        canvas.draw(.loveCats, x: x, y: bottom - Int(cats.height))
    }

    private var floor: Int { frame.floor }
    private var isNight: Bool { hour == .night }
    /// Where the canal meets the hedge.
    private var canal: Int { floor - (frame.isLow ? 8 : frame.kind == .search ? 9 : 26) }

    // MARK: The heart

    private var set: Int? { frame.television.map { $0.y + 17 } }

    /// The great heart: its two rounds are always over the set.
    private var heart: (sprite: FGSprite, bulbs: [FGSprite], x: Int, top: Int, size: CGSize)? {
        func at(_ middle: Int, _ top: Int, isLarge: Bool) -> (FGSprite, [FGSprite], Int, Int, CGSize) {
            let sprite: FGSprite = isLarge ? (isNight ? .loveTunnelLargeNight : .loveTunnelLarge) : (isNight ? .loveTunnelNight : .loveTunnel), size = sprite.size
            return (sprite, isLarge ? [.loveBulbsLarge1, .loveBulbsLarge2] : [.loveBulbs1, .loveBulbs2], middle - Int(size.width) / 2, top, size)
        }
        switch frame.kind {
        case .search: return nil
        case .backdrop:
            guard !frame.isLow else { return at(frame.width * 3 / 5, 6, isLarge: false) }
            let isLarge = frame.width >= 300 && canal > 230
            return at(frame.width / 2, canal + 12 - (isLarge ? 212 : 170), isLarge: isLarge)
        case .page:
            guard let stage = frame.stage else { return nil }
            return at(min(stage.maxX - 22, frame.width - 48), max(frame.sky + frame.header + 3, stage.y - 24), isLarge: false)
        case .library, .launch:
            guard let television = frame.television, let set else { return nil }
            if frame.isShort { return at(television.midX, -20, isLarge: false) }
            let limit = frame.sky + (frame.isWide ? 2 : frame.header + (frame.kind == .launch ? 4 : 0))
            if frame.isWide, let title = frame.title, let column = frame.column, title.maxX > television.midX - 30, title.maxY > limit {
                // Between the name and the words, where most of it is seen.
                return at(max(television.midX, (title.maxX + column.x) / 2 + 4), limit, isLarge: false)
            }
            return at(television.midX, max(limit, set - 50), isLarge: television.width >= 200)
        }
    }

    /// The top of the hedge.
    private var hedge: Int {
        switch frame.kind {
        case .search: return -20
        case .backdrop: return canal - (frame.isLow ? canal / 3 : 74)
        case .page: return canal - 62
        case .library, .launch:
            let low = canal - (frame.isShort ? 60 : 78)
            // On a phone it looks over the set, at both sides of the heart.
            guard !frame.isWide, let set else { return low }
            return min(low, set - 18)
        }
    }

    // MARK: On the pier and over it

    private var post: FGSprite { isNight ? .lovePostNight : .lovePost }
    private var bench: FGSprite { isNight ? .loveBenchNight : .loveBench }
    private var barrow: FGSprite { isNight ? .loveBarrowNight : .loveBarrow }
    private var mailbox: FGSprite { isNight ? .loveMailboxNight : .loveMailbox }

    private var furniture: [FGStanding] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            var things: [FGStanding] = stage.x >= 44 ? [.init(sprite: post, x: stage.x - 44, depth: 2)] : []
            if frame.width >= 300 { things.append(.init(sprite: .loveBonbons, x: stage.x + 118, depth: 10)) }
            return things
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            var things: [FGStanding] = [.init(sprite: bench, x: middle - 92, depth: 30), .init(sprite: post, x: min(frame.width - 46, middle + 48), depth: 12)]
            if middle >= 170 { things += [.init(sprite: barrow, x: middle + 100, depth: 26), .init(sprite: mailbox, x: middle - 146, depth: 18), .init(sprite: post, x: middle - 200, depth: 12)] }
            return things
        case .library, .launch:
            let sides = frame.sides
            if frame.isShort { return sides.left.count >= 30 ? [.init(sprite: post, x: sides.left.upperBound - 44, depth: 3)] : [] }
            var things = frame.row([post, bench, barrow, mailbox], in: sides.left, fromRight: true, air: 6, depths: [3, 10, 6, 8])
            if let gap = frame.gap { things.append(.init(sprite: post, x: gap.lowerBound + 8, depth: 3)) }
            if let column = frame.column, let depth = frame.corner(for: 62) {
                things.append(.init(sprite: barrow, x: column.maxX - 94, depth: depth))
                if column.width >= 200, floor + depth - 48 >= column.maxY - 3 { things.append(.init(sprite: bench, x: column.x + 22, depth: depth - 3)) }
            }
            things += frame.row([mailbox, barrow, post, bench], in: sides.right, fromRight: false, air: 6, depths: [8, 5, 3, 10])
            return things
        }
    }

    /// The balloon, where there is sky for it.
    private var balloon: (x: Int, y: Int)? {
        switch frame.kind {
        case .search: return nil
        case .page: return frame.width >= 300 ? frame.stage.map { (max(6, $0.x - 40), max(frame.sky + frame.header + 6, $0.y - 66)) } : nil
        case .backdrop: return frame.isLow || frame.width < 300 ? nil : (frame.width / 2 + 160, 26)
        case .library, .launch:
            guard frame.isWide, !frame.isShort else { return nil }
            let sides = frame.sides
            if sides.right.count >= 90 { return (sides.right.lowerBound + (sides.right.count - 56) / 2, 40) }
            return sides.left.count >= 80 ? (sides.left.lowerBound + (sides.left.count - 56) / 2, 30) : nil
        }
    }
    private var balloonSprite: FGSprite { isNight ? .loveBalloonNight : .loveBalloon }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.sky(Self.sky(hour), to: max(8, hedge + 12))
        if isNight { canvas.stars(to: max(20, hedge - 20), seed: 14, tones: [0xFFF6DF, 0xF7B4CC, 0xA58AD0], apart: 230) }
        if frame.kind != .search {
            canvas.clouds(hour, from: max(4, frame.sky / 2), to: hedge - 50, seed: 14, taken: heart.map { [$0.x + 8..<$0.x + Int($0.size.width) - 8] } ?? [])
            let far = hour.pick(FGSprite.loveFarDay, .loveFarDusk, .loveFarNight)
            canvas.tile(far, y: hedge + 22 - Int(far.size.height), height: Int(far.size.height))
        }
        if !isMoving, let balloon { canvas.draw(balloonSprite, x: balloon.x, y: balloon.y) }
        let leaves = hour.pick(FGSprite.loveHedgeDay, .loveHedgeDusk, .loveHedgeNight), crown = hour.pick(FGSprite.loveHedgeTopDay, .loveHedgeTopDusk, .loveHedgeTopNight)
        canvas.tile(crown, y: hedge, height: Int(crown.size.height))
        canvas.tile(leaves, y: hedge + Int(crown.size.height), height: max(0, canal - hedge - Int(crown.size.height)))
        for row in 0..<8 { canvas.rect(0, canal - 8 + row, frame.width, 1, 0x1D2A3A, alpha: 0.05 * CGFloat(row + 1)) }
        if let heart {
            canvas.glow(x: heart.x + Int(heart.size.width) / 2, y: heart.top + 70, radius: Int(heart.size.width) / 2 + 26, color: 0xFFC0D4, strength: hour.pick(0.2, 0.28, 0.32))
            canvas.draw(heart.sprite, x: heart.x, y: heart.top)
            // The water and the pier hide the end of some hearts.
            if !frame.isLivingRoom { canvas.draw(heart.bulbs[0], x: heart.x, y: heart.top) }
        }
        let water = hour.pick(FGSprite.loveWaterDay, .loveWaterDusk, .loveWaterNight)
        canvas.tile(water, y: canal, height: floor - canal)
        if let heart, frame.kind != .search {
            canvas.glitter(x: heart.x + Int(heart.size.width) / 2, from: canal + 2, to: floor - 2, color: 0xFFD3E0, seed: 6)
        }
        canvas.tile(hour.pick(.lovePierDay, .lovePierDusk, .lovePierNight), y: floor)
        canvas.rect(0, floor, frame.width, 1, 0xFFE4D2, alpha: hour.pick(0.9, 0.7, 0.3))
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        guard !isMoving else { return }
        if frame.kind == .backdrop, !frame.isLow { canvas.draw(swan, x: frame.width / 2 - 30, y: floor - 4 - Int(swan.size.height)) }
        paintFront(on: canvas)
    }

    /// In a background nothing moves, and it is painted at once.
    private var isMoving: Bool { frame.isLivingRoom || frame.kind == .page }
    static let hasFront = true

    /// What the swan goes behind.
    func paintFront(on canvas: FGPixelCanvas) {
        guard frame.kind != .search else { return }
        let things = furniture
        for thing in things where thing.sprite == post && hour != .day {
            canvas.glow(x: thing.x + 23, y: floor + thing.depth - 78, radius: 34, color: 0xFFD98A, strength: hour.pick(0, 0.24, 0.4))
        }
        canvas.stand(things, floor: floor)
        guard let television = frame.television, let stage else { return }
        canvas.shade(x: stage.x + 4, y: television.maxY + 13, width: Int(stage.sprite.size.width) - 4, alpha: 0.34)
        canvas.draw(stage.sprite, x: stage.x, y: stage.y)
        canvas.stand(frame.clutter([.loveLetter, .loveBonbons, .loveMugs]), floor: floor)
    }

    private var stage: (sprite: FGSprite, x: Int, y: Int)? {
        isNight ? frame.platform(.loveStageSmallNight, .loveStageMediumNight, .loveStageLargeNight) : frame.platform(.loveStageSmall, .loveStageMedium, .loveStageLarge)
    }

    // MARK: What moves

    private var swan: FGSprite { isNight ? .loveSwanNight : .loveSwan }

    var ornaments: [FGOrnament] {
        guard isMoving else { return [] }
        var all: [FGOrnament] = []
        if let balloon {
            all.append(FGOrnament(id: "balloon", x: balloon.x, y: balloon.y, steps: [0, 1, 2, 2, 1, 0].map { .init(sprite: balloonSprite, y: $0, seconds: 0.8) }))
        }
        if let heart {
            if frame.isLivingRoom { all.append(FGOrnament(id: "bulbs", x: heart.x, y: heart.top, steps: heart.bulbs.map { .init(sprite: $0, seconds: 0.9) })) }
            let out: [FGSprite] = [.loveHearts1, .loveHearts2, .loveHearts3, .loveHearts4, .loveHearts5]
            if !frame.isShort { all.append(FGOrnament(id: "hearts", x: heart.x + Int(heart.size.width) * 3 / 4 - 24, y: heart.top + 12, steps: out.map { .init(sprite: $0, seconds: 0.5) })) }
        }
        if frame.isLivingRoom, frame.isWide || frame.sides.left.count >= 60 {
            // From one side to the other, in no hurry.
            let size = swan.size, stride = 3, first = -Int(size.width), last = frame.width + 4
            var steps: [FGOrnament.Step] = (0...(last - first) / stride).map { .init(sprite: swan, x: first + $0 * stride, y: ($0 / 3) % 2, seconds: 0.35) }
            steps.append(.init(sprite: nil, seconds: 5))
            all.append(FGOrnament(id: "swan", x: 0, y: floor - 5 - Int(size.height), steps: steps, still: rest(for: Int(size.width), first: first, stride: stride)))
        }
        return all
    }

    /// Where the swan waits when nothing may move: in sight.
    private func rest(for width: Int, first: Int, stride: Int) -> Int {
        let sides = frame.sides
        let middle = frame.gap.map { ($0.lowerBound + $0.upperBound) / 2 + 20 } ?? (sides.left.count >= 90 ? sides.left.count / 2 : sides.right.lowerBound + sides.right.count / 2)
        return max(0, (middle - width / 2 - first) / stride)
    }
}
