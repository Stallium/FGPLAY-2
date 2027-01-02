import Foundation
import GameController
import IOSRuntimeKit
import PlayerCore
import UIKit
import XCTest

@MainActor
final class IOSPresentationAndPerformanceTests: XCTestCase {
    func testSticklessPhysicalGamepadPreservesButtonAndTriggerIdentities() throws {
        let inputs: [(String, ControllerInputSource)] = [
            (GCInputButtonA, .button(index: 0)),
            (GCInputButtonB, .button(index: 1)),
            (GCInputButtonX, .button(index: 2)),
            (GCInputButtonY, .button(index: 3)),
            (GCInputButtonOptions, .button(index: 4)),
            (GCInputButtonMenu, .button(index: 6)),
            (GCInputLeftShoulder, .button(index: 9)),
            (GCInputRightShoulder, .button(index: 10)),
            (GCInputLeftTrigger, .axis(index: 4, direction: .positive,
                                       deadZone: 0.2, threshold: 0.5, inverted: false)),
            (GCInputRightTrigger, IOSGameControllerManager.defaultFastForwardSource)
        ]
        var buttons = Dictionary(uniqueKeysWithValues: inputs.map { ($0.0, Float(0)) })
        for (name, source) in inputs {
            buttons[name] = 1
            let pressed = try XCTUnwrap(IOSGameControllerManager.nonExtendedGamepadValues(
                buttonValue: { buttons[$0] },
                directionPad: (false, false, false, false)
            ))
            XCTAssertEqual(pressed.filter { $0.value >= 0.5 }.map(\.key), [source], name)
            buttons[name] = 0
            let released = try XCTUnwrap(IOSGameControllerManager.nonExtendedGamepadValues(
                buttonValue: { buttons[$0] },
                directionPad: (false, false, false, false)
            ))
            XCTAssertTrue(released.values.allSatisfy { $0 == 0 }, name)
            XCTAssertNil(released[.button(index: 7)])
        }

        let diagonal = try XCTUnwrap(IOSGameControllerManager.nonExtendedGamepadValues(
            buttonValue: { buttons[$0] },
            directionPad: (true, false, true, false)
        ))
        XCTAssertEqual(diagonal[.hat(index: 0, direction: .negative)], 1)
        XCTAssertEqual(diagonal[.hat(index: 1, direction: .negative)], 1)
        XCTAssertEqual(diagonal[.hat(index: 0, direction: .positive)], 0)
        XCTAssertEqual(diagonal[.hat(index: 1, direction: .positive)], 0)
    }

    func testMicroOnlyRemoteDoesNotUsePhysicalGamepadFallback() {
        let buttons: [String: Float] = [
            GCInputButtonA: 1, GCInputButtonX: 0, GCInputButtonMenu: 0
        ]
        XCTAssertNil(IOSGameControllerManager.nonExtendedGamepadValues(
            buttonValue: { buttons[$0] },
            directionPad: (false, false, false, false)
        ))
        XCTAssertNil(IOSGameControllerManager.nonExtendedGamepadValues(
            buttonValue: { _ in 0 },
            directionPad: nil
        ))
    }

    func testControllerPollingSleepsWithoutDeviceAndWakesOnConnect()
        async throws {
        let harness = try ControllerPollingHarness()
        defer { harness.cleanUp() }
        harness.manager.attach(to: harness.router)
        XCTAssertFalse(harness.manager.isPollingControllers)
        await Task.yield()
        XCTAssertEqual(harness.samples, 0)

        let pressed = expectation(description: "connected controller starts polling")
        harness.onKey = { event in
            if event.key == .right, event.phase == .pressed { pressed.fulfill() }
        }
        harness.physicalValues[ControllerPollingHarness.rightAxis] = 0.9
        harness.connect()
        await fulfillment(of: [pressed], timeout: 1)
        XCTAssertTrue(harness.manager.isPollingControllers)
        XCTAssertTrue(harness.router.pressedKeys.contains(.right))

        let released = expectation(description: "disconnect releases held axis")
        harness.onKey = { event in
            if event.key == .right, event.phase == .released { released.fulfill() }
        }
        harness.disconnect()
        await fulfillment(of: [released], timeout: 1)
        XCTAssertFalse(harness.manager.isPollingControllers)
        XCTAssertTrue(harness.router.pressedKeys.isEmpty)
        let disconnectedSamples = harness.samples
        await Task.yield()
        XCTAssertEqual(harness.samples, disconnectedSamples)

        let reconnected = expectation(description: "connection wakes stopped polling")
        harness.onKey = { event in
            if event.key == .right, event.phase == .pressed { reconnected.fulfill() }
        }
        harness.connect()
        await fulfillment(of: [reconnected], timeout: 1)
        XCTAssertTrue(harness.manager.isPollingControllers)
    }

    func testControllerBackgroundNeutralizesHeldInputAndHostRequiresNewPress()
        async throws {
        let harness = try ControllerPollingHarness()
        defer { harness.cleanUp() }
        harness.physicalValues = [
            ControllerPollingHarness.rightAxis: 0.9,
            .button(index: 8): 1
        ]
        harness.devices = [harness.controller]
        let sampledTwice = expectation(description: "held input is sampled repeatedly")
        harness.onSample = {
            if harness.samples == 2 {
                harness.onSample = nil
                sampledTwice.fulfill()
            }
        }
        harness.manager.attach(to: harness.router)
        await fulfillment(of: [sampledTwice], timeout: 1)
        XCTAssertEqual(harness.keyEvents.filter { $0.phase == .pressed }.count, 1)
        XCTAssertEqual(harness.hostPhases, [.pressed])

        let neutral = expectation(description: "background releases game axis")
        let cancelled = expectation(description: "background cancels host action")
        harness.onKey = { event in
            if event.key == .right, event.phase == .released { neutral.fulfill() }
        }
        harness.onHostPhase = { if $0 == .cancelled { cancelled.fulfill() } }
        harness.isActive = false
        harness.notifications.post(name: UIApplication.willResignActiveNotification, object: nil)
        await fulfillment(of: [neutral, cancelled], timeout: 1)
        XCTAssertFalse(harness.manager.isPollingControllers)
        XCTAssertTrue(harness.router.pressedKeys.isEmpty)
        let backgroundSamples = harness.samples
        await Task.yield()
        XCTAssertEqual(harness.samples, backgroundSamples)

        let resumedAxis = expectation(description: "held movement resumes after foreground")
        harness.onKey = { event in
            if event.key == .right, event.phase == .pressed { resumedAxis.fulfill() }
        }
        harness.isActive = true
        harness.notifications.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await fulfillment(of: [resumedAxis], timeout: 1)
        XCTAssertTrue(harness.manager.isPollingControllers)
        XCTAssertEqual(harness.hostPhases, [.pressed, .cancelled], "Held host button must not reactivate fast-forward on return.")

        let hostNeutralSample = expectation(description: "host button returns to neutral")
        harness.physicalValues[.button(index: 8)] = 0
        harness.onSample = {
            harness.onSample = nil
            hostNeutralSample.fulfill()
        }
        await fulfillment(of: [hostNeutralSample], timeout: 1)
        let newHostPress = expectation(description: "new host press is admitted")
        harness.onHostPhase = { if $0 == .pressed { newHostPress.fulfill() } }
        harness.physicalValues[.button(index: 8)] = 1
        await fulfillment(of: [newHostPress], timeout: 1)
        XCTAssertEqual(harness.hostPhases, [.pressed, .cancelled, .pressed])
        XCTAssertTrue(harness.router.pressedKeys.contains(.right))
    }

    func testOnlyAChosenControllerTakesThePlaceOfTheTouchControls() async throws {
        let harness = try ControllerPollingHarness()
        defer { harness.cleanUp() }
        let manager = harness.manager!
        XCTAssertFalse(manager.hasControllerInUse)
        harness.devices = [harness.controller]
        manager.attach(to: harness.router)
        XCTAssertTrue(manager.hasControllerInUse)

        manager.selectDevice(runtimeID: nil)
        XCTAssertEqual(manager.devices.count, 1)
        XCTAssertFalse(manager.hasControllerInUse, "Con «Ninguno», el mando no juega: hacen falta los controles táctiles.")

        manager.selectDevice(runtimeID: manager.devices.first?.id)
        XCTAssertTrue(manager.hasControllerInUse)
    }

    func testAnotherConnectedControllerDoesNotHideTheTouchControls() async throws {
        let harness = try ControllerPollingHarness(rememberedDeviceGUID: "unplugged-pad")
        defer { harness.cleanUp() }
        let manager = harness.manager!
        harness.devices = [harness.controller]
        manager.attach(to: harness.router)
        XCTAssertEqual(manager.devices.count, 1)
        XCTAssertFalse(manager.isPollingControllers)
        XCTAssertFalse(manager.hasControllerInUse)
    }

    func testStoppedControllerManagerIgnoresNotificationsUntilExplicitAttach()
        async throws {
        let harness = try ControllerPollingHarness()
        defer { harness.cleanUp() }
        harness.physicalValues[ControllerPollingHarness.rightAxis] = 0.9
        harness.devices = [harness.controller]
        let pressed = expectation(description: "initial input arrives")
        harness.onKey = { event in
            if event.phase == .pressed { pressed.fulfill() }
        }
        harness.manager.attach(to: harness.router)
        await fulfillment(of: [pressed], timeout: 1)
        harness.manager.stop()
        XCTAssertFalse(harness.manager.isPollingControllers)
        XCTAssertTrue(harness.router.pressedKeys.isEmpty)
        let stoppedSamples = harness.samples
        harness.notifications.post(name: .GCControllerDidConnect, object: harness.controller)
        harness.notifications.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await Task.yield()
        XCTAssertFalse(harness.manager.isPollingControllers)
        XCTAssertEqual(harness.samples, stoppedSamples)

        let reattached = expectation(description: "explicit attach re-arms input")
        harness.onKey = { event in
            if event.phase == .pressed { reattached.fulfill() }
        }
        harness.manager.attach(to: harness.router)
        await fulfillment(of: [reattached], timeout: 1)
        XCTAssertTrue(harness.manager.isPollingControllers)
        harness.manager.detach()
        XCTAssertFalse(harness.manager.isPollingControllers)
        XCTAssertTrue(harness.router.pressedKeys.isEmpty)
    }

    /// The engine owns the whole-pixel scale: the app hands it the same area as
    /// «Ajustar» and says how to use it. Two owners shrank the image twice, or
    /// not at all where the engine draws the full screen (iPad, portrait).
    func testPixelExactModeLeavesTheScaleToTheEngine() {
        let container = CGSize(width: 874, height: 402)
        let game = CGSize(width: 640, height: 480)
        let fit = IOSGameViewportGeometry.calculate(
            container: container, logicalGameSize: game, mode: .fit, verticalFraming: .center)
        let exact = IOSGameViewportGeometry.calculate(
            container: container, logicalGameSize: game, mode: .integer, verticalFraming: .center)
        XCTAssertEqual(exact.scaledSize, fit.scaledSize)

        XCTAssertEqual(IOSGameDisplayMode.fill.screenFit, .fill)
        XCTAssertEqual(IOSGameDisplayMode.fit.screenFit, .fit)
        XCTAssertEqual(IOSGameDisplayMode.integer.screenFit, .wholePixels)

        XCTAssertEqual(IOSGameDisplayMode.available(isPad: true, isLandscape: true), [.fit, .integer])
        XCTAssertEqual(IOSGameDisplayMode.available(isPad: false, isLandscape: true), [.fit, .fill, .integer])
    }

    func testFitAndFillPreserveAspectRatioAndApplyVerticalFraming() {
        let container = CGSize(width: 844, height: 390)
        let game = CGSize(width: 640, height: 480)

        let fit = IOSGameViewportGeometry.calculate(
            container: container,
            logicalGameSize: game,
            mode: .fit,
            verticalFraming: .center
        )
        XCTAssertEqual(fit.scale, 0.8125, accuracy: 0.000_001)
        XCTAssertEqual(fit.scaledSize.width, 520, accuracy: 0.000_001)
        XCTAssertEqual(fit.scaledSize.height, 390, accuracy: 0.000_001)
        XCTAssertEqual(fit.scaledSize.width / fit.scaledSize.height, 4.0 / 3.0, accuracy: 0.000_001)

        let fillTop = IOSGameViewportGeometry.calculate(
            container: container,
            logicalGameSize: game,
            mode: .fill,
            verticalFraming: .top
        )
        let fillCenter = IOSGameViewportGeometry.calculate(
            container: container,
            logicalGameSize: game,
            mode: .fill,
            verticalFraming: .center
        )
        let fillBottom = IOSGameViewportGeometry.calculate(
            container: container,
            logicalGameSize: game,
            mode: .fill,
            verticalFraming: .bottom
        )
        XCTAssertEqual(fillCenter.scaledSize.width, container.width, accuracy: 0.000_001)
        XCTAssertEqual(fillCenter.scaledSize.width / fillCenter.scaledSize.height, 4.0 / 3.0, accuracy: 0.000_001)
        XCTAssertGreaterThan(fillCenter.scaledSize.height, container.height)
        XCTAssertEqual(fillTop.offset.height, -fillBottom.offset.height, accuracy: 0.000_001)
        XCTAssertGreaterThan(fillTop.offset.height, 0)
        XCTAssertEqual(fillCenter.offset.height, 0, accuracy: 0.000_001)
    }

    func testPresentationPreferencesPersistPerVariantAndIPadForcesFit() throws {
        let root = temporaryDirectory(named: "Presentation")
        defer { try? FileManager.default.removeItem(at: root) }
        let gameID = UUID()
        let phoneStore = IOSGamePresentationPreferencesStore(
            gameID: gameID,
            variant: .phoneLandscape,
            rootURL: root
        )
        try phoneStore.update(displayMode: .fill, verticalFraming: .bottom)

        let relaunchedPhoneStore = IOSGamePresentationPreferencesStore(
            gameID: gameID,
            variant: .phoneLandscape,
            rootURL: root
        )
        XCTAssertEqual(relaunchedPhoneStore.preferences.displayMode, .fill)
        XCTAssertEqual(relaunchedPhoneStore.preferences.verticalFraming, .bottom)
        XCTAssertEqual(relaunchedPhoneStore.effectiveDisplayMode, .fill)

        relaunchedPhoneStore.switchVariant(to: .phonePortrait)
        XCTAssertEqual(relaunchedPhoneStore.preferences, .default)
        try relaunchedPhoneStore.update(displayMode: .fill)
        XCTAssertEqual(relaunchedPhoneStore.preferences.displayMode, .fill)
        XCTAssertEqual(relaunchedPhoneStore.effectiveDisplayMode, .fit)
        relaunchedPhoneStore.switchVariant(to: .padLandscape)
        try relaunchedPhoneStore.update(displayMode: .fill)
        XCTAssertEqual(relaunchedPhoneStore.preferences.displayMode, .fill)
        XCTAssertEqual(relaunchedPhoneStore.effectiveDisplayMode, .fit)
    }

    func testIPadKeepsNativeSurfaceFullContainerToAvoidDoubleLetterboxing() {
        let container = CGSize(width: 1_800, height: 1_200)
        let viewport = IOSGameViewportGeometry.calculate(
            container: container,
            logicalGameSize: CGSize(width: 512, height: 384),
            mode: .fit,
            verticalFraming: .center
        )

        let pad = IOSGameSurfacePlacement.calculate(
            container: container,
            viewport: viewport,
            variant: .padLandscape
        )
        XCTAssertEqual(pad.size, container)
        XCTAssertEqual(pad.offset, .zero)

        let phone = IOSGameSurfacePlacement.calculate(
            container: container,
            viewport: viewport,
            variant: .phoneLandscape
        )
        XCTAssertEqual(phone.size, viewport.scaledSize)
        XCTAssertEqual(phone.offset, viewport.offset)

        // Gutters of different widths move the image on a landscape iPhone
        // only; the iPad renderer places it itself.
        let shiftedPhone = IOSGameSurfacePlacement.calculate(
            container: container, viewport: viewport, variant: .phoneLandscape, horizontalShift: 21)
        XCTAssertEqual(shiftedPhone.offset.width, viewport.offset.width + 21)
        let shiftedPad = IOSGameSurfacePlacement.calculate(
            container: container, viewport: viewport, variant: .padLandscape, horizontalShift: 21)
        XCTAssertEqual(shiftedPad.offset, .zero)

        let phonePortrait = IOSGameSurfacePlacement.calculate(
            container: CGSize(width: 390, height: 844),
            viewport: IOSGameViewportGeometry.calculate(
                container: CGSize(width: 390, height: 844),
                logicalGameSize: CGSize(width: 512, height: 384),
                mode: .fit,
                verticalFraming: .center
            ),
            variant: .phonePortrait
        )
        XCTAssertEqual(phonePortrait.size, CGSize(width: 390, height: 844))
        XCTAssertEqual(phonePortrait.offset, .zero)
    }

    func testDirectTouchPreferenceIsOptInPerGameAndFailsClosed() throws {
        let root = temporaryDirectory(named: "DirectTouch")
        defer { try? FileManager.default.removeItem(at: root) }
        let gameID = UUID()
        let store = IOSDirectTouchPreferencesStore(
            gameID: gameID,
            rootURL: root
        )
        XCTAssertFalse(store.preferences.isEnabled)
        XCTAssertTrue(store.isPersistenceVerified)
        try store.setEnabled(true)
        XCTAssertTrue(store.isPersistenceVerified)

        let relaunched = IOSDirectTouchPreferencesStore(
            gameID: gameID,
            rootURL: root
        )
        XCTAssertTrue(relaunched.preferences.isEnabled)
        XCTAssertTrue(relaunched.isPersistenceVerified)

        let fileURL = root.appendingPathComponent("direct-touch.json")
        try Data("""
        {
          "isEnabled" : false,
          "schemaVersion" : 1
        }
        """.utf8).write(to: fileURL, options: .atomic)
        try store.setEnabled(true)
        XCTAssertTrue(
            IOSDirectTouchPreferencesStore(
                gameID: gameID,
                rootURL: root
            ).preferences.isEnabled,
            "Un ON ya visible debe reparar y releer el archivo durable, no salir por un no-op en memoria."
        )

        try Data("{broken".utf8).write(to: fileURL, options: .atomic)
        let corrupted = IOSDirectTouchPreferencesStore(
            gameID: gameID,
            rootURL: root
        )
        XCTAssertFalse(corrupted.preferences.isEnabled)
        XCTAssertFalse(corrupted.isPersistenceVerified)
        XCTAssertNotNil(corrupted.lastErrorMessage)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: fileURL.appendingPathExtension("corrupt").path
            )
        )
    }

    func testGameMakerGamesTakeTheFingerUntilThePlayerSaysOtherwise() throws {
        let root = temporaryDirectory(named: "DirectTouchGameMaker")
        defer { try? FileManager.default.removeItem(at: root) }
        let gameID = UUID()
        func open() -> IOSDirectTouchPreferencesStore {
            IOSDirectTouchPreferencesStore(gameID: gameID, enabledByDefault: true, rootURL: root)
        }
        let store = open()
        XCTAssertTrue(store.preferences.isEnabled)
        try store.setEnabled(false)
        XCTAssertFalse(open().preferences.isEnabled, "La elección se guarda por juego.")
        try store.reset()
        XCTAssertTrue(open().preferences.isEnabled)
    }

    func testFrameRateComesFromTheGameCounterAndStandsWhilePaused() {
        var meter = IOSFrameRateMeter()
        meter.read(serial: 100, isRunning: true, elapsed: 0)
        XCTAssertNil(meter.framesPerSecond, "Con una sola lectura aún no se sabe.")
        meter.read(serial: 130, isRunning: true, elapsed: 1)
        XCTAssertEqual(meter.framesPerSecond, 30)
        meter.read(serial: 130, isRunning: false, elapsed: 1)
        XCTAssertEqual(meter.framesPerSecond, 30, "En pausa no baja a cero.")
        meter.read(serial: 131, isRunning: true, elapsed: 1)
        XCTAssertEqual(meter.framesPerSecond, 30, "El tiempo en pausa no cuenta.")
        meter.read(serial: 191, isRunning: true, elapsed: 1)
        XCTAssertEqual(meter.framesPerSecond, 60)
        meter.read(serial: 5, isRunning: true, elapsed: 1)
        XCTAssertEqual(meter.framesPerSecond, 60, "Un juego reabierto empieza su cuenta de nuevo.")
        meter.read(serial: 35, isRunning: true, elapsed: 0.5)
        XCTAssertEqual(meter.framesPerSecond, 60)
    }

    func testIPadStartsWithControlsOverTheImageAndIPhoneBesideIt() throws {
        let root = temporaryDirectory(named: "PresentationDefaults")
        defer { try? FileManager.default.removeItem(at: root) }
        let gameID = UUID()
        for variant in IOSControlLayoutVariant.allCases {
            let store = IOSGamePresentationPreferencesStore(gameID: gameID, variant: variant, rootURL: root)
            XCTAssertEqual(store.preferences.keepsControlsBesideGame, !variant.isPad, variant.rawValue)
        }
        let pad = IOSGamePresentationPreferencesStore(gameID: gameID, variant: .padLandscape, rootURL: root)
        try pad.update(keepsControlsBesideGame: true)
        let relaunched = IOSGamePresentationPreferencesStore(gameID: gameID, variant: .padLandscape, rootURL: root)
        XCTAssertTrue(relaunched.preferences.keepsControlsBesideGame, "a choice the player made is kept")
        try relaunched.reset()
        XCTAssertFalse(relaunched.preferences.keepsControlsBesideGame)
    }

    func testDamagedPresentationFileFallsBackWithoutDeletingIt() throws {
        let root = temporaryDirectory(named: "PresentationCorrupt")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fileURL = root.appendingPathComponent("phoneLandscape.json")
        let damaged = Data("{not-json".utf8)
        try damaged.write(to: fileURL)

        let store = IOSGamePresentationPreferencesStore(
            gameID: UUID(),
            variant: .phoneLandscape,
            rootURL: root
        )
        XCTAssertEqual(store.preferences, .default)
        XCTAssertNotNil(store.lastErrorMessage)
        XCTAssertEqual(try Data(contentsOf: fileURL), damaged)
    }

    func testAdvancedHUDSettingsAreAtomicAndClampOpacity() throws {
        let root = temporaryDirectory(named: "AdvancedHUD")
        defer { try? FileManager.default.removeItem(at: root) }
        let gameID = UUID()
        let store = IOSPerformanceHUDSettingsStore(gameID: gameID, rootURL: root)
        var settings = IOSPerformanceHUDSettings.default
        settings.isEnabled = true
        settings.mode = .detailed
        settings.interval = .halfSecond
        settings.opacity = 2
        settings.showsViewportBounds = true
        try store.save(settings)

        let relaunched = IOSPerformanceHUDSettingsStore(gameID: gameID, rootURL: root)
        XCTAssertTrue(relaunched.settings.isEnabled)
        XCTAssertEqual(relaunched.settings.mode, .detailed)
        XCTAssertEqual(relaunched.settings.interval, .halfSecond)
        XCTAssertEqual(relaunched.settings.opacity, 1)
        XCTAssertTrue(relaunched.settings.showsViewportBounds)
    }

    private func temporaryDirectory(named name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-\(name)-\(UUID().uuidString)",
            isDirectory: true
        )
    }
}

@MainActor
private final class ControllerPollingHarness {
    static let rightAxis = ControllerInputSource.axis(
        index: 0, direction: .positive, deadZone: 0.2,
        threshold: 0.5, inverted: false
    )
    let controller = GCController.withExtendedGamepad()
    let notifications = NotificationCenter()
    let router = IOSVirtualInputRouter()
    let rootURL = FileManager.default.temporaryDirectory.appendingPathComponent(
        "RPGMR-ControllerPolling-\(UUID().uuidString)", isDirectory: true
    )
    var manager: IOSGameControllerManager!
    var devices: [GCController] = []
    var isActive = true
    var samples = 0
    var physicalValues: [ControllerInputSource: Double] = [:]
    var keyEvents: [IOSKeyInputEvent] = []
    var hostPhases: [IOSControllerHostActionPhase] = []
    var onSample: (() -> Void)?
    var onKey: ((IOSKeyInputEvent) -> Void)?
    var onHostPhase: ((IOSControllerHostActionPhase) -> Void)?

    init(rememberedDeviceGUID: String? = nil) throws {
        let gameID = UUID()
        var profile = ControllerProfile.default(for: .rgssXP)
        profile.selectedDeviceGUID = rememberedDeviceGUID
        profile.baseHostBindings = [ControllerHostBinding(
            action: .appTurbo, sources: [.button(index: 8)]
        )]
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try JSONEncoder().encode(profile).write(to: rootURL.appendingPathComponent(
            "\(gameID.uuidString.lowercased()).json"
        ))
        router.hapticsEnabled = false
        router.keyEventHandler = { [weak self] event in
            self?.keyEvents.append(event)
            self?.onKey?(event)
        }
        manager = IOSGameControllerManager(
            gameID: gameID,
            engine: .rgssXP,
            storageRootURL: rootURL,
            controllersProvider: { [weak self] in self?.devices ?? [] },
            applicationIsActiveProvider: { [weak self] in self?.isActive ?? false },
            physicalValuesProvider: { [weak self] _ in
                guard let self else { return [:] }
                samples += 1
                onSample?()
                return physicalValues
            },
            notificationCenter: notifications
        )
        manager.onHostActionChanged = { [weak self] action, phase in
            guard action == .appTurbo else { return }
            self?.hostPhases.append(phase)
            self?.onHostPhase?(phase)
        }
    }

    func connect() {
        devices = [controller]
        notifications.post(name: .GCControllerDidConnect, object: controller)
    }

    func disconnect() {
        devices = []
        notifications.post(name: .GCControllerDidDisconnect, object: controller)
    }

    func cleanUp() {
        onSample = nil
        onKey = nil
        onHostPhase = nil
        manager.stop()
        manager.detach()
        try? FileManager.default.removeItem(at: rootURL)
    }
}
