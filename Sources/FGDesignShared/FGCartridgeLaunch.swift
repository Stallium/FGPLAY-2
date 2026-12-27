import PlayerCore
import SwiftUI

// Opening a game: the hero shows the cartridge, puts it in the console, the
// television snows, finds the picture and we go into the screen. The real
// game gets ready underneath meanwhile. Its engine takes the whole app when it
// starts, so it waits for the cartridge to be in; what comes after goes on
// whatever the app is doing (`FGLaunchShow`).

/// Whether the player wants to see the cartridge going in.
enum FGCartridgeLaunchPreference {
    static let storageKey = "fgplay.cartridge-launch.v1"
}

/// Where everybody is at each moment, in drawing pixels.
struct FGLaunchStill: Equatable {
    var hero = FGPose(posture: .heroStand)
    var critter = FGPose(posture: .moss)
    /// From the place over the slot of the console; nil once it is inside.
    var cartridge: CGPoint?
    var deck = FGSprite.deck
    var spark: FGSprite?
    var signal: FGSignal?
    var critterSays: FGSprite?

    /// The moments, in seconds from the start.
    static let click = 1.0
    static let snow = 1.12
    static let picture = 1.62
    static let end = 1.95

    private static let overHead = CGPoint(x: -35, y: -47)

    static func at(_ time: Double) -> FGLaunchStill {
        var still = FGLaunchStill()
        let beat = Int(time / 0.09)
        switch time {
        case ..<0.62:
            // «¡Mira lo que tengo!»
            let bounce = [0, -2, -3, -2, 0, 0, 0][min(beat, 6)]
            still.hero = FGPose(posture: .heroHold, y: bounce)
            still.critter = FGPose(posture: beat % 4 < 2 ? .mossGladUp : .mossGlad, y: beat % 4 < 2 ? -3 : 0)
            still.cartridge = CGPoint(x: overHead.x, y: overHead.y + CGFloat(bounce))
            still.spark = [.spark, .sparkWide, .sparkOut, nil, nil, nil, nil][min(beat, 6)]
            still.critterSays = .balloonNote
        case ..<0.8:
            still.hero.posture = .heroReach
            still.critter.posture = .mossUp
            still.cartridge = time < 0.7 ? CGPoint(x: -16, y: -30) : CGPoint(x: 0, y: -26)
        case ..<click:
            still.hero.posture = time < 0.9 ? .heroReach : .heroPush
            still.critter.posture = .mossUp
            still.cartridge = CGPoint(x: 0, y: time < 0.88 ? -20 : time < 0.94 ? -12 : -5)
        case ..<snow:
            still.hero.posture = .heroPush
            still.critter = FGPose(posture: .mossWow, y: -2)
            still.deck = .deckPress
            still.spark = .sparkWide
        case ..<picture:
            still.hero.posture = time < 1.3 ? .heroStand : .heroSit
            still.critter = FGPose(posture: .mossWow)
            still.critterSays = .balloonAlert
            still.deck = .deckOn
            still.signal = .snow(beat)
        case ..<end:
            still.hero.posture = .heroSit
            still.critter = FGPose(posture: .mossGlad)
            still.deck = .deckOn
            still.signal = time < picture + 0.2 ? .tear(beat) : .clear
        default:
            still.hero.posture = .heroSit
            still.deck = .deckOn
            still.signal = .clear
        }
        return still
    }
}

struct FGCartridgeLaunch<Artwork: View>: View {
    let title: String
    let plastic: Color
    /// The game has drawn its first picture.
    let isReady: Bool
    /// The television fills the screen and the game is behind it. A game with
    /// a window of its own is already there.
    var entersGame = true
    /// Without a cover the television finds no picture.
    var hasCover = true
    let onFinished: () -> Void
    /// Offered once the game takes long.
    var onLeave: (() -> Void)?
    /// The «clac» of the cartridge.
    var onClick: () -> Void = {}
    /// The cartridge is in and the television snows: the app can be busy now.
    var onPlugged: () -> Void = {}
    @ViewBuilder var artwork: () -> Artwork

    @State private var still = FGLaunchStill.at(0)
    /// From the click on, painted beforehand.
    @State private var show: (cast: FGFlipbook, signal: FGFlipbook)?
    @State private var isPlugged = false
    /// Nothing moves on the television: we are going in.
    @State private var isSettled = false
    /// The cartridge is in and only the game is missing.
    @State private var isWaiting = false
    @State private var isLate = false
    @State private var isEntering = false
    @State private var isGone = false
    @State private var isHurrying = false
    /// `isReady` as the running scene can read it: its task keeps the values
    /// the view had when it began.
    @State private var hasGame = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.fgBackdrop) private var backdrop
    @Environment(\.fgScenery) private var scenery
    @Environment(\.fgScreenShape) private var screenShape
    @Environment(\.fgOutfit) private var outfit

    var body: some View {
        GeometryReader { proxy in
            let full = CGSize(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                              height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)
            let place = Place(size: full, insets: proxy.safeAreaInsets, fold: screenShape.matching(full).fold)
            ZStack(alignment: .topLeading) {
                scene(place)
                    .frame(width: full.width / place.zoom, height: full.height / place.zoom, alignment: .topLeading)
                    .scaleEffect(place.zoom * (isZooming ? place.closeUp : 1), anchor: .topLeading)
                    .offset(isZooming ? place.entry : .zero)
                    .frame(width: full.width, height: full.height, alignment: .topLeading)
                    .clipped()
                if !isEntering { words(place, insets: proxy.safeAreaInsets) }
                Color.black.opacity(isEntering ? 1 : 0).allowsHitTesting(false)
            }
            .frame(width: full.width, height: full.height)
            .offset(x: -proxy.safeAreaInsets.leading, y: -proxy.safeAreaInsets.top)
        }
        .background(Color.black.opacity(isGone ? 0 : 1).ignoresSafeArea())
        .opacity(isGone ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { isHurrying = true }
        .allowsHitTesting(!isGone)
        .task { await play() }
        .task(id: isReady) {
            hasGame = isReady
            if isWaiting, isReady { enter() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fg-cartridge-launch")
    }

    // MARK: Time

    private func play() async {
        if reduceMotion || isVoiceOverOn {
            still = .at(FGLaunchStill.end)
            onPlugged()
        } else {
            let show = (cast: FGLaunchShow.cast(hasPicture: hasCover, in: outfit), signal: FGLaunchShow.signal(hasPicture: hasCover))
            self.show = show
            // By the clock, not by steps: a busy start skips frames instead
            // of dragging the scene out.
            var start = Date()
            var hasClicked = false, ticks = 0
            while !Task.isCancelled {
                // Who is in a hurry goes straight to the cartridge going in.
                if isHurrying, Date().timeIntervalSince(start) < FGLaunchStill.click { start = Date(timeIntervalSinceNow: -FGLaunchStill.click) }
                let time = Date().timeIntervalSince(start)
                if time >= FGLaunchStill.click, !hasClicked {
                    hasClicked = true
                    isPlugged = true
                    onClick()
                }
                FGValleySound.shared.follow(launch: time)
                let next = FGLaunchStill.at(time)
                if next != still { still = next }
                // Two turns later the system already has all the pages.
                if time > FGLaunchStill.snow { ticks += 1 }
                if ticks == 3 { onPlugged() }
                if time >= FGLaunchStill.end || (hasGame && (isHurrying || time > FGLaunchStill.picture + 0.1)) { break }
                try? await Task.sleep(nanoseconds: 33_000_000)
            }
        }
        guard !Task.isCancelled else { return }
        onPlugged()
        isWaiting = true
        if hasGame { return enter() }
        try? await Task.sleep(nanoseconds: 7_000_000_000)
        if !Task.isCancelled, !isEntering { isLate = true }
    }

    /// The step into the picture; with reduced motion it only fades.
    private var isZooming: Bool { isEntering && !reduceMotion }

    private func enter() {
        guard !isEntering else { return }
        guard entersGame else {
            isGone = true
            return onFinished()
        }
        // Nobody walks into a picture with torn rows.
        still = FGLaunchStill.at(FGLaunchStill.end)
        isSettled = true
        withAnimation(.easeIn(duration: reduceMotion ? 0.15 : 0.42)) { isEntering = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.15 : 0.42)) {
            withAnimation(.easeOut(duration: 0.22)) { isGone = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { onFinished() }
        }
    }

    // MARK: Place

    /// Measures in points of a scene that may be shown larger on big screens.
    struct Place {
        let size: CGSize
        let zoom: CGFloat
        let television = FGTelevisionSize.small
        /// Top left of the television, in drawing pixels.
        let x: CGFloat
        let y: CGFloat
        let isShort: Bool
        /// Points of the scene under the clock and the camera.
        let top: CGFloat
        /// On a phone that opens the television is on one side of the hinge
        /// and this is the other one, for the words. Flat it is the same, so
        /// folding the phone moves nothing.
        let wordsSide: CGRect?

        /// The words of a phone on its side, in points.
        static var shortWords: CGFloat { 232 }
        static var wordsMargin: CGFloat { 14 }
        /// How far the critter gets to the right of the television's edge,
        /// with the widest of its costumes on.
        static var crowd: CGFloat { 152 }

        init(size: CGSize, top: CGFloat, fold: FGFold? = nil) {
            self.init(size: size, insets: EdgeInsets(top: top, leading: 0, bottom: 0, trailing: 0), fold: fold)
        }

        init(size: CGSize, insets: EdgeInsets, fold: FGFold? = nil) {
            self.size = size
            let sides = fold?.panes(in: size), room = sides?.first.size ?? size
            wordsSide = sides?.second
            zoom = min(size.width, size.height) >= 700 ? 1.5 : 1
            isShort = size.height < 520
            top = insets.top / zoom
            let width = room.width / zoom / fgPixel, height = room.height / zoom / fgPixel, tv = television.sprite.size
            let middle = (width - tv.width) / 2
            if isShort {
                // On its side, a phone leaves the right for the words, and
                // they come closer when the camera is on that side.
                let words = width - (insets.trailing + Self.wordsMargin + Self.shortWords) / fgPixel
                x = min(middle - min(34, max(0, (width - 300) / 3)), max(insets.leading / fgPixel + 4, words - Self.crowd - 4)).rounded(.down)
            } else {
                x = middle.rounded(.down)
            }
            let free = height - tv.height - 34
            y = isShort ? min(4, free).rounded(.down) : max(top / fgPixel + 8, free * 0.36).rounded(.down)
        }

        /// The television, as the places see it.
        var box: FGSceneBox {
            let size = television.sprite.size
            return FGSceneBox(x: Int(x), y: Int(y), width: Int(size.width), height: Int(size.height))
        }

        /// The grass where they stand.
        var ground: CGFloat { y + television.sprite.size.height + (isShort ? 20 : 26) }

        private var screenCenter: CGPoint {
            CGPoint(x: (x + 10 + television.screen.width / 2) * fgPixel * zoom, y: (y + 24 + television.screen.height / 2) * fgPixel * zoom)
        }
        /// How much closer the screen has to come to fill the window.
        var closeUp: CGFloat {
            1.06 * max(size.width / (television.screen.width * fgPixel * zoom), size.height / (television.screen.height * fgPixel * zoom))
        }
        /// Moves the enlarged screen to the middle.
        var entry: CGSize {
            CGSize(width: size.width / 2 - screenCenter.x * closeUp, height: size.height / 2 - screenCenter.y * closeUp)
        }
    }

    // MARK: Scene

    private func scene(_ place: Place) -> some View {
        ZStack(alignment: .topLeading) {
            if backdrop == .pixelWorld, scenery.place != nil {
                // The place the library is in, seen from the same television.
                FGSceneryView(kind: .launch, sky: place.top, television: place.box)
                    .environment(\.fgStageRests, !isWaiting || isEntering)
            } else {
                FGValleyView { hour, width, height in Self.sketch(hour, width, height, place) }
            }
            FGTelevision(size: place.television) {
                if isPlugged || still.signal != nil {
                    if hasCover { artwork() }
                    if let show, isPlugged {
                        if !isSettled || !hasCover {
                            Color.clear.overlay(alignment: .topLeading) { FGFlipbookView(book: show.signal).fixedSize() }.clipped()
                                .transition(.identity)
                        }
                    } else if !hasCover {
                        FGSignalPicture(sprite: .snow1)
                    }
                } else {
                    Color(rgb: 0x14101F)
                }
            }
            .fgOffset(place.x, place.y)
            actors.fgOffset(place.x, place.ground)
        }
        .accessibilityHidden(true)
    }

    /// Everybody, measured from the line where they stand.
    @ViewBuilder
    private var actors: some View {
        if let show, isPlugged {
            FGFlipbookView(book: show.cast).fixedSize()
                .fgOffset(-FGLaunchShow.castOrigin.x, -FGLaunchShow.castOrigin.y)
                .frame(width: 0, height: 0, alignment: .topLeading)
        } else {
            entrance
        }
    }

    /// Until the cartridge is in.
    private var entrance: some View {
        typealias Spot = FGLaunchShow.Spot
        let hero = still.hero, critter = still.critter, slot = CGPoint(x: Spot.deck + 9, y: -18)
        return ZStack(alignment: .topLeading) {
            // Behind the console, so it slides into the slot.
            if let cartridge = still.cartridge {
                FGValleyCartridge(plastic: plastic, width: 56) { artwork() }
                    .fgOffset(slot.x + cartridge.x, slot.y - 9 + cartridge.y)
            }
            FGSpriteView(still.deck).fgOffset(Spot.deck, -22)
            FGActorPicture(hero.posture).fgOffset(Spot.hero + CGFloat(hero.x), CGFloat(hero.y) - hero.posture.place.height)
            FGActorPicture(critter.posture).fgOffset(Spot.critter + CGFloat(critter.x), CGFloat(critter.y) - critter.posture.place.height)
            if let says = still.critterSays { FGSpriteView(says).fgOffset(Spot.critterBalloon.x, Spot.critterBalloon.y) }
            if let spark = still.spark {
                let spots = Spot.sparks(isClick: still.deck == .deckPress)
                FGSpriteView(spark).fgOffset(spots[0].x, spots[0].y)
                FGSpriteView(spark).fgOffset(spots[1].x, spots[1].y)
            }
        }
        .frame(width: 0, height: 0, alignment: .topLeading)
    }

    private static func sketch(_ hour: AppLandscape, _ width: Int, _ height: Int, _ place: Place) -> FGValleySketch {
        let middle = Int(place.x + place.television.sprite.size.width / 2), tv = Int(place.y), horizon = max(24, tv + (place.isShort ? 34 : 8)), ground = Int(place.ground)
        var far: [FGValleySketch.Placed] = [
            .init(.pineTall, x: middle - 122, bottom: horizon + 30),
            .init(.pine, x: middle - 96, bottom: horizon + 26),
            .init(.tree, x: middle + 74, bottom: horizon + 28),
            .init(.pineSmall, x: middle + 118, bottom: horizon + 26),
        ]
        if middle > 190 {
            far += [
                .init(.path, x: middle + 176, bottom: horizon + 84), .init(.smoke, x: middle + 196, bottom: horizon - 39),
                .init(.house, x: middle + 148, bottom: horizon + 24), .init(.pine, x: middle - 178, bottom: horizon + 24),
            ]
        }
        return FGValleySketch(
            hour: hour, width: width, height: height, horizon: horizon, meadow: horizon + (place.isShort ? 44 : 60), far: far,
            near: [
                .init(.fence, x: middle - 146, bottom: ground - 40), .init(.bush, x: middle + 86, bottom: ground - 24),
                .init(.tuft, x: middle - 84, bottom: ground + 2), .init(.tuftSmall, x: middle + 24, bottom: ground + 5),
                .init(.bush, x: middle - 118, bottom: ground + 34), .init(.tuft, x: middle + 60, bottom: ground + 40),
            ]
        )
    }

    // MARK: Words

    @ViewBuilder
    private func words(_ place: Place, insets: EdgeInsets) -> some View {
        let below = (place.ground + 14) * fgPixel * place.zoom
        FGWindow(title: title) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .lastTextBaseline) {
                    Text(isLate ? "Este juego tarda un poco en abrirse." : isWaiting ? "Cargando…" : "¡Vamos allá!").fgText()
                    Spacer(minLength: 0)
                    FGContinueArrow()
                }
                if isLate, let onLeave {
                    Button("Salir", action: onLeave).buttonStyle(FGPixelButtonStyle(face: .paper))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .frame(maxWidth: place.isShort ? Place.shortWords : 440)
        .padding(.horizontal, Place.wordsMargin)
        .modifier(FGLaunchWordsPlace(isShort: place.isShort, below: below, side: place.wordsSide,
                                     level: (place.y + 24) * fgPixel * place.zoom, insets: insets))
    }
}

/// Under the television; beside it on a phone on its side, and across the
/// hinge on one that opens.
private struct FGLaunchWordsPlace: ViewModifier {
    let isShort: Bool
    let below: CGFloat
    /// The other side of the hinge.
    let side: CGRect?
    /// The top of the television's screen.
    let level: CGFloat
    let insets: EdgeInsets

    func body(content: Content) -> some View {
        if let side {
            content.frame(width: side.width)
                .padding(.leading, side.minX)
                .padding(.top, side.minX > 0 ? level : side.minY + 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if isShort {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, insets.trailing).padding(.bottom, max(14, min(insets.bottom, 22)))
        } else {
            content.frame(maxWidth: .infinity, alignment: .center).padding(.top, below)
        }
    }
}

extension View {
    /// Moves a drawing by whole drawing pixels.
    func fgOffset(_ x: CGFloat, _ y: CGFloat) -> some View { offset(x: x * fgPixel, y: y * fgPixel) }
}
