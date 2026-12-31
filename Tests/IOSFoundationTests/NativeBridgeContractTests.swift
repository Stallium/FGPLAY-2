import IOSRuntimeKit
import Foundation
import PlayerCore
import XCTest

final class NativeBridgeContractTests: XCTestCase {
    func testRubyAndSessionEnumValuesMatchAppBridgeABI() {
        XCTAssertEqual(NativeRubyVersion.unset.rawValue, -1)
        XCTAssertEqual(NativeRubyVersion.ruby18.rawValue, 18)
        XCTAssertEqual(NativeRubyVersion.ruby30.rawValue, 30)
        XCTAssertEqual(NativeRubyVersion.ruby31.rawValue, 31)
        XCTAssertEqual(NativeSyntaxTransformMode.legacy.rawValue, 2)
        XCTAssertEqual(NativeVerticalAlignment.topCenter.rawValue, 1)
    }

    func testTouchControlScancodesMatchSDLUSBHIDValues() {
        XCTAssertEqual(NativeScancode.z.rawValue, 29)
        XCTAssertEqual(NativeScancode.x.rawValue, 27)
        XCTAssertEqual(NativeScancode.backspace.rawValue, 42)
        XCTAssertEqual(NativeScancode.f1.rawValue, 58)
        XCTAssertEqual(NativeScancode.leftShift.rawValue, 225)
        XCTAssertEqual(NativeScancode.left.rawValue, 80)
        XCTAssertEqual(NativeScancode.down.rawValue, 81)
        XCTAssertEqual(NativeScancode.up.rawValue, 82)
    }

    func testCertifiedXPControlsUseRGSS1SemanticBindings() {
        XCTAssertEqual(
            IOSNativePlatformBinding.scancode(for: .actionA),
            .returnKey,
            "A must emit Input::C/Return so XP title screens can advance."
        )
        XCTAssertEqual(IOSNativePlatformBinding.scancode(for: .actionB), .escape)
        XCTAssertEqual(IOSNativePlatformBinding.scancode(for: .actionX), .z)
        XCTAssertEqual(IOSNativePlatformBinding.scancode(for: .actionY), .a)
        XCTAssertEqual(IOSNativePlatformBinding.scancode(for: .up), .up)
        XCTAssertEqual(IOSNativePlatformBinding.scancode(for: .right), .right)
    }

    func testReminiscenciaUsesAClosedSharedV23SignatureAndDynamicProfileCount() throws {
        let profiles = try repositorySource("Sources/PlayerCore/CertifiedXPGameProfile.swift")
        let library = try repositorySource("Sources/IOSApp/IOSImportedGameLibrary.swift")
        let macRuntime = try repositorySource("Sources/RGSSRuntimeKit/RGSSRuntimeSession.swift")
        let macPackager = try repositorySource("Scripts/package_mkxp_helpers.sh")

        for required in [
            "case pokemonReminiscencia = \"pokemon_reminiscencia\"",
            "\"Data/export/0000 Settings.rb\"",
            "\"Data/export/0430 AudioUtilities.rb\"",
            "\"Data/export/3600 Main.rb\"",
            "eb666680db705ebe610d53bf1177bd6881f5f3e94bddfd4cbfb19e3994188b07",
            "13a97ed25a628ad10a8acdfd17857e4f686df3690bd8556804bc7ecc5c4d3d44",
            "bef18c00269d7d185023f6754e9477af81475fe9b96db1239064f3186d6dbd20",
            "175d9a0d0dcadfa78d7377bdb99fcfbac5f4fa9947b90e0a3cc5afc3d2568f7c",
            "matchesClosedDistributionSignature",
        ] {
            XCTAssertTrue(profiles.contains(required), "Falta la firma cerrada: \(required)")
        }
        // Unmatched XP games are now admitted automatically, so the library
        // no longer has a "matches none of the N profiles" error at all.
        XCTAssertFalse(library.contains("uncertifiedXPGame"))
        XCTAssertEqual(GameRuntimeRecipe.allCases.count, CertifiedXPGameProfile.allCases.count)
        XCTAssertFalse(library.contains("ocho perfiles compatibles"))
        XCTAssertTrue(macRuntime.contains("pokemonReminiscenciaNativeCompatPreload"))
        XCTAssertTrue(macRuntime.contains("pokemonReminiscenciaNativeCompatPostload"))
        XCTAssertTrue(macRuntime.contains("$MKXP = true"))
        XCTAssertTrue(macRuntime.contains("pokemon_reminiscencia_native_apple_compat_v1 installed"))
        XCTAssertTrue(macPackager.contains(
            "RPGMR_HELPER_CAPABILITY realidea_audio_utilities_byte_index_v1"
        ))
        XCTAssertTrue(macPackager.contains(
            "RPGMR_HELPER_CAPABILITY realidea_audio_utilities_byte_read_v2"
        ))
        XCTAssertTrue(macPackager.contains(
            "RPGMR_HELPER_CAPABILITY realidea_optional_attribute_rescue_v1"
        ))
        XCTAssertTrue(macPackager.contains(
            "RPGMR_HELPER_CAPABILITY realidea_file_mixin_byte_readers_v1"
        ))
    }

    func testIOSHostOwnsPhysicalControllerInputAndExposesItsMenu() throws {
        let project = try repositorySource("project.yml")
        let eventThread = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/eventthread.cpp"
        )
        let settings = try repositorySource(
            "Sources/IOSApp/IOSGameControlOverlay.swift"
        )
        let support = try repositorySource(
            "Sources/IOSApp/IOSControllerSupport.swift"
        )

        XCTAssertTrue(project.contains("RPGMR_HOST_CONTROLLER_INPUT"))
        XCTAssertTrue(eventThread.contains("#ifndef RPGMR_HOST_CONTROLLER_INPUT"))
        XCTAssertTrue(settings.contains("FGSection(title: \"Mando\")"))
        XCTAssertTrue(settings.contains("Configurar botones"))
        XCTAssertTrue(settings.contains("Buscar mandos"))
        XCTAssertTrue(support.contains("GCControllerDidConnect"))
        XCTAssertTrue(support.contains("UIApplication.didBecomeActiveNotification"))
        XCTAssertTrue(support.contains("UIApplication.openSettingsURLString"))
        XCTAssertTrue(support.contains("prepareForTransition()"))
        XCTAssertTrue(support.contains("captureNextInput(for action:"))
        XCTAssertTrue(support.contains("profile.assign(source, to: target"))
    }

    func testIOSLifecycleReleasesHeldFastForwardBeforeSurfaceMutation() throws {
        let controller = try repositorySource(
            "Sources/IOSApp/IOSControllerSupport.swift"
        )
        let player = try repositorySource(
            "Sources/IOSApp/IOSGamePlayerView.swift"
        )
        let fastForward = try repositorySource(
            "Sources/IOSApp/IOSFastForward.swift"
        )
        let surface = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSGameSurface.swift"
        )

        for required in [
            "case released",
            "case cancelled",
            "actionsRequiringCancellation",
            "takeActionsRequiringCancellation",
            "onHostActionChanged?(action, .cancelled)",
        ] {
            XCTAssertTrue(
                controller.contains(required),
                "Falta el contrato de lifecycle del mando: \(required)"
            )
        }
        XCTAssertTrue(player.contains("fastForward.press(.touch)"))
        XCTAssertTrue(player.contains("fastForward.release(.touch)"))
        XCTAssertTrue(player.contains("fastForward.press(.controller)"))
        XCTAssertTrue(player.contains("fastForward.release(.controller)"))
        XCTAssertTrue(player.contains(
            ".fgOnChange(of: posture, initial: true)"
        ))
        XCTAssertTrue(player.contains(
            "lifecycle.gameSurface.surfaceGeometryWillChange ="
        ))
        let geometryStart = try XCTUnwrap(
            player.range(of: "private func prepareForSurfaceGeometryChange()")
        )
        let geometryEnd = try XCTUnwrap(
            player.range(
                of: "private func updateDirectPointerAdmission(",
                range: geometryStart.upperBound..<player.endIndex
            )
        )
        XCTAssertTrue(
            player[geometryStart.lowerBound..<geometryEnd.lowerBound]
                .contains("fastForward.releaseHeldInput()")
        )
        // Only the engine's readback counts; anything else goes back to x1
        // and the watchdog keeps checking while fast-forward is wanted.
        for required in [
            "bridge.runtimeTimeScaleMillis == Int32(wanted.rawValue)",
            "try? bridge.setRuntimeTimeScaleMillis(1000)",
            "private func returnToNormalSpeed()",
            "static let watchdogInterval: Duration = .milliseconds(250)",
            "self.reconcile()",
        ] {
            XCTAssertTrue(
                fastForward.contains(required),
                "Falta la lectura confirmada del avance rápido: \(required)"
            )
        }
        XCTAssertTrue(player.contains(
            ".retrySurfaceMetricsAfterLifecycleBoundary()"
        ))
        XCTAssertTrue(surface.contains(
            "func retrySurfaceMetricsAfterLifecycleBoundary()"
        ))

        let publishStart = try XCTUnwrap(
            surface.range(of: "private func publishSurfaceMetricsIfNeeded()")
        )
        let publishEnd = try XCTUnwrap(
            surface.range(
                of: "@discardableResult",
                range: publishStart.upperBound..<surface.endIndex
            )
        )
        let publish = surface[
            publishStart.lowerBound..<publishEnd.lowerBound
        ]
        let invalidation = try XCTUnwrap(
            publish.range(
                of: "invalidateInputForPendingSurfaceChangeIfNeeded("
            )
        )
        let transaction = try XCTUnwrap(
            publish.range(of: "nativeSurfaceMutationIsInFlight = true")
        )
        XCTAssertLessThan(
            invalidation.lowerBound,
            transaction.lowerBound,
            "La entrada debe invalidarse antes de abrir la transacción nativa."
        )

        let cancellationStart = try XCTUnwrap(
            surface.range(
                of: "private func invalidateInputForPendingSurfaceChangeIfNeeded("
            )
        )
        let cancellationEnd = try XCTUnwrap(
            surface.range(
                of: "@discardableResult",
                range: cancellationStart.upperBound..<surface.endIndex
            )
        )
        let cancellation = surface[
            cancellationStart.lowerBound..<cancellationEnd.lowerBound
        ]
        let pointer = try XCTUnwrap(
            cancellation.range(of: "cancelDirectPointer()")
        )
        let callback = try XCTUnwrap(
            cancellation.range(of: "surfaceGeometryWillChange?()")
        )
        XCTAssertLessThan(pointer.lowerBound, callback.lowerBound)
    }

    func testFastForwardNeedsNoConsentCertificateOrBackup() throws {
        let player = try repositorySource(
            "Sources/IOSApp/IOSGamePlayerView.swift"
        )
        let runtime = try repositorySource(
            "Sources/IOSApp/IOSGameRuntimeModel.swift"
        )
        let enhancements = try repositorySource(
            "Sources/IOSApp/IOSRuntimeEnhancementPreferences.swift"
        )
        let overlay = try repositorySource(
            "Sources/IOSApp/IOSGameControlOverlay.swift"
        )

        for removed in [
            "Consent", "computeIOSBundleCode", "CertificationResolver",
            "beginSafetyCriticalPause", "createUniversalTurboSafetyBackup",
            "turboHostCodeFingerprint", "NSProcessInfoPowerStateDidChange",
        ] {
            XCTAssertFalse(player.contains(removed), "El jugador conserva \(removed)")
        }
        for removed in [
            "IOSGameContentLeaseCoordinator", "GameContentExecutionLease.materialize",
            "experimentalTurbo", "RPGMR_CERTIFICATION_CANDIDATE",
            "createUniversalTurboSafetyBackup",
        ] {
            XCTAssertFalse(runtime.contains(removed), "El arranque conserva \(removed)")
        }
        XCTAssertTrue(runtime.contains("gameRootURL: game.gameDirectoryURL"))
        XCTAssertFalse(enhancements.contains("Turbo"))
        XCTAssertFalse(overlay.contains("Permitir turbo"))

        // Fast-forward runs only while the game is on screen and running.
        let runnableStart = try XCTUnwrap(
            player.range(of: "private var isFastForwardRunnable: Bool {")
        )
        let runnableEnd = try XCTUnwrap(
            player.range(
                of: "private var gameplayRuntimeReadiness:",
                range: runnableStart.upperBound..<player.endIndex
            )
        )
        let runnable = player[runnableStart.lowerBound..<runnableEnd.lowerBound]
        for required in [
            "isFastForwardSupported",
            "runtime.phase == .rendering",
            "!isGameplayPresentationActive",
            "!lifecycle.isRuntimeSuspended",
            "lifecycle.suspendPhase == .active",
        ] {
            XCTAssertTrue(runnable.contains(required), "Falta \(required)")
        }
        XCTAssertTrue(player.contains(
            "capabilities.contains(.runtimeTimeScaleV1) &&"
        ))
        XCTAssertTrue(player.contains(
            "capabilities.contains(.audioTurboMuteV1)"
        ))
        XCTAssertTrue(player.contains("fastForward.canRun = { isFastForwardRunnable }"))
        XCTAssertTrue(player.contains("fastForward.shutDown()"))
    }

    func testEarlyGameplaySettingsPauseReconcilesMissedRenderingChange()
        throws {
        let player = try repositorySource(
            "Sources/IOSApp/IOSGamePlayerView.swift"
        )
        let enhancements = try repositorySource(
            "Sources/IOSApp/IOSRuntimeEnhancementPreferences.swift"
        )

        XCTAssertTrue(enhancements.contains(
            "static let defaultTimeout: Duration = .seconds(60)"
        ))
        XCTAssertTrue(player.contains(
            "gameplaySettingsPauseReconciliationGeneration"
        ))
        XCTAssertTrue(player.contains(
            "cancelGameplaySettingsPauseReconciliation()"
        ))

        let beginGameplay = try XCTUnwrap(
            player.range(of: "lifecycle.beginGameplay(gameID: game.id)")
        )
        let runtimeStart = try XCTUnwrap(
            player.range(
                of: "await runtime.start(beforeEngine: {",
                range: beginGameplay.upperBound..<player.endIndex
            )
        )
        let prelaunch = player[
            beginGameplay.lowerBound..<runtimeStart.lowerBound
        ]
        XCTAssertTrue(prelaunch.contains(
            "scheduleGameplaySettingsPauseReconciliation()"
        ))

        let fallbackStart = try XCTUnwrap(
            player.range(
                of: "if runtime.phase == .rendering {",
                range: runtimeStart.upperBound..<player.endIndex
            )
        )
        let fallbackEnd = try XCTUnwrap(
            player.range(
                of: "try? NativeEngineBridge.shared.setShowViewportBounds(",
                range: fallbackStart.upperBound..<player.endIndex
            )
        )
        let fallback = player[
            fallbackStart.lowerBound..<fallbackEnd.lowerBound
        ]
        let settingsPause = try XCTUnwrap(
            fallback.range(of: "presentGameplaySettingsIfRuntimeReady()")
        )
        let orientationReassert = try XCTUnwrap(
            fallback.range(
                of: "reassertOrientationAfterNativeWindowHandoff()"
            )
        )
        XCTAssertLessThan(
            settingsPause.lowerBound,
            orientationReassert.lowerBound
        )

        let reconciliationStart = try XCTUnwrap(
            player.range(
                of:
                    "private func scheduleGameplaySettingsPauseReconciliation()"
            )
        )
        let reconciliationEnd = try XCTUnwrap(
            player.range(
                of:
                    "private func cancelGameplaySettingsPauseReconciliation()",
                range: reconciliationStart.upperBound..<player.endIndex
            )
        )
        let reconciliation = player[
            reconciliationStart.lowerBound..<reconciliationEnd.lowerBound
        ]
        XCTAssertTrue(reconciliation.contains("waitUntilReady"))
        XCTAssertTrue(reconciliation.contains(
            "gameplaySettingsPauseReconciliationGeneration =="
        ))
        XCTAssertTrue(reconciliation.contains(
            "presentGameplaySettingsIfRuntimeReady()"
        ))
    }

    func testFastForwardIsOfferedOnScreenInThePauseMenuAndOnTheController()
        throws {
        let settingsAndOverlay = try repositorySource(
            "Sources/IOSApp/IOSGameControlOverlay.swift"
        )
        let player = try repositorySource(
            "Sources/IOSApp/IOSGamePlayerView.swift"
        )
        let pauseMenu = try repositorySource(
            "Sources/IOSApp/IOSGamePauseMenu.swift"
        )
        let controller = try repositorySource(
            "Sources/IOSApp/IOSControllerSupport.swift"
        )
        let fastForward = try repositorySource(
            "Sources/IOSApp/IOSFastForward.swift"
        )
        let nativeBridge = try repositorySource(
            "Sources/IOSRuntimeKit/NativeBridge/RPGMRNativeBridge.c"
        )
        let pacer = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/runtime_timescale.h"
        )

        for required in [
            "\"ios-fast-forward-button-visible\"",
            "\"ios-fast-forward-speed\"",
            "try layoutStore.setHostTurboVisible(visible)",
            ".accessibilityIdentifier(\"ios-fast-forward\")",
            "title: \"Avance rápido\"",
            "systemImage: \"forward.fill\"",
        ] {
            XCTAssertTrue(
                settingsAndOverlay.contains(required),
                "Falta el contrato UI del avance rápido: \(required)"
            )
        }
        XCTAssertTrue(settingsAndOverlay.contains("layout: layoutStore.layout,"))
        XCTAssertTrue(settingsAndOverlay.contains("ForEach(scene.elements)"))
        let renderFunction = try XCTUnwrap(settingsAndOverlay.range(of: "private func control(for element:"))
        let hostCase = try XCTUnwrap(settingsAndOverlay.range(
            of: "case .hostTurbo:", range: renderFunction.upperBound..<settingsAndOverlay.endIndex))
        let nextCase = try XCTUnwrap(settingsAndOverlay.range(
            of: "case .joystick:", range: hostCase.upperBound..<settingsAndOverlay.endIndex))
        let hostRendering = settingsAndOverlay[hostCase.lowerBound..<nextCase.lowerBound]
        XCTAssertTrue(hostRendering.contains("IOSFastForwardControl("))
        XCTAssertTrue(hostRendering.contains("element: element"))
        XCTAssertTrue(hostRendering.contains("speed: fastForwardSpeed"))
        XCTAssertTrue(hostRendering.contains("isFastForwardAvailable"))

        // The pause shows the speeds as ×1…×4; VoiceOver says what they are.
        XCTAssertTrue(pauseMenu.contains("label: \"Velocidad \\(value.title)\""))
        XCTAssertTrue(pauseMenu.contains(".accessibilityIdentifier(\"ios-pause-fast-forward\")"))
        XCTAssertTrue(pauseMenu.contains("ForEach(IOSFastForwardSpeed.allCases)"))
        XCTAssertTrue(player.contains("set: { fastForward.setLatched($0) }"))
        XCTAssertTrue(player.contains("guard action == .appTurbo else { return }"))
        XCTAssertTrue(controller.contains("addingDefaultFastForward("))

        for required in [
            "case x2 = 2000", "case x3 = 3000", "case x4 = 4000",
        ] {
            XCTAssertTrue(fastForward.contains(required), "Falta \(required)")
        }
        XCTAssertTrue(nativeBridge.contains(
            "scale_millis != 3000 && scale_millis != 4000"
        ))
        XCTAssertTrue(pacer.contains("milliscale == 3000 ||"))
        XCTAssertTrue(pacer.contains("milliscale == 4000;"))
    }

    func testOrganicEngineTerminationPublishesNormalTimeScaleBeforeCallback() throws {
        let bridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )
        let ledger = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/runtime_timescale.h"
        )
        let probe = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/tests/runtime-time-scale/runtime-time-scale-probe.cpp"
        )

        let publisherStart = try XCTUnwrap(
            bridge.range(of: "void publishEngineTermination()")
        )
        let publisherEnd = try XCTUnwrap(
            bridge.range(
                of: "static BridgeCallbackContexts s_callbackContexts;",
                range: publisherStart.upperBound..<bridge.endIndex
            )
        )
        let publisher = bridge[
            publisherStart.lowerBound..<publisherEnd.lowerBound
        ]
        let forceNormal = try XCTUnwrap(
            publisher.range(
                of: "s_runtimeTimeScale.ledger.forceNormalApplied();"
            )
        )
        let readback = try XCTUnwrap(
            publisher.range(
                of: "s_runtimeTimeScaleAppliedMillis.store("
            )
        )
        let terminated = try XCTUnwrap(
            publisher.range(
                of: "s_engineTerminated.store(true"
            )
        )
        let wake = try XCTUnwrap(
            publisher.range(
                of: "s_runtimeTimeScale.appliedCV.notify_all();"
            )
        )
        XCTAssertLessThan(forceNormal.lowerBound, readback.lowerBound)
        XCTAssertLessThan(readback.lowerBound, terminated.lowerBound)
        XCTAssertLessThan(terminated.lowerBound, wake.lowerBound)
        XCTAssertTrue(publisher.contains(
            "s_runtimeTimeScale.graphicsThread = std::thread::id();"
        ))
        XCTAssertFalse(publisher.contains(
            "mkxp_setRuntimeTimeScaleMillis("
        ))

        let terminationStart = try XCTUnwrap(
            bridge.range(of: "void mkxp_setEngineTerminated(void)")
        )
        let terminationEnd = try XCTUnwrap(
            bridge.range(
                of: "void mkxp_setEngineTeardownCompleted(void)",
                range: terminationStart.upperBound..<bridge.endIndex
            )
        )
        let termination = bridge[
            terminationStart.lowerBound..<terminationEnd.lowerBound
        ]
        let publish = try XCTUnwrap(
            termination.range(
                of: "RuntimeTimeScaleBridge::publishEngineTermination();"
            )
        )
        let callback = try XCTUnwrap(
            termination.range(of: "s_engineTerminatedCb.fire();")
        )
        XCTAssertLessThan(publish.lowerBound, callback.lowerBound)

        XCTAssertTrue(ledger.contains(
            "RuntimeTimeScaleRequestSnapshot forceNormalApplied()"
        ))
        XCTAssertTrue(ledger.contains(
            "++requestGeneration_;"
        ))
        XCTAssertTrue(ledger.contains(
            "appliedGeneration_ = requestGeneration_;"
        ))
        XCTAssertTrue(bridge.contains(
            "s_runtimeTimeScale.ledger.request(admittedMilliscale);"
        ))
        XCTAssertTrue(probe.contains(
            "assertOrganicTerminationPublishesNormalAndWakesWaiters"
        ))
        XCTAssertTrue(probe.contains("assert(waiterWoke);"))
        XCTAssertTrue(probe.contains("assert(callbackReadback == 1000);"))
    }

    func testTurboRejectsDisabledSimulationPacerOnBothEngines() throws {
        let mobilePolicy = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/runtime_timescale.h"
        )
        let mobileGraphics = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp"
        )
        let macPolicy = try repositorySource(
            "ThirdParty/mkxp-z/src/runtime_timescale.h"
        )
        let macGraphics = try repositorySource(
            "ThirdParty/mkxp-z/src/display/graphics.cpp"
        )

        for policy in [mobilePolicy, macPolicy] {
            XCTAssertTrue(policy.contains(
                "hasControllableSimulationClock("
            ))
            XCTAssertTrue(policy.contains(
                "return !limiterDisabled || forceSoftwarePacing;"
            ))
        }
        for graphics in [mobileGraphics, macGraphics] {
            XCTAssertTrue(graphics.contains(
                "hasControllableSimulationClock("
            ))
            XCTAssertTrue(graphics.contains("fpsLimiter.disabled"))
            XCTAssertTrue(graphics.contains(
                "threadData->config.syncToRefreshrate"
            ))
        }
        XCTAssertTrue(macGraphics.contains(
            "reason = \"pacer_disabled\";"
        ))
        XCTAssertTrue(macGraphics.contains(
            "resetReason = \"simulation_clock_unavailable\";"
        ))
    }

    func testSDLTextInputDisablesLazyUIKitWritingAccessoriesUsingPublicAPI() throws {
        let patch = try repositorySource("Patches/SDL2-iOS-keyboard.patch")
        let surface = try repositorySource("Sources/IOSRuntimeKit/Platform/IOSGameSurface.swift")

        for required in [
            "UITextAutocorrectionTypeNo",
            "UITextSpellCheckingTypeNo",
            "UITextInlinePredictionTypeNo",
            "textField.inputAssistantItem.leadingBarButtonGroups = @[];",
            "textField.inputAssistantItem.trailingBarButtonGroups = @[];",
        ] {
            XCTAssertTrue(patch.contains(required), "Falta la preparación pública: \(required)")
        }
        XCTAssertFalse(surface.contains("UITextField"))
        XCTAssertFalse(patch.contains("valueForKey:"))
        XCTAssertFalse(patch.contains("NSClassFromString"))
        XCTAssertFalse(patch.contains("performSelector:"))
    }

    func testAppleMobileRubyInitializesMonitorBeforeBundledGameStdlib() throws {
        let binding = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp"
        )

        XCTAssertTrue(binding.contains("void Init_monitor(void);"))
        XCTAssertTrue(binding.contains("Init_monitor();"))
        XCTAssertTrue(binding.contains("rb_gv_get(\"$LOADED_FEATURES\")"))
        XCTAssertTrue(binding.contains("rb_str_new_cstr(\"monitor.so\")"))
        XCTAssertTrue(binding.contains(
            "defined(MKXPZ_BUILD_XCODE) && RAPI_FULL >= 300"
        ))
    }

    func testCertifiedMobileProfilesPreserveTitanSnapshotsAndEnableUraniumTextInput() throws {
        let preload = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/scripts/preload/pokemon_compat.rb"
        )
        let graphics = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_graphics_compat.rb"
        )
        let input = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/scripts/postload/text_input_compat.rb"
        )
        let realideaProcDispatch = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/scripts/postload/realidea_legacy_proc_return.rb"
        )
        let scriptBootstrap = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/binding/script-bootstrap.cpp"
        )

        XCTAssertTrue(preload.contains("@__mkxp_native_snap_to_bitmap"))
        XCTAssertTrue(preload.contains("def __mkxp_native_snap_to_bitmap"))
        // pokemon_graphics_compat.rb: restoring the engine snapshot for Titan,
        // Uranium and Realidea (stubs.md B-T3) and the engine Audio for Realidea
        // and Reminiscencia (B-T5) is behaviour-tested on Ruby 1.8.7, 1.9.3 and
        // 3.1 by Scripts/ios-engine/test-compat-stubs.py. Here only the public
        // names it must use: the profile ids and pokemon_compat's helpers.
        for profile in ["pokemon_titan", "pokemon_uranium", "pokemon_realidea", "pokemon_reminiscencia"] {
            XCTAssertTrue(graphics.contains("'\(profile)'"), profile)
        }
        XCTAssertTrue(graphics.contains("__mkxp_native_snap_to_bitmap"))
        XCTAssertTrue(graphics.contains("__mkxp_restore_native_methods!"))
        XCTAssertTrue(input.contains("@getKeyboardState.respond_to?(:call)"))
        XCTAssertTrue(input.contains("@toUnicode.respond_to?(:call)"))
        XCTAssertTrue(input.contains("@helper.respond_to?(:cursor)"))
        XCTAssertTrue(preload.contains("['pokemon_realidea', 'pokemon_reminiscencia']"))
        XCTAssertTrue(preload.contains("def Audio.__mkxp_restore_native_methods!"))
        XCTAssertTrue(input.contains("RunnerRuby18TextInputCompat.enable_text_input"))
        XCTAssertTrue(input.contains("def self.consume_pending_text_into(window)"))
        XCTAssertTrue(input.contains("RunnerRuby18TextInputCompat.update_native_window"))
        XCTAssertTrue(input.contains("@text_input_owners"))
        XCTAssertTrue(input.contains("ios_text_input_session_v4"))
        XCTAssertTrue(scriptBootstrap.contains("\"text_input_compat\""))
        XCTAssertFalse(input.contains("pokemon_uranium"))
        // Which keys delete and move is behaviour-tested by
        // tools/test_mobile_text_input.rb (Scripts/ios-engine/test-compat-scripts.py).
        let pendingText = try XCTUnwrap(
            input.range(of: "text_was_inserted = consume_pending_text_into(window)")
        )
        let cursorRefresh = try XCTUnwrap(
            input.range(
                of: "window.refresh",
                range: pendingText.upperBound..<input.endIndex
            )
        )
        XCTAssertLessThan(pendingText.lowerBound, cursorRefresh.lowerBound)
        XCTAssertTrue(input.contains("return if was_active"))
        XCTAssertTrue(input.contains("return if @text_input_active == false"))
        XCTAssertTrue(realideaProcDispatch.contains(
            "RPGMR_REALIDEA_LEGACY_PROC_RETURN_DISPATCH_V1"
        ))
        XCTAssertTrue(realideaProcDispatch.contains("error.reason == :return"))
        XCTAssertTrue(realideaProcDispatch.contains("error.exit_value"))
        XCTAssertTrue(realideaProcDispatch.contains("class Event"))
        XCTAssertTrue(realideaProcDispatch.contains("class HandlerHash"))
        XCTAssertTrue(realideaProcDispatch.contains("module EncounterModifier"))
        XCTAssertTrue(scriptBootstrap.contains("\"realidea_legacy_proc_return\""))

        let binding = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp"
        )
        XCTAssertTrue(binding.contains("normalizeUraniumStringInputConstructor"))
        XCTAssertTrue(binding.contains("scriptIndex != 51"))
        XCTAssertTrue(binding.contains("FileTests v17"))
        XCTAssertTrue(binding.contains(
            "2b5ebb9fabc1d156e5b25c8e82da4c71ed70329e41353e6590de30251dfde7af"
        ))
        XCTAssertTrue(binding.contains("f.send(:initialize, str)"))
        XCTAssertTrue(binding.contains("uranium_string_input_block_constructor_v1"))
        XCTAssertTrue(binding.contains("uranium_user_data_save_root_v1"))
        XCTAssertTrue(binding.contains("System.data_directory.to_s"))
        XCTAssertTrue(binding.contains(
            "alias rpgmr_uranium_get_save_folder_without_user_data getSaveFolder"
        ))
        XCTAssertTrue(binding.contains("uranium_native_snapshot_v1"))
        XCTAssertTrue(binding.contains("save_directory_constructor_remap_v1"))
        XCTAssertTrue(binding.contains("pokemon_opalo_native_tilemap_scroll_v1"))
        XCTAssertTrue(binding.contains("normalizeRealideaAudioUtilities"))
        XCTAssertTrue(binding.contains("scriptIndex != 46"))
        XCTAssertTrue(binding.contains("\"AudioUtilities\""))
        XCTAssertTrue(binding.contains(
            "d00c066a619a0ec8e89cce5cba1a19f29a3143c9bcd583931628aa82e57045c6"
        ))
        XCTAssertTrue(binding.contains("\"file.read(1)[0]\""))
        XCTAssertTrue(binding.contains("\"file.read(1).unpack(\\\"C\\\")[0]\""))
        XCTAssertTrue(binding.contains("realidea_audio_utilities_byte_index_v1"))
        XCTAssertTrue(binding.contains("realidea_audio_utilities_byte_read_v2"))
        XCTAssertTrue(binding.contains("realideaAudioUtilitiesApplications"))
        XCTAssertTrue(binding.contains(
            "Certified Realidea AudioUtilities normalization "
        ))
        XCTAssertTrue(binding.contains("failed: script missing or moved"))
        XCTAssertTrue(binding.contains("realideaAudioUtilitiesApplications != 1"))
        XCTAssertTrue(binding.contains("normalizeRealideaGraphicsDirectoryProbe"))
        XCTAssertTrue(binding.contains("realidea_graphics_directory_probe_v2"))
        XCTAssertTrue(binding.contains("realideaGraphicsProbeApplications"))
        XCTAssertTrue(binding.contains(
            "Certified Realidea SpriteWindow normalization "
        ))
        XCTAssertTrue(binding.contains("realideaGraphicsProbeApplications != 1"))
        XCTAssertTrue(binding.contains(
            "ce2633916ae0baa90ee7c9e6caa4f03008712186b5b632461e3a56da8ff85e67"
        ))
        XCTAssertTrue(binding.contains("return nil if File.directory?(file)"))
        XCTAssertTrue(binding.contains("normalizeRealideaModularMenu"))
        XCTAssertTrue(binding.contains("realidea_modular_menu_proc_return_v1"))
        XCTAssertTrue(binding.contains("realidea_legacy_proc_return_dispatch_v1"))
        XCTAssertTrue(binding.contains("scriptIndex != 186"))
        XCTAssertTrue(binding.contains("\"Modular_Menu\""))
        XCTAssertTrue(binding.contains(
            "f66917088bfe7fab347a9306f46f5148e46d73585fc4176856e4b0aacc66a038"
        ))
        XCTAssertTrue(binding.contains("\"proc{ return \""))
        XCTAssertTrue(binding.contains("realideaModularMenuApplications != 1"))
        XCTAssertTrue(binding.contains("normalizeRealideaOptionalAttributeRescues"))
        XCTAssertTrue(binding.contains("realidea_optional_attribute_rescue_v1"))
        XCTAssertTrue(binding.contains("normalizeRealideaFileMixinByteReaders"))
        XCTAssertTrue(binding.contains("realidea_file_mixin_byte_readers_v1"))
        XCTAssertTrue(binding.contains("realideaFileMixinApplications"))
        XCTAssertTrue(binding.contains(
            "8e472fe3b36436b7bc7a09624b639ca2da92bc391039a59dac092012eaa52b68"
        ))
        XCTAssertTrue(binding.contains(
            "ret=ret.unpack(\\\"C\\\")[0] if ret.is_a?(String)"
        ))
        XCTAssertTrue(binding.contains(
            "i=i.unpack(\\\"C\\\")[0] if i.is_a?(String)"
        ))
        XCTAssertTrue(binding.contains(
            "prepareRealideaOptionalAttributeRescues"
        ))
        XCTAssertTrue(binding.contains("if (applications != 3)"))
        XCTAssertTrue(binding.contains(
            "Publish only after all three certified sources passed every gate"
        ))
        XCTAssertTrue(binding.contains(
            "ff0b37278e4f5c66f20f5f0e0868eb42703f9d834a91ec0a34b527c7f1472bdd"
        ))
        XCTAssertTrue(binding.contains(
            "8bc869e8a19f0ccab9da7c8e97703ad615965a3f12a90b52dd9279eefe8e61b4"
        ))
        XCTAssertTrue(binding.contains(
            "9aa24ba914b9fcebeed3681c254d5adb9edf197855553bcb4d6bddaee2c92dd1"
        ))
        let win32 = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/scripts/preload/win32_wrap.rb"
        )
        XCTAssertTrue(win32.contains("module Rubyscreen"))
        XCTAssertTrue(win32.contains("class TakeScreenshot"))
        XCTAssertTrue(win32.contains("normalized_path = path.to_s.gsub('\\\\', '/')"))
        XCTAssertTrue(win32.contains("Graphics.screenshot(normalized_path)"))
        let fixture = try repositorySource(
            "Tests/Fixtures/Uranium/FileTests-v17-string-input.rb"
        )
        XCTAssertTrue(fixture.contains("f.send(:initialize, str)"))
        XCTAssertTrue(fixture.contains("alias open new"))
        XCTAssertFalse(fixture.contains("f = super"))
        let saveRootFixture = try repositorySource(
            "Tests/Fixtures/Uranium/FileTests-v17-user-data-root.rb"
        )
        XCTAssertTrue(saveRootFixture.contains("/host/UserData/Uranium.rxdata"))
        let realideaFixture = try repositorySource(
            "Tests/Fixtures/Realidea/SpriteWindow-directory-probe.rb"
        )
        XCTAssertTrue(realideaFixture.contains("File.directory?(file)"))
    }

    func testRubyFacingGraphicsGateIsLongjmpSafe() throws {
        let utility = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/binding/binding-util.h"
        )
        XCTAssertTrue(utility.contains("GFX_RUBY_GUARD"))
        XCTAssertTrue(utility.contains("rb_ensure("))
        XCTAssertTrue(utility.contains("gfxRubyGuardEnsure"))
        XCTAssertTrue(utility.contains("raiseRbExc(context.exception)"))

        for path in [
            "viewport-binding.cpp",
            "tilemap-binding.cpp",
            "tilemapvx-binding.cpp",
            "sprite-binding.cpp",
            "plane-binding.cpp",
            "window-binding.cpp",
            "windowvx-binding.cpp",
            "graphics-binding.cpp",
            "viewportelement-binding.h",
        ] {
            let source = try repositorySource(
                "ThirdParty/mkxp-z-apple-mobile/binding/\(path)"
            )
            XCTAssertFalse(
                source.contains("GFX_LOCK"),
                "\(path) no debe mantener un raw GFX_LOCK alrededor de APIs Ruby"
            )
            XCTAssertFalse(
                source.contains("GFX_UNLOCK"),
                "\(path) no debe depender de destructores C++ ante longjmp"
            )
        }

        let graphics = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp"
        )
        XCTAssertTrue(graphics.contains("mkxp_endPresentation();\n        throw;"))
    }

    func testIOSLibraryKeepsOneDocumentImporterAndStableArtworkDuringTransitions() throws {
        let library = try repositorySource("Sources/IOSApp/IOSLibraryView.swift")
        let importerCount = library.components(separatedBy: ".fileImporter(").count - 1

        XCTAssertEqual(importerCount, 1, "Folder and artwork selection must share one presenter.")
        XCTAssertTrue(library.contains("IOSDocumentImportRequest"))
        XCTAssertTrue(library.contains("beginGameFolderImport"))
        XCTAssertTrue(library.contains(".fgOnChange(of: activeGame?.id)"))
        XCTAssertTrue(library.contains("synchronizeLibraryActivityPhase()"))
        XCTAssertTrue(library.contains("if activeGame != nil"))
        XCTAssertTrue(library.contains("Color.black.ignoresSafeArea()"))
        XCTAssertTrue(library.contains(".task(id: request)"))
        XCTAssertTrue(library.contains("IOSArtworkMemoryPressureCoordinator.shared"))
        XCTAssertTrue(library.contains("memoryPressure.isSuppressed"))
        XCTAssertTrue(library.contains("reloadGeneration &+= 1"))
        XCTAssertTrue(library.contains("let backoffSeconds = min("))
        XCTAssertTrue(library.contains("scheduleArtworkResume(after: .seconds(backoffSeconds))"))
        let memoryResumeStart = try XCTUnwrap(
            library.range(of: "private func resumeArtworkAfterMemoryPressure()")
        )
        let memoryResumeEnd = try XCTUnwrap(
            library.range(of: "private func scheduleArtworkResume(",
                          range: memoryResumeStart.upperBound..<library.endIndex)
        )
        XCTAssertTrue(library[memoryResumeStart.lowerBound..<memoryResumeEnd.lowerBound]
            .contains("scheduleArtworkResume(after: .zero)"))
        XCTAssertFalse(library.contains("purgeGeneration"))
        XCTAssertFalse(library.contains("isRecoveringFromMemoryPurge"))
        XCTAssertFalse(library.contains("Task.sleep(for: .milliseconds(350))"))
        XCTAssertFalse(library.contains("artworkLoadTask"))
        XCTAssertTrue(library.contains("image = nil"))
        XCTAssertFalse(library.contains(".searchable(text: $searchText, prompt: \"Buscar juegos\")"))
        XCTAssertTrue(library.contains("catch is CancellationError"))
        let screens = try repositorySource("Sources/IOSApp/IOSValleyLibrary.swift")
        XCTAssertTrue(screens.contains(".disabled(progress?.phase == .publishing)"))

        let runtime = try repositorySource("Sources/IOSApp/IOSGameRuntimeModel.swift")
        XCTAssertTrue(runtime.contains("private var activeLaunchGeneration: UUID?"))
        XCTAssertTrue(runtime.contains("guard canContinueLaunch(launchGeneration) else"))
        XCTAssertTrue(runtime.contains("activeLaunchGeneration = nil"))

        let saveKeeping = try repositorySource("Sources/PlayerCore/SaveKeeping.swift")
        XCTAssertTrue(saveKeeping.contains("let topologyChanged = observed.isDirectory"))
        XCTAssertTrue(saveKeeping.contains("events.intersection([.rename, .delete]).isEmpty"))
        XCTAssertTrue(saveKeeping.contains("asyncAfter(deadline: .now() + .seconds(1)"))

        let session = try repositorySource("Sources/IOSRuntimeKit/IOSRuntimeSession.swift")
        XCTAssertTrue(session.contains("if !hasHandedGameToNativeEngine"))
        XCTAssertTrue(session.contains("preparationGeneration == generation"))
    }

    func testManualArtworkAndGameplayUseOwnedCancelableTasks() throws {
        let library = try repositorySource("Sources/IOSApp/IOSLibraryView.swift")
        let cache = try repositorySource("Sources/IOSApp/IOSGameArtworkCache.swift")

        XCTAssertTrue(library.contains("beginPadArtworkOperation(for: gameID)"))
        XCTAssertTrue(library.contains("padArtworkTask == nil"))
        XCTAssertTrue(library.contains("padLaunchGeneration == launchGeneration"))
        XCTAssertTrue(library.contains("private func beginGameplay(_ game: IOSImportedGame)"))
        XCTAssertTrue(library.contains("beginGameplay(game)"))
        XCTAssertTrue(library.contains("if activeGame != nil"))
        XCTAssertTrue(library.contains("selectedGameID == gameID && !isShowingSettings"))
        XCTAssertTrue(library.contains("artworkMemoryPressure.suppress()"))
        XCTAssertTrue(library.contains("await IOSGameArtworkCache.shared.waitUntilReady()"))
        XCTAssertFalse(library.contains("Task { await library.setManualArtwork"))
        XCTAssertFalse(library.contains("Task { await library.restoreAutomaticArtwork"))
        XCTAssertFalse(library.contains("Task { await library.rescanArtwork"))
        XCTAssertTrue(cache.contains("func waitUntilReady() async"))
        XCTAssertTrue(cache.contains("catch {\n                return !isPurging"))
    }

    func testPokemonAnilMobileUpdaterExplainsTheSupportedImportFlow() throws {
        // The updater bridge lives in the engine's Ruby input layer and is
        // verified by behaviour (empty stream, one notice that explains the
        // import flow, telemetry, no process, exact path matching). iOS unit
        // tests cannot start Ruby, so this test pins where that behaviour runs:
        // the engine scenarios, their runner and the macOS test that executes
        // them on every XCTest run.
        let scenarios = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/tools/test_input_layer.rb"
        )
        XCTAssertTrue(scenarios.contains("def self.scenario_anil_updater_bridge"))
        XCTAssertTrue(scenarios.contains("def self.scenario_other_profile_keeps_processes"))
        XCTAssertTrue(scenarios.contains(
            "'RGSS Ruby telemetry: host_update_request game=pokemon_anil platform=ios'"
        ))

        let runner = try repositorySource("Scripts/ios-engine/test-input-layer.py")
        XCTAssertTrue(runner.contains("tools/test_input_layer.rb"))

        let macTests = try repositorySource("Tests/RPGMakerRunnerTests/EngineDetectorTests.swift")
        XCTAssertTrue(macTests.contains("runIOSInputLayerScenario(\"anil_updater_bridge\")"))
    }

    func testXcodeBuildAutomaticallyRejectsAndRebuildsStaleBindings() throws {
        let project = try repositorySource("project.yml")
        let bootstrap = try repositorySource(
            "Scripts/ios-engine/bootstrap-native-deps.sh"
        )
        let ensure = try repositorySource(
            "Scripts/ios-engine/ensure-native-deps-current.sh"
        )
        let linkedVerifier = try repositorySource(
            "Scripts/ios-engine/verify-linked-native-engine.sh"
        )
        let mobileBinding = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp"
        )

        XCTAssertTrue(project.contains("Synchronize Native iOS Engine"))
        XCTAssertTrue(project.contains("Verify Linked Native iOS Engine"))
        XCTAssertTrue(bootstrap.contains("expected_fingerprint"))
        XCTAssertTrue(bootstrap.contains("RPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT"))
        XCTAssertTrue(bootstrap.contains(
            "RPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT=\\x27"
        ))
        XCTAssertTrue(bootstrap.contains("RPGMR_NATIVE_ENGINE_COMMIT=\\x27"))
        XCTAssertFalse(bootstrap.contains(
            "RPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT='"
        ))
        XCTAssertFalse(bootstrap.contains("RPGMR_NATIVE_ENGINE_COMMIT='"))
        XCTAssertEqual(
            bootstrap.components(
                separatedBy: "install_binding_build_guard \"$empo_common_make\""
            ).count - 1,
            2,
            "El bootstrap limpio y el incremental deben compartir el mismo escape"
        )
        XCTAssertTrue(bootstrap.contains("install_ruby19_build_guard()"))
        XCTAssertEqual(
            bootstrap.components(
                separatedBy: "install_ruby19_build_guard \"$empo_common_make\""
            ).count - 1,
            2,
            "La ruta limpia e incremental deben impedir archivos Ruby 1.9 parciales"
        )
        XCTAssertTrue(bootstrap.contains("--with-baseruby=\\x27ruby --disable=gems\\x27"))
        XCTAssertTrue(bootstrap.contains("libruby19-static\\.a"))
        XCTAssertTrue(bootstrap.contains("set -e; cd"))
        XCTAssertTrue(bootstrap.contains("uranium_native_snapshot_v1"))
        XCTAssertTrue(bootstrap.contains("realidea_audio_utilities_byte_index_v1"))
        XCTAssertTrue(bootstrap.contains("realidea_audio_utilities_byte_read_v2"))
        XCTAssertTrue(bootstrap.contains("realidea_graphics_directory_probe_v2"))
        XCTAssertTrue(bootstrap.contains("realidea_modular_menu_proc_return_v1"))
        XCTAssertTrue(bootstrap.contains("realidea_legacy_proc_return_dispatch_v1"))
        XCTAssertTrue(bootstrap.contains("realidea_optional_attribute_rescue_v1"))
        XCTAssertTrue(bootstrap.contains("realidea_file_mixin_byte_readers_v1"))
        XCTAssertTrue(bootstrap.contains("ios_text_input_session_v3"))
        XCTAssertTrue(bootstrap.contains("save_directory_constructor_remap_v1"))
        XCTAssertTrue(bootstrap.contains("pokemon_opalo_native_tilemap_scroll_v1"))
        XCTAssertTrue(bootstrap.contains("uranium_user_data_save_root_v1"))
        XCTAssertTrue(ensure.contains("--bindings-only"))
        XCTAssertTrue(linkedVerifier.contains("realidea_audio_utilities_byte_index_v1"))
        XCTAssertTrue(linkedVerifier.contains("realidea_audio_utilities_byte_read_v2"))
        XCTAssertTrue(linkedVerifier.contains("realidea_graphics_directory_probe_v2"))
        XCTAssertTrue(linkedVerifier.contains("realidea_modular_menu_proc_return_v1"))
        XCTAssertTrue(linkedVerifier.contains("realidea_legacy_proc_return_dispatch_v1"))
        XCTAssertTrue(linkedVerifier.contains("realidea_optional_attribute_rescue_v1"))
        XCTAssertTrue(linkedVerifier.contains("realidea_file_mixin_byte_readers_v1"))
        XCTAssertTrue(linkedVerifier.contains("ios_text_input_session_v3"))
        XCTAssertTrue(mobileBinding.contains("\"ios_text_input_session_v3;\""))
        XCTAssertTrue(linkedVerifier.contains("uranium_string_input_block_constructor_v1"))
        XCTAssertTrue(linkedVerifier.contains("uranium_user_data_save_root_v1"))
        XCTAssertTrue(linkedVerifier.contains("uranium_native_snapshot_v1"))
        XCTAssertTrue(linkedVerifier.contains("save_directory_constructor_remap_v1"))
        XCTAssertTrue(linkedVerifier.contains("pokemon_opalo_native_tilemap_scroll_v1"))
    }

    func testXcodeBuildGeneratesAndVerifiesAnInstalledRuntimeIdentity() throws {
        let project = try repositorySource("project.yml")
        let generator = try repositorySource(
            "Scripts/ios-engine/generate-runtime-build-identity.sh"
        )
        let verifier = try repositorySource(
            "Scripts/ios-engine/verify-linked-native-engine.sh"
        )
        let session = try repositorySource(
            "Sources/IOSRuntimeKit/IOSRuntimeSession.swift"
        )

        let generationOffset = try XCTUnwrap(
            project.range(of: "Generate iOS Runtime Build Identity")
        ).lowerBound
        let verificationOffset = try XCTUnwrap(
            project.range(of: "Verify Linked Native iOS Engine")
        ).lowerBound
        XCTAssertLessThan(generationOffset, verificationOffset)
        for required in [
            "RPGMRRuntimeBuildIdentity.json",
            "rootCommit",
            "rootSourceFingerprint",
            "mobileEngineCommit",
            "bindingSourceFingerprint",
            "linkedNativeArtifactSetFingerprint",
            "nativeCapabilities",
        ] {
            XCTAssertTrue(generator.contains(required), "Falta \(required)")
            XCTAssertTrue(verifier.contains(required), "No se verifica \(required)")
        }
        XCTAssertTrue(generator.contains("CFBundleShortVersionString"))
        XCTAssertTrue(generator.contains("CFBundleVersion"))
        XCTAssertTrue(generator.contains("mkxp18-merged.o.json"))
        XCTAssertTrue(generator.contains("mkxp19-merged.o.json"))
        XCTAssertTrue(generator.contains("mkxp31-merged.o.json"))
        XCTAssertTrue(generator.contains("native-artifact-set-fingerprint.sh"))
        XCTAssertTrue(verifier.contains("native-artifact-set-fingerprint.sh"))
        XCTAssertTrue(verifier.contains("mkxp_get_script_binding_18"))
        XCTAssertTrue(verifier.contains("mkxp_get_script_binding_19"))
        XCTAssertTrue(verifier.contains("mkxp_get_script_binding_31"))
        XCTAssertTrue(generator.contains(
            "realidea_initial_framebuffer_512x384_v1"
        ))
        XCTAssertTrue(verifier.contains(
            "realidea_initial_framebuffer_512x384_v1"
        ))
        XCTAssertTrue(verifier.contains(
            "[ \"$capability_count\" -ge 23 ]"
        ))
        XCTAssertTrue(generator.contains(
            "runtime_configuration_attestation_v1"
        ))
        XCTAssertTrue(verifier.contains(
            "runtime_configuration_attestation_v1"
        ))
        XCTAssertTrue(session.contains("IOSRuntimeBuildIdentityExpectation.load()"))
        XCTAssertTrue(session.contains("runtimeBuildIdentityInvalid"))
        XCTAssertTrue(session.contains("buildIdentityExpectation.resolve"))
    }

    func testNativeIdentityFingerprintCoversRuntimeSourcesToolchainAndExactObjects() throws {
        let fingerprint = try repositorySource(
            "Scripts/ios-engine/native-binding-fingerprint.sh"
        )
        let bootstrap = try repositorySource(
            "Scripts/ios-engine/bootstrap-native-deps.sh"
        )
        let artifactSet = try repositorySource(
            "Scripts/ios-engine/native-artifact-set-fingerprint.sh"
        )

        for directory in [
            "src/perspective",
            "scripts/preload",
            "scripts/postload",
            "assets",
        ] {
            XCTAssertTrue(
                fingerprint.contains(directory),
                "La huella no cubre \(directory)"
            )
        }
        for sourceExtension in [
            "*.c",
            "*.cpp",
            "*.m",
            "*.mm",
            "*.h",
            "*.hpp",
            "*.rb",
            "*.json",
            "*.ttf",
        ] {
            XCTAssertTrue(
                fingerprint.contains(sourceExtension),
                "La huella no cubre \(sourceExtension)"
            )
        }
        XCTAssertTrue(fingerprint.contains("RPGMR_NATIVE_BUILD_RECIPE"))
        XCTAssertTrue(fingerprint.contains("compiler-version="))
        XCTAssertTrue(fingerprint.contains("sdk-build="))
        XCTAssertTrue(bootstrap.contains("sha256-native-tree-toolchain-v2"))
        XCTAssertTrue(bootstrap.contains("\"schemaVersion\": 2"))
        XCTAssertTrue(bootstrap.contains("linkedArtifactSetFingerprint"))
        XCTAssertTrue(bootstrap.contains("MKXPZ_RUNTIME_SOURCE_DEPS"))
        XCTAssertTrue(bootstrap.contains(
            "\"$fingerprint\" sourceFingerprint"
        ))
        XCTAssertTrue(artifactSet.contains(
            "\"$source_fingerprint\" sourceFingerprint"
        ))

        for object in [
            "mkxp18-merged.o",
            "mkxp19-merged.o",
            "mkxp31-merged.o",
        ] {
            XCTAssertTrue(artifactSet.contains(object))
            XCTAssertTrue(artifactSet.contains("shasum -a 256 \"$artifact\""))
        }
    }

    func testPerspectiveRendererCoreIsCompiledWithEveryRubyBinding() throws {
        // The pixel core lives in src/perspective (fingerprinted above) and
        // reaches the per-Ruby binding objects through one binding unit, so
        // both binding pipelines compile it without a separate source list.
        let unit = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/binding/perspective-core-unit.cpp"
        )
        let mri = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp"
        )
        let scriptBootstrap = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/binding/script-bootstrap.cpp"
        )
        let coreDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ThirdParty/mkxp-z-apple-mobile/src/perspective")
        let coreSources = try FileManager.default
            .contentsOfDirectory(atPath: coreDirectory.path)
            .filter { $0.hasSuffix(".cpp") }
        XCTAssertFalse(coreSources.isEmpty)
        for source in coreSources {
            XCTAssertTrue(
                unit.contains("#include \"../src/perspective/\(source)\""),
                "El núcleo de perspectiva no compila \(source)"
            )
        }
        XCTAssertTrue(mri.contains("perspectiveBindingInit();"))
        XCTAssertTrue(scriptBootstrap.contains("\"perspective_map_bridge\""))
    }

    func testMouseWheelCannotEnterFingerArrayAndUIKitMouseUsesTopLeftRect()
        throws {
        let eventThread = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/eventthread.cpp"
        )
        let input = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/input/input.cpp"
        )
        let processingStart = try XCTUnwrap(
            eventThread.range(of: "/* Now process the rest */")
        )
        let wheelStart = try XCTUnwrap(
            eventThread.range(
                of: "case SDL_MOUSEWHEEL :",
                range: processingStart.upperBound..<eventThread.endIndex
            )
        )
        let fingerStart = try XCTUnwrap(
            eventThread.range(
                of: "case SDL_FINGERDOWN :",
                range: wheelStart.upperBound..<eventThread.endIndex
            )
        )
        let wheelBlock =
            eventThread[wheelStart.lowerBound..<fingerStart.lowerBound]
        XCTAssertTrue(
            wheelBlock.contains("break;"),
            "SDL_MOUSEWHEEL no puede reinterpretarse como SDL_TouchFingerEvent."
        )

        let fingerMotion = try XCTUnwrap(
            eventThread.range(
                of: "case SDL_FINGERMOTION :",
                range: fingerStart.upperBound..<eventThread.endIndex
            )
        )
        let fingerDownBlock =
            eventThread[fingerStart.lowerBound..<fingerMotion.lowerBound]
        XCTAssertTrue(fingerDownBlock.contains("break;"))
        XCTAssertTrue(fingerDownBlock.contains("touchState.fingers[i].x"))
        XCTAssertTrue(fingerDownBlock.contains("touchState.fingers[i].y"))

        XCTAssertGreaterThanOrEqual(
            input.components(
                separatedBy: "mkxp_getEmbeddedSurfaceMetrics("
            ).count - 1,
            2
        )
        XCTAssertTrue(input.contains(
            "usesTopLeftSurfaceCoordinates"
        ))
        XCTAssertTrue(input.contains(
            "? logicalGameY\n        : rtData.screenOffset.y"
        ))
    }

    func testProjectLetsXcodeSignTheMacAppForDebuggerAttachment() throws {
        let project = try repositorySource("project.yml")

        let launcherStart = try XCTUnwrap(
            project.range(of: "\n  AppleLauncher:\n    type: application")
        )
        let iosRuntimeStart = try XCTUnwrap(
            project.range(
                of: "\n  IOSRuntimeKit:\n",
                range: launcherStart.upperBound..<project.endIndex
            )
        )
        let launcher = project[launcherStart.lowerBound..<iosRuntimeStart.lowerBound]
        XCTAssertFalse(launcher.contains("CODE_SIGNING_ALLOWED: NO"))
        XCTAssertFalse(launcher.contains("CODE_SIGNING_REQUIRED: NO"))
        XCTAssertTrue(launcher.contains("ENABLE_HARDENED_RUNTIME: YES"))
    }

    func testBridgeAlwaysReportsAnExplicitLinkState() {
        switch NativeEngineBridge.linkStatus {
        case .linked(let contractVersion):
            XCTAssertGreaterThanOrEqual(contractVersion, 21)
        case .unlinked(let missingSymbol):
            XCTAssertTrue(missingSymbol.hasPrefix("mkxp_"))
        }
    }

    func testBridgeRequiresRuntimeBuildManifestSymbols() {
        for symbol in [
            "mkxp_getActiveBindingSourceFingerprint",
            "mkxp_getActiveBindingSourceRevision",
            "mkxp_getActiveBindingCapabilities",
            "mkxp_getHostCapabilities",
            "mkxp_updateEmbeddedSurfaceMetrics",
            "mkxp_getGraphicsMetricsAppliedGeneration",
            "mkxp_requestAudioRecovery",
            "mkxp_setAudioRecoveryFailedCallback",
            "mkxp_beginSurfaceMutation",
            "mkxp_endSurfaceMutation",
            "mkxp_setDirectPointerEnabled",
            "mkxp_injectPointerEvent",
            "mkxp_cancelPointerEvent",
            "mkxp_invalidatePointerInputForSurfaceMutation",
            "mkxp_setDebugLogPath",
            "mkxp_debugLogEnabled",
            "mkxp_setRuntimeTimeScaleMillis",
            "mkxp_getRuntimeTimeScaleMillis",
            "mkxp_isRuntimeConfigurationAttestationReady",
            "mkxp_getRuntimeConfigurationAttestationSchemaVersion",
            "mkxp_getRuntimeConfigurationAttestationGeneration",
            "mkxp_isRuntimeConfigurationAttestationCertifiable",
            "mkxp_getRuntimeConfigurationAttestation",
            "mkxp_getFrameTimingSnapshot",
            "mkxp_setFrameDiagnosticsEnabled",
            "mkxp_setRuntimeDiagnosticContext",
            "mkxp_setRuntimeEnvironment",
            "mkxp_updateDisplayTiming",
            "mkxp_requestKeyboardVisibility",
            "mkxp_setKeyboardPresented",
            "mkxp_isKeyboardPresented",
        ] {
            XCTAssertTrue(NativeEngineBridge.requiredEngineSymbols.contains(symbol))
        }
    }

    func testDirectPointerAdmissionReassertsUntilUIKitAndNativeAreReady()
        throws {
        let surface = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSGameSurface.swift"
        )
        let binding = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSNativePlatformBinding.swift"
        )
        let player = try repositorySource(
            "Sources/IOSApp/IOSGamePlayerView.swift"
        )

        XCTAssertTrue(
            surface.contains("if didChange || enabled"),
            "Un ON idéntico debe volver a cruzar el puente si el primer enlace nativo llegó tarde."
        )
        XCTAssertTrue(surface.contains("isHostDirectPointerReady"))
        XCTAssertTrue(surface.contains("isNativeDirectPointerEnabled"))
        XCTAssertTrue(
            binding.contains(
                "setDirectPointerEnabled(\n            lifecycle.gameSurface.isDirectPointerEnabled"
            ),
            "El binding debe recuperar un ON solicitado antes de instalarse."
        )
        XCTAssertTrue(
            binding.contains("nativeDirectPointerEnabledDidChange(enabled)"),
            "El deseo Swift no cuenta como listo sin ACK síncrono del bridge."
        )
        XCTAssertTrue(
            binding.contains("nativeDirectPointerEnabledDidChange(false)"),
            "Un bridge ausente o fallido debe cerrar la admisión."
        )
        XCTAssertTrue(
            player.contains(
                "if lifecycle.gameSurface.isDirectPointerReady"
            ),
            "El reconciliador no debe detenerse sólo porque el interruptor esté ON."
        )
    }

    func testEffectiveRuntimeAttestationIsPublishedAfterOverridesAndBeforeThreadData() throws {
        let main = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/main.cpp"
        )
        let attestation = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/runtime_configuration_attestation.h"
        )
        let bridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )
        let probe = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/tests/runtime-configuration-attestation/runtime-configuration-attestation-probe.cpp"
        )
        let session = try repositorySource(
            "Sources/IOSRuntimeKit/IOSRuntimeSession.swift"
        )
        let adapterHeader = try repositorySource(
            "Sources/IOSRuntimeKit/NativeBridge/RPGMRNativeBridge.h"
        )
        let adapter = try repositorySource(
            "Sources/IOSRuntimeKit/NativeBridge/RPGMRNativeBridge.c"
        )
        let nativeBridge = try repositorySource(
            "Sources/IOSRuntimeKit/NativeBridge/NativeEngineBridge.swift"
        )

        let read = try XCTUnwrap(main.range(of: "conf.read(argc, argv);"))
        let hostFPS = try XCTUnwrap(
            main.range(
                of: "conf.fixedFramerate = hostFixedFramerate;",
                range: read.upperBound..<main.endIndex
            )
        )
        let syntax = try XCTUnwrap(
            main.range(
                of: "initSyntaxTransform(conf);",
                range: hostFPS.upperBound..<main.endIndex
            )
        )
        let display = try XCTUnwrap(
            main.range(
                of: "conf.syncToRefreshrate = false;",
                range: syntax.upperBound..<main.endIndex
            )
        )
        let publish = try XCTUnwrap(
            main.range(
                of: "mkxp_publishRuntimeConfigurationAttestation(",
                range: display.upperBound..<main.endIndex
            )
        )
        let threadData = try XCTUnwrap(
            main.range(
                of: "RGSSThreadData rtData(",
                range: publish.upperBound..<main.endIndex
            )
        )
        XCTAssertLessThan(read.lowerBound, hostFPS.lowerBound)
        XCTAssertLessThan(hostFPS.lowerBound, syntax.lowerBound)
        XCTAssertLessThan(syntax.lowerBound, display.lowerBound)
        XCTAssertLessThan(display.lowerBound, publish.lowerBound)
        XCTAssertLessThan(publish.lowerBound, threadData.lowerBound)

        for required in [
            "conf.raw.stringify()",
            "rawConfigurationJSON",
            "fixedFramerate",
            "syncToRefreshrate",
            "vsync",
            "frameSkip",
            "selectedRubyVariant",
            "networkPolicy",
            "audioOutputLimiter",
            "bindingSourceFingerprint",
            "displayRefreshRate",
            "StablePathCanonicalizer",
            "dependencyRecord(",
            "sha256Path(",
            "installed_bundle_sha256",
            "managed_runtime_sha256",
            "gameContentFingerprintAlgorithm",
            "gameLeaseMarkerMatchesFingerprint(",
            "managed_auto_patches_probe",
            "game_auto_patches_probe",
            "engine_shader_set",
            "engine_fallback_font",
            "engine_controller_database",
            "unsealed_external_path:",
            "certificationEligible",
        ] {
            XCTAssertTrue(
                attestation.contains(required),
                "Falta en attestation efectiva: \(required)"
            )
        }
        XCTAssertTrue(bridge.contains(
            "s_runtimeConfigurationAttestation.generation = 0;"
        ))
        XCTAssertTrue(bridge.contains(
            "s_runtimeConfigurationAttestation.ready = false;"
        ))
        XCTAssertTrue(main.contains(
            "const auto runtimeOptions = mkxp_copyRuntimeSessionOptions();"
        ))
        for option in [
            "certifiedProfile", "certifiedOffline", "audioOutputLimiter",
            "audioEffectResampler", "audioDiagnostics",
        ] {
            XCTAssertTrue(main.contains("runtimeOptions.\(option)"))
        }
        XCTAssertTrue(bridge.contains(
            "mkxp_setGameContentFingerprint(config->gameContentFingerprint);"
        ))
        XCTAssertTrue(bridge.contains(
            "mkxp_setGameContentFingerprint(nullptr);"
        ))
        XCTAssertTrue(main.contains("mkxp_getGameContentFingerprint()"))
        XCTAssertTrue(adapterHeader.contains(
            "const char *game_content_fingerprint;"
        ))
        XCTAssertTrue(adapter.contains(
            ".gameContentFingerprint = config->game_content_fingerprint"
        ))
        XCTAssertTrue(nativeBridge.contains(
            "configuration.gameContentFingerprint"
        ))
        XCTAssertTrue(probe.contains(
            "forty.canonicalRepresentation != sixty.canonicalRepresentation"
        ))
        XCTAssertTrue(probe.contains("changedRuntime.canonicalRepresentation"))
        XCTAssertTrue(probe.contains("changedBundle.canonicalRepresentation"))
        XCTAssertTrue(probe.contains("changedSoundFont.canonicalRepresentation"))
        XCTAssertTrue(probe.contains(
            "changedManagedPatches.canonicalRepresentation"
        ))
        XCTAssertTrue(probe.contains("gamePatchesFallback.canonicalRepresentation"))
        XCTAssertTrue(probe.contains("assert(!mismatch.certificationEligible);"))
        XCTAssertTrue(probe.contains("assert(!missing.certificationEligible);"))
        XCTAssertTrue(probe.contains("assert(!external.certificationEligible);"))
        XCTAssertTrue(probe.contains("game:/mkxp.json"))
        XCTAssertTrue(probe.contains(
            "bundle:/Assets.bundle/Fonts/liberation.ttf"
        ))

        XCTAssertTrue(session.contains(
            "runtimeAttestationTimeout = .seconds(2)"
        ))
        XCTAssertTrue(session.contains(
            "attestation.generation == 1"
        ))
        XCTAssertTrue(session.contains(
            "nativeCanonicalRepresentation"
        ))
        XCTAssertTrue(session.contains(
            "gameContentFingerprint:\n                    configuration.gameContentFingerprint"
        ))
        let runtimeModel = try repositorySource(
            "Sources/IOSApp/IOSGameRuntimeModel.swift"
        )
        XCTAssertTrue(runtimeModel.contains(
            "gameContentFingerprint: \"\","
        ))
        XCTAssertFalse(session.contains(
            "makeTurboRuntimeConfigurationFingerprint(\n                    nativeConfiguration"
        ))
        XCTAssertEqual(
            NativeRuntimeConfigurationAttestation
                .supportedSchemaVersion,
            1
        )
    }

    func testNativeSessionCarriesCertifiedProfileAndAudioPolicyAcrossBridgeContract() {
        let configuration = NativeEngineSessionConfiguration(
            managedConfigurationURL: URL(fileURLWithPath: "/tmp/mkxp.json"),
            userDataURL: URL(fileURLWithPath: "/tmp/user"),
            rubyVersion: .ruby31,
            syntaxTransformMode: .disabled,
            certifiedProfileIdentifier: "pokemon_nova",
            gameContentFingerprint: String(repeating: "a", count: 64),
            audioOutputLimiterEnabled: true,
            audioEffectResampler: "bsinc24",
            audioDiagnosticsEnabled: true
        )

        XCTAssertEqual(configuration.certifiedProfileIdentifier, "pokemon_nova")
        XCTAssertEqual(
            configuration.gameContentFingerprint,
            String(repeating: "a", count: 64)
        )
        XCTAssertTrue(configuration.audioOutputLimiterEnabled)
        XCTAssertEqual(configuration.audioEffectResampler, "bsinc24")
        XCTAssertTrue(configuration.audioDiagnosticsEnabled)
    }

    func testBridgeRequiresPostSDLTeardownCallback() {
        XCTAssertTrue(
            NativeEngineBridge.requiredEngineSymbols.contains(
                "mkxp_setEngineTeardownCompletedCallback"
            )
        )
        XCTAssertTrue(
            NativeEngineBridge.requiredEngineSymbols.contains(
                "mkxp_setEngineTeardownProgressCallback"
            )
        )
        XCTAssertTrue(
            NativeEngineBridge.requiredEngineSymbols.contains(
                "mkxp_setSurfaceDetachmentRequestedCallback"
            )
        )
        XCTAssertEqual(
            NativeEngineEvent.engineTeardownCompleted,
            .engineTeardownCompleted
        )
        XCTAssertEqual(IOSRuntimeTeardownStage.requested.rawValue, 0)
        XCTAssertEqual(IOSRuntimeTeardownStage.joiningRGSS.rawValue, 4)
        XCTAssertEqual(IOSRuntimeTeardownStage.waitingForSurfaceDetachment.rawValue, 5)
        XCTAssertEqual(IOSRuntimeTeardownStage.stalled.rawValue, 9)
    }

    func testActiveAudioTeardownAndSystemStallsHaveNativeRegressionGuards() throws {
        let lifecycle = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSPlatformLifecycleController.swift"
        )
        let audioSession = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSAudioSessionController.swift"
        )
        let bridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )
        let bridgeHeader = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.h"
        )
        let graphics = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp"
        )
        let audioStream = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/audio/alstream.h"
        )
        let eventThread = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/eventthread.cpp"
        )
        let sdlKeyboardPatch = try repositorySource(
            "Patches/SDL2-iOS-keyboard.patch"
        )
        let player = try repositorySource("Sources/IOSApp/IOSGamePlayerView.swift")

        let begin = try XCTUnwrap(lifecycle.range(of: "public func beginEngineTeardown()"))
        let complete = try XCTUnwrap(
            lifecycle.range(of: "public func completeEngineTeardown(", range: begin.upperBound..<lifecycle.endIndex)
        )
        let screenshot = try XCTUnwrap(
            lifecycle.range(of: "public func handleSystemScreenshot()", range: complete.upperBound..<lifecycle.endIndex)
        )
        let beginBody = lifecycle[begin.lowerBound..<complete.lowerBound]
        let completeBody = lifecycle[complete.lowerBound..<screenshot.lowerBound]

        XCTAssertFalse(beginBody.contains("audioSession.deactivate()"))
        XCTAssertTrue(completeBody.contains("audioSession.deactivate()"))
        XCTAssertTrue(audioSession.contains("setPreferredSampleRate(48_000)"))
        XCTAssertTrue(audioSession.contains("setPreferredIOBufferDuration(1_024.0 / 48_000.0)"))
        XCTAssertTrue(audioSession.contains("public func activate() -> Bool"))
        XCTAssertTrue(lifecycle.contains("public func nativeEngineDidPause()"))
        XCTAssertTrue(lifecycle.contains("deactivateAudioForBackground()"))
        XCTAssertTrue(lifecycle.contains("resumeAfterAudioActivation()"))
        XCTAssertTrue(bridge.contains("s_frameTimingResetRequested"))
        XCTAssertFalse(bridge.contains("s_textInputNeedsFirstEditTimingReset"))
        let textInputOpen = try XCTUnwrap(
            bridge.range(of: "void mkxp_fireTextInputModeCallback(int active)")
        )
        let textInputEdit = try XCTUnwrap(
            bridge.range(
                of: "void mkxp_recordTextInputEdit",
                range: textInputOpen.upperBound..<bridge.endIndex
            )
        )
        XCTAssertTrue(
            bridge[textInputOpen.lowerBound..<textInputEdit.lowerBound]
                .contains("mkxp_requestFrameTimingReset()")
        )
        XCTAssertTrue(
            bridge[textInputOpen.lowerBound..<textInputEdit.lowerBound]
                .contains("if (desired && !wasActive)")
        )
        XCTAssertTrue(
            bridge[textInputOpen.lowerBound..<textInputEdit.lowerBound]
                .contains("s_textInputModeCb.fire(active)")
        )
        XCTAssertTrue(sdlKeyboardPatch.contains("UIKitTextCallback"))
        for signpost in [
            "NativeTextInjectionCallback",
            "SDLTextInputEvent",
            "InputGetsConsume",
            "RubyTextMutation",
            "TextInputFirstReflectedFrame",
        ] {
            XCTAssertTrue(
                bridge.contains(signpost),
                "Falta el signpost privado de teclado \(signpost)"
            )
        }
        XCTAssertTrue(bridgeHeader.contains("#pragma GCC visibility push(default)"))
        XCTAssertTrue(bridgeHeader.contains("#pragma GCC visibility pop"))
        XCTAssertTrue(graphics.contains("mkxp_takeFrameTimingResetRequest()"))
        XCTAssertTrue(graphics.contains("nominalLogicalTickSeconds("))
        XCTAssertTrue(graphics.contains("logicalDeltaSeconds("))
        XCTAssertTrue(graphics.contains("p->fpsLimiter.rebase();"))
        XCTAssertTrue(graphics.contains("p->rebaseAverageFrameClock(now);"))
        XCTAssertTrue(audioStream.contains("#define STREAM_BUFS 6"))
        XCTAssertTrue(eventThread.contains("Swift lifecycle controller is the single iOS owner"))
        XCTAssertTrue(eventThread.contains("Observation-only on iOS"))
        XCTAssertFalse(eventThread.contains("mkxp_requestPause();"))
        XCTAssertFalse(eventThread.contains("mkxp_requestResume();"))
        XCTAssertTrue(player.contains("UIApplication.userDidTakeScreenshotNotification"))
        XCTAssertTrue(
            NativeEngineBridge.requiredEngineSymbols.contains(
                "mkxp_requestFrameTimingReset"
            )
        )
        XCTAssertTrue(
            NativeEngineBridge.requiredEngineSymbols.contains(
                "mkxp_requestPresentationState"
            )
        )
        XCTAssertTrue(
            NativeEngineBridge.requiredEngineSymbols.contains(
                "mkxp_applyPresentationState"
            )
        )
        XCTAssertTrue(graphics.contains("mkxp_beginPresentation()"))
        XCTAssertTrue(graphics.contains("mkxp_isPresentationSuspended()"))
        XCTAssertTrue(bridge.contains("s_presentationMutex"))
        XCTAssertTrue(bridge.contains("s_presentationSuspended"))
    }

    func testSystemLifecycleClosesBeforePauseAndReopensOnlyAfterNativeResumeAck() throws {
        let lifecycle = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSPlatformLifecycleController.swift"
        )
        let pauseMethod = try XCTUnwrap(
            lifecycle.range(of: "private func requestPauseIfNeeded")
        )
        let resumeMethod = try XCTUnwrap(
            lifecycle.range(
                of: "private func requestResumeIfNeeded",
                range: pauseMethod.upperBound..<lifecycle.endIndex
            )
        )
        let pauseBody = lifecycle[pauseMethod.lowerBound..<resumeMethod.lowerBound]
        let gatePolicyStart = try XCTUnwrap(
            lifecycle.range(of: "private func reasonRequiresClosedPresentationGate")
        )
        let closeMethodStart = try XCTUnwrap(
            lifecycle.range(
                of: "private func closePresentationGateIfNeeded",
                range: gatePolicyStart.upperBound..<lifecycle.endIndex
            )
        )
        let gatePolicy = lifecycle[
            gatePolicyStart.lowerBound..<closeMethodStart.lowerBound
        ]
        XCTAssertTrue(gatePolicy.contains(".settingsPresented,"))
        XCTAssertFalse(gatePolicy.contains(
            "case .settingsPresented:\n            false"
        ))
        let reasonCheck = try XCTUnwrap(
            pauseBody.range(of: "reasonRequiresClosedPresentationGate(reason)")
        )
        let close = try XCTUnwrap(
            pauseBody.range(
                of: "closePresentationGateIfNeeded()",
                range: reasonCheck.upperBound..<pauseBody.endIndex
            )
        )
        let pauseEvent = try XCTUnwrap(
            pauseBody.range(
                of: "eventHandler?(.pauseRequested(reason))",
                range: close.upperBound..<pauseBody.endIndex
            )
        )
        XCTAssertLessThan(close.lowerBound, pauseEvent.lowerBound)

        let openMethod = try XCTUnwrap(
            lifecycle.range(
                of: "private func openPresentationGateIfNeeded",
                range: resumeMethod.upperBound..<lifecycle.endIndex
            )
        )
        let resumeBody = lifecycle[
            resumeMethod.lowerBound..<openMethod.lowerBound
        ]
        XCTAssertNotNil(resumeBody.range(of: "eventHandler?(.resumeRequested)"))
        XCTAssertNil(resumeBody.range(of: "openPresentationGateIfNeeded()"))

        let nativeResume = try XCTUnwrap(
            lifecycle.range(of: "public func nativeEngineDidResume()")
        )
        let nativeResumeFailure = try XCTUnwrap(
            lifecycle.range(
                of: "public func nativeEngineResumeFailed",
                range: nativeResume.upperBound..<lifecycle.endIndex
            )
        )
        let nativeResumeBody = lifecycle[
            nativeResume.lowerBound..<nativeResumeFailure.lowerBound
        ]
        let staleGuard = try XCTUnwrap(
            nativeResumeBody.range(
                of: "isPauseTransitionInFlight || isEnginePauseRequested"
            )
        )
        let open = try XCTUnwrap(
            nativeResumeBody.range(
                of: "openPresentationGateIfNeeded()",
                range: staleGuard.upperBound..<nativeResumeBody.endIndex
            )
        )
        XCTAssertLessThan(staleGuard.lowerBound, open.lowerBound)
    }

    func testTerminalLifecycleFaultGuardsEveryAutomaticResumeProducer() throws {
        let lifecycle = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSPlatformLifecycleController.swift"
        )

        for (startMarker, endMarker) in [
            (
                "public func handleApplicationState",
                "public func beginGameplay"
            ),
            (
                "public func dismissGameplaySettings",
                "public func prepareForExternalSystemSettings"
            ),
            (
                "private func handleAudioSessionEvent",
                "private func requestPauseIfNeeded"
            ),
            (
                "private func requestResumeIfNeeded",
                "private func reasonRequiresClosedPresentationGate"
            ),
            (
                "private func resumeAfterAudioActivation",
                "private func deactivateAudioForBackground"
            ),
        ] {
            let start = try XCTUnwrap(lifecycle.range(of: startMarker))
            let end = try XCTUnwrap(
                lifecycle.range(
                    of: endMarker,
                    range: start.upperBound..<lifecycle.endIndex
                )
            )
            let body = lifecycle[start.lowerBound..<end.lowerBound]
            XCTAssertTrue(
                body.contains("hasTerminalFault"),
                "\(startMarker) debe preservar el fallo terminal"
            )
        }
    }

    func testSynchronousPresentationBarrierFailureCannotBeOverwritten() throws {
        let lifecycle = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSPlatformLifecycleController.swift"
        )
        XCTAssertTrue(lifecycle.contains(
            "private func closePresentationGateIfNeeded() -> Bool"
        ))
        XCTAssertTrue(lifecycle.contains(
            "private func openPresentationGateIfNeeded() -> Bool"
        ))

        let pauseStart = try XCTUnwrap(
            lifecycle.range(of: "private func requestPauseIfNeeded")
        )
        let resumeStart = try XCTUnwrap(
            lifecycle.range(
                of: "private func requestResumeIfNeeded",
                range: pauseStart.upperBound..<lifecycle.endIndex
            )
        )
        let pauseBody = lifecycle[
            pauseStart.lowerBound..<resumeStart.lowerBound
        ]
        XCTAssertTrue(pauseBody.contains(
            "guard closePresentationGateIfNeeded() else"
        ))
        XCTAssertTrue(pauseBody.contains(
            "requestNativePauseAfterPresentationFailure(reason: reason)"
        ))

        let nativeResumeStart = try XCTUnwrap(
            lifecycle.range(of: "public func nativeEngineDidResume()")
        )
        let nativeResumeEnd = try XCTUnwrap(
            lifecycle.range(
                of: "public func nativeEngineResumeFailed",
                range: nativeResumeStart.upperBound..<lifecycle.endIndex
            )
        )
        let nativeResume = lifecycle[
            nativeResumeStart.lowerBound..<nativeResumeEnd.lowerBound
        ]
        XCTAssertTrue(nativeResume.contains(
            "guard closePresentationGateIfNeeded() else"
        ))
        let openGuard = try XCTUnwrap(
            nativeResume.range(
                of: "guard openPresentationGateIfNeeded() else"
            )
        )
        let activePhase = try XCTUnwrap(
            nativeResume.range(
                of: "suspendPhase = .active",
                range: openGuard.upperBound..<nativeResume.endIndex
            )
        )
        XCTAssertLessThan(openGuard.lowerBound, activePhase.lowerBound)

        let screenshotStart = try XCTUnwrap(
            lifecycle.range(of: "public func handleSystemScreenshot()")
        )
        let screenshotEnd = try XCTUnwrap(
            lifecycle.range(
                of: "public func presentGameplaySettings()",
                range: screenshotStart.upperBound..<lifecycle.endIndex
            )
        )
        XCTAssertTrue(
            lifecycle[screenshotStart.lowerBound..<screenshotEnd.lowerBound]
                .contains("eventHandler?(.frameTimingResetRequested)")
        )
        XCTAssertFalse(
            lifecycle[screenshotStart.lowerBound..<screenshotEnd.lowerBound]
                .contains("closePresentationGateIfNeeded()")
        )
        XCTAssertFalse(
            lifecycle.contains("scheduleScreenshotInactiveFallback")
        )
        XCTAssertTrue(
            lifecycle[screenshotStart.lowerBound..<screenshotEnd.lowerBound]
                .contains("CaptureObserved")
        )
    }

    func testRealideaStartsWithItsCertifiedLogicalFramebuffer() throws {
        let graphics = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp"
        )
        let bridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )

        XCTAssertTrue(graphics.contains(
            "std::strcmp(profile, \"pokemon_realidea\") == 0"
        ))
        XCTAssertTrue(graphics.contains(
            "mkxp_copyRuntimeSessionOptions().certifiedProfile == \"pokemon_realidea\""
        ))
        XCTAssertTrue(graphics.contains(
            "usesCertifiedRealideaInitialFramebuffer() ? 512 : DEF_SCREEN_W"
        ))
        XCTAssertTrue(graphics.contains(
            "usesCertifiedRealideaInitialFramebuffer() ? 384 : DEF_SCREEN_H"
        ))
        XCTAssertTrue(graphics.contains(
            "scResLores(initialLogicalScreenWidth(), initialLogicalScreenHeight())"
        ))
        XCTAssertTrue(bridge.contains(
            "\"realidea_initial_framebuffer_512x384_v1;\""
        ))
    }

    func testNativeAudioResumeCannotOutrunANewerPauseRequest() throws {
        let bridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )
        let audio = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/audio/audio.cpp"
        )

        XCTAssertTrue(bridge.contains("s_lifecycleDesiredState"))
        XCTAssertTrue(bridge.contains("compare_exchange_weak"))
        XCTAssertTrue(bridge.contains("publishLifecycleRequest(false)"))
        XCTAssertTrue(bridge.contains("publishLifecycleRequest(true)"))
        XCTAssertTrue(bridge.contains("lifecycleAudioResumeAllowed"))
        XCTAssertTrue(bridge.contains("&resumeRequest"))

        let pauseStart = try XCTUnwrap(
            bridge.range(of: "void mkxp_requestPause(void)")
        )
        let resumeStart = try XCTUnwrap(
            bridge.range(
                of: "void mkxp_requestResume(void)",
                range: pauseStart.upperBound..<bridge.endIndex
            )
        )
        let nextFunction = try XCTUnwrap(
            bridge.range(
                of: "void mkxp_requestAudioRecovery(void)",
                range: resumeStart.upperBound..<bridge.endIndex
            )
        )
        let pauseBody = bridge[pauseStart.lowerBound..<resumeStart.lowerBound]
        let resumeBody = bridge[resumeStart.lowerBound..<nextFunction.lowerBound]
        XCTAssertFalse(pauseBody.contains("s_pauseMutex"))
        XCTAssertFalse(resumeBody.contains("s_pauseMutex"))

        let resumeSourcesStart = try XCTUnwrap(
            audio.range(of: "bool Audio::resumeSources(")
        )
        let recoverStart = try XCTUnwrap(
            audio.range(
                of: "Audio::MediaServicesRecoveryResult Audio::recoverAfterMediaServicesReset(",
                range: resumeSourcesStart.upperBound..<audio.endIndex
            )
        )
        let resumeSources = audio[
            resumeSourcesStart.lowerBound..<recoverStart.lowerBound
        ]
        XCTAssertTrue(resumeSources.contains("completed = guard(userdata)"))
        XCTAssertTrue(resumeSources.contains("pauseCapturedStreamSource"))
        XCTAssertTrue(resumeSources.contains("pauseCapturedEmitterSources"))
        XCTAssertTrue(resumeSources.contains("pausedSourceIDs.clear()"))

        for helperName in [
            "resumeStreamSource",
            "resumeEmitterSources",
        ] {
            let helperStart = try XCTUnwrap(
                audio.range(of: "static bool \(helperName)")
            )
            let play = try XCTUnwrap(
                audio.range(
                    of: "playCapturedSource(",
                    range: helperStart.upperBound..<resumeSourcesStart.lowerBound
                )
            )
            let guardCheck = try XCTUnwrap(
                audio.range(
                    of: "if (!guard(userdata))",
                    range: helperStart.upperBound..<play.lowerBound
                )
            )
            XCTAssertLessThan(guardCheck.lowerBound, play.lowerBound)
        }

        let verifiedPlayStart = try XCTUnwrap(
            audio.range(of: "static bool playCapturedSource(")
        )
        let verifiedPlayEnd = try XCTUnwrap(
            audio.range(
                of: "static void pauseStreamSource(",
                range: verifiedPlayStart.upperBound..<audio.endIndex
            )
        )
        let verifiedPlay = audio[
            verifiedPlayStart.lowerBound..<verifiedPlayEnd.lowerBound
        ]
        XCTAssertTrue(verifiedPlay.contains("AL_BUFFERS_QUEUED"))
        XCTAssertTrue(verifiedPlay.contains("AL_BUFFER"))
        XCTAssertTrue(verifiedPlay.contains("alSourcePlay(source)"))
        XCTAssertTrue(verifiedPlay.contains("AL_SOURCE_STATE"))
        XCTAssertTrue(verifiedPlay.contains("state == AL_PLAYING"))
        XCTAssertTrue(verifiedPlay.contains("alGetError() == AL_NO_ERROR"))
    }

    func testMediaServicesResetRecoveryReopensAndVerifiesOpenALFailClosed()
        throws
    {
        let bridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )
        let audio = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/audio/audio.cpp"
        )
        let emitter = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/audio/soundemitter.cpp"
        )

        let recoveryStart = try XCTUnwrap(
            audio.range(
                of: "Audio::MediaServicesRecoveryResult Audio::recoverAfterMediaServicesReset("
            )
        )
        let recoveryEnd = try XCTUnwrap(
            audio.range(
                of: "Audio::~Audio()",
                range: recoveryStart.upperBound..<audio.endIndex
            )
        )
        let recovery = audio[
            recoveryStart.lowerBound..<recoveryEnd.lowerBound
        ]
        XCTAssertTrue(recovery.contains("ALC_SOFT_reopen_device"))
        XCTAssertTrue(recovery.contains("alcReopenDeviceSOFT"))
        XCTAssertTrue(recovery.contains("alcMakeContextCurrent(p->context)"))
        XCTAssertTrue(recovery.contains(
            "alcGetContextsDevice(p->context) != p->device"
        ))
        XCTAssertTrue(recovery.contains("streamBackendObjectsValid"))
        XCTAssertTrue(recovery.contains("p->se.backendObjectsValid()"))
        XCTAssertTrue(recovery.contains("alIsSource(source)"))
        XCTAssertTrue(recovery.contains("if (!guard(userdata))"))
        XCTAssertTrue(recovery.contains(
            "device could not be re-paused after reopen"
        ))
        XCTAssertTrue(recovery.contains(
            "MediaServicesRecoveryResult::TerminalFailure"
        ))
        XCTAssertFalse(recovery.contains("pausedSourceIDs.clear()"))

        XCTAssertTrue(emitter.contains("bool SoundEmitter::backendObjectsValid()"))
        XCTAssertTrue(emitter.contains("alIsSource(source.al)"))
        XCTAssertTrue(emitter.contains("alIsBuffer(buffer->alBuffer.al)"))

        XCTAssertTrue(bridge.contains(
            "s_audioRecoveryRequestedGeneration"
        ))
        XCTAssertTrue(bridge.contains(
            "s_audioRecoveryCompletedGeneration"
        ))
        XCTAssertTrue(bridge.contains(
            "s_audioRecoveryFailedGeneration"
        ))
        XCTAssertTrue(bridge.contains(
            "kAudioRecoveryRetryLimit = 12"
        ))
        XCTAssertTrue(bridge.contains(
            "kAudioRecoveryTimeout(5)"
        ))
        XCTAssertTrue(bridge.contains(
            "s_audioRecoveryFailedCb.fire"
        ))
        XCTAssertTrue(bridge.contains(
            "s_audioRecoveryFailedGeneration.store("
        ))
        XCTAssertFalse(bridge.contains(
            "s_audioRecoveryRequested.exchange"
        ))

        let pauseLoopStart = try XCTUnwrap(
            bridge.range(of: "void mkxp_checkPause(void)")
        )
        let pauseLoopEnd = try XCTUnwrap(
            bridge.range(
                of: "bool mkxp_isPauseRequested(void)",
                range: pauseLoopStart.upperBound..<bridge.endIndex
            )
        )
        let pauseLoop = bridge[
            pauseLoopStart.lowerBound..<pauseLoopEnd.lowerBound
        ]
        let recoverCall = try XCTUnwrap(
            pauseLoop.range(of: "audio.recoverAfterMediaServicesReset(")
        )
        let deviceResume = try XCTUnwrap(
            pauseLoop.range(
                of: "audio.resumeDevice()",
                range: recoverCall.upperBound..<pauseLoop.endIndex
            )
        )
        let sourceResume = try XCTUnwrap(
            pauseLoop.range(
                of: "audio.resumeSources(",
                range: deviceResume.upperBound..<pauseLoop.endIndex
            )
        )
        let finalGuard = try XCTUnwrap(
            pauseLoop.range(
                of: "lifecycleAudioRecoveryAllowed(&recoveryRequest)",
                range: sourceResume.upperBound..<pauseLoop.endIndex
            )
        )
        let completed = try XCTUnwrap(
            pauseLoop.range(
                of: "s_audioRecoveryCompletedGeneration.store(",
                range: finalGuard.upperBound..<pauseLoop.endIndex
            )
        )
        let retry = try XCTUnwrap(
            pauseLoop.range(
                of: "kAudioRecoveryRetryDelay",
                range: completed.upperBound..<pauseLoop.endIndex
            )
        )
        let resumeAcknowledged = try XCTUnwrap(
            pauseLoop.range(
                of: "s_paused.store(false",
                range: retry.upperBound..<pauseLoop.endIndex
            )
        )
        XCTAssertLessThan(recoverCall.lowerBound, deviceResume.lowerBound)
        XCTAssertLessThan(deviceResume.lowerBound, sourceResume.lowerBound)
        XCTAssertLessThan(sourceResume.lowerBound, finalGuard.lowerBound)
        XCTAssertLessThan(finalGuard.lowerBound, completed.lowerBound)
        XCTAssertLessThan(retry.lowerBound, resumeAcknowledged.lowerBound)
    }

    func testNativePresentationDrainQuiescesGPUBeforeWakingUIKit() throws {
        let bridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )
        let serviceStart = try XCTUnwrap(
            bridge.range(of: "void mkxp_servicePresentationDrain(void)")
        )
        let reportStart = try XCTUnwrap(
            bridge.range(
                of: "void mkxp_reportGPUQuiesced(void)",
                range: serviceStart.upperBound..<bridge.endIndex
            )
        )
        let serviceBody = bridge[
            serviceStart.lowerBound..<reportStart.lowerBound
        ]
        let depthGuard = try XCTUnwrap(
            serviceBody.range(of: "if (s_presentationDepth != 0 || s_resourceDisposalDepth != 0)")
        )
        let finish = try XCTUnwrap(serviceBody.range(of: "glFinish();"))
        let releaseComment = try XCTUnwrap(
            serviceBody.range(of: "Release the presentation mutex before waking UIKit")
        )
        let quiesced = try XCTUnwrap(
            serviceBody.range(of: "mkxp_reportGPUQuiesced();")
        )
        let wake = try XCTUnwrap(
            serviceBody.range(of: "s_presentationDrainCV.notify_all();")
        )
        XCTAssertLessThan(depthGuard.lowerBound, finish.lowerBound)
        XCTAssertLessThan(finish.lowerBound, releaseComment.lowerBound)
        XCTAssertLessThan(releaseComment.lowerBound, quiesced.lowerBound)
        XCTAssertLessThan(quiesced.lowerBound, wake.lowerBound)

        let closeStart = try XCTUnwrap(
            bridge.range(
                of: "int mkxp_applyPresentationState("
            )
        )
        let beginStart = try XCTUnwrap(
            bridge.range(
                of: "bool mkxp_beginPresentation(void)",
                range: closeStart.upperBound..<bridge.endIndex
            )
        )
        let closeBody = bridge[closeStart.lowerBound..<beginStart.lowerBound]
        let wait = try XCTUnwrap(
            closeBody.range(of: "waitForPresentationDrain(")
        )
        let gateClosed = try XCTUnwrap(
            closeBody.range(
                of: "\"GateClosed\"",
                range: wait.upperBound..<closeBody.endIndex
            )
        )
        XCTAssertLessThan(wait.lowerBound, gateClosed.lowerBound)
    }

    func testEveryRubyFacingGLResourceUsesTheCentralAdmissionGate() throws {
        let graphics = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp"
        )
        let sharedState = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/sharedstate.cpp"
        )
        let main = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/main.cpp"
        )

        let lockStart = try XCTUnwrap(
            graphics.range(of: "void Graphics::lock(bool force)")
        )
        let unlockStart = try XCTUnwrap(
            graphics.range(
                of: "void Graphics::unlock(bool force)",
                range: lockStart.upperBound..<graphics.endIndex
            )
        )
        let addDisposableStart = try XCTUnwrap(
            graphics.range(
                of: "void Graphics::addDisposable",
                range: unlockStart.upperBound..<graphics.endIndex
            )
        )
        let lockBody = graphics[lockStart.lowerBound..<unlockStart.lowerBound]
        let unlockBody = graphics[
            unlockStart.lowerBound..<addDisposableStart.lowerBound
        ]
        XCTAssertTrue(lockBody.contains("mkxp_servicePresentationDrain()"))
        XCTAssertTrue(lockBody.contains("mkxp_beginPresentation()"))
        XCTAssertTrue(unlockBody.contains("mkxp_endPresentation()"))
        XCTAssertTrue(sharedState.contains("mkxp_beginRendererTeardown()"))
        XCTAssertTrue(sharedState.contains("mkxp_servicePresentationDrain()"))
        XCTAssertTrue(main.contains("RendererAdmissionScope initializationAdmission"))
        XCTAssertTrue(main.contains("mkxp_beginRendererTeardown()"))
        XCTAssertTrue(main.contains("mkxp_endRendererTeardown()"))
    }

    func testCoordinatedEngineShutdownCannotBecomeAPlayerFacingRendererError() throws {
        let graphics = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp"
        )
        let sharedState = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/sharedstate.cpp"
        )
        let fatalGuard = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/ios_fatal_report.mm"
        )
        let bridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )
        let runtime = try repositorySource(
            "Sources/IOSApp/IOSGameRuntimeModel.swift"
        )
        let profiles = try repositorySource(
            "Sources/PlayerCore/CertifiedXPGameProfile.swift"
        )
        let macGraphics = try repositorySource(
            "ThirdParty/mkxp-z/src/display/graphics.cpp"
        )
        let macBinding = try repositorySource(
            "ThirdParty/mkxp-z/binding/binding-mri.cpp"
        )

        XCTAssertFalse(graphics.contains(
            "Renderer admission cancelled during engine shutdown"
        ))
        XCTAssertFalse(sharedState.contains(
            "Game close requested while preparing the path cache"
        ))
        XCTAssertTrue(graphics.contains("shState->checkShutdown();"))
        XCTAssertTrue(sharedState.contains(
            "getActiveScriptBinding()->terminate();"
        ))
        XCTAssertTrue(fatalGuard.contains(
            "exc.type == Exception::SystemExit"
        ))
        XCTAssertTrue(fatalGuard.contains("mkxp_isTerminateRequested()"))
        XCTAssertTrue(fatalGuard.contains("mkxp_setEngineExitedCleanly();"))
        XCTAssertTrue(bridge.contains(
            "if (mkxp_isTerminateRequested())"
        ))
        XCTAssertTrue(bridge.contains("coordinated_engine_shutdown_v1"))

        XCTAssertTrue(runtime.contains(
            "isExpectedCoordinatedShutdownMessage"
        ))
        XCTAssertTrue(runtime.contains("guard terminationPending else"))
        XCTAssertTrue(profiles.contains(
            "case coordinatedEngineShutdownV1"
        ))
        XCTAssertTrue(profiles.contains(
            ".coordinatedEngineShutdownV1"
        ))

        // macOS never installs the mobile presentation-admission gate; its
        // binding already treats Ruby SystemExit as a normal script exit.
        XCTAssertFalse(macGraphics.contains(
            "Renderer admission cancelled during engine shutdown"
        ))
        XCTAssertTrue(macBinding.contains(
            "!rb_obj_is_kind_of(exc, rb_eSystemExit)"
        ))
    }

    func testControllerSettingsClosesPresentationBeforeOpeningUIApplicationSettings() throws {
        let support = try repositorySource("Sources/IOSApp/IOSControllerSupport.swift")
        let prepare = try XCTUnwrap(
            support.range(of: "prepareForTransition()")
        )
        let open = try XCTUnwrap(
            support.range(
                of: "UIApplication.shared.open(url",
                range: prepare.upperBound..<support.endIndex
            )
        )

        XCTAssertLessThan(prepare.lowerBound, open.lowerBound)
        XCTAssertTrue(support.contains("UIApplication.openSettingsURLString"))
        XCTAssertTrue(support.contains("pauseControllerWorkForBackground()"))
        XCTAssertTrue(support.contains("UIApplication.shared.applicationState == .active"))
        XCTAssertFalse(support.contains("App-Prefs:"))
        XCTAssertFalse(support.contains("prefs:root="))
    }

    func testRuby3ObjectIDCompatibilityIsSemanticRatherThanAWarningFilter() throws {
        let compat = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/scripts/preload/platform_compat.rb"
        )
        XCTAssertTrue(compat.contains("alias_method :runner_object_id_without_deprecation, :object_id"))
        XCTAssertTrue(compat.contains("def id"))
        XCTAssertTrue(compat.contains("runner_object_id_without_deprecation"))
        XCTAssertFalse(compat.contains("Object#id is deprecated"))
        XCTAssertTrue(compat.contains("FGPLAY_LAUNCH_FLAGS['objectID'] == '0'"))
    }

    func testCertifiedRuntimeFixesAreNarrowAndAuditable() throws {
        let mobileBinding = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp"
        )
        let macBinding = try repositorySource("ThirdParty/mkxp-z/binding/binding-mri.cpp")
        let mobileWin32 = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/scripts/preload/win32_wrap.rb"
        )
        let macWin32 = try repositorySource(
            "ThirdParty/mkxp-z/scripts/preload/win32_wrap.rb"
        )
        let mobileAudio = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/audio/soundemitter.cpp"
        )
        let macAudio = try repositorySource("ThirdParty/mkxp-z/src/audio/soundemitter.cpp")

        for binding in [mobileBinding, macBinding] {
            XCTAssertTrue(binding.contains("normalizeUraniumStringInputConstructor"))
            XCTAssertTrue(binding.contains("scriptIndex != 51"))
            XCTAssertTrue(binding.contains("FileTests v17"))
            XCTAssertTrue(binding.contains("2b5ebb9fabc1d156e5b25c8e82da4c71ed70329e41353e6590de30251dfde7af"))
            XCTAssertTrue(binding.contains("uranium_string_input_block_constructor_v1"))
            XCTAssertTrue(binding.contains("normalizeUraniumWikiJSONLookbehind"))
            XCTAssertTrue(binding.contains("scriptIndex != 253"))
            XCTAssertTrue(binding.contains("6576d744955d460274ee098b24f0ed6e5df5b74a8ead18e74860577548b9fbf8"))
            XCTAssertTrue(binding.contains("uranium_wiki_json_ruby18_lookbehind_v1"))
            XCTAssertTrue(binding.contains("self.reverse.gsub"))
            XCTAssertFalse(binding.contains("self.gsub(/(^|[^"))
            XCTAssertTrue(binding.contains("pokemon_realidea"))
            XCTAssertTrue(binding.contains("scriptIndex != 308"))
            XCTAssertTrue(binding.contains("Savestate"))
            XCTAssertTrue(binding.contains("407b81265b0c446d63d62f28285125dcb40bf59eb8cb1f13a0b13187dcd594c3"))
            XCTAssertTrue(binding.contains("realidea_savestate_invalid_next_to_return_v1"))
            XCTAssertTrue(binding.contains("normalizeRealideaAudioUtilities"))
            XCTAssertTrue(binding.contains("scriptIndex != 46"))
            XCTAssertTrue(binding.contains("AudioUtilities"))
            XCTAssertTrue(binding.contains("d00c066a619a0ec8e89cce5cba1a19f29a3143c9bcd583931628aa82e57045c6"))
            XCTAssertTrue(binding.contains("file.read(1).unpack(\\\"C\\\")[0]"))
            XCTAssertTrue(binding.contains("realidea_audio_utilities_byte_index_v1"))
            XCTAssertTrue(binding.contains("realidea_audio_utilities_byte_read_v2"))
            XCTAssertTrue(binding.contains("normalizeRealideaOptionalAttributeRescues"))
            XCTAssertTrue(binding.contains("realidea_optional_attribute_rescue_v1"))
            XCTAssertTrue(binding.contains("normalizeRealideaFileMixinByteReaders"))
            XCTAssertTrue(binding.contains("realidea_file_mixin_byte_readers_v1"))
            XCTAssertTrue(binding.contains(
                "8e472fe3b36436b7bc7a09624b639ca2da92bc391039a59dac092012eaa52b68"
            ))
            XCTAssertTrue(binding.contains(
                "ff0b37278e4f5c66f20f5f0e0868eb42703f9d834a91ec0a34b527c7f1472bdd"
            ))
            XCTAssertTrue(binding.contains(
                "8bc869e8a19f0ccab9da7c8e97703ad615965a3f12a90b52dd9279eefe8e61b4"
            ))
            XCTAssertTrue(binding.contains(
                "9aa24ba914b9fcebeed3681c254d5adb9edf197855553bcb4d6bddaee2c92dd1"
            ))
            XCTAssertTrue(binding.contains("discord.rb"))
            XCTAssertTrue(binding.contains("RPGMR_HELPER_CAPABILITY discord_offline_v2"))
        }
        XCTAssertTrue(mobileBinding.contains("undefined (?...) sequence"))
        XCTAssertTrue(macBinding.contains("closedRealideaAudioUtilities"))
        XCTAssertTrue(macBinding.contains(
            "!closedRealideaAudioUtilities &&\n        normalizeLegacySingleByteStringIndexReads(source)"
        ))
        XCTAssertTrue(macBinding.contains("std::vector<RPGMRScriptArchive::Source> preparedScripts"))
        XCTAssertTrue(macBinding.contains(
            "All decoding and certified normalization succeeds before publication."
        ))
        XCTAssertTrue(mobileBinding.contains("GENERATE WIKI PAGES"))
        XCTAssertFalse(mobileBinding.contains("invalid pattern in look-behind"))
        XCTAssertTrue(mobileWin32.contains("rpgmr_win32_constant_name"))
        for win32 in [mobileWin32, macWin32] {
            XCTAssertTrue(win32.contains("rpgmr_win32_constant_owner_identity"))
            XCTAssertTrue(win32.contains(#"sub(/\.dll$/i"#))
            XCTAssertTrue(win32.contains("downcase"))
        }
        XCTAssertTrue(mobileWin32.contains("RGSS Linker.dll"))
        XCTAssertTrue(mobileWin32.contains("class GetSystemPowerStatus"))
        XCTAssertTrue(mobileWin32.contains(
            "[1, 128, 255, 0, 0xFFFFFFFF, 0xFFFFFFFF].pack('CCCCVV')"
        ))
        for audio in [mobileAudio, macAudio] {
            XCTAssertTrue(audio.contains("AL_SOFT_source_resampler"))
            XCTAssertTrue(audio.contains("bsinc24"))
            XCTAssertTrue(audio.contains("#define AL_NUM_RESAMPLERS_SOFT 0x1210"))
            XCTAssertTrue(audio.contains("#define AL_DEFAULT_RESAMPLER_SOFT 0x1211"))
            XCTAssertTrue(audio.contains("#define AL_SOURCE_RESAMPLER_SOFT 0x1212"))
            XCTAssertTrue(audio.contains("RPGMRGetStringiSOFT)(ALenum, ALsizei)"))
            XCTAssertTrue(audio.contains("getStringi(AL_RESAMPLER_NAME_SOFT, index)"))
        }
        XCTAssertTrue(macAudio.contains("MKXPZ_AUDIO_SE_RESAMPLER"))
        XCTAssertTrue(mobileAudio.contains(
            "const auto runtimeOptions = mkxp_copyRuntimeSessionOptions();"
        ))
        XCTAssertTrue(mobileAudio.contains("runtimeOptions.audioEffectResampler"))
        XCTAssertTrue(mobileAudio.contains("runtimeOptions.audioDiagnostics"))
        // The non-iOS branch retains the monolithic ENV adapter.
        XCTAssertTrue(mobileAudio.contains("MKXPZ_AUDIO_SE_RESAMPLER"))
    }

    func testIOSMIDIRuntimeIsStaticPinnedAndHasALicensedFallbackSoundFont() throws {
        let project = try repositorySource("project.yml")
        let bootstrap = try repositorySource(
            "Scripts/ios-engine/bootstrap-native-deps.sh"
        )
        let assembler = try repositorySource(
            "Scripts/ios-engine/assemble-assets.sh"
        )
        let main = try nativeMainSource()

        XCTAssertTrue(project.contains("- SHARED_FLUID"))
        XCTAssertTrue(project.contains("- -lfluidsynth"))
        XCTAssertTrue(bootstrap.contains("fluidsynth_commit=\"2d07b6ba240d5c40c51d42b8a9ccb0373ca9e1e9\""))
        XCTAssertTrue(bootstrap.contains("soundfont_sha256=\"9575028c7a1f589f5770fccc8cff2734566af40cd26ed836944e9a5152688cfe\""))
        XCTAssertTrue(bootstrap.contains("-DBUILD_SHARED_LIBS=OFF"))
        XCTAssertTrue(assembler.contains("SoundFonts/GeneralUser-GS.sf2"))
        XCTAssertTrue(assembler.contains("GeneralUser-GS-LICENSE.txt"))
        XCTAssertTrue(assembler.contains("assets/LICENSE.mkxp-z-with-https.txt"))
        XCTAssertTrue(assembler.contains("mkxp-z-GPL-3.0.txt"))
        XCTAssertTrue(assembler.contains("SDL-GameControllerDB-zlib.txt"))
        XCTAssertFalse(assembler.contains(
            "cp \"$engine_root/COPYING\" \"$staging/Licenses/mkxp-z-GPL-3.0.txt\""
        ))
        XCTAssertTrue(main.contains("if (conf.midi.soundFont.empty())"))
        XCTAssertTrue(main.contains("getPathForAsset(\"SoundFonts/GeneralUser-GS\", \"sf2\")"))
    }

    func testDistributionAssetLicensesAreCompleteAndAssemblerRejectsUnsafeDestinations() throws {
        let project = try repositorySource("project.yml")
        let assembler = try repositorySource("Scripts/ios-engine/assemble-assets.sh")
        let macPackager = try repositorySource("Scripts/package_mkxp_helpers.sh")
        let notices = try repositorySource("THIRD_PARTY_NOTICES.md")
        let wenQuanYiLicense = try repositorySource(
            "Licenses/WenQuanYi-Apache-2.0.txt"
        )
        let controllerLicense = try repositorySource(
            "Licenses/SDL-GameControllerDB-zlib.txt"
        )

        XCTAssertTrue(wenQuanYiLicense.contains("2007 Google Corporation"))
        XCTAssertTrue(wenQuanYiLicense.contains("Droid is a trademark of Google"))
        XCTAssertTrue(controllerLicense.contains(
            "5f75163b6ade2f5da9a400699dbdf44ba6a44f7e"
        ))
        XCTAssertTrue(controllerLicense.contains(
            "8d9fefd7b810f2541f78cc7a8ccbd185bc84c7a5"
        ))
        XCTAssertTrue(controllerLicense.contains("1997-2022 Sam Lantinga"))
        XCTAssertTrue(controllerLicense.contains("1997-2025 Sam Lantinga"))

        XCTAssertFalse(notices.contains("publicación bloqueada"))

        XCTAssertTrue(assembler.contains(
            "[ \"${output_root##*/}\" = \"Assets.bundle\" ]"
        ))
        XCTAssertTrue(assembler.contains("RPGMR_ASSET_OUTPUT_ALLOWED_ROOT"))
        XCTAssertTrue(assembler.contains("[ \"$output_parent\" = \"$allowed_root\" ]"))
        XCTAssertTrue(project.contains(
            "RPGMR_ASSET_OUTPUT_ALLOWED_ROOT=\"$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH\""
        ))
        XCTAssertTrue(assembler.contains("[ ! -L \"$output_root\" ]"))
        XCTAssertTrue(assembler.contains("assembled_assets_match_sources"))
        XCTAssertTrue(assembler.contains("mktemp -d"))
        XCTAssertTrue(assembler.contains("SDL-GameControllerDB-zlib.txt"))
        XCTAssertTrue(assembler.contains("Licenses/FGplay-GPL-3.0.txt"))
        XCTAssertTrue(assembler.contains("Licenses/libarchive-BSD.txt"))
        XCTAssertTrue(assembler.contains("Licenses/XZ-Utils-0BSD.txt"))
        XCTAssertTrue(assembler.contains("Licenses/Engine-Libraries.txt"))
        XCTAssertTrue(notices.contains("libarchive 3.8.12"))
        for licenseName in [
            "SDL-GameControllerDB-zlib.txt",
            "FluidSynth-LGPL-2.1.txt",
            "GeneralUser-GS-LICENSE.txt",
            "Liberation-OFL-1.1.txt",
            "FGplay-GPL-3.0.txt",
            "libarchive-BSD.txt",
            "XZ-Utils-0BSD.txt",
            "Engine-Libraries.txt",
        ] {
            XCTAssertTrue(macPackager.contains(licenseName), licenseName)
            XCTAssertTrue(project.contains(
                "Contents/Resources/Licenses/\(licenseName)"
            ), licenseName)
        }
    }

    /// Every library linked in the engine asks for its notice to travel with
    /// the app.
    func testTheAppCarriesTheNoticeOfEveryLibraryInTheEngine() throws {
        let libraries = try repositorySource("Licenses/Engine-Libraries.txt")
        let notices = try repositorySource("THIRD_PARTY_NOTICES.md")
        for library in [
            "Yukihiro Matsumoto", "Sam Lantinga", "Ryan C. Gordon", "Christopher Robinson",
            "GNU LIBRARY GENERAL PUBLIC LICENSE", "The ANGLE Project Authors", "The FreeType Project",
            "The PNG Reference Library Authors", "Keith Packard", "Xiph.Org Foundation",
            "Netscape Communications Corporation", "Richard Wilson", "Yuji Hirose",
            "Sergey Kosarevsky", "Kristofer Berggren",
        ] {
            XCTAssertTrue(libraries.contains(library), library)
        }
        XCTAssertTrue(notices.contains("Engine-Libraries.txt"))
        // The notices are read inside the app: they only speak of what it carries.
        XCTAssertFalse(notices.contains("NativeXP"))
        XCTAssertFalse(notices.contains("Uranium"))
    }

    func testFGplayLicenseIsGPLv3AndTheAppShowsTheNotice() throws {
        let license = try repositorySource("LICENSE")
        let bundled = try repositorySource("Licenses/FGplay-GPL-3.0.txt")
        let licensing = try repositorySource("LICENSING.md")
        let authors = try repositorySource("AUTHORS")

        XCTAssertEqual(license, bundled, "LICENSE and the copy shipped in the apps must be the same text")
        XCTAssertTrue(license.contains("GNU GENERAL PUBLIC LICENSE"))
        XCTAssertTrue(license.contains("Version 3, 29 June 2007"))
        XCTAssertTrue(licensing.contains("GPL-3.0-or-later"))
        XCTAssertTrue(licensing.contains("Álvaro D."))
        XCTAssertTrue(authors.contains("Álvaro D."))
        XCTAssertTrue(FGLegalNotice.copyright.contains("Álvaro D."))
        XCTAssertTrue(FGLegalNotice.freeSoftware.contains("versión 3"))
        XCTAssertTrue(FGLegalNotice.noWarranty.contains("SIN NINGUNA GARANTÍA"))
        XCTAssertEqual(FGLegalNotice.sourceCodeURL?.absoluteString, "https://github.com/Stallium/FGPLAY-2")
    }

    func testF1RemainsExclusivelyRoutedToTheRunningGame() throws {
        let source = try nativeMainSource()

        XCTAssertEqual(NativeScancode.f1.rawValue, 58)
        XCTAssertTrue(
            source.contains("conf.enableSettings = false;"),
            "The native host must not consume F1 before Pokémon Essentials observes it."
        )
    }

    func testIOSPhysFSMountUsesTheResolvedAbsoluteGameRoot() throws {
        let main = try repositorySource("ThirdParty/mkxp-z-apple-mobile/src/main.cpp")
        let sharedState = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/sharedstate.cpp"
        )
        let config = try repositorySource("ThirdParty/mkxp-z-apple-mobile/src/config.h")

        XCTAssertTrue(
            main.contains("conf.sessionGameRoot = mkxp_fs::getCurrentDirectory();"),
            "The native host must freeze the selected absolute root before RGSS starts."
        )
        XCTAssertTrue(config.contains("std::string sessionGameRoot;"))
        XCTAssertTrue(
            sharedState.contains("fileSystem.addPath(config.sessionGameRoot.c_str());"),
            "PhysFS must not depend on a mutable iOS process working directory."
        )
    }

    func testLaunchAssetsAndNativeBootstrapArePackaged() throws {
        let project = try repositorySource("project.yml")
        let info = try repositorySource("IOSResources/Info.plist")
        let app = try repositorySource("Sources/IOSApp/RPGMakerRunnerIOSApp.swift")

        XCTAssertTrue(project.contains("path: IOSResources/Assets.xcassets"))
        XCTAssertTrue(project.contains("buildPhase: resources"))
        XCTAssertTrue(info.contains("UILaunchScreen"))
        XCTAssertTrue(info.contains("LaunchBackground"))
        XCTAssertTrue(info.contains("LaunchMark"))
        XCTAssertTrue(app.contains("IOSBootstrapLoadingViewController()"))
        XCTAssertTrue(app.contains("Abriendo FGplay\u{2026}"))
    }

    /// `setAlternateIconName` only fails when the player taps it, so every
    /// logo is checked here against the catalogs and the build settings.
    func testEveryLogoHasItsIconAndItsMark() throws {
        let project = try repositorySource("project.yml")
        let icons = try repositorySource("Sources/IOSApp/IOSAppIcon.swift")
        XCTAssertTrue(project.contains(
            "ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES: AppIconGrass AppIconLetters"
        ))
        XCTAssertTrue(icons.contains("case .grass: \"AppIconGrass\""))
        XCTAssertTrue(icons.contains("case .letters: \"AppIconLetters\""))

        for icon in ["AppIcon", "AppIconGrass", "AppIconLetters"] {
            let contents = try repositorySource("IOSResources/Assets.xcassets/\(icon).appiconset/Contents.json")
            XCTAssertTrue(contents.contains("AppIcon-1024.png"), icon)
            XCTAssertTrue(contents.contains("AppIcon-1024-dark.png"), icon)
            XCTAssertTrue(contents.contains("AppIcon-1024-tinted.png"), icon)
        }
        for logo in AppLogo.allCases {
            XCTAssertNoThrow(try repositorySource(
                "Sources/FGDesignShared/FGDesign.xcassets/\(logo.markImageName).imageset/Contents.json"
            ))
        }
    }

    func testInputFunctionConstantsAreRegisteredExactlyOnce() throws {
        let source = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/binding/input-binding.cpp"
        )

        for constant in ["F7", "F8", "F9"] {
            XCTAssertEqual(
                source.components(separatedBy: "{\"\(constant)\", Input::\(constant)}").count - 1,
                1,
                "Input::\(constant) must not emit duplicate Ruby constant warnings."
            )
        }
    }

    func testNativeMainCompletesTeardownOnNormalAndExceptionPaths() throws {
        let source = try nativeMainSource()

        XCTAssertEqual(
            source.components(separatedBy: "completeEngineHostTeardown(host);").count - 1,
            5,
            "Initialization failure, normal exit, and all three catch blocks must converge on teardown."
        )
        let helperStart = try XCTUnwrap(
            source.range(of: "static void completeEngineHostTeardown")
        )
        let mainStart = try XCTUnwrap(
            source.range(of: "int main", range: helperStart.upperBound..<source.endIndex)
        )
        let helper = source[helperStart.lowerBound..<mainStart.lowerBound]
        let shutdown = try XCTUnwrap(helper.range(of: "shutdownEngineHostAndSDLOnMain"))
        let callback = try XCTUnwrap(helper.range(of: "mkxp_setEngineTeardownCompleted"))
        XCTAssertLessThan(shutdown.lowerBound, callback.lowerBound)
        XCTAssertTrue(source.contains("s_sdlLibrariesShutdown.exchange"))
        XCTAssertTrue(
            source.contains("Engine host shutdown failed with an unknown exception"),
            "The coordinated thunk must absorb shutdown failures and continue to the callback."
        )

        let mainBody = source[mainStart.lowerBound...]
        XCTAssertFalse(
            mainBody.contains("mkxp_setEngineTeardownCompleted();"),
            "main() must never bypass the coordinated teardown helper."
        )
    }

    func testNativeMainPreservesTheUIKitLibraryAfterEveryEngineExit() throws {
        let source = try nativeMainSource()

        XCTAssertTrue(source.contains("preserveIOSApplicationAfterEngineExit"))
        XCTAssertTrue(source.contains("CFRunLoopRun();"))
        XCTAssertEqual(
            source.components(separatedBy: "return preserveIOSApplicationAfterEngineExit(").count - 1,
            5,
            "Normal, initialization-failure, and exception exits must never return to SDL's process-exit path on iOS."
        )
    }

    func testNaturalGameExitDismissesBackToTheLibrary() throws {
        let player = try repositorySource("Sources/IOSApp/IOSGamePlayerView.swift")
        let library = try repositorySource("Sources/IOSApp/IOSLibraryView.swift")
        let lifecycle = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSPlatformLifecycleController.swift"
        )

        XCTAssertTrue(player.contains("guard isComplete else { return }"))
        XCTAssertTrue(player.contains("lifecycle.beginEngineTeardown()"))
        XCTAssertTrue(library.contains("isEngineAvailable: !lifecycle.hasCompletedEngineSession"))
        XCTAssertTrue(lifecycle.contains("hasCompletedEngineSession = hasCompletedEngineSession || requiresAppRelaunch"))
    }

    func testGameplayOrientationAuthorityRemainsOnTheAppOwnedRoot() throws {
        let app = try repositorySource(
            "Sources/IOSApp/RPGMakerRunnerIOSApp.swift"
        )
        let library = try repositorySource(
            "Sources/IOSApp/IOSLibraryView.swift"
        )
        let player = try repositorySource(
            "Sources/IOSApp/IOSGamePlayerView.swift"
        )
        let orientation = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSOrientationController.swift"
        )
        let lifecycle = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSPlatformLifecycleController.swift"
        )

        XCTAssertTrue(library.contains("private var libraryAndPlayerShell"))
        XCTAssertTrue(library.contains("onDismissPlayer: dismissActiveGame"))
        XCTAssertFalse(
            library.contains(".fullScreenCover(item: $activeGame"),
            "Gameplay must not transfer orientation authority to a private SwiftUI modal host."
        )
        XCTAssertTrue(app.contains("installHostWindowProvider"))
        XCTAssertTrue(try repositorySource(
            "Sources/IOSApp/IOSRootHostingController.swift"
        ).contains(
            "override var supportedInterfaceOrientations"
        ))
        XCTAssertTrue(orientation.contains(
            "self.requestedOrientations = orientations.union("
        ))
        XCTAssertTrue(orientation.contains("scheduleAutomaticRetry("))
        XCTAssertTrue(player.contains(
            "onDismiss: finishGameplaySettingsSheetDismissal"
        ))
        XCTAssertTrue(player.contains(
            "pendingOrientationPreference = preference"
        ))

        let dismissStart = try XCTUnwrap(
            lifecycle.range(of: "public func dismissGameplaySettings()")
        )
        let dismissEnd = try XCTUnwrap(
            lifecycle.range(
                of: "public func prepareForExternalSystemSettings()",
                range: dismissStart.upperBound..<lifecycle.endIndex
            )
        )
        let dismissBody =
            lifecycle[dismissStart.lowerBound..<dismissEnd.lowerBound]
        XCTAssertFalse(
            dismissBody.contains("retryPendingGeometryRequestIfNeeded"),
            "The retry must wait for the sheet's actual onDismiss callback."
        )
    }

    func testSaveSheetAvoidsZeroWidthNavigationBarAndUsesAvailableSymbol() throws {
        let library = try repositorySource("Sources/IOSApp/IOSLibraryView.swift")
        let start = try XCTUnwrap(
            library.range(of: "struct IOSSaveBackupsView: View")
        )
        let tail = library[start.lowerBound...]

        XCTAssertTrue(tail.contains("VStack(spacing: 0)"))
        XCTAssertTrue(tail.contains("PixelText(\"Copias de partida\""))
        XCTAssertTrue(tail.contains("Button(\"Hecho\") { dismiss() }"))
        XCTAssertFalse(tail.contains("archivebox.badge.plus"))
        XCTAssertFalse(tail.contains(".navigationTitle(\"Copias de partida\")"))
    }

    func testCloudKitAvailabilityAvoidsDeprecatedReceiptAPI() throws {
        let source = try repositorySource("Sources/PlayerCore/SaveSyncFoundation.swift")

        XCTAssertFalse(source.contains("appStoreReceiptURL"))
        XCTAssertTrue(source.contains(
            ".appendingPathComponent(\"_MASReceipt\", isDirectory: true)"
        ))
        XCTAssertTrue(source.contains("RPGMRCloudKitContainerIdentifier"))
        XCTAssertTrue(source.contains("RPGMRCloudKeychainAccessGroup"))
    }

    func testIPhoneAndIPadShareOneLibraryAndOneGamePage() throws {
        let source = try repositorySource("Sources/IOSApp/IOSLibraryView.swift")

        XCTAssertTrue(source.contains("NavigationStack(path: gamePagePath)"))
        XCTAssertTrue(source.contains("IOSValleyLibraryScreen("))
        XCTAssertTrue(source.contains("IOSValleyGameScreen("))
        XCTAssertFalse(source.contains("NavigationSplitView"))
        XCTAssertTrue(source.contains("RPGMR_IOS_AUTOMATION_OPEN_FIRST_LIBRARY_GAME"))
        for path in ["FGValleyLibrary.swift", "FGValleyGamePage.swift"] {
            // Widths decide the layout, so a small window on an iPad works too.
            XCTAssertFalse(try repositorySource("Sources/FGDesignShared/\(path)").contains("userInterfaceIdiom"))
        }
    }

    func testNativeMainJoinsRGSSOffMainBeforeSurfaceDetachment() throws {
        let source = try nativeMainSource()
        let runStart = try XCTUnwrap(source.range(of: "void EngineHost::runSession"))
        let shutdownStart = try XCTUnwrap(
            source.range(of: "void EngineHost::shutdown", range: runStart.upperBound..<source.endIndex)
        )
        let runBody = source[runStart.lowerBound..<shutdownStart.lowerBound]
        let termination = try XCTUnwrap(runBody.range(of: "rtData.rqTerm.set();"))
        let threadJoin = try XCTUnwrap(
            runBody.range(of: "waitForRGSSThreadExit(rgssThread_);")
        )
        XCTAssertLessThan(termination.lowerBound, threadJoin.lowerBound)
        XCTAssertFalse(runBody.contains("SDL_WaitThread"))
        XCTAssertTrue(source.contains("std::thread joiner"))
        XCTAssertTrue(source.contains("SDL_WaitThread(threadToJoin, nullptr);"))
        XCTAssertTrue(source.contains("waitForSurfaceDetachment();"))
        XCTAssertTrue(source.contains("MKXP_TEARDOWN_STALLED"))
        XCTAssertTrue(source.contains("CFRunLoopRunInMode"))
    }

    func testIOSRGSSWorkerQuiescesWithoutPthreadTLSCleanup() throws {
        let source = try nativeMainSource()

        XCTAssertTrue(source.contains("s_rgssThreadQuiesced.store(true"))
        XCTAssertTrue(source.contains("while (!s_rgssThreadQuiesced.load"))
        XCTAssertTrue(source.contains("Deliberately do not SDL_WaitThread here"))
        XCTAssertTrue(source.contains("for (;;) {\n    pause();\n  }"))
    }

    func testUIKitSurfaceSettlesBeforeSDLWindowDestruction() throws {
        let source = try nativeMainSource()
        let helperStart = try XCTUnwrap(
            source.range(of: "static void shutdownEngineHostAndSDLOnMain")
        )
        let helperEnd = try XCTUnwrap(
            source.range(
                of: "static void completeEngineHostTeardown",
                range: helperStart.upperBound..<source.endIndex
            )
        )
        let helper = source[helperStart.lowerBound..<helperEnd.lowerBound]
        let detachment = try XCTUnwrap(helper.range(of: "waitForSurfaceDetachment();"))
        let settle = try XCTUnwrap(
            helper.range(of: "CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.016, false);")
        )
        let destruction = try XCTUnwrap(helper.range(of: "host->shutdown();"))

        XCTAssertLessThan(detachment.lowerBound, settle.lowerBound)
        XCTAssertLessThan(settle.lowerBound, destruction.lowerBound)
    }

    func testTerminationIntentReachesRubyBeforeSDLQuitIsConsumed() throws {
        let bridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )
        let sharedState = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/sharedstate.cpp"
        )

        XCTAssertTrue(bridge.contains("int mkxp_isTerminateRequested(void)"))
        XCTAssertTrue(
            sharedState.contains(
                "!p->rtData.rqTerm && !mkxp_isTerminateRequested()"
            ),
            "Ruby must be able to unwind even before the main SDL event loop consumes SDL_QUIT."
        )
    }

    func testSurfaceDetachmentAcknowledgementDoesNotDependOnSwiftUIOnChange() throws {
        let bridge = try repositorySource(
            "Sources/IOSRuntimeKit/NativeBridge/NativeEngineBridge.swift"
        )
        let player = try repositorySource("Sources/IOSApp/IOSGamePlayerView.swift")

        XCTAssertTrue(bridge.contains("context.onSurfaceDetachmentRequested()"))
        XCTAssertTrue(player.contains("detachForNativeDestruction()"))
        XCTAssertFalse(
            player.contains("nChange(of: runtime.isSurfaceDetachmentRequested)"),
            "The one-shot native ownership handoff must not rely on a coalescible view observation."
        )
    }

    func testPresentationGateClosesAdmissionBeforeDrainingOffMainActor() throws {
        let binding = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSNativePlatformBinding.swift"
        )
        let typedBridge = try repositorySource(
            "Sources/IOSRuntimeKit/NativeBridge/NativeEngineBridge.swift"
        )
        let nativeBridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )

        XCTAssertTrue(
            typedBridge.contains("\"mkxp_requestPresentationState\"")
        )
        XCTAssertTrue(
            typedBridge.contains("\"mkxp_applyPresentationState\"")
        )
        XCTAssertTrue(
            binding.contains("IOSNativePresentationGateCoordinator")
        )
        let coordinatorStart = try XCTUnwrap(
            binding.range(
                of: "final class IOSNativePresentationGateCoordinator"
            )
        )
        let bindingStart = try XCTUnwrap(
            binding.range(
                of: "public final class IOSNativePlatformBinding",
                range: coordinatorStart.upperBound..<binding.endIndex
            )
        )
        let coordinator = binding[
            coordinatorStart.lowerBound..<bindingStart.lowerBound
        ]
        let admissionClose = try XCTUnwrap(
            coordinator.range(
                of: "desiredStateToken = try requestPresentationState(isClosed)"
            )
        )
        let workerDrain = try XCTUnwrap(
            coordinator.range(
                of: "queue.async",
                range: admissionClose.upperBound..<coordinator.endIndex
            )
        )
        let blockingClose = try XCTUnwrap(
            coordinator.range(
                of: "let application = try applyPresentationState(",
                range: workerDrain.upperBound..<coordinator.endIndex
            )
        )
        XCTAssertLessThan(admissionClose.lowerBound, workerDrain.lowerBound)
        XCTAssertLessThan(workerDrain.lowerBound, blockingClose.lowerBound)
        XCTAssertTrue(
            coordinator.contains(
                "let generation = beginRequest(isClosed: isClosed)"
            )
        )
        XCTAssertTrue(
            coordinator.contains(
                "requestStateLock.lock()"
            )
        )
        XCTAssertTrue(
            coordinator.contains(
                "latestDesiredStateToken == desiredStateToken"
            )
        )
        XCTAssertTrue(
            coordinator.contains(
                "guard application == .applied"
            )
        )

        XCTAssertTrue(
            nativeBridge.contains(
                "uint64_t mkxp_requestPresentationState(bool suspended)"
            )
        )
        XCTAssertTrue(
            nativeBridge.contains(
                "int mkxp_applyPresentationState(uint64_t desiredStateToken)"
            )
        )
        XCTAssertTrue(
            nativeBridge.contains("s_presentationSuspendDrainGeneration")
        )
        let requestStart = try XCTUnwrap(
            nativeBridge.range(
                of: "uint64_t mkxp_requestPresentationState(bool suspended)"
            )
        )
        let applyStart = try XCTUnwrap(
            nativeBridge.range(
                of: "int mkxp_applyPresentationState(uint64_t desiredStateToken)",
                range: requestStart.upperBound..<nativeBridge.endIndex
            )
        )
        let requestBody = nativeBridge[
            requestStart.lowerBound..<applyStart.lowerBound
        ]
        XCTAssertFalse(requestBody.contains("s_presentationControlMutex"))
        XCTAssertFalse(requestBody.contains("s_presentationMutex"))
        XCTAssertTrue(
            requestBody.contains("s_presentationDesiredState.request(suspended)")
        )
        XCTAssertTrue(
            requestBody.contains(
                "EventThread::closePointerIngressForSurfaceMutation()"
            )
        )
        let applyBody = nativeBridge[
            applyStart.lowerBound..<nativeBridge.endIndex
        ]
        let presentationLock = try XCTUnwrap(
            applyBody.range(
                of: "std::lock_guard<std::recursive_timed_mutex> presentation("
            )
        )
        let desiredLock = try XCTUnwrap(
            applyBody.range(
                of: "s_presentationDesiredStateMutex",
                range: presentationLock.upperBound..<applyBody.endIndex
            )
        )
        let tokenRevalidation = try XCTUnwrap(
            applyBody.range(
                of: "isCurrent(desiredStateToken)",
                range: desiredLock.upperBound..<applyBody.endIndex
            )
        )
        XCTAssertLessThan(presentationLock.lowerBound, desiredLock.lowerBound)
        XCTAssertLessThan(desiredLock.lowerBound, tokenRevalidation.lowerBound)
        XCTAssertTrue(
            nativeBridge.contains("presentation_submission_gate_v3")
        )
        for profile in CertifiedXPGameProfile.allCases {
            XCTAssertTrue(
                profile.compatibilityPreset.requiredIOSNativeCapabilities
                    .contains(.presentationSubmissionGateV3),
                "\(profile.identifier) must require the nonblocking Metal gate"
            )
        }
    }

    func testControlEditorHandoffStaysPausedAndBindingsSurviveDeletion() throws {
        let player = try repositorySource(
            "Sources/IOSApp/IOSGamePlayerView.swift"
        )
        let overlay = try repositorySource(
            "Sources/IOSApp/IOSGameControlOverlay.swift"
        )

        XCTAssertTrue(player.contains("isTransitioningToControlEditor"))
        // One aggregate (pause menu, settings, editor, hand-off) owns the
        // gameplay pause, so the editor hand-off never lifts it.
        XCTAssertTrue(
            player.contains(
                "isEditingControls ||\n            isTransitioningToControlEditor"
            )
        )
        XCTAssertTrue(player.contains(".fgOnChange(of: isGameplayPresentationActive)"))
        let editorStart = try XCTUnwrap(
            player.range(of: "private func beginEditingControls()")
        )
        let exitStart = try XCTUnwrap(
            player.range(
                of: "private func beginCoordinatedExit()",
                range: editorStart.upperBound..<player.endIndex
            )
        )
        let editorHandoff = player[
            editorStart.lowerBound..<exitStart.lowerBound
        ]
        let transition = try XCTUnwrap(
            editorHandoff.range(
                of: "isTransitioningToControlEditor = true"
            )
        )
        let dismiss = try XCTUnwrap(
            editorHandoff.range(
                of: "isShowingSettings = false",
                range: transition.upperBound..<editorHandoff.endIndex
            )
        )
        XCTAssertLessThan(transition.lowerBound, dismiss.lowerBound)

        XCTAssertFalse(
            overlay.contains("element![keyPath: keyPath]"),
            "A stale SwiftUI binding must not crash after delete/reset."
        )
        XCTAssertTrue(overlay.contains("fallback: Value"))
        XCTAssertTrue(
            overlay.contains(
                "draft.elements.first { $0.id == id }?[keyPath: keyPath]"
            )
        )
    }

    func testShippingSceneLifecycleHasOneAuthorityAndInitialRunGetsANativeAck() throws {
        let app = try repositorySource(
            "Sources/IOSApp/RPGMakerRunnerIOSApp.swift"
        )
        let bridge = try repositorySource(
            "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
        )

        let sceneForwarderStart = try XCTUnwrap(
            app.range(of: "private func forwardSwiftUIScenePhase")
        )
        let bootstrapStart = try XCTUnwrap(
            app.range(
                of: "/// Lightweight UIKit bridge",
                range: sceneForwarderStart.upperBound..<app.endIndex
            )
        )
        let sceneForwarder = app[
            sceneForwarderStart.lowerBound..<bootstrapStart.lowerBound
        ]
        XCTAssertTrue(sceneForwarder.contains("#if RPGMR_SDL_ENTRYPOINT"))
        XCTAssertTrue(sceneForwarder.contains("_ = newPhase"))
        XCTAssertTrue(
            sceneForwarder.contains(
                "lifecycle.handleApplicationState(newPhase.platformApplicationState)"
            ),
            "The pure SwiftUI bootstrap must retain its lifecycle producer."
        )
        XCTAssertTrue(app.contains("func sceneDidBecomeActive(_ scene: UIScene)"))
        XCTAssertTrue(app.contains("lifecycle.handleApplicationState(.active)"))

        let readyStart = try XCTUnwrap(
            bridge.range(of: "void mkxp_setGameReady(void)")
        )
        let readyEnd = try XCTUnwrap(
            bridge.range(
                of: "int mkxp_isGameReady(void)",
                range: readyStart.upperBound..<bridge.endIndex
            )
        )
        let readyBody = bridge[readyStart.lowerBound..<readyEnd.lowerBound]
        let publishesReady = try XCTUnwrap(
            readyBody.range(of: "s_gameReady.store(true")
        )
        let acknowledgesCurrentGeneration = try XCTUnwrap(
            readyBody.range(
                of: "acknowledgeLifecycleRequest(lifecycleRequestSnapshot())"
            )
        )
        XCTAssertLessThan(
            publishesReady.lowerBound,
            acknowledgesCurrentGeneration.lowerBound,
            "Only the fully initialized native session may ACK its initial run."
        )
    }

    func testOrientationIsReassertedAfterSDLHandsTheSceneBackToTheHost() throws {
        let player = try repositorySource(
            "Sources/IOSApp/IOSGamePlayerView.swift"
        )
        let app = try repositorySource(
            "Sources/IOSApp/IOSRootHostingController.swift"
        )
        let orientation = try repositorySource(
            "Sources/IOSRuntimeKit/Platform/IOSOrientationController.swift"
        )
        let info = try repositorySource("IOSResources/Info.plist")
        let renderingTransition = try XCTUnwrap(
            player.range(
                of: "if oldPhase != .rendering, newPhase == .rendering"
            )
        )
        let successfulLaunch = try XCTUnwrap(
            player.range(
                of: "onSuccessfulLaunch()",
                range: renderingTransition.upperBound..<player.endIndex
            )
        )
        let transitionBody = player[
            renderingTransition.lowerBound..<successfulLaunch.upperBound
        ]
        XCTAssertTrue(
            transitionBody.contains(
                "reassertOrientationAfterNativeWindowHandoff()"
            )
        )

        let reassertionStart = try XCTUnwrap(
            player.range(
                of: "private func reassertOrientationAfterNativeWindowHandoff()"
            )
        )
        let surfaceChangeStart = try XCTUnwrap(
            player.range(
                of: "private func prepareForSurfaceGeometryChange()",
                range: reassertionStart.upperBound..<player.endIndex
            )
        )
        let reassertion = player[
            reassertionStart.lowerBound..<surfaceChangeStart.lowerBound
        ]
        XCTAssertTrue(
            reassertion.contains(
                "didReassertOrientationAfterNativeWindowHandoff"
            )
        )
        XCTAssertTrue(
            reassertion.contains(
                "lifecycle.orientation.applyGameplayPreference(orientationPreference)"
            )
        )
        XCTAssertTrue(
            reassertion.contains(
                "retrySurfaceMetricsAfterLifecycleBoundary()"
            )
        )
        XCTAssertTrue(info.contains("<key>UIRequiresFullScreen</key>"))
        // iOS takes the version as text; a number is passed over in silence.
        let keys = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: Data(info.utf8), format: nil) as? [String: Any]
        )
        XCTAssertEqual(keys["UIRequiresFullScreenIgnoredStartingWithVersion"] as? String, "26")
        XCTAssertTrue(
            app.contains(
                "override var prefersInterfaceOrientationLocked: Bool"
            )
        )
        XCTAssertTrue(
            orientation.contains(
                "prefersCurrentInterfaceOrientationLocked"
            )
        )
        XCTAssertTrue(
            orientation.contains(
                "setNeedsUpdateOfPrefersInterfaceOrientationLocked()"
            )
        )
    }

    func testUnlinkedModeIsSafeAndActionableBeforeEngineObjectsAreAdded() throws {
        guard case .unlinked(let missingSymbol) = NativeEngineBridge.linkStatus else {
            throw XCTSkip("The native engine is linked in this build.")
        }

        XCTAssertThrowsError(try NativeEngineBridge().resetSession()) { error in
            XCTAssertEqual(
                error as? NativeEngineBridgeError,
                .engineNotLinked(missingSymbol: missingSymbol)
            )
        }
    }

    func testNonFileGameURLIsRejectedBeforeCrossingTheCABI() {
        let bridge = NativeEngineBridge()
        let remoteURL = URL(string: "https://example.invalid/game")!

        XCTAssertThrowsError(try bridge.selectGame(at: remoteURL)) { error in
            XCTAssertEqual(
                error as? NativeEngineBridgeError,
                .invalidFileURL(remoteURL)
            )
        }
    }

    @MainActor
    func testSDLWindowIsNilWhenEngineIsNotLinked() throws {
        guard case .unlinked = NativeEngineBridge.linkStatus else {
            throw XCTSkip("The native engine is linked in this build.")
        }
        XCTAssertNil(NativeEngineBridge().sdlUIKitWindow())
    }

    private func nativeMainSource() throws -> String {
        try repositorySource("ThirdParty/mkxp-z-apple-mobile/src/main.cpp")
    }

    private func repositorySource(_ relativePath: String) throws -> String {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(relativePath)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: sourceURL.path),
            "The required source file must exist: \(relativePath)"
        )
        return try String(contentsOf: sourceURL, encoding: .utf8)
    }
}
