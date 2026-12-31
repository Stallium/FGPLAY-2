import PlayerCore
import SwiftUI
import UIKit

// The console the player holds while playing: where every control goes, the
// shell around the game and how each control is drawn on it.

// MARK: - Where everything goes

/// Everything on screen while playing, in points of the whole window: the
/// strips beside the camera and the home indicator included.
struct IOSControlScene: Equatable {
    var container: CGSize = .zero
    var elements: [IOSControlElement] = []
    /// Where the layout expects the image.
    var picture: CGRect = .zero
    /// Height of the console's rim under the image, upright.
    var rim: CGFloat = 0
    var pause: CGRect = .zero
    /// The keyboard and the magnifier, which stay with a controller too.
    var hostButtons: [IOSControlElement] = []
    /// Middles of the names beside or under the system buttons.
    var fastForwardLegend: CGPoint?
    var pauseLegend: CGPoint?

    static let legendSize: CGFloat = 24

    /// Frames the shell's ornaments keep clear of.
    var occupied: [CGRect] {
        var frames = (elements + hostButtons).map { IOSControlPlacementResolver.frame(for: $0, in: container) } + [pause]
        for point in [fastForwardLegend, pauseLegend].compactMap({ $0 }) {
            frames.append(CGRect(x: point.x - 34, y: point.y - 12, width: 68, height: 24))
        }
        return frames
    }

    var hostButtonFrames: [CGRect] { hostButtons.map { IOSControlPlacementResolver.frame(for: $0, in: container) } }

    /// How far outside its drawing the D-pad or the joystick takes a thumb,
    /// on every side: never over another control nor over the game beside it.
    func touchMargin(of element: IOSControlElement) -> CGFloat {
        guard element.kind.isMovement else { return 0 }
        func gap(_ one: CGRect, _ other: CGRect) -> CGFloat {
            max(other.minX - one.maxX, one.minX - other.maxX, other.minY - one.maxY, one.minY - other.maxY)
        }
        let own = IOSControlPlacementResolver.frame(for: element, in: container)
        var margin: CGFloat = 16
        for other in elements where other.id != element.id {
            let space = gap(own, IOSControlPlacementResolver.frame(for: other, in: container))
            margin = min(margin, other.kind.isMovement ? space / 2 : space)
        }
        for button in [pause] + hostButtonFrames { margin = min(margin, gap(own, button)) }
        let toGame = gap(own, picture)
        if toGame >= 0 { margin = min(margin, toGame) }
        return max(0, margin)
    }

    /// `context` describes the whole window.
    static func make(layout: IOSControlLayout, context: IOSControlArrangementContext, pauseName: String,
                     fastForwardName: String, hidesGameControls: Bool = false) -> IOSControlScene {
        let visible = layout.visibleElements
        let arrangement = IOSControlArranger.arrange(visible, context: context)
        var scene = IOSControlScene(container: context.container, picture: arrangement.gameFrame, rim: arrangement.rim)
        let mode = layout.isPlacedByFGplay ? .automatic : layout.arrangement
        // Among buttons the player arranged, the keyboard and the magnifier
        // they have not moved wait until everything else has its place.
        let waiting = mode == .automatic ? [] : visible.filter { $0.followsFGplay == true }
        let placed = IOSGameControlOverlay.screenElements(
            from: visible.filter { element in !waiting.contains { $0.id == element.id } }, arrangement: mode, context: context)
        scene.elements = placed.filter { !$0.kind.isHostButton }
        scene.hostButtons = placed.filter(\.kind.isHostButton)
        var taken = hidesGameControls ? [] : scene.elements.map { IOSControlPlacementResolver.frame(for: $0, in: context.container) }
        taken += scene.hostButtonFrames + context.obstacles

        // A layout the player edited can have a button where Pausa goes: it
        // moves along its row, or to the corner nothing is allowed in.
        let row = arrangement.pause.center.y
        let corner = CGPoint(x: context.container.width - 14 - max(context.safeArea.trailing * 0.4, 10) - IOSControlArranger.systemButton / 2,
                             y: (context.isLandscape ? 0 : context.safeArea.top) + 12 + IOSControlArranger.systemButton / 2)
        func place(_ wanted: CGPoint) -> CGRect {
            let side = IOSControlArranger.systemButton
            func frame(_ point: CGPoint) -> CGRect { CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side) }
            var candidates = [wanted, CGPoint(x: context.container.width / 2, y: row), corner, CGPoint(x: corner.x - side - 10, y: corner.y)]
            // On a phone that opens the corner is the game's: its own row,
            // from Pausa's end, comes first.
            if context.fold != nil {
                candidates.insert(contentsOf: stride(from: arrangement.pause.center.x, to: side, by: -14).map { CGPoint(x: $0, y: row) }, at: 1)
            }
            let point = candidates.first { candidate in !taken.contains { $0.insetBy(dx: -4, dy: -4).intersects(frame(candidate)) } }
            let result = frame(point ?? wanted)
            taken.append(result)
            return result
        }
        scene.pause = place(arrangement.pause.center)
        for var element in waiting.sorted(by: { $0.kind == .hostMagnifier && $1.kind != .hostMagnifier }) {
            let frame: CGRect
            if element.kind == .hostMagnifier {
                frame = place(arrangement.magnifier.center)
            } else {
                // Clear of the game's buttons although a controller hides them.
                let hidden = hidesGameControls ? scene.elements.map { IOSControlPlacementResolver.frame(for: $0, in: context.container) } : []
                let side = IOSControlArranger.systemButton
                let point = IOSControlArranger.keyboardPoint(
                    in: arrangement, pause: scene.pause, taken: taken + hidden, elements: visible, context: context)
                frame = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
                taken.append(frame)
            }
            element.center = .init(x: frame.midX / context.container.width, y: frame.midY / context.container.height)
            element.size = frame.width
            scene.hostButtons.append(element)
        }

        // Names go where they touch nothing.
        func legend(_ text: String, for frame: CGRect, isLeading: Bool) -> CGPoint? {
            let width = CGFloat(FGFont.columns(text)) * legendSize / FGFont.rows + 8
            let point: CGPoint
            switch arrangement.legends {
            case .none: return nil
            case .beside:
                point = CGPoint(x: isLeading ? frame.maxX + 6 + width / 2 : frame.minX - 6 - width / 2, y: frame.midY)
            case .below: point = CGPoint(x: frame.midX, y: frame.maxY + 9)
            }
            let area = CGRect(x: point.x - width / 2, y: point.y - 7, width: width, height: 16)
            guard !taken.contains(where: { $0.intersects(area) }), !scene.picture.intersects(area) else { return nil }
            taken.append(area)
            return point
        }
        if !hidesGameControls, let button = scene.elements.first(where: { $0.kind == .hostTurbo }) {
            scene.fastForwardLegend = legend(fastForwardName, for: IOSControlPlacementResolver.frame(for: button, in: context.container), isLeading: true)
        }
        scene.pauseLegend = legend(pauseName, for: scene.pause, isLeading: false)
        return scene
    }
}

/// The console's plastic and where the game really shows on this screen.
struct IOSConsoleLook: Equatable {
    var plastic: FGConsolePlastic
    var picture: CGRect
    var rim: CGFloat
    var container: CGSize
    /// The camera's place on a phone held sideways.
    var housing: CGRect?
    /// The hinge of a phone that opens.
    var fold: FGFold?

    /// The console of a player view, or nil when its edges are of another
    /// kind. `shownPicture` is where the engine says the image is, in window
    /// points; until then, or while the screen turns, it is where the layout
    /// expects it.
    @MainActor
    init?(preferences: AppAppearancePreferences, game: IOSImportedGame, context: IOSControlArrangementContext,
          scene: IOSControlScene, shownPicture: CGRect?) {
        guard preferences.framesGameWithConsole, context.container.width > 0 else { return nil }
        let screen = CGRect(origin: .zero, size: context.container)
        plastic = preferences.consolePlastic(for: game)
        picture = shownPicture.map { $0.intersection(screen) }.flatMap { shown in
            shown.width > 60 && shown.height > 60 && (shown.width > shown.height) == (scene.picture.width > scene.picture.height)
                && shownPicture.map { screen.insetBy(dx: -2, dy: -2).contains($0) || $0.contains(screen) } == true ? shown : nil
        } ?? scene.picture
        rim = scene.rim
        container = context.container
        housing = context.housingZone(gap: 4)
        fold = context.fold
    }

    /// Whether a control sits wholly on the coloured plastic.
    func holds(_ frame: CGRect) -> Bool {
        FGConsoleShell.plasticAreas(around: picture, in: container, rim: rim, fold: fold).contains { $0.contains(frame) }
    }
}

/// What a control lies on.
struct IOSControlGround: Equatable {
    /// The plastic under it; nil over the game, black or a photo.
    var plastic: FGConsolePlastic?
    /// No part of it covers the game's image.
    var isClearOfGame = false
}

/// The shell around the game. It lies over the game's own black borders and
/// leaves the image uncovered.
struct IOSConsoleShellLayer: View {
    let look: IOSConsoleLook
    let scene: IOSControlScene
    var hidesGameControls = false
    /// Without ornaments, while the controls are being moved over it.
    var isPlain = false
    @Environment(\.fgPalette) private var palette

    var body: some View {
        let _ = palette
        // The reader takes the whole screen without making its parent grow.
        GeometryReader { _ in
        FGConsoleShell(plastic: look.plastic, picture: look.picture, rim: look.rim,
                       controls: isPlain ? [CGRect(origin: .zero, size: look.container)] : hidesGameControls ? [scene.pause] + scene.hostButtonFrames : scene.occupied, housing: look.housing, fold: look.fold)
        }
        .ignoresSafeArea()
    }
}

extension IOSControlArrangementContext {
    /// The whole window of a player view that stays in the safe area.
    @MainActor
    static func window(of proxy: GeometryProxy, gameSize: CGSize, keepsGameClear: Bool, sensorHousing: IOSSensorHousingSide,
                       framesGame: Bool, shape: FGScreenShape = FGScreenShape()) -> Self {
        let outer = screenInsets(of: proxy), inner = innerSafeArea(of: proxy, screenInsets: outer)
        return Self(
            container: CGSize(width: proxy.size.width + outer.leading + outer.trailing,
                              height: proxy.size.height + outer.top + outer.bottom),
            safeArea: EdgeInsets(top: outer.top + inner.top, leading: outer.leading + inner.leading,
                                 bottom: outer.bottom + inner.bottom, trailing: outer.trailing + inner.trailing),
            gameSize: gameSize, keepsGameClear: keepsGameClear, isPad: UIDevice.current.userInterfaceIdiom == .pad,
            sensorHousing: sensorHousing, framesGame: framesGame, shape: shape)
    }
}

extension AppAppearancePreferences {
    /// The shell takes the colour of the game's cartridge.
    @MainActor
    func consolePlastic(for game: IOSImportedGame) -> FGConsolePlastic {
        FGConsolePlastic(tint: AppRGBAColor(cartridgePlastic(accent: game.artwork?.palette.accent, id: game.id)).rgb)
    }

    var framesGameWithConsole: Bool { gameBackdrop == .console }

    /// The colours the player chose replace the console's, each on its own.
    func consoleFace(_ face: FGConsoleFace) -> FGConsoleFace {
        guard paintsControls else { return face }
        let fill = touchControlFillColor, symbol = touchControlColor
        return .painted(face, fill: fill == Self.default.touchControlFillColor ? nil : fill.rgb,
                        symbol: symbol == Self.default.touchControlColor ? nil : symbol.rgb,
                        fillOpacity: fill.alpha, symbolOpacity: symbol.alpha)
    }

    var paintsControls: Bool {
        touchControlFillColor != Self.default.touchControlFillColor || touchControlColor != Self.default.touchControlColor
    }

    /// Buttons beside the game are solid until the player lowers their
    /// opacity; over it they let it show.
    func consoleOpacity(_ element: IOSControlElement, on ground: IOSControlGround) -> Double {
        guard ground.isClearOfGame else { return max(0.2, element.opacity * touchControlOpacity) }
        return max(0.2, min(1, touchControlOpacity / Self.default.touchControlOpacity) * min(1, element.opacity / 0.68))
    }
}

extension AppRGBAColor {
    /// The colour a player picked. Plain black and white stand for "the
    /// style's own", so choosing them stores the shade next to them.
    var chosen: AppRGBAColor {
        switch self {
        case .black: AppRGBAColor(red: 0, green: 0, blue: 0.002)
        case .white: AppRGBAColor(red: 1, green: 1, blue: 0.998)
        default: self
        }
    }

    var rgb: UInt32 {
        func byte(_ value: Double) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return byte(red) << 16 | byte(green) << 8 | byte(blue)
    }
}

extension IOSControlElement {
    var consoleFace: FGConsoleFace {
        if slot == .center { return .main }
        if Self.backNames.contains(label.lowercased()) { return .back }
        return slot == .extra ? .paper : .dark
    }

    private static let backNames: Set<String> = ["atrás", "cancelar", "volver"]

    /// FGplay's drawing for the buttons it knows by name.
    var consoleIcon: FGSprite? {
        switch label.lowercased() {
        case "atrás", "cancelar", "volver": .iconBack
        case "correr": .iconRun
        case "mochila", "bolsa": .iconBag
        case "objeto", "usar objeto": .iconBox
        case "mapa": .iconPin
        case "menú", "menú rápido": .iconGrid
        case "guardar": .iconSave
        case "curar": .iconHeart
        case "notas", "historial": .iconInfo
        case "turbo", "velocidad del juego": .iconFast
        default: Self.arrows[label.last ?? " "]
        }
    }

    private static let arrows: [Character: FGSprite] = ["↑": .iconUp, "↓": .iconDown, "←": .iconLeft, "→": .iconRight]

    /// The word next to the drawing: an arrow that is drawn is not written too.
    var consoleText: String {
        guard let last = label.last, Self.arrows[last] != nil else { return label }
        return String(label.dropLast()).trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Drawing

/// What a game button says on the console.
struct IOSConsoleLegend: View {
    let element: IOSControlElement

    var body: some View {
        let size = element.frameSize
        if let name = element.iconName, !name.isEmpty {
            FGConsoleLegend(systemImage: name, text: "", size: size)
        } else {
            FGConsoleLegend(icon: element.consoleIcon, text: element.consoleText, size: size)
        }
    }
}

/// A round cream button of the console itself: Pausa, keyboard, magnifier.
struct IOSConsoleSystemButtonStyle: ButtonStyle {
    let ground: IOSControlGround
    var face: FGConsoleFace = .paper
    var side = IOSControlArranger.systemButton
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        FGConsoleButton(face: face, size: CGSize(width: side, height: side), isPressed: configuration.isPressed,
                        socket: ground.plastic?.shade) { configuration.label }
            .opacity(isEnabled ? 1 : 0.55)
            .contentShape(Rectangle())
    }
}

/// Pausa, the keyboard or the magnifier as drawn while editing.
struct IOSConsoleSystemPicture: View {
    let icon: FGSprite
    var side = IOSControlArranger.systemButton

    var body: some View {
        FGConsoleButton(face: .paper, size: CGSize(width: side, height: side)) { FGConsoleIcon(icon: icon) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
