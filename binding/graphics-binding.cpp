/*
 ** graphics-binding.cpp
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

#include "config.h"
#include "graphics.h"
#include "sharedstate.h"
#include "binding-util.h"
#include "binding-types.h"
#include "exception.h"
#include "app_bridge.h"
#include "debugwriter.h"
#include <TargetConditionals.h>

RB_METHOD(graphicsDelta) {
    RB_UNUSED_PARAM;
    double value = 0.0;
    GFX_RUBY_GUARD(value = shState->graphics().getDelta(););
    return rb_float_new(value);
}

#if defined(MKXPZ_RUBY_VERSION_MAJOR) && MKXPZ_RUBY_VERSION_MAJOR == 1 && \
    defined(MKXPZ_RUBY_VERSION_MINOR) && MKXPZ_RUBY_VERSION_MINOR == 8
// Exported by the private Ruby 1.8 core (ruby18.patch, gc.c).
extern "C" double rpgmr_session_gc_pressure(void);
// rb_gc() labelled on the core's RPGMR_GC diagnostic line.
extern "C" void rpgmr_session_gc_collect(int why);
// Sweeps a pending lazy sweep for at most budget_ms.
extern "C" void rpgmr_session_gc_sweep_step(double budget_ms);
#define RPGMR_HAS_GC_PRESSURE 1
#define RPGMR_GC_FREEZE 4
// A full sweep is ~15-20 ms on iPhone; 1 ms per frame finishes it in under
// half a second, long before the next collection.
#define RPGMR_GC_SWEEP_BUDGET_MS 1.0
#endif

#if TARGET_OS_IPHONE
// iOS closes the app that ignores its memory notice. Pictures whose Ruby
// object is already garbage hold most of what can be given back: Ruby does not
// know how large they are, so on its own it collects them late. The rest are
// the engine's caches.
static void relieveMemoryPressure() {
    if (!mkxp_takeMemoryPressure())
        return;
    const uint64_t before = mkxp_memoryFootprint(), pictures = shState->pictureMemory();
#if defined(RPGMR_HAS_GC_PRESSURE)
    rpgmr_session_gc_collect(0);
    rpgmr_session_gc_sweep_step(1000.0);
#else
    rb_gc();
#endif
    GFX_GUARD_EXC(shState->releaseCachedMemory(););
    // The pause is not time the game has to catch up with.
    mkxp_requestFrameTimingReset();
    const auto megabytes = [](uint64_t bytes) { return (unsigned long long)(bytes >> 20); };
    Debug() << "RPGMR_MEMORY_NOTICE app_mb" << megabytes(before) << "->"
            << megabytes(mkxp_memoryFootprint()) << "pictures_mb" << megabytes(pictures)
            << "->" << megabytes(shState->pictureMemory());
}
#endif

RB_METHOD_GUARD(graphicsUpdate)
{
    RB_UNUSED_PARAM;
#if TARGET_OS_IPHONE
    relieveMemoryPressure();
#endif
#if RAPI_MAJOR >= 2
    drop_gvl_guard([](void*) -> void* {
        GFX_GUARD_EXC( shState->graphics().update(); );
        return 0;
    }, 0, 0, 0);
#else
#if defined(RPGMR_HAS_GC_PRESSURE)
    // Before the frame's work: the limiter then waits that much less.
    rpgmr_session_gc_sweep_step(RPGMR_GC_SWEEP_BUDGET_MS);
#endif
    shState->graphics().update();
#endif
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD(graphicsAverageFrameRate)
{
    RB_UNUSED_PARAM;
    double value = 0.0;
    GFX_RUBY_GUARD(value = shState->graphics().averageFrameRate(););
    return rb_float_new(value);
}

RB_METHOD(graphicsOwnTurbo)
{
    RB_UNUSED_PARAM;
    bool on = false;
    rb_get_args(argc, argv, "b", &on RB_ARG_END);
    GFX_RUBY_GUARD(shState->graphics().setOwnTurbo(on););
    return Qnil;
}

RB_METHOD_GUARD(graphicsFreeze)
{
    RB_UNUSED_PARAM;
    
#if RAPI_MAJOR >= 2
    drop_gvl_guard([](void*) -> void* {
        GFX_GUARD_EXC( shState->graphics().freeze(); );
        return 0;
    }, 0, 0, 0);
#else
    shState->graphics().freeze();
#if defined(RPGMR_HAS_GC_PRESSURE)
    // Ruby 1.8 collects in one 70-90 ms stop-the-world pause. A scene change
    // freezes the last frame on screen first, so collecting here when the heap
    // is at least half used hides a pause that would otherwise land mid-walk.
    if (rpgmr_session_gc_pressure() >= 0.5)
        rpgmr_session_gc_collect(RPGMR_GC_FREEZE);
#endif
#endif
    
    return Qnil;
}
RB_METHOD_GUARD_END

typedef struct {
    int duration;
    const char *filename;
    int vague;
} TransitionArgs;

RB_METHOD_GUARD(graphicsTransition)
{
    RB_UNUSED_PARAM;
    
    int duration = 8;
    const char *filename = "";
    int vague = 40;
    
    rb_get_args(argc, argv, "|izi", &duration, &filename, &vague RB_ARG_END);
    
#if RAPI_MAJOR >= 2
    TransitionArgs args = {duration, filename, vague};
    drop_gvl_guard([](void *args) -> void* {
        TransitionArgs &a = *((TransitionArgs*)args);
        GFX_GUARD_EXC( shState->graphics().transition(a.duration,
                                                      a.filename,
                                                      a.vague
                                                     ); );
        return 0;
    }, &args, 0, 0);
#else
    GFX_GUARD_EXC( shState->graphics().transition(duration, filename, vague); )
#endif
    
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD(graphicsFrameReset)
{
    RB_UNUSED_PARAM;
    
    GFX_RUBY_GUARD(shState->graphics().frameReset(););
    
    return Qnil;
}

#define DEF_GRA_PROP_I(PropName) \
RB_METHOD(graphics##Get##PropName) \
{ \
RB_UNUSED_PARAM; \
return rb_fix_new(shState->graphics().get##PropName()); \
} \
RB_METHOD(graphics##Set##PropName) \
{ \
RB_UNUSED_PARAM; \
int value; \
rb_get_args(argc, argv, "i", &value RB_ARG_END); \
GFX_RUBY_GUARD(shState->graphics().set##PropName(value);); \
return rb_fix_new(value); \
}

#define DEF_GRA_PROP_B(PropName) \
RB_METHOD(graphics##Get##PropName) \
{ \
RB_UNUSED_PARAM; \
return rb_bool_new(shState->graphics().get##PropName()); \
} \
RB_METHOD(graphics##Set##PropName) \
{ \
RB_UNUSED_PARAM; \
bool value; \
rb_get_args(argc, argv, "b", &value RB_ARG_END); \
GFX_RUBY_GUARD(shState->graphics().set##PropName(value);); \
return rb_bool_new(value); \
}

#define DEF_GRA_PROP_F(PropName) \
RB_METHOD(graphics##Get##PropName) \
{ \
RB_UNUSED_PARAM; \
return rb_float_new(shState->graphics().get##PropName()); \
} \
RB_METHOD(graphics##Set##PropName) \
{ \
RB_UNUSED_PARAM; \
double value; \
rb_get_args(argc, argv, "f", &value RB_ARG_END); \
GFX_RUBY_GUARD(shState->graphics().set##PropName(value);); \
return rb_float_new(value); \
}

RB_METHOD(graphicsWidth)
{
    RB_UNUSED_PARAM;
    
    return rb_fix_new(shState->graphics().width());
}

RB_METHOD(graphicsHeight)
{
    RB_UNUSED_PARAM;
    
    return rb_fix_new(shState->graphics().height());
}

RB_METHOD(graphicsDisplayWidth)
{
    RB_UNUSED_PARAM;
    
    return rb_fix_new(shState->graphics().displayWidth());
}

RB_METHOD(graphicsDisplayHeight)
{
    RB_UNUSED_PARAM;
    
    return rb_fix_new(shState->graphics().displayHeight());
}

RB_METHOD_GUARD(graphicsWait)
{
    RB_UNUSED_PARAM;
    
    int duration;
    rb_get_args(argc, argv, "i", &duration RB_ARG_END);
#if RAPI_MAJOR >= 2
    drop_gvl_guard([](void* d) -> void* {
        GFX_GUARD_EXC( shState->graphics().wait(*(int*)d); );
        return 0;
    }, (int*)&duration, 0, 0);
#else
    shState->graphics().wait(duration);
#endif
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(graphicsFadeout)
{
    RB_UNUSED_PARAM;
    
    int duration;
    rb_get_args(argc, argv, "i", &duration RB_ARG_END);
    
#if RAPI_MAJOR >= 2
    drop_gvl_guard([](void* d) -> void* {
        GFX_GUARD_EXC( shState->graphics().fadeout(*(int*)d); );
        return 0;
    }, (int*)&duration, 0, 0);
#else
    shState->graphics().fadeout(duration);
#endif
    
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(graphicsFadein)
{
    RB_UNUSED_PARAM;
    
    int duration;
    rb_get_args(argc, argv, "i", &duration RB_ARG_END);
    
#if RAPI_MAJOR >= 2
    drop_gvl_guard([](void* d) -> void* {
        GFX_GUARD_EXC( shState->graphics().fadein(*(int*)d); );
        return 0;
    }, (int*)&duration, 0, 0);
#else
    shState->graphics().fadein(duration);
#endif
    
    return Qnil;
}
RB_METHOD_GUARD_END

void bitmapInitProps(Bitmap *b, VALUE self);

RB_METHOD_GUARD(graphicsSnapToBitmap)
{
    RB_UNUSED_PARAM;
    
    Bitmap *result = 0;
    
    GFX_GUARD_EXC( result = shState->graphics().snapToBitmap(); );
    
    VALUE obj = wrapObject(result, BitmapType);
    bitmapInitProps(result, obj);
    
    return obj;
}
RB_METHOD_GUARD_END

RB_METHOD(graphicsResizeScreen)
{
    RB_UNUSED_PARAM;
    
    int width, height;
    rb_get_args(argc, argv, "ii", &width, &height RB_ARG_END);
    
    GFX_RUBY_GUARD(shState->graphics().resizeScreen(width, height););
    
    return Qnil;
}

RB_METHOD(graphicsResizeWindow)
{
    RB_UNUSED_PARAM;
    
    int width, height;
    bool center = false;
    rb_get_args(argc, argv, "ii|b", &width, &height, &center RB_ARG_END);
    
    
    GFX_RUBY_GUARD(
        shState->graphics().resizeWindow(width, height, center);
    );
    
    return Qnil;
}

RB_METHOD_GUARD(graphicsReset)
{
    RB_UNUSED_PARAM;
    
    GFX_GUARD_EXC( shState->graphics().reset(); );
    
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD(graphicsCenter)
{
    RB_UNUSED_PARAM;
    
    shState->graphics().center();
    return Qnil;
}

typedef struct {
    const char *filename;
    int volume;
    bool skippable;
} PlayMovieArgs;

void *playMovieInternal(void *args) {
    PlayMovieArgs *a = (PlayMovieArgs*)args;
    GFX_GUARD_EXC( shState->graphics().playMovie(a->filename, a->volume, a->skippable); );
    
    // Signals for shutdown or reset only make playMovie quit early,
    // so check again
    shState->checkShutdown();
    shState->checkReset();
    
    return 0;
}

RB_METHOD_GUARD(graphicsPlayMovie)
{
    RB_UNUSED_PARAM;
    
    VALUE filename, volumeArg, skippable;
    rb_scan_args(argc, argv, "12", &filename, &volumeArg, &skippable);
    SafeStringValue(filename);
    
    bool skip;
    rb_bool_arg(skippable, &skip);

    // TODO: Video control inputs (e.g. skip, pause)

    PlayMovieArgs args{};
    args.filename = RSTRING_PTR(filename);
    args.volume = (volumeArg == Qnil) ? 100 : NUM2INT(volumeArg);;
    args.skippable = skip;
#if RAPI_MAJOR >= 2
    drop_gvl_guard(playMovieInternal, &args, 0, 0);
#else
    playMovieInternal(&args);
#endif
    
    return Qnil;
}
RB_METHOD_GUARD_END

void graphicsScreenshotInternal(const char *filename)
{
    GFX_GUARD_EXC(shState->graphics().screenshot(filename););
}

RB_METHOD_GUARD(graphicsScreenshot)
{
    RB_UNUSED_PARAM;

    VALUE filename;
    rb_scan_args(argc, argv, "1", &filename);
    SafeStringValue(filename);
    
#if RAPI_MAJOR >= 2
    drop_gvl_guard([](void* fn) -> void* {
        graphicsScreenshotInternal((const char*)fn);
        return 0;
    }, (void*)RSTRING_PTR(filename), 0, 0);
#else
    graphicsScreenshotInternal(RSTRING_PTR(filename));
#endif
    return Qnil;
}
RB_METHOD_GUARD_END

DEF_GRA_PROP_I(FrameRate)
DEF_GRA_PROP_I(FrameCount)
DEF_GRA_PROP_I(Brightness)

DEF_GRA_PROP_B(Fullscreen)
DEF_GRA_PROP_B(ShowCursor)
DEF_GRA_PROP_F(Scale)
DEF_GRA_PROP_B(Frameskip)
DEF_GRA_PROP_B(FixedAspectRatio)
DEF_GRA_PROP_I(SmoothScaling)
DEF_GRA_PROP_B(IntegerScaling)
DEF_GRA_PROP_B(LastMileScaling)
DEF_GRA_PROP_B(Threadsafe)

#define INIT_GRA_PROP_BIND(PropName, prop_name_s) \
{ \
_rb_define_module_function(module, prop_name_s, graphics##Get##PropName); \
_rb_define_module_function(module, prop_name_s "=", graphics##Set##PropName); \
}

void graphicsBindingInit()
{
    VALUE module = rb_define_module("Graphics");
    
    _rb_define_module_function(module, "delta", graphicsDelta);
    _rb_define_module_function(module, "update", graphicsUpdate);
    _rb_define_module_function(module, "freeze", graphicsFreeze);
    _rb_define_module_function(module, "transition", graphicsTransition);
    _rb_define_module_function(module, "frame_reset", graphicsFrameReset);
    _rb_define_module_function(module, "screenshot", graphicsScreenshot);
    
    _rb_define_module_function(module, "__reset__", graphicsReset);
    
    INIT_GRA_PROP_BIND( FrameRate,  "frame_rate"  );
    INIT_GRA_PROP_BIND( FrameCount, "frame_count" );
    _rb_define_module_function(module, "average_frame_rate", graphicsAverageFrameRate);
    _rb_define_module_function(module, "engine_own_turbo", graphicsOwnTurbo);

    _rb_define_module_function(module, "width", graphicsWidth);
    _rb_define_module_function(module, "height", graphicsHeight);
    _rb_define_module_function(module, "display_width", graphicsDisplayWidth);
    _rb_define_module_function(module, "display_height", graphicsDisplayHeight);
    _rb_define_module_function(module, "wait", graphicsWait);
    _rb_define_module_function(module, "fadeout", graphicsFadeout);
    _rb_define_module_function(module, "fadein", graphicsFadein);
    _rb_define_module_function(module, "snap_to_bitmap", graphicsSnapToBitmap);
    _rb_define_module_function(module, "resize_screen", graphicsResizeScreen);
    _rb_define_module_function(module, "resize_window", graphicsResizeWindow);
    _rb_define_module_function(module, "center", graphicsCenter);
        
    INIT_GRA_PROP_BIND( Brightness, "brightness" );

    // end
    
    //if (rgssVer >= 3)
    //{
    _rb_define_module_function(module, "play_movie", graphicsPlayMovie);
    //}
    
    INIT_GRA_PROP_BIND( Fullscreen,       "fullscreen"         );
    INIT_GRA_PROP_BIND( ShowCursor,       "show_cursor"        );
    INIT_GRA_PROP_BIND( Scale,            "scale"              );
    INIT_GRA_PROP_BIND( Frameskip,        "frameskip"          );
    INIT_GRA_PROP_BIND( FixedAspectRatio, "fixed_aspect_ratio" );
    INIT_GRA_PROP_BIND( SmoothScaling,    "smooth_scaling"     );
    INIT_GRA_PROP_BIND( IntegerScaling,   "integer_scaling"    );
    INIT_GRA_PROP_BIND( LastMileScaling,  "last_mile_scaling"  );
    INIT_GRA_PROP_BIND( Threadsafe,       "thread_safe"        );
}
