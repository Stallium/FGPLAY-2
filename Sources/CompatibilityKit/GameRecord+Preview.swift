import Foundation

public extension GameRecord {
    static var previewSamples: [GameRecord] {
        [
            GameRecord(
                title: "Pokemon Solar Light",
                engine: .rgssXP,
                runtimeKind: .rgss,
                sourceMode: .external,
                sourceURL: URL(fileURLWithPath: "/Games/PokemonSolarLight"),
                importedURL: nil,
                iconURL: nil,
                version: "1.0",
                runtimeProfile: .default(for: .rgssXP),
                runtimeSelectionMode: .automatic,
                detectedBundledRubyVersion: nil,
                recommendedRubyVersion: .ruby18,
                runtimeRecommendationReason: nil,
                compatibilityProfile: .default(pokemonEssentialsLikely: true)
            ),
            GameRecord(
                title: "Alicia in the Village",
                engine: .rmmz,
                runtimeKind: .html,
                sourceMode: .imported,
                sourceURL: nil,
                importedURL: URL(fileURLWithPath: "/Imported/Alicia"),
                iconURL: nil,
                version: "0.9",
                runtimeProfile: .default(for: .rmmz),
                runtimeSelectionMode: .automatic,
                detectedBundledRubyVersion: nil,
                recommendedRubyVersion: nil,
                runtimeRecommendationReason: nil,
                compatibilityProfile: .default(pokemonEssentialsLikely: false)
            )
        ]
    }
}
