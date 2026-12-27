import SwiftUI
import UIKit
import XCTest

/// Games print long reports of their own errors. The way on has to stay on the
/// screen: a notice whose button is below the edge looks like a frozen game.
@MainActor
final class IOSGameNoticePanelTests: XCTestCase {
    private final class Measure {
        var button = CGRect.null
    }

    private let report = (1...60).map { "Scripts/Updater.rb:\($0):in `downloadPatch'" }.joined(separator: "\n")

    func testTheButtonIsOnTheScreenUnderALongMessage() {
        for screen in [CGSize(width: 375, height: 667), CGSize(width: 667, height: 375)] {
            let button = buttonFrame(message: report, screen: screen)
            XCTAssertTrue(CGRect(origin: .zero, size: screen).contains(button), "\(screen): \(button)")
        }
    }

    func testAShortMessageKeepsItsSize() {
        let screen = CGSize(width: 375, height: 667)
        let button = buttonFrame(message: "Listo.", screen: screen)
        XCTAssertLessThan(button.maxY, screen.height * 0.75, "the box grew to the whole screen")
    }

    private func buttonFrame(message: String, screen: CGSize) -> CGRect {
        let measure = Measure()
        let panel = IOSGameNoticePanel(title: "Información del juego", message: message) {
            Button("Continuar") {}
                .buttonStyle(FGButtonStyle(kind: .primary))
                .background(GeometryReader { proxy in
                    Color.clear.onAppear { measure.button = proxy.frame(in: .global) }
                })
        }
        let window = UIWindow(frame: CGRect(origin: .zero, size: screen))
        window.rootViewController = UIHostingController(rootView: panel)
        window.isHidden = false
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.isHidden = true
        return measure.button
    }
}
