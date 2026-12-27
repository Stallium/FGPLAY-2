import CompatibilityKit
import PlayerCore
import SwiftUI

/// Shows the compressed game that has just arrived over the library, or waits
/// for the game being played to end.
struct MacIncomingGameLayer: View {
    @EnvironmentObject private var model: LibraryViewModel
    @ObservedObject var incoming: IncomingGameFiles
    /// Something else is using the window (an import, the welcome).
    let isBusy: Bool
    let onAccept: (_ url: URL, _ replacing: UUID?) -> Void

    private var isPlaying: Bool { model.isPlaySessionRunning || model.activeLaunch != nil }

    var body: some View {
        ZStack {
            if let offer = incoming.offer {
                if isPlaying {
                    FGIncomingGameNotice(fileName: offer.url.lastPathComponent)
                } else if !isBusy, !addsWithoutAsking(offer) {
                    FGIncomingGameBox(
                        offer: offer,
                        installedTitle: installedVersion(offer).map(model.displayTitle(for:)),
                        unsupportedReason: nil,
                        onAdd: { accept(replacing: nil) },
                        onUpdate: { accept(replacing: installedVersion(offer)?.id) },
                        onDismiss: incoming.decline
                    )
                    .transition(.opacity)
                }
            }
        }
        .onChange(of: incoming.offer, initial: true) { _, offer in
            if let offer, case .ready = offer.state, addsWithoutAsking(offer) { accept(replacing: nil) }
        }
    }

    /// A file chosen in the app was already asked for. The box only appears if
    /// there is something to decide or to explain.
    private func addsWithoutAsking(_ offer: IncomingGameFiles.Offer) -> Bool {
        guard offer.wasPicked, case .ready(let summary) = offer.state else { return false }
        return summary.problem == nil && installedVersion(offer) == nil
    }

    /// Only copies FGplay manages can be updated: a linked folder is the
    /// player's own.
    private func installedVersion(_ offer: IncomingGameFiles.Offer) -> GameRecord? {
        guard case .ready(let summary) = offer.state,
              let id = summary.installedVersion(in: model.games.filter { $0.sourceMode == .imported }.map {
                  InstalledGameName(id: $0.id, names: [$0.title, model.displayTitle(for: $0)], engine: $0.engine)
              }) else { return nil }
        return model.games.first { $0.id == id }
    }

    private func accept(replacing gameID: UUID?) {
        guard let url = incoming.accept() else { return }
        onAccept(url, gameID)
        // The Mac hands over the player's own file: there is no copy to keep
        // until the import ends, and the next one waits for `isBusy`.
        incoming.finish(url)
    }
}
