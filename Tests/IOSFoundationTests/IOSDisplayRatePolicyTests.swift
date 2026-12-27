@testable import IOSRuntimeKit
import XCTest

final class IOSDisplayRatePolicyTests: XCTestCase {
    func testRequestsGameRateWhenItDividesThePanel() {
        var policy = IOSDisplayRatePolicy()
        XCTAssertEqual(policy.update(timestamp: 0, linkInterval: 1 / 120.0, gameFPS: 40, maximumFPS: 120), 40)
        // The panel honours 40 Hz (iPad Pro telemetry): no further change.
        for frame in 1...120 {
            XCTAssertNil(policy.update(
                timestamp: Double(frame) / 40, linkInterval: 1 / 40.0, gameFPS: 40, maximumFPS: 120))
        }
        XCTAssertFalse(policy.escalated)
    }

    func testEscalatesToPanelMaximumWhenTheRequestIsGrantedAsThirtyHertz() {
        var policy = IOSDisplayRatePolicy()
        XCTAssertEqual(policy.update(timestamp: 0, linkInterval: 1 / 120.0, gameFPS: 40, maximumFPS: 120), 40)
        var escalation: Int?
        var frame = 1
        while escalation == nil, frame < 200 {
            escalation = policy.update(
                timestamp: Double(frame) / 30, linkInterval: 1 / 30.0, gameFPS: 40, maximumFPS: 120)
            frame += 1
        }
        XCTAssertEqual(escalation, 120)
        XCTAssertTrue(policy.escalated)
        // Escalation needs a full second of mismatch, not one noisy sample.
        XCTAssertGreaterThanOrEqual(Double(frame - 1) / 30, 1)
        // Once escalated it stays at the maximum for the session.
        XCTAssertNil(policy.update(timestamp: 10, linkInterval: 1 / 120.0, gameFPS: 40, maximumFPS: 120))
    }

    func testBriefNoiseDoesNotEscalate() {
        var policy = IOSDisplayRatePolicy()
        _ = policy.update(timestamp: 0, linkInterval: 1 / 40.0, gameFPS: 40, maximumFPS: 120)
        XCTAssertNil(policy.update(timestamp: 0.1, linkInterval: 1 / 24.0, gameFPS: 40, maximumFPS: 120))
        XCTAssertNil(policy.update(timestamp: 0.5, linkInterval: 1 / 40.0, gameFPS: 40, maximumFPS: 120))
        XCTAssertNil(policy.update(timestamp: 1.7, linkInterval: 1 / 40.0, gameFPS: 40, maximumFPS: 120))
        XCTAssertFalse(policy.escalated)
    }

    func testRatesThatDoNotDivideThePanelUseTheMaximum() {
        var policy = IOSDisplayRatePolicy()
        XCTAssertEqual(policy.update(timestamp: 0, linkInterval: 1 / 120.0, gameFPS: 50, maximumFPS: 120), 120)
        var sixty = IOSDisplayRatePolicy()
        XCTAssertEqual(sixty.update(timestamp: 0, linkInterval: 1 / 60.0, gameFPS: 40, maximumFPS: 60), 60)
    }

    func testRefusedRateIsRememberedAndRequestedAtTheMaximumDirectly() {
        var policy = IOSDisplayRatePolicy()
        _ = policy.update(timestamp: 0, linkInterval: 1 / 120.0, gameFPS: 40, maximumFPS: 120)
        for frame in 1...40 {
            _ = policy.update(timestamp: Double(frame) / 30, linkInterval: 1 / 30.0, gameFPS: 40, maximumFPS: 120)
        }
        XCTAssertEqual(policy.refusedGameRates, [40])
        // The game switches to 50 and back: 40 goes straight to 120 Hz.
        XCTAssertEqual(policy.update(timestamp: 3, linkInterval: 1 / 120.0, gameFPS: 50, maximumFPS: 120), nil)
        XCTAssertEqual(policy.update(timestamp: 4, linkInterval: 1 / 120.0, gameFPS: 40, maximumFPS: 120), nil)
        XCTAssertEqual(policy.requested, 120)
        // A new session on the same device starts at the maximum too.
        var next = IOSDisplayRatePolicy(refusedGameRates: policy.refusedGameRates)
        XCTAssertEqual(next.update(timestamp: 0, linkInterval: 1 / 60.0, gameFPS: 40, maximumFPS: 120), 120)
        XCTAssertTrue(next.escalated)
    }

    func testGameRateChangeResetsEscalation() {
        var policy = IOSDisplayRatePolicy()
        _ = policy.update(timestamp: 0, linkInterval: 1 / 120.0, gameFPS: 40, maximumFPS: 120)
        for frame in 1...40 {
            _ = policy.update(timestamp: Double(frame) / 30, linkInterval: 1 / 30.0, gameFPS: 40, maximumFPS: 120)
        }
        XCTAssertTrue(policy.escalated)
        XCTAssertEqual(policy.update(timestamp: 5, linkInterval: 1 / 120.0, gameFPS: 60, maximumFPS: 120), 60)
        XCTAssertFalse(policy.escalated)
    }
}
