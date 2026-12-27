import Combine
import PlayerCore
import SwiftUI

// The valley itself: the landscape behind the library, the earth where the
// games are kept, the house where the settings live and who lives there.

// MARK: - The hour

private struct FGLandscapeKey: EnvironmentKey {
    static let defaultValue = AppLandscape.day
}

extension EnvironmentValues {
    /// The hour drawn in the valley; never `automatic`.
    var fgLandscape: AppLandscape {
        get { self[FGLandscapeKey.self] }
        set { self[FGLandscapeKey.self] = newValue }
    }
}

/// Follows the clock, and only speaks up when the landscape changes.
private struct FGLandscapeClock: ViewModifier {
    let choice: AppLandscape
    let scenery: AppScenery
    @State private var hour = AppLandscape.current()
    /// Today's place, for the player who wants a different one every day.
    @State private var surprise = AppScenery.surprise.resolved()
    @State private var painted: AppScenery?
    private let timer = Timer.publish(every: 60, tolerance: 20, on: .main, in: .common).autoconnect()

    private var place: AppScenery { scenery == .surprise ? surprise : scenery }

    func body(content: Content) -> some View {
        content
            .environment(\.fgLandscape, choice == .automatic ? hour : choice)
            .environment(\.fgScenery, place)
            .onReceive(timer) { date in
                let current = AppLandscape.current(at: date), today = AppScenery.surprise.resolved(at: date)
                if current != hour { hour = current }
                if today != surprise { surprise = today }
            }
            // Only the place in use stays in memory.
            .task(id: place) {
                if let painted, painted != place { FGPixelCache.removeAll() }
                painted = place
            }
    }
}

extension View {
    /// Draws the player's place at the chosen hour, or at the real one.
    func fgLandscape(_ choice: AppLandscape, in scenery: AppScenery = .valley) -> some View {
        modifier(FGLandscapeClock(choice: choice, scenery: scenery))
    }
}

extension AppAppearancePreferences {
    /// The player's choice; a dark app without one always lives at night.
    var valleyHour: AppLandscape {
        landscape == .automatic && mode == .dark ? .night : landscape
    }
}

extension AppLandscape {
    var displayName: String {
        switch self {
        case .automatic: "Según la hora"
        case .day: "De día"
        case .dusk: "Al atardecer"
        case .night: "De noche"
        }
    }

    func pick<Value>(_ day: Value, _ dusk: Value, _ night: Value) -> Value {
        switch self {
        case .automatic, .day: day
        case .dusk: dusk
        case .night: night
        }
    }

    /// The sky from its top to the horizon.
    var sky: [UInt32] {
        pick(
            [0x3FA7B0, 0x5CBFBE, 0x86D5C8, 0xB7E7D0, 0xE4F4D3, 0xFFF3CF],
            [0x4A3270, 0x7C3F7B, 0xB94F78, 0xE76F5E, 0xF99B4C, 0xFFC76B],
            [0x14122E, 0x1D1B45, 0x2A2A60, 0x3A3E7C, 0x4D5796, 0x6A78AE]
        )
    }
    /// The top row of the sky, for the space above the drawing.
    var skyTop: UInt32 { sky[0] }
    var soilColor: UInt32 { pick(0x6B4238, 0x5B3540, 0x3C2A3D) }
    var buttonFace: FGButtonFace { self == .night ? .night : .paper }

    var soil: FGSprite { pick(.soilDay, .soilDusk, .soilNight) }
    var soilEdge: FGSprite { pick(.soilEdgeDay, .soilEdgeDusk, .soilEdgeNight) }
    var meadow: FGSprite { pick(.meadowDay, .meadowDusk, .meadowNight) }
    var tuft: FGSprite { pick(.tuftDay, .tuftDusk, .tuftNight) }
    var tuftSmall: FGSprite { pick(.tuftSmallDay, .tuftSmallDusk, .tuftSmallNight) }
    var window: FGSprite { pick(.windowDay, .windowDusk, .windowNight) }
    fileprivate var panorama: FGSprite { pick(.panoramaDay, .panoramaDusk, .panoramaNight) }
    fileprivate var meadowEdge: FGSprite { pick(.meadowEdgeDay, .meadowEdgeDusk, .meadowEdgeNight) }
}

// MARK: - Landscape

/// Something that stands in the valley, whatever the hour.
enum FGValleyProp: Hashable {
    case house, smoke, path, pineTall, pine, pineSmall, tree, bush, fence, tuft, tuftSmall, signpost, tent, fire

    func sprite(_ hour: AppLandscape) -> FGSprite {
        switch self {
        case .house: hour == .night ? .houseNight : .houseDay
        case .smoke: hour.pick(.smokeDay, .smokeDusk, .smokeNight)
        case .path: hour.pick(.pathDay, .pathDusk, .pathNight)
        case .pineTall: hour.pick(.pineTallDay, .pineTallDusk, .pineTallNight)
        case .pine: hour.pick(.pineDay, .pineDusk, .pineNight)
        case .pineSmall: hour.pick(.pineSmallDay, .pineSmallDusk, .pineSmallNight)
        case .tree: hour.pick(.treeDay, .treeDusk, .treeNight)
        case .bush: hour.pick(.bushDay, .bushDusk, .bushNight)
        case .fence: hour == .night ? .fenceNight : .fence
        case .tuft: hour.tuft
        case .tuftSmall: hour.tuftSmall
        case .signpost: .signpost
        case .tent: .tent
        case .fire: .fire
        }
    }
}

/// A landscape in drawing pixels, painted once per size and hour.
struct FGValleySketch: Hashable {
    struct Placed: Hashable {
        var prop: FGValleyProp
        var x: Int
        /// Where the prop touches the ground.
        var bottom: Int

        init(_ prop: FGValleyProp, x: Int, bottom: Int) {
            self.prop = prop
            self.x = x
            self.bottom = bottom
        }
    }

    var hour: AppLandscape
    var width: Int
    var height: Int
    /// The line where the lake meets the far woods.
    var horizon: Int
    /// The crest of the near meadow.
    var meadow: Int
    /// On the far hill, behind the meadow's crest.
    var far: [Placed] = []
    var near: [Placed] = []

    private static let panoramaHorizon = 190

    var image: CGImage? {
        FGPixelCache.painted("valley/\(hashDescription)", width: width, height: height) { canvas in
            let panorama = hour.panorama
            let top = horizon - Self.panoramaHorizon
            canvas.sky(hour.sky, to: horizon + 4)
            canvas.draw(panorama, x: (width - Int(panorama.size.width)) / 2, y: top)
            for item in far { draw(item, on: canvas) }
            // Lit windows warm the ground around the house at night.
            if hour == .night, let house = far.first(where: { $0.prop == .house }) {
                canvas.glow(x: house.x + 16, y: house.bottom - 12, radius: 24, color: 0xFFC02E, strength: 0.5)
                canvas.glow(x: house.x + 46, y: house.bottom - 12, radius: 24, color: 0xFFC02E, strength: 0.5)
            }
            if meadow < height {
                let edge = hour.meadowEdge, crest = 9
                canvas.tile(hour.meadow, y: meadow - crest + Int(edge.size.height))
                canvas.tile(edge, y: meadow - crest, height: Int(edge.size.height))
            }
            for item in near { draw(item, on: canvas) }
        }
    }

    private var hashDescription: String {
        let items = (far + near).map { "\($0.prop)\($0.x),\($0.bottom)" }.joined(separator: ";")
        return "\(hour)/\(width)x\(height)/\(horizon)/\(meadow)/\(items)"
    }

    private func draw(_ item: Placed, on canvas: FGPixelCanvas) {
        let sprite = item.prop.sprite(hour)
        canvas.draw(sprite, x: item.x, y: item.bottom - Int(sprite.size.height))
    }
}

/// The valley behind a screen. `layout` receives the size in drawing pixels.
struct FGValleyView: View {
    let layout: (_ hour: AppLandscape, _ width: Int, _ height: Int) -> FGValleySketch
    @Environment(\.fgLandscape) private var hour

    var body: some View {
        GeometryReader { proxy in
            let width = Int((proxy.size.width / fgPixel).rounded(.up)), height = Int((proxy.size.height / fgPixel).rounded(.up))
            if width > 0, height > 0, let image = layout(hour, width, height).image {
                Image(decorative: image, scale: 1 / fgPixel)
                    .interpolation(.none)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                    .clipped()
            }
        }
        .accessibilityHidden(true)
    }
}

/// The player's place as the plain background of any screen.
struct FGValleyBackground: View {
    @Environment(\.fgScenery) private var scenery

    var body: some View {
        if scenery.place != nil {
            FGSceneryView(kind: .backdrop)
        } else {
            FGValleyView { hour, width, height in
                let horizon = max(60, height * 34 / 100)
                return FGValleySketch(
                    hour: hour, width: width, height: height, horizon: horizon, meadow: horizon + max(34, height * 13 / 100),
                    far: [
                        .init(.pine, x: width / 9, bottom: horizon + 20),
                        .init(.pineSmall, x: width / 9 + 20, bottom: horizon + 20),
                        .init(.tree, x: width * 5 / 6, bottom: horizon + 24),
                    ]
                )
            }
        }
    }
}

// MARK: - Earth

/// The cut earth below the meadow, where the shelves are, or what the
/// player's place has instead.
struct FGSoilBackground: View {
    /// Points from the left edge to each upright between two columns.
    var posts: [CGFloat] = []
    @Environment(\.fgLook) private var look
    /// How far the turf hangs over what is above.
    static let overlap: CGFloat = 13 * fgPixel

    var body: some View {
        VStack(spacing: 0) {
            let edge = look.edge.size.height * fgPixel
            FGTiledSprite(look.edge).frame(height: edge)
            // The turf already carries the first rows of the earth.
            Color.clear.overlay { FGTiledSprite(look.ground).padding(.top, -edge) }.clipped()
        }
        .overlay {
            // Below the line of the ground and the cornice.
            if let post = look.post { FGShelfPosts(sprite: post, inner: posts).padding(.top, 24 * fgPixel) }
        }
        .accessibilityHidden(true)
    }
}

/// A plank across the wall for cartridges to stand on.
struct FGShelfPlank: View {
    @Environment(\.fgLook) private var look

    var body: some View {
        FGTiledSprite(look.shelf)
            .frame(height: FGSprite.shelf.size.height * fgPixel)
            .accessibilityHidden(true)
    }
}

// MARK: - The house

/// The wall and the floor of the hero's house, behind the settings.
struct FGRoomBackground: View {
    /// Height of the wall; below it, floorboards.
    var wall: CGFloat = 170

    var body: some View {
        VStack(spacing: 0) {
            FGTiledSprite(.wallpaper).frame(height: max(0, wall - FGSprite.wainscot.size.height * fgPixel))
            FGTiledSprite(.wainscot).frame(height: FGSprite.wainscot.size.height * fgPixel)
            FGTiledSprite(.floor)
        }
        .accessibilityHidden(true)
    }
}

/// The hero's house without furniture, behind the settings pages; the
/// background the player chose when it is not the valley.
struct FGHouseBackdrop: View {
    @Environment(\.fgBackdrop) private var backdrop

    var body: some View {
        if backdrop == .pixelWorld {
            FGRoomBackground(wall: 150).ignoresSafeArea()
        } else {
            FGSceneBackground()
        }
    }
}

/// The living room: a window on the valley, a lamp, the console on its
/// dresser, and the hero on the rug with the critter asleep.
struct FGLivingRoom: View {
    @Environment(\.fgLandscape) private var hour
    static let height: CGFloat = 120 * fgPixel
    /// The wall inside `height`, from its top.
    static let wall: CGFloat = 80 * fgPixel
    /// Where a phone half open like a book bends: the hero lives on the left
    /// page and the furniture on the right one.
    var hinge: CGRect?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width / fgPixel
            let middle = hinge.map { ($0.minX / fgPixel / 2).rounded() } ?? width / 2
            let furniture = hinge.map { (($0.maxX / fgPixel + width) / 2 - 66).rounded() } ?? middle
            ZStack(alignment: .topLeading) {
                place(hour.window, x: middle - 37, y: 6)
                place(.frameCritter, x: max(4, middle - 84), y: 12)
                place(.frameValley, x: furniture + 48, y: 6)
                if middle > 130 {
                    place(.plant, x: middle - 126, y: 48)
                }
                place(.dresser, x: furniture + 38, y: 56)
                place(.console, x: furniture + 42, y: 37)
                place(.plant, x: furniture + 72, y: 23)
                place(.lamp, x: middle - 88, y: 46)
                place(.rug, x: middle - 57, y: 82)
                FGActorPicture(.heroStand).fgOffset(CGFloat(middle - 14), 47)
                FGActorPicture(.mossBlink).offset(x: (middle - 45) * fgPixel, y: 71 * fgPixel)
            }
            .overlay(alignment: .topLeading) {
                if hour != .day {
                    RadialGradient(colors: [Color(rgb: 0xFFC02E).opacity(0.28), .clear], center: .center, startRadius: 4, endRadius: 88)
                        .frame(width: 176, height: 176)
                        .offset(x: (middle - 124) * fgPixel, y: 12 * fgPixel)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }

    private func place(_ sprite: FGSprite, x: CGFloat, y: CGFloat) -> some View {
        FGSpriteView(sprite).offset(x: (x * fgPixel).rounded(), y: y * fgPixel)
    }
}
