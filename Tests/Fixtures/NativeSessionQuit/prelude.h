#pragma once
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <limits>
#include <mutex>
#include <stdexcept>
#include <string>
#include <thread>

static void require(bool value, const char *message) {
    if (!value) throw std::runtime_error(message);
}
enum MKXPEngineTeardownStage {
    MKXP_TEARDOWN_REQUESTED=1, MKXP_TEARDOWN_KEYBOARD_CLOSING=2,
    MKXP_TEARDOWN_EVENT_LOOP_STOPPING=3
};
enum { SDL_QUIT=256, FIXTURE_STOP_TEXT=4 };
struct SDL_Event { unsigned type=0; };
struct SDL_Rect { int x=0,y=0,w=0,h=0; };
struct Pending { void *context; void (*callback)(void *); };
static Pending queue[16];
static unsigned queued=0, quitEvents=0, stopCalls=0, stages[5]={}, waits=0;
static int lastTimeout=-999, cursorTimeout=-1;
static bool textActive=true;
static thread_local bool fixtureMain=false;
static void (*observer)(int)=nullptr;
static std::atomic<unsigned> presentationChanges{0};
static void mkxp_reportEngineTeardownStage(MKXPEngineTeardownStage stage) {
    ++stages[stage]; if (observer) observer(stage);
}
static int SDL_IsTextInputActive() { return textActive; }
static void SDL_StopTextInput() {
    ++stopCalls; textActive=false; if (observer) observer(FIXTURE_STOP_TEXT);
}
static int SDL_PushEvent(SDL_Event *event) {
    require(event->type==SDL_QUIT,"unexpected SDL event"); ++quitEvents; return 1;
}
// Redirect only the OS dependency; production call spelling is preserved.
#define pthread_main_np fixture_pthread_main_np
static int fixture_pthread_main_np() { return fixtureMain; }
static void *dispatch_get_main_queue() { return nullptr; }
static void dispatch_async_f(void *, void *context, void (*callback)(void *)) {
    require(queued<16,"fixture queue full"); queue[queued++]={context,callback};
}
static uint64_t mkxp_requestPresentationState(bool) { return ++presentationChanges; }
static int mkxp_setRuntimeTimeScaleMillis(int) { return 1; }
static uint64_t publishLifecycleRequest(bool) { return 1; }
struct EventThread { static void closeDirectPointerIngress() {} };
static void cancelDirectPointerInput() {}
static void resetNetworkConsent() {}
static void expireCursorTimer(bool, SDL_Rect) {}
static int cursorWaitTimeout() { return cursorTimeout; }
static int SDL_WaitEvent(SDL_Event *) { ++waits; lastTimeout=-1; return 0; }
static int SDL_WaitEventTimeout(SDL_Event *, int timeout) {
    ++waits; lastTimeout=timeout; return 0;
}
// eventthread.cpp waits through this helper (main run loop on iOS).
static int rpgmrWaitEvent(SDL_Event *event, int timeout) {
    return timeout < 0 ? SDL_WaitEvent(event) : SDL_WaitEventTimeout(event, timeout);
}

static void drain() {
    while (queued) {
        Pending item=queue[0];
        for (unsigned i=1;i<queued;++i) queue[i-1]=queue[i];
        --queued; item.callback(item.context);
    }
}
