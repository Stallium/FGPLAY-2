#!/usr/bin/env python3
"""Fast-forward cadence (src/fast_forward_cadence.h of both engines) driven by
invented clocks: which ticks are shown, when, and how evenly."""
import argparse
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
HEADERS = [ROOT / 'ThirdParty' / engine / 'src/fast_forward_cadence.h'
           for engine in ('mkxp-z-apple-mobile', 'mkxp-z')]

SOURCE = r'''
#include "fast_forward_cadence.h"
#include <cstdio>
#include <cstdlib>
#include <map>
#include <vector>

static const double kMS = 1000000.0;  // the clock counts nanoseconds
static int failures = 0;
static void expect(bool ok, const char *what, const char *detail) {
    if (!ok) { ++failures; std::printf("FAIL %s: %s\n", what, detail); }
}

struct Run {
    std::vector<int> steps;     // ticks advanced by each refresh of the screen
    double ticksPerSecond;
    double pictures;            // drawn per second
    double judder;              // stdev / mean of steps
    std::vector<double> starts; // ms between the starts of shown ticks
};

// Plays `seconds` at `refresh` Hz. script/draw are the cost in ms of one tick
// and of drawing one picture; `extra` adds a stall to some ticks.
static Run play(double fps, int milliscale, double refresh, double script,
                double draw, double seconds, bool grid = true,
                double (*extra)(int) = nullptr, double realRefresh = 0) {
    const double real = realRefresh > 0 ? realRefresh : refresh;
    const double period = 1e9 / real, phase = 3.1 * kMS;
    FastForwardCadence cadence;
    cadence.configure(1000000000ull, (unsigned)fps, milliscale);
    double now = 50 * kMS;
    int ticks = 0, drawn = 0, tick = 0;
    std::map<long long, int> shownAt;  // refresh -> total ticks on screen
    std::srand(7);
    while (now < (seconds + 0.05) * 1e9) {
        now += script * kMS * (0.8 + 0.4 * std::rand() / RAND_MAX);
        if (extra) now += extra(tick) * kMS;
        ++tick;
        FastForwardCadence::Grid g = {0, 0};
        if (grid) {
            // What CADisplayLink reports: a refresh close to now, with jitter.
            const double n = std::floor((now - phase) / period) + 1;
            g.anchor = (uint64_t)(phase + n * period + (std::rand() % 40000 - 20000));
            g.period = (uint64_t)(period + (std::rand() % 2000 - 1000));
        }
        const bool shown = cadence.finishTick((uint64_t)now, g);
        ++ticks;
        if (shown) now += draw * kMS;
        if (now < cadence.deadline()) now = (double)cadence.deadline() + 20000;
        if (shown) {
            ++drawn;
            shownAt[(long long)std::floor((now - phase) / period) + 1] = ticks;
        }
    }
    Run run;
    int previous = -1;
    const long long first = shownAt.begin()->first + 30, last = shownAt.rbegin()->first - 2;
    int current = 0;
    for (long long r = shownAt.begin()->first; r <= last; ++r) {
        if (shownAt.count(r)) current = shownAt[r];
        if (r >= first && previous >= 0) run.steps.push_back(current - previous);
        previous = current;
    }
    double sum = 0, squares = 0;
    for (int s : run.steps) sum += s;
    const double mean = sum / run.steps.size();
    for (int s : run.steps) squares += (s - mean) * (s - mean);
    run.judder = std::sqrt(squares / run.steps.size()) / mean;
    run.ticksPerSecond = mean * real;
    run.pictures = drawn / seconds;
    return run;
}

static void even(double fps, int scale, double refresh, double maxJudder,
                 double pictures, double real = 0) {
    const Run r = play(fps, scale, refresh, 1.2, 1.5, 20, true, nullptr, real);
    char d[200];
    std::snprintf(d, sizeof d, "%g FPS x%g on %g Hz: %.1f ticks/s, %.1f pictures/s, judder %.3f",
                  fps, scale / 1000.0, real ? real : refresh, r.ticksPerSecond, r.pictures, r.judder);
    std::printf("%s\n", d);
    expect(std::fabs(r.ticksPerSecond - fps * scale / 1000) < fps * scale / 1000 * 0.012, "speed", d);
    expect(std::fabs(r.pictures - pictures) < pictures * 0.012 + 0.3, "pictures", d);
    expect(r.judder <= maxJudder, "judder", d);
}

static double hitch(int tick) { return tick % 300 == 299 ? 45 : 0; }
static double loading(int tick) { return tick == 500 ? 3000 : 0; }

int main() {
    // The rate divides the refresh rate: one picture per nominal frame.
    even(60, 2000, 60, 0.001, 60);
    even(60, 3000, 60, 0.001, 60);
    even(60, 4000, 60, 0.001, 60);
    even(60, 4000, 60, 0.001, 60, 59.94);
    even(40, 4000, 40, 0.001, 40);
    even(60, 4000, 120, 1.01, 60);      // 0,4,0,4: every other refresh
    even(40, 4000, 120, 1.42, 40);      // 0,0,4
    // It does not: one picture per refresh, ticks shared out.
    even(40, 2000, 60, 0.36, 60);       // 1,1,2
    even(40, 3000, 60, 0.001, 60);      // 2,2,2
    even(40, 4000, 60, 0.18, 60);       // 3,3,2
    even(40, 1500, 60, 0.001, 60);
    even(40, 1250, 60, 0.46, 50);       // fewer ticks than refreshes
    even(60, 4000, 30, 0.001, 30);      // Low Power Mode
    char d[200];

    // Without display information it keeps one picture per nominal frame.
    Run r = play(60, 4000, 60, 1.2, 1.5, 10, false);
    std::snprintf(d, sizeof d, "no grid: %.1f ticks/s %.1f pictures/s", r.ticksPerSecond, r.pictures);
    std::printf("%s\n", d);
    expect(std::fabs(r.ticksPerSecond - 240) < 3 && std::fabs(r.pictures - 60) < 1, "no grid", d);

    // Too slow for x4 (6 ms per tick, 4.2 available): the picture still
    // arrives on nearly every refresh and the game runs as fast as it can.
    r = play(60, 4000, 60, 6, 2, 20);
    std::snprintf(d, sizeof d, "overload: %.1f ticks/s %.1f pictures/s judder %.3f", r.ticksPerSecond, r.pictures, r.judder);
    std::printf("%s\n", d);
    expect(r.pictures > 50 && r.judder < 0.45 && r.ticksPerSecond > 120, "overload", d);

    // A hitch of 45 ms every 300 ticks is not replayed as a burst.
    r = play(60, 4000, 60, 1.2, 1.5, 20, true, hitch);
    int most = 0; for (int s : r.steps) most = std::max(most, s);
    std::snprintf(d, sizeof d, "hitches: %.1f ticks/s, largest step %d", r.ticksPerSecond, most);
    std::printf("%s\n", d);
    expect(most <= 8, "burst after a hitch", d);

    // Three seconds of loading are forgiven.
    r = play(60, 4000, 60, 1.2, 1.5, 20, true, loading);
    most = 0; for (int s : r.steps) most = std::max(most, s);
    std::snprintf(d, sizeof d, "loading: largest step %d", most);
    std::printf("%s\n", d);
    expect(most <= 8, "burst after loading", d);

    std::printf(failures ? "%d failures\n" : "PASS\n", failures);
    return failures ? 1 : 0;
}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--workdir')
    args = parser.parse_args()
    texts = [header.read_text() for header in HEADERS]
    if texts[0] != texts[1]:
        raise SystemExit('the two engines carry different fast_forward_cadence.h')
    with tempfile.TemporaryDirectory(dir=args.workdir) as folder:
        source = Path(folder) / 'cadence.cpp'
        source.write_text(SOURCE)
        binary = Path(folder) / 'cadence'
        subprocess.run(['xcrun', 'clang++', '-std=c++17', '-Wall', '-Werror', '-O1',
                        f'-I{HEADERS[0].parent}', str(source), '-o', str(binary)], check=True)
        raise SystemExit(subprocess.run([str(binary)]).returncode)


if __name__ == '__main__':
    main()
