import Foundation

/// Hidden switch (seven taps on the version in Settings) that brings back the
/// technical details players do not need: build identities in error messages,
/// engine and Ruby versions, and the advanced diagnostics.
public enum FGplayDeveloperMode {
    public static let storageKey = "fgplay.developerMode"
    public static let unlockTapCount = 7

    public static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: storageKey)
    }
}
