import Combine
import CompatibilityKit
import Foundation
import PlayerCore
@testable import RGSSRuntimeKit
@testable import FGplay
import XCTest

#if os(macOS)
import AppKit
#endif

@MainActor
final class LibraryViewModelTests: XCTestCase {
    func testLaunchPersistsResolvesPreparesPresentsThenStartsRGSSSession() async throws {
        let originalRecord = makeGameRecord(title: "Pokemon Test")
        var editedRecord = originalRecord
        editedRecord.version = "2.0"

        let request = makeTestLaunchRequest(gameID: originalRecord.id, gameTitle: editedRecord.title)
        let prepared = makePreparedLaunch(for: request)
        let coordinator = MockLibraryCoordinator(
            launchContext: (editedRecord, request)
        )
        let probe = LaunchProbe()
        let startExpectation = expectation(description: "RGSS session started")

        var observedSteps: [LibraryViewModel.LaunchStep] = []
        var model: LibraryViewModel!
        model = LibraryViewModel(
            coordinator: coordinator,
            rgssLaunchSessionFactory: { request in
                RGSSLaunchSession(
                    request: request,
                    prepareOperation: { _ in prepared },
                    processStartStrategy: { startedSession, _ in
                        probe.startCallCount += 1
                        if case .rgss(let activeSession) = model.activeLaunch {
                            probe.startSawPresentedSession = activeSession === startedSession
                        }
                        startExpectation.fulfill()
                        return 7331
                    },
                    startupWatchdogNanoseconds: 1_000_000_000
                )
            },
            yieldForLaunchPresentation: {
                probe.yieldCallCount += 1
                await Task.yield()
            },
            launchStepObserver: { step in
                observedSteps.append(step)
            }
        )

        model.games = [originalRecord]
        model.selectedGameID = originalRecord.id

        model.launch(editedRecord)
        await fulfillment(of: [startExpectation], timeout: 2.0)
        let didPersistHistory = await coordinator.waitUntilUpdatedRecordCount(2)
        XCTAssertTrue(didPersistHistory, "Launch history was not persisted before the timeout")

        XCTAssertEqual(observedSteps, [.save, .resolve, .prepare, .present, .start])
        XCTAssertEqual(probe.yieldCallCount, 1)
        XCTAssertEqual(probe.startCallCount, 1)
        XCTAssertTrue(probe.startSawPresentedSession)

        let recordedOperations = await coordinator.recordedOperations()
        XCTAssertEqual(recordedOperations.updatedRecords.count, 2)
        XCTAssertEqual(recordedOperations.updatedRecords.first, editedRecord)
        XCTAssertEqual(recordedOperations.updatedRecords.last?.id, editedRecord.id)
        XCTAssertEqual(recordedOperations.updatedRecords.last?.version, editedRecord.version)
        XCTAssertNotNil(recordedOperations.updatedRecords.last?.lastPlayedAt)
        XCTAssertEqual(recordedOperations.resolvedRecords, [editedRecord])

        guard case .rgss(let activeSession) = model.activeLaunch else {
            return XCTFail("La launch sheet deberia contener una sesion RGSS activa.")
        }
        XCTAssertEqual(activeSession.request.gameID, originalRecord.id)
        XCTAssertTrue(model.hasActiveRGSSSession(for: originalRecord.id))
        XCTAssertTrue(model.hasActiveRuntime(for: originalRecord.id))
        XCTAssertFalse(model.hasActiveRuntime(for: UUID()))
    }

    func testActiveRGSSSessionSuspendsDiagnosticsRefreshAndTailLoads() async throws {
        let record = makeGameRecord(title: "Pokemon Z")
        let request = makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        let prepared = makePreparedLaunch(for: request)
        let coordinator = MockLibraryCoordinator(
            launchContext: (record, request)
        )
        let startExpectation = expectation(description: "RGSS session started")

        let model = LibraryViewModel(
            coordinator: coordinator,
            rgssLaunchSessionFactory: { request in
                RGSSLaunchSession(
                    request: request,
                    prepareOperation: { _ in prepared },
                    processStartStrategy: { _, _ in
                        startExpectation.fulfill()
                        return 9001
                    },
                    startupWatchdogNanoseconds: 1_000_000_000
                )
            }
        )

        model.games = [record]
        model.selectedGameID = record.id
        model.launch(record)
        await fulfillment(of: [startExpectation], timeout: 2.0)

        await model.refreshDiagnosticsSummary()
        await model.loadDiagnosticsTail(limit: 50)

        let recordedOperations = await coordinator.recordedOperations()
        XCTAssertEqual(recordedOperations.summaryCallCount, 0)
        XCTAssertEqual(recordedOperations.tailCallCount, 0)
        XCTAssertTrue(model.diagnostics.isEmpty)
        XCTAssertTrue(model.hasActiveRGSSSession(for: record.id))
    }

    func testChangingSelectionAwaitsRGSSCleanupBeforeSelectingNextGame() async throws {
        let firstRecord = makeGameRecord(title: "Pokemon First")
        let secondRecord = makeGameRecord(title: "Pokemon Second")
        let request = makeTestLaunchRequest(gameID: firstRecord.id, gameTitle: firstRecord.title)
        let prepared = makePreparedLaunch(for: request)
        let startExpectation = expectation(description: "RGSS session started")
        let coordinator = MockLibraryCoordinator(launchContext: (firstRecord, request))
        let model = LibraryViewModel(
            coordinator: coordinator,
            rgssLaunchSessionFactory: { request in
                RGSSLaunchSession(
                    request: request,
                    prepareOperation: { _ in prepared },
                    processStartStrategy: { _, _ in
                        startExpectation.fulfill()
                        return 7_331
                    },
                    diagnosticsStore: DiagnosticsStore(
                        directoryURL: FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    )
                )
            }
        )
        model.games = [firstRecord, secondRecord]
        model.selectedGameID = firstRecord.id
        model.launch(firstRecord)
        await fulfillment(of: [startExpectation], timeout: 2)
        let session = try XCTUnwrap(model.activeRGSSSession)

        await model.selectGame(secondRecord.id)

        XCTAssertEqual(model.selectedGameID, secondRecord.id)
        XCTAssertNil(model.activeLaunch)
        XCTAssertNil(model.activeRGSSSession)
        XCTAssertFalse(session.isSessionActive)
        guard case .exited = session.state else {
            return XCTFail("La seleccion debe esperar a que termine la sesion anterior.")
        }
    }

    func testConcurrentSelectionRequestsKeepTheLatestUserIntent() async throws {
        let firstRecord = makeGameRecord(title: "Pokemon First")
        let staleRecord = makeGameRecord(title: "Pokemon Stale")
        let latestRecord = makeGameRecord(title: "Pokemon Latest")
        let request = makeTestLaunchRequest(
            gameID: firstRecord.id,
            gameTitle: firstRecord.title
        )
        let gate = SelectionRuntimeStopGate()
        let coordinator = MockLibraryCoordinator(
            launchContext: (firstRecord, request)
        )
        let model = LibraryViewModel(
            coordinator: coordinator,
            selectionRuntimeStopBarrier: {
                await gate.suspendSelection()
            }
        )
        model.games = [firstRecord, staleRecord, latestRecord]
        model.selectedGameID = firstRecord.id
        model.activeLaunch = .html(request)

        let staleSelection = Task {
            await model.selectGame(staleRecord.id)
        }
        await gate.waitUntilSuspended()
        let latestWasAccepted = await model.selectGame(latestRecord.id)
        await gate.resumeSelection()
        let staleWasAccepted = await staleSelection.value

        XCTAssertTrue(latestWasAccepted)
        XCTAssertFalse(staleWasAccepted)
        XCTAssertEqual(model.selectedGameID, latestRecord.id)
    }

    func testDeletingGameInvalidatesSelectionSuspendedDuringRuntimeStop() async throws {
        let firstRecord = makeGameRecord(title: "Pokemon First")
        let deletedRecord = makeGameRecord(title: "Pokemon Deleted")
        let request = makeTestLaunchRequest(
            gameID: firstRecord.id,
            gameTitle: firstRecord.title
        )
        let gate = SelectionRuntimeStopGate()
        let coordinator = SelectionRemovalCoordinator(records: [firstRecord, deletedRecord])
        let model = LibraryViewModel(
            coordinator: coordinator,
            selectionRuntimeStopBarrier: {
                await gate.suspendSelection()
            }
        )
        model.games = [firstRecord, deletedRecord]
        model.selectedGameID = firstRecord.id
        model.activeLaunch = .html(request)

        let pendingSelection = Task {
            await model.selectGame(deletedRecord.id)
        }
        await gate.waitUntilSuspended()

        model.removeGame(deletedRecord)
        await coordinator.waitUntilRemoved(deletedRecord.id)
        for _ in 0..<80 where model.isBusy {
            try? await Task.sleep(for: .milliseconds(10))
        }

        await gate.resumeSelection()
        let deletedSelectionWasAccepted = await pendingSelection.value

        XCTAssertFalse(deletedSelectionWasAccepted)
        XCTAssertEqual(model.games, [firstRecord])
        XCTAssertEqual(model.selectedGameID, firstRecord.id)
        XCTAssertFalse(model.isBusy)
    }

    func testRepeatedSelectionOfSameGameStillPublishesCertificationReport() async throws {
        let record = makeGameRecord(title: "Pokemon Certified")
        let report = makeCertificationImportReport(for: record)
        let coordinator = CertificationReportGateCoordinator(record: record, report: report)
        let model = LibraryViewModel(coordinator: coordinator)
        model.games = [record]
        model.selectedGameID = record.id

        let firstSelection = Task {
            await model.selectGame(record.id)
        }
        await coordinator.waitUntilFirstReportStarts()

        let latestSelectionWasAccepted = await model.selectGame(record.id)
        XCTAssertTrue(latestSelectionWasAccepted)
        XCTAssertEqual(model.selectedCertificationReport, report)

        await coordinator.resumeFirstReport()
        let firstSelectionWasAccepted = await firstSelection.value
        XCTAssertFalse(firstSelectionWasAccepted)
        XCTAssertEqual(model.selectedCertificationReport, report)
    }

    func testLoadReplacesSelectionThatIsMissingFromLibrary() async {
        let record = makeGameRecord(title: "Pokemon Remaining")
        let request = makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        let model = LibraryViewModel(
            coordinator: MockLibraryCoordinator(launchContext: (record, request))
        )
        model.selectedGameID = UUID()

        await model.load()

        XCTAssertEqual(model.games, [record])
        XCTAssertEqual(model.selectedGameID, record.id)
    }


    func testRemovingGameCancelsPendingLaunchBeforeItCanPublish() async throws {
        let record = makeGameRecord(title: "Pokemon Pending Removal")
        let request = makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        let coordinator = LaunchResolutionGateCoordinator(record: record, request: request)
        let model = LibraryViewModel(coordinator: coordinator)
        model.games = [record]
        model.selectedGameID = record.id

        model.launch(record)
        await coordinator.waitUntilResolutionStarts()

        model.removeGame(record)
        XCTAssertNil(model.activeLaunch)
        await coordinator.resumeResolution()
        await coordinator.waitUntilRemoved()
        for _ in 0..<80 where model.isBusy {
            try? await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertNil(model.activeLaunch)
        XCTAssertTrue(model.games.isEmpty)
        XCTAssertNil(model.selectedGameID)
        XCTAssertFalse(model.isBusy)
    }

    func testAGameStaysClosedWhileItsSavesAreRestored() async throws {
        let record = makeGameRecord(title: "Aventura Pixel")
        let request = makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        let coordinator = LaunchResolutionGateCoordinator(record: record, request: request)
        let model = LibraryViewModel(coordinator: coordinator)
        model.games = [record]
        model.selectedGameID = record.id
        // It was already opening when the player asked for the other save.
        model.launch(record)
        await coordinator.waitUntilResolutionStarts()
        let opening = Task { try? await Task.sleep(for: .milliseconds(20)); await coordinator.resumeResolution() }

        var restored = false
        await model.keepingClosed(record.id) {
            XCTAssertNil(model.activeLaunch)
            model.launch(record)
            model.removeGame(record)
            try? await Task.sleep(for: .milliseconds(40))
            XCTAssertNil(model.activeLaunch)
            XCTAssertFalse(model.isBusy, "Nothing started")
            XCTAssertNotNil(model.errorMessage)
            restored = true
        }
        await opening.value
        XCTAssertTrue(restored)
        XCTAssertEqual(model.games.map(\.id), [record.id])

        // Afterwards it opens as always.
        _ = try XCTUnwrap(model.games.first)
        model.launch(record)
        await coordinator.waitUntilResolutionStarts()
        let closing = Task { await coordinator.resumeResolution() }
        await model.prepareForApplicationTermination()
        await closing.value
    }

    func testRemovingGameRejectsNewLaunchUntilRemovalFinishes() async throws {
        let record = makeGameRecord(title: "Pokemon Removal In Progress")
        let coordinator = RemovalGateCoordinator(record: record)
        let model = LibraryViewModel(coordinator: coordinator)
        model.games = [record]
        model.selectedGameID = record.id

        model.removeGame(record)
        await coordinator.waitUntilRemovalStarts()

        model.launch(record)
        try? await Task.sleep(for: .milliseconds(25))

        XCTAssertNil(model.activeLaunch)
        let resolveCallCount = await coordinator.resolveCallCount()
        XCTAssertEqual(resolveCallCount, 0)

        await coordinator.resumeRemoval()
        for _ in 0..<80 where model.isBusy {
            try? await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertTrue(model.games.isEmpty)
        XCTAssertNil(model.selectedGameID)
        XCTAssertFalse(model.isBusy)
    }

    func testSuccessfulRemovalStaysLocallyRemovedWhenReloadFails() async throws {
        let record = makeGameRecord(title: "Pokemon Removed Before Reload Failure")
        let coordinator = RemovalReloadFailureCoordinator(record: record)
        let model = LibraryViewModel(coordinator: coordinator)
        model.games = [record]
        model.selectedGameID = record.id

        model.removeGame(record)
        await coordinator.waitUntilRemoved()
        for _ in 0..<80 where model.isBusy {
            try? await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertTrue(model.games.isEmpty)
        XCTAssertNil(model.selectedGameID)
        XCTAssertNotNil(model.libraryLoadErrorMessage)

        model.launch(record)
        try? await Task.sleep(for: .milliseconds(25))
        let resolveCallCount = await coordinator.resolveCallCount()
        XCTAssertEqual(resolveCallCount, 0)
        XCTAssertNil(model.activeLaunch)
    }

    func testDismissingRGSSSheetAwaitsCleanupAndClearsTrackedSession() async throws {
        let record = makeGameRecord(title: "Pokemon Close")
        let request = makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        let prepared = makePreparedLaunch(for: request)
        let startExpectation = expectation(description: "RGSS session started")
        let model = LibraryViewModel(
            coordinator: MockLibraryCoordinator(launchContext: (record, request)),
            rgssLaunchSessionFactory: { request in
                RGSSLaunchSession(
                    request: request,
                    prepareOperation: { _ in prepared },
                    processStartStrategy: { _, _ in
                        startExpectation.fulfill()
                        return 8_808
                    },
                    diagnosticsStore: DiagnosticsStore(
                        directoryURL: FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    )
                )
            }
        )
        model.games = [record]
        model.selectedGameID = record.id
        model.launch(record)
        await fulfillment(of: [startExpectation], timeout: 2)
        let session = try XCTUnwrap(model.activeRGSSSession)

        await model.dismissActiveRGSSLaunch(for: session.id)

        XCTAssertNil(model.activeLaunch)
        XCTAssertNil(model.activeRGSSSession)
        XCTAssertFalse(session.isSessionActive)
    }

    func testPokemonAnilUpdateRequestClosesGameAndStartsNativeUpdater() async throws {
        let record = makeGameRecord(title: "Pokémon Añil 4.0")
        let request = makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        let prepared = makePreparedLaunch(for: request)
        let startExpectation = expectation(description: "Pokémon Añil session started")
        let model = LibraryViewModel(
            coordinator: MockLibraryCoordinator(launchContext: (record, request)),
            rgssLaunchSessionFactory: { request in
                RGSSLaunchSession(
                    request: request,
                    prepareOperation: { _ in prepared },
                    processStartStrategy: { _, _ in
                        startExpectation.fulfill()
                        return 9_403
                    },
                    diagnosticsStore: DiagnosticsStore(
                        directoryURL: FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    )
                )
            },
            pokemonAnilVersionChecker: { _ in
                try await Task.sleep(for: .seconds(30))
                throw CancellationError()
            }
        )
        model.games = [record]
        model.selectedGameID = record.id
        model.launch(record)
        await fulfillment(of: [startExpectation], timeout: 2)
        let session = try XCTUnwrap(model.activeRGSSSession)

        await model.presentPokemonAnilUpdateRequest(for: record.id)

        XCTAssertNil(model.pendingPokemonAnilUpdateGameID)
        XCTAssertTrue(model.isPokemonAnilUpdateInProgress)
        XCTAssertEqual(model.pokemonAnilUpdateProgress?.phase, .checking)
        XCTAssertNil(model.activeLaunch)
        XCTAssertNil(model.activeRGSSSession)
        XCTAssertFalse(session.isSessionActive)

        model.launch(record)
        XCTAssertNil(model.activeLaunch, "The managed game must stay closed while its files are replaced")
        XCTAssertFalse(model.isBusy)
        model.cancelPokemonAnilUpdate()
    }

    func testPokemonAnilUpdateBarrierStartsBeforeDrainingInFlightLaunch() async throws {
        let record = makeGameRecord(title: "Pokémon Añil 4.0")
        let request = makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        let resolveGate = AsyncTestGate()
        let coordinator = MockLibraryCoordinator(
            launchContext: (record, request),
            resolveLaunchBarrier: { await resolveGate.wait() }
        )
        let model = LibraryViewModel(
            coordinator: coordinator,
            pokemonAnilVersionChecker: { _ in
                try await Task.sleep(for: .seconds(30))
                throw CancellationError()
            }
        )
        model.games = [record]
        model.selectedGameID = record.id
        model.launch(record)
        let launchIsBlocked = await resolveGate.waitUntilBlocked()
        XCTAssertTrue(launchIsBlocked)

        let updateRequest = Task { @MainActor in
            await model.presentPokemonAnilUpdateRequest(for: record.id)
        }
        for _ in 0..<100 where model.pendingPokemonAnilUpdateGameID == nil {
            await Task.yield()
        }

        XCTAssertEqual(model.pendingPokemonAnilUpdateGameID, record.id)
        XCTAssertTrue(model.isPokemonAnilMaintenanceActive)
        model.launch(record)
        XCTAssertNil(model.activeLaunch)

        await resolveGate.open()
        await updateRequest.value

        XCTAssertNil(model.pendingPokemonAnilUpdateGameID)
        XCTAssertTrue(model.isPokemonAnilUpdateInProgress)
        let operations = await coordinator.recordedOperations()
        XCTAssertEqual(operations.resolvedRecords.count, 1)
        model.cancelPokemonAnilUpdate()
    }

    func testPokemonAnilUpdateRequestDismissesExitedSheetAndStartsUpdater() async throws {
        let record = makeGameRecord(title: "Pokémon Añil 4.0")
        let request = makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        let prepared = makePreparedLaunch(for: request)
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in prepared },
            processStartStrategy: { _, _ in 9_404 },
            diagnosticsStore: DiagnosticsStore(
                directoryURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
            )
        )
        let model = LibraryViewModel(
            coordinator: MockLibraryCoordinator(launchContext: (record, request)),
            pokemonAnilVersionChecker: { _ in
                try await Task.sleep(for: .seconds(30))
                throw CancellationError()
            }
        )
        model.games = [record]
        model.selectedGameID = record.id
        model.activeLaunch = .rgss(session)

        XCTAssertFalse(model.hasActiveRuntime(for: record.id))

        await model.presentPokemonAnilUpdateRequest(for: record.id)

        XCTAssertNil(model.pendingPokemonAnilUpdateGameID)
        XCTAssertTrue(model.isPokemonAnilUpdateInProgress)
        XCTAssertEqual(model.pokemonAnilUpdateProgress?.phase, .checking)
        XCTAssertNil(model.activeLaunch)
        XCTAssertNil(model.activeRGSSSession)
        XCTAssertFalse(session.isSessionActive)
        model.cancelPokemonAnilUpdate()
    }


    func testNativeXPAutolaunchOverrideOnlyWorksInTheLabBuild() {
        let environment = ["RPGMR_AUTOLAUNCH_BACKEND": "nativexp", "RPGMR_FORCE_NATIVE_XP": "1"]
        XCTAssertEqual(
            NativeXPDebugAutoLaunch.shouldForceNativeXP(environment: environment),
            RuntimeBackend.isNativeXPAvailable
        )
        XCTAssertFalse(NativeXPDebugAutoLaunch.shouldForceNativeXP(environment: [:]))
    }

    func testLoadAndTailIgnoreMalformedDiagnosticsWithoutSettingErrorMessage() async throws {
        let record = makeGameRecord(title: "Pokemon Z")
        let latestLaunchID = UUID()
        try removeDiagnosticsArtifactsForLibraryViewModelTest(for: record.id)
        defer { try? removeDiagnosticsArtifactsForLibraryViewModelTest(for: record.id) }
        try writeMalformedDiagnosticsFixtureForLibraryViewModelTest(for: record.id, latestLaunchID: latestLaunchID)

        let coordinator = DiagnosticsBackedCoordinator(
            record: record,
            diagnosticsStore: DiagnosticsStore()
        )
        let model = LibraryViewModel(coordinator: coordinator)

        await model.load()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.diagnosticsSummary.launchID, latestLaunchID)
        XCTAssertEqual(model.diagnosticsSummary.totalEvents, 2)

        await model.loadDiagnosticsTail(limit: 10)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.diagnostics.count, 2)
        XCTAssertTrue(model.diagnostics.allSatisfy { $0.launchID == latestLaunchID })
    }

    func testLibraryLoadingStateStaysActiveUntilSuccessfulLoadFinishes() async {
        let record = makeGameRecord(title: "Pokemon Loading Success")
        let coordinator = LibraryLoadGateCoordinator(record: record)
        let model = LibraryViewModel(coordinator: coordinator)

        XCTAssertTrue(model.isLoadingLibrary)
        XCTAssertTrue(model.games.isEmpty)

        let loadTask = Task { await model.load() }
        await coordinator.waitUntilLoadStarts()

        XCTAssertTrue(model.isLoadingLibrary)
        XCTAssertTrue(model.games.isEmpty)

        await coordinator.finishLoad()
        await loadTask.value

        XCTAssertFalse(model.isLoadingLibrary)
        XCTAssertEqual(model.games, [record])
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.libraryLoadErrorMessage)
    }

    func testLibraryLoadingStateEndsAndPublishesErrorWhenLoadFails() async {
        let record = makeGameRecord(title: "Pokemon Loading Failure")
        let coordinator = LibraryLoadGateCoordinator(record: record, shouldFail: true)
        let model = LibraryViewModel(coordinator: coordinator)

        let loadTask = Task { await model.load() }
        await coordinator.waitUntilLoadStarts()

        XCTAssertTrue(model.isLoadingLibrary)
        await coordinator.finishLoad()
        await loadTask.value

        XCTAssertFalse(model.isLoadingLibrary)
        XCTAssertTrue(model.games.isEmpty)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNotNil(model.libraryLoadErrorMessage)
    }

    func testMacStorageInitializationRetryPreservesCatalogSelectionAndOriginalBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = try AppPaths(applicationSupportRoot: root)
        let record = makeGameRecord(title: "Catalogo preservado")
        let store = try GameLibraryStore(fileURL: paths.libraryFileURL)
        try await store.save([record])
        let originalManifest = try Data(contentsOf: paths.libraryFileURL)
        let save = root.appendingPathComponent("Saves/sentinel.rxdata")
        try FileManager.default.createDirectory(at: save.deletingLastPathComponent(), withIntermediateDirectories: true)
        let saveBytes = Data("partida-original".utf8)
        try saveBytes.write(to: save)
        let collision = root.appendingPathComponent("Artwork")
        let collisionBytes = Data("archivo-ajeno-no-borrar".utf8)
        try collisionBytes.write(to: collision)
        let model = LibraryViewModel(coordinatorFactory: { try GameLibraryCoordinator(appPaths: paths) })
        model.games = [record]
        model.selectedGameID = record.id

        await model.load()
        XCTAssertFalse(model.isLoadingLibrary)
        XCTAssertEqual(model.games, [record])
        XCTAssertEqual(model.selectedGameID, record.id)
        XCTAssertTrue(try XCTUnwrap(model.libraryLoadErrorMessage).contains(collision.path))
        XCTAssertEqual(try Data(contentsOf: paths.libraryFileURL), originalManifest)
        XCTAssertEqual(try Data(contentsOf: collision), collisionBytes)
        XCTAssertEqual(try Data(contentsOf: save), saveBytes)

        // Only the fixture owner repairs this collision. The app never deletes it.
        try FileManager.default.removeItem(at: collision)
        await model.load()
        XCTAssertNil(model.libraryLoadErrorMessage)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.selectedGameID, record.id)
        XCTAssertEqual(model.games.map(\.id), [record.id])
        XCTAssertEqual(try Data(contentsOf: save), saveBytes)
    }

    func testMacStorageRetryDoesNotClearUnrelatedErrorOrReinitializeResolvedCoordinator() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = try AppPaths(applicationSupportRoot: root)
        let collision = root.appendingPathComponent("Artwork")
        try Data("sentinel".utf8).write(to: collision)
        let model = LibraryViewModel(coordinatorFactory: { try GameLibraryCoordinator(appPaths: paths) })
        await model.load()
        model.errorMessage = "Error de exportacion pendiente"
        try FileManager.default.removeItem(at: collision)
        await model.load()
        XCTAssertNil(model.libraryLoadErrorMessage)
        XCTAssertEqual(model.errorMessage, "Error de exportacion pendiente")
        // A resolved coordinator is reused, even if its original init precondition changes.
        try FileManager.default.removeItem(at: collision)
        try Data("nuevo-sentinel".utf8).write(to: collision)
        await model.load()
        XCTAssertNil(model.libraryLoadErrorMessage)
        XCTAssertEqual(try Data(contentsOf: collision), Data("nuevo-sentinel".utf8))
    }

    func testMacSettingsInitializationFailureCannotSaveDefaultsAndCanRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = try AppPaths(applicationSupportRoot: root)
        let settings = try GameExperienceSettingsStore(appPaths: paths)
        try await settings.saveDefaults(.default)
        let defaultsURL = try paths.settingsDirectoryURL.appendingPathComponent("global.json")
        let originalDefaults = try Data(contentsOf: defaultsURL)
        let save = root.appendingPathComponent("Saves/sentinel.rxdata")
        try FileManager.default.createDirectory(at: save.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("save-sentinel".utf8).write(to: save)
        let collision = root.appendingPathComponent("Artwork")
        try Data("storage-sentinel".utf8).write(to: collision)
        let model = GameExperienceCenterModel(game: makeGameRecord(title: "Ajustes recuperables"), storageFactory: {
            try GameExperienceCenterModel.Storage(
                settingsStore: GameExperienceSettingsStore(appPaths: paths),
                backupStore: SaveBackupStore(appPaths: paths),
                coordinator: GameLibraryCoordinator(appPaths: paths)
            )
        })
        XCTAssertFalse(model.isStorageAvailable)
        XCTAssertTrue(try XCTUnwrap(model.storageInitializationErrorMessage).contains(collision.path))
        await model.load()
        await model.saveSettings()
        XCTAssertFalse(model.isStorageAvailable)
        XCTAssertEqual(try Data(contentsOf: defaultsURL), originalDefaults)
        XCTAssertEqual(try Data(contentsOf: collision), Data("storage-sentinel".utf8))
        XCTAssertEqual(try Data(contentsOf: save), Data("save-sentinel".utf8))
        try FileManager.default.removeItem(at: collision)
        await model.load()
        // Later game-resolution errors are separate from initialization recovery.
        XCTAssertTrue(model.isStorageAvailable)
        XCTAssertNil(model.storageInitializationErrorMessage)
        XCTAssertEqual(try Data(contentsOf: defaultsURL), originalDefaults)
        XCTAssertEqual(try Data(contentsOf: save), Data("save-sentinel".utf8))
    }

    func testConcurrentLibraryLoadsRejectStaleFailureAndCatalogAfterSuccessfulRetry() async {
        for staleLoadFails in [true, false] {
            let staleRecord = makeGameRecord(title: "Carga antigua")
            let latestRecord = makeGameRecord(title: "Carga nueva")
            let coordinator = LibraryLoadGateCoordinator(
                record: staleRecord, shouldFail: staleLoadFails, laterLoadRecord: latestRecord
            )
            let model = LibraryViewModel(coordinatorFactory: { coordinator })
            let oldLoad = Task { await model.load() }
            await coordinator.waitUntilLoadStarts()
            await model.load()
            XCTAssertEqual(model.games.map(\.id), [latestRecord.id])
            await coordinator.finishLoad()
            await oldLoad.value
            XCTAssertEqual(model.games.map(\.id), [latestRecord.id])
            XCTAssertEqual(model.selectedGameID, latestRecord.id)
            XCTAssertNil(model.libraryLoadErrorMessage)
            XCTAssertNil(model.errorMessage)
            XCTAssertFalse(model.isLoadingLibrary)
        }
    }

    func testOldVerificationCannotMergeWhileNewLoadWaitsForDiagnostics() async throws {
        let record = makeGameRecord(title: "Catalogo vigente")
        let coordinator = ObsoleteVerificationCoordinator(record: record)
        let model = LibraryViewModel(coordinator: coordinator)
        await model.load()
        await coordinator.waitForVerification()
        let reload = Task { await model.load() }
        await coordinator.waitForSecondSummary()
        await coordinator.emitOldVerification()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(model.games.first?.title, record.title)
        await coordinator.finishSecondSummary()
        await reload.value
        XCTAssertEqual(model.games.first?.title, record.title)
    }

    func testStrictSettingsReadDoesNotTreatAnInvisibleExistingFileAsAbsent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = try AppPaths(applicationSupportRoot: root)
        let store = try GameExperienceSettingsStore(appPaths: paths, fileManager: InvisibleSettingsFileManager())
        let missing = try await store.loadDefaults(recoveryPolicy: .preserveAndThrow)
        XCTAssertEqual(missing, .default)
        let url = try paths.settingsDirectoryURL.appendingPathComponent("global.json")
        let original = Data("{\"schemaVersion\":999}".utf8)
        try original.write(to: url)
        do {
            _ = try await store.loadDefaults(recoveryPolicy: .preserveAndThrow)
            XCTFail("fileExists=false must not return defaults for an existing unreadable/incompatible file")
        } catch is GameExperienceSettingsError {}
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testMacSettingsReadFailureBlocksWritesUntilSuccessfulReload() async throws {
        for (invalidReason, futureOverrides) in [
            ("corrupt", Data("{ invalid-json".utf8)),
            ("future-schema", Data("{\"schemaVersion\":999}".utf8))
        ] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = try AppPaths(applicationSupportRoot: root)
        let settings = try GameExperienceSettingsStore(appPaths: paths)
        try await settings.saveDefaults(.default)
        let game = makeGameRecord(title: "Ajustes de otra version")
        let defaultsURL = try paths.settingsDirectoryURL.appendingPathComponent("global.json")
        let overridesURL = try paths.gameSettingsDirectoryURL.appendingPathComponent("\(game.id.uuidString).json")
        let originalDefaults = try Data(contentsOf: defaultsURL)
        try futureOverrides.write(to: overridesURL)
        let model = GameExperienceCenterModel(game: game, storageFactory: {
            try GameExperienceCenterModel.Storage(
                settingsStore: settings,
                backupStore: SaveBackupStore(appPaths: paths),
                coordinator: GameLibraryCoordinator(appPaths: paths)
            )
        })
        XCTAssertTrue(model.isStorageAvailable)
        XCTAssertFalse(model.settingsLoadedSuccessfully)
        // Saving before the first read is blocked as well.
        await model.saveSettings()
        XCTAssertEqual(try Data(contentsOf: overridesURL), futureOverrides)
        await model.load()
        XCTAssertFalse(model.settingsLoadedSuccessfully)
        XCTAssertNotNil(model.settingsLoadErrorMessage)
        let preservedURL = try XCTUnwrap(FileManager.default.contentsOfDirectory(
            at: overridesURL.deletingLastPathComponent(), includingPropertiesForKeys: nil
        ).first { $0.lastPathComponent.hasPrefix(overridesURL.lastPathComponent + ".\(invalidReason)-") })
        await model.load()
        let diagnosticCopies = try FileManager.default.contentsOfDirectory(
            at: overridesURL.deletingLastPathComponent(), includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(overridesURL.lastPathComponent + ".\(invalidReason)-") }
        XCTAssertEqual(diagnosticCopies.count, 1, "Identical retries must not fill the directory with forensic copies")
        await model.saveSettings()
        XCTAssertEqual(try Data(contentsOf: defaultsURL), originalDefaults)
        XCTAssertEqual(try Data(contentsOf: preservedURL), futureOverrides)
        XCTAssertEqual(try Data(contentsOf: overridesURL), futureOverrides)
        // The fixture owner supplies compatible settings. A later missing game
        // is independent of successfully reading defaults/overrides/controller.
        try await settings.saveOverrides(GameExperienceOverrides(), for: game.id)
        await model.load()
        XCTAssertTrue(model.settingsLoadedSuccessfully)
        XCTAssertNil(model.settingsLoadErrorMessage)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(try Data(contentsOf: defaultsURL), originalDefaults)
        XCTAssertEqual(try Data(contentsOf: preservedURL), futureOverrides)
        // A read failure after initialization must not become editing defaults.
        try FileManager.default.removeItem(at: overridesURL)
        try FileManager.default.createDirectory(at: overridesURL, withIntermediateDirectories: false)
        let child = overridesURL.appendingPathComponent("sentinel")
        try Data("read-failure-sentinel".utf8).write(to: child)
        await model.load()
        await model.saveSettings()
        XCTAssertFalse(model.settingsLoadedSuccessfully)
        XCTAssertNotNil(model.settingsLoadErrorMessage)
        XCTAssertEqual(try Data(contentsOf: child), Data("read-failure-sentinel".utf8))
        XCTAssertEqual(try Data(contentsOf: defaultsURL), originalDefaults)
        try FileManager.default.removeItem(at: overridesURL)
        try await settings.saveOverrides(GameExperienceOverrides(), for: game.id)
        await model.load()
        XCTAssertTrue(model.settingsLoadedSuccessfully)
        XCTAssertNil(model.settingsLoadErrorMessage)
        }
    }

    func testRGSSLaunchViewSourceDoesNotAutoLaunchSessionFromTask() throws {
        let sourceURL = repositoryRootURL()
            .appendingPathComponent("Sources", isDirectory: true)
            .appendingPathComponent("AppleLauncher", isDirectory: true)
            .appendingPathComponent("ContentView.swift")
        let source = try readSourceText(at: sourceURL)

        XCTAssertFalse(source.contains("await session.launch()"))
    }

    func testRGSSLaunchSessionUsesBoundedAsyncProcessTreeShutdown() throws {
        let sourceURL = repositoryRootURL()
            .appendingPathComponent("Sources", isDirectory: true)
            .appendingPathComponent("RGSSRuntimeKit", isDirectory: true)
            .appendingPathComponent("RGSSRuntimeSession.swift")
        let source = try readSourceText(at: sourceURL)

        XCTAssertTrue(source.contains("public func stop(reason: RGSSStopReason) async"))
        XCTAssertTrue(source.contains("cooperativeStopNanoseconds: UInt64 = 5_000_000_000"))
        XCTAssertTrue(source.contains("applicationStopNanoseconds: UInt64 = 500_000_000"))
        XCTAssertTrue(source.contains("termStopNanoseconds: UInt64 = 1_500_000_000"))
        XCTAssertTrue(source.contains("killStopNanoseconds: UInt64 = 500_000_000"))
        XCTAssertTrue(source.contains("requestGracefulApplicationTermination"))
        XCTAssertTrue(source.contains("NSRunningApplication(processIdentifier:"))
        XCTAssertTrue(source.contains("signalProcessTree"))
        XCTAssertTrue(source.contains("descendantProcessIdentifiers"))
        XCTAssertTrue(source.contains("SIGTERM"))
        XCTAssertTrue(source.contains("SIGKILL"))
        XCTAssertTrue(source.contains("cleanupProcessHandlers()"))
        XCTAssertTrue(source.contains("compat_runtime_shutdown_probe"))
    }

    /// The sidebar and the shelves are buttons in lazy stacks: a selectable
    /// `List` calls back into the model while AppKit is still reloading it.
    func testLibraryAvoidsNSTableViewSelectionReentrancy() throws {
        let sources = repositoryRootURL().appendingPathComponent("Sources", isDirectory: true)
        let source = try [
            "AppleLauncher/ContentView.swift",
            "AppleLauncher/MacLibraryShellComponents.swift",
            "AppleLauncher/MacValleyLibrary.swift",
            "FGDesignShared/FGValleySidebar.swift",
            "FGDesignShared/FGValleyLibrary.swift",
        ].map { try readSourceText(at: sources.appendingPathComponent($0)) }.joined()

        XCTAssertTrue(source.contains("@State private var openedGameID: UUID?"))
        XCTAssertFalse(source.contains("List(selection:"))
        XCTAssertFalse(source.contains("List {"))
        XCTAssertTrue(source.contains("ScrollView"))
        XCTAssertTrue(source.contains("LazyVStack"))
        XCTAssertTrue(source.contains("await model.selectGame(gameID)"))
    }


    func testMKXPHelperScriptsSignAndVerifyMutatedAppBundles() throws {
        for scriptPath in ["Scripts/build_mkxp_helpers.sh", "Scripts/package_mkxp_helpers.sh"] {
            let sourceURL = repositoryRootURL().appendingPathComponent(scriptPath, isDirectory: false)
            let source = try readSourceText(at: sourceURL)

            XCTAssertTrue(source.contains("codesign \"${sign_args[@]}\" \"$code_path\""), scriptPath)
            XCTAssertTrue(source.contains("codesign \"${sign_args[@]}\" \"$app_path\""), scriptPath)
            XCTAssertTrue(source.contains("codesign --verify --deep --strict"), scriptPath)
            XCTAssertTrue(source.contains("Developer ID Application:"), scriptPath)

            if scriptPath == "Scripts/package_mkxp_helpers.sh" {
                XCTAssertFalse(source.contains("Inconsistent mkxp-z helper artifacts detected across variants"))
                XCTAssertTrue(source.contains("Authority=Developer ID Application:"))
                XCTAssertTrue(source.contains("printf '%s:%s\\n' \"$variant_name\" \"$artifact_source_stamp\""))
                XCTAssertTrue(source.contains(
                    "synchronize_embedded_mkxp_metadata.rb"
                ))
                XCTAssertTrue(source.contains("--update \"$DEST_ROOT\""))
                XCTAssertTrue(source.contains("--verify \"$DEST_ROOT\""))
                XCTAssertTrue(source.contains("compat_native_frame_probe"))
                XCTAssertTrue(source.contains("render_ms="))
                XCTAssertTrue(source.contains("swap_ms="))
                XCTAssertTrue(source.contains("sleep_ms="))
            }
        }
    }

    func testAppleLauncherEmbedsPlayerCoreRuntimeFramework() throws {
        let frameworksURL = try XCTUnwrap(Bundle.main.privateFrameworksURL)
        let playerCoreExecutable = frameworksURL
            .appendingPathComponent("PlayerCore.framework", isDirectory: true)
            .appendingPathComponent("Versions/A/PlayerCore", isDirectory: false)

        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: playerCoreExecutable.path),
            "El bundle ejecutable debe contener PlayerCore.framework; enlazarlo solo desde DerivedData oculta el fallo hasta distribuir la app."
        )
    }

    func testReleaseArtifactPipelineRequiresDeveloperIDAndVerifiesFinalContainers() throws {
        let sourceURL = repositoryRootURL()
            .appendingPathComponent("Scripts", isDirectory: true)
            .appendingPathComponent("build_release_artifacts.sh", isDirectory: false)
        let source = try readSourceText(at: sourceURL)

        XCTAssertTrue(source.contains("Release identity must start with \"Developer ID Application:\""))
        XCTAssertTrue(source.contains("Authority=Developer ID Application:"))
        XCTAssertTrue(source.contains("create_zip"))
        XCTAssertTrue(source.contains("create_dmg"))
        XCTAssertTrue(source.contains("xcrun stapler validate \"$FINAL_APP\""))
        XCTAssertTrue(source.contains("verify_zip_artifact"))
        XCTAssertTrue(source.contains("verify_dmg_artifact"))
        XCTAssertTrue(source.contains("is_embedded_mkxp_helper_path"))
        XCTAssertTrue(source.contains(
            "Refusing to rebuild with a turbo certificate"
        ))
        XCTAssertTrue(source.contains(
            "--verify \"$FINAL_APP/Contents/Resources/MKXP\""
        ))
        XCTAssertFalse(source.contains(
            "--update \"$FINAL_APP/Contents/Resources/MKXP\""
        ))
        XCTAssertTrue(source.contains("spctl --assess --type open --context context:primary-signature"))
        XCTAssertTrue(source.contains("shasum -a 256"))

        let stapleIndex = try XCTUnwrap(source.range(of: "xcrun stapler staple \"$FINAL_APP\"")?.lowerBound)
        let recreateCommentIndex = try XCTUnwrap(source.range(of: "Recreate the distributable")?.lowerBound)
        XCTAssertLessThan(stapleIndex, recreateCommentIndex)
    }

    func testReleaseArtifactPipelineRejectsAppleDistributionBeforeBuild() throws {
        let scriptURL = repositoryRootURL()
            .appendingPathComponent("Scripts", isDirectory: true)
            .appendingPathComponent("build_release_artifacts.sh", isDirectory: false)
        let scriptSource = try readSourceText(at: scriptURL)
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReleasePipelineIdentityTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let materializedScriptURL = temporaryDirectory
            .appendingPathComponent("build_release_artifacts.sh", isDirectory: false)
        try scriptSource.write(to: materializedScriptURL, atomically: true, encoding: .utf8)

        let outputPipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [
            materializedScriptURL.path(percentEncoded: false),
            "--release",
            "--identity",
            "Apple Distribution: Example (TEAMID)",
        ]
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        try runTestProcess(process, timeout: 3)

        let output = String(decoding: outputPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 2, output)
        XCTAssertTrue(output.contains("Developer ID Application:"), output)
        XCTAssertFalse(output.contains("mkxp-helper-audit"), output)
    }

    func testRootGitmodulesMapsPlatformEngineSubmodules() throws {
        let gitmodules = try rootGitmodulesEntries()
        XCTAssertEqual(gitmodules["submodule.ThirdParty/mkxp-z.path"], "ThirdParty/mkxp-z")
        XCTAssertEqual(gitmodules["submodule.ThirdParty/mkxp-z.url"], "../FGPLAY-2.git")
        XCTAssertEqual(gitmodules["submodule.ThirdParty/mkxp-z.branch"], "engine/mkxp-z")
        XCTAssertEqual(
            gitmodules["submodule.ThirdParty/mkxp-z-apple-mobile.path"],
            "ThirdParty/mkxp-z-apple-mobile"
        )
        let mobileURL = try XCTUnwrap(gitmodules["submodule.ThirdParty/mkxp-z-apple-mobile.url"])
        XCTAssertEqual(mobileURL, "../FGPLAY-2.git",
            "Los motores se publican como ramas del propio repositorio de FGplay.")
        XCTAssertEqual(
            gitmodules["submodule.ThirdParty/mkxp-z-apple-mobile.branch"],
            "engine/mkxp-z-apple-mobile"
        )
    }

    func testTestRuntimeNoiseFilterSourceInstallsOutsideXCTest() throws {
        let sourceURL = repositoryRootURL()
            .appendingPathComponent("Sources", isDirectory: true)
            .appendingPathComponent("AppleLauncher", isDirectory: true)
            .appendingPathComponent("TestRuntimeNoiseFilter.swift")
        let source = try readSourceText(at: sourceURL)

        XCTAssertFalse(source.contains("XCTestConfigurationFilePath"))
        XCTAssertTrue(source.contains("warning: already initialized constant"))
        XCTAssertTrue(source.contains("Errors found! Invalidating cache..."))
        XCTAssertTrue(source.contains("com.apple.linkd.autoShortcut"))
        XCTAssertTrue(source.contains("suppressesLinkdRetryLine"))
        XCTAssertTrue(source.contains("Will NOT re-try to establish the connection"))
    }

    func testProjectDisablesUnusedAppShortcutsRegistrationPipeline() throws {
        let projectURL = repositoryRootURL().appendingPathComponent("project.yml")
        let project = try readSourceText(at: projectURL)

        XCTAssertTrue(project.contains("APP_SHORTCUTS_ENABLE_FLEXIBLE_MATCHING: NO"))
        XCTAssertTrue(project.contains("LM_SKIP_METADATA_EXTRACTION: YES"))
        XCTAssertTrue(project.contains("ENABLE_ASSISTANT_INTENTS_PROVIDER_VALIDATION: NO"))
        XCTAssertFalse(project.contains("sdk: AppIntents.framework"))
    }

    func testRuntimeNoiseFilterSuppressesOnlyTheAutoShortcutFailureSequence() {
        var retryPending = false

        XCTAssertTrue(
            TestRuntimeNoiseFilter.shouldSuppressLine(
                "Unable to get synchronousRemoteObjectProxy, error: connection to service named com.apple.linkd.autoShortcut\n",
                linkdRetryPending: &retryPending
            )
        )
        XCTAssertTrue(retryPending)
        XCTAssertTrue(
            TestRuntimeNoiseFilter.shouldSuppressLine(
                "Will NOT re-try to establish the connection\n",
                linkdRetryPending: &retryPending
            )
        )
        XCTAssertFalse(retryPending)

        XCTAssertFalse(
            TestRuntimeNoiseFilter.shouldSuppressLine(
                "Unable to get synchronousRemoteObjectProxy: connection to service named com.example.realFailure\n",
                linkdRetryPending: &retryPending
            )
        )
        XCTAssertFalse(
            TestRuntimeNoiseFilter.shouldSuppressLine(
                "Will NOT re-try to establish the connection\n",
                linkdRetryPending: &retryPending
            )
        )
    }


    func testCertificationManifestImportUsesSelectedGameAndRefreshesPersistedReport() async throws {
        var candidate = makeGameRecord(title: "Pokemon Certification")
        candidate.certificationState = .candidate
        var certified = candidate
        certified.certificationState = .certified
        let report = makeCertificationImportReport(for: certified)
        let coordinator = CertificationImportCoordinator(record: candidate, importedRecord: certified, report: report)
        let model = LibraryViewModel(coordinator: coordinator)
        model.games = [candidate]
        model.selectedGameID = candidate.id
        let manifestURL = FileManager.default.temporaryDirectory.appendingPathComponent("evidence.json")

        await model.importCertificationManifest(from: manifestURL)

        XCTAssertEqual(model.games.first?.certificationState, .certified)
        XCTAssertEqual(model.selectedCertificationReport, report)
        XCTAssertEqual(model.certificationImportMessage, "Manifiesto validado y certificación aplicada.")
        XCTAssertNil(model.errorMessage)
        let invocation = await coordinator.importInvocation()
        XCTAssertEqual(invocation?.manifestURL, manifestURL)
        XCTAssertEqual(invocation?.gameID, candidate.id)
    }

    func testCertificationManifestImportFailureNeverChangesCandidateState() async throws {
        var candidate = makeGameRecord(title: "Pokemon Rejected Certification")
        candidate.certificationState = .candidate
        let coordinator = CertificationImportCoordinator(
            record: candidate,
            importedRecord: nil,
            report: nil,
            importError: GameCertificationAssemblyError.insufficientManualEvidence("faltan 20 minutos")
        )
        let model = LibraryViewModel(coordinator: coordinator)
        model.games = [candidate]
        model.selectedGameID = candidate.id

        await model.importCertificationManifest(
            from: FileManager.default.temporaryDirectory.appendingPathComponent("invalid-evidence.json")
        )

        XCTAssertEqual(model.games.first?.certificationState, .candidate)
        XCTAssertNil(model.selectedCertificationReport)
        XCTAssertTrue(model.certificationImportMessage?.contains("Importación rechazada") == true)
        XCTAssertNotNil(model.errorMessage)
    }

    func testCertificationSeedExportPassesCampaignIdentityFromEnvironment() async throws {
        let record = makeGameRecord(title: "Pokemon Campaign")
        let coordinator = CertificationSeedExportCoordinator(record: record)
        let model = LibraryViewModel(coordinator: coordinator)
        let campaignID = UUID()
        let createdAt = Date(timeIntervalSince1970: 2_000_000_000)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CampaignExport-\(UUID().uuidString)", isDirectory: true)

        await model.exportCertificationCampaignSeedIfRequested(environment: [
            "RPGMR_CERTIFICATION_SEED_DIR": directory.path(percentEncoded: false),
            "RPGMR_AUTOLAUNCH_GAME_ID": record.id.uuidString,
            "RPGMR_CERTIFICATION_CAMPAIGN_ID": campaignID.uuidString,
            "RPGMR_CERTIFICATION_CAMPAIGN_CREATED_AT": formatter.string(from: createdAt)
        ])

        let invocation = await coordinator.exportInvocation()
        XCTAssertEqual(invocation?.gameID, record.id)
        XCTAssertEqual(invocation?.directoryURL.standardizedFileURL, directory.standardizedFileURL)
        XCTAssertEqual(invocation?.campaignID, campaignID)
        XCTAssertEqual(invocation?.createdAt, createdAt)
        XCTAssertNil(model.errorMessage)
    }
}

private final class InvisibleSettingsFileManager: FileManager, @unchecked Sendable {
    override func fileExists(atPath path: String) -> Bool { false }
}

/// Only `MacGameUpdateTests` updates games and only `EarlierLibraryTests`
/// brings another library. In the app every coordinator has to do both, so
/// these defaults live here.
extension LibraryViewModelCoordinating {
    func copyLibrary(from _: URL, progress _: (@Sendable (_ title: String) -> Void)?) async throws -> CopiedLibrary {
        throw EarlierLibraryError.notALibrary
    }

    func updateGame(
        gameID _: UUID,
        from _: URL,
        progress _: (@Sendable (GameImportProgress) -> Void)?
    ) async throws -> GameRecord {
        throw GameUpdateError.gameMissing
    }
}

private actor ObsoleteVerificationCoordinator: LibraryViewModelCoordinating {
    private let record: GameRecord
    private var summaryCount = 0
    private var verification: AsyncStream<GameLibraryVerificationEvent>.Continuation?
    private var verificationWaiter: CheckedContinuation<Void, Never>?
    private var summaryContinuation: CheckedContinuation<Void, Never>?
    private var summaryWaiter: CheckedContinuation<Void, Never>?
    init(record: GameRecord) { self.record = record }
    func loadGames() async throws -> [GameRecord] { [record] }
    func verificationUpdates(for records: [GameRecord]) async -> AsyncStream<GameLibraryVerificationEvent> {
        if verification != nil { return AsyncStream { $0.finish() } }
        return AsyncStream { continuation in
            verification = continuation
            verificationWaiter?.resume()
            verificationWaiter = nil
        }
    }
    func waitForVerification() async {
        if verification != nil { return }
        await withCheckedContinuation { verificationWaiter = $0 }
    }
    func waitForSecondSummary() async {
        if summaryContinuation != nil { return }
        await withCheckedContinuation { summaryWaiter = $0 }
    }
    func emitOldVerification() {
        var stale = record
        stale.title = "Verificacion obsoleta"
        verification?.yield(GameLibraryVerificationEvent(
            update: .init(gameID: record.id, state: .cached), verifiedRecord: stale
        ))
    }
    func finishSecondSummary() { summaryContinuation?.resume(); summaryContinuation = nil }
    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary {
        summaryCount += 1
        if summaryCount == 2 {
            await withCheckedContinuation {
                summaryContinuation = $0
                summaryWaiter?.resume()
                summaryWaiter = nil
            }
        }
        return .init()
    }
    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord { record }
    func update(_ record: GameRecord) async throws {}
    func remove(gameID: UUID) async throws {}
    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        (record, makeTestLaunchRequest(gameID: record.id, gameTitle: record.title))
    }
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] { [] }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {}
}

private actor LibraryLoadGateCoordinator: LibraryViewModelCoordinating {
    private let record: GameRecord
    private let shouldFail: Bool
    private let laterLoadRecord: GameRecord?
    private var loadCallCount = 0
    private var loadContinuation: CheckedContinuation<Void, Never>?
    private var loadStartedContinuation: CheckedContinuation<Void, Never>?

    init(record: GameRecord, shouldFail: Bool = false, laterLoadRecord: GameRecord? = nil) {
        self.record = record
        self.shouldFail = shouldFail
        self.laterLoadRecord = laterLoadRecord
    }

    func loadGames() async throws -> [GameRecord] {
        loadCallCount += 1
        if loadCallCount > 1, let laterLoadRecord { return [laterLoadRecord] }
        await withCheckedContinuation { continuation in
            loadContinuation = continuation
            loadStartedContinuation?.resume()
            loadStartedContinuation = nil
        }
        if shouldFail {
            throw LibraryLoadTestError.failed
        }
        return [record]
    }

    func waitUntilLoadStarts() async {
        guard loadContinuation == nil else { return }
        await withCheckedContinuation { continuation in
            loadStartedContinuation = continuation
        }
    }

    func finishLoad() {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord { record }
    func update(_ record: GameRecord) async throws {}
    func remove(gameID: UUID) async throws {}
    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        (record, makeTestLaunchRequest(gameID: record.id, gameTitle: record.title))
    }
    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary { .init() }
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] { [] }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {}
}

private actor SelectionRuntimeStopGate {
    private var isSuspended = false
    private var selectionContinuation: CheckedContinuation<Void, Never>?
    private var suspendedWaiters: [CheckedContinuation<Void, Never>] = []

    func suspendSelection() async {
        isSuspended = true
        suspendedWaiters.forEach { $0.resume() }
        suspendedWaiters.removeAll()
        await withCheckedContinuation { continuation in
            selectionContinuation = continuation
        }
    }

    func waitUntilSuspended() async {
        guard !isSuspended else { return }
        await withCheckedContinuation { continuation in
            suspendedWaiters.append(continuation)
        }
    }

    func resumeSelection() {
        selectionContinuation?.resume()
        selectionContinuation = nil
    }
}

private actor SelectionRemovalCoordinator: LibraryViewModelCoordinating {
    private var records: [GameRecord]
    private var removedGameIDs: Set<UUID> = []
    private var removalWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]

    init(records: [GameRecord]) {
        self.records = records
    }

    func loadGames() async throws -> [GameRecord] { records }
    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord {
        try XCTUnwrap(records.first)
    }
    func update(_ record: GameRecord) async throws {}

    func remove(gameID: UUID) async throws {
        records.removeAll { $0.id == gameID }
        removedGameIDs.insert(gameID)
        removalWaiters.removeValue(forKey: gameID)?.forEach { $0.resume() }
    }

    func waitUntilRemoved(_ gameID: UUID) async {
        guard !removedGameIDs.contains(gameID) else { return }
        await withCheckedContinuation { continuation in
            removalWaiters[gameID, default: []].append(continuation)
        }
    }

    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        (record, makeTestLaunchRequest(gameID: record.id, gameTitle: record.title))
    }
    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary { .init() }
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] { [] }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {}
}

private actor CertificationReportGateCoordinator: LibraryViewModelCoordinating {
    private let record: GameRecord
    private let report: GameCertificationReport
    private var reportCallCount = 0
    private var firstReportContinuation: CheckedContinuation<Void, Never>?
    private var firstReportStartedWaiters: [CheckedContinuation<Void, Never>] = []

    init(record: GameRecord, report: GameCertificationReport) {
        self.record = record
        self.report = report
    }

    func loadGames() async throws -> [GameRecord] { [record] }
    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord { record }
    func update(_ record: GameRecord) async throws {}
    func remove(gameID: UUID) async throws {}
    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        (record, makeTestLaunchRequest(gameID: record.id, gameTitle: record.title))
    }
    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary { .init() }
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] { [] }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {}

    func certificationReport(for gameID: UUID) async throws -> GameCertificationReport? {
        reportCallCount += 1
        if reportCallCount == 1 {
            firstReportStartedWaiters.forEach { $0.resume() }
            firstReportStartedWaiters.removeAll()
            await withCheckedContinuation { continuation in
                firstReportContinuation = continuation
            }
        }
        return report
    }

    func waitUntilFirstReportStarts() async {
        guard reportCallCount == 0 else { return }
        await withCheckedContinuation { continuation in
            firstReportStartedWaiters.append(continuation)
        }
    }

    func resumeFirstReport() {
        firstReportContinuation?.resume()
        firstReportContinuation = nil
    }
}

private actor LaunchResolutionGateCoordinator: LibraryViewModelCoordinating {
    private let record: GameRecord
    private let request: LaunchRequest
    private var records: [GameRecord]
    private var resolutionContinuation: CheckedContinuation<Void, Never>?
    private var resolutionStartedWaiters: [CheckedContinuation<Void, Never>] = []
    private var removalWaiters: [CheckedContinuation<Void, Never>] = []
    private var didRemove = false

    init(record: GameRecord, request: LaunchRequest) {
        self.record = record
        self.request = request
        self.records = [record]
    }

    func loadGames() async throws -> [GameRecord] { records }
    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord { record }
    func update(_ record: GameRecord) async throws {}

    func remove(gameID: UUID) async throws {
        records.removeAll { $0.id == gameID }
        didRemove = true
        removalWaiters.forEach { $0.resume() }
        removalWaiters.removeAll()
    }

    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        resolutionStartedWaiters.forEach { $0.resume() }
        resolutionStartedWaiters.removeAll()
        await withCheckedContinuation { continuation in
            resolutionContinuation = continuation
        }
        return (record, request)
    }

    func waitUntilResolutionStarts() async {
        guard resolutionContinuation == nil else { return }
        await withCheckedContinuation { continuation in
            resolutionStartedWaiters.append(continuation)
        }
    }

    func resumeResolution() {
        resolutionContinuation?.resume()
        resolutionContinuation = nil
    }

    func waitUntilRemoved() async {
        guard !didRemove else { return }
        await withCheckedContinuation { continuation in
            removalWaiters.append(continuation)
        }
    }

    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary { .init() }
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] { [] }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {}
}

private actor RemovalGateCoordinator: LibraryViewModelCoordinating {
    private let record: GameRecord
    private var records: [GameRecord]
    private var removalContinuation: CheckedContinuation<Void, Never>?
    private var removalStartedWaiters: [CheckedContinuation<Void, Never>] = []
    private var resolveCalls = 0

    init(record: GameRecord) {
        self.record = record
        self.records = [record]
    }

    func loadGames() async throws -> [GameRecord] { records }
    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord { record }
    func update(_ record: GameRecord) async throws {}

    func remove(gameID: UUID) async throws {
        removalStartedWaiters.forEach { $0.resume() }
        removalStartedWaiters.removeAll()
        await withCheckedContinuation { continuation in
            removalContinuation = continuation
        }
        records.removeAll { $0.id == gameID }
    }

    func waitUntilRemovalStarts() async {
        guard removalContinuation == nil else { return }
        await withCheckedContinuation { continuation in
            removalStartedWaiters.append(continuation)
        }
    }

    func resumeRemoval() {
        removalContinuation?.resume()
        removalContinuation = nil
    }

    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        resolveCalls += 1
        return (record, makeTestLaunchRequest(gameID: record.id, gameTitle: record.title))
    }

    func resolveCallCount() -> Int { resolveCalls }
    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary { .init() }
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] { [] }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {}
}

private actor RemovalReloadFailureCoordinator: LibraryViewModelCoordinating {
    private let record: GameRecord
    private var didRemove = false
    private var removalWaiters: [CheckedContinuation<Void, Never>] = []
    private var resolveCalls = 0

    init(record: GameRecord) {
        self.record = record
    }

    func loadGames() async throws -> [GameRecord] {
        throw LibraryLoadTestError.failed
    }

    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord { record }
    func update(_ record: GameRecord) async throws {}

    func remove(gameID: UUID) async throws {
        didRemove = true
        removalWaiters.forEach { $0.resume() }
        removalWaiters.removeAll()
    }

    func waitUntilRemoved() async {
        guard !didRemove else { return }
        await withCheckedContinuation { continuation in
            removalWaiters.append(continuation)
        }
    }

    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        resolveCalls += 1
        return (record, makeTestLaunchRequest(gameID: record.id, gameTitle: record.title))
    }

    func resolveCallCount() -> Int { resolveCalls }
    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary { .init() }
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] { [] }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {}
}

private enum LibraryLoadTestError: Error {
    case failed
}

private actor CertificationImportCoordinator: LibraryViewModelCoordinating {
    private let record: GameRecord
    private let importedRecord: GameRecord?
    private let report: GameCertificationReport?
    private let importError: Error?
    private var invocation: (manifestURL: URL, gameID: UUID)?

    init(
        record: GameRecord,
        importedRecord: GameRecord?,
        report: GameCertificationReport?,
        importError: Error? = nil
    ) {
        self.record = record
        self.importedRecord = importedRecord
        self.report = report
        self.importError = importError
    }

    func loadGames() async throws -> [GameRecord] { [record] }
    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord { record }
    func update(_ record: GameRecord) async throws {}
    func remove(gameID: UUID) async throws {}
    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        (record, makeTestLaunchRequest(gameID: record.id, gameTitle: record.title))
    }
    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary { .init() }
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] { [] }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {}
    func certificationReport(for gameID: UUID) async throws -> GameCertificationReport? { report }

    func importCertificationManifest(at manifestURL: URL, for selectedGameID: UUID) async throws -> GameRecord {
        invocation = (manifestURL, selectedGameID)
        if let importError { throw importError }
        return try XCTUnwrap(importedRecord)
    }

    func importInvocation() -> (manifestURL: URL, gameID: UUID)? { invocation }
}

private actor CertificationSeedExportCoordinator: LibraryViewModelCoordinating {
    private let record: GameRecord
    private var invocation: (gameID: UUID, directoryURL: URL, campaignID: UUID, createdAt: Date)?

    init(record: GameRecord) {
        self.record = record
    }

    func loadGames() async throws -> [GameRecord] { [record] }
    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord { record }
    func update(_ record: GameRecord) async throws {}
    func remove(gameID: UUID) async throws {}
    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        (record, makeTestLaunchRequest(gameID: record.id, gameTitle: record.title))
    }
    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary { .init() }
    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] { [] }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {}

    func exportCertificationCampaignSeed(
        for gameID: UUID,
        to directoryURL: URL,
        campaignID: UUID,
        createdAt: Date
    ) async throws -> URL {
        invocation = (gameID, directoryURL, campaignID, createdAt)
        return directoryURL.appendingPathComponent("certification-seed.json")
    }

    func exportInvocation() -> (gameID: UUID, directoryURL: URL, campaignID: UUID, createdAt: Date)? {
        invocation
    }
}

private actor DiagnosticsBackedCoordinator: LibraryViewModelCoordinating {
    private let record: GameRecord
    private let diagnosticsStore: DiagnosticsStore

    init(record: GameRecord, diagnosticsStore: DiagnosticsStore) {
        self.record = record
        self.diagnosticsStore = diagnosticsStore
    }

    func loadGames() async throws -> [GameRecord] {
        [record]
    }

    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord {
        record
    }

    func update(_ record: GameRecord) async throws {}

    func remove(gameID: UUID) async throws {}

    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        (
            record,
            makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        )
    }

    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary {
        try await diagnosticsStore.summaryLatestSession(for: gameID)
    }

    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] {
        try await diagnosticsStore.tailLatestSession(for: gameID, limit: limit)
    }

    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {
        try await diagnosticsStore.append(diagnostic, for: gameID)
    }
}

private actor MockLibraryCoordinator: LibraryViewModelCoordinating {
    private let launchContext: (record: GameRecord, request: LaunchRequest)
    private let resolveLaunchBarrier: (@Sendable () async -> Void)?
    private var updatedRecordsStorage: [GameRecord] = []
    private var resolvedRecordsStorage: [GameRecord] = []
    private var summaryCallCountStorage = 0
    private var tailCallCountStorage = 0
    private var appendedDiagnosticsStorage: [RuntimeDiagnostics] = []
    private var updateWaiters: [(
        id: UUID,
        count: Int,
        continuation: CheckedContinuation<Bool, Never>
    )] = []

    init(
        launchContext: (record: GameRecord, request: LaunchRequest),
        resolveLaunchBarrier: (@Sendable () async -> Void)? = nil
    ) {
        self.launchContext = launchContext
        self.resolveLaunchBarrier = resolveLaunchBarrier
    }

    func loadGames() async throws -> [GameRecord] {
        [launchContext.record]
    }

    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord {
        launchContext.record
    }

    func update(_ record: GameRecord) async throws {
        updatedRecordsStorage.append(record)
        let satisfied = updateWaiters.filter { updatedRecordsStorage.count >= $0.count }
        updateWaiters.removeAll { updatedRecordsStorage.count >= $0.count }
        satisfied.forEach { $0.continuation.resume(returning: true) }
    }

    func waitUntilUpdatedRecordCount(
        _ count: Int,
        timeout: Duration = .seconds(2)
    ) async -> Bool {
        guard updatedRecordsStorage.count < count else { return true }
        let waiterID = UUID()
        return await withCheckedContinuation { continuation in
            updateWaiters.append((id: waiterID, count: count, continuation: continuation))
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                await self?.expireUpdateWaiter(waiterID)
            }
        }
    }

    private func expireUpdateWaiter(_ id: UUID) {
        guard let index = updateWaiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = updateWaiters.remove(at: index)
        waiter.continuation.resume(returning: false)
    }

    func remove(gameID: UUID) async throws {}

    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        resolvedRecordsStorage.append(record)
        await resolveLaunchBarrier?()
        return launchContext
    }

    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary {
        summaryCallCountStorage += 1
        return RuntimeDiagnosticsSummary(totalEvents: 5, warningEvents: 1, errorEvents: 0, launchID: UUID())
    }

    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] {
        tailCallCountStorage += 1
        return [
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .info,
                message: "tail",
                source: "tests"
            )
        ]
    }

    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {
        appendedDiagnosticsStorage.append(diagnostic)
    }

    func recordedOperations() -> RecordedOperations {
        RecordedOperations(
            updatedRecords: updatedRecordsStorage,
            resolvedRecords: resolvedRecordsStorage,
            summaryCallCount: summaryCallCountStorage,
            tailCallCount: tailCallCountStorage,
            appendedDiagnostics: appendedDiagnosticsStorage
        )
    }
}

private struct RecordedOperations {
    let updatedRecords: [GameRecord]
    let resolvedRecords: [GameRecord]
    let summaryCallCount: Int
    let tailCallCount: Int
    let appendedDiagnostics: [RuntimeDiagnostics]
}

private final class LaunchProbe: @unchecked Sendable {
    var yieldCallCount = 0
    var startCallCount = 0
    var startSawPresentedSession = false
}

private actor AsyncTestGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func waitUntilBlocked() async -> Bool {
        for _ in 0..<200 {
            if !waiters.isEmpty { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }
}

private func makeGameRecord(title: String, runtimeBackend: RuntimeBackend = .nativeMKXP) -> GameRecord {
    let gameID = UUID()
    let rootURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(gameID.uuidString, isDirectory: true)
    return GameRecord(
        id: gameID,
        title: title,
        engine: .rgssXP,
        runtimeKind: .rgss,
        sourceMode: .external,
        sourceURL: rootURL,
        importedURL: nil,
        iconURL: nil,
        version: "1.0",
        runtimeProfile: .default(for: .rgssXP),
        runtimeSelectionMode: .automatic,
        runtimeBackend: runtimeBackend,
        normalizationStatus: runtimeBackend == .nativeXP ? .pending : .notRequired,
        certificationState: runtimeBackend == .nativeXP ? .candidate : .uncertified,
        detectedBundledRubyVersion: nil,
        recommendedRubyVersion: .ruby18,
        runtimeRecommendationReason: nil,
        compatibilityProfile: .default(pokemonEssentialsLikely: true)
    )
}

private func makeCertificationImportReport(for record: GameRecord) -> GameCertificationReport {
    let digest = String(repeating: "a", count: 64)
    return GameCertificationReport(
        gameID: record.id,
        gameTitle: record.title,
        fingerprint: .init(game: digest, profile: digest, helper: digest, app: digest),
        evidence: .init(
            coldLaunchesPassed: 3,
            automatedSmokePassed: true,
            manualPassed: true,
            manualGameplaySeconds: 1_200,
            manualCheckpoints: GameCertificationEvidence.requiredManualCheckpoints,
            screenshotNames: ["title", "map", "menu", "battle"]
        ),
        metrics: .init(
            targetFPS: 40,
            effectiveFPS: 40,
            p50FrameTimeMilliseconds: 25,
            p95FrameTimeMilliseconds: 26,
            p99FrameTimeMilliseconds: 28,
            framesOver33Milliseconds: 0,
            framesOver50Milliseconds: 0,
            framesOver100Milliseconds: 0,
            inputLatencyP95Frames: 1,
            stableGameplaySeconds: 600,
            sustainedMemoryGrowth: false,
            busyWaitRegression: false
        ),
        result: .passed
    )
}

private func makeTestLaunchRequest(
    gameID: UUID,
    gameTitle: String,
    runtimeBackend: RuntimeBackend = .nativeMKXP,
    nativeXPDescriptor: NativeXPLaunchDescriptor? = nil
) -> LaunchRequest {
    let rootURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(gameID.uuidString, isDirectory: true)
    return LaunchRequest(
        gameID: gameID,
        gameTitle: gameTitle,
        engine: .rgssXP,
        runtimeKind: .rgss,
        resolvedRootURL: rootURL,
        entrypointURL: nil,
        runtimeProfile: .default(for: .rgssXP),
        runtimeSelectionMode: .automatic,
        runtimeBackend: runtimeBackend,
        detectedBundledRubyVersion: nil,
        recommendedRubyVersion: .ruby18,
        runtimeRecommendationReason: nil,
        compatibilityProfile: .default(pokemonEssentialsLikely: true),
        rtpURL: nil,
        saveLocation: .sandbox(URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("saves", isDirectory: true)),
        nativeXPDescriptor: nativeXPDescriptor
    )
}


private func makePreparedLaunch(for request: LaunchRequest) -> PreparedRGSSLaunch {
    let runtimeRoot = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(request.gameID.uuidString, isDirectory: true)
    return PreparedRGSSLaunch(
        id: request.gameID,
        gameTitle: request.gameTitle,
        workingDirectory: runtimeRoot,
        configURL: runtimeRoot.appendingPathComponent("mkxp.json"),
        generatedConfigURL: runtimeRoot.appendingPathComponent("mkxp.json"),
        compatibilityScriptURLs: [],
        compatibilityPreloadScriptURLs: [],
        compatibilityPostloadScriptURLs: [],
        launcherBasePreloadScriptURLs: [],
        gameDeclaredPreloadScriptURLs: [],
        conventionalGamePreloadURL: nil,
        effectivePreloadScriptURLs: [],
        launcherBasePostloadScriptURLs: [],
        gameDeclaredPostloadScriptURLs: [],
        effectivePostloadScriptURLs: [],
        launchArguments: [],
        summary: [],
        preflightDiagnostics: [],
        embeddedRunnerURL: nil,
        requestedRunnerVariant: .ruby18,
        selectedRunnerVariant: .ruby18,
        selectionReason: nil,
        runnerBundleURL: nil,
        runnerExecutableURL: nil,
        fallbackReason: nil,
        environment: [:],
        currentDirectoryURL: runtimeRoot,
        turboRuntimeConfigurationFingerprint:
            String(repeating: "1", count: 64),
        runtimeConfigurationFileSHA256:
            String(repeating: "2", count: 64)
    )
}

private func removeDiagnosticsArtifactsForLibraryViewModelTest(for gameID: UUID) throws {
    let diagnosticsDirectory = try AppPaths.diagnosticsDirectory
    let legacyURL = diagnosticsDirectory.appendingPathComponent("\(gameID.uuidString).json")
    let ndjsonURL = diagnosticsDirectory.appendingPathComponent("\(gameID.uuidString).ndjson")
    try? FileManager.default.removeItem(at: legacyURL)
    try? FileManager.default.removeItem(at: ndjsonURL)
}

private func writeMalformedDiagnosticsFixtureForLibraryViewModelTest(
    for gameID: UUID,
    latestLaunchID: UUID
) throws {
    let diagnosticsDirectory = try AppPaths.diagnosticsDirectory
    let ndjsonURL = diagnosticsDirectory.appendingPathComponent("\(gameID.uuidString).ndjson")
    let oldLaunchID = UUID()
    let baseDate = Date(timeIntervalSince1970: 1_740_000_000)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601

    let lines = [
        String(decoding: try encoder.encode(
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .warning,
                message: "Old warning",
                source: "mkxp-z.stderr",
                launchID: oldLaunchID,
                timestamp: baseDate
            )
        ), as: UTF8.self),
        #"{"occurrences":1,"launchID":""# + latestLaunchID.uuidString + #"","source":"launch_orchestration","id":"52F3BDE1-F519-4BDB-A748-4C0D4ECC5228","lastTimestamp":"2026-03-12T10:12:17Z","firstTimestamp":"2026-03-12T10:12:17Z","message":"Preparando la sesion de Pokemon Z V2-580E7623-7994-41B1-9F2A-67411B3EAE8C antes de p"#,
        #"esentar la sheet.","severity":"info","timestamp":"2026-03-12T10:12:17Z","phase":"preparingLaunch"}"#,
        String(decoding: try encoder.encode(
            RuntimeDiagnostics(
                phase: .preparingLaunch,
                severity: .info,
                message: "Sesion de lanzamiento \(latestLaunchID.uuidString).",
                source: "launch_orchestration",
                launchID: latestLaunchID,
                timestamp: baseDate.addingTimeInterval(5)
            )
        ), as: UTF8.self),
        String(decoding: try encoder.encode(
            RuntimeDiagnostics(
                phase: .runtime,
                severity: .error,
                message: "mkxp-z finalizado por senal SIGILL (4).",
                source: "mkxp-z",
                launchID: latestLaunchID,
                timestamp: baseDate.addingTimeInterval(6)
            )
        ), as: UTF8.self)
    ]

    try lines.joined(separator: "\n").appending("\n").write(to: ndjsonURL, atomically: true, encoding: .utf8)
}

private func repositoryRootURL(filePath: StaticString = #filePath) -> URL {
    URL(fileURLWithPath: "\(filePath)")
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}

private func readSourceText(at sourceURL: URL) throws -> String {
    let readResult = LockedGitmodulesReadResult()
    let semaphore = DispatchSemaphore(value: 0)

    DispatchQueue.global(qos: .utility).async {
        do {
            let data = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
            readResult.store(.success(String(decoding: data, as: UTF8.self)))
        } catch {
            readResult.store(.failure(error))
        }
        semaphore.signal()
    }

    if semaphore.wait(timeout: .now() + 2) == .timedOut {
        throw XCTSkip("Source access timed out in the sandboxed XCTest host: \(sourceURL.path(percentEncoded: false))")
    }

    return try readResult.load().get()
}

private func runTestProcess(_ process: Process, timeout: TimeInterval) throws {
    let termination = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in termination.signal() }
    try process.run()

    guard termination.wait(timeout: .now() + timeout) == .success else {
        if process.isRunning {
            process.terminate()
        }
        if termination.wait(timeout: .now() + 0.5) == .timedOut, process.isRunning {
            _ = kill(process.processIdentifier, SIGKILL)
            _ = termination.wait(timeout: .now() + 0.5)
        }
        throw NSError(
            domain: "RPGMakerRunnerTests.ProcessTimeout",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Child process exceeded \(timeout) seconds and was terminated."]
        )
    }
}

private func rootGitmodulesEntries(filePath: StaticString = #filePath) throws -> [String: String] {
    let rootURL = repositoryRootURL(filePath: filePath)
    let gitmodulesURL = rootURL.appendingPathComponent(".gitmodules", isDirectory: false)
    let readResult = LockedGitmodulesReadResult()
    let semaphore = DispatchSemaphore(value: 0)

    DispatchQueue.global(qos: .utility).async {
        do {
            let data = try Data(contentsOf: gitmodulesURL, options: [.mappedIfSafe])
            readResult.store(.success(String(decoding: data, as: UTF8.self)))
        } catch {
            readResult.store(.failure(error))
        }
        semaphore.signal()
    }

    if semaphore.wait(timeout: .now() + 2) == .timedOut {
        throw XCTSkip("Root .gitmodules access timed out in the sandboxed XCTest host.")
    }

    let source = try readResult.load().get()
    return parseGitmodulesEntries(source)
}

private func parseGitmodulesEntries(_ source: String) -> [String: String] {
    var entries: [String: String] = [:]
    var currentSubmodule: String?

    for rawLine in source.split(whereSeparator: \.isNewline) {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("[submodule "),
           let firstQuote = line.firstIndex(of: "\""),
           let lastQuote = line.lastIndex(of: "\""),
           firstQuote < lastQuote {
            let name = String(line[line.index(after: firstQuote)..<lastQuote])
            currentSubmodule = "submodule.\(name)"
            continue
        }

        guard let currentSubmodule, let separator = line.firstIndex(of: "=") else {
            continue
        }
        let key = line[..<separator].trimmingCharacters(in: .whitespaces)
        let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
        entries["\(currentSubmodule).\(key)"] = value
    }

    return entries
}

private final class LockedGitmodulesReadResult: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<String, Error>?

    func store(_ result: Result<String, Error>) {
        lock.lock()
        self.result = result
        lock.unlock()
    }

    func load() throws -> Result<String, Error> {
        lock.lock()
        defer { lock.unlock() }
        if let result {
            return result
        }
        throw NSError(domain: "RPGMakerRunnerTests", code: 1)
    }
}

// MARK: - Mac library parity (Continuar, play time, favourites, names, ZIP)

@MainActor
final class MacLibraryParityTests: XCTestCase {
    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!
    private var playStats: GamePlayStatsStore!
    private var workspace: URL!

    override func setUp() async throws {
        defaultsSuiteName = "FGplayMacParityTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsSuiteName))
        playStats = GamePlayStatsStore(defaults: defaults)
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplayMacParity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: defaultsSuiteName)
        try? FileManager.default.removeItem(at: workspace)
    }

    // MARK: Ordering and selection

    func testVisibleGamesPutFavouritesFirstWithinEachSortOrder() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var alpha = makeGameRecord(title: "Alpha")
        alpha.lastPlayedAt = now.addingTimeInterval(-60)
        var beta = makeGameRecord(title: "Beta")
        beta.lastPlayedAt = now.addingTimeInterval(-3_600)
        let gamma = makeGameRecord(title: "Gamma")
        var delta = makeGameRecord(title: "Delta")
        delta.lastPlayedAt = now.addingTimeInterval(-7_200)
        let games = [alpha, beta, gamma, delta]
        let favourites: Set<UUID> = [gamma.id, delta.id]

        let recent = MacLibraryPresentation.visibleGames(
            games, query: "", sortOrder: .recentlyPlayed,
            isFavorite: { favourites.contains($0) }
        )
        XCTAssertEqual(recent.map(\.title), ["Delta", "Gamma", "Alpha", "Beta"])

        let byTitle = MacLibraryPresentation.visibleGames(
            games, query: "", sortOrder: .title,
            isFavorite: { favourites.contains($0) }
        )
        XCTAssertEqual(byTitle.map(\.title), ["Delta", "Gamma", "Alpha", "Beta"])

        let noFavourites = MacLibraryPresentation.visibleGames(games, query: "", sortOrder: .title)
        XCTAssertEqual(noFavourites.map(\.title), ["Alpha", "Beta", "Delta", "Gamma"])
    }

    func testVisibleGamesSortAndSearchByShownNameAndOriginalTitle() {
        let first = makeGameRecord(title: "Pokemon Zeta")
        let second = makeGameRecord(title: "Pokemon Omega")
        let names = [first.id: "Aventura"]
        let title: (GameRecord) -> String = { names[$0.id] ?? $0.title }

        let ordered = MacLibraryPresentation.visibleGames(
            [first, second], query: "", sortOrder: .title, displayTitle: title
        )
        XCTAssertEqual(ordered.map(\.id), [first.id, second.id], "Sorted by the custom name")

        XCTAssertEqual(
            MacLibraryPresentation.visibleGames(
                [first, second], query: "aventura", sortOrder: .title, displayTitle: title
            ).map(\.id),
            [first.id]
        )
        XCTAssertEqual(
            MacLibraryPresentation.visibleGames(
                [first, second], query: "  zeta ", sortOrder: .title, displayTitle: title
            ).map(\.id),
            [first.id],
            "The game's own title still finds a renamed game"
        )
    }

    func testContinueSelectionPicksTheMostRecentlyPlayedGame() {
        var older = makeGameRecord(title: "Older")
        older.lastPlayedAt = Date(timeIntervalSince1970: 1_000)
        var newer = makeGameRecord(title: "Newer")
        newer.lastPlayedAt = Date(timeIntervalSince1970: 2_000)
        let never = makeGameRecord(title: "Never")

        XCTAssertEqual(MacContinueSelection.mostRecent(in: [older, never, newer])?.id, newer.id)
        XCTAssertNil(MacContinueSelection.mostRecent(in: [never]))
        XCTAssertNil(MacContinueSelection.mostRecent(in: []))

        let model = makeModel()
        model.games = [older, never, newer]
        XCTAssertEqual(model.continueGame?.id, newer.id)
    }

    func testContinueDetailAndCardSummaryReadNaturally() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(
            MacLibraryPresentation.continueDetail(
                lastPlayedAt: now.addingTimeInterval(-7_200),
                playSeconds: 3_900,
                now: now
            ),
            "Hace 2 horas · 1 h 05 min jugados"
        )
        XCTAssertEqual(
            MacLibraryPresentation.continueDetail(lastPlayedAt: nil, playSeconds: 720, now: now),
            "12 min jugados"
        )
        XCTAssertNil(MacLibraryPresentation.continueDetail(lastPlayedAt: nil, playSeconds: 0, now: now))

        XCTAssertNil(MacLibraryPresentation.playedSummary(lastPlayedAt: nil, playSeconds: 0))
        let summary = try? XCTUnwrap(
            MacLibraryPresentation.playedSummary(lastPlayedAt: now, playSeconds: 18_720)
        )
        XCTAssertEqual(summary?.hasSuffix(" · 5 h 12 min"), true, summary ?? "nil")
    }

    // MARK: Names, favourites and removal

    func testRenameShowsCustomNameWithoutChangingTheRecordAndCanBeRestored() {
        let game = makeGameRecord(title: "Pokemon Original")
        let model = makeModel()
        model.games = [game]

        model.renameGame(game.id, to: "  Mi partida  ")
        XCTAssertEqual(model.displayTitle(for: game), "Mi partida")
        XCTAssertTrue(model.hasCustomDisplayName(game.id))
        XCTAssertEqual(model.games.first?.title, "Pokemon Original", "The record keeps the game's title")
        XCTAssertEqual(GameDisplayNameStore.customName(for: game.id, defaults: defaults), "Mi partida")

        // A fresh model (next launch) finds the stored name.
        let reloaded = makeModel()
        reloaded.games = [game]
        XCTAssertEqual(reloaded.displayTitle(for: game), "Mi partida")

        model.renameGame(game.id, to: nil)
        XCTAssertEqual(model.displayTitle(for: game), "Pokemon Original")
        XCTAssertFalse(model.hasCustomDisplayName(game.id))

        model.renameGame(game.id, to: "Otra")
        model.renameGame(game.id, to: "Pokemon Original")
        XCTAssertFalse(model.hasCustomDisplayName(game.id), "Typing the original title restores it")
        XCTAssertNil(GameDisplayNameStore.customName(for: game.id, defaults: defaults))
    }

    func testFavouriteToggleUsesSharedStoreAndRefreshesTheModel() {
        let game = makeGameRecord(title: "Favorito")
        let model = makeModel()
        model.games = [game]
        var changes = 0
        let subscription = model.objectWillChange.sink { _ in changes += 1 }
        defer { subscription.cancel() }

        model.toggleFavorite(game.id)
        XCTAssertTrue(model.isFavorite(game.id))
        XCTAssertTrue(playStats.isFavorite(game.id))
        XCTAssertGreaterThan(changes, 0, "Views observing the library must refresh")

        model.toggleFavorite(game.id)
        XCTAssertFalse(model.isFavorite(game.id))
    }

    func testRemovingGameForgetsPlayTimeFavouriteAndCustomName() async throws {
        let game = makeGameRecord(title: "Pokemon Removed")
        let request = makeTestLaunchRequest(gameID: game.id, gameTitle: game.title)
        let model = makeModel(coordinator: MockLibraryCoordinator(launchContext: (game, request)))
        model.games = [game]
        model.selectedGameID = game.id
        playStats.recordSession(gameID: game.id, seconds: 600)
        playStats.setFavorite(true, gameID: game.id)
        model.renameGame(game.id, to: "Nombre propio")

        model.removeGame(game)
        for _ in 0..<200 where model.isBusy || playStats.stats[game.id] != nil {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertNil(playStats.stats[game.id])
        XCTAssertFalse(playStats.isFavorite(game.id))
        XCTAssertNil(GameDisplayNameStore.customName(for: game.id, defaults: defaults))
        XCTAssertFalse(model.hasCustomDisplayName(game.id))
    }

    // MARK: Play time

    func testHTMLLaunchRecordsWallTimeWhenItsWindowCloses() async throws {
        let clock = ParityTestClock()
        let record = makeSheetGameRecord(title: "Juego MZ")
        let request = makeSheetLaunchRequest(for: record)
        let coordinator = MockLibraryCoordinator(launchContext: (record, request))
        let model = makeModel(coordinator: coordinator, clock: clock)
        model.games = [record]
        model.selectedGameID = record.id

        model.launch(record)
        let didRecordLaunch = await coordinator.waitUntilUpdatedRecordCount(1)
        XCTAssertTrue(didRecordLaunch)
        guard case .html = model.activeLaunch else {
            return XCTFail("The HTML runtime should be presented")
        }
        XCTAssertTrue(model.isPlaySessionRunning)

        clock.advance(by: 95)
        model.activeLaunch = nil

        XCTAssertFalse(model.isPlaySessionRunning)
        XCTAssertEqual(playStats.stats(for: record.id).totalPlaySeconds, 95, accuracy: 0.001)
        XCTAssertEqual(playStats.stats(for: record.id).sessionCount, 1)
        XCTAssertEqual(model.totalPlaySeconds(for: record.id), 95, accuracy: 0.001)
    }

    func testGameMakerLaunchRecordsWallTimeWhenItsSheetCloses() async throws {
        let clock = ParityTestClock()
        let record = makeSheetGameRecord(title: "Juego GM8", engine: .gameMaker8)
        let request = makeSheetLaunchRequest(for: record)
        let coordinator = MockLibraryCoordinator(launchContext: (record, request))
        let model = makeModel(coordinator: coordinator, clock: clock)
        model.games = [record]
        model.selectedGameID = record.id

        model.launch(record)
        let didRecordLaunch = await coordinator.waitUntilUpdatedRecordCount(1)
        XCTAssertTrue(didRecordLaunch)
        guard case .gameMaker8 = model.activeLaunch else {
            return XCTFail("The GameMaker 8 player should be presented")
        }
        XCTAssertTrue(model.isPlaySessionRunning)
        XCTAssertTrue(model.isPlayingInSheet)

        clock.advance(by: 240)
        await model.closeGameToQuit()

        XCTAssertFalse(model.isPlayingInSheet)
        XCTAssertFalse(model.isPlaySessionRunning)
        XCTAssertEqual(playStats.stats(for: record.id).totalPlaySeconds, 240, accuracy: 0.001)
        XCTAssertEqual(playStats.stats(for: record.id).sessionCount, 1)
    }

    func testRGSSLaunchRecordsWallTimeWhenTheRuntimeStops() async throws {
        let clock = ParityTestClock()
        let record = makeGameRecord(title: "Pokemon Timed")
        let request = makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        let prepared = makePreparedLaunch(for: request)
        let coordinator = MockLibraryCoordinator(launchContext: (record, request))
        let model = LibraryViewModel(
            coordinator: coordinator,
            rgssLaunchSessionFactory: { request in
                RGSSLaunchSession(
                    request: request,
                    prepareOperation: { _ in prepared },
                    processStartStrategy: { _, _ in 9_191 },
                    diagnosticsStore: DiagnosticsStore(
                        directoryURL: FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    )
                )
            },
            playStats: playStats,
            displayNameDefaults: defaults,
            archiveExtractionRoot: workspace,
            playClock: { clock.now }
        )
        model.games = [record]
        model.selectedGameID = record.id

        model.launch(record)
        let didRecordLaunch = await coordinator.waitUntilUpdatedRecordCount(1)
        XCTAssertTrue(didRecordLaunch)
        let session = try XCTUnwrap(model.activeRGSSSession)
        XCTAssertTrue(model.isPlaySessionRunning)

        clock.advance(by: 125)
        await model.dismissActiveRGSSLaunch(for: session.id)

        XCTAssertFalse(model.isPlaySessionRunning)
        XCTAssertEqual(playStats.stats(for: record.id).totalPlaySeconds, 125, accuracy: 0.001)
        XCTAssertEqual(playStats.stats(for: record.id).sessionCount, 1)
    }

    func testQuittingClosesAnRPGMakerGameAndItsSheet() async throws {
        let clock = ParityTestClock()
        let record = makeGameRecord(title: "Lumbra")
        let request = makeTestLaunchRequest(gameID: record.id, gameTitle: record.title)
        let prepared = makePreparedLaunch(for: request)
        let coordinator = MockLibraryCoordinator(launchContext: (record, request))
        let model = LibraryViewModel(
            coordinator: coordinator,
            rgssLaunchSessionFactory: { request in
                RGSSLaunchSession(
                    request: request,
                    prepareOperation: { _ in prepared },
                    processStartStrategy: { _, _ in 9_191 },
                    diagnosticsStore: DiagnosticsStore(
                        directoryURL: FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    )
                )
            },
            playStats: playStats,
            displayNameDefaults: defaults,
            archiveExtractionRoot: workspace,
            playClock: { clock.now }
        )
        model.games = [record]
        model.selectedGameID = record.id

        model.launch(record)
        let didRecordLaunch = await coordinator.waitUntilUpdatedRecordCount(1)
        XCTAssertTrue(didRecordLaunch)
        XCTAssertNotNil(model.activeRGSSSession)
        XCTAssertNotNil(model.activeLaunch, "macOS does not quit while the game's sheet is open")

        await model.closeGameToQuit()

        XCTAssertNil(model.activeLaunch)
        XCTAssertNil(model.activeRGSSSession)
        XCTAssertFalse(model.isPlaySessionRunning)
    }

    func testStaleRuntimeCallbackDoesNotEndTheCurrentPlaySession() {
        let clock = ParityTestClock()
        let model = makeModel(clock: clock)
        let gameID = UUID()
        model.beginPlaySession(gameID: gameID, runtimeID: "current")
        clock.advance(by: 30)
        model.finishPlaySession(runtimeID: "older")
        XCTAssertTrue(model.isPlaySessionRunning)
        model.finishPlaySession(runtimeID: "current")
        XCTAssertEqual(playStats.stats(for: gameID).totalPlaySeconds, 30, accuracy: 0.001)
    }

    // MARK: ZIP import

    func testZIPExtractionFindsTheGameOneFolderDeep() async throws {
        let archive = try writeZIP(named: "Descarga.zip", entries: mzGameEntries(prefix: "Mi Juego MZ/"))

        let extraction = try await MacGameArchiveImport.extract(archive, into: workspace)

        XCTAssertEqual(extraction.gameRootURL.lastPathComponent, "Mi Juego MZ")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: extraction.gameRootURL.appendingPathComponent("js/rmmz_core.js").path
        ))
        let containerPath = extraction.containerURL.resolvingSymlinksInPath().path
        XCTAssertTrue(
            extraction.gameRootURL.resolvingSymlinksInPath().path.hasPrefix(containerPath + "/"),
            "\(extraction.gameRootURL.path) is outside \(containerPath)"
        )

        await MacGameArchiveImport.discard(extraction)
        XCTAssertFalse(FileManager.default.fileExists(atPath: extraction.containerURL.path))
    }

    func testZIPWithGameAtTheTopTakesTheArchiveName() async throws {
        let archive = try writeZIP(named: "Aventura MZ.zip", entries: mzGameEntries(prefix: ""))

        let extraction = try await MacGameArchiveImport.extract(archive, into: workspace)
        defer { try? FileManager.default.removeItem(at: extraction.containerURL) }

        XCTAssertEqual(extraction.gameRootURL.lastPathComponent, "Aventura MZ")
        XCTAssertTrue(MacGameArchiveImport.isArchive(archive))
        XCTAssertFalse(MacGameArchiveImport.isArchive(workspace))
    }

    func testZIPImportRunsTheFolderImportOnTheExtractedGameAndCleansUp() async throws {
        let archive = try writeZIP(named: "Juego.zip", entries: mzGameEntries(prefix: "Carpeta/Juego Real/"))
        let coordinator = ArchiveImportRecordingCoordinator()
        let model = makeModel(coordinator: coordinator)

        model.addGame(from: archive, mode: .external)
        XCTAssertTrue(model.isGameImportInProgress)
        XCTAssertTrue(model.isExtractingGameArchive)
        try await waitForImportToFinish(model)

        let calls = await coordinator.recordedImports()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.mode, .imported, "An unpacked ZIP is always imported as a copy")
        XCTAssertEqual(calls.first?.sourceURL.lastPathComponent, "Juego Real")
        XCTAssertEqual(calls.first?.sawGameFiles, true)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.isExtractingGameArchive)
        XCTAssertEqual(try temporaryArchiveFolders(), [], "The temporary folder must be deleted")
    }

    func testCorruptZIPReportsAnErrorAndLeavesNothingBehind() async throws {
        let archive = workspace.appendingPathComponent("Roto.zip")
        try Data("PK\u{03}\u{04} no es un zip".utf8).write(to: archive)
        let coordinator = ArchiveImportRecordingCoordinator()
        let model = makeModel(coordinator: coordinator)

        model.addGame(from: archive, mode: .imported)
        try await waitForImportToFinish(model)

        let calls = await coordinator.recordedImports()
        XCTAssertTrue(calls.isEmpty)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(try temporaryArchiveFolders(), [])
    }

    func testZIPImportAddsTheGameToARealLibrary() async throws {
        let paths = try AppPaths(
            applicationSupportRoot: workspace.appendingPathComponent("AppSupport", isDirectory: true)
        )
        let archive = try writeZIP(named: "Descarga.zip", entries: mzGameEntries(prefix: "Mi Juego MZ/"))
        let model = makeModel(coordinator: try GameLibraryCoordinator(appPaths: paths))

        model.addGame(from: archive, mode: .imported)
        try await waitForImportToFinish(model, timeout: .seconds(30))

        XCTAssertNil(model.errorMessage)
        let imported = try XCTUnwrap(model.games.first)
        // The library check that follows the import must keep the title too.
        let deadline = ContinuousClock.now + .seconds(15)
        while ContinuousClock.now < deadline,
              [nil, .cached, .verifying].contains(model.verificationState(for: imported.id)?.state) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let verified = model.verificationState(for: imported.id)?.state
        XCTAssertTrue(verified == .available || verified == .changed, "\(String(describing: verified))")
        let game = try XCTUnwrap(model.games.first)
        XCTAssertEqual(model.games.count, 1)
        XCTAssertEqual(game.title, "Mi Juego MZ")
        XCTAssertEqual(game.sourceMode, .imported)
        let importedRoot = try XCTUnwrap(game.importedURL)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: importedRoot.appendingPathComponent("js/rmmz_core.js").path
        ))
        XCTAssertEqual(try temporaryArchiveFolders(), [])
    }

    // MARK: Developer mode

    func testSeventhClickOnTheVersionTogglesDeveloperMode() {
        var counter = DeveloperModeUnlockCounter()
        var outcomes: [DeveloperModeUnlockCounter.Outcome] = []
        for _ in 0..<FGplayDeveloperMode.unlockTapCount {
            outcomes.append(counter.registerClick())
        }
        XCTAssertEqual(outcomes, [.none, .none, .none, .hint(remaining: 3), .hint(remaining: 2), .hint(remaining: 1), .toggled])
        XCTAssertEqual(counter.count, 0, "The count starts again after toggling")
        XCTAssertEqual(counter.registerClick(), .none)
        XCTAssertFalse(DeveloperModeUnlockCounter.versionText().isEmpty)
    }

    // MARK: Helpers

    private func makeModel(
        coordinator: (any LibraryViewModelCoordinating)? = nil,
        clock: ParityTestClock = ParityTestClock()
    ) -> LibraryViewModel {
        let record = makeGameRecord(title: "Unused")
        let fallback = MockLibraryCoordinator(
            launchContext: (record, makeTestLaunchRequest(gameID: record.id, gameTitle: record.title))
        )
        return LibraryViewModel(
            coordinator: coordinator ?? fallback,
            playStats: playStats,
            displayNameDefaults: defaults,
            archiveExtractionRoot: workspace,
            playClock: { clock.now }
        )
    }

    private func waitForImportToFinish(
        _ model: LibraryViewModel,
        timeout: Duration = .seconds(10)
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while model.isGameImportInProgress, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(model.isGameImportInProgress, "The import did not finish in time")
    }

    private func temporaryArchiveFolders() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: workspace.path)
            .filter { $0.hasPrefix(MacGameArchiveImport.temporaryFolderPrefix) }
    }

    private func mzGameEntries(prefix: String) -> [(String, Data)] {
        [
            ("\(prefix)index.html", Data("<!doctype html>".utf8)),
            ("\(prefix)js/rmmz_core.js", Data("// rmmz".utf8)),
            ("\(prefix)package.json", Data("{\"name\":\"fixture\",\"version\":\"1.0\"}".utf8))
        ]
    }

    private func writeZIP(named name: String, entries: [(String, Data)]) throws -> URL {
        let url = workspace.appendingPathComponent(name)
        try StoredZIPFixture.archive(entries).write(to: url)
        return url
    }

    private func makeSheetGameRecord(title: String, engine: EngineKind = .rmmz) -> GameRecord {
        let gameID = UUID()
        let rootURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(gameID.uuidString, isDirectory: true)
        return GameRecord(
            id: gameID,
            title: title,
            engine: engine,
            runtimeKind: engine.runtimeKind,
            sourceMode: .external,
            sourceURL: rootURL,
            importedURL: nil,
            iconURL: nil,
            version: "1.0",
            runtimeProfile: .default(for: engine),
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
    }

    private func makeSheetLaunchRequest(for record: GameRecord) -> LaunchRequest {
        let rootURL = record.sourceURL ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return LaunchRequest(
            gameID: record.id,
            gameTitle: record.title,
            engine: record.engine,
            runtimeKind: record.runtimeKind,
            resolvedRootURL: rootURL,
            entrypointURL: rootURL.appendingPathComponent(record.runtimeKind == .gm8 ? "Game.exe" : "index.html"),
            runtimeProfile: .default(for: record.engine),
            runtimeSelectionMode: .automatic,
            runtimeBackend: record.runtimeBackend,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: nil,
            runtimeRecommendationReason: nil,
            compatibilityProfile: .default(pokemonEssentialsLikely: false),
            rtpURL: nil,
            saveLocation: .sandbox(rootURL.appendingPathComponent("saves", isDirectory: true)),
            nativeXPDescriptor: nil
        )
    }
}

@MainActor
private final class ParityTestClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)

    func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

/// Records what the view model asks to import, checking the extracted game is
/// still on disk at that moment.
private actor ArchiveImportRecordingCoordinator: LibraryViewModelCoordinating {
    struct Call: Sendable {
        let sourceURL: URL
        let mode: GameSourceMode
        let sawGameFiles: Bool
    }

    private var calls: [Call] = []
    private var records: [GameRecord] = []

    func recordedImports() -> [Call] { calls }

    func loadGames() async throws -> [GameRecord] { records }

    func addGame(from sourceURL: URL, mode: GameSourceMode) async throws -> GameRecord {
        let sawGameFiles = FileManager.default.fileExists(
            atPath: sourceURL.appendingPathComponent("js/rmmz_core.js").path
        )
        calls.append(Call(sourceURL: sourceURL, mode: mode, sawGameFiles: sawGameFiles))
        let record = GameRecord(
            title: sourceURL.lastPathComponent,
            engine: .rmmz,
            runtimeKind: .html,
            sourceMode: mode,
            sourceURL: nil,
            importedURL: sourceURL,
            iconURL: nil,
            version: nil,
            runtimeProfile: .default(for: .rmmz),
            compatibilityProfile: .default(pokemonEssentialsLikely: false)
        )
        records.append(record)
        return record
    }

    func update(_ record: GameRecord) async throws {}
    func remove(gameID: UUID) async throws {}

    func resolveLaunchContext(for record: GameRecord) async throws -> (record: GameRecord, request: LaunchRequest) {
        throw NSError(domain: "ArchiveImportRecordingCoordinator", code: 1)
    }

    func diagnosticsSummary(for gameID: UUID) async throws -> RuntimeDiagnosticsSummary {
        RuntimeDiagnosticsSummary()
    }

    func diagnosticsTail(for gameID: UUID, limit: Int) async throws -> [RuntimeDiagnostics] { [] }
    func appendDiagnostic(_ diagnostic: RuntimeDiagnostics, for gameID: UUID) async throws {}
}

/// Builds small ZIP archives with stored (uncompressed) entries.
private enum StoredZIPFixture {
    static func archive(_ entries: [(String, Data)]) -> Data {
        var archive: [UInt8] = []
        var directory: [UInt8] = []
        for (name, data) in entries {
            let nameBytes = Array(name.utf8)
            let content = Array(data)
            let crc = crc32(content)
            let offset = UInt32(archive.count)
            archive += le32(0x0403_4B50) + le16(20) + le16(0x0800) + le16(0) + le16(0) + le16(0)
            archive += le32(crc) + le32(UInt32(content.count)) + le32(UInt32(content.count))
            archive += le16(UInt16(nameBytes.count)) + le16(0) + nameBytes + content
            directory += le32(0x0201_4B50) + le16(0x0314) + le16(20) + le16(0x0800) + le16(0)
            directory += le16(0) + le16(0) + le32(crc) + le32(UInt32(content.count))
            directory += le32(UInt32(content.count)) + le16(UInt16(nameBytes.count))
            directory += le16(0) + le16(0) + le16(0) + le16(0) + le32(0o100644 << 16) + le32(offset)
            directory += nameBytes
        }
        let directoryOffset = UInt32(archive.count)
        archive += directory
        archive += le32(0x0605_4B50) + le16(0) + le16(0) + le16(UInt16(entries.count))
        archive += le16(UInt16(entries.count)) + le32(UInt32(directory.count)) + le32(directoryOffset) + le16(0)
        return Data(archive)
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
    private static func le32(_ value: UInt32) -> [UInt8] { le16(UInt16(value & 0xFFFF)) + le16(UInt16(value >> 16)) }
}
