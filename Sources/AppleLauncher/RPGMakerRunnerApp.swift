import CompatibilityKit
import HTMLRuntimeKit
import PlayerCore
import RGSSRuntimeKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct RPGMakerRunnerApp: App {
    @StateObject private var model = LibraryViewModel()
    @StateObject private var appearance = AppAppearancePreferencesStore()
    @StateObject private var performance = AppPerformancePreferencesStore()
#if os(macOS)
    @StateObject private var commandCenter = MacLibraryCommandCenter()
#endif
#if os(macOS)
    @NSApplicationDelegateAdaptor(RPGMakerRunnerApplicationDelegate.self) private var applicationDelegate
#endif

    init() {
        GameExecutableTitle.install()
#if os(macOS)
        TestRuntimeNoiseFilter.installIfNeeded()
#endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 960, minHeight: 600)
                .fgAppearance(appearance.preferences)
                .environmentObject(model)
                .environmentObject(appearance)
                .environmentObject(performance)
                .environmentObject(commandCenter)
                .preferredColorScheme(appearance.preferences.colorScheme)
                .tint(appearance.preferences.resolvedAccent.color)
                .onChange(of: appearance.preferences.logo, initial: true) { _, logo in
#if os(macOS)
                    // `nil` puts back the icon of the app itself.
                    NSApp.applicationIconImage = logo.dockIconName.flatMap { NSImage(named: $0) }
#endif
                }
                .onAppear {
#if os(macOS)
                    applicationDelegate.attach(model: model)
#endif
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    model.saveUpkeep.catchUp()
                }
                .task {
                    await Task.detached(priority: .utility) {
                        // Earlier builds kept the RTPs outside FGplay 2's folder.
                        if let paths = try? AppPaths() {
                            _ = try? paths.migrateRTPs(from: paths.legacyRTPRootURL)
                        }
                    }.value
                    await model.load()
                    await model.exportCertificationCampaignSeedIfRequested(
                        environment: ProcessInfo.processInfo.environment
                    )
                    await NativeXPDebugAutoLaunch.maybeLaunchIfRequested(model: model)
                    await NativeXPDebugAutoLaunch.maybeOpenSettingsIfRequested(model: model)
                }
        }
        .defaultSize(width: 1_360, height: 820)
        // The wooden sidebar and the sky reach the top of the window.
        .windowStyle(.hiddenTitleBar)
#if os(macOS)
        // A game opened from the Finder goes to the library already there;
        // without this, each one would open another window.
        .handlesExternalEvents(matching: [])
#endif
#if os(macOS)
        Window("Ajustes del juego", id: "game-experience") {
            Group {
            if let game = model.selectedGame {
                GameExperienceCenterView(
                    game: game,
                    initialSection: model.gameExperienceSection
                )
                    .id(game.id)
                    .environmentObject(appearance)
                    .environmentObject(performance)
                    .frame(minWidth: 720, minHeight: 560)
            } else {
                FGDialogBox {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Elige un juego").fgText(.body, bold: true).accessibilityAddTraits(.isHeader)
                        Text("Sus ajustes salen aquí.").fgText().foregroundStyle(FG.inkSoft)
                    }
                }
                .frame(maxWidth: 380)
                .padding(24)
                .frame(minWidth: 520, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity)
                .background { FGHouseBackdrop() }
                .preferredColorScheme(appearance.preferences.colorScheme)
            }
            }
            .fgAppearance(appearance.preferences)
            // macOS must not reopen this window on its own at launch: the
            // library, which loads the games, lives in the main window.
            .background(MacWindowReader { $0?.isRestorable = false })
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 780, height: 680)
        .handlesExternalEvents(matching: [])
        .environmentObject(model)
        .environmentObject(appearance)
        .environmentObject(performance)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("Salir de \(RPGMakerRunnerApplicationDelegate.applicationName)") {
                    applicationDelegate.quitClosingSheetGame()
                }
                .keyboardShortcut("q", modifiers: .command)
            }
            MacLibraryMenuCommands(center: commandCenter)
        }
#endif
    }
}

extension Notification.Name {
    static let rpgmrOpenGameSettings = Notification.Name("RPGMakerRunner.OpenGameSettings")
}

#if os(macOS)
@MainActor
private final class RPGMakerRunnerApplicationDelegate: NSObject, NSApplicationDelegate {
    private weak var model: LibraryViewModel?
    private var terminationCleanupInFlight = false
    private var terminationCleanupCompleted = false

    private var isQuittingFromSheet = false

    static var applicationName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? ProcessInfo.processInfo.processName
    }

    func attach(model: LibraryViewModel) {
        self.model = model
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Quit from the Dock, a log out or a script takes the same way as ⌘Q.
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleQuitEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEQuitApplication)
        )
    }

    /// Compressed games opened with FGplay from the Finder or dropped on its
    /// icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        IncomingGameFiles.shared.receive(urls.filter(GameArchiveFormat.isArchiveName))
        // With the library closed there is nowhere to ask: show it, as a click
        // on the Dock icon does. The event goes to this very process, because
        // the system could pick another copy of the app.
        DispatchQueue.main.async {
            let window = application.windows.first { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }
            if let window {
                if window.isMiniaturized { window.deminiaturize(nil) }
            } else {
                _ = try? NSAppleEventDescriptor(
                    eventClass: AEEventClass(kCoreEventClass),
                    eventID: AEEventID(kAEReopenApplication),
                    targetDescriptor: .currentProcess(),
                    returnID: AEReturnID(kAutoGenerateReturnID),
                    transactionID: AETransactionID(kAnyTransactionID)
                ).sendEvent(options: .noReply, timeout: 5)
            }
        }
    }

    @objc private func handleQuitEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        quitClosingSheetGame()
    }

    /// macOS refuses to quit while a sheet is open ("blocked by modal sheet")
    /// without asking the app, and MV/MZ and GameMaker 8 games have one while
    /// they play. The game is closed as its own button would, then the app quits.
    func quitClosingSheetGame() {
        guard let model, model.isPlayingInSheet else {
            NSApp.terminate(nil)
            return
        }
        guard !isQuittingFromSheet else { return }
        isQuittingFromSheet = true
        // Now, not when the panel notices that it is gone: the game may be writing a save.
        model.gameMakerPlayer?.stop()
        model.activeLaunch = nil
        Task { @MainActor [weak self] in
            // The sheet takes a moment to leave the window.
            for _ in 0..<40 where NSApp.windows.contains(where: { $0.isSheet && $0.isVisible }) {
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.isQuittingFromSheet = false
            // Not from inside this task: AppKit waits for the app's cleanup in a nested
            // run loop, and that cleanup is main-queue work this task would hold up.
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminationCleanupCompleted {
            return .terminateNow
        }
        guard !terminationCleanupInFlight, let model else {
            return terminationCleanupInFlight ? .terminateLater : .terminateNow
        }

        terminationCleanupInFlight = true
        Task { @MainActor [weak self, weak sender] in
            await model.prepareForApplicationTermination()
            guard let self else { return }
            self.terminationCleanupCompleted = true
            self.terminationCleanupInFlight = false
            sender?.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
#endif

@MainActor
enum NativeXPDebugAutoLaunch {
    static func maybeLaunchIfRequested(model: LibraryViewModel) async {
        let environment = ProcessInfo.processInfo.environment
        guard model.activeLaunch == nil else { return }

        let requestedGameID = environment["RPGMR_AUTOLAUNCH_GAME_ID"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let requestedTitleMatch = environment["RPGMR_AUTOLAUNCH_GAME_MATCH"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            (requestedGameID?.isEmpty == false) ||
            (requestedTitleMatch?.isEmpty == false)
        else {
            return
        }

        let delayMilliseconds = max(
            0,
            Int(environment["RPGMR_AUTOLAUNCH_DELAY_MS"] ?? "") ?? 250
        )
        if delayMilliseconds > 0 {
            try? await Task.sleep(for: .milliseconds(delayMilliseconds))
        } else {
            await Task.yield()
        }

        guard model.activeLaunch == nil else { return }

        let matchedGame = model.games.first { game in
            if let requestedGameID,
               let gameID = UUID(uuidString: requestedGameID),
               game.id == gameID {
                return true
            }

            if let requestedTitleMatch,
               !requestedTitleMatch.isEmpty,
               game.title.localizedCaseInsensitiveContains(requestedTitleMatch) {
                return true
            }

            return false
        }

        guard var launchGame = matchedGame else { return }
        let forceNativeXP = shouldForceNativeXP(environment: environment)
        if forceNativeXP,
           launchGame.runtimeKind == .rgss,
           launchGame.engine == .rgssXP {
            launchGame.runtimeBackend = .nativeXP
            launchGame.normalizationStatus = .pending
            launchGame.certificationState = .candidate
            launchGame.runtimeRecommendationReason = "Override temporal de debug: lanzamiento nativeXP sin modificar la biblioteca."
        }
        if model.selectedGameID != launchGame.id {
            model.selectedGameID = launchGame.id
        }
        model.launch(launchGame, persistOverrides: !forceNativeXP)
    }

    /// Test runs: `RPGMR_AUTOOPEN_GAME_SETTINGS=<section>` (display,
    /// controller, turbo…) with `RPGMR_AUTOOPEN_GAME_MATCH=<title>` opens that
    /// game's settings window on that tab.
    static func maybeOpenSettingsIfRequested(model: LibraryViewModel) async {
        let environment = ProcessInfo.processInfo.environment
        guard let rawSection = environment["RPGMR_AUTOOPEN_GAME_SETTINGS"],
              let section = LibraryViewModel.GameExperienceSection(rawValue: rawSection),
              let match = environment["RPGMR_AUTOOPEN_GAME_MATCH"], !match.isEmpty
        else {
            return
        }
        try? await Task.sleep(for: .seconds(2))
        guard let game = model.games.first(where: { $0.title.localizedCaseInsensitiveContains(match) }) else {
            return
        }
        model.selectedGameID = game.id
        NotificationCenter.default.post(name: .rpgmrOpenGameSettings, object: section.rawValue)
    }

    static func shouldForceNativeXP(environment: [String: String]) -> Bool {
        // Without the NativeXP lab the autolaunch always uses the game's own backend.
        return false
    }
}
