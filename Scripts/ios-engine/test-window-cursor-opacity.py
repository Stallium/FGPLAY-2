#!/usr/bin/env python3
"""The cursor of a VX or VX Ace window fades with the window's contents.

Compiles the shipped updateCursorAlpha and setContentsOpacity of both engines
against a small window and looks at the colour of the cursor.
"""
import argparse
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
ENGINES = ("mkxp-z-apple-mobile", "mkxp-z")


def function(source, signature):
    start = source.index(signature)
    cursor = source.index("{", start) + 1
    depth = 1
    while depth:
        depth += (source[cursor] == "{") - (source[cursor] == "}")
        cursor += 1
    return source[start:cursor]


PROGRAM = r'''
#include <cassert>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>
struct Vec4 { float x, y, z, w; Vec4(float x = 0, float y = 0, float z = 0, float w = 0) : x(x), y(y), z(z), w(w) {} };
struct Vertex { Vec4 color; };
struct Quad {
    Vec4 color;
    static void setColor(Vertex *vertices, const Vec4 &c) { for (int i = 0; i < 4; ++i) vertices[i].color = c; }
    void setColor(const Vec4 &c) { color = c; }
};
struct NormValue {
    int unNorm; float norm;
    NormValue(int value) : unNorm(value), norm(value / 255.0f) {}
    void operator=(int value) { unNorm = value; norm = value / 255.0f; }
    bool operator==(int value) const { return unNorm == value; }
};
struct Vertices { std::vector<Vertex> vertices; size_t count() const { return vertices.size() / 4; } };
static const uint8_t cursorAlpha[] = { 255, 128 };
struct WindowVXPrivate {
    NormValue contentsOpacity = 255;
    Quad contentsQuad;
    Vertices cursorVert;
    int cursorAlphaIdx = 0;
    bool cursorVertArrayDirty = false;
    @UPDATE@
};
struct WindowVX {
    WindowVXPrivate *p = new WindowVXPrivate;
    ~WindowVX() { delete p; }
    void guardDisposed() {}
    void setContentsOpacity(int value);
};
@SETTER@
int main() {
    WindowVX window;
    window.setContentsOpacity(200);          // No cursor yet.
    window.p->cursorVert.vertices.resize(8);
    window.p->updateCursorAlpha();
    const auto alpha = [&](size_t i) { return window.p->cursorVert.vertices[i].color.w; };
    assert(std::fabs(alpha(0) - 200 / 255.0f) < 0.001f);
    window.p->cursorVertArrayDirty = false;
    window.setContentsOpacity(0);
    assert(alpha(0) == 0 && alpha(7) == 0 && window.p->cursorVertArrayDirty);
    window.p->cursorAlphaIdx = 1;
    window.p->updateCursorAlpha();           // The next step of its blinking.
    assert(alpha(0) == 0);
    window.setContentsOpacity(255);
    assert(std::fabs(alpha(7) - 128 / 255.0f) < 0.001f);
}
'''

argparse.ArgumentParser(description=__doc__).parse_args()
failures = []
with tempfile.TemporaryDirectory() as work:
    for engine in ENGINES:
        source = (ROOT / "ThirdParty" / engine / "src/display/windowvx.cpp").read_text()
        main = pathlib.Path(work) / (engine + ".cpp")
        main.write_text(PROGRAM.replace("@UPDATE@", function(source, "void updateCursorAlpha()"))
                        .replace("@SETTER@", function(source, "void WindowVX::setContentsOpacity(int value)")))
        tool = main.with_suffix("")
        subprocess.run(["xcrun", "clang++", "-std=c++14", "-Wall", "-Wextra", "-Werror", "-fsanitize=address,undefined",
                        str(main), "-o", str(tool)], check=True)
        run = subprocess.run([str(tool)], capture_output=True, text=True)
        if run.returncode:
            failures.append(f"{engine}: {run.stderr[:300]}")
for failure in failures:
    print("FAIL", failure)
if failures:
    raise SystemExit(1)
print(f"PASS window-cursor-opacity on {len(ENGINES)} engines")
