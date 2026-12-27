import SwiftUI

// A phone that opens like a book. Its two screens are the same window at
// different sizes, and the hinge splits the inner one in two halves.

/// The hinge, where it crosses the window.
struct FGFold: Equatable, Sendable {
    enum Pose: Equatable, Sendable {
        /// Opened flat: one large screen.
        case flat
        /// Standing on a table like a handheld console: one half on top of
        /// the other.
        case tabletop
        /// Held like a book: two pages side by side.
        case book
    }

    /// The strip over the hinge, in window points: nothing to read or press
    /// goes there while the phone is half open.
    var frame: CGRect
    var isHalfOpen: Bool

    /// The hinge runs from side to side.
    var isHorizontal: Bool { frame.width >= frame.height }

    var pose: Pose { !isHalfOpen ? .flat : isHorizontal ? .tabletop : .book }

    /// The halves the hinge leaves: top and bottom, or left and right.
    func panes(in size: CGSize) -> (first: CGRect, second: CGRect) {
        if isHorizontal {
            return (CGRect(x: 0, y: 0, width: size.width, height: max(0, frame.minY)),
                    CGRect(x: 0, y: frame.maxY, width: size.width, height: max(0, size.height - frame.maxY)))
        }
        return (CGRect(x: 0, y: 0, width: max(0, frame.minX), height: size.height),
                CGRect(x: frame.maxX, y: 0, width: max(0, size.width - frame.maxX), height: size.height))
    }

    /// The hinge of an inner screen this big: it splits the long side in two.
    static func middle(of size: CGSize, isHalfOpen: Bool) -> FGFold {
        let strip: CGFloat = 40
        return FGFold(frame: size.height >= size.width
            ? CGRect(x: 0, y: (size.height - strip) / 2, width: size.width, height: strip)
            : CGRect(x: (size.width - strip) / 2, y: 0, width: strip, height: size.height), isHalfOpen: isHalfOpen)
    }

    /// Whether the strip really goes from edge to edge of a window this big
    /// and leaves two useful halves. While the phone turns, iOS reports the
    /// strip of the previous screen for an instant.
    func crosses(_ size: CGSize) -> Bool {
        let across = isHorizontal ? (frame.minX, frame.width, size.width) : (frame.minY, frame.height, size.height)
        let along = isHorizontal ? (frame.minY, frame.maxY, size.height) : (frame.minX, frame.maxX, size.width)
        return abs(across.0) < 2 && abs(across.1 - across.2) < 2 && along.0 >= 160 && along.2 - along.1 >= 160
    }
}

/// How far open the phone is, whichever of its screens is lit.
enum FGHinge: Equatable, Sendable { case closed, halfOpen, flat }

/// What a foldable phone does to the window: its hinge and the corner where
/// the camera and the clock are. Empty on every other device.
struct FGScreenShape: Equatable, Sendable {
    /// The window these measures were taken in.
    var size = CGSize.zero
    var fold: FGFold?
    /// Camera and clock, in window points.
    var occlusions: [CGRect] = []

    /// The same shape for a window of `size`; empty when it was measured in
    /// another one, as happens for an instant when the phone opens or turns.
    func matching(_ size: CGSize) -> FGScreenShape {
        guard abs(size.width - self.size.width) < 2, abs(size.height - self.size.height) < 2 else {
            return FGScreenShape(size: size)
        }
        var shape = self
        if let fold, !fold.crosses(size) { shape.fold = nil }
        let window = CGRect(origin: .zero, size: size)
        shape.occlusions = occlusions.filter { window.insetBy(dx: -1, dy: -1).contains($0) }
        return shape
    }

    /// The shape seen from a sheet over the window: its two pages while the
    /// phone is held like a book, and one plain page otherwise.
    func inside(sheet: CGRect) -> FGScreenShape {
        var shape = FGScreenShape(size: sheet.size)
        guard let fold, fold.pose == .book else { return shape }
        shape.fold = FGFold(frame: CGRect(x: fold.frame.minX - sheet.minX, y: 0, width: fold.frame.width, height: sheet.height),
                            isHalfOpen: true)
        return shape.matching()
    }

    /// Without a hinge that does not belong to this window.
    func matching() -> FGScreenShape { matching(size) }

    /// iOS may say nothing about this window for a while, neither where the
    /// hinge is nor the camera, when the phone was closed with the app turned
    /// and locked. The hinge itself still tells how open it is, and with the
    /// size and the safe area that is enough to know the rest.
    func completed(by hinge: FGHinge?, safeArea: EdgeInsets = EdgeInsets()) -> FGScreenShape {
        guard let hinge, fold == nil, occlusions.isEmpty else { return self }
        var shape = self
        // The outer screen can be lit with the phone ajar: the size tells.
        if min(size.width, size.height) >= 600 {
            if hinge != .closed { shape.fold = .middle(of: size, isHalfOpen: hinge == .halfOpen) }
        } else if abs(safeArea.leading - safeArea.trailing) >= 60 {
            // The camera is in one corner of the outer screen: top right
            // upright, and wherever that corner goes sideways.
            let isLeading = safeArea.leading > safeArea.trailing
            let width = max(safeArea.leading, safeArea.trailing)
            let height: CGFloat = size.height > size.width ? 174 : width
            shape.occlusions = [CGRect(x: isLeading ? 0 : size.width - width,
                                       y: isLeading || size.height > size.width ? 0 : size.height - height,
                                       width: width, height: height)]
        }
        return shape
    }

    /// Whether the app is on the inner screen. The hinge decides, not the
    /// window: iOS keeps an app locked upright in a small window with black
    /// bands when the phone is opened on its side.
    func isUnfolded(hinge: FGHinge?) -> Bool {
        switch hinge {
        case .flat: true
        case .closed: false
        // Ajar, either screen can be lit; only the outer one has its camera
        // in a corner of a small window.
        case .halfOpen: fold != nil || occlusions.isEmpty
        case nil: fold != nil
        }
    }

    /// How the phone is held, or nil when the hinge does not cross the window
    /// (closed, or any other device).
    var pose: FGFold.Pose? { fold?.pose }
    var isHalfOpen: Bool { fold?.isHalfOpen == true }

    /// The free part of the column where a closed phone keeps its camera and
    /// clock: iOS leaves the whole edge out of the safe area, and there is
    /// room there for the buttons of the page.
    func rail(leading: CGFloat, trailing: CGFloat, bottom: CGFloat) -> CGRect? {
        guard fold == nil, !occlusions.isEmpty, abs(leading - trailing) >= 60 else { return nil }
        let column = trailing > leading
            ? CGRect(x: size.width - trailing, y: 0, width: trailing, height: size.height - bottom)
            : CGRect(x: 0, y: 0, width: leading, height: size.height - bottom)
        var best = CGRect.zero, start = column.minY
        for taken in occlusions.filter({ $0.intersects(column) }).sorted(by: { $0.minY < $1.minY }) {
            if taken.minY - start > best.height { best = CGRect(x: column.minX, y: start, width: column.width, height: taken.minY - start) }
            start = max(start, taken.maxY)
        }
        if column.maxY - start > best.height { best = CGRect(x: column.minX, y: start, width: column.width, height: column.maxY - start) }
        return best.height >= 250 ? best.insetBy(dx: 0, dy: 10) : nil
    }
}

private struct FGScreenShapeKey: EnvironmentKey {
    static let defaultValue = FGScreenShape()
}

extension EnvironmentValues {
    /// Set by the app's root from what iOS says about the window.
    var fgScreenShape: FGScreenShape {
        get { self[FGScreenShapeKey.self] }
        set { self[FGScreenShapeKey.self] = newValue }
    }
}
