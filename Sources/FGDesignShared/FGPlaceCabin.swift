import PlayerCore
import SwiftUI

/// The cabin in the snow: logs, a fire that never goes out, the snowfall
/// behind the glass and, below, ice with somebody asleep in it.
struct FGCabin: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: hour.pick(0xB07346, 0xAB5C43, 0x733F4D), bottom: hour.pick(0x33698F, 0x4A4F82, 0x26315F), buttonFace: hour.buttonFace,
            ground: hour.pick(.cabinIceDay, .cabinIceDusk, .cabinIceNight), edge: hour.pick(.cabinEdgeDay, .cabinEdgeDusk, .cabinEdgeNight),
            shelf: hour == .night ? .cabinShelfNight : .cabinShelf, light: .cabinShade,
            name: 0xFFFFFF, time: 0xC8ECFF,
            sign: .init(board: .cabinBoard, text: 0xFFFFFF, count: 0xFFE08A, shadow: 0x5E2028, chain: 0xCFE3F0),
            besideSign: [.cabinMittens, .cabinCone], lamp: .lantern, atEnd: [.cabinCrystal, .cabinCrystalPink],
            trinkets: winter, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .cabinAwning, inside: hour.pick(0x4A2A2C, 0x46263A, 0x281A34), stripe: hour.pick(0x583434, 0x523044, 0x33223F),
                board: .cabinBoard, counter: .cabinCounter, name: 0xFFFFFF, time: 0xFFE08A, shadow: 0x3A1C22
            ),
            pedestal: .cabinBlock, boards: .cabinBoards, outfit: .outfitCabin
        )
    }

    private static let winter: [FGSprite] = [
        .cabinCocoa, .cabinSnowman, .cabinSkate, .cabinGinger, .cabinHat, .cabinCrystal, .cabinOwl, .cabinSled, .cabinLantern,
        .cabinGift, .cabinMittens, .cabinCone, .roomSnowGlobe, .cabinCrystalPink,
    ]

    static let hasDepths = true

    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let block = FGSprite.cabinFrozen.size, x = (canvas.width - Int(block.width)) / 2, bottom = min(canvas.height - 10, 100)
        canvas.glow(x: canvas.width / 2, y: bottom - 38, radius: 84, color: 0x8FE3FF, strength: 0.3)
        canvas.draw(.cabinFrozen, x: x, y: bottom - Int(block.height))
        for (sprite, left) in [(FGSprite.cabinCrystalBig, x - 46), (.cabinCrystalPink, x + 82), (.cabinCrystal, x + 122), (.cabinCrystal, x - 88)] where left > -20 && left < canvas.width - 14 {
            canvas.draw(sprite, x: left, y: bottom + 4 - Int(sprite.size.height))
        }
    }

    private var floor: Int { frame.floor }
    private var isNight: Bool { hour == .night }

    // MARK: Where things go

    private var hearthSprite: FGSprite { isNight ? .cabinHearthNight : .cabinHearth }
    private var windowSprite: FGSprite { hour.pick(.cabinWindowDay, .cabinWindowDusk, .cabinWindowNight) }

    /// The left of the fireplace; on a phone only its side is seen, and the
    /// chimney over the television.
    private var hearth: Int? {
        let width = Int(hearthSprite.size.width)
        switch frame.kind {
        case .search, .page: return nil
        case .backdrop: return frame.isLow ? nil : frame.width / 2 - width + 8
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return nil }
            if let gap = frame.gap { return (gap.lowerBound + gap.upperBound - width) / 2 }
            if frame.isWide { return nil }
            let side = frame.sides.right
            return side.count >= width - 24 ? side.lowerBound + min(16, (side.count - width) / 2) : television.maxX - 72
        }
    }

    private var window: (x: Int, y: Int)? {
        let sprite = windowSprite, width = Int(sprite.size.width), height = Int(sprite.size.height)
        if let hearth, let television = frame.television {
            if frame.isWide {
                // Over the set, clear of the name and of the chimney.
                let x = min(hearth + 18 - width - 3, television.midX - width / 2), y = max(frame.sky + 3, 2)
                return x > (frame.title?.maxX ?? 0) && y + height - 10 <= television.y + 17 ? (x, y) : nil
            }
            if frame.kind == .launch, frame.sides.left.count >= 60 {
                let top = frame.sky + 10
                return television.y + 17 - top >= height ? (television.midX - width / 2 - 20, top) : (max(4, (television.x - width) / 2), max(16, television.y + 12))
            }
        }
        if frame.kind == .backdrop { return frame.isLow ? nil : (frame.width / 2 + 14, max(8, floor - 118)) }
        return frame.window(sprite)
    }

    private var clock: (x: Int, y: Int)? {
        let width = Int(FGSprite.cabinClock.size.width)
        guard frame.isLivingRoom, !frame.isShort, let television = frame.television else { return nil }
        if frame.isWide {
            // On the wall, after the words.
            let side = frame.sides.right
            return side.count >= width + 60 ? (side.lowerBound + 26, max(20, television.y + 10)) : nil
        }
        guard let hearth, let window, hearth + 18 - window.x - Int(windowSprite.size.width) >= width + 1, television.y + 17 - window.y >= 50 else { return nil }
        return (window.x + Int(windowSprite.size.width) + 2, window.y - 2)
    }

    private var furniture: [FGStanding] {
        let skis: FGSprite = isNight ? .cabinSkisNight : .cabinSkis, pile: FGSprite = isNight ? .cabinWoodpileNight : .cabinWoodpile
        let armchair: FGSprite = isNight ? .cabinArmchairNight : .cabinArmchair
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            return stage.x >= 20 ? [.init(sprite: skis, x: stage.x - 34, depth: 4)] : []
        case .backdrop:
            guard !frame.isLow, let hearth else { return [] }
            var things = [FGStanding(sprite: armchair, x: hearth + 124, depth: 26)]
            if frame.width >= 320 { things += [.init(sprite: skis, x: hearth - 104, depth: 6), .init(sprite: pile, x: hearth - 62, depth: 10)] }
            return things
        case .library, .launch:
            guard let television = frame.television else { return [] }
            let sides = frame.sides
            guard frame.isWide || television.x >= 40 else { return [.init(sprite: pile, x: -34, depth: 6)] }
            var things = frame.row([skis, pile, armchair], in: sides.left, fromRight: true, air: 5, depths: [5, 10, 16])
            if things.isEmpty { things.append(.init(sprite: skis, x: television.x - 26, depth: 4)) }
            if frame.isWide {
                things += frame.row([.cabinLantern, .cabinSled, .cabinGift], in: sides.right, fromRight: false, air: 12, depths: [10, 18, 8])
                if let column = frame.column, let depth = frame.corner(for: 56) {
                    things.append(.init(sprite: armchair, x: column.x + column.width / 2 - 40, depth: depth))
                    if column.width >= 190 { things.append(.init(sprite: pile, x: column.maxX - 72, depth: depth - 2)) }
                }
            }
            return things
        }
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.tile(hour.pick(.cabinWallDay, .cabinWallDusk, .cabinWallNight), y: 0, height: floor)
        let footing = hour.pick(FGSprite.cabinFootingDay, .cabinFootingDusk, .cabinFootingNight), foot = Int(footing.size.height)
        canvas.tile(hour.pick(.cabinFloorDay, .cabinFloorDusk, .cabinFloorNight), y: floor)
        if let hearth {
            let chimney: FGSprite = isNight ? .cabinChimneyNight : .cabinChimney, mantel = floor + 5 - Int(hearthSprite.size.height) + 20
            canvas.tile(chimney, x: hearth + 18, y: mantel - (mantel / 60 + 1) * 60, width: 72, height: (mantel / 60 + 1) * 60)
        }
        canvas.tile(footing, y: floor - foot, height: foot)
        for row in 0..<3 { canvas.rect(0, floor + row, frame.width, 1, 0x1D1230, alpha: 0.3 - 0.1 * CGFloat(row)) }
        if let window { canvas.draw(windowSprite, x: window.x, y: window.y) }
        if let clock { canvas.draw(isNight ? .cabinClockNight : .cabinClock, x: clock.x, y: clock.y) }
        if let hearth {
            let top = floor + 5 - Int(hearthSprite.size.height)
            canvas.draw(hearthSprite, x: hearth, y: top)
            canvas.glow(x: hearth + 54, y: floor - 16, radius: hour.pick(70, 92, 120), color: 0xFF9A3C, strength: hour.pick(0.2, 0.3, 0.42))
        } else {
            canvas.glow(x: frame.width - 20, y: floor - 20, radius: 90, color: 0xFF9A3C, strength: hour.pick(0, 0.16, 0.26))
        }
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        if frame.kind == .backdrop, !frame.isLow {
            canvas.draw(isNight ? .cabinRugNight : .cabinRug, x: frame.width / 2 - 98, y: floor + 40)
            // Here the fire stays still.
            if let hearth { canvas.draw(.cabinFire1, x: hearth + 36, y: floor - 47) }
        }
        if let television = frame.television, !frame.isShort {
            let rug: FGSprite = isNight ? .cabinRugNight : .cabinRug
            canvas.draw(rug, x: television.midX - Int(rug.size.width) / 2, y: television.maxY + 1)
        }
        canvas.stand(furniture, floor: floor)
        if let television = frame.television, let bench {
            canvas.shade(x: bench.x + 4, y: television.maxY + 6, width: Int(bench.sprite.size.width) - 4, alpha: 0.36)
            canvas.draw(bench.sprite, x: bench.x, y: bench.y)
            canvas.stand(frame.clutter([.cabinCocoa, .cabinMittens, .cabinLantern]), floor: floor)
        }
    }

    private var bench: (sprite: FGSprite, x: Int, y: Int)? {
        isNight ? frame.platform(.cabinBenchSmallNight, .cabinBenchMediumNight, .cabinBenchLargeNight) : frame.platform(.cabinBenchSmall, .cabinBenchMedium, .cabinBenchLarge)
    }

    // MARK: What moves

    var ornaments: [FGOrnament] {
        guard frame.kind != .backdrop else { return [] }
        var all: [FGOrnament] = []
        if let window {
            let flakes: [FGSprite] = [.cabinSnow1, .cabinSnow2, .cabinSnow3, .cabinSnow4, .cabinSnow5]
            all.append(FGOrnament(id: "snow", x: window.x + 6, y: window.y + 5, steps: flakes.map { .init(sprite: $0, seconds: 0.44) }))
        }
        if let hearth {
            // Beside a phone's television the fire is out of sight.
            let x = hearth + 36, isSeen = frame.television.map { x + 36 <= $0.x || x + 14 >= $0.maxX } ?? true
            if isSeen {
                let fire: [FGSprite] = [.cabinFire1, .cabinFire2, .cabinFire3, .cabinFire4]
                all.append(FGOrnament(id: "fire", x: x, y: floor - 47, steps: fire.map { .init(sprite: $0, seconds: 0.26) }))
            }
        }
        if let clock {
            all.append(FGOrnament(id: "clock", x: clock.x + 8, y: clock.y + 32, steps: [
                .init(sprite: .cabinPendulum1, seconds: 0.55), .init(sprite: .cabinPendulum2, seconds: 0.25), .init(sprite: .cabinPendulum3, seconds: 0.55), .init(sprite: .cabinPendulum2, seconds: 0.25),
            ], still: 1))
        }
        return all
    }
}
