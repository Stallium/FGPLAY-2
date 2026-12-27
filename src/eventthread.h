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
#include <deque>
#include <vector>

#include <stdint.h>

#include "config.h"
#include "etc-internal.h"
#include "sdl-util.h"
#include "keybindings.h"

struct RGSSThreadData;
struct TimeScaleApplied;
typedef struct MKXPZ_ALCDEVICE ALCdevice;
struct SDL_Window;
union SDL_Event;

#define MAX_FINGERS 4

class EventThread
{
public:
    
    struct ControllerState {
        int axes[SDL_CONTROLLER_AXIS_MAX];
        bool buttons[SDL_CONTROLLER_BUTTON_MAX];
    };

	struct MouseState
	{
		int x, y;
		bool inWindow;
		bool buttons[32];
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
	static uint8_t controllerKeyStates[SDL_NUM_SCANCODES];
	/* Keys pressed through another key (the profile's keyRemaps), counted by
	 * how many held keys stand for each. */
	static uint8_t remapKeyStates[SDL_NUM_SCANCODES];
	/* The game reads the whole keyboard for a text box (Essentials' keyboard
	 * entry: GetKeyboardState with ToUnicode). keyRemaps wait while it does,
	 * so the letters type. */
	static std::atomic<uint32_t> textEntryReadTicks;
	static void noteTextEntryRead();
	static bool isReadingTextEntry();
    static ControllerState controllerState;
	static MouseState mouseState;
	static TouchState touchState;
    static SDL_atomic_t verticalScrollDistance;
    /* Certification-only transport probe. The event thread publishes a
     * physical key-down, Input::update acknowledges consumption, and the
     * renderer reports the first subsequently presented frame. */
    static std::atomic<uint64_t> certificationInputSerial;
    static std::atomic<uint64_t> certificationInputEventTicks;
    static std::atomic<uint64_t> certificationInputConsumedSerial;
    
    std::string textInputBuffer;
    void lockText(bool lock);
    

	static bool allocUserEvents();

	EventThread();
    ~EventThread();

	void process(RGSSThreadData &rtData);
	void cleanup();

	/* Called from RGSS thread */
	void requestFullscreenMode(bool mode);
	void requestWindowResize(int width, int height);
    void requestWindowReposition(int x, int y);
    void requestWindowCenter();
    void requestWindowRename(const std::string &title);
	void requestShowCursor(bool mode);
    
    void requestTextInputMode(bool mode);
    
    void requestSettingsMenu();

	void requestTerminate();

	/* Non-blocking telemetry transport for the RGSS thread. Messages are
	 * drained by the SDL event thread so pipe I/O never stalls gameplay. */
	bool enqueueTelemetry(const char *bytes, size_t length);
	uint64_t telemetryDroppedCount() const;
	void drainTelemetry(int pollTimeoutMilliseconds = 0, size_t maximumMessages = 32);
	void finishTelemetry();
	bool controlProtocolEnabled() const;
	void emitSettingsRequest(RGSSThreadData &rtData);
	/* Host commands from the game window (⌘P, ⌘→, ⌘S). Returns true when
	 * the key was one of them, so the game never sees it. */
	bool handleHostShortcut(RGSSThreadData &rtData, SDL_Scancode key, uint16_t modifiers, bool repeat);

	bool getFullscreen() const;
	bool getShowCursor() const;
    bool getControllerConnected() const;
    
    SDL_GameController *controller() const;

	void showMessageBox(const char *body, int flags = 0);

	/* RGSS thread calls this once per frame */
	void notifyFrame();
	bool notifyTimeScaleApplied(const TimeScaleApplied &applied);

	/* Called on game screen (size / offset) changes */
	void notifyGameScreenChange(const SDL_Rect &screen);

private:
	static int eventFilter(void *, SDL_Event*);

	void resetInputStates();
	void setFullscreen(SDL_Window *, bool mode);
	void updateCursorState(bool inWindow,
	                       const SDL_Rect &screen);
	void cursorTimer();
	void expireCursorTimer(bool inWindow, const SDL_Rect &screen);
	int cursorWaitTimeout() const;
	void requestTelemetryDrain();
	void noteTelemetryDrop();
	void initControlProtocol();
	void pollControlProtocol(RGSSThreadData &rtData);
	void setControlPaused(
		RGSSThreadData &rtData,
		bool paused,
		uint64_t commandSequence = 0
	);
	void resetControlTimeScale(
	    RGSSThreadData &rtData,
	    const char *reason,
	    bool terminateAfterApply = false);
	bool emitControlEvent(const std::string &type, const std::string &payloadJSON = "{}");
	bool captureAndEmitRuntimeConfigAttestation(
	    RGSSThreadData &rtData,
	    uint64_t commandSequence,
	    const std::string &challenge,
	    const std::string &purpose,
	    const std::string &expectedFingerprint,
	    uint64_t &generation,
	    std::string &fingerprint,
	    std::string &failureReason);
	void pollRuntimeConfigIntegrity(RGSSThreadData &rtData);
	void emitControllerInventory();
	void emitControllerButtonCapture(uint8_t button, bool pressed);
	void emitControllerAxisCapture(uint8_t axis, int16_t value);
	void openConfiguredController();
	bool controllerEventBelongsToActive(SDL_JoystickID instanceID) const;
	void loadControllerProfile(RGSSThreadData &rtData);
	void refreshControllerKeyStates();

	bool fullscreen;
	std::atomic<bool> showCursor;
    // Owned exclusively by the event loop; no callback outlives this instance.
    uint64_t cursorMotionTicks = 0;
    bool cursorGraceActive = false;
    
    SDL_GameController *ctrl;
    
	AtomicFlag msgBoxDone;
    
	SDL_mutex *textInputLock;
	SDL_mutex *telemetryMutex;
	std::deque<std::string> telemetryQueue;
	size_t telemetryQueuedBytes;
	std::atomic<uint64_t> telemetryNextSequence;
	std::atomic<uint64_t> telemetryDropped;
	uint64_t telemetryDroppedReported;
	std::atomic<bool> telemetryDrainEventPending;
	std::atomic<bool> telemetryFinished;
	bool controlEnabled;
	bool controlPaused;
	bool controlInputClosed;
	uint64_t controlTimeScaleGeneration;
	uint64_t runtimeConfigAttestationGeneration;
	uint64_t runtimeConfigLastIntegrityTicks;
	std::string runtimeConfigBaselineFingerprint;
	std::string runtimeConfigBaselineDependencyWitness;
	bool runtimeConfigBaselineSealed;
	bool runtimeConfigAttestationRevoked;
	std::string controlInputBuffer;
	std::string controlGameID;
	uint64_t controlExpectedSequence;
	uint64_t controlEventSequence;
	std::string requestedControllerID;
	std::string selectedControllerID;
	bool controllerSelectionUsedFallback;
	uint64_t settingsChordStartedTicks;
	bool settingsChordTriggered;
	bool settingsChordStartDown;
	bool settingsChordBackDown;
	int16_t controllerCaptureAxisValues[SDL_CONTROLLER_AXIS_MAX];
	uint64_t controllerCaptureAxisTicks[SDL_CONTROLLER_AXIS_MAX];
	struct ControllerKeyBindingRuntime
	{
		SourceDesc source;
		SDL_Scancode target;
		int16_t axisThreshold;
	};
	std::vector<ControllerKeyBindingRuntime> controllerKeyBindings;
	/* Keys the controller profile sets to "Alternar": one press of the key,
	 * or of a controller input bound to it, latches it until the next one. */
	bool toggleKeys[SDL_NUM_SCANCODES];
	bool toggleKeysLatched[SDL_NUM_SCANCODES];
	/* keyRemaps: the key a physical key stands for (moving with W A S D, and
	 * the game's own keys moved off those letters). Not while the game asks
	 * for text, so the letters still type. keyRemapPressed keeps the target a
	 * held key took, in case the table changes before it is let go. */
	SDL_Scancode keyRemap[SDL_NUM_SCANCODES];
	SDL_Scancode keyRemapPressed[SDL_NUM_SCANCODES];
	void loadKeyRemaps(json5pp::value &remaps);
	void releaseKeyRemaps();
	std::vector<uint8_t> controllerKeyBindingActive;
	void flipToggleKey(SDL_Scancode key);
	void yieldActivationToHost();
	void captureFrame(RGSSThreadData &rtData, uint64_t commandSequence, const std::string &path);
	void pollFrameCaptures(RGSSThreadData &rtData);
	void emitFrameCaptured(const struct FrameCaptureResult &result);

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

/* Unlike presentation/window updates, every accepted time-scale command needs
 * a corresponding applied readback. Keep those generations in FIFO order
 * instead of coalescing them into a latest-value mailbox. */
template<typename T>
struct UnidirQueue
{
	UnidirQueue()
	    : mutex(SDL_CreateMutex())
	{}

	~UnidirQueue()
	{
		SDL_DestroyMutex(mutex);
	}

	void post(const T &value)
	{
		SDL_LockMutex(mutex);
		pending.push_back(value);
		SDL_UnlockMutex(mutex);
	}

	bool poll(T &out)
	{
		SDL_LockMutex(mutex);
		if (pending.empty())
		{
			SDL_UnlockMutex(mutex);
			return false;
		}
		out = pending.front();
		pending.pop_front();
		SDL_UnlockMutex(mutex);
		return true;
	}

private:
	SDL_mutex *mutex;
	std::deque<T> pending;
};

/* Window and drawable dimensions describe the same SDL resize generation.
 * Keep them in one message so the graphics thread can never pair a fresh
 * logical window size with a stale HiDPI drawable size (or vice versa). */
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

struct PresentationUpdate
{
	PresentationUpdate()
	    : mode("fit"), aspect("original")
	{}

	PresentationUpdate(const std::string &mode, const std::string &aspect)
	    : mode(mode), aspect(aspect)
	{}

	std::string mode;
	std::string aspect;
};

struct TimeScaleUpdate
{
	TimeScaleUpdate()
	    : requestedMilliscale(1000), targetMilliscale(1000),
	      commandSequence(0), generation(0),
	      runtimeConfigAttestationGeneration(0), rejected(false),
	      terminateAfterApply(false)
	{}

	TimeScaleUpdate(int requestedMilliscale,
	                int targetMilliscale,
	                uint64_t commandSequence,
	                uint64_t generation,
	                uint64_t runtimeConfigAttestationGeneration,
	                const std::string &runtimeConfigAttestationFingerprint,
	                bool rejected,
	                const std::string &reason,
	                const std::string &resetReason,
	                bool terminateAfterApply = false)
	    : requestedMilliscale(requestedMilliscale),
	      targetMilliscale(targetMilliscale),
	      commandSequence(commandSequence),
	      generation(generation),
	      runtimeConfigAttestationGeneration(
	          runtimeConfigAttestationGeneration),
	      runtimeConfigAttestationFingerprint(
	          runtimeConfigAttestationFingerprint),
	      rejected(rejected),
	      reason(reason),
	      resetReason(resetReason),
	      terminateAfterApply(terminateAfterApply)
	{}

	int requestedMilliscale;
	int targetMilliscale;
	uint64_t commandSequence;
	uint64_t generation;
	uint64_t runtimeConfigAttestationGeneration;
	std::string runtimeConfigAttestationFingerprint;
	bool rejected;
	std::string reason;
	std::string resetReason;
	bool terminateAfterApply;
};

/* `captureFrame` asked the running game for its frame; the RGSS thread
 * writes it on its next update and answers through frameCaptureResults. */
struct FrameCaptureRequest
{
	FrameCaptureRequest() : commandSequence(0) {}
	FrameCaptureRequest(uint64_t commandSequence, const std::string &path)
	    : commandSequence(commandSequence), path(path)
	{}

	uint64_t commandSequence;
	std::string path;
};

struct FrameCaptureResult
{
	FrameCaptureResult() : commandSequence(0), width(0), height(0) {}

	uint64_t commandSequence;
	int width;
	int height;
	/* Empty on success. */
	std::string reason;
};

/* The game's frame at the moment a pause put the RGSS thread to sleep, as
 * opaque top-down RGBA, so a paused game can still be captured. */
struct PausedFrame
{
	PausedFrame() : mutex(SDL_CreateMutex()), width(0), height(0) {}
	~PausedFrame() { SDL_DestroyMutex(mutex); }

	void store(int frameWidth, int frameHeight, std::vector<uint8_t> &pixels)
	{
		SDL_LockMutex(mutex);
		width = frameWidth;
		height = frameHeight;
		rgba.swap(pixels);
		SDL_UnlockMutex(mutex);
	}

	bool copy(int &frameWidth, int &frameHeight, std::vector<uint8_t> &pixels)
	{
		SDL_LockMutex(mutex);
		const bool available = width > 0 && height > 0 && !rgba.empty();
		if (available)
		{
			frameWidth = width;
			frameHeight = height;
			pixels = rgba;
		}
		SDL_UnlockMutex(mutex);
		return available;
	}

private:
	SDL_mutex *mutex;
	int width;
	int height;
	std::vector<uint8_t> rgba;
};

/* Writes top-down RGBA as an opaque PNG; empty on success, else a reason. */
std::string writeFramePNG(const std::string &path, int width, int height, std::vector<uint8_t> &rgba);

struct TimeScaleApplied
{
	TimeScaleApplied()
	    : requestedMilliscale(1000), effectiveMilliscale(1000),
	      commandSequence(0), generation(0),
	      runtimeConfigAttestationGeneration(0), rejected(false),
	      terminateAfterApply(false)
	{}

	int requestedMilliscale;
	int effectiveMilliscale;
	uint64_t commandSequence;
	uint64_t generation;
	uint64_t runtimeConfigAttestationGeneration;
	std::string runtimeConfigAttestationFingerprint;
	bool rejected;
	std::string reason;
	std::string resetReason;
	bool terminateAfterApply;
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
	/* In response, RGSS thread sets this to confirm
	 * that it received the request and isn't stuck */
	AtomicFlag rqTermAck;

	/* Set when F12 is pressed */
	AtomicFlag rqReset;

	/* Set when F12 is released */
	AtomicFlag rqResetFinish;
    
    // Set when window is being adjusted (resize, reposition)
    AtomicFlag rqWindowAdjust;

	/* RGSS thread: the event loop is what finishes an adjustment, so once it
	 * has asked us to terminate nobody will and there is nothing to wait for. */
	void waitWindowAdjust() const
	{
		while (rqWindowAdjust && !rqTerm) {}
	}

	EventThread *ethread;
	UnidirMessage<WindowSizeUpdate> windowSizeUpdateMsg;
	UnidirMessage<PresentationUpdate> presentationUpdateMsg;
	UnidirQueue<TimeScaleUpdate> timeScaleUpdateQueue;
	UnidirQueue<FrameCaptureRequest> frameCaptureQueue;
	UnidirQueue<FrameCaptureResult> frameCaptureResults;
	PausedFrame pausedFrame;
	std::atomic<int> runtimeTimeScaleMilliscale;
	UnidirMessage<BDescVec> bindingUpdateMsg;
	SyncPoint syncPoint;

	const char *argv0;

	SDL_Window *window;
	ALCdevice *alcDev;
    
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
	               int refreshRate,
                   int scalingFactor,
	               const Config& newconf,
                   SDL_GLContext ctx)
	    : ethread(ethread),
	      runtimeTimeScaleMilliscale(1000),
	      argv0(argv0),
	      window(window),
	      alcDev(alcDev),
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
