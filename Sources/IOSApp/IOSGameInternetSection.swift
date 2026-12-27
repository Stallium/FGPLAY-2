import PlayerCore
import SwiftUI

/// Game settings, «Internet»: whether the game may use the internet by itself
/// (a gacha, mystery gifts, online battles and trades...). Without a decision
/// FGplay asks the first time the game tries to connect.
struct IOSGameInternetSection: View {
    private enum Choice: Hashable {
        case ask
        case allowed
        case denied
    }

    private let gameID: UUID
    private let store: GameInternetPermissionStore
    @State private var choice: Choice

    init(gameID: UUID, store: GameInternetPermissionStore = GameInternetPermissionStore()) {
        self.gameID = gameID
        self.store = store
        switch store.permission(for: gameID) {
        case .allowed?: _choice = State(initialValue: .allowed)
        case .denied?: _choice = State(initialValue: .denied)
        case nil: _choice = State(initialValue: .ask)
        }
    }

    var body: some View {
        FGSection(title: "Internet") {
            FGMenuPickerRow(
                title: "Conectarse",
                systemImage: "network",
                tint: FG.sky,
                selection: Binding(
                    get: { choice },
                    set: { newValue in
                        choice = newValue
                        switch newValue {
                        case .ask: store.setPermission(nil, for: gameID)
                        case .allowed: store.setPermission(.allowed, for: gameID)
                        case .denied: store.setPermission(.denied, for: gameID)
                        }
                    }
                ),
                options: [
                    (value: Choice.ask, title: "Preguntar"),
                    (value: Choice.allowed, title: "Permitir"),
                    (value: Choice.denied, title: "No permitir"),
                ]
            )
            FGNote("Algunos juegos se conectan a internet por su cuenta: gachas, regalos misteriosos, combates e intercambios online. Con «Preguntar», FGplay te pregunta la primera vez que el juego lo intenta. Los cambios se aplican la próxima vez que abras el juego.")
        }
    }
}
