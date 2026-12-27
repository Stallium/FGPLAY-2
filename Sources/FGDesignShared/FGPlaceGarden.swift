import PlayerCore
import SwiftUI

/// Cherry trees by a temple: petals that never stop, a bamboo that fills and
/// tips over and, below, old stones and somebody in the hot spring.
struct FGGarden: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: hour.skyTop, bottom: hour.pick(0x435A4E, 0x54445A, 0x2A3454), buttonFace: hour.buttonFace,
            ground: hour.pick(.gardenStonesDay, .gardenStonesDusk, .gardenStonesNight), edge: hour.pick(.gardenEdgeDay, .gardenEdgeDusk, .gardenEdgeNight),
            shelf: hour == .night ? .gardenShelfNight : .gardenShelf, light: .gardenShade,
            name: 0xFFFFFF, time: 0xFFE3A0,
            sign: .init(board: .gardenBoard, text: 0x4A1F2A, count: 0x942020, shadow: 0xFFFFFF, chain: 0xD9C08E),
            besideSign: [.gardenFan, .gardenChime], lamp: .gardenLamp, atEnd: [.gardenChime, .gardenFan],
            trinkets: keepsakes, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .gardenAwning, inside: hour.pick(0x33463C, 0x3E3246, 0x1C2440), stripe: hour.pick(0x3B5046, 0x483A50, 0x242D4C),
                board: .gardenCounter, counter: .gardenCounter, name: 0xFFFFFF, time: 0xFFE9BE, shadow: 0x6B1D28
            ),
            pedestal: .gardenStand, boards: .gardenSide, outfit: .outfitGarden
        )
    }

    private static let keepsakes: [FGSprite] = [
        .gardenWisher, .gardenTeapot, .gardenBonsaiDay, .gardenMask, .gardenDango, .gardenDoll, .gardenCrane, .gardenDrum, .gardenKoi, .gardenUmbrella, .gardenBento,
    ]

    static let hasDepths = true

    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let spring = FGSprite.gardenSpring.size, x = (canvas.width - Int(spring.width)) / 2, bottom = min(canvas.height - 6, 110)
        let lantern = hour.pick(FGSprite.gardenLanternDay, .gardenLanternDusk, .gardenLanternNight), rocks = hour.pick(FGSprite.gardenBouldersDay, .gardenBouldersDusk, .gardenBouldersNight)
        canvas.glow(x: x + 75, y: bottom - 34, radius: 86, color: 0xA2E6E0, strength: hour.pick(0.18, 0.2, 0.26))
        for (sprite, left) in [(lantern, x - 40), (rocks, x + 164), (rocks, x - 112), (lantern, x + 234)] where left > -24 && left < canvas.width - 12 {
            let size = sprite.size
            if sprite == lantern { canvas.glow(x: left + 17, y: bottom - 42, radius: 38, color: 0xFFC766, strength: hour.pick(0.18, 0.26, 0.36)) }
            canvas.draw(sprite, x: left, y: bottom - Int(size.height))
        }
        canvas.draw(.gardenSpring, x: x, y: bottom - Int(spring.height))
    }

    private var floor: Int { frame.floor }
    /// The top of the fence.
    private var fence: Int { floor - (frame.isLow ? floor / 3 : frame.kind == .search ? 16 : 44) }

    // MARK: Where things go

    private var cherry: FGSprite { hour.pick(.gardenCherryDay, .gardenCherryDusk, .gardenCherryNight) }
    private var pagoda: FGSprite { hour.pick(.gardenPagodaDay, .gardenPagodaDusk, .gardenPagodaNight) }
    private var lantern: FGSprite { hour.pick(.gardenLanternDay, .gardenLanternDusk, .gardenLanternNight) }
    private var bridge: FGSprite { hour.pick(.gardenBridgeDay, .gardenBridgeDusk, .gardenBridgeNight) }
    private var bonsai: FGSprite { hour.pick(.gardenBonsaiDay, .gardenBonsaiDusk, .gardenBonsaiNight) }
    private var rocks: FGSprite { hour.pick(.gardenBouldersDay, .gardenBouldersDusk, .gardenBouldersNight) }

    /// The left of the big tree; its trunk is 104 columns in.
    private var tree: Int? {
        switch frame.kind {
        case .search: return nil
        case .backdrop: return frame.isLow ? nil : frame.width / 2 - 170
        case .page: return frame.width >= 300 ? frame.stage.map { $0.maxX - 116 } : frame.width - 92
        case .library, .launch:
            guard let television = frame.television else { return nil }
            if let gap = frame.gap { return (gap.lowerBound + gap.upperBound) / 2 - 104 }
            if frame.isShort, frame.kind == .library { return nil }
            if frame.isWide { return television.maxX - (isUnderTheName ? 62 : 108) }
            return frame.sides.right.count >= 60 ? television.maxX - 62 : frame.width - 104
        }
    }

    /// The words are so close to the set that only the wall under the name is free.
    private var isUnderTheName: Bool {
        guard frame.isWide, frame.gap == nil, let title = frame.title, let television = frame.television else { return false }
        return television.y + 17 - title.maxY >= 44
    }

    /// The temple, always behind something.
    private var temple: (x: Int, y: Int)? {
        let size = pagoda.size, width = Int(size.width), y = fence + 10 - Int(size.height)
        switch frame.kind {
        case .search: return nil
        case .backdrop: return frame.isLow ? nil : (frame.width / 2 + 22, y)
        case .page: return frame.stage.map { (max(2, $0.x - 6), min(y, max(frame.sky + 4, $0.y - 62))) }
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return nil }
            if frame.isWide {
                if frame.title == nil { return (television.x + 10, max(2, min(y, television.y - 34))) }
                if isUnderTheName, let title = frame.title { return (television.x + 58, title.maxY + 3) }
                if let column = frame.column, frame.width - column.maxX >= 40 { return (frame.width - width + 14, y) }
                return nil
            }
            // Its last roofs, between the header and the set.
            return (television.x + 2, max(frame.sky + frame.header - 4, min(y, television.y - 48)))
        }
    }

    /// Between the temple and the tree, when both are in sight.
    private var orb: (x: Int, y: Int) {
        if frame.gap != nil, !frame.isShort, let television = frame.television {
            guard let title = frame.title else { return (television.x + 108, 6) }
            if let column = frame.column, column.x - title.maxX >= 100 { return (title.maxX + 14, max(4, title.y - 2)) }
        }
        return (frame.isWide || !frame.isLivingRoom ? frame.sun.x : frame.width - 96, max(2, frame.isLivingRoom && !frame.isWide ? frame.sky + frame.header - 4 : 0, min(frame.sun.y, fence - 120)))
    }

    private var standing: [FGStanding] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            return [.init(sprite: lantern, x: stage.x >= 34 ? stage.x - 36 : -16, depth: 2)]
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            var things = [FGStanding(sprite: lantern, x: middle - 22, depth: 8), .init(sprite: bridge, x: middle - 20, depth: 66), .init(sprite: rocks, x: middle + 54, depth: 14)]
            if middle >= 170 { things += [.init(sprite: lantern, x: middle + 128, depth: 10), .init(sprite: rocks, x: middle - 176, depth: 40)] }
            return things
        case .library, .launch:
            guard let television = frame.television else { return [] }
            let sides = frame.sides
            guard frame.isWide || television.x >= 40 else { return [.init(sprite: lantern, x: television.x - 26, depth: 4)] }
            var things = frame.row([lantern, bridge, rocks], in: sides.left, fromRight: true, air: 5, depths: [4, 10, 6])
            if things.isEmpty { things.append(.init(sprite: lantern, x: television.x - 28, depth: 2)) }
            if let column = frame.column, let depth = frame.corner(for: 54) {
                things.append(.init(sprite: bridge, x: column.x + 20, depth: depth - 2))
                if column.width >= 250 { things.append(.init(sprite: bonsai, x: column.x + 152, depth: depth - 3)) }
            }
            let right = frame.isWide ? sides.right : min(sides.right.upperBound, sides.right.lowerBound + 60)..<sides.right.upperBound
            things += frame.row([lantern, rocks, bridge, lantern], in: right, fromRight: false, air: 5, depths: [4, 8, 6])
            return things
        }
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.sky(hour.sky, to: fence - (frame.kind == .search ? 0 : 14))
        if hour == .night { canvas.stars(to: max(20, fence - 80), seed: 23, apart: 240) }
        let place = orb
        if frame.kind != .search, !frame.isShort || frame.kind == .launch { canvas.draw(.orb(hour), x: place.x, y: place.y) }
        canvas.clouds(hour, from: max(4, frame.sky / 2), to: fence - 78, seed: 35, taken: [place.x..<place.x + 31])
        let far = hour.pick(FGSprite.gardenFarDay, .gardenFarDusk, .gardenFarNight)
        // The mountain where it can be seen, whatever the width.
        var left = mountain % 256
        if left > 0 { left -= 256 }
        for x in stride(from: left, to: frame.width, by: 256) { canvas.draw(far, x: x, y: fence + 6 - Int(far.size.height)) }
        if let temple {
            if hour != .day { canvas.glow(x: temple.x + 46, y: temple.y + 70, radius: 70, color: 0xFFC766, strength: hour.pick(0, 0.12, 0.24)) }
            canvas.draw(pagoda, x: temple.x, y: temple.y)
        }
        let canes = hour.pick(FGSprite.gardenFenceDay, .gardenFenceDusk, .gardenFenceNight), hedge = hour.pick(FGSprite.gardenHedgeDay, .gardenHedgeDusk, .gardenHedgeNight)
        canvas.tile(canes, y: fence, height: Int(canes.size.height))
        canvas.tile(hour.pick(.gardenPatioDay, .gardenPatioDusk, .gardenPatioNight), y: frame.kind == .search || frame.isLow ? fence + 18 : floor)
        if frame.kind != .search, !frame.isLow {
            canvas.tile(hedge, y: floor - 16, height: Int(hedge.size.height))
            for row in 0..<3 { canvas.rect(0, floor + 2 + row, frame.width, 1, 0x1D1230, alpha: 0.3 - 0.1 * CGFloat(row)) }
        }
        if let tree {
            canvas.shade(x: tree + 76, y: floor + 1, width: 52)
            canvas.draw(cherry, x: tree, y: floor + 5 - Int(cherry.size.height))
        }
        for thing in standing where thing.sprite == lantern && hour != .day {
            canvas.glow(x: thing.x + 17, y: floor + thing.depth - 42, radius: 40, color: 0xFFC766, strength: hour.pick(0, 0.26, 0.42))
        }
        canvas.stand(standing, floor: floor)
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        guard let television = frame.television, let step else { return }
        canvas.shade(x: step.x + 4, y: television.maxY + 6, width: Int(step.sprite.size.width) - 4, alpha: 0.36)
        canvas.draw(step.sprite, x: step.x, y: step.y)
        canvas.stand(frame.clutter([.gardenDango, .gardenTeapot, .gardenCrane]), floor: floor)
    }

    /// The left of the drawing of the mountain, whose top is 96 columns in.
    private var mountain: Int {
        switch frame.kind {
        case .search: 20
        case .backdrop: frame.width / 2 - 100
        case .page: (frame.stage?.maxX ?? frame.width / 2) - 130
        case .library, .launch: frame.isWide ? (frame.column?.x ?? 0) - 130 : frame.width / 2 - 90
        }
    }

    private var step: (sprite: FGSprite, x: Int, y: Int)? {
        hour == .night ? frame.platform(.gardenStepSmallNight, .gardenStepMediumNight, .gardenStepLargeNight) : frame.platform(.gardenStepSmall, .gardenStepMedium, .gardenStepLarge)
    }

    // MARK: What moves

    var ornaments: [FGOrnament] {
        guard frame.kind != .backdrop, frame.kind != .search else { return [] }
        var all: [FGOrnament] = []
        if let tree {
            let fall: [FGSprite] = [.gardenPetals1, .gardenPetals2, .gardenPetals3, .gardenPetals4, .gardenPetals5, .gardenPetals6]
            let top = floor + 5 - Int(cherry.size.height)
            all.append(FGOrnament(id: "petals", x: tree + (frame.isWide || frame.width >= 300 ? 52 : 24), y: top + 84, steps: fall.map { .init(sprite: $0, seconds: 0.4) }))
            if let perch { all.append(FGOrnament(id: "bird", x: perch.x, y: perch.y, steps: Self.busy)) }
        }
        if let column = frame.column, let depth = frame.corner(for: 54) {
            let drops = hour.pick([FGSprite.gardenSpout1Day, .gardenSpout2Day, .gardenSpout3Day], [.gardenSpout1Dusk, .gardenSpout2Dusk, .gardenSpout3Dusk], [.gardenSpout1Night, .gardenSpout2Night, .gardenSpout3Night])
            all.append(FGOrnament(id: "spout", x: column.maxX - 72, y: floor + depth - Int(drops[0].size.height), steps: [
                .init(sprite: drops[0], seconds: 3.6), .init(sprite: drops[1], seconds: 0.5), .init(sprite: drops[2], seconds: 1.1), .init(sprite: drops[1], seconds: 0.2),
            ]))
        }
        return all
    }

    /// On the fence, where there is room for somebody so small.
    private var perch: (x: Int, y: Int)? {
        let y = fence - 14
        switch frame.kind {
        case .search, .backdrop: return nil
        case .page: return frame.stage.map { ($0.maxX - 74, y) }
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return nil }
            if let gap = frame.gap { return (gap.upperBound - 26, y) }
            return frame.isWide ? nil : (television.maxX + 1, y)
        }
    }

    private static let busy: [FGOrnament.Step] = [
        .init(sprite: .gardenBird1, seconds: 1.8), .init(sprite: .gardenBird2, seconds: 0.2), .init(sprite: .gardenBird1, seconds: 0.8), .init(sprite: .gardenBird3, seconds: 0.25), .init(sprite: .gardenBird1, seconds: 0.2),
        .init(sprite: .gardenBird3, seconds: 0.25), .init(sprite: .gardenBird1, seconds: 2.6), .init(sprite: .gardenBird2, y: -2, seconds: 0.15), .init(sprite: .gardenBird1, seconds: 1.2),
    ]
}
