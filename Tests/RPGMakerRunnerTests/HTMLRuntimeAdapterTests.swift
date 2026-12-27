import AppKit
import CompatibilityKit
import Foundation
@testable import HTMLRuntimeKit
import WebKit
import XCTest

/// The MV/MZ runtime adapter, run for real: each test loads a stand-in game
/// from Tests/Fixtures/HTMLRuntime (the parts of MV's and MZ's core scripts
/// the adapter meets) in a WKWebView. Every web view uses a non-persistent
/// data store: the test host is FGplay itself, and its default store holds
/// the saves that real games shared before.
final class HTMLRuntimeAdapterTests: XCTestCase {
    @MainActor
    func testDocumentStartAdapterOwnsPauseTimingInputAndMetricsContracts() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HTMLRuntimeAdapterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("<!doctype html>".utf8).write(to: root.appendingPathComponent("index.html"))
        let request = Self.request(game: root, engine: .rmmz, saves: root.appendingPathComponent("Saves", isDirectory: true))
        let model = HTMLRuntimeViewModel(request: request, websiteDataStore: .nonPersistent())

        let source = model.runtimeAdapterSourceForTesting()

        XCTAssertTrue(source.contains("window.__RPGMR_RUNTIME"))
        XCTAssertTrue(source.contains("window.requestAnimationFrame ="))
        XCTAssertTrue(source.contains("window.setTimeout ="))
        XCTAssertTrue(source.contains("WebAudio._context.suspend"))
        XCTAssertTrue(source.contains("SceneManager._currentTime = performance.now()"))
        XCTAssertTrue(source.contains("applyController(next)"))
        XCTAssertTrue(source.contains("Input._currentState"))
        XCTAssertTrue(source.contains("type: \"openSettings\""))
        XCTAssertTrue(source.contains("type: \"metrics\""))
        XCTAssertTrue(source.contains("this.shuttingDown = true"))
    }

    /// The adapter did not parse from July to October 2026 and no test
    /// noticed, because none ran it. These run it in the page.
    @MainActor
    func testAdapterRunsInTheGameAndLeavesItInBrowserMode() async throws {
        for (fixture, engine) in [("MV", EngineKind.rmmv), ("MZ", .rmmz)] {
            let session = try await GameSession.launch(fixture: fixture, engine: engine, store: .nonPersistent())
            defer { session.close() }

            let state = try await session.evaluate("""
                return {
                  runtime: typeof window.__RPGMR_RUNTIME,
                  api: typeof window.NWJSApi,
                  nwjs: Utils.isNwjs(),
                  shims: [typeof require, typeof process, typeof nw, typeof Buffer].join(),
                  errors: fixtureErrors.join(" | ")
                };
                """) as? [String: Any]

            XCTAssertEqual(state?["runtime"] as? String, "object", fixture)
            XCTAssertEqual(state?["api"] as? String, "object", fixture)
            XCTAssertEqual(state?["nwjs"] as? Bool, false, "\(fixture) must keep saving the browser way")
            XCTAssertEqual(state?["shims"] as? String, "undefined,undefined,undefined,undefined", fixture)
            XCTAssertEqual(state?["errors"] as? String, "", fixture)
        }
    }

    @MainActor
    func testEachMVGameKeepsItsOwnSavesAsMVSaveFiles() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let first = try await GameSession.launch(fixture: "MV", engine: .rmmv, store: store)
        _ = try await first.evaluate("""
            StorageManager.save(1, '{"hero":"Aldo"}');
            StorageManager.save(0, '[null,{"title":"Fixture MV"}]');
            StorageManager.save(-1, '{"bgmVolume":40}');
            localStorage.setItem("Plugin.Setting", "on");
            """)
        let saves = first.request.saveLocation.url
        try await Self.waitForFile(saves.appendingPathComponent("file1.rpgsave"), contents: #"{"hero":"Aldo"}"#)
        try await Self.waitForFile(saves.appendingPathComponent("global.rpgsave"), contents: #"[null,{"title":"Fixture MV"}]"#)
        try await Self.waitForFile(saves.appendingPathComponent("config.rpgsave"), contents: #"{"bgmVolume":40}"#)
        try await Self.waitForFile(
            saves.appendingPathComponent("web/localStorage/\(HTMLSaveStore.genericFileName(forKey: "Plugin.Setting"))")
        )
        first.close()

        // Another game on the same origin and data store sees none of it.
        let other = try await GameSession.launch(fixture: "MV", engine: .rmmv, store: store)
        let otherSees = try await other.evaluate("return [StorageManager.exists(1), localStorage.length];") as? [Any]
        XCTAssertEqual(otherSees?.first as? Bool, false)
        XCTAssertEqual(otherSees?.last as? Int, 0)
        other.close()

        let again = try await GameSession.launch(fixture: "MV", engine: .rmmv, store: store, saves: saves)
        defer { again.close() }
        let reloaded = try await again.evaluate("return [StorageManager.load(1), localStorage.getItem('Plugin.Setting')];") as? [String]
        XCTAssertEqual(reloaded, [#"{"hero":"Aldo"}"#, "on"])
    }

    /// Players' saves from before this change are in the storage every game
    /// shared. The first launch copies them in; a newer copy is never
    /// replaced, and the shared storage is left as it was.
    @MainActor
    func testSavesInTheSharedStorageAreCopiedOnceAndNeverReplaceNewerOnes() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let shared = try await SharedStoragePage.open(store: store)
        defer { shared.close() }
        _ = try await shared.evaluate("""
            localStorage.setItem("RPG File1", "old slot 1");
            localStorage.setItem("RPG File2", "old slot 2");
            localStorage.setItem("RPG Global", "old global");
            localStorage.setItem("Plugin.Setting", "x");
            """)
        let saves = try Self.makeTemporaryDirectory().appendingPathComponent("Saves", isDirectory: true)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        try Data("restored slot 1".utf8).write(to: saves.appendingPathComponent("file1.rpgsave"))

        let game = try await GameSession.launch(fixture: "MV", engine: .rmmv, store: store, saves: saves)
        let seen = try await game.evaluate("""
            return [StorageManager.load(1), StorageManager.load(2), localStorage.getItem("Plugin.Setting")];
            """) as? [String]
        XCTAssertEqual(seen, ["restored slot 1", "old slot 2", "x"])
        try await Self.waitForFile(saves.appendingPathComponent(HTMLSaveStore.legacyImportMarkerName))
        try await Self.waitForFile(saves.appendingPathComponent("file2.rpgsave"), contents: "old slot 2")
        try await Self.waitForFile(saves.appendingPathComponent("global.rpgsave"), contents: "old global")
        XCTAssertEqual(try String(contentsOf: saves.appendingPathComponent("file1.rpgsave"), encoding: .utf8), "restored slot 1")
        game.close()

        let untouched = try await shared.evaluate("return [localStorage.length, localStorage.getItem('RPG File1')];") as? [Any]
        XCTAssertEqual(untouched?.first as? Int, 4)
        XCTAssertEqual(untouched?.last as? String, "old slot 1")

        _ = try await shared.evaluate(#"localStorage.setItem("RPG File3", "written later");"#)
        let relaunched = try await GameSession.launch(fixture: "MV", engine: .rmmv, store: store, saves: saves)
        defer { relaunched.close() }
        let lateSlotSeen = try await relaunched.evaluate("return StorageManager.exists(3);") as? Bool
        XCTAssertEqual(lateSlotSeen, false)
    }

    /// MZ saves through localforage, which swaps in its driver's methods once
    /// ready; FGplay's must stay. Only this game's MZ keys come over from the
    /// shared IndexedDB, and save data keeps every byte.
    @MainActor
    func testMZSavesGoToTheGamesFilesAndOnlyThisGamesSharedSavesAreCopied() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let shared = try await SharedStoragePage.open(store: store)
        defer { shared.close() }
        _ = try await shared.evaluate("""
            await new Promise((resolve, reject) => {
              const request = indexedDB.open("localforage", 1);
              request.onupgradeneeded = () => request.result.createObjectStore("keyvaluepairs");
              request.onerror = () => reject(request.error);
              request.onsuccess = () => {
                const db = request.result;
                const transaction = db.transaction("keyvaluepairs", "readwrite");
                const items = transaction.objectStore("keyvaluepairs");
                items.put("old zip \\u00ff\\u0001", "rmmzsave.87654321.file1");
                items.put("another MZ game", "rmmzsave.11111111.file1");
                items.put({ unlocked: [1, 2] }, "PluginData");
                transaction.oncomplete = () => { db.close(); resolve(); };
                transaction.onerror = () => reject(transaction.error);
              };
            });
            """)

        let game = try await GameSession.launch(fixture: "MZ", engine: .rmmz, store: store)
        defer { game.close() }
        let saves = game.request.saveLocation.url
        let keys = try await game.evaluate("return StorageManager._forageKeys.slice().sort();") as? [String]
        XCTAssertEqual(keys, ["PluginData", "rmmzsave.87654321.file1"])
        let oldSave = try await game.evaluate(#"return await StorageManager.loadZip("file1");"#) as? String
        XCTAssertEqual(oldSave, "old zip \u{FF}\u{1}")
        let pluginData = try await game.evaluate(#"return JSON.stringify(await localforage.getItem("PluginData"));"#) as? String
        XCTAssertEqual(pluginData, #"{"unlocked":[1,2]}"#)
        try await Self.waitForFile(saves.appendingPathComponent(HTMLSaveStore.legacyImportMarkerName))

        let everyByte = String((0...255).map { Character(Unicode.Scalar(UInt8($0))) })
        _ = try await game.evaluate("""
            const zip = Array.from({ length: 256 }, (_, code) => String.fromCharCode(code)).join("");
            await StorageManager.saveZip("file2", zip);
            """)
        try await Self.waitForFile(saves.appendingPathComponent("file2.rmmzsave"), contents: everyByte)
        try await Self.waitUntil("test save removed") {
            !FileManager.default.fileExists(atPath: saves.appendingPathComponent("test.rmmzsave").path)
        }
        let check = try await game.evaluate("""
            return [StorageManager.exists("file2"), (await StorageManager.loadZip("file2")).length, fixtureDriverWrites.length];
            """) as? [Any]
        XCTAssertEqual(check?[0] as? Bool, true)
        XCTAssertEqual(check?[1] as? Int, 256)
        XCTAssertEqual(check?[2] as? Int, 0, "localforage's own driver must never receive a save")
    }

    /// Settings pause the game (frames, audio, input) and resume it; a
    /// controller reaches the game only while it runs; F1 and ⌘, open the
    /// settings and never reach the game.
    @MainActor
    func testSettingsPauseTheGameAndControllerAndShortcutsReachTheRightPlace() async throws {
        let session = try await GameSession.launch(fixture: "MV", engine: .rmmv, store: .nonPersistent())
        defer { session.close() }
        let model = session.model
        let frames: () async throws -> Int = { try await session.evaluate("return SceneManager.frameCount;") as? Int ?? -1 }
        try await session.waitUntil("SceneManager.frameCount > 10")

        model.openSettings()
        try await session.waitUntil("__RPGMR_RUNTIME.paused && WebAudio._context.state === 'suspended' && Input.clears > 1")
        let pausedAt = try await frames()
        model.controllerBridge.onActionsChanged?(["ok": true], "Mando de prueba")
        try await Task.sleep(for: .milliseconds(500))
        let stillPaused = try await frames()
        XCTAssertLessThanOrEqual(stillPaused - pausedAt, 1, "the game loop must stop while settings are open")
        let okWhilePaused = try await session.evaluate("return !!Input._currentState.ok;") as? Bool
        XCTAssertEqual(okWhilePaused, false)
        model.controllerBridge.onActionsChanged?(["ok": false], "Mando de prueba")

        model.closeSettings(save: false)
        try await session.waitUntil("!__RPGMR_RUNTIME.paused && WebAudio._context.state === 'running'")
        try await session.waitUntil("SceneManager.frameCount > \(stillPaused + 10)")

        model.controllerBridge.onActionsChanged?(["ok": true], "Mando de prueba")
        try await session.waitUntil("Input._currentState.ok === true && Input.keyEvents.includes('down:90')")
        XCTAssertEqual(model.performance.activeController, "Mando de prueba")
        model.controllerBridge.onActionsChanged?(["ok": false], "Mando de prueba")
        try await session.waitUntil("Input._currentState.ok === false && Input.keyEvents.includes('up:90')")

        // Real key events, as AppKit delivers them to the web view.
        session.window.makeFirstResponder(session.webView)
        session.webView.keyDown(with: try Self.keyEvent(characters: String(Unicode.Scalar(UInt16(NSF1FunctionKey))!), keyCode: 122, modifiers: .function, window: session.window))
        try await Self.waitUntil("F1 opens the settings") { model.isSettingsPresented }
        try await session.waitUntil("__RPGMR_RUNTIME.paused")
        model.closeSettings(save: false)

        _ = session.webView.performKeyEquivalent(with: try Self.keyEvent(characters: ",", keyCode: 43, modifiers: .command, window: session.window))
        try await Self.waitUntil("⌘, opens the settings") { model.isSettingsPresented }
        model.closeSettings(save: false)
        let gameSawShortcut = try await session.evaluate("return Input.keyEvents.some((event) => event === 'down:112' || event === 'down:188');")
        XCTAssertEqual(gameSawShortcut as? Bool, false)
    }

    /// MV quits with window.close() and MZ with nw.App.quit(); both must reach
    /// the host so the MV/MZ sheet closes instead of leaving a dead page.
    @MainActor
    func testGameQuitReachesTheHost() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HTMLRuntimeAdapterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = """
        <!doctype html><script>
        window.addEventListener("load", () => window.close());
        </script>
        """
        try Data(page.utf8).write(to: root.appendingPathComponent("index.html"))
        let request = Self.request(game: root, engine: .rmmv, saves: root.appendingPathComponent("Saves", isDirectory: true))
        let model = HTMLRuntimeViewModel(request: request, websiteDataStore: .nonPersistent())
        let windowClose = expectation(description: "window.close() reaches the host")
        model.onExitRequested = { windowClose.fulfill() }
        let webView = model.makeWebView()
        wait(for: [windowClose], timeout: 15)

        // A plugin that defines nw gets nw.App.quit() too.
        let appQuit = expectation(description: "nw.App.quit() reaches the host")
        model.onExitRequested = { appQuit.fulfill() }
        webView.evaluateJavaScript(
            "window.nw = { gui: { App: {} } };" + HTMLRuntimeViewModel.exitBridgeSource + "nw.App.quit();"
        )
        wait(for: [appQuit], timeout: 15)
        withExtendedLifetime(webView) {}
    }

    // MARK: Helpers

    static func request(game: URL, engine: EngineKind, saves: URL) -> LaunchRequest {
        LaunchRequest(
            gameID: UUID(),
            gameTitle: "Fixture \(engine.displayName)",
            engine: engine,
            runtimeKind: .html,
            resolvedRootURL: game,
            entrypointURL: game.appendingPathComponent("index.html"),
            runtimeProfile: .default(for: engine),
            runtimeSelectionMode: .automatic,
            detectedBundledRubyVersion: nil,
            recommendedRubyVersion: nil,
            runtimeRecommendationReason: nil,
            compatibilityProfile: .default(pokemonEssentialsLikely: false),
            rtpURL: nil,
            saveLocation: .sandbox(saves)
        )
    }

    static func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("HTMLRuntimeAdapterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor
    static func waitUntil(
        _ description: String,
        timeout: Duration = .seconds(15),
        _ condition: () async throws -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if (try? await condition()) == true { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw TimeoutError(description: description)
    }

    @MainActor
    static func waitForFile(_ url: URL, contents expected: String? = nil) async throws {
        try await waitUntil("\(url.lastPathComponent) written") {
            guard let data = FileManager.default.contents(atPath: url.path) else { return false }
            return expected.map { Data($0.utf8) == data } ?? true
        }
    }

    @MainActor
    static func keyEvent(characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags, window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    struct TimeoutError: Error, CustomStringConvertible {
        let description: String
    }
}

/// A fixture game running in a web view no one sees: an offscreen window
/// with WebKit's occlusion check off, so animation frames still run.
@MainActor
private struct GameSession {
    let model: HTMLRuntimeViewModel
    let webView: WKWebView
    let window: NSWindow
    let request: LaunchRequest

    static func launch(
        fixture: String,
        engine: EngineKind,
        store: WKWebsiteDataStore,
        saves: URL? = nil
    ) async throws -> GameSession {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/HTMLRuntime/\(fixture)", isDirectory: true)
        let root = try HTMLRuntimeAdapterTests.makeTemporaryDirectory()
        let game = root.appendingPathComponent("Game", isDirectory: true)
        try FileManager.default.copyItem(at: source, to: game)
        let request = HTMLRuntimeAdapterTests.request(
            game: game,
            engine: engine,
            saves: saves ?? root.appendingPathComponent("Saves", isDirectory: true)
        )
        let model = HTMLRuntimeViewModel(request: request, websiteDataStore: store)
        let webView = model.makeWebView()
        let window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 816, height: 624),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let occlusionCheck = "windowOcclusionDetectionEnabled"
        if webView.responds(to: NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")) {
            webView.setValue(false, forKey: occlusionCheck)
        }
        window.contentView = webView
        window.orderBack(nil)
        let session = GameSession(model: model, webView: webView, window: window, request: request)
        try await session.waitUntil("window.fixtureBooted === true")
        return session
    }

    func evaluate(_ body: String) async throws -> Any? {
        try await webView.callAsyncJavaScript(body, contentWorld: .page)
    }

    func waitUntil(_ condition: String) async throws {
        try await HTMLRuntimeAdapterTests.waitUntil(condition) {
            try await evaluate("return !!(\(condition));") as? Bool == true
        }
    }

    /// Removes the game's copy; its saves stay for a later launch.
    func close() {
        window.orderOut(nil)
        window.contentView = nil
        try? FileManager.default.removeItem(at: request.resolvedRootURL)
    }
}

/// A page at runner-file://game with no adapter: the storage every MV/MZ
/// game shared before each got its own.
@MainActor
private struct SharedStoragePage {
    let webView: WKWebView
    let root: URL

    static func open(store: WKWebsiteDataStore) async throws -> SharedStoragePage {
        let root = try HTMLRuntimeAdapterTests.makeTemporaryDirectory()
        try Data("<!doctype html><title>shared</title>".utf8).write(to: root.appendingPathComponent("index.html"))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.setURLSchemeHandler(LocalGameSchemeHandler(rootURL: root), forURLScheme: LocalGameSchemeHandler.scheme)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.load(URLRequest(url: URL(string: "\(LocalGameSchemeHandler.scheme)://game/index.html")!))
        let page = SharedStoragePage(webView: webView, root: root)
        try await HTMLRuntimeAdapterTests.waitUntil("shared storage page loaded") {
            try await page.evaluate("return location.protocol === 'runner-file:' && document.readyState === 'complete';") as? Bool == true
        }
        return page
    }

    func evaluate(_ body: String) async throws -> Any? {
        try await webView.callAsyncJavaScript(body, contentWorld: .page)
    }

    func close() {
        try? FileManager.default.removeItem(at: root)
    }
}
