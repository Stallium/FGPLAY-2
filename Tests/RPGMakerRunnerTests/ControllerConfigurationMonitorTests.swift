import Combine
import CompatibilityKit
@testable import FGplay
import XCTest

@MainActor
final class ControllerConfigurationMonitorTests: XCTestCase {
    func testIdlePollsDoNotInvalidateTheSettingsView() {
        let monitor = ControllerConfigurationMonitor()
        monitor.cancelDiscovery()

        var invalidationCount = 0
        let observation = monitor.objectWillChange.sink {
            invalidationCount += 1
        }

        for _ in 0..<600 {
            monitor.poll()
        }

        XCTAssertEqual(invalidationCount, 0)
        withExtendedLifetime(observation) {}
    }

    func testUnchangedHeldInputDoesNotContinuouslyInvalidateTheSettingsView() {
        let monitor = ControllerConfigurationMonitor()
        monitor.cancelDiscovery()
        let heldInput: [ControllerInputSource: Double] = [.button(index: 0): 1]

        monitor.publish(heldInput)
        var invalidationCount = 0
        let observation = monitor.objectWillChange.sink {
            invalidationCount += 1
        }

        for _ in 0..<600 {
            monitor.publish(heldInput)
        }

        XCTAssertEqual(invalidationCount, 0)
        withExtendedLifetime(observation) {}
    }

    func testRepeatedInputReleasePublishesAtMostOnce() {
        let monitor = ControllerConfigurationMonitor()
        monitor.cancelDiscovery()
        monitor.publish([.button(index: 0): 1])

        var invalidationCount = 0
        let observation = monitor.objectWillChange.sink {
            invalidationCount += 1
        }

        monitor.releaseAllInputs()
        monitor.releaseAllInputs()

        XCTAssertEqual(invalidationCount, 1)
        withExtendedLifetime(observation) {}
    }

    func testLeavingControllerTabStopsAnActiveDiscovery() {
        let monitor = ControllerConfigurationMonitor()

        monitor.setLiveTestingEnabled(true)
        monitor.setLiveTestingEnabled(false)

        XCTAssertFalse(monitor.isDiscovering)
    }

    func testRuntimeFallbackPreservesLauncherProfileIDForCustomizedBindings() {
        let monitor = ControllerConfigurationMonitor()
        let message = RuntimeControlMessage(
            sequence: 1,
            gameID: UUID(),
            type: .controllerInventory,
            payload: [
                "devices": .array([
                    .object([
                        "id": .string("model-sdl"),
                        "name": .string("Microsoft Xbox Series Controller"),
                        "active": .bool(true),
                    ]),
                ]),
                "requestedID": .string("model-game-controller"),
                "activeID": .string("model-sdl"),
                "usedFallback": .bool(true),
            ]
        )

        monitor.consumeRuntimeMessage(message)

        XCTAssertEqual(monitor.selectedDeviceID, "model-sdl")
        XCTAssertEqual(monitor.devices.first?.id, "model-sdl")
        XCTAssertEqual(monitor.devices.first?.profileGUID, "model-game-controller")
    }
}
