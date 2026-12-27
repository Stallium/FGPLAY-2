#include <cassert>
#include <cmath>
#include <stdint.h>

#include "../../src/runtime_timescale.h"

struct OneWallSecondContract
{
	uint64_t simulationTicks;
	double logicalSeconds;
};

static OneWallSecondContract runOneWallSecond(int milliscale)
{
	const uint64_t frequency = 1000000;
	RuntimeTickSchedule schedule;
	schedule.configure(frequency, 40, milliscale);
	RuntimeTimeScalePacer pacer;
	pacer.setMilliscale(milliscale);

	uint64_t elapsed = 0;
	OneWallSecondContract result = {0, 0.0};
	for (;;)
	{
		const uint64_t interval = schedule.nextIntervalTicks();
		if (elapsed + interval > frequency)
			break;
		elapsed += interval;
		++result.simulationTicks;
		result.logicalSeconds += pacer.logicalDeltaSeconds(
			static_cast<double>(interval) /
				static_cast<double>(frequency),
			40,
			true
		);
	}
	assert(elapsed == frequency);
	return result;
}

static void assertOneWallSecondContract(
	int milliscale,
	uint64_t expectedSimulationTicks,
	double expectedLogicalSeconds)
{
	const OneWallSecondContract result = runOneWallSecond(milliscale);
	assert(result.simulationTicks == expectedSimulationTicks);
	assert(
		std::fabs(result.logicalSeconds - expectedLogicalSeconds) <
		0.0000001
	);
}

static void assertNoRationalDrift()
{
	const uint64_t frequency = 1000000;
	RuntimeTickSchedule schedule;
	schedule.configure(frequency, 59, 1500);
	uint64_t elapsed = 0;
	for (int tick = 0; tick < 177; ++tick)
		elapsed += schedule.nextIntervalTicks();
	assert(elapsed == frequency * 2);
}

static void assertUniformTurboIntervals(
	int milliscale,
	uint64_t expectedSimulationTicks)
{
	const uint64_t frequency = 1000000000;
	RuntimeTickSchedule schedule;
	schedule.configure(frequency, 60, milliscale);
	RuntimeTimeScalePacer pacer;
	assert(pacer.setMilliscale(milliscale));
	assert(!pacer.allowsExternalPresentationClock(true));
	assert(
		RuntimeTimeScalePacer::requiredSwapInterval(
			milliscale,
			true,
			true
		) == 0
	);

	uint64_t elapsed = 0;
	uint64_t minimumInterval = frequency;
	uint64_t maximumInterval = 0;
	uint64_t simulationTicks = 0;
	while (elapsed < frequency)
	{
		const uint64_t interval = schedule.nextIntervalTicks();
		elapsed += interval;
		minimumInterval = interval < minimumInterval
			? interval
			: minimumInterval;
		maximumInterval = interval > maximumInterval
			? interval
			: maximumInterval;
		++simulationTicks;
	}

	/* With VSync removed from the turbo clock, the rational limiter produces
	 * intervals that differ by at most one performance-counter tick. */
	assert(elapsed == frequency);
	assert(simulationTicks == expectedSimulationTicks);
	assert(maximumInterval - minimumInterval <= 1);
}

static void assertSwapIntervalTransitionPolicy()
{
	RuntimeTimeScalePacer pacer;
	assert(pacer.allowsExternalPresentationClock(true));
	assert(
		RuntimeTimeScalePacer::requiredSwapInterval(1000, true, true) == 1
	);
	assert(
		RuntimeTimeScalePacer::requiredSwapInterval(1000, false, false) == 0
	);

	assert(pacer.setMilliscale(1500));
	assert(!pacer.allowsExternalPresentationClock(true));
	assert(
		RuntimeTimeScalePacer::requiredSwapInterval(1500, true, true) == 0
	);

	assert(pacer.setMilliscale(1000));
	assert(pacer.allowsExternalPresentationClock(true));
	assert(
		RuntimeTimeScalePacer::requiredSwapInterval(1000, true, true) == 1
	);
}

static void assertScaleTransitionsDiscardWallDebt()
{
	RuntimeTimeScalePacer pacer;
	assert(pacer.setMilliscale(2000));

	/* A continuous 2x tick arrives after 1 / 80 wall seconds but advances
	 * one complete 1 / 40 logical frame. */
	assert(std::fabs(
		pacer.logicalDeltaSeconds(1.0 / 80.0, 40, true) -
		1.0 / 40.0
	) < 0.0000001);

	/* A fail-closed reset invalidates the old wall sample. Even if the host
	 * spent several seconds paused, the first x1 tick is nominal rather than
	 * importing that wall debt into game time. */
	assert(pacer.setMilliscale(1000));
	assert(std::fabs(
		pacer.logicalDeltaSeconds(5.0, 40, false) -
		1.0 / 40.0
	) < 0.0000001);
	assert(std::fabs(
		pacer.logicalDeltaSeconds(1.0 / 40.0, 40, true) -
		1.0 / 40.0
	) < 0.0000001);

	/* Activating turbo also rebases: the handshake delay is discarded and
	 * the first logical tick has the same nominal size as every later tick. */
	assert(pacer.setMilliscale(1500));
	assert(std::fabs(
		pacer.logicalDeltaSeconds(3.0, 40, false) -
		1.0 / 40.0
	) < 0.0000001);
	assert(std::fabs(
		pacer.logicalDeltaSeconds(1.0 / 60.0, 40, true) -
		1.0 / 40.0
	) < 0.0000001);
}

int main()
{
	RuntimeTimeScalePacer pacer;
	assert(pacer.milliscale() == 1000);
	assert(RuntimeTimeScalePacer::hasControllableSimulationClock(
		false, false));
	assert(RuntimeTimeScalePacer::hasControllableSimulationClock(
		true, true));
	assert(!RuntimeTimeScalePacer::hasControllableSimulationClock(
		true, false));

	assert(pacer.setMilliscale(1250));
	assert(pacer.multiplier() == 1.25);

	assert(pacer.setMilliscale(1500));

	assert(pacer.setMilliscale(2000));

	assert(pacer.setMilliscale(3000));

	assert(pacer.setMilliscale(4000));

	assert(!pacer.setMilliscale(1750));
	assert(pacer.milliscale() == 1000);

	/* The simulation clock must execute the exact certified number of ticks in
	 * one wall-clock second. A design that merely skips swaps while retaining a
	 * 40 Hz tick limiter fails these assertions for every turbo factor. */
	assertOneWallSecondContract(1000, 40, 1.0);
	assertOneWallSecondContract(1250, 50, 1.25);
	assertOneWallSecondContract(1500, 60, 1.5);
	assertOneWallSecondContract(2000, 80, 2.0);
	assertOneWallSecondContract(3000, 120, 3.0);
	assertOneWallSecondContract(4000, 160, 4.0);
	assertOneWallSecondContract(1750, 40, 1.0);
	assertNoRationalDrift();
	assertUniformTurboIntervals(1250, 75);
	assertUniformTurboIntervals(1500, 90);
	assertUniformTurboIntervals(2000, 120);
	assertUniformTurboIntervals(3000, 180);
	assertUniformTurboIntervals(4000, 240);
	assertSwapIntervalTransitionPolicy();
	assertScaleTransitionsDiscardWallDebt();
	return 0;
}
