import PlayerCore
import SwiftUI

/// A ship on its way: a different world through the glass at each hour, a
/// robot that sweeps and, below, the hold with the reactor and a stowaway.
struct FGSpaceship: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: space(hour)[0], bottom: hour.pick(0x2B3660, 0x342B58, 0x1C2344), buttonFace: hour.buttonFace,
            ground: hour.pick(.shipHullDay, .shipHullDusk, .shipHullNight), edge: hour.pick(.shipEdgeDay, .shipEdgeDusk, .shipEdgeNight),
            shelf: hour == .night ? .shipRackNight : .shipRack, light: .shipShade,
            name: 0xFFFFFF, time: 0x9FF4FF,
            sign: .init(board: .shipBoard, text: 0x9FF4FF, count: 0xFFD06B, shadow: 0x0A1026, chain: 0xA3AED2),
            besideSign: [.shipGauge, .shipValve], lamp: .shipLamp, atEnd: [.shipPort, .shipValve],
            trinkets: souvenirs, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .shipAwning, inside: hour.pick(0x1E2748, 0x261F42, 0x141A36), stripe: hour.pick(0x263158, 0x30284F, 0x1B2244),
                board: .shipBoard, counter: .shipCounter, name: 0xFFFFFF, time: 0x9FF4FF, shadow: 0x11162E
            ),
            pedestal: .shipPad, boards: .shipSide, outfit: .outfitSpaceship
        )
    }

    private static func space(_ hour: AppLandscape) -> [UInt32] {
        hour.pick([0x141B48, 0x1B2A66, 0x24408A, 0x2F5FA6], [0x221344, 0x43205E, 0x6E2F70, 0x9C4A78], [0x0A0C22, 0x10133A, 0x191C52, 0x26286A])
    }

    private static let souvenirs: [FGSprite] = [
        .shipRocket, .shipFood, .shipHelmet, .shipCell, .shipSprout, .shipDisks, .shipSatellite, .shipSpecimen, .shipMoonRock,
    ]

    static let hasDepths = true

    /// The reactor, and somebody who is not on the list.
    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let bottom = min(canvas.height - 12, 104), reactor = FGSprite.shipReactor.size, stowaway = FGSprite.shipStowaway.size
        let width = Int(reactor.width) + 6 + Int(stowaway.width), x = max(4, (canvas.width - width) / 2)
        canvas.tile(look.shelf, y: bottom, height: Int(look.shelf.size.height))
        canvas.glow(x: x + 57, y: bottom - 40, radius: 78, color: 0x5CE1F0, strength: hour.pick(0.22, 0.28, 0.36))
        canvas.draw(.shipReactor, x: x, y: bottom - Int(reactor.height) + 1)
        canvas.draw(.shipStowaway, x: x + Int(reactor.width) + 6, y: bottom - Int(stowaway.height) + 1)
        let crates = FGSprite.shipCrates.size
        for left in stride(from: x - Int(crates.width) - 14, to: 0, by: -Int(crates.width) - 40) { canvas.draw(.shipCrates, x: left, y: bottom - Int(crates.height)) }
        for left in stride(from: x + width + 14, to: canvas.width - Int(crates.width), by: Int(crates.width) + 40) { canvas.draw(.shipCrates, x: left, y: bottom - Int(crates.height)) }
    }

    private var floor: Int { frame.floor }
    /// The bottom of the glass.
    private var sill: Int { floor - (frame.isLow ? 12 : frame.kind == .search ? 14 : min(66, floor / 2)) }

    // MARK: Where things go

    private var planet: FGSprite { hour.pick(.shipPlanetDay, .shipPlanetDusk, .shipPlanetNight) }
    private var tube: FGSprite { hour == .night ? .shipTubeNight : .shipTube }
    private var suit: FGSprite { hour == .night ? .shipSuitNight : .shipSuit }
    private var seat: FGSprite { hour == .night ? .shipSeatNight : .shipSeat }
    private var crates: FGSprite { hour == .night ? .shipCratesNight : .shipCrates }
    private var projector: FGSprite { hour == .night ? .shipProjectorNight : .shipProjector }

    /// The world outside, the best thing there is to see.
    private var world: (x: Int, y: Int)? {
        let width = Int(planet.size.width), height = Int(planet.size.height)
        switch frame.kind {
        case .search: return nil
        case .backdrop: return frame.isLow ? (frame.width - width - 18, 6) : (frame.width / 2 + 14, max(10, sill - height - 34))
        case .page:
            guard let stage = frame.stage else { return nil }
            if frame.width >= 300 { return (stage.maxX - 30 - width / 2, max(frame.sky + 8, stage.y - 62)) }
            return (min(stage.maxX - 6, frame.width - width + 14), max(frame.sky + 30, min(stage.y - 24, sill - height - 6)))
        case .library, .launch:
            guard let television = frame.television else { return nil }
            let top = frame.sky + frame.header
            guard frame.isWide else {
                // It rises behind the set.
                return (frame.width - width - (hour == .dusk ? -8 : 10), max(top + 1, television.y - height + 48))
            }
            if frame.isShort { return frame.kind == .launch ? (frame.width - width - 12, 14) : (frame.width - 50, 24) }
            if let gap = frame.gap { return ((gap.lowerBound + gap.upperBound - width) / 2, max(top + 6, television.y + 14)) }
            if let title = frame.title, let column = frame.column, column.x - title.maxX >= 60 { return (title.maxX + 16, max(6, frame.sky + 2)) }
            return (television.maxX - width + 10, max(frame.sky + 6, television.y - height + 44))
        }
    }

    /// The beams between two panes, never behind words.
    private var ribs: [Int] {
        switch frame.kind {
        case .search: return stride(from: 60, to: frame.width, by: 118).map { $0 }
        case .backdrop: return frame.isLow ? [28] : stride(from: frame.width / 2 - 5 - 118 * 4, to: frame.width, by: 118).filter { $0 > -10 }
        case .page: return stride(from: frame.width - 58, to: -10, by: -118).map { $0 }
        case .library, .launch:
            guard frame.isWide else { return frame.title.map { [$0.maxX + 6] } ?? [frame.width / 2 - 5] }
            let start = frame.isShort ? (frame.television?.maxX ?? 0) + 3 : frame.title.map { $0.maxX + 6 } ?? (frame.column?.x ?? 0) - 14
            return stride(from: start % 118 - 118, to: frame.width, by: 118).filter { $0 > -10 }
        }
    }

    private var standing: [FGStanding] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            return [.init(sprite: tube, x: stage.x >= 40 ? stage.x - 44 : -14, depth: 2), .init(sprite: suit, x: frame.width - 26, depth: 2)]
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            var things = [FGStanding(sprite: tube, x: middle - 92, depth: 8), .init(sprite: suit, x: middle + 50, depth: 8), .init(sprite: seat, x: middle - 34, depth: 34), .init(sprite: crates, x: middle - 104, depth: 70)]
            if middle >= 170 { things += [.init(sprite: tube, x: middle + 112, depth: 8), .init(sprite: crates, x: middle - 176, depth: 16)] }
            return things
        case .library, .launch:
            guard let television = frame.television else { return [] }
            let sides = frame.sides
            guard frame.isWide || television.x >= 40 else {
                return [.init(sprite: tube, x: television.x - 36, depth: 4), .init(sprite: suit, x: television.maxX - 6, depth: 4)]
            }
            var things = frame.row([tube, crates, suit], in: sides.left, fromRight: true, air: 5, depths: [4, 8, 4])
            if things.isEmpty { things.append(.init(sprite: tube, x: television.x - 30, depth: 2)) }
            if let gap = frame.gap { things.append(.init(sprite: suit, x: (gap.lowerBound + gap.upperBound) / 2 - 21, depth: 2)) }
            if let table { things.append(.init(sprite: projector, x: table.x, depth: table.depth)) }
            if let column = frame.column, let depth = frame.corner(for: 60) { things.append(.init(sprite: seat, x: column.x + 18, depth: depth)) }
            things += frame.row([suit, crates, tube, seat], in: sides.right, fromRight: false, air: 5, depths: [4, 8, 4, 10])
            return things
        }
    }

    /// Where the projector shows the way.
    private var table: (x: Int, depth: Int)? {
        guard frame.kind == .library, let column = frame.column, let depth = frame.corner(for: 60) else { return nil }
        return (column.maxX - 70, depth - 2)
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.sky(Self.space(hour), to: sill)
        canvas.stars(to: sill, seed: 31, tones: [0xFFF6DF, 0xB9BEE6, 0x8A90CC, hour.pick(0x9FF4FF, 0xFFC4DE, 0xD6CCFF)], apart: 150)
        if let world {
            let size = planet.size
            if frame.kind != .backdrop || !frame.isLow { canvas.draw(hour.pick(.shipMoonDay, .shipMoonDusk, .shipMoonNight), x: frame.kind == .backdrop ? world.x + Int(size.width) + 8 : world.x - 22, y: world.y + 8) }
            canvas.glow(x: world.x + Int(size.width) / 2, y: world.y + Int(size.height) / 2, radius: 66, color: hour.pick(0x5CC0C8, 0xF8C680, 0xA79AE6), strength: 0.2)
            canvas.draw(planet, x: world.x, y: world.y)
        }
        let rib = hour.pick(FGSprite.shipRibDay, .shipRibDusk, .shipRibNight)
        for x in ribs {
            for y in stride(from: 0, to: sill, by: Int(rib.size.height)) { canvas.draw(rib, x: x, y: y) }
        }
        if frame.sky == 0, frame.title == nil, frame.kind != .search { canvas.tile(hour.pick(.shipCeilingDay, .shipCeilingDusk, .shipCeilingNight), y: 0, height: 15) }
        glass(on: canvas)
        canvas.tile(hour.pick(.shipBulkheadDay, .shipBulkheadDusk, .shipBulkheadNight), y: sill, height: min(66, floor - sill))
        canvas.tile(hour.pick(.shipDeckDay, .shipDeckDusk, .shipDeckNight), y: floor)
        for row in 0..<4 { canvas.rect(0, floor + row, frame.width, 1, 0x0A0C22, alpha: 0.4 - 0.1 * CGFloat(row)) }
        if frame.isLow { return }
        canvas.stand(standing, floor: floor)
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        guard let television = frame.television, let podium else { return }
        canvas.shade(x: podium.x + 4, y: television.maxY + 6, width: Int(podium.sprite.size.width) - 4, color: 0x0A0C22, alpha: 0.45)
        canvas.draw(podium.sprite, x: podium.x, y: podium.y)
        canvas.stand(frame.clutter([.shipFood, .shipDisks, .shipHelmet]), floor: floor)
    }

    /// Two slanted lines of light on each pane.
    private func glass(on canvas: FGPixelCanvas) {
        guard frame.kind != .search, !frame.isLow else { return }
        for x in ribs {
            for row in 0..<max(0, min(74, sill - 24)) {
                let left = x + 92 - row * 2 / 3
                canvas.rect(left, sill - 12 - row, 7, 1, 0xFFFFFF, alpha: 0.06)
                canvas.rect(left + 11, sill - 12 - row, 2, 1, 0xFFFFFF, alpha: 0.09)
            }
        }
    }

    private var podium: (sprite: FGSprite, x: Int, y: Int)? {
        hour == .night ? frame.platform(.shipPodiumSmallNight, .shipPodiumMediumNight, .shipPodiumLargeNight) : frame.platform(.shipPodiumSmall, .shipPodiumMedium, .shipPodiumLarge)
    }

    // MARK: What moves

    var ornaments: [FGOrnament] {
        guard frame.kind != .backdrop, frame.kind != .search else { return [] }
        var all: [FGOrnament] = []
        for thing in standing where thing.sprite == tube && all.isEmpty {
            all.append(FGOrnament(id: "bubbles", x: thing.x + 7, y: floor + thing.depth - Int(tube.size.height) + 14, steps: [
                .init(sprite: .shipBubbles1, seconds: 0.5), .init(sprite: .shipBubbles2, seconds: 0.5), .init(sprite: .shipBubbles3, seconds: 0.5),
            ]))
        }
        if let table {
            let globe: [FGSprite] = [.shipHologram1, .shipHologram2, .shipHologram3, .shipHologram4]
            all.append(FGOrnament(id: "hologram", x: table.x + 3, y: floor + table.depth - 18 - 48, steps: globe.map { .init(sprite: $0, seconds: 0.5) }))
        }
        if let shuttle { all.append(shuttle) }
        if let sweeper { all.append(sweeper) }
        return all
    }

    /// Another ship, far away, that takes its time.
    private var shuttle: FGOrnament? {
        let x: Int, y: Int
        switch frame.kind {
        case .search, .backdrop: return nil
        case .page:
            guard let stage = frame.stage else { return nil }
            (x, y) = (stage.x + 6, max(frame.sky + 34, stage.y - 22))
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return nil }
            (x, y) = (television.x + 6, max(frame.sky + frame.header + 10, television.y - 4))
        }
        let trip = (0..<14).flatMap { leg in
            [FGOrnament.Step(sprite: .shipShuttle1, x: leg * 6, y: -leg / 3, seconds: 0.5), .init(sprite: .shipShuttle2, x: leg * 6 + 3, y: -leg / 3, seconds: 0.5)]
        }
        return FGOrnament(id: "shuttle", x: x, y: y, steps: trip + [.init(seconds: 14)], still: 8)
    }

    /// It has swept this corner since the launch.
    private var sweeper: FGOrnament? {
        let x: Int, y: Int, length: Int
        switch frame.kind {
        case .search, .backdrop: return nil
        case .page: return nil
        case .library:
            guard frame.isWide, !frame.isShort, let column = frame.column, let depth = frame.corner(for: 24) else { return nil }
            (x, y, length) = (column.x + 78, floor + depth - 22, max(24, column.width - 180))
        case .launch:
            guard let television = frame.television, !frame.isWide, frame.front - floor >= 150 else { return nil }
            (x, y, length) = (television.x + 34, floor + 124, 70)
        }
        let paces = max(2, length / 6)
        let there = (0..<paces).map { FGOrnament.Step(sprite: $0 % 2 == 0 ? .shipSweeper1 : .shipSweeper2, x: length - $0 * 6, seconds: 0.4) }
        let back = (0..<paces).map { FGOrnament.Step(sprite: $0 % 2 == 0 ? .shipSweeper1 : .shipSweeper2, x: length - (paces - 1 - $0) * 6, seconds: 0.4) }
        return FGOrnament(id: "sweeper", x: x, y: y, steps: there + [.init(sprite: .shipSweeper3, x: there.last?.x ?? 0, seconds: 1.6), .init(sprite: .shipSweeper4, x: there.last?.x ?? 0, seconds: 0.2)]
            + back + [.init(sprite: .shipSweeper3, x: length, seconds: 2.4), .init(sprite: .shipSweeper4, x: length, seconds: 0.2)])
    }
}
