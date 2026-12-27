import Combine
import Foundation
import UIKit

/// Per-game orientation behavior used while the native game surface is active.
///
/// `preferLandscape` is intentionally the first case and the fail-closed
/// fallback. Existing installations therefore preserve the landscape behavior
/// they had before per-game orientation preferences existed.
public enum IOSGameOrientationPreference: String, Codable, CaseIterable, Sendable {
    case preferLandscape
    case preferPortrait
    case followDevice
}

/// Converts a persisted preference into the exact masks accepted by UIKit.
public enum IOSGameOrientationPolicy {
    public static let defaultPreference: IOSGameOrientationPreference = .preferLandscape

    public static func gameplayOrientations(
        for preference: IOSGameOrientationPreference,
        idiom: UIUserInterfaceIdiom
    ) -> UIInterfaceOrientationMask {
        switch preference {
        case .preferLandscape:
            return .landscape
        case .preferPortrait:
            return idiom == .pad
                ? [.portrait, .portraitUpsideDown]
                : .portrait
        case .followDevice:
            return libraryOrientations(idiom: idiom)
        }
    }

    public static func libraryOrientations(
        idiom: UIUserInterfaceIdiom
    ) -> UIInterfaceOrientationMask {
        idiom == .pad ? .all : .allButUpsideDown
    }

    /// The inner screen of a phone that opens is nearly square and is held,
    /// stood on a table or read like a book: the app follows every turn. The
    /// per-game preference belongs to the outer screen.
    public static let unfoldedOrientations: UIInterfaceOrientationMask = .all
}

/// Global, app-owned orientation preferences keyed by stable game UUID.
///
/// The store deliberately lives outside each imported game so replacing or
/// restoring game content cannot silently change its presentation preference.
/// Every publication uses an atomic replacement. Invalid or future-schema
/// content is copied aside for diagnostics and treated as an empty store.
public final class IOSGameOrientationPreferenceStore: @unchecked Sendable {
    public static let currentSchemaVersion = 1
    public static let shared = IOSGameOrientationPreferenceStore()

    private struct PersistedPreferences: Codable {
        let schemaVersion: Int
        var games: [String: IOSGameOrientationPreference]

        static let empty = PersistedPreferences(
            schemaVersion: IOSGameOrientationPreferenceStore.currentSchemaVersion,
            games: [:]
        )
    }

    private enum StoreValidationError: Error {
        case unsupportedSchema
        case invalidGameIdentifier
    }

    private static let fileAccessLock = NSLock()

    public let fileURL: URL
    private let fileManager: FileManager

    public init(
        fileURL: URL = IOSGameOrientationPreferenceStore.defaultFileURL(),
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    public func preference(for gameID: UUID) -> IOSGameOrientationPreference {
        Self.fileAccessLock.withLock {
            loadFailClosed().games[storageKey(for: gameID)]
                ?? IOSGameOrientationPolicy.defaultPreference
        }
    }

    public func setPreference(
        _ preference: IOSGameOrientationPreference,
        for gameID: UUID
    ) throws {
        try Self.fileAccessLock.withLock {
            var preferences = loadFailClosed()
            preferences.games[storageKey(for: gameID)] = preference
            try publish(preferences)
        }
    }

    public func removePreference(for gameID: UUID) throws {
        try Self.fileAccessLock.withLock {
            var preferences = loadFailClosed()
            preferences.games.removeValue(forKey: storageKey(for: gameID))
            try publish(preferences)
        }
    }

    public func preferencesSnapshot() -> [UUID: IOSGameOrientationPreference] {
        Self.fileAccessLock.withLock {
            loadFailClosed().games.reduce(into: [:]) { result, entry in
                if let gameID = UUID(uuidString: entry.key) {
                    result[gameID] = entry.value
                }
            }
        }
    }

    private func loadFailClosed() -> PersistedPreferences {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return .empty
        }

        do {
            let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
            let preferences = try JSONDecoder().decode(PersistedPreferences.self, from: data)
            guard preferences.schemaVersion == Self.currentSchemaVersion else {
                throw StoreValidationError.unsupportedSchema
            }
            guard preferences.games.keys.allSatisfy({
                guard let gameID = UUID(uuidString: $0) else { return false }
                return storageKey(for: gameID) == $0
            }) else {
                throw StoreValidationError.invalidGameIdentifier
            }
            return preferences
        } catch {
            preserveCorruptFileIfPossible()
            return .empty
        }
    }

    private func publish(_ preferences: PersistedPreferences) throws {
        let directoryURL = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(preferences)
        try data.write(to: fileURL, options: .atomic)
    }

    private func preserveCorruptFileIfPossible() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let fingerprint = stableFingerprint(of: data)
        let backupURL = fileURL
            .deletingLastPathComponent()
            .appendingPathComponent(
                "\(fileURL.lastPathComponent).corrupt-\(fingerprint).bak",
                isDirectory: false
            )
        guard !fileManager.fileExists(atPath: backupURL.path) else { return }
        try? data.write(to: backupURL, options: .atomic)
    }

    private func storageKey(for gameID: UUID) -> String {
        gameID.uuidString.lowercased()
    }

    private func stableFingerprint(of data: Data) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    public static func defaultFileURL() -> URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return applicationSupport
            .appendingPathComponent("RPGMakerRunner", isDirectory: true)
            .appendingPathComponent(
                "game-orientation-preferences.json",
                isDirectory: false
            )
    }
}

@MainActor
public final class IOSOrientationController: ObservableObject {
    public typealias GeometryRequestPerformer = @MainActor (
        _ orientations: UIInterfaceOrientationMask,
        _ failure: @escaping @MainActor (_ description: String) -> Void
    ) -> Bool

    @Published public private(set) var requestedOrientations: UIInterfaceOrientationMask
    @Published public private(set) var gameplayPreference: IOSGameOrientationPreference
    @Published public private(set) var lastErrorDescription: String?
    /// The app is on the inner screen of a phone that opens.
    @Published public private(set) var isUnfolded = false

    private var isInGameplay = false
    private let requestsGeometryUpdates: Bool
    private let userInterfaceIdiomProvider: @MainActor () -> UIUserInterfaceIdiom
    private let interfaceOrientationProvider:
        (@MainActor () -> UIInterfaceOrientation?)?
    private let geometryRequestPerformer: GeometryRequestPerformer?
    private let automaticRetryDelays: [Duration]
    private var hostWindowProvider: (@MainActor () -> UIWindow?)?
    private var windowSceneProvider: (@MainActor () -> UIWindowScene?)?
    private var geometryRequestGeneration: UInt64 = 0
    private var lastCoherentOrientations: UIInterfaceOrientationMask
    private var pendingRetryOrientations: UIInterfaceOrientationMask?
    private var automaticRetryAttempt = 0
    private var geometryRetryTask: Task<Void, Never>?

    public init(
        requestsGeometryUpdates: Bool = true,
        userInterfaceIdiomProvider: @escaping @MainActor () -> UIUserInterfaceIdiom = {
            UIDevice.current.userInterfaceIdiom
        },
        interfaceOrientationProvider:
            (@MainActor () -> UIInterfaceOrientation?)? = nil,
        automaticRetryDelays: [Duration] = [
            .milliseconds(250),
            .milliseconds(650),
            .milliseconds(1_500),
        ],
        geometryRequestPerformer: GeometryRequestPerformer? = nil
    ) {
        self.requestsGeometryUpdates = requestsGeometryUpdates
        self.userInterfaceIdiomProvider = userInterfaceIdiomProvider
        self.interfaceOrientationProvider = interfaceOrientationProvider
        self.automaticRetryDelays = automaticRetryDelays
        self.geometryRequestPerformer = geometryRequestPerformer
        self.gameplayPreference = IOSGameOrientationPolicy.defaultPreference
        let initialOrientations = IOSGameOrientationPolicy.libraryOrientations(
            idiom: userInterfaceIdiomProvider()
        )
        self.requestedOrientations = initialOrientations
        self.lastCoherentOrientations = initialOrientations
    }

    public func enterGameplay(
        preference: IOSGameOrientationPreference = IOSGameOrientationPolicy.defaultPreference
    ) {
        applyGameplayPreference(preference)
    }

    public func enterGameplay(
        gameID: UUID,
        preferenceStore: IOSGameOrientationPreferenceStore = .shared
    ) {
        applyGameplayPreference(preferenceStore.preference(for: gameID))
    }

    public func installWindowSceneProvider(
        _ provider: @escaping @MainActor () -> UIWindowScene?
    ) {
        windowSceneProvider = provider
    }

    /// Pins orientation invalidation to the app-owned host window.
    ///
    /// SDL creates a short-lived key `UIWindow` before its view is embedded in
    /// SwiftUI. Looking up `windowScene.keyWindow` during that interval targets
    /// SDL's root controller instead of the controller that owns the library and
    /// player. The scene delegate therefore installs its stable window here.
    public func installHostWindowProvider(
        _ provider: @escaping @MainActor () -> UIWindow?
    ) {
        hostWindowProvider = provider
    }

    public func clearWindowSceneProvider() {
        geometryRetryTask?.cancel()
        geometryRetryTask = nil
        hostWindowProvider = nil
        windowSceneProvider = nil
    }

    /// A temporary Split View/Stage Manager restriction may reject an otherwise
    /// valid per-game preference. Scene geometry callbacks call this debounced
    /// retry path so the visible preference eventually takes effect without the
    /// user having to select a different picker row first.
    public func sceneGeometryDidChange() {
        #if compiler(>=6.2) // iOS 26 SDK API (Xcode 26+)
        if #available(iOS 26.0, *) {
            hostRootViewController(in: currentWindowScene())?
                .setNeedsUpdateOfPrefersInterfaceOrientationLocked()
        }
        #endif
        guard pendingRetryOrientations != nil else { return }
        geometryRetryTask?.cancel()
        geometryRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.retryPendingGeometryRequestIfNeeded()
        }
    }

    public func retryPendingGeometryRequestIfNeeded() {
        guard let pendingRetryOrientations else { return }
        geometryRetryTask?.cancel()
        geometryRetryTask = nil
        automaticRetryAttempt = 0
        request(
            pendingRetryOrientations,
            resetsAutomaticRetryBudget: false
        )
    }

    /// Called when the phone is opened or closed. Closing it applies the
    /// game's preference to the outer screen again.
    public func setUnfolded(_ unfolded: Bool) {
        guard unfolded != isUnfolded else { return }
        isUnfolded = unfolded
        if isInGameplay {
            applyGameplayPreference(gameplayPreference)
        } else {
            leaveGameplay()
        }
    }

    public func applyGameplayPreference(_ preference: IOSGameOrientationPreference) {
        isInGameplay = true
        gameplayPreference = preference
        request(
            IOSGameOrientationPolicy.gameplayOrientations(
                for: preference,
                idiom: userInterfaceIdiomProvider()
            )
        )
    }

    public func leaveGameplay() {
        isInGameplay = false
        request(
            IOSGameOrientationPolicy.libraryOrientations(
                idiom: userInterfaceIdiomProvider()
            )
        )
    }

    /// iPadOS 26 replaces the legacy full-screen orientation compatibility
    /// mode with a conditional scene lock. Do not lock while the scene still
    /// has to rotate to the requested direction; once the effective geometry
    /// matches the fixed per-game preference, ask UIKit to keep it there.
    public var prefersCurrentInterfaceOrientationLocked: Bool {
        guard !isUnfolded, gameplayPreference != .followDevice,
              let actualOrientations = Self.actualOrientationMask(
                for: currentInterfaceOrientation(in: currentWindowScene()),
                idiom: userInterfaceIdiomProvider()
              ) else {
            return false
        }
        let desiredOrientations = IOSGameOrientationPolicy.gameplayOrientations(
            for: gameplayPreference,
            idiom: userInterfaceIdiomProvider()
        )
        return desiredOrientations.contains(actualOrientations)
    }

    private func request(
        _ orientations: UIInterfaceOrientationMask,
        resetsAutomaticRetryBudget: Bool = true
    ) {
        geometryRetryTask?.cancel()
        geometryRetryTask = nil
        if resetsAutomaticRetryBudget {
            automaticRetryAttempt = 0
        }
        geometryRequestGeneration &+= 1
        let requestGeneration = geometryRequestGeneration
        let sceneBeforeRequest = currentWindowScene()
        if let actualOrientations = Self.actualOrientationMask(
            for: currentInterfaceOrientation(in: sceneBeforeRequest),
            idiom: userInterfaceIdiomProvider()
        ) {
            lastCoherentOrientations = actualOrientations
        }
        pendingRetryOrientations = nil
        requestedOrientations = isUnfolded ? IOSGameOrientationPolicy.unfoldedOrientations : orientations
        lastErrorDescription = nil
#if DEBUG
        print(
            "RPGMR_ORIENTATION_REQUEST generation=\(requestGeneration) " +
            "desired=\(orientations.rawValue) " +
            "actual=\(lastCoherentOrientations.rawValue) " +
            "scene=\(sceneBeforeRequest == nil ? 0 : 1)"
        )
#endif
        guard requestsGeometryUpdates else {
            lastCoherentOrientations = orientations
            return
        }
        // iOS never turns the inner screen for an app: it only has to know
        // that every direction is welcome.
        guard !isUnfolded else {
            hostRootViewController(in: sceneBeforeRequest)?.setNeedsUpdateOfSupportedInterfaceOrientations()
            return
        }

        let reject: @MainActor (String) -> Void = { [weak self] description in
            guard let self,
                  self.geometryRequestGeneration == requestGeneration else {
                return
            }
            let scene = self.currentWindowScene()
            if let actualOrientations = Self.actualOrientationMask(
                for: self.currentInterfaceOrientation(in: scene),
                idiom: self.userInterfaceIdiomProvider()
            ) {
                self.lastCoherentOrientations = actualOrientations
            }
            // Keep the current orientation valid without dropping the desired
            // one. Rolling back to only the current direction can prevent the
            // very geometry change that would make a retry possible.
            self.requestedOrientations = orientations.union(
                self.lastCoherentOrientations
            )
            self.pendingRetryOrientations = orientations
            self.lastErrorDescription = description
#if DEBUG
            print(
                "RPGMR_ORIENTATION_REJECT generation=\(requestGeneration) " +
                "desired=\(orientations.rawValue) " +
                "admitted=\(self.requestedOrientations.rawValue) " +
                "reason=\(description)"
            )
#endif
            self.hostRootViewController(in: scene)?
                .setNeedsUpdateOfSupportedInterfaceOrientations()
            self.scheduleAutomaticRetry(
                orientations,
                rejectedGeneration: requestGeneration
            )
        }
        if let geometryRequestPerformer {
            guard geometryRequestPerformer(orientations, reject) else {
                reject(
                    "No hay una escena activa para actualizar la orientación."
                )
                return
            }
            return
        }

        guard let windowScene = currentWindowScene() else {
            reject(
                "No hay una escena activa para actualizar la orientación."
            )
            return
        }

        hostRootViewController(in: windowScene)?
            .setNeedsUpdateOfSupportedInterfaceOrientations()
        #if compiler(>=6.2) // iOS 26 SDK API (Xcode 26+)
        if #available(iOS 26.0, *) {
            hostRootViewController(in: windowScene)?
                .setNeedsUpdateOfPrefersInterfaceOrientationLocked()
        }
        #endif
        // UIKit calls the error handler on a background queue. Written here
        // it would inherit this type's main-actor isolation and Swift aborts
        // the app (a resized iPad window rejects every orientation request).
        windowScene.requestGeometryUpdate(
            .iOS(interfaceOrientations: orientations)
        ) { @Sendable error in
            let description = error.localizedDescription
            Task { @MainActor in
                reject(description)
            }
        }
    }

    private func scheduleAutomaticRetry(
        _ orientations: UIInterfaceOrientationMask,
        rejectedGeneration: UInt64
    ) {
        guard pendingRetryOrientations == orientations,
              automaticRetryAttempt < automaticRetryDelays.count else {
            return
        }
        let delay = automaticRetryDelays[automaticRetryAttempt]
        automaticRetryAttempt += 1
        geometryRetryTask?.cancel()
        geometryRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled,
                  let self,
                  self.geometryRequestGeneration == rejectedGeneration,
                  self.pendingRetryOrientations == orientations else {
                return
            }
            self.geometryRetryTask = nil
            self.request(
                orientations,
                resetsAutomaticRetryBudget: false
            )
        }
    }

    private func currentWindowScene() -> UIWindowScene? {
        hostWindowProvider?()?.windowScene
            ?? windowSceneProvider?()
            ?? foregroundWindowScene()
    }

    private func hostRootViewController(
        in scene: UIWindowScene?
    ) -> UIViewController? {
        if let rootViewController = hostWindowProvider?()?.rootViewController {
            return rootViewController
        }
        return scene?.keyWindow?.rootViewController
    }

    private func currentInterfaceOrientation(
        in scene: UIWindowScene?
    ) -> UIInterfaceOrientation? {
        if let interfaceOrientationProvider {
            return interfaceOrientationProvider()
        }
        #if compiler(>=6.2) // iOS 26 SDK API (Xcode 26+)
        if #available(iOS 26.0, *) {
            return scene?.effectiveGeometry.interfaceOrientation
        }
        #endif
        return scene?.interfaceOrientation
    }

    private static func actualOrientationMask(
        for orientation: UIInterfaceOrientation?,
        idiom: UIUserInterfaceIdiom
    ) -> UIInterfaceOrientationMask? {
        guard let orientation else { return nil }
        switch orientation {
        case .portrait:
            return .portrait
        case .portraitUpsideDown:
            return idiom == .pad ? .portraitUpsideDown : .portrait
        case .landscapeLeft:
            return .landscapeLeft
        case .landscapeRight:
            return .landscapeRight
        case .unknown:
            return nil
        @unknown default:
            return nil
        }
    }

    private func foregroundWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first
    }
}
