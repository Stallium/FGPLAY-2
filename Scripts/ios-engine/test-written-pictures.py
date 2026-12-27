#!/usr/bin/env python3
"""Pictures a game writes while it runs: the thumbnail of a save, a photo.

The engine's search path only knows the files the game came with. Compiles the
shipped reader of bitmap.cpp, of both engines, against a small SDL and reads
real files with it; then checks that Bitmap.new falls back to it, and only
when the picture is not among the game's files.
"""
import argparse
import pathlib
import re
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
ENGINES = ("mkxp-z-apple-mobile", "mkxp-z")


def function(source, signature):
    start = source.find(signature)
    if start < 0:
        return None
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


PROGRAM = r'''
#include <cassert>
#include <cstdio>
#include <string>
#include <string.h>
#include <sys/stat.h>
struct SDL_RWops { FILE *file; };
static int opened = 0;
SDL_RWops *SDL_RWFromFile(const char *name, const char *mode) {
    FILE *file = fopen(name, mode);
    if (!file) return nullptr;
    ++opened;
    return new SDL_RWops{file};
}
int SDL_RWclose(SDL_RWops *ops) { fclose(ops->file); delete ops; --opened; return 0; }
struct BitmapOpenHandler {
    void *gif = nullptr;
    bool isGif = false;
    std::string text, extension;
    bool tryRead(SDL_RWops &ops, const char *ext) {
        char data[32] = {0};
        text.assign(data, fread(data, 1, sizeof(data), ops.file));
        extension = ext ? ext : "";
        if (isGif) gif = this;             // Read by the GIF library: still open.
        else SDL_RWclose(&ops);            // SDL_image closes it.
        return true;
    }
};
@FUNCTION@
int main(int, char **argv) {
    const std::string folder = argv[1];
    BitmapOpenHandler picture;
    assert(readWrittenPicture(picture, (folder + "/1.cdat").c_str()));
    assert(picture.text == "thumbnail" && picture.extension == "cdat" && opened == 0);
    BitmapOpenHandler gif;
    gif.isGif = true;
    assert(readWrittenPicture(gif, (folder + "/noextension").c_str()));
    assert(gif.text == "moving" && gif.extension.empty() && opened == 0);
    BitmapOpenHandler none;
    assert(!readWrittenPicture(none, (folder + "/2.cdat").c_str()));
    assert(!readWrittenPicture(none, folder.c_str()));
    assert(none.text.empty() && opened == 0);
}
'''

argparse.ArgumentParser(description=__doc__).parse_args()
failures = []
with tempfile.TemporaryDirectory() as work:
    work = pathlib.Path(work)
    (work / "game").mkdir()
    (work / "game/1.cdat").write_text("thumbnail")
    (work / "game/noextension").write_text("moving")
    for engine in ENGINES:
        source = (ROOT / "ThirdParty" / engine / "src/display/bitmap.cpp").read_text()
        reader = function(source, "static bool readWrittenPicture(")
        if not reader:
            failures.append(f"{engine}: no reader for pictures written by the game")
            continue
        main = work / (engine + ".cpp")
        main.write_text(PROGRAM.replace("@FUNCTION@", reader))
        tool = main.with_suffix("")
        subprocess.run(["xcrun", "clang++", "-std=c++14", "-Wall", "-Wextra", "-Werror", "-fsanitize=address,undefined",
                        str(main), "-o", str(tool)], check=True)
        run = subprocess.run([str(tool), str(work / "game")], capture_output=True, text=True)
        if run.returncode:
            failures.append(f"{engine}: {run.stderr[:300]}")
        constructor = function(source, "Bitmap::Bitmap(const char *filename)")
        if not re.search(r"openRead\(handler, filename\);\s*\} catch \(const Exception &e\) \{\s*"
                         r"if \(e\.type != Exception::NoFileError \|\| !readWrittenPicture\(handler, filename\)\)\s*throw;",
                         constructor):
            failures.append(f"{engine}: Bitmap.new does not fall back to it")
for failure in failures:
    print("FAIL", failure)
if failures:
    raise SystemExit(1)
print(f"PASS written-pictures on {len(ENGINES)} engines")
