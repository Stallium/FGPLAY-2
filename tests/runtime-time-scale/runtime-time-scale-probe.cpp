#include <atomic>
#include <cassert>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <limits>
#include <mutex>
#include <thread>

#include "../../src/runtime_timescale.h"

static bool approximatelyEqual(double lhs, double rhs)
{
    return std::fabs(lhs - rhs) < 0.000000001;
}

static void assertRationalTickSchedule(
    std::uint64_t frequency,
    std::uint32_t nominalFramesPerSecond,
    int milliscale
) {
    RuntimeTickSchedule schedule;
    schedule.configure(
        frequency,
        nominalFramesPerSecond,
        milliscale
    );

    const std::uint64_t intervalCount =
        static_cast<std::uint64_t>(nominalFramesPerSecond) *
        static_cast<std::uint64_t>(milliscale);
    const std::uint64_t expectedCycleTicks = frequency * 1000;
    std::uint64_t totalTicks = 0;
    std::uint64_t minimumInterval =
        std::numeric_limits<std::uint64_t>::max();
    std::uint64_t maximumInterval = 0;

    for (std::uint64_t index = 0; index < intervalCount; ++index) {
        const std::uint64_t interval = schedule.nextIntervalTicks();
        totalTicks += interval;
        minimumInterval = interval < minimumInterval
            ? interval
            : minimumInterval;
        maximumInterval = interval > maximumInterval
            ? interval
            : maximumInterval;
    }

    assert(totalTicks == expectedCycleTicks);
    assert(maximumInterval - minimumInterval <= 1);
    assert(maximumInterval == schedule.maximumIntervalTicks());

    // The carried remainder returns to zero after one denominator cycle, so a
    // second cycle is bit-for-bit drift free.
    totalTicks = 0;
    for (std::uint64_t index = 0; index < intervalCount; ++index)
        totalTicks += schedule.nextIntervalTicks();
    assert(totalTicks == expectedCycleTicks);
}

static void assertOneSecondRuntimeContract(
    std::uint64_t frequency,
    std::uint32_t nominalFramesPerSecond,
    int milliscale
) {
    RuntimeTickSchedule schedule;
    schedule.configure(
        frequency,
        nominalFramesPerSecond,
        milliscale
    );
    RuntimeTimeScalePacer pacer;
    assert(pacer.setMilliscale(milliscale));

    const std::uint64_t simulationFrames =
        static_cast<std::uint64_t>(nominalFramesPerSecond) *
        static_cast<std::uint64_t>(milliscale) / 1000;
    std::uint64_t elapsedTicks = 0;
    double logicalSeconds = 0.0;

    for (std::uint64_t frame = 0; frame < simulationFrames; ++frame) {
        const std::uint64_t interval = schedule.nextIntervalTicks();
        elapsedTicks += interval;
        logicalSeconds += pacer.logicalDeltaSeconds(
            static_cast<double>(interval) /
            static_cast<double>(frequency));
    }

    assert(elapsedTicks == frequency);
    assert(approximatelyEqual(
        logicalSeconds,
        static_cast<double>(milliscale) / 1000.0));
}

static bool modeledTickIntervalsAreUniform(
    int milliscale,
    bool forceExternalVSync
) {
    const std::uint64_t frequency = 120000;
    const std::uint32_t nominalFramesPerSecond = 60;
    const std::uint64_t displayInterval =
        frequency / nominalFramesPerSecond;
    const std::uint64_t simulationFrames =
        static_cast<std::uint64_t>(nominalFramesPerSecond) *
        static_cast<std::uint64_t>(milliscale) / 1000;

    RuntimeTickSchedule schedule;
    schedule.configure(
        frequency,
        nominalFramesPerSecond,
        milliscale
    );
    const int appliedSwapInterval =
        RuntimePresentationPacingPolicy::requiredSwapInterval(
            milliscale, true, true);
    std::uint64_t idealDeadline = 0;
    std::uint64_t previousCompletion = 0;
    std::uint64_t minimumInterval =
        std::numeric_limits<std::uint64_t>::max();
    std::uint64_t maximumInterval = 0;

    for (std::uint64_t frame = 0; frame < simulationFrames; ++frame) {
        idealDeadline += schedule.nextIntervalTicks();
        std::uint64_t completion =
            idealDeadline > previousCompletion
                ? idealDeadline
                : previousCompletion;
        const bool externallyPaced =
            forceExternalVSync ||
            RuntimePresentationPacingPolicy::usesExternalVSync(
                milliscale,
                true,
                true,
                appliedSwapInterval);
        if (externallyPaced) {
            completion =
                ((completion + displayInterval - 1) /
                 displayInterval) * displayInterval;
        }

        const std::uint64_t interval =
            completion - previousCompletion;
        minimumInterval = interval < minimumInterval
            ? interval
            : minimumInterval;
        maximumInterval = interval > maximumInterval
            ? interval
            : maximumInterval;
        previousCompletion = completion;
    }

    if (!forceExternalVSync)
        assert(previousCompletion == frequency);
    return maximumInterval - minimumInterval <= 1;
}

static void assertOrganicTerminationPublishesNormalAndWakesWaiters()
{
    RuntimeTimeScaleRequestLedger ledger;
    const RuntimeTimeScaleRequestResult turbo = ledger.request(2000);
    assert(turbo.requiresApplication);
    assert(ledger.acknowledgeApplied(turbo.snapshot));
    assert(ledger.appliedMilliscale() == 2000);

    const std::uint64_t turboGeneration =
        ledger.appliedGeneration();
    std::atomic<int> readback(2000);
    std::mutex mutex;
    std::condition_variable appliedCV;
    bool waiterReady = false;
    bool waiterWoke = false;

    std::thread waiter([&] {
        std::unique_lock<std::mutex> lock(mutex);
        waiterReady = true;
        appliedCV.notify_all();
        waiterWoke = appliedCV.wait_for(
            lock,
            std::chrono::seconds(1),
            [&] {
                return
                    ledger.appliedGeneration() >=
                        turboGeneration + 1 &&
                    readback.load(std::memory_order_acquire) == 1000;
            });
    });

    RuntimeTimeScaleRequestSnapshot termination;
    {
        std::unique_lock<std::mutex> lock(mutex);
        const bool waiterStarted = appliedCV.wait_for(
            lock,
            std::chrono::seconds(1),
            [&] { return waiterReady; });
        assert(waiterStarted);

        // This is the bridge's non-blocking organic-termination transaction:
        // supersede x2 and publish x1 while holding the same mutex observed by
        // request admission and wait predicates.
        termination = ledger.forceNormalApplied();
        readback.store(1000, std::memory_order_release);
    }
    appliedCV.notify_all();

    // The engine-terminated callback fires only after the transaction above.
    const int callbackReadback =
        readback.load(std::memory_order_acquire);
    bool callbackLedgerIsCoherent = false;
    {
        std::lock_guard<std::mutex> lock(mutex);
        callbackLedgerIsCoherent =
            ledger.requestedSnapshot().milliscale == 1000 &&
            ledger.appliedMilliscale() == 1000 &&
            ledger.requestedGeneration() == termination.generation &&
            ledger.appliedGeneration() == termination.generation;
    }

    waiter.join();
    assert(waiterWoke);
    assert(callbackReadback == 1000);
    assert(callbackLedgerIsCoherent);
    assert(termination.milliscale == 1000);
    assert(termination.generation == turboGeneration + 1);
    assert(!ledger.acknowledgeApplied(turbo.snapshot));

    // A request admitted after termination is forced to normal by the bridge.
    // Since x1 is already applied, it remains a coherent synchronous no-op.
    const RuntimeTimeScaleRequestResult postTermination =
        ledger.request(1000);
    assert(!postTermination.requiresApplication);
    assert(ledger.requestedSnapshot().milliscale == 1000);
    assert(ledger.appliedMilliscale() == 1000);
    assert(ledger.requestedGeneration() ==
           ledger.appliedGeneration());
}

// System.uptime game clock: wall time at x1, N seconds per real second at
// xN, continuous across changes, monotonic, and interruptions count at x1.
static void assertGameClock()
{
    RuntimeGameClock clock;
    assert(clock.now(9.5) == 9.5);

    clock.setMilliscale(4000, 10.0);
    assert(approximatelyEqual(clock.now(10.0), 10.0));
    // 160 ticks per real second at x4 for a 40 FPS game: each tick advances
    // one nominal frame (25 ms) of game time.
    assert(approximatelyEqual(clock.now(10.0 + 1.0 / 160.0), 10.025));
    assert(approximatelyEqual(clock.now(11.0), 14.0));

    // Back to x1 with no jump.
    clock.setMilliscale(1000, 11.0);
    assert(approximatelyEqual(clock.now(11.0), 14.0));
    assert(approximatelyEqual(clock.now(12.0), 15.0));

    // A pause that forced x1: the gap after the last frame (fold point) is
    // real time, not replayed at the old factor.
    clock.setMilliscale(2000, 12.0);
    clock.setMilliscale(1000, 12.5);
    assert(approximatelyEqual(clock.now(72.5), 76.0));

    // Interruptions while fast: the gap counts at x1.
    clock.setMilliscale(3000, 80.0);
    const double before = clock.now(81.0);
    clock.countRealGap(81.0, 91.0);
    assert(approximatelyEqual(clock.now(91.0), before + 10.0));
    assert(approximatelyEqual(clock.now(92.0), before + 13.0));

    // Never backwards, whatever the order of changes.
    RuntimeGameClock random;
    double wall = 0.0;
    double previous = random.now(wall);
    const int factors[] = {1000, 1250, 1500, 2000, 3000, 4000};
    unsigned int seed = 12345;
    for (int step = 0; step < 100000; ++step) {
        seed = seed * 1103515245u + 12345u;
        wall += static_cast<double>(seed % 1000) / 100000.0;
        if (seed % 7 == 0)
            random.setMilliscale(factors[(seed >> 8) % 6], wall - static_cast<double>(seed % 3) * 0.001);
        else if (seed % 11 == 0)
            random.countRealGap(wall - 0.002, wall);
        const double current = random.now(wall);
        assert(current >= previous);
        previous = current;
    }
}

int main()
{
    assertGameClock();
    RuntimeTimeScalePacer pacer;
    assert(pacer.milliscale() == 1000);
    assert(RuntimeTimeScalePacer::hasControllableSimulationClock(
        false, false));
    assert(RuntimeTimeScalePacer::hasControllableSimulationClock(
        true, true));
    assert(!RuntimeTimeScalePacer::hasControllableSimulationClock(
        true, false));
    assert(approximatelyEqual(
        pacer.nominalLogicalTickSeconds(40), 0.025));
    assert(approximatelyEqual(
        pacer.logicalDeltaSeconds(0.025), 0.025));

    assert(pacer.setMilliscale(1250));
    assert(approximatelyEqual(
        pacer.nominalLogicalTickSeconds(40), 0.025));
    assert(approximatelyEqual(
        pacer.logicalDeltaSeconds(0.020), 0.025));

    assert(pacer.setMilliscale(1500));
    assert(approximatelyEqual(
        pacer.logicalDeltaSeconds(1.0 / 60.0), 0.025));

    assert(pacer.setMilliscale(2000));
    assert(approximatelyEqual(
        pacer.logicalDeltaSeconds(0.0125), 0.025));

    // At x2, 80 uniformly paced wall-clock ticks sum to one real second and
    // exactly two logical seconds. This is global turbo parity for delta- and
    // frame-driven scripts, not an N-squared time advance.
    double logicalSecond = 0.0;
    for (int frame = 0; frame < 80; ++frame)
        logicalSecond += pacer.logicalDeltaSeconds(0.0125);
    assert(approximatelyEqual(logicalSecond, 2.0));

    assert(pacer.setMilliscale(3000));
    assert(approximatelyEqual(
        pacer.logicalDeltaSeconds(1.0 / 120.0), 0.025));
    assert(pacer.setMilliscale(4000));
    assert(approximatelyEqual(
        pacer.logicalDeltaSeconds(0.00625), 0.025));
    assert(pacer.setMilliscale(2000));

    assertRationalTickSchedule(1000003, 40, 1000);
    assertRationalTickSchedule(1000003, 59, 1250);
    assertRationalTickSchedule(1000003, 60, 1500);
    assertRationalTickSchedule(1000003, 40, 2000);
    assertRationalTickSchedule(1000003, 60, 3000);
    assertRationalTickSchedule(1000003, 40, 4000);
    assertOneSecondRuntimeContract(1000003, 40, 1000);
    assertOneSecondRuntimeContract(1000003, 40, 1250);
    assertOneSecondRuntimeContract(1000003, 40, 1500);
    assertOneSecondRuntimeContract(1000003, 40, 2000);
    assertOneSecondRuntimeContract(1000003, 40, 3000);
    assertOneSecondRuntimeContract(1000003, 40, 4000);

    assert(RuntimePresentationPacingPolicy::requiredSwapInterval(
        1000, true, true) == 1);
    assert(RuntimePresentationPacingPolicy::requiredSwapInterval(
        1000, false, true) == 0);
    assert(RuntimePresentationPacingPolicy::requiredSwapInterval(
        1250, true, true) == 0);
    assert(RuntimePresentationPacingPolicy::requiredSwapInterval(
        1500, true, true) == 0);
    assert(RuntimePresentationPacingPolicy::requiredSwapInterval(
        2000, true, true) == 0);
    assert(RuntimePresentationPacingPolicy::requiredSwapInterval(
        4000, true, true) == 0);
    assert(!RuntimePresentationPacingPolicy::usesExternalVSync(
        1250, true, true, 1));

    // The model reproduces the former bug: forcing blocking 60 Hz VSync onto
    // fractional turbo produces partial/zero catch-up intervals. The selected
    // policy keeps x1 externally paced only when clocks match and gives every
    // turbo factor a non-blocking swap plus uniform rational deadlines.
    assert(modeledTickIntervalsAreUniform(1000, false));
    assert(modeledTickIntervalsAreUniform(1250, false));
    assert(modeledTickIntervalsAreUniform(1500, false));
    assert(modeledTickIntervalsAreUniform(2000, false));
    assert(modeledTickIntervalsAreUniform(3000, false));
    assert(modeledTickIntervalsAreUniform(4000, false));
    assert(!modeledTickIntervalsAreUniform(1250, true));
    assert(!modeledTickIntervalsAreUniform(1500, true));
    assert(!modeledTickIntervalsAreUniform(2000, true));

    assert(!pacer.setMilliscale(1750));
    assert(pacer.milliscale() == 1000);
    assert(!pacer.setMilliscale(5000));
    assert(pacer.milliscale() == 1000);

    assert(pacer.nominalLogicalTickSeconds(0) == 0.0);
    assert(pacer.nominalLogicalTickSeconds(-1) == 0.0);

    RuntimeTimeScaleRequestLedger ledger;
    assert(ledger.appliedMilliscale() == 1000);
    assert(ledger.requestedGeneration() == 0);
    assert(ledger.appliedGeneration() == 0);

    const RuntimeTimeScaleRequestResult turbo = ledger.request(2000);
    assert(turbo.requiresApplication);
    assert(ledger.appliedMilliscale() == 1000);
    assert(ledger.appliedGeneration() == 0);

    // A rollback to the currently applied value is *not* acknowledged as a
    // no-op while the older turbo generation may already be in flight.
    const RuntimeTimeScaleRequestResult rollback = ledger.request(1000);
    assert(rollback.requiresApplication);
    assert(ledger.appliedMilliscale() == 1000);
    assert(ledger.appliedGeneration() == 0);

    // Once reset is requested, the older turbo snapshot is stale and must not
    // be published or allowed to own a later simulation tick.
    assert(!ledger.acknowledgeApplied(turbo.snapshot));
    assert(ledger.appliedMilliscale() == 1000);
    assert(ledger.appliedGeneration() == 0);
    assert(ledger.acknowledgeApplied(rollback.snapshot));
    assert(ledger.appliedMilliscale() == 1000);
    assert(ledger.appliedGeneration() == rollback.snapshot.generation);

    // With no pending request, asking for x1 again is a genuine synchronous
    // no-op and may safely advance both generations.
    const RuntimeTimeScaleRequestResult same = ledger.request(1000);
    assert(!same.requiresApplication);
    assert(ledger.requestedGeneration() == same.snapshot.generation);
    assert(ledger.appliedGeneration() == same.snapshot.generation);
    assert(!ledger.acknowledgeApplied(turbo.snapshot));

    ledger.reset();
    assert(ledger.appliedMilliscale() == 1000);
    assert(ledger.requestedGeneration() == 0);
    assert(ledger.appliedGeneration() == 0);

    // If the platform cannot install a non-blocking swap, Graphics applies
    // x1 under the same current generation. Host readback then rejects turbo
    // instead of confirming a jittering clock.
    RuntimeTimeScaleRequestLedger swapFailureLedger;
    const RuntimeTimeScaleRequestResult fractionalTurbo =
        swapFailureLedger.request(1250);
    RuntimeTimeScaleRequestSnapshot failClosed =
        fractionalTurbo.snapshot;
    failClosed.milliscale = 1000;
    assert(swapFailureLedger.acknowledgeApplied(failClosed));
    assert(swapFailureLedger.appliedMilliscale() == 1000);

    assertOrganicTerminationPublishesNormalAndWakesWaiters();
    return 0;
}
