import PlayerCore
import SwiftUI

// A phone that opens becomes the console. Standing half open on a table the
// game takes the upper half and the buttons the lower one, with the hinge
// between them; held like a book each hand gets a page. Opened flat it is one
// large console, upright or sideways. Nothing sits on the hinge while the
// phone is half open.

extension IOSControlArranger.Metrics {
    /// The buttons of the lower half: as big as a real console's.
    static let opened = Self(center: 88, ring: 60, extra: 46, stick: 168, gap: 8, margin: 16, minimumGameScale: 0.5)
    /// For a game with so many keys that the big ones do not fit.
    static let openedSmall = Self(center: 66, ring: 46, extra: 44, stick: 140, gap: 6, margin: 16, minimumGameScale: 0.5)
    /// Beside the image: the image comes first.
    static let openedWings = Self(center: 66, ring: 48, extra: 44, stick: 132, gap: 6, margin: 12, minimumGameScale: 0.5)
}

extension IOSControlArranger {
    /// Dark edge of the console between the image and the plastic.
    static let openedBezel: CGFloat = 10

    private struct Parts {
        let center: IOSControlElement?
        let ring: [IOSControlElement]
        let extras: [IOSControlElement]
        let sticks: [IOSControlElement]
        let fastForward: [IOSControlElement]

        init(_ elements: [IOSControlElement]) {
            center = elements.first { $0.kind == .button && $0.slot == .center }
            ring = elements.filter { $0.kind == .button && $0.slot == .ring }
            extras = elements.filter { $0.kind == .button && ($0.slot == .extra || $0.slot == nil) }
            sticks = elements.filter { $0.kind.isMovement }
            fastForward = elements.filter { $0.kind == .hostTurbo }
        }

        /// The confirm button with its circle, and how much room it takes.
        func cluster(_ metrics: Metrics) -> (offsets: [CGPoint], bounds: CGRect) {
            let offsets = IOSControlArranger.ringOffsets(count: ring.count, metrics: metrics)
            return (offsets, IOSControlArranger.clusterBounds(offsets: offsets, metrics: metrics, hasCenter: center != nil))
        }

        func placeCluster(_ metrics: Metrics, at point: CGPoint, into placements: inout [UUID: IOSControlArrangement.Placement]) {
            if let center { placements[center.id] = .init(center: point, size: metrics.center) }
            for (element, offset) in zip(ring, cluster(metrics).offsets) {
                placements[element.id] = .init(center: CGPoint(x: point.x + offset.x, y: point.y + offset.y), size: metrics.ring)
            }
        }

        /// The stick and, with both movement controls, the cross pad beside
        /// it, towards the middle.
        func placeSticks(_ metrics: Metrics, x: CGFloat, y: CGFloat, into placements: inout [UUID: IOSControlArrangement.Placement]) {
            guard let first = sticks.first else { return }
            placements[first.id] = .init(center: CGPoint(x: x + metrics.stick / 2, y: y), size: metrics.stick)
            guard let second = sticks.dropFirst().first else { return }
            let side = metrics.stick * 0.7
            placements[second.id] = .init(center: CGPoint(x: x + metrics.stick + metrics.gap * 2 + side / 2, y: y), size: side)
        }

        func rows(perRow: Int) -> Int { extras.isEmpty ? 0 : (extras.count + perRow - 1) / perRow }

        /// Wide buttons in centred rows, the first one lowest.
        func placeExtras(_ metrics: Metrics, perRow: Int, in area: ClosedRange<CGFloat>, floor: CGFloat,
                         into placements: inout [UUID: IOSControlArrangement.Placement]) {
            let rows = rows(perRow: perRow)
            guard rows > 0 else { return }
            let count = (extras.count + rows - 1) / rows
            let room = area.upperBound - area.lowerBound
            let width = min(92, ((room - metrics.gap * CGFloat(count - 1)) / CGFloat(count)).rounded(.down))
            for row in 0..<rows {
                let line = extras.dropFirst(row * count).prefix(count)
                let items = CGFloat(line.count)
                let gap = line.count > 1 ? min(26, (room - width * items) / (items - 1)) : 0
                var x = area.lowerBound + (room - width * items - gap * (items - 1)) / 2 + width / 2
                let y = floor - metrics.extra / 2 - CGFloat(row) * (metrics.extra + metrics.gap)
                for element in line {
                    placements[element.id] = .init(center: CGPoint(x: x.rounded(), y: y), size: metrics.extra,
                                                   width: width > metrics.extra + 1 ? width : nil)
                    x += width + gap
                }
            }
        }
    }

    static func arrangeOpened(_ elements: [IOSControlElement], fold: FGFold,
                              context: IOSControlArrangementContext) -> IOSControlArrangement {
        guard context.isLandscape else { return arrangeUpright(Parts(elements), fold: fold, context: context) }
        // Over an image as wide as both pages the buttons keep to its sides.
        guard fold.isHalfOpen, context.keepsGameClear else { return arrangeWings(elements, context: context) }
        return arrangeBook(Parts(elements), fold: fold, context: context)
    }

    // MARK: Upright

    /// The buttons stay where they are when the phone is folded into a stand
    /// and back: only the image grows or shrinks.
    private static func arrangeUpright(_ parts: Parts, fold: FGFold, context: IOSControlArrangementContext) -> IOSControlArrangement {
        let size = context.container, safe = context.safeArea
        let lower = fold.panes(in: size).second
        let side: CGFloat = 28
        let bottomInset = max(16, safe.bottom + 4)
        let systemY = lower.minY + 8 + systemButton / 2
        let perRow = parts.extras.count > 12 ? 8 : 6

        func mainArea(_ metrics: Metrics) -> ClosedRange<CGFloat> {
            let top = systemY + systemButton / 2 + metrics.gap
            let foot = size.height - bottomInset - CGFloat(parts.rows(perRow: perRow)) * (metrics.extra + metrics.gap)
            return top...max(top, foot)
        }
        func fits(_ metrics: Metrics) -> Bool {
            let area = mainArea(metrics)
            return max(parts.cluster(metrics).bounds.height, parts.sticks.isEmpty ? 0 : metrics.stick) <= area.upperBound - area.lowerBound
        }
        let metrics = fits(.opened) ? Metrics.opened : .openedSmall
        let main = mainArea(metrics), cluster = parts.cluster(metrics).bounds
        let middle = (main.lowerBound + main.upperBound) / 2

        var placements: [UUID: IOSControlArrangement.Placement] = [:]
        parts.placeCluster(metrics, at: CGPoint(x: size.width - side - cluster.maxX, y: middle - cluster.midY), into: &placements)
        parts.placeSticks(metrics, x: side, y: middle, into: &placements)
        parts.placeExtras(metrics, perRow: perRow, in: side...(size.width - side), floor: size.height - bottomInset, into: &placements)
        for (index, element) in parts.fastForward.enumerated() {
            placements[element.id] = .init(center: CGPoint(x: side + 10 + systemButton / 2 + CGFloat(index) * (systemButton + metrics.gap), y: systemY),
                                           size: systemButton)
        }

        let bezel = context.framesGame ? openedBezel : 0
        let top = max(safe.top, 0) + bezel
        let picture: CGRect
        if context.keepsGameClear {
            // Half open, the hinge ends the upper half; flat, the image comes
            // down to the buttons.
            let floor = (fold.isHalfOpen ? fold.frame.minY : lower.minY) - bezel
            picture = fittedGameFrame(gameSize: context.gameSize,
                                      in: CGRect(x: safe.leading + bezel, y: top, width: size.width - safe.leading - safe.trailing - 2 * bezel,
                                                 height: max(1, floor - top)),
                                      portrait: false)
        } else {
            // As wide as the screen, whatever it covers.
            let area = CGRect(x: safe.leading, y: top, width: size.width - safe.leading - safe.trailing, height: size.height - top - safe.bottom)
            let fitted = fittedGameFrame(gameSize: context.gameSize, in: area, portrait: false)
            picture = CGRect(x: fitted.minX, y: top, width: fitted.width, height: fitted.height)
        }
        return IOSControlArrangement(
            reservedInsets: EdgeInsets(top: picture.minY - safe.top, leading: picture.minX - safe.leading,
                                       bottom: size.height - safe.bottom - picture.maxY, trailing: size.width - safe.trailing - picture.maxX),
            gameFrame: picture, placements: placements,
            pause: .init(center: CGPoint(x: size.width - side - 10 - systemButton / 2, y: systemY), size: systemButton),
            magnifier: .init(center: CGPoint(x: size.width / 2, y: systemY), size: systemButton),
            legends: .beside)
    }

    // MARK: Sideways

    /// The image in the middle, a wing of buttons on each side: the phone
    /// opened flat, and half open for whoever prefers the whole screen.
    private static func arrangeWings(_ elements: [IOSControlElement], context: IOSControlArrangementContext) -> IOSControlArrangement {
        // The thumbs of someone holding a screen this tall rest above its
        // corners.
        arrangeAroundImage(elements, metrics: .openedWings, lift: max(0, (context.container.height - 480) * 0.42).rounded(), context: context)
    }

    /// Two pages: the image over the stick on the left one, everything else on
    /// the right one.
    private static func arrangeBook(_ parts: Parts, fold: FGFold, context: IOSControlArrangementContext) -> IOSControlArrangement {
        let size = context.container, safe = context.safeArea
        let (left, right) = fold.panes(in: size)
        let metrics = Metrics.openedWings
        let bezel = context.framesGame ? openedBezel : 0
        let bottomInset = max(16, safe.bottom * 0.5 + 6)
        let start = max(safe.leading, context.housingSide == .leading ? context.housingZone(gap: 0)?.maxX ?? 0 : 0)
        let end = size.width - max(safe.trailing, 0) - 24

        let page = fittedGameFrame(
            gameSize: context.gameSize,
            in: CGRect(x: start + 6 + bezel, y: 6 + bezel, width: left.maxX - start - 2 * (6 + bezel),
                       height: size.height - bottomInset - metrics.stick - metrics.gap * 2 - bezel * 2 - 6),
            portrait: true)
        // A little above the middle of what is left, where the thumb falls.
        let stickY = (page.maxY + bezel + size.height - bottomInset) / 2 - 22
        let cluster = parts.cluster(metrics).bounds
        let systemY = max(16, page.minY - bezel) + systemButton / 2

        var placements: [UUID: IOSControlArrangement.Placement] = [:]
        let ok = CGPoint(x: end - cluster.maxX, y: min(stickY, size.height - bottomInset - cluster.maxY))
        parts.placeCluster(metrics, at: ok, into: &placements)
        parts.placeSticks(metrics, x: start + 28, y: stickY, into: &placements)
        // Between Pausa and the circle.
        let perRow = 4, free = (systemY + systemButton / 2 + 24)...(max(systemY + systemButton / 2 + 24, ok.y + cluster.minY - metrics.gap))
        let block = CGFloat(parts.rows(perRow: perRow)) * (metrics.extra + metrics.gap) - metrics.gap
        parts.placeExtras(metrics, perRow: perRow, in: (right.minX + 24)...end,
                          floor: min(free.upperBound, (free.lowerBound + free.upperBound + block) / 2), into: &placements)
        for (index, element) in parts.fastForward.enumerated() {
            placements[element.id] = .init(center: CGPoint(x: right.minX + 24 + systemButton / 2 + CGFloat(index) * (systemButton + metrics.gap), y: systemY),
                                           size: systemButton)
        }
        let pause = CGPoint(x: end - systemButton / 2, y: systemY)

        return IOSControlArrangement(
            reservedInsets: EdgeInsets(top: page.minY, leading: page.minX - safe.leading, bottom: size.height - page.maxY,
                                       trailing: size.width - safe.trailing - page.maxX),
            gameFrame: page, placements: placements,
            pause: .init(center: pause, size: systemButton),
            magnifier: .init(center: CGPoint(x: (right.minX + 24 + end) / 2, y: systemY), size: systemButton),
            legends: .beside)
    }
}

extension IOSControlLayout {
    /// The player's own buttons placed by FGplay for a posture they have not
    /// arranged: the same buttons, names, opacity and behaviour.
    func placed(for variant: IOSControlLayoutVariant, preset: IOSControlLayout) -> Self {
        var value = self
        var hasCenter = false, ring = 0
        value.variant = variant
        value.elements = elements.map { element in
            guard element.kind == .button else { return element }
            var element = element
            // One large button, five round it, the rest apart.
            var slot = element.slot ?? preset.elements.first { $0.key != nil && $0.key == element.key }?.slot ?? .extra
            if slot == .center {
                if hasCenter { slot = .ring } else { hasCenter = true }
            }
            if slot == .ring {
                ring += 1
                if ring > 5 { slot = .extra }
            }
            element.slot = slot
            return element
        }
        let context = IOSControlArrangementContext.nominal(for: variant)
        value.elements = IOSControlArranger.arrange(value.visibleElements, context: context)
            .applied(to: value.elements, in: context.container)
        value.arrangement = .custom
        value.isPlacedByFGplay = true
        return value
    }

    /// The same buttons in the same places, except the ones the hinge would
    /// cross once the phone is half open: those go beside it.
    func clearOfHinge(for variant: IOSControlLayoutVariant) -> Self {
        let context = IOSControlArrangementContext.nominal(for: variant)
        guard let fold = context.fold, fold.isHalfOpen else { return self }
        let size = context.container, gap: CGFloat = 4
        var value = self
        value.elements = elements.map { element in
            let frame = IOSControlPlacementResolver.frame(for: element, in: size)
            guard element.followsFGplay != true, frame.intersects(fold.frame) else { return element }
            var element = element
            if fold.isHorizontal {
                // The image is over the hinge.
                element.center.y = (fold.frame.maxY + gap + frame.height / 2) / size.height
            } else {
                let x = frame.midX < fold.frame.midX
                    ? fold.frame.minX - gap - frame.width / 2 : fold.frame.maxX + gap + frame.width / 2
                element.center.x = x / size.width
            }
            return element
        }
        return value
    }
}
