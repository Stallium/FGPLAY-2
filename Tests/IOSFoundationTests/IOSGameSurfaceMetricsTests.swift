import QuartzCore
import SwiftUI
import UIKit
@testable import IOSRuntimeKit
import XCTest

@MainActor
final class IOSGameSurfaceMetricsTests: XCTestCase {
    /// On a cold start the engine can take longer than two seconds to publish
    /// its window. It must still end up inside the player and not on top of
    /// it, where it hides every control.
    func testASlowEngineStillEndsUpInsideThePlayer() async throws {
        let handle = IOSGameSurfaceHandle()
        let host = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        host.rootViewController = UIHostingController(rootView: IOSGameSurface(handle: handle))
        host.isHidden = false
        host.layoutIfNeeded()

        let engine = UIWindow(frame: host.frame)
        let picture = UIView(frame: host.frame)
        engine.rootViewController = UIViewController()
        engine.rootViewController?.view = picture
        engine.isHidden = false
        let published = Date().addingTimeInterval(2.6)
        handle.installSDLWindowProvider { Date() < published ? nil : engine }
        defer {
            handle.clearSDLWindowProvider()
            engine.isHidden = true
            host.isHidden = true
        }

        let deadline = Date().addingTimeInterval(8)
        while picture.window !== host, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(engine.isHidden)
        XCTAssertTrue(picture.window === host)
    }

    func testQueuedForegroundOpenIsSupersededByImmediateInactiveClose()
        async {
        let queue = DispatchQueue(
            label: "IOSNativePresentationGateCoordinatorTests.blocked"
        )
        let blockerStarted = DispatchSemaphore(value: 0)
        let releaseBlocker = DispatchSemaphore(value: 0)
        queue.async {
            blockerStarted.signal()
            releaseBlocker.wait()
        }
        XCTAssertEqual(blockerStarted.wait(timeout: .now() + 1), .success)

        let calls = LockedPresentationGateCalls()
        let staleOpenCompletion = expectation(
            description: "stale open completion is suppressed"
        )
        staleOpenCompletion.isInverted = true
        let closeCompletion = expectation(description: "latest close completes")
        let coordinator = IOSNativePresentationGateCoordinator(
            queue: queue,
            requestPresentationState: {
                calls.request(isClosed: $0)
            },
            applyPresentationState: {
                calls.apply(desiredStateToken: $0)
            }
        )

        coordinator.setClosed(false) { _ in
            staleOpenCompletion.fulfill()
        }
        coordinator.setClosed(true) { errorDescription in
            XCTAssertNil(errorDescription)
            closeCompletion.fulfill()
        }
        releaseBlocker.signal()

        await fulfillment(
            of: [closeCompletion, staleOpenCompletion],
            timeout: 0.25
        )
        XCTAssertEqual(
            calls.snapshot(),
            ["request-open", "request-close", "set-closed"]
        )
    }

    func testInFlightForegroundOpenCannotBlockOrOutliveInactiveClose()
        async {
        let openApplyStarted = expectation(
            description: "old open reached native worker"
        )
        let staleOpenCompletion = expectation(
            description: "superseded in-flight open has no callback"
        )
        staleOpenCompletion.isInverted = true
        let closeCompletion = expectation(description: "latest close completes")
        let harness = InFlightPresentationGateHarness {
            openApplyStarted.fulfill()
        }
        let coordinator = IOSNativePresentationGateCoordinator(
            queue: DispatchQueue(
                label: "IOSNativePresentationGateCoordinatorTests.in-flight"
            ),
            requestPresentationState: {
                harness.request(isClosed: $0)
            },
            applyPresentationState: {
                harness.apply(desiredStateToken: $0)
            }
        )

        coordinator.setClosed(false) { _ in
            staleOpenCompletion.fulfill()
        }
        await fulfillment(of: [openApplyStarted], timeout: 1)

        // The worker remains deliberately blocked. MainActor must still be
        // able to publish a newer native close before that worker is released.
        coordinator.setClosed(true) { errorDescription in
            XCTAssertNil(errorDescription)
            closeCompletion.fulfill()
        }
        XCTAssertTrue(
            harness.snapshot().contains("request-close"),
            "The lifecycle close must not wait for the in-flight native open."
        )
        harness.releaseOpen()

        await fulfillment(
            of: [closeCompletion, staleOpenCompletion],
            timeout: 0.25
        )
        XCTAssertEqual(
            harness.snapshot(),
            [
                "request-open",
                "apply-open-start",
                "request-close",
                "apply-open-superseded",
                "set-closed",
            ]
        )
    }

    func testAFailedCloseDoesNotReachTheNextGame() async {
        struct NoAnswer: Error {}
        let calls = LockedPresentationGateCalls()
        let failsToClose = LockedPresentationGateCalls()
        let coordinator = IOSNativePresentationGateCoordinator(
            queue: DispatchQueue(
                label: "IOSNativePresentationGateCoordinatorTests.next-game"
            ),
            requestPresentationState: { calls.request(isClosed: $0) },
            applyPresentationState: { token in
                // Only the first game's close goes wrong.
                if failsToClose.snapshot().isEmpty {
                    _ = failsToClose.request(isClosed: true)
                    throw NoAnswer()
                }
                return calls.apply(desiredStateToken: token)
            }
        )
        let failed = expectation(description: "the first game reports it")
        coordinator.setClosed(true) { errorDescription in
            XCTAssertNotNil(errorDescription)
            failed.fulfill()
        }
        await fulfillment(of: [failed], timeout: 1)

        let opened = expectation(description: "the next game resumes")
        coordinator.setClosed(false) { errorDescription in
            XCTAssertNil(errorDescription)
            opened.fulfill()
        }
        await fulfillment(of: [opened], timeout: 1)
        XCTAssertEqual(calls.snapshot().last, "set-open")
    }

    func testHostDoesNotPublishOrEnterNativeTransactionWithoutMetalLayer() {
        let host = IOSGameSurfaceHostView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        let gameView = UIView()
        var beginCount = 0
        var metrics: [IOSGameSurfaceMetrics] = []
        host.performNativeSurfaceMutation = { _, _ in
            beginCount += 1
        }
        host.surfaceMetricsDidChange = { metrics.append($0) }

        host.install(gameView)
        host.layoutIfNeeded()

        XCTAssertEqual(beginCount, 0)
        XCTAssertTrue(metrics.isEmpty)
    }

    func testInputInvalidationPrecedesEachDistinctSurfaceTransaction() {
        let host = IOSGameSurfaceHostView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        let gameView = UIView()
        gameView.layer.addSublayer(CAMetalLayer())
        var events: [String] = []
        host.surfaceGeometryWillChange = {
            events.append("input-invalidated")
        }
        host.performNativeSurfaceMutation = { mutation, completion in
            events.append("native-transaction")
            completion(mutation(), nil)
        }
        host.surfaceMetricsDidChange = { _ in }

        host.install(gameView)
        host.layoutIfNeeded()

        XCTAssertEqual(events, [
            "input-invalidated",
            "native-transaction",
        ])

        events.removeAll()
        host.refreshEmbeddedGameViewLayout()
        XCTAssertTrue(events.isEmpty, "Un layout idéntico no debe invalidar entrada.")

        host.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        host.layoutIfNeeded()
        XCTAssertEqual(events, [
            "input-invalidated",
            "native-transaction",
        ])
    }

    func testReplacingMetalLayerInvalidatesInputAtUnchangedGeometry() {
        let host = IOSGameSurfaceHostView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        let gameView = UIView()
        let firstLayer = CAMetalLayer()
        gameView.layer.addSublayer(firstLayer)
        var invalidationCount = 0
        host.surfaceGeometryWillChange = {
            invalidationCount += 1
        }
        host.performNativeSurfaceMutation = { mutation, completion in
            completion(mutation(), nil)
        }
        host.surfaceMetricsDidChange = { _ in }

        host.install(gameView)
        host.layoutIfNeeded()
        XCTAssertEqual(invalidationCount, 1)

        firstLayer.removeFromSuperlayer()
        gameView.layer.addSublayer(CAMetalLayer())
        host.refreshEmbeddedGameViewLayout()

        XCTAssertEqual(
            invalidationCount,
            2,
            "Una generación de capa nueva debe cancelar entrada aunque el tamaño no cambie."
        )
    }

    func testMetalLayerAndPublishedMetricsShareOneAtomicGeneration() {
        let host = IOSGameSurfaceHostView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        let gameView = UIView()
        let metalLayer = CAMetalLayer()
        gameView.layer.addSublayer(metalLayer)
        var beginCount = 0
        var endCount = 0
        var metrics: [IOSGameSurfaceMetrics] = []
        host.performNativeSurfaceMutation = { mutation, completion in
            beginCount += 1
            let didApply = mutation()
            endCount += 1
            completion(didApply, nil)
        }
        host.surfaceMetricsDidChange = { metrics.append($0) }

        host.install(gameView)
        host.layoutIfNeeded()

        XCTAssertEqual(beginCount, 1)
        XCTAssertEqual(endCount, 1)
        XCTAssertEqual(metrics.count, 1)
        let first = try? XCTUnwrap(metrics.first)
        XCTAssertEqual(first?.generation, 1)
        XCTAssertEqual(first?.widthPoints, 800)
        XCTAssertEqual(first?.heightPoints, 600)
        XCTAssertEqual(
            metalLayer.drawableSize.width,
            CGFloat(first?.drawableWidthPixels ?? 0),
            accuracy: 0.001
        )
        XCTAssertEqual(
            metalLayer.drawableSize.height,
            CGFloat(first?.drawableHeightPixels ?? 0),
            accuracy: 0.001
        )
        XCTAssertEqual(metalLayer.frame, gameView.layer.bounds)

        host.refreshEmbeddedGameViewLayout()
        XCTAssertEqual(beginCount, 1, "Un layout idéntico no debe republicarse")
        XCTAssertEqual(metrics.count, 1)

        host.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        host.layoutIfNeeded()

        XCTAssertEqual(beginCount, 2)
        XCTAssertEqual(endCount, 2)
        XCTAssertEqual(metrics.map(\.generation), [1, 2])
        XCTAssertEqual(metrics.last?.widthPoints, 600)
        XCTAssertEqual(metrics.last?.heightPoints, 800)
        XCTAssertEqual(
            metalLayer.drawableSize.width,
            CGFloat(metrics.last?.drawableWidthPixels ?? 0),
            accuracy: 0.001
        )
        XCTAssertEqual(
            metalLayer.drawableSize.height,
            CGFloat(metrics.last?.drawableHeightPixels ?? 0),
            accuracy: 0.001
        )
    }

    func testRejectedNativeBoundaryDoesNotPublishHalfAppliedMetrics() {
        let host = IOSGameSurfaceHostView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        let gameView = UIView()
        let metalLayer = CAMetalLayer()
        gameView.layer.addSublayer(metalLayer)
        var allowsMutation = false
        var beginCount = 0
        var endCount = 0
        var metrics: [IOSGameSurfaceMetrics] = []
        host.performNativeSurfaceMutation = { mutation, completion in
            beginCount += 1
            guard allowsMutation else {
                completion(false, "rechazo de prueba")
                return
            }
            let didApply = mutation()
            endCount += 1
            completion(didApply, nil)
        }
        host.surfaceMetricsDidChange = { metrics.append($0) }

        host.install(gameView)
        host.layoutIfNeeded()

        XCTAssertGreaterThanOrEqual(beginCount, 1)
        XCTAssertEqual(endCount, 0)
        XCTAssertTrue(metrics.isEmpty)
        XCTAssertEqual(metalLayer.drawableSize, .zero)

        allowsMutation = true
        host.refreshEmbeddedGameViewLayout()

        XCTAssertEqual(endCount, 1)
        XCTAssertEqual(metrics.count, 1)
        XCTAssertEqual(metrics.first?.generation, 1)
    }

    func testRetryWaitsUntilNewOrientationIsAppliedAndPublished() async {
        let host = IOSGameSurfaceHostView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        let gameView = UIView()
        let metalLayer = CAMetalLayer()
        gameView.layer.addSublayer(metalLayer)
        var rejectedRotatedTransactions = 0
        var metrics: [IOSGameSurfaceMetrics] = []
        let rotatedMetricsPublished = expectation(
            description: "La orientación pendiente se publica automáticamente"
        )
        host.performNativeSurfaceMutation = { mutation, completion in
            if !metrics.isEmpty, rejectedRotatedTransactions < 2 {
                rejectedRotatedTransactions += 1
                completion(false, "rechazo de orientación de prueba")
                return
            }
            completion(mutation(), nil)
        }
        host.surfaceMetricsDidChange = {
            metrics.append($0)
            if $0.widthPoints == 600, $0.heightPoints == 800 {
                rotatedMetricsPublished.fulfill()
            }
        }

        host.install(gameView)
        host.layoutIfNeeded()
        XCTAssertEqual(metrics.map(\.generation), [1])

        host.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        host.layoutIfNeeded()
        XCTAssertEqual(metrics.map(\.generation), [1])

        await fulfillment(of: [rotatedMetricsPublished], timeout: 1)

        XCTAssertEqual(rejectedRotatedTransactions, 2)
        XCTAssertEqual(metrics.map(\.generation), [1, 2])
        XCTAssertEqual(metalLayer.frame, gameView.layer.bounds)
        XCTAssertEqual(
            metalLayer.drawableSize.width,
            CGFloat(metrics.last?.drawableWidthPixels ?? 0),
            accuracy: 0.001
        )
        XCTAssertEqual(
            metalLayer.drawableSize.height,
            CGFloat(metrics.last?.drawableHeightPixels ?? 0),
            accuracy: 0.001
        )
    }

    /// The phone folds while the game is busy with something long: the new
    /// size reaches it when it draws again, with nobody else asking.
    func testAGameThatWasBusyForLongStillGetsTheNewSize() async {
        let host = IOSGameSurfaceHostView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        host.patientLayerRetryDelayMilliseconds = 20
        let gameView = UIView()
        gameView.layer.addSublayer(CAMetalLayer())
        var rejections = 0
        var published: [IOSGameSurfaceMetrics] = []
        let arrived = expectation(description: "El tamaño nuevo llega cuando el juego vuelve a dibujar")
        host.performNativeSurfaceMutation = { mutation, completion in
            if !published.isEmpty, rejections < 14 {
                rejections += 1
                completion(false, "busy")
                return
            }
            completion(mutation(), nil)
        }
        host.surfaceMetricsDidChange = {
            published.append($0)
            if $0.widthPoints == 600 { arrived.fulfill() }
        }
        host.install(gameView)
        host.layoutIfNeeded()
        host.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        host.layoutIfNeeded()
        await fulfillment(of: [arrived], timeout: 5)
        XCTAssertEqual(rejections, 14)
        XCTAssertEqual(published.map(\.widthPoints), [800, 600])
    }

    /// Opening the phone, iOS tells the new margins before anything is laid
    /// out again: the view of the game still has its old frame then, and its
    /// layer kept it for good with a picture drawn for the new one.
    func testTheLayerTakesTheNewSizeEvenBeforeTheGameViewIsLaidOut() {
        let host = IOSGameSurfaceHostView(frame: CGRect(x: 0, y: 0, width: 669, height: 951))
        let gameView = UIView()
        let metalLayer = CAMetalLayer()
        gameView.layer.addSublayer(metalLayer)
        host.performNativeSurfaceMutation = { mutation, completion in completion(mutation(), nil) }
        var published: [IOSGameSurfaceMetrics] = []
        host.surfaceMetricsDidChange = { published.append($0) }
        host.install(gameView)
        host.layoutIfNeeded()
        XCTAssertEqual(metalLayer.frame, CGRect(x: 0, y: 0, width: 669, height: 951))

        host.bounds = CGRect(x: 0, y: 0, width: 951, height: 669)
        host.safeAreaInsetsDidChange()
        host.layoutIfNeeded()

        XCTAssertEqual(published.last?.widthPoints, 951)
        XCTAssertEqual(metalLayer.frame, CGRect(x: 0, y: 0, width: 951, height: 669))
        XCTAssertEqual(metalLayer.drawableSize.width / metalLayer.drawableSize.height, 951.0 / 669, accuracy: 0.01)
        XCTAssertEqual(gameView.frame, host.bounds)
    }

    func testLifecycleBoundaryRearmsExhaustedUnchangedGeometryAndWaitsForACK()
        async throws {
        let host = IOSGameSurfaceHostView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        let gameView = UIView()
        gameView.layer.addSublayer(CAMetalLayer())
        var allowsMutation = true
        var rejectedTransactions = 0
        var nextNativeGeneration: UInt64 = 0
        let appliedNativeGeneration = LockedUInt64()
        let retryBudgetExhausted = expectation(
            description: "Se consume el presupuesto acotado durante la pausa"
        )
        let portraitMetricsPublished = expectation(
            description: "El rearmado publica la geometría pendiente"
        )

        host.graphicsMetricsAppliedGenerationProvider = {
            appliedNativeGeneration.value
        }
        host.invalidateNativePointerForSurfaceGeometryChange = { true }
        host.performNativeSurfaceMutation = { mutation, completion in
            guard allowsMutation else {
                rejectedTransactions += 1
                if rejectedTransactions == 9 {
                    retryBudgetExhausted.fulfill()
                }
                completion(false, "presentation suspended")
                return
            }
            completion(mutation(), nil)
        }
        host.surfaceMetricsDidChange = { metrics in
            nextNativeGeneration += 1
            host.surfaceMetricsWereForwarded(
                hostGeneration: metrics.generation,
                nativeGeneration: nextNativeGeneration
            )
            if metrics.widthPoints == 600, metrics.heightPoints == 800 {
                portraitMetricsPublished.fulfill()
            }
        }
        host.setDirectPointerEnabled(true)
        host.install(gameView)
        host.layoutIfNeeded()

        let recognizer = try XCTUnwrap(
            gameView.gestureRecognizers?
                .compactMap { $0 as? UILongPressGestureRecognizer }
                .first
        )
        appliedNativeGeneration.value = 1
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(recognizer.isEnabled)

        allowsMutation = false
        host.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        host.layoutIfNeeded()
        await fulfillment(of: [retryBudgetExhausted], timeout: 3)
        XCTAssertGreaterThanOrEqual(rejectedTransactions, 9)
        XCTAssertFalse(recognizer.isEnabled)
        XCTAssertEqual(nextNativeGeneration, 1)

        allowsMutation = true
        host.retrySurfaceMetricsAfterLifecycleBoundary()
        await fulfillment(of: [portraitMetricsPublished], timeout: 1)
        XCTAssertEqual(nextNativeGeneration, 2)
        XCTAssertFalse(
            recognizer.isEnabled,
            "Rearmar UIKit no sustituye el ACK exacto de Graphics."
        )

        appliedNativeGeneration.value = 2
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(recognizer.isEnabled)
    }

    func testLayoutNeverWaitsSynchronouslyForNativeDrain() {
        let host = IOSGameSurfaceHostView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        let gameView = UIView()
        let metalLayer = CAMetalLayer()
        gameView.layer.addSublayer(metalLayer)
        var pendingMutation: IOSNativeSurfaceMutation?
        var pendingCompletion: IOSNativeSurfaceMutationCompletion?
        var metrics: [IOSGameSurfaceMetrics] = []
        host.performNativeSurfaceMutation = { mutation, completion in
            pendingMutation = mutation
            pendingCompletion = completion
        }
        host.surfaceMetricsDidChange = { metrics.append($0) }

        let started = ContinuousClock.now
        host.install(gameView)
        host.layoutIfNeeded()
        let elapsed = started.duration(to: .now)

        XCTAssertLessThan(
            elapsed,
            .milliseconds(50),
            "UIKit no debe esperar el drain nativo de hasta 80 ms"
        )
        XCTAssertNotNil(pendingMutation)
        XCTAssertTrue(metrics.isEmpty)

        let didApply = pendingMutation?() ?? false
        pendingCompletion?(didApply, nil)
        XCTAssertTrue(didApply)
        XCTAssertEqual(metrics.count, 1)
    }

    func testDirectPointerAdmissionStaysClosedUntilGraphicsAcknowledgesGeometry()
        async throws {
        let host = IOSGameSurfaceHostView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        let gameView = UIView()
        gameView.layer.addSublayer(CAMetalLayer())
        var pendingMutation: IOSNativeSurfaceMutation?
        var pendingCompletion: IOSNativeSurfaceMutationCompletion?
        var nextNativeGeneration: UInt64 = 0
        let appliedNativeGeneration = LockedUInt64()
        var directPointerReadiness: [Bool] = []
        host.directPointerReadinessDidChange = {
            directPointerReadiness.append($0)
        }
        host.graphicsMetricsAppliedGenerationProvider = {
            appliedNativeGeneration.value
        }
        host.invalidateNativePointerForSurfaceGeometryChange = { true }
        host.performNativeSurfaceMutation = { mutation, completion in
            pendingMutation = mutation
            pendingCompletion = completion
        }
        host.surfaceMetricsDidChange = { metrics in
            nextNativeGeneration += 1
            host.surfaceMetricsWereForwarded(
                hostGeneration: metrics.generation,
                nativeGeneration: nextNativeGeneration
            )
        }
        host.setDirectPointerEnabled(true)
        XCTAssertEqual(
            host.accessibilityValue,
            "direct-pointer-waiting-geometry"
        )
        XCTAssertEqual(directPointerReadiness.last, false)

        host.install(gameView)
        host.layoutIfNeeded()
        let recognizer = try XCTUnwrap(
            gameView.gestureRecognizers?
                .compactMap { $0 as? UILongPressGestureRecognizer }
                .first
        )
        XCTAssertFalse(
            recognizer.isEnabled,
            "No se admite un began antes de publicar la primera geometría."
        )

        let initialApply = try XCTUnwrap(pendingMutation)
        let initialCompletion = try XCTUnwrap(pendingCompletion)
        pendingMutation = nil
        pendingCompletion = nil
        let didApplyInitial = initialApply()
        initialCompletion(didApplyInitial, nil)
        XCTAssertTrue(didApplyInitial)
        XCTAssertFalse(
            recognizer.isEnabled,
            "Publicar UIKit no demuestra que Graphics haya consumido la generación."
        )
        appliedNativeGeneration.value = 1
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(recognizer.isEnabled)
        XCTAssertEqual(
            host.accessibilityValue,
            "direct-pointer-ready"
        )
        XCTAssertEqual(directPointerReadiness.last, true)
        host.recordNativeDirectPointerEvent(IOSDirectPointerEvent(
            phase: .ended,
            x: 120,
            y: 80,
            sequence: 7
        ))
        XCTAssertEqual(
            host.accessibilityValue,
            "direct-pointer-native-ended-7"
        )

        host.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        host.layoutIfNeeded()
        XCTAssertFalse(
            recognizer.isEnabled,
            "La admisión se cierra durante la transacción de rotación."
        )
        XCTAssertEqual(
            host.accessibilityValue,
            "direct-pointer-waiting-geometry"
        )
        XCTAssertEqual(directPointerReadiness.last, false)

        let rotatedApply = try XCTUnwrap(pendingMutation)
        let rotatedCompletion = try XCTUnwrap(pendingCompletion)
        let didApplyRotated = rotatedApply()
        rotatedCompletion(didApplyRotated, nil)
        XCTAssertTrue(didApplyRotated)
        XCTAssertFalse(recognizer.isEnabled)
        appliedNativeGeneration.value = 2
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(recognizer.isEnabled)
        XCTAssertEqual(
            host.accessibilityValue,
            "direct-pointer-ready"
        )
        XCTAssertEqual(directPointerReadiness.last, true)

        host.setDirectPointerEnabled(false)
        XCTAssertFalse(recognizer.isEnabled)
        XCTAssertEqual(directPointerReadiness.last, false)
    }

    func testGraphicsAcknowledgementDeadlineRejectsDuplicateAndLateCallbacks()
        async throws {
        let harness = GeometryAcknowledgementHarness()
        let timedOut = expectation(description: "ACK reaches monotonic deadline")
        harness.onFailure = { failure in
            if failure?.reason == .acknowledgementTimedOut {
                timedOut.fulfill()
            }
        }
        harness.install()
        let initial = try XCTUnwrap(harness.metrics.first)
        // A second callback for this host generation must not restart the
        // deadline, even if it claims a newer native generation.
        harness.now = harness.now.advanced(by: .milliseconds(900))
        harness.host.surfaceMetricsWereForwarded(
            hostGeneration: initial.generation,
            nativeGeneration: 2
        )
        harness.now = harness.now.advanced(by: .milliseconds(200))
        await fulfillment(of: [timedOut], timeout: 1)

        XCTAssertEqual(harness.failures.count, 1)
        XCTAssertEqual(harness.failures.last?.expectedNativeGeneration, 1)
        XCTAssertEqual(harness.host.accessibilityValue, "direct-pointer-geometry-failed")
        XCTAssertFalse(try harness.recognizer().isEnabled)
        XCTAssertEqual(harness.readiness.last, false)

        harness.appliedGeneration = 1
        harness.host.surfaceMetricsWereForwarded(
            hostGeneration: initial.generation,
            nativeGeneration: 1
        )
        harness.host.setDirectPointerEnabled(true)
        await Task.yield()
        XCTAssertFalse(try harness.recognizer().isEnabled)
        XCTAssertEqual(harness.failures.count, 1)
        XCTAssertNotNil(harness.host.graphicsMetricsAcknowledgementFailure)
        harness.host.uninstall(harness.gameView)
    }

    func testGraphicsAcknowledgementRecoveryRequiresFreshExactGeneration()
        async throws {
        let harness = GeometryAcknowledgementHarness()
        let timedOut = expectation(description: "initial ACK timeout")
        harness.onFailure = { failure in
            if failure != nil { timedOut.fulfill() }
        }
        harness.install()
        harness.now = harness.now.advanced(by: .seconds(2))
        await fulfillment(of: [timedOut], timeout: 1)
        harness.onFailure = nil

        let oldACKPolled = expectation(description: "old ACK is observed during recovery")
        harness.onPoll = {
            if harness.metrics.count == 2 {
                harness.onPoll = nil
                oldACKPolled.fulfill()
            }
        }
        harness.appliedGeneration = 1
        harness.host.retrySurfaceMetricsAfterLifecycleBoundary()
        XCTAssertEqual(harness.metrics.map(\.generation), [1, 2])
        XCTAssertEqual(harness.invalidations, 2)
        await fulfillment(of: [oldACKPolled], timeout: 1)
        XCTAssertFalse(try harness.recognizer().isEnabled)
        XCTAssertNil(harness.host.graphicsMetricsAcknowledgementFailure)

        let admitted = expectation(description: "fresh matching ACK opens recovery")
        harness.onReadiness = { if $0 { admitted.fulfill() } }
        harness.appliedGeneration = 2
        await fulfillment(of: [admitted], timeout: 1)
        XCTAssertTrue(try harness.recognizer().isEnabled)
        XCTAssertEqual(harness.host.accessibilityValue, "direct-pointer-ready")
        harness.host.uninstall(harness.gameView)
    }

    func testGraphicsAcknowledgementRecoveryBudgetStopsRepeatedLifecycleRetries()
        async throws {
        let harness = GeometryAcknowledgementHarness()
        let firstFailure = expectation(description: "first timeout")
        harness.onFailure = { if $0 != nil { firstFailure.fulfill() } }
        harness.install()
        harness.now = harness.now.advanced(by: .seconds(2))
        await fulfillment(of: [firstFailure], timeout: 1)

        let recoveryFailure = expectation(description: "recovery timeout")
        harness.onFailure = { if $0 != nil { recoveryFailure.fulfill() } }
        harness.host.retrySurfaceMetricsAfterLifecycleBoundary()
        harness.now = harness.now.advanced(by: .seconds(2))
        await fulfillment(of: [recoveryFailure], timeout: 1)
        harness.onFailure = nil
        for _ in 0..<5 {
            harness.host.retrySurfaceMetricsAfterLifecycleBoundary()
            harness.host.setDirectPointerEnabled(true)
        }
        await Task.yield()
        XCTAssertEqual(harness.metrics.count, 2)
        XCTAssertEqual(harness.invalidations, 2)
        XCTAssertEqual(harness.failures.count, 2)
        XCTAssertFalse(try harness.recognizer().isEnabled)

        // A real new geometry owns a new budget; it still requires its own
        // ACK rather than accepting the failed generation 2.
        harness.host.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        harness.host.layoutIfNeeded()
        XCTAssertEqual(harness.metrics.count, 3)
        let admitted = expectation(description: "new geometry has exact ACK")
        harness.onReadiness = { if $0 { admitted.fulfill() } }
        harness.appliedGeneration = 3
        await fulfillment(of: [admitted], timeout: 1)
        XCTAssertTrue(try harness.recognizer().isEnabled)
        harness.host.uninstall(harness.gameView)
    }

    func testNativeSessionResetRepublishesGeometryWithoutReusingOldACK()
        async throws {
        let harness = GeometryAcknowledgementHarness()
        harness.install()
        let oldMetrics = try XCTUnwrap(harness.metrics.first)
        // Erase native epoch while an ACK from the previous publication is
        // still pending. Host counters intentionally remain monotonic.
        harness.appliedGeneration = 0
        harness.host.nativeSessionDidReset()
        XCTAssertEqual(harness.metrics.map(\.generation), [1, 2])
        XCTAssertEqual(harness.invalidations, 2)
        XCTAssertFalse(try harness.recognizer().isEnabled)

        let oldACKPolled = expectation(description: "stale epoch ACK cannot admit fresh geometry")
        harness.onPoll = {
            harness.onPoll = nil
            oldACKPolled.fulfill()
        }
        harness.appliedGeneration = 1
        harness.host.surfaceMetricsWereForwarded(
            hostGeneration: oldMetrics.generation,
            nativeGeneration: 1
        )
        await fulfillment(of: [oldACKPolled], timeout: 1)
        XCTAssertFalse(try harness.recognizer().isEnabled)
        XCTAssertNil(harness.host.graphicsMetricsAcknowledgementFailure)

        let admitted = expectation(description: "new epoch acknowledges fresh publication")
        harness.onReadiness = { if $0 { admitted.fulfill() } }
        harness.appliedGeneration = 2
        await fulfillment(of: [admitted], timeout: 1)
        XCTAssertTrue(try harness.recognizer().isEnabled)
        harness.host.uninstall(harness.gameView)
    }

    func testUnexpectedRendererGenerationClosesReadinessAndReportsFailure()
        async throws {
        let harness = GeometryAcknowledgementHarness()
        let failureReported = expectation(description: "future renderer generation is rejected")
        harness.onFailure = { failure in
            if failure?.reason == .unexpectedRendererGeneration {
                failureReported.fulfill()
            }
        }
        harness.appliedGeneration = 9
        harness.install()
        await fulfillment(of: [failureReported], timeout: 1)
        XCTAssertEqual(harness.failures.last?.expectedNativeGeneration, 1)
        XCTAssertEqual(harness.failures.last?.observedNativeGeneration, 9)
        XCTAssertFalse(try harness.recognizer().isEnabled)
        harness.appliedGeneration = 1
        harness.host.setDirectPointerEnabled(true)
        await Task.yield()
        XCTAssertFalse(try harness.recognizer().isEnabled)
        XCTAssertEqual(harness.failures.count, 1)
        harness.host.uninstall(harness.gameView)
    }

    func testSupersededGraphicsAcknowledgementCannotOpenNewGeometry()
        async throws {
        let host = IOSGameSurfaceHostView(
            frame: CGRect(x: 0, y: 0, width: 800, height: 600)
        )
        let gameView = UIView()
        gameView.layer.addSublayer(CAMetalLayer())
        var pendingMutation: IOSNativeSurfaceMutation?
        var pendingCompletion: IOSNativeSurfaceMutationCompletion?
        var nextNativeGeneration: UInt64 = 0
        let appliedNativeGeneration = LockedUInt64()
        host.graphicsMetricsAppliedGenerationProvider = {
            appliedNativeGeneration.value
        }
        host.invalidateNativePointerForSurfaceGeometryChange = { true }
        host.performNativeSurfaceMutation = { mutation, completion in
            pendingMutation = mutation
            pendingCompletion = completion
        }
        host.surfaceMetricsDidChange = { metrics in
            nextNativeGeneration += 1
            host.surfaceMetricsWereForwarded(
                hostGeneration: metrics.generation,
                nativeGeneration: nextNativeGeneration
            )
        }
        host.setDirectPointerEnabled(true)
        host.install(gameView)
        host.layoutIfNeeded()
        let recognizer = try XCTUnwrap(
            gameView.gestureRecognizers?
                .compactMap { $0 as? UILongPressGestureRecognizer }
                .first
        )

        XCTAssertTrue(try XCTUnwrap(pendingMutation)())
        try XCTUnwrap(pendingCompletion)(true, nil)
        appliedNativeGeneration.value = 1
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(recognizer.isEnabled)

        host.frame = CGRect(x: 0, y: 0, width: 600, height: 800)
        host.layoutIfNeeded()
        XCTAssertTrue(try XCTUnwrap(pendingMutation)())
        try XCTUnwrap(pendingCompletion)(true, nil)
        XCTAssertFalse(recognizer.isEnabled)

        // Supersede generation 2 before Graphics acknowledges it.
        host.frame = CGRect(x: 0, y: 0, width: 500, height: 900)
        host.layoutIfNeeded()
        XCTAssertTrue(try XCTUnwrap(pendingMutation)())
        try XCTUnwrap(pendingCompletion)(true, nil)
        appliedNativeGeneration.value = 2
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(
            recognizer.isEnabled,
            "El ACK viejo no puede abrir coordenadas de la generación 3."
        )

        appliedNativeGeneration.value = 3
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(recognizer.isEnabled)
    }
}

@MainActor
private final class GeometryAcknowledgementHarness {
    let host = IOSGameSurfaceHostView(
        frame: CGRect(x: 0, y: 0, width: 800, height: 600)
    )
    let gameView = UIView()
    var now = ContinuousClock.now
    var appliedGeneration: UInt64 = 0
    var metrics: [IOSGameSurfaceMetrics] = []
    var failures: [IOSGameSurfaceGeometryFailure] = []
    var readiness: [Bool] = []
    var invalidations = 0
    var onFailure: ((IOSGameSurfaceGeometryFailure?) -> Void)?
    var onReadiness: ((Bool) -> Void)?
    var onPoll: (() -> Void)?

    init() {
        gameView.layer.addSublayer(CAMetalLayer())
        host.graphicsMetricsAcknowledgementTimeout = .seconds(1)
        host.graphicsMetricsAcknowledgementNow = { [weak self] in
            self?.now ?? ContinuousClock.now
        }
        host.graphicsMetricsAppliedGenerationProvider = { [weak self] in
            self?.onPoll?()
            return self?.appliedGeneration ?? 0
        }
        host.graphicsMetricsAcknowledgementFailureDidChange = { [weak self] failure in
            if let failure { self?.failures.append(failure) }
            self?.onFailure?(failure)
        }
        host.directPointerReadinessDidChange = { [weak self] isReady in
            self?.readiness.append(isReady)
            self?.onReadiness?(isReady)
        }
        host.invalidateNativePointerForSurfaceGeometryChange = { [weak self] in
            self?.invalidations += 1
            return true
        }
        host.performNativeSurfaceMutation = { mutation, completion in
            completion(mutation(), nil)
        }
        host.surfaceMetricsDidChange = { [weak self] metrics in
            guard let self else { return }
            self.metrics.append(metrics)
            host.surfaceMetricsWereForwarded(
                hostGeneration: metrics.generation,
                nativeGeneration: UInt64(self.metrics.count)
            )
        }
        host.setDirectPointerEnabled(true)
    }

    func install() {
        host.install(gameView)
        host.layoutIfNeeded()
    }

    func recognizer() throws -> UILongPressGestureRecognizer {
        try XCTUnwrap(gameView.gestureRecognizers?
            .compactMap { $0 as? UILongPressGestureRecognizer }.first)
    }
}

private final class LockedUInt64: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: UInt64

    init(_ value: UInt64 = 0) {
        storage = value
    }

    var value: UInt64 {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
}

private final class LockedPresentationGateCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    private var latestToken: UInt64 = 0
    private var requestedState: [UInt64: Bool] = [:]

    func request(isClosed: Bool) -> UInt64 {
        lock.lock()
        latestToken &+= 1
        let token = latestToken
        requestedState[token] = isClosed
        values.append(isClosed ? "request-close" : "request-open")
        lock.unlock()
        return token
    }

    func apply(
        desiredStateToken: UInt64
    ) -> NativePresentationStateApplication {
        lock.lock()
        defer { lock.unlock() }
        guard desiredStateToken == latestToken,
              let isClosed = requestedState[desiredStateToken]
        else {
            return .superseded
        }
        values.append(isClosed ? "set-closed" : "set-open")
        return .applied
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private final class InFlightPresentationGateHarness: @unchecked Sendable {
    private let lock = NSLock()
    private let openRelease = DispatchSemaphore(value: 0)
    private let onOpenApplyStarted: () -> Void
    private var latestToken: UInt64 = 0
    private var requestedState: [UInt64: Bool] = [:]
    private var values: [String] = []

    init(onOpenApplyStarted: @escaping () -> Void) {
        self.onOpenApplyStarted = onOpenApplyStarted
    }

    func request(isClosed: Bool) -> UInt64 {
        lock.lock()
        latestToken &+= 1
        let token = latestToken
        requestedState[token] = isClosed
        values.append(isClosed ? "request-close" : "request-open")
        lock.unlock()
        return token
    }

    func apply(
        desiredStateToken: UInt64
    ) -> NativePresentationStateApplication {
        lock.lock()
        let isClosed = requestedState[desiredStateToken] ?? true
        if !isClosed {
            values.append("apply-open-start")
            lock.unlock()
            onOpenApplyStarted()
            openRelease.wait()
            lock.lock()
        }
        defer { lock.unlock() }
        guard desiredStateToken == latestToken else {
            values.append(
                isClosed
                    ? "apply-close-superseded"
                    : "apply-open-superseded"
            )
            return .superseded
        }
        values.append(isClosed ? "set-closed" : "set-open")
        return .applied
    }

    func releaseOpen() {
        openRelease.signal()
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}
