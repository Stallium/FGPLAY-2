/*
** eventthread.h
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

#ifndef EVENTTHREAD_H
#define EVENTTHREAD_H

#include <SDL_scancode.h>
#include <SDL_mouse.h>
#include <SDL_mutex.h>
#include <SDL_atomic.h>
#include <SDL_gamecontroller.h>

#include <string>
#include <atomic>

#include <stdint.h>

#include "config.h"
#include "etc-internal.h"
#include "sdl-util.h"
#include "keybindings.h"
#include "direct_pointer_semantic_queue.h"

struct RGSSThreadData;
// Forward-declared `ALCdevice` / `ALCcontext` so headers that
// don't pull in <alc.h> can still pass them around. The struct
// tag must match the real one declared in the OpenAL header.
// `MKXPZ_ALCDEVICE` is set by the host (= `ALCdevice` for
// OpenAL-Soft, = `ALCdevice_struct` for Apple's framework). The
// context-side typedef matches OpenAL-Soft's
// `typedef struct ALCcontext ALCcontext;`.
typedef struct MKXPZ_ALCDEVICE ALCdevice;
struct ALCcontext;
typedef struct ALCcontext ALCcontext;
struct SDL_Window;
union SDL_Event;

#define MAX_FINGERS 4

class EventThread
{
public:
    enum
    {
        /* One active direct pointer reserves one slot for its terminal event.
         * New BEGIN events are rejected before this bounded queue can consume
         * that reservation, so an accepted sequence never loses ENDED or
         * CANCELLED under move/tap bursts. */
        MAX_DIRECT_POINTER_EVENTS_PER_FRAME = 64
    };

    typedef DirectPointerSemanticEvent DirectPointerFrameEvent;
    
    struct ControllerState {
        int axes[SDL_CONTROLLER_AXIS_MAX];
        bool buttons[SDL_CONTROLLER_BUTTON_MAX];
    };

	struct MouseState
		{
			/* Direct UIKit input can land on 1/2- or 1/3-point boundaries.
			 * Preserve that precision until Input subtracts the fractional
			 * gameRect origin; early integer flooring can turn the first valid
			 * RGSS pixel into -1 on Retina displays. */
			float x, y;
		bool inWindow;
        /* UIKit reports logical top-left coordinates, while legacy SDL input
         * uses rtData.screenOffset (GL bottom-left on asymmetric portrait
         * layouts). Input must select the matching origin. */
        bool directPointerCoordinates;
		bool buttons[32];
        /* Direct UIKit events are deliberately separate from SDL mouse
         * buttons. Input.update drains this immutable frame snapshot and Ruby
         * may inspect it repeatedly without consuming physical mouse state. */
        uint8_t directPointerEventCount;
        DirectPointerFrameEvent
            directPointerEvents[MAX_DIRECT_POINTER_EVENTS_PER_FRAME];
	};

	struct FingerState
	{
		bool down;
		int x, y;
	};

	struct TouchState
	{
		FingerState fingers[MAX_FINGERS];
	};

	static uint8_t keyStates[SDL_NUM_SCANCODES];
    /* Stable RGSS-frame snapshot plus a small pulse queue. UIKit can emit a
     * complete key-down/key-up pair between two Input.update calls; the queue
     * guarantees that each pair remains visible for one pressed frame and one
     * released frame. */
    static void snapshotKeyStatesForInput(uint8_t *destination);
    static uint8_t frameKeyState(SDL_Scancode scancode);
    /* Stable mouse snapshot matching the keyboard pulse contract. A complete
     * direct-pointer down/up pair between two Input.update calls remains
     * visible for exactly one RGSS frame. */
    static void snapshotMouseStateForInput(MouseState *destination);
    static bool frameMouseButton(uint8_t button);
    static ControllerState controllerState;
	static MouseState mouseState;
	static TouchState touchState;
    static SDL_atomic_t verticalScrollDistance;
    
    std::string textInputBuffer;
    void lockText(bool lock);
    

	static bool allocUserEvents();

    /* UI-thread safe ingress. Payloads are serialized through SDL's queue;
     * cancel increments a generation so already-queued stale events cannot
     * re-press the logical button after a lifecycle reset. */
    static bool enqueueDirectPointerEvent(int phase, float x, float y,
                                          uint64_t sequence);
    static void cancelDirectPointerInput();
    static void closeDirectPointerIngress();
    static uint64_t closePointerIngressForSurfaceMutation();
    static bool restorePointerIngressForAppliedSurface(
        uint64_t generation,
        uint64_t expectedIngressGeneration);
    static void openPointerIngressForAppliedSurface(uint64_t generation);
    static bool physicalPointerEventIsAdmitted(uint32_t timestamp);

	/* Reset all input state arrays (for session transitions on iOS) */
	static void resetAllInputStates();

	EventThread();
    ~EventThread();

	void process(RGSSThreadData &rtData);
	void cleanup();

	/* Called from RGSS thread */
	void requestFullscreenMode(bool mode);
	void requestWindowResize(int width, int height);
    void requestWindowReposition(int x, int y);
    void requestWindowCenter();
    void requestWindowRename(const char *title);
	void requestShowCursor(bool mode);
    
    void requestTextInputMode(bool mode);
    
    void requestSettingsMenu();

	void requestTerminate();

	bool getFullscreen() const;
	bool getShowCursor() const;
    bool getControllerConnected() const;
    
    SDL_GameController *controller() const;

	void showMessageBox(const char *body, int flags = 0);

	/* RGSS thread calls this once per frame */
	void notifyFrame();

	/* Called on game screen (size / offset) changes */
	void notifyGameScreenChange(const SDL_Rect &screen);

private:
	static int eventFilter(void *, SDL_Event*);
    static void cancelDirectPointerInputLocked();
    static void closePointerIngressForSurfaceMutationLocked();
    static void openPointerIngressForAppliedSurfaceLocked(
        uint64_t generation);
    static bool pointerSurfaceGenerationIsAdmitted();

	void resetInputStates();
	void setFullscreen(SDL_Window *, bool mode);
	void updateCursorState(bool inWindow,
	                       const SDL_Rect &screen);
	void cursorTimer();
	void expireCursorTimer(bool inWindow, const SDL_Rect &screen);
	int cursorWaitTimeout() const;

	bool fullscreen;
	std::atomic<bool> showCursor;
    // Owned exclusively by the event loop; no callback outlives this instance.
    uint64_t cursorMotionTicks = 0;
    bool cursorGraceActive = false;
    
    SDL_GameController *ctrl;
    
	AtomicFlag msgBoxDone;
    
	SDL_mutex *textInputLock;

    static SDL_SpinLock keyStateLock;
    static uint8_t physicalKeyStates[SDL_NUM_SCANCODES];
    static uint8_t frameKeyStates[SDL_NUM_SCANCODES];
    static uint16_t pendingKeyPresses[SDL_NUM_SCANCODES];
    static uint8_t keyPulseGapFrames[SDL_NUM_SCANCODES];
    static SDL_SpinLock mouseStateLock;
    static bool physicalMouseButtons[32];
    static bool frameMouseButtons[32];
    static uint16_t pendingDirectLeftPresses;
    static uint8_t directLeftPulseGapFrames;
    static bool directLeftButtonDown;
    static bool directPointerCaptured;
    static uint64_t directPointerSequence;
    static float directPointerStartX;
    static float directPointerStartY;
    static float directPointerX;
    static float directPointerY;
    static bool directPointerInWindow;
    static bool directPointerCoordinatesValid;
    static bool directPointerDragged;
    static float physicalPointerX;
    static float physicalPointerY;
    static bool physicalPointerInWindow;
    static bool physicalPointerCoordinatesValid;
    static DirectPointerSemanticQueue<
        MAX_DIRECT_POINTER_EVENTS_PER_FRAME> pendingDirectPointerEvents;
    static bool appendDirectPointerEventLocked(int phase, float x, float y,
                                               uint64_t sequence);
    static void cancelDirectPointerStateLocked(bool publishCancellation);

	struct
	{
		AtomicFlag sendUpdates;
	} fps;
};

/* Used to asynchronously inform the RGSS thread
 * about certain value changes */
template<typename T>
struct UnidirMessage
{
	UnidirMessage()
	    : mutex(SDL_CreateMutex()),
	      current(T())
	{}

	~UnidirMessage()
	{
		SDL_DestroyMutex(mutex);
	}

	/* Done from the sending side */
	void post(const T &value)
	{
		SDL_LockMutex(mutex);

		changed.set();
		current = value;

		SDL_UnlockMutex(mutex);
	}

	/* Done from the receiving side */
	bool poll(T &out) const
	{
		if (!changed)
			return false;

		SDL_LockMutex(mutex);

		out = current;
		changed.clear();

		SDL_UnlockMutex(mutex);

		return true;
	}

	/* Done from either */
	void get(T &out) const
	{
		SDL_LockMutex(mutex);
		out = current;
		SDL_UnlockMutex(mutex);
	}

private:
	SDL_mutex *mutex;
	mutable AtomicFlag changed;
	T current;
};

struct SyncPoint
{
	/* Used by eventFilter to control sleep/wakeup */
	void haltThreads();
	void resumeThreads();

	/* Used by RGSS thread */
	bool mainSyncLocked();
	void waitMainSync();

	/* Used by secondary (audio) threads */
	void passSecondarySync();

private:
	struct Util
	{
		Util();
		~Util();

		void lock();
		void unlock(bool multi);
		void waitForUnlock();

		AtomicFlag locked;
		SDL_mutex *mut;
		SDL_cond *cond;
	};

	Util mainSync;
	Util reply;
	Util secondSync;
};

struct RGSSThreadData
{
	/* Main thread sets this to request RGSS thread to terminate */
	AtomicFlag rqTerm;

	/* Set when F12 is pressed */
	AtomicFlag rqReset;

	/* Set when F12 is released */
	AtomicFlag rqResetFinish;
    
    // Set when window is being adjusted (resize, reposition)
    AtomicFlag rqWindowAdjust;

	EventThread *ethread;
	struct WindowSizeUpdate
	{
		WindowSizeUpdate()
		    : windowSize(), drawableSize()
		{}

		WindowSizeUpdate(const Vec2i &windowSize, const Vec2i &drawableSize)
		    : windowSize(windowSize), drawableSize(drawableSize)
		{}

		Vec2i windowSize;
		Vec2i drawableSize;
	};

	/* Logical and drawable dimensions are one generation. Keeping them in one
	 * message prevents rotation/Split View from pairing a fresh point size
	 * with stale CAMetalLayer pixels. */
	UnidirMessage<WindowSizeUpdate> windowSizeUpdateMsg;
	UnidirMessage<BDescVec> bindingUpdateMsg;
	SyncPoint syncPoint;

	const char *argv0;

	SDL_Window *window;
	ALCdevice *alcDev;
	ALCcontext *alcCtx;
    
    SDL_GLContext glContext;

	Vec2 sizeResoRatio;
	Vec2i screenOffset;
    int scale;
	const int refreshRate;

	Config config;

	std::string rgssErrorMsg;

	RGSSThreadData(EventThread *ethread,
	               const char *argv0,
	               SDL_Window *window,
	               ALCdevice *alcDev,
	               ALCcontext *alcCtx,
	               int refreshRate,
                   int scalingFactor,
	               const Config& newconf,
                   SDL_GLContext ctx)
	    : ethread(ethread),
	      argv0(argv0),
	      window(window),
	      alcDev(alcDev),
	      alcCtx(alcCtx),
	      sizeResoRatio(1, 1),
	      refreshRate(refreshRate),
          scale(scalingFactor),
	      config(newconf),
          glContext(ctx)
	{
		rqResetFinish.set();
	}
};

#endif // EVENTTHREAD_H
