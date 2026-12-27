import AppKit
import CompatibilityKit
import PlayerCore
import RGSSRuntimeKit
import SwiftUI

/// Game settings, «Internet»: whether the game may use the internet by itself
/// (a gacha, mystery gifts, online battles and trades...). Without a decision
/// FGplay asks the first time the game tries to connect. Same choices and
/// store as on iPhone and iPad.
struct MacGameInternetSection: View {
    private enum Choice: Hashable {
        case ask
        case allowed
        case denied
    }

    private let gameID: UUID
    /// Games whose online client FGplay keeps closed (Uranium, Rejuvenation).
    private let alwaysOffline: Bool
    private let store: GameInternetPermissionStore
    @State private var choice: Choice

    init(
        gameID: UUID,
        alwaysOffline: Bool,
        store: GameInternetPermissionStore = GameInternetPermissionStore()
    ) {
        self.gameID = gameID
        self.alwaysOffline = alwaysOffline
        self.store = store
        switch store.permission(for: gameID) {
        case .allowed?: _choice = State(initialValue: .allowed)
        case .denied?: _choice = State(initialValue: .denied)
        case nil: _choice = State(initialValue: .ask)
        }
    }

    var body: some View {
        FGSection(title: "Internet", footer: alwaysOffline ? nil : "Los cambios se aplican la próxima vez que abras el juego.", tab: FG.sky) {
            if alwaysOffline {
                FGValueRow(title: "Conectarse", systemImage: "globe", value: "No permitido")
                FGNote("FGplay abre este juego sin conexión: su parte online descarga código y lo ejecuta.")
            } else {
                FGChoiceRow(
                    title: "Conectarse", systemImage: "globe",
                    subtitle: "Regalos misteriosos, combates e intercambios. Con «Preguntar», FGplay te pregunta la primera vez.",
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
                    options: [(.ask, "Preguntar"), (.allowed, "Permitir"), (.denied, "No permitir")]
                )
            }
        }
    }
}

/// The question a game asks before its first connection. The game waits in
/// its own window, so FGplay comes to the front to ask.
@MainActor
enum MacGameInternetConsentAlert {
    static func present(for session: RGSSLaunchSession, gameTitle: String) {
        guard let destination = session.pendingNetworkConsentDestination else { return }
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "¿Conectar a internet?"
        alert.informativeText = "«\(gameTitle)» quiere conectarse a \(destination) para usar sus funciones online. FGplay recordará tu respuesta para este juego; puedes cambiarla en sus ajustes, en «Internet»."
        alert.addButton(withTitle: "Permitir")
        let refuse = alert.addButton(withTitle: "No permitir")
        refuse.keyEquivalent = "\u{1b}"

        let answer: (NSApplication.ModalResponse) -> Void = { response in
            session.answerNetworkConsent(allowed: response == .alertFirstButtonReturn)
        }
        // A sheet waits behind any sheet already on its window (the session
        // sheet usually is), so attach to the frontmost one.
        var host = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })
        while let sheet = host?.attachedSheet {
            host = sheet
        }
        if let host {
            alert.beginSheetModal(for: host, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
    }
}
