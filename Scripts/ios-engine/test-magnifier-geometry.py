#!/usr/bin/env python3
"""Compiles the engine's magnifier geometry (src/display/magnifier.h) on its
own and checks where the lens samples the game image and where it draws it.

No app, simulator, GL or game: the header has no dependencies.
"""
import argparse
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
HEADER = ROOT / 'ThirdParty/mkxp-z-apple-mobile/src/display/magnifier.h'

HARNESS = r'''
#include "magnifier.h"
#include <cmath>
#include <cstdio>
#include <cstring>

static int failures = 0;
#define CHECK(cond) do { if (!(cond)) { std::printf("FAIL line=%d %s\n", __LINE__, #cond); ++failures; } } while (0)

static bool same(const MagnifierRect &r, int x, int y, int w, int h) {
    return r.x == x && r.y == y && r.w == w && r.h == h;
}

static bool near(double a, double b) { return std::abs(a - b) < 0.01; }
// The start is rounded to a pixel of the screen, less than half a texel.
static bool within(double a, double b) { return std::abs(a - b) <= 0.11; }

int main() {
    // A 640x480 game shown at 1608x1206 drawable pixels on an iPhone held
    // sideways (3 pixels per point); a 280x175 point lens.
    MagnifierBlit b;
    const float lensW = 280, lensH = 175;

    // x2, pan in the middle: half the lens' size in texels, centred. The
    // image is shown at 2.5125, so each texel takes 5.025 pixels in the lens.
    CHECK(magnifierBlit(172, 113.5f, lensW, lensH, 0.5f, 0.5f, 2, 3, 1608, 1206, 640, 480, false, &b));
    CHECK(same(b.target, 516, 341, 840, 525));
    CHECK(near(b.source.w, 840 / 5.025) && near(b.source.h, 525 / 5.025));
    CHECK(std::abs(b.source.x + b.source.w / 2.0 - 320) <= 1);
    CHECK(std::abs(b.source.y + b.source.h / 2.0 - 240) <= 1);

    // x3 samples two thirds of what x2 does, into the same area.
    MagnifierBlit three;
    CHECK(magnifierBlit(172, 113.5f, lensW, lensH, 0.5f, 0.5f, 3, 3, 1608, 1206, 640, 480, false, &three));
    CHECK(near(three.source.w, 840 / 7.5375) && near(three.source.h, 525 / 7.5375));
    CHECK(same(three.target, 516, 341, 840, 525));

    // Pan 0 and 1 reach the image's corners (a message box at the bottom
    // edge can be read with the lens fully on screen).
    CHECK(magnifierBlit(10, 10, lensW, lensH, 0, 0, 2, 3, 1608, 1206, 640, 480, false, &b));
    CHECK(b.source.x == 0 && b.source.y == 0);
    CHECK(magnifierBlit(10, 10, lensW, lensH, 1, 1, 2, 3, 1608, 1206, 640, 480, false, &b));
    CHECK(within(b.source.x + b.source.w, 640) && within(b.source.y + b.source.h, 480));
    // Out-of-range or invalid pans are kept inside the image.
    CHECK(magnifierBlit(10, 10, lensW, lensH, -3, 7, 2, 3, 1608, 1206, 640, 480, false, &b));
    CHECK(b.source.x == 0 && within(b.source.y + b.source.h, 480));
    CHECK(magnifierBlit(10, 10, lensW, lensH, NAN, NAN, 2, 3, 1608, 1206, 640, 480, false, &b));
    CHECK(std::abs(b.source.x + b.source.w / 2.0 - 320) <= 1);

    // The window never exceeds the texture.
    CHECK(magnifierBlit(0, 0, 900, 500, 0.3f, 0.6f, 1, 3, 1608, 1206, 640, 480, false, &b));
    CHECK(b.source.w <= 640 && b.source.h <= 480 && b.source.x >= 0 && b.source.y >= 0);
    CHECK(b.source.x + b.source.w <= 640.01 && b.source.y + b.source.h <= 480.01);

    // An integer-scale buffer twice the game's size: twice the texels.
    CHECK(magnifierBlit(172, 113.5f, lensW, lensH, 0.5f, 0.5f, 2, 3, 1608, 1206, 1280, 960, false, &b));
    CHECK(near(b.source.w, 2 * 840 / 5.025) && near(b.source.h, 2 * 525 / 5.025));

    // Whole pixels: the nearest whole scale to the zoom, starting on a pixel
    // of the screen. The image itself is shown at x2 here.
    CHECK(magnifierBlit(172, 113.5f, lensW, lensH, 0.37f, 0.61f, 1.5f, 3, 1280, 960, 640, 480, true, &b));
    CHECK(near(840 / b.source.w, 3) && near(525 / b.source.h, 3));
    CHECK(near(b.source.x * 3, std::round(b.source.x * 3)) && near(b.source.y * 3, std::round(b.source.y * 3)));
    CHECK(magnifierBlit(172, 113.5f, lensW, lensH, 0.5f, 0.5f, 1.5f, 3, 640, 480, 640, 480, true, &b));
    CHECK(near(840 / b.source.w, 2));
    // Moving the lens a little moves the image a whole number of pixels.
    MagnifierBlit next;
    for (int i = 0; i < 100; ++i) {
        CHECK(magnifierBlit(0, 0, lensW, lensH, i / 100.0f, 0, 2, 3, 1608, 1206, 640, 480, false, &b));
        CHECK(magnifierBlit(0, 0, lensW, lensH, (i + 1) / 100.0f, 0, 2, 3, 1608, 1206, 640, 480, false, &next));
        const double moved = (next.source.x - b.source.x) * 5.025;
        CHECK(std::abs(moved - std::round(moved)) < 0.01 && moved > 0);
    }

    // Nothing to draw.
    CHECK(!magnifierBlit(10, 10, 0, 100, 0.5f, 0.5f, 2, 3, 1608, 1206, 640, 480, false, &b));
    CHECK(!magnifierBlit(10, 10, 100, 100, 0.5f, 0.5f, 0.5f, 3, 1608, 1206, 640, 480, false, &b));
    CHECK(!magnifierBlit(NAN, 10, 100, 100, 0.5f, 0.5f, 2, 3, 1608, 1206, 640, 480, false, &b));
    CHECK(!magnifierBlit(10, 10, 100, 100, 0.5f, 0.5f, 2, 0, 1608, 1206, 640, 480, false, &b));
    CHECK(!magnifierBlit(10, 10, 100, 100, 0.5f, 0.5f, 2, 3, 0, 0, 640, 480, false, &b));

    if (failures) return 1;
    std::printf("PASS magnifier-geometry\n");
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
    source = out / 'magnifier_geometry.cpp'
    source.write_text(HARNESS)
    binary = out / 'magnifier_geometry'
    build = subprocess.run(['xcrun', 'clang++', '-std=c++14', '-O1', '-Wall', '-Wextra', '-Werror',
                            '-fsanitize=address,undefined', '-fno-sanitize-recover=all',
                            '-I', str(HEADER.parent), str(source), '-o', str(binary)],
                           capture_output=True, text=True, timeout=60)
    run = None
    if build.returncode == 0:
        run = subprocess.run([str(binary)], capture_output=True, text=True, timeout=30)
    passed = run is not None and run.returncode == 0 and 'PASS magnifier-geometry' in run.stdout
    receipt = {
        'status': 'pass' if passed else 'fail',
        'header': str(HEADER),
        'build': {'exit': build.returncode, 'stderr': build.stderr},
        'run': None if run is None else {'exit': run.returncode, 'stdout': run.stdout, 'stderr': run.stderr},
        'limits': ['Geometry only: the GL blit, the bridge and the host frame are not exercised'],
    }
    (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(run.stdout if run else build.stderr, end='')
    print(out / 'receipt.json')
    return 0 if passed else 1


if __name__ == '__main__':
    raise SystemExit(main())
