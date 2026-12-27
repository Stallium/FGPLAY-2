#!/usr/bin/env python3
"""The app is put aside (Control Center, a call, Home) at a bad moment.

Compiles the real presentation gate, notice waits, start-up wait and HUD
getters extracted from app_bridge.cpp and runs them with the host and the game
on their own threads. A second program leaves the game while its files are
still being listed. No GL driver, app, simulator or game is involved.
"""
import argparse
import pathlib
import re
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
ENGINE = ROOT / "ThirdParty/mkxp-z-apple-mobile/src"

PRELUDE = r"""
#include <CoreFoundation/CoreFoundation.h>
#include <pthread.h>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include "app_bridge.h"
#include "presentation_state_ledger.h"
#undef TARGET_OS_IPHONE
#define TARGET_OS_IPHONE 1
#define os_signpost_event_emit(...) ((void)0)
using namespace std::chrono_literals;

// What the extracted code uses from the rest of the engine.
static std::atomic<int> gpuFlushes{0};
static void glFinish() { ++gpuFlushes; }
static void capturePausedFrameIfRequested() {}
static std::atomic<bool> s_terminateRequested{false}, s_engineTerminated{false};
static std::atomic<uint64_t> s_graphicsMetricsAppliedGeneration{0};
struct EventThread {
    static uint64_t closePointerIngressForSurfaceMutation() { return 0; }
    static void openPointerIngressForAppliedSurface(uint64_t) {}
    static void restorePointerIngressForAppliedSurface(uint64_t, uint64_t) {}
};
struct InfoCallback {
    std::atomic<int> shown{0};
    bool isSet() const { return true; }
    void fire(const char *) { ++shown; }
} s_infoMsgCb;
static std::mutex s_infoDismissMutex;
static std::condition_variable s_infoDismissCV;
static std::atomic<bool> s_infoDismissed{false}, s_infoAwaitingDismiss{false};
void mkxp_presentErrorAndWait(const char *) {}
void mkxp_debugLog(const char *, const char *, const char *) {}
void mkxp_reportGPUQuiesced(void) {}
void mkxp_cancelPausedFrameCapture(void) {}
bool mkxp_pointerIngressCanOpen(void) { return true; }
static std::atomic<bool> s_pathSet{false};
static std::mutex s_pathMutex;
static std::string s_gamePath;
static std::atomic<bool> inFront{false};
extern "C" bool mkxp_isAppInFront(void) { return inFront; }

// The game thread's pause: it stays inside until the host resumes.
static std::atomic<bool> pauseRequested{false}, pauseAcknowledged{false};
void mkxp_checkPause(void) {
    while (pauseRequested) {
        pauseAcknowledged = true;
        std::this_thread::sleep_for(1ms);
    }
    pauseAcknowledged = false;
}

// The engine objects the game thread destroys when a game closes.
static std::atomic<int> singletonReads{0};
struct SharedState {
    struct Config { int rgssVersion = 3; struct { std::string title = "old"; } game; };
    struct Data { Config config; } data;
    struct Graphics { double averageFrameRate() { return 40; } } gfx;
    Graphics &graphics() { ++singletonReads; return gfx; }
    Data &rtData() { ++singletonReads; return data; }
    static SharedState *instance;
};
static SharedState dying;
SharedState *SharedState::instance = &dying;
"""

PROBES = r"""
static int failures = 0;
static void check(bool condition, const char *what) {
    std::printf("%s %s\n", condition ? "ok  " : "FAIL", what);
    if (!condition) ++failures;
}
template <typename Condition> static bool soon(Condition condition) {
    for (int i = 0; i < 2000 && !condition(); ++i) std::this_thread::sleep_for(1ms);
    return condition();
}

/// Control Center while the game shows a message and waits for the player.
static void noticeOpen() {
    std::atomic<bool> finished{false};
    std::thread game([&] { mkxp_presentInfoAndWait("Hola"); finished = true; });
    check(soon([] { return s_infoMsgCb.shown == 1; }), "the game shows its message");

    pauseRequested = true;
    const int flushes = gpuFlushes;
    const int closed = mkxp_applyPresentationState(mkxp_requestPresentationState(true));
    check(closed == MKXP_PRESENTATION_APPLY_APPLIED && gpuFlushes > flushes,
          "the image is put away with the message open");
    check(soon([] { return pauseAcknowledged.load(); }), "and the game answers the pause");

    pauseRequested = false;
    check(mkxp_applyPresentationState(mkxp_requestPresentationState(false)) == MKXP_PRESENTATION_APPLY_APPLIED,
          "coming back reopens the image");
    check(!finished, "the message is still there");
    mkxp_signalInfoDismissed();
    check(soon([&] { return finished.load(); }), "closing it lets the game go on");
    if (finished) game.join(); else game.detach();
}

/// Control Center while a script works for longer than the drain deadline.
static void longScript() {
    std::atomic<bool> release{false}, drew{false};
    std::thread game([&] {
        while (!release) std::this_thread::sleep_for(1ms);
        mkxp_servicePresentationDrain();
        drew = mkxp_beginPresentation();
        if (drew) mkxp_endPresentation();
    });
    const int closed = mkxp_applyPresentationState(mkxp_requestPresentationState(true));
    check(closed != MKXP_PRESENTATION_APPLY_FAILED, "a busy game is late, not broken");
    release = true;
    game.join();
    check(!drew, "no image is drawn while the app is aside");
    check(mkxp_applyPresentationState(mkxp_requestPresentationState(false)) == MKXP_PRESENTATION_APPLY_APPLIED,
          "coming back reopens the image");
    std::thread([&] { drew = mkxp_beginPresentation(); if (drew) mkxp_endPresentation(); }).join();
    check(drew, "and the game draws again");
}

/// The game is chosen, but the app is not in front when the engine would start.
static void startAside() {
    mkxp_requestPresentationState(true);
    s_gamePath = "/game";
    s_pathSet = true;
    std::atomic<bool> cameBack{false};
    std::thread player([&] { std::this_thread::sleep_for(300ms); cameBack = true; inFront = true; });
    const std::string path = mkxp_waitForGamePath();
    check(cameBack && path == "/game", "the engine starts once the app is in front");
    player.join();
    // The pause it left behind is only answered later, by the game thread.
    mkxp_beginRendererSetup();
    check(mkxp_isPresentationOperationActiveOnCurrentThread() && mkxp_isPresentationSuspended(),
          "the driver is set up although the game is paused");
    mkxp_endPresentation();
    check(!mkxp_beginPresentation(), "and still no image is drawn");
    mkxp_applyPresentationState(mkxp_requestPresentationState(false));
}

/// The FPS counter asks while the game thread destroys the engine.
static void hudWhileClosing() {
    mkxp_publishRGSSVersion(1);
    mkxp_publishAverageFPS(39.5);
    check(mkxp_getAverageFPS() == 39.5 && mkxp_getRGSSVersion() == 1, "the counter shows what was published");
    check(singletonReads == 0, "the counter never touches the engine being destroyed");
    s_engineTerminated = true;
    check(mkxp_getAverageFPS() == 0 && mkxp_getRGSSVersion() == 0, "nothing is shown once it closed");
}

int main() {
    std::setvbuf(stdout, nullptr, _IOLBF, 0);
    noticeOpen();
    longScript();
    startAside();
    hudWhileClosing();
    std::puts(failures ? "FAILED game interruptions" : "PASS game interruptions");
    return failures ? 1 : 0;
}
"""

# The player leaves while the game is still opening: the real guard of the game
# thread around the real start of the file listing.
LEAVING = r"""
#import <Foundation/Foundation.h>
#include <cstdio>
#include <string>
#include "app_bridge.h"
#include "ios_fatal_report.h"
#include "util/exception.h"
static int leaving = 0, shutdowns = 0;
static bool endedCleanly = false;
static std::string shownError;
int mkxp_isTerminateRequested(void) { return leaving; }
void mkxp_setEngineExitedCleanly(void) { endedCleanly = true; }
void mkxp_debugLog(const char *, const char *, const char *) {}
void mkxp_setErrorMessage(const char *) {}
extern "C" void mkxp_noteRgssThreadFailure(void *, const char *message) { shownError = message; }
extern "C" void mkxp_rgssThreadShutdownAfterFailure(void *) { ++shutdowns; }
struct Session { struct { bool rqTerm = false; } data; decltype(data) &rtData() { return data; } };
static Session *shState = nullptr;
static int listed = 0;
static void listFile() {
%s
    ++listed;
}
int main() {
    int failures = 0;
    auto check = [&](bool condition, const char *what) {
        std::printf("%%s %%s\n", condition ? "ok  " : "FAIL", what);
        if (!condition) ++failures;
    };
    auto open = [](void *) { listFile(); return 0; };
    mkxp_guardedRgssThreadMain(&failures, open);
    check(listed == 1 && shownError.empty() && !shutdowns, "the files are listed while the game opens");
    leaving = 1;
    mkxp_guardedRgssThreadMain(&failures, open);
    check(listed == 1 && shutdowns == 1, "leaving stops the listing");
    check(endedCleanly && shownError.empty(), "and is not shown as a failure of the game");
    mkxp_guardedRgssThreadMain(&failures, [](void *) -> int { throw Exception(Exception::MKXPError, "broken"); });
    check(shownError == "broken", "a real failure still is");
    std::puts(failures ? "FAILED leaving while opening" : "PASS leaving while opening");
    return failures ? 1 : 0;
}
"""


def between(text, start, end):
    first = text.index(start)
    return text[first:text.index(end, first)]


def function(text, signature):
    """The whole definition, not a forward declaration."""
    match = re.search(r"(?m)^" + re.escape(signature) + r"\s*\([^;{]*\)[^;{]*\{", text)
    if not match:
        raise SystemExit(f"Missing definition: {signature}")
    return text[match.start():text.index("\n}\n", match.start()) + 3]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=pathlib.Path, default=ENGINE / "app_bridge.cpp")
    parser.add_argument("--filesystem", type=pathlib.Path, default=ENGINE / "filesystem/filesystem.cpp")
    arguments = parser.parse_args()
    source = arguments.source.read_text()

    # The code under test, verbatim.
    parts = [between(source, "static std::recursive_timed_mutex s_presentationMutex;",
                     "// Game viewport rect in logical points")]
    parts.append(between(source, "static std::atomic<double> s_averageFPS", "\n\n"))
    parts.append(between(source, "static uint64_t requestPresentationDrain()", "void mkxp_reportGPUQuiesced(void) {"))
    parts += [function(source, name) for name in (
        "static void waitForDismissal", "void mkxp_presentInfoAndWait", "void mkxp_signalInfoDismissed",
        "const char *mkxp_waitForGamePath", "void mkxp_publishAverageFPS", "void mkxp_publishRGSSVersion",
        "double mkxp_getAverageFPS", "int mkxp_getRGSSVersion")]

    with tempfile.TemporaryDirectory(prefix="fgplay-interruptions-") as work:
        work = pathlib.Path(work)
        (work / "main.cpp").write_text("\n".join([PRELUDE] + parts + [PROBES]))
        for name in ("app_bridge.h", "presentation_state_ledger.h"):
            (work / name).write_text((ENGINE / name).read_text())
        for flags in (["-fsanitize=address,undefined"], ["-fsanitize=thread"]):
            subprocess.run(["xcrun", "clang++", "-std=c++17", "-g", "-O1", "-pthread", *flags,
                            "-Wno-macro-redefined", "-Wno-unused-function",
                            "-framework", "CoreFoundation", str(work / "main.cpp"), "-o", str(work / "test")],
                           check=True)
            subprocess.run([str(work / "test")], check=True, timeout=60)

        listing = function(arguments.filesystem.read_text(), "static PHYSFS_EnumerateCallbackResult cacheEnumCB")
        (work / "leaving.mm").write_text(LEAVING % between(listing, "  if (mkxp_isTerminateRequested()", "  CacheEnumData &data"))
        subprocess.run(["xcrun", "clang++", "-std=c++17", "-g", "-fobjc-arc", "-fsanitize=address,undefined",
                        "-I", str(ENGINE), "-framework", "Foundation", str(work / "leaving.mm"),
                        str(ENGINE / "ios_fatal_report.mm"), "-o", str(work / "leaving")], check=True)
        subprocess.run([str(work / "leaving")], check=True, timeout=60)


if __name__ == "__main__":
    main()
