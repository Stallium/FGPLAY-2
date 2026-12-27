#!/usr/bin/env python3
"""Compile the shipped bitmap region methods against real installed pixman.

No assets or image data are copied/allocated. Dimensions mirror the three
large iPhone tilesets inventoried by the October audit. --source permits a
temporary pre-fix source for a regression red check. No dependency installation.
"""
import argparse
from pathlib import Path
import re
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser()
parser.add_argument('--source', type=Path, default=ROOT / 'ThirdParty/mkxp-z-apple-mobile/src/display/bitmap.cpp')
args = parser.parse_args()
source = args.source.read_text()


def function(name):
    match = re.search(r'\b(?:static\s+)?(?:IntRect|bool|void)\s+' + re.escape(name) + r'\s*\([^)]*\)\s*\{', source)
    if not match:
        raise RuntimeError('Missing actual bitmap function: ' + name)
    start, cursor, depth = match.start(), match.end(), 1
    while depth:
        character = source[cursor]
        depth += (character == '{') - (character == '}')
        cursor += 1
    return source[start:cursor]


state = re.search(r'pixman_region(?:16|32)_t\s+tainted\s*;', source)
if not state:
    raise RuntimeError('Missing actual tainted region declaration')
is32 = 'region32' in state.group()
init = 'pixman_region32_init' if is32 else 'pixman_region_init'
fini = 'pixman_region32_fini' if is32 else 'pixman_region_fini'
helpers = function('normalizedRect')
if re.search(r'\bstatic\s+bool\s+hasArea\s*\(', source):
    helpers += function('hasArea')
methods = '\n'.join(function(name) for name in ('clearTaintedArea', 'addTaintedArea', 'substractTaintedArea', 'touchesTaintedArea'))
translation = r'''
#include <pixman.h>
#include <cassert>
#include <iostream>
struct IntRect {
    int x, y, w, h;
    IntRect(int x, int y, int w, int h) : x(x), y(y), w(w), h(h) {}
};
''' + helpers + '\nstruct ActualBitmapRegion {\n' + state.group() + r'''
    ActualBitmapRegion() { INIT(&tainted); }
    ~ActualBitmapRegion() { FINI(&tainted); }
'''.replace('INIT', init).replace('FINI', fini) + methods + '\n};\n' + r'''
int main() {
    // Iberia valle 256x40026; Opalo Exterior5 256x42036; Titan tileset 256x42068.
    const int auditedHeights[] = {40026, 42036, 42068};
    for (int height : auditedHeights) {
        ActualBitmapRegion region;
        region.addTaintedArea(IntRect(0, 0, 256, height));
        assert(region.touchesTaintedArea(IntRect(0, height - 1, 1, 1)));
        assert(region.touchesTaintedArea(IntRect(0, 32768, 1, 1)));
        assert(!region.touchesTaintedArea(IntRect(256, height - 1, 1, 1)));
        assert(!region.touchesTaintedArea(IntRect(0, height, 1, 1)));
        region.substractTaintedArea(IntRect(0, height - 32, 256, 32));
        assert(!region.touchesTaintedArea(IntRect(0, height - 1, 1, 1)));
        assert(region.touchesTaintedArea(IntRect(0, height - 33, 1, 1)));
        assert(region.touchesTaintedArea(IntRect(0, 0, 1, 1)));
        region.addTaintedArea(IntRect(256, height, -256, -32));
        assert(region.touchesTaintedArea(IntRect(0, height - 1, 1, 1)));
        region.substractTaintedArea(IntRect(256, height, -256, -32));
        assert(!region.touchesTaintedArea(IntRect(0, height - 1, 1, 1)));
        assert(region.touchesTaintedArea(IntRect(0, height - 33, 1, 1)));
        region.clearTaintedArea();
        assert(!region.touchesTaintedArea(IntRect(0, 0, 256, height)));
        region.addTaintedArea(IntRect(0, 32768, 0, 32));
        region.addTaintedArea(IntRect(0, 32768, 32, 0));
        assert(!region.touchesTaintedArea(IntRect(0, 32768, 32, 32)));
        std::cout << "real pixman / actual bitmap methods 256x" << height << ": PASS\n";
    }
    {
        ActualBitmapRegion region;
        region.addTaintedArea(IntRect(0, 0, 512, 384));
        region.substractTaintedArea(IntRect(16, 16, 32, 32));
        assert(!region.touchesTaintedArea(IntRect(20, 20, 1, 1)));
        assert(region.touchesTaintedArea(IntRect(0, 0, 1, 1)));
        assert(region.touchesTaintedArea(IntRect(511, 383, 1, 1)));
        region.substractTaintedArea(IntRect(1000, 1000, 10, 10));
        assert(region.touchesTaintedArea(IntRect(511, 383, 1, 1)));
        assert(!region.touchesTaintedArea(IntRect(0, 0, 0, 0)));
        region.clearTaintedArea();
        region.addTaintedArea(IntRect(-20, -20, 10, 10));
        assert(region.touchesTaintedArea(IntRect(-15, -15, 1, 1)));
        assert(!region.touchesTaintedArea(IntRect(-10, -10, 1, 1)));
        region.substractTaintedArea(IntRect(-20, -20, 10, 10));
        assert(!region.touchesTaintedArea(IntRect(-15, -15, 1, 1)));
    }
    std::cout << "small bitmap / clear subtraction / empty / negative coordinates: PASS\n";
}
'''
flags = shlex.split(subprocess.check_output(['pkg-config', '--cflags', '--libs', 'pixman-1'], text=True))
version = subprocess.check_output(['pkg-config', '--modversion', 'pixman-1'], text=True).strip()
print('Using real pixman ' + version + '; source=' + str(args.source), flush=True)
with tempfile.TemporaryDirectory(prefix='rpgmr-bitmap-regions-') as temporary:
    cpp = Path(temporary) / 'bitmap-regions.cpp'
    cpp.write_text(translation)
    executable = Path(temporary) / 'bitmap-regions'
    subprocess.run(['clang++', '-std=c++11', '-fsanitize=undefined', '-fno-sanitize-recover=all',
                    str(cpp), '-o', str(executable)] + flags, check=True)
    subprocess.run([str(executable)], check=True)
