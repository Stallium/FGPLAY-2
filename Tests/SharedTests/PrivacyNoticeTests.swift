import XCTest
#if os(macOS)
@testable import FGplay
#endif

/// The privacy page has to keep saying what the app does.
final class PrivacyNoticeTests: XCTestCase {
    func testItTellsEverythingThatLeavesTheDeviceAndHowToStopIt() {
        let text = FGPrivacyNotice.topics.map(\.text).joined(separator: "\n")
        // The switch and the page it sends to, by the names they have.
        XCTAssertTrue(text.contains("«Subir a iCloud»"))
        XCTAssertTrue(text.contains("«Copias de partida»"))
        XCTAssertTrue(text.contains("FGplay te pregunta antes en cada juego"))
        XCTAssertTrue(text.contains("Bluetooth"))
        XCTAssertTrue(text.contains("Fotos"))
        XCTAssertEqual(Set(FGPrivacyNotice.topics.map(\.id)).count, FGPrivacyNotice.topics.count)
    }

    func testThereIsAlwaysAWayToWriteToUs() {
        XCTAssertNotNil(FGPrivacyNotice.supportURL ?? FGLegalNotice.communityURL)
        for url in [FGPrivacyNotice.policyURL, FGPrivacyNotice.supportURL].compactMap({ $0 }) {
            XCTAssertEqual(url.scheme, "https")
        }
    }
}
