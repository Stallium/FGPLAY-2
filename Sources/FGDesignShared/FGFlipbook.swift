import QuartzCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Drawings that follow one another. The system turns the pages, so they
/// keep moving while the app is too busy to draw: starting a game takes the
/// whole main thread.
struct FGFlipbook {
    struct Page {
        /// Nil lets what is behind show.
        let image: CGImage?
        let seconds: Double
    }

    /// Shown once, as soon as the book is on screen.
    var opening: [Page] = []
    /// Shown after it, over and over.
    var loop: [Page]
    /// In drawing pixels; every page fills it.
    let size: CGSize
}

/// One flat colour, to be stretched over a page.
private func fgPlainPage(_ color: UInt32?) -> CGImage? {
    FGPixelCache.painted("page/\(color.map(String.init) ?? "clear")", width: 1, height: 1) { canvas in
        if let color { canvas.pixel(0, 0, color) }
    }
}

extension FGFlipbook.Page {
    static func plain(_ color: UInt32, seconds: Double) -> Self { Self(image: fgPlainPage(color), seconds: seconds) }
}

final class FGFlipbookLayer: CALayer {
    private var isOpen = false

    override init() {
        super.init()
        magnificationFilter = .nearest
        minificationFilter = .nearest
        contentsGravity = .resize
        actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func open(_ book: FGFlipbook) {
        guard !isOpen else { return }
        isOpen = true
        let now = convertTime(CACurrentMediaTime(), from: nil)
        let opening = book.opening.reduce(0) { $0 + $1.seconds }
        if let first = Self.animation(book.opening) {
            first.beginTime = now
            add(first, forKey: "opening")
        }
        if let loop = Self.animation(book.loop) {
            loop.beginTime = now + opening
            loop.repeatCount = .infinity
            add(loop, forKey: "loop")
        }
        // What is left if the animations are taken away.
        contents = book.loop.first?.image
    }

    static func animation(_ pages: [FGFlipbook.Page]) -> CAKeyframeAnimation? {
        let total = pages.reduce(0) { $0 + $1.seconds }
        guard total > 0, let clear = fgPlainPage(nil) else { return nil }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.calculationMode = .discrete
        animation.values = pages.map { $0.image ?? clear }
        // A page needs its beginning and its end: one time more than pages.
        var time = 0.0
        animation.keyTimes = pages.map { page in
            defer { time += page.seconds }
            return NSNumber(value: time / total)
        } + [1]
        animation.duration = total
        return animation
    }
}

#if canImport(UIKit)
struct FGFlipbookView: UIViewRepresentable {
    let book: FGFlipbook

    final class Page: UIView {
        let book: FGFlipbook
        let page = FGFlipbookLayer()

        init(_ book: FGFlipbook) {
            self.book = book
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            layer.addSublayer(page)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            page.frame = bounds
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { page.open(book) }
        }
    }

    func makeUIView(context: Context) -> Page { Page(book) }
    func updateUIView(_ view: Page, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Page, context: Context) -> CGSize? {
        CGSize(width: book.size.width * fgPixel, height: book.size.height * fgPixel)
    }
}
#else
struct FGFlipbookView: NSViewRepresentable {
    let book: FGFlipbook

    final class Page: NSView {
        let book: FGFlipbook
        let page = FGFlipbookLayer()

        init(_ book: FGFlipbook) {
            self.book = book
            super.init(frame: .zero)
            wantsLayer = true
            layer?.addSublayer(page)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layout() {
            super.layout()
            page.frame = bounds
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { page.open(book) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Page { Page(book) }
    func updateNSView(_ view: Page, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Page, context: Context) -> CGSize? {
        CGSize(width: book.size.width * fgPixel, height: book.size.height * fgPixel)
    }
}
#endif
