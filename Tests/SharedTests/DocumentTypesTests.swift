import PlayerCore
import UniformTypeIdentifiers
import XCTest

/// What makes the system offer FGplay for a downloaded game.
final class DocumentTypesTests: XCTestCase {
    func testTheAppOpensEveryCompressedGameWithoutTakingThemOver() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var checked = 0
        for path in ["IOSResources/Info.plist", "MacResources/Info.plist"] {
            let url = root.appendingPathComponent(path)
            // Each platform's tests carry only their own resources.
            guard let data = try? Data(contentsOf: url) else { continue }
            checked += 1
            let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let types = try XCTUnwrap(info["CFBundleDocumentTypes"] as? [[String: Any]], path)
            let games = try XCTUnwrap(types.first {
                ($0["LSItemContentTypes"] as? [String])?.contains("public.zip-archive") == true
            }, path)
            XCTAssertEqual(games["LSHandlerRank"] as? String, "Alternate", path)
            XCTAssertEqual(games["CFBundleTypeRole"] as? String, "Viewer", path)
            let declared = Set(try XCTUnwrap(games["LSItemContentTypes"] as? [String]))
            XCTAssertEqual(declared, ["public.zip-archive", "com.rarlab.rar-archive", "org.7-zip.7-zip-archive"], path)

            // Systems without another app for them would not know these types.
            let imported = try XCTUnwrap(info["UTImportedTypeDeclarations"] as? [[String: Any]], path)
            let extensions = imported.compactMap {
                ($0["UTTypeTagSpecification"] as? [String: Any])?["public.filename-extension"] as? [String]
            }.flatMap { $0 }
            XCTAssertTrue(extensions.contains("rar") && extensions.contains("7z"), path)
        }
        XCTAssertGreaterThan(checked, 0)
    }

    func testTheAppOnlyPromisesTheFormatsItOpens() {
        for format in GameArchiveFormat.allCases {
            XCTAssertEqual(
                GameArchiveFormat.readableNames.contains(".\(format.fileExtension)"),
                GameArchiveExtractor.canExtract(format), format.rawValue)
        }
    }

    func testTheFilePickerShowsEveryFormat() {
        for name in ["zip", "rar", "7z"] {
            let type = UTType(filenameExtension: name)
            XCTAssertTrue(GameArchiveFormat.contentTypes.contains { type?.conforms(to: $0) == true }, name)
        }
    }
}
