import Foundation
import PlayerCore

public struct GameLibraryVerificationEvent: Sendable, Identifiable {
    public var update: LibraryVerificationUpdate
    public var verifiedRecord: GameRecord?

    public var id: UUID { update.gameID }

    public init(update: LibraryVerificationUpdate, verifiedRecord: GameRecord? = nil) {
        self.update = update
        self.verifiedRecord = verifiedRecord
    }
}
