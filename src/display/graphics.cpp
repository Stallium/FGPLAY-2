/*
 ** graphics.cpp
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

#include "graphics.h"

#include "binding.h"
#include "bitmap.h"
#include "config.h"
#include "debugwriter.h"
#include "disposable.h"
#include "etc.h"
#include "etc-internal.h"
#include "eventthread.h"
#include "filesystem.h"
#include "gl-fun.h"
#include "gl-util.h"
#include "glstate.h"
#include "intrulist.h"
#include "movie.h"
#include "quad.h"
#include "fast_forward_cadence.h"
#include "runtime_timescale.h"
#include "runtime_frame_diagnostics.h"
#include "scene.h"
#include "shader.h"
#include "sharedstate.h"
#include "texpool.h"
#include "util.h"
#include "input.h"
#include "magnifier.h"
#include "screen_fit.h"
#include "sprite.h"

#include <SDL.h>
#include <SDL_image.h>
#include <SDL_timer.h>
#include <SDL_video.h>
#include <SDL_mutex.h>
#include <SDL_thread.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <vector>

#include <EGL/egl.h>
#if defined(__APPLE__)
#include <mach/mach_time.h>
#include <pthread.h>
#include <sys/qos.h>
#if defined(__aarch64__)
#define RPGMR_SPIN_PAUSE() __builtin_arm_yield()
#endif
#endif
#ifndef RPGMR_SPIN_PAUSE
#define RPGMR_SPIN_PAUSE() ((void)0)
#endif
#include "app_bridge.h"
#include "runtime-session-options.h"
extern EGLDisplay s_eglDisplay;
extern EGLSurface s_eglSurface;
extern EGLContext s_eglContext;

// Local copies of mkxpGL_SwapWindow / mkxpGL_MakeCurrent from main.cpp.
// Duplicated because both TUs need access to the EGL globals.
static inline void graphicsGL_SwapWindow(SDL_Window * /*win*/) {
    if (eglSwapBuffers(s_eglDisplay, s_eglSurface) != EGL_TRUE) {
        // EGL's thread-local error is consumed by eglGetError. Capture it
        // immediately, before logging or context teardown can replace it.
        const EGLint error = eglGetError();
        char detail[256];
        snprintf(detail, sizeof(detail),
                 "eglSwapBuffers failed: error=0x%04x display=%p surface=%p context=%p",
                 static_cast<unsigned>(error),
                 static_cast<void *>(s_eglDisplay),
                 static_cast<void *>(s_eglSurface),
                 static_cast<void *>(s_eglContext));
        mkxp_debugLog("ERROR", "egl-swap", detail);
        mkxp_setGLContextBroken();
    }
}
static inline void graphicsGL_MakeCurrent(SDL_Window * /*win*/, SDL_GLContext ctx) {
    if (ctx) eglMakeCurrent(s_eglDisplay, s_eglSurface, s_eglSurface, s_eglContext);
    else eglMakeCurrent(s_eglDisplay, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
}

#include <errno.h>
#include <sys/time.h>
#include <unistd.h>
#include <time.h>
#include <cmath>

#define DEF_SCREEN_W (rgssVer == 1 ? 640 : 544)
#define DEF_SCREEN_H (rgssVer == 1 ? 480 : 416)

#define DEF_FRAMERATE (rgssVer == 1 ? 40 : 60)

/*
 * Realidea's Sprite_Resizer deliberately reports a 512x384 logical canvas,
 * but, under $MKXP, it does not replace the native resize_screen method.
 * Starting RGSS1 at its stock 640x480 therefore leaves the game's 512x384
 * title/map in the top-left 80% of the framebuffer until some later Ruby path
 * happens to request a resize.  The certified profile is known before
 * GraphicsPrivate is constructed, so create the framebuffer at the game's
 * actual logical resolution from frame zero.
 *
 * Keep this closed to the certified Realidea profile. Other RGSS1 games retain
 * the stock resolution and can still call Graphics.resize_screen normally.
 */
static bool usesCertifiedRealideaInitialFramebuffer() {
#if TARGET_OS_IPHONE
    return mkxp_copyRuntimeSessionOptions().certifiedProfile == "pokemon_realidea";
#else
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    return profile && std::strcmp(profile, "pokemon_realidea") == 0;
#endif
}

static int initialLogicalScreenWidth() {
    return usesCertifiedRealideaInitialFramebuffer() ? 512 : DEF_SCREEN_W;
}

static int initialLogicalScreenHeight() {
    return usesCertifiedRealideaInitialFramebuffer() ? 384 : DEF_SCREEN_H;
}

#define IOS_CHECK_PAUSE() p->checkPause()

class IOSFrameSubmissionScope {
public:
    IOSFrameSubmissionScope()
        : active_(mkxp_beginPresentation()) {}

    ~IOSFrameSubmissionScope() {
        finish();
    }

    explicit operator bool() const { return active_; }

    bool acquire() {
        if (!active_)
            active_ = mkxp_beginPresentation();
        return active_;
    }

    void finish() {
        if (!active_)
            return;
        mkxp_endPresentation();
        active_ = false;
    }

private:
    bool active_;
};

struct PingPong {
    TEXFBO rt[2];
    uint8_t srcInd, dstInd;
    int screenW, screenH;
    
    PingPong(int screenW, int screenH)
    : srcInd(0), dstInd(1), screenW(screenW), screenH(screenH) {
        for (int i = 0; i < 2; ++i) {
            TEXFBO::init(rt[i]);
            TEXFBO::allocEmpty(rt[i], screenW, screenH);
            TEXFBO::linkFBO(rt[i]);
            gl.ClearColor(0, 0, 0, 1);
            FBO::clear();
        }
    }
    
    ~PingPong() {
        for (int i = 0; i < 2; ++i)
            TEXFBO::fini(rt[i]);
    }
    
    TEXFBO &backBuffer() { return rt[srcInd]; }
    
    TEXFBO &frontBuffer() { return rt[dstInd]; }
    
    /* Better not call this during render cycles */
    void resize(int width, int height) {
        screenW = width;
        screenH = height;
        
        for (int i = 0; i < 2; ++i)
            TEXFBO::allocEmpty(rt[i], width, height);
    }
    
    void startRender() { bind(); }
    
    void swapRender() {
        std::swap(srcInd, dstInd);
        
        bind();
    }
    
    void clearBuffers() {
        glState.clearColor.pushSet(Vec4(0, 0, 0, 1));
        
        for (int i = 0; i < 2; ++i) {
            FBO::bind(rt[i].fbo);
            FBO::clear();
        }
        
        glState.clearColor.pop();
    }
    
private:
    void bind() { FBO::bind(rt[dstInd].fbo); }
};

class ScreenScene : public Scene {
public:
    ScreenScene(int width, int height) : pp(width, height) {
        updateReso(width, height);
        
        brightEffect = false;
        brightnessQuad.setColor(Vec4());
    }
    
    void composite() {
        const int w = geometry.rect.w;
        const int h = geometry.rect.h;
        
        shState->prepareDraw();
        
        pp.startRender();
        
        glState.viewport.set(IntRect(0, 0, w, h));
        
        FBO::clear();

        Scene::composite();
        
        if (brightEffect) {
            SimpleColorShader &shader = shState->shaders().simpleColor;
            shader.bind();
            shader.applyViewportProj();
            shader.setTranslation(Vec2i());
            
            brightnessQuad.draw();
        }
    }
    
    void requestViewportRender(const Vec4 &c, const Vec4 &f, const Vec4 &t) {
        const IntRect &viewpRect = glState.scissorBox.get();
        const IntRect &screenRect = geometry.rect;
        
        const bool toneRGBEffect = t.xyzNotNull();
        const bool toneGrayEffect = t.w != 0;
        const bool colorEffect = c.w > 0;
        const bool flashEffect = f.w > 0;
        
        if (toneGrayEffect) {
            pp.swapRender();
            
            if (!viewpRect.encloses(screenRect)) {
                /* Scissor test _does_ affect FBO blit operations,
                 * and since we're inside the draw cycle, it will
                 * be turned on, so turn it off temporarily */
                glState.scissorTest.pushSet(false);
                
                int scaleIsSpecial = GLMeta::blitScaleIsSpecial(pp.frontBuffer(), false, geometry.rect, pp.backBuffer(), geometry.rect);

                GLMeta::blitBegin(pp.frontBuffer(), false, scaleIsSpecial);
                GLMeta::blitSource(pp.backBuffer(), scaleIsSpecial);
                GLMeta::blitRectangle(geometry.rect, Vec2i());
                GLMeta::blitEnd();
                
                glState.scissorTest.pop();
            }
            
            GrayShader &shader = shState->shaders().gray;
            shader.bind();
            shader.setGray(t.w);
            shader.applyViewportProj();
            shader.setTexSize(screenRect.size());
            
            TEX::bind(pp.backBuffer().tex);
            
            glState.blend.pushSet(false);
            screenQuad.draw();
            glState.blend.pop();
        }
        
        if (!toneRGBEffect && !colorEffect && !flashEffect)
            return;
        
        FlatColorShader &shader = shState->shaders().flatColor;
        shader.bind();
        shader.applyViewportProj();
        
        if (toneRGBEffect) {
            /* First split up additive / substractive components */
            Vec4 add, sub;
            
            if (t.x > 0)
                add.x = t.x;
            if (t.y > 0)
                add.y = t.y;
            if (t.z > 0)
                add.z = t.z;
            
            if (t.x < 0)
                sub.x = -t.x;
            if (t.y < 0)
                sub.y = -t.y;
            if (t.z < 0)
                sub.z = -t.z;
            
            /* Then apply them using hardware blending */
            gl.BlendFuncSeparate(GL_ONE, GL_ONE, GL_ZERO, GL_ONE);
            
            if (add.xyzNotNull()) {
                gl.BlendEquation(GL_FUNC_ADD);
                shader.setColor(add);
                
                screenQuad.draw();
            }
            
            if (sub.xyzNotNull()) {
                gl.BlendEquation(GL_FUNC_REVERSE_SUBTRACT);
                shader.setColor(sub);
                
                screenQuad.draw();
            }
        }
        
        if (colorEffect || flashEffect) {
            gl.BlendEquation(GL_FUNC_ADD);
            gl.BlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ZERO,
                                 GL_ONE);
        }
        
        if (colorEffect) {
            shader.setColor(c);
            screenQuad.draw();
        }
        
        if (flashEffect) {
            shader.setColor(f);
            screenQuad.draw();
        }
        
        glState.blendMode.refresh();
    }
    
    void setBrightness(float norm) {
        brightnessQuad.setColor(Vec4(0, 0, 0, 1.0f - norm));
        
        brightEffect = norm < 1.0f;
    }
    
    void updateReso(int width, int height) {
        geometry.rect.w = width;
        geometry.rect.h = height;
        
        screenQuad.setTexPosRect(geometry.rect, geometry.rect);
        brightnessQuad.setTexPosRect(geometry.rect, geometry.rect);
        
        notifyGeometryChange();
    }
    
    void setResolution(int width, int height) {
        pp.resize(width, height);
        updateReso(width, height);
    }
    
    PingPong &getPP() { return pp; }
    
private:
    PingPong pp;
    Quad screenQuad;
    
    Quad brightnessQuad;
    bool brightEffect;
};

/* Nanoseconds per second */
#define NS_PER_S 1000000000

struct FPSLimiter {
    uint64_t lastTickCount;
    
    /* Maximum ticks in one rationally distributed simulation interval. */
    uint64_t tpf;
    RuntimeTickSchedule tickSchedule;
    
    /* Owns every deadline while a fast-forward speed is active. */
    FastForwardCadence fastForward;
    
    /* Ticks per second */
    const uint64_t tickFreq;
    
    /* Ticks per milisecond */
    const uint64_t tickFreqMS;
    
    /* Ticks per nanosecond */
    const double tickFreqNS;
    
    bool disabled;
    uint16_t configuredFPS;
    int configuredMilliscale;

    /* Phase-lock presentation wake-ups to the display-link VSync grid. */
    bool vsyncAlignment;
    bool qosConfigurationAttempted;
    /* Last wake time and how late the thread actually woke, in ticks. */
    uint64_t lastWakeTicks;
    uint64_t lastOversleepTicks;
    
    struct {
        uint64_t nextDeadline;
        bool resetFlag;
    } schedule;
    
    FPSLimiter(uint16_t desiredFPS)
    : lastTickCount(SDL_GetPerformanceCounter()),
    tickFreq(SDL_GetPerformanceFrequency()),
    tickFreqMS(std::max<uint64_t>(tickFreq / 1000, 1)),
    tickFreqNS((double)tickFreq / NS_PER_S), disabled(false),
    configuredFPS(0), configuredMilliscale(0),
    vsyncAlignment(true), qosConfigurationAttempted(false),
    lastWakeTicks(0), lastOversleepTicks(0),
    schedule() {
        setDesiredFPS(desiredFPS);
        rebase();
    }
    
    void setDesiredFPS(uint16_t value, int milliscale = 1000) {
        value = std::max<uint16_t>(value, 1);
        // Reasserting Graphics.frame_rate is common in game update loops.
        // Keep the absolute deadline and fractional phase when the effective
        // clock did not change; otherwise each setter adds another full wait.
        if (configuredFPS == value && configuredMilliscale == milliscale)
            return;
        configuredFPS = value;
        configuredMilliscale = milliscale;
        tickSchedule.configure(
            tickFreq,
            value,
            milliscale
        );
        tpf = tickSchedule.maximumIntervalTicks();
        fastForward.configure(tickFreq, value, milliscale);
        resetFrameAdjust();
        if (mkxp_debugLogEnabled()) {
            char msg[112];
            std::snprintf(msg, sizeof(msg),
                          "FPSLimiter::setDesiredFPS(%u, %d) -> maxTpf=%llu",
                          (unsigned)value, milliscale,
                          (unsigned long long)tpf);
            mkxp_debugLog("INFO", "fps-limiter", msg);
        }
    }
    
    void delay(bool forceWhenDisabled = false) {
        if (disabled && !forceWhenDisabled)
            return;

        configureThreadQoS();

        uint64_t now = SDL_GetPerformanceCounter();
        if (configuredMilliscale != 1000) {
            const uint64_t deadline = fastForward.deadline();
            if (now < deadline) {
                waitUntil(deadline);
                now = SDL_GetPerformanceCounter();
                lastOversleepTicks = now - deadline;
            } else {
                lastOversleepTicks = 0;
            }
            // Returning to x1 times its first frame from this wake.
            schedule.resetFlag = true;
            lastWakeTicks = lastTickCount = now;
            return;
        }
        bool reanchor = false;
        if (schedule.nextDeadline == 0) {
            resetSchedule(now);
        } else if (schedule.resetFlag) {
            // Graphics.frame_reset (Essentials calls it after every tilemap
            // repaint), a rate change or a resume forgives timing debt: time
            // the next frame from the previous wake. Starting a whole period
            // from now made a frame that was already late wait one more.
            tickSchedule.resetPhase();
            schedule.nextDeadline =
                lastTickCount + tickSchedule.nextIntervalTicks();
            schedule.resetFlag = false;
            reanchor = true;
        }

        // The logical deadline stays rational and owns the tick count; only
        // the moment the thread wakes is moved onto the display grid.
        const uint64_t wake = alignedWake(schedule.nextDeadline);
        if (now < wake) {
            waitUntil(wake);
            now = SDL_GetPerformanceCounter();
            lastOversleepTicks = now - wake;
        } else {
            lastOversleepTicks = 0;
        }
        lastWakeTicks = std::max(wake, now);

        // Preserve the absolute rational cadence through small scheduling
        // jitter. Re-anchor after a full missed interval so a long script or
        // UIKit stall cannot create a burst of catch-up ticks.
        if (reanchor ||
            (now > schedule.nextDeadline &&
             now - schedule.nextDeadline > tpf)) {
            tickSchedule.resetPhase();
            schedule.nextDeadline =
                std::max(now, schedule.nextDeadline) +
                tickSchedule.nextIntervalTicks();
        } else {
            schedule.nextDeadline += tickSchedule.nextIntervalTicks();
        }

        lastTickCount = now;
    }
    
    void resetFrameAdjust() { schedule.resetFlag = true; }

    void rebase() {
        fastForward.restart();
        resetSchedule(SDL_GetPerformanceCounter());
    }

    /* Whether the tick the game has just finished is shown. Ask once per
     * tick, before drawing it. */
    bool finishTick() {
        if (configuredMilliscale == 1000)
            return true;
        FastForwardCadence::Grid grid = {0, 0};
        if (!vsyncAlignment || !mkxp_getDisplayVSyncGrid(&grid.anchor, &grid.period))
            grid = {0, 0};
        return fastForward.finishTick(SDL_GetPerformanceCounter(), grid);
    }

    void rebaseAfterExternalPacing(uint64_t now) {
        resetSchedule(now);
    }
    
    /* If we're more than a full frame's worth
     * of ticks behind the ideal timestep,
     * there's no choice but to skip frame(s)
     * to catch up */
    bool frameSkipRequired() const {
        // Fast-forward already draws only the ticks the screen can show.
        if (disabled || schedule.resetFlag ||
            schedule.nextDeadline == 0 || configuredMilliscale != 1000)
            return false;

        const uint64_t now = SDL_GetPerformanceCounter();
        return now > schedule.nextDeadline &&
               now - schedule.nextDeadline > tpf;
    }

    double lastOversleepMilliseconds() const {
        return (double)lastOversleepTicks / (double)tickFreqMS;
    }
    
private:
    void resetSchedule(uint64_t now) {
        tickSchedule.resetPhase();
        schedule.nextDeadline =
            now + tickSchedule.nextIntervalTicks();
        schedule.resetFlag = false;
        lastTickCount = now;
        lastWakeTicks = 0;
    }

    void configureThreadQoS() {
#if defined(__APPLE__)
        // The RGSS worker is created without a QoS class, so its sleeps were
        // timer-coalesced like background work. Interactive QoS keeps the
        // wake-up precise; it changes priority, not the bounded spin below.
        if (qosConfigurationAttempted)
            return;
        qosConfigurationAttempted = true;
        const int result = pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
        if (result != 0)
            Debug() << "Could not apply interactive pacing QoS:" << result;
#endif
    }

    // Moves a simulation deadline onto the display-link VSync grid so every
    // presented frame is submitted just after a VSync and gets a whole display
    // period to render. 40 FPS on 120 Hz becomes exactly three VSyncs per frame
    // and 40 FPS on 60 Hz a deterministic 2-1 pattern, instead of a random
    // phase that alternates one and two VSyncs.
    uint64_t alignedWake(uint64_t deadline) const {
        if (!vsyncAlignment || configuredFPS == 0)
            return deadline;
        uint64_t anchor = 0, period = 0;
        if (!mkxp_getDisplayVSyncGrid(&anchor, &period) || period == 0)
            return deadline;
        const double nominal = (double)tickFreq / (double)configuredFPS;
        const double slotsPerTick = nominal / (double)period;
        // A link slower than the game (e.g. 30 Hz for 40 FPS) cannot carry one
        // frame per VSync; keep the rational clock rather than slowing the game.
        if (slotsPerTick < 0.98)
            return deadline;
        const double roundedSlots = std::floor(slotsPerTick + 0.5);
        const bool divisible = std::fabs(slotsPerTick - roundedSlots) < 0.02;
        const double relative =
            ((double)deadline - (double)anchor) / (double)period;
        int64_t slot = (int64_t)(divisible ? std::floor(relative + 0.5) : std::floor(relative));
        // Never submit two frames inside one VSync slot.
        if (lastWakeTicks != 0) {
            const double lastRelative =
                ((double)lastWakeTicks - (double)anchor) / (double)period;
            const int64_t lastSlot = (int64_t)std::floor(lastRelative);
            if (slot <= lastSlot)
                slot = lastSlot + 1;
        }
        const uint64_t guard = std::min<uint64_t>(period / 6, 2 * tickFreqMS);
        const int64_t wake = (int64_t)anchor + slot * (int64_t)period + (int64_t)guard;
        if (wake <= 0)
            return deadline;
        // The grid only refines the phase: never move a wake-up further than
        // one display period away from the logical deadline.
        const int64_t distance = wake - (int64_t)deadline;
        if (distance > (int64_t)period || -distance > (int64_t)period)
            return deadline;
        return (uint64_t)wake;
    }

    uint64_t nanosecondsToTicks(uint64_t nanoseconds) const {
        return std::max<uint64_t>(1, (uint64_t)std::llround((double)nanoseconds * tickFreqNS));
    }

    void waitUntil(uint64_t deadline) {
        // Wake two milliseconds early with a coarse wait (which may coalesce),
        // finish most of the remainder with a short relative sleep and spin
        // only for the final 0.25 ms. Same strategy as the macOS helper.
        const uint64_t coarseLead = nanosecondsToTicks(2000000);
        const uint64_t spinMargin = nanosecondsToTicks(250000);
        for (;;) {
            const uint64_t now = SDL_GetPerformanceCounter();
            if (now >= deadline)
                return;
            const uint64_t remaining = deadline - now;
            if (remaining > coarseLead) {
                waitCoarselyUntil(deadline - coarseLead);
                continue;
            }
            if (remaining > spinMargin) {
                delayTicks(remaining - spinMargin);
                continue;
            }
            while (SDL_GetPerformanceCounter() < deadline)
                RPGMR_SPIN_PAUSE();
            return;
        }
    }

    void waitCoarselyUntil(uint64_t deadline) {
#if defined(__APPLE__)
        mach_wait_until(deadline);
#else
        const uint64_t now = SDL_GetPerformanceCounter();
        if (deadline > now)
            delayTicks(deadline - now);
#endif
    }

    void delayTicks(uint64_t ticks) {
#if defined(HAVE_NANOSLEEP)
        struct timespec req;
        uint64_t nsec = ticks / tickFreqNS;
        req.tv_sec = nsec / NS_PER_S;
        req.tv_nsec = nsec % NS_PER_S;
        errno = 0;
        
        while (nanosleep(&req, &req) == -1) {
            int err = errno;
            errno = 0;
            
            if (err == EINTR)
                continue;
            
            Debug() << "nanosleep failed. errno:" << err;
	            SDL_Delay(checkedNarrow<Uint32>(ticks / tickFreqMS));
            break;
        }
#else
	        SDL_Delay(checkedNarrow<Uint32>(ticks / tickFreqMS));
#endif
    }
};

struct GraphicsPrivate;
// GraphicsPrivate is built, used and destroyed on the RGSS thread, which also
// services every presentation drain, so this pointer never crosses threads.
static GraphicsPrivate *s_pausedFrameCaptureOwner = nullptr;
static void capturePausedFrameFromDrain();

struct GraphicsPrivate {
    /* Screen resolution, ie. the resolution at which
     * RGSS renders at (settable with Graphics.resize_screen).
     * Can only be changed from within RGSS */
    Vec2i scRes;
    Vec2i scResLores;
    
    /* Screen size, to which the rendered frames are scaled up.
     * This can be smaller than the window size when fixed aspect
     * ratio is enforced */
    Vec2i scSize;
    
    /* Actual physical size of the game window */
    Vec2i winSize;
    
    /* Offset in the game window at which the scaled game screen
     * is blitted inside the game window */
    Vec2i scOffset;
    
    // Scaling factor, used to display the screen properly
    // on Retina displays
    int scalingFactor;
    
    ScreenScene screen;
    RGSSThreadData *threadData;
    SDL_GLContext glCtx;
    
    int frameRate;
    bool ownTurbo = false;
    int frameCount;
    int brightness;
    RuntimeFrameDiagnostics frameDiagnostics;
    double lastTimingPublication = -1;
    uint64_t timingEpoch = 1;
    int observedRefresh = 0;
    RuntimeTimeScalePacer timeScalePacer;
    RuntimeGameClock gameClock;
    std::uint64_t runtimeTimeScaleGeneration;
    bool runtimeTimeScaleInitialized;
    int runtimeSwapInterval;
    
    double last_update;
    double last_delta;
    
    
    FPSLimiter fpsLimiter;
    
    // Can be set from Ruby. Takes priority over config setting.
    bool useFrameSkip;
    
    bool frozen;
    TEXFBO frozenScene;
    Quad screenQuad;
    
    float backingScaleFactor;
    uint64_t embeddedSurfaceGeneration;
    
    Vec2i integerScaleFactor;
    TEXFBO integerScaleBuffer;
    bool integerScaleActive;
    bool integerLastMileScaling;
    
    std::vector<double> avgFPSData;
    double last_avg_update;
    SDL_mutex *avgFPSLock;

    SDL_mutex *glResourceLock;
    SDL_threadID glResourceLockOwner;
    unsigned int glResourceLockDepth;
    bool multithreadedMode;
    
    /* Global list of all live Disposables
     * (disposed on reset) */
    IntruList<Disposable> dispList;
    
    GraphicsPrivate(RGSSThreadData *rtData)
    : scResLores(initialLogicalScreenWidth(), initialLogicalScreenHeight()),
    scRes(rtData->config.enableHires ? (int)lround(rtData->config.framebufferScalingFactor * initialLogicalScreenWidth()) : initialLogicalScreenWidth(),
        rtData->config.enableHires ? (int)lround(rtData->config.framebufferScalingFactor * initialLogicalScreenHeight()) : initialLogicalScreenHeight()),
    scSize(scRes),
    winSize(rtData->config.defScreenW, rtData->config.defScreenH),
    screen(scRes.x, scRes.y), threadData(rtData),
    glCtx((SDL_GLContext)s_eglContext),
    multithreadedMode(true),
    frameRate(DEF_FRAMERATE), frameCount(0), brightness(255),
    runtimeTimeScaleGeneration(0),
    runtimeTimeScaleInitialized(false), runtimeSwapInterval(1),
    fpsLimiter(frameRate), useFrameSkip(rtData->config.frameSkip), frozen(false),
    last_update(0), last_delta(0), last_avg_update(0), backingScaleFactor(1),
    embeddedSurfaceGeneration(0), integerScaleFactor(0, 0),
    glResourceLockOwner(0), glResourceLockDepth(0),
    integerScaleActive(rtData->config.integerScaling.active),
    integerLastMileScaling(rtData->config.integerScaling.lastMileScaling) {
#if !TARGET_OS_IPHONE || TARGET_OS_SIMULATOR
        const char *traceLimit = std::getenv("RPGMR_FRAME_TRACE_LIMIT");
        if (traceLimit && *traceLimit) {
            char *end = nullptr;
            const unsigned long limit = std::strtoul(traceLimit, &end, 10);
            if (end && !*end && limit > 0 && limit <= 24000)
                frameDiagnostics.enableCapture(limit);
        }
#endif
        avgFPSData = std::vector<double>();
        avgFPSLock = SDL_CreateMutex();
        glResourceLock = SDL_CreateMutex();
        
        /* Query the actual window and drawable sizes directly from SDL.
         * main.cpp also posts these to windowSizeMsg/drawableSizeMsg, but
         * the constructor shouldn't poll message queues for initialization.
         * The window is fully created before the RGSS thread starts, so
         * these reads are safe. */
        {
            int winW, winH;
            int drwW, drwH;
            float nativeScale = 0.0f;
            float safeAreaTop = 0.0f;
            float safeAreaBottom = 0.0f;
            float safeAreaLeft = 0.0f;
            float safeAreaRight = 0.0f;
            uint64_t surfaceGeneration = 0;
            if (!mkxp_getEmbeddedSurfaceMetrics(
                    &winW, &winH, &drwW, &drwH,
                    &nativeScale,
                    &safeAreaTop, &safeAreaBottom,
                    &safeAreaLeft, &safeAreaRight,
                    &surfaceGeneration)) {
                SDL_GetWindowSize(rtData->window, &winW, &winH);
                // SDL_GL_GetDrawableSize returns logical points under ANGLE
                // (no SDL GL context). Query EGL surface size instead.
                EGLint eglW = 0, eglH = 0;
                eglQuerySurface(s_eglDisplay, s_eglSurface, EGL_WIDTH, &eglW);
                eglQuerySurface(s_eglDisplay, s_eglSurface, EGL_HEIGHT, &eglH);
                drwW = eglW;
                drwH = eglH;
            } else {
                mkxp_setSafeAreaInsets(
                    safeAreaTop, safeAreaBottom,
                    safeAreaLeft, safeAreaRight);
            }
            winW = std::max(winW, 1);
            winH = std::max(winH, 1);
            drwW = std::max(drwW, 1);
            drwH = std::max(drwH, 1);
            backingScaleFactor =
                nativeScale > 0.0f ? nativeScale : (float)drwW / winW;
            winSize = Vec2i(drwW, drwH);
        }

        // Diagnostic: log the resolution stack so we can confirm
        // host-side `enableHires` / `framebufferScalingFactor`
        // edits actually reach the engine. iOS testers often see
        // "no visible difference" when bumping render scale; this
        // line tells us whether scRes scaled or stayed at the
        // RGSS default. Routes through mkxp_debugLog so it lands in
        // the per-session log file FGplay opens at game launch
        // (Debug()'s std::cerr goes nowhere on iOS).
        if (mkxp_debugLogEnabled()) {
            char msg[320];
            std::snprintf(msg, sizeof(msg),
                          "scRes=%dx%d scResLores=%dx%d winSize=%dx%d "
                          "backingScale=%.2f enableHires=%d "
                          "framebufferScalingFactor=%.2f smoothScaling=%d "
                          "runtimeTimeScaleMillis=%d",
                          scRes.x, scRes.y,
                          scResLores.x, scResLores.y,
                          winSize.x, winSize.y,
                          backingScaleFactor,
                          rtData->config.enableHires ? 1 : 0,
                          rtData->config.framebufferScalingFactor,
                          rtData->config.smoothScaling,
                          mkxp_getRuntimeTimeScaleMillis());
            mkxp_debugLog("INFO", "graphics-init", msg);
        }

        if (integerScaleActive) {
            integerScaleFactor = Vec2i(0, 0);
            rebuildIntegerScaleBuffer();
        }
        
        recalculateScreenSize(rtData->config.fixedAspectRatio);
        updateScreenResoRatio(rtData);
        
        TEXFBO::init(frozenScene);
        TEXFBO::allocEmpty(frozenScene, scRes.x, scRes.y);
        TEXFBO::linkFBO(frozenScene);
        
        FloatRect screenRect(0, 0, scRes.x, scRes.y);
        screenQuad.setTexPosRect(screenRect, screenRect);
        
        fpsLimiter.resetFrameAdjust();
        RuntimeTimeScaleBridge::registerGraphicsThread();
        s_pausedFrameCaptureOwner = this;
        mkxp_setPausedFrameCaptureHandler(capturePausedFrameFromDrain);
    }
    
    ~GraphicsPrivate() {
        mkxp_setPausedFrameCaptureHandler(nullptr);
        s_pausedFrameCaptureOwner = nullptr;
        RuntimeTimeScaleBridge::unregisterGraphicsThread();
        TEXFBO::fini(frozenScene);
        TEXFBO::fini(integerScaleBuffer);
        SDL_DestroyMutex(avgFPSLock);
        SDL_DestroyMutex(glResourceLock);
    }
    
    void updateScreenResoRatio(RGSSThreadData *rtData) {
        /* Guard against zero scSize — can happen transiently during
         * rapid rotation when window size and safe area insets are
         * from different orientations. */
        if (scSize.x <= 0 || scSize.y <= 0) {
            char buf[128];
            snprintf(buf, sizeof(buf),
                     "REJECTED zero scSize=%dx%d in updateScreenResoRatio",
                     scSize.x, scSize.y);
            mkxp_debugLog("RESIZE", "graphics.cpp [C++]", buf);
            return;
        }

        Vec2 &ratio = rtData->sizeResoRatio;
        ratio.x = (float)scRes.x / scSize.x * backingScaleFactor;
        ratio.y = (float)scRes.y / scSize.y * backingScaleFactor;
        
        rtData->screenOffset = scOffset / backingScaleFactor;

        // Publish the game viewport rect in logical points for the touch overlay.
        // scOffset.y is in GL coordinates (origin bottom-left), convert to
        // screen coordinates (origin top-left) for UIKit.
        // Use the scale from the same embedded-surface generation as winSize.
        // Querying a UIScreen separately can pair stale scale with fresh
        // Split View/Stage Manager dimensions.
        float uiSc = backingScaleFactor;
        float screenY = (winSize.y - scOffset.y - scSize.y) / uiSc;
        mkxp_setGameRect(scOffset.x / uiSc, screenY,
                         scSize.x / uiSc, scSize.y / uiSc);
    }
    
    static ScreenFit screenFit() {
        return static_cast<ScreenFit>(mkxp_getScreenFit());
    }

    /* Enforces fixed aspect ratio, if desired */
    void recalculateScreenSize(bool fixedAspectRatio) {
        scSize = winSize;
        
        {
            float saTop = 0, saBottom = 0, saLeft = 0, saRight = 0;
            mkxp_getSafeAreaInsets(&saTop, &saBottom, &saLeft, &saRight);

            float uiScale = backingScaleFactor;
            int saTopPx   = (int)(saTop    * uiScale);
            int saBotPx   = (int)(saBottom * uiScale);
            int saLeftPx  = (int)(saLeft   * uiScale);
            int saRightPx = (int)(saRight  * uiScale);

            // Available area inside safe insets.
            // During rapid rotation the window size and safe area insets
            // may come from different orientations, producing negative
            // or zero available dimensions.  Clamp to 1 to prevent
            // invalid viewport calculations and GL state corruption.
            bool isPortrait = winSize.x < winSize.y;

            // In landscape, ignore top/bottom safe areas — only left/right
            // matter (notch). The home indicator overlaps the game but
            // auto-hides during gameplay.
            int effectiveSaTop = isPortrait ? saTopPx : 0;
            int effectiveSaBot = isPortrait ? saBotPx : 0;

            int rawAvailW = winSize.x - saLeftPx - saRightPx;
            int rawAvailH = winSize.y - effectiveSaTop - effectiveSaBot;
            int availW = std::max(1, rawAvailW);
            int availH = std::max(1, rawAvailH);

            if (rawAvailW <= 0 || rawAvailH <= 0) {
                char buf[256];
                snprintf(buf, sizeof(buf),
                         "CLAMPED avail: raw=%dx%d clamped=%dx%d "
                         "winSize=%dx%d sa=T%.0f B%.0f L%.0f R%.0f (px: T%d B%d L%d R%d) uiScale=%.1f",
                         rawAvailW, rawAvailH, availW, availH,
                         winSize.x, winSize.y,
                         saTop, saBottom, saLeft, saRight,
                         saTopPx, saBotPx, saLeftPx, saRightPx, uiScale);
                mkxp_debugLog("RESIZE", "graphics.cpp [C++]", buf);
            }

            if (fixedAspectRatio) {
                // Fit game within the safe area while preserving aspect ratio
                const double scale = screenFitScale(
                    scRes.x, scRes.y, availW, availH, screenFit());
                scSize.x = std::max(1, std::min(availW, (int)std::lround(scRes.x * scale)));
                scSize.y = std::max(1, std::min(availH, (int)std::lround(scRes.y * scale)));
            } else {
                // Stretch to fill the entire safe area
                scSize.x = availW;
                scSize.y = availH;
            }

            if (winSize.x < winSize.y) {
                // Portrait: position game within safe area based on vertical alignment.
                // Controls go below the game viewport.
                scOffset.x = saLeftPx + (availW - scSize.x) / 2;

                MKXPVerticalAlignment vAlign = mkxp_getVerticalAlignment();
                if (vAlign == MKXP_VALIGN_TOP) {
                    // Top: game pressed against top safe edge
                    scOffset.y = winSize.y - saTopPx - scSize.y;
                } else if (vAlign == MKXP_VALIGN_CENTER) {
                    // Center: game centered within safe area
                    scOffset.y = saBotPx + (availH - scSize.y) / 2;
                } else {
                    // Top-center (default): midpoint between top and center
                    int topY = winSize.y - saTopPx - scSize.y;
                    int centerY = saBotPx + (availH - scSize.y) / 2;
                    scOffset.y = (topY + centerY) / 2;
                }
            } else {
                // Landscape: center within available area (no top/bottom safe area)
                scOffset.x = saLeftPx + (availW - scSize.x) / 2;
                scOffset.y = (availH - scSize.y) / 2;
            }
        }
    }
    
    static int findHighestFittingScale(int base, int target) {
        int scale = 1;
        
        while (base * scale <= target)
            scale++;
        
        return std::max(scale - 1, 1);
    }
    
    /* Returns whether a new scale was found */
    bool findHighestIntegerScale()
    {
        Vec2i newScale(findHighestFittingScale(scRes.x, winSize.x),
                       findHighestFittingScale(scRes.y, winSize.y));
        
        if (threadData->config.fixedAspectRatio)
        {
            /* Limit both factors to the smaller of the two */
            newScale.x = newScale.y = std::min(newScale.x, newScale.y);
        }
        
        if (newScale == integerScaleFactor)
            return false;
        
        integerScaleFactor = newScale;
        return true;
    }
    
    void rebuildIntegerScaleBuffer()
    {
        TEXFBO::fini(integerScaleBuffer);
        TEXFBO::init(integerScaleBuffer);
        TEXFBO::allocEmpty(integerScaleBuffer, scRes.x * integerScaleFactor.x,
                           scRes.y * integerScaleFactor.y);
        TEXFBO::linkFBO(integerScaleBuffer);
    }
    
    bool integerScaleStepApplicable() const
    {
        if (!integerScaleActive)
            return false;
        
        if (integerScaleFactor.x < 1 || integerScaleFactor.y < 1) // XXX should be < 2, this is for testing only
            return false;
        
        return true;
    }
    
    void checkResize(bool skipIntScaleBuffer = false) {
        IOSFrameSubmissionScope framePermit;
        while (!framePermit) {
            checkPause();
            if (threadData->rqTerm || mkxp_isTerminateRequested())
                return;
            SDL_Delay(1);
            framePermit.acquire();
        }

        RGSSThreadData::WindowSizeUpdate sizeUpdate;
        bool sizeChanged = threadData->windowSizeUpdateMsg.poll(sizeUpdate);
        float generationScale = 0.0f;
        uint64_t appliedSurfaceGeneration = 0;

        int logicalW = 0;
        int logicalH = 0;
        int drawableW = 0;
        int drawableH = 0;
        float nativeScale = 0.0f;
        float safeAreaTop = 0.0f;
        float safeAreaBottom = 0.0f;
        float safeAreaLeft = 0.0f;
        float safeAreaRight = 0.0f;
        uint64_t generation = 0;
        const bool hasEmbeddedMetrics = mkxp_getEmbeddedSurfaceMetrics(
            &logicalW, &logicalH,
            &drawableW, &drawableH,
            &nativeScale,
            &safeAreaTop, &safeAreaBottom,
            &safeAreaLeft, &safeAreaRight,
            &generation);

        if (hasEmbeddedMetrics && generation > embeddedSurfaceGeneration) {
            /* UIKit applied CAMetalLayer before publishing this generation.
             * No synchronous main-thread hop is allowed while this permit is
             * held, otherwise MainActor suspension could deadlock RGSS. */
            if (logicalW > 0 && logicalH > 0 &&
                drawableW > 0 && drawableH > 0 &&
                nativeScale > 0.0f) {
                sizeUpdate = RGSSThreadData::WindowSizeUpdate(
                    Vec2i(logicalW, logicalH),
                    Vec2i(drawableW, drawableH));
                sizeChanged = true;
                generationScale = nativeScale;
                mkxp_setSafeAreaInsets(
                    safeAreaTop, safeAreaBottom,
                    safeAreaLeft, safeAreaRight);
                embeddedSurfaceGeneration = generation;
                appliedSurfaceGeneration = generation;

                if (mkxp_debugLogEnabled()) {
                    char detail[320];
                    snprintf(
                        detail, sizeof(detail),
                        "applied generation=%llu logical=%dx%d drawable=%dx%d scale=%.3f",
                        static_cast<unsigned long long>(generation),
                        logicalW, logicalH,
                        drawableW, drawableH,
                        nativeScale);
                    mkxp_debugLog("SURFACE", "graphics.cpp [C++]", detail);
                }
            }
        } else if (embeddedSurfaceGeneration > 0) {
            /* Once SwiftUI has published a coherent host generation it is the
             * sole owner of embedded-surface sizing. SDL can emit a delayed
             * SIZE_CHANGED carrying the original hidden UIWindow dimensions;
             * consuming it here would undo the correct iPad viewport until the
             * next rotation. */
            sizeChanged = false;
        }

        const bool insetsChanged = mkxp_consumeSafeAreaInsetsChanged();
        if (!sizeChanged) {
            if (!insetsChanged)
                return;
            recalculateScreenSize(threadData->config.fixedAspectRatio);
            updateScreenResoRatio(threadData);
            SDL_Rect screenRect = {
                scOffset.x, scOffset.y, scSize.x, scSize.y
            };
            threadData->ethread->notifyGameScreenChange(screenRect);
            return;
        }

        const Vec2i logicalWindowSize(sizeUpdate.windowSize);
        const Vec2i drawableSize(sizeUpdate.drawableSize);
        if (logicalWindowSize.x <= 0 || logicalWindowSize.y <= 0 ||
            drawableSize.x <= 0 || drawableSize.y <= 0) {
            return;
        }

        /* SDL resize events can still arrive independently. Their logical and
         * drawable dimensions now share one message generation. */
        glFinish();
        backingScaleFactor =
            generationScale > 0.0f
                ? generationScale
                : static_cast<float>(drawableSize.x) /
                    static_cast<float>(logicalWindowSize.x);
        winSize = drawableSize;

        if (integerScaleActive && findHighestIntegerScale() && !skipIntScaleBuffer)
            rebuildIntegerScaleBuffer();

        glState.viewport.refresh();
        recalculateScreenSize(threadData->config.fixedAspectRatio);
        updateScreenResoRatio(threadData);

        if (mkxp_debugLogEnabled()) {
            char detail[256];
            snprintf(
                detail, sizeof(detail),
                "viewport drawable=%dx%d logical=%dx%d scSize=%dx%d scOffset=%d,%d scale=%.3f",
                drawableSize.x, drawableSize.y,
                logicalWindowSize.x, logicalWindowSize.y,
                scSize.x, scSize.y,
                scOffset.x, scOffset.y,
                backingScaleFactor);
            mkxp_debugLog("RESIZE", "graphics.cpp [C++]", detail);
        }

        SDL_Rect screenRect = {
            scOffset.x, scOffset.y, scSize.x, scSize.y
        };
        threadData->ethread->notifyGameScreenChange(screenRect);
        if (appliedSurfaceGeneration > 0)
            mkxp_reportGraphicsMetricsApplied(appliedSurfaceGeneration);
    }
    
    void checkShutDownReset() {
        shState->checkShutdown();
        shState->checkReset();
    }

    bool pinsFrameRate() const {
        return threadData->config.fixedFramerate > 0 && !ownTurbo;
    }

    uint16_t runtimeTargetFPS() const {
        const int configured = pinsFrameRate()
            ? threadData->config.fixedFramerate
            : frameRate;
        return static_cast<uint16_t>(
            std::max(1, std::min(configured, 65535)));
    }

    void applyFrameRate(int previousTarget) {
        // fixedFramerate>0 means the user / mkxp.json explicitly
        // pinned a target FPS; respect that and ignore the game's
        // own request.
        if (pinsFrameRate() && previousTarget == runtimeTargetFPS()) {
            publishFrameTiming(true);
            return;
        }

        // Always update the software FPS limiter to match the game's
        // requested rate, even when syncToRefreshrate is on (the
        // limiter caps LOGIC ticks; vsync still handles tear-free
        // DRAW presentation at the GL layer). See the rationale in
        // the Graphics ctor.
        fpsLimiter.setDesiredFPS(runtimeTargetFPS(), timeScalePacer.milliscale());
        if (!installPresentationClockForScale(timeScalePacer.milliscale()))
            throw Exception(Exception::MKXPError, "No se ha podido aplicar la frecuencia solicitada por el juego.");
        if (previousTarget != runtimeTargetFPS())
            rebaseAverageFrameClock(shState->runTime());
        publishFrameTiming(true);
        //shState->input().recalcRepeat((unsigned int)frameRate);
    }

    int currentDisplayRate() const {
        const double observed = mkxp_getObservedDisplayRate();
        return observed > 0 ? static_cast<int>(std::lround(observed)) : threadData->refreshRate;
    }
    bool targetMatchesRefreshRate() const {
        return currentDisplayRate() > 0 &&
               static_cast<int>(runtimeTargetFPS()) == currentDisplayRate();
    }
    void reconcileDisplayClock() {
        const int rate = currentDisplayRate();
        if (observedRefresh == rate) return;
        observedRefresh = rate;
        const int previousSwapInterval = runtimeSwapInterval;
        if (!installPresentationClockForScale(timeScalePacer.milliscale()))
            throw Exception(Exception::MKXPError, "El sistema no ha permitido configurar un reloj de imagen compatible con la frecuencia del juego.");
        // The observed link rate is noisy (30/24/40/120 during transitions).
        // Re-anchoring the clock on every reading produced visible hitches;
        // only a real change of wait owner needs a new phase.
        if (runtimeSwapInterval != previousSwapInterval) {
            fpsLimiter.rebase();
            rebaseAverageFrameClock(shState->runTime());
        }
    }
    void publishFrameTiming(bool force = false) {
        const double now = diagnosticTime();
        if (!force && lastTimingPublication >= 0 && now - lastTimingPublication < 0.25) return;
        lastTimingPublication = now;
        const auto d = frameDiagnostics.summary(now);
        MKXPFrameTimingSnapshot snapshot{};
        snapshot.epoch = timingEpoch;
        snapshot.logicalTicks = d.updateEntries;
        snapshot.submissions = d.successfulSwaps;
        snapshot.samples = static_cast<uint32_t>(d.intervalSamples);
        snapshot.requestedFPS = frameRate;
        snapshot.targetFPS = runtimeTargetFPS();
        snapshot.scaleMillis = timeScalePacer.milliscale();
        snapshot.meanMS = d.meanIntervalMS;
        snapshot.p50MS = d.intervalP50MS;
        snapshot.p95MS = d.intervalP95MS;
        snapshot.p99MS = d.intervalP99MS;
        snapshot.refreshHz = currentDisplayRate();
        mkxp_publishFrameTimingSnapshot(&snapshot);
    }

    bool installPresentationClockForScale(int milliscale) {
        const int requiredSwapInterval =
            RuntimePresentationPacingPolicy::requiredSwapInterval(
                milliscale,
                threadData->config.syncToRefreshrate,
                targetMatchesRefreshRate()
            );
        if (runtimeSwapInterval == requiredSwapInterval)
            return true;

        if (eglSwapInterval(
                s_eglDisplay,
                requiredSwapInterval) == EGL_TRUE) {
            runtimeSwapInterval = requiredSwapInterval;
            return true;
        }

        const EGLint swapIntervalError = eglGetError();
        if (mkxp_debugLogEnabled()) {
            char message[160];
            std::snprintf(
                message, sizeof(message),
                "eglSwapInterval(%d) failed for milliscale=%d "
                "error=0x%04x; applied interval remains %d",
                requiredSwapInterval,
                milliscale,
                static_cast<unsigned int>(swapIntervalError),
                runtimeSwapInterval
            );
            mkxp_debugLog(
                "ERROR", "runtime-time-scale", message);
        }

        return RuntimePresentationPacingPolicy::hasSingleWaitOwner(
            requiredSwapInterval, runtimeSwapInterval);
    }

    void synchronizeRuntimeTimeScale() {
        for (;;) {
            const RuntimeTimeScaleRequestSnapshot request =
                RuntimeTimeScaleBridge::requestedSnapshot();
            if (runtimeTimeScaleInitialized &&
                runtimeTimeScaleGeneration == request.generation) {
                return;
            }

            int effectiveMilliscale = request.milliscale;
            if (effectiveMilliscale != 1000 &&
                !RuntimeTimeScalePacer::
                    hasControllableSimulationClock(
                        fpsLimiter.disabled,
                        threadData->config.syncToRefreshrate)) {
                effectiveMilliscale = 1000;
            }
            if (!installPresentationClockForScale(
                    effectiveMilliscale)) {
                effectiveMilliscale = 1000;
                if (!installPresentationClockForScale(effectiveMilliscale))
                    throw Exception(Exception::MKXPError, "No se ha podido establecer una cadencia de imagen compatible sin alterar la velocidad del juego.");
            }

            const bool scaleChanged =
                timeScalePacer.milliscale() != effectiveMilliscale;
            timeScalePacer.setMilliscale(effectiveMilliscale);
            if (scaleChanged) {
                // The time since the last frame belongs to the new speed: a
                // pause that forced x1 must not be replayed at the old one.
                const double wall = shState->runTime();
                gameClock.setMilliscale(
                    effectiveMilliscale,
                    last_update > 0 ? std::min(last_update, wall) : wall);
                fpsLimiter.setDesiredFPS(
                    runtimeTargetFPS(),
                    effectiveMilliscale
                );
                last_update = 0;
                rebaseAverageFrameClock(shState->runTime());
            }

            RuntimeTimeScaleRequestSnapshot applied = request;
            applied.milliscale = effectiveMilliscale;
            // A newer host reset can race the tiny interval between snapshot
            // and installation. Never acknowledge or run a tick with that
            // stale factor: rejection loops immediately to the latest request.
            if (!RuntimeTimeScaleBridge::acknowledgeApplied(applied))
                continue;

            runtimeTimeScaleGeneration = request.generation;
            runtimeTimeScaleInitialized = true;
            return;
        }
    }
    
    void shutdown() {
        shState->texPool().disable();
        
        getActiveScriptBinding()->terminate();
    }

    /* Whether the tick the game has just finished reaches the screen. When it
     * does not (fast-forward), this completes it without drawing anything.
     * Ask once per tick, before compositing. */
    bool tickIsShown() {
        synchronizeRuntimeTimeScale();
        if (fpsLimiter.finishTick())
            return true;
        finishSimulationTickWithoutSwap();
        return false;
    }

    /* A complete RGSS simulation frame; only its presentation is omitted. */
    void finishSimulationTickWithoutSwap() {
        synchronizeRuntimeTimeScale();
        const double began = diagnosticTime();
        frameDiagnostics.beginPacing(began);
        fpsLimiter.delay(threadData->config.syncToRefreshrate);
        frameDiagnostics.captureWithoutSwap(diagnosticTime(), began, runtimeSwapInterval);

        ++frameCount;
        threadData->ethread->notifyFrame();
    }

    static double diagnosticTime() {
        return static_cast<double>(SDL_GetPerformanceCounter()) /
               static_cast<double>(SDL_GetPerformanceFrequency());
    }

    static void currentRefreshGrid(double *anchorSeconds, double *periodMS) {
        uint64_t anchor = 0, period = 0;
        if (!mkxp_getDisplayVSyncGrid(&anchor, &period) || period == 0)
            return;
        const double frequency = static_cast<double>(SDL_GetPerformanceFrequency());
        *anchorSeconds = static_cast<double>(anchor) / frequency;
        *periodMS = static_cast<double>(period) * 1000.0 / frequency;
    }

    void traceGraphicsHealth(const char *reason, bool force = false) {
        if (!mkxp_debugLogEnabled()) return;
        const double now = diagnosticTime();
        if (!frameDiagnostics.shouldReport(now, force)) return;
        const auto d = frameDiagnostics.summary(now);
        char message[768];
        snprintf(message, sizeof(message),
                 "reason=%s updates=%llu swap_attempts=%llu swap_successes=%llu "
                 "samples=%zu interval_ms_p50=%.3f p95=%.3f p99=%.3f max=%.3f "
                 "swap_ms_p95=%.3f last_swap_age_ms=%.3f target_fps=%u "
                 "frozen=%d brightness=%d framebuffer=%dx%d drawable=%dx%d surface_generation=%llu",
                 reason, static_cast<unsigned long long>(d.updateEntries),
                 static_cast<unsigned long long>(d.swapAttempts),
                 static_cast<unsigned long long>(d.successfulSwaps),
                 d.intervalSamples, d.intervalP50MS, d.intervalP95MS,
                 d.intervalP99MS, d.intervalMaxMS, d.swapP95MS, d.lastSwapAgeMS,
                 static_cast<unsigned>(runtimeTargetFPS()), frozen ? 1 : 0,
                 brightness, scRes.x, scRes.y, winSize.x, winSize.y,
                 static_cast<unsigned long long>(embeddedSurfaceGeneration));
        mkxp_debugLog("GRAPHICS_HEALTH", "graphics.cpp", message);
    }

    bool swapGLBuffer() {
        synchronizeRuntimeTimeScale();
        const bool capturePhases = frameDiagnostics.isCapturing();
        const double pacingStart = capturePhases ? diagnosticTime() : 0;
        if (capturePhases) frameDiagnostics.beginPacing(pacingStart);
        const bool presentationPacedByVSync =
            RuntimePresentationPacingPolicy::usesExternalVSync(
                timeScalePacer.milliscale(),
                threadData->config.syncToRefreshrate,
                targetMatchesRefreshRate(),
                runtimeSwapInterval
            );

        // A frame may use the matching display VSync as its external clock,
        // then rebase the rational schedule.
        if (!presentationPacedByVSync)
            fpsLimiter.delay(threadData->config.syncToRefreshrate);
        const double pacingEnd = capturePhases ? diagnosticTime() : 0;

        // Closing the gate and acquiring this lock are synchronized with the
        // UIKit scene transition. This removes the last check/submit race
        // before ANGLE hands a command buffer to Metal.
        if (!mkxp_beginPresentation()) {
            checkPause();
            return false;
        }
        const double swapStart = diagnosticTime();
        graphicsGL_SwapWindow(threadData->window);
        const double swapEnd = diagnosticTime();
        frameDiagnostics.swap(swapEnd, (swapEnd - swapStart) * 1000,
                              !mkxp_isGLContextBroken());
        double refreshAnchor = -1, refreshPeriod = -1;
        if (capturePhases) currentRefreshGrid(&refreshAnchor, &refreshPeriod);
        frameDiagnostics.captureSwap(swapEnd, (swapEnd - swapStart) * 1000,
                                     runtimeTargetFPS(), timeScalePacer.milliscale(),
                                     !mkxp_isGLContextBroken(),
                                     capturePhases ? (pacingEnd - pacingStart) * 1000 : -1,
                                     capturePhases ? (swapStart - pacingEnd) * 1000 : -1,
                                     currentDisplayRate(), runtimeSwapInterval,
                                     presentationPacedByVSync,
                                     refreshAnchor, refreshPeriod);
        if (presentationPacedByVSync)
            fpsLimiter.rebaseAfterExternalPacing(
                SDL_GetPerformanceCounter());
        mkxp_endPresentation();

        ++frameCount;

        threadData->ethread->notifyFrame();

        if (mkxp_isGLContextBroken()) {
            mkxp_setErrorMessage(
                "The graphics context crashed. Close FGplay from the app switcher and reopen it.");
            shutdown();
            return false;
        }

        mkxp_signalFrameRendered();
        traceGraphicsHealth("swap");
        return true;
    }
    
    void compositeToBuffer(TEXFBO &buffer) {
        compositeToBufferScaled(buffer, scRes.x, scRes.y);
    }

    void compositeToBufferScaled(TEXFBO &buffer, int destWidth, int destHeight) {
        IOSFrameSubmissionScope framePermit;
        while (!framePermit) {
            checkPause();
            if (threadData->rqTerm || mkxp_isTerminateRequested())
                return;
            SDL_Delay(1);
            framePermit.acquire();
        }
        screen.composite();
        
        int scaleIsSpecial = GLMeta::blitScaleIsSpecial(buffer, false, IntRect(0, 0, destWidth, destHeight), screen.getPP().frontBuffer(), IntRect(0, 0, scRes.x, scRes.y));

        GLMeta::blitBegin(buffer, false, scaleIsSpecial);
        GLMeta::blitSource(screen.getPP().frontBuffer(), scaleIsSpecial);
        GLMeta::blitRectangle(IntRect(0, 0, scRes.x, scRes.y), IntRect(0, 0, destWidth, destHeight));
        GLMeta::blitEnd();
    }
    
    void metaBlitBufferFlippedScaled(int scaleIsSpecial) {
        metaBlitBufferFlippedScaled(scRes, scaleIsSpecial);
    }
    
    /* Every blit of a frame to the screen ends here. */
    void metaBlitBufferFlippedScaled(const Vec2i &sourceSize, int scaleIsSpecial, bool forceNearestNeighbor=false) {
        const IntRect image(scOffset.x, scSize.y+scOffset.y, scSize.x, -scSize.y);
        const bool wholeScale = scSize.x % sourceSize.x == 0 && scSize.y % sourceSize.y == 0;
        if (!forceNearestNeighbor && !wholeScale &&
            GLMeta::smoothScalingMethod(scaleIsSpecial) == NearestNeighbor)
            GLMeta::blitRectangleSharp(FloatRect(0, 0, sourceSize.x, sourceSize.y), image);
        else
            GLMeta::blitRectangle(IntRect(0, 0, sourceSize.x, sourceSize.y), image,
                                  !forceNearestNeighbor && GLMeta::smoothScalingMethod(scaleIsSpecial) == Bilinear);
        blitMagnifier(sourceSize);
    }
    
    /* The host's magnifier (lupa): the same source, enlarged into the lens'
     * inner area (see magnifier.h). Only screen blits draw it, so paused
     * frame captures and Graphics.snap_to_bitmap never contain it. */
    void blitMagnifier(const Vec2i &sourceSize) {
        float x, y, w, h, panX, panY;
        int zoomMillis;
        if (!mkxp_getMagnifier(&x, &y, &w, &h, &panX, &panY, &zoomMillis))
            return;
        MagnifierBlit blit;
        if (!magnifierBlit(x, y, w, h, panX, panY, zoomMillis / 1000.0f,
                           backingScaleFactor, scSize.x, scSize.y,
                           sourceSize.x, sourceSize.y,
                           screenFit() == ScreenFit::WholePixels, &blit))
            return;
        const MagnifierSource &from = blit.source;
        const MagnifierRect &to = blit.target;
        // Flipped like the frame.
        GLMeta::blitRectangleSharp(FloatRect(from.x, from.y, from.w, from.h),
                                   IntRect(to.x, winSize.y - to.y, to.w, -to.h));
    }
    
    void redrawScreen() {
        IOSFrameSubmissionScope framePermit;
        while (!framePermit) {
            checkPause();
            if (threadData->rqTerm || mkxp_isTerminateRequested())
                return;
            SDL_Delay(1);
            framePermit.acquire();
        }
        if (!tickIsShown()) {
            updateAvgFPS();
            return;
        }
        if (frameDiagnostics.isCapturing())
            frameDiagnostics.beginRender(diagnosticTime());
        screen.composite();
        
        // maybe unspaghetti this later
        if (integerScaleStepApplicable() && !integerLastMileScaling)
        {
            int scaleIsSpecial = GLMeta::blitScaleIsSpecial(integerScaleBuffer, false, IntRect(0, 0, scSize.x, scSize.y), screen.getPP().frontBuffer(), IntRect(0, 0, scRes.x, scRes.y));

            GLMeta::blitBeginScreen(winSize, scaleIsSpecial);
            GLMeta::blitSource(screen.getPP().frontBuffer(), scaleIsSpecial);
            
            FBO::clear();
            metaBlitBufferFlippedScaled(scRes, scaleIsSpecial, true);
            GLMeta::blitEnd();
            
            swapGLBuffer();
            updateAvgFPS();
            return;
        }
        
        if (integerScaleStepApplicable())
        {
            int scaleIsSpecial = GLMeta::blitScaleIsSpecial(integerScaleBuffer, false, IntRect(0, 0, integerScaleBuffer.width, integerScaleBuffer.height), screen.getPP().frontBuffer(), IntRect(0, 0, scRes.x, scRes.y));

            assert(integerScaleBuffer.tex != TEX::ID(0));
            GLMeta::blitBegin(integerScaleBuffer, false, scaleIsSpecial);
            GLMeta::blitSource(screen.getPP().frontBuffer(), scaleIsSpecial);
            
            GLMeta::blitRectangle(IntRect(0, 0, scRes.x, scRes.y),
                                  IntRect(0, 0, integerScaleBuffer.width, integerScaleBuffer.height),
                                  false);
            
            GLMeta::blitEnd();
        }
        

        Vec2i sourceSize;

        if (integerScaleActive)
        {
            sourceSize = Vec2i(integerScaleBuffer.width, integerScaleBuffer.height);
        }
        else
        {
            sourceSize = scRes;
        }

        int scaleIsSpecial = GLMeta::blitScaleIsSpecial(integerScaleBuffer, false, IntRect(0, 0, scSize.x, scSize.y), integerScaleActive ? integerScaleBuffer : screen.getPP().frontBuffer(), IntRect(0, 0, sourceSize.x, sourceSize.y));

        GLMeta::blitBeginScreen(winSize, scaleIsSpecial);
        //GLMeta::blitSource(screen.getPP().frontBuffer(), scaleIsSpecial);

        if (integerScaleActive)
        {
            GLMeta::blitSource(integerScaleBuffer, scaleIsSpecial);
        }
        else
        {
            GLMeta::blitSource(screen.getPP().frontBuffer(), scaleIsSpecial);
        }

        if (mkxp_getShowViewportBounds()) {
            float r, g, b, a;
            mkxp_getViewportBoundsColor(&r, &g, &b, &a);
            glState.clearColor.pushSet(Vec4(r, g, b, a));
            FBO::clear();
            glState.clearColor.pop();
        } else {
            FBO::clear();
        }
        metaBlitBufferFlippedScaled(sourceSize, scaleIsSpecial);

        GLMeta::blitEnd();

        swapGLBuffer();

        updateAvgFPS();
    }
    
    void checkSyncLock() {
        if (!threadData->syncPoint.mainSyncLocked())
            return;
        
        graphicsGL_MakeCurrent(threadData->window, 0);
        threadData->syncPoint.waitMainSync();
        graphicsGL_MakeCurrent(threadData->window, glCtx);
        
        fpsLimiter.resetFrameAdjust();
    }
    
    double averageFPS() {
        double ret = 0;
        SDL_LockMutex(avgFPSLock);
        for (double times : avgFPSData)
            ret += times;
        
        ret = ret > 0 && !avgFPSData.empty() ? avgFPSData.size() / ret : 0;
        SDL_UnlockMutex(avgFPSLock);
        return ret;
    }
    
    void setLock(bool force = false) {
        if (!(force || multithreadedMode)) return;

	        SDL_threadID currentThread = SDL_ThreadID();
        if (glResourceLockOwner == currentThread) {
            ++glResourceLockDepth;
            return;
        }
        
        SDL_LockMutex(glResourceLock);
        glResourceLockOwner = currentThread;
        glResourceLockDepth = 1;
        graphicsGL_MakeCurrent(threadData->window, threadData->glContext);
    }

    void releaseLock(bool force = false) {
        if (!(force || multithreadedMode)) return;

	        SDL_threadID currentThread = SDL_ThreadID();
        if (glResourceLockOwner != currentThread || glResourceLockDepth == 0)
            return;

        if (--glResourceLockDepth > 0)
            return;

        glResourceLockOwner = 0;
        
        SDL_UnlockMutex(glResourceLock);
    }

    void updateAvgFPS() {
        SDL_LockMutex(avgFPSLock);
        if (avgFPSData.size() > 40)
            avgFPSData.erase(avgFPSData.begin());
        
        double time = shState->runTime();
        avgFPSData.push_back(time - last_avg_update);
        last_avg_update = time;
        SDL_UnlockMutex(avgFPSLock);
        mkxp_publishAverageFPS(averageFPS());
    }

    void rebaseAverageFrameClock(double now) {
        frameDiagnostics.resetTiming();
        ++timingEpoch;
        SDL_LockMutex(avgFPSLock);
        avgFPSData.clear();
        last_avg_update = now;
        SDL_UnlockMutex(avgFPSLock);
        publishFrameTiming(true);
    }

    /* Blit the frozen scene buffer to the screen and swap.
     * Used by fadeout/fadein when the scene is frozen. */
    void blitFrozenSceneToScreen() {
        IOSFrameSubmissionScope framePermit;
        while (!framePermit) {
            checkPause();
            if (threadData->rqTerm || mkxp_isTerminateRequested())
                return;
            SDL_Delay(1);
            framePermit.acquire();
        }
        if (!tickIsShown()) {
            framePermit.finish();
            checkPause();
            return;
        }
        if (frameDiagnostics.isCapturing())
            frameDiagnostics.beginRender(diagnosticTime());
        int scaleIsSpecial = GLMeta::blitScaleIsSpecial(
            integerScaleBuffer, false,
            IntRect(0, 0, scSize.x, scSize.y),
            frozenScene, IntRect(0, 0, scRes.x, scRes.y));

        GLMeta::blitBeginScreen(winSize, scaleIsSpecial);
        GLMeta::blitSource(frozenScene, scaleIsSpecial);

        FBO::clear();
        metaBlitBufferFlippedScaled(scaleIsSpecial);

        GLMeta::blitEnd();

        swapGLBuffer();
        framePermit.finish();
        checkPause();
    }

    /* Host pause-menu capture (mkxp_requestPausedFrameCapture). Called only
     * from the presentation drain on this thread, between frames: reads back
     * the image the player is looking at, at the game's native resolution
     * (the frozen scene during Graphics.freeze, otherwise the last composited
     * screen), and publishes it as an opaque top-down RGBA snapshot. Screen
     * framebuffers already store row 0 at the top, like Bitmap#get_raw. */
    void capturePausedFrame() {
        TEXFBO &source = frozen ? frozenScene : screen.getPP().frontBuffer();
        const int width = source.width;
        const int height = source.height;
        if (source.fbo == FBO::ID(0) || width <= 0 || height <= 0 ||
            width > MKXP_SNAPSHOT_MAX_DIMENSION ||
            height > MKXP_SNAPSHOT_MAX_DIMENSION) {
            mkxp_setSnapshot(nullptr, 0, 0);
            return;
        }
        std::vector<unsigned char> pixels(
            static_cast<size_t>(width) * static_cast<size_t>(height) * 4);
        // Only this readback's own error may veto the capture.
        for (int i = 0; i < 8 && gl.GetError() != GL_NO_ERROR; ++i) {}
        const FBO::ID previous = FBO::boundFramebufferID;
        FBO::bind(source.fbo);
        gl.ReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE,
                      pixels.data());
        FBO::bind(previous);
        if (gl.GetError() != GL_NO_ERROR) {
            mkxp_setSnapshot(nullptr, 0, 0);
            mkxp_debugLog("WARN", "graphics.cpp", "Paused frame readback failed");
            return;
        }
        for (size_t alpha = 3; alpha < pixels.size(); alpha += 4)
            pixels[alpha] = 255;
        mkxp_setSnapshot(pixels.data(), width, height);
    }

    /* The host closes the frame gate before requesting a pause. At this
     * checkpoint all frame scopes have drained; glFinish makes the native
     * acknowledgement mean that ANGLE/Metal has no outstanding work. */
    void checkPause() {
        // Service a host-requested close/resize even before the lifecycle
        // pause message arrives. This is an RGSS safe point: no Ruby-facing
        // GFX operation owns the global resource lock here.
        mkxp_servicePresentationDrain();
        if (mkxp_isPresentationOperationActiveOnCurrentThread())
            return;
        if (!mkxp_isPaused() && !mkxp_isPauseRequested())
            return;

        // Settings can request an audio/runtime pause without closing the
        // compositor. In that case there was no presentation-drain request,
        // so establish the same GPU-quiescent boundary explicitly.
        if (!mkxp_isPresentationSuspended()) {
            glFinish();
            mkxp_reportGPUQuiesced();
        }
        mkxp_checkPause();

        /* Reset frame timing so the limiter doesn't try to catch up. */
        fpsLimiter.resetFrameAdjust();
        rebaseAverageFrameClock(shState->runTime());
    }
};

static void capturePausedFrameFromDrain() {
    if (s_pausedFrameCaptureOwner)
        s_pausedFrameCaptureOwner->capturePausedFrame();
}

Graphics::Graphics(RGSSThreadData *data) {
    p = new GraphicsPrivate(data);
    // The simulation starts at the RGSS default (40 for XP), even when a
    // script never writes Graphics.frame_rate. Display refresh is exclusively
    // a presentation concern. An explicit fixed target wins with VSync on too.
    if (data->config.fixedFramerate > 0) {
        p->fpsLimiter.setDesiredFPS(data->config.fixedFramerate);
    } else if (data->config.fixedFramerate < 0) {
        p->fpsLimiter.disabled = true;
    }
}

Graphics::~Graphics() {
    const auto &frames = p->frameDiagnostics.capturedSwaps();
    const char *runtimeRoot = mkxp_getManagedConfigDir();
    if (!frames.empty() && runtimeRoot && *runtimeRoot) {
        const std::string path = std::string(runtimeRoot) + "/frame-pacing.csv";
        FILE *trace = std::fopen(path.c_str(), "w");
        if (trace) {
            std::fprintf(trace, "# rpgmr-swap-trace-v4 truncated=%d; wall-clock phases; gc_cpu_ms=collecting-thread CPU for gap+update drain, not GPU or physical display delivery; -1=unobserved\n",
                         p->frameDiagnostics.captureWasTruncated() ? 1 : 0);
            std::fprintf(trace, "monotonic_seconds,swap_duration_ms,sequence,segment,target_fps,milliscale,succeeded,update_sequence,outside_update_ms,update_before_pacing_ms,render_before_pacing_ms,limiter_wait_ms,presentation_gate_ms,update_total_ms,update_tail_ms,reported_refresh_rate,applied_swap_interval,externally_paced,gc_wall_ms,gc_cpu_ms,gc_count,gc_cpu_samples,refresh_anchor_seconds,refresh_period_ms\n");
            for (const auto &frame : frames)
                std::fprintf(trace, "%.9f,%.6f,%llu,%llu,%u,%d,%d,%llu,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%d,%d,%d,%.6f,%.6f,%u,%u,%.9f,%.6f\n", frame.monotonicSeconds,
                             frame.durationMS, static_cast<unsigned long long>(frame.sequence),
                             static_cast<unsigned long long>(frame.segment), frame.targetFPS,
                             frame.milliscale, frame.succeeded ? 1 : 0,
                             static_cast<unsigned long long>(frame.updateSequence),
                             frame.outsideUpdateMS, frame.updateBeforePacingMS,
                             frame.renderBeforePacingMS, frame.limiterWaitMS,
                             frame.presentationGateMS, frame.updateTotalMS,
                             frame.updateTailMS, frame.reportedRefreshRate,
                             frame.appliedSwapInterval, frame.externallyPaced ? 1 : 0,
                             frame.gcWallMS, frame.gcCPUMS, frame.gcCount, frame.gcCPUSamples,
                             frame.refreshAnchorSeconds, frame.refreshPeriodMS);
            const bool saved = std::fclose(trace) == 0;
            mkxp_debugLog(saved ? "FRAME_TRACE" : "ERROR", "graphics.cpp",
                          saved ? "Bounded swap trace saved to frame-pacing.csv" : "Unable to finish swap trace");
        } else {
            mkxp_debugLog("ERROR", "graphics.cpp", "Unable to create bounded swap trace");
        }
    }
    if (p->frameDiagnostics.incidents.isEnabled()) {
        const auto &recorder = p->frameDiagnostics.incidents;
        const std::string path = std::string(mkxp_getManagedConfigDir()) +
            "/frame-incidents-" + std::to_string(SDL_GetPerformanceCounter()) + ".jsonl";
        const std::string partialPath = path + ".partial";
        FILE *report = std::fopen(partialPath.c_str(), "w");
        if (report) {
            std::fprintf(report, "{\"schemaVersion\":2,\"kind\":\"session\",\"context\":%s,"
                "\"episodes\":%zu,\"ringTruncated\":%s,\"physicalPresentationMeasured\":false}\n",
                mkxp_getRuntimeDiagnosticContext(), recorder.size(),
                recorder.bufferWasTruncated() ? "true" : "false");
            for (std::size_t episode = 0; episode < recorder.size(); ++episode) {
                const auto &event = recorder.capturedEpisodes()[episode];
                std::fprintf(report, "{\"kind\":\"episode\",\"id\":%zu,\"trigger\":%.6f,\"truncated\":%s}\n",
                    episode, event.trigger, event.truncated ? "true" : "false");
                for (const auto &f : event.frames) {
                    std::fprintf(report, "{\"kind\":\"frame\",\"episode\":%zu,\"time\":%.6f,"
                        "\"sequence\":%llu,\"segment\":%llu,\"flags\":%u,\"fps\":%u,\"scale\":%d,"
                        "\"intervalMS\":%.3f,\"outsideUpdateMS\":%.3f,\"updateBeforePacingMS\":%.3f,"
                        "\"renderMS\":%.3f,\"limiterMS\":%.3f,\"gateMS\":%.3f,\"swapMS\":%.3f,"
                        "\"updateMS\":%.3f,\"tailMS\":%.3f,\"resourceMS\":%.3f,\"resourceCount\":%u,"
                        "\"gcMS\":%.3f,\"gcCount\":%u,\"gcCPUMS\":%.3f,\"gcCPUSamples\":%u,\"refreshHz\":%d,\"swapInterval\":%d,"
                        "\"thermal\":%d,\"lowPower\":%d}\n",
                        episode, f.time, (unsigned long long)f.sequence, (unsigned long long)f.segment,
                        f.flags, f.targetFPS, f.scale, f.intervalMS, f.outsideUpdateMS,
                        f.updateBeforePacingMS, f.renderMS, f.limiterMS, f.gateMS, f.swapMS,
                        f.updateMS, f.tailMS, f.resourceMS, f.resourceCount, f.gcMS, f.gcCount, f.gcCPUMS, f.gcCPUSamples,
                        f.refresh, f.swapInterval, f.thermal, f.lowPower);
                }
            }
            const bool writeOK = std::ferror(report) == 0;
            const bool closeOK = std::fclose(report) == 0;
            const bool saved = writeOK && closeOK &&
                std::rename(partialPath.c_str(), path.c_str()) == 0;
            if (!saved) std::remove(partialPath.c_str());
            mkxp_debugLog(saved ? "FRAME_INCIDENTS" : "ERROR", "graphics.cpp",
                saved ? "Automatic frame incident report saved" : "Frame incident report write failed");
        }
    }
    delete p;
}

double Graphics::getDelta() {
    return p->last_delta * 1000000.0;
}

double Graphics::gameTime() {
    return p->gameClock.now(shState->runTime());
}

double Graphics::lastUpdate() {
    return p->last_update;
}

void Graphics::update(bool checkForShutdown) {
    // Pause before resize, compositing or any other GL work whenever the host
    // has already requested suspension. The final swap is guarded separately
    // for a state change arriving halfway through this update.
    IOS_CHECK_PAUSE();
    p->reconcileDisplayClock();
    p->frameDiagnostics.configureAutomaticCapture(mkxp_getFrameDiagnosticsEnabled() != 0);
    p->frameDiagnostics.context(p->runtimeTargetFPS(), p->timeScalePacer.milliscale(),
        p->currentDisplayRate(), mkxp_isTextInputActive() || mkxp_isKeyboardPresented(),
        mkxp_getRuntimeThermalState(), mkxp_getRuntimeLowPowerMode());
    // Bounded automatic incidents and explicit traces share these clocks. The scope
    // includes native update work; the gap between scopes includes Ruby and
    // other native calls, so it must not be labelled Ruby CPU time.
    struct UpdateObservation {
        RuntimeFrameDiagnostics &diagnostics;
        bool enabled;
        ~UpdateObservation() {
            if (enabled) {
                double resourceMS = 0, gcMS = 0, gcCPUMS = 0;
                unsigned int resources = 0, collections = 0, cpuSamples = 0;
                mkxp_takeRuntimeActivityWithCPU(&resourceMS, &resources, &gcMS, &collections,
                                              &gcCPUMS, &cpuSamples);
                diagnostics.activity(resourceMS, resources, gcMS, collections, gcCPUMS, cpuSamples);
                diagnostics.endGraphicsUpdate(GraphicsPrivate::diagnosticTime());
            }
        }
    } observation{p->frameDiagnostics, p->frameDiagnostics.isCapturing()};
    if (observation.enabled)
        p->frameDiagnostics.beginGraphicsUpdate(GraphicsPrivate::diagnosticTime());
    p->frameDiagnostics.update(GraphicsPrivate::diagnosticTime());
    p->traceGraphicsHealth("update");
    p->publishFrameTiming();

    if (mkxp_isGLContextBroken()) {
        mkxp_setErrorMessage(
            "The graphics context crashed. Close FGplay from the app switcher and reopen it.");
        shState->checkShutdown();
        return;
    }
    p->threadData->rqWindowAdjust.wait();
    p->synchronizeRuntimeTimeScale();
    double now = shState->runTime();
    if (mkxp_takeFrameTimingResetRequest()) {
        // A screenshot, keyboard activation or other short UIKit operation
        // can stop both Metal and the RGSS thread without a scene lifecycle
        // transition. Treat the interruption as zero timing debt. One RGSS
        // simulation tick always represents one nominal logical frame.
        p->last_delta =
            p->timeScalePacer.nominalLogicalTickSeconds(
                p->runtimeTargetFPS());
        if (p->last_update > 0)
            p->gameClock.countRealGap(p->last_update, now);
        p->fpsLimiter.rebase();
        p->rebaseAverageFrameClock(now);
    } else if (p->last_update > 0) {
        // Convert measured wall time to logical game time exactly once.
        // Across N evenly paced ticks, wall deltas still sum to one real
        // second; this multiplication makes delta- and frame-driven code both
        // advance N seconds, not N squared.
        p->last_delta = p->timeScalePacer.logicalDeltaSeconds(
            now - p->last_update);
    } else {
        p->last_delta =
            p->timeScalePacer.nominalLogicalTickSeconds(
                p->runtimeTargetFPS());
    }
    p->last_update = now;
    
    // update Input.repeat timing, rounding the framerate to the nearest 2
    {
        static const double mult = 2.0;
        double afr = std::abs(averageFrameRate()); // abs shouldn't be necessary but that's ok
        afr += mult / 2;
        afr -= std::fmod(afr, mult);
        shState->input().recalcRepeat(std::floor(afr));
    }
    
    if (checkForShutdown)
        p->checkShutDownReset();

    IOSFrameSubmissionScope framePermit;
    while (!framePermit) {
        IOS_CHECK_PAUSE();
        if (p->threadData->rqTerm || mkxp_isTerminateRequested())
            return;
        SDL_Delay(1);
        framePermit.acquire();
    }

    p->checkSyncLock();

    if (p->frozen) {
        // RGSS scripts still call Graphics.update while the scene is frozen,
        // especially for Ruby-driven transitions that animate over a frozen
        // snapshot. Returning immediately here makes Graphics.delta_s collapse
        // toward zero and those timers never advance on iOS.
        p->blitFrozenSceneToScreen();
        p->updateAvgFPS();
        framePermit.finish();
        IOS_CHECK_PAUSE();
        return;
    }
    
    if (p->fpsLimiter.frameSkipRequired()) {
        if (p->useFrameSkip) {
            /* Skip frame */
            p->finishSimulationTickWithoutSwap();
            framePermit.finish();
            IOS_CHECK_PAUSE();
            return;
        }
        // Keep the expired deadline when drawing the late frame. delay()
        // skips another full-frame wait and anchors the next deadline to now;
        // the subsequent swap can still block on presentation. Resetting here
        // extended a script/GC stall by an extra interval. The limiter already
        // prevents catch-up bursts.
    }

    p->checkResize();
    p->redrawScreen();

    framePermit.finish();
    IOS_CHECK_PAUSE();
}

void Graphics::freeze() {
    IOS_CHECK_PAUSE();
    IOSFrameSubmissionScope framePermit;
    while (!framePermit) {
        IOS_CHECK_PAUSE();
        if (p->threadData->rqTerm || mkxp_isTerminateRequested())
            return;
        SDL_Delay(1);
        framePermit.acquire();
    }
    p->frozen = true;
    p->frameDiagnostics.markTransition();
    p->traceGraphicsHealth("freeze", true);
    
    p->checkShutDownReset();
    p->checkResize();
    
    /* Capture scene into frozen buffer */
    p->compositeToBuffer(p->frozenScene);
    framePermit.finish();
    IOS_CHECK_PAUSE();
}

void Graphics::transition(int duration, const char *filename, int vague) {
    IOS_CHECK_PAUSE();
    p->frameDiagnostics.markTransition();
    p->traceGraphicsHealth("transition_begin", true);
    IOSFrameSubmissionScope setupPermit;
    while (!setupPermit) {
        IOS_CHECK_PAUSE();
        if (p->threadData->rqTerm || mkxp_isTerminateRequested())
            return;
        SDL_Delay(1);
        setupPermit.acquire();
    }

    p->checkSyncLock();
    
    if (!p->frozen)
        return;
    
    vague = clamp(vague, 1, 256);
    Bitmap *transMap = *filename ? new Bitmap(filename) : 0;
    
    setBrightness(255);
    
    /* Capture new scene */
    p->screen.composite();
    
    /* The PP frontbuffer will hold the current scene after the
     * composition step. Since the backbuffer is unused during
     * the transition, we can reuse it as the target buffer for
     * the final rendered image. */
    TEXFBO &currentScene = p->screen.getPP().frontBuffer();
    TEXFBO &transBuffer = p->screen.getPP().backBuffer();
    
    /* If no transition bitmap is provided,
     * we can use a simplified shader */
    TransShader &transShader = shState->shaders().trans;
    SimpleTransShader &simpleShader = shState->shaders().simpleTrans;
    
    // Handle high-res.
    Vec2i transSize(p->scResLores.x, p->scResLores.y);

    setupPermit.finish();
    
    for (int i = 0; i < duration; ++i) {
        IOS_CHECK_PAUSE();
        /* We need to clean up transMap properly before
         * a possible longjmp, so we manually test for
         * shutdown/reset here */
        if (p->threadData->rqTerm || mkxp_isTerminateRequested()) {
            delete transMap;
            p->shutdown();
            return;
        }
        
        if (p->threadData->rqReset) {
            delete transMap;
            getActiveScriptBinding()->reset();
            return;
        }
        
        p->checkSyncLock();
        IOSFrameSubmissionScope framePermit;
        while (!framePermit) {
            IOS_CHECK_PAUSE();
            if (p->threadData->rqTerm || mkxp_isTerminateRequested()) {
                delete transMap;
                return;
            }
            SDL_Delay(1);
            framePermit.acquire();
        }
        
        if (!p->tickIsShown()) {
            framePermit.finish();
            p->updateAvgFPS();
            IOS_CHECK_PAUSE();
            continue;
        }

        const float prog = i * (1.0f / duration);
        
        if (transMap) {
            transShader.bind();
            transShader.applyViewportProj();
            transShader.setFrozenScene(p->frozenScene.tex);
            transShader.setCurrentScene(currentScene.tex);
            if (transMap->hasHires()) {
                Debug() << "BUG: High-res Graphics transMap not implemented";
            }
            transShader.setTransMap(transMap->getGLTypes().tex);
            transShader.setVague(vague / 256.0f);
            transShader.setTexSize(transSize);
            transShader.setProg(prog);
        } else {
            simpleShader.bind();
            simpleShader.applyViewportProj();
            simpleShader.setFrozenScene(p->frozenScene.tex);
            simpleShader.setCurrentScene(currentScene.tex);
            simpleShader.setTexSize(transSize);
            simpleShader.setProg(prog);
        }

        glState.blend.pushSet(false);
        
        /* Draw the composed frame to a buffer first
         * (we need this because we're skipping PingPong) */
        FBO::bind(transBuffer.fbo);
        FBO::clear();
        p->screenQuad.draw();
        
        p->checkResize();
        
        /* Then blit it flipped and scaled to the screen */
        FBO::unbind();
        FBO::clear();
        
        int scaleIsSpecial = GLMeta::blitScaleIsSpecial(p->integerScaleBuffer, false, IntRect(0, 0, p->scSize.x, p->scSize.y), transBuffer, IntRect(0, 0, p->scRes.x, p->scRes.y));

        GLMeta::blitBeginScreen(Vec2i(p->winSize), scaleIsSpecial);
        GLMeta::blitSource(transBuffer, scaleIsSpecial);
        p->metaBlitBufferFlippedScaled(scaleIsSpecial);
        GLMeta::blitEnd();
        
        p->swapGLBuffer();
        glState.blend.pop();
        framePermit.finish();
        /* Call this manually, as redrawScreen() is not called during this loop. */
        p->updateAvgFPS();
        IOS_CHECK_PAUSE();
    }
    
    delete transMap;
    
    p->frozen = false;
    p->frameDiagnostics.markTransition();
    p->traceGraphicsHealth("transition_end", true);
}

void Graphics::frameReset() {p->fpsLimiter.resetFrameAdjust();}

static void guardDisposed() {}

DEF_ATTR_RD_SIMPLE(Graphics, FrameRate, int, p->frameRate)

DEF_ATTR_SIMPLE(Graphics, FrameCount, int, p->frameCount)

void Graphics::setFrameRate(int value) {
    const int requested = std::max(value, 1);
    if (p->frameRate == requested) return;
    const int previousTarget = p->runtimeTargetFPS();
    p->frameRate = requested;
    p->applyFrameRate(previousTarget);
}

void Graphics::setOwnTurbo(bool on) {
    if (p->ownTurbo == on) return;
    const int previousTarget = p->runtimeTargetFPS();
    p->ownTurbo = on;
    if (previousTarget != p->runtimeTargetFPS())
        p->applyFrameRate(previousTarget);
}

double Graphics::averageFrameRate() {
    return p->averageFPS();
}

void Graphics::wait(int duration) {
    for (int i = 0; i < duration; ++i) {
        IOS_CHECK_PAUSE();
        p->checkShutDownReset();
        p->redrawScreen();
        IOS_CHECK_PAUSE();
    }
}

void Graphics::fadeout(int duration) {
    FBO::unbind();
    
    float curr = p->brightness;
    float diff = 255.0f - curr;
    
    for (int i = duration - 1; i > -1; --i) {
        setBrightness(diff + (curr / duration) * i);
        
        if (p->frozen) {
            p->blitFrozenSceneToScreen();
        } else {
            update();
        }
    }
}

void Graphics::fadein(int duration) {
    FBO::unbind();
    
    float curr = p->brightness;
    float diff = 255.0f - curr;
    
    for (int i = 1; i <= duration; ++i) {
        setBrightness(curr + (diff / duration) * i);
        
        if (p->frozen) {
            p->blitFrozenSceneToScreen();
        } else {
            update();
        }
    }
}

Bitmap *Graphics::snapToBitmap() {
    IOS_CHECK_PAUSE();
    IOSFrameSubmissionScope framePermit;
    while (!framePermit) {
        IOS_CHECK_PAUSE();
        if (p->threadData->rqTerm || mkxp_isTerminateRequested())
            return nullptr;
        SDL_Delay(1);
        framePermit.acquire();
    }
    p->screen.composite();

    if (shState->config().enableHires) {
        // TODO: Maybe don't reconstruct this struct every time?
        TEXFBO tf;
        tf.width = width();
        tf.height = height();
        tf.selfHires = &p->screen.getPP().frontBuffer();

        return new Bitmap(tf);
    }

    return new Bitmap(p->screen.getPP().frontBuffer());
}

int Graphics::width() const { return p->scResLores.x; }

int Graphics::height() const { return p->scResLores.y; }

int Graphics::widthHires() const { return p->scRes.x; }

int Graphics::heightHires() const { return p->scRes.y; }

bool Graphics::isPingPongFramebufferActive() const {
    return p->screen.getPP().frontBuffer().fbo == FBO::boundFramebufferID || p->screen.getPP().backBuffer().fbo == FBO::boundFramebufferID;
}

int Graphics::displayContentWidth() const {
    return p->scSize.x;
}

int Graphics::displayContentHeight() const {
    return p->scSize.y;
}

int Graphics::displayWidth() const {
    SDL_DisplayMode dm{};
    SDL_GetCurrentDisplayMode(SDL_GetWindowDisplayIndex(shState->sdlWindow()), &dm);
    return dm.w / p->backingScaleFactor;
}

int Graphics::displayHeight() const {
    SDL_DisplayMode dm{};
    SDL_GetCurrentDisplayMode(SDL_GetWindowDisplayIndex(shState->sdlWindow()), &dm);
    return dm.h / p->backingScaleFactor;
}

void Graphics::resizeScreen(int width, int height) {
    IOS_CHECK_PAUSE();
    IOSFrameSubmissionScope framePermit;
    while (!framePermit) {
        IOS_CHECK_PAUSE();
        if (p->threadData->rqTerm || mkxp_isTerminateRequested())
            return;
        SDL_Delay(1);
        framePermit.acquire();
    }
    p->threadData->rqWindowAdjust.wait();
    p->checkResize(true);
    
    Vec2i sizeLores(width, height);

    if (shState->config().enableHires) {
        double framebufferScalingFactor = shState->config().framebufferScalingFactor;
        width = (int)lround(framebufferScalingFactor * width);
        height = (int)lround(framebufferScalingFactor * height);
    }

    Vec2i size(width, height);
    
    if (p->scRes == size && p->scResLores == sizeLores)
        return;
    
    p->scRes = size;
    p->scResLores = sizeLores;
    
    p->screen.setResolution(width, height);
    
    if (p->integerScaleActive)
        p->rebuildIntegerScaleBuffer();
    
    TEXFBO::allocEmpty(p->frozenScene, width, height);
    
    FloatRect screenRect(0, 0, width, height);
    p->screenQuad.setTexPosRect(screenRect, screenRect);
    
    glState.scissorBox.set(IntRect(0, 0, p->scRes.x, p->scRes.y));
    
    /* Trigger a size recalculation so the viewport is updated. */
    p->recalculateScreenSize(shState->config().fixedAspectRatio);
    p->updateScreenResoRatio(p->threadData);
    SDL_Rect screen = {p->scOffset.x, p->scOffset.y, p->scSize.x, p->scSize.y};
    p->threadData->ethread->notifyGameScreenChange(screen);
}

void Graphics::resizeWindow(int width, int height, bool center) {
    /* On iOS the window is always fullscreen — resizing is meaningless. */
    (void)width; (void)height; (void)center;
    return;
}

bool Graphics::updateMovieInput(Movie *movie) {
    return p->threadData->rqTerm || mkxp_isTerminateRequested() ||
           p->threadData->rqReset;
}

void Graphics::playMovie(const char *filename, int volume_, bool skippable) {
    if (shState->config().enableHires) {
        Debug() << "BUG: High-res Graphics playMovie not implemented";
    }

    // Fast-reject formats TheoraPlay cannot decode (AVI, MP4, etc.).
    // RMXP games commonly ship .avi intros that rely on a Windows-only
    // plugin DLL (rubyscreen.dll). Without an extension gate the
    // decoder thread spins forever on an unparseable file, which then
    // causes the Ruby thread to hang in preparePlayback()'s init loop
    // and the user gets a black screen they cannot escape.
    {
        const char *dot = filename ? strrchr(filename, '.') : nullptr;
        bool supported = false;
        if (dot) {
            // Accept anything Ogg-based. Matches TheoraPlay's capabilities.
            static const char *ok[] = {".ogv", ".ogg", ".ogm", nullptr};
            for (int i = 0; ok[i]; ++i) {
                if (strcasecmp(dot, ok[i]) == 0) { supported = true; break; }
            }
        }
        if (!supported) {
            char buf[600];
            snprintf(buf, sizeof(buf), "skipping unsupported format: %s",
                     filename ? filename : "(null)");
            mkxp_debugLog("MOVIE", "graphics.cpp [C++]", buf);
            return;
        }
    }

    Movie *movie = new Movie(skippable);
    MovieOpenHandler handler(movie->srcOps);
    shState->fileSystem().openRead(handler, filename);
    float volume = volume_ * 0.01f;
    
    if (movie->preparePlayback()) {        
        Sprite movieSprite;
        
        // Currently this stretches to fit the screen. VX Ace behavior is to center it and let the edges run off
        movieSprite.setBitmap(movie->videoBitmap);
        double ratio = std::min((double)width() / movie->video->width, (double)height() / movie->video->height);
        movieSprite.setZoomX(ratio);
        movieSprite.setZoomY(ratio);
        movieSprite.setX((width() / 2) - (movie->video->width * ratio / 2));
        movieSprite.setY((height() / 2) - (movie->video->height * ratio / 2));
        
        Sprite letterboxSprite;
        Bitmap letterbox(width(), height());
        letterbox.fillRect(0, 0, width(), height(), Vec4(0,0,0,255));
        letterboxSprite.setBitmap(&letterbox);
        
        letterboxSprite.setZ(4999);
        movieSprite.setZ(5001);
        
        movie->play(volume);
    }
    
    delete movie;
}

void Graphics::screenshot(const char *filename) {
    p->threadData->rqWindowAdjust.wait();
    Bitmap *ss = snapToBitmap();
    if (!ss)
        return;
    ss->saveToFile(filename);
    ss->dispose();
    delete ss;
}

DEF_ATTR_RD_SIMPLE(Graphics, Brightness, int, p->brightness)

void Graphics::setBrightness(int value) {
    value = clamp(value, 0, 255);
    
    if (p->brightness == value)
        return;
    
    p->brightness = value;
    p->screen.setBrightness(value / 255.0);
    if (value == 0 || value == 255)
        p->traceGraphicsHealth("brightness_boundary", true);
}

void Graphics::reset() {
    /* Dispose all live Disposables and mark them detached.
     * On iOS, Ruby GC may free these objects in a later session —
     * ~Disposable must skip remDisposable for detached objects. */
    IntruListLink<Disposable> *iter;
    
    for (iter = p->dispList.begin(); iter != p->dispList.end(); ) {
        IntruListLink<Disposable> *next = iter->next;
        iter->data->dispose();
        iter->data->detached = true;
        iter->prev = 0;
        iter->next = 0;
        iter = next;
    }
    
    p->dispList.clear();
    
    /* Reset attributes (frame count not included) */
    p->fpsLimiter.resetFrameAdjust();
    p->frozen = false;
    p->screen.getPP().clearBuffers();
    
    setFrameRate(DEF_FRAMERATE);
    setBrightness(255);
    
    // Always update at least once to clear the screen
    if (p->threadData->rqResetFinish)
        update();
    else
        repaintWait(p->threadData->rqResetFinish, false);
    p->threadData->rqReset.clear();
}

void Graphics::center() {
    p->threadData->rqWindowAdjust.wait();
    if (getFullscreen())
        return;
    
    p->threadData->ethread->requestWindowCenter();
}

bool Graphics::getFullscreen() const {
    return p->threadData->ethread->getFullscreen();
}

void Graphics::setFullscreen(bool value) {
    p->threadData->ethread->requestFullscreenMode(value);
}

bool Graphics::getShowCursor() const {
    return p->threadData->ethread->getShowCursor();
}

void Graphics::setShowCursor(bool value) {
    p->threadData->ethread->requestShowCursor(value);
}

bool Graphics::getFixedAspectRatio() const
{
    // It's a bit hacky to expose config values as a Graphics
    // attribute, but there's really no point in state duplication
    return shState->config().fixedAspectRatio;
}

void Graphics::setFixedAspectRatio(bool value)
{
    shState->config().fixedAspectRatio = value;
    p->recalculateScreenSize(p->threadData->config.fixedAspectRatio);
    p->findHighestIntegerScale();
    p->recalculateScreenSize(p->threadData->config.fixedAspectRatio);
    p->updateScreenResoRatio(p->threadData);
}

int Graphics::getSmoothScaling() const
{
    // Same deal as with fixed aspect ratio
    return shState->config().smoothScaling;
}

void Graphics::setSmoothScaling(int value)
{
    shState->config().smoothScaling = value;
}

bool Graphics::getIntegerScaling() const
{
    return p->integerScaleActive;
}

void Graphics::setIntegerScaling(bool value)
{
    p->integerScaleActive = value;
    p->findHighestIntegerScale();
    p->rebuildIntegerScaleBuffer();
    
    p->recalculateScreenSize(p->threadData->config.fixedAspectRatio);
    p->updateScreenResoRatio(p->threadData);
}

bool Graphics::getLastMileScaling() const
{
    return p->integerLastMileScaling;
}

void Graphics::setLastMileScaling(bool value)
{
    p->integerLastMileScaling = value;
    p->recalculateScreenSize(p->threadData->config.fixedAspectRatio);
    p->updateScreenResoRatio(p->threadData);
}

bool Graphics::getThreadsafe() const
{
    return p->multithreadedMode;
}

void Graphics::setThreadsafe(bool value)
{
    p->multithreadedMode = value;
}

double Graphics::getScale() const {
    p->checkResize();
    return (double)(p->winSize.y / p->backingScaleFactor) / p->scRes.y;
    
}

void Graphics::setScale(double factor) {
    p->threadData->rqWindowAdjust.wait();
    factor = clamp(factor, 0.5, 4.0);

    if (factor == getScale())
        return;

    int widthpx = p->scRes.x * factor;
    int heightpx = p->scRes.y * factor;

    shState->eThread().requestWindowResize(widthpx, heightpx);
}

bool Graphics::getFrameskip() const { return p->useFrameSkip; }

void Graphics::setFrameskip(bool value) { p->useFrameSkip = value; }

Scene *Graphics::getScreen() const { return &p->screen; }

void Graphics::repaintWait(const AtomicFlag &exitCond, bool checkReset) {
    if (exitCond)
        return;
    
    /* Repaint the screen with the last good frame we drew */
    TEXFBO &lastFrame = p->screen.getPP().frontBuffer();

    while (!exitCond) {
        IOS_CHECK_PAUSE();
        shState->checkShutdown();
        
        if (checkReset)
            shState->checkReset();

        IOSFrameSubmissionScope framePermit;
        while (!framePermit) {
            IOS_CHECK_PAUSE();
            if (p->threadData->rqTerm || mkxp_isTerminateRequested())
                return;
            SDL_Delay(1);
            framePermit.acquire();
        }

        int scaleIsSpecial = GLMeta::blitScaleIsSpecial(
            p->integerScaleBuffer, false,
            IntRect(0, 0, p->scSize.x, p->scSize.y),
            lastFrame,
            IntRect(0, 0, p->scRes.x, p->scRes.y));
        GLMeta::blitBeginScreen(p->winSize, scaleIsSpecial);
        GLMeta::blitSource(lastFrame, scaleIsSpecial);
        FBO::clear();
        p->metaBlitBufferFlippedScaled(scaleIsSpecial);
        GLMeta::blitEnd();
        graphicsGL_SwapWindow(p->threadData->window);
        framePermit.finish();
        p->fpsLimiter.delay();
        
        p->threadData->ethread->notifyFrame();

        IOS_CHECK_PAUSE();
    }
}

void Graphics::lock(bool force) {
    for (;;) {
        // This is the central admission point used by Bitmap, Sprite,
        // Tilemap, Viewport, Graphics.reset and every other Ruby-facing GL
        // operation via GFX_LOCK/GFX_GUARD_EXC.
        mkxp_servicePresentationDrain();
        if (mkxp_beginPresentation())
            break;

        p->checkPause();
        if (p->threadData->rqTerm || mkxp_isTerminateRequested()) {
            /*
             * Closing the host deliberately seals presentation admission
             * before Ruby has necessarily reached its next Graphics.update.
             * Use the binding's canonical SystemExit path here so the RGSS
             * guard classifies this as an acknowledged shutdown, never as a
             * renderer failure shown to the player.
             */
            shState->checkShutdown();

            /* checkShutdown() cannot return while either termination flag is
             * set, but keep a message-free fallback for defensive builds with
             * a custom binding implementation. */
            throw Exception(Exception::SystemExit, " ");
        }
        SDL_Delay(1);
    }
    try {
        p->setLock(force);
    } catch (...) {
        // Admission already owns the recursive presentation mutex. If the
        // underlying Graphics lock fails, release the host gate before
        // propagating the native exception.
        mkxp_endPresentation();
        throw;
    }
}

void Graphics::unlock(bool force) {
    p->releaseLock(force);
    mkxp_endPresentation();
}

void Graphics::lockForDisposal() {
    mkxp_beginResourceDisposal();
    try {
        p->setLock();
    } catch (...) {
        mkxp_endResourceDisposal();
        throw;
    }
}

void Graphics::unlockForDisposal() {
    p->releaseLock();
    mkxp_endResourceDisposal();
}

void Graphics::addDisposable(Disposable *d) { p->dispList.append(d->link); }

void Graphics::remDisposable(Disposable *d) { p->dispList.remove(d->link); }

void Graphics::detachAllDisposables() {
    // Dispose GL resources while the current TexPool/GL context is still
    // valid. Without this, Ruby GC may later destruct a session-1 Bitmap
    // under session 2's GL context, releasing stale GL IDs into the new
    // TexPool and corrupting subsequent texture allocations.
    IntruListLink<Disposable> *iter = p->dispList.begin();
    IntruListLink<Disposable> *end = p->dispList.end();
    while (iter != end) {
        IntruListLink<Disposable> *next = iter->next;
        iter->data->dispose();
        iter->data->detached = true;
        iter->prev = 0;
        iter->next = 0;
        iter = next;
    }
    p->dispList.clear();
}

#undef GRAPHICS_THREAD_LOCK
