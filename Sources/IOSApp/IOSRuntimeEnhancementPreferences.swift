import Foundation
import IOSRuntimeKit
import PlayerCore

struct IOSDirectTouchPreferences: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion = currentSchemaVersion
    var isEnabled = false

    static let `default` = Self()
}

@MainActor
final class IOSDirectTouchPreferencesStore: ObservableObject {
    @Published private(set) var preferences: IOSDirectTouchPreferences
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var isPersistenceVerified: Bool

    let gameID: UUID
    private let fileURL: URL
    private let initial: IOSDirectTouchPreferences

    /// `enabledByDefault`: until the player chooses. GameMaker games take the
    /// finger as their mouse; RPG Maker ones only when asked.
    init(gameID: UUID, enabledByDefault: Bool = false, rootURL: URL? = nil) {
        self.gameID = gameID
        initial = IOSDirectTouchPreferences(isEnabled: enabledByDefault)
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let root = rootURL ?? applicationSupport
            .appendingPathComponent("GameInput", isDirectory: true)
            .appendingPathComponent(gameID.uuidString.lowercased(), isDirectory: true)
        fileURL = root.appendingPathComponent(
            "direct-touch.json",
            isDirectory: false
        )
        let result = Self.load(from: fileURL, initial: initial)
        preferences = result.preferences
        lastErrorMessage = result.errorMessage
        isPersistenceVerified = result.errorMessage == nil
    }

    func setEnabled(_ enabled: Bool) throws {
        var value = preferences
        value.schemaVersion = IOSDirectTouchPreferences.currentSchemaVersion
        value.isEnabled = enabled
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            /*
             * Do not skip an apparently unchanged value. The in-memory switch
             * can outlive a failed atomic replacement or an externally
             * restored container. Always repair the durable file and require
             * an exact read-after-write before the UI may advertise ON.
             */
            try IOSStorageCoordinator.writeIfChanged(
                encoder.encode(value),
                to: fileURL
            )
            let persisted = try JSONDecoder().decode(
                IOSDirectTouchPreferences.self,
                from: Data(contentsOf: fileURL)
            )
            guard persisted == value,
                  persisted.schemaVersion ==
                    IOSDirectTouchPreferences.currentSchemaVersion
            else {
                throw NSError(
                    domain: "RPGMakerRunner.DirectTouchPreferences",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "El dispositivo no ha confirmado el ajuste de toque directo."
                    ]
                )
            }
            preferences = persisted
            isPersistenceVerified = true
            lastErrorMessage = nil
        } catch {
            isPersistenceVerified = false
            lastErrorMessage =
                "No se ha podido confirmar el toque directo en el almacenamiento del juego. Se conserva el estado anterior."
            throw error
        }
    }

    func reset() throws {
        try setEnabled(initial.isEnabled)
    }

    private static func load(
        from fileURL: URL,
        initial: IOSDirectTouchPreferences
    ) -> (preferences: IOSDirectTouchPreferences, errorMessage: String?) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return (initial, nil)
        }
        do {
            let value = try JSONDecoder().decode(
                IOSDirectTouchPreferences.self,
                from: Data(contentsOf: fileURL)
            )
            guard value.schemaVersion ==
                    IOSDirectTouchPreferences.currentSchemaVersion
            else {
                throw CocoaError(.coderReadCorrupt)
            }
            return (value, nil)
        } catch {
            preserveCorruptFile(at: fileURL)
            return (
                initial,
                "La preferencia de toque directo no se ha podido leer. Vuelve a estar \(initial.isEnabled ? "activada" : "desactivada") y se ha conservado el archivo anterior."
            )
        }
    }

    private static func preserveCorruptFile(at fileURL: URL) {
        let backupURL = fileURL.appendingPathExtension("corrupt")
        guard !FileManager.default.fileExists(atPath: backupURL.path) else {
            return
        }
        try? FileManager.default.copyItem(at: fileURL, to: backupURL)
    }
}

/// Where a just-launched game stands for operations that need its first real
/// frame, such as pausing it under an in-game menu.
enum IOSGameplayRuntimeReadiness: Equatable, Sendable {
    case waitingForFirstFrame
    case ready
    case unavailable
}

/// Slow titles can still be loading Scripts.rxdata when `runtime.start()`
/// returns, and pausing before their first frame would leave the game parked
/// in `.launching`. This bounded barrier waits for the real rendering
/// publication and gives up as soon as the game can no longer get there.
enum IOSGameplayReadinessBarrier {
    static let defaultTimeout: Duration = .seconds(60)

    /// Returns true once the game is rendering; false when it stopped, is
    /// closing or did not reach its first frame before the timeout.
    @MainActor
    static func waitUntilReady(
        timeout: Duration = defaultTimeout,
        pollInterval: Duration = .milliseconds(20),
        readiness: @MainActor () -> IOSGameplayRuntimeReadiness
    ) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            try Task.checkCancellation()
            switch readiness() {
            case .ready:
                return true
            case .unavailable:
                return false
            case .waitingForFirstFrame:
                guard clock.now < deadline else { return false }
                try await Task.sleep(for: pollInterval)
            }
        }
    }
}
