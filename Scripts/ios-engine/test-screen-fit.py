#!/usr/bin/env python3
"""Compiles both engines' screen fitting rule (src/display/screen_fit.h) on
its own and checks the scale it picks for real game and screen sizes, and that
the sharp filter's arithmetic (shader/sharp.frag) shows every game pixel at
the same size.

No app, simulator, GL or game: the header has no dependencies.
"""
import argparse
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
ENGINES = [ROOT / 'ThirdParty/mkxp-z-apple-mobile', ROOT / 'ThirdParty/mkxp-z']
SHARED = ['src/display/screen_fit.h', 'shader/sharp.frag']

HARNESS = r'''
#include "screen_fit.h"
#include <cmath>
#include <cstdio>
#include <vector>

static int failures = 0;
#define CHECK(cond) do { if (!(cond)) { std::printf("FAIL line=%d %s\n", __LINE__, #cond); ++failures; } } while (0)
static bool near(double a, double b) { return std::abs(a - b) < 1e-9; }

// shader/sharp.frag on one axis: how much of each game pixel ends on screen.
static std::vector<double> shownWidths(int game, int screen) {
    const double scale = std::max(1.0, (double)screen / game);
    std::vector<double> widths(game, 0.0);
    for (int x = 0; x < screen; ++x) {
        double pixel = (x + 0.5) * game / screen;
        const double seam = std::floor(pixel + 0.5);
        pixel = seam + std::min(0.5, std::max(-0.5, (pixel - seam) * scale));
        // Linear filtering between texel centres, clamped to the edges.
        const double at = pixel - 0.5;
        const int left = (int)std::floor(at);
        const double right = at - left;
        widths[std::min(game - 1, std::max(0, left))] += 1 - right;
        widths[std::min(game - 1, std::max(0, left + 1))] += right;
    }
    return widths;
}

int main() {
    const ScreenFit fit = ScreenFit::Fit, whole = ScreenFit::WholePixels;
    // 512x384 on a 2048x1536 tablet: exactly four times.
    CHECK(near(screenFitScale(512, 384, 2048, 1536, fit), 4));
    // 512x384 on a 1179 pixel tall phone held sideways: 3.07 becomes 3.
    CHECK(near(screenFitScale(512, 384, 2556, 1179, fit), 3));
    // 2.51 is far from 2: fitting keeps the size, whole pixels do not.
    CHECK(near(screenFitScale(640, 480, 2622, 1206, fit), 2.5125));
    CHECK(near(screenFitScale(640, 480, 2622, 1206, whole), 2));
    // A phone held upright and 960x540 on a tablet.
    CHECK(near(screenFitScale(512, 384, 1206, 1400, whole), 2));
    CHECK(near(screenFitScale(960, 540, 2360, 1640, whole), 2));
    // Filling never shrinks: the host already chose the size.
    CHECK(near(screenFitScale(512, 384, 2556, 1179, ScreenFit::Fill), 1179.0 / 384));
    // An area smaller than the game still shows all of it.
    CHECK(near(screenFitScale(960, 540, 480, 400, fit), 0.5));
    CHECK(near(screenFitScale(960, 540, 480, 400, whole), 0.5));
    CHECK(screenFitScale(0, 384, 10, 10, fit) == 0);

    // Nearest neighbour at 2.3 shows some pixels 2 wide and others 3. The
    // filter shows them all 2.3 wide.
    const int sizes[][2] = {{512, 1179}, {640, 1608}, {960, 2360}, {384, 1206}, {512, 1536}, {540, 1180}};
    for (const auto &size : sizes) {
        const double expected = (double)size[1] / size[0];
        for (double width : shownWidths(size[0], size[1]))
            CHECK(std::abs(width - expected) < 0.51 / expected);
    }
    // At a whole scale nothing is blended.
    for (double width : shownWidths(512, 1536)) CHECK(near(width, 3));

    if (failures) return 1;
    std::printf("PASS screen-fit\n");
    return 0;
}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    out = args.output.resolve()
    if out.exists():
        parser.error('New output required')
    out.mkdir(parents=True)
    problems = [f'{name} differs between the engines' for name in SHARED
                if ENGINES[0].joinpath(name).read_bytes() != ENGINES[1].joinpath(name).read_bytes()]
    source = out / 'screen_fit.cpp'
    source.write_text(HARNESS)
    binary = out / 'screen_fit'
    build = subprocess.run(['xcrun', 'clang++', '-std=c++14', '-O1', '-Wall', '-Wextra', '-Werror',
                            '-fsanitize=address,undefined', '-fno-sanitize-recover=all',
                            '-I', str(ENGINES[0] / 'src/display'), str(source), '-o', str(binary)],
                           capture_output=True, text=True, timeout=60)
    run = None
    if build.returncode == 0:
        run = subprocess.run([str(binary)], capture_output=True, text=True, timeout=30)
        if run.returncode != 0 or 'PASS screen-fit' not in run.stdout:
            problems.append('the harness failed')
    else:
        problems.append('the harness does not compile')
    receipt = {
        'status': 'fail' if problems else 'pass',
        'problems': problems,
        'build': {'exit': build.returncode, 'stderr': build.stderr},
        'run': None if run is None else {'exit': run.returncode, 'stdout': run.stdout, 'stderr': run.stderr},
        'limits': ['Arithmetic only: the GL draw is checked in the app with captures'],
    }
    (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print((run.stdout + run.stderr) if run else build.stderr, end='')
    for problem in problems:
        print('FAIL', problem)
    print(out / 'receipt.json')
    return 1 if problems else 0


if __name__ == '__main__':
    raise SystemExit(main())
