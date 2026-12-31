import SwiftUI
import UIKit

/// The fingers on one touch control, straight from the screen: heard as they
/// land, two at once, and also when iOS takes them away. A drag gesture tells
/// of a press late, of two fingers never and of a cancelled touch not at all.
public struct IOSTouchSurface: UIViewRepresentable {
    public struct Event: Equatable {
        public enum Phase { case down, moved, up }
        public var phase: Phase
        /// In points of the control's drawing, whatever the margin round it.
        public var location: CGPoint
    }

    private let isEnabled: Bool
    private let isRound: Bool
    private let margin: CGFloat
    private let onEvent: (Event) -> Void

    /// `margin` is how far outside the drawing a touch still counts; the
    /// surface has to be laid out that much larger on every side.
    public init(isEnabled: Bool = true, isRound: Bool = false, margin: CGFloat = 0, onEvent: @escaping (Event) -> Void) {
        self.isEnabled = isEnabled
        self.isRound = isRound
        self.margin = margin
        self.onEvent = onEvent
    }

    public func makeUIView(context: Context) -> IOSTouchSurfaceView { IOSTouchSurfaceView() }

    public func updateUIView(_ view: IOSTouchSurfaceView, context: Context) {
        view.isEnabled = isEnabled
        view.isRound = isRound
        view.margin = margin
        view.onEvent = onEvent
    }
}

public final class IOSTouchSurfaceView: UIView {
    /// While it is off nothing is told; whoever turns it off lets its keys go.
    /// A finger that stays on counts again once it moves.
    public var isEnabled = true
    public var isRound = false
    public var margin: CGFloat = 0
    public var onEvent: (IOSTouchSurface.Event) -> Void = { _ in }

    /// In the order they landed: the last one is the one that counts, and
    /// when it lifts the one before takes over again.
    private var fingers: [(touch: ObjectIdentifier, location: CGPoint)] = []

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard isRound else { return bounds.contains(point) }
        return hypot(point.x - bounds.midX, point.y - bounds.midY) <= min(bounds.width, bounds.height) / 2
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // One that ended without a word leaves nothing behind.
        if let present = event?.touches(for: self) {
            let present = Set(present.map(ObjectIdentifier.init))
            fingers.removeAll { !present.contains($0.touch) }
        }
        for touch in touches {
            fingers.removeAll { $0.touch == ObjectIdentifier(touch) }
            fingers.append((ObjectIdentifier(touch), place(of: touch)))
        }
        tell(.down, touches)
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let index = fingers.firstIndex(where: { $0.touch == ObjectIdentifier(touch) }) else { continue }
            fingers[index].location = place(of: touch)
        }
        tell(.moved, touches)
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }
    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        let lifted = Set(touches.map(ObjectIdentifier.init))
        fingers.removeAll { lifted.contains($0.touch) }
        tell(fingers.isEmpty ? .up : .moved, touches)
    }

    private func place(of touch: UITouch) -> CGPoint {
        let point = touch.location(in: self)
        return CGPoint(x: point.x - margin, y: point.y - margin)
    }

    private func tell(_ phase: IOSTouchSurface.Event.Phase, _ touches: Set<UITouch>) {
        guard isEnabled else { return }
        #if DEBUG
        if let touch = touches.first { IOSTouchTrace.touch(touch.timestamp, phase) }
        #endif
        onEvent(.init(phase: phase, location: fingers.last?.location ?? .zero))
    }
}
