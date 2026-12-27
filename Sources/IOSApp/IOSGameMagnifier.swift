import SwiftUI
import UIKit

// The magnifier (lupa): a box the player drags over the game to read small
// text. FGplay draws its frame; the engine fills the inside with the game
// image under it, enlarged without smoothing (mkxp_setMagnifier), so the
// pause menu's screenshots never contain it.

/// How much the magnifier enlarges the image as shown on screen.
enum IOSMagnifierZoom: Int, CaseIterable, Identifiable {
    case x1_5 = 1500
    case x2 = 2000
    case x3 = 3000

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .x1_5: "×1,5"
        case .x2: "×2"
        case .x3: "×3"
        }
    }

    /// The next zoom when the lens' label is tapped, back to ×1,5 after ×3.
    var next: IOSMagnifierZoom {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// The lens' size; it is wider than tall, like a line of text.
enum IOSMagnifierSize: String, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: "Pequeña"
        case .medium: "Mediana"
        case .large: "Grande"
        }
    }

    /// The inside of the lens, in points, for a player of this size: as
    /// listed on a phone, larger on an iPad, never wider than the screen.
    func innerSize(in container: CGSize) -> CGSize {
        let base: CGSize = switch self {
        case .small: CGSize(width: 200, height: 120)
        case .medium: CGSize(width: 280, height: 168)
        case .large: CGSize(width: 360, height: 216)
        }
        let shortSide = min(container.width, container.height)
        let scale = min(1.6, max(1, shortSide / 400))
        let maxWidth = max(80, container.width - 2 * IOSMagnifierGeometry.border - 24)
        let maxHeight = max(48, container.height * 0.6)
        return CGSize(width: min(base.width * scale, maxWidth),
                      height: min(base.height * scale, maxHeight))
    }
}

/// App-wide preferences (UserDefaults keys used with `@AppStorage`).
enum IOSMagnifierPreferenceKey {
    static let zoom = "ios.magnifier.zoom"
    static let size = "ios.magnifier.size"
    static let showsButton = "ios.magnifier.showsButton"
    /// Where the lens was left (IOSMagnifierPlacement.pan).
    static let panX = "ios.magnifier.panX"
    static let panY = "ios.magnifier.panY"

    /// The button beside Pausa is there from the start on iPhone, where text is
    /// small; on iPad it is turned on in Ajustes.
    static var showsButtonByDefault: Bool {
        UIDevice.current.userInterfaceIdiom == .phone
    }
}

/// The "Lupa" section of a game's settings. Its choices are app-wide.
struct IOSMagnifierSettingsSection: View {
    @AppStorage(IOSMagnifierPreferenceKey.zoom) private var zoom = IOSMagnifierZoom.x2
    @AppStorage(IOSMagnifierPreferenceKey.size) private var size = IOSMagnifierSize.medium
    @AppStorage(IOSMagnifierPreferenceKey.showsButton) private var showsButton =
        IOSMagnifierPreferenceKey.showsButtonByDefault

    var body: some View {
        FGSection(
            title: "Lupa",
            footer: "Amplía la parte del juego que quieras leer. Arrastra el recuadro para moverlo; los toques sobre él no llegan al juego. Toca el aumento en su pestaña para cambiarlo. También está en el menú de pausa."
        ) {
            FGChoiceRow(
                title: "Aumento",
                systemImage: "plus.magnifyingglass",
                tint: FG.sky,
                selection: $zoom,
                options: IOSMagnifierZoom.allCases.map { ($0, $0.title) }
            )
            .accessibilityIdentifier("ios-magnifier-zoom")
            FGChoiceRow(
                title: "Tamaño",
                systemImage: "rectangle.dashed",
                tint: FG.grass,
                selection: $size,
                options: IOSMagnifierSize.allCases.map { ($0, $0.title) }
            )
            .accessibilityIdentifier("ios-magnifier-size")
            FGToggleRow(
                title: "Botón junto a Pausa",
                systemImage: "magnifyingglass",
                tint: FG.sun,
                isOn: $showsButton
            )
            .accessibilityIdentifier("ios-magnifier-button-visible")
        }
    }
}

/// Where the lens goes and what it shows, in window points.
struct IOSMagnifierPlacement: Equatable {
    /// The enlarged area inside the frame.
    var innerRect: CGRect
    /// Where the lens' centre can go: over the visible game image, with the
    /// enlarged area where the engine draws and the frame on screen.
    var travel: CGRect
    /// The part of the whole game image the engine shows, 0...1 on each
    /// axis (mkxp_setMagnifier). The lens' place in its travel picks it, so
    /// the image's edges can be read although the lens stays on screen.
    var enginePan: CGPoint
}

enum IOSMagnifierGeometry {
    /// Width of the frame around the enlarged image.
    static let border: CGFloat = 8
    /// Room kept between the frame and the screen's edges.
    static let margin: CGFloat = 4
    /// Where a lens opens the first time: low on the image, where most
    /// games put their message box.
    static let defaultPan = CGPoint(x: 0.5, y: 0.75)

    /// pan: the lens' place in its travel (0...1 on each axis). image: the
    /// whole game image; visible: the part of it on screen (Rellenar crops
    /// it). drawable: where the engine can draw (its view, which on a phone
    /// held sideways ends at the controls' gutters). screen: the player's
    /// window area. Nil when there is no image.
    static func placement(
        pan: CGPoint,
        zoom: IOSMagnifierZoom,
        innerSize: CGSize,
        image: CGRect,
        visible: CGRect,
        drawable: CGRect,
        screen: CGRect
    ) -> IOSMagnifierPlacement? {
        let visible = visible.intersection(image)
        guard !visible.isNull, visible.width > 0, visible.height > 0,
              !drawable.isNull, drawable.width > 0, drawable.height > 0,
              innerSize.width > 0, innerSize.height > 0 else { return nil }
        let pan = CGPoint(x: clamp(pan.x), y: clamp(pan.y))
        let innerSize = CGSize(width: min(innerSize.width, drawable.width).rounded(.down),
                               height: min(innerSize.height, drawable.height).rounded(.down))
        let frame = CGSize(width: innerSize.width / 2 + border + margin,
                           height: innerSize.height / 2 + border + margin)
        let x = travel(image: visible.minX...visible.maxX,
                       drawable: (drawable.minX + innerSize.width / 2)...max(drawable.minX + innerSize.width / 2, drawable.maxX - innerSize.width / 2),
                       screen: (screen.minX + frame.width)...max(screen.minX + frame.width, screen.maxX - frame.width))
        let y = travel(image: visible.minY...visible.maxY,
                       drawable: (drawable.minY + innerSize.height / 2)...max(drawable.minY + innerSize.height / 2, drawable.maxY - innerSize.height / 2),
                       screen: (screen.minY + frame.height)...max(screen.minY + frame.height, screen.maxY - frame.height))
        let travel = CGRect(x: x.lowerBound, y: y.lowerBound,
                            width: x.upperBound - x.lowerBound, height: y.upperBound - y.lowerBound)
        let center = CGPoint(x: travel.minX + pan.x * travel.width,
                             y: travel.minY + pan.y * travel.height)
        let inner = CGRect(x: (center.x - innerSize.width / 2).rounded(),
                           y: (center.y - innerSize.height / 2).rounded(),
                           width: innerSize.width, height: innerSize.height)
        // The same pan over the visible part, said as a pan over the whole
        // image (they differ only when the image is cropped).
        let zoomFactor = CGFloat(zoom.rawValue) / 1000
        func enginePan(_ pan: CGFloat, _ imageMin: CGFloat, _ imageLength: CGFloat,
                       _ visibleMin: CGFloat, _ visibleLength: CGFloat, _ lensLength: CGFloat) -> CGFloat {
            let sample = min(lensLength / zoomFactor, visibleLength)
            guard imageLength - sample > 0.5 else { return 0.5 }
            return clamp((visibleMin - imageMin + pan * (visibleLength - sample)) / (imageLength - sample))
        }
        return IOSMagnifierPlacement(
            innerRect: inner,
            travel: travel,
            enginePan: CGPoint(
                x: enginePan(pan.x, image.minX, image.width, visible.minX, visible.width, innerSize.width),
                y: enginePan(pan.y, image.minY, image.height, visible.minY, visible.height, innerSize.height)
            )
        )
    }

    /// The lens' place in its travel for a centre the finger moved it to.
    static func pan(forCenter point: CGPoint, travel: CGRect) -> CGPoint {
        CGPoint(x: travel.width > 0 ? clamp((point.x - travel.minX) / travel.width) : 0.5,
                y: travel.height > 0 ? clamp((point.y - travel.minY) / travel.height) : 0.5)
    }

    /// Centres that keep all three; a lens that cannot have its centre over
    /// the image as well stays where it can be drawn and seen, as close to
    /// the image's middle as it can.
    private static func travel(image: ClosedRange<CGFloat>, drawable: ClosedRange<CGFloat>,
                               screen: ClosedRange<CGFloat>) -> ClosedRange<CGFloat> {
        let lower = max(image.lowerBound, drawable.lowerBound, screen.lowerBound)
        let upper = min(image.upperBound, drawable.upperBound, screen.upperBound)
        if lower <= upper { return lower...upper }
        let reachable = max(drawable.lowerBound, screen.lowerBound)...max(
            max(drawable.lowerBound, screen.lowerBound), min(drawable.upperBound, screen.upperBound))
        let middle = min(max((image.lowerBound + image.upperBound) / 2, reachable.lowerBound),
                         reachable.upperBound)
        return middle...middle
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        value.isFinite ? min(1, max(0, value)) : 0.5
    }
}

/// What the engine draws in the lens (mkxp_setMagnifier).
struct IOSMagnifierEngineRequest: Equatable {
    /// The enlarged area in points of the game view.
    var rect: CGRect
    var pan: CGPoint
    var zoom: IOSMagnifierZoom
}

/// The lens drawn over the game: a pixel frame with an open middle (the
/// engine draws there) and a tab to change the zoom or close it. Dragging
/// anywhere on it moves it; none of its touches reach the game.
struct IOSGameMagnifierOverlay: View {
    /// The whole game image and the part of it on screen, in window points.
    let image: CGRect
    let visibleImage: CGRect
    /// Where the engine can draw (its view, minus any part cropped off
    /// screen) and where its view starts, in window points.
    let drawable: CGRect
    let gameViewOrigin: CGPoint
    let zoom: IOSMagnifierZoom
    let size: IOSMagnifierSize
    /// The lens' place in its travel; saved when a drag ends.
    @Binding var pan: CGPoint
    let onZoom: () -> Void
    let onClose: () -> Void
    /// Called with nil when the lens goes away.
    let onEngineRequest: (IOSMagnifierEngineRequest?) -> Void
    var reportControlRegion: (String, CGRect?) -> Void = { _, _ in }

    @State private var dragPan: CGPoint?
    @State private var dragStartCenter: CGPoint?
    private let tabHeight: CGFloat = 34

    var body: some View {
        GeometryReader { canvas in
            let screen = canvas.frame(in: .global)
            if let placement = IOSMagnifierGeometry.placement(
                pan: dragPan ?? pan,
                zoom: zoom,
                innerSize: size.innerSize(in: screen.size),
                image: image,
                visible: visibleImage,
                drawable: drawable.intersection(screen),
                screen: screen
            ) {
                lens(placement, origin: screen.origin)
                    .fgOnChange(of: engineRequest(placement), initial: true) { _, request in
                        onEngineRequest(request)
                    }
            }
        }
        .ignoresSafeArea()
        .onDisappear { onEngineRequest(nil) }
    }

    private func engineRequest(_ placement: IOSMagnifierPlacement) -> IOSMagnifierEngineRequest {
        IOSMagnifierEngineRequest(
            rect: placement.innerRect.offsetBy(dx: -gameViewOrigin.x, dy: -gameViewOrigin.y),
            pan: placement.enginePan,
            zoom: zoom
        )
    }

    @ViewBuilder
    private func lens(_ placement: IOSMagnifierPlacement, origin: CGPoint) -> some View {
        let outer = placement.innerRect.insetBy(dx: -IOSMagnifierGeometry.border,
                                                dy: -IOSMagnifierGeometry.border)
        // The tab sits on the top edge unless the lens is at the top of the
        // screen.
        let tabAbove = outer.minY - tabHeight + 4 >= origin.y
        IOSMagnifierFrame()
            .frame(width: outer.width, height: outer.height)
            .contentShape(Rectangle())
            .gesture(dragGesture(placement))
            .modifier(IOSControlRegionReporter(id: "magnifier", report: reportControlRegion))
            .accessibilityElement()
            .accessibilityLabel("Lupa \(zoom.title)")
            .accessibilityHint("Arrastra para moverla sobre el texto que quieras leer.")
            .accessibilityIdentifier("ios-game-magnifier")
            .position(x: outer.midX - origin.x, y: outer.midY - origin.y)

        tab
            .modifier(IOSControlRegionReporter(id: "magnifier-tab", report: reportControlRegion))
            .position(
                x: outer.midX - origin.x,
                y: (tabAbove ? outer.minY - tabHeight / 2 + 4 : outer.maxY + tabHeight / 2 - 4) - origin.y
            )
    }

    private func dragGesture(_ placement: IOSMagnifierPlacement) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let start = dragStartCenter
                    ?? CGPoint(x: placement.innerRect.midX, y: placement.innerRect.midY)
                if dragStartCenter == nil { dragStartCenter = start }
                dragPan = IOSMagnifierGeometry.pan(
                    forCenter: CGPoint(x: start.x + value.translation.width,
                                       y: start.y + value.translation.height),
                    travel: placement.travel
                )
            }
            .onEnded { _ in
                if let dragPan { pan = dragPan }
                dragPan = nil
                dragStartCenter = nil
            }
    }

    /// "🔍 ×2 | ✕" on the frame: the zoom cycles, the cross closes.
    private var tab: some View {
        HStack(spacing: 0) {
            Button(action: onZoom) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .black))
                    Text(zoom.title)
                        .fgText(.body, bold: true)
                }
                .padding(.leading, 12)
                .padding(.trailing, 10)
                .frame(height: tabHeight)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Aumento \(zoom.title)")
            .accessibilityHint("Cambia el aumento de la lupa.")
            .accessibilityIdentifier("ios-game-magnifier-zoom")

            Rectangle().fill(FG.ink).frame(width: 2, height: tabHeight - 12)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .black))
                    .padding(.horizontal, 11)
                    .frame(height: tabHeight)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Cerrar lupa")
            .accessibilityIdentifier("ios-game-magnifier-close")
        }
        .buttonStyle(.plain)
        .foregroundStyle(FG.ink)
        .background {
            let shape = PixelRoundedRect(step: 3, steps: 1)
            ZStack {
                shape.fill(FG.sun)
                shape.strokeBorder(FG.ink, lineWidth: 3)
            }
        }
        .fixedSize()
    }
}

/// The lens' pixel frame: an ink border with a sun-coloured ring, open in
/// the middle where the engine draws the enlarged image.
struct IOSMagnifierFrame: View {
    var body: some View {
        let outer = PixelRoundedRect(step: 4, steps: 2)
        ZStack {
            IOSMagnifierShadow(offset: 3)
                .fill(.black.opacity(0.35), style: FillStyle(eoFill: true))
            IOSMagnifierBand(border: IOSMagnifierGeometry.border)
                .fill(FG.ink, style: FillStyle(eoFill: true))
            outer.inset(by: 3).strokeBorder(FG.sun, lineWidth: 3)
        }
        .accessibilityHidden(true)
    }
}

/// A pixel rounded rectangle minus its middle (filled even-odd).
private struct IOSMagnifierBand: Shape {
    let border: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = PixelRoundedRect(step: 4, steps: 2).path(in: rect)
        path.addRect(rect.insetBy(dx: border, dy: border))
        return path
    }
}

/// A hard pixel shadow below and to the right, kept off the open middle.
private struct IOSMagnifierShadow: Shape {
    let offset: CGFloat

    func path(in rect: CGRect) -> Path {
        let shape = PixelRoundedRect(step: 4, steps: 2)
        var path = shape.path(in: rect.offsetBy(dx: offset, dy: offset))
        path.addPath(shape.path(in: rect))
        return path
    }
}
