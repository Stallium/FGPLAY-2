// app_bridge.h - C-linkage bridge between the mkxp-z engine and the
// host UI layer. The only interface between them: UI never imports
// engine headers (SDL, SharedState), engine never imports UI headers
// (UIKit, SwiftUI). All communication goes through these functions.

#ifndef IOS_BRIDGE_H
#define IOS_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

// Release builds use -fvisibility=hidden, while RPGMRNativeBridge resolves
// this process-local ABI with dlsym. Keep every declaration in the bridge
// explicitly exported so dead stripping cannot remove a symbol that has no
// ordinary linker reference.
#if defined(__GNUC__)
#pragma GCC visibility push(default)
#endif

// Scancode constants. Values match SDL_Scancode (USB HID usage page
// 0x07) so the engine passes them through without translation. UI
// code uses these instead of importing SDL headers.

enum {
    MKXP_SCANCODE_UNKNOWN   = 0,

    // Letters
    MKXP_SCANCODE_A = 4,  MKXP_SCANCODE_B = 5,  MKXP_SCANCODE_C = 6,
    MKXP_SCANCODE_D = 7,  MKXP_SCANCODE_E = 8,  MKXP_SCANCODE_F = 9,
    MKXP_SCANCODE_G = 10, MKXP_SCANCODE_H = 11, MKXP_SCANCODE_I = 12,
    MKXP_SCANCODE_J = 13, MKXP_SCANCODE_K = 14, MKXP_SCANCODE_L = 15,
    MKXP_SCANCODE_M = 16, MKXP_SCANCODE_N = 17, MKXP_SCANCODE_O = 18,
    MKXP_SCANCODE_P = 19, MKXP_SCANCODE_Q = 20, MKXP_SCANCODE_R = 21,
    MKXP_SCANCODE_S = 22, MKXP_SCANCODE_T = 23, MKXP_SCANCODE_U = 24,
    MKXP_SCANCODE_V = 25, MKXP_SCANCODE_W = 26, MKXP_SCANCODE_X = 27,
    MKXP_SCANCODE_Y = 28, MKXP_SCANCODE_Z = 29,

    // Digits
    MKXP_SCANCODE_1 = 30, MKXP_SCANCODE_2 = 31, MKXP_SCANCODE_3 = 32,
    MKXP_SCANCODE_4 = 33, MKXP_SCANCODE_5 = 34, MKXP_SCANCODE_6 = 35,
    MKXP_SCANCODE_7 = 36, MKXP_SCANCODE_8 = 37, MKXP_SCANCODE_9 = 38,
    MKXP_SCANCODE_0 = 39,

    // Control / whitespace
    MKXP_SCANCODE_RETURN    = 40,
    MKXP_SCANCODE_ESCAPE    = 41,
    MKXP_SCANCODE_BACKSPACE = 42,
    MKXP_SCANCODE_TAB       = 43,
    MKXP_SCANCODE_SPACE     = 44,

    // Punctuation / symbols
    MKXP_SCANCODE_MINUS        = 45,
    MKXP_SCANCODE_EQUALS       = 46,
    MKXP_SCANCODE_LEFTBRACKET  = 47,
    MKXP_SCANCODE_RIGHTBRACKET = 48,
    MKXP_SCANCODE_BACKSLASH    = 49,
    MKXP_SCANCODE_SEMICOLON    = 51,
    MKXP_SCANCODE_APOSTROPHE   = 52,
    MKXP_SCANCODE_GRAVE        = 53,
    MKXP_SCANCODE_COMMA        = 54,
    MKXP_SCANCODE_PERIOD       = 55,
    MKXP_SCANCODE_SLASH        = 56,

    // Function keys
    MKXP_SCANCODE_F1  = 58, MKXP_SCANCODE_F2  = 59, MKXP_SCANCODE_F3  = 60,
    MKXP_SCANCODE_F4  = 61, MKXP_SCANCODE_F5  = 62, MKXP_SCANCODE_F6  = 63,
    MKXP_SCANCODE_F7  = 64, MKXP_SCANCODE_F8  = 65, MKXP_SCANCODE_F9  = 66,
    MKXP_SCANCODE_F10 = 67, MKXP_SCANCODE_F11 = 68, MKXP_SCANCODE_F12 = 69,

    // Arrow keys
    MKXP_SCANCODE_RIGHT = 79,
    MKXP_SCANCODE_LEFT  = 80,
    MKXP_SCANCODE_DOWN  = 81,
    MKXP_SCANCODE_UP    = 82,

    // Modifiers
    MKXP_SCANCODE_LCTRL  = 224,
    MKXP_SCANCODE_LSHIFT = 225,
    MKXP_SCANCODE_LALT   = 226,

    // Navigation
    MKXP_SCANCODE_HOME   = 74,
};

#ifdef __cplusplus
extern "C" {
#endif

// Game lifecycle

void        mkxp_setGameReady(void);
int         mkxp_isGameReady(void);

// Game selection (Library -> Engine)

void        mkxp_setGamePath(const char *path);
const char *mkxp_waitForGamePath(void);

// Engine termination

void        mkxp_requestTerminate(void);
int         mkxp_isTerminateRequested(void);
// iOS event-loop stop is ready only after this session's UIKit keyboard close.
// Reset clears this flag and invalidates every previously queued callback.
int         mkxp_isTerminationReady(void);
int         mkxp_isEngineTerminated(void);
void        mkxp_setEngineTerminated(void);

// Drops wall-clock debt after a short host/system interruption. The request
// is consumed exactly once by Graphics::update on the RGSS thread.
void        mkxp_requestFrameTimingReset(void);
int         mkxp_takeFrameTimingResetRequest(void);

// iOS asked the app to free memory. The game thread takes the notice at its
// next frame, where it may collect garbage and drop caches safely.
void        mkxp_notifyMemoryPressure(void);
int         mkxp_takeMemoryPressure(void);
// Bytes iOS counts against the app's limit, or 0.
uint64_t    mkxp_memoryFootprint(void);

// Set only after ANGLE, the SDL UIKit window, and SDL itself have been
// destroyed. Hosts must wait for this signal before dismissing the SwiftUI
// surface that previously contained SDL's root view.
void        mkxp_setEngineTeardownCompleted(void);

// Observable, monotonic teardown progress. `STALLED` is a diagnostic state,
// not a completion signal: the host remains responsive and keeps waiting for
// RGSS instead of destroying Ruby/SDL from underneath the game thread.
typedef enum {
    MKXP_TEARDOWN_REQUESTED = 0,
    MKXP_TEARDOWN_KEYBOARD_CLOSING = 1,
    MKXP_TEARDOWN_EVENT_LOOP_STOPPING = 2,
    MKXP_TEARDOWN_WAITING_FOR_RGSS = 3,
    MKXP_TEARDOWN_JOINING_RGSS = 4,
    MKXP_TEARDOWN_WAITING_FOR_SURFACE_DETACHMENT = 5,
    MKXP_TEARDOWN_DESTROYING_RENDERER = 6,
    MKXP_TEARDOWN_DESTROYING_SDL = 7,
    MKXP_TEARDOWN_COMPLETED = 8,
    MKXP_TEARDOWN_STALLED = 9,
} MKXPEngineTeardownStage;

typedef void (*mkxp_EngineTeardownProgressCallback)(int stage,
                                                     double elapsedSeconds,
                                                     void *userdata);
void        mkxp_setEngineTeardownProgressCallback(
                mkxp_EngineTeardownProgressCallback cb, void *userdata);
void        mkxp_reportEngineTeardownStage(MKXPEngineTeardownStage stage);

// RGSS/ANGLE must no longer be rendering before SwiftUI removes its
// constraints from SDL's UIView. Native requests that MainActor boundary and
// waits for the host acknowledgement before destroying the renderer/window.
typedef void (*mkxp_SurfaceDetachmentRequestedCallback)(void *userdata);
void        mkxp_setSurfaceDetachmentRequestedCallback(
                mkxp_SurfaceDetachmentRequestedCallback cb, void *userdata);
void        mkxp_requestSurfaceDetachment(void);
void        mkxp_confirmSurfaceDetached(void);
int         mkxp_isSurfaceDetached(void);

// Set when the session ends because Ruby raised SystemExit (e.g. the
// game's "Exit to desktop" menu). The UI checks this in its
// engine-terminated callback to skip the "didn't exit cleanly" alert.
int         mkxp_didEngineExitCleanly(void);
void        mkxp_setEngineExitedCleanly(void);

// Set when the RGSS thread failed to respond to a termination
// request. Engine is unrecoverable; the UI surfaces a "close from
// app switcher" alert because we can't recover in-process.
int         mkxp_isEngineHung(void);
void        mkxp_setEngineHung(void);

// Lifecycle callbacks (Engine -> UI). Fire on the engine thread; UI
// must dispatch to main for any UI updates.

typedef void (*mkxp_EngineTerminatedCallback)(void *userdata);
// Optional ownership extension. Adopt before registering any callbacks; clear
// all callbacks before retiring. Success transfers one host-owned reference.
// Existing unowned callback callers remain supported.
bool        mkxp_adoptCallbackContext(void *userdata, void (*release)(void *));
void        mkxp_retireCallbackContext(void *userdata);

void        mkxp_setEngineTerminatedCallback(mkxp_EngineTerminatedCallback cb, void *userdata);

typedef void (*mkxp_EngineTeardownCompletedCallback)(void *userdata);
void        mkxp_setEngineTeardownCompletedCallback(mkxp_EngineTeardownCompletedCallback cb,
                                                     void *userdata);

typedef void (*mkxp_GameRectChangedCallback)(float x, float y, float w, float h, void *userdata);
void        mkxp_setGameRectChangedCallback(mkxp_GameRectChangedCallback cb, void *userdata);

// Input injection (UI -> Engine)

// scancode: MKXP_SCANCODE_* value. pressed: 1=down, 0=up.
void        mkxp_injectKeyEvent(int scancode, int pressed);

// Direct pointer injection is deliberately separate from SDL's synthetic
// touch-as-mouse stream. The engine rejects SDL_TOUCH_MOUSEID and accepts only
// this opt-in, single-primary-pointer channel.
enum {
    MKXP_POINTER_PHASE_BEGAN = 0,
    MKXP_POINTER_PHASE_MOVED = 1,
    MKXP_POINTER_PHASE_ENDED = 2,
    MKXP_POINTER_PHASE_CANCELLED = 3
};
void        mkxp_setDirectPointerEnabled(bool enabled);
bool        mkxp_injectPointerEvent(int phase, float x, float y,
                                    uint64_t sequence);
void        mkxp_cancelPointerEvent(void);
void        mkxp_invalidatePointerInputForSurfaceMutation(void);

// Key event callback (Engine -> UI, fires on background thread)

typedef void (*mkxp_KeyEventCallback)(int scancode, int pressed, void *userdata);
void        mkxp_setKeyEventCallback(mkxp_KeyEventCallback cb, void *userdata);

// Managed-config directory (UI -> Engine).
//
// FGplay keeps generated per-game state (mkxp.json, save
// metadata) outside the imported game folder so the game directory
// stays a faithful mirror of what the user imported. The host calls
// `mkxp_setManagedConfigDir` with the per-game state path before each
// session; engine modules that used to load from cwd (Config::read)
// check this directory first and fall back
// to cwd only if the file isn't found.
//
// Pass NULL/"" to clear the override (cwd-only behavior, matches
// desktop builds).
void        mkxp_setManagedConfigDir(const char *path);
const char *mkxp_getManagedConfigDir(void);
void        mkxp_setGameContentFingerprint(const char *fingerprint);
const char *mkxp_getGameContentFingerprint(void);

// Per-game UserData directory (UI -> Engine).
//
// On iOS, FGplay stores game writable payload in
// `Documents/Games/<id>/UserData/` so saves and companion files are
// visible in the Files app and travel with the rest of the imported
// container. Games that use app-data helpers
// (`System.data_directory`, `MKXP.data_directory`, fake APPDATA env)
// and games that use relative RGSS save filenames are both routed
// here by the engine + preload compatibility layer.
void        mkxp_setUserDataDirectory(const char *path);
const char *mkxp_getUserDataDirectory(void);

// Text-input bridge (UI <-> Engine).
//
// Games request text input via `Input.text_input = true`, which calls
// `SDL_StartTextInput()` inside EventThread. The mode callback fires
// from the main thread on state changes; iOS uses it to auto-show
// the system keyboard.
//
// `mkxp_pushTextInput` is the inverse: the soft keyboard's
// UITextField delegate forwards typed UTF-8 strings here, wrapped as
// SDL_TEXTINPUT events and read by Ruby `Input.gets`. Strings longer
// than SDL's 32-byte per-event limit are chunked at UTF-8 boundaries.
//
// `mkxp_isTextInputActive()` lets the UI skip pushing events when SDL
// text mode is off (otherwise the buffer fills with input nobody reads).
typedef void (*mkxp_TextInputModeCallback)(int active, void *userdata);
void        mkxp_setTextInputModeCallback(mkxp_TextInputModeCallback cb, void *userdata);
void        mkxp_pushTextInput(const char *utf8);
int         mkxp_isTextInputActive(void);
// Main-thread UI request. Manual dismissal suppresses the current game lease,
// while a subsequent false -> true game request can present automatically.
void        mkxp_requestKeyboardVisibility(int visible);
void        mkxp_setKeyboardPresented(int visible);
int         mkxp_isKeyboardPresented(void);
int         mkxp_resolveTextInputVisibility(int gameIntent);

// Privacy-preserving text-input instrumentation. Only aggregate counts and
// monotonic latency are emitted when the iOS TextInput signpost category is
// enabled; character contents are never passed to the logger.
void        mkxp_recordTextInputEdit(unsigned int characterCount,
                                     unsigned int backspaceCount);
void        mkxp_recordTextInputConsumed(unsigned int returnedByteCount);

// Versioned, coherent frame telemetry published by the RGSS owner.
typedef struct MKXPFrameTimingSnapshot {
    uint64_t epoch, logicalTicks, submissions;
    uint32_t samples, requestedFPS, targetFPS;
    int32_t scaleMillis;
    double meanMS, p50MS, p95MS, p99MS, refreshHz;
} MKXPFrameTimingSnapshot;
void mkxp_publishFrameTimingSnapshot(const MKXPFrameTimingSnapshot *snapshot);
const char *mkxp_getFrameTimingSnapshot(void);
void mkxp_setFrameDiagnosticsEnabled(int enabled);
int mkxp_getFrameDiagnosticsEnabled(void);
void mkxp_setRuntimeDiagnosticContext(const char *json);
const char *mkxp_getRuntimeDiagnosticContext(void);
void mkxp_setRuntimeEnvironment(int thermal, int lowPower);
int mkxp_getRuntimeThermalState(void);
int mkxp_getRuntimeLowPowerMode(void);
void mkxp_updateDisplayTiming(double timestamp, double targetTimestamp, int maximumFPS);
double mkxp_getObservedDisplayRate(void);
// Latest display-link VSync grid in SDL performance-counter ticks: the next
// expected VSync and the link period. Returns 0 when no recent sample exists.
int mkxp_getDisplayVSyncGrid(uint64_t *anchorTicks, uint64_t *periodTicks);
void mkxp_recordRuntimeActivity(int kind, double milliseconds);
void mkxp_recordRuntimeGCActivity(double milliseconds, double threadCPUMS);
void mkxp_takeRuntimeActivity(double *resourceMS, unsigned int *resources,
                              double *gcMS, unsigned int *collections);
void mkxp_takeRuntimeActivityWithCPU(double *resourceMS, unsigned int *resources,
    double *gcMS, unsigned int *collections, double *gcCPUMS, unsigned int *cpuSamples);

// Engine state queries

// The game thread publishes what the host may ask for at any time.
void        mkxp_publishAverageFPS(double framesPerSecond);
void        mkxp_publishRGSSVersion(int version);
double      mkxp_getAverageFPS(void);
int         mkxp_getRGSSVersion(void);

// Bitmask of supported RGSS versions for this build.
// Bit 0 = RGSS1 (XP), bit 1 = RGSS2 (VX), bit 2 = RGSS3 (VX Ace).
// Determined at compile time by which Ruby runtime is linked.
int         mkxp_getSupportedRGSSVersionMask(void);

// Ruby runtime version the engine was built against.
// Example: "3.1" for Ruby 3.1, "1.8" for Ruby 1.8.
// The returned pointer is a static string literal, do not free.
const char *mkxp_getRubyVersion(void);

// ANGLE version string, extracted from GL_VERSION at engine init.
// Example: "2.1.0.abcdef1234". Returns "unknown" before the engine
// has initialized GL, or if the GL_VERSION string didn't match the
// expected ANGLE format. The returned pointer is a process-lifetime
// buffer, do not free.
const char *mkxp_getANGLEVersion(void);

// Metal device name, extracted from GL_RENDERER at engine init.
// Example: "Apple A15 GPU" or "Apple A17 Pro GPU". Returns "unknown"
// before the engine has initialized GL, or if the GL_RENDERER string
// didn't match the expected ANGLE format. The returned pointer is a
// process-lifetime buffer, do not free.
const char *mkxp_getMetalDeviceName(void);

// Game viewport rect (logical points)

void        mkxp_setGameRect(float x, float y, float w, float h);
// Coherent snapshot of the same rect. Any output pointer may be NULL.
void        mkxp_getGameRect(float *x, float *y, float *w, float *h);

// Magnifier (lupa). The host draws the lens' frame over the game; the engine
// fills its inner area with part of the game image, enlarged, as the frame
// is blitted to the screen. Paused-frame captures never contain it.
// x/y/w/h: the inner area in logical points of the game view (origin
// top-left, like mkxp_getGameRect). panX/panY: which part of the image it
// shows, 0 at the left (top) edge to 1 at the right (bottom) edge.
// zoomMillis: enlargement in thousandths over the image as shown (1500,
// 2000, 3000). visible=false hides it.
void        mkxp_setMagnifier(bool visible, float x, float y, float w, float h,
                              float panX, float panY, int zoomMillis);
// Coherent snapshot of the same values. Returns false while it is hidden.
// Any output pointer may be NULL.
bool        mkxp_getMagnifier(float *x, float *y, float *w, float *h,
                              float *panX, float *panY, int *zoomMillis);

// Safe area insets (logical points, cached atomics)

void        mkxp_getSafeAreaInsets(float *top, float *bottom, float *left, float *right);

// Push from UIKit main thread. Sets a "needs relayout" flag.
void        mkxp_setSafeAreaInsets(float top, float bottom, float left, float right);

// Returns true (once) if insets changed since last check.
bool        mkxp_consumeSafeAreaInsetsChanged(void);

// Exact size of the SwiftUI canvas that currently owns SDL's UIKit view.
// Reparenting does not reliably produce SDL_WINDOWEVENT_SIZE_CHANGED on iPad,
// so the host publishes a monotonic generation after every real layout change.
void        mkxp_updateEmbeddedSurfaceMetrics(
                double widthPoints, double heightPoints, double nativeScale,
                double safeAreaTop, double safeAreaBottom,
                double safeAreaLeft, double safeAreaRight,
                uint64_t generation);
bool        mkxp_getEmbeddedSurfaceMetrics(
                int *logicalWidth, int *logicalHeight,
                int *drawableWidth, int *drawableHeight,
                float *nativeScale,
                float *safeAreaTop, float *safeAreaBottom,
                float *safeAreaLeft, float *safeAreaRight,
                uint64_t *generation);

// Screen scale factor (e.g. 3.0 on iPhone Pro).
float       mkxp_getScreenScale(void);

// SDL's UIKit UIWindow*, or NULL before the engine creates its window.
// Owned by SDL; do not retain. For embedding host controls in the
// same window stack as the game view on iOS.
void       *mkxp_getSDLUIKitWindow(void);

// Per-game settings (UI -> Engine), set by selectGame() before
// engine boot and read by the engine during the run.
//
// Prefer `mkxp_applySessionConfig()` for pre-boot settings; it
// groups the fields the host sets together on every launch. Individual
// setters remain for mid-session toggles and legacy call sites.

typedef enum {
    MKXP_VALIGN_TOP        = 0,
    MKXP_VALIGN_TOP_CENTER = 1,
    MKXP_VALIGN_CENTER     = 2,
} MKXPVerticalAlignment;

void        mkxp_applyPerGameSettings(MKXPVerticalAlignment verticalAlignment,
                                      bool postloadEnabled);

MKXPVerticalAlignment mkxp_getVerticalAlignment(void);

// How large the game image is inside its view (see screen_fit.h). It can
// change while a game runs.
typedef enum {
    // Fills the view: the host already gave it the size it wants.
    MKXP_SCREEN_FIT_FILL         = 0,
    // As large as it fits, or a whole scale when it is nearly as large.
    MKXP_SCREEN_FIT              = 1,
    // Every game pixel takes a whole number of device pixels.
    MKXP_SCREEN_FIT_WHOLE_PIXELS = 2,
} MKXPScreenFit;

void        mkxp_setScreenFit(MKXPScreenFit fit);
MKXPScreenFit mkxp_getScreenFit(void);
bool        mkxp_getPostloadEnabled(void);

// Per-game `syntaxTransform` override.
//
// FGplay calls this on every selectGame() so the developer's mkxp.json
// stays free of host-managed keys. Default is `UNSET` so desktop /
// test-harness builds that never call the setter keep the legacy
// mkxp.json-driven path. Numeric values match Config::syntaxTransform
// (0/1/2); the typed enum exists so callers don't sprinkle magic
// numbers.
typedef enum {
    MKXP_SYNTAX_TRANSFORM_UNSET     = -1,
    MKXP_SYNTAX_TRANSFORM_DISABLED  = 0,  // Ruby 3 strict
    MKXP_SYNTAX_TRANSFORM_CUSTOM    = 1,  // syntaxTransformCustomVersion* from mkxp.json
    MKXP_SYNTAX_TRANSFORM_LEGACY    = 2,  // Ruby 1.9 for RGSS3, Ruby 1.8 for RGSS<3
} MKXPSyntaxTransformMode;

void                    mkxp_setSyntaxTransformMode(MKXPSyntaxTransformMode mode);
MKXPSyntaxTransformMode mkxp_getSyntaxTransformMode(void);

// Per-game Ruby interpreter version selection.
//
// Each Ruby version's libruby + binding is compiled separately and
// merged into a relocatable .o with hidden symbols. At engine boot
// the host calls this to pick which version to dispatch to;
// main.cpp looks up `_mkxp_get_script_binding_<NN>()` from the
// matching merged .o.
//
// Lets a vintage PE game run on actual Ruby 1.8's parser + VM
// instead of a Ruby 3 parser with syntax-transform patches.
//
// `MKXP_RUBY_UNSET` falls back to the build's default. Numeric values
// are MMmm (3.0 -> 30, 1.8 -> 18).
//
// `MKXP_RUBY_30` is retained for back-compat with metadata.json
// values written by older builds (when a native 3.0 binding shipped
// in the merged.o set). New builds route 30 to the 3.1 binding +
// Legacy syntax-transform mode at dispatch time; keeping the enum
// value here keeps old `rubyVersion: 30` JSON decoding correctly.
typedef enum {
    MKXP_RUBY_UNSET = -1,
    MKXP_RUBY_18    = 18,
    MKXP_RUBY_19    = 19,
    MKXP_RUBY_30    = 30,
    MKXP_RUBY_31    = 31,
} MKXPRubyVersion;

typedef enum {
    MKXP_NETWORK_DEFAULT = 0,
    MKXP_NETWORK_CERTIFIED_OFFLINE = 1,
    // The game may reach the internet once the player allows it: the first
    // connection of the session asks the host (mkxp_setNetworkConsentCallback).
    MKXP_NETWORK_GAME_ONLINE = 2,
} MKXPNetworkPolicy;

void             mkxp_setActiveRubyVersion(MKXPRubyVersion version);
MKXPRubyVersion  mkxp_getActiveRubyVersion(void);

typedef struct {
    const char *managedConfigDir;
    const char *userDataDirectory;
    MKXPRubyVersion rubyVersion;
    MKXPSyntaxTransformMode syntaxTransformMode;
    int fixedFramerate;
    MKXPVerticalAlignment verticalAlignment;
    bool postloadEnabled;
    bool useInGameKeyboard;
    const char *compatibilityEngineVersion;
    MKXPNetworkPolicy networkPolicy;
    const char *certifiedProfileIdentifier;
    const char *gameContentFingerprint;
    bool audioOutputLimiterEnabled;
    const char *audioEffectResampler;
    bool audioDiagnosticsEnabled;
} MKXPSessionConfig;

void        mkxp_applySessionConfig(const MKXPSessionConfig *config);

// Host-owned FPS override. Zero keeps the game's Config/Graphics value;
// positive values pin the software limiter even when mkxp.json is malformed.
void        mkxp_setFixedFramerate(int framesPerSecond);
int         mkxp_getFixedFramerate(void);

// Adding a new per-boot setting:
//   1. Add a field to MKXPSessionConfig
//   2. Apply it inside mkxp_applySessionConfig() in app_bridge.cpp
//   3. Wire GameSession.configureEngine() on the Swift side

// Force the Pokemon Essentials in-game keyboard scene, overriding
// the iOS soft keyboard. Default false (soft keyboard). Flip on for
// games whose keyboard scene adds custom keys the soft keyboard
// can't drive; `pokemon_input.rb` re-applies the historical
// `USEKEYBOARDTEXTENTRY = false` overrides when this is set.
void mkxp_setUseInGameKeyboard(bool enabled);
bool mkxp_getUseInGameKeyboard(void);
const char *mkxp_getActualEngineVersion(void);
const char *mkxp_getPresentedEngineVersion(void);
const char *mkxp_getActiveBindingSourceRevision(void);
const char *mkxp_getActiveBindingSourceFingerprint(void);
const char *mkxp_getActiveBindingCapabilities(void);
const char *mkxp_getHostCapabilities(void);
MKXPNetworkPolicy mkxp_getNetworkPolicy(void);

// Effective, post-parse runtime configuration attestation. The engine
// publishes exactly one immutable canonical representation per session after
// Config::read and all host/display overrides, but before RGSSThreadData is
// created. resetSessionState returns the state to generation 0 / not ready;
// the first publication is generation 1. A later publication deliberately
// advances the generation so the Swift host rejects the ambiguous session.
#define MKXP_RUNTIME_CONFIGURATION_ATTESTATION_SCHEMA_VERSION 1
void        mkxp_publishRuntimeConfigurationAttestation(
                const char *canonicalRepresentation,
                bool certificationEligible);
bool        mkxp_isRuntimeConfigurationAttestationReady(void);
uint32_t    mkxp_getRuntimeConfigurationAttestationSchemaVersion(void);
uint64_t    mkxp_getRuntimeConfigurationAttestationGeneration(void);
bool        mkxp_isRuntimeConfigurationAttestationCertifiable(void);
const char *mkxp_getRuntimeConfigurationAttestation(void);

void        mkxp_setShowViewportBounds(bool enabled);
bool        mkxp_getShowViewportBounds(void);

void        mkxp_setViewportBoundsColor(float r, float g, float b, float a);
void        mkxp_getViewportBoundsColor(float *r, float *g, float *b, float *a);

// Error routing (Engine -> UI). `SDL_ShowSimpleMessageBox` is a no-op
// on iOS, so errors come through here for the UI to present.

void        mkxp_setErrorMessage(const char *message);

/* Present an error in the host UI and block the calling thread until
 * the user dismisses the alert. iOS only; no-op elsewhere. */
void        mkxp_presentErrorAndWait(const char *message);

/* Called by the host UI when the user dismisses an error alert that
 * may be blocking an engine thread in mkxp_presentErrorAndWait(). */
void        mkxp_signalErrorDismissed(void);

/* Report a fatal error to the host UI, debug log, and termination
 * path. Safe from any thread once the bridge is live. */
void        mkxp_reportFatalError(const char *message);

void        mkxp_installFatalErrorHandlers(void);

typedef void (*mkxp_ErrorMessageCallback)(const char *message, void *userdata);
void        mkxp_setErrorMessageCallback(mkxp_ErrorMessageCallback cb, void *userdata);

// Info-message routing (Engine -> UI). Games call `msgbox` / `p`
// deliberately to show a notice (PE 20+ version banners, plugin
// dialogs) and then keep running. This is NOT an error: the UI
// should present a plain dismissible alert without a legacy app-name restart
// framing. Blocks the engine thread until the user dismisses,
// mirroring mkxp_presentErrorAndWait.

/* Present an informational message in the host UI and block the
 * calling thread until the user dismisses it. iOS only; fires the
 * info callback without blocking elsewhere. */
void        mkxp_presentInfoAndWait(const char *message);

/* Called by the host UI when the user dismisses an info alert that
 * may be blocking an engine thread in mkxp_presentInfoAndWait(). */
void        mkxp_signalInfoDismissed(void);

typedef void (*mkxp_InfoMessageCallback)(const char *message, void *userdata);
void        mkxp_setInfoMessageCallback(mkxp_InfoMessageCallback cb, void *userdata);

// Network consent (Engine <-> UI), for MKXP_NETWORK_GAME_ONLINE sessions.
//   1. The first HTTP request or TCP connection of the session calls
//      `mkxp_requestNetworkConsent()` on the thread that makes it. The
//      callback fires there with the destination ("pastebin.com",
//      "158.69.113.130:9999") and the caller waits.
//   2. The host answers with `mkxp_answerNetworkConsent()` from any thread:
//      at once when the player already decided for this game, or after
//      asking.
//   3. The answer holds for the rest of the session; later connections do not
//      ask again. No callback, a termination request or a session reset
//      answers "not allowed".
typedef void (*mkxp_NetworkConsentCallback)(const char *destination, void *userdata);
void        mkxp_setNetworkConsentCallback(mkxp_NetworkConsentCallback cb, void *userdata);
void        mkxp_answerNetworkConsent(int allowed);
bool        mkxp_requestNetworkConsent(const char *destination);

// What a game that is not drawing is doing, so the player is never left in
// front of a still picture without knowing why.
double      mkxp_getSecondsSinceLastFrame(void);
int         mkxp_isWaitingForNetwork(void);
/* The player does not want to wait for the server any longer: the game gets
 * the same failure as without a connection. */
void        mkxp_cancelNetworkWaits(void);

// Pause / Resume (UI <-> Engine).
//   1. UI calls `mkxp_requestPause()`
//   2. Engine's `mkxp_checkPause()` (called from Graphics blocking
//      points) pauses audio, fires the paused callback, and blocks
//      on a condvar
//   3. UI calls `mkxp_requestResume()` to unblock

void        mkxp_requestPause(void);
void        mkxp_requestResume(void);
void        mkxp_requestAudioRecovery(void);

// iOS presentation gate (UI <-> Engine).
//
// UIKit forbids Metal command submission after the scene resigns active. The
// host first requests a fail-closed admission barrier, then waits for the
// in-flight frame (including compositing) to drain away from MainActor.
// Subsequent frames are rejected until the audio session has been restored and
// the host reopens the gate. begin/end may be nested by Graphics helpers on the
// RGSS thread and must bracket every GPU-producing path.
// The request call never waits for GL/ANGLE and is safe at the UIKit lifecycle
// boundary. Applying its token completes the bounded drain on a worker queue.
enum {
    MKXP_PRESENTATION_APPLY_FAILED = -1,
    MKXP_PRESENTATION_APPLY_SUPERSEDED = 0,
    MKXP_PRESENTATION_APPLY_APPLIED = 1,
};
// Publishes the latest desired state and returns an opaque non-zero token.
// A close rejects new frames/pointers before this nonblocking call returns.
uint64_t    mkxp_requestPresentationState(bool suspended);
// Applies only the exact still-current token. A superseded transaction is not
// an error and must not report lifecycle failure to UIKit. A close waits a
// bounded time for the current frame; a game that needs longer finishes it at
// its next safe point, before it acknowledges the pause. FAILED means a reopen
// was unsafe.
int         mkxp_applyPresentationState(uint64_t desiredStateToken);
bool        mkxp_isPresentationSuspended(void);
bool        mkxp_beginPresentation(void);
// Same ownership for setting the driver up before the game thread exists. The
// app is in front then, but the host may already hold the game paused: nobody
// could reopen the gate until the engine is running. End it with
// mkxp_endPresentation().
void        mkxp_beginRendererSetup(void);
void        mkxp_endPresentation(void);
bool        mkxp_isPresentationOperationActiveOnCurrentThread(void);
// Serializes CAMetalLayer frame/drawable mutations with every RGSS/ANGLE
// producer. begin() includes a bounded GPU drain and holds the admission lock
// until end(); callers must never invoke it from the RGSS thread.
bool        mkxp_beginSurfaceMutation(void);
void        mkxp_endSurfaceMutation(void);
// RGSS-thread checkpoint. If UIKit requested a close or surface mutation,
// drains ANGLE/Metal and completes the matching bounded acknowledgement.
void        mkxp_servicePresentationDrain(void);
void        mkxp_reportGPUQuiesced(void);
void        mkxp_reportGraphicsMetricsApplied(uint64_t generation);
uint64_t    mkxp_getGraphicsMetricsAppliedGeneration(void);
bool        mkxp_pointerIngressCanOpen(void);
// Resource-only critical section; current GL context must still be alive.
// Never execute Ruby or submit frames inside it. Does not reopen presentation.
void        mkxp_beginResourceDisposal(void);
void        mkxp_endResourceDisposal(void);
void        mkxp_beginRendererTeardown(void);
void        mkxp_endRendererTeardown(void);

// Engine-internal: checks for pause request, blocks if needed. NOT for UI.
void        mkxp_checkPause(void);

bool        mkxp_isPauseRequested(void);
bool        mkxp_isPaused(void);

// Snapshot: RGBA pixel buffer captured before blocking. Rows are top-down,
// 4 bytes per pixel, no padding. Empty data or a size outside
// 1...MKXP_SNAPSHOT_MAX_DIMENSION is rejected and clears the snapshot.
#define MKXP_SNAPSHOT_MAX_DIMENSION 8192
void        mkxp_setSnapshot(const unsigned char *data, int width, int height);

// Copy the snapshot into `dest` (must be at least width*height*4 bytes).
// Returns true if a snapshot was available, false if empty.
bool        mkxp_copySnapshotRGBA(unsigned char *dest, int destSize, int *width, int *height);

// Returns the snapshot dimensions without copying. Use to pre-allocate
// the buffer for mkxp_copySnapshotRGBA.
bool        mkxp_getSnapshotSize(int *width, int *height);

// Paused-frame capture (UI <-> Engine), used by the host's in-game menu.
//   1. While the scene is active and RGSS is still presenting, the host calls
//      `mkxp_requestPausedFrameCapture()` immediately before it closes the
//      presentation gate for its own pause. This drops any older snapshot.
//   2. The RGSS owner consumes the request in `mkxp_servicePresentationDrain`
//      for that close: the registered handler reads back the composed game
//      frame at its native resolution (opaque RGBA) and publishes it with
//      `mkxp_setSnapshot`, all before glFinish and the quiescence report.
//   3. While paused, `mkxp_getSnapshotSize` / `mkxp_copySnapshotRGBA` only copy
//      memory: they never touch GL and are safe from any thread.
// A request lives for a single close. Reopening the gate, a resume request
// or `mkxp_cancelPausedFrameCapture()` withdraws one that was never consumed,
// so it can never fire at a later background/inactive drain.
void        mkxp_requestPausedFrameCapture(void);
void        mkxp_cancelPausedFrameCapture(void);
bool        mkxp_isPausedFrameCaptureRequested(void);

// Engine-internal: Graphics registers the RGSS-thread readback (NULL clears
// it). The handler runs with the presentation gate held and must only read.
typedef void (*mkxp_PausedFrameCaptureHandler)(void);
void        mkxp_setPausedFrameCaptureHandler(mkxp_PausedFrameCaptureHandler handler);

// Fires on engine thread when paused (snapshot captured, audio suspended).
typedef void (*mkxp_PausedCallback)(void *userdata);
void        mkxp_setPausedCallback(mkxp_PausedCallback cb, void *userdata);

typedef void (*mkxp_ResumedCallback)(void *userdata);
void        mkxp_setResumedCallback(mkxp_ResumedCallback cb, void *userdata);

typedef void (*mkxp_AudioRecoveryFailedCallback)(
    const char *message, void *userdata);
void        mkxp_setAudioRecoveryFailedCallback(
    mkxp_AudioRecoveryFailedCallback cb, void *userdata);

// One-shot: fires on engine thread after first frame is swapped post-resume
// (or fresh start). UI uses this to fade the snapshot / dismiss loading.
typedef void (*mkxp_FrameRenderedCallback)(void *userdata);
void        mkxp_setFrameRenderedCallback(mkxp_FrameRenderedCallback cb, void *userdata);

// Engine-internal: fires the one-shot frame-rendered signal. NOT for UI.
void        mkxp_signalFrameRendered(void);

// GL context crash detection (set by SDL layer on caught SIGSEGV/SIGBUS).

void        mkxp_setGLContextBroken(void);
bool        mkxp_isGLContextBroken(void);

// Runtime time scale controlled by the host. The ABI uses exact milliscale
// values and fails closed to 1000 for any unsupported request.
void        mkxp_setRuntimeTimeScaleMillis(int milliscale);
int         mkxp_getRuntimeTimeScaleMillis(void);

// Legacy integer ABI retained for source compatibility. It maps only 1 and 2
// to the certified milliscale contract; every other value resets to x1.
void        mkxp_setFastForwardMultiplier(int multiplier);
int         mkxp_getFastForwardMultiplier(void);

// Reset all per-session host-bridge state to engine defaults. Called
// once before each new game launch so values from the previous
// session (fast-forward multiplier and the like) don't leak.
//
// Per-session = bridge fields that vary per game, stored in
// process-static atomics here. Globally-persistent state (viewport
// bounds debug overlay etc., owned by app-level Settings UI) is NOT
// touched.
void        mkxp_resetSessionState(void);

// Debug logging

// Set log file path for this session (NULL/"" to disable).
void        mkxp_setDebugLogPath(const char *path);

// Append a tagged log line (no-op if disabled).
void        mkxp_debugLog(const char *tag, const char *source, const char *message);

// Fast-path predicate so hot-path callers can skip formatting the
// log message entirely when debug logging is off. Approximate: it
// may race with mkxp_setDebugLogPath but that's acceptable for a
// debug facility.
int         mkxp_debugLogEnabled(void);

#ifdef __cplusplus
}
#endif

#if defined(__GNUC__)
#pragma GCC visibility pop
#endif

#endif // IOS_BRIDGE_H
