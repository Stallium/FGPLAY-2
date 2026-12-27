import CoreGraphics
import Foundation
import ImageIO
import IOSRuntimeKit
import XCTest

/// "Captura" in the pause menu: the bridge contract that hands the paused
/// frame to Swift, the image pipeline that turns it into a PNG, and the call
/// sites that keep the readback inside the pause boundary. The native half of
/// the contract is exercised by Scripts/ios-engine/test-paused-frame-capture.py.
final class IOSPausedFrameCaptureTests: XCTestCase {
    func testPausedFrameCaptureIsPartOfTheRequiredBridgeContract() throws {
        for symbol in [
            "mkxp_requestPausedFrameCapture",
            "mkxp_cancelPausedFrameCapture",
            "mkxp_getSnapshotSize",
            "mkxp_copySnapshotRGBA",
        ] {
            XCTAssertTrue(NativeEngineBridge.requiredEngineSymbols.contains(symbol), symbol)
        }
        if case .linked(let contractVersion) = NativeEngineBridge.linkStatus {
            XCTAssertGreaterThanOrEqual(contractVersion, 22)
        }

        let adapter = try repositorySource("Sources/IOSRuntimeKit/NativeBridge/RPGMRNativeBridge.c")
        for required in [
            "RPGMR_REQUIRE(mkxp_requestPausedFrameCapture);",
            "RPGMR_REQUIRE(mkxp_cancelPausedFrameCapture);",
            "RPGMR_REQUIRE(mkxp_getSnapshotSize);",
            "RPGMR_REQUIRE(mkxp_copySnapshotRGBA);",
            "uint32_t rpgmr_native_bridge_contract_version(void) { return 23; }",
        ] {
            XCTAssertTrue(adapter.contains(required), required)
        }
        let verifier = try repositorySource("Scripts/ios-engine/verify-linked-native-engine.sh")
        XCTAssertTrue(verifier.contains("mkxp_requestPausedFrameCapture"))
        XCTAssertTrue(verifier.contains("mkxp_copySnapshotRGBA"))
    }

    func testUnlinkedBridgeHasNoPausedFrameAndRejectsCaptureRequests() throws {
        guard case .unlinked(let missingSymbol) = NativeEngineBridge.linkStatus else {
            throw XCTSkip("The native engine is linked in this build.")
        }
        let bridge = NativeEngineBridge()
        XCTAssertNil(bridge.copyPausedFrame())
        XCTAssertThrowsError(try bridge.requestPausedFrameCapture()) { error in
            XCTAssertEqual(
                error as? NativeEngineBridgeError,
                .engineNotLinked(missingSymbol: missingSymbol)
            )
        }
        XCTAssertThrowsError(try bridge.cancelPausedFrameCapture())
    }

    func testPausedFrameRequiresExactlyOneOpaqueRGBABufferWithinTheEngineLimit() {
        XCTAssertNotNil(NativePausedFrame(width: 2, height: 1, rgba: Data(count: 8)))
        XCTAssertNil(NativePausedFrame(width: 2, height: 1, rgba: Data(count: 7)))
        XCTAssertNil(NativePausedFrame(width: 2, height: 1, rgba: Data(count: 9)))
        XCTAssertNil(NativePausedFrame(width: 0, height: 1, rgba: Data()))
        XCTAssertNil(NativePausedFrame(width: -1, height: -1, rgba: Data(count: 4)))
        XCTAssertNil(NativePausedFrame(
            width: NativePausedFrame.maximumDimension + 1,
            height: 1,
            rgba: Data(count: (NativePausedFrame.maximumDimension + 1) * 4)
        ))
        XCTAssertEqual(NativePausedFrame.maximumDimension, 8192)
        let header = try? repositorySource("ThirdParty/mkxp-z-apple-mobile/src/app_bridge.h")
        XCTAssertTrue(header?.contains("#define MKXP_SNAPSHOT_MAX_DIMENSION 8192") == true)
    }

    func testIntegerUpscaleTurnsEveryPixelIntoASharpBlock() throws {
        // 2×2: red, green / blue, white.
        let frame = try XCTUnwrap(NativePausedFrame(width: 2, height: 2, rgba: Data([
            255, 0, 0, 255, 0, 255, 0, 255,
            0, 0, 255, 255, 255, 255, 255, 255,
        ])))
        XCTAssertEqual(try IOSGameScreenshot.upscaled(frame, by: 1), frame)

        let enlarged = try IOSGameScreenshot.upscaled(frame, by: 3)
        XCTAssertEqual(enlarged.width, 6)
        XCTAssertEqual(enlarged.height, 6)
        let bytes = [UInt8](enlarged.rgba)
        for y in 0..<6 {
            for x in 0..<6 {
                let source = ((y / 3) * 2 + (x / 3)) * 4
                let target = (y * 6 + x) * 4
                XCTAssertEqual(
                    Array(bytes[target..<target + 4]),
                    Array([UInt8](frame.rgba)[source..<source + 4]),
                    "pixel \(x),\(y)"
                )
            }
        }

        let wide = try XCTUnwrap(NativePausedFrame(
            width: 3000, height: 1, rgba: Data(count: 3000 * 4)
        ))
        XCTAssertNoThrow(try IOSGameScreenshot.upscaled(wide, by: 2))
        XCTAssertThrowsError(try IOSGameScreenshot.upscaled(wide, by: 3)) { error in
            XCTAssertEqual(error as? IOSScreenshotError, .tooLarge)
        }
    }

    func testPNGKeepsTheExactPixelsAtTheChosenSize() throws {
        let frame = try XCTUnwrap(NativePausedFrame(width: 3, height: 2, rgba: Data([
            10, 20, 30, 255, 40, 50, 60, 255, 70, 80, 90, 255,
            200, 0, 0, 255, 0, 200, 0, 255, 0, 0, 200, 255,
        ])))
        let encoded = try IOSGameScreenshot.png(from: frame, scale: .double)
        XCTAssertEqual(encoded.width, 6)
        XCTAssertEqual(encoded.height, 4)
        XCTAssertEqual(Array(encoded.data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        let source = try XCTUnwrap(CGImageSourceCreateWithData(encoded.data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 6)
        XCTAssertEqual(image.height, 4)
        let decoded = try rgba(of: image)
        let expected = [UInt8](try IOSGameScreenshot.upscaled(frame, by: 2).rgba)
        XCTAssertEqual(decoded, expected)
    }

    @MainActor
    func testWaitingForThePausedFrameIsBriefAndBounded() async throws {
        let frame = try XCTUnwrap(NativePausedFrame(width: 1, height: 1, rgba: Data([1, 2, 3, 255])))
        var attempts = 0
        let found = try await IOSGameScreenshot.waitForPausedFrame(timeout: .seconds(2)) {
            attempts += 1
            return attempts < 3 ? nil : frame
        }
        XCTAssertEqual(found, frame)
        XCTAssertEqual(attempts, 3)

        do {
            _ = try await IOSGameScreenshot.waitForPausedFrame(timeout: .milliseconds(60)) { nil }
            XCTFail("A pause without a captured frame must report it")
        } catch {
            XCTAssertEqual(error as? IOSScreenshotError, .frameUnavailable)
        }
    }

    func testScreenshotFileNamesAreSafeAndDescriptive() {
        var components = DateComponents()
        components.year = 2026; components.month = 10; components.day = 14
        components.hour = 18; components.minute = 5; components.second = 9
        let date = Calendar.current.date(from: components)!
        XCTAssertEqual(
            IOSGameScreenshot.fileName(gameTitle: "Pokémon: Añil / v2?", date: date),
            "FGplay Pokémon Añil v2 2026-10-14 18.05.09.png"
        )
        XCTAssertEqual(
            IOSGameScreenshot.fileName(gameTitle: "  ", date: date),
            "FGplay 2026-10-14 18.05.09.png"
        )
    }

    func testPauseMenuArmsTheCaptureOnlyBeforeItsOwnPauseAndSavesAddOnly() throws {
        let player = try repositorySource("Sources/IOSApp/IOSGamePlayerView.swift")
        let menu = try repositorySource("Sources/IOSApp/IOSGamePauseMenu.swift")
        let screenshot = try repositorySource("Sources/IOSApp/IOSGameScreenshot.swift")
        let info = try repositorySource("IOSResources/Info.plist")

        // Armed right before the pause that closes the gate, never after it.
        let present = try XCTUnwrap(player.range(of: "private func presentGameplaySettingsIfRuntimeReady()"))
        let body = player[present.upperBound...]
        let arm = try XCTUnwrap(body.range(of: "armPausedFrameCaptureIfNeeded()"))
        let pause = try XCTUnwrap(body.range(of: "lifecycle.presentGameplaySettings()"))
        XCTAssertLessThan(arm.lowerBound, pause.lowerBound)
        let armBody = try XCTUnwrap(player.range(of: "private func armPausedFrameCaptureIfNeeded()"))
        let guardBlock = player[armBody.upperBound...].prefix(400)
        XCTAssertTrue(guardBlock.contains("isShowingPauseMenu"))
        XCTAssertTrue(guardBlock.contains("lifecycle.applicationState == .active"))
        XCTAssertTrue(guardBlock.contains("!lifecycle.isRuntimeSuspended"))
        XCTAssertTrue(player.contains("NativeEngineBridge.shared.requestPausedFrameCapture()"))
        XCTAssertTrue(player.contains("IOSGameScreenshot.png(from: frame, scale: scale)"))

        XCTAssertTrue(menu.contains("accessibilityIdentifier(\"ios-pause-screenshot\")"))
        XCTAssertTrue(menu.contains("IOSScreenshotScale.storageKey"))
        XCTAssertTrue(screenshot.contains("PHPhotoLibrary.requestAuthorization(for: .addOnly)"))
        XCTAssertFalse(screenshot.contains("for: .readWrite"))
        XCTAssertTrue(info.contains("<key>NSPhotoLibraryAddUsageDescription</key>"))
        XCTAssertTrue(info.contains("FGplay guarda en Fotos las capturas"))
        // SDL's controller code references Core Bluetooth, so App Store
        // Connect requires the purpose string even though it stays unused.
        XCTAssertTrue(info.contains("<key>NSBluetoothAlwaysUsageDescription</key>"))
    }

    private func rgba(of image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }

    private func repositorySource(_ relativePath: String) throws -> String {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(relativePath)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: sourceURL.path),
            "The required source file must exist: \(relativePath)"
        )
        return try String(contentsOf: sourceURL, encoding: .utf8)
    }
}
