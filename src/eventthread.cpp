/*
 ** eventthread.cpp
 **
 ** This file is part of mkxp.
 **
 ** Copyright (C) 2013 - 2021 Amaryllis Kulla <ancurio@mapleshrine.eu>
 **
 ** mkxp is free software: you can redistribute it and/or modify
 ** it under the terms of the GNU General Public License as published by
 ** the Free Software Foundation, either version 2 of the License, or
 ** (at your option) any later version.
 **
 ** mkxp is distributed in the hope that it will be useful,
 ** but WITHOUT ANY WARRANTY; without even the implied warranty of
 ** MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 ** GNU General Public License for more details.
 **
 ** You should have received a copy of the GNU General Public License
 ** along with mkxp.  If not, see <http://www.gnu.org/licenses/>.
 */

#include "eventthread.h"
#include "direct_pointer_ingress.h"

/* Engine -> UI bridge for SDL text-input mode changes. Defined in
 * app_bridge.cpp inside an `extern "C"` block; declared here so we
 * can call it from the REQUEST_TEXTMODE branch below without pulling
 * in app_bridge.h's full surface. */
extern "C" void mkxp_fireTextInputModeCallback(int active);
extern "C" int mkxp_resolveTextInputVisibility(int active);
extern "C" void mkxp_recordTextInputEdit(unsigned int characterCount,
                                          unsigned int backspaceCount);
extern "C" void mkxp_requestPause(void);
extern "C" void mkxp_requestResume(void);

#include <SDL_events.h>
#include <SDL_messagebox.h>
#include <SDL_timer.h>
#include <SDL_thread.h>
#include <SDL_touch.h>
#include <SDL_rect.h>

#include <al.h>
#include <alc.h>
#include <alext.h>
#include <atomic>
#include <cassert>
#include <cmath>
#include <limits>
#include <new>

#include "sharedstate.h"
#include "graphics.h"

#include "system/system.h"
#include "filesystem/filesystem.h"
#include "util/util.h"

#include "al-util.h"
#include "debugwriter.h"

#include <TargetConditionals.h>
#include "app_bridge.h"
extern void mkxpGL_GetDrawableSize(SDL_Window *win, int *w, int *h);

#if TARGET_OS_IPHONE
#include <CoreFoundation/CoreFoundation.h>
#include <pthread.h>

/* SDL 2.28's UIKit backend has no WaitEventTimeout, so SDL_WaitEventTimeout
 * falls back to pumping and SDL_Delay(1): about 1,000 main-thread wake-ups per
 * second for the whole session (energy, heat, display-link jitter). Sleep in
 * the main run loop instead. UIKit sources still run and end the wait at once;
 * an SDL event queued by another thread stops the wait through a watcher. */
static int SDLCALL rpgmrWakeMainRunLoop(void *, SDL_Event *)
{
    if (!pthread_main_np())
        CFRunLoopStop(CFRunLoopGetMain());
    return 1;
}

static int rpgmrWaitEvent(SDL_Event *event, int timeoutMS)
{
    if (SDL_PollEvent(event))
        return 1;
    /* Watchers run just before an event is queued, so a push can race the
     * stop. Bounding each sleep keeps that rare case to a few milliseconds. */
    const int bounded = timeoutMS < 0 || timeoutMS > 8 ? 8 : timeoutMS;
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, bounded / 1000.0, true);
    return SDL_PollEvent(event);
}

struct RPGMREventWakeGuard
{
    RPGMREventWakeGuard() { SDL_AddEventWatch(rpgmrWakeMainRunLoop, nullptr); }
    ~RPGMREventWakeGuard() { SDL_DelEventWatch(rpgmrWakeMainRunLoop, nullptr); }
};
#else
static int rpgmrWaitEvent(SDL_Event *event, int timeoutMS)
{
    return timeoutMS < 0 ? SDL_WaitEvent(event) : SDL_WaitEventTimeout(event, timeoutMS);
}
#endif

#include <string.h>

typedef void (ALC_APIENTRY *LPALCDEVICEPAUSESOFT) (ALCdevice *device);
typedef void (ALC_APIENTRY *LPALCDEVICERESUMESOFT) (ALCdevice *device);

#define AL_DEVICE_PAUSE_FUN \
AL_FUN(DevicePause, LPALCDEVICEPAUSESOFT) \
AL_FUN(DeviceResume, LPALCDEVICERESUMESOFT)

struct ALCFunctions
{
#define AL_FUN(name, type) type name;
    AL_DEVICE_PAUSE_FUN
#undef AL_FUN
} static alc;

static void
initALCFunctions(ALCdevice *alcDev)
{
    if (!strstr(alcGetString(alcDev, ALC_EXTENSIONS), "ALC_SOFT_pause_device"))
        return;
    
    Debug() << "ALC_SOFT_pause_device present";
    
#define AL_FUN(name, type) alc. name = (type) alcGetProcAddress(alcDev, "alc" #name "SOFT");
    AL_DEVICE_PAUSE_FUN;
#undef AL_FUN
}

#define HAVE_ALC_DEVICE_PAUSE alc.DevicePause

uint8_t EventThread::keyStates[];
SDL_SpinLock EventThread::keyStateLock = 0;
uint8_t EventThread::physicalKeyStates[];
uint8_t EventThread::frameKeyStates[];
uint16_t EventThread::pendingKeyPresses[];
uint8_t EventThread::keyPulseGapFrames[];
EventThread::ControllerState EventThread::controllerState;
EventThread::MouseState EventThread::mouseState;
EventThread::TouchState EventThread::touchState;
SDL_atomic_t EventThread::verticalScrollDistance;
SDL_SpinLock EventThread::mouseStateLock = 0;
bool EventThread::physicalMouseButtons[];
bool EventThread::frameMouseButtons[];
uint16_t EventThread::pendingDirectLeftPresses;
uint8_t EventThread::directLeftPulseGapFrames;
bool EventThread::directLeftButtonDown;
bool EventThread::directPointerCaptured;
uint64_t EventThread::directPointerSequence;
float EventThread::directPointerStartX;
float EventThread::directPointerStartY;
float EventThread::directPointerX;
float EventThread::directPointerY;
bool EventThread::directPointerInWindow;
bool EventThread::directPointerCoordinatesValid;
bool EventThread::directPointerDragged;
float EventThread::physicalPointerX;
float EventThread::physicalPointerY;
bool EventThread::physicalPointerInWindow;
bool EventThread::physicalPointerCoordinatesValid;
DirectPointerSemanticQueue<
    EventThread::MAX_DIRECT_POINTER_EVENTS_PER_FRAME>
    EventThread::pendingDirectPointerEvents;

namespace
{
/* SDL reserves UINT32_MAX for touch-generated mouse events. The adjacent
 * value is private to FGplay's explicit pointer bridge, so native
 * trackpads/mice and SDL_TOUCH_MOUSEID remain distinguishable. */
constexpr Uint32 kDirectPointerMouseID = UINT32_MAX - 1u;

struct DirectPointerEventPayload
{
    Uint32 which;
    int phase;
    float x;
    float y;
    uint64_t sequence;
    uint64_t generation;
};

DirectPointerIngressGate directPointerIngress;
std::atomic<bool> physicalPointerIngressOpen{false};
std::atomic<uint32_t> physicalPointerAdmissionTimestamp{0};
std::atomic<uint64_t> physicalPointerSurfaceGeneration{0};

bool pointerCoordinateIsRepresentable(float value)
{
    if (!std::isfinite(value))
        return false;

    return static_cast<double>(value) >=
            static_cast<double>(std::numeric_limits<int>::min()) &&
        static_cast<double>(value) <=
            static_cast<double>(std::numeric_limits<int>::max());
}

bool directPointerWindowFocusIsAdmitted(bool windowFocused)
{
#if TARGET_OS_IPHONE
    /*
     * The SDL UIWindow is intentionally hidden after its root view is
     * reparented into the SwiftUI-owned gameplay surface. SDL consequently
     * reports FOCUS_LOST even though the visible host scene remains active.
     * The direct channel is already fail-closed behind the host lifecycle,
     * presentation gate and exact surface-generation ACK, so treating that
     * implementation-detail focus loss as gameplay focus would reject every
     * UIKit BEGIN.
     */
    (void)windowFocused;
    return true;
#else
    return windowFocused;
#endif
}
}

bool EventThread::appendDirectPointerEventLocked(int phase, float x, float y,
                                                 uint64_t sequence)
{
    const DirectPointerFrameEvent event = {
        phase,
        x,
        y,
        directPointerStartX,
        directPointerStartY,
        sequence,
        directPointerDragged
    };
    return pendingDirectPointerEvents.append(event);
}

void EventThread::cancelDirectPointerStateLocked(bool publishCancellation)
{
    const bool hasCancellation =
        publishCancellation && directPointerCaptured &&
        directPointerCoordinatesValid;
    const DirectPointerFrameEvent cancellation = {
        MKXP_POINTER_PHASE_CANCELLED,
        directPointerX,
        directPointerY,
        directPointerStartX,
        directPointerStartY,
        directPointerSequence,
        directPointerDragged
    };
    const bool resetQueued =
        pendingDirectPointerEvents.resetWithTerminal(
            hasCancellation ? &cancellation : nullptr);
    assert(resetQueued);
    (void)resetQueued;

    directPointerCaptured = false;
    directPointerSequence = 0;
    directLeftButtonDown = false;
    directPointerDragged = false;
    pendingDirectLeftPresses = 0;
    directLeftPulseGapFrames = 0;
    mouseState.buttons[SDL_BUTTON_LEFT] =
        physicalMouseButtons[SDL_BUTTON_LEFT];
    frameMouseButtons[SDL_BUTTON_LEFT] =
        physicalMouseButtons[SDL_BUTTON_LEFT];
    directPointerCoordinatesValid = false;
    if (physicalPointerCoordinatesValid)
    {
        mouseState.x = physicalPointerX;
        mouseState.y = physicalPointerY;
        mouseState.inWindow = physicalPointerInWindow;
    }
    else
    {
        mouseState.x = 0.0f;
        mouseState.y = 0.0f;
        mouseState.inWindow = false;
    }
    mouseState.directPointerCoordinates = false;
}

/* User event codes */
enum
{
    REQUEST_SETFULLSCREEN = 0,
    REQUEST_WINRESIZE,
    REQUEST_WINREPOSITION,
    REQUEST_WINRENAME,
    REQUEST_WINCENTER,
    REQUEST_MESSAGEBOX,
    REQUEST_SETCURSORVISIBLE,
    
    REQUEST_TEXTMODE,
    
    REQUEST_SETTINGS,
    
    UPDATE_FPS,
    UPDATE_SCREEN_RECT,
    DIRECT_POINTER_INPUT,
    
    EVENT_COUNT
};

static uint32_t usrIdStart;

bool EventThread::allocUserEvents()
{
    usrIdStart = SDL_RegisterEvents(EVENT_COUNT);
    
    if (usrIdStart == (uint32_t) -1)
        return false;

    directPointerIngress.open();
    return true;
}

bool EventThread::enqueueDirectPointerEvent(int phase, float x, float y,
                                            uint64_t sequence)
{
    if (phase < MKXP_POINTER_PHASE_BEGAN ||
        phase > MKXP_POINTER_PHASE_CANCELLED)
    {
        return false;
    }
    if (phase != MKXP_POINTER_PHASE_CANCELLED &&
        (!std::isfinite(x) || !std::isfinite(y)))
    {
        return false;
    }

    return directPointerIngress.publish(
        [phase, x, y, sequence](uint64_t generation) {
            /*
             * This callback owns the ingress mutex. Lifecycle/geometry closes
             * either publish their closed flag before waiting for us (making
             * this check fail) or invalidate this payload generation after we
             * return. A direct BEGIN can never cross a closed physical epoch.
             */
            if (!EventThread::pointerSurfaceGenerationIsAdmitted())
                return false;

            DirectPointerEventPayload *payload =
                new (std::nothrow) DirectPointerEventPayload{
                    kDirectPointerMouseID,
                    phase,
                    x,
                    y,
                    sequence,
                    generation
                };
            if (!payload)
                return false;

            SDL_Event event{};
            event.type = usrIdStart + DIRECT_POINTER_INPUT;
            event.user.timestamp = SDL_GetTicks();
            event.user.data1 = payload;
            if (SDL_PushEvent(&event) != 1)
            {
                delete payload;
                return false;
            }
            return true;
        });
}

void EventThread::cancelDirectPointerInput()
{
    directPointerIngress.invalidate([] {
        EventThread::cancelDirectPointerInputLocked();
    });
}

void EventThread::cancelDirectPointerInputLocked()
{
    SDL_AtomicLock(&mouseStateLock);
    cancelDirectPointerStateLocked(true);
    SDL_AtomicUnlock(&mouseStateLock);
}

void EventThread::closeDirectPointerIngress()
{
    /* Serialize with the complete allocation/SDL_PushEvent critical section.
     * Once this method returns, cleanup/SDL_Quit cannot be followed by a late
     * payload push from an injector that previously observed ready=true. */
    directPointerIngress.close([] {
        EventThread::closePointerIngressForSurfaceMutationLocked();
    });
}

uint64_t EventThread::closePointerIngressForSurfaceMutation()
{
    bool physicalIngressWasOpen = false;
    const uint64_t closedIngressGeneration =
        directPointerIngress.invalidate([&physicalIngressWasOpen] {
        physicalIngressWasOpen =
            physicalPointerIngressOpen.load(std::memory_order_acquire);
        EventThread::closePointerIngressForSurfaceMutationLocked();
    });
    return physicalIngressWasOpen ? closedIngressGeneration : 0;
}

void EventThread::closePointerIngressForSurfaceMutationLocked()
{
    physicalPointerIngressOpen.store(false, std::memory_order_release);
    physicalPointerSurfaceGeneration.store(0, std::memory_order_release);

    SDL_AtomicLock(&mouseStateLock);
    cancelDirectPointerStateLocked(true);
    memset(physicalMouseButtons, 0, sizeof(physicalMouseButtons));
    memset(frameMouseButtons, 0, sizeof(frameMouseButtons));
    memset(mouseState.buttons, 0, sizeof(mouseState.buttons));
    mouseState.inWindow = false;
    mouseState.directPointerCoordinates = false;
    physicalPointerInWindow = false;
    physicalPointerCoordinatesValid = false;
    /* Wheel input belongs to the same physical-pointer geometry epoch. A
     * pre-boundary scroll must not be consumed after rotation/resume. Keep the
     * reset under mouseStateLock so a handler that passed the optimistic
     * prefilter either commits first and is then cleared, or observes the
     * closed/reopened admission boundary and is discarded. */
    SDL_AtomicSet(&verticalScrollDistance, 0);
    SDL_AtomicUnlock(&mouseStateLock);
}

void EventThread::openPointerIngressForAppliedSurface(uint64_t generation)
{
    if (generation == 0)
        return;

    directPointerIngress.invalidate([generation] {
        EventThread::openPointerIngressForAppliedSurfaceLocked(generation);
    });
}

bool EventThread::restorePointerIngressForAppliedSurface(
    uint64_t generation,
    uint64_t expectedIngressGeneration)
{
    if (generation == 0 || expectedIngressGeneration == 0)
        return false;

    return directPointerIngress.invalidateIfGeneration(
        expectedIngressGeneration,
        [generation] {
            EventThread::openPointerIngressForAppliedSurfaceLocked(
                generation);
        });
}

void EventThread::openPointerIngressForAppliedSurfaceLocked(
    uint64_t generation)
{
    /*
     * The lifecycle flag is read while the same ingress mutex serializes every
     * open and close. If a pause wins first, this call observes the closed
     * flag; if it wins after this check, its close runs after us and leaves the
     * final state closed.
     */
    if (!mkxp_pointerIngressCanOpen()) {
        closePointerIngressForSurfaceMutationLocked();
        return;
    }

    uint64_t embeddedGeneration = 0;
    if (!mkxp_getEmbeddedSurfaceMetrics(
            nullptr, nullptr, nullptr, nullptr, nullptr,
            nullptr, nullptr, nullptr, nullptr,
            &embeddedGeneration) ||
        embeddedGeneration != generation ||
        mkxp_getGraphicsMetricsAppliedGeneration() != generation) {
        /*
         * Never use a stale applied-generation snapshot to reopen input after
         * UIKit has already published newer geometry. Preserve the physical
         * epoch (which may intentionally be closed) and only invalidate the
         * direct capture.
         */
        cancelDirectPointerInputLocked();
        return;
    }

    const uint64_t currentGeneration =
        physicalPointerSurfaceGeneration.load(std::memory_order_acquire);
    if (currentGeneration > generation) {
        /*
         * A timed-out host mutation may try to restore G1 after Graphics has
         * already opened G2. Invalidate only the direct-pointer sequence: never
         * regress or close the newer physical mouse epoch.
         */
        cancelDirectPointerInputLocked();
        return;
    }

    physicalPointerIngressOpen.store(false, std::memory_order_release);
    /* Drop every physical event captured against the old UIKit geometry.
     * The +1 ms admission boundary also rejects an event racing this flush
     * with the same SDL timestamp; losing that sub-millisecond click is
     * safer than replaying it at a different RGSS coordinate. */
    SDL_FlushEvents(SDL_MOUSEMOTION, SDL_MOUSEWHEEL);
    EventThread::closePointerIngressForSurfaceMutationLocked();
    physicalPointerSurfaceGeneration.store(
        generation, std::memory_order_release);
    physicalPointerAdmissionTimestamp.store(
        SDL_GetTicks() + 1u, std::memory_order_release);
    physicalPointerIngressOpen.store(true, std::memory_order_release);
}

bool EventThread::physicalPointerEventIsAdmitted(uint32_t timestamp)
{
#if TARGET_OS_IPHONE
    const uint32_t boundary =
        physicalPointerAdmissionTimestamp.load(std::memory_order_acquire);
    if (static_cast<int32_t>(timestamp - boundary) < 0)
        return false;

    return pointerSurfaceGenerationIsAdmitted();
#else
    (void)timestamp;
    return true;
#endif
}

bool EventThread::pointerSurfaceGenerationIsAdmitted()
{
#if TARGET_OS_IPHONE
    if (!mkxp_pointerIngressCanOpen() ||
        !physicalPointerIngressOpen.load(std::memory_order_acquire)) {
        return false;
    }

    uint64_t embeddedGeneration = 0;
    if (!mkxp_getEmbeddedSurfaceMetrics(
            nullptr, nullptr, nullptr, nullptr, nullptr,
            nullptr, nullptr, nullptr, nullptr,
            &embeddedGeneration)) {
        return false;
    }
    const uint64_t admittedGeneration =
        physicalPointerSurfaceGeneration.load(std::memory_order_acquire);
    return embeddedGeneration == admittedGeneration &&
        embeddedGeneration == mkxp_getGraphicsMetricsAppliedGeneration();
#else
    return true;
#endif
}

EventThread::EventThread()
: ctrl(0),
fullscreen(false),
showCursor(false)
{
    textInputLock = SDL_CreateMutex();
}

EventThread::~EventThread()
{
    SDL_DestroyMutex(textInputLock);
}

void EventThread::cursorTimer()
{
    cursorMotionTicks = SDL_GetTicks64();
    cursorGraceActive = true;
}

void EventThread::expireCursorTimer(bool inWindow, const SDL_Rect &screen)
{
    if (cursorGraceActive && SDL_GetTicks64() - cursorMotionTicks >= 500) {
        cursorGraceActive = false;
        // Expiry changes only the movement grace period, never the preference.
        updateCursorState(inWindow, screen);
    }
}

int EventThread::cursorWaitTimeout() const
{
    if (!cursorGraceActive) return -1;
    const uint64_t elapsed = SDL_GetTicks64() - cursorMotionTicks;
    return elapsed >= 500 ? 0 : static_cast<int>(500 - elapsed);
}

void EventThread::process(RGSSThreadData &rtData)
{
#if TARGET_OS_IPHONE
    RPGMREventWakeGuard eventWakeGuard;
#endif
    SDL_Event event;
    SDL_Window *win = rtData.window;
    UnidirMessage<RGSSThreadData::WindowSizeUpdate> &windowSizeUpdateMsg =
        rtData.windowSizeUpdateMsg;
    
    initALCFunctions(rtData.alcDev);
    
    /* SDL_SetEventFilter(eventFilter, &rtData) is intentionally not
     * called on Apple platforms - it was found to break input focus
     * on OSX back when this engine targeted desktop. The filter is
     * equally unnecessary on iOS so the call is omitted entirely. */

    
    fullscreen = rtData.config.fullscreen;
    int toggleFSMod = rtData.config.anyAltToggleFS ? KMOD_ALT : KMOD_LALT;
    
    bool displayingFPS = rtData.config.displayFPS;
    
    if (displayingFPS || rtData.config.printFPS)
        fps.sendUpdates.set();

    bool cursorInWindow = false;
    /* Will be updated eventually */
    SDL_Rect gameScreen = { 0, 0, 0, 0 };
    
    /* SDL doesn't send an initial FOCUS_GAINED event */
    bool windowFocused = true;
    
    bool terminate = false;
    
#ifndef RPGMR_HOST_CONTROLLER_INPUT
    SDL_GameControllerAddMappingsFromFile(mkxp_fs::getPathForAsset("gamecontrollerdb", "txt").c_str());

    SDL_JoystickUpdate();
    if (SDL_NumJoysticks() > 0 && SDL_IsGameController(0)) {
        ctrl = SDL_GameControllerOpen(0);
    }
#endif
    
    char buffer[128];
    
    char pendingTitle[128];
    bool havePendingTitle = false;
    
    bool resetting = false;
    
    int winW, winH;
    int i, rc;
    
    SDL_DisplayMode dm = {0};
    
    SDL_GetWindowSize(win, &winW, &winH);
    
    // Just in case it's started when the window is opened
    // for some dumb reason
    SDL_StopTextInput();
    bool textInputModeActive = false;
    
    textInputBuffer.clear();
    /* SettingsMenu was a desktop SDL-drawn overlay; dropped with the
     * desktop-code removal. Kept as a null pointer so legacy dispatch
     * sites still compile. */
    void *sMenu = 0;
    
    while (true)
    {
#if TARGET_OS_IPHONE
        if (mkxp_isTerminationReady()) {
            cancelDirectPointerInput();
            terminate = true;
            break;
        }
#endif
        expireCursorTimer(cursorInWindow, gameScreen);
        int waitTimeout = cursorWaitTimeout();
#if TARGET_OS_IPHONE
        /* Timed waits keep the main run loop running so SwiftUI
         * alerts stay tappable while the engine session is alive. */
        if (waitTimeout < 0 || waitTimeout > 16) waitTimeout = 16;
#endif
        const int waitRc = rpgmrWaitEvent(&event, waitTimeout);
        // Reconcile before timeout or filtered-event paths can continue.
        expireCursorTimer(cursorInWindow, gameScreen);
        if (waitRc == 0 && waitTimeout >= 0) continue;
        if (waitRc <= 0) {
            Debug() << "EventThread: Event error";
            break;
        }

        /* Preselect and discard unwanted events here */
        switch (event.type)
        {
            case SDL_MOUSEBUTTONDOWN :
            case SDL_MOUSEBUTTONUP :
            case SDL_MOUSEMOTION :
                if (!physicalPointerEventIsAdmitted(
                        event.common.timestamp))
                    continue;
                if (event.button.which == SDL_TOUCH_MOUSEID)
                    continue;
                break;

            case SDL_MOUSEWHEEL :
                if (!physicalPointerEventIsAdmitted(
                        event.common.timestamp))
                    continue;
                break;
                
            case SDL_FINGERDOWN :
            case SDL_FINGERUP :
            case SDL_FINGERMOTION :
				if (event.tfinger.fingerId < 0 || event.tfinger.fingerId >= MAX_FINGERS)
                    continue;
                break;
        }
        
        /* Now process the rest */
        switch (event.type)
        {
            case SDL_WINDOWEVENT :
                switch (event.window.event)
                {
                    case SDL_WINDOWEVENT_SIZE_CHANGED :
                        winW = event.window.data1;
                        winH = event.window.data2;
                        
                        int drwW, drwH;
                        // Do not mutate CAMetalLayer on the event thread.
                        // SwiftUI publishes an exact surface generation and
                        // Graphics applies it while holding the frame gate.
                        mkxpGL_GetDrawableSize(win, &drwW, &drwH);
                        
                        windowSizeUpdateMsg.post(
                            RGSSThreadData::WindowSizeUpdate(
                                Vec2i(winW, winH),
                                Vec2i(drwW, drwH)));
                        resetInputStates();
                        break;
                        
                    case SDL_WINDOWEVENT_ENTER :
                        cursorInWindow = true;
                        SDL_AtomicLock(&mouseStateLock);
                        mouseState.inWindow = true;
                        physicalPointerInWindow = true;
                        SDL_AtomicUnlock(&mouseStateLock);
                        updateCursorState(cursorInWindow && windowFocused && !sMenu, gameScreen);
                        
                        break;
                        
                    case SDL_WINDOWEVENT_LEAVE :
                        cursorInWindow = false;
                        SDL_AtomicLock(&mouseStateLock);
                        mouseState.inWindow = false;
                        physicalPointerInWindow = false;
                        SDL_AtomicUnlock(&mouseStateLock);
                        updateCursorState(cursorInWindow && windowFocused && !sMenu, gameScreen);
                        
                        break;
                        
                    case SDL_WINDOWEVENT_CLOSE :
                        cancelDirectPointerInput();
                        terminate = true;
                        
                        break;
                        
                    case SDL_WINDOWEVENT_FOCUS_GAINED :
                        windowFocused = true;
                        updateCursorState(cursorInWindow && windowFocused && !sMenu, gameScreen);
                        
                        break;
                        
                    case SDL_WINDOWEVENT_FOCUS_LOST :
                        windowFocused = false;
                        updateCursorState(cursorInWindow && windowFocused && !sMenu, gameScreen);
                        resetInputStates();
                        
                        break;
                }
                break;
                
            case SDL_TEXTINPUT :
                lockText(true);
                if (textInputBuffer.size() < 512) {
                    textInputBuffer += event.text.text;
                }
                lockText(false);
                mkxp_recordTextInputEdit(
                    static_cast<unsigned int>(SDL_utf8strlen(event.text.text)), 0);
                break;
                
            case SDL_QUIT :
                cancelDirectPointerInput();
                terminate = true;
                Debug() << "EventThread termination requested";
                
                break;
                
            case SDL_KEYDOWN :
                if (event.key.keysym.scancode == SDL_SCANCODE_BACKSPACE) {
                    mkxp_recordTextInputEdit(0, 1);
                }
                if (event.key.keysym.scancode == SDL_SCANCODE_RETURN &&
                    (event.key.keysym.mod & toggleFSMod))
                {
                    setFullscreen(win, !fullscreen);
                    if (!fullscreen && havePendingTitle)
                    {
                        SDL_SetWindowTitle(win, pendingTitle);
                        pendingTitle[0] = '\0';
                        havePendingTitle = false;
                    }
                    
                    break;
                }
                
                if (event.key.keysym.scancode == SDL_SCANCODE_F1 && rtData.config.enableSettings)
                {
                    // Do not open settings menu until initializing shared state.
                    // Opening before initializing shared state will crash (segmentation fault).
                    if (!shState)
                    {
                        break;
                    }

                    openSettingsWindow();
                    (void)rtData;
                    (void)sMenu;
                    (void)gameScreen;
                }
                
                if (event.key.keysym.scancode == SDL_SCANCODE_F2)
                {
                    if (!displayingFPS)
                    {
                        
                        fps.sendUpdates.set();
                        displayingFPS = true;
                    }
                    else
                    {
                        displayingFPS = false;
                        
                        if (!rtData.config.printFPS)
                            fps.sendUpdates.clear();
                        
                        if (fullscreen)
                        {
                            /* Prevent fullscreen flicker */
                            strncpy(pendingTitle, rtData.config.windowTitle.c_str(),
                                    sizeof(pendingTitle));
                            havePendingTitle = true;
                            
                            break;
                        }
                        
                        SDL_SetWindowTitle(win, rtData.config.windowTitle.c_str());
                    }
                    
                    break;
                }
                
                if (event.key.keysym.scancode == SDL_SCANCODE_F12)
                {
                    if (!rtData.config.enableReset)
                        break;
                    
                    if (resetting)
                        break;
                    
                    resetting = true;
                    rtData.rqResetFinish.clear();
                    rtData.rqReset.set();
                    break;
                }
                
                {
                    const int scancode = event.key.keysym.scancode;
                    if (scancode < 0 || scancode >= SDL_NUM_SCANCODES)
                        break;

                    SDL_AtomicLock(&keyStateLock);
                    if (!physicalKeyStates[scancode] &&
                        pendingKeyPresses[scancode] < UINT16_MAX)
                    {
                        ++pendingKeyPresses[scancode];
                    }
                    physicalKeyStates[scancode] = true;
                    keyStates[scancode] = true;
                    keyPulseGapFrames[scancode] = 0;
                    SDL_AtomicUnlock(&keyStateLock);
                }
                break;
                
            case SDL_KEYUP :
                if (event.key.keysym.scancode == SDL_SCANCODE_F12)
                {
                    if (!rtData.config.enableReset)
                        break;
                    
                    resetting = false;
                    rtData.rqResetFinish.set();
                    break;
                }
                
                {
                    const int scancode = event.key.keysym.scancode;
                    if (scancode < 0 || scancode >= SDL_NUM_SCANCODES)
                        break;

                    SDL_AtomicLock(&keyStateLock);
                    physicalKeyStates[scancode] = false;
                    if (pendingKeyPresses[scancode] == 0)
                        keyStates[scancode] = false;
                    SDL_AtomicUnlock(&keyStateLock);
                }
                break;
                
            case SDL_CONTROLLERBUTTONDOWN:
#ifndef RPGMR_HOST_CONTROLLER_INPUT
                controllerState.buttons[event.cbutton.button] = true;
#endif
                break;
                
            case SDL_CONTROLLERBUTTONUP:
#ifndef RPGMR_HOST_CONTROLLER_INPUT
                controllerState.buttons[event.cbutton.button] = false;
#endif
                break;
                
            case SDL_CONTROLLERAXISMOTION:
#ifndef RPGMR_HOST_CONTROLLER_INPUT
                controllerState.axes[event.caxis.axis] = event.caxis.value;
#endif
                break;
                
            case SDL_CONTROLLERDEVICEADDED:
#ifndef RPGMR_HOST_CONTROLLER_INPUT
                if (event.cdevice.which > 0)
                    break;
                
                ctrl = SDL_GameControllerOpen(0);
#endif
                break;
                
            case SDL_CONTROLLERDEVICEREMOVED:
#ifndef RPGMR_HOST_CONTROLLER_INPUT
                resetInputStates();
                ctrl = 0;
#endif
                break;
                
            case SDL_MOUSEBUTTONDOWN :
                if (event.button.button < 32)
                {
                    SDL_AtomicLock(&mouseStateLock);
                    if (!physicalPointerEventIsAdmitted(
                            event.common.timestamp))
                    {
                        SDL_AtomicUnlock(&mouseStateLock);
                        break;
                    }
                    physicalMouseButtons[event.button.button] = true;
                    mouseState.buttons[event.button.button] = true;
                    physicalPointerX = event.button.x;
                    physicalPointerY = event.button.y;
                    physicalPointerCoordinatesValid = true;
                    physicalPointerInWindow = true;
                    SDL_AtomicUnlock(&mouseStateLock);
                }
                break;
                
            case SDL_MOUSEBUTTONUP :
                if (event.button.button < 32)
                {
                    SDL_AtomicLock(&mouseStateLock);
                    if (!physicalPointerEventIsAdmitted(
                            event.common.timestamp))
                    {
                        SDL_AtomicUnlock(&mouseStateLock);
                        break;
                    }
                    physicalMouseButtons[event.button.button] = false;
                    physicalPointerX = event.button.x;
                    physicalPointerY = event.button.y;
                    physicalPointerCoordinatesValid = true;
                    if (event.button.button != SDL_BUTTON_LEFT ||
                        (!directLeftButtonDown &&
                         pendingDirectLeftPresses == 0))
                    {
                        mouseState.buttons[event.button.button] = false;
                    }
                    SDL_AtomicUnlock(&mouseStateLock);
                }
                break;
                
            case SDL_MOUSEMOTION :
                SDL_AtomicLock(&mouseStateLock);
                if (!physicalPointerEventIsAdmitted(
                        event.common.timestamp))
                {
                    SDL_AtomicUnlock(&mouseStateLock);
                    break;
                }
                mouseState.x = event.motion.x;
                mouseState.y = event.motion.y;
                mouseState.directPointerCoordinates = false;
                physicalPointerX = event.motion.x;
                physicalPointerY = event.motion.y;
                physicalPointerCoordinatesValid = true;
                physicalPointerInWindow = true;
                SDL_AtomicUnlock(&mouseStateLock);
                cursorTimer();
                updateCursorState(cursorInWindow, gameScreen);
                break;
                
            case SDL_MOUSEWHEEL :
                /* Only consider vertical scrolling for now */
                SDL_AtomicLock(&mouseStateLock);
                if (!physicalPointerEventIsAdmitted(
                        event.common.timestamp))
                {
                    SDL_AtomicUnlock(&mouseStateLock);
                    break;
                }
                SDL_AtomicAdd(&verticalScrollDistance, event.wheel.y);
                SDL_AtomicUnlock(&mouseStateLock);
                break;
                
            case SDL_FINGERDOWN :
                i = static_cast<int>(event.tfinger.fingerId);
                touchState.fingers[i].down = true;
                touchState.fingers[i].x = event.tfinger.x * winW;
                touchState.fingers[i].y = event.tfinger.y * winH;
                break;
                
            case SDL_FINGERMOTION :
                i = static_cast<int>(event.tfinger.fingerId);
                touchState.fingers[i].x = event.tfinger.x * winW;
                touchState.fingers[i].y = event.tfinger.y * winH;
                break;
                
            case SDL_FINGERUP :
                i = static_cast<int>(event.tfinger.fingerId);
                memset(&touchState.fingers[i], 0, sizeof(touchState.fingers[0]));
                break;
                
            default :
                /* Handle user events */
                switch(event.type - usrIdStart)
                {
                    case REQUEST_SETFULLSCREEN :
                        setFullscreen(win, static_cast<bool>(event.user.code));
                        break;
                        
                    case REQUEST_WINRESIZE :
#if !TARGET_OS_IPHONE
                        /* On iOS the window is always the full screen and
                         * cannot be resized. Calling SDL_SetWindowSize here
                         * causes SDL to cache the requested (smaller) size
                         * as the window's logical size, so the NEXT
                         * session's graphics init reads the stale value
                         * from SDL_GetWindowSize instead of the actual
                         * fullscreen dims. That leaves the viewport
                         * shrunk until the app is restarted. Ignoring the
                         * request is safe: Graphics::resizeScreen already
                         * rebuilds the framebuffer at the new resolution;
                         * only the SDL-internal size cache needs to stay
                         * at the real window dimensions. */
                        SDL_SetWindowSize(win, event.window.data1, event.window.data2);
#endif
                        rtData.rqWindowAdjust.clear();
                        break;
                        
                    case REQUEST_WINREPOSITION :
                        SDL_SetWindowPosition(win, event.window.data1, event.window.data2);
                        rtData.rqWindowAdjust.clear();
                        break;
                        
                    case REQUEST_WINCENTER :
                        rc = SDL_GetDesktopDisplayMode(SDL_GetWindowDisplayIndex(win), &dm);
                        if (!rc)
                            SDL_SetWindowPosition(win,
                                                  (dm.w / 2) - (winW / 2),
                                                  (dm.h / 2) - (winH / 2));
                        rtData.rqWindowAdjust.clear();
                        break;
                        
                    case REQUEST_WINRENAME :
                        rtData.config.windowTitle = (const char*)event.user.data1;
                        SDL_SetWindowTitle(win, rtData.config.windowTitle.c_str());
                        break;
                        
                    case REQUEST_TEXTMODE : {
                        const bool show = mkxp_resolveTextInputVisibility(event.user.code);
                        if (event.user.code && !textInputModeActive) {
                            const SDL_Rect rect = {0, 0, 1, 1};
                            SDL_SetTextInputRect(&rect);
                            lockText(true);
                            textInputBuffer.clear();
                            lockText(false);
                        } else if (!event.user.code) {
                            lockText(true);
                            textInputBuffer.clear();
                            lockText(false);
                        }
                        textInputModeActive = event.user.code != 0;
                        if (show) SDL_StartTextInput();
                        else SDL_StopTextInput();
                        break;
                    }

                    case REQUEST_MESSAGEBOX :
                    {
                        mkxp_setErrorMessage((const char*)event.user.data1);
                        free(event.user.data1);
                        msgBoxDone.set();
                        break;
                    }
                    case REQUEST_SETCURSORVISIBLE :
                        showCursor.store(event.user.code != 0, std::memory_order_relaxed);
                        updateCursorState(cursorInWindow, gameScreen);
                        break;
                        
                    case REQUEST_SETTINGS :
                        cancelDirectPointerInput();
                        openSettingsWindow();
                        break;
                        
                    case UPDATE_FPS :
                        if (rtData.config.printFPS)
                            Debug() << "FPS:" << event.user.code;
                        
                        if (!fps.sendUpdates)
                            break;
                        
                        snprintf(buffer, sizeof(buffer), "%s - %d FPS",
                                 rtData.config.windowTitle.c_str(), event.user.code);
                        
                        /* Updating the window title in fullscreen
                         * mode seems to cause flickering */
                        if (fullscreen)
                        {
                            strncpy(pendingTitle, buffer, sizeof(pendingTitle));
                            havePendingTitle = true;
                            
                            break;
                        }
                        
                        SDL_SetWindowTitle(win, buffer);
                        break;
                        
                    case UPDATE_SCREEN_RECT :
                    {
                        const SDL_Rect updatedScreen = {
                            static_cast<int>(event.user.windowID),
                            event.user.code,
                            checkedNarrow<int>(
                                reinterpret_cast<intptr_t>(event.user.data1)),
                            checkedNarrow<int>(
                                reinterpret_cast<intptr_t>(event.user.data2))
                        };
                        if (updatedScreen.x != gameScreen.x ||
                            updatedScreen.y != gameScreen.y ||
                            updatedScreen.w != gameScreen.w ||
                            updatedScreen.h != gameScreen.h)
                        {
                            /* Surface rotation/resize invalidates UIKit
                             * coordinates from the previous generation. */
                            cancelDirectPointerInput();
                        }
                        gameScreen = updatedScreen;
                        updateCursorState(cursorInWindow, gameScreen);
                        break;
                    }

                    case DIRECT_POINTER_INPUT :
                    {
                        DirectPointerEventPayload *payload =
                            static_cast<DirectPointerEventPayload *>(
                                event.user.data1);
                        if (!payload)
                            break;

                        const DirectPointerEventPayload pointer = *payload;
                        delete payload;

                        if (pointer.which != kDirectPointerMouseID ||
                            pointer.generation !=
                                directPointerIngress.generation())
                        {
                            break;
                        }

                        const bool coordinatesValid =
                            pointerCoordinateIsRepresentable(pointer.x) &&
                            pointerCoordinateIsRepresentable(pointer.y);
                        float logicalGameX = 0.0f;
                        float logicalGameY = 0.0f;
                        float logicalGameW = 0.0f;
                        float logicalGameH = 0.0f;
                        mkxp_getGameRect(
                            &logicalGameX, &logicalGameY,
                            &logicalGameW, &logicalGameH);
                        const bool logicalGameRectValid =
                            std::isfinite(logicalGameX) &&
                            std::isfinite(logicalGameY) &&
                            std::isfinite(logicalGameW) &&
                            std::isfinite(logicalGameH) &&
                            logicalGameW > 0.0f && logicalGameH > 0.0f;
                        int logicalSurfaceWidth = winW;
                        int logicalSurfaceHeight = winH;
                        uint64_t embeddedSurfaceGeneration = 0;
                        const bool hasAppliedEmbeddedSurface =
                            mkxp_getEmbeddedSurfaceMetrics(
                                &logicalSurfaceWidth, &logicalSurfaceHeight,
                                nullptr, nullptr, nullptr,
                                nullptr, nullptr, nullptr, nullptr,
                                &embeddedSurfaceGeneration) &&
                            embeddedSurfaceGeneration ==
                                mkxp_getGraphicsMetricsAppliedGeneration();
                        bool positionChanged = false;

                        SDL_AtomicLock(&mouseStateLock);
                        /* Generation can change after the optimistic queue
                         * check above but before this state lock. Recheck while
                         * owning the state: either the old payload mutates
                         * first and the invalidator resets it afterwards, or
                         * the invalidator wins and this payload is discarded.
                         * A cancelled BEGIN can never resurrect LBUTTON. */
                        if (pointer.generation !=
                            directPointerIngress.generation())
                        {
                            SDL_AtomicUnlock(&mouseStateLock);
                            break;
                        }
                        switch (pointer.phase)
                        {
                            case MKXP_POINTER_PHASE_BEGAN :
                            {
                                if (!coordinatesValid ||
                                    !directPointerWindowFocusIsAdmitted(
                                        windowFocused) ||
                                    !logicalGameRectValid ||
                                    directPointerCaptured ||
                                    pointer.x < logicalGameX ||
                                    pointer.y < logicalGameY ||
                                    pointer.x >=
                                        logicalGameX + logicalGameW ||
                                    pointer.y >=
                                        logicalGameY + logicalGameH ||
                                    !pendingDirectPointerEvents.canAcceptBegin())
                                {
                                    break;
                                }

                                directPointerStartX = pointer.x;
                                directPointerStartY = pointer.y;
                                directPointerX = pointer.x;
                                directPointerY = pointer.y;
                                directPointerInWindow = true;
                                directPointerCoordinatesValid = true;
                                directPointerDragged = false;
                                const bool beganQueued =
                                    appendDirectPointerEventLocked(
                                        MKXP_POINTER_PHASE_BEGAN,
                                        pointer.x,
                                        pointer.y,
                                        pointer.sequence);
                                assert(beganQueued);
                                (void)beganQueued;

                                directPointerCaptured = true;
                                directPointerSequence = pointer.sequence;
                                if (!directLeftButtonDown &&
                                    pendingDirectLeftPresses < UINT16_MAX)
                                {
                                    ++pendingDirectLeftPresses;
                                }
                                directLeftButtonDown = true;
                                directLeftPulseGapFrames = 0;
                                mouseState.buttons[SDL_BUTTON_LEFT] = true;
                                mouseState.x = pointer.x;
                                mouseState.y = pointer.y;
                                mouseState.inWindow = true;
                                mouseState.directPointerCoordinates = true;
                                positionChanged = true;
                                break;
                            }

                            case MKXP_POINTER_PHASE_MOVED :
                            {
                                if (!coordinatesValid ||
                                    !directPointerCaptured ||
                                    directPointerSequence != pointer.sequence)
                                {
                                    break;
                                }
                                /* Capture remains active outside gameScreen,
                                 * matching UIKit's drag ownership. */
                                directPointerX = pointer.x;
                                directPointerY = pointer.y;
                                directPointerInWindow =
                                    pointer.x >= 0 && pointer.y >= 0 &&
                                    pointer.x <
                                        (hasAppliedEmbeddedSurface
                                            ? logicalSurfaceWidth
                                            : winW) &&
                                    pointer.y <
                                        (hasAppliedEmbeddedSurface
                                            ? logicalSurfaceHeight
                                            : winH);
                                const float deltaX =
                                    pointer.x - directPointerStartX;
                                const float deltaY =
                                    pointer.y - directPointerStartY;
                                if (deltaX * deltaX + deltaY * deltaY >= 64.0f)
                                    directPointerDragged = true;
                                appendDirectPointerEventLocked(
                                    MKXP_POINTER_PHASE_MOVED,
                                    pointer.x,
                                    pointer.y,
                                    pointer.sequence);
                                mouseState.x = pointer.x;
                                mouseState.y = pointer.y;
                                mouseState.inWindow = directPointerInWindow;
                                mouseState.directPointerCoordinates = true;
                                positionChanged = true;
                                break;
                            }

                            case MKXP_POINTER_PHASE_ENDED :
                                if (!directPointerCaptured ||
                                    directPointerSequence != pointer.sequence)
                                {
                                    break;
                                }
                                /* Invalid terminal coordinates never strand
                                 * the button: release at the last valid point. */
                                if (coordinatesValid)
                                {
                                    directPointerX = pointer.x;
                                    directPointerY = pointer.y;
                                    directPointerInWindow =
                                        pointer.x >= 0 && pointer.y >= 0 &&
                                        pointer.x <
                                            (hasAppliedEmbeddedSurface
                                                ? logicalSurfaceWidth
                                                : winW) &&
                                        pointer.y <
                                            (hasAppliedEmbeddedSurface
                                                ? logicalSurfaceHeight
                                                : winH);
                                    const float deltaX =
                                        pointer.x - directPointerStartX;
                                    const float deltaY =
                                        pointer.y - directPointerStartY;
                                    if (deltaX * deltaX +
                                            deltaY * deltaY >= 64.0f)
                                    {
                                        directPointerDragged = true;
                                    }
                                    mouseState.x = pointer.x;
                                    mouseState.y = pointer.y;
                                    mouseState.inWindow =
                                        directPointerInWindow;
                                    mouseState.directPointerCoordinates = true;
                                    positionChanged = true;
                                }
                                {
                                    const bool terminalQueued =
                                        appendDirectPointerEventLocked(
                                            MKXP_POINTER_PHASE_ENDED,
                                            directPointerX,
                                            directPointerY,
                                            pointer.sequence);
                                    /* BEGIN admission reserved this slot.
                                     * Reaching false indicates an invariant
                                     * violation, never a recoverable overflow. */
                                    assert(terminalQueued);
                                    (void)terminalQueued;
                                }
                                directPointerCaptured = false;
                                directPointerSequence = 0;
                                directLeftButtonDown = false;
                                if (!physicalMouseButtons[SDL_BUTTON_LEFT] &&
                                    pendingDirectLeftPresses == 0)
                                {
                                    mouseState.buttons[SDL_BUTTON_LEFT] =
                                        false;
                                }
                                break;

                            case MKXP_POINTER_PHASE_CANCELLED :
                                if (!directPointerCaptured ||
                                    directPointerSequence != pointer.sequence)
                                {
                                    break;
                                }
                                {
                                    const bool terminalQueued =
                                        appendDirectPointerEventLocked(
                                            MKXP_POINTER_PHASE_CANCELLED,
                                            directPointerX,
                                            directPointerY,
                                            pointer.sequence);
                                    assert(terminalQueued);
                                    (void)terminalQueued;
                                }
                                directPointerCaptured = false;
                                directPointerSequence = 0;
                                directLeftButtonDown = false;
                                directPointerDragged = false;
                                pendingDirectLeftPresses = 0;
                                directLeftPulseGapFrames = 0;
                                mouseState.buttons[SDL_BUTTON_LEFT] =
                                    physicalMouseButtons[SDL_BUTTON_LEFT];
                                break;
                        }
                        SDL_AtomicUnlock(&mouseStateLock);

                        if (positionChanged)
                        {
                            cursorTimer();
                            updateCursorState(true, gameScreen);
                        }
                        break;
                    }
                }
        }
        
        if (terminate)
            break;
    }
    
    /* Just in case */
    rtData.syncPoint.resumeThreads();
    
#ifndef RPGMR_HOST_CONTROLLER_INPUT
    if (SDL_GameControllerGetAttached(ctrl))
        SDL_GameControllerClose(ctrl);
#endif

    closeDirectPointerIngress();
    (void)sMenu;
}

int EventThread::eventFilter(void *data, SDL_Event *event)
{
#if TARGET_OS_IPHONE
    (void)data;
#else
    RGSSThreadData &rtData = *static_cast<RGSSThreadData*>(data);
#endif
    
    switch (event->type)
    {
        case SDL_APP_WILLENTERBACKGROUND :
            Debug() << "SDL_APP_WILLENTERBACKGROUND";
            EventThread::cancelDirectPointerInput();
            
#if TARGET_OS_IPHONE
            /* UIKit's Swift lifecycle controller is the single iOS owner. It
             * asks mkxp_checkPause() to snapshot AL_PLAYING sources, waits for
             * the acknowledgement, and only then deactivates AVAudioSession.
             * Treat SDL's parallel app event as observation-only: issuing a
             * second pause here would reintroduce an independently ordered
             * lifecycle path. */
#else
            if (HAVE_ALC_DEVICE_PAUSE)
                alc.DevicePause(rtData.alcDev);
            rtData.syncPoint.haltThreads();
#endif
            
            return 0;
            
        case SDL_APP_DIDENTERBACKGROUND :
            Debug() << "SDL_APP_DIDENTERBACKGROUND";
            return 0;
            
        case SDL_APP_WILLENTERFOREGROUND :
            Debug() << "SDL_APP_WILLENTERFOREGROUND";
            return 0;
            
        case SDL_APP_DIDENTERFOREGROUND :
            Debug() << "SDL_APP_DIDENTERFOREGROUND";
            
#if TARGET_OS_IPHONE
            /* Observation-only on iOS. Swift activates AVAudioSession first
             * and then issues the sole native resume request. SDL can deliver
             * DIDENTERFOREGROUND before SwiftUI publishes `.active`, so even
             * an otherwise idempotent resume here would violate that order. */
#else
            if (HAVE_ALC_DEVICE_PAUSE)
                alc.DeviceResume(rtData.alcDev);
            rtData.syncPoint.resumeThreads();
#endif
            
            return 0;
            
        case SDL_APP_TERMINATING :
            Debug() << "SDL_APP_TERMINATING";
            EventThread::cancelDirectPointerInput();
            return 0;
            
        case SDL_APP_LOWMEMORY :
            Debug() << "SDL_APP_LOWMEMORY";
            return 0;
            
            //	case SDL_RENDER_TARGETS_RESET :
            //		Debug() << "****** SDL_RENDER_TARGETS_RESET";
            //		return 0;
            
            //	case SDL_RENDER_DEVICE_RESET :
            //		Debug() << "****** SDL_RENDER_DEVICE_RESET";
            //		return 0;
    }
    
    return 1;
}

void EventThread::cleanup()
{
    SDL_Event event;
    
    while (SDL_PollEvent(&event))
    {
        if (event.type == usrIdStart + REQUEST_MESSAGEBOX)
            free(event.user.data1);
        else if (event.type == usrIdStart + DIRECT_POINTER_INPUT)
            delete static_cast<DirectPointerEventPayload *>(event.user.data1);
    }
}

void EventThread::resetInputStates()
{
    directPointerIngress.invalidate([] {
        SDL_AtomicLock(&keyStateLock);
        memset(&keyStates, 0, sizeof(keyStates));
        memset(&physicalKeyStates, 0, sizeof(physicalKeyStates));
        memset(&frameKeyStates, 0, sizeof(frameKeyStates));
        memset(&pendingKeyPresses, 0, sizeof(pendingKeyPresses));
        memset(&keyPulseGapFrames, 0, sizeof(keyPulseGapFrames));
        SDL_AtomicUnlock(&keyStateLock);
        memset(&controllerState, 0, sizeof(controllerState));
        SDL_AtomicLock(&mouseStateLock);
        memset(&physicalMouseButtons, 0, sizeof(physicalMouseButtons));
        memset(&frameMouseButtons, 0, sizeof(frameMouseButtons));
        memset(&mouseState.buttons, 0, sizeof(mouseState.buttons));
        cancelDirectPointerStateLocked(true);
        physicalPointerCoordinatesValid = false;
        physicalPointerInWindow = false;
        mouseState.x = 0.0f;
        mouseState.y = 0.0f;
        mouseState.inWindow = false;
        mouseState.directPointerCoordinates = false;
        mouseState.directPointerEventCount = 0;
        SDL_AtomicUnlock(&mouseStateLock);
        memset(&touchState, 0, sizeof(touchState));
    });
}

void EventThread::resetAllInputStates()
{
    directPointerIngress.invalidate([] {
        SDL_AtomicLock(&keyStateLock);
        memset(&keyStates, 0, sizeof(keyStates));
        memset(&physicalKeyStates, 0, sizeof(physicalKeyStates));
        memset(&frameKeyStates, 0, sizeof(frameKeyStates));
        memset(&pendingKeyPresses, 0, sizeof(pendingKeyPresses));
        memset(&keyPulseGapFrames, 0, sizeof(keyPulseGapFrames));
        SDL_AtomicUnlock(&keyStateLock);
        memset(&controllerState, 0, sizeof(controllerState));
        SDL_AtomicLock(&mouseStateLock);
        memset(&physicalMouseButtons, 0, sizeof(physicalMouseButtons));
        memset(&frameMouseButtons, 0, sizeof(frameMouseButtons));
        cancelDirectPointerStateLocked(false);
        memset(&mouseState, 0, sizeof(mouseState));
        physicalPointerCoordinatesValid = false;
        physicalPointerInWindow = false;
        SDL_AtomicUnlock(&mouseStateLock);
        memset(&touchState, 0, sizeof(touchState));
        SDL_AtomicSet(&verticalScrollDistance, 0);
    });
}

void EventThread::snapshotKeyStatesForInput(uint8_t *destination)
{
    if (!destination)
        return;

    SDL_AtomicLock(&keyStateLock);
    memcpy(destination, keyStates, sizeof(keyStates));
    memcpy(frameKeyStates, keyStates, sizeof(frameKeyStates));

    for (int i = 0; i < SDL_NUM_SCANCODES; ++i)
    {
        if (physicalKeyStates[i])
        {
            pendingKeyPresses[i] = 0;
            keyStates[i] = true;
            keyPulseGapFrames[i] = 0;
            continue;
        }

        if (keyStates[i])
        {
            if (pendingKeyPresses[i] > 0)
                --pendingKeyPresses[i];
            keyStates[i] = false;
            keyPulseGapFrames[i] = 1;
            continue;
        }

        if (keyPulseGapFrames[i])
        {
            keyPulseGapFrames[i] = 0;
            if (pendingKeyPresses[i] > 0)
                keyStates[i] = true;
            continue;
        }

        if (pendingKeyPresses[i] > 0)
            keyStates[i] = true;
    }
    SDL_AtomicUnlock(&keyStateLock);
}

uint8_t EventThread::frameKeyState(SDL_Scancode scancode)
{
    if (scancode < 0 || scancode >= SDL_NUM_SCANCODES)
        return 0;
    return frameKeyStates[scancode];
}

void EventThread::snapshotMouseStateForInput(MouseState *destination)
{
    if (!destination)
        return;

    SDL_AtomicLock(&mouseStateLock);
    memcpy(frameMouseButtons, mouseState.buttons,
           sizeof(frameMouseButtons));
    *destination = mouseState;
    memcpy(destination->buttons, frameMouseButtons,
           sizeof(destination->buttons));
    destination->directPointerEventCount = 0;

    const bool directCoordinatesOwnFrame =
        directPointerCaptured ||
        directLeftButtonDown ||
        pendingDirectLeftPresses > 0 ||
        directLeftPulseGapFrames > 0 ||
        !pendingDirectPointerEvents.empty();
    if (directCoordinatesOwnFrame && directPointerCoordinatesValid)
    {
        destination->x = directPointerX;
        destination->y = directPointerY;
        destination->inWindow = directPointerInWindow;
        destination->directPointerCoordinates = true;
    }
    else if (physicalPointerCoordinatesValid)
    {
        destination->x = physicalPointerX;
        destination->y = physicalPointerY;
        destination->inWindow = physicalPointerInWindow;
        destination->directPointerCoordinates = false;
    }

    while (!pendingDirectPointerEvents.empty() &&
           destination->directPointerEventCount <
               MAX_DIRECT_POINTER_EVENTS_PER_FRAME)
    {
        DirectPointerFrameEvent event;
        const bool popped =
            pendingDirectPointerEvents.pop(&event);
        assert(popped);
        if (!popped)
            break;
        destination->directPointerEvents[
            destination->directPointerEventCount++] = event;
    }

    const int left = SDL_BUTTON_LEFT;
    const bool leftHeld =
        physicalMouseButtons[left] || directLeftButtonDown;
    if (leftHeld)
    {
        pendingDirectLeftPresses = 0;
        mouseState.buttons[left] = true;
        directLeftPulseGapFrames = 0;
    }
    else if (mouseState.buttons[left])
    {
        if (pendingDirectLeftPresses > 0)
            --pendingDirectLeftPresses;
        mouseState.buttons[left] = false;
        directLeftPulseGapFrames = 1;
    }
    else if (directLeftPulseGapFrames)
    {
        directLeftPulseGapFrames = 0;
        if (pendingDirectLeftPresses > 0)
            mouseState.buttons[left] = true;
    }
    else if (pendingDirectLeftPresses > 0)
    {
        mouseState.buttons[left] = true;
    }

    for (int button = 0; button < 32; ++button)
    {
        if (button == left)
            continue;
        mouseState.buttons[button] = physicalMouseButtons[button];
    }
    SDL_AtomicUnlock(&mouseStateLock);
}

bool EventThread::frameMouseButton(uint8_t button)
{
    if (button >= 32)
        return false;

    SDL_AtomicLock(&mouseStateLock);
    const bool pressed = frameMouseButtons[button];
    SDL_AtomicUnlock(&mouseStateLock);
    return pressed;
}

void EventThread::setFullscreen(SDL_Window *win, bool mode)
{
    SDL_SetWindowFullscreen
    (win, mode ? SDL_WINDOW_FULLSCREEN_DESKTOP : 0);
    fullscreen = mode;
}

void EventThread::updateCursorState(bool inWindow,
                                    const SDL_Rect &screen)
{
    SDL_AtomicLock(&mouseStateLock);
    SDL_Point pos = {
        static_cast<int>(std::floor(mouseState.x)),
        static_cast<int>(std::floor(mouseState.y))
    };
    SDL_AtomicUnlock(&mouseStateLock);
    bool inScreen = inWindow && SDL_PointInRect(&pos, &screen);
    
    if (inScreen)
        SDL_ShowCursor(showCursor.load(std::memory_order_relaxed) || cursorGraceActive
                       ? SDL_TRUE : SDL_FALSE);
    else
        SDL_ShowCursor(SDL_TRUE);
}

void EventThread::requestTerminate()
{
    SDL_Event event;
    event.type = SDL_QUIT;
    SDL_PushEvent(&event);
}

void EventThread::requestFullscreenMode(bool mode)
{
    if (mode == fullscreen)
        return;
    
    SDL_Event event;
    event.type = usrIdStart + REQUEST_SETFULLSCREEN;
    event.user.code = static_cast<Sint32>(mode);
    SDL_PushEvent(&event);
}

void EventThread::requestWindowResize(int width, int height)
{
    shState->rtData().rqWindowAdjust.set();
    SDL_Event event;
    event.type = usrIdStart + REQUEST_WINRESIZE;
    event.window.data1 = width;
    event.window.data2 = height;
    SDL_PushEvent(&event);
}

void EventThread::requestWindowReposition(int x, int y)
{
    shState->rtData().rqWindowAdjust.set();
    SDL_Event event;
    event.type = usrIdStart + REQUEST_WINREPOSITION;
    event.window.data1 = x;
    event.window.data2 = y;
    SDL_PushEvent(&event);
}

void EventThread::requestWindowCenter()
{
    shState->rtData().rqWindowAdjust.set();
    SDL_Event event;
    event.type = usrIdStart + REQUEST_WINCENTER;
    SDL_PushEvent(&event);
}

void EventThread::requestWindowRename(const char *title)
{
    SDL_Event event;
    event.type = usrIdStart + REQUEST_WINRENAME;
    event.user.data1 = (void*)title;
    SDL_PushEvent(&event);
}

void EventThread::requestShowCursor(bool mode)
{
    SDL_Event event;
    event.type = usrIdStart + REQUEST_SETCURSORVISIBLE;
    event.user.code = mode;
    SDL_PushEvent(&event);
}

void EventThread::requestTextInputMode(bool mode)
{
    SDL_Event event;
    event.type = usrIdStart + REQUEST_TEXTMODE;
    event.user.code = mode;
    SDL_PushEvent(&event);
}

void EventThread::requestSettingsMenu()
{
    SDL_Event event;
    event.type = usrIdStart + REQUEST_SETTINGS;
    SDL_PushEvent(&event);
}

void EventThread::showMessageBox(const char *body, int flags)
{
    msgBoxDone.clear();

    // mkxp has already been asked to quit.
    // Don't break things if the window wants to close
    if (mkxp_isTerminateRequested() || shState->rtData().rqTerm)
        return;

#if TARGET_OS_IPHONE
    /* Block until the user dismisses the host alert. Without this,
     * the RGSS thread tears down GL/Ruby while SwiftUI is still
     * presenting the error and the process crashes on device.
     *
     * SDL_MESSAGEBOX_INFORMATION marks deliberate game dialogs
     * (Kernel#msgbox / #p) - route those through the info channel
     * so the host presents them without error framing. Everything
     * else (exceptions, script-load failures) stays on the error
     * channel. */
    if (body && body[0]) {
        if (flags & SDL_MESSAGEBOX_INFORMATION)
            mkxp_presentInfoAndWait(body);
        else
            mkxp_presentErrorAndWait(body);
    }
    return;
#else
    SDL_Event event;
    event.user.code = flags;
    event.user.data1 = strdup(body);
    event.type = usrIdStart + REQUEST_MESSAGEBOX;
    SDL_PushEvent(&event);

    /* Keep repainting screen while box is open */
    try {
        shState->graphics().repaintWait(msgBoxDone);
    } catch (...) {}
    /* Prevent endless loops */
    resetInputStates();
#endif
}

bool EventThread::getFullscreen() const
{
    return fullscreen;
}

bool EventThread::getShowCursor() const
{
    return showCursor.load(std::memory_order_relaxed);
}

bool EventThread::getControllerConnected() const
{
    return ctrl != 0;
}

SDL_GameController *EventThread::controller() const
{
    return ctrl;
}

void EventThread::notifyFrame()
{
    /* Touch Bar FPS display was macOS-only; dropped with the
     * desktop-code removal. */
    if (!fps.sendUpdates)
        return;

    SDL_Event event;
    event.user.code = round(shState->graphics().averageFrameRate());
    event.user.type = usrIdStart + UPDATE_FPS;
    SDL_PushEvent(&event);
}

void EventThread::notifyGameScreenChange(const SDL_Rect &screen)
{
    /* We have to get a bit hacky here to fit the rectangle
     * data into the user event struct */
    SDL_Event event;
    event.type = usrIdStart + UPDATE_SCREEN_RECT;
    event.user.windowID = screen.x;
    event.user.code = screen.y;
    event.user.data1 = reinterpret_cast<void*>(screen.w);
    event.user.data2 = reinterpret_cast<void*>(screen.h);
    SDL_PushEvent(&event);
}

void EventThread::lockText(bool lock)
{
    lock ? SDL_LockMutex(textInputLock) : SDL_UnlockMutex(textInputLock);
}

void SyncPoint::haltThreads()
{
    if (mainSync.locked)
        return;
    
    /* Lock the reply sync first to avoid races */
    reply.lock();
    
    /* Lock main sync and sleep until RGSS thread
     * reports back */
    mainSync.lock();
    reply.waitForUnlock();
    
    /* Now that the RGSS thread is asleep, we can
     * safely put the other threads to sleep as well
     * without causing deadlocks */
    secondSync.lock();
}

void SyncPoint::resumeThreads()
{
    if (!mainSync.locked)
        return;
    
    mainSync.unlock(false);
    secondSync.unlock(true);
}

bool SyncPoint::mainSyncLocked()
{
    return mainSync.locked;
}

void SyncPoint::waitMainSync()
{
    reply.unlock(false);
    mainSync.waitForUnlock();
}

void SyncPoint::passSecondarySync()
{
    if (!secondSync.locked)
        return;
    
    secondSync.waitForUnlock();
}

SyncPoint::Util::Util()
{
    mut = SDL_CreateMutex();
    cond = SDL_CreateCond();
}

SyncPoint::Util::~Util()
{
    SDL_DestroyCond(cond);
    SDL_DestroyMutex(mut);
}

void SyncPoint::Util::lock()
{
    locked.set();
}

void SyncPoint::Util::unlock(bool multi)
{
    locked.clear();
    
    if (multi)
        SDL_CondBroadcast(cond);
    else
        SDL_CondSignal(cond);
}

void SyncPoint::Util::waitForUnlock()
{
    SDL_LockMutex(mut);
    
    while (locked)
        SDL_CondWait(cond, mut);
    
    SDL_UnlockMutex(mut);
}
