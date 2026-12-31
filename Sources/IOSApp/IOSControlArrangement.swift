import CryptoKit
import IOSRuntimeKit
import PlayerCore
import SwiftUI
import UIKit

/// Who places the touch controls: FGplay (from the game's control plan, kept
/// beside the image and re-laid out for every screen) or the player (the
/// positions saved in the editor).
enum IOSControlArrangementMode: String, Codable, Sendable {
    case automatic
    case custom
}

/// Side of a landscape iPhone where the camera housing (notch or Dynamic
/// Island) sits. iOS reports the same safe area on both sides, so only the
/// interface orientation tells which one it is.
enum IOSSensorHousingSide: Equatable, Sendable {
    case none
    case leading
    case trailing

    static func of(_ orientation: UIInterfaceOrientation, isPad: Bool) -> Self {
        guard !isPad else { return .none }
        switch orientation {
        // The top of the phone, where the housing is, points left.
        case .landscapeRight: return .leading
        case .landscapeLeft: return .trailing
        default: return .none
        }
    }
}

/// The window scene's interface orientation. Published so the layouts run
/// again when the phone turns half a circle, which changes no size.
@MainActor
final class IOSInterfaceOrientationMonitor: ObservableObject {
    static let shared = IOSInterfaceOrientationMonitor()

    @Published private(set) var orientation: UIInterfaceOrientation = .unknown

    func update(from scene: UIWindowScene?) {
        guard let scene else { return }
        let value: UIInterfaceOrientation
        #if compiler(>=6.2) // iOS 26 SDK API (Xcode 26+)
        if #available(iOS 26.0, *) {
            value = scene.effectiveGeometry.interfaceOrientation
        } else {
            value = scene.interfaceOrientation
        }
        #else
        value = scene.interfaceOrientation
        #endif
        if value != orientation { orientation = value }
    }

    /// Reads the orientation of the active window scene.
    func refresh() {
        update(from: UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
    }

    var sensorHousing: IOSSensorHousingSide {
        .of(orientation, isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }
}

/// What the automatic layout needs to know about the screen.
struct IOSControlArrangementContext: Equatable, Sendable {
    var container: CGSize
    var safeArea: EdgeInsets
    /// The game's logical resolution (its aspect ratio decides the free space).
    var gameSize: CGSize
    /// Leave the game image clear of controls, shrinking it when needed.
    var keepsGameClear: Bool
    var isPad: Bool
    /// How far the screen reaches beyond the container on each side (the
    /// notch and home-indicator strips the player view leaves out). Controls
    /// may sit there: those strips are fine to touch.
    var screenInsets = EdgeInsets()
    /// The side whose unsafe strip holds the camera: controls keep clear of
    /// all of it there, not only of the rounded corners.
    var sensorHousing: IOSSensorHousingSide = .none
    /// The console shell is drawn around the image: upright it takes a rim
    /// under it and a narrow margin on each side.
    var framesGame = false
    /// The magnifier has a button of its own. The arranger reads it from the
    /// buttons it is given.
    fileprivate(set) var hasMagnifierButton = false
    /// The hinge and the camera corner of a phone that opens, in points of
    /// the whole window.
    var shape = FGScreenShape()

    /// The container with the strips around it.
    private var screenSize: CGSize {
        CGSize(width: container.width + screenInsets.leading + screenInsets.trailing,
               height: container.height + screenInsets.top + screenInsets.bottom)
    }

    /// The hinge, when it crosses this screen.
    var fold: FGFold? { shape.matching(screenSize).fold }

    /// Where the camera and the clock are when they take a corner instead of
    /// the middle of an edge, in points of the whole window.
    var cameraCorner: CGRect? {
        // An iPad window has its own buttons in that corner.
        guard !isPad else { return nil }
        let size = screenSize
        let corner = shape.matching(size).occlusions.filter { area in
            let x = area.midX / size.width, y = area.midY / size.height
            return (x < 1 / 3 || x > 2 / 3) && (y < 1 / 3 || y > 2 / 3)
        }
        return corner.dropFirst().reduce(corner.first) { $0?.union($1) }
    }

    /// The side of a phone held sideways where the camera is.
    var housingSide: IOSSensorHousingSide {
        guard let corner = cameraCorner else { return sensorHousing }
        return corner.midX < screenSize.width / 2 ? .leading : .trailing
    }

    /// What controls keep clear of besides each other: the camera's corner
    /// and, half open, the hinge.
    var obstacles: [CGRect] {
        [cameraCorner, fold.flatMap { $0.isHalfOpen ? $0.frame : nil }].compactMap { $0 }
    }

    /// The camera's place on this screen plus `gap`.
    func housingZone(gap: CGFloat) -> CGRect? {
        cameraCorner?.insetBy(dx: -gap, dy: -gap)
            ?? IOSControlArranger.sensorHousingZone(in: container, safeArea: safeArea, side: sensorHousing, gap: gap)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.container == rhs.container && lhs.gameSize == rhs.gameSize
            && lhs.keepsGameClear == rhs.keepsGameClear && lhs.isPad == rhs.isPad
            && lhs.safeArea.top == rhs.safeArea.top && lhs.safeArea.bottom == rhs.safeArea.bottom
            && lhs.safeArea.leading == rhs.safeArea.leading && lhs.safeArea.trailing == rhs.safeArea.trailing
            && lhs.screenInsets.top == rhs.screenInsets.top && lhs.screenInsets.bottom == rhs.screenInsets.bottom
            && lhs.screenInsets.leading == rhs.screenInsets.leading
            && lhs.screenInsets.trailing == rhs.screenInsets.trailing
            && lhs.sensorHousing == rhs.sensorHousing && lhs.framesGame == rhs.framesGame
            && lhs.shape == rhs.shape
    }

    /// Distance from a view's frame to the edges of its window.
    @MainActor static func screenInsets(of proxy: GeometryProxy) -> EdgeInsets {
        let frame = proxy.frame(in: .global)
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?.bounds ?? UIScreen.main.bounds
        guard window.width > 0, window.height > 0 else { return EdgeInsets() }
        return EdgeInsets(top: max(0, frame.minY), leading: max(0, frame.minX),
                          bottom: max(0, window.height - frame.maxY), trailing: max(0, window.width - frame.maxX))
    }

    /// The safe area left inside a view that stays within the safe area.
    /// Its proxy still reports the window's insets, which `screenInsets`
    /// already counts as strips beyond the container; adding both counted
    /// the notch strips twice.
    @MainActor static func innerSafeArea(of proxy: GeometryProxy, screenInsets outer: EdgeInsets) -> EdgeInsets {
        let safe = proxy.safeAreaInsets
        return EdgeInsets(top: max(0, safe.top - outer.top), leading: max(0, safe.leading - outer.leading),
                          bottom: max(0, safe.bottom - outer.bottom), trailing: max(0, safe.trailing - outer.trailing))
    }

    var isLandscape: Bool { container.width > container.height }

    /// A typical screen of each kind, for the positions stored with an
    /// automatic layout (used only if the player edits it).
    static func nominal(for variant: IOSControlLayoutVariant) -> Self {
        let gameSize = CGSize(width: 640, height: 480)
        switch variant {
        case .phoneLandscape:
            return Self(container: CGSize(width: 874, height: 402),
                        safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62),
                        gameSize: gameSize, keepsGameClear: true, isPad: false)
        case .phonePortrait:
            return Self(container: CGSize(width: 402, height: 874),
                        safeArea: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0),
                        gameSize: gameSize, keepsGameClear: true, isPad: false)
        case .padLandscape:
            return Self(container: CGSize(width: 1210, height: 834),
                        safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
                        gameSize: gameSize, keepsGameClear: true, isPad: true)
        case .padPortrait:
            return Self(container: CGSize(width: 834, height: 1210),
                        safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
                        gameSize: gameSize, keepsGameClear: true, isPad: true)
        case .openPortrait, .tabletop, .openLandscape, .book:
            let size = variant.isLandscape ? CGSize(width: 951, height: 669) : CGSize(width: 669, height: 951)
            let hinge = variant.isLandscape ? CGRect(x: 455.5, y: 0, width: 40, height: 669) : CGRect(x: 0, y: 455.5, width: 669, height: 40)
            return Self(container: size, safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
                        gameSize: gameSize, keepsGameClear: true, isPad: false, framesGame: true,
                        shape: FGScreenShape(size: size, fold: FGFold(frame: hinge, isHalfOpen: variant == .tabletop || variant == .book)))
        }
    }
}

extension UUID {
    /// The same id every time an automatic layout is rebuilt, so a button
    /// keeps its identity (and any press in progress) across rebuilds.
    static func stableControlID(_ name: String) -> UUID {
        let digest = Array(SHA256.hash(data: Data(("fgplay.control." + name).utf8)))
        var bytes = (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
                     digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15])
        bytes.6 = (bytes.6 & 0x0F) | 0x50
        bytes.8 = (bytes.8 & 0x3F) | 0x80
        return UUID(uuid: bytes)
    }
}

extension IOSInputKey {
    /// The touch key for a key named by a control plan.
    init?(planKey key: GameKeyboardKey) {
        switch key {
        case .enter: self = .returnKey
        case .leftShift: self = .shift
        case .leftControl: self = .control
        case .leftAlt: self = .alt
        default:
            guard let value = IOSInputKey(rawValue: key.rawValue) else { return nil }
            self = value
        }
    }
}

/// The result: where every control goes and the space the game image must
/// leave free for them.
struct IOSControlArrangement: Equatable, Sendable {
    /// Space (beyond the safe area) the game image keeps clear: left/right
    /// in landscape, bottom in portrait. Zero when controls overlay the game.
    var reservedInsets: EdgeInsets
    /// Where the game image ends up, in container points.
    var gameFrame: CGRect
    /// Element id → centre and diameter.
    var placements: [UUID: Placement]
    /// Pausa, which every layout has, and where the magnifier goes.
    var pause = Placement(center: .zero, size: 48)
    var magnifier = Placement(center: .zero, size: 48)
    /// Where the names of the fast-forward button and Pausa go.
    var legends = Legends.none
    /// Height of the console's rim under the image, upright.
    var rim: CGFloat = 0

    struct Placement: Equatable, Sendable {
        var center: CGPoint
        /// Diameter, or height of a button wider than tall.
        var size: CGFloat
        var width: CGFloat?

        var frame: CGRect {
            let width = width ?? size
            return CGRect(x: center.x - width / 2, y: center.y - size / 2, width: width, height: size)
        }
    }

    enum Legends: Sendable {
        case none, beside, below
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.gameFrame == rhs.gameFrame && lhs.placements == rhs.placements
            && lhs.pause == rhs.pause && lhs.magnifier == rhs.magnifier && lhs.legends == rhs.legends && lhs.rim == rhs.rim
            && lhs.reservedInsets.leading == rhs.reservedInsets.leading
            && lhs.reservedInsets.trailing == rhs.reservedInsets.trailing
            && lhs.reservedInsets.bottom == rhs.reservedInsets.bottom
            && lhs.reservedInsets.top == rhs.reservedInsets.top
    }

    /// The elements with their arranged centres (normalised) and sizes, ready
    /// for the overlay or as the editor's starting point.
    func applied(to elements: [IOSControlElement], in container: CGSize) -> [IOSControlElement] {
        guard container.width > 0, container.height > 0 else { return elements }
        return elements.map { element in
            guard let placement = placements[element.id] else { return element }
            var value = element
            value.center = .init(x: placement.center.x / container.width, y: placement.center.y / container.height)
            value.size = placement.size
            value.aspect = placement.width.map { Double($0 / placement.size) }
            return value
        }
    }
}

/// Lays the controls out the way a handheld does: the stick on the left, the
/// confirm button large on the right with the most used buttons in a circle
/// around it, and the rarely used ones in small rows above. Everything stays
/// in the space beside (landscape) or below (portrait) the game image.
enum IOSControlArranger {
    struct Metrics {
        var center: CGFloat
        var ring: CGFloat
        var extra: CGFloat
        var stick: CGFloat
        var gap: CGFloat
        var margin: CGFloat
        /// Making room may shrink the image to this share of its natural
        /// size at most; below it the controls go back over the image.
        var minimumGameScale: CGFloat

        static let phone = Metrics(center: 66, ring: 48, extra: 44, stick: 132, gap: 6, margin: 10,
                                   minimumGameScale: 0.7)
        /// A tall phone held upright has room for a real console's buttons.
        static let tallPhone = Metrics(center: 84, ring: 56, extra: 44, stick: 156, gap: 6, margin: 10,
                                       minimumGameScale: 0.7)
        static let pad = Metrics(center: 84, ring: 58, extra: 48, stick: 152, gap: 8, margin: 16,
                                 minimumGameScale: 0.7)
        /// The almost square screen of a phone that opens, closed and held
        /// sideways: even making room the image is larger than upright.
        static let squarePhone = Metrics(center: 62, ring: 44, extra: 44, stick: 120, gap: 6, margin: 10,
                                         minimumGameScale: 0.6)

        static func fitting(_ context: IOSControlArrangementContext) -> Metrics {
            if context.isPad { return .pad }
            if context.isLandscape, context.keepsGameClear, context.cameraCorner != nil { return .squarePhone }
            return !context.isLandscape && context.container.height >= 780 && context.container.width >= 370 ? .tallPhone : .phone
        }
    }

    /// Diameter of Pausa, fast-forward, the keyboard and the magnifier.
    static let systemButton: CGFloat = 48

    /// Room for Pausa, fast-forward and the magnifier at the top: the game's
    /// buttons start below it.
    static let topBarHeight: CGFloat = IOSControlPlacementResolver.topReservedHeight

    static func arrange(_ elements: [IOSControlElement], context: IOSControlArrangementContext) -> IOSControlArrangement {
        let outer = context.screenInsets
        guard outer.top == 0, outer.leading == 0, outer.bottom == 0, outer.trailing == 0 else {
            // Lay out on the whole screen (its extra strips count as unsafe
            // area the game never uses), then return to container points.
            var screen = context
            screen.container = CGSize(width: context.container.width + outer.leading + outer.trailing,
                                      height: context.container.height + outer.top + outer.bottom)
            screen.safeArea = EdgeInsets(top: context.safeArea.top + outer.top,
                                         leading: context.safeArea.leading + outer.leading,
                                         bottom: context.safeArea.bottom + outer.bottom,
                                         trailing: context.safeArea.trailing + outer.trailing)
            screen.screenInsets = EdgeInsets()
            var result = arrange(elements, context: screen)
            func moved(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - outer.leading, y: point.y - outer.top) }
            result.gameFrame = result.gameFrame.offsetBy(dx: -outer.leading, dy: -outer.top)
            for (id, placement) in result.placements { result.placements[id]?.center = moved(placement.center) }
            result.pause.center = moved(result.pause.center)
            result.magnifier.center = moved(result.magnifier.center)
            return result
        }
        let size = context.container
        guard size.width > 0, size.height > 0 else {
            return IOSControlArrangement(reservedInsets: .init(), gameFrame: .zero, placements: [:])
        }
        var context = context
        let magnifier = elements.first { $0.kind == .hostMagnifier }
        context.hasMagnifierButton = magnifier != nil
        var result = context.fold.map { arrangeOpened(elements, fold: $0, context: context) }
            ?? arrangeAroundImage(elements, metrics: .fitting(context), context: context)
        if let magnifier { result.placements[magnifier.id] = result.magnifier }
        // Last of all, so that nothing moves to make room for it.
        if let keyboard = elements.first(where: { $0.kind == .hostKeyboard }) {
            let point = keyboardPoint(in: result, pause: result.pause.frame,
                                      taken: result.placements.values.map(\.frame) + context.obstacles, elements: elements, context: context)
            result.placements[keyboard.id] = .init(center: point, size: systemButton)
        }
        return result
    }

    /// A free place for the keyboard button: beside the magnifier or
    /// fast-forward, else the nearest one clear of the image, and only then
    /// over it. `taken` is everything already on screen but Pausa.
    static func keyboardPoint(in arrangement: IOSControlArrangement, pause: CGRect, taken: [CGRect],
                              elements: [IOSControlElement], context: IOSControlArrangementContext) -> CGPoint {
        let size = context.container, side = systemButton
        let blocked = taken + [pause, context.housingZone(gap: 2)].compactMap { $0 }
        func isFree(_ point: CGPoint, _ others: [CGRect]) -> Bool {
            let frame = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
            return CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8).contains(frame)
                && !others.contains { $0.insetBy(dx: -4, dy: -4).intersects(frame) }
        }
        let magnifier = arrangement.magnifier.center, hasMagnifier = elements.contains { $0.kind == .hostMagnifier }
        let fastForward = elements.first { $0.kind == .hostTurbo }.flatMap { arrangement.placements[$0.id]?.center }
        // The middle of the row is the magnifier's while it is there.
        var wanted = hasMagnifier ? [CGPoint(x: magnifier.x - side - 12, y: magnifier.y), CGPoint(x: magnifier.x + side + 12, y: magnifier.y)] : [magnifier]
        if let fastForward {
            let below = side + 8 + (arrangement.legends == .below ? 14 : 0)
            wanted += [CGPoint(x: fastForward.x + side + 6, y: fastForward.y), CGPoint(x: fastForward.x, y: fastForward.y + below),
                       CGPoint(x: fastForward.x - side - 6, y: fastForward.y)]
        } else {
            // Fast-forward's own place, across from Pausa.
            wanted.append(CGPoint(x: size.width - (hasMagnifier && context.isLandscape ? (pause.midX + magnifier.x) / 2 : pause.midX), y: pause.midY))
        }
        wanted += [CGPoint(x: magnifier.x, y: magnifier.y + side + 12), CGPoint(x: pause.midX, y: pause.midY + side + 12)]

        // The editor's bar covers the top middle: nothing under it can be
        // picked up. On its side the console's screen is dark all the way up
        // and down, and the buttons go on the coloured part.
        let editorBar = CGRect(x: size.width / 2 - 200, y: 0, width: 400, height: 72)
        var screen = arrangement.gameFrame
        if context.framesGame, context.isLandscape, context.fold == nil {
            screen = CGRect(x: screen.minX - FGConsoleShell.sideRim, y: 0, width: screen.width + 2 * FGConsoleShell.sideRim, height: size.height)
        }
        for clear in [blocked + [screen, editorBar], blocked + [arrangement.gameFrame], blocked] {
            if let point = wanted.first(where: { isFree($0, clear) }) { return point }
            let point = IOSControlPlacementResolver.nearestFreeCenter(
                to: fastForward ?? pause.center, size: CGSize(width: side, height: side), in: size, obstacles: clear,
                top: max(IOSControlPlacementResolver.edgeInset, context.isLandscape ? 0 : context.safeArea.top))
            if isFree(point, clear) { return point }
        }
        return wanted[0]
    }

    /// Beside or below the image, on a screen in one piece. `lift` raises the
    /// main controls of a tall screen held sideways towards the thumbs.
    static func arrangeAroundImage(_ elements: [IOSControlElement], metrics: Metrics, lift: CGFloat = 0,
                                   context: IOSControlArrangementContext) -> IOSControlArrangement {
        let center = elements.first { $0.kind == .button && $0.slot == .center }
        let ring = elements.filter { $0.kind == .button && $0.slot == .ring }
        let extras = elements.filter { ($0.kind == .button && ($0.slot == .extra || $0.slot == nil)) }
        // With both, the joystick goes below, whichever was added first.
        let stick = elements.first { $0.kind == .joystick } ?? elements.first { $0.kind == .directionalPad }
        let pad = elements.first { $0.kind == .directionalPad && $0.id != stick?.id }
        let leftExtras = elements.filter { $0.kind == .hostTurbo }
        let offsets = ringOffsets(count: ring.count, metrics: metrics)
        let cluster = clusterBounds(offsets: offsets, metrics: metrics, hasCenter: center != nil)
        let stickSize = stick == nil ? 0 : metrics.stick

        return context.isLandscape
            ? arrangeLandscape(center: center, ring: ring, offsets: offsets, cluster: cluster, extras: extras,
                               stick: stick, secondStick: pad, stickSize: stickSize, leftExtras: leftExtras,
                               metrics: metrics, lift: lift, context: context)
            : arrangePortrait(center: center, ring: ring, offsets: offsets, cluster: cluster, extras: extras,
                              stick: stick, secondStick: pad, stickSize: stickSize, leftExtras: leftExtras,
                              metrics: metrics, context: context)
    }

    // MARK: Ring

    /// Satellite centres relative to the confirm button, most used first.
    /// They wrap round its left side in a "C" open towards the screen edge:
    /// the thumb reaches left, down-left and up easily, and nothing sits
    /// under the edge of the screen. The first one (Atrás) goes down-left,
    /// like B beside A on a handheld.
    static func ringOffsets(count: Int, metrics: Metrics) -> [CGPoint] {
        guard count > 0 else { return [] }
        let angles: [Double]
        switch count {
        case 1: angles = [225]
        case 2: angles = [225, 150]
        case 3: angles = [230, 160, 95]
        case 4: angles = [235, 175, 115, 290]
        case 5: angles = [228, 180, 132, 276, 84]
        default:
            // More than the usual five: close the circle evenly.
            let step = 360.0 / Double(count)
            angles = (0..<count).map { (228.0 + Double($0) * step).truncatingRemainder(dividingBy: 360) }
        }
        // Far enough out to clear the confirm button and each neighbour.
        var radius = metrics.center / 2 + metrics.ring / 2 + metrics.gap
        let sorted = angles.sorted()
        if sorted.count > 1 {
            var smallest = 360.0
            for (index, angle) in sorted.enumerated() {
                let next = index + 1 < sorted.count ? sorted[index + 1] : sorted[0] + 360
                smallest = min(smallest, next - angle)
            }
            radius = max(radius, (metrics.ring + metrics.gap) / CGFloat(2 * sin(smallest * .pi / 360)))
        }
        return angles.map { degrees in
            let radians = degrees * .pi / 180
            return CGPoint(x: CGFloat(cos(radians)) * radius, y: -CGFloat(sin(radians)) * radius)
        }
    }

    /// Bounds of the cluster relative to the confirm button's centre.
    static func clusterBounds(offsets: [CGPoint], metrics: Metrics, hasCenter: Bool) -> CGRect {
        var bounds = hasCenter
            ? CGRect(x: -metrics.center / 2, y: -metrics.center / 2, width: metrics.center, height: metrics.center)
            : .null
        for offset in offsets {
            bounds = bounds.union(CGRect(x: offset.x - metrics.ring / 2, y: offset.y - metrics.ring / 2,
                                         width: metrics.ring, height: metrics.ring))
        }
        return bounds.isNull ? .zero : bounds
    }

    // MARK: Game frame

    /// The game fitted into `area`, centred horizontally; in portrait it sits
    /// between the top and the centre of the area, like the native renderer.
    static func fittedGameFrame(gameSize: CGSize, in area: CGRect, portrait: Bool) -> CGRect {
        guard gameSize.width > 0, gameSize.height > 0, area.width > 0, area.height > 0 else { return area }
        let scale = min(area.width / gameSize.width, area.height / gameSize.height)
        let fitted = CGSize(width: gameSize.width * scale, height: gameSize.height * scale)
        let x = area.minX + (area.width - fitted.width) / 2
        let y: CGFloat
        if portrait {
            let top = area.minY
            let centered = area.minY + (area.height - fitted.height) / 2
            y = (top + centered) / 2
        } else {
            y = area.minY + (area.height - fitted.height) / 2
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: fitted)
    }

    // MARK: Landscape

    private static func arrangeLandscape(
        center: IOSControlElement?, ring: [IOSControlElement], offsets: [CGPoint], cluster: CGRect,
        extras: [IOSControlElement], stick: IOSControlElement?, secondStick: IOSControlElement?,
        stickSize: CGFloat, leftExtras: [IOSControlElement], metrics: Metrics, lift: CGFloat,
        context: IOSControlArrangementContext
    ) -> IOSControlArrangement {
        let size = context.container
        let safe = context.safeArea
        let housing = context.housingZone(gap: metrics.gap), housingSide = context.housingSide
        // A camera in the corner leaves the rest of its strip free.
        let corner = context.cameraCorner == nil ? nil : housing
        // Clear of the rounded corners; the rest of the unsafe strip is usable
        // for touch except where the notch / Dynamic Island sits.
        let leftInset = max(metrics.margin, corner == nil ? safe.leading * 0.4 : 14)
        let rightInset = max(metrics.margin, corner == nil ? safe.trailing * 0.4 : 14)
        var bottomInset = max(metrics.margin, safe.bottom * 0.5 + 6) + lift
        // Both thumbs go above a camera in a lower corner, level.
        if let corner, corner.midY > size.height / 2 { bottomInset = max(bottomInset, size.height - corner.minY) }
        let contentWidth = max(cluster.width, stickSize, metrics.extra * 2 + metrics.gap)

        var placements: [UUID: IOSControlArrangement.Placement] = [:]
        // Right: the cluster in the bottom corner, extras above it. On the
        // camera side it moves in just enough to clear the housing.
        var okCenter = CGPoint(x: size.width - rightInset - cluster.maxX,
                               y: size.height - bottomInset - cluster.maxY)
        if housingSide == .trailing, let housing {
            var group: [IOSControlArrangement.Placement] = offsets.map {
                .init(center: CGPoint(x: okCenter.x + $0.x, y: okCenter.y + $0.y), size: metrics.ring)
            }
            if center != nil { group.append(.init(center: okCenter, size: metrics.center)) }
            okCenter.x -= clearingShift(of: group, from: housing, direction: -1)
        }
        if let center { placements[center.id] = .init(center: okCenter, size: metrics.center) }
        for (element, offset) in zip(ring, offsets) {
            placements[element.id] = .init(center: CGPoint(x: okCenter.x + offset.x, y: okCenter.y + offset.y),
                                           size: metrics.ring)
        }
        let rightColumn = CGRect(x: size.width - rightInset - contentWidth, y: topBarHeight,
                                 width: contentWidth, height: okCenter.y + cluster.minY - metrics.gap - topBarHeight)

        // Left: the stick level with the confirm button, extras above. On the
        // camera side it sits as low as it can, below most of the housing.
        var stickBottom = size.height - bottomInset
        var leftGroup: [UUID] = []
        if let stick {
            let lowest = size.height - bottomInset - stickSize / 2
            let stickCenter = CGPoint(x: leftInset + contentWidth / 2,
                                      y: housingSide == .leading && housing != nil && corner == nil
                                          ? lowest : min(okCenter.y, lowest))
            placements[stick.id] = .init(center: stickCenter, size: stickSize)
            leftGroup.append(stick.id)
            stickBottom = stickCenter.y - stickSize / 2
            if let secondStick {
                // Both movement controls: the cross pad above the stick.
                let padSize = min(stickSize * 0.8, max(metrics.extra, stickBottom - topBarHeight - metrics.gap))
                let padCenter = CGPoint(x: stickCenter.x, y: stickBottom - metrics.gap - padSize / 2)
                placements[secondStick.id] = .init(center: padCenter, size: padSize)
                leftGroup.append(secondStick.id)
                stickBottom = padCenter.y - padSize / 2
            }
        }
        if housingSide == .leading, let housing {
            let shift = clearingShift(of: leftGroup.compactMap { placements[$0] }, from: housing, direction: 1)
            for id in leftGroup { placements[id]?.center.x += shift }
        }
        // On a phone the top of each side holds a system button: fast-forward
        // on the left, Pausa on the right. The iPad keeps fast-forward by the
        // stick, away from the window controls in its corner.
        let systemY = metrics.margin + 2 + systemButton / 2
        // Under a camera in the upper corner.
        func systemRow(_ side: IOSSensorHousingSide) -> CGFloat {
            guard let corner, housingSide == side, corner.minY < systemY + systemButton / 2 else { return systemY }
            return corner.maxY + systemButton / 2
        }
        let leftTop = topBarHeight + systemRow(.leading) - systemY
        let leftColumn = CGRect(x: leftInset, y: leftTop, width: contentWidth,
                                height: stickBottom - metrics.gap - leftTop)

        // Fast-forward and anything the right column cannot hold go left.
        // Slots over the camera housing stay empty.
        let rightAvoid = housingSide == .trailing ? housing : nil
        let leftAvoid = housingSide == .leading ? housing : nil
        // As many per row as before, but as wide as the column lets them be.
        let perRow = max(1, Int((contentWidth + metrics.gap) / (metrics.extra + metrics.gap)))
        // Off the console's bezel, where the plastic starts.
        let bezel: CGFloat = context.framesGame && !context.isPad ? 8 : 0
        let wide = ((contentWidth - bezel - metrics.gap * CGFloat(perRow - 1)) / CGFloat(perRow)).rounded(.down)
        let extraWidth: CGFloat? = wide > metrics.extra + 4 ? min(wide, 92) : nil
        let rightCapacity = gridCapacity(in: rightColumn, item: metrics.extra, gap: metrics.gap,
                                         alignRight: true, avoiding: rightAvoid, width: extraWidth)
        let rightItems = Array(extras.prefix(rightCapacity))
        var leftItems = (context.isPad ? leftExtras : []) + Array(extras.dropFirst(rightCapacity))
        place(rightItems, in: rightColumn, item: metrics.extra, gap: metrics.gap, alignRight: true,
              avoiding: rightAvoid, width: extraWidth, into: &placements)
        if !context.isPad {
            // A game with very many keys: one more shares fast-forward's row,
            // and beyond that the column takes three small ones per row.
            var topLeft = leftExtras
            var item = metrics.extra, width = extraWidth
            func capacity() -> Int {
                gridCapacity(in: leftColumn, item: item, gap: metrics.gap, avoiding: leftAvoid, width: width)
            }
            if leftItems.count > capacity() + (topLeft.count < 2 ? 1 : 0) { (item, width) = (40, nil) }
            if leftItems.count > capacity(), topLeft.count < 2 { topLeft.append(leftItems.removeLast()) }
            place(leftItems, in: leftColumn, item: item, gap: metrics.gap, alignRight: false,
                  avoiding: leftAvoid, width: width, into: &placements)
            for (index, element) in topLeft.enumerated() {
                let x = topLeft.count == 1 ? leftColumn.midX : leftColumn.minX + contentWidth * (index == 0 ? 0.25 : 0.75)
                placements[element.id] = .init(center: CGPoint(x: x, y: systemRow(.leading)), size: systemButton)
            }
        } else {
            place(leftItems, in: leftColumn, item: metrics.extra, gap: metrics.gap, alignRight: false,
                  avoiding: leftAvoid, width: extraWidth, into: &placements)
        }
        var pause = CGPoint(x: context.isPad ? size.width - rightInset - systemButton / 2 : rightColumn.midX,
                            y: context.isPad ? safe.top + systemY : systemRow(.trailing))
        var magnifier = CGPoint(x: pause.x - systemButton - metrics.gap * 2, y: pause.y)
        if !context.isPad, context.hasMagnifierButton {
            pause.x = rightColumn.maxX - contentWidth / 4
            magnifier.x = rightColumn.minX + contentWidth / 4
        }

        // Each side's gutter reaches as far in as its controls do.
        let leftIDs = Set(leftGroup + extras.dropFirst(rightCapacity).map(\.id) + leftExtras.map(\.id))
        var leftEdge = leftInset + contentWidth
        var rightEdge = size.width - rightInset - contentWidth
        for (id, placement) in placements {
            if leftIDs.contains(id) {
                leftEdge = max(leftEdge, placement.frame.maxX)
            } else {
                rightEdge = min(rightEdge, placement.frame.minX)
            }
        }
        let leftGutter = leftEdge + metrics.gap
        let rightGutter = size.width - rightEdge + metrics.gap

        // The game as the renderer would place it without controls, and with
        // the gutters kept clear. It uses the whole height: in landscape only
        // the home indicator sits below it.
        let unsafeArea = CGRect(x: safe.leading, y: 0, width: size.width - safe.leading - safe.trailing,
                                height: size.height)
        let natural = fittedGameFrame(gameSize: context.gameSize, in: unsafeArea, portrait: false)
        var reserved = EdgeInsets()
        var gameFrame = natural
        // Making room only takes space from the image: it never reaches past
        // where it was, so a wider gutter on one side shrinks it from there.
        if context.keepsGameClear, natural.minX < leftGutter || natural.maxX > size.width - rightGutter {
            // An image that shrinks anyway leaves room for the console's rim.
            let rim = context.framesGame ? FGConsoleShell.sideRim : 0
            let minX = max(leftGutter + rim, natural.minX)
            let maxX = min(size.width - rightGutter - rim, natural.maxX)
            let area = CGRect(x: minX, y: 0, width: max(1, maxX - minX), height: size.height)
            let shrunk = fittedGameFrame(gameSize: context.gameSize, in: area, portrait: false)
            if shrunk.width >= natural.width * metrics.minimumGameScale {
                gameFrame = shrunk
                reserved = EdgeInsets(top: 0, leading: max(0, minX - safe.leading), bottom: 0,
                                      trailing: max(0, size.width - maxX - safe.trailing))
            }
        }
        return IOSControlArrangement(
            reservedInsets: reserved, gameFrame: gameFrame, placements: placements,
            pause: .init(center: pause, size: systemButton), magnifier: .init(center: magnifier, size: systemButton),
            legends: context.isPad || context.hasMagnifierButton ? .none : .below)
    }

    // MARK: Camera housing

    /// The notch or Dynamic Island in the middle of one side strip, plus a
    /// gap. It ends about 14 pt short of the safe area; the Dynamic Island
    /// (strips of 55 pt and more) is 126 pt long, a notch about 210 pt.
    static func sensorHousingZone(in size: CGSize, safeArea safe: EdgeInsets, side: IOSSensorHousingSide,
                                  gap: CGFloat) -> CGRect? {
        let strip: CGFloat
        switch side {
        case .none: return nil
        case .leading: strip = safe.leading
        case .trailing: strip = safe.trailing
        }
        guard strip > 20 else { return nil }
        let depth = strip - 14 + gap
        let half = (strip >= 55 ? 63 : 105) + gap
        let x = side == .leading ? 0 : size.width - depth
        return CGRect(x: x, y: size.height / 2 - half, width: depth, height: 2 * half)
    }

    static func clears(_ placement: IOSControlArrangement.Placement, _ zone: CGRect) -> Bool {
        if placement.width != nil { return !placement.frame.intersects(zone) }
        let nearest = CGPoint(x: min(max(placement.center.x, zone.minX), zone.maxX),
                              y: min(max(placement.center.y, zone.minY), zone.maxY))
        return hypot(placement.center.x - nearest.x, placement.center.y - nearest.y) >= placement.size / 2
    }

    /// How far a group of controls moves sideways (`direction` +1 right,
    /// -1 left) so that none of it covers `zone`.
    static func clearingShift(of group: [IOSControlArrangement.Placement], from zone: CGRect,
                              direction: CGFloat) -> CGFloat {
        var shift: CGFloat = 0
        while shift < 400, group.contains(where: {
            !clears(.init(center: CGPoint(x: $0.center.x + direction * shift, y: $0.center.y), size: $0.size), zone)
        }) {
            shift += 1
        }
        return shift
    }

    // MARK: Portrait

    private static func arrangePortrait(
        center: IOSControlElement?, ring: [IOSControlElement], offsets: [CGPoint], cluster: CGRect,
        extras: [IOSControlElement], stick: IOSControlElement?, secondStick: IOSControlElement?,
        stickSize: CGFloat, leftExtras: [IOSControlElement], metrics: Metrics,
        context: IOSControlArrangementContext
    ) -> IOSControlArrangement {
        let size = context.container
        let safe = context.safeArea
        let sideInset = metrics.margin + 4
        let bottomInset = max(metrics.margin, safe.bottom + 4)
        // The rarely used buttons: a phone has them at the foot, like Start
        // and Select; on an iPad they stay above the circle, near the thumb.
        let rowsAreAtFoot = !context.isPad
        let columns = max(1, Int((size.width - 2 * sideInset + metrics.gap) / (metrics.extra + metrics.gap)))
        let rows = extras.isEmpty ? 0 : extras.count <= 4 ? 1 : max(2, Int(ceil(Double(extras.count) / Double(columns))))
        let rowsHeight = CGFloat(rows) * (metrics.extra + metrics.gap)
        let mainHeight = max(cluster.height, stickSize + (secondStick == nil ? 0 : stickSize * 0.7))
        let rim: CGFloat = !context.framesGame ? 0 : size.height >= 780 ? 28 : 12
        let side: CGFloat = context.framesGame ? 8 : 0
        // Under the image: fast-forward and Pausa.
        let systemHeight = rim + metrics.gap + systemButton
        let controlsHeight = bottomInset + mainHeight + rowsHeight + metrics.gap * 2 + systemHeight

        let safeArea = CGRect(x: safe.leading + side, y: safe.top, width: size.width - safe.leading - safe.trailing - 2 * side,
                              height: size.height - safe.top - safe.bottom)
        let natural = fittedGameFrame(gameSize: context.gameSize, in: safeArea, portrait: true)
        var reserved = EdgeInsets(top: 0, leading: side, bottom: 0, trailing: side)
        var gameFrame = natural
        if context.keepsGameClear {
            // Reserved even when the image already clears the controls, so it
            // never moves when they change.
            let extra = max(0, controlsHeight - safe.bottom)
            let area = CGRect(x: safeArea.minX, y: safeArea.minY, width: safeArea.width,
                              height: max(1, safeArea.height - extra))
            let shrunk = fittedGameFrame(gameSize: context.gameSize, in: area, portrait: true)
            if shrunk.height >= natural.height * metrics.minimumGameScale {
                gameFrame = shrunk
                reserved.bottom = extra
            }
        }

        if context.framesGame {
            // At the top of the console: the renderer centres the image in
            // what is left, so the space under it is reserved as well.
            reserved.bottom = max(reserved.bottom, safeArea.height - gameFrame.height - 8)
            gameFrame = fittedGameFrame(
                gameSize: context.gameSize,
                in: CGRect(x: safeArea.minX, y: safeArea.minY, width: safeArea.width, height: max(1, safeArea.height - reserved.bottom)),
                portrait: true)
        }

        // Fast-forward and Pausa right under the image, when they fit there.
        let systemFloor = gameFrame.maxY + systemHeight + metrics.gap
        let mainFloor = size.height - bottomInset - (rowsAreAtFoot ? rowsHeight : 0)
        let mainCeiling = mainFloor - mainHeight - (rowsAreAtFoot ? 0 : rowsHeight)
        let isRowFree = systemFloor <= mainCeiling + metrics.gap
        // Spare height lifts the main controls a little towards the thumbs.
        let lift = isRowFree && rowsAreAtFoot ? min(40, max(0, mainCeiling - systemFloor) * 0.45) : 0

        var placements: [UUID: IOSControlArrangement.Placement] = [:]
        let okCenter = CGPoint(x: size.width - sideInset - cluster.maxX, y: mainFloor - lift - cluster.maxY)
        if let center { placements[center.id] = .init(center: okCenter, size: metrics.center) }
        for (element, offset) in zip(ring, offsets) {
            placements[element.id] = .init(center: CGPoint(x: okCenter.x + offset.x, y: okCenter.y + offset.y),
                                           size: metrics.ring)
        }
        var mainTop = okCenter.y + cluster.minY
        if let stick {
            let stickCenter = CGPoint(x: sideInset + stickSize / 2, y: min(okCenter.y, mainFloor - lift - stickSize / 2))
            placements[stick.id] = .init(center: stickCenter, size: stickSize)
            mainTop = min(mainTop, stickCenter.y - stickSize / 2)
            if let secondStick {
                let padSize = stickSize * 0.7
                let padCenter = CGPoint(x: stickCenter.x, y: stickCenter.y - stickSize / 2 - metrics.gap - padSize / 2)
                placements[secondStick.id] = .init(center: padCenter, size: padSize)
                mainTop = min(mainTop, padCenter.y - padSize / 2)
            }
        }
        if rowsAreAtFoot {
            placeRows(extras, rows: rows, floor: size.height - bottomInset, width: size.width, sideInset: sideInset,
                      metrics: metrics, into: &placements)
        } else {
            let area = CGRect(x: sideInset, y: mainTop - metrics.gap - rowsHeight, width: size.width - 2 * sideInset, height: rowsHeight)
            place(extras, in: area, item: metrics.extra, gap: metrics.gap, alignRight: true, into: &placements)
        }

        let systemY = isRowFree ? gameFrame.maxY + rim + metrics.gap + 4 + systemButton / 2
            : max(safe.top + metrics.margin + 2, context.housingZone(gap: metrics.gap)?.maxY ?? 0) + systemButton / 2
        // In the corner of an iPad window its own controls come first.
        let systemX = sideInset + 10 + systemButton / 2 + (isRowFree || !context.isPad ? 0 : 80)
        for (index, element) in leftExtras.enumerated() {
            placements[element.id] = .init(
                center: CGPoint(x: systemX + CGFloat(index) * (systemButton + metrics.gap), y: systemY), size: systemButton)
        }
        let pause = CGPoint(x: size.width - sideInset - 10 - systemButton / 2, y: systemY)
        let magnifier = CGPoint(x: isRowFree ? size.width / 2 : pause.x - systemButton - metrics.gap * 2, y: systemY)
        return IOSControlArrangement(
            reservedInsets: reserved, gameFrame: gameFrame, placements: placements,
            pause: .init(center: pause, size: systemButton), magnifier: .init(center: magnifier, size: systemButton),
            legends: isRowFree ? .beside : .none, rim: rim)
    }

    /// Wide buttons in even, centred rows; the first one ends up lowest.
    private static func placeRows(_ items: [IOSControlElement], rows: Int, floor: CGFloat, width: CGFloat, sideInset: CGFloat,
                                  metrics: Metrics, into placements: inout [UUID: IOSControlArrangement.Placement]) {
        guard rows > 0, !items.isEmpty else { return }
        let perRow = Int(ceil(Double(items.count) / Double(rows)))
        let room = width - 2 * sideInset
        let itemWidth = min(92, ((room - metrics.gap * CGFloat(perRow - 1)) / CGFloat(perRow)).rounded(.down))
        for row in 0..<rows {
            let line = items.dropFirst(row * perRow).prefix(perRow)
            guard !line.isEmpty else { break }
            let count = CGFloat(line.count)
            let gap = line.count > 1 ? min(26, (room - itemWidth * count) / (count - 1)) : 0
            var x = (width - itemWidth * count - gap * (count - 1)) / 2 + itemWidth / 2
            let y = floor - metrics.extra / 2 - CGFloat(row) * (metrics.extra + metrics.gap)
            for element in line {
                placements[element.id] = .init(center: CGPoint(x: x.rounded(), y: y), size: metrics.extra,
                                               width: itemWidth > metrics.extra + 1 ? itemWidth : nil)
                x += itemWidth + gap
            }
        }
    }

    // MARK: Grids

    static func gridCapacity(in area: CGRect, item: CGFloat, gap: CGFloat,
                             alignRight: Bool = false, avoiding zone: CGRect? = nil, width: CGFloat? = nil) -> Int {
        guard area.width >= item, area.height >= item else { return 0 }
        let rows = Int((area.height + gap) / (item + gap))
        let lowestRowY = area.maxY - item / 2 - CGFloat(rows - 1) * (item + gap)
        return gridSlots(in: area, item: item, gap: gap, alignRight: alignRight, avoiding: zone, width: width)
            .prefix { $0.y >= lowestRowY - 0.5 }
            .count
    }

    /// Slot centres from the bottom row upwards, each row from the outer
    /// edge inwards, without end (rows above the area take what does not
    /// fit). Slots over `zone` are left out.
    private static func gridSlots(in area: CGRect, item: CGFloat, gap: CGFloat, alignRight: Bool,
                                  avoiding zone: CGRect?, width: CGFloat? = nil) -> AnySequence<CGPoint> {
        let step = width ?? item
        let columns = max(1, Int((max(area.width, step) + gap) / (step + gap)))
        return AnySequence(sequence(state: (row: 0, column: 0)) { state -> CGPoint? in
            while state.row <= 200 {
                let (row, column) = state
                state = column + 1 < columns ? (row, column + 1) : (row + 1, 0)
                let offset = CGFloat(column) * (step + gap)
                let point = CGPoint(x: alignRight ? area.maxX - step / 2 - offset : area.minX + step / 2 + offset,
                                    y: area.maxY - item / 2 - CGFloat(row) * (item + gap))
                if let zone, !clears(.init(center: point, size: item, width: width), zone) { continue }
                return point
            }
            return nil
        })
    }

    /// Fills `area` from its bottom row upwards. Items that do not fit are
    /// stacked above the area rather than dropped, so no button disappears.
    static func place(_ items: [IOSControlElement], in area: CGRect, item: CGFloat, gap: CGFloat,
                      alignRight: Bool, avoiding zone: CGRect? = nil, width: CGFloat? = nil,
                      into placements: inout [UUID: IOSControlArrangement.Placement]) {
        guard !items.isEmpty else { return }
        for (element, point) in zip(items, gridSlots(in: area, item: item, gap: gap, alignRight: alignRight,
                                                     avoiding: zone, width: width)) {
            placements[element.id] = .init(center: point, size: item, width: width)
        }
    }
}

/// "Botones del juego": what FGplay read from the game and the buttons it
/// placed, grouped as they appear on screen.
struct IOSDetectedControlsSection: View {
    let layout: IOSControlLayout
    let plan: GameControlPlan?

    private var buttons: [IOSControlElement] { layout.elements.filter { $0.kind == .button } }

    var body: some View {
        FGSection(title: "Botones del juego", footer: footer) {
            DisclosureGroup {
                VStack(spacing: 0) {
                    group("En el centro", buttons.filter { $0.slot == .center })
                    group("Alrededor", buttons.filter { $0.slot == .ring })
                    group("Aparte: menús y menos usados", buttons.filter { $0.slot == .extra || $0.slot == nil })
                }
            } label: {
                FGRowLabel(title: summary, systemImage: "wand.and.stars", tint: FG.sun)
            }
            .padding(.vertical, 10)
            .accessibilityIdentifier("ios-detected-controls")
        }
    }

    private var summary: String {
        guard let plan else { return "\(buttons.count) botones" }
        switch plan.source {
        case .scripts, .gameMaker: return "Detectados en el juego: \(buttons.count)"
        case .defaults: return "\(buttons.count) botones de serie"
        }
    }

    private var footer: String {
        guard let plan else {
            return "FGplay está leyendo el juego para saber qué botones usa; la disposición se ajustará sola."
        }
        switch plan.source {
        case .scripts:
            let events = plan.eventFileCount > 0 ? " y \(plan.eventFileCount) mapas" : ""
            let origin = plan.controlsScript.map { "Botones sacados de «\(Self.scriptName($0))», el script de controles del juego, y de lo que leen sus \(plan.scriptSectionCount) scripts\(events)." }
                ?? "El juego usa los controles de serie del motor: leídos \(plan.scriptSectionCount) scripts\(events)."
            return origin + " Entre comillas, el nombre que les da el juego. OK va en el centro, lo que se usa mientras juegas a su alrededor y el resto aparte. Con el botón de teclado, en pantalla o en el menú de pausa, llegas a cualquier otra tecla."
        case .gameMaker:
            return "Leídos los eventos y el código del juego. OK va en el centro, los botones que el juego usa más a su alrededor y el resto aparte."
        case .defaults:
            return "El juego no se ha podido leer: se usan los botones habituales. Con el botón de teclado, en pantalla o en el menú de pausa, llegas a cualquier otra tecla."
        }
    }

    /// "Data/Scripts/016_UI/015_UI_Options.rb" → "UI_Options".
    static func scriptName(_ path: String) -> String {
        var name = (path as NSString).lastPathComponent
        if name.lowercased().hasSuffix(".rb") { name.removeLast(3) }
        let trimmed = name.drop { $0.isNumber || $0 == "_" || $0 == " " }
        return trimmed.isEmpty ? name : String(trimmed)
    }

    /// "Correr (Shift) «Correr/Acción»": the button, its key and, when it
    /// differs, the name the game gives it.
    private func describe(_ item: IOSControlElement) -> String {
        let key = item.key?.displayName ?? "—"
        var text = item.label == key || item.label.uppercased() == key.uppercased()
            ? item.label : "\(item.label) (\(key))"
        if let gameName = plan?.buttons.first(where: { IOSInputKey(planKey: $0.key) == item.key })?.gameName,
           gameName.caseInsensitiveCompare(item.label) != .orderedSame {
            text += " «\(gameName)»"
        }
        return text
    }

    @ViewBuilder
    private func group(_ title: String, _ items: [IOSControlElement]) -> some View {
        if !items.isEmpty {
            FGRowDivider()
            VStack(alignment: .leading, spacing: 4) {
                FGRowLabel(title: title, systemImage: nil, tint: FG.slate)
                Text(items.map(describe).joined(separator: " · "))
                .fgText(.body)
                .foregroundStyle(FG.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        }
    }
}
