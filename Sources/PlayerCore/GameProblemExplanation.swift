import Foundation

/// Why a game stopped, in the player's words. The engine writes its errors in
/// English for developers: that text is kept apart as the technical detail,
/// for a bug report.
public struct GameProblemExplanation: Equatable, Sendable {
    public let title: String
    public let message: String
    public let technicalDetail: String
    /// The game caught the error and reported it itself: it may go on.
    public let gameMayContinue: Bool

    /// How the engine marks the reports a game writes itself.
    static let gameReportMark = "Game report:\n"

    public init(engineMessage: String) {
        gameMayContinue = engineMessage.hasPrefix(Self.gameReportMark)
        technicalDetail = engineMessage
            .dropFirst(gameMayContinue ? Self.gameReportMark.count : 0)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let text = technicalDetail.lowercased()
        func mentions(_ markers: [String]) -> Bool { markers.contains(where: text.contains) }

        if mentions(["failed to allocate memory", "nomemoryerror", "out of memory", "cannot allocate memory"]) {
            title = "El juego se ha quedado sin memoria"
            message = "Cierra otras apps y vuelve a abrirlo."
        } else if mentions(["getaddrinfo", "failed to get http", "failed to post http", "connect(2)",
                            "network access not allowed", "network disabled by"]) {
            title = "El juego no ha podido conectarse"
            message = "Necesitaba internet para seguir y la conexión ha fallado. Comprueba la conexión y el permiso de internet del juego en sus ajustes."
        } else if mentions(["no script file has been specified", "unable to load scripts",
                            "failed to read script data"]) {
            title = "No se han podido leer los datos del juego"
            message = "Puede que la importación quedara incompleta. Prueba a importarlo de nuevo."
        } else if mentions(GameLaunchFailureClassifier.missingFileMarkers) {
            title = "Falta un archivo del juego"
            if let file = Self.missingFile(in: technicalDetail) {
                message = "El juego ha buscado «\(file)» y no lo ha encontrado. Comprueba que está completo."
            } else {
                message = "El juego ha buscado un archivo y no lo ha encontrado. Comprueba que está completo."
            }
        } else if mentions(["audio device", "openal audio context", "sdl_sound"]) {
            title = "No se ha podido preparar el sonido"
            message = "Cierra FGplay del todo y vuelve a abrirlo."
        } else if mentions(["angle:", "graphics context", "error creating window", "error initializing sdl",
                            "renderer admission"]) {
            title = "No se ha podido preparar la pantalla"
            message = "Cierra FGplay del todo y vuelve a abrirlo."
        } else if mentions(["vuelve a abrir la app", "reopen the app", "session could not start"]) {
            title = "La partida anterior no se ha cerrado bien"
            message = "Cierra FGplay del todo y vuelve a abrirlo."
        } else if mentions(["syntaxerror", "syntax error"]) {
            title = "FGplay no entiende este juego"
            message = "Está escrito de una forma que FGplay todavía no sabe leer."
        } else if gameMayContinue {
            title = "El juego ha dado un error"
            message = "Puedes continuar. Si se cierra, vuelve a abrirlo desde la biblioteca."
        } else {
            title = "El juego se ha detenido"
            message = "Una de sus instrucciones ha fallado y no puede seguir."
        }
    }

    /// A GameMaker game that did not open, or whose engine failed.
    public init(gameMakerError detail: String, wasRunning: Bool) {
        title = wasRunning ? "El juego se ha detenido" : "No se ha podido abrir el juego"
        message = wasRunning
            ? "Ha fallado algo que FGplay no sabe resolver y no puede seguir."
            : "Puede que la importación quedara incompleta. Prueba a importarlo de nuevo."
        technicalDetail = detail
        gameMayContinue = false
    }

    /// The game's process ended without telling why.
    public init(suddenExit detail: String) {
        title = "El juego se ha cerrado de repente"
        message = "Vuelve a abrirlo. Si siempre pasa en el mismo punto, cuéntanoslo con el detalle técnico."
        technicalDetail = detail
        gameMayContinue = false
    }

    /// The file named by "No such file or directory - Graphics/Titles/a.png"
    /// or "Unable to find file 'a.png'", without the folders of this device.
    static func missingFile(in detail: String) -> String? {
        let line = detail.split(whereSeparator: \.isNewline).last { line in
            GameLaunchFailureClassifier.missingFileMarkers.contains(where: line.lowercased().contains)
        }
        guard let line else { return nil }
        let candidate: Substring
        if let dash = line.range(of: " - ", options: .backwards) {
            candidate = line[dash.upperBound...]
        } else if let quoted = line.split(whereSeparator: { "'\"`«»".contains($0) }).dropFirst().first(where: { $0.contains(".") || $0.contains("/") }) {
            candidate = quoted
        } else {
            return nil
        }
        let trimmed = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "'\"`«». \t"))
        guard !trimmed.isEmpty, trimmed.count <= 160 else { return nil }
        // An absolute path says nothing to the player but the file's name.
        return trimmed.hasPrefix("/") ? (trimmed as NSString).lastPathComponent : trimmed
    }
}
