#ifndef RUNTIME_TIMESCALE_H
#define RUNTIME_TIMESCALE_H

#include <stdint.h>

/* Pure deterministic policy shared by the control and graphics threads.
 * Keeping it free of SDL/OpenAL dependencies makes the certified fractions
 * independently testable even when the full helper SDK is unavailable.
 * x2, x3 and x4 are the host's fast-forward speeds. */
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

	/* Turbo must have a real wall-clock pacer after VSync becomes
	 * non-blocking. A deliberately uncapped limiter is valid at x1, but it
	 * can never acknowledge a certified accelerated factor. */
	static bool hasControllableSimulationClock(
		bool limiterDisabled,
		bool forceSoftwarePacing)
	{
		return !limiterDisabled || forceSoftwarePacing;
	}

	/* Unsupported input always normalizes to 1x. The return value reports
	 * whether the exact requested factor belonged to the certified set. */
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

	/* A blocking swap can be the simulation clock only at normal speed. With
	 * turbo enabled, a single render/simulation thread cannot wait for a
	 * nominal-refresh VSync and still produce uniformly spaced N-times-faster
	 * simulation ticks. Turbo therefore requires a confirmed non-blocking
	 * swap interval and leaves every tick to RuntimeTickSchedule. */
	static int requiredSwapInterval(
		int milliscale,
		bool vsyncRequested,
		bool syncToRefreshRate)
	{
		return milliscale == 1000 &&
		       (vsyncRequested || syncToRefreshRate)
			? 1
			: 0;
	}

	bool allowsExternalPresentationClock(bool syncToRefreshRate) const
	{
		return milliscale_ == 1000 && syncToRefreshRate;
	}

	/* Convert the monotonic wall interval between two simulation ticks into
	 * elapsed game time. Turbo already shortens that wall interval by the
	 * same factor in RuntimeTickSchedule, so multiplying exactly once makes
	 * every nominal tick advance 1 / nominalFPS logical seconds.
	 *
	 * A scale transition, lifecycle resume, or safety reset invalidates the
	 * previous wall sample. In that case expose one nominal logical tick,
	 * never the wall time spent paused or waiting for the host handshake. */
	double logicalDeltaSeconds(
		double wallDeltaSeconds,
		uint32_t nominalFPS,
		bool hasContinuousWallSample) const
	{
		if (!hasContinuousWallSample)
			return nominalFPS > 0
				? 1.0 / static_cast<double>(nominalFPS)
				: 0.0;

		return wallDeltaSeconds > 0.0
			? wallDeltaSeconds * multiplier()
			: 0.0;
	}

private:
	int milliscale_;
};

/* Rational simulation clock. A separate clock from presentation is essential:
 * turbo changes how many RGSS ticks execute per wall-clock second, while
 * FastForwardCadence chooses which of them the screen shows.
 *
 * The period is frequency * 1000 / (nominalFPS * milliscale). Remainder
 * accumulation prevents 59/60 Hz and 1.25x/1.5x factors from drifting because
 * of an integer-tick truncation on every frame. */
class RuntimeTickSchedule
{
public:
	RuntimeTickSchedule()
	    : baseIntervalTicks_(1), remainderTicks_(0), denominator_(1),
	      accumulatedRemainder_(0)
	{}

	void configure(uint64_t frequency, uint32_t nominalFPS, int milliscale)
	{
		const uint64_t safeFrequency = frequency > 0 ? frequency : 1;
		const uint64_t safeFPS = nominalFPS > 0 ? nominalFPS : 1;
		const uint64_t safeMilliscale =
			RuntimeTimeScalePacer::supports(milliscale)
				? static_cast<uint64_t>(milliscale)
				: 1000;
		const uint64_t numerator = safeFrequency * 1000;
		denominator_ = safeFPS * safeMilliscale;
		baseIntervalTicks_ = numerator / denominator_;
		remainderTicks_ = numerator % denominator_;
		if (baseIntervalTicks_ == 0)
		{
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

	uint64_t nextIntervalTicks()
	{
		uint64_t interval = baseIntervalTicks_;
		accumulatedRemainder_ += remainderTicks_;
		if (accumulatedRemainder_ >= denominator_)
		{
			++interval;
			accumulatedRemainder_ -= denominator_;
		}
		return interval;
	}

	uint64_t maximumIntervalTicks() const
	{
		return baseIntervalTicks_ + (remainderTicks_ > 0 ? 1 : 0);
	}

private:
	uint64_t baseIntervalTicks_;
	uint64_t remainderTicks_;
	uint64_t denominator_;
	uint64_t accumulatedRemainder_;
};

#endif
