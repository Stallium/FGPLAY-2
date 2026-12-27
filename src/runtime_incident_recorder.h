#ifndef RPGMR_RUNTIME_INCIDENT_RECORDER_H
#define RPGMR_RUNTIME_INCIDENT_RECORDER_H

#include <array>
#include <cstdint>
#include <vector>

// Wall-clock observations only. Render is a subset of update-before-pacing;
// neither outside-update nor swap latency is a CPU/GPU utilization measure.
struct RuntimeFrameSample {
    double time = 0, intervalMS = -1, outsideUpdateMS = -1;
    double updateBeforePacingMS = -1, renderMS = -1, limiterMS = -1;
    double gateMS = -1, swapMS = -1, updateMS = -1, tailMS = -1;
    double resourceMS = 0, gcMS = 0;
    // -1 when any observed GC entry lacks collecting-thread CPU coverage.
    double gcCPUMS = -1;
    std::uint64_t sequence = 0, segment = 0;
    unsigned int targetFPS = 0, flags = 0, resourceCount = 0, gcCount = 0;
    unsigned int gcCPUSamples = 0;
    int scale = 1000, refresh = 0, swapInterval = -1, thermal = 0, lowPower = 0;
};

class RuntimeIncidentRecorder {
public:
    enum Phase : unsigned int {
        Startup = 1, Transition = 2, Keyboard = 4, Boundary = 8,
        NoPresentation = 16, MultiplePresentations = 32, FailedSwap = 64
    };
    static constexpr std::size_t ringCapacity = 16384;
    static constexpr std::size_t episodeCapacity = 2048;
    static constexpr std::size_t episodeLimit = 3;
    struct Episode {
        std::vector<RuntimeFrameSample> frames;
        double trigger = 0;
        bool truncated = false;
    };

    void enable(bool value) {
        enabled = value;
        if (!value) {
            ring.clear();
            for (auto &episode : episodes) {
                episode.frames.clear(); episode.trigger = 0; episode.truncated = false;
            }
            count = head = episodeCount = 0;
            collecting = ringTruncated = false;
            nextTriggerTime = lowWindowStart = 0;
            lowWindowTicks = 0;
            return;
        }
        if (ring.empty()) ring.resize(ringCapacity);
        for (auto &episode : episodes) episode.frames.reserve(episodeCapacity);
    }
    bool isEnabled() const { return enabled; }
    const std::array<Episode, episodeLimit> &capturedEpisodes() const { return episodes; }
    std::size_t size() const { return episodeCount; }
    std::size_t bufferedFrames() const { return count; }
    bool bufferWasTruncated() const { return ringTruncated; }

    void record(RuntimeFrameSample sample) {
        if (!enabled) return;
        if (!count) lowWindowStart = sample.time;
        // Expiry uses elapsed time rather than an assumed frame rate.
        while (count && sample.time - ring[head].time > 60.0) pop();
        if (count == ringCapacity) { pop(); ringTruncated = true; }
        ring[(head + count) % ringCapacity] = sample;
        ++count;

        if (episodeCount && collecting) {
            auto &episode = episodes[episodeCount - 1];
            if (sample.time <= episode.trigger + 5.0) append(episode, sample);
            else collecting = false;
        }
        if ((sample.flags & ~NoPresentation) || !sample.targetFPS || sample.intervalMS <= 0) {
            lowWindowStart = sample.time;
            lowWindowTicks = 0;
            return;
        }
        const double expectedMS = 1000000.0 / (sample.targetFPS * sample.scale);
        const double effectiveFPS = sample.targetFPS * sample.scale / 1000.0;
        ++lowWindowTicks;
        const double windowSeconds = sample.time - lowWindowStart;
        const bool lowRate = windowSeconds >= 2.0 &&
            lowWindowTicks / windowSeconds < effectiveFPS * 0.95;
        if (windowSeconds >= 2.0) {
            lowWindowStart = sample.time;
            lowWindowTicks = 0;
        }
        if (collecting || episodeCount == episodeLimit ||
            sample.time < nextTriggerTime ||
            !(sample.intervalMS > expectedMS * 1.5 || lowRate)) return;

        auto &episode = episodes[episodeCount++];
        episode.trigger = sample.time;
        // Five seconds on either side, drawn from the retained 60-second ring.
        // Storage was reserved at session preparation; capture performs no I/O.
        for (std::size_t i = 0; i < count; ++i) {
            const auto &frame = ring[(head + i) % ringCapacity];
            if (sample.time - frame.time <= 5.0) append(episode, frame);
        }
        collecting = true;
        nextTriggerTime = sample.time + 10.0;
    }

private:
    static_assert(sizeof(RuntimeFrameSample) *
        (ringCapacity + episodeCapacity * episodeLimit) < 8 * 1024 * 1024,
        "The complete automatic frame capture must fit in 8 MiB");
    static void append(Episode &episode, const RuntimeFrameSample &frame) {
        if (episode.frames.size() < episodeCapacity) episode.frames.push_back(frame);
        else episode.truncated = true;
    }
    void pop() { head = (head + 1) % ringCapacity; --count; }
    bool enabled = false, collecting = false, ringTruncated = false;
    std::vector<RuntimeFrameSample> ring;
    std::array<Episode, episodeLimit> episodes;
    std::size_t head = 0, count = 0, episodeCount = 0;
    double nextTriggerTime = 0, lowWindowStart = 0;
    unsigned int lowWindowTicks = 0;
};
#endif
