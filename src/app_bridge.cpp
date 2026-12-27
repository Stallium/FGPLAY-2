// app_bridge.cpp - Minimal C bridge for host overlay to query engine state.
// Kept separate from engine code. No UIKit imports. No game logic.

#include "app_bridge.h"
#include "bridge_callback.h"
#include "binding.h"
#include "sharedstate.h"
#include "runtime_timescale.h"
#include "runtime-session-options.h"
#include "net/net.h"
#include "graphics.h"
#include "audio.h"
#include "eventthread.h"
#include "config.h"
#include "presentation_state_ledger.h"
#include "system/system.h"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <cstdint>
#include <mutex>
#include <condition_variable>
#include <cstdint>
#include <string>
#include <thread>
#include <vector>
#include <pthread.h>

#include <SDL.h>
#include <SDL_syswm.h>

#if TARGET_OS_IPHONE
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>
#include <OpenGLES/ES2/gl.h>
#include <os/signpost.h>
#endif

static std::atomic<bool> s_gameReady{false};

// Debug log path for Ruby errors (empty = disabled).
static std::mutex s_debugLogMutex;
static std::string s_debugLogPath;
static FILE *s_debugLogFile = nullptr;
static std::atomic<bool> s_debugLogEnabled{false};
static constexpr size_t kDebugLogSessionLimitBytes = 2u * 1024u * 1024u;
static size_t s_debugLogSessionBytes = 0;
static bool s_debugLogSessionTruncated = false;

// Game path selection: Library sets the path, engine waits for it.
static std::mutex s_pathMutex;
static std::string s_gamePath;
static std::atomic<bool> s_pathSet{false};

// Engine terminated flag: set after the RGSS/event threads have stopped.
// UIKit/SDL ownership is still alive at this point; the separate teardown
// callback below is the safe boundary for dismissing the host surface.
static std::atomic<bool> s_engineTerminated{false};
static std::atomic<bool> s_engineTeardownCompleted{false};
static std::atomic<bool> s_terminateRequested{false};
// A dedicated epoch fences queued host callbacks across session resets.
// Recursive ownership permits a progress observer to synchronously reset;
// every callback rechecks its token after invoking an external observer.
static std::recursive_mutex s_sessionCallbackMutex;
static uintptr_t s_sessionCallbackEpoch = 1;
static std::atomic<bool> s_terminationReady{false};
static std::atomic<bool> s_surfaceDetachmentRequested{false};
static std::atomic<bool> s_surfaceDetached{false};
static std::atomic<int> s_teardownStage{MKXP_TEARDOWN_REQUESTED};
static std::mutex s_teardownClockMutex;
static std::chrono::steady_clock::time_point s_teardownStartedAt;
// Set when the session ended because Ruby raised SystemExit
// (e.g. the game's "Exit to desktop" menu). The Swift layer reads
// this to skip the "didn't exit cleanly" alert and return silently.
static std::atomic<bool> s_engineExitedCleanly{false};
// Set when the RGSS thread didn't ack a termination request in time.
// `mkxp_isEngineHung()` makes the UI surface a "close from app
// switcher" alert; we can't recover the engine in-process.
static std::atomic<bool> s_engineHung{false};
static std::atomic<bool> s_glContextBroken{false};
static std::atomic<bool> s_frameTimingResetRequested{false};

// Serializes UIKit's visibility transition with an entire rendered frame.
// Graphics methods may nest (fade -> update -> swap), hence recursive
// ownership on the RGSS thread. MainActor closes admission only; a dedicated
// host worker waits until every GL / ANGLE command in the active frame drains.
static std::recursive_timed_mutex s_presentationMutex;
static std::mutex s_presentationControlMutex;
// The lifecycle boundary publishes an opaque desired-state token without
// waiting for GL/ANGLE. A worker may commit only that exact token after it has
// acquired the presentation gate. The short mutex never spans a GPU wait.
static std::mutex s_presentationDesiredStateMutex;
static RPGMRPresentationState::Ledger s_presentationDesiredState(true);
static std::atomic<bool> s_presentationSuspended{false};
static std::atomic<bool> s_presentationSuspendRequested{false};
static std::atomic<bool> s_surfaceMutationRequested{false};
// Set before every lifecycle/teardown close and cleared only by the confirmed
// presentation-gate reopen. EventThread reads it under its own ingress mutex,
// making report/open and close races converge on the closed state.
static std::atomic<bool> s_pointerIngressLifecycleClosed{true};
static thread_local unsigned int s_presentationDepth = 0;
static thread_local unsigned int s_resourceDisposalDepth = 0;
static std::mutex s_presentationDrainMutex;
static std::condition_variable s_presentationDrainCV;
static uint64_t s_presentationDrainRequested = 0;
static uint64_t s_presentationDrainCompleted = 0;
static uint64_t s_presentationSuspendDrainGeneration = 0;
// This wait runs only on the host's dedicated presentation worker. Keeping it
// off MainActor lets UIKit finish a concurrent CAMetalLayer mutation and gives
// one unusually expensive frame enough time to drain without reopening Metal.
static constexpr std::chrono::milliseconds kPresentationDrainDeadline(350);

// Game viewport rect in logical points, updated by the engine each frame.
static std::mutex s_gameRectMutex;
static std::atomic<float> s_gameRectX{0};
static std::atomic<float> s_gameRectY{0};
static std::atomic<float> s_gameRectW{0};
static std::atomic<float> s_gameRectH{0};

// Cached safe area insets in logical points, pushed from UIKit.
static std::atomic<float> s_safeAreaTop{0};
static std::atomic<float> s_safeAreaBottom{0};
static std::atomic<float> s_safeAreaLeft{0};
static std::atomic<float> s_safeAreaRight{0};
static std::atomic<bool>  s_safeAreaInsetsChanged{false};
static std::atomic<int>   s_screenFit{MKXP_SCREEN_FIT};

// SwiftUI-owned embedded surface metrics. UIKit only publishes this coherent
// snapshot; the RGSS thread consumes it under the frame-submission gate. Never
// dereference SharedState or mutate CAMetalLayer from the host callback because
// engine creation/teardown can race MainActor.
struct EmbeddedSurfaceMetrics {
    int logicalWidth = 0;
    int logicalHeight = 0;
    int drawableWidth = 0;
    int drawableHeight = 0;
    float nativeScale = 1.0f;
    float safeAreaTop = 0.0f;
    float safeAreaBottom = 0.0f;
    float safeAreaLeft = 0.0f;
    float safeAreaRight = 0.0f;
    uint64_t generation = 0;
};
static std::mutex s_surfaceMetricsMutex;
static EmbeddedSurfaceMetrics s_surfaceMetrics;
static std::atomic<uint64_t> s_graphicsMetricsAppliedGeneration{0};

// Per-game settings: vertical alignment and postload toggle.
static std::atomic<int>   s_verticalAlignment{1};  // 0=top, 1=top-center, 2=center
static std::atomic<bool>  s_postloadEnabled{true};

// Per-game syntax-transform mode. FGplay sets this before each
// session so the choice stays out of mkxp.json (it's a host concept,
// not part of the developer's engine config). See app_bridge.h for
// the enum.
static std::atomic<int>   s_syntaxTransformMode{MKXP_SYNTAX_TRANSFORM_UNSET};

// Per-game FPS override supplied by the host. Zero preserves the config file
// and game-script behavior. Certified profiles use a positive value so a
// malformed developer mkxp.json cannot silently change gameplay speed.
static std::atomic<int>   s_fixedFramerate{0};

// Per-game "force in-game keyboard scene" toggle. Default false
// (iOS soft keyboard handles name entry). Read by `pokemon_input.rb`
// when set to fall back to the game's own keyboard scene.
static std::atomic<bool>  s_useInGameKeyboard{false};
static std::mutex s_compatibilityMutex;
static std::string s_compatibilityEngineVersion;
static std::atomic<int> s_networkPolicy{MKXP_NETWORK_DEFAULT};
static std::mutex s_runtimeOptionsMutex;
static RPGMRRuntimeSessionOptions s_runtimeOptions;

// Debug: tint the area outside the game viewport.
static std::atomic<bool>  s_showViewportBounds{false};
static std::atomic<float> s_vpBoundsR{0};
static std::atomic<float> s_vpBoundsG{0};
static std::atomic<float> s_vpBoundsB{0};
static std::atomic<float> s_vpBoundsA{1};

// Magnifier (lupa): the lens' inner area in logical points of the game view,
// read by the graphics thread on every screen blit.
struct MagnifierState {
    bool visible = false;
    float x = 0, y = 0, w = 0, h = 0;
    float panX = 0.5f, panY = 0.5f;
    int zoomMillis = 2000;
};
static std::mutex s_magnifierMutex;
static MagnifierState s_magnifier;

// Input bridge: cached SDL window ID for event injection.
static std::atomic<uint32_t> s_sdlWindowID{0};
// Direct touch is per-game, opt-in and fail-closed. EventThread owns the
// capture itself; this flag prevents disabled sessions from entering its SDL
// queue at all.
static std::atomic<bool> s_directPointerEnabled{false};

struct RuntimeTimeScaleBridgeState {
    std::mutex mutex;
    std::condition_variable appliedCV;
    RuntimeTimeScaleRequestLedger ledger;
    std::thread::id graphicsThread;
};
static RuntimeTimeScaleBridgeState s_runtimeTimeScale;
static std::atomic<int> s_runtimeTimeScaleAppliedMillis{1000};
static constexpr std::chrono::milliseconds
    kRuntimeTimeScaleApplyDeadline(100);

struct RuntimeConfigurationAttestationBridgeState {
    std::mutex mutex;
    std::uint64_t generation = 0;
    bool ready = false;
    bool certificationEligible = false;
    std::string canonicalRepresentation;
};
static RuntimeConfigurationAttestationBridgeState
    s_runtimeConfigurationAttestation;

namespace RuntimeTimeScaleBridge
{
RuntimeTimeScaleRequestSnapshot requestedSnapshot()
{
    std::lock_guard<std::mutex> lock(s_runtimeTimeScale.mutex);
    return s_runtimeTimeScale.ledger.requestedSnapshot();
}

bool acknowledgeApplied(
    const RuntimeTimeScaleRequestSnapshot &snapshot
) {
    bool acknowledged = false;
    {
        std::lock_guard<std::mutex> lock(s_runtimeTimeScale.mutex);
        acknowledged =
            s_runtimeTimeScale.ledger.acknowledgeApplied(snapshot);
        if (acknowledged) {
            s_runtimeTimeScaleAppliedMillis.store(
                s_runtimeTimeScale.ledger.appliedMilliscale(),
                std::memory_order_release);
        }
    }
    if (acknowledged)
        s_runtimeTimeScale.appliedCV.notify_all();
    return acknowledged;
}

void registerGraphicsThread()
{
    std::lock_guard<std::mutex> lock(s_runtimeTimeScale.mutex);
    s_runtimeTimeScale.graphicsThread = std::this_thread::get_id();
}

void unregisterGraphicsThread()
{
    {
        std::lock_guard<std::mutex> lock(s_runtimeTimeScale.mutex);
        if (s_runtimeTimeScale.graphicsThread ==
            std::this_thread::get_id()) {
            s_runtimeTimeScale.graphicsThread = std::thread::id();
        }
    }
    s_runtimeTimeScale.appliedCV.notify_all();
}

void publishEngineTermination()
{
    {
        std::lock_guard<std::mutex> lock(s_runtimeTimeScale.mutex);

        // Graphics has stopped (or is about to disappear), so a normal setter
        // is unsafe here: it may wait for an acknowledgement that can never
        // arrive. Supersede every pending request and publish the terminal x1
        // readback atomically with the engine-terminated boundary.
        s_runtimeTimeScale.ledger.forceNormalApplied();
        s_runtimeTimeScaleAppliedMillis.store(
            1000, std::memory_order_release);
        s_runtimeTimeScale.graphicsThread = std::thread::id();
        s_engineTerminated.store(true, std::memory_order_release);
    }

    // Wake host setters waiting on an older generation only after the ledger,
    // readback and termination flag form one coherent state.
    s_runtimeTimeScale.appliedCV.notify_all();
}
}

// Shared ownership also covers snapshots already executing on another thread.
static BridgeCallbackContexts s_callbackContexts;
bool mkxp_adoptCallbackContext(void *userdata, void (*release)(void *)) {
    return s_callbackContexts.adopt(userdata, release);
}
void mkxp_retireCallbackContext(void *userdata) {
    s_callbackContexts.retire(userdata);
}

// Key event callback: engine -> UI notification for hardware key events.
static BridgeCallback<mkxp_KeyEventCallback> s_keyEventCb{s_callbackContexts};
static bool s_keyWatcherInstalled = false;

// Text-input mode change callback: engine -> UI notification when
// SDL_StartTextInput / SDL_StopTextInput fires inside EventThread.
static BridgeCallback<mkxp_TextInputModeCallback> s_textInputModeCb{s_callbackContexts};

// Managed-config directory FGplay sets before each session. Engine
// modules look here first for files they used to read from cwd
// (mkxp.json, patches.json). Empty = no override.
static std::mutex s_managedConfigMutex;
static std::string s_managedConfigDir;
static std::mutex s_gameContentFingerprintMutex;
static std::string s_gameContentFingerprint;

// Per-game UserData directory FGplay sets before each session.
static std::mutex s_saveDirMutex;
static std::string s_saveDir;

// Game-side text-input intent. Set when the engine processes
// REQUEST_TEXTMODE(1) (game called `Input.text_input = true`),
// cleared on REQUEST_TEXTMODE(0). Distinct from
// `SDL_IsTextInputActive()` because SDL's iOS backend auto-stops
// text input on keyboard-hide notifications - which fire briefly
// even when our own UITextField becomes first responder, leaving
// SDL's state OFF while the game's Ruby loop still expects input.
// `mkxp_isTextInputActive()` reads this flag instead of asking SDL.
static std::mutex s_frameTimingMutex;
static MKXPFrameTimingSnapshot s_frameTiming{};
static std::chrono::steady_clock::time_point s_frameTimingPublished{};
static std::atomic<bool> s_frameDiagnosticsEnabled{true};
static std::mutex s_diagnosticContextMutex;
static std::string s_runtimeDiagnosticContext = "{}";
static std::atomic<int> s_runtimeThermal{0}, s_runtimeLowPower{0};
static std::atomic<double> s_observedDisplayRate{0};
static std::atomic<uint64_t> s_displayTimingObservedAt{0};
// CADisplayLink grid in SDL performance-counter ticks. On Apple platforms both
// CACurrentMediaTime and SDL_GetPerformanceCounter derive from
// mach_absolute_time, so no clock translation is needed.
static std::atomic<uint64_t> s_vsyncAnchorTicks{0};
static std::atomic<uint64_t> s_vsyncPeriodTicks{0};
// Native workers may record activity; the RGSS owner drains bounded counters.
// Inclusive wall times can overlap and must not be summed as CPU time.
static std::mutex s_activityMutex;
static double s_resourceMilliseconds = 0, s_gcMilliseconds = 0;
static unsigned int s_resourceCount = 0, s_gcCount = 0;
static double s_gcCPUMilliseconds = 0;
static unsigned int s_gcCPUSamples = 0;

static std::atomic<bool> s_gameTextInputIntent{false};
static std::atomic<int> s_manualKeyboardVisibility{-1};
static std::atomic<bool> s_keyboardPresented{false};

// Aggregated text-input diagnostics. These counters never retain characters;
// they exist only while the TextInput signpost category is enabled in
// Instruments and are exchanged when Ruby polls Input.gets.
static std::atomic<uint32_t> s_textInputPendingCharacters{0};
static std::atomic<uint32_t> s_textInputPendingBackspaces{0};
static std::atomic<uint64_t> s_textInputFirstPendingNanoseconds{0};
static std::atomic<uint64_t> s_textInputConsumedNanoseconds{0};
static std::atomic<bool> s_textInputAwaitingReflectedFrame{false};

static uint64_t textInputMonotonicNanoseconds() {
    return static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
}

#if TARGET_OS_IPHONE
static os_log_t textInputSignpostLog() {
    static os_log_t log = os_log_create("com.rpgmakerrunner.ios", "TextInput");
    return log;
}

static os_log_t lifecycleSignpostLog() {
    static os_log_t log = os_log_create(
        "com.rpgmakerrunner.ios", "NativeLifecycle");
    return log;
}

static bool textInputSignpostsEnabled() {
    return os_signpost_enabled(textInputSignpostLog());
}
#else
static bool textInputSignpostsEnabled() {
    return false;
}
#endif

static void recordTextInputModeSignpost(bool active) {
    const uint32_t characters = s_textInputPendingCharacters.exchange(0, std::memory_order_acq_rel);
    const uint32_t backspaces = s_textInputPendingBackspaces.exchange(0, std::memory_order_acq_rel);
    const uint64_t started = s_textInputFirstPendingNanoseconds.exchange(0, std::memory_order_acq_rel);
    s_textInputConsumedNanoseconds.store(0, std::memory_order_release);
    s_textInputAwaitingReflectedFrame.store(false, std::memory_order_release);

#if TARGET_OS_IPHONE
    if (!textInputSignpostsEnabled())
        return;

    const uint64_t ageMicroseconds = started > 0
        ? (textInputMonotonicNanoseconds() - started) / 1000
        : 0;
    if (active) {
        os_signpost_event_emit(textInputSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
                               "TextInputOpen");
    } else {
        os_signpost_event_emit(textInputSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
                               "TextInputClose",
                               "pending_chars=%{public}u pending_backspaces=%{public}u age_us=%{public}llu",
                               characters, backspaces,
                               static_cast<unsigned long long>(ageMicroseconds));
    }
#else
    (void)active;
    (void)characters;
    (void)backspaces;
    (void)started;
#endif
}

// Lifecycle callbacks: engine -> UI notifications for state changes.
static BridgeCallback<mkxp_EngineTerminatedCallback> s_engineTerminatedCb{s_callbackContexts};
static BridgeCallback<mkxp_EngineTeardownCompletedCallback>
    s_engineTeardownCompletedCb{s_callbackContexts};
static BridgeCallback<mkxp_EngineTeardownProgressCallback>
    s_engineTeardownProgressCb{s_callbackContexts};
static BridgeCallback<mkxp_SurfaceDetachmentRequestedCallback>
    s_surfaceDetachmentRequestedCb{s_callbackContexts};
static BridgeCallback<mkxp_GameRectChangedCallback> s_gameRectChangedCb{s_callbackContexts};

// Error message routing: engine -> UI.
static std::mutex s_errorMsgMutex;
static std::string s_errorMessage;
static BridgeCallback<mkxp_ErrorMessageCallback> s_errorMsgCb{s_callbackContexts};

// Info message routing: engine -> UI. Deliberate game dialogs
// (msgbox / p) that are not errors; separate channel so the host
// can present them without error framing.
static BridgeCallback<mkxp_InfoMessageCallback> s_infoMsgCb{s_callbackContexts};

// Network consent: engine -> UI question, UI -> engine answer. One question at
// a time (s_networkConsentRequestMutex); the decision lasts until the session
// is reset or reconfigured.
enum NetworkConsentState { kNetworkConsentUndecided = 0,
                           kNetworkConsentAllowed = 1,
                           kNetworkConsentDenied = 2 };
static BridgeCallback<mkxp_NetworkConsentCallback> s_networkConsentCb{s_callbackContexts};
static std::mutex s_networkConsentRequestMutex;
static std::mutex s_networkConsentMutex;
static std::condition_variable s_networkConsentCV;
static std::atomic<int> s_networkConsent{kNetworkConsentUndecided};
static std::atomic<bool> s_networkConsentAwaitingAnswer{false};
static std::atomic<uint64_t> s_networkConsentGeneration{0};

// When the game last put a frame on screen; 0 before the first one.
static std::atomic<int64_t> s_lastFrameNanoseconds{0};
static int64_t steadyNanoseconds() {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}

#if TARGET_OS_IPHONE
static std::mutex s_errorDismissMutex;
static std::condition_variable s_errorDismissCV;
static std::atomic<bool> s_errorDismissed{false};
static std::atomic<bool> s_errorAwaitingDismiss{false};

static std::mutex s_infoDismissMutex;
static std::condition_variable s_infoDismissCV;
static std::atomic<bool> s_infoDismissed{false};
static std::atomic<bool> s_infoAwaitingDismiss{false};
#endif

// Pause / Resume state.
static std::atomic<bool> s_paused{false};
static std::atomic<uint64_t> s_audioRecoveryRequestedGeneration{0};
static std::atomic<uint64_t> s_audioRecoveryCompletedGeneration{0};
static std::atomic<uint64_t> s_audioRecoveryFailedGeneration{0};
static std::mutex s_pauseMutex;
static std::condition_variable s_pauseCV;
static constexpr unsigned int kAudioRecoveryRetryLimit = 12;
static constexpr std::chrono::milliseconds kAudioRecoveryRetryDelay(250);
static constexpr std::chrono::seconds kAudioRecoveryTimeout(5);
// Pack desired state and its monotonic generation into one atomic word so
// UIKit never waits behind OpenAL and the RGSS owner never observes a torn
// state/generation pair. Bit zero is "should run"; the remaining bits are the
// generation. `s_paused` remains the acknowledged physical OpenAL state.
static constexpr uint64_t kLifecycleShouldRunBit = 1;
static std::atomic<uint64_t> s_lifecycleDesiredState{
    kLifecycleShouldRunBit};
static std::atomic<uint64_t> s_lifecycleAcknowledgedGeneration{0};

struct LifecycleRequestSnapshot {
    uint64_t encoded;
    uint64_t generation;
    bool shouldRun;
};

static LifecycleRequestSnapshot lifecycleRequestSnapshot() {
    const uint64_t encoded =
        s_lifecycleDesiredState.load(std::memory_order_acquire);
    LifecycleRequestSnapshot snapshot;
    snapshot.encoded = encoded;
    snapshot.generation = encoded >> 1;
    snapshot.shouldRun = (encoded & kLifecycleShouldRunBit) != 0;
    return snapshot;
}

static uint64_t publishLifecycleRequest(bool shouldRun) {
    uint64_t observed =
        s_lifecycleDesiredState.load(std::memory_order_relaxed);
    for (;;) {
        const uint64_t generation = (observed >> 1) + 1;
        const uint64_t desired =
            (generation << 1) |
            (shouldRun ? kLifecycleShouldRunBit : uint64_t(0));
        if (s_lifecycleDesiredState.compare_exchange_weak(
                observed, desired,
                std::memory_order_release,
                std::memory_order_relaxed)) {
            return desired;
        }
    }
}

static bool lifecycleRequestStillCurrent(uint64_t encoded) {
    return !s_terminateRequested.load(std::memory_order_acquire) &&
           s_lifecycleDesiredState.load(std::memory_order_acquire) == encoded;
}

static bool lifecycleAudioResumeAllowed(void *userdata) {
    const uint64_t expected =
        *static_cast<const uint64_t *>(userdata);
    return (expected & kLifecycleShouldRunBit) != 0 &&
           lifecycleRequestStillCurrent(expected);
}

struct AudioRecoveryGuardRequest {
    uint64_t lifecycleEncoded;
    uint64_t recoveryGeneration;
};

static bool lifecycleAudioRecoveryAllowed(void *userdata) {
    const AudioRecoveryGuardRequest &expected =
        *static_cast<const AudioRecoveryGuardRequest *>(userdata);
    return lifecycleRequestStillCurrent(expected.lifecycleEncoded) &&
           s_audioRecoveryRequestedGeneration.load(
               std::memory_order_acquire) == expected.recoveryGeneration;
}

// Snapshot buffer: owned by the bridge, written by engine, read by UI.
static std::mutex s_snapshotMutex;
static std::vector<unsigned char> s_snapshotData;
static int s_snapshotWidth = 0;
static int s_snapshotHeight = 0;
// One host request for the next presentation close (see app_bridge.h). The
// handler belongs to Graphics and runs only on the RGSS thread.
static std::atomic<bool> s_pausedFrameCaptureRequested{false};
static std::atomic<mkxp_PausedFrameCaptureHandler>
    s_pausedFrameCaptureHandler{nullptr};
static void capturePausedFrameIfRequested();

// Pause/resume callbacks.
static BridgeCallback<mkxp_PausedCallback> s_pausedCb{s_callbackContexts};
static BridgeCallback<mkxp_ResumedCallback> s_resumedCb{s_callbackContexts};
static BridgeCallback<mkxp_AudioRecoveryFailedCallback>
    s_audioRecoveryFailedCb{s_callbackContexts};

// Frame-rendered-after-resume: one-shot signal so the UI knows
// the live SDL surface is visible and the snapshot can fade out.
static std::atomic<bool> s_needsFrameRenderedSignal{false};
static BridgeCallback<mkxp_FrameRenderedCallback> s_frameRenderedCb{s_callbackContexts};

static bool acknowledgeLifecycleRequest(
    const LifecycleRequestSnapshot &request) {
    const bool actuallyPaused =
        s_paused.load(std::memory_order_acquire);
    if (actuallyPaused == request.shouldRun ||
        !lifecycleRequestStillCurrent(request.encoded)) {
        return false;
    }

    if (s_lifecycleAcknowledgedGeneration.load(
            std::memory_order_acquire) == request.generation) {
        return true;
    }

    // This is intentionally the last desired-state read before the callback.
    // A newer request gets a different generation and therefore cannot inherit
    // this acknowledgement.
    if (!lifecycleRequestStillCurrent(request.encoded))
        return false;
    s_lifecycleAcknowledgedGeneration.store(
        request.generation, std::memory_order_release);

#if TARGET_OS_IPHONE
    if (request.shouldRun) {
        os_signpost_event_emit(
            lifecycleSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
            "OpenALDeviceResumed",
            "generation=%{public}llu",
            static_cast<unsigned long long>(request.generation));
    } else {
        os_signpost_event_emit(
            lifecycleSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
            "OpenALDevicePaused",
            "generation=%{public}llu",
            static_cast<unsigned long long>(request.generation));
        os_signpost_event_emit(
            lifecycleSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
            "NativePauseAck",
            "generation=%{public}llu",
            static_cast<unsigned long long>(request.generation));
    }
#endif

    // Pause/resume leave a line in native-runtime.log: a game stuck on its
    // loading screen on a device can then be told apart from a host that
    // never asked it to resume.
    if (mkxp_debugLogEnabled()) {
        char msg[96];
        std::snprintf(msg, sizeof(msg), "%s_ack generation=%llu",
                      request.shouldRun ? "resume" : "pause",
                      static_cast<unsigned long long>(request.generation));
        mkxp_debugLog("INFO", "lifecycle", msg);
    }

    if (request.shouldRun)
        s_resumedCb.fire();
    else
        s_pausedCb.fire();
    return true;
}

static void reportAudioRecoveryFailure(
    uint64_t generation,
    unsigned int attempts,
    std::chrono::milliseconds elapsed,
    const std::string &reason)
{
    if (s_audioRecoveryFailedGeneration.exchange(
            generation, std::memory_order_acq_rel) == generation)
        return;

    std::string message =
        "No se ha podido recuperar el audio después del reinicio de "
        "servicios multimedia. El motor permanece pausado. ";
    message += "Intentos: " + std::to_string(attempts);
    message += "; tiempo: " + std::to_string(elapsed.count()) + " ms";
    if (!reason.empty())
        message += "; diagnóstico OpenAL: " + reason;
    s_audioRecoveryFailedCb.fire(message.c_str());
}

RPGMRRuntimeSessionOptions mkxp_copyRuntimeSessionOptions() {
    std::lock_guard<std::mutex> lock(s_runtimeOptionsMutex);
    return s_runtimeOptions;
}

extern "C" {

void mkxp_setGameReady(void) {
    s_gameReady.store(true, std::memory_order_release);
    // Arm the frame-rendered signal so the UI knows when the first
    // frame has been swapped to the screen.
    s_needsFrameRenderedSignal.store(true, std::memory_order_release);

    /*
     * The first foreground request is commonly a physical no-op: session
     * reset starts with `s_paused == false`, then UIKit publishes "run" before
     * SharedState/OpenAL exist. Graphics::checkPause intentionally skips the
     * pause bridge while already running, so without this ready-boundary ACK
     * Swift remains fail-closed in `.resuming` until an unrelated Settings or
     * background transition performs a real pause/resume cycle.
     *
     * SharedState and the OpenAL context are fully initialized at this point.
     * A current "run" request can therefore be acknowledged truthfully. The
     * generation revalidation inside acknowledgeLifecycleRequest prevents a
     * concurrent/newer pause from inheriting this ACK.
     */
    (void)acknowledgeLifecycleRequest(lifecycleRequestSnapshot());
}

int mkxp_isGameReady(void) {
    return s_gameReady.load(std::memory_order_acquire) ? 1 : 0;
}

void mkxp_setGamePath(const char *path) {
    std::lock_guard<std::mutex> lock(s_pathMutex);
    s_gamePath = path ? path : "";
    s_pathSet.store(true, std::memory_order_release);
    // A fresh session: clear any clean-exit flag set by the
    // previous session so the termination callback for this one
    // starts from the default "unclean unless proven clean" state.
    s_engineExitedCleanly.store(false, std::memory_order_release);
}

#if TARGET_OS_IPHONE
extern "C" bool mkxp_isAppInFront(void);
#endif

const char *mkxp_waitForGamePath(void) {
#if TARGET_OS_IPHONE
    // On iOS, SDL_main runs on the main thread. We must pump the main
    // run loop while waiting so that UIKit can render the Library UI
    // and dispatch_async blocks can execute.
    // The engine then starts without giving the run loop back, and iOS may not
    // give it a screen while the app is aside (Control Center, a call, Home):
    // wait until it is in front.
    while (!s_pathSet.load(std::memory_order_acquire) || !mkxp_isAppInFront()) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
    }
#else
    while (!s_pathSet.load(std::memory_order_acquire)) {
        // spin (non-iOS fallback, shouldn't be reached)
    }
#endif
    // Copy under lock so the returned c_str() remains valid until the
    // next call from this thread (thread_local lifetime).
    thread_local std::string pathCopy;
    std::lock_guard<std::mutex> lock(s_pathMutex);
    pathCopy = s_gamePath;
    return pathCopy.c_str();
}

void mkxp_reportEngineTeardownStage(MKXPEngineTeardownStage stage) {
    double elapsedSeconds = 0.0;
    {
        std::lock_guard<std::mutex> lock(s_teardownClockMutex);
        if (stage == MKXP_TEARDOWN_REQUESTED ||
            s_teardownStartedAt.time_since_epoch().count() == 0) {
            s_teardownStartedAt = std::chrono::steady_clock::now();
        } else {
            elapsedSeconds = std::chrono::duration<double>(
                std::chrono::steady_clock::now() - s_teardownStartedAt).count();
        }
    }
    s_teardownStage.store(static_cast<int>(stage), std::memory_order_release);
    s_engineTeardownProgressCb.fire(static_cast<int>(stage), elapsedSeconds);
#if TARGET_OS_IPHONE
    static os_log_t teardownLog = os_log_create("com.rpgmakerrunner.ios", "Teardown");
    os_log_info(teardownLog, "stage=%{public}d elapsed=%{public}.3f",
                static_cast<int>(stage), elapsedSeconds);
#endif
}

static void closeKeyboardAndPostQuit(void *opaque) {
    const uintptr_t epoch = reinterpret_cast<uintptr_t>(opaque);
    std::lock_guard<std::recursive_mutex> boundary(s_sessionCallbackMutex);
    if (epoch == 0 || epoch != s_sessionCallbackEpoch)
        return;
    mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_KEYBOARD_CLOSING);
    if (epoch != s_sessionCallbackEpoch)
        return;
    s_gameTextInputIntent.store(false, std::memory_order_release);
    s_manualKeyboardVisibility.store(-1, std::memory_order_release);
    s_keyboardPresented.store(false, std::memory_order_release);
    if (SDL_IsTextInputActive())
        SDL_StopTextInput();
    if (epoch != s_sessionCallbackEpoch)
        return;

    mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_EVENT_LOOP_STOPPING);
    if (epoch != s_sessionCallbackEpoch)
        return;
    // The iOS event loop already polls at most every 16 ms. A resettable
    // readiness flag cannot leave an untagged SDL_QUIT queued for game B.
    s_terminationReady.store(true, std::memory_order_release);
#if !TARGET_OS_IPHONE
    SDL_Event event{};
    event.type = SDL_QUIT;
    SDL_PushEvent(&event);
#endif
}

void mkxp_requestTerminate(void) {
    std::lock_guard<std::recursive_mutex> boundary(s_sessionCallbackMutex);
    const uintptr_t epoch = s_sessionCallbackEpoch;
    if (epoch == 0)
        return; // Epoch exhaustion is closed permanently; never reuse a token.
    s_directPointerEnabled.store(false, std::memory_order_release);
    (void)mkxp_requestPresentationState(true);
    EventThread::closeDirectPointerIngress();
    mkxp_setRuntimeTimeScaleMillis(1000);
    if (s_terminateRequested.exchange(true, std::memory_order_acq_rel))
        return;
    mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_REQUESTED);
    if (epoch != s_sessionCallbackEpoch)
        return;

    // If the engine is paused on the condvar, unblock it so it can unwind.
    publishLifecycleRequest(true);
    s_paused.store(false, std::memory_order_release);
    s_pauseCV.notify_all();

    // This opaque value is a token, not an allocated or dereferenced pointer.
    // It remains valid even after the old Ruby image/EngineHost is destroyed.
    void *ticket = reinterpret_cast<void *>(epoch);
#if TARGET_OS_IPHONE
    if (pthread_main_np())
        closeKeyboardAndPostQuit(ticket);
    else
        dispatch_async_f(dispatch_get_main_queue(), ticket,
                         closeKeyboardAndPostQuit);
#else
    closeKeyboardAndPostQuit(ticket);
#endif
}

int mkxp_isTerminationReady(void) {
    return s_terminationReady.load(std::memory_order_acquire) ? 1 : 0;
}

int mkxp_isTerminateRequested(void) {
    return s_terminateRequested.load(std::memory_order_acquire) ? 1 : 0;
}

void mkxp_requestFrameTimingReset(void) {
    s_frameTimingResetRequested.store(true, std::memory_order_release);
}

int mkxp_takeFrameTimingResetRequest(void) {
    return s_frameTimingResetRequested.exchange(
        false, std::memory_order_acq_rel) ? 1 : 0;
}

static std::atomic<bool> s_memoryPressure{false};

void mkxp_notifyMemoryPressure(void) {
    s_memoryPressure.store(true, std::memory_order_release);
}

int mkxp_takeMemoryPressure(void) {
    // Read first: this runs once per frame and is almost always false.
    if (!s_memoryPressure.load(std::memory_order_relaxed)) return 0;
    return s_memoryPressure.exchange(false, std::memory_order_acquire) ? 1 : 0;
}

uint64_t mkxp_memoryFootprint(void) {
#if TARGET_OS_IPHONE
    task_vm_info_data_t info{};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO,
                  reinterpret_cast<task_info_t>(&info), &count) == KERN_SUCCESS)
        return info.phys_footprint;
#endif
    return 0;
}

int mkxp_isEngineTerminated(void) {
    return s_engineTerminated.load(std::memory_order_acquire) ? 1 : 0;
}

int mkxp_didEngineExitCleanly(void) {
    return s_engineExitedCleanly.load(std::memory_order_acquire) ? 1 : 0;
}

void mkxp_setEngineExitedCleanly(void) {
    s_engineExitedCleanly.store(true, std::memory_order_release);
}

int mkxp_isEngineHung(void) {
    return s_engineHung.load(std::memory_order_acquire) ? 1 : 0;
}

void mkxp_setEngineHung(void) {
    s_engineHung.store(true, std::memory_order_release);
}

void mkxp_setEngineTerminated(void) {
    s_directPointerEnabled.store(false, std::memory_order_release);
    (void)mkxp_requestPresentationState(true);
    EventThread::closeDirectPointerIngress();
    RuntimeTimeScaleBridge::publishEngineTermination();
    s_engineTerminatedCb.fire();
}

void mkxp_setEngineTeardownCompleted(void) {
    // Idempotence matters when shutdown is requested by both the close button
    // and a scene transition. Only the first completed teardown is delivered.
    if (s_engineTeardownCompleted.exchange(true, std::memory_order_acq_rel))
        return;
    mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_COMPLETED);
    s_engineTeardownCompletedCb.fire();
}

void mkxp_requestSurfaceDetachment(void) {
    if (s_surfaceDetachmentRequested.exchange(true, std::memory_order_acq_rel))
        return;
    s_surfaceDetached.store(false, std::memory_order_release);
    auto callback = s_surfaceDetachmentRequestedCb.snapshot();
    if (!callback || !callback->fn) {
        // Initialization may fail before Swift installs its event handler. In
        // that path no surface has been embedded, so there is nothing for the
        // host to detach and native destruction can continue safely.
        s_surfaceDetached.store(true, std::memory_order_release);
        return;
    }
    callback->fn(callback->userdata);
}

void mkxp_confirmSurfaceDetached(void) {
    s_surfaceDetached.store(true, std::memory_order_release);
}

int mkxp_isSurfaceDetached(void) {
    return s_surfaceDetached.load(std::memory_order_acquire) ? 1 : 0;
}

// What the host shows about the running game. The game thread publishes it: the
// engine objects may be destroyed while the host asks.
static std::atomic<double> s_averageFPS{0};
static std::atomic<int> s_rgssVersion{0};

void mkxp_publishAverageFPS(double framesPerSecond) {
    s_averageFPS.store(framesPerSecond, std::memory_order_relaxed);
}

void mkxp_publishRGSSVersion(int version) {
    s_rgssVersion.store(version, std::memory_order_relaxed);
}

double mkxp_getAverageFPS(void) {
    if (s_engineTerminated.load(std::memory_order_acquire)) return 0.0;
    return s_averageFPS.load(std::memory_order_relaxed);
}

int mkxp_getRGSSVersion(void) {
    if (s_engineTerminated.load(std::memory_order_acquire)) return 0;
    return s_rgssVersion.load(std::memory_order_relaxed);
}

int mkxp_getSupportedRGSSVersionMask(void) {
    // RGSS1 and RGSS2 run fine on any Ruby (1.8-era syntax). RGSS3
    // needs Ruby 1.9+, which here means Ruby 3.1 with the
    // syntax-transform patches. The build system defines
    // MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES only when patched Ruby is
    // linked.
#if defined(MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES)
    return (1 << 0) | (1 << 1) | (1 << 2);
#else
    return (1 << 0) | (1 << 1);
#endif
}

const char *mkxp_getRubyVersion(void) {
    // Returns the major.minor of the Ruby actually dispatched for
    // the active game, NOT the build-time MKXPZ_RUBY_VERSION of the
    // engine host (which would mis-report any game routed to a
    // Ruby other than the host TU's compile flags).
    switch (mkxp_getActiveRubyVersion()) {
        case MKXP_RUBY_18: return "1.8";
        case MKXP_RUBY_19: return "1.9";
        /* MKXP_RUBY_30 is deprecated; the binding routes it to the
         * 3.1 build at runtime. Keep the enum value for old metadata
         * decode but report the runtime version honestly. */
        case MKXP_RUBY_30: return "3.1";
        case MKXP_RUBY_31: return "3.1";
        case MKXP_RUBY_UNSET:
        default:           break;
    }

    // No active version set. Fall back to the host build-time
    // define so desktop / test-harness builds still get a useful
    // answer. The "(fallback)" suffix surfaces the case in the UI:
    // on multi-Ruby iOS, hitting this path means the host forgot
    // to call mkxp_setActiveRubyVersion.
#if defined(MKXPZ_RUBY_VERSION)
    return MKXPZ_RUBY_VERSION " (fallback)";
#else
    static std::atomic<bool> warned{false};
    bool expected = false;
    if (warned.compare_exchange_strong(expected, true)) {
        mkxp_debugLog("BRIDGE", "app_bridge.cpp [C++]",
                      "mkxp_setActiveRubyVersion not called and "
                      "MKXPZ_RUBY_VERSION not defined; reporting "
                      "\"unknown\" to the UI.");
    }
    return "unknown";
#endif
}

void mkxp_setGameRect(float x, float y, float w, float h) {
    bool changed = false;
    {
        std::lock_guard<std::mutex> lock(s_gameRectMutex);
        float oldX = s_gameRectX.exchange(x, std::memory_order_relaxed);
        float oldY = s_gameRectY.exchange(y, std::memory_order_relaxed);
        float oldW = s_gameRectW.exchange(w, std::memory_order_relaxed);
        float oldH = s_gameRectH.exchange(h, std::memory_order_relaxed);
        changed = x != oldX || y != oldY || w != oldW || h != oldH;
    }
    if (changed) {
        s_gameRectChangedCb.fire(x, y, w, h);
    }
}

void mkxp_getGameRect(float *x, float *y, float *w, float *h) {
    std::lock_guard<std::mutex> lock(s_gameRectMutex);
    if (x) *x = s_gameRectX.load(std::memory_order_relaxed);
    if (y) *y = s_gameRectY.load(std::memory_order_relaxed);
    if (w) *w = s_gameRectW.load(std::memory_order_relaxed);
    if (h) *h = s_gameRectH.load(std::memory_order_relaxed);
}

void mkxp_setMagnifier(bool visible, float x, float y, float w, float h,
                       float panX, float panY, int zoomMillis) {
    std::lock_guard<std::mutex> lock(s_magnifierMutex);
    s_magnifier.visible = visible;
    s_magnifier.x = x;
    s_magnifier.y = y;
    s_magnifier.w = w;
    s_magnifier.h = h;
    s_magnifier.panX = panX;
    s_magnifier.panY = panY;
    s_magnifier.zoomMillis = zoomMillis;
}

bool mkxp_getMagnifier(float *x, float *y, float *w, float *h,
                       float *panX, float *panY, int *zoomMillis) {
    std::lock_guard<std::mutex> lock(s_magnifierMutex);
    if (x) *x = s_magnifier.x;
    if (y) *y = s_magnifier.y;
    if (w) *w = s_magnifier.w;
    if (h) *h = s_magnifier.h;
    if (panX) *panX = s_magnifier.panX;
    if (panY) *panY = s_magnifier.panY;
    if (zoomMillis) *zoomMillis = s_magnifier.zoomMillis;
    return s_magnifier.visible && s_magnifier.w > 0 && s_magnifier.h > 0;
}

void mkxp_getSafeAreaInsets(float *top, float *bottom, float *left, float *right) {
    if (top)    *top    = s_safeAreaTop.load(std::memory_order_relaxed);
    if (bottom) *bottom = s_safeAreaBottom.load(std::memory_order_relaxed);
    if (left)   *left   = s_safeAreaLeft.load(std::memory_order_relaxed);
    if (right)  *right  = s_safeAreaRight.load(std::memory_order_relaxed);
}

void mkxp_setSafeAreaInsets(float top, float bottom, float left, float right) {
    float oldTop    = s_safeAreaTop.load(std::memory_order_relaxed);
    float oldBottom = s_safeAreaBottom.load(std::memory_order_relaxed);
    float oldLeft   = s_safeAreaLeft.load(std::memory_order_relaxed);
    float oldRight  = s_safeAreaRight.load(std::memory_order_relaxed);
    s_safeAreaTop.store(top, std::memory_order_relaxed);
    s_safeAreaBottom.store(bottom, std::memory_order_relaxed);
    s_safeAreaLeft.store(left, std::memory_order_relaxed);
    s_safeAreaRight.store(right, std::memory_order_relaxed);
    if (top != oldTop || bottom != oldBottom || left != oldLeft || right != oldRight) {
        s_safeAreaInsetsChanged.store(true, std::memory_order_release);
    }
}

bool mkxp_consumeSafeAreaInsetsChanged(void) {
    return s_safeAreaInsetsChanged.exchange(false, std::memory_order_acquire);
}

void mkxp_updateEmbeddedSurfaceMetrics(
    double widthPoints, double heightPoints, double nativeScale,
    double safeAreaTop, double safeAreaBottom,
    double safeAreaLeft, double safeAreaRight,
    uint64_t generation) {
    if (!std::isfinite(widthPoints) || !std::isfinite(heightPoints) ||
        !std::isfinite(nativeScale) ||
        widthPoints <= 0 || heightPoints <= 0 || nativeScale <= 0 ||
        generation == 0) {
        return;
    }

    const int logicalWidth =
        std::max(1, static_cast<int>(std::lround(widthPoints)));
    const int logicalHeight =
        std::max(1, static_cast<int>(std::lround(heightPoints)));
    int drawableWidth =
        std::max(1, static_cast<int>(std::lround(widthPoints * nativeScale)));
    int drawableHeight =
        std::max(1, static_cast<int>(std::lround(heightPoints * nativeScale)));

    {
        std::lock_guard<std::mutex> lock(s_surfaceMetricsMutex);
        if (generation <= s_surfaceMetrics.generation)
            return;
        s_surfaceMetrics.logicalWidth = logicalWidth;
        s_surfaceMetrics.logicalHeight = logicalHeight;
        s_surfaceMetrics.drawableWidth = drawableWidth;
        s_surfaceMetrics.drawableHeight = drawableHeight;
        s_surfaceMetrics.nativeScale = static_cast<float>(nativeScale);
        s_surfaceMetrics.safeAreaTop = static_cast<float>(safeAreaTop);
        s_surfaceMetrics.safeAreaBottom = static_cast<float>(safeAreaBottom);
        s_surfaceMetrics.safeAreaLeft = static_cast<float>(safeAreaLeft);
        s_surfaceMetrics.safeAreaRight = static_cast<float>(safeAreaRight);
        // Publish generation last while holding the same lock used by readers.
        s_surfaceMetrics.generation = generation;
    }
}

bool mkxp_getEmbeddedSurfaceMetrics(
    int *logicalWidth, int *logicalHeight,
    int *drawableWidth, int *drawableHeight,
    float *nativeScale,
    float *safeAreaTop, float *safeAreaBottom,
    float *safeAreaLeft, float *safeAreaRight,
    uint64_t *generation) {
    std::lock_guard<std::mutex> lock(s_surfaceMetricsMutex);
    if (s_surfaceMetrics.generation == 0 ||
        s_surfaceMetrics.logicalWidth <= 0 ||
        s_surfaceMetrics.logicalHeight <= 0 ||
        s_surfaceMetrics.drawableWidth <= 0 ||
        s_surfaceMetrics.drawableHeight <= 0) {
        return false;
    }
    if (logicalWidth) *logicalWidth = s_surfaceMetrics.logicalWidth;
    if (logicalHeight) *logicalHeight = s_surfaceMetrics.logicalHeight;
    if (drawableWidth) *drawableWidth = s_surfaceMetrics.drawableWidth;
    if (drawableHeight) *drawableHeight = s_surfaceMetrics.drawableHeight;
    if (nativeScale) *nativeScale = s_surfaceMetrics.nativeScale;
    if (safeAreaTop) *safeAreaTop = s_surfaceMetrics.safeAreaTop;
    if (safeAreaBottom) *safeAreaBottom = s_surfaceMetrics.safeAreaBottom;
    if (safeAreaLeft) *safeAreaLeft = s_surfaceMetrics.safeAreaLeft;
    if (safeAreaRight) *safeAreaRight = s_surfaceMetrics.safeAreaRight;
    if (generation) *generation = s_surfaceMetrics.generation;
    return true;
}

void *mkxp_getSDLUIKitWindow(void) {
    if (!SharedState::instance) return nullptr;
    SDL_Window *win = SharedState::instance->sdlWindow();
    if (!win) return nullptr;

    SDL_SysWMinfo info;
    SDL_VERSION(&info.version);
    if (!SDL_GetWindowWMInfo(win, &info)) return nullptr;
    return info.info.uikit.window;
}

// Input bridge

void mkxp_injectKeyEvent(int scancode, int pressed) {
    if (s_sdlWindowID.load(std::memory_order_relaxed) == 0) {
        SDL_Window *w = SDL_GetGrabbedWindow();
        if (w) {
            s_sdlWindowID.store(SDL_GetWindowID(w), std::memory_order_relaxed);
        } else {
            // Single-window app: SDL window IDs start at 1
            s_sdlWindowID.store(1, std::memory_order_relaxed);
        }
    }

    SDL_Event event{};
    event.type              = pressed ? SDL_KEYDOWN : SDL_KEYUP;
    event.key.timestamp     = SDL_GetTicks();
    event.key.windowID      = s_sdlWindowID.load(std::memory_order_relaxed);
    event.key.state         = pressed ? SDL_PRESSED : SDL_RELEASED;
    event.key.repeat        = 0;
    event.key.keysym.scancode = (SDL_Scancode)scancode;
    event.key.keysym.sym    = SDL_GetKeyFromScancode((SDL_Scancode)scancode);
    event.key.keysym.mod    = KMOD_NONE;
    SDL_PushEvent(&event);
}

void mkxp_setDirectPointerEnabled(bool enabled) {
    s_directPointerEnabled.store(enabled, std::memory_order_release);
    if (!enabled)
        EventThread::cancelDirectPointerInput();
}

bool mkxp_injectPointerEvent(int phase, float x, float y,
                             uint64_t sequence) {
    if (!s_directPointerEnabled.load(std::memory_order_acquire))
        return false;
    if (phase < MKXP_POINTER_PHASE_BEGAN ||
        phase > MKXP_POINTER_PHASE_CANCELLED ||
        !std::isfinite(x) || !std::isfinite(y) || sequence == 0)
    {
        return false;
    }

    if (!EventThread::enqueueDirectPointerEvent(
            phase, x, y, sequence)) {
        // A missing terminal event is indistinguishable from a permanently
        // held button. Invalidate the complete capture synchronously whenever
        // queue admission/allocation fails; stale queued phases then carry the
        // previous generation and are ignored by the consumer.
        EventThread::cancelDirectPointerInput();
        return false;
    }
    return true;
}

void mkxp_cancelPointerEvent(void) {
    EventThread::cancelDirectPointerInput();
}

void mkxp_invalidatePointerInputForSurfaceMutation(void) {
    EventThread::closePointerIngressForSurfaceMutation();
}

static int keyEventWatcherFn(void * /*userdata*/, SDL_Event *event) {
    if (event->type == SDL_KEYDOWN || event->type == SDL_KEYUP) {
        int pressed = (event->type == SDL_KEYDOWN) ? 1 : 0;
        int sc = (int)event->key.keysym.scancode;
        s_keyEventCb.fire(sc, pressed);
    }
    return 1; // keep processing the event
}

void mkxp_setKeyEventCallback(mkxp_KeyEventCallback cb, void *userdata) {
    s_keyEventCb.set(cb, userdata);
    if (!s_keyWatcherInstalled) {
        SDL_AddEventWatch(keyEventWatcherFn, NULL);
        s_keyWatcherInstalled = true;
    }
}

// Text-input bridge

void mkxp_setTextInputModeCallback(mkxp_TextInputModeCallback cb, void *userdata) {
    s_textInputModeCb.set(cb, userdata);
}

// Called by EventThread::process whenever SDL_StartTextInput /
// SDL_StopTextInput is dispatched. Lives here so the BridgeCallback
// machinery stays internal to this TU. Also flips the
// `s_gameTextInputIntent` flag UI queries via
// `mkxp_isTextInputActive`.
void mkxp_fireTextInputModeCallback(int active) {
    const bool desired = active != 0;
    const bool wasActive =
        s_gameTextInputIntent.exchange(desired, std::memory_order_acq_rel);
    if (desired && !wasActive)
        mkxp_requestFrameTimingReset();
    if (desired != wasActive)
        recordTextInputModeSignpost(desired);

    /* Always forward repeated show requests. SDL/UIKit uses them to replace a
     * responder whose RTI session may have gone stale even while
     * isFirstResponder still reports true. */
    s_textInputModeCb.fire(active);
}

void mkxp_recordTextInputEdit(unsigned int characterCount,
                              unsigned int backspaceCount) {
    if (!s_gameTextInputIntent.load(std::memory_order_acquire) ||
        (characterCount == 0 && backspaceCount == 0)) {
        return;
    }

    if (!textInputSignpostsEnabled())
        return;

    s_textInputPendingCharacters.fetch_add(characterCount, std::memory_order_relaxed);
    s_textInputPendingBackspaces.fetch_add(backspaceCount, std::memory_order_relaxed);

    uint64_t expected = 0;
    const uint64_t now = textInputMonotonicNanoseconds();
    s_textInputFirstPendingNanoseconds.compare_exchange_strong(
        expected, now, std::memory_order_acq_rel, std::memory_order_relaxed);

#if TARGET_OS_IPHONE
    os_signpost_event_emit(textInputSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
                           "SDLTextInputEvent",
                           "chars=%{public}u backspaces=%{public}u",
                           characterCount, backspaceCount);
#endif
}

void mkxp_recordTextInputConsumed(unsigned int returnedByteCount) {
    const uint32_t characters = s_textInputPendingCharacters.exchange(0, std::memory_order_acq_rel);
    const uint32_t backspaces = s_textInputPendingBackspaces.exchange(0, std::memory_order_acq_rel);
    const uint64_t started = s_textInputFirstPendingNanoseconds.exchange(0, std::memory_order_acq_rel);
    if (characters == 0 && backspaces == 0)
        return;

#if TARGET_OS_IPHONE
    if (textInputSignpostsEnabled()) {
        const uint64_t latencyMicroseconds = started > 0
            ? (textInputMonotonicNanoseconds() - started) / 1000
            : 0;
        os_signpost_event_emit(textInputSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
                               "RubyTextConsume",
                               "chars=%{public}u backspaces=%{public}u returned_bytes=%{public}u latency_us=%{public}llu",
                               characters, backspaces, returnedByteCount,
                               static_cast<unsigned long long>(latencyMicroseconds));
        os_signpost_event_emit(textInputSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
                               "InputGetsConsume",
                               "returned_bytes=%{public}u",
                               returnedByteCount);
        os_signpost_event_emit(textInputSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
                               "RubyTextMutation",
                               "insertions=%{public}u deletions=%{public}u",
                               characters, backspaces);
        s_textInputConsumedNanoseconds.store(
            textInputMonotonicNanoseconds(), std::memory_order_release);
        s_textInputAwaitingReflectedFrame.store(true, std::memory_order_release);
    }
#else
    (void)returnedByteCount;
    (void)started;
#endif
}

// Managed-config directory accessors.

void mkxp_setManagedConfigDir(const char *path) {
    std::lock_guard<std::mutex> lock(s_managedConfigMutex);
    s_managedConfigDir = (path && *path) ? std::string(path) : std::string();
}

const char *mkxp_getManagedConfigDir(void) {
    std::lock_guard<std::mutex> lock(s_managedConfigMutex);
    /* Pointer is valid until s_managedConfigDir is reassigned;
     * callers should copy into std::string if they need to keep it. */
    return s_managedConfigDir.c_str();
}

void mkxp_setGameContentFingerprint(const char *fingerprint) {
    std::lock_guard<std::mutex> lock(s_gameContentFingerprintMutex);
    s_gameContentFingerprint =
        (fingerprint && *fingerprint)
            ? std::string(fingerprint)
            : std::string();
}

const char *mkxp_getGameContentFingerprint(void) {
    std::lock_guard<std::mutex> lock(s_gameContentFingerprintMutex);
    return s_gameContentFingerprint.c_str();
}

void mkxp_setUserDataDirectory(const char *path) {
    std::lock_guard<std::mutex> lock(s_saveDirMutex);
    s_saveDir = (path && *path) ? std::string(path) : std::string();
}

const char *mkxp_getUserDataDirectory(void) {
    std::lock_guard<std::mutex> lock(s_saveDirMutex);
    return s_saveDir.c_str();
}

int mkxp_isTextInputActive(void) {
    /* Game-side intent (`Input.text_input = true`) rather than
     * SDL's flag, which the iOS backend auto-clears on transient
     * keyboard hides during presentation - even when WE'RE the one
     * presenting. Gating on SDL's flag would drop every keystroke
     * after the first hide flicker. */
    return s_gameTextInputIntent.load(std::memory_order_acquire) ? 1 : 0;
}

void mkxp_requestKeyboardVisibility(int visible) {
    s_manualKeyboardVisibility.store(visible ? 1 : 0, std::memory_order_release);
    mkxp_requestFrameTimingReset();
    if (visible) {
        const SDL_Rect rect = {0, 0, 1, 1};
        SDL_SetTextInputRect(&rect);
        SDL_StartTextInput();
    } else {
        SDL_StopTextInput();
    }
    mkxp_debugLog("TEXT_INPUT", "host", visible ? "manual_show" : "manual_hide");
}
void mkxp_setKeyboardPresented(int visible) {
    s_keyboardPresented.store(visible != 0, std::memory_order_release);
    mkxp_requestFrameTimingReset();
    mkxp_debugLog("TEXT_INPUT", "UIKit", visible ? "presented=1" : "presented=0");
}
int mkxp_isKeyboardPresented(void) {
    return s_keyboardPresented.load(std::memory_order_acquire) ? 1 : 0;
}
int mkxp_resolveTextInputVisibility(int gameIntent) {
    const bool wasActive = s_gameTextInputIntent.load(std::memory_order_acquire);
    if (wasActive && !gameIntent)
        s_manualKeyboardVisibility.store(-1, std::memory_order_release);
    mkxp_fireTextInputModeCallback(gameIntent);
    const int manual = s_manualKeyboardVisibility.load(std::memory_order_acquire);
    return manual < 0 ? gameIntent : manual;
}

void mkxp_publishFrameTimingSnapshot(const MKXPFrameTimingSnapshot *snapshot) {
    if (!snapshot) return;
    std::lock_guard<std::mutex> lock(s_frameTimingMutex);
    s_frameTiming = *snapshot;
    s_frameTimingPublished = std::chrono::steady_clock::now();
}
const char *mkxp_getFrameTimingSnapshot(void) {
    thread_local char json[1536];
    std::lock_guard<std::mutex> lock(s_frameTimingMutex);
    const auto &f = s_frameTiming;
    const bool fresh = std::chrono::duration<double>(
        std::chrono::steady_clock::now() - s_frameTimingPublished).count() < 1.0;
    const bool valid = fresh && f.samples >= 2 && !mkxp_isPaused() && f.meanMS > 0;
    std::snprintf(json, sizeof(json),
        "{\"schemaVersion\":1,\"valid\":%s,\"epoch\":%llu,"
        "\"logicalTicks\":%llu,\"submissions\":%llu,\"samples\":%u,"
        "\"requestedFPS\":%u,\"targetFPS\":%u,\"scaleMillis\":%d,"
        "\"effectiveFPS\":%.3f,\"measuredFPS\":%.3f,\"meanMS\":%.3f,"
        "\"p50MS\":%.3f,\"p95MS\":%.3f,\"p99MS\":%.3f,\"refreshHz\":%.3f}",
        valid ? "true" : "false", (unsigned long long)f.epoch,
        (unsigned long long)f.logicalTicks, (unsigned long long)f.submissions,
        f.samples, f.requestedFPS, f.targetFPS, f.scaleMillis,
        f.targetFPS * f.scaleMillis / 1000.0, valid ? 1000.0 / f.meanMS : 0,
        f.meanMS, f.p50MS, f.p95MS, f.p99MS, f.refreshHz);
    return json;
}
void mkxp_setFrameDiagnosticsEnabled(int enabled) {
    s_frameDiagnosticsEnabled.store(enabled != 0, std::memory_order_release);
}
int mkxp_getFrameDiagnosticsEnabled(void) {
    return s_frameDiagnosticsEnabled.load(std::memory_order_acquire) ? 1 : 0;
}
void mkxp_setRuntimeDiagnosticContext(const char *json) {
    std::lock_guard<std::mutex> lock(s_diagnosticContextMutex);
    s_runtimeDiagnosticContext = json && std::strlen(json) <= 16384 ? json : "{}";
}
const char *mkxp_getRuntimeDiagnosticContext(void) {
    thread_local std::string result;
    std::lock_guard<std::mutex> lock(s_diagnosticContextMutex);
    result = s_runtimeDiagnosticContext;
    return result.c_str();
}
void mkxp_setRuntimeEnvironment(int thermal, int lowPower) {
    s_runtimeThermal.store(thermal, std::memory_order_release);
    s_runtimeLowPower.store(lowPower != 0, std::memory_order_release);
}
int mkxp_getRuntimeThermalState(void) { return s_runtimeThermal.load(); }
int mkxp_getRuntimeLowPowerMode(void) { return s_runtimeLowPower.load(); }
void mkxp_updateDisplayTiming(double timestamp, double targetTimestamp, int maximumFPS) {
    const double interval = targetTimestamp - timestamp;
    if (!std::isfinite(interval) || interval < 1.0 / 241 || interval > 0.2 || maximumFPS < 1) return;
    s_observedDisplayRate.store(std::min<double>(maximumFPS, 1.0 / interval));
    s_displayTimingObservedAt.store(textInputMonotonicNanoseconds());
    const double frequency = static_cast<double>(SDL_GetPerformanceFrequency());
    s_vsyncPeriodTicks.store(static_cast<uint64_t>(std::llround(interval * frequency)),
                             std::memory_order_relaxed);
    s_vsyncAnchorTicks.store(static_cast<uint64_t>(std::llround(targetTimestamp * frequency)),
                             std::memory_order_release);
}
double mkxp_getObservedDisplayRate(void) {
    // A main-thread hitch (alerts, SwiftUI layout) must not flip the pacing
    // mode, so the observation stays valid for two seconds.
    const auto then = s_displayTimingObservedAt.load();
    if (!then || textInputMonotonicNanoseconds() - then > 2000000000) return 0;
    return s_observedDisplayRate.load();
}
int mkxp_getDisplayVSyncGrid(uint64_t *anchorTicks, uint64_t *periodTicks) {
    if (!anchorTicks || !periodTicks) return 0;
    const uint64_t anchor = s_vsyncAnchorTicks.load(std::memory_order_acquire);
    const uint64_t period = s_vsyncPeriodTicks.load(std::memory_order_relaxed);
    if (!anchor || !period) return 0;
    // Extrapolating the grid is exact while the link keeps its rate; after a
    // quarter of a second without a tick the caller free-runs instead.
    const uint64_t now = SDL_GetPerformanceCounter();
    if (now > anchor && now - anchor > SDL_GetPerformanceFrequency() / 4) return 0;
    *anchorTicks = anchor;
    *periodTicks = period;
    return 1;
}
void mkxp_recordRuntimeActivity(int kind, double milliseconds) {
    if (!mkxp_getFrameDiagnosticsEnabled() || !std::isfinite(milliseconds) || milliseconds < 0) return;
    std::lock_guard<std::mutex> lock(s_activityMutex);
    if (kind == 0) { s_resourceMilliseconds += milliseconds; ++s_resourceCount; }
    else if (kind == 1) { s_gcMilliseconds += milliseconds; ++s_gcCount; }
}
void mkxp_takeRuntimeActivity(double *resourceMS, unsigned int *resources,
                              double *gcMS, unsigned int *collections) {
    double cpuMS; unsigned int cpuSamples;
    mkxp_takeRuntimeActivityWithCPU(resourceMS, resources, gcMS, collections,
                                  &cpuMS, &cpuSamples);
}
void mkxp_recordRuntimeGCActivity(double milliseconds, double threadCPUMS) {
    if (!mkxp_getFrameDiagnosticsEnabled() || !std::isfinite(milliseconds) || milliseconds < 0) return;
    std::lock_guard<std::mutex> lock(s_activityMutex);
    s_gcMilliseconds += milliseconds; ++s_gcCount;
    if (std::isfinite(threadCPUMS) && threadCPUMS >= 0) {
        s_gcCPUMilliseconds += threadCPUMS; ++s_gcCPUSamples;
    }
}
void mkxp_takeRuntimeActivityWithCPU(double *resourceMS, unsigned int *resources,
    double *gcMS, unsigned int *collections, double *gcCPUMS, unsigned int *cpuSamples) {
    std::lock_guard<std::mutex> lock(s_activityMutex);
    *resourceMS = s_resourceMilliseconds; *resources = s_resourceCount;
    *gcMS = s_gcMilliseconds; *collections = s_gcCount;
    *gcCPUMS = s_gcCPUMilliseconds; *cpuSamples = s_gcCPUSamples;
    s_resourceMilliseconds = s_gcMilliseconds = 0;
    s_resourceCount = s_gcCount = 0;
    s_gcCPUMilliseconds = 0; s_gcCPUSamples = 0;
}

void mkxp_pushTextInput(const char *utf8) {
    if (!utf8 || !*utf8) return;

#if TARGET_OS_IPHONE
    if (textInputSignpostsEnabled()) {
        os_signpost_event_emit(textInputSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
                               "NativeTextInjectionCallback",
                               "utf8_bytes=%{public}llu",
                               static_cast<unsigned long long>(
                                   std::strlen(utf8)));
    }
#endif

    // SDL_TEXTINPUT.text is char[32] (31 bytes payload + NUL). Split
    // input on UTF-8 character boundaries (never mid-codepoint) and
    // emit one event per chunk. Continuation bytes have
    // (b & 0xC0) == 0x80, so we walk forward 31 bytes then back off
    // to the most recent leading byte.
    constexpr size_t kMaxChunk = 31;

    if (s_sdlWindowID.load(std::memory_order_relaxed) == 0) {
        SDL_Window *w = SDL_GetGrabbedWindow();
        if (w) {
            s_sdlWindowID.store(SDL_GetWindowID(w), std::memory_order_relaxed);
        } else {
            s_sdlWindowID.store(1, std::memory_order_relaxed);
        }
    }
    Uint32 winID = s_sdlWindowID.load(std::memory_order_relaxed);

    const char *p = utf8;
    size_t remaining = std::strlen(utf8);
    while (remaining > 0) {
        size_t chunk = remaining > kMaxChunk ? kMaxChunk : remaining;

        // If we're truncating mid-string, walk back to the last
        // leading byte so we don't split a multi-byte codepoint.
        if (chunk < remaining) {
            while (chunk > 0 && (((unsigned char)p[chunk]) & 0xC0) == 0x80)
                --chunk;
            if (chunk == 0) {
                // Pathological input (continuation bytes only); bail
                // out rather than infinite-loop.
                return;
            }
        }

        SDL_Event event{};
        event.type            = SDL_TEXTINPUT;
        event.text.timestamp  = SDL_GetTicks();
        event.text.windowID   = winID;
        std::memcpy(event.text.text, p, chunk);
        event.text.text[chunk] = '\0';
        SDL_PushEvent(&event);

        p         += chunk;
        remaining -= chunk;
    }
}

// Lifecycle callbacks

void mkxp_setEngineTerminatedCallback(mkxp_EngineTerminatedCallback cb, void *userdata) {
    s_engineTerminatedCb.set(cb, userdata);
}

void mkxp_setEngineTeardownCompletedCallback(
    mkxp_EngineTeardownCompletedCallback cb, void *userdata) {
    s_engineTeardownCompletedCb.set(cb, userdata);
}

void mkxp_setEngineTeardownProgressCallback(
    mkxp_EngineTeardownProgressCallback cb, void *userdata) {
    s_engineTeardownProgressCb.set(cb, userdata);
}

void mkxp_setSurfaceDetachmentRequestedCallback(
    mkxp_SurfaceDetachmentRequestedCallback cb, void *userdata) {
    s_surfaceDetachmentRequestedCb.set(cb, userdata);
}

void mkxp_setGameRectChangedCallback(mkxp_GameRectChangedCallback cb, void *userdata) {
    s_gameRectChangedCb.set(cb, userdata);
}

// Error message routing

void mkxp_setErrorMessage(const char *message) {
    {
        std::lock_guard<std::mutex> lock(s_errorMsgMutex);
        s_errorMessage = message ? message : "";
    }
    if (message && message[0]) {
        s_errorMsgCb.fire(message);
    }
}

#if TARGET_OS_IPHONE
// The host draws its notices on the main thread. SDL starts up there too, and
// an error at that moment must keep the run loop turning while it waits, or
// the notice it waits for never appears.
static void waitForDismissal(std::mutex &mutex, std::condition_variable &changed,
                             const std::atomic<bool> &dismissed) {
    if (pthread_main_np()) {
        while (!dismissed.load(std::memory_order_acquire))
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
        return;
    }
    // The player may put the app aside with the notice open. The game thread
    // is the only one that can answer that pause, so it keeps answering.
    std::unique_lock<std::mutex> lock(mutex);
    while (!changed.wait_for(lock, std::chrono::milliseconds(16), [&dismissed] {
        return dismissed.load(std::memory_order_acquire);
    })) {
        lock.unlock();
        mkxp_servicePresentationDrain();
        mkxp_checkPause();
        lock.lock();
    }
}

void mkxp_presentErrorAndWait(const char *message) {
    if (!message || !message[0])
        return;

    {
        std::lock_guard<std::mutex> lock(s_errorDismissMutex);
        s_errorDismissed.store(false, std::memory_order_release);
        s_errorAwaitingDismiss.store(true, std::memory_order_release);
    }
    mkxp_setErrorMessage(message);

    waitForDismissal(s_errorDismissMutex, s_errorDismissCV, s_errorDismissed);
    s_errorAwaitingDismiss.store(false, std::memory_order_release);
}

void mkxp_signalErrorDismissed(void) {
    {
        // Use the waiter's mutex: an atomic predicate alone can lose a CV wake.
        std::lock_guard<std::mutex> lock(s_errorDismissMutex);
        {
            std::lock_guard<std::mutex> messageLock(s_errorMsgMutex);
            // Acknowledged diagnostics remain in the log, never replay into a
            // later callback registration or another game session.
            s_errorMessage.clear();
        }
        if (!s_errorAwaitingDismiss.load(std::memory_order_acquire))
            return;
        s_errorDismissed.store(true, std::memory_order_release);
    }
    s_errorDismissCV.notify_all();
}

void mkxp_presentInfoAndWait(const char *message) {
    if (!message || !message[0])
        return;

    // No host listener registered: fall back to the error channel
    // so the message is never silently swallowed.
    if (!s_infoMsgCb.isSet()) {
        mkxp_presentErrorAndWait(message);
        return;
    }

    s_infoDismissed.store(false, std::memory_order_release);
    s_infoAwaitingDismiss.store(true, std::memory_order_release);
    s_infoMsgCb.fire(message);

    waitForDismissal(s_infoDismissMutex, s_infoDismissCV, s_infoDismissed);
    s_infoAwaitingDismiss.store(false, std::memory_order_release);
}

void mkxp_signalInfoDismissed(void) {
    if (!s_infoAwaitingDismiss.load(std::memory_order_acquire))
        return;
    s_infoDismissed.store(true, std::memory_order_release);
    s_infoDismissCV.notify_all();
}
#else
void mkxp_presentErrorAndWait(const char *message) {
    mkxp_setErrorMessage(message);
}

void mkxp_signalErrorDismissed(void) {}

void mkxp_presentInfoAndWait(const char *message) {
    if (message && message[0])
        s_infoMsgCb.fire(message);
}

void mkxp_signalInfoDismissed(void) {}
#endif

void mkxp_setInfoMessageCallback(mkxp_InfoMessageCallback cb, void *userdata) {
    s_infoMsgCb.set(cb, userdata);
}

// Network consent

static void resetNetworkConsent() {
    {
        std::lock_guard<std::mutex> lock(s_networkConsentMutex);
        s_networkConsent.store(kNetworkConsentUndecided, std::memory_order_release);
        s_networkConsentGeneration.fetch_add(1, std::memory_order_acq_rel);
    }
    // A question still on screen belongs to the old session: release it.
    s_networkConsentCV.notify_all();
}

void mkxp_setNetworkConsentCallback(mkxp_NetworkConsentCallback cb, void *userdata) {
    s_networkConsentCb.set(cb, userdata);
}

void mkxp_answerNetworkConsent(int allowed) {
    {
        std::lock_guard<std::mutex> lock(s_networkConsentMutex);
        if (!s_networkConsentAwaitingAnswer.load(std::memory_order_acquire))
            return;
        s_networkConsent.store(allowed ? kNetworkConsentAllowed : kNetworkConsentDenied,
                               std::memory_order_release);
    }
    s_networkConsentCV.notify_all();
}

bool mkxp_requestNetworkConsent(const char *destination) {
    const int decided = s_networkConsent.load(std::memory_order_acquire);
    if (decided != kNetworkConsentUndecided)
        return decided == kNetworkConsentAllowed;

    // Several game threads may connect at once; the player is asked once.
    std::lock_guard<std::mutex> request(s_networkConsentRequestMutex);
    std::unique_lock<std::mutex> lock(s_networkConsentMutex);
    if (s_networkConsent.load(std::memory_order_acquire) != kNetworkConsentUndecided)
        return s_networkConsent.load(std::memory_order_acquire) == kNetworkConsentAllowed;
    if (!s_networkConsentCb.isSet() || mkxp_isTerminateRequested())
        return false;

    const uint64_t generation =
        s_networkConsentGeneration.load(std::memory_order_acquire);
    s_networkConsentAwaitingAnswer.store(true, std::memory_order_release);
    lock.unlock();
    // The host may answer synchronously from inside the callback.
    s_networkConsentCb.fire(destination && destination[0] ? destination : "");
    lock.lock();
    // Polls termination: closing the game must never wait for an answer.
    while (s_networkConsent.load(std::memory_order_acquire) == kNetworkConsentUndecided &&
           s_networkConsentGeneration.load(std::memory_order_acquire) == generation &&
           !mkxp_isTerminateRequested()) {
        s_networkConsentCV.wait_for(lock, std::chrono::milliseconds(50));
    }
    s_networkConsentAwaitingAnswer.store(false, std::memory_order_release);
    if (s_networkConsentGeneration.load(std::memory_order_acquire) != generation)
        return false;
    return s_networkConsent.load(std::memory_order_acquire) == kNetworkConsentAllowed;
}

double mkxp_getSecondsSinceLastFrame(void) {
    const int64_t last = s_lastFrameNanoseconds.load(std::memory_order_acquire);
    if (last == 0)
        return 0;
    return static_cast<double>(steadyNanoseconds() - last) / 1e9;
}

int mkxp_isWaitingForNetwork(void) {
    return mkxp_net::waitingForServer() ? 1 : 0;
}

void mkxp_cancelNetworkWaits(void) {
    mkxp_net::cancelServerWaits();
}

void mkxp_reportFatalError(const char *message) {
    const char *detail =
        (message && message[0]) ? message : "An unexpected error occurred.";
    if (mkxp_isTerminateRequested()) {
        /*
         * Once the host has requested an orderly exit there is no player
         * left to recover the session. Preserve late teardown diagnostics in
         * Xcode, but do not turn them into a blocking alert over the library.
         * Errors raised before the exit request still follow the normal fatal
         * presentation path below.
         */
        mkxp_debugLog("INFO", "app_bridge.cpp", detail);
        return;
    }
    mkxp_debugLog("FATAL", "app_bridge.cpp", detail);
#if TARGET_OS_IPHONE
    mkxp_presentErrorAndWait(detail);
#else
    mkxp_setErrorMessage(detail);
#endif
    mkxp_requestTerminate();
}

void mkxp_setErrorMessageCallback(mkxp_ErrorMessageCallback cb, void *userdata) {
    s_errorMsgCb.set(cb, userdata);
    std::string pending;
    {
        std::lock_guard<std::mutex> lock(s_errorMsgMutex);
        pending = s_errorMessage;
    }
    if (!pending.empty()) {
        s_errorMsgCb.fire(pending.c_str());
    }
}

// Pause / Resume

bool mkxp_pointerIngressCanOpen(void) {
    const LifecycleRequestSnapshot lifecycle = lifecycleRequestSnapshot();
    return !s_pointerIngressLifecycleClosed.load(std::memory_order_acquire) &&
        lifecycle.shouldRun &&
        !s_presentationSuspendRequested.load(std::memory_order_acquire) &&
        !s_presentationSuspended.load(std::memory_order_acquire) &&
        !s_terminateRequested.load(std::memory_order_acquire) &&
        !s_engineTerminated.load(std::memory_order_acquire);
}

void mkxp_requestPause(void) {
    s_pointerIngressLifecycleClosed.store(true, std::memory_order_release);
    EventThread::closePointerIngressForSurfaceMutation();
    mkxp_setRuntimeTimeScaleMillis(1000);
    publishLifecycleRequest(false);
    s_pauseCV.notify_all();
}

void mkxp_requestResume(void) {
    mkxp_cancelPausedFrameCapture();
    publishLifecycleRequest(true);
    // Arm the one-shot frame-rendered signal so the UI knows when the
    // first post-resume frame has been swapped to the screen.
    s_needsFrameRenderedSignal.store(true, std::memory_order_release);
    s_pauseCV.notify_all();
}

void mkxp_requestAudioRecovery(void) {
    s_audioRecoveryRequestedGeneration.fetch_add(
        1, std::memory_order_acq_rel);
    s_pauseCV.notify_all();
}

static uint64_t requestPresentationDrain() {
    std::lock_guard<std::mutex> lock(s_presentationDrainMutex);
    return ++s_presentationDrainRequested;
}

static bool waitForPresentationDrain(uint64_t generation) {
    std::unique_lock<std::mutex> lock(s_presentationDrainMutex);
    return s_presentationDrainCV.wait_for(
        lock,
        kPresentationDrainDeadline,
        [generation] {
            return s_presentationDrainCompleted >= generation;
        });
}

static uint64_t ensurePresentationSuspendDrainRequested() {
    s_presentationSuspendRequested.store(true, std::memory_order_release);
    std::lock_guard<std::mutex> lock(s_presentationDrainMutex);
    if (s_presentationSuspendDrainGeneration == 0) {
        s_presentationSuspendDrainGeneration =
            ++s_presentationDrainRequested;
    }
    return s_presentationSuspendDrainGeneration;
}

enum PresentationDrainWaitResult {
    PRESENTATION_DRAIN_WAIT_FAILED = -1,
    PRESENTATION_DRAIN_WAIT_SUPERSEDED = 0,
    PRESENTATION_DRAIN_WAIT_COMPLETED = 1
};

static PresentationDrainWaitResult waitForPresentationDrain(
    uint64_t generation,
    uint64_t desiredStateToken
) {
    std::unique_lock<std::mutex> lock(s_presentationDrainMutex);
    const bool signalled = s_presentationDrainCV.wait_for(
        lock,
        kPresentationDrainDeadline,
        [generation, desiredStateToken] {
            return s_presentationDrainCompleted >= generation ||
                !s_presentationDesiredState.isCurrent(desiredStateToken);
        });
    if (!s_presentationDesiredState.isCurrent(desiredStateToken))
        return PRESENTATION_DRAIN_WAIT_SUPERSEDED;
    if (!signalled || s_presentationDrainCompleted < generation)
        return PRESENTATION_DRAIN_WAIT_FAILED;
    return PRESENTATION_DRAIN_WAIT_COMPLETED;
}

uint64_t mkxp_requestPresentationState(bool suspended) {
    uint64_t desiredStateToken = 0;
    uint64_t drainGeneration = 0;
    {
        /*
         * This is the only mutex touched by MainActor. It protects a handful
         * of atomic stores and the drain counter; it is never held while a
         * worker waits for the presentation mutex or for GPU quiescence.
         */
        std::lock_guard<std::mutex> desired(
            s_presentationDesiredStateMutex);
        desiredStateToken = s_presentationDesiredState.request(suspended);
        if (suspended) {
            s_pointerIngressLifecycleClosed.store(
                true, std::memory_order_release);
            drainGeneration = ensurePresentationSuspendDrainRequested();
        }
    }
    if (suspended)
        EventThread::closePointerIngressForSurfaceMutation();
    // Wake a close worker immediately when a newer open/close supersedes its
    // bounded drain. The same notification is harmless for a fresh close.
    s_presentationDrainCV.notify_all();
#if TARGET_OS_IPHONE
    if (suspended) {
        os_signpost_event_emit(
            lifecycleSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
            "GateAdmissionClosed",
            "stateToken=%{public}llu drainGeneration=%{public}llu",
            static_cast<unsigned long long>(desiredStateToken),
            static_cast<unsigned long long>(drainGeneration));
    }
#else
    (void)drainGeneration;
#endif
    return desiredStateToken;
}

int mkxp_applyPresentationState(uint64_t desiredStateToken) {
    if (desiredStateToken == 0)
        return MKXP_PRESENTATION_APPLY_FAILED;
    const bool suspended =
        RPGMRPresentationState::Ledger::isClosed(desiredStateToken);
    std::lock_guard<std::mutex> control(s_presentationControlMutex);
    if (!s_presentationDesiredState.isCurrent(desiredStateToken))
        return MKXP_PRESENTATION_APPLY_SUPERSEDED;

    if (!suspended) {
        /*
         * Do not hold s_presentationDesiredStateMutex while waiting here.
         * UIKit can publish a newer close immediately; after the gate is
         * acquired, the short desired-state lock makes revalidation and the
         * state commit atomic against that publication.
         */
        std::lock_guard<std::recursive_timed_mutex> presentation(
            s_presentationMutex);
        {
            std::lock_guard<std::mutex> desired(
                s_presentationDesiredStateMutex);
            if (!s_presentationDesiredState.isCurrent(desiredStateToken))
                return MKXP_PRESENTATION_APPLY_SUPERSEDED;
            s_presentationSuspended.store(false, std::memory_order_release);
            s_presentationSuspendRequested.store(
                false, std::memory_order_release);
            mkxp_cancelPausedFrameCapture();
            {
                std::lock_guard<std::mutex> drain(
                    s_presentationDrainMutex);
                s_presentationSuspendDrainGeneration = 0;
            }
            s_pointerIngressLifecycleClosed.store(
                false, std::memory_order_release);
            if (!mkxp_pointerIngressCanOpen()) {
                s_pointerIngressLifecycleClosed.store(
                    true, std::memory_order_release);
                s_presentationSuspendRequested.store(
                    true, std::memory_order_release);
                s_presentationSuspended.store(
                    true, std::memory_order_release);
                return MKXP_PRESENTATION_APPLY_FAILED;
            }
        }
#if TARGET_OS_IPHONE
        os_signpost_event_emit(
            lifecycleSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
            "GateOpened",
            "stateToken=%{public}llu",
            static_cast<unsigned long long>(desiredStateToken));
#endif
        const uint64_t appliedGeneration =
            s_graphicsMetricsAppliedGeneration.load(
                std::memory_order_acquire);
        if (appliedGeneration > 0)
            EventThread::openPointerIngressForAppliedSurface(
                appliedGeneration);
        return MKXP_PRESENTATION_APPLY_APPLIED;
    }

    uint64_t drainGeneration = 0;
    {
        std::lock_guard<std::mutex> desired(
            s_presentationDesiredStateMutex);
        if (!s_presentationDesiredState.isCurrent(desiredStateToken))
            return MKXP_PRESENTATION_APPLY_SUPERSEDED;
        if (s_presentationSuspended.load(std::memory_order_acquire))
            return MKXP_PRESENTATION_APPLY_APPLIED;
        // Reuse the generation installed synchronously by the matching
        // request. RGSS may already have serviced it before this worker runs.
        drainGeneration = ensurePresentationSuspendDrainRequested();
    }
    const PresentationDrainWaitResult drainResult =
        waitForPresentationDrain(
            drainGeneration,
            desiredStateToken);
    if (drainResult == PRESENTATION_DRAIN_WAIT_SUPERSEDED)
        return MKXP_PRESENTATION_APPLY_SUPERSEDED;
    if (drainResult != PRESENTATION_DRAIN_WAIT_COMPLETED) {
        // A game busy in a long script is late, not broken. The request already
        // rejects every new frame, and the game drains before it acknowledges
        // the pause, so the host can still come back from here.
        mkxp_debugLog("WARN", "app_bridge.cpp",
                      "The game has not reached a safe point yet; drawing stays closed");
        return MKXP_PRESENTATION_APPLY_APPLIED;
    }

    {
        std::lock_guard<std::recursive_timed_mutex> presentation(
            s_presentationMutex);
        std::lock_guard<std::mutex> desired(
            s_presentationDesiredStateMutex);
        if (!s_presentationDesiredState.isCurrent(desiredStateToken))
            return MKXP_PRESENTATION_APPLY_SUPERSEDED;
        s_presentationSuspended.store(true, std::memory_order_release);
    }
#if TARGET_OS_IPHONE
    os_signpost_event_emit(
        lifecycleSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
        "GateClosed",
        "stateToken=%{public}llu drainGeneration=%{public}llu",
        static_cast<unsigned long long>(desiredStateToken),
        static_cast<unsigned long long>(drainGeneration));
#endif
    return MKXP_PRESENTATION_APPLY_APPLIED;
}

bool mkxp_isPresentationSuspended(void) {
    if (s_presentationSuspendRequested.load(std::memory_order_acquire))
        return true;
    return s_presentationSuspended.load(std::memory_order_acquire);
}

bool mkxp_beginPresentation(void) {
    // Resource finalizers never grant permission to submit another frame.
    if (s_resourceDisposalDepth != 0)
        return false;
    // A close request rejects only a new frame. Helpers inside the frame that
    // already owns the recursive gate must be allowed to finish; rejecting a
    // nested acquisition would strand the outer owner while UIKit waits for
    // that same mutex to drain.
    if (s_presentationDepth == 0 &&
        (s_presentationSuspendRequested.load(std::memory_order_acquire) ||
         s_surfaceMutationRequested.load(std::memory_order_acquire)))
        return false;
    s_presentationMutex.lock();
    if (s_presentationDepth == 0 &&
        (s_presentationSuspended.load(std::memory_order_acquire) ||
         s_presentationSuspendRequested.load(std::memory_order_acquire) ||
         s_surfaceMutationRequested.load(std::memory_order_acquire))) {
        s_presentationMutex.unlock();
        return false;
    }
    ++s_presentationDepth;
    return true;
}

void mkxp_beginRendererSetup(void) {
    s_presentationMutex.lock();
    ++s_presentationDepth;
}

void mkxp_endPresentation(void) {
    if (s_presentationDepth == 0)
        return;
    --s_presentationDepth;
    s_presentationMutex.unlock();
}

bool mkxp_isPresentationOperationActiveOnCurrentThread(void) {
    return s_presentationDepth != 0 || s_resourceDisposalDepth != 0;
}

bool mkxp_beginSurfaceMutation(void) {
    // A host resize must not race eglSwapBuffers/nextDrawable. Block new RGSS
    // producers, ask the GL owner to finish outstanding work, then acquire the
    // same mutex for the complete CAMetalLayer+metrics transaction.
    const uint64_t pointerIngressRestoreToken =
        EventThread::closePointerIngressForSurfaceMutation();
    const auto restorePreviousPointerIngress =
        [pointerIngressRestoreToken] {
        const uint64_t appliedGeneration =
            s_graphicsMetricsAppliedGeneration.load(
                std::memory_order_acquire);
        EventThread::restorePointerIngressForAppliedSurface(
            appliedGeneration,
            pointerIngressRestoreToken);
    };
    if (s_presentationSuspendRequested.load(std::memory_order_acquire) ||
        s_presentationSuspended.load(std::memory_order_acquire)) {
        restorePreviousPointerIngress();
        return false;
    }

    s_surfaceMutationRequested.store(true, std::memory_order_release);
    const uint64_t generation = requestPresentationDrain();
    if (!waitForPresentationDrain(generation)) {
        s_surfaceMutationRequested.store(false, std::memory_order_release);
        restorePreviousPointerIngress();
        return false;
    }
    // The completed drain released this mutex while
    // s_surfaceMutationRequested still rejects every new producer. A
    // non-blocking acquisition must therefore succeed unless teardown or a
    // competing lifecycle close won the race; UIKit retries that case instead
    // of spending a second deadline on MainActor.
    if (!s_presentationMutex.try_lock()) {
        s_surfaceMutationRequested.store(false, std::memory_order_release);
        restorePreviousPointerIngress();
        return false;
    }
    if (s_presentationSuspendRequested.load(std::memory_order_acquire) ||
        s_presentationSuspended.load(std::memory_order_acquire)) {
        s_presentationMutex.unlock();
        s_surfaceMutationRequested.store(false, std::memory_order_release);
        restorePreviousPointerIngress();
        return false;
    }
    return true;
}

void mkxp_endSurfaceMutation(void) {
    s_surfaceMutationRequested.store(false, std::memory_order_release);
    s_presentationMutex.unlock();
}

void mkxp_servicePresentationDrain(void) {
    // A nested GFX_LOCK is not a safe boundary: the outer Ruby-facing
    // operation may still submit commands after the nested helper returns.
    // Its matching outer unlock is followed by the next admission checkpoint.
    if (s_presentationDepth != 0 || s_resourceDisposalDepth != 0)
        return;

    uint64_t generation = 0;
    {
        std::lock_guard<std::mutex> lock(s_presentationDrainMutex);
        if (s_presentationDrainCompleted >= s_presentationDrainRequested)
            return;
        generation = s_presentationDrainRequested;
    }

    // This function is called only by the RGSS owner at explicit safe points.
    // Taking the recursive gate proves all previously admitted CPU-side GL
    // producers have returned before glFinish drains ANGLE/Metal.
    {
        std::lock_guard<std::recursive_timed_mutex> gate(
            s_presentationMutex);
        // The host's own pause menu asks for the frame it is about to cover.
        // Reading it back inside this drain keeps the acknowledgement honest:
        // the GPU is still quiescent once UIKit is woken below.
        capturePausedFrameIfRequested();
#if TARGET_OS_IPHONE
        glFinish();
#endif
    }

    // Release the presentation mutex before waking UIKit. At this point new
    // producers are still rejected by the close/resize request flag, so the
    // host can acquire the same mutex immediately without spending a second
    // 80 ms wait behind the drain owner.
    {
        std::lock_guard<std::mutex> lock(s_presentationDrainMutex);
        if (generation > s_presentationDrainCompleted)
            s_presentationDrainCompleted = generation;
    }
    mkxp_reportGPUQuiesced();
    s_presentationDrainCV.notify_all();
}

void mkxp_reportGPUQuiesced(void) {
#if TARGET_OS_IPHONE
    os_signpost_event_emit(
        lifecycleSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
        "GPUQuiesced");
#endif
}

void mkxp_reportGraphicsMetricsApplied(uint64_t generation) {
    uint64_t observed = s_graphicsMetricsAppliedGeneration.load(
        std::memory_order_relaxed);
    while (generation > observed &&
           !s_graphicsMetricsAppliedGeneration.compare_exchange_weak(
               observed, generation,
               std::memory_order_release,
               std::memory_order_relaxed)) {
    }
    /*
     * Publish the exact Graphics ACK before opening pointer ingress. A failed
     * host mutation can then restore only the same/newer applied generation;
     * it can never observe P=G2 while the public ACK still says A=G1.
     */
    EventThread::openPointerIngressForAppliedSurface(generation);
#if TARGET_OS_IPHONE
    os_signpost_event_emit(
        lifecycleSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
        "GraphicsMetricsApplied",
        "generation=%{public}llu",
        static_cast<unsigned long long>(generation));
#else
    (void)generation;
#endif
}

uint64_t mkxp_getGraphicsMetricsAppliedGeneration(void) {
    return s_graphicsMetricsAppliedGeneration.load(std::memory_order_acquire);
}

void mkxp_beginResourceDisposal(void) {
    // Ruby GC may destroy live RGSS objects after the host seals admission.
    // Serialize resource deletion with UIKit without reopening that admission
    // or holding this mutex across Ruby at_exit handlers and thread joins.
    s_presentationMutex.lock();
    ++s_resourceDisposalDepth;
}

void mkxp_endResourceDisposal(void) {
    if (s_resourceDisposalDepth == 0)
        return;
    --s_resourceDisposalDepth;
    s_presentationMutex.unlock();
}

void mkxp_beginRendererTeardown(void) {
    (void)mkxp_requestPresentationState(true);
    s_presentationMutex.lock();
    s_presentationSuspended.store(true, std::memory_order_release);
    ++s_presentationDepth;
}

void mkxp_endRendererTeardown(void) {
    if (s_presentationDepth > 0)
        --s_presentationDepth;
    s_presentationMutex.unlock();
}

void mkxp_checkPause(void) {
    std::unique_lock<std::mutex> lock(s_pauseMutex);
    uint64_t recoveryAttemptGeneration = 0;
    unsigned int recoveryAttempts = 0;
    std::chrono::steady_clock::time_point recoveryStartedAt;
    for (;;) {
        if (s_terminateRequested.load(std::memory_order_acquire)) {
            s_paused.store(false, std::memory_order_release);
            return;
        }

        const LifecycleRequestSnapshot request =
            lifecycleRequestSnapshot();
        if (request.shouldRun) {
            if (!s_paused.load(std::memory_order_acquire)) {
                lock.unlock();
                if (acknowledgeLifecycleRequest(request))
                    return;
                lock.lock();
                continue;
            }

            const uint64_t recoveryGeneration =
                s_audioRecoveryRequestedGeneration.load(
                    std::memory_order_acquire);
            const bool recoveryPending =
                recoveryGeneration >
                s_audioRecoveryCompletedGeneration.load(
                    std::memory_order_acquire);
            if (recoveryPending &&
                s_audioRecoveryFailedGeneration.load(
                    std::memory_order_acquire) == recoveryGeneration) {
                // The bounded recovery budget was exhausted. Remain physically
                // paused without spinning until a newer media-services reset,
                // lifecycle request or teardown explicitly changes the state.
                s_pauseCV.wait(lock, [request, recoveryGeneration] {
                    return s_terminateRequested.load(
                               std::memory_order_acquire) ||
                           s_lifecycleDesiredState.load(
                               std::memory_order_acquire) != request.encoded ||
                           s_audioRecoveryRequestedGeneration.load(
                               std::memory_order_acquire) != recoveryGeneration;
                });
                continue;
            }
            if (recoveryPending &&
                recoveryAttemptGeneration != recoveryGeneration) {
                recoveryAttemptGeneration = recoveryGeneration;
                recoveryAttempts = 0;
                recoveryStartedAt = std::chrono::steady_clock::now();
            }

            // Never hold the lifecycle wait mutex while OpenAL or stream locks
            // are in flight. UIKit can publish a newer generation immediately;
            // Audio checks that exact generation before every alSourcePlay.
            lock.unlock();
            bool sourcesResumed = true;
            uint64_t resumeRequest = request.encoded;
            bool terminalRecoveryFailure = false;
            std::string recoveryFailureReason;
            if (SharedState::instance) {
                Audio &audio = SharedState::instance->audio();
                bool deviceReady = true;
                AudioRecoveryGuardRequest recoveryRequest = {
                    request.encoded, recoveryGeneration
                };
                if (recoveryPending) {
                    ++recoveryAttempts;
                    const Audio::MediaServicesRecoveryResult result =
                        audio.recoverAfterMediaServicesReset(
                            lifecycleAudioRecoveryAllowed,
                            &recoveryRequest,
                            recoveryFailureReason);
                    deviceReady =
                        result ==
                        Audio::MediaServicesRecoveryResult::Succeeded;
                    terminalRecoveryFailure =
                        result ==
                        Audio::MediaServicesRecoveryResult::TerminalFailure;
                }
                if (deviceReady)
                    deviceReady = audio.resumeDevice();
                if (!deviceReady && recoveryPending &&
                    recoveryFailureReason.empty())
                    recoveryFailureReason =
                        "OpenAL device resume verification failed";
                if (deviceReady) {
                    if (recoveryPending)
                        sourcesResumed = audio.resumeSources(
                            lifecycleAudioRecoveryAllowed,
                            &recoveryRequest);
                    else
                        sourcesResumed = audio.resumeSources(
                            lifecycleAudioResumeAllowed,
                            &resumeRequest);
                } else {
                    sourcesResumed = false;
                }

                if (recoveryPending && sourcesResumed) {
                    // Committing the generation is the last step: reopen,
                    // device resume, every source play and the combined
                    // lifecycle/recovery guard have all succeeded.
                    if (lifecycleAudioRecoveryAllowed(&recoveryRequest)) {
                        s_audioRecoveryCompletedGeneration.store(
                            recoveryGeneration,
                            std::memory_order_release);
                    } else {
                        sourcesResumed = false;
                    }
                } else if (recoveryPending && !sourcesResumed &&
                           recoveryFailureReason.empty() &&
                           lifecycleAudioRecoveryAllowed(&recoveryRequest)) {
                    recoveryFailureReason =
                        "OpenAL source resume verification failed";
                }
                if (!sourcesResumed)
                    audio.pauseDevice();
            } else if (recoveryPending) {
                sourcesResumed = false;
                terminalRecoveryFailure = true;
                recoveryFailureReason =
                    "native audio state is unavailable";
            }
            lock.lock();

            // A guarded failure has already rolled every partially restarted
            // source back to AL_PAUSED and retained the capture set.
            if (!sourcesResumed) {
                const bool recoveryStillCurrent =
                    recoveryPending &&
                    lifecycleRequestStillCurrent(request.encoded) &&
                    s_audioRecoveryRequestedGeneration.load(
                        std::memory_order_acquire) == recoveryGeneration;
                const std::chrono::milliseconds recoveryElapsed =
                    recoveryPending
                        ? std::chrono::duration_cast<
                              std::chrono::milliseconds>(
                              std::chrono::steady_clock::now() -
                              recoveryStartedAt)
                        : std::chrono::milliseconds(0);
                const bool retryBudgetExhausted =
                    recoveryStillCurrent &&
                    (terminalRecoveryFailure ||
                     recoveryAttempts >= kAudioRecoveryRetryLimit ||
                     recoveryElapsed >= kAudioRecoveryTimeout);
                if (retryBudgetExhausted) {
                    lock.unlock();
                    reportAudioRecoveryFailure(
                        recoveryGeneration,
                        recoveryAttempts,
                        recoveryElapsed,
                        recoveryFailureReason);
                    lock.lock();
                    continue;
                }

                // Media-services recovery is intentionally fail-closed. Keep
                // the frame gate shut and the paused-source capture intact,
                // but avoid a hot retry loop if the backend is still rebuilding.
                s_pauseCV.wait_for(
                    lock, kAudioRecoveryRetryDelay,
                    [request, recoveryGeneration] {
                        return s_terminateRequested.load(
                                   std::memory_order_acquire) ||
                               s_lifecycleDesiredState.load(
                                   std::memory_order_acquire) !=
                                   request.encoded ||
                               s_audioRecoveryRequestedGeneration.load(
                                   std::memory_order_acquire) !=
                                   recoveryGeneration;
                    });
                continue;
            }

            s_paused.store(false, std::memory_order_release);
            if (!lifecycleRequestStillCurrent(request.encoded))
                continue;
            lock.unlock();
            if (acknowledgeLifecycleRequest(request))
                return;
            lock.lock();
            continue;
        }

        if (!s_paused.load(std::memory_order_acquire)) {
            // A foreground request remains lock-free while the RGSS owner
            // snapshots sources and suspends the OpenAL device.
            lock.unlock();
            if (SharedState::instance) {
                SharedState::instance->audio().pauseSources();
                SharedState::instance->audio().pauseDevice();
            }
            lock.lock();
            s_paused.store(true, std::memory_order_release);
            continue;
        }

        lock.unlock();
        if (!acknowledgeLifecycleRequest(request)) {
            lock.lock();
            continue;
        }
        lock.lock();
        s_pauseCV.wait(lock, [request] {
            return s_lifecycleDesiredState.load(
                       std::memory_order_acquire) != request.encoded ||
                   s_terminateRequested.load(std::memory_order_acquire);
        });
    }
}

bool mkxp_isPauseRequested(void) {
    return !lifecycleRequestSnapshot().shouldRun;
}

bool mkxp_isPaused(void) {
    return s_paused.load(std::memory_order_acquire);
}

static void clearSnapshotLocked() {
    s_snapshotData.clear();
    s_snapshotData.shrink_to_fit();
    s_snapshotWidth = 0;
    s_snapshotHeight = 0;
}

void mkxp_setSnapshot(const unsigned char *data, int width, int height) {
    std::lock_guard<std::mutex> lock(s_snapshotMutex);
    if (!data || width <= 0 || height <= 0 ||
        width > MKXP_SNAPSHOT_MAX_DIMENSION ||
        height > MKXP_SNAPSHOT_MAX_DIMENSION) {
        clearSnapshotLocked();
        return;
    }
    size_t size = (size_t)width * height * 4;
    s_snapshotData.assign(data, data + size);
    s_snapshotWidth = width;
    s_snapshotHeight = height;
}

bool mkxp_copySnapshotRGBA(unsigned char *dest, int destSize, int *width, int *height) {
    std::lock_guard<std::mutex> lock(s_snapshotMutex);
    if (!dest || s_snapshotData.empty()) return false;
    int size = (int)s_snapshotData.size();
    if (destSize < size) return false;
    memcpy(dest, s_snapshotData.data(), size);
    if (width) *width = s_snapshotWidth;
    if (height) *height = s_snapshotHeight;
    return true;
}

bool mkxp_getSnapshotSize(int *width, int *height) {
    std::lock_guard<std::mutex> lock(s_snapshotMutex);
    if (s_snapshotData.empty()) return false;
    if (width) *width = s_snapshotWidth;
    if (height) *height = s_snapshotHeight;
    return true;
}

void mkxp_requestPausedFrameCapture(void) {
    {
        std::lock_guard<std::mutex> lock(s_snapshotMutex);
        clearSnapshotLocked();
    }
    s_pausedFrameCaptureRequested.store(true, std::memory_order_release);
}

void mkxp_cancelPausedFrameCapture(void) {
    s_pausedFrameCaptureRequested.store(false, std::memory_order_release);
}

bool mkxp_isPausedFrameCaptureRequested(void) {
    return s_pausedFrameCaptureRequested.load(std::memory_order_acquire);
}

void mkxp_setPausedFrameCaptureHandler(
    mkxp_PausedFrameCaptureHandler handler) {
    s_pausedFrameCaptureHandler.store(handler, std::memory_order_release);
}

// RGSS-thread half of the paused-frame capture. Only a close consumes the
// request: a resize drain keeps it for the pause that follows.
static void capturePausedFrameIfRequested() {
    if (!s_presentationSuspendRequested.load(std::memory_order_acquire))
        return;
    if (!s_pausedFrameCaptureRequested.exchange(
            false, std::memory_order_acq_rel))
        return;
    const mkxp_PausedFrameCaptureHandler handler =
        s_pausedFrameCaptureHandler.load(std::memory_order_acquire);
    if (handler)
        handler();
}

void mkxp_setPausedCallback(mkxp_PausedCallback cb, void *userdata) {
    s_pausedCb.set(cb, userdata);
}

void mkxp_setResumedCallback(mkxp_ResumedCallback cb, void *userdata) {
    s_resumedCb.set(cb, userdata);
}

void mkxp_setAudioRecoveryFailedCallback(
    mkxp_AudioRecoveryFailedCallback cb,
    void *userdata) {
    s_audioRecoveryFailedCb.set(cb, userdata);
}

void mkxp_setFrameRenderedCallback(mkxp_FrameRenderedCallback cb, void *userdata) {
    s_frameRenderedCb.set(cb, userdata);
}

void mkxp_signalFrameRendered(void) {
    s_lastFrameNanoseconds.store(steadyNanoseconds(), std::memory_order_release);
#if TARGET_OS_IPHONE
    if (s_textInputAwaitingReflectedFrame.exchange(
            false, std::memory_order_acq_rel) &&
        textInputSignpostsEnabled()) {
        const uint64_t consumed =
            s_textInputConsumedNanoseconds.exchange(0, std::memory_order_acq_rel);
        const uint64_t latencyMicroseconds = consumed > 0
            ? (textInputMonotonicNanoseconds() - consumed) / 1000
            : 0;
        os_signpost_event_emit(textInputSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
                               "TextInputFirstReflectedFrame",
                               "latency_us=%{public}llu",
                               static_cast<unsigned long long>(
                                   latencyMicroseconds));
    }
#endif
    if (s_needsFrameRenderedSignal.exchange(false, std::memory_order_acq_rel)) {
#if TARGET_OS_IPHONE
        os_signpost_event_emit(
            lifecycleSignpostLog(), OS_SIGNPOST_ID_EXCLUSIVE,
            "FirstFrame");
#endif
        s_frameRenderedCb.fire();
    }
}

// Per-game settings

void mkxp_applySessionConfig(const MKXPSessionConfig *config) {
    if (!config) return;
    RPGMRRuntimeSessionOptions options;
    options.certifiedProfile = config->certifiedProfileIdentifier
        ? config->certifiedProfileIdentifier : "";
    options.audioEffectResampler = config->audioEffectResampler
        ? config->audioEffectResampler : "default";
    options.certifiedOffline = config->networkPolicy == MKXP_NETWORK_CERTIFIED_OFFLINE;
    options.gameOnline = config->networkPolicy == MKXP_NETWORK_GAME_ONLINE;
    options.audioOutputLimiter = config->audioOutputLimiterEnabled;
    options.audioDiagnostics = config->audioDiagnosticsEnabled;
    {
        std::lock_guard<std::mutex> lock(s_runtimeOptionsMutex);
        s_runtimeOptions = std::move(options);
    }
    if (config->managedConfigDir)
        mkxp_setManagedConfigDir(config->managedConfigDir);
    if (config->userDataDirectory)
        mkxp_setUserDataDirectory(config->userDataDirectory);
    mkxp_setGameContentFingerprint(config->gameContentFingerprint);
    mkxp_setActiveRubyVersion(config->rubyVersion);
    mkxp_setSyntaxTransformMode(config->syntaxTransformMode);
    mkxp_setFixedFramerate(config->fixedFramerate);
    mkxp_applyPerGameSettings(config->verticalAlignment, config->postloadEnabled);
    mkxp_setUseInGameKeyboard(config->useInGameKeyboard);
    {
        std::lock_guard<std::mutex> lock(s_compatibilityMutex);
        s_compatibilityEngineVersion = config->compatibilityEngineVersion
            ? config->compatibilityEngineVersion : "";
    }
    s_networkPolicy.store(static_cast<int>(config->networkPolicy),
                          std::memory_order_release);
    resetNetworkConsent();
    s_lastFrameNanoseconds.store(0, std::memory_order_release);
    mkxp_net::setConsentProvider(mkxp_requestNetworkConsent);
    mkxp_net::setInterruptProvider([] { return mkxp_isTerminateRequested() != 0; });
#if TARGET_OS_IPHONE && !defined(RPGMR_DYNAMIC_SESSION)
    // Transitional monolithic binding still reads libc ENV. The dynamic
    // profile supplies private ENV before Ruby and never writes these globals.
    setenv("RPGMR_NETWORK_POLICY",
           config->networkPolicy == MKXP_NETWORK_CERTIFIED_OFFLINE
               ? "certified_offline"
               : config->networkPolicy == MKXP_NETWORK_GAME_ONLINE
                   ? "game_online" : "default",
           1);
    setenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE",
           config->certifiedProfileIdentifier
               ? config->certifiedProfileIdentifier : "",
           1);
    setenv("MKXPZ_AUDIO_OUTPUT_LIMITER",
           config->audioOutputLimiterEnabled ? "1" : "0", 1);
    setenv("MKXPZ_AUDIO_SE_RESAMPLER",
           config->audioEffectResampler ? config->audioEffectResampler : "default",
           1);
    setenv("MKXPZ_AUDIO_DIAGNOSTICS",
           config->audioDiagnosticsEnabled ? "1" : "0", 1);
#endif
}

const char *mkxp_getActualEngineVersion(void) {
    static const std::string actual = std::string(MKXPZ_VERSION "/") +
        getPlistValue("GIT_COMMIT_HASH");
    return actual.c_str();
}

const char *mkxp_getPresentedEngineVersion(void) {
    thread_local std::string version;
    std::lock_guard<std::mutex> lock(s_compatibilityMutex);
    version = s_compatibilityEngineVersion.empty()
        ? mkxp_getActualEngineVersion() : s_compatibilityEngineVersion;
    return version.c_str();
}

const char *mkxp_getActiveBindingSourceRevision(void) {
    ScriptBinding *binding = getActiveScriptBinding();
    return binding && binding->sourceRevision
        ? binding->sourceRevision : "missing-revision";
}

const char *mkxp_getActiveBindingSourceFingerprint(void) {
    ScriptBinding *binding = getActiveScriptBinding();
    return binding && binding->sourceFingerprint
        ? binding->sourceFingerprint : "missing-binding";
}

const char *mkxp_getActiveBindingCapabilities(void) {
    ScriptBinding *binding = getActiveScriptBinding();
    return binding && binding->capabilities ? binding->capabilities : "";
}

const char *mkxp_getHostCapabilities(void) {
    return "native_host_manifest_v1;"
           "ios_text_input_session_v2;"
           "ios_text_input_session_v3;"
           "presentation_suspension_v1;"
           "presentation_submission_gate_v2;"
           "presentation_submission_gate_v3;"
           "coordinated_engine_shutdown_v1;"
           "embedded_surface_transaction_v1;"
           "realidea_initial_framebuffer_512x384_v1;"
           "audio_lifecycle_state_v2;"
           "audio_quality_policy_v1;"
           "ios_direct_pointer_v1;"
           "runtime_time_scale_v1;"
           "audio_turbo_mute_v1;"
           "runtime_configuration_attestation_v1";
}

MKXPNetworkPolicy mkxp_getNetworkPolicy(void) {
    return static_cast<MKXPNetworkPolicy>(
        s_networkPolicy.load(std::memory_order_acquire));
}

void mkxp_publishRuntimeConfigurationAttestation(
    const char *canonicalRepresentation,
    bool certificationEligible
) {
    std::lock_guard<std::mutex> lock(
        s_runtimeConfigurationAttestation.mutex);

    // A valid session publishes once: reset -> generation 0, then this call
    // -> generation 1. Multiple publications are retained for diagnostics but
    // become generation > 1, which the Swift host rejects fail-closed.
    ++s_runtimeConfigurationAttestation.generation;
    s_runtimeConfigurationAttestation.canonicalRepresentation =
        canonicalRepresentation ? canonicalRepresentation : "";
    s_runtimeConfigurationAttestation.certificationEligible =
        certificationEligible &&
        !s_runtimeConfigurationAttestation.canonicalRepresentation.empty() &&
        s_runtimeConfigurationAttestation.generation == 1;
    s_runtimeConfigurationAttestation.ready = true;
}

bool mkxp_isRuntimeConfigurationAttestationReady(void) {
    std::lock_guard<std::mutex> lock(
        s_runtimeConfigurationAttestation.mutex);
    return s_runtimeConfigurationAttestation.ready;
}

uint32_t mkxp_getRuntimeConfigurationAttestationSchemaVersion(void) {
    return MKXP_RUNTIME_CONFIGURATION_ATTESTATION_SCHEMA_VERSION;
}

uint64_t mkxp_getRuntimeConfigurationAttestationGeneration(void) {
    std::lock_guard<std::mutex> lock(
        s_runtimeConfigurationAttestation.mutex);
    return s_runtimeConfigurationAttestation.generation;
}

bool mkxp_isRuntimeConfigurationAttestationCertifiable(void) {
    std::lock_guard<std::mutex> lock(
        s_runtimeConfigurationAttestation.mutex);
    return s_runtimeConfigurationAttestation.ready &&
        s_runtimeConfigurationAttestation.certificationEligible;
}

const char *mkxp_getRuntimeConfigurationAttestation(void) {
    thread_local std::string snapshot;
    std::lock_guard<std::mutex> lock(
        s_runtimeConfigurationAttestation.mutex);
    snapshot = s_runtimeConfigurationAttestation.ready
        ? s_runtimeConfigurationAttestation.canonicalRepresentation
        : "";
    return snapshot.c_str();
}

void mkxp_applyPerGameSettings(MKXPVerticalAlignment verticalAlignment,
                               bool postloadEnabled) {
    int oldAlign = s_verticalAlignment.exchange((int)verticalAlignment, std::memory_order_relaxed);
    if (oldAlign != (int)verticalAlignment) {
        s_safeAreaInsetsChanged.store(true, std::memory_order_release);
    }
    s_postloadEnabled.store(postloadEnabled, std::memory_order_relaxed);
}

MKXPVerticalAlignment mkxp_getVerticalAlignment(void) {
    return (MKXPVerticalAlignment)s_verticalAlignment.load(std::memory_order_relaxed);
}

void mkxp_setScreenFit(MKXPScreenFit fit) {
    if (s_screenFit.exchange((int)fit, std::memory_order_relaxed) != (int)fit)
        s_safeAreaInsetsChanged.store(true, std::memory_order_release);
}

MKXPScreenFit mkxp_getScreenFit(void) {
    return (MKXPScreenFit)s_screenFit.load(std::memory_order_relaxed);
}

bool mkxp_getPostloadEnabled(void) {
    return s_postloadEnabled.load(std::memory_order_relaxed);
}

void mkxp_setSyntaxTransformMode(MKXPSyntaxTransformMode mode) {
    s_syntaxTransformMode.store((int)mode, std::memory_order_release);
}

MKXPSyntaxTransformMode mkxp_getSyntaxTransformMode(void) {
    return (MKXPSyntaxTransformMode)s_syntaxTransformMode.load(std::memory_order_acquire);
}

void mkxp_setFixedFramerate(int framesPerSecond) {
    s_fixedFramerate.store(std::max(framesPerSecond, 0),
                           std::memory_order_release);
}

int mkxp_getFixedFramerate(void) {
    return s_fixedFramerate.load(std::memory_order_acquire);
}

// Per-game active Ruby version. See header for rationale. "Active"
// disambiguates from `mkxp_getRubyVersion()` which returns a string
// for DebugOverlayView - the names look similar; treat with care.
static std::atomic<int> s_activeRubyVersion{MKXP_RUBY_UNSET};

void mkxp_setActiveRubyVersion(MKXPRubyVersion version) {
    s_activeRubyVersion.store((int)version, std::memory_order_release);
}

MKXPRubyVersion mkxp_getActiveRubyVersion(void) {
    return (MKXPRubyVersion)s_activeRubyVersion.load(std::memory_order_acquire);
}

void mkxp_setUseInGameKeyboard(bool enabled) {
    s_useInGameKeyboard.store(enabled, std::memory_order_release);
}

bool mkxp_getUseInGameKeyboard(void) {
    return s_useInGameKeyboard.load(std::memory_order_acquire);
}

void mkxp_setShowViewportBounds(bool enabled) {
    s_showViewportBounds.store(enabled, std::memory_order_relaxed);
}

bool mkxp_getShowViewportBounds(void) {
    return s_showViewportBounds.load(std::memory_order_relaxed);
}

void mkxp_setViewportBoundsColor(float r, float g, float b, float a) {
    s_vpBoundsR.store(r, std::memory_order_relaxed);
    s_vpBoundsG.store(g, std::memory_order_relaxed);
    s_vpBoundsB.store(b, std::memory_order_relaxed);
    s_vpBoundsA.store(a, std::memory_order_relaxed);
}

void mkxp_getViewportBoundsColor(float *r, float *g, float *b, float *a) {
    if (r) *r = s_vpBoundsR.load(std::memory_order_relaxed);
    if (g) *g = s_vpBoundsG.load(std::memory_order_relaxed);
    if (b) *b = s_vpBoundsB.load(std::memory_order_relaxed);
    if (a) *a = s_vpBoundsA.load(std::memory_order_relaxed);
}

void mkxp_setGLContextBroken(void) {
    s_glContextBroken.store(true, std::memory_order_release);
}

bool mkxp_isGLContextBroken(void) {
    return s_glContextBroken.load(std::memory_order_acquire);
}

void mkxp_setRuntimeTimeScaleMillis(int milliscale) {
    const int normalized = RuntimeTimeScalePacer::supports(milliscale)
        ? milliscale
        : 1000;

    RuntimeTimeScaleRequestResult request;
    int admittedMilliscale = normalized;
    bool waitForGraphics = false;
    {
        std::lock_guard<std::mutex> lock(s_runtimeTimeScale.mutex);
        // Termination and request admission share this mutex. Once the engine
        // has published its terminal x1 state, no concurrent or later caller
        // can leave a pending turbo generation behind.
        if (s_engineTerminated.load(std::memory_order_acquire))
            admittedMilliscale = 1000;
        request = s_runtimeTimeScale.ledger.request(admittedMilliscale);

        const bool lifecycleRunning =
            (s_lifecycleDesiredState.load(std::memory_order_acquire) &
             kLifecycleShouldRunBit) != 0;
        const bool callerIsGraphicsThread =
            s_runtimeTimeScale.graphicsThread == std::this_thread::get_id();
        waitForGraphics =
            request.requiresApplication &&
            s_gameReady.load(std::memory_order_acquire) &&
            !s_engineTerminated.load(std::memory_order_acquire) &&
            !s_terminateRequested.load(std::memory_order_acquire) &&
            !s_paused.load(std::memory_order_acquire) &&
            lifecycleRunning &&
            s_runtimeTimeScale.graphicsThread != std::thread::id() &&
            !callerIsGraphicsThread;
    }

    // Wake a waiter for an older, now-superseded generation. A changed scale
    // also makes Graphics::update drop any prior wall-clock/limiter debt.
    s_runtimeTimeScale.appliedCV.notify_all();
    if (request.requiresApplication)
        mkxp_requestFrameTimingReset();

    if (waitForGraphics) {
        std::unique_lock<std::mutex> lock(s_runtimeTimeScale.mutex);
        const std::uint64_t generation = request.snapshot.generation;
        s_runtimeTimeScale.appliedCV.wait_for(
            lock,
            kRuntimeTimeScaleApplyDeadline,
            [generation] {
                const bool lifecycleRunning =
                    (s_lifecycleDesiredState.load(std::memory_order_acquire) &
                     kLifecycleShouldRunBit) != 0;
                return
                    s_runtimeTimeScale.ledger.appliedGeneration() >= generation ||
                    s_runtimeTimeScale.ledger.requestedGeneration() != generation ||
                    s_runtimeTimeScale.graphicsThread == std::thread::id() ||
                    !s_gameReady.load(std::memory_order_acquire) ||
                    s_engineTerminated.load(std::memory_order_acquire) ||
                    s_terminateRequested.load(std::memory_order_acquire) ||
                    s_paused.load(std::memory_order_acquire) ||
                    !lifecycleRunning;
            });
    }

    if (mkxp_debugLogEnabled()) {
        char msg[160];
        std::snprintf(msg, sizeof(msg),
                      "runtimeTimeScaleMillis requested=%d normalized=%d "
                      "admitted=%d generation=%llu applied=%d",
                      milliscale, normalized, admittedMilliscale,
                      static_cast<unsigned long long>(
                          request.snapshot.generation),
                      s_runtimeTimeScaleAppliedMillis.load(
                          std::memory_order_acquire));
        mkxp_debugLog("INFO", "runtime-time-scale", msg);
    }
}

int mkxp_getRuntimeTimeScaleMillis(void) {
    // Host readback means installed in the graphics pacer, never merely
    // requested. This keeps Swift's set/readback transaction fail-closed.
    return s_runtimeTimeScaleAppliedMillis.load(std::memory_order_acquire);
}

void mkxp_setFastForwardMultiplier(int multiplier) {
    mkxp_setRuntimeTimeScaleMillis(multiplier == 2 ? 2000 : 1000);
}

int mkxp_getFastForwardMultiplier(void) {
    const int milliscale = mkxp_getRuntimeTimeScaleMillis();
    return milliscale == 2000 ? 2 : 1;
}

// Per-session bridge state reset. Each entry maps to one of the
// per-game atomics declared above that would otherwise carry across
// game launches (the host process keeps running, only the RGSS
// thread re-spawns). When adding a new per-session bridge, reset it
// here alongside the existing block.
//
// Globally-owned state (viewport bounds debug overlay + color) is
// not reset here. Bridges already re-set on every launch by the
// host (managed config dir, syntax transform mode, in-game keyboard,
// per-game settings via applyPerGameSettings, debug log path) don't
// need an entry either - the per-launch write is a stronger
// guarantee than a "back to default" reset.
void mkxp_resetSessionState(void) {
    { std::lock_guard<std::mutex> lock(s_frameTimingMutex); s_frameTiming = {}; s_frameTimingPublished = {}; }
    { std::lock_guard<std::mutex> lock(s_activityMutex); s_resourceMilliseconds = s_gcMilliseconds = 0; s_resourceCount = s_gcCount = 0; s_gcCPUMilliseconds = 0; s_gcCPUSamples = 0; }
    { std::lock_guard<std::mutex> lock(s_diagnosticContextMutex); s_runtimeDiagnosticContext = "{}"; }
    // A lens belongs to the game it was opened in.
    { std::lock_guard<std::mutex> lock(s_magnifierMutex); s_magnifier = {}; }
    s_observedDisplayRate.store(0); s_displayTimingObservedAt.store(0);
    s_vsyncAnchorTicks.store(0); s_vsyncPeriodTicks.store(0);

    // The host calls reset after the previous engine has quiesced. Serialize
    // the complete reset with deferred keyboard/progress work, including the
    // interval between its epoch check and its observable side effects.
    std::lock_guard<std::recursive_mutex> boundary(s_sessionCallbackMutex);
    if (s_sessionCallbackEpoch != 0)
        ++s_sessionCallbackEpoch;
    {
        std::lock_guard<std::mutex> lock(s_errorMsgMutex);
        s_errorMessage.clear();
    }
    resetNetworkConsent();
    s_terminationReady.store(false, std::memory_order_release);
    s_directPointerEnabled.store(false, std::memory_order_release);
    s_pointerIngressLifecycleClosed.store(true, std::memory_order_release);
    mkxp_cancelPointerEvent();
    mkxp_setGameContentFingerprint(nullptr);
    s_graphicsMetricsAppliedGeneration.store(0, std::memory_order_release);
    {
        std::lock_guard<std::mutex> lock(
            s_runtimeConfigurationAttestation.mutex);
        s_runtimeConfigurationAttestation.generation = 0;
        s_runtimeConfigurationAttestation.ready = false;
        s_runtimeConfigurationAttestation.certificationEligible = false;
        s_runtimeConfigurationAttestation.canonicalRepresentation.clear();
    }
    {
        std::lock_guard<std::mutex> lock(s_gameRectMutex);
        s_gameRectX.store(0.0f, std::memory_order_relaxed);
        s_gameRectY.store(0.0f, std::memory_order_relaxed);
        s_gameRectW.store(0.0f, std::memory_order_relaxed);
        s_gameRectH.store(0.0f, std::memory_order_relaxed);
    }
    {
        std::lock_guard<std::mutex> lock(s_runtimeTimeScale.mutex);
        s_runtimeTimeScale.ledger.reset();
        s_runtimeTimeScale.graphicsThread = std::thread::id();
    }
    s_runtimeTimeScaleAppliedMillis.store(1000, std::memory_order_release);
    s_runtimeTimeScale.appliedCV.notify_all();
    s_gameReady.store(false, std::memory_order_release);
    s_averageFPS.store(0, std::memory_order_relaxed);
    s_rgssVersion.store(0, std::memory_order_relaxed);
    s_engineTerminated.store(false, std::memory_order_release);
    s_engineTeardownCompleted.store(false, std::memory_order_release);
    s_terminateRequested.store(false, std::memory_order_release);
    s_surfaceDetachmentRequested.store(false, std::memory_order_release);
    s_surfaceDetached.store(false, std::memory_order_release);
    s_engineHung.store(false, std::memory_order_release);
    s_frameTimingResetRequested.store(false, std::memory_order_release);
    // A previous game's paused frame must never be offered to the next one.
    mkxp_cancelPausedFrameCapture();
    {
        std::lock_guard<std::mutex> lock(s_snapshotMutex);
        clearSnapshotLocked();
    }
    s_audioRecoveryRequestedGeneration.store(
        0, std::memory_order_release);
    s_audioRecoveryCompletedGeneration.store(
        0, std::memory_order_release);
    s_audioRecoveryFailedGeneration.store(
        0, std::memory_order_release);
    {
        std::lock_guard<std::mutex> lock(s_pauseMutex);
        s_lifecycleDesiredState.store(
            kLifecycleShouldRunBit, std::memory_order_release);
        s_lifecycleAcknowledgedGeneration.store(
            0, std::memory_order_release);
        s_paused.store(false, std::memory_order_release);
    }
    {
        std::lock_guard<std::mutex> control(s_presentationControlMutex);
        std::lock_guard<std::recursive_timed_mutex> presentation(
            s_presentationMutex);
        std::lock_guard<std::mutex> desired(
            s_presentationDesiredStateMutex);
        // Always advance the opaque token, even when the previous session
        // already wanted open, so a delayed worker from that session can
        // never commit into the new engine instance.
        (void)s_presentationDesiredState.request(false);
        s_presentationSuspended.store(false, std::memory_order_release);
        s_presentationSuspendRequested.store(
            false, std::memory_order_release);
        s_surfaceMutationRequested.store(false, std::memory_order_release);
        s_pointerIngressLifecycleClosed.store(
            false, std::memory_order_release);
        {
            std::lock_guard<std::mutex> lock(s_presentationDrainMutex);
            s_presentationDrainRequested = 0;
            s_presentationDrainCompleted = 0;
            s_presentationSuspendDrainGeneration = 0;
        }
    }
    s_teardownStage.store(MKXP_TEARDOWN_REQUESTED, std::memory_order_release);
    {
        std::lock_guard<std::mutex> lock(s_teardownClockMutex);
        s_teardownStartedAt = {};
    }
    s_gameTextInputIntent.store(false, std::memory_order_release);
    s_manualKeyboardVisibility.store(-1, std::memory_order_release);
    s_keyboardPresented.store(false, std::memory_order_release);
    s_textInputPendingCharacters.store(0, std::memory_order_release);
    s_textInputPendingBackspaces.store(0, std::memory_order_release);
    s_textInputFirstPendingNanoseconds.store(0, std::memory_order_release);
    s_textInputConsumedNanoseconds.store(0, std::memory_order_release);
    s_textInputAwaitingReflectedFrame.store(false, std::memory_order_release);
}

void mkxp_setDebugLogPath(const char *path) {
    std::lock_guard<std::mutex> lock(s_debugLogMutex);
    s_debugLogEnabled.store(false, std::memory_order_release);
    // Close previous file handle if open
    if (s_debugLogFile) {
        fclose(s_debugLogFile);
        s_debugLogFile = nullptr;
    }
    s_debugLogSessionBytes = 0;
    s_debugLogSessionTruncated = false;
    s_debugLogPath = (path && path[0]) ? path : "";
    // Open new file handle for the session
    if (!s_debugLogPath.empty()) {
        s_debugLogFile = fopen(s_debugLogPath.c_str(), "a");
        if (s_debugLogFile)
            s_debugLogEnabled.store(true, std::memory_order_release);
    }
}

// Fast path so hot-path callers (resize handler, frame boundary)
// skip formatting when logging is off.
int mkxp_debugLogEnabled(void) {
    return s_debugLogEnabled.load(std::memory_order_acquire) ? 1 : 0;
}

void mkxp_debugLog(const char *tag, const char *source, const char *message) {
    std::lock_guard<std::mutex> lock(s_debugLogMutex);
    if (!s_debugLogFile || s_debugLogSessionTruncated) return;

    static const char truncationLine[] =
        "[LOG] (app_bridge.cpp [C++]) "
        "session_log_truncated limit_bytes=2097152\n";
    const size_t truncationBytes = sizeof(truncationLine) - 1;
    const char *safeTag = tag ? tag : "";
    const char *safeSource = source ? source : "";
    const char *safeMessage = message ? message : "";
    const size_t lineBytes =
        1 + std::strlen(safeTag) + 3 + std::strlen(safeSource) +
        2 + std::strlen(safeMessage) + 1;
    const size_t payloadLimit =
        kDebugLogSessionLimitBytes - truncationBytes;
    if (lineBytes > payloadLimit - s_debugLogSessionBytes) {
        const size_t written =
            std::fwrite(
                truncationLine, 1, truncationBytes, s_debugLogFile);
        s_debugLogSessionBytes += written;
        s_debugLogSessionTruncated = true;
        s_debugLogEnabled.store(false, std::memory_order_release);
        std::fflush(s_debugLogFile);
        return;
    }

    const int written = fprintf(
        s_debugLogFile,
        "[%s] (%s) %s\n",
        safeTag,
        safeSource,
        safeMessage);
    if (written > 0)
        s_debugLogSessionBytes += static_cast<size_t>(written);
    // Flush immediately: without it, RGSS thread writes sit in
    // stdio's per-FILE buffer until the next session's
    // setDebugLogPath closes the file, hiding diagnostics from any
    // mid-session inspection.
    fflush(s_debugLogFile);
}

} // extern "C"

// Internal helper; called by binding-mri.cpp, not part of the C bridge.
// Returns empty string if logging is disabled.
std::string mkxp_getDebugLogPath(void) {
    std::lock_guard<std::mutex> lock(s_debugLogMutex);
    return s_debugLogPath;
}
