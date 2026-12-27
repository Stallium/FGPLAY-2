#ifndef RPGMR_RUNTIME_FRAME_DIAGNOSTICS_H
#define RPGMR_RUNTIME_FRAME_DIAGNOSTICS_H

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>
#include "runtime_incident_recorder.h"

// Owned and sampled only by RGSS. Bounded wall-clock observations; a successful
// EGL swap is deliberately not labelled as proof of physical display delivery.
class RuntimeFrameDiagnostics {
public:
    RuntimeIncidentRecorder incidents;
    void configureAutomaticCapture(bool enabled) {
        if (incidents.isEnabled() != enabled) incidents.enable(enabled);
    }
    void context(unsigned int fps, int scale, int refresh, bool keyboard,
                 int thermal, int lowPower) {
        contextFPS = fps; contextScale = scale; contextRefresh = refresh;
        contextKeyboard = keyboard; contextThermal = thermal; contextLowPower = lowPower;
    }
    void markTransition() { pendingFlags |= RuntimeIncidentRecorder::Transition; }
    void activity(double resourcesMS, unsigned int resources, double gcMS, unsigned int gc,
                  double gcCPUMS = -1, unsigned int cpuSamples = 0) {
        automaticFrame.resourceMS = resourcesMS; automaticFrame.resourceCount = resources;
        automaticFrame.gcMS = gcMS; automaticFrame.gcCount = gc;
        automaticFrame.gcCPUMS = !gc ? 0 : cpuSamples == gc ? gcCPUMS : -1;
        automaticFrame.gcCPUSamples = cpuSamples;
    }
    struct CapturedSwap {
        double monotonicSeconds;
        double durationMS;
        std::uint64_t sequence;
        std::uint64_t segment;
        unsigned int targetFPS;
        int milliscale;
        bool succeeded;
        // Wall time, not CPU/GPU attribution. -1 means no enclosing update or
        // no valid observation (for example a transition or timing reset).
        std::uint64_t updateSequence;
        double outsideUpdateMS;
        double updateBeforePacingMS;
        double renderBeforePacingMS;
        double limiterWaitMS;
        double presentationGateMS;
        double updateTotalMS;
        double updateTailMS;
        int reportedRefreshRate;
        int appliedSwapInterval;
        bool externallyPaced;
        // Drained at update end; covers gap+update, not only this swap.
        double gcWallMS = -1, gcCPUMS = -1;
        unsigned int gcCount = 0, gcCPUSamples = 0;
        // The display link's grid when the frame was handed over: a refresh
        // instant and the time between refreshes. -1 means no grid.
        double refreshAnchorSeconds = -1, refreshPeriodMS = -1;
    };

    // Opt-in bounded diagnostic capture: no allocation or disk writes on the
    // normal frame path. Export occurs after gameplay ends, never during swap.
    void enableCapture(std::size_t limit) {
        captureLimit = std::min<std::size_t>(limit, 24000);
        captured.reserve(captureLimit);
    }
    const std::vector<CapturedSwap> &capturedSwaps() const { return captured; }
    bool captureWasTruncated() const { return captureTruncated; }
    bool isCapturing() const { return incidents.isEnabled() || (captureLimit && captured.size() < captureLimit); }
    void beginGraphicsUpdate(double now) {
        updateStarted = now;
        outsideUpdate = elapsedMS(updateEnded, now);
        if (quietUntil < 0) quietUntil = now + 2.0;
        automaticFrame = RuntimeFrameSample{};
        automaticFrame.time = now;
        automaticFrame.intervalMS = elapsedMS(lastUpdate, now);
        automaticFrame.outsideUpdateMS = outsideUpdate;
        automaticFrame.targetFPS = contextFPS;
        automaticFrame.scale = contextScale;
        automaticFrame.refresh = contextRefresh;
        automaticFrame.thermal = contextThermal;
        automaticFrame.lowPower = contextLowPower;
        automaticFrame.sequence = updates + 1;
        automaticFrame.segment = captureSegment;
        automaticFrame.flags = pendingFlags |
            (now < quietUntil ? RuntimeIncidentRecorder::Startup : 0) |
            (contextKeyboard ? RuntimeIncidentRecorder::Keyboard : 0);
        pendingFlags = 0; automaticSwapCount = 0;
        updateCaptureIndex = captured.size();
        updateSwapCount = 0;
        renderStarted = pacingStarted = -1;
    }
    void endGraphicsUpdate(double now) {
        if (updateStarted >= 0) {
            // A regular update presents once. Keep transitions/multiple swaps
            // unassociated rather than claiming the same total for each row.
            if (updateSwapCount == 1 && captured.size() == updateCaptureIndex + 1) {
                auto &frame = captured.back();
                frame.updateTotalMS = elapsedMS(updateStarted, now);
                frame.updateTailMS = elapsedMS(frame.monotonicSeconds, now);
                frame.gcWallMS = automaticFrame.gcMS;
                frame.gcCPUMS = automaticFrame.gcCPUMS;
                frame.gcCount = automaticFrame.gcCount;
                frame.gcCPUSamples = automaticFrame.gcCPUSamples;
            }
            automaticFrame.time = now;
            automaticFrame.updateMS = elapsedMS(updateStarted, now);
            automaticFrame.tailMS = automaticSwapCount == 1 ? elapsedMS(automaticLastSwap, now) : -1;
            if (!automaticSwapCount) automaticFrame.flags |= RuntimeIncidentRecorder::NoPresentation;
            if (automaticSwapCount > 1) automaticFrame.flags |= RuntimeIncidentRecorder::MultiplePresentations;
            incidents.record(automaticFrame);
            updateEnded = now;
        }
        updateStarted = renderStarted = pacingStarted = -1;
    }
    void beginRender(double now) { renderStarted = now; }
    void beginPacing(double now) { pacingStarted = now; }
    void captureWithoutSwap(double now, double began, int interval) {
        if (!incidents.isEnabled() || updateStarted < 0) return;
        automaticFrame.updateBeforePacingMS = elapsedMS(updateStarted, began);
        automaticFrame.renderMS = elapsedMS(renderStarted, began);
        automaticFrame.limiterMS = elapsedMS(began, now);
        automaticFrame.swapInterval = interval;
    }
    void captureSwap(double now, double durationMS, unsigned int targetFPS,
                     int milliscale, bool succeeded, double limiterWaitMS = -1,
                     double presentationGateMS = -1, int reportedRefreshRate = 0,
                     int appliedSwapInterval = -1, bool externallyPaced = false,
                     double refreshAnchorSeconds = -1, double refreshPeriodMS = -1) {
        if (incidents.isEnabled() && updateStarted >= 0) {
            ++automaticSwapCount;
            automaticLastSwap = now;
            automaticFrame.updateBeforePacingMS = elapsedMS(updateStarted, pacingStarted);
            automaticFrame.renderMS = elapsedMS(renderStarted, pacingStarted);
            automaticFrame.limiterMS = limiterWaitMS;
            automaticFrame.gateMS = presentationGateMS;
            automaticFrame.swapMS = durationMS;
            automaticFrame.swapInterval = appliedSwapInterval;
            if (!succeeded) automaticFrame.flags |= RuntimeIncidentRecorder::FailedSwap;
        }
        if (!captureLimit) return;
        if (updateStarted >= 0 && ++updateSwapCount > 1) {
            for (std::size_t i = updateCaptureIndex; i < captured.size(); ++i) {
                captured[i].updateSequence = 0;
                captured[i].outsideUpdateMS = -1;
                captured[i].updateBeforePacingMS = -1;
            }
        }
        if (captured.size() == captureLimit) { captureTruncated = true; return; }
        if (captureFPS != targetFPS || captureScale != milliscale) {
            ++captureSegment;
            captureFPS = targetFPS;
            captureScale = milliscale;
        }
        captured.push_back({now, durationMS, attempts, captureSegment,
                            targetFPS, milliscale, succeeded,
                            updateStarted >= 0 && updateSwapCount == 1 ? updates : 0,
                            updateStarted >= 0 && updateSwapCount == 1 ? outsideUpdate : -1,
                            updateSwapCount == 1 ? elapsedMS(updateStarted, pacingStarted) : -1,
                            elapsedMS(renderStarted, pacingStarted),
                            limiterWaitMS, presentationGateMS, -1, -1,
                            reportedRefreshRate, appliedSwapInterval, externallyPaced});
        captured.back().refreshAnchorSeconds = refreshAnchorSeconds;
        captured.back().refreshPeriodMS = refreshPeriodMS;
        renderStarted = pacingStarted = -1;
    }
    struct Summary {
        std::uint64_t updateEntries;
        std::uint64_t swapAttempts;
        std::uint64_t successfulSwaps;
        std::size_t intervalSamples;
        double intervalP50MS;
        double intervalP95MS;
        double intervalP99MS;
        double intervalMaxMS;
        double swapP95MS;
        double lastSwapAgeMS; // -1 until a successful swap
        double meanIntervalMS;
    };

    void update(double now) {
        ++updates;
        if (lastUpdate >= 0 && now >= lastUpdate)
            intervals.add((now - lastUpdate) * 1000);
        lastUpdate = now;
    }

    void swap(double now, double elapsedMS, bool succeeded) {
        ++attempts;
        durations.add(std::max(0.0, elapsedMS));
        if (succeeded) { ++swaps; lastSwap = now; }
    }

    void resetTiming() {
        ++captureSegment;
        quietUntil = -1;
        pendingFlags |= RuntimeIncidentRecorder::Boundary;
        updateStarted = updateEnded = renderStarted = pacingStarted = -1;
        lastUpdate = -1;
        intervals = Samples();
        durations = Samples();
    }

    bool shouldReport(double now, bool force = false) {
        if (!force && lastReport >= 0 && now - lastReport < 1.0) return false;
        lastReport = now;
        return true;
    }

    Summary summary(double now) const {
        return {updates, attempts, swaps, intervals.count,
                intervals.percentile(0.50), intervals.percentile(0.95),
                intervals.percentile(0.99), intervals.percentile(1.0),
                durations.percentile(0.95),
                lastSwap < 0 ? -1 : std::max(0.0, (now - lastSwap) * 1000), intervals.mean()};
    }

private:
    static double elapsedMS(double start, double end) {
        return start >= 0 && end >= start ? (end - start) * 1000 : -1;
    }
    struct Samples {
        std::array<double, 120> values{};
        std::size_t count = 0;
        std::size_t next = 0;
        void add(double value) {
            values[next] = value;
            next = (next + 1) % values.size();
            count = std::min(count + 1, values.size());
        }
        double mean() const {
            if (!count) return 0;
            double sum = 0;
            for (std::size_t i = 0; i < count; ++i) sum += values[i];
            return sum / count;
        }
        double percentile(double proportion) const {
            if (count == 0) return 0;
            auto sorted = values;
            std::sort(sorted.begin(), sorted.begin() + count);
            const auto rank = static_cast<std::size_t>(std::ceil(proportion * count));
            return sorted[std::max(std::size_t(1), rank) - 1];
        }
    };
    RuntimeFrameSample automaticFrame;
    double quietUntil = -1, automaticLastSwap = -1;
    unsigned int pendingFlags = 0, automaticSwapCount = 0, contextFPS = 40;
    int contextScale = 1000, contextRefresh = 0, contextThermal = 0, contextLowPower = 0;
    bool contextKeyboard = false;
    Samples intervals;
    Samples durations;
    std::uint64_t updates = 0, attempts = 0, swaps = 0;
    double lastUpdate = -1, lastSwap = -1, lastReport = -1;
    std::vector<CapturedSwap> captured;
    std::size_t captureLimit = 0;
    std::uint64_t captureSegment = 0;
    unsigned int captureFPS = 0;
    int captureScale = 0;
    bool captureTruncated = false;
    double updateStarted = -1, updateEnded = -1, outsideUpdate = -1;
    double renderStarted = -1, pacingStarted = -1;
    std::size_t updateCaptureIndex = 0;
    std::size_t updateSwapCount = 0;
};
#endif
