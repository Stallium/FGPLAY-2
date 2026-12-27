import Combine
import Foundation

@MainActor
public final class AppAppearancePreferencesStore: ObservableObject {
    public static let storageKey = "rpgmr.app-appearance.v1"

    @Published public var preferences: AppAppearancePreferences {
        didSet { persist() }
    }
    @Published public private(set) var persistenceError: String?

    private let defaults: UserDefaults
    private let storageKey: String

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = AppAppearancePreferencesStore.storageKey
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(AppAppearancePreferences.self, from: data),
           (1...AppAppearancePreferences.schemaVersion).contains(decoded.schemaVersion) {
            preferences = decoded.migratedToCurrentSchema()
            // Saved at once so the move to the pixel world happens only once.
            if preferences != decoded { persist() }
        } else {
            preferences = .default
        }
    }

    public func reset() {
        preferences = .default
    }

    private func persist() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            defaults.set(try encoder.encode(preferences), forKey: storageKey)
            persistenceError = nil
        } catch {
            persistenceError = error.localizedDescription
        }
    }
}
