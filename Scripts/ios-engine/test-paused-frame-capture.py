#!/usr/bin/env python3
"""Paused-frame capture contract of app_bridge (the pause menu's "Captura").

Compiles the exact snapshot state and functions extracted from app_bridge.cpp
against the real app_bridge.h and probes them under ASan/UBSan and TSan, then
checks the call sites that tie the capture to the presentation drain and the
Graphics readback. No GL driver, app, simulator or game is involved: the
handler is a stub that publishes a synthetic frame like Graphics does.
"""
import argparse
import hashlib
import json
import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[2]
BRIDGE = ROOT / "ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp"
HEADER = BRIDGE.with_suffix(".h")
GRAPHICS = ROOT / "ThirdParty/mkxp-z-apple-mobile/src/display/graphics.cpp"

FUNCTIONS = [
    "static void clearSnapshotLocked",
    "void mkxp_setSnapshot",
    "bool mkxp_copySnapshotRGBA",
    "bool mkxp_getSnapshotSize",
    "void mkxp_requestPausedFrameCapture",
    "void mkxp_cancelPausedFrameCapture",
    "bool mkxp_isPausedFrameCaptureRequested",
    "void mkxp_setPausedFrameCaptureHandler",
    "static void capturePausedFrameIfRequested",
]

PRELUDE = r"""
#include "app_bridge.h"
#include <atomic>
#include <cassert>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <thread>
#include <vector>
"""

PROBES = r"""
static std::atomic<int> handlerCalls{0};
static int handlerWidth = 3, handlerHeight = 2;

// Stands in for GraphicsPrivate::capturePausedFrame: opaque top-down RGBA.
static void publishSyntheticFrame() {
    ++handlerCalls;
    std::vector<unsigned char> pixels(handlerWidth * handlerHeight * 4);
    for (size_t i = 0; i < pixels.size(); ++i)
        pixels[i] = (i % 4 == 3) ? 255 : (unsigned char)(i / 4);
    mkxp_setSnapshot(pixels.data(), handlerWidth, handlerHeight);
}

static bool hasSnapshot() { return mkxp_getSnapshotSize(nullptr, nullptr); }

static void drain(bool closing) {
    s_presentationSuspendRequested.store(closing);
    capturePausedFrameIfRequested();
}

static void contract() {
    int w = -1, h = -1;
    unsigned char probe[4] = {0};
    assert(!mkxp_getSnapshotSize(&w, &h) && w == -1 && h == -1);
    assert(!mkxp_copySnapshotRGBA(probe, sizeof probe, &w, &h));
    assert(!mkxp_isPausedFrameCaptureRequested());

    // Nothing is read back unless the host asked for it.
    mkxp_setPausedFrameCaptureHandler(publishSyntheticFrame);
    drain(true);
    assert(handlerCalls == 0 && !hasSnapshot());

    // Arming drops the previous pause's frame.
    const unsigned char old[8] = {1, 2, 3, 4, 5, 6, 7, 8};
    mkxp_setSnapshot(old, 2, 1);
    assert(hasSnapshot());
    mkxp_requestPausedFrameCapture();
    assert(mkxp_isPausedFrameCaptureRequested() && !hasSnapshot());

    // A resize drain keeps the request for the close that follows.
    drain(false);
    assert(handlerCalls == 0 && mkxp_isPausedFrameCaptureRequested());

    // The close drain consumes it exactly once.
    drain(true);
    assert(handlerCalls == 1 && !mkxp_isPausedFrameCaptureRequested());
    drain(true);
    assert(handlerCalls == 1);

    // Copy contract: sizes first, then an exact or larger buffer.
    assert(mkxp_getSnapshotSize(&w, &h) && w == 3 && h == 2);
    std::vector<unsigned char> frame(w * h * 4, 0xEE);
    int cw = 0, ch = 0;
    assert(!mkxp_copySnapshotRGBA(frame.data(), (int)frame.size() - 1, &cw, &ch));
    assert(cw == 0 && ch == 0);
    assert(!mkxp_copySnapshotRGBA(nullptr, (int)frame.size(), &cw, &ch));
    assert(mkxp_copySnapshotRGBA(frame.data(), (int)frame.size(), &cw, &ch));
    assert(cw == 3 && ch == 2);
    for (size_t i = 0; i < frame.size(); ++i)
        assert(frame[i] == ((i % 4 == 3) ? 255 : (unsigned char)(i / 4)));
    assert(mkxp_copySnapshotRGBA(frame.data(), (int)frame.size(), nullptr, nullptr));
    // Reading never consumes: the menu can save the same frame again.
    assert(hasSnapshot());

    // Cancel withdraws an unconsumed request (resume / reopen / reset).
    mkxp_requestPausedFrameCapture();
    mkxp_cancelPausedFrameCapture();
    drain(true);
    assert(handlerCalls == 1 && !hasSnapshot());

    // Without a Graphics handler the request is still consumed, harmlessly.
    mkxp_setPausedFrameCaptureHandler(nullptr);
    mkxp_requestPausedFrameCapture();
    drain(true);
    assert(handlerCalls == 1 && !mkxp_isPausedFrameCaptureRequested() && !hasSnapshot());
    mkxp_setPausedFrameCaptureHandler(publishSyntheticFrame);

    // Invalid publications clear instead of keeping a stale or torn frame.
    mkxp_setSnapshot(old, 2, 1);
    mkxp_setSnapshot(nullptr, 2, 1);
    assert(!hasSnapshot());
    mkxp_setSnapshot(old, 2, 1);
    mkxp_setSnapshot(old, 0, 1);
    assert(!hasSnapshot());
    mkxp_setSnapshot(old, 2, 1);
    mkxp_setSnapshot(old, MKXP_SNAPSHOT_MAX_DIMENSION + 1, 1);
    assert(!hasSnapshot());
    mkxp_setSnapshot(old, 2, 1);
    mkxp_setSnapshot(old, 1, -2);
    assert(!hasSnapshot());
}

// UIKit copies while RGSS republishes: every copy must be one whole frame.
static void concurrency() {
    std::atomic<bool> done{false};
    std::thread writer([&] {
        for (int round = 0; round < 3000; ++round) {
            const int w = 1 + round % 17, h = 1 + round % 5;
            std::vector<unsigned char> pixels(w * h * 4, (unsigned char)(w * 7 + h));
            mkxp_setSnapshot(pixels.data(), w, h);
            if (round % 50 == 0) {
                mkxp_requestPausedFrameCapture();
                drain(true);
            }
        }
        done = true;
    });
    std::vector<std::thread> readers;
    for (int r = 0; r < 3; ++r) {
        readers.emplace_back([&] {
            std::vector<unsigned char> buffer(17 * 5 * 4);
            unsigned copies = 0;
            while (!done || copies == 0) {
                int w = 0, h = 0;
                if (!mkxp_copySnapshotRGBA(buffer.data(), (int)buffer.size(), &w, &h))
                    continue;
                ++copies;
                assert(w >= 1 && h >= 1 && w * h * 4 <= (int)buffer.size());
                if (w == handlerWidth && h == handlerHeight && buffer[3] == 255)
                    continue;  // a synthetic handler frame
                for (int i = 0; i < w * h * 4; ++i)
                    assert(buffer[i] == (unsigned char)(w * 7 + h));
            }
        });
    }
    writer.join();
    for (auto &reader : readers)
        reader.join();
}

int main() {
    contract();
    concurrency();
    std::puts("PASS paused-frame-capture");
    return 0;
}
"""


def extract(text, signature):
    """Returns the complete definition that starts with `signature`."""
    # A definition, not a forward declaration: the parameter list is followed
    # by the body (constructors may carry an initializer list first).
    match = re.search(r"(?m)^" + re.escape(signature) + r"\s*\([^;{]*\)[^;{]*\{", text)
    if not match:
        raise SystemExit(f"Missing definition: {signature}")
    start = match.start()
    index = match.end()
    depth = 1
    while depth:
        depth += {"{": 1, "}": -1}.get(text[index], 0)
        index += 1
    return text[start:index]


def body(text, signature):
    return extract(text, signature)


def ordered(haystack, needles, label):
    position = -1
    for needle in needles:
        found = haystack.find(needle, position + 1)
        if found < 0:
            raise AssertionError(f"{label}: missing or out of order: {needle}")
        position = found


def check_call_sites(bridge, graphics):
    """The parts that need GL or the full bridge, checked at the source."""
    ordered(body(bridge, "void mkxp_servicePresentationDrain"), [
        "if (s_presentationDepth != 0 || s_resourceDisposalDepth != 0)",
        "std::lock_guard<std::recursive_timed_mutex> gate(",
        "capturePausedFrameIfRequested();",
        "glFinish();",
        "s_presentationDrainCompleted = generation;",
        "mkxp_reportGPUQuiesced();",
        "s_presentationDrainCV.notify_all();",
    ], "drain")
    ordered(body(bridge, "void mkxp_requestResume"), [
        "mkxp_cancelPausedFrameCapture();",
        "publishLifecycleRequest(true);",
    ], "resume")
    apply = body(bridge, "int mkxp_applyPresentationState")
    reopen = apply[:apply.index("uint64_t drainGeneration = 0;")]
    ordered(reopen, [
        "if (!s_presentationDesiredState.isCurrent(desiredStateToken))",
        "s_presentationSuspendRequested.store(",
        "mkxp_cancelPausedFrameCapture();",
    ], "reopen")
    ordered(body(bridge, "void mkxp_resetSessionState"), [
        "mkxp_cancelPausedFrameCapture();",
        "clearSnapshotLocked();",
    ], "reset")

    capture = body(graphics, "    void capturePausedFrame")
    ordered(capture, [
        "TEXFBO &source = frozen ? frozenScene : screen.getPP().frontBuffer();",
        "FBO::bind(source.fbo);",
        "gl.ReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE,",
        "FBO::bind(previous);",
        "pixels[alpha] = 255;",
        "mkxp_setSnapshot(pixels.data(), width, height);",
    ], "graphics readback")
    if "IOSFrameSubmissionScope" in capture or "swapGLBuffer" in capture:
        raise AssertionError("The readback must not admit or present a frame")
    # Registered for exactly the lifetime of the GraphicsPrivate that owns the
    # framebuffers the handler reads (both run on the RGSS thread).
    start = graphics.index("    GraphicsPrivate(RGSSThreadData *rtData)")
    destructor = graphics.index("    ~GraphicsPrivate() {", start)
    ordered(graphics[start:destructor], [
        "TEXFBO::linkFBO(frozenScene);",
        "s_pausedFrameCaptureOwner = this;",
        "mkxp_setPausedFrameCaptureHandler(capturePausedFrameFromDrain);",
    ], "graphics registration")
    ordered(graphics[destructor:graphics.index("\n    }\n", destructor)], [
        "mkxp_setPausedFrameCaptureHandler(nullptr);",
        "s_pausedFrameCaptureOwner = nullptr;",
        "TEXFBO::fini(frozenScene);",
    ], "graphics unregistration")
    ordered(body(graphics, "static void capturePausedFrameFromDrain"), [
        "if (s_pausedFrameCaptureOwner)",
        "s_pausedFrameCaptureOwner->capturePausedFrame();",
    ], "graphics handler")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=pathlib.Path, required=True)
    args = parser.parse_args()
    if args.output.exists():
        parser.error(f"Refusing to reuse {args.output}")
    args.output.mkdir(parents=True)

    sources = {str(p): sha(p) for p in (BRIDGE, HEADER, GRAPHICS)}
    bridge = BRIDGE.read_text()
    graphics = GRAPHICS.read_text()
    receipt = {"status": "STARTED", "sources_sha256": sources, "runs": [],
               "limits": ["Exact bridge state/functions with a stub handler.",
                          "Drain, resume, reopen, reset and the Graphics readback "
                          "are checked as ordered source call sites, not executed."]}
    try:
        check_call_sites(bridge, graphics)
        receipt["call_sites"] = "PASS"

        state_start = bridge.index("// Snapshot buffer: owned by the bridge")
        state_end = bridge.index("static void capturePausedFrameIfRequested();", state_start)
        state = bridge[state_start:state_end + len("static void capturePausedFrameIfRequested();")]
        suspend = "static std::atomic<bool> s_presentationSuspendRequested{false};"
        assert suspend in bridge, suspend
        definitions = "\n\n".join(extract(bridge, name) for name in FUNCTIONS)
        source = PRELUDE + suspend + "\n" + state + "\n\n" + definitions + "\n" + PROBES
        frozen = args.output / "paused-frame-capture.cpp"
        frozen.write_text(source)

        for variant, flags in [("asan-ubsan", ["-fsanitize=address,undefined"]),
                               ("tsan", ["-fsanitize=thread"])]:
            executable = args.output / variant
            argv = ["xcrun", "clang++", "-std=c++14", "-O1", "-g", "-Wall", "-Wextra",
                    "-Werror", "-pthread", "-fno-omit-frame-pointer",
                    "-fno-sanitize-recover=all", *flags, "-I", str(HEADER.parent),
                    str(frozen), "-o", str(executable)]
            built = subprocess.run(argv, capture_output=True, text=True, timeout=120)
            (args.output / f"{variant}-compile.log").write_text(built.stdout + built.stderr)
            assert built.returncode == 0, built.stderr
            ran = subprocess.run([str(executable)], capture_output=True, text=True, timeout=60)
            (args.output / f"{variant}.log").write_text(ran.stdout + ran.stderr)
            receipt["runs"].append({"variant": variant, "exit_code": ran.returncode,
                                    "stdout": ran.stdout.strip()})
            assert ran.returncode == 0 and ran.stdout.strip() == "PASS paused-frame-capture", \
                ran.stdout + ran.stderr
            print(f"{variant}: PASS")

        receipt["sources_unchanged"] = all(
            sha(pathlib.Path(p)) == digest for p, digest in sources.items())
        assert receipt["sources_unchanged"], "Sources changed while testing"
        receipt["status"] = "PASS_PAUSED_FRAME_CAPTURE"
    finally:
        (args.output / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
    print(receipt["status"])


if __name__ == "__main__":
    main()
