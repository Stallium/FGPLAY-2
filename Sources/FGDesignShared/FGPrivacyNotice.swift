import SwiftUI

/// What the app does with the player's things, told inside the app and with the
/// ways to ask for help. The policy published on the web says the same with
/// more detail: a change here is a change there too.
enum FGPrivacyNotice {
    struct Topic: Identifiable, Equatable {
        let title: String
        let text: String
        var id: String { title }
    }

    static let title = "Privacidad y ayuda"
    static let subtitle = "Qué pasa con tus datos y cómo escribirnos."

    static let topics: [Topic] = [
        Topic(
            title: "No recogemos nada",
            text: "FGplay no tiene cuentas, anuncios ni estadísticas de uso. Quienes hacemos la app no recibimos ningún dato tuyo."
        ),
        Topic(
            title: "Tus juegos",
            text: "Los juegos que añades, sus carátulas y sus partidas se quedan en tu dispositivo. Si borras la app, se borran con ella."
        ),
        Topic(
            title: "Tus partidas en iCloud",
            text: "Con «Subir a iCloud» activado, al cerrar un juego se cifra su partida y se guarda en la parte privada de tu iCloud. Solo la abren tus dispositivos. Puedes apagarlo en Ajustes y borrar cada copia en «Copias de partida»."
        ),
        Topic(
            title: "Juegos que usan internet",
            text: "Algunos juegos se conectan a servidores de sus autores. FGplay te pregunta antes en cada juego y puedes cambiarlo en sus ajustes. Lo que hacen esos servidores depende de los autores del juego."
        ),
        Topic(
            title: "Fotos y mandos",
            text: "La app solo añade a Fotos las capturas que tú haces, sin ver las demás. El Bluetooth sirve para conectar mandos."
        ),
        Topic(
            title: "Informes de errores",
            text: "Se quedan en tu dispositivo. Solo salen de él si tú los compartes."
        ),
    ]

    /// The complete policy and the help page on the web, both in Spanish and
    /// with a link to English.
    static let policyURL = URL(string: "https://stallium.github.io/FGPLAY-2/privacidad.html")
    static let supportURL = URL(string: "https://stallium.github.io/FGPLAY-2/ayuda.html")
}

/// The topics, in one window of the settings.
struct FGPrivacyTopics: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(FGPrivacyNotice.topics) { topic in
                VStack(alignment: .leading, spacing: 4) {
                    Text(topic.title).fgText(.body, bold: true)
                    Text(topic.text).fgText().foregroundStyle(FG.inkSoft)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 8)
    }
}
