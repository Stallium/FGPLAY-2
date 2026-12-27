import CompatibilityKit
import Foundation
import PlayerCore
import RGSSRuntimeKit

/// Which keys each game reads (`GameControlAnalyzer`, the same plan the iPhone
/// lays its buttons out from) and the controller profile built from them.
enum MacGameControls {
    /// Reads the game's controls off the main thread, once per version of its
    /// code: the cached plan carries a signature of the files it was read from.
    static func plan(gameID: UUID, rootURL: URL, engine: EngineKind) async -> GameControlPlan? {
        guard engine.runtimeKind != .html else { return nil }
        let cacheURL = try? planCacheURL(for: gameID)
        return await Task.detached(priority: .utility) { () -> GameControlPlan? in
            guard let detected = try? EngineDetector.detectGame(at: rootURL) else { return nil }
            let executable = engine == .gameMaker8 ? GameMakerExecutable.playableExecutable(in: detected.rootURL) : nil
            let signature = signature(of: executable.map { [$0] } ?? GameControlAnalyzer.sourceFiles(for: detected))
            if let cacheURL,
               let data = try? Data(contentsOf: cacheURL),
               let cached = try? JSONDecoder().decode(GameControlPlan.self, from: data),
               cached.sourceSignature == signature,
               cached.rulesRevision == GameControlPlan.rulesRevision {
                return cached
            }
            var plan = engine == .gameMaker8
                ? executable.flatMap(GM8MacControlPlan.plan) ?? GameControlAnalyzer.defaultGameMakerPlan()
                : GameControlAnalyzer.analyze(detected)
            plan.sourceSignature = signature
            if let cacheURL, let data = try? JSONEncoder().encode(plan) {
                try? data.write(to: cacheURL, options: .atomic)
            }
            return plan
        }.value
    }

    /// The profile a game starts with: laid out from what it reads, or the
    /// engine's usual one when its code could not be read.
    static func defaultProfile(
        engine: EngineKind,
        plan: GameControlPlan?,
        certifiedProfile: CertifiedXPGameProfile?
    ) -> ControllerProfile {
        if engine == .gameMaker8 { return GM8MacControllerLayout.profile(stored: nil, plan: plan) }
        if let plan, plan.source != .defaults {
            return .default(for: engine, plan: plan)
        }
        return ControllerProfile.default(for: engine, gameProfile: certifiedProfile).addingDefaultFastForward()
    }

    /// A game played for the first time gets its own controller profile on
    /// disk (the engine reads that file). Profiles the player already has are
    /// only given R2 for fast-forward. Either way the W A S D keys follow the
    /// game's controls (`MacWASDMovement`). Returns the profile it wrote, if any.
    @discardableResult
    static func prepareControllerProfile(for request: LaunchRequest) async -> ControllerProfile? {
        guard request.runtimeKind == .rgss,
              let store = try? GameExperienceSettingsStore() else { return nil }
        let stored = try? await store.loadControllerProfile(for: request.gameID)
        let plan = await plan(gameID: request.gameID, rootURL: request.resolvedRootURL, engine: request.engine)
        var profile: ControllerProfile
        if let stored, !stored.baseBindings.isEmpty {
            profile = stored.addingDefaultFastForward()
        } else {
            let detected = try? EngineDetector.detectGame(at: request.resolvedRootURL)
            let certified = detected.flatMap { detected in
                CertifiedXPGameProfile.allCases.first { $0.matches(detected: detected, rootURL: request.resolvedRootURL) }
            }
            profile = defaultProfile(engine: request.engine, plan: plan, certifiedProfile: certified)
        }
        profile = MacWASDMovement.applying(to: profile, plan: plan)
        guard profile != stored else { return nil }
        do {
            try await store.saveControllerProfile(profile, for: request.gameID)
            return profile
        } catch {
            return nil
        }
    }

    private static func planCacheURL(for gameID: UUID) throws -> URL {
        try AppPaths().controllerProfilesDirectoryURL
            .appendingPathComponent("\(gameID.uuidString).plan.json", isDirectory: false)
    }

    /// Size and modification date of each source file.
    private static func signature(of files: [URL]) -> String {
        files.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values?.fileSize ?? -1
            let modified = Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
            return "\(url.lastPathComponent):\(size):\(modified)"
        }.joined(separator: "|")
    }
}

/// What the RPG Maker engines bundled with the app can do, read from their
/// `RPGMR_HELPER_CAPABILITY` markers. Settings use it before any game runs.
enum MacEngineCapabilities {
    static let bundled: Set<String> = {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("MKXP", isDirectory: true),
              let variants = try? FileManager.default.contentsOfDirectory(
                  at: root,
                  includingPropertiesForKeys: nil
              )
        else {
            return []
        }
        let sets = variants.compactMap { variant -> Set<String>? in
            let executables = variant.appendingPathComponent("mkxp-z.app/Contents/MacOS", isDirectory: true)
            guard let executable = try? FileManager.default.contentsOfDirectory(
                at: executables,
                includingPropertiesForKeys: nil
            ).first else {
                return nil
            }
            return RGSSLaunchSession.helperCapabilities(in: executable)
        }
        guard let first = sets.first else { return [] }
        return sets.dropFirst().reduce(first) { $0.intersection($1) }
    }()
}
