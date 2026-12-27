import CoreGraphics
import Foundation
import XCTest

/// Exercises decoded-image reuse and purge races through the actual cache API.
/// The injected decoder replaces file I/O only; LRU, costs and draining are real.
final class IOSArtworkGameplayRetentionTests: XCTestCase {
    func testGameplaySuspensionRetainsAtMostEightRecentImagesAndReusesNewest() async throws {
        let decoder = RetentionArtworkDecoder(width: 256, height: 256)
        let cache = IOSGameArtworkCache(decodeOperation: decoder.decode)
        let urls = (0..<12).map { URL(fileURLWithPath: "/tmp/retention-cover-\($0).png") }
        for url in urls {
            let image = await cache.image(at: url, maximumPixelSize: 256)
            XCTAssertNotNil(image)
        }

        let suspended = await cache.suspendForGameplay()
        XCTAssertTrue(suspended)
        await cache.waitUntilReady()
        let retainedCount = await cache.cachedImageCountForTesting()
        XCTAssertEqual(retainedCount, 8)
        let callsBeforeReturn = decoder.startedCount
        let reused = await cache.image(at: urls[11], maximumPixelSize: 256)
        XCTAssertNotNil(reused)
        XCTAssertEqual(decoder.startedCount, callsBeforeReturn, "Returning to the newest cover must use its decoded image")
        let evicted = await cache.image(at: urls[0], maximumPixelSize: 256)
        XCTAssertNotNil(evicted)
        XCTAssertEqual(decoder.startedCount, callsBeforeReturn + 1, "An older discarded cover must decode again")
        await cache.removeAll()
    }

    func testGameplaySuspensionEnforcesEightMiBWhenImageCountIsBelowEight() async throws {
        // Each decoded image costs exactly 2 MiB, so the byte bound is stricter
        // than the eight-image bound and can be observed without a cost hook.
        let decoder = RetentionArtworkDecoder(width: 1_024, height: 512)
        let cache = IOSGameArtworkCache(decodeOperation: decoder.decode)
        let urls = (0..<6).map { URL(fileURLWithPath: "/tmp/retention-large-\($0).png") }
        for url in urls {
            let decoded = await cache.image(at: url, maximumPixelSize: 1_024)
            let image = try XCTUnwrap(decoded)
            XCTAssertEqual(image.bytesPerRow * image.height, 2 * 1_024 * 1_024)
        }
        _ = await cache.suspendForGameplay()
        await cache.waitUntilReady()
        let retainedCount = await cache.cachedImageCountForTesting()
        XCTAssertEqual(retainedCount, 4)
        let callsBeforeReturn = decoder.startedCount
        let reused = await cache.image(at: urls[5], maximumPixelSize: 1_024)
        XCTAssertNotNil(reused)
        XCTAssertEqual(decoder.startedCount, callsBeforeReturn)
        await cache.removeAll()
    }

    func testFullPurgeDuringGameplayDrainDiscardsRetainedImagesAndOldDecode() async throws {
        let decoder = RetentionArtworkDecoder(width: 256, height: 256)
        defer { decoder.releaseBlockedDecode() }
        let cache = IOSGameArtworkCache(maximumConcurrentDecodes: 1, decodeOperation: decoder.decode)
        let retainedURL = URL(fileURLWithPath: "/tmp/retention-before-pressure.png")
        let initial = await cache.image(at: retainedURL, maximumPixelSize: 256)
        XCTAssertNotNil(initial)
        let blockedURL = URL(fileURLWithPath: "/tmp/blocked-retention-decode.png")
        let pending = Task { await cache.image(at: blockedURL, maximumPixelSize: 256) }
        XCTAssertTrue(decoder.waitUntilStarted(2), "The controlled in-flight decode did not start")
        let suspended = await cache.suspendForGameplay(maximumWait: .milliseconds(20))
        XCTAssertFalse(suspended)
        let countDuringDrain = await cache.cachedImageCountForTesting()
        XCTAssertEqual(countDuringDrain, 1)

        // This is the full-purge API used by the library's memory warning
        // handler. It must escalate an already-running retaining drain.
        let pressurePurge = Task { await cache.removeAll() }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(1))
        while await cache.cachedImageCountForTesting() != 0, clock.now < deadline {
            await Task.yield()
        }
        let countAfterPressure = await cache.cachedImageCountForTesting()
        XCTAssertEqual(countAfterPressure, 0, "Full purge must discard retained covers before the old decode finishes")
        decoder.releaseBlockedDecode()
        let oldResult = await pending.value
        XCTAssertNil(oldResult)
        await pressurePurge.value
        await cache.waitUntilReady()
        let finalCount = await cache.cachedImageCountForTesting()
        XCTAssertEqual(finalCount, 0, "A cancelled old decode must not repopulate the cache")
        let callsBeforeReturn = decoder.startedCount
        let recovered = await cache.image(at: retainedURL, maximumPixelSize: 256)
        XCTAssertNotNil(recovered)
        XCTAssertEqual(decoder.startedCount, callsBeforeReturn + 1)
        await cache.removeAll()
    }
}

private final class RetentionArtworkDecoder: @unchecked Sendable {
    private let condition = NSCondition()
    private let width: Int
    private let height: Int
    private var started = 0
    private var blockedDecodeReleased = false

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    var startedCount: Int {
        condition.lock()
        defer { condition.unlock() }
        return started
    }

    func decode(url: URL, maximumPixelSize _: Int) -> CGImage? {
        condition.lock()
        started += 1
        condition.broadcast()
        let deadline = Date().addingTimeInterval(3)
        while url.lastPathComponent == "blocked-retention-decode.png", !blockedDecodeReleased {
            if !condition.wait(until: deadline) { break }
        }
        condition.unlock()
        let bytesPerRow = width * 4
        let pixels = Data(repeating: 0x80, count: bytesPerRow * height)
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    func waitUntilStarted(_ count: Int) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(1)
        while started < count {
            if !condition.wait(until: deadline) { return false }
        }
        return true
    }

    func releaseBlockedDecode() {
        condition.lock()
        blockedDecodeReleased = true
        condition.broadcast()
        condition.unlock()
    }
}
