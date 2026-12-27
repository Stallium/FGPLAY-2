@testable import PlayerCore
import XCTest

/// The player reads plain Spanish; the engine's English text stays apart.
final class GameProblemExplanationTests: XCTestCase {
    private let samples: [(engine: String, title: String)] = [
        ("Script 'PSystem_System' line 92: TypeError occurred.\n\ncan't convert Class into Integer",
         "El juego se ha detenido"),
        ("Script 'Main' line 4: Errno::ENOENT occurred.\n\nNo such file or directory - Graphics/Titles/title.png",
         "Falta un archivo del juego"),
        ("Script 'Main' line 1: NoMemoryError occurred.\n\nfailed to allocate memory",
         "El juego se ha quedado sin memoria"),
        ("Script 'UI' line 9: MKXPError occurred.\n\nFailed to GET https://example.com/v (cancelled)",
         "El juego no ha podido conectarse"),
        ("Unable to load scripts from 'Data/Scripts.rxdata'", "No se han podido leer los datos del juego"),
        ("Could not detect an available audio device.", "No se ha podido preparar el sonido"),
        ("ANGLE: eglCreateContext failed", "No se ha podido preparar la pantalla"),
        ("Script 'Battle' line 12: SyntaxError occurred.\n\nsyntax error, unexpected end",
         "FGplay no entiende este juego"),
        ("An unexpected error occurred.", "El juego se ha detenido"),
    ]

    func testEveryEngineErrorIsExplainedWithoutItsEnglishText() {
        for sample in samples {
            let explanation = GameProblemExplanation(engineMessage: sample.engine)
            XCTAssertEqual(explanation.title, sample.title, sample.engine)
            XCTAssertEqual(explanation.technicalDetail, sample.engine)
            for english in ["Script '", "occurred", "Error", "failed", "Unable", "ANGLE"] {
                XCTAssertFalse((explanation.title + explanation.message).contains(english), sample.engine)
            }
        }
    }

    func testAMissingFileIsNamedWithoutTheFoldersOfTheDevice() {
        let relative = GameProblemExplanation(engineMessage: samples[1].engine)
        XCTAssertTrue(relative.message.contains("«Graphics/Titles/title.png»"))
        XCTAssertEqual(GameProblemExplanation.missingFile(
            in: "No such file or directory - /private/var/mobile/Containers/Game/Audio/bgm.ogg"), "bgm.ogg")
        XCTAssertEqual(GameProblemExplanation.missingFile(in: "Unable to find file 'Fonts/a.ttf'"), "Fonts/a.ttf")
        XCTAssertNil(GameProblemExplanation.missingFile(in: "Something was not found"))
    }

    func testAReportTheGameWritesItselfLetsThePlayerGoOn() {
        let report = "Game report:\n[Pokémon Essentials versión 21.1]\nExcepción: NoMethodError\nTraza: 1"
        let explanation = GameProblemExplanation(engineMessage: report)
        XCTAssertTrue(explanation.gameMayContinue)
        XCTAssertEqual(explanation.title, "El juego ha dado un error")
        XCTAssertTrue(explanation.technicalDetail.hasPrefix("[Pokémon Essentials"))
        XCTAssertFalse(GameProblemExplanation(engineMessage: samples[0].engine).gameMayContinue)
    }

    func testGameMakerTellsAGameThatDidNotOpenFromOneThatStopped() {
        let detail = "Error interno del motor GameMaker: bad opcode"
        let opening = GameProblemExplanation(gameMakerError: detail, wasRunning: false)
        let running = GameProblemExplanation(gameMakerError: detail, wasRunning: true)
        XCTAssertEqual(opening.title, "No se ha podido abrir el juego")
        XCTAssertEqual(running.title, "El juego se ha detenido")
        for problem in [opening, running] {
            XCTAssertEqual(problem.technicalDetail, detail)
            XCTAssertFalse(problem.message.contains("GameMaker"))
            XCTAssertFalse(problem.gameMayContinue)
        }
    }

    /// The report is in the game's language, so who prints it tells it apart.
    func testTheEngineMarksTheReportsOfTheGame() throws {
        let binding = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp"), encoding: .utf8)
        XCTAssertTrue(binding.contains("strstr(RSTRING_PTR(frame), \"pbPrintException\")"))
        XCTAssertTrue(binding.contains(#"std::string("Game report:\n") + text"#))
    }
}
