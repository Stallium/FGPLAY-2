import SwiftUI

/// The landscapes of «Fondo» that are painted for each screen, whole pixel by
/// whole pixel, instead of enlarging a picture. They have no hour and nothing
/// in them moves.
struct FGVista {
    private let canvas: FGPixelCanvas
    private let width: Int
    private let height: Int
    private let middle: Int
    /// There is room beside what is in the middle.
    private let isWide: Bool
    /// Where the sky meets what is under it.
    private let line: Int

    private init(_ canvas: FGPixelCanvas) {
        self.canvas = canvas
        width = canvas.width
        height = canvas.height
        middle = canvas.width / 2
        isWide = canvas.width >= 300
        line = max(height * (height > width ? 46 : 60) / 100, min(height - 56, 146))
    }

    /// What paints a scene, or nil when it is a picture.
    static func painter(for scene: FGPixelScene) -> ((FGPixelCanvas) -> Void)? {
        switch scene {
        case .crystalGrotto: { FGVista($0).crystalGrotto() }
        case .moonCastle: { FGVista($0).moonCastle() }
        case .lavaRealm: { FGVista($0).lavaRealm() }
        case .forestRuins: { FGVista($0).forestRuins() }
        case .skyIslands: { FGVista($0).skyIslands() }
        case .mushroomVillage: { FGVista($0).mushroomVillage() }
        case .aurora: { FGVista($0).aurora() }
        case .desertTemple: { FGVista($0).desertTemple() }
        case .skySanctuary: { FGVista($0).skySanctuary() }
        case .sunkenCity: { FGVista($0).sunkenCity() }
        case .meadow, .starLake, .forest, .beach, .snow, .desert, .neon, .crystal, .space, .ocean, .autumn, .volcano: nil
        }
    }

    /// A telephone on its side: there is hardly any ground.
    private var isShort: Bool { height < 240 }

    // MARK: Pieces

    /// A strip from side to side and, below it, one colour.
    private func strip(_ sprite: FGSprite, y: Int, then below: UInt32? = nil) {
        let tall = Int(sprite.size.height)
        if y < height, y + tall > 0 {
            // Centred, so every screen shows the same part of it.
            let wide = Int(sprite.size.width)
            for x in stride(from: (middle - wide / 2) % wide - wide, to: width, by: wide) { canvas.draw(sprite, x: x, y: y) }
        }
        if let below { canvas.rect(0, y + tall, width, height - y - tall, below) }
    }

    /// Something whose foot is at `bottom`, `x` columns from the middle.
    private func put(_ sprite: FGSprite, _ x: Int, bottom: Int) {
        canvas.draw(sprite, x: middle + x, y: bottom - Int(sprite.size.height))
    }

    /// The same, with its shadow on the ground.
    private func stand(_ sprite: FGSprite, _ x: Int, bottom: Int) {
        canvas.stand([FGStanding(sprite: sprite, x: middle + x, depth: 0)], floor: bottom)
    }

    /// Light that comes out of a door and lies on the ground, wider as it goes.
    private func spill(y: Int, width half: Int, rows: Int, color: UInt32, strength: CGFloat) {
        for row in 0..<rows {
            let reach = half + row * 2 / 3, step = CGFloat(4 - row * 4 / rows) / 4
            canvas.rect(middle - reach, y + row, reach * 2, 1, color, alpha: strength * step)
        }
    }

    /// Loose lights: fireflies, embers or bubbles of light.
    private func sparks(_ count: Int, seed: Int, from top: Int, to bottom: Int, tones: [UInt32], halo: Bool = true) {
        guard bottom > top else { return }
        var dice = FGDice(seed)
        for index in 0..<count * max(1, width / 200) {
            let x = dice.roll(width), y = top + dice.roll(bottom - top), tone = tones[index % tones.count]
            if halo, index % 3 == 0 {
                canvas.rect(x - 1, y - 2, 4, 6, tone, alpha: 0.18)
                canvas.rect(x - 2, y - 1, 6, 4, tone, alpha: 0.18)
            }
            canvas.rect(x, y, index % 3 == 0 ? 2 : 1, index % 3 == 0 ? 2 : 1, tone)
        }
    }

    // MARK: Gruta de cristal

    private func crystalGrotto() {
        canvas.tile(.grottoWall, y: 0)
        strip(.grottoRoofFar, y: max(0, line - 250))
        canvas.glow(x: middle, y: line - 36, radius: 150, color: 0x35A6BC, strength: 0.34)
        put(.grottoChamber, -108, bottom: line + 14)
        strip(.grottoLake, y: line, then: 0x1A2450)
        canvas.glitter(x: middle, from: line, to: line + 110, color: 0xC8FBEA, seed: 4)
        if isWide {
            put(.grottoGiants, 118, bottom: line + 30)
            put(.grottoCluster, -196, bottom: line + 12)
            put(.grottoCluster, 250, bottom: line + 62)
        } else {
            put(.grottoCluster, 34, bottom: line + 26)
        }
        put(.grottoGiants, isWide ? -300 : -112, bottom: line + (isWide ? 58 : 66))
        put(.grottoSprig, isWide ? -58 : 58, bottom: line + 84)
        let shore = max(line + 60, height - 84)
        strip(.grottoShore, y: shore, then: 0x1E163E)
        for (sprite, x, deep) in [(FGSprite.grottoCluster, 22, 40), (.grottoSprig, -78, 36), (.grottoSprig, -190, 44), (.grottoCluster, -330, 48), (.grottoSprig, 214, 46), (.grottoCluster, 330, 38)] {
            put(sprite, x, bottom: shore + deep)
        }
        strip(.grottoRoof, y: 0)
        sparks(16, seed: 9, from: 90, to: height - 30, tones: [0x8FF3EE, 0xD9A8FF, 0xFFB4E4])
    }

    // MARK: Castillo nocturno

    private func moonCastle() {
        canvas.sky([0x11143A, 0x1A2052, 0x27306E, 0x39468C, 0x5163AA], to: line - 20)
        canvas.stars(to: line - 60, seed: 12, tones: [0xF6F4FF, 0xB9C4EE, 0x7E8CCB], apart: 200)
        let moon = isWide ? middle - 190 : 10, top = max(6, line - 210)
        canvas.glow(x: moon + 33, y: top + 33, radius: 76, color: 0xC3CAEC, strength: 0.22)
        canvas.draw(.royalMoon, x: moon, y: top)
        canvas.clouds(.night, from: 20, to: line - 90, seed: 6, taken: [middle - 90..<middle + 100, moon..<moon + 66])
        strip(.royalPeaks, y: line - 100)
        strip(.royalLake, y: line, then: 0x1C2452)
        canvas.glitter(x: moon + 33, from: line, to: line + 80, color: 0xF6F4FF, seed: 5)
        put(.royalCastle, -98, bottom: max(line + 30, 206))
        let terrace = max(line + 44, height * 70 / 100)
        strip(.royalPines, y: terrace - 44)
        strip(.royalTerrace, y: terrace, then: 0x343C6C)
        for x in stride(from: isWide ? -230 : -92, through: isWide ? 230 : 92, by: isWide ? 152 : 160) {
            canvas.glow(x: middle + x + 12, y: terrace - 26, radius: 40, color: 0xFFC02E, strength: 0.34)
            put(.royalLamp, x, bottom: terrace + 8)
        }
        if !isShort { stand(.royalFountain, -52, bottom: min(height - 6, terrace + 98)) }
        sparks(5, seed: 3, from: terrace + 50, to: height - 10, tones: [0xFFE08A])
    }

    // MARK: Reino de lava

    private func lavaRealm() {
        canvas.sky([0x260A1E, 0x431026, 0x741C2C, 0xB23A2E, 0xE96E34], to: line)
        let crater = isWide ? middle - 190 : middle - 62
        canvas.glow(x: crater, y: line - 124, radius: 96, color: 0xFF7A2A, strength: 0.42)
        canvas.draw(.lavaSmoke, x: crater - 14, y: line - 206)
        canvas.draw(.lavaVolcano, x: crater - 105, y: line - 128)
        strip(.lavaPeaks, y: line - 74)
        canvas.tile(.lavaRiver, y: line)
        canvas.glow(x: middle + 20, y: line - 8, radius: 130, color: 0xFFC02E, strength: 0.3)
        put(.lavaFort, isWide ? -30 : -58, bottom: line + 44)
        let near = max(line + 70, height - 116)
        strip(.lavaBasalt, y: near, then: 0x481D2E)
        sparks(26, seed: 7, from: 30, to: near + 30, tones: [0xFFC02E, 0xFF7A2A, 0xFFF0A8])
    }

    // MARK: Ruinas del bosque

    private func forestRuins() {
        canvas.sky([0x5A4F92, 0x7A66A8, 0xA585BE, 0xD0A6CC, 0xF2C8CE], to: line + 10)
        strip(.ruinWoodFar, y: line - 196)
        canvas.rect(0, 0, width, max(0, line - 196), 0x6A6098)
        canvas.glow(x: middle, y: line - 70, radius: 150, color: 0x8FF0F0, strength: 0.42)
        strip(.ruinWood, y: line - 214)
        canvas.rect(0, 0, width, max(0, line - 214), 0x463C6C)
        strip(.ruinFloor, y: line - 6, then: 0x1F4E48)
        if isWide {
            stand(.ruinPillar, -168, bottom: line + 12)
            stand(.ruinPillar, 142, bottom: line + 20)
            stand(.ruinPillar, 236, bottom: line + 60)
        }
        stand(.ruinGate, -75, bottom: line + 22)
        spill(y: line + 23, width: 40, rows: 64, color: 0x8FF0F0, strength: 0.26)
        if !isWide { stand(.ruinPillar, 58, bottom: line + 78) }
        canvas.draw(.ruinTree, x: 0, y: max(0, line + 104 - Int(FGSprite.ruinTree.size.height)))
        strip(.ruinCanopy, y: min(0, line - 200))
        sparks(20, seed: 5, from: line - 90, to: height - 20, tones: [0xFFE08A, 0xBFF6F6, 0xFFF6DF])
    }

    // MARK: Islas del cielo

    private func skyIslands() {
        canvas.sky([0x4FA8E0, 0x6EBEEA, 0x94D4F0, 0xBCE6F4, 0xE4F6F4], to: line + 20)
        let orb = FGSprite.orb(.day)
        // On a phone, under the clock of the system and the logo.
        canvas.draw(orb, x: isWide ? middle + 130 : 8, y: max(10, line - (isWide ? 206 : 140)))
        canvas.clouds(.day, from: 14, to: line - 70, seed: 21, taken: [middle - 70..<middle + 70])
        strip(.isleCloudsFar, y: line - 10, then: 0xB0DBEB)
        if isWide {
            put(.isleMedium, -300, bottom: line + 10)
            put(.isleSmall, 262, bottom: line - 66)
            put(.isleMedium, 166, bottom: line + 40)
            put(.isleSmall, -176, bottom: line + 62)
            canvas.draw(.isleBridge, x: middle + 82, y: line - 40)
        } else {
            put(.isleMedium, 20, bottom: line + 132)
            put(.isleSmall, -98, bottom: line + 104)
        }
        put(.isleBig, -100, bottom: max(line + 58, 212))
        let near = max(line + 70, height * 72 / 100)
        strip(.isleClouds, y: near, then: 0xB8E0EE)
        if isWide { put(.isleSmall, 60, bottom: near + 26) }
    }

    // MARK: Aldea de las setas

    private func mushroomVillage() {
        canvas.sky([0x2B2258, 0x4A3278, 0x7A4690, 0xB8649C, 0xF09A94], to: line - 10)
        canvas.stars(to: line - 100, seed: 8, tones: [0xFFF6DF, 0xD8C0F0, 0x9A86CC], apart: 220)
        strip(.shroomHills, y: line - 96)
        strip(.shroomLawn, y: line - 6, then: 0x284E54)
        if isWide {
            stand(.shroomHut, -250, bottom: line + 6)
            stand(.shroomCottage, 130, bottom: line + 14)
            stand(.shroomHut, 250, bottom: line + 40)
            stand(.shroomCottage, -206, bottom: line + 62)
        }
        for x in isWide ? [-262, -134, 50, 178] : [12] { canvas.draw(.shroomGarland, x: middle + x, y: line - (isWide ? 104 : 66)) }
        let home = isWide ? -74 : -96
        canvas.draw(.shroomPath, x: middle + home + 10, y: line + 20)
        canvas.glow(x: middle + home + 66, y: line - 12, radius: 78, color: 0xFFC02E, strength: 0.3)
        stand(.shroomHouse, home, bottom: line + 22)
        if !isWide {
            stand(.shroomCottage, 18, bottom: line + 58)
            stand(.shroomHut, -100, bottom: line + 116)
        }
        for (x, deep) in isWide ? [(-116, 70), (84, 62), (200, 96), (-296, 100)] : [(62, 112), (-94, 160)] {
            canvas.glow(x: middle + x + 15, y: line + deep - 42, radius: 52, color: 0xFFE08A, strength: 0.34)
            stand(.shroomLamp, x, bottom: line + deep)
        }
        sparks(12, seed: 15, from: line - 60, to: height - 20, tones: [0xFFE08A, 0xF9B0D8])
    }

    // MARK: Aurora boreal

    private func aurora() {
        canvas.sky([0x0B1236, 0x10204E, 0x173266, 0x23507E, 0x3B7C98], to: line - 20)
        canvas.stars(to: line - 80, seed: 19, tones: [0xF2F8FF, 0xA9C4EE, 0x6C86BE], apart: 170)
        strip(.polarAurora, y: line - 262)
        strip(.polarPeaks, y: line - 106)
        strip(.polarLake, y: line, then: 0x2E4684)
        canvas.glitter(x: middle, from: line, to: line + 60, color: 0xA8F5DC, seed: 6)
        let snow = line + 34
        strip(.polarSnow, y: snow, then: 0x879FD2)
        let pines: [(FGSprite, Int, Int)] = isWide
            ? [(.polarPineSmall, -300, 14), (.polarPine, -258, 34), (.polarPineSmall, -196, 24), (.polarPineSmall, 176, 10), (.polarPine, 214, 30), (.polarPine, 284, 60), (.polarPine, -330, 78)]
            : [(.polarPine, -106, 24), (.polarPineSmall, -66, 34), (.polarPineSmall, 66, 14), (.polarPine, 62, 92)]
        for (sprite, x, deep) in pines { stand(sprite, x, bottom: snow + deep) }
        let igloo = isWide ? -54 : -46
        canvas.glow(x: middle + igloo + 80, y: snow + 44, radius: 58, color: 0xFFC02E, strength: 0.3)
        stand(.polarIgloo, igloo, bottom: min(height - 3, snow + 58))
        stand(.polarPenguins, isWide ? 84 : -84, bottom: min(height - 4, snow + 98))
    }

    // MARK: Templo del desierto

    private func desertTemple() {
        canvas.sky([0x6A3C7C, 0xA04E80, 0xD8687A, 0xF58F68, 0xFFC27A], to: line - 6)
        let sun = isWide ? middle - 160 : middle - 55, top = isWide ? line - 150 : line - 186
        canvas.glow(x: sun + 55, y: top + 55, radius: 112, color: 0xFFE9A8, strength: 0.3)
        canvas.draw(.duneSun, x: sun, y: top)
        canvas.clouds(.dusk, from: 16, to: line - 120, seed: 31, taken: [sun..<sun + 110, middle - 60..<middle + 60])
        strip(.dunePyramids, y: line - 58)
        strip(.duneSand, y: line - 14, then: 0xC8713F)
        stand(.duneTemple, -110, bottom: line + 24)
        let palms: [(FGSprite, Int, Int)] = isWide
            ? [(.beachPalmTallDusk, -196, 40), (.beachPalmSmallDusk, -246, 58), (.beachPalmTallDusk, 150, 52), (.beachPalmSmallDusk, 226, 34)]
            : [(.beachPalmSmallDusk, 44, 78), (.beachPalmTallDusk, -112, 92)]
        for (sprite, x, deep) in palms { stand(sprite, x, bottom: line + deep) }
        put(.duneOasis, isWide ? 96 : -72, bottom: line + (isWide ? 104 : 122))
        stand(.duneCat, isWide ? -160 : 44, bottom: min(height - 3, line + (isWide ? 104 : 152)))
    }

    // MARK: Santuario celeste

    private func skySanctuary() {
        canvas.sky([0x6C6AC0, 0x9A84D0, 0xC8A0D8, 0xF0BCD0, 0xFFDCC4], to: line + 10)
        canvas.stars(to: line - 130, seed: 27, tones: [0xFFFFFF, 0xE4D4F4], apart: 420)
        canvas.glow(x: middle, y: line - 70, radius: 150, color: 0xFFF0C8, strength: 0.4)
        strip(.shrineCloudsFar, y: line - 8, then: 0xCE98CA)
        if isWide {
            put(.shrineIsle, -230, bottom: line - 6)
            put(.shrineIsleSmall, 156, bottom: line - 34)
            put(.shrineIsleSmall, -320, bottom: line + 48)
            put(.shrineIsle, 244, bottom: line + 34)
        }
        let roof = line + 62 - Int(FGSprite.shrineTemple.size.height)
        canvas.draw(.shrineBeam, x: middle - 24, y: roof + 8 - Int(FGSprite.shrineBeam.size.height))
        put(.shrineTemple, -100, bottom: line + 62)
        if !isWide {
            put(.shrineIsle, 22, bottom: line + 146)
            put(.shrineIsleSmall, -104, bottom: line + 126)
        }
        strip(.shrineClouds, y: max(line + 78, height * 70 / 100), then: 0xC6A0D0)
        sparks(12, seed: 11, from: max(10, line - 180), to: line + 80, tones: [0xFFF6D8, 0xFFFFFF, 0xFFE08A])
    }

    // MARK: Ciudad sumergida

    private func sunkenCity() {
        canvas.sky([0x7CDCDC, 0x5AC4D4, 0x46ACC8, 0x3E9ABE, 0x4AA0BE], to: line)
        strip(.sunkenFar, y: line - 104)
        canvas.glow(x: middle, y: line - 40, radius: 140, color: 0xFFE9A8, strength: 0.22)
        put(.sunkenCity, -118, bottom: line + 12)
        strip(.sunkenFloor, y: line, then: 0x265872)
        spill(y: line + 1, width: 9, rows: 40, color: 0xFFE08A, strength: 0.4)
        for x in stride(from: middle - 128 - (middle - 128) / 256 * 256 - 256, to: width, by: 256) { canvas.draw(.sunkenRays, x: x, y: 0) }
        let garden: [(FGSprite, Int, Int)] = isWide
            ? [(.seaRocksDay, -250, 22), (.seaWeeds2Day, -196, 30), (.sunkenColumn, -150, 60), (.seaPipesDay, 112, 34), (.seaWeeds1Day, 156, 50), (.seaRocksDay, 204, 40), (.seaFanDay, -80, 92), (.seaBrainDay, 66, 80), (.seaFanDay, 270, 88), (.seaPipesDay, -300, 86)]
            : [(.seaRocksDay, -112, 44), (.sunkenColumn, 12, 62), (.seaWeeds2Day, 70, 38), (.seaFanDay, -40, 104), (.seaPipesDay, 60, 128), (.seaBrainDay, -92, 128)]
        canvas.stand(garden.map { FGStanding(sprite: $0.0, x: middle + $0.1, depth: $0.2) }, floor: line)
        put(.seaShoal1, isWide ? -150 : -88, bottom: line - 116)
        put(.seaShoal2, isWide ? 130 : 26, bottom: line - 154)
        put(.seaJelly1, isWide ? 178 : 62, bottom: line - 72)
        if isWide { put(.seaJelly2, -262, bottom: line - 60) }
        sparks(14, seed: 23, from: 20, to: height - 20, tones: [0xD8FFFA, 0xA8ECEC], halo: false)
    }
}

/// One of the bundled scenes, filling the room it is given.
struct FGPixelSceneView: View {
    let scene: FGPixelScene

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            if let paint = FGVista.painter(for: scene) {
                let width = Int((size.width / fgPixel).rounded(.up)), height = Int((size.height / fgPixel).rounded(.up))
                if width > 1, height > 1, let image = FGPixelCache.painted("vista/\(scene.rawValue)/\(width)x\(height)", width: width, height: height, paint) {
                    Image(decorative: image, scale: 1 / fgPixel)
                        .interpolation(.none)
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        .clipped()
                }
            } else {
                Image(scene.pictureName(wide: size.width > size.height * 1.1))
                    .resizable()
                    .interpolation(.none)
                    .scaledToFill()
                    .frame(width: size.width, height: size.height, alignment: .bottom)
                    .clipped()
            }
        }
        .accessibilityHidden(true)
    }
}

/// A scene in a gallery, as a phone shows it.
struct FGPixelSceneSample: View {
    let scene: FGPixelScene
    @State private var image: CGImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let paint = FGVista.painter(for: scene) {
            GeometryReader { proxy in
                // As many whole dots for each pixel as leave 200 columns.
                let dots = max(1, (proxy.size.width * displayScale / 200).rounded(.down)), point = displayScale / dots
                let width = Int((proxy.size.width * point).rounded(.up)), height = Int((proxy.size.height * point).rounded(.up))
                ZStack(alignment: .topLeading) {
                    FG.nightDeep
                    if let image { Image(decorative: image, scale: point).interpolation(.none) }
                }
                .task(id: "\(width)x\(height)") {
                    // One by one, so the page opens at once.
                    await Task.yield()
                    guard !Task.isCancelled, width > 1, height > 1 else { return }
                    let canvas = FGPixelCanvas(width: width, height: height)
                    paint(canvas)
                    image = canvas.image
                }
            }
        } else {
            Image(scene.pictureName(wide: false)).resizable().interpolation(.none).scaledToFill()
        }
    }
}
