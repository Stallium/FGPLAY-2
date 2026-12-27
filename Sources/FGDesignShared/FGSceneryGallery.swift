import PlayerCore
import SwiftUI

// The page where the player chooses the place: a small library of each one,
// painted with the same pieces as the real one.

extension AppAppearancePreferences {
    /// False with a photo, a colour or a picture as the background.
    var showsPlace: Bool { background == .scene && sceneID == Self.pixelWorldSceneID }

    /// Under the miniatures.
    var sceneryNote: String {
        guard showsPlace else {
            return "Ahora tienes otro fondo. Al elegir un sitio se cambia, pero tu foto y tus colores se quedan guardados."
        }
        guard scenery == .surprise else { return "La tele, los juegos y los botones siguen donde siempre." }
        if let celebration = AppScenery.celebration() { return "Un sitio distinto cada día. Estos días es fiesta: \(celebration.displayName)." }
        return "Un sitio distinto cada día. Hoy toca: \(AppScenery.surprise.resolved().displayName.lowercased())."
    }

    /// What the row that opens the page says.
    var scenerySummary: String {
        guard showsPlace else { return "Ahora tienes otro fondo." }
        let hour = landscape.displayName
        return "\(scenery.displayName), \(hour.prefix(1).lowercased())\(hour.dropFirst())."
    }
}

extension AppScenery {
    /// The first group of the page: any day of the year, and the secret.
    static let homes = everyday + [.surprise]
    /// Under the second one.
    static let celebrationsNote = "Puedes quedarte en ellas todo el año. Con «Sorpréndeme» llegan solas en sus fechas."
}

/// A miniature of every place of a group.
struct FGSceneryGallery: View {
    let places: [AppScenery]
    /// Nil while a photo or a colour is the background.
    let selection: AppScenery?
    let onSelect: (AppScenery) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 136, maximum: 230), spacing: 12, alignment: .top)]
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(places) { scenery in
                Button { onSelect(scenery) } label: {
                    tile(scenery, isSelected: scenery == selection)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(scenery.displayName)
                .accessibilityHint(scenery == .surprise ? "Un sitio distinto cada día" : "")
                .accessibilityAddTraits(scenery == selection ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("scenery.\(scenery.rawValue)")
            }
        }
        .padding(.vertical, 10)
        // The pieces of the other places leave the memory with the page.
        .onDisappear { FGPixelCache.removeAll() }
    }

    private func tile(_ scenery: AppScenery, isSelected: Bool) -> some View {
        VStack(spacing: 6) {
            FGSceneryMiniature(scenery: scenery)
                .clipShape(PixelRoundedRect(step: fgPixel, steps: 2))
                .overlay {
                    PixelRoundedRect(step: fgPixel, steps: 2)
                        .strokeBorder(isSelected ? FG.sun : FG.ink, lineWidth: (isSelected ? 3 : 1) * fgPixel)
                }
                .padding(isSelected ? 0 : fgPixel)
                .overlay(alignment: .topTrailing) {
                    if isSelected {
                        FGChosenMark().offset(x: 2 * fgPixel, y: -2 * fgPixel)
                    }
                }
            Text(scenery.displayName)
                .fgText()
                .foregroundStyle(FG.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
    }
}

/// The tick on the corner of what is chosen.
private struct FGChosenMark: View {
    @Environment(\.fgPalette) private var palette

    var body: some View {
        if let image = FGPixelCache.painted("chosen/\(palette.sun)/\(palette.ink)", width: 15, height: 15, { canvas in
            canvas.rect(1, 0, 13, 15, palette.ink); canvas.rect(0, 1, 15, 13, palette.ink)
            canvas.rect(1, 1, 13, 13, palette.sun); canvas.rect(1, 12, 13, 2, palette.sunDeep)
            for step in 0..<3 { canvas.rect(3 + step, 6 + step, 2, 2, palette.ink) }
            for step in 0..<6 { canvas.rect(6 + step, 8 - step, 2, 2, palette.ink) }
        }) {
            Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
        }
    }
}

/// The library of a place at the hour of the app, in whole pixels of the
/// screen so its drawing stays sharp.
struct FGSceneryMiniature: View {
    let scenery: AppScenery
    @State private var image: CGImage?
    @Environment(\.fgLandscape) private var hour
    @Environment(\.displayScale) private var displayScale

    private struct Size: Hashable { var hour: AppLandscape; var width: Int; var height: Int }

    var body: some View {
        GeometryReader { proxy in
            // The television needs 200 columns to have something around it.
            let dots = max(1, (proxy.size.width * displayScale / 200).rounded(.down)), point = displayScale / dots
            let size = Size(hour: hour, width: Int((proxy.size.width * point).rounded(.up)), height: Int((proxy.size.height * point).rounded(.up)))
            ZStack(alignment: .topLeading) {
                Color(rgb: scenery.look(hour).bottom)
                if let image { Image(decorative: image, scale: point).interpolation(.none) }
            }
            .task(id: size) {
                // One by one, so the page opens at once.
                await Task.yield()
                guard !Task.isCancelled, size.width > 1, size.height > 1 else { return }
                image = scenery.miniature(hour: hour, width: size.width, height: size.height)
            }
        }
        .aspectRatio(1 / 1.3, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

extension AppScenery {
    /// The television, whoever is in front of it and the first shelves.
    func miniature(hour: AppLandscape, width: Int, height: Int) -> CGImage? {
        let canvas = FGPixelCanvas(width: width, height: height)
        if self == .surprise {
            Self.paintSurprise(on: canvas, hour: hour)
        } else {
            paintMiniature(on: canvas, hour: hour)
        }
        return canvas.image
    }

    private func paintMiniature(on canvas: FGPixelCanvas, hour: AppLandscape) {
        let set = FGSprite.tvSmall.size, look = look(hour), overlap = Int(FGSoilBackground.overlap / fgPixel)
        let television = FGSceneBox(
            x: (canvas.width - Int(set.width)) / 2, y: max(8, min(84, canvas.height - 238)), width: Int(set.width), height: Int(set.height)
        )
        let front = television.maxY + 15
        if let place {
            // No header here: the place starts at the top.
            let frame = FGSceneFrame(kind: .library, width: canvas.width, height: front + overlap, sky: -FGSceneFrame.header, television: television)
            let behind = FGPixelCanvas(width: frame.width, height: frame.height), painted = place.init(frame: frame, hour: hour)
            painted.paintWhole(on: behind)
            canvas.draw(behind.image, x: 0, y: 0)
        } else {
            canvas.draw(FGValleySketch.narrow(hour, canvas.width, front + overlap, television: television.y).image, x: 0, y: 0)
        }
        Self.paintTelevision(at: television, tuft: look.tuft, outfit: look.outfit, on: canvas)

        canvas.tile(look.ground, y: front + overlap)
        canvas.tile(look.edge, y: front, height: Int(look.edge.size.height))
        let plank = Int(look.shelf.size.height), plastics: [UInt32] = [0xE95F30, 0x3D6FB5, 0x2E8B49, 0xE8951B, 0x8E6CC6, 0x2E9E96]
        for (row, shelf) in stride(from: front + overlap + 43, to: canvas.height + 44, by: 58).enumerated() {
            if row > 0, let light = look.light { canvas.tile(light, y: shelf - 58 + plank, height: Int(light.size.height)) }
            // Where nothing else keeps them company, more games.
            var x = 12
            for index in 0..<(look.trinkets.isEmpty ? canvas.width / 48 : 2) where x + 42 <= canvas.width - 8 {
                canvas.cartridge(x: x, bottom: shelf, plastic: plastics[(index + row * 2) % plastics.count])
                x += 48
            }
            canvas.line(up: look.trinkets, from: x + 4, to: canvas.width - 10, on: shelf, seed: row + 5)
            canvas.tile(look.shelf, y: shelf, height: plank)
        }
    }

    /// A strip of every place and a question.
    private static func paintSurprise(on canvas: FGPixelCanvas, hour: AppLandscape) {
        let shown = Array(everyday.prefix(5)), strip = canvas.width / shown.count + 1
        for (index, scenery) in shown.enumerated() {
            let whole = scenery.miniature(hour: hour, width: canvas.width, height: canvas.height), x = index * strip
            canvas.draw(whole?.cropping(to: CGRect(x: x, y: 0, width: strip, height: canvas.height)), x: x, y: 0)
            if index > 0 { canvas.rect(x - 1, 0, 2, canvas.height, 0x1D1230) }
        }
        canvas.rect(0, 0, canvas.width, canvas.height, 0x1D1230, alpha: 0.5)
        // The question, eight pixels for each of its squares.
        let mark = [".####.", "##..##", "##..##", "...##.", "..##..", "..##..", "......", "..##..", "..##.."], unit = 8
        let left = (canvas.width - 6 * unit) / 2, top = (canvas.height - mark.count * unit) / 2
        for (color, offset, grow) in [(UInt32(0x1D1230), 4, 4), (0xD98A12, 3, 0), (0xFFC02E, 0, 0)] {
            for (row, line) in mark.enumerated() {
                for (column, square) in line.enumerated() where square == "#" {
                    canvas.rect(left + column * unit - grow, top + row * unit - grow + offset, unit + grow * 2, unit + grow * 2, color)
                }
            }
        }
    }

    private static func paintTelevision(at box: FGSceneBox, tuft: FGSprite?, outfit: FGSprite, on canvas: FGPixelCanvas) {
        let half = Double(box.width + 14) / 2
        for row in 0..<9 {
            let reach = Int(half * (1 - pow((Double(row) - 4) / 4.6, 2)).squareRoot())
            canvas.rect(box.midX - reach, box.maxY - 7 + row, reach * 2, 1, 0x0C2A2E, alpha: 0.42)
        }
        canvas.draw(.tvSmall, x: box.x, y: box.y)
        let screen = FGTelevisionSize.small.screen, width = Int(screen.width), height = Int(screen.height)
        // On screen, a game that happens in the valley.
        let game = FGPixelCanvas(width: width, height: height)
        game.draw(FGValleySketch(
            hour: .dusk, width: width, height: height, horizon: 56, meadow: 82,
            far: [.init(.house, x: 14, bottom: 74), .init(.pine, x: 92, bottom: 74), .init(.tree, x: 106, bottom: 80)]
        ).image, x: 0, y: 0)
        game.draw(.hero, x: width / 2 - Int(FGSprite.hero.size.width) / 2 + 4, y: height - Int(FGSprite.hero.size.height) - 5)
        canvas.draw(game.image, x: box.x + 10, y: box.y + 24)
        // As they sit in the library.
        let heroX = box.x + 26, critterX = heroX + 88, base = box.maxY - 27
        if let tuft { canvas.draw(tuft, x: heroX - 16, y: base + 40 - Int(tuft.size.height)) }
        canvas.draw(.heroSit, in: outfit, x: heroX, y: base)
        canvas.draw(.moss, in: outfit, x: critterX, y: base + 13)
        if let tuft { canvas.draw(tuft, x: critterX - 8, y: base + 42 - Int(tuft.size.height)) }
    }
}

extension FGPlace {
    /// Everything at once, with nothing moving.
    func paintWhole(on canvas: FGPixelCanvas) {
        paint(on: canvas)
        let ornaments = ornaments
        for ornament in ornaments where !ornament.isInFront { canvas.draw(ornament) }
        if Self.hasFront { paintFront(on: canvas) }
        for ornament in ornaments where ornament.isInFront { canvas.draw(ornament) }
    }
}

private extension FGPixelCanvas {
    func draw(_ ornament: FGOrnament) {
        let step = ornament.steps[ornament.still]
        guard let sprite = step.sprite else { return }
        if let width = ornament.width {
            tile(sprite, x: ornament.x, y: ornament.y, width: width, height: Int(sprite.size.height))
        } else {
            draw(sprite, x: ornament.x + step.x, y: ornament.y + step.y)
        }
    }

    /// A game on its shelf, 42 wide.
    func cartridge(x: Int, bottom: Int, plastic: UInt32) {
        let height = 38, sticker = plastic.fgMixed(with: 0xFFF6DF, 0.55)
        draw(FGValleyCartridge<EmptyView>.shell(40, height, sticker: 22, isLarge: false, plastic: plastic, ink: 0x2B1D3A), x: x, y: bottom - height - 1)
        for (row, color) in [sticker.fgMixed(with: 0x3FA7B0, 0.5), sticker, plastic.fgMixed(with: 0x1D1230, 0.35)].enumerated() {
            rect(x + 6, bottom - height + 8 + row * 7, 30, row == 2 ? 8 : 7, color)
        }
    }
}
