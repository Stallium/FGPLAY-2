import Foundation
import ImageIO
import os

/// Stable signposts and DEBUG counters used by the iPad performance gates.
/// This file is shared with the foundation-test target, so the same tracing
/// contract is exercised without linking the application entry point.
enum IOSPerformanceTrace {
    private static let log = OSLog(
        subsystem: "com.alvarito.fgplay2.ios",
        category: "IPadPerformance"
    )
#if DEBUG
    private static let counterLock = NSLock()
    private nonisolated(unsafe) static var counters: [String: Int] = [:]
#endif

    static func mark(_ name: StaticString, message: String = "") {
        os_signpost(.event, log: log, name: name, "%{public}@", message)
    }

    static func beginInterval(_ name: StaticString, message: String = "") -> OSSignpostID {
        let identifier = OSSignpostID(log: log)
        os_signpost(
            .begin,
            log: log,
            name: name,
            signpostID: identifier,
            "%{public}@",
            message
        )
        return identifier
    }

    static func endInterval(
        _ name: StaticString,
        identifier: OSSignpostID,
        message: String = ""
    ) {
        os_signpost(
            .end,
            log: log,
            name: name,
            signpostID: identifier,
            "%{public}@",
            message
        )
    }

    static func beginWork(_ name: String) {
#if DEBUG
        adjustWork(name, delta: 1)
#endif
    }

    static func endWork(_ name: String) {
#if DEBUG
        adjustWork(name, delta: -1)
#endif
    }

#if DEBUG
    static func activeWorkSnapshot() -> [String: Int] {
        counterLock.lock()
        defer { counterLock.unlock() }
        return counters
    }

    static func totalActiveWork() -> Int {
        activeWorkSnapshot().values.reduce(0, +)
    }
#endif

#if DEBUG
    private static func adjustWork(_ name: String, delta: Int) {
        counterLock.lock()
        let updated = max(0, (counters[name] ?? 0) + delta)
        counters[name] = updated
        let total = counters.values.reduce(0, +)
        counterLock.unlock()
        print("RPGMR_AUXILIARY_WORK name=\(name) active=\(updated) total=\(total)")
    }
#endif
}

/// Cancellation-aware permit pool used to keep ImageIO work bounded on mobile
/// devices. A cancelled waiter is removed immediately instead of occupying a
/// decode slot after its SwiftUI card has disappeared.
actor IOSArtworkDecodeLimiter {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let maximumPermits: Int
    private var availablePermits: Int
    private var waiters: [Waiter] = []

    init(maximumConcurrentDecodes: Int) {
        let maximumPermits = max(1, maximumConcurrentDecodes)
        self.maximumPermits = maximumPermits
        availablePermits = maximumPermits
    }

    func acquire() async -> Bool {
        guard !Task.isCancelled else { return false }
        if availablePermits > 0 {
            availablePermits -= 1
            return true
        }

        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters.append(Waiter(id: waiterID, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancel(waiterID) }
        }
    }

    func release() {
        if waiters.isEmpty {
            availablePermits = min(maximumPermits, availablePermits + 1)
        } else {
            waiters.removeFirst().continuation.resume(returning: true)
        }
    }

    private func cancel(_ waiterID: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == waiterID }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(returning: false)
    }
}

/// Bounded LRU cache for decoded iOS game artwork.
///
/// Every in-flight decode has a unique token and a set of active consumers.
/// Completion and cancellation both validate that token, so a task from an old
/// generation can never remove or populate a newer request for the same URL.
actor IOSGameArtworkCache {
    typealias DecodeOperation = @Sendable (URL, Int) -> CGImage?

    static let shared = IOSGameArtworkCache()

    private struct Key: Hashable, Sendable {
        let url: URL
        let maximumPixelSize: Int
    }

    private struct InFlight: Sendable {
        let token: UUID
        let generation: UInt64
        let task: Task<CGImage?, Never>
        var consumers: Set<UUID>
        var didStoreResult: Bool
    }

    private struct PendingConfiguration: Sendable {
        let maximumConcurrentDecodes: Int
        let maximumCount: Int
        let maximumCost: Int
    }

    private var images: [Key: CGImage] = [:]
    private var costs: [Key: Int] = [:]
    private var order: [Key] = []
    private var totalCost = 0
    private var generation: UInt64 = 0
    private var inFlight: [Key: InFlight] = [:]
    private var activeDecodeTasks: [UUID: Task<CGImage?, Never>] = [:]
    private var purgeTask: Task<Void, Never>?
    private var isPurging = false
    private var pendingConfiguration: PendingConfiguration?
    private var decodeLimiter: IOSArtworkDecodeLimiter
    private var maximumConcurrentDecodes: Int
    private var maximumCount: Int
    private var maximumCost: Int
    private let decodeOperation: DecodeOperation

    init(
        maximumConcurrentDecodes: Int = 2,
        maximumCount: Int = 24,
        maximumCost: Int = 24 * 1_024 * 1_024,
        decodeOperation: DecodeOperation? = nil
    ) {
        let maximumConcurrentDecodes = max(1, maximumConcurrentDecodes)
        decodeLimiter = IOSArtworkDecodeLimiter(maximumConcurrentDecodes: maximumConcurrentDecodes)
        self.maximumConcurrentDecodes = maximumConcurrentDecodes
        self.maximumCount = max(1, maximumCount)
        self.maximumCost = max(1, maximumCost)
        self.decodeOperation = decodeOperation ?? Self.decodeImage
    }

    func configure(
        maximumConcurrentDecodes: Int,
        maximumCount: Int,
        maximumCost: Int
    ) async {
        let maximumConcurrentDecodes = max(1, maximumConcurrentDecodes)
        let maximumCount = max(1, maximumCount)
        let maximumCost = max(1, maximumCost)
        guard self.maximumConcurrentDecodes != maximumConcurrentDecodes ||
                self.maximumCount != maximumCount ||
                self.maximumCost != maximumCost else { return }

        if let purgeTask {
            await purgeTask.value
        }
        self.maximumCount = maximumCount
        self.maximumCost = maximumCost
        evictIfNeeded()

        // Never replace the limiter while an ImageIO call still owns a permit:
        // overlapping limiter generations could exceed the selected profile.
        // Existing consumers are allowed to finish so a settings change cannot
        // turn already-visible covers back into generic placeholders.
        if activeDecodeTasks.isEmpty {
            applyDecodeLimit(maximumConcurrentDecodes)
        } else {
            pendingConfiguration = PendingConfiguration(
                maximumConcurrentDecodes: maximumConcurrentDecodes,
                maximumCount: maximumCount,
                maximumCost: maximumCost
            )
        }
    }

    func image(at url: URL, maximumPixelSize: Int) async -> CGImage? {
        while pendingConfiguration != nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(5))
        }
        guard !Task.isCancelled, !isPurging else { return nil }
        let key = makeKey(url: url, maximumPixelSize: maximumPixelSize)
        if let cached = images[key] {
            touch(key)
            return cached
        }

        let consumerID = UUID()
        let requestToken: UUID
        let requestGeneration: UInt64
        let decodeTask: Task<CGImage?, Never>

        if var existing = inFlight[key], existing.generation == generation {
            existing.consumers.insert(consumerID)
            inFlight[key] = existing
            requestToken = existing.token
            requestGeneration = existing.generation
            decodeTask = existing.task
        } else {
            let token = UUID()
            let currentGeneration = generation
            let limiter = decodeLimiter
            let decodeOperation = decodeOperation
            let task = Task.detached(priority: .utility) { () -> CGImage? in
                let acquiredPermit = await limiter.acquire()
                guard acquiredPermit else { return nil }
                IOSPerformanceTrace.mark("ArtworkDecode", message: key.url.lastPathComponent)
                IOSPerformanceTrace.beginWork("artwork-decode")
                defer { IOSPerformanceTrace.endWork("artwork-decode") }
                guard !Task.isCancelled else {
                    await limiter.release()
                    return nil
                }

                let decoded: CGImage? = autoreleasepool { () -> CGImage? in
                    guard !Task.isCancelled else { return nil }
                    return decodeOperation(key.url, key.maximumPixelSize)
                }
                let wasCancelled = Task.isCancelled
                await limiter.release()
                return wasCancelled ? nil : decoded
            }
            activeDecodeTasks[token] = task
            inFlight[key] = InFlight(
                token: token,
                generation: currentGeneration,
                task: task,
                consumers: [consumerID],
                didStoreResult: false
            )
            requestToken = token
            requestGeneration = currentGeneration
            decodeTask = task
        }

        return await withTaskCancellationHandler {
            let decoded = await decodeTask.value
            decodeDidFinish(token: requestToken)
            // The cancellation handler must hop back to this actor. The decode
            // can finish before that hop runs, so inspect the consumer task
            // synchronously before any result is allowed into the cache.
            if Task.isCancelled {
                cancelRequest(
                    for: key,
                    token: requestToken,
                    generation: requestGeneration,
                    consumerID: consumerID
                )
                return nil
            }
            return completeRequest(
                for: key,
                token: requestToken,
                generation: requestGeneration,
                consumerID: consumerID,
                decoded: decoded
            )
        } onCancel: {
            Task {
                await self.cancelRequest(
                    for: key,
                    token: requestToken,
                    generation: requestGeneration,
                    consumerID: consumerID
                )
            }
        }
    }

    func removeAll() async {
        let task = beginPurgeIfNeeded()
        await task.value
    }

    /// Cancels every decode and waits only for the launch-response budget.
    /// ImageIO itself is synchronous, so a rare over-budget tail is kept in a
    /// tracked purge task while the cache remains closed to new requests.
    @discardableResult
    func suspendForGameplay(maximumWait: Duration = .milliseconds(150)) async -> Bool {
        // Keep a small LRU working set for the return to Library. Real memory
        // pressure still purges everything through removeAll(). No decode is
        // left running alongside the engine.
        let task = beginPurgeIfNeeded(retainingCachedBytes: min(maximumCost, 8 * 1_024 * 1_024))
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: maximumWait)
        while !task.isCancelled, isPurging, clock.now < deadline {
            do {
                try await Task.sleep(for: .milliseconds(10))
            } catch {
                return !isPurging
            }
        }
        return !isPurging
    }

    /// Waits for a previously started purge without opening the cache early.
    /// Callers use this before remounting artwork so a cancelled launch cannot
    /// leave a stable SwiftUI request holding a transient `nil` result.
    func waitUntilReady() async {
        if let purgeTask {
            await purgeTask.value
        }
    }

#if DEBUG
    func isPurgingForTesting() -> Bool {
        isPurging
    }
#endif

    private func beginPurgeIfNeeded(retainingCachedBytes: Int = 0) -> Task<Void, Never> {
        // Trim even when a previous drain is in flight: a subsequent memory
        // warning must not inherit the gameplay retention allowance.
        while !order.isEmpty && (retainingCachedBytes == 0 || totalCost > retainingCachedBytes || order.count > 8) {
            let oldest = order.removeFirst()
            images.removeValue(forKey: oldest)
            totalCost -= costs.removeValue(forKey: oldest) ?? 0
        }
        if let purgeTask { return purgeTask }
        isPurging = true
        generation &+= 1
        let tasks = Array(activeDecodeTasks.values)
        for task in tasks {
            task.cancel()
        }
        inFlight.removeAll()
        let purgeGeneration = generation
        let task = Task { [weak self] in
            for task in tasks {
                _ = await task.value
            }
            await self?.finishPurge(generation: purgeGeneration)
        }
        purgeTask = task
        return task
    }

    private func finishPurge(generation purgeGeneration: UInt64) {
        guard purgeGeneration == generation else { return }
        activeDecodeTasks.removeAll()
        isPurging = false
        purgeTask = nil
        applyPendingConfigurationIfPossible()
    }

    func prefetch(
        urls: [URL],
        maximumPixelSize: Int,
        limit: Int
    ) async {
        guard limit > 0 else { return }
        for url in urls.prefix(limit) {
            guard !Task.isCancelled else { return }
            _ = await image(at: url, maximumPixelSize: maximumPixelSize)
        }
    }

    private func completeRequest(
        for key: Key,
        token: UUID,
        generation requestGeneration: UInt64,
        consumerID: UUID,
        decoded: CGImage?
    ) -> CGImage? {
        guard var request = inFlight[key],
              request.token == token,
              request.generation == requestGeneration,
              request.consumers.remove(consumerID) != nil else {
            return nil
        }

        if !request.didStoreResult {
            if requestGeneration == generation, let decoded {
                store(decoded, for: key)
            }
            request.didStoreResult = true
        }

        if request.consumers.isEmpty {
            inFlight.removeValue(forKey: key)
        } else {
            inFlight[key] = request
        }
        return requestGeneration == generation ? decoded : nil
    }

    private func cancelRequest(
        for key: Key,
        token: UUID,
        generation requestGeneration: UInt64,
        consumerID: UUID
    ) {
        guard var request = inFlight[key],
              request.token == token,
              request.generation == requestGeneration,
              request.consumers.remove(consumerID) != nil else {
            return
        }

        if request.consumers.isEmpty {
            request.task.cancel()
            inFlight.removeValue(forKey: key)
        } else {
            inFlight[key] = request
        }
    }

    private func decodeDidFinish(token: UUID) {
        activeDecodeTasks.removeValue(forKey: token)
        applyPendingConfigurationIfPossible()
    }

    private func applyPendingConfigurationIfPossible() {
        guard !isPurging, activeDecodeTasks.isEmpty,
              let pendingConfiguration else { return }
        self.pendingConfiguration = nil
        maximumCount = pendingConfiguration.maximumCount
        maximumCost = pendingConfiguration.maximumCost
        applyDecodeLimit(pendingConfiguration.maximumConcurrentDecodes)
        evictIfNeeded()
    }

    private func applyDecodeLimit(_ maximumConcurrentDecodes: Int) {
        self.maximumConcurrentDecodes = maximumConcurrentDecodes
        decodeLimiter = IOSArtworkDecodeLimiter(
            maximumConcurrentDecodes: maximumConcurrentDecodes
        )
    }

    private func makeKey(url: URL, maximumPixelSize: Int) -> Key {
        Key(
            url: url.standardizedFileURL,
            maximumPixelSize: max(256, min(maximumPixelSize, 1_024))
        )
    }

    private func store(_ decoded: CGImage, for key: Key) {
        let cost = decoded.bytesPerRow.multipliedReportingOverflow(by: decoded.height)
        let decodedCost = cost.overflow ? maximumCost : min(cost.partialValue, maximumCost)
        if let previousCost = costs[key] {
            totalCost -= previousCost
        }
        images[key] = decoded
        costs[key] = decodedCost
        totalCost += decodedCost
        touch(key)
        evictIfNeeded()
    }

    private func touch(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    private func evictIfNeeded() {
        while (order.count > maximumCount || totalCost > maximumCost),
              let oldest = order.first {
            order.removeFirst()
            images.removeValue(forKey: oldest)
            totalCost -= costs.removeValue(forKey: oldest) ?? 0
        }
    }

#if DEBUG
    func consumerCountForTesting(at url: URL, maximumPixelSize: Int) -> Int {
        let key = makeKey(url: url, maximumPixelSize: maximumPixelSize)
        return inFlight[key]?.consumers.count ?? 0
    }

    func cachedImageCountForTesting() -> Int {
        images.count
    }


    func activeDecodeCountForTesting() -> Int {
        activeDecodeTasks.count
    }
#endif

    nonisolated private static func decodeImage(
        at url: URL,
        maximumPixelSize: Int
    ) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [
            kCGImageSourceShouldCache: false,
        ] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
