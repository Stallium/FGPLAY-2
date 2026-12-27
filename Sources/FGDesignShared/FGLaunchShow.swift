import SwiftUI

/// The part of the cartridge's scene that goes on while the game loads: the
/// television snows, the picture comes in and the two of them wait playing.
/// Loading keeps the app busy, so all of it is painted beforehand.
enum FGLaunchShow {
    /// Everybody in front of the television, from the line where they stand.
    struct Cast: Hashable {
        var hero = FGPosture.heroSit
        var heroX = 0, heroY = 0
        var critter = FGPosture.moss
        var critterX = 0, critterY = 0
        var heroSays: FGSprite?
        var critterSays: FGSprite?
        var deck = FGSprite.deckOn
        var spark: FGSprite?

        init(_ still: FGLaunchStill) {
            (hero, heroX, heroY) = (still.hero.posture, still.hero.x, still.hero.y)
            (critter, critterX, critterY) = (still.critter.posture, still.critter.x, still.critter.y)
            (critterSays, deck, spark) = (still.critterSays, still.deck, still.spark)
        }

        init(_ still: FGStill) {
            (hero, heroX, heroY) = (still.hero.posture, still.hero.x, still.hero.y)
            (critter, critterX, critterY) = (still.critter.posture, still.critter.x, still.critter.y)
            (heroSays, critterSays) = (still.heroSays, still.critterSays)
        }
    }

    /// Where each one stands, from the left of the group and the line.
    enum Spot {
        static let hero: CGFloat = 16, deck: CGFloat = 58, critter: CGFloat = 118
        static let critterBalloon = CGPoint(x: 134, y: -50), heroBalloon = CGPoint(x: 46, y: -66)
        /// Two sparks: around the console when it clicks, or the cartridge.
        static func sparks(isClick: Bool) -> [CGPoint] {
            isClick ? [CGPoint(x: deck - 8, y: -34), CGPoint(x: deck + 40, y: -39)] : [CGPoint(x: 4, y: -84), CGPoint(x: 46, y: -89)]
        }
    }

    /// The room of the drawings: hats, wings and jumps stick out.
    static let castSize = CGSize(width: 236, height: 132)
    /// The left of the group and the line inside that room.
    static let castOrigin = CGPoint(x: 40, y: 114)

    /// What they do while nothing comes, in order.
    static func waiting(hasPicture: Bool) -> [FGMoment] {
        [.play, hasPicture ? .flicker : .sway, .blink, .play, .hop, .watch, hasPicture ? .interference : .scratch, .play, .breathe, .chat]
    }

    static func cast(hasPicture: Bool, in outfit: FGSprite) -> FGFlipbook {
        var painted: [Cast: CGImage] = [:]
        func page(_ cast: Cast, _ seconds: Double) -> FGFlipbook.Page {
            if let image = painted[cast] { return .init(image: image, seconds: seconds) }
            let image = paint(cast, in: outfit)
            painted[cast] = image
            return .init(image: image, seconds: seconds)
        }
        return FGFlipbook(
            opening: merged(opening.map { (Cast($0), step) }).map(page),
            loop: merged(waiting(hasPicture: hasPicture).flatMap(\.stills).map { (Cast($0.0), $0.1) }).map(page),
            size: castSize
        )
    }

    static func signal(hasPicture: Bool) -> FGFlipbook {
        func page(_ signal: FGSignal?, _ seconds: Double) -> FGFlipbook.Page {
            guard let signal else { return .plain(0x14101F, seconds: seconds) }
            return .init(image: signal.sprite?.image, seconds: seconds)
        }
        let first = merged(opening.map { ($0.signal, step) })
        guard hasPicture else {
            // It never finds one: snow over snow.
            return FGFlipbook(
                opening: first.enumerated().map { page($1.0 == nil ? nil : .snow($0), $1.1) },
                loop: [0, 1, 2, 3, 1, 0, 2, 1, 3, 2, 0, 3].map { page(.snow($0), 0.09) }, size: FGSprite.snow1.size
            )
        }
        return FGFlipbook(
            opening: first.map(page), loop: merged(waiting(hasPicture: true).flatMap(\.stills).map { ($0.0.signal, $0.1) }).map(page),
            size: FGSprite.snow1.size
        )
    }

    private static let step = 0.03
    /// From the click to the end.
    private static var opening: [FGLaunchStill] {
        stride(from: FGLaunchStill.click, to: FGLaunchStill.end, by: step).map(FGLaunchStill.at)
    }

    private static func merged<Item: Equatable>(_ steps: [(Item, Double)]) -> [(Item, Double)] {
        steps.reduce(into: []) { result, step in
            if let last = result.last, last.0 == step.0 { result[result.count - 1].1 += step.1 } else { result.append(step) }
        }
    }

    private static func paint(_ cast: Cast, in outfit: FGSprite) -> CGImage? {
        let canvas = FGPixelCanvas(width: Int(castSize.width), height: Int(castSize.height))
        let left = Int(castOrigin.x), line = Int(castOrigin.y)
        func draw(_ sprite: FGSprite?, at spot: CGPoint) {
            if let sprite { canvas.draw(sprite, x: left + Int(spot.x), y: line + Int(spot.y)) }
        }
        draw(cast.deck, at: CGPoint(x: Spot.deck, y: -22))
        canvas.draw(cast.hero, in: outfit, x: left + Int(Spot.hero) + cast.heroX, y: line + cast.heroY - Int(cast.hero.place.height))
        canvas.draw(cast.critter, in: outfit, x: left + Int(Spot.critter) + cast.critterX, y: line + cast.critterY - Int(cast.critter.place.height))
        draw(cast.critterSays, at: Spot.critterBalloon)
        draw(cast.heroSays, at: Spot.heroBalloon)
        for spot in Spot.sparks(isClick: cast.deck == .deckPress) { draw(cast.spark, at: spot) }
        return canvas.image
    }
}
