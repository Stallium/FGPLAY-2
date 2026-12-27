#ifndef RUNTIME_TIMESCALE_H
#define RUNTIME_TIMESCALE_H

#include <algorithm>
#include <cstdint>
#include <mutex>

// Deterministic, dependency-free policy shared by the iOS bridge and graphics
// thread. Milliscale avoids floating-point persistence/drift and deliberately
// exposes only a closed set of factors: x1.25/x1.5 (kept for older hosts) and
// the host's fast-forward speeds x2, x3 and x4.
class RuntimeTimeScalePacer
{
public:
    RuntimeTimeScalePacer()
        : milliscale_(1000)
    {}

    static bool supports(int milliscale)
    {
        return milliscale == 1000 ||
               milliscale == 1250 ||
               milliscale == 1500 ||
               milliscale == 2000 ||
               milliscale == 3000 ||
               milliscale == 4000;
    }

    // Turbo removes a blocking presentation clock, so a disabled software
    // limiter may remain uncapped only at x1 and must reject every turbo ACK.
    static bool hasControllableSimulationClock(
        bool limiterDisabled,
        bool forceSoftwarePacing
    ) {
        return !limiterDisabled || forceSoftwarePacing;
    }

    bool setMilliscale(int requestedMilliscale)
    {
        const bool supported = supports(requestedMilliscale);
        milliscale_ = supported ? requestedMilliscale : 1000;
        return supported;
    }

    int milliscale() const
    {
        return milliscale_;
    }

    double multiplier() const
    {
        return static_cast<double>(milliscale_) / 1000.0;
    }

    // One multiplication converts measured wall time into logical game time.
    // Since turbo also executes more simulation ticks, summing this value over
    // one real second advances delta-driven and frame-driven code by the same
    // certified factor (N seconds, never N squared).
    double logicalDeltaSeconds(double wallSeconds) const
    {
        return wallSeconds * multiplier();
    }

    // A simulation tick always represents one nominal RGSS frame in logical
    // time. This fallback is used only when a transition invalidates the
    // measured wall-clock interval.
    double nominalLogicalTickSeconds(int nominalFramesPerSecond) const
    {
        if (nominalFramesPerSecond <= 0)
            return 0.0;

        return 1.0 / static_cast<double>(nominalFramesPerSecond);
    }

private:
    int milliscale_;
};

// Game time returned by System.uptime and System.delta. Pokemon Essentials
// v21 (and other modern scripts) time walking, waits, text and animations
// with System.uptime, so extra simulation ticks alone do not make them
// faster. This clock equals wall time until the first speed change and then
// advances N game seconds per real second at xN. Every change folds the
// elapsed segment at the old factor first, so the clock is continuous and
// never goes backwards. Reads come from Ruby threads while the graphics
// thread changes the factor, hence the lock.
class RuntimeGameClock
{
public:
    RuntimeGameClock()
        : base_(0.0), anchorWall_(0.0), lastReturned_(0.0), milliscale_(1000)
    {}

    double now(double wallSeconds) const
    {
        std::lock_guard<std::mutex> lock(mutex_);
        // Scripts may have read the clock between the fold point and the
        // change itself; never hand them an earlier value.
        lastReturned_ = std::max(nowLocked(wallSeconds), lastReturned_);
        return lastReturned_;
    }

    // `foldWallSeconds` ends the segment timed at the old factor; later
    // wall time counts at the new one.
    void setMilliscale(int milliscale, double foldWallSeconds)
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (milliscale == milliscale_)
            return;
        base_ = std::max(nowLocked(foldWallSeconds), lastReturned_);
        anchorWall_ = std::max(foldWallSeconds, anchorWall_);
        milliscale_ = RuntimeTimeScalePacer::supports(milliscale) ? milliscale : 1000;
    }

    // An interruption (keyboard, screenshot, pause) is real time, not
    // fast-forwarded game time: count [from, to] at x1.
    void countRealGap(double fromWallSeconds, double toWallSeconds)
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (toWallSeconds <= fromWallSeconds || milliscale_ == 1000)
            return;
        base_ = std::max(nowLocked(fromWallSeconds), lastReturned_) +
                std::max(toWallSeconds - std::max(fromWallSeconds, anchorWall_), 0.0);
        anchorWall_ = std::max(toWallSeconds, anchorWall_);
    }

private:
    double nowLocked(double wallSeconds) const
    {
        const double elapsed = std::max(wallSeconds - anchorWall_, 0.0);
        return base_ + elapsed * (static_cast<double>(milliscale_) / 1000.0);
    }

    mutable std::mutex mutex_;
    double base_;
    double anchorWall_;
    mutable double lastReturned_;
    int milliscale_;
};

// Rational simulation clock kept separate from the presentation fraction.
// The period is frequency * 1000 / (nominalFPS * milliscale). Carrying the
// division remainder prevents long-run drift for 59/60 Hz and x1.25/x1.5.
class RuntimeTickSchedule
{
public:
    RuntimeTickSchedule()
        : baseIntervalTicks_(1),
          remainderTicks_(0),
          denominator_(1),
          accumulatedRemainder_(0)
    {}

    void configure(
        std::uint64_t frequency,
        std::uint32_t nominalFramesPerSecond,
        int milliscale
    ) {
        const std::uint64_t safeFrequency = frequency > 0 ? frequency : 1;
        const std::uint64_t safeFramesPerSecond =
            nominalFramesPerSecond > 0 ? nominalFramesPerSecond : 1;
        const std::uint64_t safeMilliscale =
            RuntimeTimeScalePacer::supports(milliscale)
                ? static_cast<std::uint64_t>(milliscale)
                : 1000;
        const std::uint64_t numerator = safeFrequency * 1000;

        denominator_ = safeFramesPerSecond * safeMilliscale;
        baseIntervalTicks_ = numerator / denominator_;
        remainderTicks_ = numerator % denominator_;
        if (baseIntervalTicks_ == 0) {
            baseIntervalTicks_ = 1;
            remainderTicks_ = 0;
            denominator_ = 1;
        }
        accumulatedRemainder_ = 0;
    }

    void resetPhase()
    {
        accumulatedRemainder_ = 0;
    }

    std::uint64_t nextIntervalTicks()
    {
        std::uint64_t interval = baseIntervalTicks_;
        accumulatedRemainder_ += remainderTicks_;
        if (accumulatedRemainder_ >= denominator_) {
            ++interval;
            accumulatedRemainder_ -= denominator_;
        }
        return interval;
    }

    std::uint64_t maximumIntervalTicks() const
    {
        return baseIntervalTicks_ + (remainderTicks_ > 0 ? 1 : 0);
    }

private:
    std::uint64_t baseIntervalTicks_;
    std::uint64_t remainderTicks_;
    std::uint64_t denominator_;
    std::uint64_t accumulatedRemainder_;
};

// A blocking VSync cannot uniformly pace fractional turbo ticks: 75 Hz
// simulation over a 60 Hz display necessarily produces alternating partial
// intervals. Therefore external presentation pacing is legal only for normal
// speed with an exactly matching display clock. Every other mode requires a
// non-blocking swap and lets RuntimeTickSchedule own all simulation deadlines.
//
// ANGLE's Metal backend on iOS has no displaySyncEnabled: eglSwapInterval(1)
// is accepted but does not wait for VSync. "External" pacing then degrades
// into blocking on nextDrawable (two to three frames of latency and catch-up
// bursts). On iOS the software clock, phase-locked to the CADisplayLink grid,
// is therefore always the single wait owner.
#ifndef RPGMR_EXTERNAL_VSYNC_AVAILABLE
#  if defined(__APPLE__)
#    include <TargetConditionals.h>
#  endif
#  if defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
#    define RPGMR_EXTERNAL_VSYNC_AVAILABLE 0
#  else
#    define RPGMR_EXTERNAL_VSYNC_AVAILABLE 1
#  endif
#endif

class RuntimePresentationPacingPolicy
{
public:
    static constexpr bool externalVSyncAvailable =
        RPGMR_EXTERNAL_VSYNC_AVAILABLE != 0;

    static int requiredSwapInterval(
        int milliscale,
        bool syncToRefreshRate,
        bool targetMatchesRefreshRate
    ) {
        return externalVSyncAvailable &&
               milliscale == 1000 &&
               syncToRefreshRate &&
               targetMatchesRefreshRate
            ? 1
            : 0;
    }

    static bool usesExternalVSync(
        int milliscale,
        bool syncToRefreshRate,
        bool targetMatchesRefreshRate,
        int appliedSwapInterval
    ) {
        return requiredSwapInterval(
                   milliscale,
                   syncToRefreshRate,
                   targetMatchesRefreshRate) == 1 &&
               appliedSwapInterval == 1;
    }

    // A failed switch to interval 1 can safely retain interval 0 and use the
    // software clock. A failed switch to 0 must never silently combine two
    // wait owners, even at normal speed (e.g. a 40 Hz game on 60 Hz).
    static bool hasSingleWaitOwner(int requiredInterval, int appliedInterval) {
        return appliedInterval == 0 || (requiredInterval == 1 && appliedInterval == 1);
    }

    static bool turboRequiresNonBlockingSwap(int milliscale)
    {
        return milliscale != 1000;
    }
};

struct RuntimeTimeScaleRequestSnapshot
{
    int milliscale;
    std::uint64_t generation;
};

struct RuntimeTimeScaleRequestResult
{
    RuntimeTimeScaleRequestSnapshot snapshot;
    bool requiresApplication;
};

// Generation ledger for the host/graphics-thread handshake. A request is not
// observable as applied until the graphics owner acknowledges the current
// generation after installing its effective value in RuntimeTimeScalePacer.
// The effective value may be x1 when a platform prerequisite fails, making host
// readback reject turbo without lying about the active clock. The one
// synchronous shortcut is a request for the already-applied value while no
// older request is pending; that is a real no-op, not optimistic readback.
class RuntimeTimeScaleRequestLedger
{
public:
    RuntimeTimeScaleRequestLedger()
        : requestedMilliscale_(1000),
          appliedMilliscale_(1000),
          requestGeneration_(0),
          appliedGeneration_(0)
    {}

    RuntimeTimeScaleRequestResult request(int requestedMilliscale)
    {
        const int normalized =
            RuntimeTimeScalePacer::supports(requestedMilliscale)
                ? requestedMilliscale
                : 1000;
        const bool alreadyApplied =
            requestGeneration_ == appliedGeneration_ &&
            appliedMilliscale_ == normalized;

        requestedMilliscale_ = normalized;
        ++requestGeneration_;
        if (alreadyApplied)
            appliedGeneration_ = requestGeneration_;

        RuntimeTimeScaleRequestResult result = {
            {requestedMilliscale_, requestGeneration_},
            !alreadyApplied
        };
        return result;
    }

    RuntimeTimeScaleRequestSnapshot requestedSnapshot() const
    {
        RuntimeTimeScaleRequestSnapshot snapshot = {
            requestedMilliscale_,
            requestGeneration_
        };
        return snapshot;
    }

    bool acknowledgeApplied(
        const RuntimeTimeScaleRequestSnapshot &snapshot
    ) {
        if (!RuntimeTimeScalePacer::supports(snapshot.milliscale) ||
            snapshot.generation != requestGeneration_ ||
            snapshot.generation < appliedGeneration_) {
            return false;
        }

        appliedMilliscale_ = snapshot.milliscale;
        appliedGeneration_ = snapshot.generation;
        return true;
    }

    // Engine teardown can outlive Graphics, so it cannot enqueue a normal
    // request and wait for the graphics owner to acknowledge it. Supersede
    // every in-flight generation and publish x1 as both requested and applied
    // in one ledger mutation. Keeping the generation monotonic also releases
    // waiters for an older request through their appliedGeneration predicate.
    RuntimeTimeScaleRequestSnapshot forceNormalApplied()
    {
        requestedMilliscale_ = 1000;
        appliedMilliscale_ = 1000;
        ++requestGeneration_;
        appliedGeneration_ = requestGeneration_;

        RuntimeTimeScaleRequestSnapshot snapshot = {
            requestedMilliscale_,
            requestGeneration_
        };
        return snapshot;
    }

    int appliedMilliscale() const
    {
        return appliedMilliscale_;
    }

    std::uint64_t requestedGeneration() const
    {
        return requestGeneration_;
    }

    std::uint64_t appliedGeneration() const
    {
        return appliedGeneration_;
    }

    void reset()
    {
        requestedMilliscale_ = 1000;
        appliedMilliscale_ = 1000;
        requestGeneration_ = 0;
        appliedGeneration_ = 0;
    }

private:
    int requestedMilliscale_;
    int appliedMilliscale_;
    std::uint64_t requestGeneration_;
    std::uint64_t appliedGeneration_;
};

// Engine-internal C++ coordination. This deliberately stays outside the
// host-facing C ABI in app_bridge.h.
namespace RuntimeTimeScaleBridge
{
RuntimeTimeScaleRequestSnapshot requestedSnapshot();
bool acknowledgeApplied(const RuntimeTimeScaleRequestSnapshot &snapshot);
void registerGraphicsThread();
void unregisterGraphicsThread();
}

#endif
