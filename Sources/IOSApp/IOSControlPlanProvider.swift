import Foundation
import GM8Runtime
import PlayerCore

/// Reads which buttons a game uses, off the main thread, once per version of
/// the game's code: the plan carries a signature of the files it was read
/// from and is only recomputed when they change.
enum IOSControlPlanProvider {
    static func plan(for game: IOSImportedGame, cached: GameControlPlan?) async -> GameControlPlan? {
        let directory = game.gameDirectoryURL
        let engine = game.engine
        return await Task.detached(priority: .utility) { () -> GameControlPlan? in
            if engine == .gameMaker8 {
                return gameMakerPlan(directory: directory, cached: cached)
            }
            return rgssPlan(directory: directory, cached: cached)
        }.value
    }

    private static func rgssPlan(directory: URL, cached: GameControlPlan?) -> GameControlPlan? {
        guard let detected = try? EngineDetector.detectGame(at: directory) else { return nil }
        let signature = signature(of: GameControlAnalyzer.sourceFiles(for: detected))
        if let cached, cached.sourceSignature == signature, cached.rulesRevision == GameControlPlan.rulesRevision {
            return cached
        }
        var plan = GameControlAnalyzer.analyze(detected)
        plan.sourceSignature = signature
        return plan
    }

    private static func gameMakerPlan(directory: URL, cached: GameControlPlan?) -> GameControlPlan? {
        guard let executable = GameMakerExecutable.playableExecutable(in: directory) else { return nil }
        let signature = signature(of: [executable])
        if let cached, cached.sourceSignature == signature, cached.rulesRevision == GameControlPlan.rulesRevision {
            return cached
        }
        var escapeClosesGame: ObjCBool = true
        var f4TogglesFullscreen: ObjCBool = true
        var usesMouse: ObjCBool = false
        var table: NSDictionary?
        guard let uses = GM8Session.keyUsage(forExecutableURL: executable,
                                             escapeClosesGame: &escapeClosesGame,
                                             f4TogglesFullscreen: &f4TogglesFullscreen,
                                             usesMouse: &usesMouse,
                                             namedKeys: &table) else { return nil }
        var scores: [Int: Int] = [:]
        for (code, score) in uses { scores[code.intValue] = score.intValue }
        var namedKeys: [String: Int] = [:]
        for case let (name as String, code as NSNumber) in table ?? [:] { namedKeys[name] = code.intValue }
        var plan = GameControlAnalyzer.gameMakerPlan(keyScores: scores,
                                                     escapeClosesGame: escapeClosesGame.boolValue,
                                                     f4TogglesFullscreen: f4TogglesFullscreen.boolValue,
                                                     usesMouse: usesMouse.boolValue,
                                                     namedKeys: namedKeys)
        plan.sourceSignature = signature
        return plan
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
