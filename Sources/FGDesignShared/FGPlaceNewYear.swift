import PlayerCore
import SwiftUI

/// The last night of the year inside a clock tower, behind its great face:
/// two minutes to go, wheels that tick, fireworks through the glass and,
/// below, the machinery where a cuckoo sleeps with its hat on.
struct FGNewYear: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: hour.pick(0x3B5794, 0x40467F, 0x2D3072), bottom: hour.pick(0x36406F, 0x3A3562, 0x212450), buttonFace: hour.buttonFace,
            ground: hour.pick(.towerUnderDay, .towerUnderDusk, .towerUnderNight), edge: hour.pick(.towerEdgeDay, .towerEdgeDusk, .towerEdgeNight),
            shelf: hour == .night ? .towerShelfNight : .towerShelf, light: .towerShade,
            name: 0xFFFFFF, time: 0xFFD98A,
            sign: .init(board: .towerBoard, text: 0xFFF6DF, count: 0xFFE08A, shadow: 0x1A2648, chain: 0xE0A336),
            besideSign: [.towerCog, .towerMask], lamp: .towerLamp, atEnd: [.towerPocket, .towerCog],
            trinkets: leftovers, finale: 2 * 64 * fgPixel,
            stall: .init(
                awning: .towerAwning, inside: hour.pick(0x42203A, 0x3C1D38, 0x261536), stripe: hour.pick(0x4F2845, 0x482442, 0x2F1B40),
                board: .towerBoard, counter: .towerCounter, name: 0xFFFFFF, time: 0xFFE08A, shadow: 0x1A2648
            ),
            pedestal: .towerBox, boards: .towerSide, outfit: .outfitNewYear
        )
    }

    private static let leftovers: [FGSprite] = [
        .towerGrapes, .towerHatCoral, .towerAlarm, .towerMask, .towerBall, .towerFirstDay, .towerBlower, .towerHourglass, .towerTopHat, .towerSparklers,
        .towerHatBlue, .towerPocket, .towerRattle, .towerCog,
    ]

    static let hasDepths = true

    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let house = FGSprite.towerCuckoo.size, x = (canvas.width - Int(house.width)) / 2, bottom = min(canvas.height - 6, 118)
        let isNight = hour == .night
        canvas.glow(x: canvas.width / 2, y: bottom - 62, radius: 90, color: 0xFFD98A, strength: hour.pick(0.18, 0.2, 0.26))
        for (sprite, left) in [
            (isNight ? FGSprite.towerGramophoneNight : .towerGramophone, x - 84), (isNight ? .towerTableNight : .towerTable, x + Int(house.width) + 14),
        ] where left > -14 && left < canvas.width - 14 {
            canvas.draw(sprite, x: left, y: bottom - Int(sprite.size.height))
        }
        canvas.draw(.towerCuckoo, x: x, y: bottom - Int(house.height))
    }

    private var floor: Int { frame.floor }
    private var isNight: Bool { hour == .night }

    // MARK: The face

    /// The top of what is seen of the television.
    private var set: Int? { frame.television.map { $0.y + 17 } }

    /// The great face: its twelve is always over the set, if there is wall.
    private var face: (sprite: FGSprite, x: Int, top: Int, radius: Int)? {
        let small = (hour.pick(FGSprite.towerFaceDay, .towerFaceDusk, .towerFaceNight), 108), large = (hour.pick(FGSprite.towerFaceLargeDay, .towerFaceLargeDusk, .towerFaceLargeNight), 134)
        func at(_ middle: Int, _ top: Int, _ face: (FGSprite, Int)) -> (FGSprite, Int, Int, Int) { (face.0, middle - face.1, top, face.1) }
        switch frame.kind {
        case .search: return nil
        case .backdrop:
            guard !frame.isLow else { return at(frame.width * 3 / 5, 6, small) }
            let chosen = frame.width >= 300 ? large : small
            return at(frame.width / 2, max(12, floor - chosen.1 * 7 / 4), chosen)
        case .page:
            guard let stage = frame.stage else { return nil }
            // Over the hero, whose words cover the hands.
            return at(min(stage.maxX - 28, frame.width - 40), max(frame.sky + frame.header + 3, stage.y - 24), small)
        case .library, .launch:
            guard let television = frame.television, let set else { return nil }
            if frame.isShort { return at(television.midX, -30, small) }
            let limit = frame.sky + (frame.isWide ? 2 : frame.header + (frame.kind == .launch ? 4 : 0)), chosen = television.width >= 200 ? large : small
            if frame.isWide, let title = frame.title, let column = frame.column, title.maxX > television.midX - 30, title.maxY > limit {
                // Between the name and the words, where the twelve is seen.
                return at(max(television.midX, (title.maxX + column.x) / 2), limit, small)
            }
            return at(television.midX, max(limit, set - 46), chosen)
        }
    }

    // MARK: What stands and hangs

    private var balloons: FGSprite { isNight ? .towerBalloonsNight : .towerBalloons }
    private var table: FGSprite { isNight ? .towerTableNight : .towerTable }
    private var gramophone: FGSprite { isNight ? .towerGramophoneNight : .towerGramophone }
    private var mirror: FGSprite { isNight ? .towerMirrorNight : .towerMirror }
    private var bell: FGSprite { isNight ? .towerBellNight : .towerBell }

    /// The wheels of the wall: the big one is 75 across and the small one 51.
    private var wheels: [(isBig: Bool, x: Int, y: Int)] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage, frame.width >= 300 else { return [] }
            return [(true, stage.x - 34, stage.y - 46), (false, stage.x + 32, stage.y - 60)]
        case .backdrop:
            guard !frame.isLow, let face else { return [] }
            let left = face.x - 34, right = face.x + 2 * face.radius - 12
            return [(true, left, face.top - 6), (false, right, face.top + 4)] + (frame.width >= 300 ? [(false, left - 46, face.top + 34), (true, right + 34, face.top + 44)] : [])
        case .library, .launch:
            guard let set, let television = frame.television else { return [] }
            let sides = frame.sides
            if frame.isShort { return sides.right.count >= 30 ? [(true, frame.width - 40, 60)] : [] }
            var all: [(Bool, Int, Int)] = []
            if frame.isWide {
                if sides.left.count >= 126 { all += [(true, sides.left.upperBound - 84, set + 4), (false, sides.left.upperBound - 128, set + 34)] } else { all.append((false, sides.left.upperBound - 54, set + 22)) }
                if sides.right.count >= 130 { all += [(true, sides.right.lowerBound + 12, set + 26), (false, sides.right.lowerBound + 78, set + 8)] }
                return all
            }
            let ceiling = frame.sky + frame.header
            guard set - ceiling >= 40 else { return [] }
            // The corners the face leaves.
            let y = max(ceiling + 3, set - 52), reach = television.midX
            all.append((false, reach >= 150 ? television.x - 62 : -14, y + 2))
            all.append((true, reach >= 150 ? television.maxX + 6 : frame.width - 44, y - 1))
            if sides.left.count >= 126 { all.append((true, television.x - 124, y + 24)) }
            if sides.right.count >= 126 { all.append((false, television.maxX + 74, y + 32)) }
            return all
        }
    }

    /// Where the pendulum hangs from the ceiling, if there is wall for it.
    private var pendulum: (x: Int, y: Int)? {
        guard frame.isLivingRoom, let gap = frame.gap, gap.count >= 62 else { return nil }
        return ((gap.lowerBound + gap.upperBound) / 2 - 40, frame.sky - 6)
    }

    private var hangings: [(sprite: FGSprite, x: Int, y: Int)] {
        switch frame.kind {
        case .search, .page: return []
        case .backdrop:
            guard !frame.isLow, frame.width >= 560 else { return [] }
            return [(mirror, frame.width / 2 - 270, 0), (bell, frame.width / 2 + 208, 0)]
        case .library, .launch:
            guard frame.isWide, !frame.isShort else { return [] }
            let sides = frame.sides
            var all: [(FGSprite, Int, Int)] = []
            if sides.right.count >= 90 { all.append((bell, sides.right.upperBound - 82, 0)) }
            if sides.left.count >= 90 { all.append((mirror, sides.left.lowerBound + 12, 0)) }
            return all
        }
    }

    private var furniture: [FGStanding] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            return frame.width >= 300 ? [.init(sprite: .towerHatCoral, x: stage.x - 8, depth: 12), .init(sprite: .towerFirstDay, x: stage.x + 122, depth: 8)] : []
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            var things: [FGStanding] = [.init(sprite: table, x: middle - 55, depth: 26)]
            things.append(.init(sprite: balloons, x: min(frame.width - 58, middle + 62), depth: 10))
            if middle >= 130 { things.append(.init(sprite: gramophone, x: middle - 134, depth: 12)) }
            return things
        case .library, .launch:
            guard let television = frame.television else { return [] }
            let sides = frame.sides
            if frame.isShort { return sides.left.count >= 30 ? [.init(sprite: balloons, x: sides.left.upperBound - 46, depth: 4)] : [] }
            if !frame.isWide, television.x < 40 { return [.init(sprite: balloons, x: min(frame.width - 40, television.maxX - 34), depth: 3)] }
            var things = frame.row([balloons, gramophone, table], in: sides.left, fromRight: true, air: 6, depths: [5, 8, 14])
            if let gap = frame.gap { things.append(.init(sprite: balloons, x: gap.upperBound - 62, depth: 6)) }
            if let column = frame.column, let depth = frame.corner(for: 60) {
                things.append(.init(sprite: table, x: column.maxX - 116, depth: depth))
                if column.width >= 200, floor + depth - 74 >= column.maxY - 3 { things.append(.init(sprite: gramophone, x: column.x + 18, depth: depth - 4)) }
            }
            things += frame.row([gramophone, balloons, table], in: sides.right, fromRight: false, air: 6, depths: [8, 5, 14])
            return things
        }
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.tile(hour.pick(.towerWallDay, .towerWallDusk, .towerWallNight), y: 0, height: floor)
        if let face {
            canvas.glow(x: face.x + face.radius, y: face.top + face.radius, radius: face.radius + 34, color: hour.pick(0xE6FFF6, 0xFFB48A, 0xFFD98A), strength: hour.pick(0.2, 0.3, 0.3))
            canvas.draw(face.sprite, x: face.x, y: face.top)
        }
        for row in 0..<max(0, min(36, floor / 3)) where frame.kind != .search {
            canvas.rect(0, row, frame.width, 1, 0x0E1034, alpha: 0.4 * CGFloat(36 - row) / 36)
        }
        let foot = hour.pick(FGSprite.towerFootDay, .towerFootDusk, .towerFootNight), height = min(floor, Int(foot.size.height))
        canvas.tile(foot, y: floor - height, height: height)
        canvas.tile(hour.pick(.towerFloorDay, .towerFloorDusk, .towerFloorNight), y: floor)
        for row in 0..<3 { canvas.rect(0, floor + row, frame.width, 1, 0x1A1740, alpha: 0.3 - 0.1 * CGFloat(row)) }
        for piece in hangings { canvas.draw(piece.sprite, x: piece.x, y: piece.y) }
        if frame.kind == .backdrop { for wheel in wheels { canvas.draw(wheel.isBig ? .towerBigWheel1 : .towerWheel1, x: wheel.x, y: wheel.y) } }
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        canvas.stand(furniture, floor: floor)
        guard let television = frame.television, let stage else { return }
        canvas.shade(x: stage.x + 4, y: television.maxY + 13, width: Int(stage.sprite.size.width) - 4, alpha: 0.34)
        canvas.draw(stage.sprite, x: stage.x, y: stage.y)
        canvas.stand(frame.clutter([.towerHatCoral, .towerGrapes, .towerHatBlue]), floor: floor)
    }

    private var stage: (sprite: FGSprite, x: Int, y: Int)? {
        isNight ? frame.platform(.towerStageSmallNight, .towerStageMediumNight, .towerStageLargeNight) : frame.platform(.towerStageSmall, .towerStageMedium, .towerStageLarge)
    }

    // MARK: What moves

    var ornaments: [FGOrnament] {
        guard frame.kind != .backdrop, frame.kind != .search else { return [] }
        var all: [FGOrnament] = []
        if hour != .day { all += fireworks }
        let small: [FGSprite] = [.towerWheel1, .towerWheel2, .towerWheel3, .towerWheel4]
        let big: [FGSprite] = [.towerBigWheel6, .towerBigWheel5, .towerBigWheel4, .towerBigWheel3, .towerBigWheel2, .towerBigWheel1]
        for (index, wheel) in wheels.enumerated() {
            // Tick, and the other way round, tock.
            all.append(FGOrnament(id: "wheel\(index)", x: wheel.x, y: wheel.y, steps: (wheel.isBig ? big : small).map { .init(sprite: $0, seconds: 0.5) }))
        }
        if let pendulum {
            let swing: [(FGSprite, Double)] = [
                (.towerPendulum1, 0.3), (.towerPendulum2, 0.14), (.towerPendulum3, 0.12), (.towerPendulum4, 0.14),
                (.towerPendulum5, 0.3), (.towerPendulum4, 0.14), (.towerPendulum3, 0.12), (.towerPendulum2, 0.14),
            ]
            all.append(FGOrnament(id: "pendulum", x: pendulum.x, y: pendulum.y, steps: swing.map { .init(sprite: $0.0, seconds: $0.1) }, still: 2))
        }
        for piece in hangings where piece.sprite == mirror {
            all.append(FGOrnament(id: "shine", x: piece.x, y: piece.y + 27, steps: [.towerShine1, .towerShine2, .towerShine3].map { .init(sprite: $0, seconds: 0.7) }))
        }
        return all
    }

    /// Behind the glass, and never two at once.
    private var fireworks: [FGOrnament] {
        guard let face, !frame.isShort else { return [] }
        let kinds: [[FGSprite]] = [
            [.towerFireGold1, .towerFireGold2, .towerFireGold3, .towerFireGold4, .towerFireGold5],
            [.towerFireRose1, .towerFireRose2, .towerFireRose3, .towerFireRose4, .towerFireRose5],
            [.towerFireMint1, .towerFireMint2, .towerFireMint3, .towerFireMint4, .towerFireMint5],
        ]
        let middle = face.x + face.radius, places = [(-36, 40), (35, 39), (54, 70)]
        return kinds.enumerated().map { index, frames in
            let steps: [FGOrnament.Step] = [
                .init(sprite: nil, seconds: 1.4 + Double(index) * 1.5), .init(sprite: frames[0], y: 12, seconds: 0.14), .init(sprite: frames[0], seconds: 0.14),
                .init(sprite: frames[1], seconds: 0.1), .init(sprite: frames[2], seconds: 0.14), .init(sprite: frames[3], seconds: 0.22), .init(sprite: frames[4], y: 2, seconds: 0.4),
                .init(sprite: nil, seconds: 5.4 - Double(index) * 1.5),
            ]
            return FGOrnament(id: "firework\(index)", x: middle + places[index].0 - 23, y: face.top + places[index].1 - 23, steps: steps, still: 0)
        }
    }
}
