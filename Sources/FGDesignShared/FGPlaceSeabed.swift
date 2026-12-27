import PlayerCore
import SwiftUI

/// The bottom of the sea: a wreck with its lights still on, a whale that goes
/// by and, below, the reef where an octopus sleeps on what it has found.
struct FGSeabed: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: water(hour)[0], bottom: hour.pick(0x28516A, 0x47395F, 0x1B2F54), buttonFace: hour.buttonFace,
            ground: hour.pick(.seaReefDay, .seaReefDusk, .seaReefNight), edge: hour.pick(.seaEdgeDay, .seaEdgeDusk, .seaEdgeNight),
            shelf: hour == .night ? .seaShelfNight : .seaShelf, light: .seaShade,
            name: 0xFFFFFF, time: 0xFFE3A0,
            sign: .init(board: .seaBoard, text: 0xFFFFFF, count: 0xFFE3A0, shadow: 0x472824, chain: 0xD9C08E),
            besideSign: [.beachStarBig, .seaWheel], lamp: .seaLamp, atEnd: [.seaWheel, .beachAnchor],
            trinkets: finds, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .seaAwning, inside: hour.pick(0x1C3E54, 0x33294A, 0x12203C), stripe: hour.pick(0x24495F, 0x3D3256, 0x182A4A),
                board: .seaBoard, counter: .seaCounter, name: 0xFFFFFF, time: 0xFFE3A0, shadow: 0x472824
            ),
            pedestal: .seaStand, boards: .seaSide, outfit: .outfitSeabed
        )
    }

    private static func water(_ hour: AppLandscape) -> [UInt32] {
        hour.pick([0x6FD8D6, 0x43B8CB, 0x2B92B6, 0x20719E], [0xF0A583, 0xC27692, 0x855A97, 0x544A8C], [0x244A86, 0x1A3872, 0x13285C, 0x0E1C48])
    }

    private static let finds: [FGSprite] = [
        .seaAmphora, .seaPuffer, .seaFanDay, .seaGoblet, .seaHorse, .seaDiver, .beachConch, .seaSubmarine, .seaPlate, .seaPipesDay, .beachScallop, .beachMessage, .seaBrainDay,
    ]

    static let hasDepths = true

    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let octopus = FGSprite.seaOctopus.size, x = (canvas.width - Int(octopus.width)) / 2, bottom = min(canvas.height - 8, 108)
        canvas.glow(x: x + 72, y: bottom - 18, radius: 88, color: 0xFFD06B, strength: hour.pick(0.2, 0.24, 0.3))
        let weeds = hour.pick(FGSprite.seaWeeds2Day, .seaWeeds2Dusk, .seaWeeds2Night), coffer = hour == .night ? FGSprite.seaCofferNight : .seaCoffer
        let fan = hour.pick(FGSprite.seaFanDay, .seaFanDusk, .seaFanNight), pipes = hour.pick(FGSprite.seaPipesDay, .seaPipesDusk, .seaPipesNight)
        for (sprite, left) in [(weeds, x - 34), (coffer, x - 100), (fan, x - 146), (pipes, x + 152), (weeds, x + 186), (fan, x + 238)] where left > -20 && left < canvas.width - 14 {
            canvas.draw(sprite, x: left, y: bottom - Int(sprite.size.height))
        }
        canvas.draw(.seaOctopus, x: x, y: bottom - Int(octopus.height))
    }

    private var floor: Int { frame.floor }
    /// Where the sand begins.
    private var sand: Int { frame.isLow || frame.kind == .search ? floor - 6 : floor - 14 }

    // MARK: Where things go

    private var wreck: FGSprite { hour.pick(.seaWreckDay, .seaWreckDusk, .seaWreckNight) }
    private var rocks: FGSprite { hour.pick(.seaRocksDay, .seaRocksDusk, .seaRocksNight) }
    private var fan: FGSprite { hour.pick(.seaFanDay, .seaFanDusk, .seaFanNight) }
    private var pipes: FGSprite { hour.pick(.seaPipesDay, .seaPipesDusk, .seaPipesNight) }
    private var brain: FGSprite { hour.pick(.seaBrainDay, .seaBrainDusk, .seaBrainNight) }
    private var coffer: FGSprite { hour == .night ? .seaCofferNight : .seaCoffer }
    private var weeds: [FGSprite] {
        hour.pick([.seaWeeds1Day, .seaWeeds2Day, .seaWeeds3Day, .seaWeeds4Day], [.seaWeeds1Dusk, .seaWeeds2Dusk, .seaWeeds3Dusk, .seaWeeds4Dusk], [.seaWeeds1Night, .seaWeeds2Night, .seaWeeds3Night, .seaWeeds4Night])
    }

    /// The left of the ship; its mast is 90 columns in.
    private var ship: Int? {
        switch frame.kind {
        case .search: return nil
        case .backdrop: return frame.isLow ? nil : frame.width / 2 - 78
        case .page: return frame.stage.map { frame.width >= 300 ? $0.maxX - 124 : $0.maxX - 78 }
        case .library, .launch:
            guard let television = frame.television, !frame.isShort || frame.kind == .launch else { return nil }
            if let gap = frame.gap { return (gap.lowerBound + gap.upperBound) / 2 - 92 }
            if frame.isWide { return television.maxX - 70 }
            return frame.sides.right.count >= 110 ? television.maxX - 24 : nil
        }
    }

    /// Where a whale can be seen whole.
    private var whale: (x: Int, y: Int)? {
        let width = Int(FGSprite.seaWhaleDay.size.width), top = frame.sky + frame.header
        switch frame.kind {
        case .search: return nil
        case .backdrop: return frame.isLow ? (frame.width - width - 14, 12) : (max(6, frame.width / 2 - 170), max(16, floor - 150))
        case .page: return frame.stage.map { (max(4, $0.midX - width / 2), max(frame.sky + 6, $0.y - 58)) }
        case .library, .launch:
            guard let television = frame.television else { return nil }
            if frame.isShort { return frame.kind == .launch ? (6, 16) : nil }
            // With no water over the set, it comes out from behind it.
            if frame.kind == .launch, television.y < top + 24, television.x >= 48 { return (max(4, television.x - 74), television.y + 16) }
            guard frame.isWide else { return (television.x + 34, max(top - 2, min(top + 4, television.y - 34))) }
            if let title = frame.title, let column = frame.column, column.x - title.maxX >= 24 {
                // Beside the name, or under it when the search field is close.
                return column.x - title.maxX >= width + 40 ? (title.maxX + 12, max(8, title.y + 4)) : (title.maxX - 12, title.maxY - 4)
            }
            if frame.sides.left.count >= width + 4 { return (frame.sides.left.upperBound - width - 8, max(8, television.y + 4)) }
            return (television.midX - width / 2, max(8, television.y - 36))
        }
    }

    private var standing: [FGStanding] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            return [.init(sprite: brain, x: frame.width - 24, depth: 6)]
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            var things = [FGStanding(sprite: rocks, x: middle - 104, depth: 6), .init(sprite: fan, x: middle - 58, depth: 26), .init(sprite: coffer, x: middle + 26, depth: 50), .init(sprite: brain, x: middle - 84, depth: 74)]
            if middle >= 170 { things += [.init(sprite: pipes, x: middle + 124, depth: 12), .init(sprite: rocks, x: middle - 178, depth: 20), .init(sprite: fan, x: middle + 150, depth: 60)] }
            return things
        case .library, .launch:
            guard let television = frame.television else { return [] }
            let sides = frame.sides
            guard frame.isWide || television.x >= 40 else { return [.init(sprite: pipes, x: television.maxX - 12, depth: 5)] }
            var things = frame.row([rocks, pipes, fan], in: 0..<max(0, sides.left.upperBound - 34), fromRight: true, air: 4, depths: [4, 8, 2])
            if let gap = frame.gap { things.append(.init(sprite: brain, x: gap.lowerBound + 2, depth: 6)); if gap.count >= 60 { things.append(.init(sprite: fan, x: gap.upperBound - 34, depth: 2)) } }
            if let column = frame.column, let depth = frame.corner(for: 46) {
                things.append(.init(sprite: coffer, x: column.x + column.width / 2 - 30, depth: depth))
                things.append(.init(sprite: pipes, x: column.x + 34, depth: depth - 8))
            }
            things += frame.row([fan, rocks, pipes, brain], in: sides.right, fromRight: false, air: 4, depths: [4, 2, 8])
            return things
        }
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        let ink = Self.water(hour)
        canvas.sky(ink, to: max(8, sand))
        let far = hour.pick(FGSprite.seaFarDay, .seaFarDusk, .seaFarNight), near = hour.pick(FGSprite.seaNearDay, .seaNearDusk, .seaNearNight)
        let beams = hour.pick(FGSprite.seaRaysDay, .seaRaysDusk, .seaRaysNight)
        canvas.tile(beams, y: 0, height: min(sand, Int(beams.size.height)))
        if let whale { canvas.draw(hour.pick(.seaWhaleDay, .seaWhaleDusk, .seaWhaleNight), x: whale.x, y: whale.y) }
        let tall = Int(far.size.height)
        canvas.tile(far, y: sand - tall + 8, height: tall)
        canvas.tile(near, y: sand - tall + 24, height: tall)
        plankton(on: canvas)
        if let ship {
            let size = wreck.size, y = sand + 8 - Int(size.height)
            if hour != .day { canvas.glow(x: ship + 152, y: y + 94, radius: 34, color: 0xF7C95C, strength: hour.pick(0, 0.2, 0.36)) }
            canvas.draw(wreck, x: ship, y: y)
        }
        let rise = hour.pick(FGSprite.seaRiseDay, .seaRiseDusk, .seaRiseNight)
        canvas.tile(rise, y: sand - 6, height: Int(rise.size.height))
        canvas.tile(hour.pick(.seaBedDay, .seaBedDusk, .seaBedNight), y: sand + 16)
        if frame.isLow { return }
        canvas.stand(standing, floor: floor)
        if frame.kind == .backdrop { canvas.stand(weeds[0], x: frame.width / 2 + 78, floor: floor, depth: 8) }
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        guard let television = frame.television, let rock else { return }
        canvas.shade(x: rock.x + 4, y: television.maxY + 6, width: Int(rock.sprite.size.width) - 4, alpha: 0.36)
        canvas.draw(rock.sprite, x: rock.x, y: rock.y)
        canvas.stand(frame.clutter([.seaGoblet, .beachStarBig, .seaPlate]), floor: floor)
    }

    /// Specks that drift; some of them shine at night.
    private func plankton(on canvas: FGPixelCanvas) {
        var dice = FGDice(77)
        for index in 0..<(frame.width * max(0, sand) / 620) {
            let x = dice.roll(frame.width), y = dice.roll(max(1, sand - 6))
            if hour == .night, index % 3 == 0 {
                canvas.pixel(x, y, 0x9FF7E6)
            } else {
                canvas.rect(x, y, 1, 1, 0xE8FFF8, alpha: 0.4)
            }
        }
    }

    private var rock: (sprite: FGSprite, x: Int, y: Int)? {
        hour == .night ? frame.platform(.seaPodiumSmallNight, .seaPodiumMediumNight, .seaPodiumLargeNight) : frame.platform(.seaPodiumSmall, .seaPodiumMedium, .seaPodiumLarge)
    }

    // MARK: What moves

    var ornaments: [FGOrnament] {
        guard frame.kind != .backdrop, frame.kind != .search else { return [] }
        var all: [FGOrnament] = []
        let tall = Int(weeds[0].size.height), swaying = weeds.map { FGOrnament.Step(sprite: $0, seconds: 0.7) }
        if frame.kind == .page {
            guard let stage = frame.stage else { return [] }
            all.append(FGOrnament(id: "weeds", x: stage.x - (frame.width >= 300 ? 48 : 34), y: floor + 2 - tall, steps: swaying))
            if frame.width >= 300 { all.append(FGOrnament(id: "jelly", x: stage.maxX - 20, y: max(frame.sky + 30, stage.y - 40), steps: Self.floating)) }
            return all
        }
        guard let television = frame.television else { return [] }
        all.append(FGOrnament(id: "weeds", x: television.x - 36, y: floor + 6 - tall, steps: swaying))
        all.append(FGOrnament(id: "air", x: television.maxX + 1, y: floor - 84, steps: [
            .init(sprite: .seaAir1, seconds: 0.5), .init(sprite: .seaAir2, seconds: 0.5), .init(sprite: .seaAir3, seconds: 0.5),
        ]))
        if !frame.isShort, let shoal { all.append(shoal) }
        if frame.isWide, !frame.isShort, let gap = frame.gap, gap.count >= 60 {
            all.append(FGOrnament(id: "jelly", x: gap.upperBound - 34, y: television.y + 34, steps: Self.floating))
        }
        if let column = frame.column, let depth = frame.corner(for: 42) {
            all.append(FGOrnament(id: "clam", x: column.maxX - 74, y: floor + depth - 38, steps: Self.shy))
        } else if frame.kind == .launch, !frame.isWide, frame.front - floor >= 150 {
            all.append(FGOrnament(id: "clam", x: television.midX - 24, y: floor + 92, steps: Self.shy))
        }
        return all
    }

    /// They cross in front of the whale, all together.
    private var shoal: FGOrnament? {
        guard let television = frame.television else { return nil }
        let top = frame.sky + frame.header + 2, y = max(top + 5, television.y - 26), legs = max(8, min(26, television.width / 8))
        let trip = (0..<legs).map { FGOrnament.Step(sprite: $0 % 2 == 0 ? .seaShoal1 : .seaShoal2, x: $0 * 7, y: ($0 / 3) % 2, seconds: 0.35) }
        return FGOrnament(id: "shoal", x: television.x - 30, y: y, steps: trip + [.init(seconds: 11)], still: 5)
    }

    private static let floating: [FGOrnament.Step] = [
        .init(sprite: .seaJelly1, y: 2, seconds: 0.8), .init(sprite: .seaJelly2, y: 1, seconds: 0.5), .init(sprite: .seaJelly3, y: -2, seconds: 0.5), .init(sprite: .seaJelly1, y: -4, seconds: 0.9),
        .init(sprite: .seaJelly1, y: -2, seconds: 0.8), .init(sprite: .seaJelly2, y: 0, seconds: 0.6),
    ]
    private static let shy: [FGOrnament.Step] = [
        .init(sprite: .seaClam1, seconds: 3.4), .init(sprite: .seaClam2, seconds: 0.4), .init(sprite: .seaClam3, seconds: 1.8), .init(sprite: .seaClam2, seconds: 0.2), .init(sprite: .seaClam1, seconds: 1.2),
        .init(sprite: .seaClam2, seconds: 0.7),
    ]
}
