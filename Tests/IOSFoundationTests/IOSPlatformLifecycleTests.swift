import Foundation
@testable import IOSRuntimeKit
import XCTest

@MainActor
final class IOSPlatformLifecycleTests: XCTestCase {
    func testOrientationPolicyUsesExplicitPhoneAndPadMasks() {
        XCTAssertEqual(
            IOSGameOrientationPolicy.gameplayOrientations(
                for: .preferLandscape,
                idiom: .phone
            ),
            .landscape
        )
        XCTAssertEqual(
            IOSGameOrientationPolicy.gameplayOrientations(
                for: .preferLandscape,
                idiom: .pad
            ),
            .landscape
        )
        XCTAssertEqual(
            IOSGameOrientationPolicy.gameplayOrientations(
                for: .preferPortrait,
                idiom: .phone
            ),
            .portrait
        )
        XCTAssertEqual(
            IOSGameOrientationPolicy.gameplayOrientations(
                for: .preferPortrait,
                idiom: .pad
            ),
            [.portrait, .portraitUpsideDown]
        )
        XCTAssertEqual(
            IOSGameOrientationPolicy.gameplayOrientations(
                for: .followDevice,
                idiom: .phone
            ),
            .allButUpsideDown
        )
        XCTAssertEqual(
            IOSGameOrientationPolicy.gameplayOrientations(
                for: .followDevice,
                idiom: .pad
            ),
            .all
        )
    }

    func testOrientationPreferenceStorePersistsIndependentlyPerGame() throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-OrientationStore-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: workspace) }
        let fileURL = workspace.appendingPathComponent("preferences.json")
        let firstGameID = UUID()
        let secondGameID = UUID()
        let store = IOSGameOrientationPreferenceStore(fileURL: fileURL)

        XCTAssertEqual(store.preference(for: firstGameID), .preferLandscape)
        XCTAssertEqual(store.preference(for: secondGameID), .preferLandscape)

        try store.setPreference(.preferPortrait, for: firstGameID)
        try store.setPreference(.followDevice, for: secondGameID)

        let relaunchedStore = IOSGameOrientationPreferenceStore(fileURL: fileURL)
        XCTAssertEqual(relaunchedStore.preference(for: firstGameID), .preferPortrait)
        XCTAssertEqual(relaunchedStore.preference(for: secondGameID), .followDevice)
        XCTAssertEqual(
            relaunchedStore.preferencesSnapshot(),
            [
                firstGameID: .preferPortrait,
                secondGameID: .followDevice,
            ]
        )

        try relaunchedStore.removePreference(for: firstGameID)
        XCTAssertEqual(relaunchedStore.preference(for: firstGameID), .preferLandscape)
        XCTAssertEqual(relaunchedStore.preference(for: secondGameID), .followDevice)
    }

    func testOrientationPreferenceStorePreservesCorruptionAndFailsClosed() throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-OrientationCorruption-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: workspace) }
        try FileManager.default.createDirectory(
            at: workspace,
            withIntermediateDirectories: true
        )
        let fileURL = workspace.appendingPathComponent("preferences.json")
        let corruptData = Data(
            #"{"schemaVersion":1,"games":{"not-a-uuid":"preferPortrait"}}"#.utf8
        )
        try corruptData.write(to: fileURL, options: .atomic)
        let store = IOSGameOrientationPreferenceStore(fileURL: fileURL)

        XCTAssertEqual(store.preference(for: UUID()), .preferLandscape)
        XCTAssertEqual(store.preference(for: UUID()), .preferLandscape)

        let backupURLs = try FileManager.default.contentsOfDirectory(
            at: workspace,
            includingPropertiesForKeys: nil
        ).filter {
            $0.lastPathComponent.hasPrefix("preferences.json.corrupt-")
                && $0.pathExtension == "bak"
        }
        XCTAssertEqual(backupURLs.count, 1)
        let backupURL = try XCTUnwrap(backupURLs.first)
        XCTAssertEqual(try Data(contentsOf: backupURL), corruptData)
    }

    func testOrientationControllerAppliesPersistedGameplayPreferenceAndRestoresLibraryMask() throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(
            "RPGMR-OrientationController-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: workspace) }
        let store = IOSGameOrientationPreferenceStore(
            fileURL: workspace.appendingPathComponent("preferences.json")
        )
        let gameID = UUID()
        try store.setPreference(.preferPortrait, for: gameID)
        let controller = IOSOrientationController(
            requestsGeometryUpdates: false,
            userInterfaceIdiomProvider: { .phone }
        )

        XCTAssertEqual(controller.gameplayPreference, .preferLandscape)
        XCTAssertEqual(controller.requestedOrientations, .allButUpsideDown)

        controller.enterGameplay(gameID: gameID, preferenceStore: store)
        XCTAssertEqual(controller.gameplayPreference, .preferPortrait)
        XCTAssertEqual(controller.requestedOrientations, .portrait)

        controller.applyGameplayPreference(.followDevice)
        XCTAssertEqual(controller.gameplayPreference, .followDevice)
        XCTAssertEqual(controller.requestedOrientations, .allButUpsideDown)

        controller.leaveGameplay()
        XCTAssertEqual(controller.requestedOrientations, .allButUpsideDown)
    }

    func testOrientationControllerKeepsAValidMaskWhenGeometryIsRejected() {
        var rejectRequest: (@MainActor (String) -> Void)?
        let controller = IOSOrientationController(
            requestsGeometryUpdates: true,
            userInterfaceIdiomProvider: { .phone },
            automaticRetryDelays: [],
            geometryRequestPerformer: { orientations, rejection in
                XCTAssertEqual(orientations, .portrait)
                rejectRequest = rejection
                return true
            }
        )

        XCTAssertEqual(controller.requestedOrientations, .allButUpsideDown)
        controller.applyGameplayPreference(.preferPortrait)
        XCTAssertEqual(controller.gameplayPreference, .preferPortrait)
        XCTAssertEqual(controller.requestedOrientations, .portrait)

        rejectRequest?("La geometría está restringida por Split View.")

        // With no concrete scene orientation available, the controller keeps
        // the broad last-known mask. The desired preference remains pending.
        XCTAssertEqual(controller.gameplayPreference, .preferPortrait)
        XCTAssertEqual(controller.requestedOrientations, .allButUpsideDown)
        XCTAssertEqual(
            controller.lastErrorDescription,
            "La geometría está restringida por Split View."
        )
    }

    func testOrientationRollbackNeverRestoresAnotherPendingRequest() {
        var rejections: [(@MainActor (String) -> Void)] = []
        var requestedMasks: [UIInterfaceOrientationMask] = []
        let controller = IOSOrientationController(
            requestsGeometryUpdates: true,
            userInterfaceIdiomProvider: { .phone },
            automaticRetryDelays: [],
            geometryRequestPerformer: { orientations, rejection in
                requestedMasks.append(orientations)
                rejections.append(rejection)
                return true
            }
        )

        controller.applyGameplayPreference(.preferPortrait)
        controller.applyGameplayPreference(.preferLandscape)
        XCTAssertEqual(requestedMasks, [.portrait, .landscape])
        XCTAssertEqual(controller.requestedOrientations, .landscape)

        // A's late failure is stale and must not mutate B.
        rejections[0]("rechazo A fuera de orden")
        XCTAssertEqual(controller.requestedOrientations, .landscape)
        XCTAssertNil(controller.lastErrorDescription)

        // B rolls back to the last coherent geometry, never to pending A.
        rejections[1]("rechazo B")
        XCTAssertEqual(controller.requestedOrientations, .allButUpsideDown)
        XCTAssertEqual(controller.lastErrorDescription, "rechazo B")

        controller.retryPendingGeometryRequestIfNeeded()
        XCTAssertEqual(requestedMasks, [.portrait, .landscape, .landscape])
        XCTAssertEqual(controller.requestedOrientations, .landscape)
        XCTAssertNil(controller.lastErrorDescription)
    }

    func testOrientationRejectionNeverDropsTheDesiredDirectionFromTheRootMask() {
        var rejectRequest: (@MainActor (String) -> Void)?
        var requestedMasks: [UIInterfaceOrientationMask] = []
        let controller = IOSOrientationController(
            requestsGeometryUpdates: true,
            userInterfaceIdiomProvider: { .phone },
            interfaceOrientationProvider: { .landscapeLeft },
            automaticRetryDelays: [],
            geometryRequestPerformer: { orientations, rejection in
                requestedMasks.append(orientations)
                rejectRequest = rejection
                return true
            }
        )

        controller.applyGameplayPreference(.preferPortrait)
        rejectRequest?("La presentación todavía se está cerrando.")

        XCTAssertEqual(requestedMasks, [.portrait])
        XCTAssertEqual(
            controller.requestedOrientations,
            [.portrait, .landscapeLeft]
        )
        XCTAssertTrue(controller.requestedOrientations.contains(.portrait))
        XCTAssertTrue(
            controller.requestedOrientations.contains(.landscapeLeft)
        )

        controller.retryPendingGeometryRequestIfNeeded()
        XCTAssertEqual(requestedMasks, [.portrait, .portrait])
        XCTAssertEqual(controller.requestedOrientations, .portrait)
        XCTAssertNil(controller.lastErrorDescription)
    }

    func testTransientOrientationRejectionRetriesWithoutUserInteraction() async {
        let retried = expectation(
            description: "La orientación se reintenta automáticamente"
        )
        var attemptCount = 0
        let controller = IOSOrientationController(
            requestsGeometryUpdates: true,
            userInterfaceIdiomProvider: { .phone },
            interfaceOrientationProvider: { .landscapeLeft },
            automaticRetryDelays: [.milliseconds(10)],
            geometryRequestPerformer: { orientations, rejection in
                XCTAssertEqual(orientations, .portrait)
                attemptCount += 1
                if attemptCount == 1 {
                    rejection("Rechazo transitorio de UIKit.")
                } else {
                    retried.fulfill()
                }
                return true
            }
        )

        controller.applyGameplayPreference(.preferPortrait)
        await fulfillment(of: [retried], timeout: 1)

        XCTAssertEqual(attemptCount, 2)
        XCTAssertEqual(controller.requestedOrientations, .portrait)
        XCTAssertNil(controller.lastErrorDescription)
    }

    func testOrientationAutomaticRetryBudgetIsStrictlyBounded() async {
        var attemptCount = 0
        let controller = IOSOrientationController(
            requestsGeometryUpdates: true,
            userInterfaceIdiomProvider: { .phone },
            interfaceOrientationProvider: { .landscapeLeft },
            automaticRetryDelays: [
                .milliseconds(5),
                .milliseconds(5),
            ],
            geometryRequestPerformer: { orientations, rejection in
                XCTAssertEqual(orientations, .portrait)
                attemptCount += 1
                rejection("Restricción persistente de UIKit.")
                return true
            }
        )

        controller.applyGameplayPreference(.preferPortrait)
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(
            attemptCount,
            3,
            "One initial request plus exactly two configured retries are allowed."
        )
        XCTAssertEqual(
            controller.requestedOrientations,
            [.portrait, .landscapeLeft]
        )
        XCTAssertEqual(
            controller.lastErrorDescription,
            "Restricción persistente de UIKit."
        )
    }

    func testSceneTransitionsPauseAndResumeOnlyOnce() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.handleApplicationState(.inactive)
        lifecycle.handleApplicationState(.background)
        lifecycle.handleApplicationState(.active)

        XCTAssertEqual(
            events,
            [
                .resumeRequested,
                .presentationGateRequested(isClosed: true),
                .pauseRequested(.applicationInactive),
            ]
        )
        XCTAssertTrue(lifecycle.isRuntimeSuspended)

        lifecycle.nativeEngineDidPause()
        XCTAssertEqual(events.last, .resumeRequested)
        XCTAssertTrue(lifecycle.isRuntimeSuspended)

        lifecycle.nativeEngineDidResume()
        XCTAssertEqual(
            Array(events.suffix(2)),
            [
                .resumeRequested,
                .presentationGateRequested(isClosed: false),
            ]
        )
        XCTAssertFalse(lifecycle.isRuntimeSuspended)
    }

    func testWatchdogResendsAResumeWhoseAcknowledgementWasLost() async throws {
        // Seen on iPad: the game stayed on its loading screen because the
        // engine never ran the resume although the app was active.
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        XCTAssertEqual(events, [.resumeRequested])

        try await Task.sleep(for: .milliseconds(4_500))
        XCTAssertEqual(events.filter { $0 == .resumeRequested }.count, 2)

        lifecycle.nativeEngineDidResume()
        XCTAssertFalse(lifecycle.isRuntimeSuspended)
        // Once running, the watchdog stays quiet.
        let settled = events.count
        try await Task.sleep(for: .milliseconds(1_500))
        XCTAssertEqual(events.count, settled)
        lifecycle.endGameplay()
    }

    func testNativeSessionResetReissuesActiveResumeGeneration() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        XCTAssertEqual(events, [.resumeRequested])

        // Mirrors IOSRuntimeSession.start(): mkxp_resetSessionState erases the
        // first native generation while UIKit remains active.
        lifecycle.nativeSessionDidReset()

        XCTAssertEqual(events, [.resumeRequested, .resumeRequested])
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(lifecycle.suspendPhase, .resuming)

        lifecycle.nativeEngineDidResume()

        XCTAssertFalse(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(lifecycle.suspendPhase, .active)
    }

    func testNativeSessionResetReclosesGateWhenSettingsArePresented() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        lifecycle.presentGameplaySettings()
        events.removeAll()

        lifecycle.nativeSessionDidReset()

        XCTAssertEqual(events, [
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.settingsPresented),
        ])
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertTrue(lifecycle.isGameplaySettingsPresented)
    }

    func testEndingGameplayReleasesEveryPressedControl() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var inputEvents: [IOSVirtualInputEvent] = []
        lifecycle.inputRouter.hapticsEnabled = false
        lifecycle.inputRouter.eventHandler = { inputEvents.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.inputRouter.setPressed(true, control: .up)
        lifecycle.inputRouter.setPressed(true, control: .actionA)
        lifecycle.endGameplay()

        XCTAssertTrue(lifecycle.inputRouter.pressedControls.isEmpty)
        XCTAssertEqual(Set(inputEvents), Set([
            IOSVirtualInputEvent(control: .up, phase: .pressed),
            IOSVirtualInputEvent(control: .actionA, phase: .pressed),
            IOSVirtualInputEvent(control: .up, phase: .released),
            IOSVirtualInputEvent(control: .actionA, phase: .released),
        ]))
    }

    func testSettingsPresentationPausesReleasesInputAndResumesGameplay() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var lifecycleEvents: [IOSPlatformLifecycleEvent] = []
        var inputEvents: [IOSVirtualInputEvent] = []
        lifecycle.eventHandler = { lifecycleEvents.append($0) }
        lifecycle.inputRouter.hapticsEnabled = false
        lifecycle.inputRouter.eventHandler = { inputEvents.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.inputRouter.setPressed(true, control: .right)
        lifecycle.presentGameplaySettings()
        lifecycle.dismissGameplaySettings()

        XCTAssertEqual(
            lifecycleEvents,
            [
                .resumeRequested,
                .presentationGateRequested(isClosed: true),
                .pauseRequested(.settingsPresented),
            ]
        )
        XCTAssertTrue(lifecycle.isRuntimeSuspended)

        lifecycle.nativeEngineDidPause()
        XCTAssertEqual(lifecycleEvents.last, .resumeRequested)
        lifecycle.nativeEngineDidResume()
        XCTAssertFalse(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(
            inputEvents,
            [
                IOSVirtualInputEvent(control: .right, phase: .pressed),
                IOSVirtualInputEvent(control: .right, phase: .released),
            ]
        )
        XCTAssertTrue(lifecycle.inputRouter.pressedControls.isEmpty)
    }

    func testSafetyPauseWaitsForNativeAcknowledgementAndOutlivesSettings()
        async throws {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        events.removeAll()

        lifecycle.presentGameplaySettings()
        let token = try lifecycle.beginSafetyCriticalPause()
        lifecycle.dismissGameplaySettings()

        XCTAssertEqual(events, [
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.settingsPresented),
        ])
        XCTAssertTrue(lifecycle.isRuntimeSuspended)

        let acknowledgement = Task { @MainActor in
            try await lifecycle
                .waitForSafetyCriticalPauseAcknowledgement(
                    token: token,
                    timeout: .seconds(1)
                )
        }
        await Task.yield()
        lifecycle.nativeEngineDidPause()
        try await acknowledgement.value

        XCTAssertEqual(
            events.last,
            .pauseRequested(.settingsPresented),
            "Cerrar Ajustes no puede reanudar RGSS mientras el backup conserva su token."
        )
        lifecycle.endSafetyCriticalPause(token)
        XCTAssertEqual(events.last, .resumeRequested)
    }

    func testSafetyPauseTimesOutWithoutManufacturingAcknowledgement()
        async throws {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        let token = try lifecycle.beginSafetyCriticalPause()

        do {
            try await lifecycle
                .waitForSafetyCriticalPauseAcknowledgement(
                    token: token,
                    timeout: .milliseconds(20)
                )
            XCTFail("Una solicitud enviada no equivale a una pausa nativa.")
        } catch let error as IOSLifecycleSafetyPauseError {
            XCTAssertEqual(error, .acknowledgementTimedOut)
        }
        lifecycle.endSafetyCriticalPause(token)
    }

    func testSafetyPauseFailsClosedWhenTeardownStarts() async throws {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        let token = try lifecycle.beginSafetyCriticalPause()
        lifecycle.beginEngineTeardown()

        do {
            try await lifecycle
                .waitForSafetyCriticalPauseAcknowledgement(
                    token: token,
                    timeout: .seconds(1)
                )
            XCTFail("El cierre del motor debe invalidar el backup.")
        } catch let error as IOSLifecycleSafetyPauseError {
            XCTAssertEqual(error, .engineTeardownInProgress)
        }
        lifecycle.endSafetyCriticalPause(token)
    }

    func testExternalSettingsAlwaysReclosesPresentationBoundaryBeforeLeavingApp() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.presentGameplaySettings()
        lifecycle.prepareForExternalSystemSettings()
        lifecycle.handleApplicationState(.inactive)
        lifecycle.handleApplicationState(.background)
        lifecycle.handleApplicationState(.active)

        XCTAssertEqual(events, [
            .resumeRequested,
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.settingsPresented),
        ])
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertTrue(lifecycle.isGameplaySettingsPresented)

        lifecycle.dismissGameplaySettings()

        XCTAssertEqual(Array(events.suffix(2)), [
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.settingsPresented),
        ])
        XCTAssertTrue(lifecycle.isRuntimeSuspended)

        lifecycle.nativeEngineDidPause()
        lifecycle.nativeEngineDidResume()
        XCTAssertEqual(Array(events.suffix(2)), [
            .resumeRequested,
            .presentationGateRequested(isClosed: false),
        ])
        XCTAssertFalse(lifecycle.isRuntimeSuspended)
        XCTAssertFalse(lifecycle.isGameplaySettingsPresented)
    }

    func testSettingsCloseGateBeforePauseAckAndExternalSettingsNeedsNoSecondDrain() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        events.removeAll()

        lifecycle.presentGameplaySettings()

        XCTAssertEqual(events, [
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.settingsPresented),
        ])

        lifecycle.nativeEngineDidPause()
        lifecycle.prepareForExternalSystemSettings()

        XCTAssertEqual(events, [
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.settingsPresented),
        ])
        XCTAssertEqual(lifecycle.suspendPhase, .paused)
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
    }

    func testEngineTeardownReleasesInputAndSuppressesSceneResumeEvents() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var lifecycleEvents: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { lifecycleEvents.append($0) }
        lifecycle.inputRouter.hapticsEnabled = false

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.inputRouter.setPressed(true, control: .up)
        lifecycle.beginEngineTeardown()
        lifecycle.beginEngineTeardown()
        lifecycle.handleApplicationState(.background)
        lifecycle.handleApplicationState(.active)

        XCTAssertTrue(lifecycle.isEngineTeardownInProgress)
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertTrue(lifecycle.inputRouter.pressedControls.isEmpty)
        XCTAssertEqual(lifecycleEvents, [
            .resumeRequested,
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.gameplayEnded),
        ])

        lifecycle.completeEngineTeardown()
        lifecycle.completeEngineTeardown()
        XCTAssertFalse(lifecycle.isEngineTeardownInProgress)
        XCTAssertFalse(lifecycle.isGameplayActive)
        XCTAssertEqual(lifecycleEvents, [
            .resumeRequested,
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.gameplayEnded),
        ])
    }

    func testPreflightCancellationAllowsAnotherGameplayPreparation() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.beginEngineTeardown()
        lifecycle.completeEngineTeardown(requiresAppRelaunch: false)
        XCTAssertFalse(lifecycle.hasCompletedEngineSession)
        XCTAssertFalse(lifecycle.isGameplayActive)
        lifecycle.beginGameplay()
        XCTAssertTrue(lifecycle.isGameplayActive)
        lifecycle.beginEngineTeardown()
        lifecycle.completeEngineTeardown(requiresAppRelaunch: true)
        XCTAssertTrue(lifecycle.hasCompletedEngineSession)
        lifecycle.completeEngineTeardown(requiresAppRelaunch: false)
        lifecycle.beginGameplay()
        XCTAssertFalse(lifecycle.isGameplayActive)
        XCTAssertTrue(lifecycle.hasCompletedEngineSession)
    }

    func testEngineTeardownPreservesReentrantPresentationCloseFailure() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        let diagnostic = "No se pudo cerrar la barrera durante teardown"
        lifecycle.eventHandler = { event in
            events.append(event)
            if event == .presentationGateRequested(isClosed: true) {
                lifecycle.nativePresentationBarrierFailed(diagnostic)
            }
        }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        events.removeAll()

        lifecycle.beginEngineTeardown()

        XCTAssertTrue(lifecycle.isEngineTeardownInProgress)
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(lifecycle.suspendPhase, .fault(diagnostic))
        XCTAssertEqual(events, [
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.gameplayEnded),
        ])

        lifecycle.handleApplicationState(.background)
        lifecycle.handleApplicationState(.active)

        XCTAssertEqual(lifecycle.suspendPhase, .fault(diagnostic))
        XCTAssertFalse(events.contains(.resumeRequested))
        XCTAssertFalse(events.contains(
            .presentationGateRequested(isClosed: false)
        ))
    }

    func testScreenshotRebasesTimingOnlyDuringActiveGameplay() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleSystemScreenshot()
        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.handleSystemScreenshot()
        lifecycle.beginEngineTeardown()
        lifecycle.handleSystemScreenshot()

        XCTAssertEqual(events, [
            .resumeRequested,
            .frameTimingResetRequested,
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.gameplayEnded),
        ])
    }

    func testScreenshotDoesNotGatePauseOrTouchAudio() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        lifecycle.handleSystemScreenshot()

        XCTAssertFalse(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(lifecycle.suspendPhase, .active)
        XCTAssertEqual(events, [
            .resumeRequested,
            .frameTimingResetRequested,
        ])
        XCTAssertFalse(events.contains { event in
            switch event {
            case .pauseRequested, .presentationGateRequested,
                 .audioRecoveryRequested:
                true
            case .resumeRequested, .frameTimingResetRequested:
                false
            }
        })
    }

    func testFiftyScreenshotNotificationsOnlyRebaseFrameTiming() {
        let audio = RecordingAudioSession()
        let lifecycle = IOSPlatformLifecycleController(
            requestsOrientationChanges: false,
            audioSession: audio,
            audioActivationRetryDelays: []
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        let audioOperationsBeforeCapture = audio.operations
        events.removeAll()

        for _ in 0..<50 {
            lifecycle.handleSystemScreenshot()
        }

        XCTAssertEqual(
            events,
            Array(
                repeating: IOSPlatformLifecycleEvent.frameTimingResetRequested,
                count: 50
            )
        )
        XCTAssertEqual(audio.operations, audioOperationsBeforeCapture)
        XCTAssertEqual(lifecycle.suspendPhase, .active)
        XCTAssertFalse(lifecycle.isRuntimeSuspended)
    }

    func testScreenshotDoesNotHideARealInterruption() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.handleSystemScreenshot()
        lifecycle.handleApplicationState(.inactive)

        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(events, [
            .resumeRequested,
            .frameTimingResetRequested,
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.applicationInactive),
        ])
    }

    func testScreenshotFollowedByInactiveStillPauses() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.handleSystemScreenshot()
        lifecycle.handleApplicationState(.inactive)

        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(events, [
            .resumeRequested,
            .frameTimingResetRequested,
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.applicationInactive),
        ])
    }

    func testBackgroundStillPausesAfterScreenshotNotification() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.handleSystemScreenshot()
        lifecycle.handleApplicationState(.background)

        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(events, [
            .resumeRequested,
            .frameTimingResetRequested,
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.applicationBackgrounded),
        ])
    }

    func testBackgroundDeactivatesAudioOnlyAfterNativePauseAcknowledgement() {
        let audio = RecordingAudioSession()
        var trace: [String] = []
        audio.operationHandler = { trace.append($0) }
        let lifecycle = IOSPlatformLifecycleController(
            requestsOrientationChanges: false,
            audioSession: audio,
            audioActivationRetryDelays: []
        )
        lifecycle.eventHandler = { event in
            switch event {
            case .pauseRequested:
                trace.append("pause-requested")
            case .resumeRequested:
                trace.append("resume-requested")
            default:
                break
            }
        }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        trace.removeAll()

        lifecycle.handleApplicationState(.inactive)
        lifecycle.handleApplicationState(.background)
        XCTAssertEqual(trace, ["pause-requested"])

        lifecycle.nativeEngineDidPause()
        XCTAssertEqual(trace, ["pause-requested", "deactivate"])

        trace.removeAll()
        lifecycle.handleApplicationState(.active)
        XCTAssertEqual(trace, ["activate", "resume-requested"])
        lifecycle.nativeEngineDidResume()
    }

    func testDismissingSettingsAfterBluetoothTripActivatesAudioBeforeEngineResume() {
        let audio = RecordingAudioSession()
        var trace: [String] = []
        audio.operationHandler = { trace.append($0) }
        let lifecycle = IOSPlatformLifecycleController(
            requestsOrientationChanges: false,
            audioSession: audio,
            audioActivationRetryDelays: []
        )
        lifecycle.eventHandler = { event in
            if event == .resumeRequested {
                trace.append("resume-requested")
            }
        }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.presentGameplaySettings()
        lifecycle.prepareForExternalSystemSettings()
        lifecycle.handleApplicationState(.inactive)
        lifecycle.handleApplicationState(.background)
        lifecycle.nativeEngineDidPause()
        trace.removeAll()

        lifecycle.handleApplicationState(.active)
        XCTAssertTrue(trace.isEmpty)
        XCTAssertTrue(lifecycle.isRuntimeSuspended)

        lifecycle.dismissGameplaySettings()

        XCTAssertEqual(trace, ["activate", "resume-requested"])
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        lifecycle.nativeEngineDidResume()
        XCTAssertFalse(lifecycle.isRuntimeSuspended)
    }

    func testLatePauseInTheBackgroundKeepsAudioActiveAndTheGameRecovers() async {
        let audio = RecordingAudioSession()
        var events: [IOSPlatformLifecycleEvent] = []
        let lifecycle = IOSPlatformLifecycleController(
            requestsOrientationChanges: false,
            audioSession: audio,
            audioActivationRetryDelays: []
        )
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        audio.operations.removeAll()
        lifecycle.handleApplicationState(.background)

        // A long script, or a message waiting for the player: the game only
        // answers later. Its sound must not lose the audio session meanwhile.
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(audio.operations.isEmpty)

        lifecycle.handleApplicationState(.active)
        events.removeAll()
        lifecycle.nativeEngineDidPause()
        XCTAssertEqual(events, [.resumeRequested])
        lifecycle.nativeEngineDidResume()
        XCTAssertFalse(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(lifecycle.suspendPhase, .active)
    }

    func testACallOwnsThePauseUntilItEnds() async {
        let audio = RecordingAudioSession()
        var events: [IOSPlatformLifecycleEvent] = []
        let lifecycle = IOSPlatformLifecycleController(
            requestsOrientationChanges: false,
            audioSession: audio,
            audioActivationRetryDelays: [0.01]
        )
        lifecycle.eventHandler = { events.append($0) }
        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        audio.operations.removeAll()
        events.removeAll()

        audio.refusesActivation = true
        audio.eventHandler?(.interruptionBegan)
        lifecycle.nativeEngineDidPause()
        // Longer than the watchdog, which must not fight the call.
        try? await Task.sleep(for: .milliseconds(1_300))
        XCTAssertTrue(audio.operations.isEmpty)
        XCTAssertFalse(events.contains(.resumeRequested))

        // The player peeks at the game with the call still going.
        lifecycle.handleApplicationState(.inactive)
        lifecycle.handleApplicationState(.active)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(events.contains(.resumeRequested))
        XCTAssertEqual(lifecycle.suspendPhase, .paused)

        audio.refusesActivation = false
        audio.eventHandler?(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(events.last, .resumeRequested)
        lifecycle.nativeEngineDidResume()
        XCTAssertEqual(lifecycle.suspendPhase, .active)
        lifecycle.endGameplay()
    }

    func testComingBackResumesWhenTheEndOfACallWasNeverAnnounced() {
        // iOS does not promise an end for every interruption it began.
        let audio = RecordingAudioSession()
        var events: [IOSPlatformLifecycleEvent] = []
        let lifecycle = IOSPlatformLifecycleController(
            requestsOrientationChanges: false,
            audioSession: audio,
            audioActivationRetryDelays: []
        )
        lifecycle.eventHandler = { events.append($0) }
        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()

        audio.eventHandler?(.interruptionBegan)
        lifecycle.nativeEngineDidPause()
        lifecycle.handleApplicationState(.background)
        events.removeAll()
        lifecycle.handleApplicationState(.active)

        XCTAssertEqual(events, [.resumeRequested])
        lifecycle.endGameplay()
    }

    func testForegroundRetriesAudioBeforeResumingEngine() async {
        let audio = RecordingAudioSession(
            activationResults: [true, false, false, true]
        )
        var trace: [String] = []
        audio.operationHandler = { trace.append($0) }
        let lifecycle = IOSPlatformLifecycleController(
            requestsOrientationChanges: false,
            audioSession: audio,
            audioActivationRetryDelays: [0.01, 0.01]
        )
        lifecycle.eventHandler = { event in
            if event == .resumeRequested {
                trace.append("resume-requested")
            }
        }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.handleApplicationState(.background)
        lifecycle.nativeEngineDidPause()
        trace.removeAll()

        lifecycle.handleApplicationState(.active)
        XCTAssertEqual(trace, ["activate"])
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(trace, [
            "activate",
            "activate",
            "activate",
            "resume-requested",
        ])
    }

    func testGameWaitsForAudioAndResumesWhenItIsBack() async {
        let audio = RecordingAudioSession()
        audio.refusesActivation = true
        var events: [IOSPlatformLifecycleEvent] = []
        let lifecycle = IOSPlatformLifecycleController(
            requestsOrientationChanges: false,
            audioSession: audio,
            audioActivationRetryDelays: [0.01, 0.01]
        )
        lifecycle.eventHandler = { events.append($0) }

        // Opened during a call: iOS gives no sound until it ends.
        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertFalse(events.contains(.resumeRequested))
        XCTAssertFalse(events.contains(
            .presentationGateRequested(isClosed: false)
        ))

        audio.refusesActivation = false
        try? await Task.sleep(for: .milliseconds(1_300))
        XCTAssertEqual(events.last, .resumeRequested)
        lifecycle.nativeEngineDidResume()
        XCTAssertEqual(lifecycle.suspendPhase, .active)
        lifecycle.endGameplay()
    }

    func testMediaServicesResetRequestsOpenALRecoveryBeforeResume() {
        let audio = RecordingAudioSession()
        var events: [IOSPlatformLifecycleEvent] = []
        let lifecycle = IOSPlatformLifecycleController(
            requestsOrientationChanges: false,
            audioSession: audio,
            audioActivationRetryDelays: []
        )
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        events.removeAll()

        audio.eventHandler?(.mediaServicesWereReset)

        XCTAssertEqual(events, [
            .audioRecoveryRequested,
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.audioInterruption),
        ])

        lifecycle.nativeEngineDidPause()

        XCTAssertEqual(events.last, .resumeRequested)
        lifecycle.nativeEngineDidResume()
        XCTAssertEqual(Array(events.suffix(2)), [
            .resumeRequested,
            .presentationGateRequested(isClosed: false),
        ])

        events.removeAll()
        lifecycle.handleApplicationState(.inactive)
        lifecycle.nativeEngineDidPause()
        lifecycle.handleApplicationState(.active)
        XCTAssertEqual(events, [
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.applicationInactive),
            .resumeRequested,
        ])
    }

    func testNativeAudioRecoveryFailureFaultsClosedAndIgnoresStaleResume() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        events.removeAll()

        lifecycle.audioSession.eventHandler?(.mediaServicesWereReset)
        lifecycle.nativeEngineDidPause()
        XCTAssertEqual(events.last, .resumeRequested)

        let diagnostic =
            "No se ha podido recuperar el audio; el motor permanece pausado."
        lifecycle.nativeAudioRecoveryFailed(diagnostic)

        XCTAssertEqual(lifecycle.suspendPhase, .fault(diagnostic))
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertFalse(events.contains(
            .presentationGateRequested(isClosed: false)
        ))

        lifecycle.nativeEngineDidResume()

        XCTAssertEqual(lifecycle.suspendPhase, .fault(diagnostic))
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertFalse(events.contains(
            .presentationGateRequested(isClosed: false)
        ))
    }

    func testTerminalAudioFaultSurvivesBackgroundForegroundAndAutomaticResumeProducers() {
        let audio = RecordingAudioSession()
        let lifecycle = IOSPlatformLifecycleController(
            requestsOrientationChanges: false,
            audioSession: audio,
            audioActivationRetryDelays: []
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        audio.eventHandler?(.mediaServicesWereReset)
        lifecycle.nativeEngineDidPause()

        let diagnostic = "Fallo terminal de recuperación OpenAL"
        lifecycle.nativeAudioRecoveryFailed(diagnostic)
        events.removeAll()
        audio.operations.removeAll()

        lifecycle.handleApplicationState(.inactive)
        lifecycle.handleApplicationState(.background)
        lifecycle.handleApplicationState(.active)

        XCTAssertEqual(lifecycle.suspendPhase, .fault(diagnostic))
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertFalse(events.contains(.resumeRequested))
        XCTAssertFalse(events.contains(
            .presentationGateRequested(isClosed: false)
        ))
        XCTAssertFalse(audio.operations.contains("activate"))

        lifecycle.presentGameplaySettings()
        lifecycle.dismissGameplaySettings()
        audio.eventHandler?(.interruptionEnded(shouldResume: true))
        audio.eventHandler?(.mediaServicesWereReset)

        XCTAssertEqual(lifecycle.suspendPhase, .fault(diagnostic))
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertFalse(events.contains(.resumeRequested))
        XCTAssertFalse(events.contains(.audioRecoveryRequested))
        XCTAssertFalse(events.contains(
            .presentationGateRequested(isClosed: false)
        ))
        XCTAssertFalse(audio.operations.contains("activate"))
    }

    func testReentrantPresentationCloseFailureCannotBeOverwrittenByPauseFlow() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        let diagnostic = "No se pudo cerrar la barrera de presentación"
        lifecycle.eventHandler = { event in
            events.append(event)
            if event == .presentationGateRequested(isClosed: true) {
                lifecycle.nativePresentationBarrierFailed(diagnostic)
            }
        }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        events.removeAll()

        lifecycle.handleApplicationState(.inactive)

        XCTAssertEqual(lifecycle.suspendPhase, .fault(diagnostic))
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(events, [
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.applicationInactive),
        ])

        lifecycle.nativeEngineDidPause()
        lifecycle.handleApplicationState(.background)
        lifecycle.handleApplicationState(.active)

        XCTAssertEqual(lifecycle.suspendPhase, .fault(diagnostic))
        XCTAssertFalse(events.contains(.resumeRequested))
        XCTAssertFalse(events.contains(
            .presentationGateRequested(isClosed: false)
        ))
    }

    func testReentrantPresentationOpenFailureCannotBecomeActive() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        lifecycle.handleApplicationState(.inactive)
        lifecycle.nativeEngineDidPause()
        events.removeAll()

        let diagnostic = "No se pudo abrir la barrera de presentación"
        lifecycle.eventHandler = { event in
            events.append(event)
            if event == .presentationGateRequested(isClosed: false) {
                lifecycle.nativePresentationBarrierFailed(diagnostic)
            }
        }
        lifecycle.handleApplicationState(.active)
        lifecycle.nativeEngineDidResume()

        XCTAssertEqual(lifecycle.suspendPhase, .fault(diagnostic))
        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(events, [
            .resumeRequested,
            .presentationGateRequested(isClosed: false),
            .pauseRequested(.presentationBarrierFailure),
        ])

        lifecycle.nativeEngineDidPause()
        events.removeAll()
        lifecycle.handleApplicationState(.background)
        lifecycle.handleApplicationState(.active)

        XCTAssertEqual(lifecycle.suspendPhase, .fault(diagnostic))
        XCTAssertTrue(events.isEmpty)
    }

    func testStaleResumeAcknowledgementCannotOvertakeNewerPause() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.handleApplicationState(.inactive)

        lifecycle.nativeEngineDidResume()

        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertFalse(events.contains(
            .presentationGateRequested(isClosed: false)
        ))

        lifecycle.handleApplicationState(.active)
        lifecycle.nativeEngineDidPause()
        XCTAssertEqual(events.last, .resumeRequested)
        lifecycle.nativeEngineDidResume()
        XCTAssertFalse(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(
            events.last,
            .presentationGateRequested(isClosed: false)
        )
    }

    func testNewPauseDuringResumeKeepsGateClosedAfterStaleResumeAck() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.nativeEngineDidResume()
        lifecycle.handleApplicationState(.inactive)
        lifecycle.nativeEngineDidPause()
        lifecycle.handleApplicationState(.active)
        XCTAssertEqual(events.last, .resumeRequested)

        lifecycle.handleApplicationState(.inactive)
        lifecycle.nativeEngineDidResume()

        XCTAssertTrue(lifecycle.isRuntimeSuspended)
        XCTAssertEqual(
            events.last,
            .pauseRequested(.applicationInactive)
        )
        XCTAssertNotEqual(
            events.last,
            .presentationGateRequested(isClosed: false)
        )
    }

    func testDuplicateSceneProducersDoNotDuplicateLifecycleCommands() {
        let lifecycle = IOSPlatformLifecycleController(
            managesAudioSession: false,
            requestsOrientationChanges: false
        )
        var events: [IOSPlatformLifecycleEvent] = []
        lifecycle.eventHandler = { events.append($0) }

        lifecycle.handleApplicationState(.active)
        lifecycle.handleApplicationState(.active)
        lifecycle.beginGameplay()
        lifecycle.handleApplicationState(.inactive)
        lifecycle.handleApplicationState(.inactive)
        lifecycle.handleApplicationState(.background)
        lifecycle.handleApplicationState(.background)

        XCTAssertEqual(events, [
            .resumeRequested,
            .presentationGateRequested(isClosed: true),
            .pauseRequested(.applicationInactive),
        ])
    }
}

@MainActor
private final class RecordingAudioSession: IOSAudioSessionControlling {
    var status: IOSAudioSessionStatus = .inactive
    var eventHandler: ((IOSAudioSessionEvent) -> Void)?
    var operations: [String] = []
    var operationHandler: ((String) -> Void)?
    /// What iOS does during a call.
    var refusesActivation = false

    private var activationResults: [Bool]

    init(activationResults: [Bool] = [true]) {
        self.activationResults = activationResults
    }

    func prepare() {}

    @discardableResult
    func activate() -> Bool {
        record("activate")
        let result = !refusesActivation &&
            (activationResults.isEmpty || activationResults.removeFirst())
        status = result ? .active : .failed("fixture")
        return result
    }

    func deactivate() {
        record("deactivate")
        status = .inactive
    }

    private func record(_ operation: String) {
        operations.append(operation)
        operationHandler?(operation)
    }
}
