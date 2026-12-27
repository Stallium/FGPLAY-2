import PlayerCore
import SwiftUI

/// The camp under the stars, where it is always getting dark: a tent with its
/// light on, the fire, an owl on the lantern and, below, a fox asleep.
struct FGCamp: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: sky(hour)[0], bottom: hour.pick(0x4B3541, 0x40304A, 0x2F2440), buttonFace: hour.buttonFace, tuft: hour.pick(.campTuftDay, .campTuftDusk, .campTuftNight),
            ground: hour.pick(.campEarthDay, .campEarthDusk, .campEarthNight), edge: hour.pick(.campEdgeDay, .campEdgeDusk, .campEdgeNight), isMirrored: true,
            shelf: hour == .night ? .campShelfNight : .campShelf, light: .campShade,
            name: 0xFFF6DF, time: 0xF2C98A,
            sign: .init(board: .campBoard, text: 0xFFF6DF, count: 0xFFE08A, shadow: 0x33221A, chain: 0xD8C7A6),
            besideSign: [.campMushroom, .campAcorn], lamp: .lantern, atEnd: [.campMushroom, .campToadstool],
            trinkets: gear, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .campAwning, inside: hour.pick(0x3A2A33, 0x2F2338, 0x211930), stripe: hour.pick(0x47343D, 0x3A2C44, 0x2A203B),
                board: .campBoard, counter: .campCounter, name: 0xFFF6DF, time: 0xFFE08A, shadow: 0x2A1B16
            ),
            pedestal: .campCrate, boards: .campCanvas, outfit: .outfitCamp
        )
    }

    private static let gear: [FGSprite] = [
        .campJar, .campCompass, .campBoots, .campHedgehog, .campMap, .campUkulele, .campTorch, .campMushroom, .campKettle,
        .campBinoculars, .campAcorn, .campRadio, .campCanteen, .campToadstool,
    ]

    private static func sky(_ hour: AppLandscape) -> [UInt32] {
        hour.pick(
            [0x2B2A5E, 0x4A3A7C, 0x7E4A86, 0xC0607C, 0xF08A62, 0xFFC27A],
            [0x17163A, 0x26275A, 0x3D3C7C, 0x5F5496, 0x8E6EA4, 0xC48FA6],
            [0x0D0C24, 0x141437, 0x1D1F50, 0x2A2F69, 0x3A4584, 0x50609F]
        )
    }

    static let hasDepths = true

    /// The den, under the last roots.
    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let den = FGSprite.campDen.size, x = (canvas.width - Int(den.width)) / 2, bottom = min(canvas.height - 10, 102)
        for (sprite, left, up) in [(FGSprite.campMushroom, x - 38, 8), (.campMushroom, x + 134, 26), (.campToadstool, x - 66, 40), (.campJar, x + 178, 4)] where left > 4 && left < canvas.width - 34 {
            let size = sprite.size
            if sprite != .campToadstool { canvas.glow(x: left + Int(size.width) / 2, y: bottom - up - 10, radius: 26, color: sprite == .campJar ? 0xD9EC5A : 0x4FD0C0, strength: 0.36) }
            canvas.draw(sprite, x: left, y: bottom - up - Int(size.height))
        }
        canvas.draw(.campDen, x: x, y: bottom - Int(den.height))
    }

    private var floor: Int { frame.floor }
    /// Lower than the usual one behind a phone's television: there the trees
    /// would leave no sky.
    private var horizon: Int { frame.isLivingRoom && !frame.isWide ? min(floor - 40, frame.horizon + 26) : frame.horizon }
    private var meadow: Int { min(floor - 4, horizon + 12) }

    // MARK: Where things go

    /// Over the trees, or not at all.
    private var moon: (x: Int, y: Int)? {
        let y = min(frame.sun.y, meadow - 84), top = frame.isLivingRoom && !frame.isWide ? frame.sky + frame.header - 4 : 0
        return y >= top ? (frame.sun.x, y) : nil
    }

    private var tent: FGSprite { hour.pick(.campTentDay, .campTentDusk, .campTentNight) }
    private var pine: FGSprite { hour.pick(.campPineDay, .campPineDusk, .campPineNight) }
    private var smallPine: FGSprite { hour.pick(.campPineSmallDay, .campPineSmallDusk, .campPineSmallNight) }
    private var bush: FGSprite { hour.pick(.campBushDay, .campBushDusk, .campBushNight) }
    private var telescope: FGSprite { hour.pick(.campTelescopeDay, .campTelescopeDusk, .campTelescopeNight) }
    private var seat: FGSprite { hour.pick(.campSeatDay, .campSeatDusk, .campSeatNight) }
    private var pack: FGSprite { hour.pick(.campPackDay, .campPackDusk, .campPackNight) }
    private var lantern: FGSprite { hour.pick(.campPostDay, .campPostDusk, .campPostNight) }
    private var stones: FGSprite { hour.pick(.campRingDay, .campRingDusk, .campRingNight) }

    /// The left of its stones, and how far from the wall of trees.
    private var fire: (x: Int, depth: Int)? {
        let width = Int(stones.size.width), front = frame.front - floor - 3
        switch frame.kind {
        case .search, .page: return nil
        case .backdrop: return frame.isLow ? nil : (frame.width / 2 - width / 2, 62)
        case .library, .launch:
            guard let television = frame.television else { return nil }
            if frame.kind == .launch, !frame.isWide, front >= 150 { return (television.midX - width / 2, 128) }
            if let gap = frame.gap, gap.count >= width { return ((gap.lowerBound + gap.upperBound - width) / 2, 8) }
            if frame.sides.right.count >= width + 14 { return (frame.sides.right.lowerBound + 10, 10) }
            // On a phone its flames fit whole beside the set, not its stones.
            guard frame.isWide else { return frame.sides.right.count >= 16 ? (frame.width - width / 2 - 12, 3) : nil }
            return isInFront ? (television.x - 10, min(front, 40)) : nil
        }
    }

    /// With no room beside the set, the fire is in front of it.
    private var isInFront: Bool {
        frame.isWide && !frame.isShort && frame.front - floor >= 39 && (frame.gap?.count ?? 0) < 56 && frame.sides.right.count < 70
    }

    /// The lantern with the owl on it.
    private var post: (x: Int, depth: Int)? {
        switch frame.kind {
        case .search: return nil
        case .page: return frame.stage.map { $0.x >= 26 ? ($0.x - 26, 4) : (frame.width - 28, 0) }
        case .backdrop: return frame.isLow ? nil : (frame.width / 2 - 88, 20)
        case .library, .launch:
            guard let television = frame.television else { return nil }
            return (max(2, television.x - Int(lantern.size.width) - 2), 2)
        }
    }

    private var standing: [FGStanding] {
        var things: [FGStanding] = []
        if let fire { things.append(.init(sprite: stones, x: fire.x, depth: fire.depth)) }
        if let post { things.append(.init(sprite: lantern, x: post.x, depth: post.depth)) }
        switch frame.kind {
        case .search: break
        case .page:
            guard let stage = frame.stage else { break }
            things.append(.init(sprite: pine, x: stage.x - 60, depth: -10))
            things.append(.init(sprite: smallPine, x: frame.width - 34, depth: -8))
            if stage.x >= 150 { things.append(.init(sprite: tent, x: stage.x - 144, depth: 2)) }
        case .backdrop:
            guard !frame.isLow else { break }
            let middle = frame.width / 2
            things += [.init(sprite: tent, x: middle - 16, depth: 14), .init(sprite: pine, x: middle - 130, depth: -4), .init(sprite: seat, x: middle - 84, depth: 74), .init(sprite: smallPine, x: middle + 88, depth: -2)]
            if middle >= 170 { things += [.init(sprite: telescope, x: middle - 160, depth: 30), .init(sprite: pine, x: middle + 130, depth: 0), .init(sprite: pack, x: middle + 104, depth: 22)] }
        case .library, .launch:
            guard let television = frame.television else { break }
            let sides = frame.sides, edge = post?.x ?? television.x
            guard frame.isWide || television.x >= 40 else {
                things += [.init(sprite: pine, x: -44, depth: -12), .init(sprite: smallPine, x: frame.width - 26, depth: -12)]
                break
            }
            things += frame.row([tent, telescope, pack, smallPine], in: 0..<max(0, edge), fromRight: true, air: 4, depths: [6, 14, 18, -4])
            things.append(.init(sprite: pine, x: edge - 58, depth: -12))
            if let gap = frame.gap { things.append(.init(sprite: smallPine, x: gap.upperBound - 34, depth: -12)) }
            if let column = frame.column, let depth = frame.corner(for: 66) {
                things.append(.init(sprite: tent, x: column.x + column.width / 2 - 70, depth: depth))
                if column.width >= 200 { things.append(.init(sprite: telescope, x: column.x + column.width / 2 + 54, depth: depth - 2)) }
            }
            let start = max(sides.right.lowerBound, fire.map { $0.x >= sides.right.lowerBound ? $0.x + 58 : 0 } ?? 0)
            things += frame.row([seat, pack, pine, smallPine], in: start..<max(start, sides.right.upperBound), fromRight: false, air: 6, depths: [16, 8, -8])
        }
        return things
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.sky(Self.sky(hour), to: horizon + 4)
        if hour == .night { milkyWay(on: canvas) }
        canvas.stars(to: horizon * hour.pick(5, 7, 9) / 10, seed: 47, apart: hour.pick(230, 130, 90))
        if let moon { canvas.draw(.orb(.night), x: moon.x, y: moon.y) }
        let far = hour.pick(FGSprite.campFarDay, .campFarDusk, .campFarNight), woods = hour.pick(FGSprite.campWoodsDay, .campWoodsDusk, .campWoodsNight)
        canvas.tile(far, y: horizon + 6 - Int(far.size.height))
        canvas.tile(woods, y: meadow + 2 - Int(woods.size.height))
        canvas.tile(hour.pick(.campMeadowDay, .campMeadowDusk, .campMeadowNight), y: meadow)
        for row in 0..<4 { canvas.rect(0, meadow + row, frame.width, 1, 0x0B1728, alpha: 0.4 - 0.1 * CGFloat(row)) }
        if let fire { canvas.glow(x: fire.x + 28, y: floor + fire.depth - 18, radius: hour.pick(64, 80, 96), color: 0xFF9A3C, strength: hour.pick(0.3, 0.38, 0.46)) }
        let things = standing
        canvas.stand(things, floor: floor)
        for thing in things where thing.sprite == tent {
            canvas.glow(x: thing.x + 38, y: floor + thing.depth - 24, radius: 40, color: 0xFFD27A, strength: 0.24)
        }
        if let post { canvas.glow(x: post.x + 18, y: floor + post.depth - 42, radius: 28, color: 0xFFD27A, strength: 0.34) }
        if frame.kind == .backdrop, let fire { canvas.draw(.campFire1, x: fire.x + 15, y: floor + fire.depth - 46) }
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        guard let television = frame.television, let slab else { return }
        canvas.shade(x: slab.x + 4, y: television.maxY + 6, width: Int(slab.sprite.size.width) - 4, alpha: 0.36)
        canvas.draw(slab.sprite, x: slab.x, y: slab.y)
        if frame.kind != .launch || frame.isWide { canvas.stand(Array(frame.clutter([.campKettle, .campBoots, .campTorch]).dropFirst(isInFront ? 1 : 0)), floor: floor) }
    }

    /// A band of dust and tiny stars that crosses the sky.
    private func milkyWay(on canvas: FGPixelCanvas) {
        var dice = FGDice(71)
        let height = horizon * 4 / 5, length = max(frame.width, 1)
        for step in stride(from: 0, to: length, by: 26) {
            canvas.glow(x: step, y: height * 3 / 4 - step * height / length / 2, radius: 26, color: 0x7C6BC0, strength: 0.2)
        }
        for _ in 0..<(length * 2) {
            let x = dice.roll(length), spread = dice.roll(15) + dice.roll(15) - 14, y = height * 3 / 4 - x * height / length / 2 + spread
            guard y > 0, y < horizon - 12 else { continue }
            canvas.rect(x, y, 1, 1, abs(spread) < 6 ? 0xE9E4FF : 0xA79FDC, alpha: abs(spread) < 6 ? 0.8 : 0.5)
        }
    }

    private var slab: (sprite: FGSprite, x: Int, y: Int)? {
        hour.pick(
            frame.platform(.campSlabSmallDay, .campSlabMediumDay, .campSlabLargeDay), frame.platform(.campSlabSmallDusk, .campSlabMediumDusk, .campSlabLargeDusk),
            frame.platform(.campSlabSmallNight, .campSlabMediumNight, .campSlabLargeNight)
        )
    }

    // MARK: What moves

    var ornaments: [FGOrnament] {
        guard frame.kind != .backdrop else { return [] }
        var all: [FGOrnament] = []
        if let fire {
            let flames: [FGSprite] = [.campFire1, .campFire2, .campFire3, .campFire4]
            all.append(FGOrnament(id: "fire", x: fire.x + 15, y: floor + fire.depth - 46, steps: flames.map { .init(sprite: $0, seconds: 0.26) }))
        }
        if let post {
            let awake = hour.pick(FGSprite.campOwlDay, .campOwlDusk, .campOwlNight), asleep = hour.pick(FGSprite.campOwlAsleepDay, .campOwlAsleepDusk, .campOwlAsleepNight)
            let y = floor + post.depth - Int(lantern.size.height) - 14
            all.append(FGOrnament(id: "owl", x: post.x - 2, y: y, steps: [
                .init(sprite: awake, seconds: 3.6), .init(sprite: asleep, seconds: 0.2), .init(sprite: awake, seconds: 0.4), .init(sprite: asleep, seconds: 0.2), .init(sprite: awake, seconds: 5.2),
            ]))
        }
        if let place = flies {
            let steps: [FGSprite] = [.campFlies1, .campFlies2, .campFlies3, .campFlies4]
            all.append(FGOrnament(id: "flies", x: place.x, y: place.y, steps: steps.map { .init(sprite: $0, seconds: 0.8) }))
        }
        let top = frame.sky + frame.header
        if frame.isLivingRoom, !frame.isShort, horizon - top >= 44, let television = frame.television {
            // Make a wish.
            all.append(FGOrnament(id: "wish", x: frame.isWide ? television.x + 60 : 24, y: top + 6, steps: [
                .init(seconds: 9), .init(sprite: .campWish1, seconds: 0.12), .init(sprite: .campWish2, seconds: 0.12), .init(sprite: .campWish3, seconds: 0.14), .init(seconds: 6),
            ]))
        }
        return all
    }

    private var flies: (x: Int, y: Int)? {
        switch frame.kind {
        case .search, .backdrop: return nil
        case .page: return frame.stage.map { ($0.maxX - 60, max(frame.sky + 30, $0.y - 34)) }
        case .library, .launch:
            guard let television = frame.television else { return nil }
            if frame.kind == .launch, !frame.isWide { return frame.front - floor >= 150 ? (television.x + 6, floor + 78) : nil }
            if frame.isWide { return frame.front - floor >= 30 ? (television.midX - 60, floor + 8) : (max(0, television.x - 44), floor - 70) }
            guard let column = frame.column, frame.front - column.maxY >= 12 else { return nil }
            return (column.midX - 22, column.maxY - 6)
        }
    }
}
