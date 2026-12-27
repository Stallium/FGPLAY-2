import CryptoKit
import Foundation
import PlayerCore

public enum StableGameFingerprint {
    /// Builds an installation-independent fingerprint from engine identity and
    /// immutable entrypoint/script files. UUIDs and absolute paths are never
    /// included, so exported saves remain portable between installations.
    public static func compute(record: GameRecord, rootURL: URL) throws -> String {
        // A GameMaker game is its executable.
        if record.engine == .gameMaker8, let executable = GameMakerExecutable.playableExecutable(in: rootURL) {
            return SHA256.hash(data: try Data(contentsOf: executable, options: .mappedIfSafe))
                .map { String(format: "%02x", $0) }.joined()
        }
        return try GameContentIdentity.computeLegacy(engine: record.engine, rootURL: rootURL).digest
    }
}
