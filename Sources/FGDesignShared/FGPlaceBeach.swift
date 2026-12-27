import PlayerCore
import SwiftUI

/// The beach of the valley's lake, or of the sea nobody has seen the end of:
/// palm trees, a lighthouse and, below, wet sand with a treasure in it.
struct FGBeach: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: hour.skyTop, bottom: hour.pick(0x7B5A3E, 0x6C4844, 0x42365A), buttonFace: hour.buttonFace, tuft: hour == .night ? .beachTuftNight : .beachTuft,
            ground: hour.pick(.beachWetDay, .beachWetDusk, .beachWetNight), edge: hour.pick(.beachEdgeDay, .beachEdgeDusk, .beachEdgeNight), isMirrored: true,
            shelf: hour == .night ? .beachShelfNight : .beachShelf, light: .beachShade,
            name: 0xFFF6DF, time: 0xF6D59A,
            sign: .init(board: .beachBoard, text: 0xFFFFFF, count: 0xFFE9A8, shadow: 0x1C5260, chain: 0xF1DBB4),
            besideSign: [.beachStarBig, .beachScallop], lamp: .beachFloat, atEnd: [.beachStar, .beachConch],
            trinkets: finds, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .beachAwning, inside: hour.pick(0x2A6C76, 0x3E4468, 0x232B52), stripe: hour.pick(0x317A84, 0x484E74, 0x2A3460),
                board: .beachBoard, counter: .beachCounter, name: 0xFFFFFF, time: 0xFFE9A8, shadow: 0x1C5260
            ),
            pedestal: .beachCrate, boards: .beachBoards, outfit: .outfitBeach
        )
    }

    private static let finds: [FGSprite] = [
        .beachConch, .beachMessage, .beachBuoy, .beachStarBig, .beachCoconut, .beachGoggles, .beachScallop, .beachLighthouse, .beachRing,
        .beachShades, .beachShip, .beachStar, .beachAnchor, .beachBucket, .beachBall,
    ]

    static let hasDepths = true

    /// The chest, deeper than the last game.
    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let chest = FGSprite.beachTreasure.size, x = (canvas.width - Int(chest.width)) / 2, bottom = min(canvas.height - 14, 96)
        canvas.glow(x: x + 39, y: bottom - 34, radius: 62, color: 0xFFC02E, strength: 0.34)
        canvas.draw(.beachTreasure, x: x, y: bottom - Int(chest.height))
        canvas.draw(.beachAnchor, x: max(8, x - 62), y: bottom - 30)
        canvas.draw(.beachMessage, x: min(canvas.width - 46, x + 100), y: bottom - 48)
        for (index, left) in [x - 24, x + 90, x + 118, x - 80].enumerated() where left > 4 && left < canvas.width - 20 {
            canvas.draw([FGSprite.beachStar, .beachScallop, .beachStarBig, .beachScallop][index], x: left, y: bottom - 12 - (index % 2) * 34)
        }
    }

    private var floor: Int { frame.floor }
    private var horizon: Int { frame.horizon }
    /// Where the last wave ends.
    private var shore: Int { max(horizon + 14, floor - (frame.isLow || frame.kind == .search ? 6 : 24)) }

    // MARK: Where things go

    private var tall: FGSprite { hour.pick(.beachPalmTallDay, .beachPalmTallDusk, .beachPalmTallNight) }
    private var small: FGSprite { hour.pick(.beachPalmSmallDay, .beachPalmSmallDusk, .beachPalmSmallNight) }
    private var castle: FGSprite { hour.pick(.beachCastleDay, .beachCastleDusk, .beachCastleNight) }
    private var parasol: FGSprite { hour.pick(.beachParasolDay, .beachParasolDusk, .beachParasolNight) }
    private var surf: FGSprite { hour.pick(.beachSurfDay, .beachSurfDusk, .beachSurfNight) }
    private var chair: FGSprite { hour.pick(.beachChairDay, .beachChairDusk, .beachChairNight) }

    private var standing: [FGStanding] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            return [.init(sprite: small, x: frame.width - 62, depth: 2), .init(sprite: tall, x: stage.x >= 26 ? stage.x - 62 : -28, depth: stage.x >= 26 ? 4 : -4)]
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            var things = [FGStanding(sprite: tall, x: middle - 122, depth: 8), .init(sprite: parasol, x: middle - 32, depth: 34), .init(sprite: castle, x: middle + 30, depth: 74), .init(sprite: small, x: middle + 34, depth: 4)]
            if middle >= 170 { things += [.init(sprite: surf, x: middle - 180, depth: 16), .init(sprite: tall, x: middle + 150, depth: 10), .init(sprite: chair, x: middle - 96, depth: 48)] }
            return things
        case .library, .launch:
            guard let television = frame.television else { return [] }
            let sides = frame.sides
            guard frame.isWide || television.x >= 40 else {
                // Only a trunk fits beside the set; its leaves hang over it.
                return [.init(sprite: tall, x: -24, depth: 0), .init(sprite: surf, x: frame.width - 26, depth: 3)]
            }
            var things = frame.row([surf, tall, castle, chair, small, parasol, tall], in: sides.left, fromRight: true, air: 3, depths: [6, 2, 14, 10, 0])
            if things.isEmpty { things.append(.init(sprite: tall, x: television.x - 58, depth: 0)) }
            if let gap = frame.gap {
                let middle = (gap.lowerBound + gap.upperBound) / 2
                things.append(.init(sprite: small, x: middle - 52, depth: 0))
                if gap.count >= 70 { things.append(.init(sprite: castle, x: middle - 32, depth: 12)) }
            }
            if let column = frame.column, let depth = frame.corner(for: 74), frame.isWide {
                things.append(.init(sprite: parasol, x: column.x + column.width / 2 - 70, depth: depth))
                if column.width >= 180 { things.append(.init(sprite: chair, x: column.x + column.width / 2 + 24, depth: depth - 2)) }
            }
            let right = frame.row([small, parasol, tall, castle, surf], in: sides.right, fromRight: false, air: 3, depths: [2, 12, 0, 16])
            things += right
            if right.isEmpty, !frame.isShort, frame.gap == nil { things.append(.init(sprite: small, x: sides.right.lowerBound - 18, depth: 0)) }
            return things
        }
    }

    private var island: (x: Int, y: Int)? {
        let sprite = FGSprite.beachIslandDay.size, y = horizon - Int(sprite.height) + 2
        switch frame.kind {
        case .search: return nil
        case .backdrop: return frame.isLow ? nil : (frame.width / 2 - 84, y)
        case .page: return frame.stage.map { ($0.x + 100, y) }
        case .library, .launch:
            // Never behind the header, nor only its top over the set.
            guard let television = frame.television, !frame.isShort, y >= frame.sky + frame.header - 2 else { return nil }
            if let gap = frame.gap { return (gap.lowerBound + 2, y) }
            if frame.hidesHorizon { return !frame.isWide && frame.sides.right.count >= 80 ? (television.maxX + 6, y) : nil }
            return (television.x + 34, y)
        }
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.sky(hour.sky, to: horizon + 4)
        if hour == .night { canvas.stars(to: horizon * 4 / 5, seed: 31) }
        canvas.draw(.orb(hour), x: frame.sun.x, y: frame.sun.y)
        let isRoom = frame.isLivingRoom && !frame.isWide, top = isRoom ? frame.sky + frame.header + 3 : max(4, frame.sky / 2)
        canvas.clouds(hour, from: top, to: horizon - 5, seed: 12, taken: [frame.sun.x..<frame.sun.x + 31])
        if let island { canvas.draw(hour.pick(.beachIslandDay, .beachIslandDusk, .beachIslandNight), x: island.x, y: island.y) }
        canvas.tile(hour.pick(.beachSeaDay, .beachSeaDusk, .beachSeaNight), y: horizon, height: max(1, shore - horizon))
        canvas.glitter(x: frame.sun.x + 15, from: horizon, to: shore - 6, color: hour.pick(0xFFFBE6, 0xFFE3A0, 0xD9DCEB), seed: 5)
        let shallows = hour.pick(FGSprite.beachShallowsDay, .beachShallowsDusk, .beachShallowsNight), depth = min(Int(shallows.size.height), shore - horizon)
        canvas.tile(shallows, y: shore - depth, height: depth)
        canvas.tile(hour.pick(.beachSandDay, .beachSandDusk, .beachSandNight), y: shore)
        canvas.tile(Self.foam(hour)[1], y: shore, height: 15)
    }

    static let hasFront = true

    func paintFront(on canvas: FGPixelCanvas) {
        canvas.stand(standing, floor: floor)
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        guard let television = frame.television, let raft else { return }
        canvas.shade(x: raft.x + 4, y: television.maxY + 6, width: Int(raft.sprite.size.width) - 4, alpha: 0.36)
        canvas.draw(raft.sprite, x: raft.x, y: raft.y)
        canvas.stand(frame.clutter([.beachStarBig, .beachBucket, .beachBall]), floor: floor)
    }

    private var raft: (sprite: FGSprite, x: Int, y: Int)? {
        hour == .night ? frame.platform(.beachRaftSmallNight, .beachRaftMediumNight, .beachRaftLargeNight) : frame.platform(.beachRaftSmall, .beachRaftMedium, .beachRaftLarge)
    }

    // MARK: What moves

    private static func foam(_ hour: AppLandscape) -> [FGSprite] {
        hour.pick(
            [.beachFoam1Day, .beachFoam2Day, .beachFoam3Day], [.beachFoam1Dusk, .beachFoam2Dusk, .beachFoam3Dusk],
            [.beachFoam1Night, .beachFoam2Night, .beachFoam3Night]
        )
    }

    var ornaments: [FGOrnament] {
        guard frame.kind != .backdrop else { return [] }
        let foam = Self.foam(hour)
        // It comes in quickly and goes away without hurry.
        var all = [FGOrnament(id: "foam", x: 0, y: shore, steps: [
            .init(sprite: foam[1], seconds: 0.7), .init(sprite: foam[2], seconds: 1.5), .init(sprite: foam[1], seconds: 0.9), .init(sprite: foam[0], seconds: 1.3),
        ], width: frame.width)]
        guard frame.isLivingRoom, let television = frame.television else { return all }
        if let island, hour == .night {
            all.append(FGOrnament(id: "beam", x: island.x + 1, y: island.y - 2, steps: [
                .init(sprite: .beachBeam1, seconds: 0.7), .init(seconds: 0.5), .init(sprite: .beachBeam2, seconds: 0.7), .init(seconds: 1.6),
            ], still: 1))
        } else if !frame.isShort, horizon - frame.sky - frame.header >= 20 {
            // A gull that never decides where to land.
            let x = frame.isWide || frame.hidesHorizon ? television.maxX + 12 : television.x + 118, y = max(frame.sky + frame.header + 4, horizon - 34)
            all.append(FGOrnament(id: "gull", x: x, y: y, steps: [
                .init(sprite: .beachGull1, seconds: 0.35), .init(sprite: .beachGull2, y: 1, seconds: 0.35), .init(sprite: .beachGull1, x: 1, seconds: 0.35), .init(sprite: .beachGull2, x: 2, y: 1, seconds: 2.4),
                .init(sprite: .beachGull2, x: 3, y: 2, seconds: 1.8), .init(sprite: .beachGull1, x: 2, y: 1, seconds: 0.4), .init(sprite: .beachGull2, x: 1, seconds: 2.2),
            ]))
        }
        if let crab { all.append(crab) }
        return all
    }

    /// It goes for a walk sideways and always comes back.
    private var crab: FGOrnament? {
        guard let television = frame.television, !frame.isShort else { return nil }
        let front = frame.front - floor - 3, x: Int, depth: Int
        if frame.kind == .launch {
            guard front >= 150 else { return nil }
            (x, depth) = (television.midX - 40, 138)
        } else if frame.isWide {
            guard front >= 26 else { return nil }
            (x, depth) = (television.x + 34, min(front, 36))
        } else if let column = frame.column, frame.roomUnderButtons >= 12 {
            (x, depth) = (column.midX - 36, front)
        } else {
            return nil
        }
        var steps: [FGOrnament.Step] = [.init(sprite: .beachCrab1, seconds: 3.4)]
        for step in 1...9 { steps.append(.init(sprite: step % 2 == 0 ? .beachCrab1 : .beachCrab2, x: step * 4, seconds: 0.18)) }
        steps.append(.init(sprite: .beachCrab1, x: 36, seconds: 4.2))
        for step in 1...8 { steps.append(.init(sprite: step % 2 == 0 ? .beachCrab1 : .beachCrab2, x: 36 - step * 4, seconds: 0.18)) }
        return FGOrnament(id: "crab", x: x, y: floor + depth - 12, steps: steps, isInFront: true)
    }
}
