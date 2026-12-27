import SwiftUI
import UIKit

// Where the hinge and the camera are, as iOS reports them for this window.

extension FGScreenShape {
    /// `proxy` belongs to a view that fills the window's safe area.
    init(_ proxy: GeometryProxy) {
        let safe = proxy.safeAreaInsets
        self.init(size: CGSize(width: proxy.size.width + safe.leading + safe.trailing,
                               height: proxy.size.height + safe.top + safe.bottom))
        #if compiler(>=6.4) // iOS 27.1 SDK API
        guard #available(iOS 27.1, *) else { return }
        func inWindow(_ frame: CGRect) -> CGRect { frame.offsetBy(dx: safe.leading, dy: safe.top) }
        fold = proxy.reservedRegions(kind: .division, options: .includeInactive).first.map {
            FGFold(frame: inWindow($0.frame), isHalfOpen: $0.isActive)
        }
        occlusions = proxy.reservedRegions(kind: .occlusion).filter(\.isActive).map { inWindow($0.frame) }
        #endif
    }
}

/// Tells every screen inside how the phone is held, in the same layout pass
/// the window changes in.
struct IOSScreenShapeReader<Content: View>: View {
    /// The phone was opened (true) or closed.
    var onUnfold: (Bool) -> Void = { _ in }
    @ViewBuilder var content: Content
    /// What UIKit said last. The window gets its new size before the regions
    /// of the new screen are known, and SwiftUI does not always measure again
    /// when they arrive.
    @State private var watched = FGScreenShape()
    @State private var isUnfolded = false
    private static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    var body: some View {
        GeometryReader { proxy in
            let shape = shape(in: proxy)
            content
                .environment(\.fgScreenShape, shape)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .background {
                    IOSReservedRegionsWatcher(shape: $watched, isUnfolded: $isUnfolded)
                        .ignoresSafeArea().accessibilityHidden(true)
                }
                .fgOnChange(of: isUnfolded, initial: true) { _, isUnfolded in onUnfold(isUnfolded) }
        }
    }

    private func shape(in proxy: GeometryProxy) -> FGScreenShape {
        let measured = FGScreenShape(proxy)
        let shape = (watched.size == measured.size ? watched : measured).matching()
        // iOS takes a moment to say where the hinge and the camera are when
        // the app starts. No other phone has a window like these, so the
        // first page is already in its place.
        return Self.isPhone ? shape.completed(by: .flat, safeArea: proxy.safeAreaInsets) : shape
    }
}

/// UIKit lays a view out again whenever the regions it has asked for change.
private struct IOSReservedRegionsWatcher: UIViewRepresentable {
    @Binding var shape: FGScreenShape
    @Binding var isUnfolded: Bool

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        let shape = $shape, isUnfolded = $isUnfolded
        view.onChange = {
            if shape.wrappedValue != $0 { shape.wrappedValue = $0 }
            if isUnfolded.wrappedValue != $1 { isUnfolded.wrappedValue = $1 }
        }
    }

    final class Probe: UIView {
        var onChange: (FGScreenShape, Bool) -> Void = { _, _ in }
        /// For when iOS leaves the regions out; nil on any other device.
        private var hinge: FGHinge?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            #if compiler(>=6.4) // iOS 27.1 SDK API
            guard #available(iOS 27.1, *) else { return }
            addInteraction(UIHingeInteraction { [weak self] _, update in
                let hinge: FGHinge? = switch update.hinge?.status {
                case .closed: .closed
                case .partiallyOpen: .halfOpen
                case .fullyOpen: .flat
                default: nil
                }
                guard let self, hinge != self.hinge else { return }
                self.hinge = hinge
                setNeedsLayout()
            })
            #endif
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) no está implementado") }

        override func layoutSubviews() {
            super.layoutSubviews()
            #if compiler(>=6.4) // iOS 27.1 SDK API
            guard #available(iOS 27.1, *), let window else { return }
            var shape = FGScreenShape(size: window.bounds.size)
            shape.fold = reservedRegions(kind: .division, options: .includeInactive).first.map {
                FGFold(frame: convert($0.frame, to: nil), isHalfOpen: $0.isActive)
            }
            shape.occlusions = reservedRegions(kind: .occlusion).filter(\.isActive).map { convert($0.frame, to: nil) }
            if window.bounds.size == window.windowScene?.screen.bounds.size {
                let safe = window.safeAreaInsets
                shape = shape.completed(by: hinge, safeArea: EdgeInsets(top: safe.top, leading: safe.left,
                                                                        bottom: safe.bottom, trailing: safe.right))
            }
            // Not in the middle of a layout pass.
            let isUnfolded = shape.isUnfolded(hinge: hinge)
            DispatchQueue.main.async { [weak self] in self?.onChange(shape, isUnfolded) }
            #endif
        }
    }
}

extension FGScreenShape {
    /// One of the halves of a phone that is half open: all of it and the part
    /// inside the safe area, in the points of a view that fills the latter.
    struct Half {
        let full: CGRect
        let frame: CGRect
        var size: CGSize { frame.size }

        enum Side {
            /// Where the game is seen.
            case game
            /// Where the buttons are.
            case buttons
        }
    }

    /// Nil unless the phone is half open.
    func half(_ side: Half.Side, in proxy: GeometryProxy) -> Half? {
        guard let fold, fold.isHalfOpen else { return nil }
        let origin = proxy.frame(in: .global).origin, panes = fold.panes(in: size)
        let full = (side == .game ? panes.first : panes.second).offsetBy(dx: -origin.x, dy: -origin.y)
        let safe = full.intersection(CGRect(origin: .zero, size: proxy.size))
        return safe.isEmpty ? nil : Half(full: full, frame: safe)
    }
}

/// The middle of the screen is the hinge of a phone that is half open.
private struct IOSOffTheHinge: ViewModifier {
    let side: FGScreenShape.Half.Side
    @Environment(\.fgScreenShape) private var screenShape

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let place = screenShape.half(side, in: proxy)?.frame ?? CGRect(origin: .zero, size: proxy.size)
            content
                .frame(width: place.width, height: place.height)
                .position(x: place.midX, y: place.midY)
        }
    }
}

extension View {
    /// Something that sits in the middle of the screen goes to the middle of
    /// one half while the phone is half open.
    func fgOffTheHinge(_ side: FGScreenShape.Half.Side) -> some View { modifier(IOSOffTheHinge(side: side)) }
}

/// A sheet over a game stands in the middle, across the hinge: held like a
/// book, its windows go on either side.
private struct IOSSheetOnPages: ViewModifier {
    @Environment(\.fgScreenShape) private var screenShape
    @State private var sheet = CGRect.zero

    func body(content: Content) -> some View {
        content
            .environment(\.fgScreenShape, screenShape.inside(sheet: sheet))
            .background {
                GeometryReader { proxy in
                    Color.clear.fgOnChange(of: proxy.frame(in: .global), initial: true) { _, frame in sheet = frame }
                }
                .ignoresSafeArea()
            }
    }
}

extension View {
    /// For what a sheet over a game shows.
    func fgSheetOnPages() -> some View { modifier(IOSSheetOnPages()) }
}

extension IOSControlLayoutVariant {
    /// The buttons' home for a window: each way of holding a phone that opens
    /// has its own.
    @MainActor static func current(size: CGSize, shape: FGScreenShape) -> Self {
        let isLandscape = size.width > size.height
        switch shape.pose {
        case .flat: return isLandscape ? .openLandscape : .openPortrait
        case .tabletop: return .tabletop
        case .book: return .book
        case nil: return .current(isLandscape: isLandscape)
        }
    }
}

/// What makes a player rearrange itself: another size or another posture.
struct IOSPlayerPosture: Equatable {
    var size: CGSize
    var shape: FGScreenShape

    init(_ proxy: GeometryProxy, shape: FGScreenShape) {
        size = proxy.size
        let outer = proxy.safeAreaInsets
        self.shape = shape.matching(CGSize(width: size.width + outer.leading + outer.trailing,
                                           height: size.height + outer.top + outer.bottom))
    }

    @MainActor var variant: IOSControlLayoutVariant { .current(size: size, shape: shape) }
}
