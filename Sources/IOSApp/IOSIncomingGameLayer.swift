import PlayerCore
import SwiftUI

/// Shows the compressed game that has just arrived over the library, or waits
/// for the game being played to end.
struct IOSIncomingGameLayer: View {
    @ObservedObject var incoming: IncomingGameFiles
    let games: [IOSImportedGame]
    let importedGamesRootURL: URL
    let isPlaying: Bool
    /// Something else is using the library (an import, a game starting).
    let isBusy: Bool
    let onAccept: (_ url: URL, _ replacing: UUID?) -> Void
    /// A file opened from the app's own folder of games.
    let onOpenDropped: (URL) -> Void

    var body: some View {
        ZStack {
            if let offer = incoming.offer {
                if isPlaying {
                    if !offer.wasPicked {
                        FGIncomingGameNotice(fileName: offer.url.lastPathComponent, duration: 6).id(offer.id)
                    }
                } else if !isBusy, !addsWithoutAsking(offer) {
                    FGIncomingGameBox(
                        offer: offer,
                        installedTitle: installedVersion(offer)?.title,
                        unsupportedReason: unsupportedReason(offer),
                        onAdd: { accept(replacing: nil) },
                        onUpdate: { accept(replacing: installedVersion(offer)?.id) },
                        onDismiss: incoming.decline
                    )
                    .transition(.opacity)
                }
            }
        }
        .fgOnChange(of: incoming.offer, initial: true) { _, offer in
            guard let offer else { return }
            if offer.url.resolvingSymlinksInPath().path
                .hasPrefix(importedGamesRootURL.resolvingSymlinksInPath().path + "/") {
                incoming.decline()
                onOpenDropped(offer.url)
            } else if case .ready = offer.state, addsWithoutAsking(offer) {
                accept(replacing: nil)
            }
        }
    }

    /// A file chosen with "+" was already asked for. The box only appears if
    /// there is something to decide or to explain.
    private func addsWithoutAsking(_ offer: IncomingGameFiles.Offer) -> Bool {
        guard offer.wasPicked, case .ready(let summary) = offer.state else { return false }
        return summary.problem == nil && unsupportedReason(offer) == nil && installedVersion(offer) == nil
    }

    private func installedVersion(_ offer: IncomingGameFiles.Offer) -> IOSImportedGame? {
        guard case .ready(let summary) = offer.state,
              let id = summary.installedVersion(in: games.filter { !$0.isAutomationFixture }.map {
                  InstalledGameName(id: $0.id, names: [$0.title, $0.rootURL.lastPathComponent], engine: $0.engine)
              }) else { return nil }
        return games.first { $0.id == id }
    }

    private func unsupportedReason(_ offer: IncomingGameFiles.Offer) -> String? {
        guard case .ready(let summary) = offer.state, let engine = summary.engine else { return nil }
        return IOSImportedGameLibrary.unsupportedEngineReason(engine, title: summary.title)
    }

    private func accept(replacing gameID: UUID?) {
        guard let url = incoming.accept() else { return }
        onAccept(url, gameID)
    }
}
