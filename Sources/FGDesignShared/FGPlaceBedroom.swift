import PlayerCore
import SwiftUI

/// The hero's bedroom: a window on the valley, posters, an unmade bed and,
/// under the floor, a bookcase that goes on to the end of the list.
struct FGBedroom: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: hour.pick(0x8FB2E0, 0xB07C9E, 0x3D4680), bottom: hour.pick(0x4A5F7E, 0x4C4468, 0x322F58), buttonFace: hour.buttonFace,
            ground: hour.pick(.roomBackDay, .roomBackDusk, .roomBackNight), edge: hour.pick(.roomEdgeDay, .roomEdgeDusk, .roomEdgeNight),
            shelf: hour == .night ? .roomShelfNight : .roomShelf, post: hour == .night ? .roomPostNight : .roomPost,
            light: hour == .day ? .roomShade : .roomLight,
            name: 0xFFF6DF, time: hour.pick(0xFFD98A, 0xF6C28E, 0xE8C48A),
            sign: .init(board: .roomSlate, text: 0xFFF6DF, count: 0xFFE08A, shadow: 0x17352F, chain: 0xC9C3D4),
            besideSign: [.roomPennant], lamp: .roomClip, atEnd: [.roomSnapshot, .roomPennant],
            trinkets: things, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .roomBunting, inside: hour.pick(0x38496A, 0x3A3254, 0x242144), stripe: hour.pick(0x415473, 0x433B5E, 0x2B284E),
                board: .roomShelf, counter: .roomFront, name: 0xFFF6DF, time: 0xFFE08A, shadow: 0x5A3533
            ),
            pedestal: .roomBookPile, boards: .roomBoards, outfit: .outfitBedroom
        )
    }

    /// What there is on the shelves.
    private static let things: [FGSprite] = [
        .roomBooks1, .roomRobot, .roomBooks2, .roomGlobe, .roomBooks3, .roomCactus, .roomBooks4, .roomCup, .roomDino, .roomSnowGlobe,
        .roomCases, .plant, .frameCritter, .roomPot, .frameValley, .roomLava2,
    ]

    static let hasDepths = true

    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        canvas.shelves(of: things, look: look, posts: posts)
    }

    private var floor: Int { frame.floor }
    private var bed: FGSprite { hour == .night ? .roomBedNight : .roomBed }
    private var drawers: FGSprite { hour == .night ? .roomDrawersNight : .roomDrawers }
    private var rug: FGSprite { hour == .night ? .roomRugNight : .roomRug }

    private var bedSpot: (x: Int, depth: Int)? {
        guard let column = frame.column, let depth = frame.corner(for: Int(bed.size.height)) else { return nil }
        return (column.maxX - Int(bed.size.width) - max(0, (column.width - 220) / 3), depth)
    }

    private var drawersX: Int? { frame.gap.map { ($0.lowerBound + $0.upperBound - Int(drawers.size.width)) / 2 + 2 } }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.tile(hour.pick(.roomWallDay, .roomWallDusk, .roomWallNight), y: 0, height: floor)
        let skirting = hour.pick(FGSprite.roomSkirtingDay, .roomSkirtingDusk, .roomSkirtingNight)
        canvas.tile(hour.pick(.roomFloorDay, .roomFloorDusk, .roomFloorNight), y: floor)
        canvas.tile(skirting, y: floor - Int(skirting.size.height), height: Int(skirting.size.height))
        for row in 0..<3 { canvas.rect(0, floor + row, frame.width, 1, 0x1D1230, alpha: 0.3 - 0.1 * CGFloat(row)) }
        let window = hour.pick(FGSprite.roomWindowDay, .roomWindowDusk, .roomWindowNight)
        if let spot = frame.window(window) { canvas.draw(window, x: spot.x, y: spot.y) }
        switch frame.kind {
        case .search: break
        case .library, .launch: paintLibrary(on: canvas)
        case .page: paintPage(on: canvas)
        case .backdrop: paintBackdrop(on: canvas)
        }
    }

    private func stand(_ sprite: FGSprite, x: Int, depth: Int, on canvas: FGPixelCanvas) {
        canvas.stand(sprite, x: x, floor: floor, depth: depth)
    }

    private func paintLibrary(on canvas: FGPixelCanvas) {
        guard let television = frame.television else { return }
        paintPosters(around: television, on: canvas)
        let lampX = television.x - (television.x >= 46 ? 36 : 21), right = frame.width - television.maxX
        stand(.roomLamp, x: lampX, depth: 5, on: canvas)
        if let drawersX { stand(drawers, x: drawersX, depth: 9, on: canvas) }
        if !frame.isWide {
            // Large letters on a big screen leave wall on both sides.
            if right >= 160 { stand(bed, x: television.maxX + 24, depth: 14, on: canvas) }
            if television.x >= 120 { stand(drawers, x: television.x - 116, depth: 9, on: canvas) }
        }
        if let spot = bedSpot { stand(bed, x: spot.x, depth: spot.depth, on: canvas) }
        // The rug goes under the unit that holds the television.
        canvas.draw(rug, x: television.midX - Int(rug.size.width) / 2 + 8, y: television.maxY + 1)
        let unit = hour == .night ? frame.platform(.roomStandSmallNight, .roomStandMediumNight, .roomStandLargeNight)
            : frame.platform(.roomStandSmall, .roomStandMedium, .roomStandLarge)
        if let unit {
            canvas.shade(x: unit.x + 2, y: television.maxY + 6, width: Int(unit.sprite.size.width) + 2)
            canvas.draw(unit.sprite, x: unit.x, y: unit.y)
        }
        paintClutter(around: television, on: canvas)
        paintGlow(lamp: lampX, depth: 5, on: canvas)
    }

    /// Over the set and in whatever wall there is beside it.
    private func paintPosters(around television: FGSceneBox, on canvas: FGPixelCanvas) {
        let bodyTop = television.y + 17, right = frame.width - television.maxX
        if frame.isShort {
            if let column = frame.column, frame.width - column.maxX >= 40 { canvas.draw(.roomPosterRocket, x: column.maxX + 4, y: bodyTop) }
        } else if frame.isWide {
            if television.x >= 50 { canvas.draw(.roomPosterGiant, x: television.x - 46, y: bodyTop + 2) }
            if television.x >= 100 { canvas.draw(.roomMap, x: television.x - 100, y: bodyTop + 10) }
            if let column = frame.column, frame.width - column.maxX >= 46 { canvas.draw(.roomPosterRocket, x: column.maxX + 8, y: column.y + 4) }
        } else {
            let top = frame.sky + frame.header + 4
            if bodyTop - top >= 44, let window = frame.window(.roomWindowDay) {
                canvas.draw(.roomPosterRocket, x: window.x + 100, y: top + 5)
                if window.x + 176 <= frame.width { canvas.draw(.roomPosterPad, x: window.x + 140, y: top + 10) }
            }
            // After the window, when it hangs on this side.
            let window = frame.window(.roomWindowDay).flatMap { $0.x > television.midX ? $0.x + Int(FGSprite.roomWindowDay.size.width) - television.maxX : nil }
            let free = window.map { $0 + 10 } ?? 22
            if right >= free + 38 { canvas.draw(.roomPosterGiant, x: television.maxX + free, y: bodyTop + 6) }
            if right >= free + 108 { canvas.draw(.roomMap, x: television.maxX + free + 50, y: bodyTop + 14) }
        }
    }

    /// What nobody has put away, as far as the floor goes.
    private func paintClutter(around television: FGSceneBox, on canvas: FGPixelCanvas) {
        let front = frame.front - floor - 3
        if frame.isShort { return }
        if frame.kind == .launch {
            // Below the words, which take the middle.
            guard front >= 150 else { return }
            stand(.roomCases, x: television.x + 8, depth: 116, on: canvas)
            stand(.roomCar, x: television.midX + 4, depth: 146, on: canvas)
            stand(.roomSkate, x: television.maxX - 50, depth: 122, on: canvas)
        } else if frame.isWide {
            if front >= 26 {
                stand(.roomCases, x: television.x - 14, depth: min(front, 34), on: canvas)
                stand(.roomSnack, x: television.maxX - 20, depth: min(front, 32), on: canvas)
                stand(.roomSkate, x: television.maxX + 26, depth: min(front, 38), on: canvas)
            }
            if let spot = bedSpot, spot.x - television.maxX > 150 { stand(.roomBag, x: spot.x - 46, depth: min(front, 18), on: canvas) }
        } else {
            // Only low things fit between the buttons and the edge.
            canvas.stand(frame.underButtons([.roomSpare, .roomCar]), floor: floor)
        }
    }

    private func paintPage(on canvas: FGPixelCanvas) {
        guard let stage = frame.stage else { return }
        if stage.x >= 60 { canvas.draw(.roomPosterGiant, x: stage.x - 52, y: max(frame.sky + 34, stage.y + 20)) }
        canvas.draw(rug, x: stage.midX - Int(rug.size.width) / 2, y: stage.maxY - 20)
        if stage.x >= 34 {
            stand(.roomLamp, x: stage.x - 32, depth: 6, on: canvas)
            paintGlow(lamp: stage.x - 32, depth: 6, on: canvas)
        }
    }

    private func paintBackdrop(on canvas: FGPixelCanvas) {
        if frame.isLow {
            // Beside the sample, when there is wall left.
            guard frame.width >= 300 else { return }
            canvas.draw(.roomPosterRocket, x: frame.width - 100, y: 5)
            canvas.draw(.roomPosterPad, x: frame.width - 54, y: 10)
            return
        }
        let middle = frame.width / 2, lampX = max(2, middle - 128)
        if middle >= 90 {
            canvas.draw(.roomPosterGiant, x: middle - 92, y: floor - 116)
            canvas.draw(.roomPosterPad, x: middle + 56, y: floor - 108)
        }
        stand(.roomLamp, x: lampX, depth: 6, on: canvas)
        stand(drawers, x: middle - 32, depth: 8, on: canvas)
        if middle >= 200 { stand(bed, x: middle + 60, depth: 24, on: canvas) }
        canvas.draw(rug, x: middle - Int(rug.size.width) / 2, y: floor + 30)
        paintGlow(lamp: lampX, depth: 6, on: canvas)
    }

    /// The lamp lights the room when the day goes.
    private func paintGlow(lamp x: Int, depth: Int, on canvas: FGPixelCanvas) {
        guard hour != .day else { return }
        canvas.glow(x: x + 13, y: floor + depth - 84, radius: hour == .night ? 74 : 56, color: 0xFFC02E, strength: hour == .night ? 0.36 : 0.22)
    }

    // MARK: What moves

    var ornaments: [FGOrnament] {
        guard frame.isLivingRoom else { return [] }
        var all = [lights]
        if let drawersX {
            let shapes: [FGSprite] = [.roomLava1, .roomLava2, .roomLava3, .roomLava4]
            all.append(FGOrnament(id: "lava", x: drawersX + 40, y: floor + 9 - 56 - 27, steps: shapes.map { .init(sprite: $0, seconds: 0.9) }))
        }
        if let spot = bedSpot {
            // Someone under the bed looks out now and then.
            all.append(FGOrnament(id: "eyes", x: spot.x + 44, y: floor + spot.depth - 8, steps: [
                .init(sprite: .roomEyesOpen, seconds: 3.2), .init(sprite: .roomEyesShut, seconds: 0.14), .init(sprite: .roomEyesOpen, seconds: 1.6),
                .init(sprite: .roomEyesSide, seconds: 1.8), .init(sprite: .roomEyesShut, seconds: 0.14), .init(sprite: nil, seconds: 5),
                .init(sprite: .roomEyesShut, seconds: 0.2),
            ]))
        }
        return all
    }

    /// The string of coloured bulbs, over the window or along the wall.
    private var lights: FGOrnament {
        let string: [FGSprite] = [.roomLights1, .roomLights2, .roomLights3], tile = Int(FGSprite.roomLights1.size.width)
        var x = 0, y = frame.sky + frame.header, width = frame.width
        if frame.isShort {
            y = 0
            width = frame.title.map { $0.x - 4 } ?? frame.width
        } else if frame.kind == .launch {
            y = frame.sky
        } else if frame.isWide, let title = frame.title, let window = frame.window(.roomWindowDay), window.y > title.maxY {
            // Along the wall, over a window that hangs under the header.
            y = window.y + 2
        } else if frame.isWide, let window = frame.window(.roomWindowDay) {
            // Whole strings, from the end of the title.
            width = max(1, min(3, (frame.width - 260) / tile)) * tile
            x = max(window.x + 44 - width / 2, (frame.title?.maxX ?? -width) + 4)
            y = frame.sky + 1
        }
        return FGOrnament(id: "lights", x: x, y: y, steps: string.map { .init(sprite: $0, seconds: 0.7) }, width: width)
    }
}
