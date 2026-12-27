import PlayerCore
import SwiftUI

/// A rooftop in the city: laundry in the wind, aerials, a cat who owns the
/// parapet and, below, the front of the building with its neighbours at home.
struct FGRooftop: FGPlace {
    let frame: FGSceneFrame
    let hour: AppLandscape

    static func look(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: hour.skyTop, bottom: hour.pick(0x7E443C, 0x653648, 0x352B4C), buttonFace: hour.buttonFace,
            ground: hour.pick(.roofBricksDay, .roofBricksDusk, .roofBricksNight), edge: hour.pick(.roofEdgeDay, .roofEdgeDusk, .roofEdgeNight),
            shelf: hour == .night ? .roofShelfNight : .roofShelf, light: .roofShade,
            name: 0xFFFFFF, time: 0xFFDDA6,
            sign: .init(board: .roofBoard, text: 0xFFFFFF, count: 0xFFE08A, shadow: 0x1B3160, chain: 0xB9CAD9),
            besideSign: [.roofNumber, .roofBasket], lamp: .roofBulb, atEnd: [.roofBasket, .roofSconce],
            trinkets: finds, finale: 2 * 58 * fgPixel,
            stall: .init(
                awning: .roofAwning, inside: hour.pick(0x3A2A3E, 0x33233E, 0x1D1734), stripe: hour.pick(0x46344A, 0x3E2C4A, 0x261F42),
                board: .roofBoard, counter: .roofCounter, name: 0xFFFFFF, time: 0xFFE08A, shadow: 0x1B2740
            ),
            pedestal: .roofVent, boards: .roofShutter, outfit: .outfitRooftop
        )
    }

    private static let finds: [FGSprite] = [
        .roofGeranium, .roofTaxi, .roofPigeon, .roofSkateboard, .roofCactus, .roofHeadphones, .roofPizza, .roofBirdhouse, .roofCoffee,
        .roofCamera, .roofCone, .roofSkate, .roofCan,
    ]

    static let hasDepths = true

    /// The neighbours of the last floor, with their lights on.
    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {
        let panes: [FGSprite] = [.roofPane2, .roofPane1, .roofPane3, .roofPane4], width = Int(panes[0].size.width), pitch = width + 26
        let count = max(2, (canvas.width - 20) / pitch), start = (canvas.width - count * pitch + 26) / 2, top = min(26, canvas.height - 76)
        for index in 0..<count {
            let x = start + index * pitch
            canvas.glow(x: x + width / 2, y: top + 30, radius: 50, color: 0xFFC766, strength: hour.pick(0.1, 0.2, 0.32))
            canvas.draw(panes[index % panes.count], x: x, y: top)
        }
    }

    private var floor: Int { frame.floor }
    /// The top of the parapet: the city begins there.
    private var parapet: Int { floor - (frame.isLow ? floor / 3 : frame.kind == .search ? 14 : 44) }

    // MARK: Where things go

    private var tank: FGSprite { hour.pick(.roofTankDay, .roofTankDusk, .roofTankNight) }
    private var aerial: FGSprite { hour.pick(.roofAerialDay, .roofAerialDusk, .roofAerialNight) }
    private var cooler: FGSprite { hour.pick(.roofCoolerDay, .roofCoolerDusk, .roofCoolerNight) }
    private var chimney: FGSprite { hour.pick(.roofChimneyDay, .roofChimneyDusk, .roofChimneyNight) }
    private var jungle: FGSprite { hour.pick(.roofJungleDay, .roofJungleDusk, .roofJungleNight) }
    private var pole: FGSprite { hour.pick(.roofPoleDay, .roofPoleDusk, .roofPoleNight) }
    private var tower: FGSprite { hour.pick(.roofTowerDay, .roofTowerDusk, .roofTowerNight) }

    /// The left of the clothes line, with its two poles outside.
    private var laundry: (x: Int, depth: Int)? {
        let needed = 82 + 24
        switch frame.kind {
        case .search, .page: return nil
        case .backdrop: return frame.isLow ? nil : (frame.width / 2 - 52, 18)
        case .library, .launch:
            guard frame.television != nil, !frame.isShort else { return nil }
            if let gap = frame.gap, gap.count >= 104 { return ((gap.lowerBound + gap.upperBound) / 2 - 41, 2) }
            if frame.sides.right.count >= needed { return (frame.sides.right.lowerBound + 14, 4) }
            if frame.sides.left.count >= needed { return (frame.sides.left.upperBound - 96, 4) }
            return nil
        }
    }

    /// The building with the sign, always behind the television's top.
    private var sign: (x: Int, y: Int)? {
        let size = tower.size, width = Int(size.width), y = parapet - Int(size.height) + 6
        switch frame.kind {
        case .search: return nil
        case .page: return frame.stage.map { (min($0.maxX - 70, frame.width - width - 10), max(frame.sky + 32, y)) }
        case .backdrop: return frame.isLow ? nil : (frame.width / 2 + 26, y)
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return nil }
            let top = frame.sky + frame.header + 2
            if frame.isWide {
                let high = max(frame.sky + 3, min(y, television.y - 22)), x = television.maxX - width - 16
                guard let title = frame.title, let column = frame.column else { return (x, high) }
                // Beside the name, never behind it.
                if column.x - title.maxX >= width + 10 { return (max(x, title.maxX + 5), high) }
                let low = max(top, y)
                if let gap = frame.gap { return ((gap.lowerBound + gap.upperBound - width) / 2, low) }
                // Over the words when it is seen whole there.
                return (column.y - low >= 40 ? column.x + 4 : television.maxX - width, low)
            }
            // Its sign, whole, between the header and the set.
            return television.y + 17 - top >= 30 ? (television.x + 8, max(top, min(y, television.y - 18))) : nil
        }
    }

    /// High over the roofs and clear of the sign.
    private var orb: (x: Int, y: Int) {
        var x = frame.sun.x
        if frame.isLivingRoom { x = frame.isWide ? x : min(frame.width - 44, x + 24) } else if let sign, sign.x < x + 31 { x = max(20, sign.x - 48) }
        return (x, max(2, frame.isLivingRoom && !frame.isWide ? frame.sky + frame.header - 6 : 0, min(frame.sun.y, parapet - 128)))
    }

    private var standing: [FGStanding] {
        switch frame.kind {
        case .search: return []
        case .page:
            guard let stage = frame.stage else { return [] }
            return [.init(sprite: aerial, x: stage.x >= 34 ? stage.x - 38 : -14, depth: 0), .init(sprite: chimney, x: frame.width - 30, depth: -2)]
        case .backdrop:
            guard !frame.isLow else { return [] }
            let middle = frame.width / 2
            var things = [FGStanding(sprite: tank, x: middle - 122, depth: 4), .init(sprite: jungle, x: middle - 92, depth: 70), .init(sprite: cooler, x: middle + 44, depth: 40)]
            if middle >= 170 { things += [.init(sprite: aerial, x: middle + 118, depth: 2), .init(sprite: chimney, x: middle - 170, depth: 6), .init(sprite: jungle, x: middle + 100, depth: 66)] }
            return things
        case .library, .launch:
            guard let television = frame.television else { return [] }
            let sides = frame.sides
            guard frame.isWide || television.x >= 40 else {
                return [.init(sprite: aerial, x: -10, depth: 0), .init(sprite: chimney, x: frame.width - 22, depth: 0)]
            }
            var left = sides.left, right = sides.right
            if let laundry {
                if left.contains(laundry.x) { left = 0..<max(0, laundry.x - 12) }
                if right.contains(laundry.x) { right = min(right.upperBound, laundry.x + 96)..<right.upperBound }
            }
            var things = frame.row([aerial, tank, jungle, chimney], in: left, fromRight: true, air: 4, depths: [2, 0, 14, 2])
            if things.isEmpty, left.upperBound == sides.left.upperBound { things.append(.init(sprite: aerial, x: television.x - 30, depth: 0)) }
            if let gap = frame.gap, gap.count >= 60, gap.count < 104 { things.append(.init(sprite: chimney, x: gap.upperBound - 38, depth: 0)) }
            if let column = frame.column, let depth = frame.corner(for: 40) {
                things.append(.init(sprite: cooler, x: column.x + column.width / 2 - 66, depth: depth - 2))
                things.append(.init(sprite: jungle, x: column.x + column.width / 2 + 10, depth: depth))
            }
            things += frame.row([tank, jungle, chimney, aerial], in: right, fromRight: false, air: 4, depths: [0, 14, 2])
            return things
        }
    }

    // MARK: Painting

    func paint(on canvas: FGPixelCanvas) {
        canvas.sky(hour.sky, to: parapet - (frame.kind == .search ? 0 : 20))
        if hour == .night { canvas.stars(to: max(20, parapet - 90), seed: 19, apart: 240) }
        let place = orb
        if frame.kind != .search, !frame.isShort || frame.kind == .launch { canvas.draw(.orb(hour), x: place.x, y: place.y) }
        canvas.clouds(hour, from: max(4, frame.sky / 2), to: parapet - 74, seed: 27, taken: [place.x..<place.x + 31])
        let far = hour.pick(FGSprite.roofFarDay, .roofFarDusk, .roofFarNight), near = hour.pick(FGSprite.roofNearDay, .roofNearDusk, .roofNearNight)
        canvas.tile(far, y: parapet - Int(far.size.height) + 22)
        if let sign {
            canvas.draw(tower, x: sign.x, y: sign.y)
            if frame.kind == .backdrop { canvas.draw(.roofNeonOn, x: sign.x, y: sign.y + 2) }
            if hour != .day { canvas.glow(x: sign.x + 35, y: sign.y + 16, radius: 46, color: 0xFF6FA8, strength: hour.pick(0, 0.16, 0.3)) }
        }
        canvas.tile(near, y: parapet - Int(near.size.height) + 30)
        let wall = hour.pick(FGSprite.roofParapetDay, .roofParapetDusk, .roofParapetNight)
        canvas.tile(wall, y: parapet, height: 44)
        canvas.tile(hour.pick(.roofTerraceDay, .roofTerraceDusk, .roofTerraceNight), y: frame.kind == .search || frame.isLow ? parapet + 20 : floor)
        if frame.kind != .search, !frame.isLow { for row in 0..<3 { canvas.rect(0, floor + row, frame.width, 1, 0x1D1230, alpha: 0.3 - 0.1 * CGFloat(row)) } }
        lights(on: canvas)
        canvas.stand(standing, floor: floor)
        if let laundry { line(on: canvas, x: laundry.x, bottom: floor + laundry.depth) }
        if frame.kind == .page, let stage = frame.stage { canvas.shade(x: stage.x, y: stage.maxY - 4, width: 104) }
        guard let television = frame.television, let pallet else { return }
        canvas.shade(x: pallet.x + 4, y: television.maxY + 6, width: Int(pallet.sprite.size.width) - 4, alpha: 0.36)
        canvas.draw(pallet.sprite, x: pallet.x, y: pallet.y)
        canvas.stand(frame.clutter([.roofCoffee, .roofSkateboard, .roofCan]), floor: floor)
    }

    private func line(on canvas: FGPixelCanvas, x: Int, bottom: Int) {
        let top = bottom - Int(pole.size.height), clothes = clothes(hour)
        for left in [x - 14, x + 78] { canvas.shade(x: left + 1, y: bottom - 3, width: 18); canvas.draw(pole, x: left, y: top) }
        canvas.rect(x - 2, top + 5, 86, 1, 0xF1DBB4)
        if frame.kind == .backdrop { canvas.draw(clothes[0], x: x, y: top + 3) }
    }

    /// Bulbs from one side to the other, over the television.
    private func lights(on canvas: FGPixelCanvas) {
        let y: Int, width = frame.width
        switch frame.kind {
        case .search, .page: return
        case .backdrop:
            guard !frame.isLow else { return }
            y = floor - 96
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return }
            y = frame.isWide ? television.y + 22 : television.y + 10
        }
        let colors: [UInt32] = [0xFFC02E, 0xF26B3A, 0x54D0C0, 0xFF6FA8], span = 96
        for x in 0..<width {
            let t = Double(x % span) / Double(span), sag = Int(4 * 11 * t * (1 - t))
            canvas.rect(x, y + sag, 1, 1, hour == .day ? 0x3A3352 : 0x1A1434)
        }
        for (index, x) in stride(from: 8, to: width, by: 16).enumerated() {
            let t = Double(x % span) / Double(span), hang = y + Int(4 * 11 * t * (1 - t)) + 1, color = colors[index % colors.count]
            canvas.rect(x - 1, hang, 3, 1, 0x2B1D3A)
            canvas.rect(x - 1, hang + 1, 3, 3, color)
            canvas.rect(x - 1, hang + 1, 1, 2, 0xFFF6DF)
            if hour != .day { canvas.glow(x: x, y: hang + 2, radius: 13, color: color, strength: hour.pick(0, 0.36, 0.5)) }
        }
    }

    private var pallet: (sprite: FGSprite, x: Int, y: Int)? {
        hour == .night ? frame.platform(.roofPalletSmallNight, .roofPalletMediumNight, .roofPalletLargeNight) : frame.platform(.roofPalletSmall, .roofPalletMedium, .roofPalletLarge)
    }

    // MARK: What moves

    private func clothes(_ hour: AppLandscape) -> [FGSprite] {
        hour.pick(
            [.roofClothes1Day, .roofClothes2Day, .roofClothes3Day], [.roofClothes1Dusk, .roofClothes2Dusk, .roofClothes3Dusk],
            [.roofClothes1Night, .roofClothes2Night, .roofClothes3Night]
        )
    }

    var ornaments: [FGOrnament] {
        guard frame.kind != .backdrop else { return [] }
        var all: [FGOrnament] = []
        if let sign {
            // It has needed a new tube for years.
            all.append(FGOrnament(id: "neon", x: sign.x, y: sign.y + 2, steps: [
                .init(sprite: .roofNeonOn, seconds: 4.6), .init(sprite: .roofNeonOff, seconds: 0.1), .init(sprite: .roofNeonOn, seconds: 0.2),
                .init(sprite: .roofNeonOff, seconds: 0.5), .init(sprite: .roofNeonOn, seconds: 2.8),
            ]))
        }
        if let laundry {
            let wind = clothes(hour), y = floor + laundry.depth - Int(pole.size.height) + 3
            all.append(FGOrnament(id: "laundry", x: laundry.x, y: y, steps: [
                .init(sprite: wind[0], seconds: 1.4), .init(sprite: wind[1], seconds: 0.5), .init(sprite: wind[2], seconds: 0.6),
                .init(sprite: wind[1], seconds: 0.4), .init(sprite: wind[2], seconds: 0.5), .init(sprite: wind[1], seconds: 0.6),
            ]))
        }
        if let cat { all.append(cat) }
        return all
    }

    /// It sits on the parapet and minds its tail.
    private var cat: FGOrnament? {
        let x: Int
        switch frame.kind {
        case .search, .backdrop: return nil
        case .page: x = (frame.stage?.maxX ?? frame.width) - 74
        case .library, .launch:
            guard let television = frame.television, !frame.isShort else { return nil }
            let side = frame.gap.map { $0.lowerBound..<$0.upperBound } ?? frame.sides.right
            guard side.count >= 20 else { return nil }
            x = laundry.map { side.contains($0.x) } == true && frame.gap == nil ? side.lowerBound + 104 : television.maxX - 1
            guard x + 26 <= frame.width + 6 else { return nil }
        }
        return FGOrnament(id: "cat", x: x, y: parapet - 23, steps: [
            .init(sprite: .roofCat1, seconds: 2.6), .init(sprite: .roofCat2, seconds: 0.3), .init(sprite: .roofCat3, seconds: 0.7), .init(sprite: .roofCat2, seconds: 0.3),
            .init(sprite: .roofCat1, seconds: 1.2), .init(sprite: .roofCat2, seconds: 0.3), .init(sprite: .roofCat3, seconds: 0.4), .init(sprite: .roofCat2, seconds: 0.3),
        ])
    }
}
