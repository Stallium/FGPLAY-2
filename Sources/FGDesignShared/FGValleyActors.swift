import SwiftUI

// The television and who lives around it.

// MARK: - Television

enum FGTelevisionSize {
    case small, medium, large

    var sprite: FGSprite {
        switch self {
        case .small: .tvSmall
        case .medium: .tvMedium
        case .large: .tvLarge
        }
    }

    var screen: CGSize {
        switch self {
        case .small: CGSize(width: 140, height: 105)
        case .medium: CGSize(width: 164, height: 123)
        case .large: CGSize(width: 200, height: 150)
        }
    }
}

/// The wooden television with something on its screen.
struct FGTelevision<Picture: View>: View {
    var size: FGTelevisionSize = .small
    @ViewBuilder var picture: () -> Picture

    var body: some View {
        FGSpriteView(size.sprite)
            .overlay(alignment: .topLeading) {
                ZStack {
                    Color.black
                    picture()
                }
                .frame(width: size.screen.width * fgPixel, height: size.screen.height * fgPixel)
                .overlay { FGTelevisionGlass(size: size.screen) }
                .clipShape(PixelRoundedRect(step: fgPixel, steps: 2))
                .offset(x: 10 * fgPixel, y: 24 * fgPixel)
            }
            .background(alignment: .bottom) {
                // Its shadow on the grass.
                let width = Int(size.sprite.size.width) + 14
                if let shadow = FGPixelCache.painted("shadow/\(width)", width: width, height: 9, { canvas in
                    for y in 0..<9 {
                        let half = Double(width) / 2 * (1 - pow((Double(y) - 4) / 4.6, 2)).squareRoot()
                        canvas.rect(width / 2 - Int(half), y, Int(half) * 2, 1, 0x0C2A2E, alpha: 0.42)
                    }
                }) {
                    Image(decorative: shadow, scale: 1 / fgPixel).interpolation(.none).offset(y: 2 * fgPixel)
                }
            }
    }
}

/// What tells a television from a window: the rows of its tube, darker
/// corners and a glint. Over whatever is on.
private struct FGTelevisionGlass: View {
    let size: CGSize

    var body: some View {
        if let glass = Self.image(Int(size.width), Int(size.height)) {
            Image(decorative: glass, scale: 1 / fgPixel).interpolation(.none).allowsHitTesting(false)
        }
    }

    private static func image(_ width: Int, _ height: Int) -> CGImage? {
        FGPixelCache.painted("glass/\(width)x\(height)", width: width, height: height) { canvas in
            for y in stride(from: 1, to: height, by: 2) { canvas.rect(0, y, width, 1, 0x0B0716, alpha: 0.2) }
            for step in 0..<4 {
                let shade = 0.16 - Double(step) * 0.035
                canvas.rect(step, step, width - step * 2, 1, 0x0B0716, alpha: shade)
                canvas.rect(step, height - 1 - step, width - step * 2, 1, 0x0B0716, alpha: shade)
                canvas.rect(step, step + 1, 1, height - step * 2 - 2, 0x0B0716, alpha: shade)
                canvas.rect(width - 1 - step, step + 1, 1, height - step * 2 - 2, 0x0B0716, alpha: shade)
            }
            for (row, length) in [9, 14, 11, 6].enumerated() { canvas.rect(7 - row / 2, 6 + row, length, 1, 0xFFFFFF, alpha: 0.22) }
        }
    }
}

// MARK: - What they do

/// How an actor is and how far it is from its place, in drawing
/// pixels.
struct FGPose: Equatable {
    var posture: FGPosture
    var x = 0
    var y = 0
}

/// What the picture of the television is doing.
enum FGSignal: Equatable {
    case clear, snow(Int), tear(Int)

    var sprite: FGSprite? {
        switch self {
        case .clear: nil
        case .snow(let frame): [.snow1, .snow2, .snow3, .snow4][frame % 4]
        case .tear(let frame): [.tear1, .tear2, .tear3][frame % 3]
        }
    }
}

/// Everything that moves in front of the television, at one instant.
struct FGStill: Equatable {
    var hero = FGPose(posture: .heroSit)
    var critter = FGPose(posture: .moss)
    var heroSays: FGSprite?
    var critterSays: FGSprite?
    var signal = FGSignal.clear
}

/// A little scene the two of them play while nobody touches anything.
enum FGMoment: CaseIterable, Equatable {
    case play, breathe, blink, sway, glance, watch, leanLeft, leanRight
    case hop, cheer, chat, lose, scratch, doze
    /// The aerial fails: with a fright, or as something they are used to.
    case interference, flicker

    /// How often it comes up; the noisy ones are rare. The aerial has its own
    /// time (`FGProgramme`).
    func weight(isNight: Bool) -> Int {
        switch self {
        case .play: 10
        case .breathe, .blink: 6
        case .sway, .glance: 4
        case .watch, .leanLeft, .leanRight: 3
        case .hop, .scratch, .chat: 2
        case .cheer, .lose: 1
        case .interference, .flicker: 0
        case .doze: isNight ? 6 : 0
        }
    }

    /// The scene, still by still, with the seconds each one stays.
    var stills: [(FGStill, Double)] {
        let rest = FGStill()
        func still(_ hero: FGPosture = .heroSit, _ critter: FGPosture = .moss, hero h: (Int, Int) = (0, 0),
                   critter c: (Int, Int) = (0, 0), heroSays: FGSprite? = nil, critterSays: FGSprite? = nil,
                   signal: FGSignal = .clear) -> FGStill {
            FGStill(hero: FGPose(posture: hero, x: h.0, y: h.1), critter: FGPose(posture: critter, x: c.0, y: c.1),
                    heroSays: heroSays, critterSays: critterSays, signal: signal)
        }
        switch self {
        case .play:
            return [(still(.heroTapLeft), 0.14), (rest, 0.16), (still(.heroTapRight), 0.12), (rest, 0.1), (still(.heroTapRight), 0.12),
                    (rest, 0.34), (still(.heroTapLeft), 0.12), (still(.heroTapRight), 0.14), (rest, 0.7)]
        case .breathe:
            return [(still(.heroSitLow), 0.7), (rest, 0.5), (still(.heroSit, .mossSquash), 0.6), (rest, 0.5)]
        case .blink:
            return [(still(.heroSit, .mossBlink), 0.13), (still(.heroTapRight), 0.16), (rest, 1.1)]
        case .sway:
            return [(still(.heroSit, .mossLeafLeft), 0.4), (rest, 0.24), (still(.heroSit, .mossLeafRight), 0.4), (rest, 0.24),
                    (still(.heroTapLeft, .mossLeafLeft), 0.3), (rest, 0.5)]
        case .glance:
            return [(still(.heroSit, .mossUp), 0.9), (still(.heroTapRight, .mossUp), 0.14), (still(.heroSit, .mossRight), 0.9),
                    (still(.heroSit, .mossBlink), 0.12), (rest, 0.4)]
        case .watch:
            return [(still(.heroSit, .mossSquash), 0.14), (still(.heroSit, .mossBack), 0.9), (still(.heroTapLeft, .mossBack), 0.14),
                    (still(.heroSit, .mossBackLow), 0.4), (still(.heroTapRight, .mossBack), 0.14), (still(.heroSit, .mossBack), 1.2),
                    (still(.heroSit, .mossSquash), 0.14), (rest, 0.4)]
        case .leanLeft:
            return [(still(.heroSitLeft), 0.12), (still(.heroSitFarLeft, .moss, critter: (-1, 0)), 0.5),
                    (still(.heroSitFarLeft, .mossSquash, hero: (-1, 0), critter: (-2, 0)), 0.45), (still(.heroSitLeft), 0.12), (rest, 0.5)]
        case .leanRight:
            return [(still(.heroSitRight, .mossRight), 0.12), (still(.heroSitFarRight, .mossRight, critter: (1, 0)), 0.5),
                    (still(.heroSitFarRight, .mossSquash, hero: (1, 0), critter: (2, 0)), 0.45), (still(.heroSitRight), 0.12), (rest, 0.5)]
        case .hop:
            return Self.hops(2, says: .balloonNote) + [(rest, 0.5)]
        case .cheer:
            return [(still(.heroSitLow, .mossUp), 0.18)] + (0..<4).flatMap { _ in [
                (still(.heroCheerUp, .mossGladUp, critter: (0, -4), heroSays: .balloonStar), 0.16),
                (still(.heroCheer, .mossGlad, heroSays: .balloonStar), 0.16),
            ] } + [(still(.heroSitLow, .mossGlad), 0.3), (rest, 0.6)]
        case .chat:
            return [(still(.heroTurn, .mossUp), 0.5), (still(.heroTurnLow, .mossUp), 0.2), (still(.heroTurn, .mossUp), 0.3)]
                + (0..<2).flatMap { _ in [
                    (still(.heroTurn, .mossGladUp, critter: (0, -3), critterSays: .balloonHeart), 0.16),
                    (still(.heroTurnLow, .mossGlad, critterSays: .balloonHeart), 0.28),
                ] } + [(still(.heroTurn, .mossGlad, critterSays: .balloonHeart), 0.7), (rest, 0.5)]
        case .lose:
            return [(still(.heroSitLow, .mossWow), 0.2), (still(.heroSlump, .mossUp, heroSays: .balloonDots), 1.3),
                    (still(.heroSlump, .mossBlink, heroSays: .balloonDots), 0.12), (still(.heroSlump, .moss), 0.5), (still(.heroSitLow), 0.3), (rest, 0.4)]
        case .scratch:
            return [(still(.heroScratch, heroSays: .balloonAsk), 0.24)] + (0..<3).flatMap { _ in [
                (still(.heroScratchIn, .moss, heroSays: .balloonAsk), 0.13), (still(.heroScratch, .moss, heroSays: .balloonAsk), 0.13),
            ] } + [(still(.heroScratch), 0.3), (rest, 0.6)]
        case .interference:
            return [(still(signal: .tear(0)), 0.09), (still(signal: .tear(1)), 0.09), (still(signal: .clear), 0.4)]
                + (0..<13).map { frame in
                    (still(frame < 2 ? .heroSit : .heroSitLow, frame < 2 ? .moss : .mossWow, heroSays: frame < 2 ? nil : .balloonAlert,
                           signal: .snow(frame)), 0.1)
                }
                + [(still(.heroSitLow, .mossWow, heroSays: .balloonAlert, signal: .tear(2)), 0.1),
                   (still(.heroSitLow, .mossWow, heroSays: .balloonAlert, signal: .tear(0)), 0.1),
                   (still(.heroSitLow, .mossUp), 0.5), (still(.heroSit, .mossGlad), 0.7), (rest, 0.3)]
        case .flicker:
            return [(still(signal: .tear(1)), 0.09), (still(.heroTapLeft, signal: .tear(0)), 0.09), (still(signal: .clear), 0.24)]
                + (0..<9).map { (still($0 % 4 == 1 ? .heroTapRight : .heroSit, $0 % 5 == 4 ? .mossBlink : .moss, signal: .snow($0)), 0.1) }
                + [(still(signal: .tear(2)), 0.1), (still(.heroTapLeft, signal: .tear(1)), 0.09), (rest, 0.24), (still(.heroTapRight), 0.14), (rest, 0.6)]
        case .doze:
            return (0..<3).flatMap { _ in [
                (still(.heroSit, .mossSleepLow, critterSays: .balloonSleep), 0.8), (still(.heroTapLeft, .mossSleep, critterSays: .balloonSleep), 0.14),
                (still(.heroSit, .mossSleep), 0.7),
            ] } + [(still(.heroSit, .mossBlink), 0.3), (rest, 0.5)]
        }
    }

    /// The critter bouncing on the spot.
    static func hops(_ count: Int, says: FGSprite) -> [(FGStill, Double)] {
        func critter(_ posture: FGPosture, _ y: Int = 0) -> FGStill {
            FGStill(critter: FGPose(posture: posture, y: y), critterSays: says)
        }
        return (0..<count).flatMap { _ in [
            (critter(.mossSquash), 0.12), (critter(.mossGladUp, -5), 0.09), (critter(.mossGladUp, -7), 0.1), (critter(.mossGlad, -3), 0.08),
        ] } + [(critter(.mossSquash), 0.12), (critter(.mossGlad), 0.4)]
    }

    /// The next scene: never the same twice in a row.
    static func next<R: RandomNumberGenerator>(after last: FGMoment?, isNight: Bool, using random: inout R) -> FGMoment {
        let choices = allCases.filter { $0 != last && $0.weight(isNight: isNight) > 0 }
        var ticket = Int.random(in: 0..<choices.reduce(0) { $0 + $1.weight(isNight: isNight) }, using: &random)
        for choice in choices {
            ticket -= choice.weight(isNight: isNight)
            if ticket < 0 { return choice }
        }
        return .play
    }
}

/// What is on, scene after scene. Every few seconds the television loses the
/// picture: that is how one knows it is a television.
struct FGProgramme {
    let isNight: Bool
    /// Without a picture there is nothing to lose: the snow never stops.
    let hasPicture: Bool
    private var last: FGMoment?
    /// Seconds from the beginning.
    private var nextFailure: Double?

    init(isNight: Bool, hasPicture: Bool) {
        self.isNight = isNight
        self.hasPicture = hasPicture
    }

    mutating func next<R: RandomNumberGenerator>(at time: Double, using random: inout R) -> FGMoment {
        let failure = nextFailure ?? time + .random(in: 3...6, using: &random)
        nextFailure = failure
        if hasPicture, time >= failure {
            nextFailure = time + .random(in: 9...14, using: &random)
            last = Bool.random(using: &random) ? .interference : .flicker
        } else {
            last = .next(after: last, isNight: isNight, using: &random)
        }
        return last ?? .play
    }
}

/// Plays one scene after another. The library, the bedroom and the window of
/// the game on the Mac each have their own.
@MainActor
final class FGStage: ObservableObject {
    @Published private(set) var still = FGStill()
    /// A scene somebody asked for by touching one of them.
    private var request: FGMoment?
    private var pause: Task<Void, Never>?

    func ask(for moment: FGMoment) {
        request = moment
        pause?.cancel()
    }

    /// Runs until its task is cancelled; `hasPicture` is false while the
    /// television has nothing to show and only snow comes in.
    func perform(isStill: Bool, isNight: Bool, hasPicture: Bool) async {
        still = FGStill(signal: hasPicture ? .clear : .snow(0))
        guard !isStill else { return }
        var random = SystemRandomNumberGenerator(), programme = FGProgramme(isNight: isNight, hasPicture: hasPicture), frame = 0
        let start = Date()
        while !Task.isCancelled {
            let moment = request ?? programme.next(at: Date().timeIntervalSince(start), using: &random)
            request = nil
            for (next, seconds) in moment.stills {
                guard !Task.isCancelled else { return }
                if hasPicture {
                    show(next)
                    await wait(seconds)
                } else {
                    // The snow never rests.
                    for _ in 0..<max(1, Int((seconds / 0.14).rounded())) {
                        guard !Task.isCancelled else { return }
                        frame += 1
                        var snowing = next
                        snowing.signal = .snow(frame)
                        show(snowing)
                        await wait(0.14)
                    }
                }
                if request != nil { break }
            }
        }
    }

    private func show(_ next: FGStill) {
        if next != still { still = next }
    }

    private func wait(_ seconds: Double) async {
        let sleep = Task { _ = try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        pause = sleep
        await withTaskCancellationHandler { await sleep.value } onCancel: { sleep.cancel() }
    }
}

private struct FGStageRestsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// A game is on: everybody in the valley stays as they are.
    var fgStageRests: Bool {
        get { self[FGStageRestsKey.self] }
        set { self[FGStageRestsKey.self] = newValue }
    }
}

/// Keeps a stage going while motion is allowed. In the background iOS stops
/// the app's clock, and with it the scenes.
private struct FGStageLoop: ViewModifier {
    let stage: FGStage
    let isNight: Bool
    let hasPicture: Bool
    let isPaused: Bool
    @Environment(\.fgStageRests) private var rests
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Key: Equatable { let isStill, isNight, hasPicture: Bool }

    func body(content: Content) -> some View {
        let isStill = reduceMotion || isPaused || rests
        content.task(id: Key(isStill: isStill, isNight: isNight, hasPicture: hasPicture)) {
            await stage.perform(isStill: isStill, isNight: isNight, hasPicture: hasPicture)
        }
    }
}

extension View {
    /// Brings to life everyone who watches this stage.
    func fgStage(_ stage: FGStage, isNight: Bool, hasPicture: Bool = true, isPaused: Bool = false) -> some View {
        modifier(FGStageLoop(stage: stage, isNight: isNight, hasPicture: hasPicture, isPaused: isPaused))
    }
}

// MARK: - Who shows it

/// The hero from behind. The place is that of the seated drawing: 32 x 38.
struct FGHeroView: View {
    @ObservedObject var stage: FGStage

    var body: some View {
        FGActorView(pose: stage.still.hero, says: stage.still.heroSays, balloonX: 30)
            .onTapGesture { stage.ask(for: .cheer) }
    }
}

/// The leafy critter. Its place is that of the still drawing: 24 x 26.
struct FGCritterView: View {
    @ObservedObject var stage: FGStage

    var body: some View {
        FGActorView(pose: stage.still.critter, says: stage.still.critterSays, balloonX: 16)
            .onTapGesture { stage.ask(for: .chat) }
    }
}

private struct FGActorView: View {
    let pose: FGPose
    let says: FGSprite?
    let balloonX: CGFloat

    var body: some View {
        FGActorPicture(pose.posture)
            .fgOffset(CGFloat(pose.x), CGFloat(pose.y))
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) {
                if let says {
                    FGSpriteView(says).offset(x: balloonX * fgPixel, y: -14 * fgPixel)
                }
            }
            .accessibilityHidden(true)
    }
}

/// Snow or torn rows over the picture of the television.
struct FGSignalView: View {
    @ObservedObject var stage: FGStage

    var body: some View {
        if let sprite = stage.still.signal.sprite { FGSignalPicture(sprite: sprite) }
    }
}

struct FGSignalPicture: View {
    let sprite: FGSprite

    var body: some View {
        Color.clear.overlay(alignment: .topLeading) { FGSpriteView(sprite) }.clipped()
    }
}

/// What the television says while it has no game: snow and a sign.
struct FGNoSignal: View {
    var body: some View {
        HStack(spacing: 8) {
            FGPixelIcon(.iconPad, scale: 2).foregroundStyle(FG.sun)
            Text("Inserta un cartucho").fgText().foregroundStyle(Color(rgb: 0xFFF6DF))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(rgb: 0x1D1230))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The picture coming in after a moment of snow, whenever it changes.
struct FGTuningIn<ID: Equatable>: View {
    let channel: ID
    private static var snow: Int { 9 }
    @State private var frame: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let frame, let sprite = (frame < Self.snow ? FGSignal.snow(frame) : .tear(frame)).sprite {
                if frame < Self.snow { Color(rgb: 0x1B1726) }
                FGSignalPicture(sprite: sprite)
            }
        }
        .task(id: channel) {
            guard !reduceMotion else { return }
            for next in 0..<Self.snow + 3 {
                frame = next
                try? await Task.sleep(nanoseconds: 85_000_000)
                if Task.isCancelled { break }
            }
            frame = nil
        }
    }
}

/// The critter on its own, as it is in the logo. Outside a place.
struct FGCritter: View {
    @State private var sprite: FGSprite = .critter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FGSpriteView(sprite)
            .task(id: reduceMotion) {
                guard !reduceMotion else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64.random(in: 2_400_000_000...6_000_000_000))
                    guard !Task.isCancelled else { return }
                    sprite = .critterBlink
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    sprite = .critter
                }
            }
    }
}
