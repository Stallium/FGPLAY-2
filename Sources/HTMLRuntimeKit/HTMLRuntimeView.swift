import CompatibilityKit
import Foundation
import SwiftUI
import WebKit
#if os(macOS)
import AppKit
import Darwin
#endif

@MainActor
public struct HTMLRuntimeView: View {
    @StateObject private var model: HTMLRuntimeViewModel

    /// `onExit` runs when the game quits by itself (MV `window.close()`,
    /// MZ `nw.App.quit()`), so the host can close its sheet.
    public init(request: LaunchRequest, onExit: (() -> Void)? = nil) {
        _model = StateObject(wrappedValue: {
            let model = HTMLRuntimeViewModel(request: request)
            model.onExitRequested = onExit
            return model
        }())
    }

    public var body: some View {
        GeometryReader { proxy in
            let geometry = PresentationGeometry.calculate(
                container: PresentationSize(width: proxy.size.width, height: proxy.size.height),
                logicalSize: PresentationSize(model.logicalScreenSize),
                preferences: model.experience.presentation
            )
            ZStack(alignment: .topLeading) {
                Color.black
                HTMLWebView(model: model)
                    .frame(
                        width: geometry.viewport.size.width,
                        height: geometry.viewport.size.height
                    )
                    .clipped()
                    .position(
                        x: geometry.viewport.origin.x + geometry.viewport.size.width / 2,
                        y: geometry.viewport.origin.y + geometry.viewport.size.height / 2
                    )

                if model.experience.performanceHUD.isEnabled {
                    HTMLPerformanceHUDView(
                        snapshot: model.performance,
                        preferences: model.experience.performanceHUD
                    )
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.experience.performanceHUD.alignment)
                    .allowsHitTesting(false)
                }

                if !model.overlayMessages.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(model.overlayMessages.suffix(8), id: \.self) { message in
                                Text(message)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: 160)
                    .background(.black.opacity(0.72))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .ignoresSafeArea()
        .sheet(isPresented: $model.isSettingsPresented) {
            HTMLInGameSettingsView(model: model)
                .frame(minWidth: 680, minHeight: 520)
        }
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name("RPGMakerRunner.OpenGameSettings")
        )) { _ in
            model.openSettings()
        }
        .onDisappear {
            Task { await model.shutdown() }
        }
    }
}

public struct HTMLPerformanceSnapshot: Sendable, Equatable {
    public var framesPerSecond: Double = 0
    public var targetFramesPerSecond: Double = 60
    public var frameTimeMilliseconds: Double = 0
    public var residentMemoryBytes: Int64 = 0
    public var peakMemoryBytes: Int64 = 0
    public var cpuPercent: Double = 0
    public var resolution = "—"
    public var renderer = "WebKit"
    public var activeController: String?
}

private struct HTMLPerformanceHUDView: View {
    let snapshot: HTMLPerformanceSnapshot
    let preferences: PerformanceHUDPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(format: "%.1f / %.0f FPS · %.2f ms", snapshot.framesPerSecond, snapshot.targetFramesPerSecond, snapshot.frameTimeMilliseconds))
            Text(String(format: "CPU %.1f%% · RAM %@", snapshot.cpuPercent, ByteCountFormatter.string(fromByteCount: snapshot.residentMemoryBytes, countStyle: .memory)))
            if preferences.mode == .detailed {
                Text("Pico \(ByteCountFormatter.string(fromByteCount: snapshot.peakMemoryBytes, countStyle: .memory)) · \(snapshot.resolution)")
                Text("\(snapshot.renderer) · \(snapshot.activeController ?? "teclado") · WebKit agregado: n/d")
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.white)
        .padding(8)
        .background(.black.opacity(preferences.opacity), in: RoundedRectangle(cornerRadius: 7))
    }
}

@MainActor
struct HTMLWebView {
    @ObservedObject var model: HTMLRuntimeViewModel
}

#if os(macOS)
extension HTMLWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        model.makeWebView()
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        model.loadIfNeeded(on: webView)
    }
}
#else
extension HTMLWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        model.makeWebView()
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        model.loadIfNeeded(on: webView)
    }
}
#endif

@MainActor
public final class HTMLRuntimeViewModel: NSObject, ObservableObject {
    @Published var overlayMessages: [String] = []
    @Published public var isSettingsPresented = false
    @Published public var experience = EffectiveGameExperience(
        presentation: .default,
        performanceHUD: .default
    )
    @Published public var controllerProfile: ControllerProfile
    @Published public var performance = HTMLPerformanceSnapshot()
    @Published public private(set) var backups: [SaveBackupMetadata] = []
    @Published public var settingsMessage: String?
    /// Called when the game asks to quit; see `HTMLRuntimeView.init`.
    public var onExitRequested: (() -> Void)?

    let request: LaunchRequest
    private let saveStore: HTMLSaveStore
    private let websiteDataStore: WKWebsiteDataStore
    private let settingsStore: GameExperienceSettingsStore?
    private let backupStore: SaveBackupStore?
    let controllerBridge: HTMLControllerBridge
    private lazy var schemeHandler = LocalGameSchemeHandler(rootURL: request.resolvedRootURL)
    private var didLoad = false
    private weak var webView: WKWebView?
    private var defaults = GameExperienceDefaults.default
    private var overrides = GameExperienceOverrides()
    private var automaticBackupTask: Task<Void, Never>?
    private var saveChangedSinceBackup = false
    private var didApplyInitialFullScreen = false
    private var metricsSampler = ProcessMetricsSampler()

    public var logicalScreenSize: ScreenSize { request.runtimeProfile.screenSize }

    /// `websiteDataStore` is where the saves every game shared before
    /// 2026-10 still are (see `storageBridgeSource`); tests pass a
    /// non-persistent one.
    public init(request: LaunchRequest, websiteDataStore: WKWebsiteDataStore = .default()) {
        self.request = request
        self.saveStore = HTMLSaveStore(request: request)
        self.websiteDataStore = websiteDataStore
        self.settingsStore = try? GameExperienceSettingsStore()
        self.backupStore = try? SaveBackupStore()
        let initialProfile = ControllerProfile.default(for: request.engine)
        self.controllerProfile = initialProfile
        self.controllerBridge = HTMLControllerBridge(engine: request.engine, profile: initialProfile)
        super.init()
        controllerBridge.onActionsChanged = { [weak self] actions, device in
            self?.applyControllerActions(actions, activeDevice: device)
        }
        controllerBridge.onSettingsChord = { [weak self] in self?.openSettings() }
        Task { @MainActor [weak self] in await self?.loadExperience() }
    }

    func makeWebView() -> WKWebView {
        let userContentController = WKUserContentController()
        userContentController.add(self, name: HTMLRuntimeBridge.bridgeHandlerName)
        userContentController.add(self, name: HTMLRuntimeBridge.consoleHandlerName)
        installUserScripts(in: userContentController)

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContentController
        configuration.websiteDataStore = websiteDataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: LocalGameSchemeHandler.scheme)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        self.webView = webView
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        loadIfNeeded(on: webView)
        return webView
    }

    public func openSettings() {
        guard !isSettingsPresented else { return }
        isSettingsPresented = true
        controllerBridge.isPaused = true
        evaluate("window.__RPGMR_RUNTIME && window.__RPGMR_RUNTIME.pause();")
        applyExperienceToWebRuntime()
    }

    public func closeSettings(save: Bool = true) {
        if save {
            Task { @MainActor [weak self] in await self?.saveExperience() }
        }
        isSettingsPresented = false
        evaluate("window.__RPGMR_RUNTIME && window.__RPGMR_RUNTIME.resume();")
        controllerBridge.isPaused = false
        applyExperienceToWebRuntime()
    }

    public func saveExperience() async {
        guard let settingsStore else { return }
        do {
            overrides.presentation = GamePresentationOverrides(
                mode: experience.presentation.mode,
                aspect: experience.presentation.aspect,
                scale: experience.presentation.scale,
                isFullScreen: experience.presentation.isFullScreen,
                lastWindowFrame: experience.presentation.lastWindowFrame
            )
            overrides.performanceHUD = PerformanceHUDOverrides(
                isEnabled: experience.performanceHUD.isEnabled,
                mode: experience.performanceHUD.mode,
                position: experience.performanceHUD.position,
                opacity: experience.performanceHUD.opacity,
                interval: experience.performanceHUD.interval,
                constrainsViewport: experience.performanceHUD.constrainsViewport
            )
            try await settingsStore.saveOverrides(overrides, for: request.gameID)
            try await settingsStore.saveControllerProfile(controllerProfile, for: request.gameID)
            controllerBridge.update(profile: controllerProfile)
            applyExperienceToWebRuntime()
            settingsMessage = "Ajustes aplicados en vivo."
        } catch {
            settingsMessage = error.localizedDescription
        }
    }

    public func selectController(profileGUID: String?) {
        controllerProfile.selectedDeviceGUID = profileGUID
        controllerBridge.select(profileGUID: profileGUID)
        performance.activeController = controllerBridge.activeDeviceName
    }

    public func assignControllerSource(_ source: ControllerInputSource, to action: GameInputAction) {
        controllerProfile.assign(source, to: action, replacingConflicts: true)
        controllerBridge.update(profile: controllerProfile)
    }

    public func assignControllerSource(_ source: ControllerInputSource, to target: ControllerBindingTarget) {
        controllerProfile.assign(source, to: target, replacingConflicts: true)
        controllerBridge.update(profile: controllerProfile)
    }

    public func createManualBackup() async {
        await createBackup(kind: .manual, name: "Manual desde ajustes")
    }

    public func copyDiagnostic() {
#if os(macOS)
        let report = """
        FGplay · HTML runtime
        Juego: \(request.gameTitle)
        Motor: \(request.engine.displayName)
        FPS: \(String(format: "%.2f", performance.framesPerSecond)) / \(String(format: "%.0f", performance.targetFramesPerSecond))
        Frame: \(String(format: "%.2f", performance.frameTimeMilliseconds)) ms
        CPU app: \(String(format: "%.1f", performance.cpuPercent))%
        RAM app: \(performance.residentMemoryBytes)
        WebKit agregado: no disponible
        Resolución: \(performance.resolution)
        Renderer: \(performance.renderer)
        Mando: \(performance.activeController ?? "teclado")
        Presentación: \(experience.presentation.mode.rawValue) / \(experience.presentation.aspect.rawValue)
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        settingsMessage = "Diagnóstico copiado sin rutas privadas."
#endif
    }

    public func restore(_ backup: SaveBackupMetadata) async {
        guard let backupStore else { return }
        do {
            controllerBridge.isPaused = true
            evaluate("window.__RPGMR_RUNTIME && window.__RPGMR_RUNTIME.shutdown();")
            let fingerprint = try StableGameFingerprint.compute(record: requestRecord, rootURL: request.resolvedRootURL)
            try await backupStore.restoreBackup(
                gameID: request.gameID,
                backupID: backup.id,
                expectedGameFingerprint: fingerprint,
                gameTitle: request.gameTitle,
                engine: request.engine,
                saveRoot: request.saveLocation.url,
                isGameRunning: false
            )
            if let contentController = webView?.configuration.userContentController {
                contentController.removeAllUserScripts()
                installUserScripts(in: contentController)
            }
            saveChangedSinceBackup = false
            webView?.reloadFromOrigin()
            controllerBridge.isPaused = false
            backups = try await backupStore.listBackups(for: request.gameID)
            settingsMessage = "Partida restaurada con copia de recuperación; el juego se ha reiniciado."
        } catch {
            controllerBridge.isPaused = false
            settingsMessage = error.localizedDescription
        }
    }

    public func shutdown() async {
        automaticBackupTask?.cancel()
        evaluate("window.__RPGMR_RUNTIME && window.__RPGMR_RUNTIME.shutdown();")
        if saveChangedSinceBackup {
            await createBackup(kind: .automatic, name: "Automática al cerrar")
        }
    }

    private func loadExperience() async {
        guard let settingsStore else { return }
        do {
            defaults = try await settingsStore.loadDefaults()
            overrides = try await settingsStore.loadOverrides(for: request.gameID)
            experience = overrides.resolving(over: defaults)
            let stored = try await settingsStore.loadControllerProfile(for: request.gameID)
            controllerProfile = stored.baseBindings.isEmpty ? .default(for: request.engine) : stored
            controllerBridge.update(profile: controllerProfile)
            if let backupStore {
                backups = try await backupStore.listBackups(for: request.gameID)
            }
            applyExperienceToWebRuntime()
        } catch {
            settingsMessage = error.localizedDescription
        }
    }

    private func noteSaveWrite() {
        saveChangedSinceBackup = true
        automaticBackupTask?.cancel()
        automaticBackupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            await self?.createBackup(kind: .automatic, name: "Automática tras guardado")
        }
    }

    private func createBackup(kind: SaveBackupKind, name: String) async {
        guard let backupStore else { return }
        do {
            let fingerprint = try StableGameFingerprint.compute(record: requestRecord, rootURL: request.resolvedRootURL)
            _ = try await backupStore.createBackup(
                gameID: request.gameID,
                gameFingerprint: fingerprint,
                gameTitle: request.gameTitle,
                engine: request.engine,
                saveRoot: request.saveLocation.url,
                kind: kind,
                displayName: name
            )
            backups = try await backupStore.listBackups(for: request.gameID)
            saveChangedSinceBackup = false
            settingsMessage = "Copia de partida verificada."
        } catch {
            settingsMessage = error.localizedDescription
        }
    }

    private var requestRecord: GameRecord {
        GameRecord(
            id: request.gameID,
            title: request.gameTitle,
            engine: request.engine,
            runtimeKind: request.runtimeKind,
            sourceMode: .external,
            sourceURL: request.resolvedRootURL,
            importedURL: nil,
            iconURL: nil,
            version: nil,
            runtimeProfile: request.runtimeProfile,
            runtimeSelectionMode: .automatic,
            compatibilityProfile: request.compatibilityProfile
        )
    }

    private func applyControllerActions(_ actions: [String: Bool], activeDevice: String?) {
        performance.activeController = activeDevice
        guard let data = try? JSONSerialization.data(withJSONObject: actions),
              let json = String(data: data, encoding: .utf8) else { return }
        evaluate("window.__RPGMR_RUNTIME && window.__RPGMR_RUNTIME.applyController(\(json));")
    }

    private func applyExperienceToWebRuntime() {
        let presentation = experience.presentation
        let hud = experience.performanceHUD
        let payload: [String: Any] = [
            "mode": presentation.mode.rawValue,
            "aspect": presentation.aspect.rawValue,
            "logicalWidth": request.runtimeProfile.screenSize.width,
            "logicalHeight": request.runtimeProfile.screenSize.height,
            "metricsEnabled": hud.isEnabled || isSettingsPresented,
            "metricsInterval": hud.interval.rawValue
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        evaluate("window.__RPGMR_RUNTIME && window.__RPGMR_RUNTIME.configure(\(json));")
#if os(macOS)
        if !didApplyInitialFullScreen,
           presentation.isFullScreen,
           let window = webView?.window,
           !window.styleMask.contains(.fullScreen) {
            didApplyInitialFullScreen = true
            window.toggleFullScreen(nil)
        }
#endif
    }

    private func evaluate(_ source: String) {
        webView?.evaluateJavaScript(source, completionHandler: nil)
    }

    /// The overlay shows the last few; keep a bounded history, since a game
    /// can warn every frame.
    func appendOverlayMessage(_ message: String) {
        overlayMessages.append(message)
        if overlayMessages.count > 100 {
            overlayMessages.removeFirst(overlayMessages.count - 100)
        }
    }

    func loadIfNeeded(on webView: WKWebView) {
        guard !didLoad else { return }
        didLoad = true

        let url = request.entrypointURL ?? request.resolvedRootURL.appendingPathComponent("index.html")
        if request.runtimeProfile.useHTTPServer {
            let relativePath = url.path.replacingOccurrences(of: request.resolvedRootURL.path, with: "")
            let servedURL = URL(string: "\(LocalGameSchemeHandler.scheme)://game\(relativePath)")!
            webView.load(URLRequest(url: servedURL))
            appendOverlayMessage("HTML runtime: usando esquema local \(LocalGameSchemeHandler.scheme):// para evitar limitaciones de file://.")
        } else {
            webView.loadFileURL(url, allowingReadAccessTo: request.resolvedRootURL)
        }
    }

    /// Storage first, so no page script sees the shared storage; the exit
    /// hook last, in a script of its own (see `exitBridgeSource`).
    private func installUserScripts(in contentController: WKUserContentController) {
        contentController.addUserScript(WKUserScript(source: storageBridgeSource(), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        contentController.addUserScript(WKUserScript(source: bridgeSource(), injectionTime: .atDocumentStart, forMainFrameOnly: false))
        contentController.addUserScript(WKUserScript(source: Self.exitBridgeSource, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    /// Gives the page this game's own `localStorage` and `localforage`, kept
    /// as files by `HTMLSaveStore`, and the first time copies in what the game
    /// had in the WebKit storage that every MV/MZ game used to share (all of
    /// them load from `runner-file://game`, so their saves overwrote each
    /// other). That shared storage is only read, never changed.
    ///
    /// Games stay in browser mode, as they have run since July 2026: nothing
    /// here defines `require` or `process`, so `Utils.isNwjs()` is false. In
    /// NW.js mode MV and MZ save through `fs` and call `nw.Window`,
    /// `process.mainModule` and `nw.App.argv`, which a page cannot provide.
    private func storageBridgeSource() -> String {
        var snapshot = HTMLSaveStore.Snapshot()
        do {
            snapshot = try saveStore.snapshot()
        } catch {
            snapshot.hasImportedLegacyStorage = true
            appendOverlayMessage("No se pudieron leer las partidas: \(error.localizedDescription)")
        }
        let boot: [String: Any] = [
            "localStorage": snapshot.entries(in: .localStorage),
            "localforage": snapshot.entries(in: .localforage),
            "nwjsAPI": snapshot.entries(in: .nwjsAPI),
            "imported": snapshot.hasImportedLegacyStorage,
            "mzGameId": saveStore.mzGameID.map { $0 as Any } ?? NSNull()
        ]

        return #"""
        (() => {
          const boot = \#(Self.jsonLiteral(boot));
          const bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\#(HTMLRuntimeBridge.bridgeHandlerName);
          const post = (message) => { try { bridge && bridge.postMessage(message); } catch (_) {} };
          const nativeSetTimeout = window.setTimeout.bind(window);
          const stores = {
            localStorage: new Map(Object.entries(boot.localStorage)),
            localforage: new Map(Object.entries(boot.localforage)),
            nwjsAPI: new Map(Object.entries(boot.nwjsAPI))
          };
          const write = (namespace, key, value) => {
            stores[namespace].set(key, value);
            post({ type: "storageSet", namespace, key, value });
          };
          const erase = (namespace, key) => {
            if (stores[namespace].delete(key)) post({ type: "storageRemove", namespace, key });
          };
          const eraseAll = (namespace) => {
            if (stores[namespace].size === 0) return;
            stores[namespace].clear();
            post({ type: "storageClear", namespace });
          };
          const adopt = (namespace, entries) => {
            Object.keys(entries).forEach((key) => {
              if (!stores[namespace].has(key)) stores[namespace].set(key, entries[key]);
            });
          };

          let sharedLocalStorage = null;
          try { sharedLocalStorage = window.localStorage; } catch (_) {}

          // localStorage: MV's saves and many plugins' settings.
          const local = stores.localStorage;
          const storageMethods = {
            getItem(key) { key = String(key); return local.has(key) ? local.get(key) : null; },
            setItem(key, value) { write("localStorage", String(key), String(value)); },
            removeItem(key) { erase("localStorage", String(key)); },
            clear() { eraseAll("localStorage"); },
            key(index) { const key = Array.from(local.keys())[Math.trunc(Number(index))]; return key === undefined ? null : key; },
            get length() { return local.size; }
          };
          if (typeof Storage === "function") Object.setPrototypeOf(storageMethods, Storage.prototype);
          const storage = new Proxy(storageMethods, {
            get(target, property, receiver) {
              if (typeof property !== "string" || property in target) return Reflect.get(target, property, receiver);
              return local.has(property) ? local.get(property) : undefined;
            },
            set(target, property, value, receiver) {
              if (typeof property !== "string") return Reflect.set(target, property, value, receiver);
              target.setItem(property, value);
              return true;
            },
            has(target, property) {
              return (typeof property === "string" && local.has(property)) || property in target;
            },
            deleteProperty(target, property) {
              if (typeof property !== "string") return Reflect.deleteProperty(target, property);
              target.removeItem(property);
              return true;
            },
            ownKeys() { return Array.from(local.keys()); },
            getOwnPropertyDescriptor(target, property) {
              if (typeof property !== "string" || !local.has(property)) return undefined;
              return { value: local.get(property), writable: true, enumerable: true, configurable: true };
            }
          });
          try {
            Object.defineProperty(window, "localStorage", { configurable: true, enumerable: true, get: () => storage });
          } catch (error) {
            console.error("FGplay: no se pudo aislar localStorage", error);
          }

          // The first time, copy in what the shared storage holds. MV keys
          // carry no game id, so all of them come (MV itself hides other
          // games' slots); MZ keys carry $dataSystem.advanced.gameId, so
          // other MZ games' saves stay out.
          const tagged = "__fgplay_lf__:";
          const isBinary = (value) => (typeof Blob === "function" && value instanceof Blob) ||
            value instanceof ArrayBuffer || ArrayBuffer.isView(value);
          const readSharedForage = () => new Promise((resolve) => {
            let settled = false;
            const finish = (entries) => { if (!settled) { settled = true; resolve(entries); } };
            nativeSetTimeout(() => finish(null), 5000);
            let missing = false;
            try {
              if (!window.indexedDB) { finish({}); return; }
              const request = indexedDB.open("localforage");
              request.onupgradeneeded = (event) => { missing = true; event.target.transaction.abort(); };
              request.onerror = (event) => { event.preventDefault(); finish(missing ? {} : null); };
              request.onsuccess = () => {
                const db = request.result;
                if (!db.objectStoreNames.contains("keyvaluepairs")) { db.close(); finish({}); return; }
                const entries = {};
                const transaction = db.transaction("keyvaluepairs", "readonly");
                const cursor = transaction.objectStore("keyvaluepairs").openCursor();
                cursor.onsuccess = () => {
                  if (!cursor.result) return;
                  entries[String(cursor.result.key)] = cursor.result.value;
                  cursor.result.continue();
                };
                transaction.oncomplete = () => { db.close(); finish(entries); };
                transaction.onerror = transaction.onabort = () => { db.close(); finish(null); };
              };
            } catch (_) {
              finish(null);
            }
          });
          const legacyImported = boot.imported ? Promise.resolve() : (() => {
            let complete = true;
            const fromLocalStorage = {};
            try {
              for (let index = 0; sharedLocalStorage && index < sharedLocalStorage.length; index += 1) {
                const key = sharedLocalStorage.key(index);
                if (key !== null) fromLocalStorage[key] = sharedLocalStorage.getItem(key);
              }
            } catch (_) {
              complete = false;
            }
            adopt("localStorage", fromLocalStorage);
            post({ type: "storageImport", namespace: "localStorage", entries: fromLocalStorage, complete: false });
            return readSharedForage().then((shared) => {
              const ownPrefix = boot.mzGameId === null ? null : `rmmzsave.${boot.mzGameId}.`;
              const entries = {};
              Object.keys(shared || {}).forEach((key) => {
                if (ownPrefix && key.startsWith("rmmzsave.") && !key.startsWith(ownPrefix)) return;
                const value = shared[key];
                if (typeof value === "string") {
                  entries[key] = value;
                } else if (!isBinary(value)) {
                  try { entries[key] = tagged + JSON.stringify(value === undefined ? null : value); } catch (_) {}
                }
              });
              adopt("localforage", entries);
              post({ type: "storageImport", namespace: "localforage", entries, complete: complete && shared !== null });
            });
          })();

          // localforage: MZ's saves. The library rewrites its methods once
          // its driver is ready, so ours are accessors that ignore that.
          const forage = stores.localforage;
          // A failed copy is retried next launch; it must not block saving.
          let queue = legacyImported.catch((error) => console.error("FGplay: partidas anteriores no copiadas", error));
          const enqueue = (operation) => {
            const result = queue.then(operation);
            queue = result.catch(() => {});
            return result;
          };
          const withCallback = (promise, callback) => {
            if (typeof callback === "function") promise.then((value) => callback(null, value), (error) => callback(error));
            return promise;
          };
          const serializerOf = (instance) => Promise.resolve(
            typeof instance.getSerializer === "function" ? instance.getSerializer() : null
          ).catch(() => null);
          const encode = (instance, value) => {
            if (typeof value === "string") return Promise.resolve(value);
            if (value === undefined) value = null;
            return serializerOf(instance).then((serializer) => new Promise((resolve, reject) => {
              if (!serializer) { resolve(tagged + JSON.stringify(value)); return; }
              serializer.serialize(value, (result, error) => error ? reject(error) : resolve(tagged + result));
            }));
          };
          const decode = (instance, stored) => {
            if (typeof stored !== "string" || !stored.startsWith(tagged)) return Promise.resolve(stored);
            const text = stored.substring(tagged.length);
            return serializerOf(instance).then((serializer) => serializer ? serializer.deserialize(text) : JSON.parse(text));
          };
          const patchForage = (instance) => {
            if (!instance || typeof instance !== "object" || instance.__fgplayStorage) return instance;
            const methods = {
              getItem: (key, callback) => withCallback(enqueue(() => {
                key = String(key);
                return decode(instance, forage.has(key) ? forage.get(key) : null);
              }), callback),
              setItem: (key, value, callback) => withCallback(enqueue(() => encode(instance, value).then((stored) => {
                write("localforage", String(key), stored);
                return value === undefined ? null : value;
              })), callback),
              removeItem: (key, callback) => withCallback(enqueue(() => { erase("localforage", String(key)); }), callback),
              clear: (callback) => withCallback(enqueue(() => { eraseAll("localforage"); }), callback),
              length: (callback) => withCallback(enqueue(() => forage.size), callback),
              key: (index, callback) => withCallback(enqueue(() => {
                const key = Array.from(forage.keys())[index];
                return key === undefined ? null : key;
              }), callback),
              keys: (callback) => withCallback(enqueue(() => Array.from(forage.keys())), callback),
              iterate: (iterator, callback) => withCallback(enqueue(() => {
                const entries = Array.from(forage.entries());
                const next = (index) => {
                  if (index >= entries.length) return undefined;
                  return decode(instance, entries[index][1]).then((value) => {
                    const result = iterator(value, entries[index][0], index + 1);
                    return result !== undefined ? result : next(index + 1);
                  });
                };
                return next(0);
              }), callback)
            };
            Object.keys(methods).forEach((name) => {
              Object.defineProperty(instance, name, { configurable: true, enumerable: true, get: () => methods[name], set: () => {} });
            });
            Object.defineProperty(instance, "__fgplayStorage", { value: true });
            return instance;
          };
          let forageInstance;
          Object.defineProperty(window, "localforage", {
            configurable: true,
            enumerable: true,
            get: () => forageInstance,
            set: (value) => { forageInstance = patchForage(value); }
          });

          // FGplay's own file API.
          const files = stores.nwjsAPI;
          window.NWJSApi = {
            execDir: () => \#(Self.jsonLiteral(request.resolvedRootURL.path)),
            saveFile: (key, value) => write("nwjsAPI", String(key), String(value)),
            getFile: (key) => files.has(String(key)) ? files.get(String(key)) : null,
            removeFile: (key) => erase("nwjsAPI", String(key)),
            shouldDownscaleBitmaps: () => \#(request.runtimeProfile.useDownscale ? "true" : "false"),
            isWebGL: () => true,
            useHTTPServer: () => \#(request.runtimeProfile.useHTTPServer ? "true" : "false"),
            usesLocalSaves: () => true
          };
        })();
        """#
    }

    /// Pause, timing, controller input, settings shortcut and metrics. Kept
    /// as a raw string: a backslash written for JavaScript stays one (an
    /// escaped `"\\"` here once broke the whole script).
    private func bridgeSource() -> String {
        #"""
        (() => {
          const __bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\#(HTMLRuntimeBridge.bridgeHandlerName);
          const __consoleBridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\#(HTMLRuntimeBridge.consoleHandlerName);
          const __nativeRAF = window.requestAnimationFrame.bind(window);
          const __nativeCancelRAF = window.cancelAnimationFrame.bind(window);
          const __nativeSetTimeout = window.setTimeout.bind(window);
          const __nativeClearTimeout = window.clearTimeout.bind(window);
          const __nativeSetInterval = window.setInterval.bind(window);
          const __runtime = {
            paused: false,
            shuttingDown: false,
            config: { mode: "fit", aspect: "original", logicalWidth: 816, logicalHeight: 624, metricsEnabled: false, metricsInterval: 1 },
            frames: new Map(),
            pendingRAF: new Map(),
            timeouts: new Map(),
            nextRAF: 1,
            controllerState: {},
            frameCount: 0,
            lastFrameTimestamp: -1,
            metricStartedAt: performance.now(),
            mediaToResume: new Set(),

            configure(next) {
              this.config = Object.assign({}, this.config, next || {});
              this.applyPresentation();
            },

            applyPresentation() {
              const canvas = document.querySelector("canvas");
              if (!canvas) {
                __nativeSetTimeout(() => this.applyPresentation(), 50);
                return;
              }
              const viewportWidth = Math.max(document.documentElement.clientWidth, 1);
              const viewportHeight = Math.max(document.documentElement.clientHeight, 1);
              const logicalWidth = Number(canvas.width || this.config.logicalWidth || 816);
              const logicalHeight = Number(canvas.height || this.config.logicalHeight || 624);
              const scaleX = viewportWidth / logicalWidth;
              const scaleY = viewportHeight / logicalHeight;
              const scale = this.config.mode === "fill" ? Math.max(scaleX, scaleY) : Math.min(scaleX, scaleY);
              canvas.style.position = "fixed";
              canvas.style.width = `${logicalWidth * scale}px`;
              canvas.style.height = `${logicalHeight * scale}px`;
              canvas.style.left = `${(viewportWidth - logicalWidth * scale) / 2}px`;
              canvas.style.top = `${(viewportHeight - logicalHeight * scale) / 2}px`;
              canvas.style.margin = "0";
              document.documentElement.style.overflow = "hidden";
              document.body.style.overflow = "hidden";
              document.body.style.background = "black";
            },

            pause() {
              if (this.paused) return;
              this.paused = true;
              try { window.Input && Input.clear && Input.clear(); } catch (_) {}
              try { window.TouchInput && TouchInput.clear && TouchInput.clear(); } catch (_) {}
              try { window.WebAudio && WebAudio._context && WebAudio._context.suspend(); } catch (_) {}
              document.querySelectorAll("audio,video").forEach((media) => {
                if (!media.paused) { this.mediaToResume.add(media); media.pause(); }
              });
            },

            resume() {
              if (!this.paused || this.shuttingDown) return;
              this.paused = false;
              try { window.WebAudio && WebAudio._context && WebAudio._context.resume(); } catch (_) {}
              this.mediaToResume.forEach((media) => { try { media.play(); } catch (_) {} });
              this.mediaToResume.clear();
              try {
                if (window.SceneManager) {
                  SceneManager._currentTime = performance.now();
                  SceneManager._deltaTime = 1 / 60;
                }
              } catch (_) {}
              const queued = Array.from(this.pendingRAF);
              this.pendingRAF.clear();
              queued.forEach(([id, callback]) => this.scheduleFrame(id, callback));
            },

            shutdown() {
              this.shuttingDown = true;
              this.pause();
              try { window.AudioManager && AudioManager.stopAll && AudioManager.stopAll(); } catch (_) {}
            },

            // A frame that arrives while paused is held, under the same id,
            // until resume(), so the game loop stops where it was.
            scheduleFrame(id, callback) {
              this.frames.set(id, __nativeRAF((timestamp) => {
                this.frames.delete(id);
                if (this.shuttingDown) return;
                if (this.paused) {
                  this.pendingRAF.set(id, callback);
                  return;
                }
                this.onFrame(timestamp);
                callback(timestamp);
              }));
            },

            applyController(next) {
              if (this.paused || this.shuttingDown) return;
              const keyCodes = { up: 38, down: 40, left: 37, right: 39, ok: 90, escape: 88, menu: 27, shift: 16, pageup: 33, pagedown: 34 };
              const directCodes = {
                enter: ["Enter", "Enter", 13], escape: ["Escape", "Escape", 27], space: [" ", "Space", 32],
                tab: ["Tab", "Tab", 9], backspace: ["Backspace", "Backspace", 8], delete: ["Delete", "Delete", 46],
                insert: ["Insert", "Insert", 45], home: ["Home", "Home", 36], end: ["End", "End", 35],
                pageUp: ["PageUp", "PageUp", 33], pageDown: ["PageDown", "PageDown", 34],
                capsLock: ["CapsLock", "CapsLock", 20],
                up: ["ArrowUp", "ArrowUp", 38], down: ["ArrowDown", "ArrowDown", 40],
                left: ["ArrowLeft", "ArrowLeft", 37], right: ["ArrowRight", "ArrowRight", 39],
                leftShift: ["Shift", "ShiftLeft", 16], rightShift: ["Shift", "ShiftRight", 16],
                leftControl: ["Control", "ControlLeft", 17], rightControl: ["Control", "ControlRight", 17],
                leftAlt: ["Alt", "AltLeft", 18], rightAlt: ["Alt", "AltRight", 18],
                grave: ["`", "Backquote", 192], minus: ["-", "Minus", 189], equal: ["=", "Equal", 187],
                leftBracket: ["[", "BracketLeft", 219], rightBracket: ["]", "BracketRight", 221],
                backslash: ["\\", "Backslash", 220], semicolon: [";", "Semicolon", 186],
                apostrophe: ["'", "Quote", 222], comma: [",", "Comma", 188],
                period: [".", "Period", 190], slash: ["/", "Slash", 191],
                numpadDivide: ["/", "NumpadDivide", 111], numpadMultiply: ["*", "NumpadMultiply", 106],
                numpadMinus: ["-", "NumpadSubtract", 109], numpadPlus: ["+", "NumpadAdd", 107],
                numpadEnter: ["Enter", "NumpadEnter", 13], numpadPeriod: [".", "NumpadDecimal", 110]
              };
              const names = new Set([...Object.keys(this.controllerState), ...Object.keys(next || {})]);
              names.forEach((name) => {
                const wasPressed = !!this.controllerState[name];
                const isPressed = !!(next && next[name]);
                const isDirect = name.startsWith("key:");
                if (!isDirect) {
                  try {
                    if (window.Input && Input._currentState) Input._currentState[name] = isPressed;
                  } catch (_) {}
                }
                if (wasPressed !== isPressed && (keyCodes[name] || isDirect)) {
                  const raw = isDirect ? name.substring(4) : name;
                  let descriptor = directCodes[raw];
                  if (!descriptor && /^[a-z]$/.test(raw)) descriptor = [raw, `Key${raw.toUpperCase()}`, raw.toUpperCase().charCodeAt(0)];
                  if (!descriptor && /^digit[0-9]$/.test(raw)) {
                    const digit = raw.substring(5); descriptor = [digit, `Digit${digit}`, digit.charCodeAt(0)];
                  }
                  if (!descriptor && /^f([1-9]|1[0-2])$/.test(raw)) {
                    const number = Number(raw.substring(1)); descriptor = [`F${number}`, `F${number}`, 111 + number];
                  }
                  if (!descriptor && /^numpad[0-9]$/.test(raw)) {
                    const digit = raw.substring(6); descriptor = [digit, `Numpad${digit}`, 96 + Number(digit)];
                  }
                  const keyCode = isDirect ? (descriptor ? descriptor[2] : 0) : keyCodes[name];
                  const event = new KeyboardEvent(isPressed ? "keydown" : "keyup", {
                    key: descriptor ? descriptor[0] : "", code: descriptor ? descriptor[1] : "",
                    keyCode, which: keyCode, bubbles: true
                  });
                  document.dispatchEvent(event);
                }
              });
              this.controllerState = Object.assign({}, next || {});
            },

            // Every animation-frame callback of one frame gets the same
            // timestamp; count the frame once, however many loops a game runs.
            onFrame(timestamp) {
              if (!this.config.metricsEnabled || timestamp === this.lastFrameTimestamp) return;
              this.lastFrameTimestamp = timestamp;
              this.frameCount += 1;
              const elapsed = timestamp - this.metricStartedAt;
              if (elapsed >= Math.max(250, Number(this.config.metricsInterval || 1) * 1000)) {
                const fps = this.frameCount * 1000 / elapsed;
                const canvas = document.querySelector("canvas");
                __bridge && __bridge.postMessage({
                  type: "metrics",
                  fps,
                  frameTime: fps > 0 ? 1000 / fps : 0,
                  width: canvas ? canvas.width : 0,
                  height: canvas ? canvas.height : 0,
                  renderer: (() => {
                    try {
                      const gl = canvas && (canvas.getContext("webgl2") || canvas.getContext("webgl"));
                      return gl ? String(gl.getParameter(gl.RENDERER)) : "Canvas 2D";
                    } catch (_) { return "WebKit"; }
                  })()
                });
                this.frameCount = 0;
                this.metricStartedAt = timestamp;
              }
            }
          };
          window.__RPGMR_RUNTIME = __runtime;

          window.requestAnimationFrame = (callback) => {
            const id = __runtime.nextRAF++;
            __runtime.scheduleFrame(id, callback);
            return id;
          };
          window.cancelAnimationFrame = (id) => {
            __runtime.pendingRAF.delete(id);
            const nativeID = __runtime.frames.get(id);
            if (nativeID === undefined) return;
            __runtime.frames.delete(id);
            __nativeCancelRAF(nativeID);
          };
          // While paused a timeout waits; it keeps its id, so clearTimeout
          // still reaches it.
          window.setTimeout = function(callback, delay, ...args) {
            if (typeof callback !== "function") return __nativeSetTimeout(callback, delay, ...args);
            const id = __nativeSetTimeout(function fire() {
              if (__runtime.shuttingDown) { __runtime.timeouts.delete(id); return; }
              if (__runtime.paused) { __runtime.timeouts.set(id, __nativeSetTimeout(fire, 16)); return; }
              __runtime.timeouts.delete(id);
              callback.apply(window, args);
            }, delay);
            __runtime.timeouts.set(id, id);
            return id;
          };
          window.clearTimeout = (id) => {
            const nativeID = __runtime.timeouts.get(id);
            __runtime.timeouts.delete(id);
            __nativeClearTimeout(nativeID === undefined ? id : nativeID);
          };
          window.setInterval = function(callback, delay, ...args) {
            if (typeof callback !== "function") return __nativeSetInterval(callback, delay, ...args);
            return __nativeSetInterval(() => {
              if (!__runtime.paused && !__runtime.shuttingDown) callback.apply(window, args);
            }, delay);
          };

          const __hookConsole = (level) => {
            const original = console[level].bind(console);
            console[level] = (...args) => {
              try {
                __consoleBridge && __consoleBridge.postMessage({ level, args: args.map((arg) => String(arg)) });
              } catch (_) {}
              original(...args);
            };
          };

          ["warn", "error"].forEach(__hookConsole);

          window.addEventListener("keydown", (event) => {
            if (event.key === "F1" || (event.metaKey && event.key === ",")) {
              event.preventDefault();
              event.stopImmediatePropagation();
              __bridge && __bridge.postMessage({ type: "openSettings" });
            }
          }, true);
          window.addEventListener("resize", () => __runtime.applyPresentation());
          document.addEventListener("DOMContentLoaded", () => __runtime.applyPresentation(), { once: true });
        })();
        """#
    }

    func runtimeAdapterSourceForTesting() -> String {
        bridgeSource()
    }

    private static func jsonLiteral(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else {
            return "null"
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Lets a game quit by itself: SceneManager.terminate calls window.close()
    /// in MV, and nw.App.quit() in MZ when the page has an `nw` (the adapter
    /// defines none; a plugin might). A script of its own, run after the
    /// adapter, so a failure there cannot take the way out with it.
    static let exitBridgeSource = """
    (() => {
      const bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(HTMLRuntimeBridge.bridgeHandlerName);
      const requestExit = () => { bridge && bridge.postMessage({ type: "exit" }); };
      window.close = requestExit;
      if (window.nw) {
        window.nw.App = window.nw.App || (window.nw.gui && window.nw.gui.App) || {};
        window.nw.App.quit = requestExit;
      }
    })();
    """
}

extension HTMLRuntimeViewModel: WKNavigationDelegate, WKScriptMessageHandler {
    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == HTMLRuntimeBridge.consoleHandlerName,
           let body = message.body as? [String: Any],
           let level = body["level"] as? String,
           let args = body["args"] as? [String] {
            appendOverlayMessage("[\(level)] \(args.joined(separator: " "))")
            return
        }

        guard message.name == HTMLRuntimeBridge.bridgeHandlerName,
              let body = message.body as? [String: Any],
              let type = body["type"] as? String
        else {
            return
        }

        switch type {
        case "storageSet", "storageRemove", "storageClear", "storageImport":
            handleStorageMessage(type: type, body: body)
        case "openSettings":
            openSettings()
        case "exit":
            onExitRequested?()
        case "metrics":
            let sample = metricsSampler.sample()
            performance.framesPerSecond = body["fps"] as? Double ?? 0
            performance.frameTimeMilliseconds = body["frameTime"] as? Double ?? 0
            performance.residentMemoryBytes = sample.residentBytes
            performance.peakMemoryBytes = max(performance.peakMemoryBytes, sample.residentBytes)
            performance.cpuPercent = sample.cpuPercent
            let width = body["width"] as? Int ?? 0
            let height = body["height"] as? Int ?? 0
            performance.resolution = "\(width)×\(height)"
            performance.renderer = body["renderer"] as? String ?? "WebKit"
        default:
            break
        }
    }

    /// Writes what the page's storage changed; a failure is shown, never
    /// swallowed, because the game believes it saved.
    private func handleStorageMessage(type: String, body: [String: Any]) {
        guard let namespace = (body["namespace"] as? String).flatMap(HTMLSaveStore.Namespace.init(rawValue:)) else {
            return
        }
        let key = body["key"] as? String
        do {
            switch type {
            case "storageSet":
                guard let key, let value = body["value"] as? String else { return }
                try saveStore.setValue(value, forKey: key, in: namespace)
            case "storageRemove":
                guard let key else { return }
                try saveStore.removeValue(forKey: key, in: namespace)
            case "storageClear":
                try saveStore.removeAll(in: namespace)
            default:
                let entries = (body["entries"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
                let imported = try saveStore.importLegacy(entries, into: namespace)
                if body["complete"] as? Bool == true {
                    try saveStore.markLegacyImportComplete()
                }
                guard !imported.isEmpty else { return }
                appendOverlayMessage("Partidas anteriores recuperadas para este juego: \(imported.count).")
            }
            noteSaveWrite()
        } catch {
            appendOverlayMessage("No se pudo guardar la partida: \(error.localizedDescription)")
        }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        appendOverlayMessage("HTML runtime: \(request.gameTitle) cargado.")
        applyExperienceToWebRuntime()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        appendOverlayMessage("Error de navegación: \(error.localizedDescription)")
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        appendOverlayMessage("Error inicial: \(error.localizedDescription)")
    }
}

enum HTMLRuntimeBridge {
    static let bridgeHandlerName = "rpgRunnerNWJSBridge"
    static let consoleHandlerName = "rpgRunnerConsole"
}

private struct HTMLInGameSettingsView: View {
    @ObservedObject var model: HTMLRuntimeViewModel

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                Form {
                    Picker("Encuadre", selection: $model.experience.presentation.mode) {
                        Text("Ajustar").tag(GamePresentationMode.fit)
                        Text("Rellenar").tag(GamePresentationMode.fill)
                    }
                    .pickerStyle(.segmented)
                    Picker("Proporción", selection: $model.experience.presentation.aspect) {
                        Text("Original").tag(GamePresentationAspect.original)
                        Text("4:3").tag(GamePresentationAspect.fourThree)
                        Text("16:9").tag(GamePresentationAspect.sixteenNine)
                    }
                    .pickerStyle(.segmented)
                    Picker("Escala", selection: $model.experience.presentation.scale) {
                        Text("Auto").tag(GamePresentationScale.automatic)
                        Text("1×").tag(GamePresentationScale.one)
                        Text("2×").tag(GamePresentationScale.two)
                        Text("3×").tag(GamePresentationScale.three)
                        Text("4×").tag(GamePresentationScale.four)
                    }
                    Toggle("Pantalla completa", isOn: $model.experience.presentation.isFullScreen)
                    Text("El cambio se aplica en vivo al cerrar el panel; el framebuffer mantiene siempre su proporción.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
                .tabItem { Label("Pantalla", systemImage: "rectangle.on.rectangle") }

                HTMLControllerSettingsView(model: model, bridge: model.controllerBridge)
                    .tabItem { Label("Mando", systemImage: "gamecontroller") }

                Form {
                    Toggle("Mostrar HUD", isOn: $model.experience.performanceHUD.isEnabled)
                    Picker("Detalle", selection: $model.experience.performanceHUD.mode) {
                        Text("Compacto").tag(PerformanceHUDMode.compact)
                        Text("Detallado").tag(PerformanceHUDMode.detailed)
                    }
                    Picker("Posición", selection: $model.experience.performanceHUD.position) {
                        Text("Arriba izquierda").tag(PerformanceHUDPosition.topLeading)
                        Text("Arriba derecha").tag(PerformanceHUDPosition.topTrailing)
                        Text("Abajo izquierda").tag(PerformanceHUDPosition.bottomLeading)
                        Text("Abajo derecha").tag(PerformanceHUDPosition.bottomTrailing)
                    }
                    HStack {
                        Text("Opacidad")
                        Slider(value: $model.experience.performanceHUD.opacity, in: 0.2...1)
                    }
                    Picker("Intervalo", selection: $model.experience.performanceHUD.interval) {
                        Text("0,5 s").tag(PerformanceHUDInterval.halfSecond)
                        Text("1 s").tag(PerformanceHUDInterval.oneSecond)
                        Text("2 s").tag(PerformanceHUDInterval.twoSeconds)
                    }
                    Button("Copiar diagnóstico") { model.copyDiagnostic() }
                }
                .formStyle(.grouped)
                .tabItem { Label("HUD", systemImage: "gauge.with.dots.needle.67percent") }

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Button("Crear copia manual") { Task { await model.createManualBackup() } }
                            .buttonStyle(.borderedProminent)
                        Spacer()
                        Text("\(model.backups.count) copias").foregroundStyle(.secondary)
                    }
                    List(model.backups) { backup in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(backup.displayName)
                                Text("\(backup.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(ByteCountFormatter.string(fromByteCount: backup.manifest.totalByteCount, countStyle: .file))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "checkmark.shield.fill").foregroundStyle(.green)
                        }
                    }
                    Text("Para restaurar, exportar, importar o borrar una copia, cierra primero el juego y usa el mismo centro desde la biblioteca.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .tabItem { Label("Copias", systemImage: "externaldrive.badge.timemachine") }

                Form {
                    LabeledContent("Juego", value: model.request.gameTitle)
                    LabeledContent("Motor", value: model.request.engine.displayName)
                    LabeledContent("Runtime", value: "WebKit / JavaScript")
                    LabeledContent("Resolución", value: model.performance.resolution)
                    LabeledContent("Renderer", value: model.performance.renderer)
                    LabeledContent("Mando", value: model.performance.activeController ?? "Teclado")
                    Button("Copiar diagnóstico normalizado") { model.copyDiagnostic() }
                }
                .formStyle(.grouped)
                .tabItem { Label("Juego", systemImage: "info.circle") }
            }
            Divider()
            HStack {
                if let message = model.settingsMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cerrar y reanudar") { model.closeSettings() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(12)
        }
        .interactiveDismissDisabled()
    }
}

private struct HTMLControllerSettingsView: View {
    @ObservedObject var model: HTMLRuntimeViewModel
    @ObservedObject var bridge: HTMLControllerBridge
    @State private var capturing: ControllerBindingTarget?
    @State private var keyQuery = ""

    var body: some View {
        Form {
            Picker("Mando activo", selection: Binding(
                get: { model.controllerProfile.selectedDeviceGUID },
                set: { model.selectController(profileGUID: $0) }
            )) {
                Text("Ninguno · teclado").tag(String?.none)
                ForEach(bridge.devices) { device in
                    Text(device.name).tag(Optional(device.profileGUID))
                }
            }
            if let last = bridge.lastInputDescription {
                LabeledContent("Probador en vivo", value: last)
            }
            Section("Asignación") {
                ForEach(GameInputAction.actions(for: model.request.engine)) { action in
                    HStack {
                        Text(action.htmlDisplayName)
                        Spacer()
                        Text(bindingLabel(action)).foregroundStyle(.secondary)
                        let target = ControllerBindingTarget.action(action)
                        Button(capturing == target ? "Pulsa…" : "Asignar") {
                            capturing = target
                            bridge.captureNextInput { source in
                                model.assignControllerSource(source, to: target)
                                capturing = nil
                            }
                        }
                        .disabled(model.controllerProfile.selectedDeviceGUID == nil)
                    }
                }
            }
            Section("Teclas directas") {
                TextField("Buscar S, Shift, F1, Tab…", text: $keyQuery)
                ForEach(filteredKeyboardKeys) { key in
                    let target = ControllerBindingTarget.key(key)
                    HStack {
                        Text(key.displayName)
                        Spacer()
                        Text(bindingLabel(target)).foregroundStyle(.secondary)
                        Button(capturing == target ? "Pulsa…" : "Asignar") {
                            capturing = target
                            bridge.captureNextInput { source in
                                model.assignControllerSource(source, to: target)
                                capturing = nil
                            }
                        }
                        .disabled(model.controllerProfile.selectedDeviceGUID == nil)
                    }
                }
            }
            let missing = model.controllerProfile.missingEssentialActions(
                for: model.request.engine,
                deviceGUID: model.controllerProfile.selectedDeviceGUID
            )
            if !missing.isEmpty {
                Text("Acciones esenciales sin asignar: \(missing.map(\.htmlDisplayName).sorted().joined(separator: ", "))")
                    .foregroundStyle(.orange)
            }
            Text("Start+Select durante un segundo abre este panel y se consume antes de llegar al juego. El teclado permanece activo.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private func bindingLabel(_ action: GameInputAction) -> String {
        bindingLabel(.action(action))
    }

    private func bindingLabel(_ target: ControllerBindingTarget) -> String {
        let sources = model.controllerProfile.sources(
            for: target,
            deviceGUID: model.controllerProfile.selectedDeviceGUID
        )
        return sources.isEmpty ? "Sin asignar" : sources.map { source in
            switch source {
            case let .button(index): "B\(index)"
            case let .axis(index, direction, _, _, _): "E\(index)\(direction == .negative ? "−" : "+")"
            case let .hat(index, direction): "D\(index)\(direction == .negative ? "−" : "+")"
            }
        }.joined(separator: ", ")
    }

    private var filteredKeyboardKeys: [GameKeyboardKey] {
        let query = keyQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else {
            return [.s, .d, .leftShift, .a, .z, .q, .w, .tab, .m, .f1, .f2, .f3, .f4,
                    .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12]
        }
        return GameKeyboardKey.allCases.filter {
            $0.rawValue.lowercased().contains(query) || $0.displayName.lowercased().contains(query)
        }
    }
}

private extension GameInputAction {
    var htmlDisplayName: String {
        switch self {
        case .up: "Arriba"
        case .down: "Abajo"
        case .left: "Izquierda"
        case .right: "Derecha"
        case .accept: "Aceptar"
        case .cancel: "Cancelar"
        case .menu: "Menú"
        case .shift: "Shift"
        case .pageUp: "Página anterior"
        case .pageDown: "Página siguiente"
        default: rawValue
        }
    }
}

private extension PerformanceHUDPreferences {
    var alignment: Alignment {
        switch position {
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        }
    }
}

private struct ProcessMetricsSampler {
    private var lastWallTime = ProcessInfo.processInfo.systemUptime
    private var lastCPUTime = Self.cpuTime()

    mutating func sample() -> (residentBytes: Int64, cpuPercent: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        let cpu = Self.cpuTime()
        let wallDelta = max(now - lastWallTime, 0.000_001)
        let cpuDelta = max(cpu - lastCPUTime, 0)
        lastWallTime = now
        lastCPUTime = cpu
        return (Self.residentMemory(), cpuDelta / wallDelta * 100)
    }

    private static func cpuTime() -> Double {
#if os(macOS)
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
        return user + system
#else
        return 0
#endif
    }

    private static func residentMemory() -> Int64 {
#if os(macOS)
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.resident_size) : 0
#else
        return 0
#endif
    }
}

final class LocalGameSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "runner-file"

    private let rootURL: URL

    init(rootURL: URL) {
        self.rootURL = rootURL
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(NSError(domain: "LocalGameSchemeHandler", code: 1))
            return
        }

        let relativePath = String(url.path.dropFirst())
        let fileURL = rootURL.appendingPathComponent(relativePath)

        do {
            let data = try Data(contentsOf: fileURL)
            let mimeType = fileURL.mimeType
            let response = URLResponse(
                url: url,
                mimeType: mimeType,
                expectedContentLength: data.count,
                textEncodingName: "utf-8"
            )
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } catch {
            urlSchemeTask.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
    }
}

private extension URL {
    var mimeType: String {
        switch pathExtension.lowercased() {
        case "html":
            "text/html"
        case "js":
            "application/javascript"
        case "json":
            "application/json"
        case "css":
            "text/css"
        case "png":
            "image/png"
        case "jpg", "jpeg":
            "image/jpeg"
        case "ogg":
            "audio/ogg"
        case "m4a":
            "audio/mp4"
        case "webm":
            "video/webm"
        default:
            "application/octet-stream"
        }
    }
}
