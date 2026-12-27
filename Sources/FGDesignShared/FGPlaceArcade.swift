import PlayerCore
import SwiftUI

/// The arcade of the village: neon, a carpet of stars, machines with games
/// nobody else has and, below, the counter with the prizes.
struct FGArcade: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: hour.pick(0x6B57A8, 0x6A3F7E, 0x2E2558), bottom: hour.pick(0x4B3F78, 0x472C5C, 0x251D46), buttonFace: hour.buttonFace,
            ground: hour.pick(.arcadeBackDay, .arcadeBackDusk, .arcadeBackNight), edge: hour.pick(.arcadeEdgeDay, .arcadeEdgeDusk, .arcadeEdgeNight),
            shelf: hour == .night ? .arcadeShelfNight : .arcadeShelf, post: hour == .night ? .arcadePostNight : .arcadePost,
            light: hour == .day ? .arcadeShade : .arcadeLight,
            name: 0xFFFFFF, time: 0xFFD06B,
            sign: .init(board: .arcadeLightbox, text: 0x2B1D3A, count: 0xB93F22, shadow: 0xFFD27A, chain: 0xC9C3D4),
            besideSign: [.arcadeArrow], lamp: .arcadeBulb, atEnd: [.arcadeNeonStar, .arcadeKeyring],
            trinkets: prizes, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .arcadeAwning, inside: hour.pick(0x392F5E, 0x352046, 0x1A1434), stripe: hour.pick(0x43386C, 0x3F2752, 0x20193E),
                board: .arcadeFront, counter: .arcadeFront, name: 0xFFFFFF, time: 0xFFE08A, shadow: 0x3E1F54
            ),
            pedestal: .arcadePodium, boards: .arcadeBoards, outfit: .outfitArcade
        )
    }

    private static let prizes: [FGSprite] = [
        .arcadePlush1, .arcadeCapsules, .arcadeDuck, .arcadeBox1, .arcadePlush2, .arcadeGumballs, .arcadeYoyo, .arcadePlushStar, .arcadeSpring,
        .arcadePlush3, .arcadeTokens, .arcadeBox2, .arcadePlush4, .roomRobot, .roomDino, .roomCup,
    ]

    static let hasDepths = true

    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        canvas.shelves(of: prizes, look: look, posts: posts)
    }

    private var floor: Int { frame.floor }

    // MARK: Where things go

    private enum Machine: CaseIterable {
        case bicho, astro, toast, claw

        func sprite(_ hour: AppLandscape) -> FGSprite {
            switch self {
            case .bicho: hour == .night ? .arcadeBichoNight : .arcadeBicho
            case .astro: hour == .night ? .arcadeCometNight : .arcadeComet
            case .toast: hour == .night ? .arcadeToastNight : .arcadeToast
            case .claw: hour == .night ? .arcadeClawCaseNight : .arcadeClawCase
            }
        }

        var screens: [FGSprite] {
            switch self {
            case .bicho: [.arcadeScreenBicho1, .arcadeScreenBicho2, .arcadeScreenBicho3]
            case .astro: [.arcadeScreenComet1, .arcadeScreenComet2, .arcadeScreenComet3]
            case .toast: [.arcadeScreenToast1, .arcadeScreenToast2, .arcadeScreenToast3]
            case .claw: []
            }
        }
    }

    /// Machines against the wall; some only show behind the television.
    private var machines: [(kind: Machine, x: Int, depth: Int)] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            var row: [(Machine, Int, Int)] = []
            if stage.x >= 26 { row.append((.bicho, stage.x - 52, 6)) }
            if stage.x >= 76 { row.append((.astro, stage.x - 102, 6)) }
            return row
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            return [(.bicho, middle - 100, 8), (.astro, middle - 50, 8), (.toast, middle, 8), (.claw, middle + 50, 9)]
                + (middle >= 170 ? [(.toast, middle - 150, 8), (.bicho, middle + 118, 8)] : [])
        case .library, .launch:
            guard let television = frame.television else { return [] }
            var row: [(Machine, Int, Int)] = []
            // As many as fit on the left; the last one peeps out.
            var x = television.x - (television.x >= 40 ? 60 : 42)
            for kind in [Machine.bicho, .astro, .toast] {
                guard x > -36 else { break }
                row.append((kind, x, 6))
                x -= 50
            }
            if let gap = frame.gap {
                row.append((.claw, (gap.lowerBound + gap.upperBound - 64) / 2, 9))
            }
            var right = television.maxX - 4
            if frame.isWide, let column = frame.column { right = column.maxX + 8 }
            for kind in [Machine.toast, .claw, .astro] where !(frame.isWide && kind == .claw) {
                guard right < frame.width - 12 else { break }
                if !frame.isWide || !frame.isShort || frame.width - right >= 30 { row.append((kind, right + (frame.isWide ? 0 : 2), 6)) }
                right += kind == .claw ? 70 : 52
            }
            return row
        }
    }

    /// RECREATIVOS, wherever the wall is free.
    private var sign: (x: Int, y: Int)? {
        let width = Int(FGSprite.arcadeSignOn.size.width)
        switch frame.kind {
        case .search: return nil
        case .backdrop:
            if frame.isLow { return frame.width >= 300 ? (frame.width - width - 14, 10) : nil }
            return (frame.width / 2 - width / 2, max(4, floor - 162))
        case .page:
            guard frame.width >= width + 72 else { return nil }
            return (frame.stage.map { $0.x > 60 ? $0.midX - width / 2 : (frame.width - width) / 2 } ?? 0, frame.sky + 7)
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return nil }
            let bodyTop = television.y + 17
            guard frame.isWide else {
                let top = frame.sky + frame.header + 6
                guard bodyTop - top >= 40, let window = frame.window(.arcadeWindowDay) else { return nil }
                return (min(window.x + 92, frame.width - width - 2), top)
            }
            guard let title = frame.title else { return (television.midX - width / 2 - 20, max(4, bodyTop - 58)) }
            if frame.gap != nil, let window = frame.window(.arcadeWindowDay) { return (window.x + 96, frame.sky + 12) }
            guard bodyTop - title.maxY >= 34 else { return nil }
            // Clear of the shop window when that hangs under the header too.
            let end = frame.window(.arcadeWindowDay).flatMap { $0.y > title.maxY ? $0.x - 1 : nil } ?? frame.width
            let x = min(television.x + 2, end - width)
            return x >= 1 ? (x, bodyTop - 32) : nil
        }
    }

    /// The table and the pinball, when nobody minds the stall.
    private var tables: (hockey: Int, pinball: Int, depth: Int)? {
        guard let column = frame.column, column.width >= 230, let depth = frame.corner(for: 70) else { return nil }
        let spare = (column.width - 54 - 118) / 3
        return (column.x + spare, column.maxX - 54 - spare / 2, depth)
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.tile(hour.pick(.arcadeWallDay, .arcadeWallDusk, .arcadeWallNight), y: 0, height: floor)
        let panel = hour.pick(FGSprite.arcadePanelDay, .arcadePanelDusk, .arcadePanelNight), rail = hour.pick(FGSprite.arcadeRailDay, .arcadeRailDusk, .arcadeRailNight)
        if frame.kind != .search, !frame.isLow { canvas.tile(rail, y: floor - 78, height: Int(rail.size.height)) }
        canvas.tile(hour.pick(.arcadeCarpetDay, .arcadeCarpetDusk, .arcadeCarpetNight), y: floor)
        canvas.tile(panel, y: floor - Int(panel.size.height), height: Int(panel.size.height))
        for row in 0..<4 { canvas.rect(0, floor + row, frame.width, 1, 0x120C28, alpha: 0.4 - 0.1 * CGFloat(row)) }
        let window = hour.pick(FGSprite.arcadeWindowDay, .arcadeWindowDusk, .arcadeWindowNight)
        if frame.kind != .backdrop, let spot = frame.window(window) { canvas.draw(window, x: spot.x, y: spot.y) }
        if let sign {
            canvas.glow(x: sign.x + 44, y: sign.y + 12, radius: 58, color: 0xFF6FA8, strength: hour.pick(0.14, 0.24, 0.3))
            // A background stays still: it can be behind another page.
            if frame.kind == .backdrop { canvas.draw(.arcadeSignOn, x: sign.x, y: sign.y) }
        }
        for machine in machines {
            let sprite = machine.kind.sprite(hour)
            canvas.stand(sprite, x: machine.x, floor: floor, depth: machine.depth)
            if hour != .day { canvas.glow(x: machine.x + Int(sprite.size.width) / 2, y: floor + machine.depth - 62, radius: 40, color: 0x5FE3E0, strength: 0.16) }
        }
        if let television = frame.television { paintLibrary(around: television, on: canvas) }
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        if frame.kind == .backdrop, !frame.isLow {
            canvas.stand(hour == .night ? .arcadeHockeyNight : .arcadeHockey, x: frame.width / 2 - 59, floor: floor, depth: 62)
        }
    }

    private func paintLibrary(around television: FGSceneBox, on canvas: FGPixelCanvas) {
        if let tables {
            canvas.stand(hour == .night ? .arcadePinballNight : .arcadePinball, x: tables.pinball, floor: floor, depth: tables.depth - 2)
            canvas.stand(hour == .night ? .arcadeHockeyNight : .arcadeHockey, x: tables.hockey, floor: floor, depth: tables.depth)
            if tables.pinball - tables.hockey - 118 >= 28 { canvas.stand(.arcadeStool, x: (tables.hockey + 118 + tables.pinball - 24) / 2, floor: floor, depth: tables.depth - 4) }
        }
        if let platform {
            canvas.shade(x: platform.x + 2, y: television.maxY + 6, width: Int(platform.sprite.size.width) + 2, color: 0x120C28, alpha: 0.45)
            canvas.draw(platform.sprite, x: platform.x, y: platform.y)
        }
        let front = frame.front - floor - 3
        if frame.isShort { return }
        if frame.kind == .launch {
            guard front >= 150 else { return }
            canvas.stand(.arcadeTickets, x: television.x + 8, floor: floor, depth: 116)
            canvas.stand(.arcadeCoins, x: television.maxX - 44, floor: floor, depth: 126)
        } else if frame.isWide {
            guard front >= 26 else { return }
            canvas.stand(.arcadeTickets, x: television.x + 4, floor: floor, depth: min(front, 38))
            canvas.stand(.arcadeCoins, x: television.midX - 4, floor: floor, depth: min(front, 34))
            canvas.stand(.arcadeSoda, x: television.maxX - 6, floor: floor, depth: min(front, 32))
        } else {
            canvas.stand(frame.underButtons([.arcadeTickets, .arcadeCoins]), floor: floor)
        }
    }

    private var platform: (sprite: FGSprite, x: Int, y: Int)? {
        hour == .night ? frame.platform(.arcadeStageSmallNight, .arcadeStageMediumNight, .arcadeStageLargeNight)
            : frame.platform(.arcadeStageSmall, .arcadeStageMedium, .arcadeStageLarge)
    }

    // MARK: What moves

    var ornaments: [FGOrnament] {
        guard frame.kind != .backdrop else { return [] }
        var all: [FGOrnament] = []
        if let sign {
            // A tube that has been about to give up for years.
            all.append(FGOrnament(id: "sign", x: sign.x, y: sign.y, steps: [
                .init(sprite: .arcadeSignOn, seconds: 4.2), .init(sprite: .arcadeSignHalf, seconds: 0.1), .init(sprite: .arcadeSignOn, seconds: 0.16),
                .init(sprite: .arcadeSignHalf, seconds: 1.4), .init(sprite: .arcadeSignOn, seconds: 6), .init(sprite: .arcadeSignOff, seconds: 0.08),
                .init(sprite: .arcadeSignOn, seconds: 0.2), .init(sprite: .arcadeSignHalf, seconds: 0.1),
            ]))
        }
        guard frame.isLivingRoom else { return all }
        if let platform {
            let bulbs: [FGSprite] = [.arcadeBulbs1, .arcadeBulbs2, .arcadeBulbs3]
            all.append(FGOrnament(id: "bulbs", x: platform.x + 2, y: platform.y + 10, steps: bulbs.map { .init(sprite: $0, seconds: 0.45) }, width: Int(platform.sprite.size.width) - 4))
        }
        for (index, machine) in machines.enumerated() {
            let top = floor + machine.depth - Int(machine.kind.sprite(hour).size.height)
            // Only the screens that can be seen whole are worth moving.
            let isWhole = machine.x >= 0 && machine.x + 46 <= frame.width
            if machine.kind == .claw, isWhole {
                all.append(FGOrnament(id: "claw", x: machine.x + 8, y: top + 18, steps: Self.catching))
            } else if isWhole, all.count < 5 {
                all.append(FGOrnament(id: "screen\(index)", x: machine.x + 9, y: top + 21, steps: machine.kind.screens.map { .init(sprite: $0, seconds: 0.6) }))
            }
        }
        if !frame.isWide, let sign, frame.width >= 190 {
            all.append(FGOrnament(id: "ball", x: sign.x + 58, y: sign.y + 22, steps: [.init(sprite: .arcadeBall1, seconds: 0.9), .init(sprite: .arcadeBall2, seconds: 0.9)]))
        }
        return all
    }

    /// The claw goes for the pink one, brings it back and lets it go.
    private static let catching: [FGOrnament.Step] = [
        .init(sprite: .arcadeClaw1, seconds: 2.6), .init(sprite: .arcadeClaw1, x: 8, seconds: 0.3), .init(sprite: .arcadeClaw1, x: 16, seconds: 0.3),
        .init(sprite: .arcadeClaw1, x: 24, seconds: 0.8), .init(sprite: .arcadeClaw2, x: 24, seconds: 0.3), .init(sprite: .arcadeClaw3, x: 24, seconds: 0.5),
        .init(sprite: .arcadeClaw4, x: 24, seconds: 0.6), .init(sprite: .arcadeClaw5, x: 24, seconds: 0.3), .init(sprite: .arcadeClaw6, x: 24, seconds: 0.5),
        .init(sprite: .arcadeClaw6, x: 16, seconds: 0.3), .init(sprite: .arcadeClaw6, x: 8, seconds: 0.3), .init(sprite: .arcadeClaw6, seconds: 1.0),
        .init(sprite: .arcadeClaw1, seconds: 1.4),
    ]
}
