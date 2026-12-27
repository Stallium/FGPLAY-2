import CompatibilityKit
import Foundation
import PlayerCore
@testable import RGSSRuntimeKit
import XCTest

final class MacPlayerControlsTests: XCTestCase {
    func testControllerFollowsTheKeysTheGameReads() {
        let plan = GameControlPlan(source: .scripts, buttons: [
            .init(id: "rgss:C", key: .enter, label: "OK", role: .confirm, slot: .center, uses: 9),
            .init(id: "rgss:B", key: .escape, label: "Atrás", role: .cancel, slot: .ring, uses: 9),
            .init(id: "rgss:A", key: .leftShift, label: "Correr", role: .run, slot: .ring, uses: 9),
            .init(id: "rgss:F5", key: .f5, label: "Obj. reg.", role: .item, slot: .ring, uses: 5),
            .init(id: "rgss:R", key: .w, label: "Desp. ↓", role: nil, slot: .extra, uses: 2),
            .init(id: "rgss:L", key: .q, label: "Desp. ↑", role: nil, slot: .extra, uses: 2)
        ])
        let profile = ControllerProfile.default(for: .rgssXP, plan: plan)

        XCTAssertEqual(profile.sources(for: .key(.enter)), [.button(index: 0)])
        XCTAssertEqual(profile.sources(for: .key(.escape)), [.button(index: 1), .button(index: 6)])
        XCTAssertEqual(profile.sources(for: .key(.leftShift)), [.button(index: 2)])
        XCTAssertEqual(profile.sources(for: .key(.f5)), [.button(index: 3)])
        XCTAssertEqual(profile.sources(for: .key(.q)), [.button(index: 9)])
        XCTAssertEqual(profile.sources(for: .key(.w)), [.button(index: 10)])
        XCTAssertEqual(profile.sources(for: .key(.up)).count, 2)
        XCTAssertEqual(profile.sources(for: .host(.appTurbo)), [ControllerProfile.defaultFastForwardSource])
        XCTAssertTrue(profile.targetConflicts().isEmpty)
        XCTAssertTrue(profile.missingEssentialControls(for: .rgssXP).isEmpty)
        // The app treats an empty action list as "no profile yet".
        XCTAssertFalse(profile.baseBindings.isEmpty)
    }

    func testToggledControlsAreWrittenTheWayTheEngineReadsThem() throws {
        var profile = ControllerProfile.default(for: .rgssXP)
        profile.setToggled(true, for: .key(.leftShift))
        profile.setToggled(true, for: .action(.rgssA))
        profile.setToggled(true, for: .host(.appTurbo))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any])
        let toggles = try XCTUnwrap(json["toggleTargets"] as? [[String: String]])
        XCTAssertEqual(toggles, [["key": "leftShift"], ["action": "rgssA"]])

        profile.setToggled(false, for: .key(.leftShift))
        XCTAssertFalse(profile.isToggled(.key(.leftShift)))
        XCTAssertTrue(profile.isToggled(.action(.rgssA)))

        let older = try JSONDecoder().decode(ControllerProfile.self, from: Data(#"{"schemaVersion":4}"#.utf8))
        XCTAssertEqual(older.toggleTargets, [])
    }

    func testHelperCapabilitiesComeFromItsMarkers() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("\u{0}RPGMR_HELPER_CAPABILITY runtime_time_scale_v2\u{0}xx RPGMR_HELPER_CAPABILITY capture_frame_v1\n".utf8)
            .write(to: url)
        XCTAssertEqual(
            RGSSLaunchSession.helperCapabilities(in: url),
            ["runtime_time_scale_v2", "capture_frame_v1"]
        )
    }

    @MainActor
    func testGameWindowShortcutsAndPausesReachThePlayer() {
        let request = makeRequest()
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            controlWriteStrategy: { _, _ in }
        )
        var sequence: UInt64 = 0
        func send(_ payload: [String: RuntimeControlJSONValue]) {
            sequence += 1
            session.consumeRuntimeOutput(
                controlLine(RuntimeControlMessage(sequence: sequence, gameID: request.gameID, type: .state, payload: payload)),
                source: "mkxp-z.stdout"
            )
        }

        send(["hostShortcut": .string("fastForward")])
        XCTAssertTrue(session.isFastForwardOn)
        send(["paused": .bool(true), "commandSequence": .number(0)])
        XCTAssertTrue(session.isRuntimePaused)
        XCTAssertTrue(session.isFastForwardOn, "A pause keeps the player's choice.")
        send(["paused": .bool(false), "commandSequence": .number(0)])
        XCTAssertFalse(session.isRuntimePaused)
        send(["hostShortcut": .string("fastForward")])
        XCTAssertFalse(session.isFastForwardOn)

        let screenshot = expectation(forNotification: .rgssRuntimeScreenshotRequested, object: nil) {
            $0.object as? UUID == request.gameID
        }
        send(["hostShortcut": .string("screenshot")])
        wait(for: [screenshot], timeout: 1)
        // Without a helper that says it has ×3 and ×4, only ×2 is offered.
        XCTAssertEqual(session.fastForwardSpeeds, [.x200])
    }

    /// The app keeps one sound bank for its three engines. An engine that
    /// finds it outside the folder it was told is its own refuses to run fast,
    /// so ×2, ×3 and ×4 would do nothing in the games of the other two.
    func testTheSharedSoundBankIsInsideTheFolderTheEngineTakesAsItsOwn() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("helpers \(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func helper(_ variant: String, soundBank: Bool) throws -> URL {
            let app = root.appendingPathComponent("\(variant)/mkxp-z.app", isDirectory: true)
            let game = app.appendingPathComponent("Contents/Game", isDirectory: true)
            try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
            if soundBank {
                try Data("sf2".utf8).write(to: game.appendingPathComponent("soundfont.sf2"))
            }
            return app
        }
        let shared = try helper("ruby30", soundBank: true)
        let runners = [
            try helper("ruby18", soundBank: false),
            try helper("ruby19", soundBank: true),
            shared
        ]
        for runner in runners {
            let bank = try XCTUnwrap(RGSSRuntimeSession.resolveBundledSoundFontURL(in: runner))
            let declared = RGSSRuntimeSession.helperRootURL(runnerBundleURL: runner, bundledSoundFontURL: bank)
            for file in [bank, runner.appendingPathComponent("Contents/MacOS/mkxp-z")] {
                XCTAssertTrue(
                    file.standardizedFileURL.pathComponents
                        .starts(with: declared.standardizedFileURL.pathComponents),
                    "\(file.path) is outside \(declared.path)"
                )
            }
        }
        // An engine with its own bank, and any bank from elsewhere, keep the
        // folder as narrow as it was.
        let own = RGSSRuntimeSession.helperRootURL(
            runnerBundleURL: shared,
            bundledSoundFontURL: RGSSRuntimeSession.resolveBundledSoundFontURL(in: shared)
        )
        XCTAssertEqual(own, shared)
        XCTAssertEqual(
            RGSSRuntimeSession.helperRootURL(
                runnerBundleURL: shared,
                bundledSoundFontURL: URL(fileURLWithPath: "/tmp/other.sf2")
            ),
            shared
        )
        XCTAssertEqual(RGSSRuntimeSession.helperRootURL(runnerBundleURL: shared, bundledSoundFontURL: nil), shared)
    }

    @MainActor
    func testFrameCaptureWaitsForItsOwnEngineReply() async throws {
        let request = makeRequest()
        var sent: [RuntimeControlMessage] = []
        let session = RGSSLaunchSession(
            request: request,
            prepareOperation: { _ in throw CancellationError() },
            processStartStrategy: { _, _ in 1 },
            controlWriteStrategy: { message, _ in sent.append(message) }
        )
        let target = URL(fileURLWithPath: "/tmp/frame.png")
        do {
            _ = try await session.captureFrame(to: target)
            XCTFail("A helper without capture_frame_v1 cannot capture.")
        } catch {
            XCTAssertEqual(error as? RuntimeFrameCaptureError, .unsupported)
        }
        session.setHelperCapabilitiesForTesting([RGSSLaunchSession.frameCaptureCapability])

        let capture = Task { @MainActor in try await session.captureFrame(to: target) }
        for _ in 0..<100 where sent.last?.type != .captureFrame {
            await Task.yield()
        }
        let command = try XCTUnwrap(sent.last)
        XCTAssertEqual(command.type, .captureFrame)
        XCTAssertEqual(command.payload["path"], .string("/tmp/frame.png"))
        session.consumeRuntimeOutput(
            controlLine(RuntimeControlMessage(sequence: 1, gameID: request.gameID, type: .state, payload: [
                "frameCaptured": .bool(true),
                "commandSequence": .number(Double(command.sequence)),
                "width": .number(512),
                "height": .number(384)
            ])),
            source: "mkxp-z.stdout"
        )
        let frame = try await capture.value
        XCTAssertEqual(frame, RuntimeFrameCapture(width: 512, height: 384))
    }

    private func makeRequest() -> LaunchRequest {
        let root = FileManager.default.temporaryDirectory
        return LaunchRequest(
            gameID: UUID(),
            gameTitle: "Player Fixture",
            engine: .rgssXP,
            runtimeKind: .rgss,
            resolvedRootURL: root,
            entrypointURL: nil,
            runtimeProfile: .default(for: .rgssXP),
            runtimeSelectionMode: .automatic,
            runtimeBackend: .nativeMKXP,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: .ruby18,
            runtimeRecommendationReason: nil,
            compatibilityProfile: .default(pokemonEssentialsLikely: false),
            rtpURL: nil,
            saveLocation: .sandbox(root.appendingPathComponent(UUID().uuidString, isDirectory: true))
        )
    }

    private func controlLine(_ message: RuntimeControlMessage) -> String {
        let data = try! RuntimeControlCodec.encodeLine(message)
        return "[[RPGMR_CONTROL]] \(String(decoding: data.dropLast(), as: UTF8.self))"
    }
}
