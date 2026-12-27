import Combine
import Foundation

@MainActor
public final class AppPerformancePreferencesStore: ObservableObject {
    nonisolated public static let storageKey = "rpgmr.app-performance.v1"

    @Published public var preferences: AppPerformancePreferences {
        didSet {
            persist()
            systemEnvironmentRevision &+= 1
        }
    }
    @Published public private(set) var persistenceError: String?
    @Published public private(set) var systemEnvironmentRevision = 0

    private let defaults: UserDefaults
    private let storageKey: String
    private var previousRecommendation: AppPerformanceMode?
    private var observations: Set<AnyCancellable> = []

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = AppPerformancePreferencesStore.storageKey
    ) {
        self.defaults = defaults
        self.storageKey = storageKey

        if let data = defaults.data(forKey: storageKey) {
            do {
                preferences = try JSONDecoder().decode(AppPerformancePreferences.self, from: data)
                persistenceError = nil
            } catch {
                // Preserve the unreadable payload for a future compatible build.
                preferences = .default
                persistenceError = error.localizedDescription
            }
        } else {
            preferences = .default
            persistenceError = nil
        }

        observeSystemEnvironment()
    }

    public func reset() {
        preferences = .default
    }

    public func resolution(
        lowPowerMode: Bool,
        thermalSeverity: AppThermalSeverity,
        capabilityTier: AppPerformanceCapabilityTier = .standard,
        previousRecommendation: AppPerformanceMode? = nil
    ) -> AppPerformanceResolution {
        let result = AppPerformanceResolver.resolve(
            preferences: preferences,
            lowPowerMode: lowPowerMode,
            thermalSeverity: thermalSeverity,
            capabilityTier: capabilityTier,
            previousRecommendation: previousRecommendation ?? self.previousRecommendation
        )
        self.previousRecommendation = result.recommendation
        return result
    }

    private func observeSystemEnvironment() {
        let power = NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
        let thermal = NotificationCenter.default.publisher(
            for: ProcessInfo.thermalStateDidChangeNotification
        )
        power.merge(with: thermal)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.systemEnvironmentRevision &+= 1
            }
            .store(in: &observations)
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
