import PlayerCore
import SwiftUI

// The places FGplay can live in. The television, the hero and the critter are
// always the same; a place is everything around them: what is behind, the
// line of the ground, what the games are kept in and the pieces on the shelves.

private struct FGSceneryKey: EnvironmentKey {
    static let defaultValue = AppScenery.valley
}

extension EnvironmentValues {
    /// The place drawn around the library; never `surprise`.
    var fgScenery: AppScenery {
        get { self[FGSceneryKey.self] }
        set { self[FGSceneryKey.self] = newValue }
    }

    /// The pieces of that place at this hour. Over the player's own photo or
    /// colour there is no place, and the pieces are the valley's.
    var fgLook: FGLook {
        (fgBackdrop == .pixelWorld ? fgScenery : .valley).look(fgLandscape)
    }
}

extension AppScenery {
    var displayName: String {
        switch self {
        case .valley: "El valle"
        case .bedroom: "La habitación"
        case .arcade: "Los recreativos"
        case .beach: "La playa"
        case .cabin: "La cabaña"
        case .camp: "El campamento"
        case .rooftop: "La azotea"
        case .spaceship: "La nave espacial"
        case .seabed: "El fondo del mar"
        case .garden: "El jardín de los cerezos"
        case .castle: "La mazmorra del castillo"
        case .christmas: "Navidad"
        case .newYear: "Nochevieja"
        case .valentine: "San Valentín"
        case .halloween: "Halloween"
        case .surprise: "Sorpréndeme"
        }
    }

    func look(_ hour: AppLandscape) -> FGLook {
        place?.look(hour) ?? .valley(hour)
    }

    /// Who draws it; the valley has its own way (`FGValleySketch`).
    var place: (any FGPlace.Type)? {
        switch self {
        case .valley, .surprise: nil
        case .bedroom: FGBedroom.self
        case .arcade: FGArcade.self
        case .beach: FGBeach.self
        case .cabin: FGCabin.self
        case .camp: FGCamp.self
        case .rooftop: FGRooftop.self
        case .spaceship: FGSpaceship.self
        case .seabed: FGSeabed.self
        case .garden: FGGarden.self
        case .castle: FGCastle.self
        case .christmas: FGChristmas.self
        case .newYear: FGNewYear.self
        case .valentine: FGValentine.self
        case .halloween: FGHalloween.self
        }
    }
}

// MARK: - Look

/// The pieces a place gives to the library.
struct FGLook: Equatable {
    /// What shows above and below when the list bounces.
    var top: UInt32
    var bottom: UInt32
    var buttonFace = FGButtonFace.paper
    /// Grows around whoever sits in front of the television.
    var tuft: FGSprite?

    /// Behind the shelves, and where the scene ends and it begins.
    var ground: FGSprite
    var edge: FGSprite
    /// Every other piece turned round, so the pattern does not repeat.
    var isMirrored = false
    var shelf = FGSprite.shelf
    /// The uprights that hold the shelves.
    var post: FGSprite?
    /// The light, or the shade, under a shelf.
    var light: FGSprite?

    var name: UInt32 = 0xFFF6DF
    var time: UInt32 = 0xE3B58F
    var sign = Sign()
    /// Next to a sign on wide screens, at the end of the first row and at
    /// the end of the others, by turns.
    var besideSign: [FGSprite] = [.fossil, .bone]
    var lamp = FGSprite.lantern
    var atEnd: [FGSprite] = [.fossil, .crystal]
    /// What keeps the cartridges company where a row has room left.
    var trinkets: [FGSprite] = []
    /// Height of the last shelf, the one without games.
    var finale: CGFloat = 0

    var stall = Stall()
    /// Under the cartridge of a game's own page.
    var pedestal = FGSprite.stump
    /// The board beside the library on a Mac.
    var boards = FGSprite.boards
    /// What the hero and the critter wear there.
    var outfit = FGSprite.outfitClassic

    struct Sign: Equatable {
        var board = FGSprite.plank
        var text: UInt32 = 0xFFF6DF
        var count: UInt32 = 0xFFE08A
        var shadow: UInt32 = 0x5E3430
        var chain: UInt32 = 0x8D86A0
    }

    /// The stall of the big screens.
    struct Stall: Equatable {
        var awning = FGSprite.awning
        var inside: UInt32 = 0x4A2A3A
        var stripe: UInt32 = 0x5B3540
        var board = FGSprite.plank
        var counter = FGSprite.counter
        var name: UInt32 = 0xFFF6DF
        var time: UInt32 = 0xFFE08A
        var shadow: UInt32 = 0x5E3430
    }

    static func valley(_ hour: AppLandscape) -> FGLook {
        FGLook(
            top: hour.skyTop, bottom: hour.soilColor, buttonFace: hour.buttonFace, tuft: hour.tuft,
            ground: hour.soil, edge: hour.soilEdge, isMirrored: true
        )
    }
}

// MARK: - What stands where

/// The pieces of a screen that a place is drawn around.
enum FGLandmark: Hashable {
    /// "FGplay", at the top left.
    case title
    case television
    /// The text box and the buttons, and everything below them.
    case column
    /// The stall inside the column.
    case stall
    /// The cartridge and the hero of a game's own page.
    case stage
}

struct FGLandmarks: PreferenceKey {
    static let defaultValue: [FGLandmark: Anchor<CGRect>] = [:]
    static func reduce(value: inout [FGLandmark: Anchor<CGRect>], nextValue: () -> [FGLandmark: Anchor<CGRect>]) {
        value.merge(nextValue()) { first, _ in first }
    }
}

extension View {
    /// Tells the place behind where this piece stands.
    func fgLandmark(_ landmark: FGLandmark) -> some View {
        transformAnchorPreference(key: FGLandmarks.self, value: .bounds) { $0[landmark] = $1 }
    }
}

struct FGSceneBox: Hashable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int
    var maxX: Int { x + width }
    var maxY: Int { y + height }
    var midX: Int { x + width / 2 }
}

/// The room a place has on one screen, in drawing pixels. Everything is set
/// down from the television and the column, so it follows any layout.
struct FGSceneFrame: Hashable {
    enum Kind: String {
        /// Behind the television, or behind a game's cartridge.
        case library, page
        /// Behind the television while a cartridge goes in, and while its game
        /// is played in another window.
        case launch
        /// The strip left while searching.
        case search
        /// Behind any other screen.
        case backdrop
    }

    var kind: Kind
    var width: Int
    var height: Int
    /// Rows under the clock and the camera.
    var sky = 0
    var title: FGSceneBox?
    var television: FGSceneBox?
    var column: FGSceneBox?
    var stall: FGSceneBox?
    var stage: FGSceneBox?

    /// The bottom of what the television stands on.
    var front: Int { kind == .backdrop || kind == .launch ? height : height - Int(FGSoilBackground.overlap / fgPixel) }
    /// The hero and the critter are here, in front of the television.
    var isLivingRoom: Bool { kind == .library || kind == .launch }
    /// The text box is beside the television, not below it.
    var isWide: Bool {
        guard let television, let column else { return false }
        return column.x >= television.maxX
    }
    /// The header takes this much under the clock.
    static let header = 29
    var header: Int { kind == .launch ? 0 : Self.header }
    /// A phone on its side: little more than the television fits.
    var isShort: Bool { isWide && height < 230 }

    /// A sample of the background, too low for any furniture.
    var isLow: Bool { kind == .backdrop && height < 120 }

    /// Where the wall of a room meets its floor.
    var floor: Int {
        switch kind {
        case .library, .launch: (television?.maxY ?? front - 30) - 3
        case .page: (stage?.maxY ?? front - 30) - 12
        case .search: front - 12
        case .backdrop: isLow ? height - 14 : height * 56 / 100
        }
    }

    /// The space between the television and the text box, when something
    /// fits there.
    var gap: ClosedRange<Int>? {
        guard isWide, let television, let column, column.x - television.maxX >= 40 else { return nil }
        return television.maxX...column.x
    }

    /// A good place on the wall for a window of this size.
    func window(_ sprite: FGSprite) -> (x: Int, y: Int)? {
        let width = Int(sprite.size.width), height = Int(sprite.size.height)
        switch kind {
        case .search: return nil
        case .backdrop:
            guard !isLow else { return nil }
            return (self.width / 2 - width / 2, max(8, floor - 74 - height))
        case .page:
            guard let stage else { return nil }
            // Over the hero's words, clear of the button in the corner.
            return (min(stage.maxX - width / 2 - 20, self.width - width - 12), max(sky + header + 4, stage.y - height + 38))
        case .launch:
            // With words beside the set there is no wall left for it.
            guard let television, column == nil else { return nil }
            let top = sky + 6, bottom = television.y + 17
            if bottom - top >= height * 3 / 4 { return (max(6, television.x - 8), max(top, (top + bottom - height) / 2)) }
            // A phone on its side: beside the set, over the words.
            return self.width - television.maxX >= width + 28 ? (television.maxX + 20, max(top, 12)) : nil
        case .library:
            guard let television, !isShort else { return nil }
            // The set begins 17 rows below its aerials.
            let top = sky + (isWide ? 6 : header + 6), bottom = television.y + 17, box = column?.y ?? bottom
            if let gap {
                // Clear of the text box, which is wider than what is left.
                return (min((gap.lowerBound + gap.upperBound - width) / 2, gap.upperBound - width - 5), max(top, min(bottom - height + 12, box - height - 4)))
            }
            if isWide, let title, let column {
                // Beside the name when it has room to breathe; if not, under
                // the header, with its sill behind the set.
                if column.x - title.maxX >= width + 16 { return ((title.maxX + column.x - width) / 2, max(top, min(bottom, box) - height - 3)) }
                let y = title.maxY + 2
                return bottom - y >= height * 3 / 4 ? (column.x - width - 5, y) : nil
            }
            if isWide { return (television.midX - width / 2, max(top, min(bottom, box) - height - 3)) }
            return (max(6, television.x - 8), max(top - 8, min(bottom - height - 3, (top + bottom - height) / 2)))
        }
    }

    /// Room under the buttons, when there is no stall, for something `height`
    /// tall: how far from the wall it stands.
    func corner(for height: Int) -> Int? {
        guard kind == .library, isWide, !isShort, stall == nil, let column else { return nil }
        // Its top may hide a little behind the last button.
        let depth = min(30, front - floor - 2)
        return depth >= 8 && floor + depth - height >= column.maxY - 6 ? depth : nil
    }

    /// The unit that holds the television, as wide as each set needs.
    func platform(_ small: FGSprite, _ medium: FGSprite, _ large: FGSprite) -> (sprite: FGSprite, x: Int, y: Int)? {
        guard let television else { return nil }
        let sprite = television.width < 172 ? small : television.width < 202 ? medium : large
        return (sprite, television.midX - Int(sprite.size.width) / 2, television.maxY - 9)
    }
}

// MARK: - Places

/// A place, painted once per size and hour. It has no state: the same frame
/// always gives the same drawing.
protocol FGPlace {
    init(frame: FGSceneFrame, hour: AppLandscape)
    func paint(on canvas: FGPixelCanvas)
    /// The few pieces that move, drawn over the painting.
    var ornaments: [FGOrnament] { get }
    /// What stands in front of the pieces that move behind it.
    func paintFront(on canvas: FGPixelCanvas)
    static var hasFront: Bool { get }

    static func look(_ hour: AppLandscape) -> FGLook
    /// What the list ends in, below the last games; nil leaves the ground.
    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int])
    static var hasDepths: Bool { get }
}

extension FGPlace {
    var ornaments: [FGOrnament] { [] }
    func paintFront(on canvas: FGPixelCanvas) {}
    static var hasFront: Bool { false }
    static var hasDepths: Bool { false }
    static func paintDepths(on canvas: FGPixelCanvas, look: FGLook, hour: AppLandscape, posts: [Int]) {}
}

/// The chosen place behind the television; `valley` draws the valley.
private struct FGSceneryBehind: ViewModifier {
    let kind: FGSceneFrame.Kind
    let top: CGFloat
    let valley: (_ hour: AppLandscape, _ width: Int, _ height: Int) -> FGValleySketch
    @Environment(\.fgBackdrop) private var backdrop
    @Environment(\.fgScenery) private var scenery

    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(FGLandmarks.self) { landmarks in
            if backdrop == .pixelWorld {
                Group {
                    if scenery.place == nil {
                        FGValleyView(layout: valley)
                    } else {
                        FGSceneryView(kind: kind, sky: top, landmarks: landmarks)
                    }
                }
                .padding(.top, -top)
            }
        }
    }
}

extension View {
    /// Puts the player's place behind the top of a screen, reaching `top`
    /// points above it.
    func fgScenery(
        _ kind: FGSceneFrame.Kind, top: CGFloat,
        valley: @escaping (_ hour: AppLandscape, _ width: Int, _ height: Int) -> FGValleySketch
    ) -> some View {
        modifier(FGSceneryBehind(kind: kind, top: top, valley: valley))
    }
}

/// The background the player chose, behind a panel with a television in it.
private struct FGSceneryBehindTelevision: ViewModifier {
    @Environment(\.fgBackdrop) private var backdrop
    @Environment(\.fgScenery) private var scenery

    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(FGLandmarks.self) { landmarks in
            if backdrop == .pixelWorld, scenery.place != nil {
                FGSceneryView(kind: .launch, landmarks: landmarks)
            } else {
                FGSceneBackground().ignoresSafeArea()
            }
        }
    }
}

extension View {
    /// Like `FGSceneBackground`, but a place arranges itself around the
    /// television and the column marked with `fgLandmark`.
    func fgSceneryBehindTelevision() -> some View { modifier(FGSceneryBehindTelevision()) }
}

/// A place other than the valley, at the size it is given.
struct FGSceneryView: View {
    let kind: FGSceneFrame.Kind
    var sky: CGFloat = 0
    var landmarks: [FGLandmark: Anchor<CGRect>] = [:]
    /// For a scene that already knows where its television is.
    var television: FGSceneBox?
    @Environment(\.fgScenery) private var scenery
    @Environment(\.fgLandscape) private var hour

    var body: some View {
        GeometryReader { proxy in
            if let place = scenery.place, proxy.size.width > 0, proxy.size.height > 0 {
                let frame = frame(in: proxy), painted = place.init(frame: frame, hour: hour)
                ZStack(alignment: .topLeading) {
                    if let image = FGPixelCache.painted(
                        "place/\(scenery)/\(hour)/\(frame.hashDescription)", width: frame.width, height: frame.height, painted.paint
                    ) {
                        Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
                    }
                    let ornaments = painted.ornaments
                    ForEach(ornaments.filter { !$0.isInFront }, content: moving)
                    if place.hasFront, let image = FGPixelCache.painted(
                        "front/\(scenery)/\(hour)/\(frame.hashDescription)", width: frame.width, height: frame.height, painted.paintFront
                    ) {
                        Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
                    }
                    ForEach(ornaments.filter(\.isInFront), content: moving)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .clipped()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func moving(_ ornament: FGOrnament) -> some View {
        FGOrnamentView(ornament: ornament)
            .offset(x: CGFloat(ornament.x) * fgPixel, y: CGFloat(ornament.y) * fgPixel)
    }

    private func frame(in proxy: GeometryProxy) -> FGSceneFrame {
        func box(_ landmark: FGLandmark) -> FGSceneBox? {
            guard let anchor = landmarks[landmark] else { return nil }
            let rect = proxy[anchor]
            func pixels(_ value: CGFloat) -> Int { Int((value / fgPixel).rounded()) }
            guard rect.width > 1, rect.height > 1 else { return nil }
            return FGSceneBox(x: pixels(rect.minX), y: pixels(rect.minY), width: pixels(rect.width), height: pixels(rect.height))
        }
        return FGSceneFrame(
            kind: kind,
            width: Int((proxy.size.width / fgPixel).rounded(.up)), height: Int((proxy.size.height / fgPixel).rounded(.up)),
            sky: Int(sky / fgPixel),
            title: box(.title), television: box(.television) ?? television, column: box(.column), stall: box(.stall), stage: box(.stage)
        )
    }
}

extension FGSceneFrame {
    /// The key of its painting.
    var hashDescription: String {
        let boxes = [title, television, column, stall, stage].map { box in
            box.map { "\($0.x),\($0.y),\($0.width),\($0.height)" } ?? "-"
        }
        return "\(kind.rawValue)/\(width)x\(height)/\(sky)/\(boxes.joined(separator: "/"))"
    }
}

// MARK: - Ornaments

/// A small piece that moves in steps: a flame, a fish, a string of lights.
struct FGOrnament: Identifiable, Equatable {
    struct Step: Equatable {
        /// Nil shows nothing.
        var sprite: FGSprite?
        var x = 0
        var y = 0
        var seconds = 0.4
    }

    var id: String
    /// Top left, in drawing pixels of the scene.
    var x: Int
    var y: Int
    var steps: [Step]
    /// Repeated sideways up to this width.
    var width: Int?
    /// It goes by inside those columns, to the right, and is never seen out
    /// of them.
    var isPassingBy = false
    /// The step shown when nothing may move.
    var still = 0
    /// Over what the place paints in front, when it paints something there.
    var isInFront = false
}

/// Only this piece is drawn again at each step, never the scene behind it.
struct FGOrnamentView: View {
    let ornament: FGOrnament
    @State private var index: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.fgStageRests) private var rests
#if os(macOS)
    @Environment(\.controlActiveState) private var activity
    /// Behind another window, like the one of a game, it rests.
    private var isStill: Bool { reduceMotion || rests || activity == .inactive || ornament.steps.count < 2 }
#else
    // Out of the screen the system suspends the app, and a game takes the
    // library away: there is nothing else to wait for.
    private var isStill: Bool { reduceMotion || rests || ornament.steps.count < 2 }
#endif

    var body: some View {
        let step = ornament.steps[min(index ?? ornament.still, ornament.steps.count - 1)]
        // A stack is there even when it is empty; a group is not, and with it
        // goes the clock of whatever shows nothing for a moment.
        ZStack(alignment: .topLeading) {
            if let sprite = step.sprite {
                if let width = ornament.width, ornament.isPassingBy {
                    FGTiledSprite(sprite).frame(width: CGFloat(width) * fgPixel + sprite.size.width * fgPixel, height: sprite.size.height * fgPixel)
                        .offset(x: CGFloat(step.x) * fgPixel - sprite.size.width * fgPixel)
                        .frame(width: CGFloat(width) * fgPixel, alignment: .leading)
                        .clipped()
                } else if let width = ornament.width {
                    FGTiledSprite(sprite).frame(width: CGFloat(width) * fgPixel, height: sprite.size.height * fgPixel)
                } else {
                    FGSpriteView(sprite)
                }
            }
        }
        .offset(x: ornament.isPassingBy ? 0 : CGFloat(step.x) * fgPixel, y: CGFloat(step.y) * fgPixel)
        .task(id: isStill) {
            guard !isStill else { index = nil; return }
            var next = ornament.still
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(ornament.steps[next].seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                next = (next + 1) % ornament.steps.count
                index = next
            }
        }
    }
}

// MARK: - Ground

/// The uprights of the shelves: at both edges and between two columns.
struct FGShelfPosts: View {
    let sprite: FGSprite
    /// Points from the left edge to the middle of each inner upright.
    var inner: [CGFloat] = []

    var body: some View {
        let width = sprite.size.width * fgPixel
        ZStack(alignment: .topLeading) {
            FGTiledSprite(sprite).frame(width: width)
            ForEach(inner, id: \.self) { FGTiledSprite(sprite).frame(width: width).offset(x: $0 - width / 2) }
            FGTiledSprite(sprite).frame(width: width).scaleEffect(x: -1).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityHidden(true)
    }
}

/// Where the list ends: the place goes on below the last game.
struct FGSceneryDepths: View {
    var posts: [CGFloat] = []
    @Environment(\.fgScenery) private var scenery
    @Environment(\.fgLandscape) private var hour
    @Environment(\.fgLook) private var look

    var body: some View {
        GeometryReader { proxy in
            let width = Int((proxy.size.width / fgPixel).rounded(.up)), height = Int((proxy.size.height / fgPixel).rounded(.up))
            if let place = scenery.place, place.hasDepths, width > 0, height > 0,
               let image = FGPixelCache.painted("depths/\(scenery)/\(hour)/\(width)x\(height)/\(posts)", width: width, height: height, {
                   place.paintDepths(on: $0, look: look, hour: hour, posts: posts.map { Int($0 / fgPixel) })
               }) {
                Image(decorative: image, scale: 1 / fgPixel).interpolation(.none)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Books, figures and prizes in the room a row has left.
struct FGShelfTrinkets: View {
    let width: CGFloat
    /// Uprights to keep clear of, from its left edge.
    var posts: [CGFloat] = []
    let seed: Int
    @Environment(\.fgLook) private var look
    @Environment(\.fgScenery) private var scenery

    static let height = 44

    var body: some View {
        let columns = Int(width / fgPixel)
        if columns > 20, let image = FGPixelCache.painted("trinkets/\(scenery)/\(look.shelf)/\(columns)/\(posts)/\(seed)", width: columns, height: Self.height, { canvas in
            canvas.line(up: look.trinkets, from: 2, to: columns, on: Self.height, posts: posts.map { Int($0 / fgPixel) }, seed: seed)
        }) {
            Image(decorative: image, scale: 1 / fgPixel).interpolation(.none).allowsHitTesting(false)
        }
    }
}

/// The same numbers every time, so a shelf never changes between launches.
struct FGDice {
    private var state: UInt64

    init(_ seed: Int) { state = UInt64(truncatingIfNeeded: seed &* 7_919 &+ 104_729) }

    /// From 0 to `limit - 1`.
    mutating func roll(_ limit: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return limit > 0 ? Int((state >> 33) % UInt64(limit)) : 0
    }
}

extension FGPixelCanvas {
    /// Stands things in a row on a shelf, with a little air between them and
    /// never the same one twice in a row.
    func line(up sprites: [FGSprite], from start: Int, to end: Int, on base: Int, posts: [Int] = [], seed: Int, air: Int = 10) {
        guard !sprites.isEmpty else { return }
        var dice = FGDice(seed), recent: [FGSprite] = []
        // One stretch between every two uprights, which are eight wide.
        let edges = [start - 6] + posts.filter { $0 > start && $0 < end }.sorted() + [end + 6]
        for (left, right) in zip(edges, edges.dropFirst()) {
            var x = left + 6 + dice.roll(6)
            while true {
                let fitting = sprites.filter { x + Int($0.size.width) <= right - 6 }
                let fresh = fitting.filter { !recent.contains($0) }
                guard let sprite = fresh.isEmpty ? nil : fresh[dice.roll(fresh.count)] else { break }
                draw(sprite, x: x, y: base - Int(sprite.size.height))
                recent = Array((recent + [sprite]).suffix(min(7, sprites.count / 2)))
                x += Int(sprite.size.width) + 3 + dice.roll(air)
            }
        }
    }

    /// Stands something on a floor, `depth` rows in front of the wall.
    func stand(_ sprite: FGSprite, x: Int, floor: Int, depth: Int) {
        let width = Int(sprite.size.width), bottom = floor + depth
        shade(x: x + 1, y: bottom - 3, width: width + 3)
        draw(sprite, x: x, y: bottom - Int(sprite.size.height))
    }

    /// Shelves full of things to the bottom of the canvas.
    func shelves(of things: [FGSprite], look: FGLook, posts: [Int], pitch: Int = 58) {
        let plank = Int(look.shelf.size.height)
        for (row, top) in stride(from: 0, to: height, by: pitch).enumerated() {
            let shelf = top + pitch - plank
            if let light = look.light, row > 0 { tile(light, y: top, height: Int(light.size.height)) }
            line(up: things, from: 10, to: width - 10, on: shelf, posts: posts, seed: row + 11, air: 14)
            tile(look.shelf, y: shelf, height: plank)
        }
    }

    /// The shade of something that stands on the floor.
    func shade(x: Int, y: Int, width: Int, color: UInt32 = 0x1D1230, alpha: CGFloat = 0.3) {
        for (row, inset) in [3, 1, 0, 1, 3].enumerated() { rect(x + inset, y + row, width - inset * 2, 1, color, alpha: alpha) }
    }
}
