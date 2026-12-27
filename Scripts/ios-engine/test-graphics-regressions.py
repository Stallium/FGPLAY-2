#!/usr/bin/env python3
"""Bounded postload + actual C++/shader-body regressions; no game/build/install.

GL/EGL dependencies are instrumented stubs, not a physical driver. The shader's
coordinate block is compiled as C++ with checked uniform indexing; this verifies
boundary/zero-frame behavior, not GLSL ES compilation or pixels on a device.
Set RPGMR_RUBY18_FIXTURE_EXECUTABLE to an existing Ruby 1.8 interpreter to add
native legacy validation and RPGMR_RUBY30_FIXTURE_EXECUTABLE for Ruby 3.1;
no interpreter or dependency is downloaded here.
"""
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT / 'Tests/Fixtures/Graphics'


def run(*args):
    subprocess.run([str(a) for a in args], check=True)


def compile_run(directory, name, source):
    path = directory / (name + '.cpp')
    path.write_text(source)
    executable = directory / name
    run('clang++', '-std=c++11', '-fsanitize=undefined', '-fno-sanitize-recover=all',
        '-g', '-O1', path, '-o', executable)
    run(executable)


with tempfile.TemporaryDirectory(prefix='rpgmr-graphics-fixtures-') as temporary:
    work = Path(temporary)
    interpreters = [shutil.which('ruby')]
    brew_ruby = Path('/opt/homebrew/opt/ruby/bin/ruby')
    if brew_ruby.exists() and str(brew_ruby) not in interpreters:
        interpreters.append(str(brew_ruby))
    ruby18 = os.environ.get('RPGMR_RUBY18_FIXTURE_EXECUTABLE')
    if ruby18:
        version = subprocess.check_output([ruby18, '-e', 'print RUBY_VERSION'], text=True)
        if not version.startswith('1.8.'):
            raise RuntimeError('RPGMR_RUBY18_FIXTURE_EXECUTABLE must identify Ruby 1.8')
        interpreters.append(ruby18)
    else:
        print('SKIP actual Ruby 1.8: interpreter unavailable; forced legacy branch still required.', flush=True)
    ruby30 = os.environ.get('RPGMR_RUBY30_FIXTURE_EXECUTABLE')
    if ruby30:
        version = subprocess.check_output([ruby30, '-e', 'print RUBY_VERSION'], text=True)
        if not version.startswith('3.1.'):
            raise RuntimeError('RPGMR_RUBY30_FIXTURE_EXECUTABLE must identify Ruby 3.1')
        interpreters.append(ruby30)
    for index, ruby in enumerate(interpreters):
        if not ruby:
            raise RuntimeError('Ruby interpreter required')
        for mode in ('modern', 'legacy'):
            config = work / ('ruby-%d-%s' % (index, mode))
            config.mkdir()
            run(ruby, ROOT / 'Tests/Fixtures/Uranium/Graphics-full-postload.rb',
                ROOT / 'ThirdParty/mkxp-z-apple-mobile/scripts/postload/pokemon_graphics_compat.rb', config, mode)

    for engine in ('mkxp-z', 'mkxp-z-apple-mobile'):
        source = (ROOT / 'ThirdParty' / engine / 'src/display/gl/texpool.cpp').read_text()
        # Replace dependency declarations only; compile all actual TexPool code.
        source = re.sub(r'^#include[^\n]*\n', '', source, flags=re.MULTILINE)
        compile_run(work, 'texpool-' + engine,
                    ('#define TEXPOOL_CAN_CLEAR\n' if 'TexPool::clear' in source else '') +
                    (FIXTURES / 'texpool-stubs.h').read_text() + source +
                    (FIXTURES / 'texpool-cases.cpp').read_text())

    shader = (ROOT / 'ThirdParty/mkxp-z-apple-mobile/shader/tilemap.vert').read_text()
    body = shader.split('vec2 tex = texCoord;', 1)[1].split('gl_Position', 1)[0]
    body = re.sub(r'\blowp\b', '', body)
    compile_run(work, 'tilemap-boundaries', r'''
#include <cassert>
#include <cmath>
#include <iostream>
struct vec2 { float x, y; };
struct CheckedFrames {
    int values[7], reads;
    int operator[](int i) { assert(i >= 0 && i < 7); ++reads; return values[i]; }
};
vec2 evaluate(vec2 texCoord, int aniIndex, CheckedFrames &atFrames) {
    const float autotileH = 128, atAreaW = 96, atAreaH = 896;
    const float atAniOffsetX = 96, atAniOffsetY = 32;
    vec2 tex = texCoord;
''' + body + r'''
    return tex;
}
int main() {
    const float xs[] = {-1, 0, 32, 95.5, 96, 128, 4096};
    const float ys[] = {-1, 0, 127.5, 128, 895.5, 896, 1024};
    const int counts[] = {0, 1, 4, 64};
    for (int count : counts) for (float x : xs) for (float y : ys) {
        for (int ani = 0; ani < 1024; ++ani) {
            CheckedFrames frames = {{count,count,count,count,count,count,count}, 0};
            const vec2 result = evaluate({x,y}, ani, frames);
            const bool valid = x >= 0 && y >= 0 && x < 96 && y < 896;
            assert(frames.reads == (valid ? 1 : 0));
            const int frame = ani % (count > 0 ? count : 1);
            assert(result.x == x + (valid ? 96 * (frame % 8) : 0));
            assert(result.y == y + (valid ? 32 * (frame / 8) : 0));
            assert(std::isfinite(result.x) && std::isfinite(result.y));
        }
    }
    std::cout << "tilemap exact-body boundaries (200704 cases): PASS\n";
}
''')

    graphics = (ROOT / 'ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp').read_text()
    swap = graphics.split('static inline void graphicsGL_SwapWindow', 1)[1].split('static inline void graphicsGL_MakeCurrent', 1)[0]
    compile_run(work, 'egl-swap-error', r'''
#include <cstdio>
#include <cassert>
#include <string>
#include <iostream>
typedef void *EGLDisplay; typedef void *EGLSurface; typedef void *EGLContext;
typedef int EGLint; struct SDL_Window {};
const int EGL_TRUE = 1;
EGLDisplay s_eglDisplay = reinterpret_cast<void *>(1);
EGLSurface s_eglSurface = reinterpret_cast<void *>(2);
EGLContext s_eglContext = reinterpret_cast<void *>(3);
int result, errorReads, step; bool broken; std::string message;
int eglSwapBuffers(EGLDisplay, EGLSurface) { assert(step++ == 0); return result; }
EGLint eglGetError() { assert(step++ == 1); ++errorReads; return 0x300d; }
void mkxp_debugLog(const char *, const char *, const char *value) { assert(step++ == 2); message = value; }
void mkxp_setGLContextBroken() { assert(step++ == 3); broken = true; }
static inline void graphicsGL_SwapWindow
''' + swap + r'''
int main() {
    result = EGL_TRUE; step = errorReads = 0; broken = false;
    graphicsGL_SwapWindow(nullptr);
    assert(step == 1 && errorReads == 0 && !broken && message.empty());
    result = 0; step = 0;
    graphicsGL_SwapWindow(nullptr);
    assert(step == 4 && errorReads == 1 && broken);
    assert(message.find("error=0x300d") != std::string::npos);
    assert(message.find("surface=") != std::string::npos);
    std::cout << "EGL actual-function immediate-error ordering: PASS\n";
}
''')
    print('graphics regressions: PASS; physical EGL/GLSL ES and device game sessions remain separate validation.', flush=True)
