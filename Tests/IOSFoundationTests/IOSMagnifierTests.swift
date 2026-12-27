import Foundation
import XCTest

@MainActor
final class IOSMagnifierTests: XCTestCase {
    /// An iPhone held sideways with a 4:3 game filling the height; the game
    /// view ends at the controls' gutters.
    private let screen = CGRect(x: 0, y: 0, width: 874, height: 402)
    private let image = CGRect(x: 169, y: 0, width: 536, height: 402)
    private let gameView = CGRect(x: 160, y: 0, width: 554, height: 402)

    private func placement(
        _ pan: CGPoint,
        zoom: IOSMagnifierZoom = .x2,
        size: IOSMagnifierSize = .medium,
        image: CGRect? = nil,
        visible: CGRect? = nil,
        drawable: CGRect? = nil
    ) throws -> IOSMagnifierPlacement {
        let image = image ?? self.image
        return try XCTUnwrap(IOSMagnifierGeometry.placement(
            pan: pan, zoom: zoom, innerSize: size.innerSize(in: screen.size),
            image: image, visible: visible ?? image, drawable: drawable ?? gameView, screen: screen))
    }

    private func outer(_ placement: IOSMagnifierPlacement) -> CGRect {
        placement.innerRect.insetBy(dx: -IOSMagnifierGeometry.border, dy: -IOSMagnifierGeometry.border)
    }

    func testTheLensStaysOnScreenAndOverTheImageEverywhere() throws {
        for size in IOSMagnifierSize.allCases {
            for x in stride(from: 0.0, through: 1.0, by: 0.25) {
                for y in stride(from: 0.0, through: 1.0, by: 0.25) {
                    let lens = try placement(CGPoint(x: x, y: y), size: size)
                    XCTAssertTrue(screen.insetBy(dx: 3, dy: 3).contains(outer(lens)), "\(size) \(x) \(y)")
                    XCTAssertTrue(lens.innerRect.midX >= image.minX - 1 && lens.innerRect.midX <= image.maxX + 1)
                    // The engine can only draw inside its view.
                    XCTAssertTrue(gameView.insetBy(dx: -1, dy: -1).contains(lens.innerRect), "\(size) \(x) \(y)")
                }
            }
        }
    }

    func testALensWiderThanTheGameViewShrinksToIt() throws {
        let narrow = CGRect(x: 300, y: 0, width: 240, height: 402)
        let lens = try placement(CGPoint(x: 0, y: 0.5), size: .large, drawable: narrow)
        XCTAssertEqual(lens.innerRect.width, 240)
        XCTAssertEqual(lens.innerRect.minX, narrow.minX, accuracy: 1)
    }

    func testTheEdgesOfTheImageCanBeRead() throws {
        // The lens cannot reach the top or bottom of an image as tall as the
        // screen; its place in its travel still takes the engine there.
        let topLeft = try placement(.zero)
        XCTAssertEqual(topLeft.enginePan, .zero)
        let bottomRight = try placement(CGPoint(x: 1, y: 1))
        XCTAssertEqual(bottomRight.enginePan, CGPoint(x: 1, y: 1))
        let middle = try placement(CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(middle.innerRect.midX, image.midX, accuracy: 1)
        XCTAssertEqual(middle.innerRect.midY, image.midY, accuracy: 1)
    }

    func testACroppedImageOnlyShowsItsVisiblePart() throws {
        // Rellenar: the image is taller than the screen and cropped.
        let tall = CGRect(x: 0, y: -100, width: 874, height: 655)
        let sample = IOSMagnifierSize.medium.innerSize(in: screen.size).height / 2
        for pan in [0.0, 1.0] {
            let lens = try placement(CGPoint(x: 0.5, y: pan), image: tall, visible: screen, drawable: screen)
            let sampleTop = tall.minY + lens.enginePan.y * (tall.height - sample)
            let expected = pan == 0 ? screen.minY : screen.maxY - sample
            XCTAssertEqual(sampleTop, expected, accuracy: 0.5)
        }
    }

    func testDraggingBackToTheSameCentreKeepsThePlace() throws {
        let lens = try placement(CGPoint(x: 0.3, y: 0.8))
        let pan = IOSMagnifierGeometry.pan(
            forCenter: CGPoint(x: lens.innerRect.midX, y: lens.innerRect.midY), travel: lens.travel)
        XCTAssertEqual(pan.x, 0.3, accuracy: 0.01)
        XCTAssertEqual(pan.y, 0.8, accuracy: 0.01)
        // A finger past the travel's end stops the lens at that end.
        let past = IOSMagnifierGeometry.pan(forCenter: CGPoint(x: -500, y: 5_000), travel: lens.travel)
        XCTAssertEqual(past, CGPoint(x: 0, y: 1))
    }

    func testNoImageNoLens() {
        XCTAssertNil(IOSMagnifierGeometry.placement(
            pan: .zero, zoom: .x2, innerSize: CGSize(width: 200, height: 120),
            image: .zero, visible: .zero, drawable: gameView, screen: screen))
    }

    func testSizesGrowAndFitTheScreen() {
        let phone = CGSize(width: 402, height: 874)
        let sizes = IOSMagnifierSize.allCases.map { $0.innerSize(in: phone) }
        XCTAssertLessThan(sizes[0].width, sizes[1].width)
        XCTAssertLessThan(sizes[1].width, sizes[2].width)
        for size in sizes {
            XCTAssertLessThanOrEqual(size.width + 2 * IOSMagnifierGeometry.border, phone.width - 16)
        }
        // Bigger on an iPad.
        let pad = CGSize(width: 1_376, height: 1_032)
        XCTAssertGreaterThan(IOSMagnifierSize.medium.innerSize(in: pad).width, sizes[1].width)
    }

    func testZoomCyclesThroughItsSteps() {
        XCTAssertEqual(IOSMagnifierZoom.x1_5.next, .x2)
        XCTAssertEqual(IOSMagnifierZoom.x2.next, .x3)
        XCTAssertEqual(IOSMagnifierZoom.x3.next, .x1_5)
        XCTAssertEqual(IOSMagnifierZoom.allCases.map(\.title), ["×1,5", "×2", "×3"])
    }
}
