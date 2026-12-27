import Combine
import Foundation
import GameController
@testable import IOSRuntimeKit
import PlayerCore
import XCTest

/// "Mantener pulsado" / "Pulsar para activar o desactivar" for each game
/// button: how it is saved, kept and let go of.
@MainActor
final class IOSButtonModeTests: XCTestCase {
    private let plan = GameControlPlan(source: .scripts, buttons: [
        .init(id: "rgss:C", key: .enter, label: "OK", role: .confirm, slot: .center, uses: 100),
        .init(id: "rgss:B", key: .escape, label: "Atrás", role: .cancel, slot: .ring, uses: 90),
        .init(id: "rgss:A", key: .leftShift, label: "Correr", role: .run, slot: .ring, uses: 40),
        .init(id: "rgss:L", key: .q, label: "L/Q", role: nil, slot: .extra, uses: 3)
    ])

    // MARK: Saved layouts

    /// A custom layout as build 30 wrote it, with no mode anywhere.
    private let savedBeforeModes = """
    {
      "arrangement" : "custom",
      "elements" : [
        {
          "center" : { "x" : 0.2, "y" : 0.7 },
          "id" : "6F1A2B3C-0000-4000-8000-000000000001",
          "kind" : "joystick",
          "label" : "Movimiento",
          "opacity" : 0.68,
          "size" : 150
        },
        {
          "center" : { "x" : 0.9, "y" : 0.75 },
          "id" : "6F1A2B3C-0000-4000-8000-000000000002",
          "key" : "returnKey",
          "kind" : "button",
          "label" : "OK",
          "opacity" : 0.86,
          "size" : 68,
          "slot" : "center"
        },
        {
          "center" : { "x" : 0.7, "y" : 0.6 },
          "id" : "6F1A2B3C-0000-4000-8000-000000000003",
          "key" : "shift",
          "kind" : "button",
          "label" : "Correr",
          "opacity" : 0.5,
          "size" : 61,
          "slot" : "ring"
        }
      ],
      "movementMode" : "joystick",
      "schemaVersion" : 5,
      "usesEightWayMovement" : false,
      "variant" : "phoneLandscape"
    }
    """

    func testLayoutSavedBeforeModesLoadsUnchangedWithEveryButtonHeld() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(savedBeforeModes.utf8).write(to: layoutURL(root: root))
        let store = makeStore(root: root)

        XCTAssertNil(store.lastErrorMessage)
        XCTAssertEqual(store.layout.arrangement, .custom)
        XCTAssertFalse(store.layout.usesEightWayMovement)
        let run = try XCTUnwrap(store.layout.elements.first { $0.key == .shift })
        XCTAssertEqual(run.label, "Correr")
        XCTAssertEqual(run.center, .init(x: 0.7, y: 0.6))
        XCTAssertEqual(run.size, 61)
        XCTAssertEqual(run.opacity, 0.5)
        XCTAssertEqual(run.slot, .ring)
        XCTAssertTrue(store.layout.elements.allSatisfy { $0.buttonMode == nil && !$0.latches })

        // Saving it with another change still writes no mode at all.
        var edited = store.layout
        edited.elements[0].opacity = 0.6
        try store.save(edited)
        let written = try String(decoding: Data(contentsOf: layoutURL(root: root)), as: UTF8.self)
        XCTAssertFalse(written.contains("buttonMode"))
    }

    func testToggleIsSavedWithTheCustomLayoutAndReloaded() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(savedBeforeModes.utf8).write(to: layoutURL(root: root))
        let store = makeStore(root: root)
        var edited = store.layout
        let index = try XCTUnwrap(edited.elements.firstIndex { $0.key == .shift })
        edited.elements[index].buttonMode = .toggle
        try store.save(edited)

        let written = try String(decoding: Data(contentsOf: layoutURL(root: root)), as: UTF8.self)
        XCTAssertEqual(written.components(separatedBy: "\"buttonMode\" : \"toggle\"").count, 2)
        let reloaded = makeStore(root: root)
        XCTAssertEqual(reloaded.layout, store.layout)
        XCTAssertEqual(reloaded.layout.elements.filter(\.latches).map(\.key), [.shift])
        XCTAssertEqual(reloaded.layout.arrangement, .custom)
    }

    func testNormalizationStoresOnlyToggleAndOnlyOnGameButtons() {
        var layout = IOSControlLayout.preset(for: .pokemonRelict, variant: .phoneLandscape,
                                             includeHostTurbo: true)
        for index in layout.elements.indices { layout.elements[index].buttonMode = .hold }
        if let index = layout.elements.firstIndex(where: { $0.key == .shift }) {
            layout.elements[index].buttonMode = .toggle
        }
        if let index = layout.elements.firstIndex(where: { $0.kind == .hostTurbo }) {
            layout.elements[index].buttonMode = .toggle
        }
        let normalized = layout.normalized()

        XCTAssertEqual(normalized.elements.compactMap(\.buttonMode), [.toggle])
        XCTAssertEqual(normalized.elements.filter(\.latches).map(\.key), [.shift])
        XCTAssertNil(IOSControlElement(kind: .button, label: "A", key: .a, center: .init(x: 0.5, y: 0.5),
                                       size: 58, buttonMode: .hold).buttonMode)
    }

    // MARK: Automatic layouts

    func testAutomaticLayoutKeepsToggleThroughSaveReloadAndNewPlans() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = makeStore(root: root, profile: .init(genericXP: .ruby18))
        store.applyAnalyzedPlan(plan)
        XCTAssertEqual(store.layout.arrangement, .automatic)
        var edited = store.layout
        let index = try XCTUnwrap(edited.elements.firstIndex { $0.key == .shift })
        let runID = edited.elements[index].id
        edited.elements[index].buttonMode = .toggle
        try store.save(edited)
        XCTAssertEqual(store.layout.arrangement, .automatic, "a mode moves nothing: FGplay keeps placing the buttons")

        // Reopening rebuilds the buttons from the plan; Correr keeps its mode.
        let reloaded = makeStore(root: root, profile: .init(genericXP: .ruby18))
        XCTAssertEqual(reloaded.layout.arrangement, .automatic)
        XCTAssertEqual(reloaded.layout.elements.filter(\.latches).map(\.id), [runID])

        // A new reading of the game keeps it, by id or, if renamed, by key.
        var newer = plan
        newer.buttons.removeLast()
        reloaded.applyAnalyzedPlan(newer)
        XCTAssertEqual(reloaded.layout.elements.filter(\.latches).map(\.key), [.shift])
        var renamed = newer
        renamed.buttons[2].id = "rgss:RUN"
        renamed.buttons[2].label = "Correr rápido"
        reloaded.applyAnalyzedPlan(renamed)
        let run = try XCTUnwrap(reloaded.layout.elements.first { $0.key == .shift })
        XCTAssertNotEqual(run.id, runID)
        XCTAssertEqual(run.label, "Correr rápido")
        XCTAssertTrue(run.latches)
        XCTAssertEqual(reloaded.layout.elements.filter(\.latches).count, 1)
    }

    func testBackToAutomaticPlacementKeepsToggledButtons() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = makeStore(root: root, profile: .init(genericXP: .ruby18))
        store.applyAnalyzedPlan(plan)
        var edited = store.layout
        let index = try XCTUnwrap(edited.elements.firstIndex { $0.key == .shift })
        edited.elements[index].buttonMode = .toggle
        edited.elements[index].center = .init(x: 0.4, y: 0.4)
        edited.arrangement = .custom
        try store.save(edited)

        try store.reset()
        XCTAssertEqual(store.layout.arrangement, .automatic)
        XCTAssertEqual(store.layout.elements.filter(\.latches).map(\.key), [.shift])
        XCTAssertEqual(makeStore(root: root, profile: .init(genericXP: .ruby18)).layout, store.layout)
    }

    // MARK: Pressing

    func testToggleButtonKeepsItsKeyDownUntilTheNextTap() {
        let router = IOSVirtualInputRouter()
        router.hapticsEnabled = false
        var events: [IOSKeyInputEvent] = []
        router.keyEventHandler = { events.append($0) }

        router.toggleLatch(key: .shift, sourceID: "run-latch")
        XCTAssertTrue(router.isLatched(sourceID: "run-latch"))
        XCTAssertEqual(router.pressedKeys, [.shift])
        router.toggleLatch(key: .shift, sourceID: "run-latch")
        XCTAssertFalse(router.isLatched(sourceID: "run-latch"))
        XCTAssertEqual(router.pressedKeys, [])
        XCTAssertEqual(events, [
            IOSKeyInputEvent(key: .shift, phase: .pressed),
            IOSKeyInputEvent(key: .shift, phase: .released),
        ])
    }

    func testRunningStaysOnWhileOtherFingersMoveAndConfirm() {
        let router = IOSVirtualInputRouter()
        router.hapticsEnabled = false
        var events: [IOSKeyInputEvent] = []
        router.keyEventHandler = { events.append($0) }

        router.toggleLatch(key: .shift, sourceID: "run-latch")
        router.setPressed(true, key: .up, sourceID: "pad-up")
        router.setPressed(true, key: .right, sourceID: "pad-right")
        router.setPressed(true, key: .returnKey, sourceID: "ok")
        XCTAssertEqual(router.pressedKeys, [.shift, .up, .right, .returnKey])
        router.setPressed(false, key: .returnKey, sourceID: "ok")
        router.setPressed(false, key: .right, sourceID: "pad-right")
        router.setPressed(false, key: .up, sourceID: "pad-up")
        XCTAssertEqual(router.pressedKeys, [.shift], "lifting the other fingers leaves Correr on")

        // A second Shift button held by a finger keeps Shift down after the
        // toggle goes off, and the toggle going on again sends no new press.
        router.setPressed(true, key: .shift, sourceID: "other-shift")
        router.toggleLatch(key: .shift, sourceID: "run-latch")
        XCTAssertEqual(router.pressedKeys, [.shift])
        router.toggleLatch(key: .shift, sourceID: "run-latch")
        router.setPressed(false, key: .shift, sourceID: "other-shift")
        XCTAssertEqual(router.pressedKeys, [.shift])
        router.toggleLatch(key: .shift, sourceID: "run-latch")
        XCTAssertEqual(router.pressedKeys, [])
        XCTAssertEqual(events.filter { $0.key == .shift }, [
            IOSKeyInputEvent(key: .shift, phase: .pressed),
            IOSKeyInputEvent(key: .shift, phase: .released),
        ])
    }

    func testLettingGoOfLatchesLeavesFingersAndReleaseAllClearsThem() {
        let router = IOSVirtualInputRouter()
        router.hapticsEnabled = false
        router.toggleLatch(key: .shift, sourceID: "run-latch")
        router.toggleLatch(key: .z, sourceID: "z-latch")
        router.setPressed(true, key: .left, sourceID: "pad-left")

        router.releaseLatchedKeys()
        XCTAssertEqual(router.pressedKeys, [.left])
        XCTAssertTrue(router.latchedKeys.isEmpty)

        router.toggleLatch(key: .shift, sourceID: "run-latch")
        router.releaseAll()
        XCTAssertEqual(router.pressedKeys, [])
        XCTAssertFalse(router.isLatched(sourceID: "run-latch"))
        router.toggleLatch(key: .shift, sourceID: "run-latch")
        XCTAssertEqual(router.pressedKeys, [.shift], "after a reset the next tap switches it on again")

        router.releaseAll(sourceID: "run-latch")
        XCTAssertEqual(router.pressedKeys, [])
        XCTAssertFalse(router.isLatched(sourceID: "run-latch"))
    }

    func testEveryPauseLetsGoOfLatchedKeys() {
        let lifecycle = IOSPlatformLifecycleController(managesAudioSession: false, requestsOrientationChanges: false)
        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.inputRouter.toggleLatch(key: .shift, sourceID: "run-latch")
        lifecycle.handleApplicationState(.inactive)
        XCTAssertTrue(lifecycle.inputRouter.pressedKeys.isEmpty)
        XCTAssertFalse(lifecycle.inputRouter.isLatched(sourceID: "run-latch"))

        lifecycle.inputRouter.toggleLatch(key: .shift, sourceID: "run-latch")
        lifecycle.handleApplicationState(.background)
        XCTAssertTrue(lifecycle.inputRouter.pressedKeys.isEmpty)

        lifecycle.inputRouter.toggleLatch(key: .shift, sourceID: "run-latch")
        lifecycle.endGameplay()
        XCTAssertTrue(lifecycle.inputRouter.pressedKeys.isEmpty)
    }

    func testConnectingAControllerLetsGoOfLatchedKeys() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let notifications = NotificationCenter()
        let router = IOSVirtualInputRouter()
        router.hapticsEnabled = false
        let manager = IOSGameControllerManager(
            gameID: UUID(), engine: .rgssXP, storageRootURL: root,
            controllersProvider: { [] }, applicationIsActiveProvider: { true },
            notificationCenter: notifications
        )
        defer { manager.stop(); manager.detach() }
        manager.attach(to: router)
        router.toggleLatch(key: .shift, sourceID: "run-latch")
        router.setPressed(true, key: .up, sourceID: "pad-up")

        let released = expectation(description: "latch released")
        let observation = router.$latchedKeys.dropFirst().sink { if $0.isEmpty { released.fulfill() } }
        notifications.post(name: .GCControllerDidConnect, object: nil)
        wait(for: [released], timeout: 2)
        observation.cancel()
        XCTAssertEqual(router.pressedKeys, [.up])
    }

    // MARK: Helpers

    private func makeStore(root: URL, profile: GameRuntimeRecipe = .pokemonRelict) -> IOSControlLayoutStore {
        IOSControlLayoutStore(gameID: UUID(), profile: profile, variant: .phoneLandscape, rootURL: root)
    }

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplay-ButtonMode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func layoutURL(root: URL) -> URL {
        root.appendingPathComponent("\(IOSControlLayoutVariant.phoneLandscape.rawValue).json")
    }
}
