import CryptoKit
import Foundation

/// Receipt of automatic preparation, never a claim of gameplay certification.
/// Stored outside the game payload so original scripts and assets remain intact.
/// It describes the initial import, not subsequent updates or filesystem edits.
/// Call isApplicable with a freshly computed identity before treating it as current.
public struct GamePreparationRecord: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let createdAt: Date
    public let contentIdentity: GameContentIdentity
    public let recipeIdentifier: String
    public let recipeFingerprint: String

    public init(recipe: GameRuntimeRecipe, contentIdentity: GameContentIdentity, createdAt: Date = Date()) {
        schemaVersion = Self.currentSchemaVersion
        self.createdAt = createdAt
        self.contentIdentity = contentIdentity
        recipeIdentifier = recipe.identifier
        recipeFingerprint = Self.fingerprint(recipe)
    }

    public func isApplicable(to recipe: GameRuntimeRecipe, identity: GameContentIdentity) -> Bool {
        schemaVersion == Self.currentSchemaVersion &&
        identity.schemaVersion == GameContentIdentity.schemaVersion &&
        identity.algorithm == GameContentIdentity.algorithm &&
        contentIdentity == identity && recipeIdentifier == recipe.identifier &&
        recipeFingerprint == Self.fingerprint(recipe)
    }

    private static func fingerprint(_ recipe: GameRuntimeRecipe) -> String {
        let material = [
            "rpgmr-preparation-\(GameRuntimeRecipe.revision)", recipe.identifier,
            recipe.rubyVersion.rawValue,
            "\(recipe.screenSize.width)x\(recipe.screenSize.height)",
            "\(recipe.customFixedFramerate ?? 0)", "\(recipe.targetFramesPerSecond)",
            recipe.textInputPolicy.rawValue, recipe.compatibilityEngineVersion ?? "",
            recipe.requiredIOSNativeCapabilities.map(\.rawValue).sorted().joined(separator: ","),
            recipe.audioPolicy.preferredEffectResampler.rawValue,
            "\(recipe.audioPolicy.enablesOutputLimiter)",
            "\(GameInputPreset.preset(forRecipe: recipe).revision)"
        ].joined(separator: "\n")
        return SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
