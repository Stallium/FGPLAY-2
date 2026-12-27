import Foundation

/// «Lumbra», the short game that comes with the app, for whoever has none at
/// hand. It is added like any other compressed game and can be deleted.
enum FGSampleGame {
    static let buttonTitle = "Probar con un juego de ejemplo"

    static var url: URL? { FGSoundFiles.bundle.url(forResource: "Lumbra", withExtension: "zip") }
}
