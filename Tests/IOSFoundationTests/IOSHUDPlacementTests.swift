import Foundation
import PlayerCore
import XCTest

@MainActor
final class IOSHUDPlacementTests: XCTestCase {
    func testEveryChosenCornerRemainsAnchoredWithMeasuredDetailedHUD() throws {
        let canvas = CGSize(width: 1_194, height: 834)
        let measured = CGSize(width: 330, height: 130)
        for preference in IOSPerformanceHUDPosition.allCases {
            let frame = try XCTUnwrap(IOSPerformanceHUDPlacementResolver.frame(
                contentSize: measured, in: canvas, preferred: preference))
            let leading = preference == .topLeading || preference == .bottomLeading
            let upper = preference == .topLeading || preference == .topTrailing
            XCTAssertEqual(frame.size, measured)
            XCTAssertEqual(frame.minX, leading ? 8 : canvas.width - 8 - measured.width, preference.rawValue)
            XCTAssertEqual(frame.minY, upper ? 76 : canvas.height - 8 - measured.height, preference.rawValue)
        }
    }

    func testFreeLocationReachesBothEdgesForCompactAndDetailedHUD() throws {
        let canvases = [CGSize(width: 874, height: 402), CGSize(width: 402, height: 874),
                        CGSize(width: 1_194, height: 834), CGSize(width: 874, height: 238)]
        let sizes = [CGSize(width: 250, height: 50), CGSize(width: 330, height: 130)]
        for canvas in canvases {
            for measured in sizes {
                for x in [0.0, 0.37, 1.0] {
                    for y in [0.0, 0.61, 1.0] {
                        let location = IOSPerformanceHUDLocation(x: x, y: y)
                        let frame = try XCTUnwrap(IOSPerformanceHUDPlacementResolver.frame(
                            contentSize: measured, in: canvas, preferred: .topTrailing,
                            customLocation: location))
                        XCTAssertEqual(frame.minX, (canvas.width - measured.width) * x, accuracy: 0.001)
                        XCTAssertEqual(frame.minY, (canvas.height - measured.height) * y, accuracy: 0.001)
                        XCTAssertEqual(frame.size, measured)
                        XCTAssertTrue(CGRect(origin: .zero, size: canvas).contains(frame))
                        let recovered = IOSPerformanceHUDPlacementResolver.location(
                            for: frame.origin, contentSize: measured, in: canvas)
                        XCTAssertEqual(recovered.x, x, accuracy: 0.000001)
                        XCTAssertEqual(recovered.y, y, accuracy: 0.000001)
                    }
                }
            }
        }
    }

    func testDragOriginClampsOutsideCanvasAndHandlesNoAvailableTravel() throws {
        let canvas = CGSize(width: 874, height: 238)
        let measured = CGSize(width: 250, height: 50)
        XCTAssertEqual(IOSPerformanceHUDPlacementResolver.location(
            for: CGPoint(x: -400, y: 1_000), contentSize: measured, in: canvas),
            IOSPerformanceHUDLocation(x: 0, y: 1))
        XCTAssertEqual(IOSPerformanceHUDPlacementResolver.location(
            for: CGPoint(x: 1_000, y: -400), contentSize: measured, in: canvas),
            IOSPerformanceHUDLocation(x: 1, y: 0))
        let full = try XCTUnwrap(IOSPerformanceHUDPlacementResolver.frame(
            contentSize: canvas, in: canvas, preferred: .bottomTrailing,
            customLocation: IOSPerformanceHUDLocation(x: 1, y: 1)))
        XCTAssertEqual(full, CGRect(origin: .zero, size: canvas))
        XCTAssertEqual(IOSPerformanceHUDPlacementResolver.location(
            for: CGPoint(x: 100, y: 100), contentSize: canvas, in: canvas),
            IOSPerformanceHUDLocation(x: 0, y: 0))
        XCTAssertEqual(IOSPerformanceHUDLocation(x: .nan, y: .infinity).clamped,
                       IOSPerformanceHUDLocation(x: 1, y: 0))
    }

    func testImpossibleMeasurementHidesHUDAndRecoversAtSavedFreeLocation() throws {
        let measured = CGSize(width: 250, height: 122)
        let location = IOSPerformanceHUDLocation(x: 0.37, y: 0.61)
        for corner in IOSPerformanceHUDPosition.allCases {
            XCTAssertNil(IOSPerformanceHUDPlacementResolver.frame(
                contentSize: measured, in: CGSize(width: 300, height: 120),
                preferred: corner, customLocation: location))
        }
        XCTAssertNil(IOSPerformanceHUDPlacementResolver.frame(
            contentSize: CGSize(width: 330, height: 50), in: CGSize(width: 300, height: 402),
            preferred: .topTrailing, customLocation: location))
        XCTAssertNil(IOSPerformanceHUDPlacementResolver.frame(
            contentSize: measured, in: CGSize(width: CGFloat.nan, height: 402),
            preferred: .topTrailing, customLocation: location))
        let recovered = try XCTUnwrap(IOSPerformanceHUDPlacementResolver.frame(
            contentSize: measured, in: CGSize(width: 874, height: 402),
            preferred: .bottomTrailing, customLocation: location))
        XCTAssertEqual(recovered.minX, 624 * 0.37, accuracy: 0.001)
        XCTAssertEqual(recovered.minY, 280 * 0.61, accuracy: 0.001)
    }

    func testOldSchemaOneHUDFileLoadsWithoutRewritingExistingPreferences() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RPGMR-HUD-old-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let gameID = UUID()
        let file = root.appendingPathComponent("\(gameID.uuidString.lowercased()).json")
        let original = Data(#"{"schemaVersion":1,"isEnabled":true,"mode":"detailed","position":"bottomLeading","opacity":0.56,"interval":2,"showsViewportBounds":true}"#.utf8)
        try original.write(to: file)
        let store = IOSPerformanceHUDSettingsStore(gameID: gameID, rootURL: root)
        XCTAssertNil(store.lastErrorMessage)
        XCTAssertTrue(store.settings.isEnabled)
        XCTAssertEqual(store.settings.mode, .detailed)
        XCTAssertEqual(store.settings.position, .bottomLeading)
        XCTAssertEqual(store.settings.opacity, 0.56)
        XCTAssertEqual(store.settings.interval, .twoSeconds)
        XCTAssertTrue(store.settings.showsViewportBounds)
        XCTAssertNil(store.settings.customPositions)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testFreeHUDPositionsPersistIndependentlyForEachOrientationAndDeviceVariant() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RPGMR-HUD-positions-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let gameID = UUID()
        let store = IOSPerformanceHUDSettingsStore(gameID: gameID, rootURL: root)
        var settings = IOSPerformanceHUDSettings.default
        settings.customPositions = [
            IOSControlLayoutVariant.phoneLandscape.rawValue: .init(x: 0.37, y: 0.61),
            IOSControlLayoutVariant.phonePortrait.rawValue: .init(x: 0.1, y: 0.9),
            IOSControlLayoutVariant.padLandscape.rawValue: .init(x: -3, y: 2),
            IOSControlLayoutVariant.padPortrait.rawValue: .init(x: 1, y: 0)
        ]
        try store.save(settings)
        let relaunched = IOSPerformanceHUDSettingsStore(gameID: gameID, rootURL: root)
        XCTAssertNil(relaunched.lastErrorMessage)
        XCTAssertEqual(relaunched.settings.customPositions?[IOSControlLayoutVariant.phoneLandscape.rawValue],
                       .init(x: 0.37, y: 0.61))
        XCTAssertEqual(relaunched.settings.customPositions?[IOSControlLayoutVariant.phonePortrait.rawValue],
                       .init(x: 0.1, y: 0.9))
        XCTAssertEqual(relaunched.settings.customPositions?[IOSControlLayoutVariant.padLandscape.rawValue],
                       .init(x: 0, y: 1))
        XCTAssertEqual(relaunched.settings.customPositions?[IOSControlLayoutVariant.padPortrait.rawValue],
                       .init(x: 1, y: 0))
    }

    func testPlayerHUDIntegrationDoesNotReserveOrRewriteButtonGeometry() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/IOSApp/IOSGamePlayerView.swift"), encoding: .utf8)
        XCTAssertFalse(source.contains("performanceHUDFrame"), "Measured HUD geometry must not become a control obstacle")
        XCTAssertFalse(source.contains("reservedFrames:"), "Showing or dragging HUD must not reflow controls or editor")
        XCTAssertTrue(source.contains("hudSettingsStore.save(settings)"), "Drag persistence must remain in the HUD store")
        let hud = try String(contentsOf: root.appendingPathComponent("Sources/IOSApp/IOSPerformanceHUD.swift"), encoding: .utf8)
        let passThrough = try XCTUnwrap(hud.range(of: ".allowsHitTesting(false)", options: .backwards))
        let handle = try XCTUnwrap(hud.range(of: ".overlay(alignment: .topTrailing)", range: passThrough.upperBound..<hud.endIndex))
        let gesture = try XCTUnwrap(hud.range(of: ".gesture(moveGesture)", range: handle.upperBound..<hud.endIndex))
        XCTAssertTrue(hud[handle.lowerBound..<gesture.upperBound].contains(".frame(width: 32, height: 32)"))
        // Source integration boundary only: actual UIKit routing needs UI QA.
    }
}
