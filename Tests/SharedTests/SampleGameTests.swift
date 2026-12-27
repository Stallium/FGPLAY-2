@testable import PlayerCore
import XCTest
#if os(macOS)
@testable import FGplay
#endif

/// The short game that comes with the app has to open like any other.
final class SampleGameTests: XCTestCase {
    func testTheSampleGameIsInTheAppAndCanBeAdded() throws {
        let url = try XCTUnwrap(FGSampleGame.url)
        let summary = try IncomingGameFiles.read(url)
        XCTAssertNil(summary.problem)
        XCTAssertEqual(summary.engine, .rgssVXAce)
        XCTAssertEqual(summary.title, "Lumbra")
    }
}
