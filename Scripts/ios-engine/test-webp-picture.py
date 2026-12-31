#!/usr/bin/env python3
"""WebP pictures, usually named ".png": SDL_image is built without them.

Compiles the shipped reader of both engines against a small SDL and reads a
real picture with it: the values must be the ones in the file, transparent
pixels included. Then checks what is not WebP is left alone, that a damaged
file fails without taking the game down, and that the picture loader of each
engine and each project uses it.
"""
import base64
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
ENGINES = ("mkxp-z-apple-mobile", "mkxp-z")
# 3 x 2, lossless, every pixel different; written by libwebp.
WEBP = base64.b64decode(
    "UklGRlAAAABXRUJQVlA4TEMAAAAvAkAAEC+gkG0E6CDOn+IFOigibZvx+fd0R4dTyDYCNJJT+NRPUGHbNkjp8f49"
    "CAAQTwXl7J9vhYCETMknA0T0PzYAAA==")

SDL = {
    "SDL_rwops.h": r'''#pragma once
#include <cstdint>
#include <cstdio>
typedef int64_t Sint64;
#define RW_SEEK_SET 0
struct SDL_RWops { FILE *file; };
extern int openFiles;
inline Sint64 SDL_RWtell(SDL_RWops *o) { return ftell(o->file); }
inline Sint64 SDL_RWseek(SDL_RWops *o, Sint64 at, int from) { return fseek(o->file, (long)at, from); }
inline Sint64 SDL_RWsize(SDL_RWops *o) {
    long at = ftell(o->file); fseek(o->file, 0, SEEK_END);
    long size = ftell(o->file); fseek(o->file, at, SEEK_SET); return size;
}
inline size_t SDL_RWread(SDL_RWops *o, void *to, size_t size, size_t n) { return fread(to, size, n, o->file); }
inline int SDL_RWclose(SDL_RWops *o) { --openFiles; return fclose(o->file); }
''',
    "SDL_error.h": "#pragma once\n#include <string>\nextern std::string lastError;\n"
                   "inline int SDL_SetError(const char *text) { lastError = text; return -1; }\n",
    "SDL_surface.h": r'''#pragma once
#include <cstdlib>
#define SDL_PIXELFORMAT_RGBA32 376840196
struct SDL_Surface { int w, h, pitch; void *pixels; };
inline SDL_Surface *SDL_CreateRGBSurfaceWithFormat(int, int w, int h, int, unsigned) {
    // Wider rows than the picture, as SDL is free to do.
    return new SDL_Surface{w, h, w * 4 + 20, calloc((size_t)h, (size_t)w * 4 + 20)};
}
''',
}

PROGRAM = r'''
#include "webp-picture.h"
#include <SDL_error.h>
#include <SDL_rwops.h>
#include <SDL_surface.h>
#include <cstring>
int openFiles = 0;
std::string lastError;
static int failures = 0;
static void check(bool ok, const char *what) { if (!ok) { ++failures; fprintf(stderr, "%s; ", what); } }
static SDL_RWops open(const char *path) { ++openFiles; return SDL_RWops{fopen(path, "rb")}; }
int main(int, char **argv) {
    const unsigned char expected[2][12] = {
        {255, 0, 0, 255, 0, 128, 0, 255, 10, 20, 30, 255},
        {200, 100, 50, 128, 9, 200, 77, 3, 0, 0, 0, 0}};
    SDL_RWops good = open(argv[1]);
    check(isWebPPicture(good), "a WebP picture is not recognised");
    check(SDL_RWtell(&good) == 0, "looking at the picture moved the reading position");
    SDL_Surface *surface = loadWebPPicture(good);
    check(surface && surface->w == 3 && surface->h == 2, "wrong size");
    if (surface)
        for (int y = 0; y < 2; ++y) {
            const unsigned char *row = (const unsigned char *)surface->pixels + y * surface->pitch;
            for (int x = 0; x < 12; ++x) {
                // Colours of nearly transparent pixels may lose detail: nobody sees it.
                const int alpha = expected[y][x / 4 * 4 + 3];
                const int slack = x % 4 == 3 || alpha == 255 ? 0 : alpha > 100 ? 1 : 255;
                if (abs(row[x] - expected[y][x]) > slack) {
                    ++failures;
                    fprintf(stderr, "value %d,%d is %d instead of %d; ", x, y, row[x], expected[y][x]);
                }
            }
        }
    for (int i = 2; i < 5; ++i) {   // PNG, too short, another RIFF file
        SDL_RWops other = open(argv[i]);
        check(!isWebPPicture(other), "something else passes for WebP");
        check(SDL_RWtell(&other) == 0, "the next reader would start halfway");
        SDL_RWclose(&other);
    }
    lastError.clear();
    SDL_RWops broken = open(argv[5]);
    check(isWebPPicture(broken) && !loadWebPPicture(broken), "a damaged picture was accepted");
    check(!lastError.empty(), "a damaged picture gives no reason");
    check(openFiles == 0, "a file was left open");
    return failures != 0;
}
'''

failures = []
with tempfile.TemporaryDirectory(prefix="fgplay-webp-") as work:
    work = pathlib.Path(work)
    for name, text in SDL.items():
        (work / name).write_text(text)
    (work / "main.cpp").write_text(PROGRAM)
    files = {"good": WEBP, "png": b"\x89PNG\r\n\x1a\n" + bytes(32), "short": b"RIFF",
             "sound": b"RIFF\x20\0\0\0WAVEfmt " + bytes(32), "broken": WEBP[:30]}
    for name, data in files.items():
        (work / name).write_bytes(data)
    for engine in ENGINES:
        source = ROOT / "ThirdParty" / engine / "src"
        reader = source / "util/webp-picture.cpp"
        loader = (source / "display/bitmap.cpp").read_text()
        if "surface = loadWebPPicture(ops);" not in loader or \
                loader.index("isWebPPicture(ops)") > loader.index("IMG_LoadTyped_RW(&ops"):
            failures.append(f"{engine}: Bitmap.new does not read WebP pictures")
        if not reader.is_file():
            failures.append(f"{engine}: there is no WebP reader")
            continue
        program = work / f"webp-{engine}"
        build = subprocess.run(
            ["xcrun", "clang++", "-std=c++17", "-Wall", "-Werror", "-fsanitize=address,undefined",
             f"-I{work}", f"-I{reader.parent}", str(work / "main.cpp"), str(reader), "-o", str(program),
             "-framework", "ImageIO", "-framework", "CoreGraphics", "-framework", "Accelerate",
             "-framework", "CoreFoundation"], capture_output=True, text=True)
        if build.returncode:
            failures.append(f"{engine}: does not compile\n{build.stderr[-1500:]}")
            continue
        result = subprocess.run([str(program)] + [str(work / name) for name in files],
                                capture_output=True, text=True, timeout=60)
        if result.returncode:
            failures.append(f"{engine}: {result.stderr[-1500:]}")
readers = {(ROOT / "ThirdParty" / engine / "src/util/webp-picture.cpp").read_bytes() for engine in ENGINES
           if (ROOT / "ThirdParty" / engine / "src/util/webp-picture.cpp").is_file()}
if len(readers) != 1:
    failures.append("the two engines read WebP differently")
project = (ROOT / "project.yml").read_text()
if "src/util/webp-picture.cpp" not in project or \
        not all(f"- -framework {name}\n" in project for name in ("ImageIO", "Accelerate")):
    failures.append("the iPhone app does not build the WebP reader")
if "webp-picture.cpp in Sources" not in (ROOT / "ThirdParty/mkxp-z/macos/mkxp-z.xcodeproj/project.pbxproj").read_text():
    failures.append("the Mac engine does not build the WebP reader")
for failure in failures:
    print("FAIL", failure)
if failures:
    raise SystemExit(1)
print(f"PASS webp-picture on {len(ENGINES)} engines")
