/*
** main.cpp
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

#include <atomic>

#include <alc.h>

#include <SDL.h>
#include <SDL_image.h>
#include <SDL_sound.h>
#include <SDL_ttf.h>

#include <assert.h>
#include <string.h>
#include <string>
#include <unistd.h>
#include <regex>
#include <cstdlib>
#include <cstring>
#include <climits>
#include <thread>

#include "app_bridge.h"
#include "runtime-session-options.h"
#include "ios_fatal_report.h"
#include "runtime_configuration_attestation.h"
#include <CoreFoundation/CoreFoundation.h>
#include <EGL/egl.h>
#include <SDL_syswm.h>

#include "binding.h"
#include "sharedstate.h"
#include "eventthread.h"
#include "display/graphics.h"
#include "util/debugwriter.h"
#include "util/exception.h"
#include "display/gl/gl-debug.h"
#include "display/gl/gl-fun.h"
#include "display/gl/gl-util.h"

#include "filesystem/filesystem.h"

#include "system/system.h"

#include <Availability.h>
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#include <dispatch/dispatch.h>
#include <pthread.h>
#endif

static void rgssThreadError(RGSSThreadData *rtData, const std::string &msg);
static void showInitError(const std::string &msg);
static bool initANGLE(SDL_Window *win);
static void teardownANGLE();
extern "C" void *mkxp_getANGLENativeLayer(void *sdlWindow);

#if TARGET_OS_IPHONE
static std::string mainBundleRootPath()
{
  CFBundleRef bundle = CFBundleGetMainBundle();
  if (!bundle)
    return std::string();

  CFURLRef url = CFBundleCopyBundleURL(bundle);
  if (!url)
    return std::string();

  UInt8 path[PATH_MAX];
  const bool copied = CFURLGetFileSystemRepresentation(
      url, true, path, sizeof(path));
  CFRelease(url);
  return copied
      ? std::string(reinterpret_cast<const char *>(path))
      : std::string();
}

static std::string attestationString(const char *value)
{
  return value ? std::string(value) : std::string();
}
#endif

class RendererAdmissionScope {
 public:
  RendererAdmissionScope() : active_(false) {}
  ~RendererAdmissionScope() { release(); }

  bool acquire() {
    if (!active_)
      active_ = mkxp_beginPresentation();
    return active_;
  }

  /* Before the RGSS thread exists; see mkxp_beginRendererSetup(). */
  void acquireForSetup() {
    if (active_)
      return;
    mkxp_beginRendererSetup();
    active_ = true;
  }

  void release() {
    if (!active_)
      return;
    mkxp_endPresentation();
    active_ = false;
  }

 private:
  bool active_;
};

static inline const char *glGetStringInt(GLenum name) {
  return (const char *)gl.GetString(name);
}

/* Process-lifetime buffers populated by printGLInfo() once the EGL
 * context is current. Exposed to the app layer via
 * mkxp_getANGLEVersion() / mkxp_getMetalDeviceName() so the SwiftUI
 * debug overlay can show them without re-parsing GL strings. */
static char s_angleVersion[128]    = "unknown";
static char s_metalDeviceName[128] = "unknown";

extern "C" const char *mkxp_getANGLEVersion(void) {
    return s_angleVersion;
}

extern "C" const char *mkxp_getMetalDeviceName(void) {
    return s_metalDeviceName;
}

static void printGLInfo() {
    const std::string renderer(glGetStringInt(GL_RENDERER));
    const std::string version(glGetStringInt(GL_VERSION));
    std::regex rgx("ANGLE \\((.+), ANGLE Metal Renderer: (.+), Version (.+)\\)");

    std::smatch matches;
    if (std::regex_search(renderer, matches, rgx)) {

        Debug() << "Backend           :" << "Metal";
        Debug() << "Metal Device      :" << matches[2] << "(" + matches[1].str() + ")";
        Debug() << "Renderer Version  :" << matches[3].str();

        /* Cache the Metal device name for the debug overlay.
         * matches[2] is the device string (e.g. "Apple A15 GPU"). */
        snprintf(s_metalDeviceName, sizeof(s_metalDeviceName), "%s",
                 matches[2].str().c_str());

        std::smatch vmatches;
        if (std::regex_search(version, vmatches, std::regex("\\(ANGLE (.+) git hash: .+\\)"))) {
            Debug() << "ANGLE Version     :" << vmatches[1].str();
            /* Cache the ANGLE version for the debug overlay. */
            snprintf(s_angleVersion, sizeof(s_angleVersion), "%s",
                     vmatches[1].str().c_str());
        }
    } else {
      Debug() << "Backend      :" << "OpenGL";
      Debug() << "GL Vendor    :" << glGetStringInt(GL_VENDOR);
      Debug() << "GL Renderer  :" << renderer;
      Debug() << "GL Version   :" << version;
      Debug() << "GLSL Version :" << glGetStringInt(GL_SHADING_LANGUAGE_VERSION);
    }

    GLint maxTexSize = 0;
    glGetIntegerv(GL_MAX_TEXTURE_SIZE, &maxTexSize);
    Debug() << "Max Tex Size :" << maxTexSize;
}

/* ANGLE is the only renderer on iOS. The screen FBO is captured
 * once during initANGLE() (typically 0 under Metal) and reused for
 * all sessions, since the window and EGL context persist.
 * Re-querying GL_FRAMEBUFFER_BINDING on subsequent sessions would
 * be unsafe because SharedState::finiInstance deletes all game
 * FBOs and the binding may not be what we expect. */
static GLuint s_screenFBO = 0;
EGLDisplay s_eglDisplay = EGL_NO_DISPLAY;
EGLSurface s_eglSurface = EGL_NO_SURFACE;
EGLContext s_eglContext = EGL_NO_CONTEXT;

/* Thin wrappers over EGL that preserve the old SDL_GL_* signatures.
 * `ctx` is a sentinel: the EGL context pointer cast to SDL_GLContext
 * so it can be stored in the RGSSThreadData struct. */
static void mkxpGL_MakeCurrent(SDL_Window * /*win*/, SDL_GLContext ctx) {
    if (ctx)
        eglMakeCurrent(s_eglDisplay, s_eglSurface, s_eglSurface, s_eglContext);
    else
        eglMakeCurrent(s_eglDisplay, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
}

// Query the EGL surface for real pixel dimensions. SDL_GL_GetDrawableSize
// would return logical points under ANGLE (no SDL GL context is bound).
void mkxpGL_GetDrawableSize(SDL_Window * /*win*/, int *w, int *h) {
    EGLint eglW = 0, eglH = 0;
    eglQuerySurface(s_eglDisplay, s_eglSurface, EGL_WIDTH, &eglW);
    eglQuerySurface(s_eglDisplay, s_eglSurface, EGL_HEIGHT, &eglH);
    if (w) *w = eglW;
    if (h) *h = eglH;
}

/* Single-shot RGSS thread.
 *
 * Runs the game session once and exits. Once the user returns to
 * the Library, the engine is fully torn down and the user must
 * close + reopen FGplay to play another game (per App Store
 * guideline 2.5.1, we can't terminate the process programmatically).
 *
 * Ruby's VM has process-global state (signal handlers, atexit,
 * parser, symbol table) that doesn't unwind cleanly via
 * `ruby_cleanup`, so even if the persistent-thread architecture
 * worked we couldn't ruby_init twice in one process. Single-shot
 * matches what actually happens at runtime. */
static void rgssThreadError(RGSSThreadData *rtData, const std::string &msg);
static void rgssThreadShutdown(RGSSThreadData *threadData);
#if TARGET_OS_IPHONE
/*
 * A CAMetalLayer obtained through SDL/UIKit can leave a CoreAnimation
 * transaction in the RGSS pthread's TLS even after the renderer has been
 * detached.  Letting that pthread return makes CoreAnimation commit the
 * transaction from _pthread_tsd_cleanup; UIKit then aborts because Auto
 * Layout is running off the main thread.  iOS only supports one Ruby session
 * per process, so keep the now inert worker parked after its complete engine
 * shutdown and let the UIKit host remain alive on the main thread.
 */
static std::atomic<bool> s_rgssThreadQuiesced{false};
#endif

extern "C" void mkxp_noteRgssThreadFailure(void *userdata, const char *message) {
  if (!userdata)
    return;
  const char *detail =
      message ? message : "An unexpected error occurred.";
#if TARGET_OS_IPHONE
  mkxp_presentErrorAndWait(detail);
#endif
  rgssThreadError(static_cast<RGSSThreadData *>(userdata), detail);
}

extern "C" void mkxp_rgssThreadShutdownAfterFailure(void *userdata) {
  if (!userdata)
    return;
  rgssThreadShutdown(static_cast<RGSSThreadData *>(userdata));
}

static void rgssThreadShutdown(RGSSThreadData *threadData) {
  ALCcontext *alcCtx = threadData->alcCtx;
  // Destructors release textures, framebuffers and shader resources. Keep the
  // special teardown ownership active for that complete interval so UIKit
  // cannot mutate/destroy CAMetalLayer in parallel.
  mkxp_beginRendererTeardown();
  if (SharedState::instance) {
    shState->graphics().detachAllDisposables();
    alcMakeContextCurrent(alcCtx);
    SharedState::finiInstance();
  }
  mkxpGL_MakeCurrent(threadData->window, NULL);
  mkxp_endRendererTeardown();
  alcMakeContextCurrent(NULL);
}

static int rgssThreadFunImpl(void *userdata) {
  RGSSThreadData *threadData = static_cast<RGSSThreadData *>(userdata);

  mkxpGL_MakeCurrent(threadData->window, threadData->glContext);

  RendererAdmissionScope initializationAdmission;
  while (!initializationAdmission.acquire()) {
    mkxp_servicePresentationDrain();
    mkxp_checkPause();
    if (threadData->rqTerm || mkxp_isTerminateRequested())
      return 0;
    SDL_Delay(1);
  }

  /* Set the screen framebuffer ID and reset the binding tracker. */
  FBO::screenFramebufferID = FBO::ID(s_screenFBO);
  gl.BindFramebuffer(GL_FRAMEBUFFER, FBO::screenFramebufferID.gl);
  FBO::boundFramebufferID = FBO::screenFramebufferID;

  /* AL context; activate on this thread. */
  ALCcontext *alcCtx = threadData->alcCtx;
  alcMakeContextCurrent(alcCtx);

  SharedState::initInstance(threadData);
  initializationAdmission.release();
  mkxp_servicePresentationDrain();

  mkxp_setGameReady();

#ifdef MKXPZ_BUILD_XCODE
  /* Log which Ruby this session dispatches to before any Ruby code
   * runs. Useful for verifying that `mkxp_setActiveRubyVersion()`
   * from the host side reaches the right per-version binding. */
  {
      const char *label = "3.1 (legacy direct-link)";
      switch (mkxp_getActiveRubyVersion()) {
      case MKXP_RUBY_18: label = "1.8 (mkxp18-merged.o)"; break;
      case MKXP_RUBY_19: label = "1.9 (mkxp19-merged.o)"; break;
      case MKXP_RUBY_30: label = "3.1 (3.0 detected, routed to 3.1+Legacy)"; break;
      case MKXP_RUBY_31: label = "3.1 (mkxp31-merged.o)"; break;
      case MKXP_RUBY_UNSET: default: label = "3.1 (legacy, UNSET fallback)"; break;
      }
      mkxp_debugLog("RUBY", "main.cpp", label);
  }
#endif

  /* Run game scripts.
   *
   * Dispatch through `getActiveScriptBinding()` (binding.h) instead
   * of the global `scriptBinding` directly so the host's
   * `mkxp_setActiveRubyVersion()` setting picks which Ruby
   * interpreter runs. The default keeps using the legacy 3.1
   * binding via the global pointer; other versions go through the
   * per-version `_mkxp_get_script_binding_NN()` entry points
   * exported by their merged .o files. */
  getActiveScriptBinding()->execute();

  rgssThreadShutdown(threadData);

  threadData->ethread->requestTerminate();

  return 0;
}

int rgssThreadFun(void *userdata) {
#if TARGET_OS_IPHONE
  const int status = mkxp_guardedRgssThreadMain(userdata, rgssThreadFunImpl);
  s_rgssThreadQuiesced.store(true, std::memory_order_release);
  for (;;) {
    pause();
  }
  return status;
#else
  return rgssThreadFunImpl(userdata);
#endif
}

static void printRgssVersion(int ver) {
  const char *const makers[] = {"", "XP", "VX", "VX Ace"};

  char buf[128];
  snprintf(buf, sizeof(buf), "RGSS version %d (RPG Maker %s)", ver,
           makers[ver]);

  Debug() << buf;
}

static void initSyntaxTransform(Config &conf) {
#ifdef MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES
  extern unsigned int mkxp_syntax_transform_target_ruby_version_major, mkxp_syntax_transform_target_ruby_version_minor, mkxp_syntax_transform_target_ruby_version_teeny;
#endif // MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES

  // Host-bridge override. FGplay sets this per-game so
  // syntaxTransform doesn't have to live inside mkxp.json (which is
  // meant to mirror the developer's engine-config layer; mixing
  // host-managed keys in there bleeds into mkxp.original.json
  // snapshots and the per-game-defaults UI). When the bridge is
  // MKXP_SYNTAX_TRANSFORM_UNSET (the default), use whatever
  // Config::read produced from mkxp.json so desktop / test-harness
  // builds behave exactly as before.
  MKXPSyntaxTransformMode hostMode = mkxp_getSyntaxTransformMode();
  if (hostMode != MKXP_SYNTAX_TRANSFORM_UNSET)
    conf.syntaxTransform = hostMode;

  char buf[128];

  switch (conf.syntaxTransform) {
    case MKXP_SYNTAX_TRANSFORM_UNSET:        // unreachable post-override; treat as disabled
    case MKXP_SYNTAX_TRANSFORM_DISABLED:
    default:
      conf.syntaxTransformCustomVersionMajor = INT_MAX;
      conf.syntaxTransformCustomVersionMinor = INT_MAX;
      conf.syntaxTransformCustomVersionTeeny = INT_MAX;
      snprintf(buf, sizeof(buf), "Disabled");
      break;
    case MKXP_SYNTAX_TRANSFORM_CUSTOM:
      conf.syntaxTransformCustomVersionMajor = std::max(0, conf.syntaxTransformCustomVersionMajor);
      conf.syntaxTransformCustomVersionMinor = std::max(0, conf.syntaxTransformCustomVersionMinor);
      conf.syntaxTransformCustomVersionTeeny = std::max(0, conf.syntaxTransformCustomVersionTeeny);
      snprintf(buf, sizeof(buf), "Ruby %u.%u.%u", conf.syntaxTransformCustomVersionMajor, conf.syntaxTransformCustomVersionMinor, conf.syntaxTransformCustomVersionTeeny);
      break;
    case MKXP_SYNTAX_TRANSFORM_LEGACY:
      conf.syntaxTransformCustomVersionMajor = 1;
      conf.syntaxTransformCustomVersionMinor = conf.rgssVersion >= 3 ? 9 : 8;
      conf.syntaxTransformCustomVersionTeeny = conf.rgssVersion >= 3 ? 2 : 1;
      snprintf(buf, sizeof(buf), "Compatibility mode (Ruby %u.%u.%u)", conf.syntaxTransformCustomVersionMajor, conf.syntaxTransformCustomVersionMinor, conf.syntaxTransformCustomVersionTeeny);
      break;
  }

#ifdef MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES
  mkxp_syntax_transform_target_ruby_version_major = conf.syntaxTransformCustomVersionMajor == INT_MAX ? -1 : conf.syntaxTransformCustomVersionMajor;
  mkxp_syntax_transform_target_ruby_version_minor = conf.syntaxTransformCustomVersionMinor == INT_MAX ? -1 : conf.syntaxTransformCustomVersionMinor;
  mkxp_syntax_transform_target_ruby_version_teeny = conf.syntaxTransformCustomVersionTeeny == INT_MAX ? -1 : conf.syntaxTransformCustomVersionTeeny;
  Debug() << "Syntax transform:" << buf;
#else
  // The user configured a syntax-transform mode but this build was
  // compiled against an unpatched Ruby runtime. The setting has no
  // effect; make it loud in the logs so the mismatch doesn't look
  // like a silent misconfiguration.
  if (conf.syntaxTransform != MKXP_SYNTAX_TRANSFORM_DISABLED)
    Debug() << "Syntax transform: requested" << buf << "but patches"
               " are not compiled in (MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES"
               " undefined); setting will be ignored.";
#endif // MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES
}

static void rgssThreadError(RGSSThreadData *rtData, const std::string &msg) {
  rtData->rgssErrorMsg = msg;
#if !TARGET_OS_IPHONE
  mkxp_setErrorMessage(msg.c_str());
#endif
  rtData->ethread->requestTerminate();
}

static void showInitError(const std::string &msg) {
  Debug() << msg;
#if TARGET_OS_IPHONE
  mkxp_reportFatalError(msg.c_str());
#else
  SDL_ShowSimpleMessageBox(SDL_MESSAGEBOX_ERROR, "mkxp-z", msg.c_str(), 0);
#endif
}

// Initialize SDL and its subsidiary libs in the order they depend on
// each other: SDL core (video+controller+timer) -> user events ->
// SDL_image -> SDL_ttf -> SDL_sound. If anything fails, tear down
// the previous ones before returning false so the process leaves
// no resources dangling even on init failure.
//
// Returns true on full success. On failure the caller should return
// from main() - an error message box has already been shown via
// showInitError().
static bool initSDLLibs() {
  if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMECONTROLLER | SDL_INIT_TIMER) < 0) {
    showInitError(std::string("Error initializing SDL: ") + SDL_GetError());
    return false;
  }

  if (!EventThread::allocUserEvents()) {
    showInitError("Error allocating SDL user events");
    SDL_Quit();
    return false;
  }

  const int imgFlags = IMG_INIT_PNG | IMG_INIT_JPG;
  if (IMG_Init(imgFlags) != imgFlags) {
    showInitError(std::string("Error initializing SDL_image: ") + SDL_GetError());
    SDL_Quit();
    return false;
  }

  if (TTF_Init() < 0) {
    showInitError(std::string("Error initializing SDL_ttf: ") + SDL_GetError());
    IMG_Quit();
    SDL_Quit();
    return false;
  }

  if (Sound_Init() == 0) {
    showInitError(std::string("Error initializing SDL_sound: ") + Sound_GetError());
    TTF_Quit();
    IMG_Quit();
    SDL_Quit();
    return false;
  }

  return true;
}

// Reverse order of initSDLLibs. Safe to call even if only some libs
// were initialized. The atomic gate makes every main/exception/init-failure
// path converge here without executing a second library teardown.
static std::atomic<bool> s_sdlLibrariesShutdown{false};
static void shutdownSDLLibs() noexcept {
  if (s_sdlLibrariesShutdown.exchange(true, std::memory_order_acq_rel))
    return;
  Sound_Quit();
  TTF_Quit();
  IMG_Quit();
  SDL_Quit();
}

#if TARGET_OS_IPHONE
extern "C" SDL_Window *mkxp_createWindowBehindHost(const char *title, int width,
                                                   int height, Uint32 flags);
#endif

/* Create the persistent SDL window. No SDL_WINDOW_OPENGL flag
 * because ANGLE uses a plain CALayer (not a CAEAGLLayer) as its
 * native window. Returns nullptr on failure after posting an error. */
static SDL_Window *createPersistentWindow(const Config &initConf) {
  Uint32 winFlags = SDL_WINDOW_INPUT_FOCUS | SDL_WINDOW_ALLOW_HIGHDPI;

  /* Allow all orientations. Without this, SDL infers supported
   * orientations from the window w/h: a landscape-shaped game
   * (e.g. 640x480) would lock the window to landscape only,
   * preventing portrait gameplay. */
  SDL_SetHint(SDL_HINT_ORIENTATIONS,
              "Portrait LandscapeLeft LandscapeRight");

#if TARGET_OS_IPHONE
  SDL_Window *win = mkxp_createWindowBehindHost(
      initConf.windowTitle.c_str(), initConf.defScreenW,
      initConf.defScreenH, winFlags);
#else
  SDL_Window *win = SDL_CreateWindow(
      initConf.windowTitle.c_str(), SDL_WINDOWPOS_UNDEFINED,
      SDL_WINDOWPOS_UNDEFINED, initConf.defScreenW,
      initConf.defScreenH, winFlags);
#endif

  if (!win)
    showInitError(std::string("Error creating window: ") + SDL_GetError());

  return win;
}

/* Initialize ANGLE and yield the EGL context pointer. Must be called
 * from the main thread; the RGSS thread claims the context at session
 * start. Returns nullptr on failure. */
static SDL_GLContext createPersistentGL(SDL_Window *win) {
  if (!initANGLE(win))
    return nullptr;

  /* Use the EGL context pointer as a non-null sentinel so
   * mkxpGL_MakeCurrent can distinguish bind from unbind. */
  SDL_GLContext ctx = (SDL_GLContext)s_eglContext;

  /* Release from main thread - the RGSS thread will claim it.
   * EGL contexts can only be current on one thread at a time. */
  mkxpGL_MakeCurrent(win, NULL);
  Debug() << "Using ANGLE (Metal)";
  return ctx;
}

/* Open the default OpenAL device and create a context on it. The
 * device pointer is written to *outDev; the context to *outCtx.
 * Returns false on failure. */
static bool createPersistentAudio(ALCdevice **outDev, ALCcontext **outCtx) {
  ALCdevice *dev = alcOpenDevice(0);
  if (!dev) {
    showInitError("Could not detect an available audio device.");
    return false;
  }

#ifndef ALC_OUTPUT_LIMITER_SOFT
#define ALC_OUTPUT_LIMITER_SOFT 0x199A
#endif
#if TARGET_OS_IPHONE
  const bool enableOutputLimiter = mkxp_copyRuntimeSessionOptions().audioOutputLimiter;
#else
  const bool enableOutputLimiter =
      std::getenv("MKXPZ_AUDIO_OUTPUT_LIMITER") &&
      std::strcmp(std::getenv("MKXPZ_AUDIO_OUTPUT_LIMITER"), "0") != 0;
#endif
  const bool hasOutputLimiter =
      alcIsExtensionPresent(dev, "ALC_SOFT_output_limiter") == ALC_TRUE;
  const ALCint limiterAttributes[] = {
      ALC_OUTPUT_LIMITER_SOFT, ALC_TRUE, 0
  };
  ALCcontext *ctx = alcCreateContext(
      dev, enableOutputLimiter && hasOutputLimiter ? limiterAttributes : 0);
  if (!ctx) {
    alcCloseDevice(dev);
    showInitError("Could not create the OpenAL audio context.");
    return false;
  }
  alcMakeContextCurrent(ctx);

  Debug() << "RPGMR_HELPER_CAPABILITY audio_quality_policy_v1";
  Debug() << "OpenAL output limiter:"
          << (enableOutputLimiter && hasOutputLimiter ? "enabled" : "unavailable");

  *outDev = dev;
  *outCtx = ctx;
  return true;
}

/* Join RGSS away from UIKit's main thread. SDL_WaitThread performs a pthread
 * join and therefore includes Objective-C/CoreAnimation thread-local cleanup;
 * doing it on main both freezes SwiftUI and used to overlap the premature
 * reparenting of SDL's UIView. */
static void waitForRGSSThreadExit(SDL_Thread *&rgssThread) {
  if (!rgssThread)
    return;

  mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_JOINING_RGSS);
#if TARGET_OS_IPHONE
  int iterations = 0;
  bool reportedStall = false;
  while (!s_rgssThreadQuiesced.load(std::memory_order_acquire)) {
    if (!reportedStall && iterations >= 1000) {
      reportedStall = true;
      mkxp_setEngineHung();
      mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_STALLED);
      Debug() << "[Teardown] RGSS did not quiesce within 10 seconds;"
                 " continuing the non-blocking wait";
    }
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    ++iterations;
  }

  /* Deliberately do not SDL_WaitThread here.  The single-shot iOS RGSS
   * worker is parked after releasing SharedState, OpenAL and its GL context;
   * joining it would require pthread exit and reproduce the UIKit TLS crash
   * described above. */
  rgssThread = nullptr;
  Debug() << "[Teardown] RGSS thread quiesced after"
          << iterations * 10 << "ms";
#else
  std::atomic<bool> joined{false};
  SDL_Thread *threadToJoin = rgssThread;
  std::thread joiner([threadToJoin, &joined] {
    SDL_WaitThread(threadToJoin, nullptr);
    joined.store(true, std::memory_order_release);
  });

  int iterations = 0;
  bool reportedStall = false;
  while (!joined.load(std::memory_order_acquire)) {
    if (!reportedStall && iterations >= 1000) {
      reportedStall = true;
      mkxp_setEngineHung();
      mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_STALLED);
      Debug() << "[Teardown] RGSS did not exit within 10 seconds;"
                 " continuing the non-blocking wait";
    }
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    ++iterations;
  }

  joiner.join();
  rgssThread = nullptr;
  Debug() << "[Teardown] RGSS thread fully exited after"
          << iterations * 10 << "ms";
#endif
}

static void waitForSurfaceDetachment() {
  mkxp_reportEngineTeardownStage(
      MKXP_TEARDOWN_WAITING_FOR_SURFACE_DETACHMENT);
  mkxp_requestSurfaceDetachment();

  int iterations = 0;
  bool reportedStall = false;
  while (!mkxp_isSurfaceDetached()) {
    if (!reportedStall && iterations >= 1000) {
      reportedStall = true;
      mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_STALLED);
      Debug() << "[Teardown] SwiftUI did not detach the SDL surface within"
                 " 10 seconds; continuing the safe wait";
    }
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    ++iterations;
  }

  Debug() << "[Teardown] SwiftUI surface detached after"
          << iterations * 10 << "ms";
}

/* EngineHost owns the process-wide engine resources (window, EGL
 * context, OpenAL device/context, RGSS thread). Lifecycle:
 * init() -> runSession() -> shutdown(). The three phases must be
 * called in that order; init() returning false clears any partially owned
 * resources, and the idempotent shutdown may still be called to enforce the
 * final host/SDL teardown boundary.
 * Single-shot: once runSession returns, the engine is dead and the
 * user has to relaunch FGplay to play another game. */
class EngineHost {
public:
  bool init(int argc, char *argv[]);
  void runSession(int argc, char *argv[]);
  void shutdown();

private:
  SDL_Window      *persistWin_    = nullptr;
  SDL_GLContext    persistGLCtx_  = nullptr;
  ALCdevice       *persistAlcDev_ = nullptr;
  ALCcontext      *persistAlcCtx_ = nullptr;
  SDL_Thread      *rgssThread_    = nullptr;
  SDL_DisplayMode  displayMode_{};
  char             dataDir_[512]{};
};

bool EngineHost::init(int argc, char *argv[]) {
#if TARGET_OS_IPHONE
  mkxp_installFatalErrorHandlers();
#endif
  /* FIRST LAUNCH: wait for Library UI before SDL_Init. SDL_Init
   * creates a window that would cover the Library UI, so we wait
   * for the user to pick a game first. */
  const char *selectedPath = mkxp_waitForGamePath();
  if (selectedPath && selectedPath[0])
    snprintf(dataDir_, sizeof(dataDir_), "%s", selectedPath);

  SDL_SetHint(SDL_HINT_VIDEO_MINIMIZE_ON_FOCUS_LOSS, "0");
  SDL_SetHint(SDL_HINT_ACCELEROMETER_AS_JOYSTICK, "0");
  SDL_SetHint(SDL_HINT_OPENGL_ES_DRIVER, "1");
  SDL_SetHint(SDL_HINT_IME_SHOW_UI, "1");

  if (!initSDLLibs())
    return false;

  /* Working directory for the first game (needed to read Config). */
  mkxp_fs::setCurrentDirectory(dataDir_);

  Config initConf;
  initConf.read(argc, argv);

  persistWin_ = createPersistentWindow(initConf);
  if (!persistWin_) {
    shutdownSDLLibs();
    return false;
  }

  persistGLCtx_ = createPersistentGL(persistWin_);
  if (!persistGLCtx_) {
    SDL_DestroyWindow(persistWin_);
    persistWin_ = nullptr;
    shutdownSDLLibs();
    return false;
  }

  if (!createPersistentAudio(&persistAlcDev_, &persistAlcCtx_)) {
    teardownANGLE();
    SDL_DestroyWindow(persistWin_);
    persistWin_ = nullptr;
    persistGLCtx_ = nullptr;
    shutdownSDLLibs();
    return false;
  }

  SDL_GetDisplayMode(0, 0, &displayMode_);

  return true;
}

void EngineHost::runSession(int argc, char *argv[]) {
  Config conf;
  conf.read(argc, argv);

#if TARGET_OS_IPHONE
  /* Games such as Nova and Relict ship their own SoundFont and keep it. A
   * project without one (notably Realidea) receives the pinned, redistributable
   * GeneralUser GS asset bundled by the host so MIDI never depends on a dylib
   * or a mutable download at runtime. */
  if (conf.midi.soundFont.empty())
    conf.midi.soundFont =
        mkxp_fs::getPathForAsset("SoundFonts/GeneralUser-GS", "sf2");

  /* `PHYSFS_mount(".")` is fragile on a real device: Foundation, SDL and
   * PhysFS can observe equivalent /var and /private/var cwd spellings. Keep
   * the exact absolute root that successfully loaded Game.ini and hand that
   * stable path to the RGSS filesystem instead. */
  conf.sessionGameRoot = mkxp_fs::getCurrentDirectory();
  if (conf.sessionGameRoot.empty()) {
    showInitError("Unable to resolve the selected game's directory");
    return;
  }
#endif

  /* F1 belongs to the running game on iOS. The host app has its own protected
   * settings button, so letting mkxp-z intercept F1 here would open the engine
   * settings path before Pokemon Essentials can observe the scancode. */
  conf.enableSettings = false;

  const int hostFixedFramerate = mkxp_getFixedFramerate();
  if (hostFixedFramerate > 0) {
    conf.fixedFramerate = hostFixedFramerate;
    conf.syncToRefreshrate = false;
  }

  if (conf.windowTitle.empty())
    conf.windowTitle = conf.game.title;

  assert(conf.rgssVersion >= 1 && conf.rgssVersion <= 3);
  printRgssVersion(conf.rgssVersion);
  mkxp_publishRGSSVersion(conf.rgssVersion);

  initSyntaxTransform(conf);

  SDL_SetWindowTitle(persistWin_, conf.windowTitle.c_str());

  if (!displayMode_.refresh_rate)
    conf.syncToRefreshrate = false;

  const double displayScalingFactor = mkxp_sys::getScalingFactor();

#if TARGET_OS_IPHONE
  const auto runtimeOptions = mkxp_copyRuntimeSessionOptions();
  RuntimeConfigurationAttestationContext attestationContext;
  attestationContext.gameRoot = conf.sessionGameRoot;
  attestationContext.saveRoot =
      attestationString(mkxp_getUserDataDirectory());
  attestationContext.runtimeRoot =
      attestationString(mkxp_getManagedConfigDir());
  attestationContext.bundleRoot = mainBundleRootPath();
  attestationContext.displayRefreshRate = displayMode_.refresh_rate;
  attestationContext.displayScalingFactor = displayScalingFactor;
  attestationContext.selectedRubyVariant =
      static_cast<int>(mkxp_getActiveRubyVersion());
  attestationContext.verticalAlignment =
      static_cast<int>(mkxp_getVerticalAlignment());
  attestationContext.postloadEnabled = mkxp_getPostloadEnabled();
  attestationContext.useInGameKeyboard =
      mkxp_getUseInGameKeyboard();
  attestationContext.networkPolicy =
      static_cast<int>(runtimeOptions.certifiedOffline
          ? MKXP_NETWORK_CERTIFIED_OFFLINE
          : runtimeOptions.gameOnline ? MKXP_NETWORK_GAME_ONLINE
                                      : MKXP_NETWORK_DEFAULT);
  attestationContext.certifiedProfileIdentifier =
      runtimeOptions.certifiedProfile;
  attestationContext.gameContentFingerprint =
      attestationString(mkxp_getGameContentFingerprint());
  attestationContext.audioOutputLimiter =
      runtimeOptions.audioOutputLimiter ? "1" : "0";
  attestationContext.audioEffectResampler =
      runtimeOptions.audioEffectResampler;
  attestationContext.audioDiagnostics =
      runtimeOptions.audioDiagnostics ? "1" : "0";
  attestationContext.actualEngineVersion =
      attestationString(mkxp_getActualEngineVersion());
  attestationContext.presentedEngineVersion =
      attestationString(mkxp_getPresentedEngineVersion());
  attestationContext.bindingSourceRevision =
      attestationString(mkxp_getActiveBindingSourceRevision());
  attestationContext.bindingSourceFingerprint =
      attestationString(mkxp_getActiveBindingSourceFingerprint());
  attestationContext.bindingCapabilities =
      attestationString(mkxp_getActiveBindingCapabilities());
  attestationContext.hostCapabilities =
      attestationString(mkxp_getHostCapabilities());
  attestationContext.angleVersion =
      attestationString(mkxp_getANGLEVersion());
  attestationContext.metalDeviceName =
      attestationString(mkxp_getMetalDeviceName());
  attestationContext.initialRuntimeTimeScaleMillis =
      mkxp_getRuntimeTimeScaleMillis();

  const RuntimeConfigurationAttestationDocument attestation =
      RuntimeConfigurationAttestation::build(
          conf, attestationContext);
  mkxp_publishRuntimeConfigurationAttestation(
      attestation.canonicalRepresentation.c_str(),
      attestation.certificationEligible);
#endif

  EventThread eventThread;

  RGSSThreadData rtData(&eventThread, argv[0], persistWin_, persistAlcDev_,
                        persistAlcCtx_, displayMode_.refresh_rate,
                        displayScalingFactor, conf, persistGLCtx_);

  int winW, winH, drwW, drwH;
  SDL_GetWindowSize(persistWin_, &winW, &winH);
  mkxpGL_GetDrawableSize(persistWin_, &drwW, &drwH);
  rtData.windowSizeUpdateMsg.post(
      RGSSThreadData::WindowSizeUpdate(
          Vec2i(winW, winH),
          Vec2i(drwW, drwH)));

  rtData.bindingUpdateMsg.post(loadBindings(conf));

  SDL_FlushEvents(SDL_FIRSTEVENT, SDL_LASTEVENT);

  /* 16 MB virtual stack. Ruby 1.8 / 1.9 use a conservative GC that
   * walks the entire machine stack on every collection and copies
   * the live stack into a fiber buffer on every Fiber switch
   * (cont_save_machine_stack memcpys machine_stack_start -
   * machine_stack_end). Deep RGSS3 games (MOG title plugins, Window
   * class hierarchy, fibers from Show Choices) regularly need 4-8 MB
   * of live stack; the previous 1 MB cap caused SP to drop into the
   * stack guard page mid-fiber-switch, surfacing as either an xzone
   * malloc trap or an ASan memcpy out-of-bounds depending on heap
   * layout. iOS commits stack pages lazily so the 16 MB only costs
   * virtual address space, not physical RAM. */
#if TARGET_OS_IPHONE
  s_rgssThreadQuiesced.store(false, std::memory_order_release);
#endif
  rgssThread_ = SDL_CreateThreadWithStackSize(rgssThreadFun, "rgss",
                                               16 * 1024 * 1024, &rtData);

  /* Run event processing until the game ends. */
  eventThread.process(rtData);

  /* Ask the RGSS thread to stop, then wait for it. */
  rtData.rqTerm.set();
  mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_WAITING_FOR_RGSS);

  if (!rtData.rgssErrorMsg.empty()) {
    Debug() << rtData.rgssErrorMsg;
#if !TARGET_OS_IPHONE
    mkxp_setErrorMessage(rtData.rgssErrorMsg.c_str());
#endif
  }

  waitForRGSSThreadExit(rgssThread_);

  eventThread.cleanup();

  Debug() << "Game session ended.";
  mkxp_setEngineTerminated();
}

void EngineHost::shutdown() {
  if (persistGLCtx_) {
    /* persistGLCtx_ is the EGLContext sentinel returned by
     * createPersistentGL(), not an SDL-owned GL context. Passing it to
     * SDL_GL_DeleteContext calls UIKit_GL_DeleteContext with an invalid
    * object and aborts after an otherwise clean RGSS shutdown. */
    mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_DESTROYING_RENDERER);
    mkxp_beginRendererTeardown();
    teardownANGLE();
    mkxp_endRendererTeardown();
    persistGLCtx_ = nullptr;
  }
  alcMakeContextCurrent(NULL);
  if (persistAlcCtx_) {
    alcDestroyContext(persistAlcCtx_);
    persistAlcCtx_ = nullptr;
  }
  if (persistAlcDev_) {
    alcCloseDevice(persistAlcDev_);
    persistAlcDev_ = nullptr;
  }
  if (persistWin_) {
    SDL_DestroyWindow(persistWin_);
    persistWin_ = nullptr;
  }
}

static void shutdownEngineHostAndSDLOnMain(void *context) noexcept {
  auto *host = static_cast<EngineHost *>(context);
  waitForSurfaceDetachment();
#if TARGET_OS_IPHONE
  /* The MainActor callback has restored SDL's root view to its hidden UIWindow,
   * but UIKit needs one run-loop turn to finish that hierarchy transition.
   * Destroying the controller in the same callback produces an unbalanced
   * appearance-transition diagnostic and can poison the following scene
   * launch. RGSS has already joined, so this bounded settle cannot race Ruby. */
  CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.016, false);
#endif
  try {
    host->shutdown();
  } catch (const std::exception &e) {
    Debug() << "Engine host shutdown failed:" << e.what();
  } catch (...) {
    Debug() << "Engine host shutdown failed with an unknown exception";
  }

  // Keep progressing toward the final callback even if host teardown failed.
  // shutdownSDLLibs() is noexcept and atomically idempotent.
  mkxp_reportEngineTeardownStage(MKXP_TEARDOWN_DESTROYING_SDL);
  shutdownSDLLibs();
}

static void completeEngineHostTeardown(EngineHost &host) noexcept {
#if TARGET_OS_IPHONE
  // SDL's UIKit backend owns UIWindow/UIView state. SwiftUI may request
  // termination from any executor, but UIKit destruction must complete on
  // the process main thread before the host surface is dismissed.
  if (pthread_main_np()) {
    shutdownEngineHostAndSDLOnMain(&host);
  } else {
    dispatch_sync_f(dispatch_get_main_queue(), &host,
                    shutdownEngineHostAndSDLOnMain);
  }
#else
  shutdownEngineHostAndSDLOnMain(&host);
#endif
  // This callback is idempotent and deliberately remains the final operation
  // for normal exits and every exception path.
  mkxp_setEngineTeardownCompleted();
}

/* SDL's UIKit delegate treats a return from SDL_main as the end of the
 * application and calls exit(), even though our SwiftUI library is still a
 * perfectly valid scene underneath the game surface.  A completed RGSS
 * session is deliberately single-shot because MRI cannot be initialized a
 * second time safely in this process, but ending that session must never end
 * the iOS application.  Keep the SDL entry point alive after the coordinated
 * teardown so UIKit can reveal and continue servicing the library.
 *
 * SDL versions differ on whether SDL_main runs on the process main thread or
 * on a dedicated launcher thread.  Pump CoreFoundation when it is the main
 * thread; otherwise park the launcher without consuming CPU while UIKit keeps
 * owning its normal run loop.  iOS terminates the process itself when the user
 * closes the app, so this function intentionally has no return path. */
static int preserveIOSApplicationAfterEngineExit(int status) {
#if TARGET_OS_IPHONE
  Debug() << "Engine entry point parked; UIKit library remains active."
          << "Session status:" << status;
  if (pthread_main_np()) {
    for (;;)
      CFRunLoopRun();
  }

  for (;;)
    pause();
#else
  return status;
#endif
}

int main(int argc, char *argv[]) {
  EngineHost host;
  try {
    if (!host.init(argc, argv)) {
      completeEngineHostTeardown(host);
      return preserveIOSApplicationAfterEngineExit(0);
    }
    host.runSession(argc, argv);

    Debug() << "Shutting down.";
    completeEngineHostTeardown(host);
    return preserveIOSApplicationAfterEngineExit(0);
  } catch (const Exception &exc) {
    Debug() << "FATAL uncaught Exception:" << exc.msg;
#if TARGET_OS_IPHONE
    mkxp_reportFatalError(exc.msg.c_str());
#endif
    completeEngineHostTeardown(host);
    return preserveIOSApplicationAfterEngineExit(1);
  } catch (const std::exception &e) {
    Debug() << "FATAL uncaught std::exception:" << e.what();
#if TARGET_OS_IPHONE
    mkxp_reportFatalError(e.what());
#endif
    completeEngineHostTeardown(host);
    return preserveIOSApplicationAfterEngineExit(1);
  } catch (...) {
    Debug() << "FATAL unknown exception caught";
#if TARGET_OS_IPHONE
    mkxp_reportFatalError("An unexpected engine error occurred.");
#endif
    completeEngineHostTeardown(host);
    return preserveIOSApplicationAfterEngineExit(1);
  }
}

static bool initANGLE(SDL_Window *win) {
  s_eglDisplay = eglGetDisplay(EGL_DEFAULT_DISPLAY);
  if (s_eglDisplay == EGL_NO_DISPLAY) {
    showInitError("ANGLE: eglGetDisplay failed");
    return false;
  }

  EGLint major, minor;
  if (!eglInitialize(s_eglDisplay, &major, &minor)) {
    showInitError("ANGLE: eglInitialize failed");
    return false;
  }
  Debug() << "ANGLE: EGL" << major << "." << minor;

  EGLint configAttribs[] = {
    EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
    EGL_SURFACE_TYPE,    EGL_WINDOW_BIT,
    EGL_RED_SIZE,        8,
    EGL_GREEN_SIZE,      8,
    EGL_BLUE_SIZE,       8,
    EGL_ALPHA_SIZE,      8,
    EGL_DEPTH_SIZE,      0,
    EGL_STENCIL_SIZE,    0,
    EGL_NONE
  };
  EGLConfig eglConfig;
  EGLint numConfigs;
  if (!eglChooseConfig(s_eglDisplay, configAttribs, &eglConfig, 1, &numConfigs) || numConfigs == 0) {
    showInitError("ANGLE: eglChooseConfig failed");
    return false;
  }

  // Upstream ANGLE's Metal backend expects a CALayer* as native window
  EGLNativeWindowType nativeWindow = (EGLNativeWindowType)mkxp_getANGLENativeLayer(win);
  if (!nativeWindow) {
    showInitError("ANGLE: failed to get native layer from SDL window");
    return false;
  }

  s_eglSurface = eglCreateWindowSurface(s_eglDisplay, eglConfig, nativeWindow, NULL);
  if (s_eglSurface == EGL_NO_SURFACE) {
    showInitError("ANGLE: eglCreateWindowSurface failed");
    return false;
  }

  EGLint contextAttribs[] = {
    EGL_CONTEXT_CLIENT_VERSION, 2,
    EGL_NONE
  };
  s_eglContext = eglCreateContext(s_eglDisplay, eglConfig, EGL_NO_CONTEXT, contextAttribs);
  if (s_eglContext == EGL_NO_CONTEXT) {
    showInitError("ANGLE: eglCreateContext failed");
    return false;
  }

  if (!eglMakeCurrent(s_eglDisplay, s_eglSurface, s_eglSurface, s_eglContext)) {
    showInitError("ANGLE: eglMakeCurrent failed");
    return false;
  }

  RendererAdmissionScope initializationAdmission;
  initializationAdmission.acquireForSetup();

  glGetProcAddressOverride = (GLGetProcAddressFunc)eglGetProcAddress;

  // Capture screen FBO (typically 0 under ANGLE/Metal).
  GLint fbo = 0;
  glGetIntegerv(GL_FRAMEBUFFER_BINDING, &fbo);
  s_screenFBO = static_cast<GLuint>(fbo);

  try {
    initGLFunctions();
  } catch (const Exception &exc) {
    showInitError(exc.msg);
    return false;
  }

  gl.ClearColor(0, 0, 0, 1);
  gl.Clear(GL_COLOR_BUFFER_BIT);
  const EGLBoolean swapResult = eglSwapBuffers(s_eglDisplay, s_eglSurface);
  if (swapResult != EGL_TRUE) {
    showInitError("ANGLE: initial eglSwapBuffers failed");
    return false;
  }

  printGLInfo();

  eglSwapInterval(s_eglDisplay, 1);
  initializationAdmission.release();

  return true;
}

static void teardownANGLE() {
  eglMakeCurrent(s_eglDisplay, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  if (s_eglContext != EGL_NO_CONTEXT) {
    eglDestroyContext(s_eglDisplay, s_eglContext);
    s_eglContext = EGL_NO_CONTEXT;
  }
  if (s_eglSurface != EGL_NO_SURFACE) {
    eglDestroySurface(s_eglDisplay, s_eglSurface);
    s_eglSurface = EGL_NO_SURFACE;
  }
  if (s_eglDisplay != EGL_NO_DISPLAY) {
    eglTerminate(s_eglDisplay);
    s_eglDisplay = EGL_NO_DISPLAY;
  }
  glGetProcAddressOverride = nullptr;
}
