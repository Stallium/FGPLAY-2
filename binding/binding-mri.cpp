/*
 ** binding-mri.cpp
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

#include "audio/audio.h"
#include "filesystem/filesystem.h"
#include "display/graphics.h"
#include "display/font.h"
#include "system/system.h"

#include "util/util.h"
#include "util/sdl-util.h"
#include "util/debugwriter.h"
#include "util/boost-hash.h"
#include "util/exception.h"
#include "util/encoding.h"

#include "config.h"

#include "binding-util.h"
#include "script-archive.h"
#include "binding.h"

#include "sharedstate.h"
#include "eventthread.h"
#include "display/gl/glstate.h"
#include "net/net.h"

#include <vector>
#include <regex>
#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <cstdio>
#ifdef __APPLE__
#include <TargetConditionals.h>
#include <CommonCrypto/CommonDigest.h>
#endif

#include "app_bridge.h"
#include "util/rapidcsv.h"
#include "script-bootstrap.h"

extern "C" {
#include <ruby.h>

#if RAPI_FULL >= 190
#include <ruby/encoding.h>
#endif

/* Ruby 1.8 / 1.9 statically-linked extension init function.
 *
 * Init_ext() lives in our hand-rolled extinit.c (see
 * ios/Dependencies/ruby{18,19}/extinit.c) and calls ruby_init_ext()
 * for each bundled extension (zlib, stringio, etc), which both runs
 * the extension's Init_X and registers it with Ruby's `loaded`
 * features list so subsequent `require 'X'` is a no-op.
 *
 * Without this call, the extensions never initialize and game
 * scripts that reference Zlib::Inflate (or StringIO, etc.) fail
 * with NameError "uninitialized constant Zlib".
 *
 * Ruby 3.0+ doesn't need this: its `ruby_setup`/`ruby_options`
 * path calls Init_ext automatically. Ruby 1.8 / 1.9 only call it
 * from `require_libraries`, which fires only when -r command-line
 * options are present - we don't go through that path. */
#if RAPI_FULL < 200
extern "C" void Init_ext(void);
#endif

/* Ruby 3.1's monitor extension is linked statically into the Apple mobile
 * runtime. The embedded VM registers static extensions lazily, but games such
 * as Rejuvenation prepend a Windows stdlib whose monitor.rb immediately
 * requires monitor.so. iOS cannot dynamically load that extension, so make
 * its primitives available before any game script runs. */
#if defined(MKXPZ_BUILD_XCODE) && RAPI_FULL >= 300
void Init_monitor(void);
#endif

/* Ruby 1.8 statically-linked extension init functions */
#if RAPI_FULL <= 187
void Init_zlib(void);
void Init_stringio(void);
void Init_strscan(void);
void Init_thread(void);
void Init_digest(void);
void Init_fcntl(void);

/* Ruby 1.8 GC stack base; defined in gc.c. */
extern VALUE *rb_gc_stack_start;
#endif
}

#include <assert.h>
#include <string>
#include <exception>
#include <utility>
#include <zlib.h>

#include "rpgmr-script-normalizer.h"
#include "exception-report.h"

#include <SDL_cpuinfo.h>
#include <SDL_filesystem.h>
#include <SDL_loadso.h>
#include <SDL_messagebox.h>
#include <SDL_power.h>

extern const char module_rpg1[];
extern const char module_rpg2[];
extern const char module_rpg3[];

static void mriBindingExecute();
static void mriBindingTerminate();
static void mriBindingReset();

#ifndef RPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT
#define RPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT "unversioned-binding"
#endif

#ifndef RPGMR_NATIVE_ENGINE_COMMIT
#define RPGMR_NATIVE_ENGINE_COMMIT "unknown-engine-revision"
#endif

static const char rpgmrBindingCapabilities[] =
    "native_build_manifest_v1;"
    "native_text_input_bridge_v2;"
    "ios_text_input_session_v3;"
    "ios_direct_pointer_semantic_v2;"
    "realidea_audio_utilities_byte_index_v1;"
    "realidea_audio_utilities_byte_read_v2;"
    "realidea_graphics_directory_probe_v2;"
    "realidea_modular_menu_proc_return_v1;"
    "realidea_legacy_proc_return_dispatch_v1;"
    "realidea_optional_attribute_rescue_v1;"
    "realidea_file_mixin_byte_readers_v1;"
    "save_directory_constructor_remap_v1;"
    "pokemon_opalo_native_tilemap_scroll_v1;"
    "uranium_string_input_block_constructor_v1;"
    "uranium_user_data_save_root_v1;"
    "uranium_native_snapshot_v1;"
    "generic_xp_recipe_v1";

ScriptBinding scriptBindingImpl = {mriBindingExecute, mriBindingTerminate,
    mriBindingReset, RPGMR_NATIVE_ENGINE_COMMIT,
    RPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT,
    rpgmrBindingCapabilities};

ScriptBinding *scriptBinding = &scriptBindingImpl;

void tableBindingInit();
void etcBindingInit();
void fontBindingInit();
void bitmapBindingInit();
void spriteBindingInit();
void viewportBindingInit();
void planeBindingInit();
void windowBindingInit();
void tilemapBindingInit();
void windowVXBindingInit();
void tilemapVXBindingInit();

void inputBindingInit();
void audioBindingInit();
void graphicsBindingInit();

void fileIntBindingInit();

void httpBindingInit();

void perspectiveBindingInit();

RB_METHOD(mkxpDelta);
RB_METHOD(mriPrint);
RB_METHOD(mriP);
RB_METHOD(mkxpKernelPrint);
RB_METHOD(mkxpDataDirectory);
RB_METHOD(mkxpSetTitle);
RB_METHOD(mkxpGetTitle);
RB_METHOD(mkxpDesensitize);
RB_METHOD(mkxpPuts);

RB_METHOD(mkxpPlatform);
RB_METHOD(mkxpIsMacHost);
RB_METHOD(mkxpIsWindowsHost);
RB_METHOD(mkxpIsLinuxHost);
RB_METHOD(mkxpIsIOSHost);
RB_METHOD(mkxpIsUsingRosetta);
RB_METHOD(mkxpIsUsingWine);
RB_METHOD(mkxpIsReallyMacHost);
RB_METHOD(mkxpIsReallyLinuxHost);
RB_METHOD(mkxpIsReallyWindowsHost);

RB_METHOD(mkxpUseInGameKeyboard);
RB_METHOD(mkxpManagedConfigDir);
RB_METHOD(mkxpSyntaxTransformTarget);
RB_METHOD(mkxpApplyOverrides);
RB_METHOD(mkxpRpgVersion);
RB_METHOD(mkxpRubyVersion);

RB_METHOD(mkxpUserLanguage);
RB_METHOD(mkxpUserName);
RB_METHOD(mkxpGameTitle);
RB_METHOD(mkxpPowerState);
RB_METHOD(mkxpSettingsMenu);
RB_METHOD(mkxpCpuCount);
RB_METHOD(mkxpSystemMemory);
RB_METHOD(mkxpSpeakText);
RB_METHOD(mkxpStopSpeaking);
RB_METHOD(mkxpReloadPathCache);
RB_METHOD(mkxpAddPath);
RB_METHOD(mkxpRemovePath);
RB_METHOD(mkxpFileExists);
RB_METHOD(mkxpLaunch);

RB_METHOD(mkxpGetJSONSetting);
RB_METHOD(mkxpSetJSONSetting);
RB_METHOD(mkxpGetAllJSONSettings);

RB_METHOD(mkxpSetDefaultFontFamily);

RB_METHOD(mriRgssMain);
RB_METHOD(mriRgssStop);
RB_METHOD(_kernelCaller);

RB_METHOD(mkxpStringToUTF8);
RB_METHOD(mkxpStringToUTF8Bang);
RB_METHOD(mkxpStringAref);
RB_METHOD(mkxpStringAset);

VALUE json2rb(json5pp::value const &v);
json5pp::value rb2json(VALUE v);

RB_METHOD(mkxpParseCSV);

#ifdef MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES
#if RAPI_MAJOR > 1 || (RAPI_MAJOR == 1 && RAPI_MINOR > 8)
/* These methods intentionally emulate the selected legacy Ruby runtime.
 * Emitting MRI deprecation warnings here is both misleading and expensive:
 * games commonly call Object#id from per-frame effects, which can otherwise
 * flood the device console and stall rendering. */
static VALUE legacy_array_choice(int argc, VALUE *argv, VALUE self) {
    if (!mkxp_ec_is_syntax_transform_active(1, 8, -1))
        mkxp_raise_no_method_exception(self, "choice");
    return rb_funcallv(self, rb_intern("sample"), argc, argv);
}

static VALUE legacy_array_indexes(int argc, VALUE *argv, VALUE self) {
    if (!mkxp_ec_is_syntax_transform_active(1, 8, -1))
        mkxp_raise_no_method_exception(self, "indexes");
    return rb_funcallv(self, rb_intern("values_at"), argc, argv);
}

static VALUE legacy_array_indices(int argc, VALUE *argv, VALUE self) {
    if (!mkxp_ec_is_syntax_transform_active(1, 8, -1))
        mkxp_raise_no_method_exception(self, "indices");
    return rb_funcallv(self, rb_intern("values_at"), argc, argv);
}

static VALUE legacy_hash_indexes(int argc, VALUE *argv, VALUE self) {
    if (!mkxp_ec_is_syntax_transform_active(1, 8, -1))
        mkxp_raise_no_method_exception(self, "indexes");
    return rb_funcallv(self, rb_intern("values_at"), argc, argv);
}

static VALUE legacy_hash_indices(int argc, VALUE *argv, VALUE self) {
    if (!mkxp_ec_is_syntax_transform_active(1, 8, -1))
        mkxp_raise_no_method_exception(self, "indices");
    return rb_funcallv(self, rb_intern("values_at"), argc, argv);
}

static VALUE legacy_kernel_id(VALUE self) {
    if (!mkxp_ec_is_syntax_transform_active(1, 8, -1))
        mkxp_raise_no_method_exception(self, "id");
    return rb_obj_id(self);
}

static VALUE legacy_kernel_type(VALUE self) {
    if (!mkxp_ec_is_syntax_transform_active(1, 8, -1))
        mkxp_raise_no_method_exception(self, "type");
    return rb_obj_class(self);
}

static VALUE legacy_symbol_to_i(VALUE self) {
    if (!mkxp_ec_is_syntax_transform_active(1, 8, -1))
        mkxp_raise_no_method_exception(self, "to_i");
    return RB_LONG2FIX(rb_sym2id(self));
}

static VALUE legacy_symbol_to_int(VALUE self) {
    if (!mkxp_ec_is_syntax_transform_active(1, 8, -1))
        mkxp_raise_no_method_exception(self, "to_int");
    return RB_LONG2FIX(rb_sym2id(self));
}
#endif // RAPI_MAJOR > 1 || (RAPI_MAJOR == 1 && RAPI_MINOR > 8)

#if RAPI_MAJOR > 2 || (RAPI_MAJOR == 2 && RAPI_MINOR > 7)
static VALUE legacy_hash_index(int argc, VALUE *argv, VALUE self) {
    if (!mkxp_ec_is_syntax_transform_active(2, 7, -1))
        mkxp_raise_no_method_exception(self, "index");
    return rb_funcallv(self, rb_intern("key"), argc, argv);
}
#endif // RAPI_MAJOR > 2 || (RAPI_MAJOR == 2 && RAPI_MINOR > 7)

#if RAPI_MAJOR > 3 || (RAPI_MAJOR == 3 && RAPI_MINOR > 1)
static VALUE legacy_dir_exists(VALUE self, VALUE path) {
    if (!mkxp_ec_is_syntax_transform_active(3, 1, -1))
        mkxp_raise_no_method_exception(self, "exists?");
    return rb_funcall(rb_cDir, rb_intern("exist?"), 1, path);
}

static VALUE legacy_file_exists(VALUE self, VALUE path) {
    if (!mkxp_ec_is_syntax_transform_active(3, 1, -1))
        mkxp_raise_no_method_exception(self, "exists?");
    return rb_funcall(rb_cFile, rb_intern("exist?"), 1, path);
}

static VALUE legacy_file_test_exists(VALUE self, VALUE path) {
    if (!mkxp_ec_is_syntax_transform_active(3, 1, -1))
        mkxp_raise_no_method_exception(self, "exists?");
    return rb_funcall(rb_mFileTest, rb_intern("exist?"), 1, path);
}

static VALUE legacy_kernel_match(VALUE self, VALUE other) {
    if (mkxp_ec_is_syntax_transform_active(1, 8, -1))
        return Qfalse;
    else if (!mkxp_ec_is_syntax_transform_active(3, 1, -1))
        mkxp_raise_no_method_exception(self, "=~");
    return Qnil;
}
#endif // RAPI_MAJOR > 3 || (RAPI_MAJOR == 3 && RAPI_MINOR > 1)
#endif // MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES

/* Idempotent wrapper around rb_define_alias. Defensive: callers
 * may run the same alias-then-redefine pattern more than once if
 * the engine ever loads them through a path that re-evaluates
 * the binding init. Skip the alias if it's already defined. */
static void mkxp_define_alias_once(VALUE klass, const char *aliasName,
                                   const char *origName) {
    if (rb_method_boundp(klass, rb_intern(aliasName), /*ex=*/0)) return;
    rb_define_alias(klass, aliasName, origName);
}

static void mriBindingInit() {
#ifdef MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES
#if RAPI_MAJOR > 1 || (RAPI_MAJOR == 1 && RAPI_MINOR > 8)
    rb_define_method(rb_cArray, "choice", legacy_array_choice, -1);
    rb_define_method(rb_cArray, "indexes", legacy_array_indexes, -1);
    rb_define_method(rb_cArray, "indices", legacy_array_indices, -1);
    rb_define_method(rb_cHash, "indexes", legacy_hash_indexes, -1);
    rb_define_method(rb_cHash, "indices", legacy_hash_indices, -1);
    rb_define_method(rb_mKernel, "id", legacy_kernel_id, 0);
    rb_define_method(rb_mKernel, "type", legacy_kernel_type, 0);
    rb_define_method(rb_cSymbol, "to_i", legacy_symbol_to_i, 0);
    rb_define_method(rb_cSymbol, "to_int", legacy_symbol_to_int, 0);
#endif // RAPI_MAJOR > 1 || (RAPI_MAJOR == 1 && RAPI_MINOR > 8)
#if RAPI_MAJOR > 2 || (RAPI_MAJOR == 2 && RAPI_MINOR > 7)
    rb_define_method(rb_cHash, "index", legacy_hash_index, -1);
#endif // RAPI_MAJOR > 2 || (RAPI_MAJOR == 2 && RAPI_MINOR > 7)
#if RAPI_MAJOR > 3 || (RAPI_MAJOR == 3 && RAPI_MINOR > 1)
    rb_define_singleton_method(rb_cDir, "exists?", legacy_dir_exists, 1);
    rb_define_singleton_method(rb_cFile, "exists?", legacy_file_exists, 1);
    rb_define_module_function(rb_mFileTest, "exists?", legacy_file_test_exists, 1);
    rb_define_method(rb_mKernel, "=~", legacy_kernel_match, 1);
#endif // RAPI_MAJOR > 3 || (RAPI_MAJOR == 3 && RAPI_MINOR > 1)
#endif // MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES

    tableBindingInit();
    etcBindingInit();
    fontBindingInit();
    bitmapBindingInit();
    spriteBindingInit();
    viewportBindingInit();
    planeBindingInit();
    
    if (rgssVer == 1) {
        windowBindingInit();
        tilemapBindingInit();
    } else {
        windowVXBindingInit();
        tilemapVXBindingInit();
    }
    
    inputBindingInit();
    audioBindingInit();
    graphicsBindingInit();
    
    fileIntBindingInit();

    httpBindingInit();

    /* HM7::Native (pseudo-3D map renderer). Needs Table and Bitmap and must
     * exist before the game scripts reopen `module HM7`. */
    perspectiveBindingInit();
    
    if (rgssVer >= 3) {
        _rb_define_module_function(rb_mKernel, "rgss_main", mriRgssMain);
        _rb_define_module_function(rb_mKernel, "rgss_stop", mriRgssStop);
        
        rb_define_global_const("RGSS_VERSION", mkxp_str_new_cstr("3.0.1"));
    } else {
        // print -> debug log (NOT a dialog; see mkxpKernelPrint).
        // p stays bound to mriP -> showMessageBox; that's a debug
        // method games rarely use in production and a dialog is
        // a reasonable surface for it.
        _rb_define_module_function(rb_mKernel, "print", mkxpKernelPrint);
        _rb_define_module_function(rb_mKernel, "p", mriP);
        
        mkxp_define_alias_once(rb_singleton_class(rb_mKernel),
                               "_mkxp_kernel_caller_alias", "caller");
        _rb_define_module_function(rb_mKernel, "caller", _kernelCaller);
    }

    // PE 20+ fangames call msgbox even when detected as RGSS1
    // (Scripts.rxdata). Bind on every RGSS version so boot notices
    // and pbCriticalCode error dialogs work.
    _rb_define_module_function(rb_mKernel, "msgbox", mriPrint);
    _rb_define_module_function(rb_mKernel, "msgbox_p", mriP);
    
    if (rgssVer == 1)
        rb_eval_string(module_rpg1);
    else if (rgssVer == 2)
        rb_eval_string(module_rpg2);
    else if (rgssVer == 3)
        rb_eval_string(module_rpg3);
    else
        assert(!"unreachable");
    
    VALUE mod = rb_define_module("System");
    _rb_define_module_function(mod, "delta", mkxpDelta);
    _rb_define_module_function(mod, "uptime", mkxpDelta);
    _rb_define_module_function(mod, "data_directory", mkxpDataDirectory);
    _rb_define_module_function(mod, "set_window_title", mkxpSetTitle);
    _rb_define_module_function(mod, "window_title", mkxpGetTitle);
    _rb_define_module_function(mod, "window_title=", mkxpSetTitle);
    _rb_define_module_function(mod, "show_settings", mkxpSettingsMenu);
    _rb_define_module_function(mod, "puts", mkxpPuts);
    _rb_define_module_function(mod, "desensitize", mkxpDesensitize);
    _rb_define_module_function(mod, "platform", mkxpPlatform);
    
    _rb_define_module_function(mod, "is_mac?", mkxpIsMacHost);
    _rb_define_module_function(mod, "is_rosetta?", mkxpIsUsingRosetta);

    _rb_define_module_function(mod, "is_linux?", mkxpIsLinuxHost);

    _rb_define_module_function(mod, "is_windows?", mkxpIsWindowsHost);
    _rb_define_module_function(mod, "is_ios?", mkxpIsIOSHost);
    _rb_define_module_function(mod, "is_wine?", mkxpIsUsingWine);
    _rb_define_module_function(mod, "is_really_mac?", mkxpIsReallyMacHost);
    _rb_define_module_function(mod, "is_really_linux?", mkxpIsReallyLinuxHost);
    _rb_define_module_function(mod, "is_really_windows?", mkxpIsReallyWindowsHost);

    _rb_define_module_function(mod, "use_in_game_keyboard?", mkxpUseInGameKeyboard);
    _rb_define_module_function(mod, "managed_config_dir", mkxpManagedConfigDir);
    _rb_define_module_function(mod, "apply_overrides", mkxpApplyOverrides);
    _rb_define_module_function(mod, "rpg_version", mkxpRpgVersion);
    _rb_define_module_function(mod, "ruby_version", mkxpRubyVersion);
    _rb_define_module_function(mod, "syntax_transform_target", mkxpSyntaxTransformTarget);
    
    
    _rb_define_module_function(mod, "user_language", mkxpUserLanguage);
    _rb_define_module_function(mod, "user_name", mkxpUserName);
    _rb_define_module_function(mod, "game_title", mkxpGameTitle);
    _rb_define_module_function(mod, "power_state", mkxpPowerState);
    _rb_define_module_function(mod, "nproc", mkxpCpuCount);
    _rb_define_module_function(mod, "memory", mkxpSystemMemory);
    _rb_define_module_function(mod, "speak", mkxpSpeakText);
    _rb_define_module_function(mod, "stop_speaking", mkxpStopSpeaking);
    _rb_define_module_function(mod, "reload_cache", mkxpReloadPathCache);
    _rb_define_module_function(mod, "mount", mkxpAddPath);
    _rb_define_module_function(mod, "unmount", mkxpRemovePath);
    _rb_define_module_function(mod, "file_exist?", mkxpFileExists);
    _rb_define_module_function(mod, "launch", mkxpLaunch);
    
    _rb_define_module_function(mod, "default_font_family=", mkxpSetDefaultFontFamily);
    
    _rb_define_module_function(mod, "parse_csv", mkxpParseCSV);
    
    _rb_define_method(rb_cString, "to_utf8", mkxpStringToUTF8);
    _rb_define_method(rb_cString, "to_utf8!", mkxpStringToUTF8Bang);
    
    /* Ruby 1.8 String#[] / String#[]= compatibility (C-level for $~ safety) */
#if RAPI_FULL > 187
    mkxp_define_alias_once(rb_cString, "_mkxp_c_aref",    "[]");
    mkxp_define_alias_once(rb_cString, "_mkxp_c_aset",    "[]=");
    mkxp_define_alias_once(rb_cString, "_mkxp_c_getbyte", "getbyte");
    rb_define_method(rb_cString, "[]",  RUBY_METHOD_FUNC(mkxpStringAref), -1);
    rb_define_method(rb_cString, "[]=", RUBY_METHOD_FUNC(mkxpStringAset), -1);
#endif
    
    VALUE cmod = rb_define_module("CFG");
    _rb_define_module_function(cmod, "[]", mkxpGetJSONSetting);
    _rb_define_module_function(cmod, "[]=", mkxpSetJSONSetting);
    _rb_define_module_function(cmod, "to_hash", mkxpGetAllJSONSettings);
    
    /* Load global constants */
    rb_gv_set("MKXP", Qtrue);
    rb_gv_set("MKXP_MAX_TEX_SIZE", INT2NUM(glState.caps.realMaxTexSize));
    
    VALUE debug = rb_bool_new(shState->config().editor.debug);
    if (rgssVer == 1)
        rb_gv_set("DEBUG", debug);
    else if (rgssVer >= 2)
        rb_gv_set("TEST", debug);
    
    rb_gv_set("BTEST", rb_bool_new(shState->config().editor.battleTest));
    
    VALUE vers = mkxp_str_new_cstr(mkxp_getPresentedEngineVersion());
    rb_str_freeze(vers);
    rb_define_const(mod, "VERSION", vers);
    VALUE runtimeVers = mkxp_str_new_cstr(mkxp_getActualEngineVersion());
    rb_str_freeze(runtimeVers);
    rb_define_const(mod, "RUNTIME_VERSION", runtimeVers);
    
    // Automatically load zlib if it's present -- the correct way this time
    int state;
    rb_eval_string_protect("require('zlib') if !defined?(Zlib)", &state);
    if (state) {
        Debug() << "Could not load Zlib. If this is important, make sure Ruby was built with static extensions, or that"
        << ((MKXPZ_PLATFORM == MKXPZ_PLATFORM_MACOS) ? "zlib.bundle" : "zlib.so")
        << "is present and reachable by Ruby's loadpath.";
    }
    
}

static void showMsg(const std::string &msg) {
    shState->eThread().showMessageBox(msg.c_str());
}

static void printP(int argc, VALUE *argv, const char *convMethod,
                   const char *sep) {
    VALUE dispString = rb_str_buf_new(128);
    ID conv = rb_intern(convMethod);
    
    for (int i = 0; i < argc; ++i) {
        VALUE str = rb_funcall2(argv[i], conv, 0, NULL);
        rb_str_buf_append(dispString, str);
        
        if (i < argc)
            rb_str_buf_cat2(dispString, sep);
    }
    
    /* Deliberate game dialog (msgbox / p), not an error: the
     * INFORMATION flag routes it to the host's info channel so
     * the alert doesn't carry "restart the app" framing. */
    shState->eThread().showMessageBox(RSTRING_PTR(dispString),
                                      SDL_MESSAGEBOX_INFORMATION);
}


RB_METHOD_GUARD(mriPrint) {
    RB_UNUSED_PARAM;
    
    printP(argc, argv, "to_s", "");
    
    shState->checkShutdown();
    shState->checkReset();
    
    return Qnil;
}
RB_METHOD_GUARD_END

/* Kernel#print routed to the debug log instead of `showMessageBox`.
 *
 * mkxp historically bound `Kernel#print` to a Win32-style modal
 * message box, which on iOS surfaces in the host as the same alert
 * we use for engine errors ("Something went wrong"). Some games
 * call `print` for benign informational notices (Pokemon Infinite
 * Fusion's PokemonLoadScreen#copyKeybindings is the trigger we
 * found, but the pattern is general) and the resulting alert
 * forces the user to dismiss + restart the game even though
 * nothing has gone wrong.
 *
 * Routing `print` to `mkxp_debugLog` matches Ruby's mainline
 * convention (Kernel#print writes to stdout, no UI). Games that
 * explicitly want a dialog can call `msgbox` instead, which
 * stays bound to the original `mriPrint`/`showMessageBox` path.
 *
 * Exception: Pokemon Essentials' pbPrintException ends with
 * `print`, not `msgbox`, and the game closes right after it. Route
 * it through the host error dialog so handled script failures are
 * visible. Its text is in the game's language, so the caller tells it.
 *
 * Same arg semantics as Ruby's Kernel#print: each arg is converted
 * via `to_s`, joined without separator, no trailing newline.
 */
static bool mkxpLooksLikePEExceptionPrint(const char *text) {
    if (!text || !text[0])
        return false;
    if (!strstr(text, "Exception:"))
        return false;
    return strstr(text, "Backtrace:") ||
           strstr(text, "Pokémon Essentials version") ||
           strstr(text, "Pokemon Essentials version");
}

static bool mkxpIsPEExceptionPrint(const char *text) {
    if (mkxpLooksLikePEExceptionPrint(text))
        return true;
    VALUE frames = rb_funcall(rb_mKernel, rb_intern("caller"), 0);
    if (!RB_TYPE_P(frames, T_ARRAY))
        return false;
    for (long i = 0; i < RARRAY_LEN(frames); ++i) {
        VALUE frame = rb_ary_entry(frames, i);
        if (RB_TYPE_P(frame, T_STRING) &&
            strstr(RSTRING_PTR(frame), "pbPrintException"))
            return true;
    }
    return false;
}

RB_METHOD_GUARD(mkxpKernelPrint) {
    RB_UNUSED_PARAM;
    
    VALUE buf = rb_str_buf_new(128);
    ID conv = rb_intern("to_s");
    for (int i = 0; i < argc; ++i) {
        VALUE str = rb_funcall2(argv[i], conv, 0, NULL);
        rb_str_buf_append(buf, str);
    }
    
    const char *text = RSTRING_PTR(buf);
    Debug() << text;
    mkxp_debugLog("SCRIPT", "Kernel.print [Ruby]", text);
    /* The mark tells the host that the game wrote this itself and decides
     * what comes next: it may well go on. */
    if (mkxpIsPEExceptionPrint(text))
        shState->eThread().showMessageBox((std::string("Game report:\n") + text).c_str());
    
    shState->checkShutdown();
    shState->checkReset();
    
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(mriP) {
    RB_UNUSED_PARAM;
    
    printP(argc, argv, "inspect", "\n");
    
    shState->checkShutdown();
    shState->checkReset();
    
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD(mkxpDelta) {
    RB_UNUSED_PARAM;
    // Game time, so System.uptime-driven scripts follow fast-forward.
    return rb_float_new(shState->graphics().gameTime());
}

/* System.data_directory - per-game writable directory. On iOS the
   host points this at the game's own `UserData/` folder so saves and
   any companion app-data files stay inside the imported game
   container. */
RB_METHOD(mkxpDataDirectory) {
    RB_UNUSED_PARAM;
    
    const std::string &path = shState->config().customDataPath;
    const char *s = path.empty() ? "." : path.c_str();
    
    std::string s_nml = shState->fileSystem().normalize(s, 1, 1);
    // Games join this with a bare file name (Essentials 21: DIRECTORY +
    // "Game.rxdata"): without the separator the save would land beside
    // UserData, out of the copies and of iCloud.
    if (s_nml.empty() || s_nml.back() != '/')
        s_nml += '/';
    VALUE ret = mkxp_str_new_cstr(s_nml.c_str());
    
    return ret;
}

RB_METHOD(mkxpSetTitle) {
    RB_UNUSED_PARAM;
    
    VALUE s;
    rb_scan_args(argc, argv, "1", &s);
    SafeStringValue(s);
    
    shState->eThread().requestWindowRename(RSTRING_PTR(s));
    return s;
}

RB_METHOD(mkxpGetTitle) {
    RB_UNUSED_PARAM;
    
    rb_check_argc(argc, 0);
    
    return mkxp_str_new_cstr(SDL_GetWindowTitle(shState->sdlWindow()));
}

RB_METHOD(mkxpDesensitize) {
    RB_UNUSED_PARAM;
    
    VALUE filename;
    rb_scan_args(argc, argv, "1", &filename);
    SafeStringValue(filename);
    
    return mkxp_str_new_cstr(shState->fileSystem().desensitize(RSTRING_PTR(filename)));
}

RB_METHOD(mkxpPuts) {
    RB_UNUSED_PARAM;
    
    const char *str;
    rb_get_args(argc, argv, "z", &str RB_ARG_END);
    
    Debug() << str;
    // Mirror to the debug log so game scripts can trace behavior that
    // lives inside big RGSS scripts (like Main). Useful when tracking
    // down hangs.
    mkxp_debugLog("SCRIPT", "System.puts [Ruby]", str);
    
    return Qnil;
}

/* Platform methods exposed to Ruby scripts. This fork runs exclusively
 * on iOS / iPadOS / tvOS, so all legacy desktop predicates return false
 * and the host string is hardcoded. Methods are preserved (rather than
 * removed) so existing game scripts that call `System::is_mac?` etc.
 * continue to load without raising NoMethodError; they take
 * their "unknown platform" fallback path. `System::is_ios?` is
 * provided as the new positive check. */
RB_METHOD(mkxpPlatform) {
    RB_UNUSED_PARAM;
    return mkxp_str_new_cstr("iOS");
}

RB_METHOD(mkxpSpeakText) {
    RB_UNUSED_PARAM;
    VALUE text;
    VALUE interrupt = Qfalse;
    rb_scan_args(argc, argv, "11", &text, &interrupt);
    SafeStringValue(text);
    mkxp_sys::speakText(
        std::string(RSTRING_PTR(text), static_cast<size_t>(RSTRING_LEN(text))),
        RTEST(interrupt)
    );
    return Qtrue;
}

RB_METHOD(mkxpStopSpeaking) {
    RB_UNUSED_PARAM;
    mkxp_sys::stopSpeaking();
    return Qnil;
}

RB_METHOD(mkxpIsMacHost) {
    RB_UNUSED_PARAM;
    return rb_bool_new(false);
}

RB_METHOD(mkxpIsUsingRosetta) {
    RB_UNUSED_PARAM;
    return rb_bool_new(false);
}

RB_METHOD(mkxpIsLinuxHost) {
    RB_UNUSED_PARAM;
    return rb_bool_new(false);
}

RB_METHOD(mkxpIsWindowsHost) {
    RB_UNUSED_PARAM;
    return rb_bool_new(false);
}

RB_METHOD(mkxpIsIOSHost) {
    RB_UNUSED_PARAM;
    return rb_bool_new(true);
}

RB_METHOD(mkxpIsUsingWine) {
    RB_UNUSED_PARAM;
    return rb_bool_new(false);
}

RB_METHOD(mkxpIsReallyMacHost) {
    RB_UNUSED_PARAM;
    return rb_bool_new(false);
}

RB_METHOD(mkxpIsReallyLinuxHost) {
    RB_UNUSED_PARAM;
    return rb_bool_new(false);
}

RB_METHOD(mkxpIsReallyWindowsHost) {
    RB_UNUSED_PARAM;
    return rb_bool_new(false);
}

/* MKXP.use_in_game_keyboard? - true when the host requested that
   Pokemon Essentials text-entry scenes use the game's own
   keyboard scene instead of the iOS soft keyboard. Read by
   `pokemon_input.rb` to decide whether to force-disable
   `USEKEYBOARDTEXTENTRY`. */
RB_METHOD(mkxpUseInGameKeyboard) {
    RB_UNUSED_PARAM;
    return rb_bool_new(mkxp_getUseInGameKeyboard());
}

/* System.data_directory - per-game writable directory. On iOS the
   host points this at the game's own `UserData/` folder so saves and
   companion app-data files stay inside the imported game
   container. */
/* MKXP.managed_config_dir - host-managed per-game state directory
   (set by the host, outside the game folder). Postload scripts use this
   to drop runtime-detection marker files that survive across
   sessions, e.g. `pokemon_input.rb` writes a
   `.pokemon_essentials_detected` marker so the next launch's
   GameSettings UI defaults the In-game keyboard toggle ON for
   PE games whose scripts live inside an rgssad archive (where
   filesystem-only detection from the host can't see PE
   signatures). Empty string when the host hasn't configured the
   bridge (desktop / non-iOS builds). */
RB_METHOD(mkxpManagedConfigDir) {
    RB_UNUSED_PARAM;
    const char *dir = mkxp_getManagedConfigDir();
    return rb_utf8_str_new_cstr(dir ? dir : "");
}

/* System.apply_overrides(str) - some fangame script loaders (Pokémon Reborn's,
   for one) pass every script section through this before eval and expect the
   text back. FGplay ships no script rewriting, so the section is returned
   unchanged (as a new string, so callers may mutate it). */
RB_METHOD(mkxpApplyOverrides) {
    VALUE arg;
    rb_scan_args(argc, argv, "01", &arg);
    if (NIL_P(arg) || !RB_TYPE_P(arg, T_STRING))
        return arg;
    return rb_str_dup(arg);
}

/* System.rpg_version - integer RGSS version (1 = XP, 2 = VX, 3 = VX
   Ace, 0 = unknown). Compatibility postloads branch on this to
   decide whether VX-Ace-only patches apply; some fangames
   feature-detect via MKXP.rpg_version too. */
RB_METHOD(mkxpRpgVersion) {
    RB_UNUSED_PARAM;
    int v = shState->rtData().config.rgssVersion;
    if (v < 1 || v > 3) v = 0;
    return INT2NUM(v);
}

/* System.ruby_version - "MAJOR.MINOR" string of the embedded MRI. A
   handful of plugins branch on `MKXP.ruby_version.to_f < 2.0` to
   decide between 1.8 and 1.9+ syntax. */
RB_METHOD(mkxpRubyVersion) {
    RB_UNUSED_PARAM;
    std::string v = std::to_string(RUBY_API_VERSION_MAJOR) + "." +
                    std::to_string(RUBY_API_VERSION_MINOR);
    return rb_str_new_cstr(v.c_str());
}

/* System.syntax_transform_target -> [major, minor, teeny,
   ec_active_at_1_8]. UINT_MAX in any slot = disabled. The fourth
   element matches the same check String#[] uses internally. */
#ifdef MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES
RB_METHOD(mkxpSyntaxTransformTarget) {
    RB_UNUSED_PARAM;
    extern unsigned int mkxp_syntax_transform_target_ruby_version_major,
                        mkxp_syntax_transform_target_ruby_version_minor,
                        mkxp_syntax_transform_target_ruby_version_teeny;
    VALUE ary = rb_ary_new_capa(4);
    rb_ary_push(ary, UINT2NUM(mkxp_syntax_transform_target_ruby_version_major));
    rb_ary_push(ary, UINT2NUM(mkxp_syntax_transform_target_ruby_version_minor));
    rb_ary_push(ary, UINT2NUM(mkxp_syntax_transform_target_ruby_version_teeny));
    rb_ary_push(ary, mkxp_ec_is_syntax_transform_active(1, 8, (unsigned int)-1) ? Qtrue : Qfalse);
    return ary;
}
#else
RB_METHOD(mkxpSyntaxTransformTarget) {
    RB_UNUSED_PARAM;
    VALUE ary = rb_ary_new_capa(4);
    rb_ary_push(ary, Qnil);
    rb_ary_push(ary, Qnil);
    rb_ary_push(ary, Qnil);
    rb_ary_push(ary, Qfalse);
    return ary;
}
#endif

RB_METHOD(mkxpUserLanguage) {
    RB_UNUSED_PARAM;
    
    return mkxp_str_new_cstr(mkxp_sys::getSystemLanguage().c_str());
}

RB_METHOD(mkxpUserName) {
    RB_UNUSED_PARAM;
    
    return mkxp_str_new_cstr(mkxp_sys::getUserName().c_str());
}

RB_METHOD(mkxpGameTitle) {
    RB_UNUSED_PARAM;
    
    return mkxp_str_new_cstr(shState->config().game.title.c_str());
}

RB_METHOD(mkxpPowerState) {
    RB_UNUSED_PARAM;
    
    int secs, pct;
    SDL_PowerState ps = SDL_GetPowerInfo(&secs, &pct);
    
    VALUE hash = rb_hash_new();
    
    rb_hash_aset(hash, ID2SYM(rb_intern("seconds")),
                 (secs > -1) ? INT2NUM(secs) : RUBY_Qnil);
    
    rb_hash_aset(hash, ID2SYM(rb_intern("percent")),
                 (pct > -1) ? INT2NUM(pct) : RUBY_Qnil);
    
    rb_hash_aset(hash, ID2SYM(rb_intern("discharging")),
                 rb_bool_new(ps == SDL_POWERSTATE_ON_BATTERY));
    
    return hash;
}

RB_METHOD(mkxpSettingsMenu) {
    RB_UNUSED_PARAM;
    
    shState->eThread().requestSettingsMenu();
    
    return Qnil;
}

RB_METHOD(mkxpCpuCount) {
    RB_UNUSED_PARAM;
    
    return INT2NUM(SDL_GetCPUCount());
}

RB_METHOD(mkxpSystemMemory) {
    RB_UNUSED_PARAM;
    
    return INT2NUM(SDL_GetSystemRAM());
}

RB_METHOD_GUARD(mkxpReloadPathCache) {
    RB_UNUSED_PARAM;
    
    shState->fileSystem().reloadPathCache();
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(mkxpAddPath) {
    RB_UNUSED_PARAM;
    
    VALUE path, mountpoint, reload;
    rb_scan_args(argc, argv, "12", &path, &mountpoint, &reload);
    SafeStringValue(path);
    if (mountpoint != Qnil) SafeStringValue(mountpoint);
    
    const char *mp = (mountpoint == Qnil) ? 0 : RSTRING_PTR(mountpoint);
    
    bool rl = true;
    if (reload != Qnil)
        rb_bool_arg(reload, &rl);
    
    shState->fileSystem().addPath(RSTRING_PTR(path), mp, rl);
    
    return path;
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(mkxpRemovePath) {
    RB_UNUSED_PARAM;
    
    VALUE path, reload;
    rb_scan_args(argc, argv, "11", &path, &reload);
    SafeStringValue(path);
    
    bool rl = true;
    if (reload != Qnil)
        rb_bool_arg(reload, &rl);
    
    shState->fileSystem().removePath(RSTRING_PTR(path), rl);
    
    return path;
}
RB_METHOD_GUARD_END

RB_METHOD(mkxpFileExists) {
    RB_UNUSED_PARAM;
    
    VALUE path;
    rb_scan_args(argc, argv, "1", &path);
    SafeStringValue(path);
    
    if (shState->fileSystem().exists(RSTRING_PTR(path)))
        return Qtrue;
    return Qfalse;
}

RB_METHOD(mkxpSetDefaultFontFamily) {
    RB_UNUSED_PARAM;
    
    VALUE familyV;
    rb_scan_args(argc, argv, "1", &familyV);
    SafeStringValue(familyV);
    
    std::string family(RSTRING_PTR(familyV));
    shState->fontState().setDefaultFontFamily(family);
    
    return Qnil;
}

#if RAPI_FULL > 187
/*
 * C-level String#[] override for Ruby 1.8 compatibility.
 *
 * Ruby 1.8: str[integer] returned the byte value (Integer).
 * Ruby 3.x: str[integer] returns a one-character String.
 *
 * We MUST implement this at the C level (not Ruby) because String#[regexp]
 * sets $~ (Regexp.last_match) via rb_backref_set(), which only propagates
 * to the nearest RUBY frame on the call stack.  C (CFUNC) frames are
 * transparent to $~ propagation.  A Ruby-level wrapper would create a new
 * RUBY frame, trapping $~ inside the wrapper and making it invisible to
 * the caller; breaking patterns like:
 *     while text[/regexp/]
 *       $~.pre_match   # => nil:NilClass (NoMethodError) if wrapped in Ruby
 *
 * Syntax-transform gate: the integer-byte branch ONLY fires when the
 * syntax transform is targeting Ruby <= 1.8. Without this gate we'd
 * break Ruby-3 source that does `name[idx].match?(...)` and expects
 * a String (hit in Infinite Fusion's FusionSprites.rb:401 where
 * `sprite_name[spriteName.length]` expects a 1-char String). The
 * underlying `_mkxp_c_aref` alias points at the original `rb_str_aref_m`,
 * which has its own transform-aware patch - so for the ungated default
 * path we just delegate and let that patch do the right thing.
 */
RB_METHOD(mkxpStringAref) {
    RB_UNUSED_PARAM;

#ifdef MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES
    /* Ruby 1.8 byte-return semantics only when the transform targets
     * Ruby <= 1.8 AND the single argument is an Integer. We call the
     * saved `_mkxp_c_getbyte` alias (not `rb_str_getbyte` directly)
     * to tolerate games that rebind `getbyte` themselves (e.g. Pokemon
     * Z's "Map - Klein"). */
    if (mkxp_ec_is_syntax_transform_active(1, 8, (unsigned int)-1) &&
        argc == 1 && RB_INTEGER_TYPE_P(argv[0])) {
        return rb_funcall(self, rb_intern("_mkxp_c_getbyte"), 1, argv[0]);
    }
#endif

    /* Everything else (Regexp, Range, String, [i,len], AND integer
     * args when the transform is disabled) → delegate to the original
     * `rb_str_aref_m` via the `_mkxp_c_aref` alias so $~ propagates
     * and the upstream transform-gated patch handles any 1.8 fallback. */
    return rb_funcallv(self, rb_intern("_mkxp_c_aref"), argc, argv);
}

/* C-level String#[]= override for Ruby 1.8 byte-write compatibility.
 * Ruby 1.8: str[int] = int  set the byte at that index.
 * Ruby 3.x: str[int] = val  expects a String replacement.
 *
 * Asymmetry vs mkxpStringAref: the READ case (`str[i]`) is
 * ambiguous - 1.8 code expects Integer, modern Ruby 3 code expects
 * String, and the argument types are identical, so we have to gate
 * on the syntax-transform target. The WRITE case (`str[i] = X`) is
 * UNAMBIGUOUS: if `X` is Integer, the caller is unmistakably 1.8
 * code (Ruby 3 code only ever does `str[i] = SomeString`). We
 * therefore keep the byte-write branch unconditional when `argv[1]`
 * is Integer - this preserves the legacy idiom used by our own
 * preload scripts (`win32_wrap.rb:237: dst[i] = b` where `b` comes
 * from `each_byte`) regardless of the per-game transform setting.
 *
 * Engine preload iseqs compile with `mkxp_syntax_transform_flag = 0`
 * (no transform-aware parser hook), so an `ec_active(1,8)`-style
 * gate would have returned FALSE inside our preloads on a modern-
 * Ruby game and failed the byte-write with `TypeError: no implicit
 * conversion of Integer into String` - the regression that hit
 * Insurgence / Z / Uranium after the matched gate was applied to
 * both aref and aset.
 */
RB_METHOD(mkxpStringAset) {
    RB_UNUSED_PARAM;

    /* str[int] = int → set byte (Ruby 1.8 semantics). Always.
     * Modern Ruby 3 code never reaches this branch because it
     * passes a String as the value. */
    if (argc == 2 && RB_INTEGER_TYPE_P(argv[0]) && RB_INTEGER_TYPE_P(argv[1])) {
        unsigned char byte = (unsigned char)(NUM2INT(argv[1]) & 0xFF);
        VALUE replacement = rb_str_new((const char *)&byte, 1);
        VALUE args[2] = { argv[0], replacement };
        return rb_funcallv(self, rb_intern("_mkxp_c_aset"), 2, args);
    }

    /* Everything else → original */
    return rb_funcallv(self, rb_intern("_mkxp_c_aset"), argc, argv);
}
#endif /* RAPI_FULL > 187 - String#[] overrides */

RB_METHOD_GUARD(mkxpStringToUTF8) {
    RB_UNUSED_PARAM;
    
    rb_check_argc(argc, 0);
    
    std::string ret(RSTRING_PTR(self), RSTRING_LEN(self));
    ret = Encoding::convertString(ret);
    
    return mkxp_str_new(ret.c_str(), ret.length());
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(mkxpStringToUTF8Bang) {
    RB_UNUSED_PARAM;
    
    rb_check_argc(argc, 0);
    
    std::string ret(RSTRING_PTR(self), RSTRING_LEN(self));
    ret = Encoding::convertString(ret);
    
    rb_str_resize(self, ret.length());
    memcpy(RSTRING_PTR(self), ret.c_str(), RSTRING_LEN(self));
    
#if RAPI_FULL >= 190
    rb_enc_set_index(self, rb_utf8_encindex());
#endif
    
    return self;
}
RB_METHOD_GUARD_END

#ifdef __APPLE__
#define OPENCMD "open "
#define OPENARGS "--args"
#elif defined(__linux__)
#define OPENCMD "xdg-open "
#define OPENARGS ""
#else
#define OPENCMD "start /b \"launch\" "
#define OPENARGS ""
#endif

RB_METHOD_GUARD(mkxpLaunch) {
    RB_UNUSED_PARAM;
    
    VALUE cmdname, args;
    
    rb_scan_args(argc, argv, "11", &cmdname, &args);
    SafeStringValue(cmdname);
    
    std::string command(OPENCMD);
    command += "\""; command += RSTRING_PTR(cmdname); command += "\"";
    
    if (args != RUBY_Qnil) {
#ifndef __linux__
        command += " ";
        command += OPENARGS;
        Check_Type(args, T_ARRAY);
        
        for (int i = 0; i < RARRAY_LEN(args); i++) {
            VALUE arg = rb_ary_entry(args, i);
            SafeStringValue(arg);
            
            if (RSTRING_LEN(arg) <= 0)
                continue;
            
            command += " ";
            command += RSTRING_PTR(arg);
        }
#else
        Debug() << command << ":" << "Arguments are not supported with xdg-open. Ignoring.";
#endif
    }
    
    // system() is unavailable on iOS
    throw Exception(Exception::MKXPError, "system() not available on iOS for \"%s\"", RSTRING_PTR(cmdname));
    
    return RUBY_Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(mkxpParseCSV) {
    RB_UNUSED_PARAM;
    
    VALUE str;
    rb_scan_args(argc, argv, "1", &str);
    SafeStringValue(str);
    
    VALUE ret = rb_ary_new();
    std::stringstream stream(RSTRING_PTR(str));
    try {
        rapidcsv::Document doc(stream, rapidcsv::LabelParams(-1,-1), rapidcsv::SeparatorParams(',', false, true, true, true));
        for (int r = 0; r < doc.GetRowCount(); r++) {
            VALUE col = rb_ary_new();
            for (int c = 0; c < doc.GetColumnCount(); c++) {
                std::string str = doc.GetCell<std::string>(c, r);
                rb_ary_push(col, mkxp_str_new(str.c_str(), str.length()));
            }
            rb_ary_push(ret, col);
        }
    } catch (std::exception &e) {
        throw Exception(Exception::MKXPError, "Failed to parse CSV: %s", e.what());
    }

    return ret;
}
RB_METHOD_GUARD_END

json5pp::value loadUserSettings() {
    json5pp::value ret;
    VALUE cpath = mkxp_str_new_cstr(shState->config().userConfPath.c_str());
    
    if (rb_funcall(rb_cFile, rb_intern("exists?"), 1, cpath) == Qtrue) {
        VALUE f = rb_funcall(rb_cFile, rb_intern("open"), 2, cpath, rb_str_new("r", 1));
        VALUE data = rb_funcall(f, rb_intern("read"), 0);
        rb_funcall(f, rb_intern("close"), 0);
        ret = json5pp::parse5(RSTRING_PTR(data));
    }
    
    if (!ret.is_object())
        ret = json5pp::object({});
    
    return ret;
}

void saveUserSettings(json5pp::value &settings) {
    VALUE cpath = mkxp_str_new_cstr(shState->config().userConfPath.c_str());
    VALUE f = rb_funcall(rb_cFile, rb_intern("open"), 2, cpath, rb_str_new("w", 1));
    rb_funcall(f, rb_intern("write"), 1, mkxp_str_new_cstr(settings.stringify5(json5pp::rule::space_indent<>()).c_str()));
    rb_funcall(f, rb_intern("close"), 0);
}

RB_METHOD(mkxpGetJSONSetting) {
    RB_UNUSED_PARAM;
    
    VALUE sname;
    rb_scan_args(argc, argv, "1", &sname);
    SafeStringValue(sname);
    
    auto settings = loadUserSettings();
    auto &s = settings.as_object();
    
    if (s[RSTRING_PTR(sname)].is_null()) {
        return json2rb(shState->config().raw.as_object()[RSTRING_PTR(sname)]);
    }
    
    return json2rb(s[RSTRING_PTR(sname)]);
    
}

RB_METHOD_GUARD(mkxpSetJSONSetting) {
    RB_UNUSED_PARAM;
    
    VALUE sname, svalue;
    rb_scan_args(argc, argv, "2", &sname, &svalue);
    SafeStringValue(sname);
    
    auto settings = loadUserSettings();
    auto &s = settings.as_object();
    s[RSTRING_PTR(sname)] = rb2json(svalue);
    saveUserSettings(settings);
    
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD(mkxpGetAllJSONSettings) {
    RB_UNUSED_PARAM;
    
    return json2rb(shState->config().raw);
}

static VALUE rgssMainCb(VALUE block) {
    rb_funcall2(block, rb_intern("call"), 0, 0);
    return Qnil;
}

static VALUE rgssMainRescue(VALUE arg, VALUE exc) {
    VALUE *excRet = (VALUE *)arg;
    
    *excRet = exc;
    
    return Qnil;
}

static bool processReset(bool rubyExc) {
	const char *str = "Audio.__reset__; Graphics.__reset__;";
	
	if (rubyExc) {
		rb_eval_string(str);
	} else {
		int state;
		rb_eval_string_protect(str, &state);
		return state;
	}
	
	return 0;
}


RB_METHOD_GUARD(mriRgssMain) {
    RB_UNUSED_PARAM;

    const int postloadState =
        mkxp::ScriptBootstrap::loadConfigPostloadScripts(shState->rtData().config);
    // Native script buffers have left scope before propagating Ruby's tag.
    if (postloadState)
        rb_jump_tag(postloadState);
    if (shState->rtData().rqTerm)
        return Qnil;

    while (true) {
        VALUE exc = Qnil;
#if RAPI_FULL < 270
        rb_rescue2((VALUE(*)(ANYARGS))rgssMainCb, rb_block_proc(),
                   (VALUE(*)(ANYARGS))rgssMainRescue, (VALUE)&exc, rb_eException,
                   (VALUE)0);
#else
        rb_rescue2(rgssMainCb, rb_block_proc(), rgssMainRescue, (VALUE)&exc,
                   rb_eException, (VALUE)0);
#endif
        
        if (NIL_P(exc))
            break;
        
        if (rb_obj_class(exc) == getRbData()->exc[Reset])
            processReset(true);
        else
            rb_exc_raise(exc);
    }
    
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD_GUARD(mriRgssStop) {
    RB_UNUSED_PARAM;
    
    while (true)
        shState->graphics().update();
    
    return Qnil;
}
RB_METHOD_GUARD_END

RB_METHOD(_kernelCaller) {
    RB_UNUSED_PARAM;
    
    VALUE trace =
    rb_funcall2(rb_mKernel, rb_intern("_mkxp_kernel_caller_alias"), 0, 0);
    
    if (!RB_TYPE_P(trace, RUBY_T_ARRAY))
        return trace;
    
    long len = RARRAY_LEN(trace);
    
    if (len < 2)
        return trace;
    
    /* Remove useless "ruby:1:in 'eval'" */
    rb_ary_pop(trace);
    
    /* Also remove trace of this helper function */
    rb_ary_shift(trace);
    
    len -= 2;
    
    if (len == 0)
        return trace;
    
    /* RMXP does this, not sure if specific or 1.8 related */
    VALUE args[] = {mkxp_str_new_cstr(":in `<main>'"), mkxp_str_new_cstr("")};
    rb_funcall2(rb_ary_entry(trace, len - 1), rb_intern("gsub!"), 2, args);
    
    return trace;
}

VALUE kernelLoadDataInt(const char *filename, bool rubyExc, bool raw);

struct ScriptArchiveLoad {
    const char *filename;
    std::exception_ptr nativeError;
};

static VALUE loadScriptArchiveProtected(VALUE opaque) {
    ScriptArchiveLoad *call = reinterpret_cast<ScriptArchiveLoad *>(opaque);
    try {
        return kernelLoadDataInt(call->filename, false, false);
    } catch (...) {
        // Keep the native exception alive until rb_protect restores MRI's
        // frame. The context lives in the caller, outside Ruby's jump path.
        call->nativeError = std::current_exception();
        return Qnil;
    }
}

static VALUE loadScriptArchive(const char *filename, int *state) {
    ScriptArchiveLoad call = {filename, std::exception_ptr()};
    VALUE result = rb_protect(loadScriptArchiveProtected,
                              reinterpret_cast<VALUE>(&call), state);
    if (call.nativeError)
        std::rethrow_exception(call.nativeError);
    return result;
}


struct BacktraceData {
    /* Maps: Ruby visible filename, To: Actual script name */
    BoostHash<std::string, std::string> scriptNames;
};

bool evalScript(VALUE string, const char *filename)
{
    int state;
    mkxp::ScriptBootstrap::evalRubyStringNamed((void *)string, filename, &state);
    return state == 0;
}


#define SCRIPT_SECTION_FMT (rgssVer >= 3 ? "{%04ld}" : "Section%03ld")

// Declared in app_bridge.cpp - returns the debug log path set by the UI,
// or empty string if debug logging is disabled.
std::string mkxp_getDebugLogPath(void);
extern "C" void mkxp_debugLog(const char *tag, const char *source, const char *message);

static void logRubyError(const char *type, const char *detail) {
    mkxp_debugLog(type, "binding-mri.cpp [C++]", detail);
}

static std::string rpgmrSha256Hex(const std::string &source)
{
#ifdef __APPLE__
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(source.data(), static_cast<CC_LONG>(source.size()), digest);
    static const char hex[] = "0123456789abcdef";
    std::string result;
    result.reserve(CC_SHA256_DIGEST_LENGTH * 2);
    for (size_t index = 0; index < CC_SHA256_DIGEST_LENGTH; ++index) {
        result.push_back(hex[(digest[index] >> 4) & 0x0f]);
        result.push_back(hex[digest[index] & 0x0f]);
    }
    return result;
#else
    (void)source;
    return std::string();
#endif
}

static bool replaceSingleExact(std::string &source,
                               const std::string &needle,
                               const std::string &replacement)
{
    const std::string::size_type position = source.find(needle);
    if (position == std::string::npos ||
        source.find(needle, position + needle.size()) != std::string::npos) {
        return false;
    }
    source.replace(position, needle.size(), replacement);
    return true;
}

static bool replaceExactCount(std::string &source,
                              const std::string &needle,
                              const std::string &replacement,
                              size_t expectedCount)
{
    size_t count = 0;
    std::string::size_type position = 0;
    while ((position = source.find(needle, position)) != std::string::npos) {
        ++count;
        position += needle.size();
    }
    if (count != expectedCount) {
        return false;
    }

    position = 0;
    while ((position = source.find(needle, position)) != std::string::npos) {
        source.replace(position, needle.size(), replacement);
        position += replacement.size();
    }
    return true;
}

static bool isCertifiedRealideaProfile()
{
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    return profile && std::strcmp(profile, "pokemon_realidea") == 0;
}

static bool normalizeOptionalAttributeRescues(std::string &source,
                                              size_t expectedCount)
{
    std::string normalized;
    normalized.reserve(source.size() + expectedCount * 40);
    size_t replacementCount = 0;
    std::string::size_type lineStart = 0;

    while (lineStart < source.size()) {
        const std::string::size_type newline = source.find('\n', lineStart);
        const std::string::size_type lineEnd =
            newline == std::string::npos ? source.size() : newline;
        std::string line = source.substr(lineStart, lineEnd - lineStart);
        const bool hasCarriageReturn = !line.empty() && line.back() == '\r';
        if (hasCarriageReturn)
            line.erase(line.size() - 1);

        static const char rescueSuffix[] = " rescue nil";
        const std::string::size_type rescue = line.find(rescueSuffix);
        bool shouldNormalize = false;
        if (rescue != std::string::npos &&
            line.find(rescueSuffix, rescue + sizeof(rescueSuffix) - 1) ==
                std::string::npos) {
            const std::string::size_type assignment = line.find('=');
            if (assignment != std::string::npos && assignment < rescue) {
                const std::string::size_type receiverDot =
                    line.rfind('.', assignment);
                const std::string::size_type receiver =
                    line.rfind('@', assignment);
                shouldNormalize =
                    receiverDot != std::string::npos &&
                    receiver != std::string::npos &&
                    receiver < receiverDot;
            }
        }

        if (shouldNormalize) {
            std::string::size_type indentation = 0;
            while (indentation < line.size() &&
                   (line[indentation] == ' ' || line[indentation] == '\t')) {
                ++indentation;
            }

            normalized.append(line, 0, indentation);
            normalized.append("begin; ");
            normalized.append(line, indentation, rescue - indentation);
            normalized.append("; rescue StandardError; nil; end");
            normalized.append(
                line,
                rescue + sizeof(rescueSuffix) - 1,
                std::string::npos);
            ++replacementCount;
        } else {
            normalized.append(line);
        }

        if (hasCarriageReturn)
            normalized.push_back('\r');
        if (newline != std::string::npos)
            normalized.push_back('\n');
        if (newline == std::string::npos)
            break;
        lineStart = newline + 1;
    }

    if (replacementCount != expectedCount)
        return false;

    source.swap(normalized);
    return true;
}

static bool normalizeRealideaOptionalAttributeRescues(long scriptIndex,
                                                       const char *scriptName,
                                                       std::string &source)
{
    if (!isCertifiedRealideaProfile() || !scriptName)
        return false;

    const char *expectedHash = 0;
    size_t expectedCount = 0;
    if (scriptIndex == 33 && std::strcmp(scriptName, "TilemapLoader") == 0) {
        expectedHash =
            "ff0b37278e4f5c66f20f5f0e0868eb42703f9d834a91ec0a34b527c7f1472bdd";
        expectedCount = 1;
    } else if (
        scriptIndex == 131 && std::strcmp(scriptName, "Marin Quests") == 0) {
        expectedHash =
            "8bc869e8a19f0ccab9da7c8e97703ad615965a3f12a90b52dd9279eefe8e61b4";
        expectedCount = 34;
    } else if (
        scriptIndex == 185 && std::strcmp(scriptName, "Poketch") == 0) {
        expectedHash =
            "9aa24ba914b9fcebeed3681c254d5adb9edf197855553bcb4d6bddaee2c92dd1";
        expectedCount = 2;
    } else {
        return false;
    }

    if (rpgmrSha256Hex(source) != expectedHash) {
        Debug() << "Realidea optional attribute normalization rejected: "
                   "hash mismatch for "
                << scriptName;
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea optional attribute normalization failed: "
            "hash mismatch");
    }

    std::string normalized = source;
    if (!normalizeOptionalAttributeRescues(normalized, expectedCount)) {
        Debug() << "Realidea optional attribute normalization rejected: "
                   "occurrence mismatch for "
                << scriptName;
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea optional attribute normalization failed: "
            "occurrence mismatch");
    }

    source.swap(normalized);
    return true;
}

static void prepareRealideaOptionalAttributeRescues(
    std::vector<RPGMRScriptArchive::Source> &prepared)
{
    if (!isCertifiedRealideaProfile())
        return;

    size_t applications = 0;
    for (size_t i = 0; i < prepared.size(); ++i) {
        RPGMRScriptArchive::Source &candidate = prepared[i];
        const char *scriptName = candidate.name.c_str();
        if ((std::strcmp(scriptName, "TilemapLoader") == 0 && i != 33) ||
            (i == 33 && std::strcmp(scriptName, "TilemapLoader") != 0) ||
            (std::strcmp(scriptName, "Marin Quests") == 0 && i != 131) ||
            (i == 131 && std::strcmp(scriptName, "Marin Quests") != 0) ||
            (std::strcmp(scriptName, "Poketch") == 0 && i != 185) ||
            (i == 185 && std::strcmp(scriptName, "Poketch") != 0)) {
            throw Exception(
                Exception::MKXPError,
                "Certified Realidea optional attribute normalization "
                "failed: script missing or moved");
        }
        if (i != 33 && i != 131 && i != 185)
            continue;
        if (!normalizeRealideaOptionalAttributeRescues(
                static_cast<long>(i), scriptName, candidate.source)) {
            throw Exception(
                Exception::MKXPError,
                "Certified Realidea optional attribute normalization "
                "failed: target script was not normalized");
        }
        ++applications;
        candidate.normalizations.push_back("realidea_optional_attribute_rescue_v1");
    }
    if (applications != 3) {
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea optional attribute normalization "
            "failed: required scripts were not prepared exactly once");
    }
    // Publish only after all three certified sources passed every gate.
    // The caller publishes all rows together under a Ruby exception boundary.
}

static bool normalizeRealideaAudioUtilities(long scriptIndex,
                                             const char *scriptName,
                                             std::string &source)
{
    if (!isCertifiedRealideaProfile() ||
        scriptIndex != 46 || !scriptName ||
        std::strcmp(scriptName, "AudioUtilities") != 0) {
        return false;
    }

    static const char expectedHash[] =
        "d00c066a619a0ec8e89cce5cba1a19f29a3143c9bcd583931628aa82e57045c6";
    if (rpgmrSha256Hex(source) != expectedHash) {
        Debug() << "Realidea AudioUtilities normalization rejected: hash mismatch";
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea AudioUtilities normalization failed: hash mismatch");
    }

    if (!replaceExactCount(
            source,
            "file.read(1)[0]",
            "file.read(1).unpack(\"C\")[0]",
            5)) {
        Debug() << "Realidea AudioUtilities normalization rejected: occurrence mismatch";
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea AudioUtilities normalization failed: occurrence mismatch");
    }

    Debug() << "RGSS Script normalization: AudioUtilities realidea_audio_utilities_byte_read_v2";
    return true;
}

static bool normalizeRealideaFileMixinByteReaders(long scriptIndex,
                                                   const char *scriptName,
                                                   std::string &source)
{
    if (!isCertifiedRealideaProfile() ||
        scriptIndex != 40 || !scriptName ||
        std::strcmp(scriptName, "File_Mixins") != 0) {
        return false;
    }

    /* Realidea's StringInput#getc intentionally preserves Ruby 1.8 string
     * indexing semantics. Under Ruby 3 it yields a one-byte String instead of
     * an Integer, so binary values such as a Pokemon growth rate escape fgetb
     * as "\x06" and later fail numeric comparisons. Keep the compatibility
     * local to the certified File_Mixins source and normalize all three byte
     * readers before any game script can consume binary data. */
    static const char expectedHash[] =
        "8e472fe3b36436b7bc7a09624b639ca2da92bc391039a59dac092012eaa52b68";
    if (rpgmrSha256Hex(source) != expectedHash) {
        Debug() << "Realidea File_Mixins normalization rejected: hash mismatch";
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea File_Mixins normalization failed: hash mismatch");
    }

    std::string normalized = source;
    if (!replaceExactCount(
            normalized,
            "      ret=i || 0\n",
            "      ret=i || 0\n"
            "      ret=ret.unpack(\"C\")[0] if ret.is_a?(String)\n",
            1) ||
        !replaceExactCount(
            normalized,
            "      break if !i\n",
            "      break if !i\n"
            "      i=i.unpack(\"C\")[0] if i.is_a?(String)\n",
            2)) {
        Debug() << "Realidea File_Mixins normalization rejected: occurrence mismatch";
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea File_Mixins normalization failed: occurrence mismatch");
    }

    source.swap(normalized);
    Debug() << "RGSS Script normalization: File_Mixins "
               "realidea_file_mixin_byte_readers_v1";
    return true;
}

static bool normalizeRealideaGraphicsDirectoryProbe(long scriptIndex,
                                                     const char *scriptName,
                                                     std::string &source)
{
    if (!isCertifiedRealideaProfile() ||
        scriptIndex != 50 || !scriptName ||
        std::strcmp(scriptName, "SpriteWindow") != 0) {
        return false;
    }

    /* Realidea asks pbGetFileChar("Graphics/Characters/") while creating a
     * new game. Windows rejects the directory probe in the game's rescued
     * path, but Ruby 3 surfaces Errno::EISDIR from File#read. The certified
     * SpriteWindow source intentionally mixes LF and CRLF, so match only this
     * exact context while treating those two newline encodings as equivalent. */
    static const char expectedHash[] =
        "ce2633916ae0baa90ee7c9e6caa4f03008712186b5b632461e3a56da8ff85e67";
    if (rpgmrSha256Hex(source) != expectedHash) {
        Debug() << "Realidea SpriteWindow normalization rejected: hash mismatch";
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea SpriteWindow normalization failed: hash mismatch");
    }

    static const char guard[] = "    return nil if File.directory?(file)";
    if (source.find(guard) != std::string::npos) {
        Debug() << "Realidea SpriteWindow normalization rejected: guard mismatch";
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea SpriteWindow normalization failed: guard mismatch");
    }

    const std::string context =
        "def pbGetFileChar(file)\n"
        "  file=canonicalize(file)\n"
        "  if !(safeExists?(\"./Game.rgssad\") || safeExists?(\"./Game.rgss2a\"))\n"
        "    return nil if !safeExists?(file)\n"
        "    begin";
    const std::size_t insertionOffset = context.rfind("    begin");
    std::string normalized = source;
    if (!rpgmrScriptNormalizer::insertLineBeforeSingleExactContext(
            normalized,
            context,
            insertionOffset,
            guard) ||
        normalized.find(guard) == std::string::npos ||
        normalized.find(guard, normalized.find(guard) + std::strlen(guard)) !=
            std::string::npos) {
        Debug() << "Realidea SpriteWindow normalization rejected: context mismatch";
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea SpriteWindow normalization failed: context mismatch");
    }

    source.swap(normalized);
    Debug() << "RGSS Script normalization: SpriteWindow realidea_graphics_directory_probe_v2";
    return true;
}

static bool normalizeRealideaSavestate(long scriptIndex,
                                       const char *scriptName,
                                       std::string &source)
{
    if (!isCertifiedRealideaProfile() ||
        scriptIndex != 308 || !scriptName || std::strcmp(scriptName, "Savestate") != 0) {
        return false;
    }

    static const char expectedHash[] =
        "407b81265b0c446d63d62f28285125dcb40bf59eb8cb1f13a0b13187dcd594c3";
    if (rpgmrSha256Hex(source) != expectedHash) {
        Debug() << "Realidea Savestate normalization rejected: hash mismatch";
        return false;
    }

    const std::string needle =
        "  $ItemData = readItemList(\"Data/items.dat\")\r\n"
        "  unless safeExists?(savefile)\r\n"
        "    pbPlayBuzzerSE\r\n"
        "    next\r\n"
        "  end\r\n";
    const std::string replacement =
        "  $ItemData = readItemList(\"Data/items.dat\")\r\n"
        "  unless safeExists?(savefile)\r\n"
        "    pbPlayBuzzerSE\r\n"
        "    return\r\n"
        "  end\r\n";
    if (!replaceSingleExact(source, needle, replacement)) {
        Debug() << "Realidea Savestate normalization rejected: context mismatch";
        return false;
    }

    Debug() << "RGSS Script normalization: Savestate realidea_savestate_invalid_next_to_return_v1";
    return true;
}

static bool markRealideaDirectTouchSource(long scriptIndex,
                                          const char *scriptName,
                                          std::string &source)
{
    if (!isCertifiedRealideaProfile() || !scriptName)
        return false;

    const char *expectedHash = 0;
    const char *markerName = 0;
    if (scriptIndex == 138 &&
        std::strcmp(scriptName, "PScreen_Bag") == 0) {
        expectedHash =
            "a2082a90f6da87cc7f699bffdf3325c766407fa9ef940022b3f021432495fa31";
        markerName = "RPGMR_REALIDEA_PSCREEN_BAG_SHA256_V1";
    } else if (scriptIndex == 144 &&
               std::strcmp(scriptName, "PScreen_Load") == 0) {
        expectedHash =
            "f5d007d053f85c76d04969dac3575589bb2bf9ccc17fad181efcb56a252da24d";
        markerName = "RPGMR_REALIDEA_PSCREEN_LOAD_SHA256_V1";
    } else if (scriptIndex == 189 &&
               std::strcmp(scriptName, "Raton") == 0) {
        expectedHash =
            "7d75e2b7749780f5f933e3e71ca495073a37e310c898022c9421001c92f07383";
        markerName = "RPGMR_REALIDEA_RATON_SHA256_V1";
    } else {
        return false;
    }

    if (rpgmrSha256Hex(source) != expectedHash) {
        Debug() << "Realidea direct-touch source gate rejected: hash "
                   "mismatch for "
                << scriptName;
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea direct-touch source gate failed: hash "
            "mismatch");
    }

    source.append("\r\n");
    source.append(markerName);
    source.append(" = \"");
    source.append(expectedHash);
    source.append("\"\r\n");
    Debug() << "RGSS Script certification: "
            << scriptName
            << " realidea_direct_touch_source_v1";
    return true;
}

static bool normalizeRealideaModularMenu(long scriptIndex,
                                         const char *scriptName,
                                         std::string &source)
{
    if (!isCertifiedRealideaProfile() ||
        scriptIndex != 186 || !scriptName ||
        std::strcmp(scriptName, "Modular_Menu") != 0) {
        return false;
    }

    /* Realidea stores its menu availability callbacks for later execution.
     * Ruby 3 cannot return from the already-finished script eval scope, so
     * `proc { return condition }` raises LocalJumpError before the save menu
     * can open. Keep the fix closed to the certified script and convert every
     * callback to its identical implicit return value. The two explicit
     * returns inside the Bug Contest action become `next`, which exits only
     * the stored Proc as originally intended. */
    static const char expectedHash[] =
        "f66917088bfe7fab347a9306f46f5148e46d73585fc4176856e4b0aacc66a038";
    if (rpgmrSha256Hex(source) != expectedHash) {
        Debug() << "Realidea Modular_Menu normalization rejected: hash mismatch";
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea Modular_Menu normalization failed: hash mismatch");
    }

    std::string normalized = source;
    if (!replaceExactCount(
            normalized,
            "proc{ return ",
            "proc{ ",
            22) ||
        !replaceExactCount(
            normalized,
            "      return\n",
            "      next\n",
            2)) {
        Debug() << "Realidea Modular_Menu normalization rejected: occurrence mismatch";
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea Modular_Menu normalization failed: occurrence mismatch");
    }

    source.swap(normalized);
    Debug() << "RGSS Script normalization: Modular_Menu realidea_modular_menu_proc_return_v1";
    return true;
}

static bool markRealideaModularMenuEffectiveSource(
    long scriptIndex,
    const char *scriptName,
    std::string &source)
{
    if (!isCertifiedRealideaProfile() ||
        scriptIndex != 186 || !scriptName ||
        std::strcmp(scriptName, "Modular_Menu") != 0) {
        return false;
    }

    /* This is the SHA of the exact source after the certified
     * proc-return normalizer, before adding the runtime marker. It is checked
     * after patches.json has run, so configurable patches cannot retain a
     * stale pre-patch certification marker. */
    static const char expectedEffectiveHash[] =
        "58595ad73e38bc4b35355b869fb7df3d0be7fcb26536a2fde4dc59d23b14c80f";
    if (rpgmrSha256Hex(source) != expectedEffectiveHash) {
        Debug() << "Realidea Modular_Menu direct-touch gate rejected: "
                   "effective-source hash mismatch";
        throw Exception(
            Exception::MKXPError,
            "Certified Realidea Modular_Menu direct-touch gate failed: "
            "effective-source hash mismatch");
    }

    source.append(
        "\nRPGMR_REALIDEA_MODULAR_MENU_SHA256_V1 = \""
        "f66917088bfe7fab347a9306f46f5148e46d73585fc4176856e4b0aacc66a038"
        "\"\n");
    Debug() << "RGSS Script certification: Modular_Menu "
               "realidea_direct_touch_effective_source_v1";
    return true;
}

static bool normalizeUraniumStringInputConstructor(long scriptIndex,
                                                    const char *scriptName,
                                                    std::string &source)
{
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (!profile || std::strcmp(profile, "pokemon_uranium") != 0 ||
        scriptIndex != 51 || !scriptName || std::strcmp(scriptName, "FileTests v17") != 0) {
        return false;
    }

    /* Uranium 1.3.2 defines StringInput.new with `super` while a block is
     * active. Ruby forwards that block to Class#new, which warns on every
     * invocation. The game calls this path from its text/file helpers during
     * live input, so stderr logging becomes visible keyboard latency. Match
     * the canonical script and exact method body before changing semantics. */
    static const char expectedHash[] =
        "2b5ebb9fabc1d156e5b25c8e82da4c71ed70329e41353e6590de30251dfde7af";
    if (rpgmrSha256Hex(source) != expectedHash) {
        Debug() << "Uranium StringInput normalization rejected: hash mismatch";
        return false;
    }

    const std::string needle =
        "    def new( str )\r\n"
        "      if block_given?\r\n"
        "        begin\r\n"
        "          f = super\r\n"
        "          yield f\r\n"
        "        ensure\r\n"
        "          f.close if f\r\n"
        "        end\r\n"
        "      else\r\n"
        "        super\r\n"
        "      end\r\n"
        "    end\r\n"
        "    alias open new\r\n";
    const std::string replacement =
        "    def new( str )\r\n"
        "      f = allocate\r\n"
        "      f.send(:initialize, str)\r\n"
        "      return f if !block_given?\r\n"
        "      begin\r\n"
        "        yield f\r\n"
        "      ensure\r\n"
        "        f.close if f\r\n"
        "      end\r\n"
        "    end\r\n"
        "    alias open new\r\n";
    if (!replaceSingleExact(source, needle, replacement)) {
        Debug() << "Uranium StringInput normalization rejected: context mismatch";
        return false;
    }

    /* Uranium derives its save directory from the Windows Saved Games known
     * folder. The certified Apple host already owns the canonical per-game
     * UserData directory, so bypass the Windows pointer bridge entirely and
     * keep CloudKit restores and live game reads on the same root. */
    source +=
        "\r\n"
        "# Patch: uranium_user_data_save_root_v1\r\n"
        "module RTP\r\n"
        "  class << self\r\n"
        "    alias rpgmr_uranium_get_save_folder_without_user_data getSaveFolder\r\n"
        "    def getSaveFolder\r\n"
        "      if defined?(System) && System.respond_to?(:data_directory)\r\n"
        "        root = System.data_directory.to_s\r\n"
        "        if root != \"\"\r\n"
        "          @@folder = root\r\n"
        "          return @@folder\r\n"
        "        end\r\n"
        "      end\r\n"
        "      rpgmr_uranium_get_save_folder_without_user_data\r\n"
        "    end\r\n"
        "  end\r\n"
        "end\r\n";

    Debug() << "RGSS Script normalization: FileTests v17 uranium_string_input_block_constructor_v1";
    Debug() << "RGSS Script normalization: FileTests v17 uranium_user_data_save_root_v1";
    return true;
}

static bool normalizeUraniumWikiJSONLookbehind(long scriptIndex,
                                               const char *scriptName,
                                               std::string &source)
{
    const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
    if (!profile || std::strcmp(profile, "pokemon_uranium") != 0 ||
        scriptIndex != 253 || !scriptName ||
        std::strcmp(scriptName, "GENERATE WIKI PAGES") != 0) {
        return false;
    }

    static const char expectedHash[] =
        "6576d744955d460274ee098b24f0ed6e5df5b74a8ead18e74860577548b9fbf8";
    if (rpgmrSha256Hex(source) != expectedHash) {
        Debug() << "Uranium wiki JSON normalization rejected: hash mismatch";
        return false;
    }

    const std::string needle =
        "    ret='\"'+self.gsub(/(?<!\\\\)\"/, '\\\\\"')+'\"'\r\n";
    const std::string replacement =
        "    ret=\"\\\"\" + self.reverse.gsub(/\"(?!\\\\)/) { \"\\\"\\\\\" }.reverse + \"\\\"\"\r\n";
    if (!replaceSingleExact(source, needle, replacement)) {
        Debug() << "Uranium wiki JSON normalization rejected: context mismatch";
        return false;
    }

    Debug() << "RGSS Script normalization: GENERATE WIKI PAGES uranium_wiki_json_ruby18_lookbehind_v1";
    return true;
}

static bool isKnownOptionalNativeScriptError(const char *profile,
                                              const char *scriptName,
                                              VALUE exception)
{
    if (!scriptName || exception == Qnil)
        return false;

    if (rb_obj_is_kind_of(exception, rb_eLoadError)) {
        return std::strcmp(scriptName, "RGSS Linker") == 0 ||
               std::strcmp(scriptName, "F-Mod") == 0 ||
               std::strcmp(scriptName, "DiscordRichPresence") == 0;
    }

    VALUE messageValue = RPGMRRubyExceptionReport::tryCall(
        exception, "message", 0, Qnil, false);
    if (TYPE(messageValue) != T_STRING)
        return false;
    const std::string message = RPGMRRubyExceptionReport::stringCopy(messageValue);
    // The former C-string conversion rejected embedded NUL. Do not turn a
    // previously fatal malformed diagnostic into an optional-script match.
    if (message.find('\0') != std::string::npos)
        return false;

    if (rb_obj_is_kind_of(exception, rb_eSyntaxError)) {
        return profile && std::strcmp(profile, "pokemon_uranium") == 0 &&
               std::strcmp(scriptName, "GENERATE WIKI PAGES") == 0 &&
               message.find("undefined (?...) sequence") != std::string::npos;
    }

    if (rb_obj_is_kind_of(exception, rb_eTypeError)) {
        return std::strcmp(scriptName, "BW_Bag") == 0 &&
               message.find("superclass mismatch") != std::string::npos;
    }

    return false;
}

/* Counts script sections that ran to completion without error during
 * the current session. Reset at the top of runRMXPScripts and read
 * by mriBindingExecute to decide whether a no-pending-exception
 * shutdown should be classified as a clean exit. A session where
 * every script was skipped (e.g. all required missing native libs)
 * leaves this at 0 and the UI shows the recovery alert instead of
 * the "game has ended" message. */
static int s_scriptsExecutedThisSession = 0;

static void runRMXPScripts(BacktraceData &btData) {
    const Config &conf = shState->rtData().config;
    const std::string &scriptPack = conf.game.scripts;

    s_scriptsExecutedThisSession = 0;

    if (scriptPack.empty()) {
        showMsg("No script file has been specified. Check the game's INI and try again.");
        return;
    }

    Debug() << "[Compatibility] Resolving script archive:" << scriptPack;
    
    if (!shState->fileSystem().exists(scriptPack.c_str())) {
        Debug() << "[Compatibility] Script archive is not visible through PhysFS:"
                << scriptPack;
        showMsg("Unable to load scripts from '" + scriptPack + "'");
        return;
    }
    
    VALUE scriptArray;
    
    /* We checked if Scripts.rxdata exists, but something might
     * still go wrong */
    int loadState = 0;
    try {
        scriptArray = loadScriptArchive(scriptPack.c_str(), &loadState);
    } catch (const Exception &e) {
        showMsg(std::string("Failed to read script data: ") + e.msg);
        return;
    }
    if (loadState)
        return;
    
    if (RPGMRScriptArchive::validate(scriptArray))
        return;

    const long scriptCount = RARRAY_LEN(scriptArray);
    
    try {
        std::vector<RPGMRScriptArchive::Source> preparedScripts;
        preparedScripts.reserve(static_cast<size_t>(scriptCount));
        for (long i = 0; i < scriptCount; ++i) {
            VALUE script = rb_ary_entry(scriptArray, i);
            VALUE scriptName = rb_ary_entry(script, 1);
            VALUE scriptString = rb_ary_entry(script, 2);
            RPGMRScriptArchive::Source prepared;
            prepared.name.assign(RSTRING_PTR(scriptName), RSTRING_LEN(scriptName));
            prepared.source = RPGMRScriptArchive::decode(
                RSTRING_PTR(scriptString), RSTRING_LEN(scriptString), i);

            /* Most modern Pokemon Essentials forks ship valid UTF-8
             * script sources and expect ordinary string literals to stay
             * UTF-8 at runtime. Only force binary parsing for the small
             * subset of legacy scripts that actually contains byte-range
             * regex escapes like `\x7f-\x9f`, which Ruby 3.1 otherwise
             * rejects with "invalid multibyte escape". Blanket-tagging
             * every script as ASCII-8BIT fixes those regexes but turns
             * normal text literals (item names, UI strings) binary too,
             * which later explodes in `_INTL`, battle text, debug logs,
             * etc. */
            {
                const char *src = prepared.source.c_str();
                size_t srcLen = prepared.source.size();
                bool hasEncoding = false;
                bool needsBinaryEncoding = false;
                if (srcLen >= 11 && (strncmp(src, "# encoding:", 11) == 0 ||
                                      strncmp(src, "#encoding:", 10) == 0 ||
                                      strncmp(src, "# coding:", 9) == 0 ||
                                      strncmp(src, "#coding:", 8) == 0)) {
                    hasEncoding = true;
                }
                if (!hasEncoding) {
                    static const char *binaryRegexMarkers[] = {
                        "\\x7f-\\x9f",
                        "\\x7F-\\x9F",
                        "\\x80-\\x9f",
                        "\\x80-\\x9F",
                        "\\x80-\\xFF",
                        "\\x81-\\x9f",
                        "\\x81-\\x9F",
                        nullptr
                    };
                    for (const char **marker = binaryRegexMarkers; *marker; ++marker) {
                        if (strstr(src, *marker) != nullptr) {
                            needsBinaryEncoding = true;
                            break;
                        }
                    }
                }
                if (!hasEncoding && needsBinaryEncoding) {
                    std::string prefixed = "# encoding: ASCII-8BIT\n";
                    prefixed.append(src, srcLen);
                    prepared.source.swap(prefixed);
                }
            }
            preparedScripts.push_back(std::move(prepared));
        }

        prepareRealideaOptionalAttributeRescues(preparedScripts);
        int publicationState = 0;
        scriptArray = RPGMRScriptArchive::publish(
            scriptArray, preparedScripts, mkxp_str_new, &publicationState);
        if (publicationState)
            return;
        for (const RPGMRScriptArchive::Source &prepared : preparedScripts) {
            for (const std::string &normalization : prepared.normalizations)
                Debug() << "RGSS Script normalization: " << prepared.name << " "
                        << normalization;
        }
    } catch (const Exception &error) {
        RPGMRScriptArchive::preparationError(error.msg.c_str());
        return;
    } catch (const std::exception &error) {
        RPGMRScriptArchive::preparationError(error.what());
        return;
    } catch (...) {
        RPGMRScriptArchive::preparationError("Unknown native preparation error");
        return;
    }

    mkxp::ScriptBootstrap::loadEnginePreloads();
    if (mkxp::ScriptBootstrap::loadConfigPreloadScripts(conf))
        return;
    
    VALUE exc = rb_gv_get("$!");
    if (exc != Qnil)
        return;
    
    while (true) {
        const bool requiresRealideaNormalizers =
            isCertifiedRealideaProfile();
        size_t realideaAudioUtilitiesApplications = 0;
        size_t realideaFileMixinApplications = 0;
        size_t realideaGraphicsProbeApplications = 0;
        size_t realideaModularMenuApplications = 0;
        size_t realideaDirectTouchSourceApplications = 0;
        size_t realideaModularMenuEffectiveSourceApplications = 0;

        for (long i = 0; i < scriptCount; ++i) {
            if (shState->rtData().rqTerm)
                break;

            RPGMRScriptArchive::Entry entry = {scriptArray, i, 3, Qnil, Qnil};
            if (RPGMRScriptArchive::readEntry(entry))
                return;
            const std::string scriptNameStorage(RSTRING_PTR(entry.name),
                                                 RSTRING_LEN(entry.name));
            const char *scriptName = scriptNameStorage.c_str();
            std::string rawScript(RSTRING_PTR(entry.source),
                                  RSTRING_LEN(entry.source));

            if (requiresRealideaNormalizers) {
                if ((std::strcmp(scriptName, "AudioUtilities") == 0 &&
                     i != 46) ||
                    (i == 46 &&
                     std::strcmp(scriptName, "AudioUtilities") != 0)) {
                    throw Exception(
                        Exception::MKXPError,
                        "Certified Realidea AudioUtilities normalization "
                        "failed: script missing or moved");
                }
                if ((std::strcmp(scriptName, "File_Mixins") == 0 &&
                     i != 40) ||
                    (i == 40 &&
                     std::strcmp(scriptName, "File_Mixins") != 0)) {
                    throw Exception(
                        Exception::MKXPError,
                        "Certified Realidea File_Mixins normalization "
                        "failed: script missing or moved");
                }
                if ((std::strcmp(scriptName, "SpriteWindow") == 0 &&
                     i != 50) ||
                    (i == 50 &&
                     std::strcmp(scriptName, "SpriteWindow") != 0)) {
                    throw Exception(
                        Exception::MKXPError,
                        "Certified Realidea SpriteWindow normalization "
                        "failed: script missing or moved");
                }
                if ((std::strcmp(scriptName, "Modular_Menu") == 0 &&
                     i != 186) ||
                    (i == 186 &&
                     std::strcmp(scriptName, "Modular_Menu") != 0)) {
                    throw Exception(
                        Exception::MKXPError,
                        "Certified Realidea Modular_Menu normalization "
                        "failed: script missing or moved");
                }
                if ((std::strcmp(scriptName, "PScreen_Bag") == 0 &&
                     i != 138) ||
                    (i == 138 &&
                     std::strcmp(scriptName, "PScreen_Bag") != 0) ||
                    (std::strcmp(scriptName, "PScreen_Load") == 0 &&
                     i != 144) ||
                    (i == 144 &&
                     std::strcmp(scriptName, "PScreen_Load") != 0) ||
                    (std::strcmp(scriptName, "Raton") == 0 &&
                     i != 189) ||
                    (i == 189 &&
                     std::strcmp(scriptName, "Raton") != 0)) {
                    throw Exception(
                        Exception::MKXPError,
                        "Certified Realidea direct-touch source gate failed: "
                        "script missing or moved");
                }
            }

#if RAPI_FULL <= 187
            rpgmrScriptNormalizer::escapeBracesWithNothingToRepeat(rawScript);
#endif
            normalizeUraniumStringInputConstructor(i, scriptName, rawScript);
            normalizeUraniumWikiJSONLookbehind(i, scriptName, rawScript);
            if (normalizeRealideaAudioUtilities(i, scriptName, rawScript))
                ++realideaAudioUtilitiesApplications;
            if (normalizeRealideaFileMixinByteReaders(
                    i, scriptName, rawScript))
                ++realideaFileMixinApplications;
            if (normalizeRealideaGraphicsDirectoryProbe(
                    i, scriptName, rawScript))
                ++realideaGraphicsProbeApplications;
            normalizeRealideaSavestate(i, scriptName, rawScript);
            if (normalizeRealideaModularMenu(i, scriptName, rawScript))
                ++realideaModularMenuApplications;

            if (markRealideaDirectTouchSource(
                    i, scriptName, rawScript))
                ++realideaDirectTouchSourceApplications;
            if (markRealideaModularMenuEffectiveSource(
                    i, scriptName, rawScript))
                ++realideaModularMenuEffectiveSourceApplications;

            if (requiresRealideaNormalizers &&
                (realideaAudioUtilitiesApplications > 1 ||
                 realideaFileMixinApplications > 1 ||
                 realideaGraphicsProbeApplications > 1 ||
                 realideaModularMenuApplications > 1 ||
                 realideaDirectTouchSourceApplications > 3 ||
                 realideaModularMenuEffectiveSourceApplications > 1)) {
                throw Exception(
                    Exception::MKXPError,
                    "Certified Realidea normalization failed: duplicate "
                    "certified script application");
            }

            if (i == scriptCount - 1) {
                if (requiresRealideaNormalizers &&
                    (realideaAudioUtilitiesApplications != 1 ||
                     realideaFileMixinApplications != 1 ||
                     realideaGraphicsProbeApplications != 1 ||
                     realideaModularMenuApplications != 1 ||
                     realideaDirectTouchSourceApplications != 3 ||
                     realideaModularMenuEffectiveSourceApplications != 1)) {
                    throw Exception(
                        Exception::MKXPError,
                        "Certified Realidea normalization failed: required "
                        "AudioUtilities/File_Mixins/SpriteWindow/"
                        "Modular_Menu/PScreen_Bag/PScreen_Load/Raton patch was "
                        "not applied exactly once");
                }
                mkxp::ScriptBootstrap::loadEnginePostloadsBeforeMain();
            }

            char buf[512];
            
            if (conf.useScriptNames)
                snprintf(buf, sizeof(buf), "%03ld:%s", i, scriptName);
            else
                snprintf(buf, sizeof(buf), SCRIPT_SECTION_FMT, i);
            
            btData.scriptNames.insert(buf, scriptName);
            
            
            // Per-platform script gating (|W|/|M|/|L| name prefix,
            // |!W| for negation) is unimplemented; the original block
            // sat here commented out and was removed.

            int state;
            bool wasSkipped = false;

            // Per-script trace. Useful when a game hangs inside a script:
            // the last TRACE line points at the culprit.
            {
                char trace[600];
                snprintf(trace, sizeof(trace), "enter %03ld %s", i,
                         scriptName[0] ? scriptName : "(unnamed)");
                mkxp_debugLog("TRACE", "binding-mri.cpp [C++]", trace);
            }

            {
#ifdef MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES
                extern __thread int mkxp_syntax_transform_next_eval;
                struct SyntaxTransformGuard {
                    SyntaxTransformGuard() {
                        mkxp_syntax_transform_next_eval = 1;
                    }
                    ~SyntaxTransformGuard() {
                        mkxp_syntax_transform_next_eval = 0;
                    }
                };
                SyntaxTransformGuard guard;
#endif // MKXPZ_HAVE_SYNTAX_TRANSFORM_PATCHES
                // String creation belongs inside rb_protect as well as eval.
                // Use the actual truncated filename, never snprintf's size hint.
                mkxp::ScriptBootstrap::evalRubySource(rawScript, buf, &state);
            }

            // Continue only for the explicit optional-section allowlist.
            // Unknown native failures and failed formatters remain fatal.
            if (state) {
                VALUE exc = rb_gv_get("$!");
                if (exc != Qnil) {
                const char *profile = std::getenv("MKXPZ_CERTIFIED_RUNTIME_PROFILE");
                const bool shouldSkip =
                    isKnownOptionalNativeScriptError(profile, scriptName, exc);
                if (shouldSkip) {
                    const std::string detail =
                        RPGMRRubyExceptionReport::summary(exc, state);
                    Debug() << "Skipping" << detail << "in script" << scriptName;
                    const std::string message =
                        std::string("Script '") + scriptName + "': " + detail;
                    logRubyError("SKIPPED", message.c_str());
                    RPGMRRubyExceptionReport::restoreError(Qnil);
                    state = 0;
                    wasSkipped = true;
                }
                }
            }
            if (state)
                break;

            if (!wasSkipped)
                s_scriptsExecutedThisSession++;

            {
                char trace[600];
                snprintf(trace, sizeof(trace), "exit  %03ld %s", i,
                         scriptName[0] ? scriptName : "(unnamed)");
                mkxp_debugLog("TRACE", "binding-mri.cpp [C++]", trace);
            }
        }
        
        VALUE exc = rb_gv_get("$!");
        if (rb_obj_class(exc) != getRbData()->exc[Reset])
            break;
        
        if (processReset(false))
            break;
    }
}

// Convert only already-checked Ruby strings outside the protected collector.
// No Ruby method calls (or implicit string coercion) may escape its guard.
static std::string exceptionReportString(VALUE value) {
    return std::string(RSTRING_PTR(value), static_cast<size_t>(RSTRING_LEN(value)));
}

static void showExc(VALUE exc, const BacktraceData &btData) {
    int state = 0;
    VALUE report = RPGMRRubyExceptionReport::collect(exc, &state);
    std::string name = "Ruby exception";
    std::string detail = "Exception details are unavailable.";
    std::string location;
    std::string trace;
    if (!state && !NIL_P(report)) {
        name = exceptionReportString(rb_ary_entry(report, 0));
        detail = RPGMRRubyExceptionReport::alertDetail(report);
        VALUE lines = rb_ary_entry(report, 2);
        if (RARRAY_LEN(lines) > 0)
            location = exceptionReportString(rb_ary_entry(lines, 0));
        VALUE fullMessage = rb_ary_entry(report, 3);
        if (RPGMRRubyExceptionReport::nonemptyString(fullMessage)) {
            trace = exceptionReportString(fullMessage);
        } else {
            trace = location + ": " + exceptionReportString(rb_ary_entry(report, 1)) + " (" + name + ")";
            for (long i = 1; i < RARRAY_LEN(lines); ++i)
                trace += "\n\tfrom " + exceptionReportString(rb_ary_entry(lines, i));
        }
    } else {
        trace = name + ": " + detail;
    }
    Debug() << trace.c_str();
    mkxp_debugLog("BACKTRACE", "binding-mri.cpp [C++]", trace.c_str());

    // Parse file:line[:in ...] from native copies; Ruby backtrace strings may
    // be frozen, shared, empty, or supplied by a custom exception class.
    location = RPGMRRubyExceptionReport::plainText(location);
    name = RPGMRRubyExceptionReport::plainText(name);
    std::string file = location.empty() ? "(unknown)" : location;
    std::string line = "?";
    for (size_t colon = location.find(':'); colon != std::string::npos;
         colon = location.find(':', colon + 1)) {
        size_t end = colon + 1;
        while (end < location.size() && location[end] >= '0' && location[end] <= '9')
            ++end;
        if (end > colon + 1 && (end == location.size() || location[end] == ':')) {
            file = location.substr(0, colon);
            line = location.substr(colon + 1, end - colon - 1);
            break;
        }
    }
    file = btData.scriptNames.value(file, file);
    file = RPGMRRubyExceptionReport::plainText(file);
    std::string message = "Script '" + file + "' line " + line + ": " +
                          name + " occurred.\n\n" + detail;
    logRubyError("FATAL", message.c_str());
    showMsg(message);
}


/* Single-shot game session: ruby_init + script execute + return.
 *
 * Called once per app process by `getActiveScriptBinding()->execute()`
 * in main.cpp's rgssThreadFun. Once this returns, the engine is dead
 * for the remainder of the process — App Store guideline 2.5.1 stops
 * us from terminating ourselves, so the user has to close + reopen
 * the app to play another game. Ruby's VM has process-global state
 * (signal handlers, atexit, parser, symbol table) that doesn't
 * unwind cleanly via ruby_cleanup, and a second ruby_init in the
 * same process would crash anyway. */
static void mriBindingExecute() {
    Config &conf = shState->rtData().config;

#if RAPI_MAJOR >= 2
    /* Normally only a ruby executable would do a sysinit,
     * but not doing it will lead to crashes due to closed
     * stdio streams on some platforms (eg. Windows) */
    {
    int argc = 0;
    char **argv = 0;
    ruby_sysinit(&argc, &argv);
    }

    RUBY_INIT_STACK;
    ruby_init();
    
    std::vector<const char*> rubyArgsC{"mkxp-z"};
#if RAPI_FULL >= 190
    rubyArgsC.push_back(mkxpUsingRuby18Encoding() ? "-EASCII-8BIT" : "-EUTF-8");
#endif // RAPI_FULL >= 190
    rubyArgsC.push_back("-e ");
    void *node;
    if (conf.jit.enabled) {
#if RAPI_FULL >= 310
        // Ruby v3.1.0 renamed the --jit options to --mjit.
        std::string verboseLevel("--mjit-verbose=");
        std::string maxCache("--mjit-max-cache=");
        std::string minCalls("--mjit-min-calls=");
        rubyArgsC.push_back("--mjit");
#else
        std::string verboseLevel("--jit-verbose=");
        std::string maxCache("--jit-max-cache=");
        std::string minCalls("--jit-min-calls=");
        rubyArgsC.push_back("--jit");
#endif
        verboseLevel += std::to_string(conf.jit.verboseLevel);
        maxCache += std::to_string(conf.jit.maxCache);
        minCalls += std::to_string(conf.jit.minCalls);

        rubyArgsC.push_back(verboseLevel.c_str());
        rubyArgsC.push_back(maxCache.c_str());
        rubyArgsC.push_back(minCalls.c_str());
        node = ruby_options(rubyArgsC.size(), const_cast<char**>(rubyArgsC.data()));
    } else if (conf.yjit.enabled) {
        rubyArgsC.push_back("--yjit");
        // TODO: Maybe support --yjit-exec-mem-size, --yjit-call-threshold
        node = ruby_options(rubyArgsC.size(), const_cast<char**>(rubyArgsC.data()));
    } else {
        node = ruby_options(rubyArgsC.size(), const_cast<char**>(rubyArgsC.data()));
    }
    
    int state;
    bool valid = ruby_executable_node(node, &state);
    if (valid)
        state = ruby_exec_node(node);
    if (state || !valid) {
        // The message is formatted for and automatically spits
        // out to the terminal, so let's leave it that way for now
        /*
         VALUE exc = rb_errinfo();
         #if RAPI_FULL >= 250
         VALUE msg = rb_funcall(exc, rb_intern("full_message"), 0);
         #else
         VALUE msg = rb_funcall(exc, rb_intern("message"), 0);
         #endif
         */
        showMsg("An error occurred while initializing Ruby. (Invalid JIT settings?)");
        ruby_cleanup(state);
        return;
    }
#else
    // Keep the stack root alive through every cooperative thread and GC.
    RUBY_INIT_STACK;
    ruby_init();
#endif

    /* Ruby 1.8 / 1.9: explicitly initialize statically-linked
     * extensions. Must run after ruby_init() (so Ruby's globals
     * exist) but before any game script runs. See declaration
     * above for full rationale.
     *
     * Ruby 3.0+ initializes extensions automatically via its
     * setup path; this block is no-op-compiled out there. */
#if RAPI_FULL < 200
    Init_ext();
#endif

#if defined(MKXPZ_BUILD_XCODE) && RAPI_FULL >= 300
    /* Install Monitor#try_enter/enter/exit/synchronize eagerly and make the
     * later `require 'monitor.so'` in a bundled stdlib a deterministic no-op.
     * This preserves the game's own monitor.rb mixin while avoiding a dynamic
     * loader lookup that cannot succeed inside an iOS application. */
    Init_monitor();
    VALUE loadedFeatures = rb_gv_get("$LOADED_FEATURES");
    VALUE monitorFeature = rb_str_new_cstr("monitor.so");
    if (!RTEST(rb_funcall(loadedFeatures, rb_intern("include?"), 1, monitorFeature)))
        rb_ary_push(loadedFeatures, monitorFeature);
#endif

    // Set the default encoding for regular expressions to UTF-8 when using syntax transform targeting Ruby <= 1.8
    rb_gv_set("$KCODE", rb_str_new_cstr("UTF8"));
    rb_gv_set("$-K", rb_str_new_cstr("UTF8"));

    mkxp::ScriptBootstrap::setEvalReceiver(
        (void *)(rgssVer == 1 ? Qnil : rb_eval_string("self")));

    /* RbData must be live before mriBindingInit: inputBindingInit on
     * RGSS3 writes getRbData()->buttoncodeHash. */
    RbData rbData;
    shState->setBindingData(&rbData);
    rbData.initializeRubyObjects();
    BacktraceData btData;

    mriBindingInit();

#if RAPI_FULL > 187
    VALUE rbArgv = rb_get_argv();
#else
    VALUE rbArgv = rb_argv;
#endif
    for (const auto &str : conf.launchArgs)
        rb_ary_push(rbArgv, mkxp_str_new_cstr(str.c_str()));
    
    // Duplicates get pushed for some reason
    rb_funcall(rbArgv, rb_intern("uniq!"), 0);
    
    VALUE lpaths = rb_gv_get(":");
    rb_ary_clear(lpaths);
    
#if defined(MKXPZ_BUILD_XCODE) && RAPI_MAJOR >= 2
    std::string resPath = mkxp_fs::getResourcePath();
    resPath += "/Ruby/" + std::to_string(RAPI_MAJOR) + "." + std::to_string(RAPI_MINOR) + ".0";
    rb_ary_push(lpaths, rb_str_new(resPath.c_str(), resPath.size()));
#endif
    
    if (!conf.rubyLoadpaths.empty()) {
        /* Setup custom load paths */
        for (size_t i = 0; i < conf.rubyLoadpaths.size(); ++i) {
            std::string &path = conf.rubyLoadpaths[i];
            
            VALUE pathv = mkxp_str_new(path.c_str(), path.size());
            rb_ary_push(lpaths, pathv);
        }
    }
    else {
        rb_ary_push(lpaths, mkxp_str_new_cstr(mkxp_fs::getCurrentDirectory().c_str()));
    }
#ifdef __APPLE__
    /* Rejuvenation bundles a Windows PE discord.so. Keep its optional rich
     * presence calls harmless on iOS until official credentials and a native
     * SDK are available, while allowing the rest of ScriptLoader to finish. */
    if (mkxp_fs::fileExists("gems/discord.so")) {
        rb_eval_string(
            "unless defined?(Discord)\n"
            "  module Discord\n"
            "    class << self\n"
            "      def update; false; end\n"
            "      def connected?; false; end\n"
            "      def connect(*args); false; end\n"
            "      def disconnect; false; end\n"
            "      def update_activity(*args); false; end\n"
            "    end\n"
            "  end\n"
            "end\n"
            "$LOADED_FEATURES << 'discord' unless $LOADED_FEATURES.include?('discord')\n"
            "$LOADED_FEATURES << 'discord.rb' unless $LOADED_FEATURES.include?('discord.rb')\n"
        );
        Debug() << "Installed Apple offline Discord compatibility surface";
        Debug() << "RPGMR_HELPER_CAPABILITY discord_offline_v2";
    }
    mkxp_net::refreshNetworkPolicyFromEnvironment();
    if (mkxp_net::certifiedOfflineNetworkPolicyActive()) {
        rb_eval_string(
            "module RPGMRCertifiedOfflineNetwork\n"
            "  BLOCKED_FEATURES = ['socket', 'socket.rb', 'net/http', 'net/http.rb', 'net/https', 'net/https.rb', 'fiddle', 'fiddle.rb', 'dl', 'dl.rb', 'ffi', 'ffi.rb', 'open3', 'open3.rb', 'pty', 'pty.rb']\n"
            "  def self.deny!(operation)\n"
            "    raise IOError, 'Network disabled by certified offline host policy (' + operation.to_s + ')'\n"
            "  end\n"
            "  def self.block_class(klass, class_methods, instance_methods)\n"
            "    singleton = class << klass; self; end\n"
            "    class_methods.each do |name|\n"
            "      singleton.send(:define_method, name) { |*args| RPGMRCertifiedOfflineNetwork.deny!(klass.to_s + '.' + name.to_s) }\n"
            "    end\n"
            "    instance_methods.each do |name|\n"
            "      klass.send(:define_method, name) { |*args| RPGMRCertifiedOfflineNetwork.deny!(self.class.to_s + '#' + name.to_s) }\n"
            "    end\n"
            "  end\n"
            "end\n"
            "SocketError = Class.new(StandardError) unless Object.const_defined?('SocketError')\n"
            "module Kernel\n"
            "  unless private_method_defined?(:__rpgmr_network_policy_require)\n"
            "    original_require = instance_method(:require)\n"
            "    define_method(:require) do |feature|\n"
            "      normalized = feature.to_s.gsub('\\\\', '/').sub(/\\.(rb|so|bundle)$/, '')\n"
            "      next false if normalized =~ %r{(^|/)(socket|net/http|net/https|fiddle|dl|ffi|open3|pty)$}\n"
            "      original_require.bind(self).call(feature)\n"
            "    end\n"
            "    alias_method :__rpgmr_network_policy_require, :require\n"
            "    private :require\n"
            "    private :__rpgmr_network_policy_require\n"
            "  end\n"
            "  unless private_method_defined?(:__rpgmr_network_policy_load)\n"
            "    original_load = instance_method(:load)\n"
            "    define_method(:load) do |path, *args|\n"
            "      normalized = path.to_s.gsub('\\\\', '/').sub(/\\.(rb|so|bundle)$/, '')\n"
            "      RPGMRCertifiedOfflineNetwork.deny!('Kernel.load ' + path.to_s) if normalized =~ %r{(^|/)(socket|net/http|net/https|fiddle|dl|ffi|open3|pty)$}\n"
            "      original_load.bind(self).call(path, *args)\n"
            "    end\n"
            "    alias_method :__rpgmr_network_policy_load, :load\n"
            "    private :load\n"
            "    private :__rpgmr_network_policy_load\n"
            "  end\n"
            "  unless private_method_defined?(:__rpgmr_network_policy_open)\n"
            "    original_open = instance_method(:open)\n"
            "    define_method(:open) do |path, *args, &block|\n"
            "      RPGMRCertifiedOfflineNetwork.deny!('Kernel.open pipe') if path.to_s =~ /^\\s*\\|/\n"
            "      original_open.bind(self).call(path, *args, &block)\n"
            "    end\n"
            "    alias_method :__rpgmr_network_policy_open, :open\n"
            "    private :open\n"
            "    private :__rpgmr_network_policy_open\n"
            "  end\n"
            "end\n"
            "module RPGMRCertifiedOfflineNetwork\n"
            "  def self.block_net_http(http)\n"
            "    ['Get', 'Post', 'Head'].each do |name|\n"
            "      http.const_set(name, Class.new { def initialize(*args); end }) unless http.const_defined?(name)\n"
            "    end\n"
            "    block_class(http, [:start, :get, :get_response, :post_form], [:start, :connect, :request, :send_request, :get, :post, :head])\n"
            "    http\n"
            "  end\n"
            "end\n"
            "# Some games define their own Net::HTTP module (a WinINet wrapper, for\n"
            "# example), so the blocked class only appears when Net::HTTP is used.\n"
            "module Net\n"
            "  def self.const_missing(name)\n"
            "    return super unless name.to_s == 'HTTP'\n"
            "    RPGMRCertifiedOfflineNetwork.block_net_http(const_set(:HTTP, Class.new))\n"
            "  end\n"
            "end\n"
            "if (RUBY_VERSION < '1.9' ? Net.const_defined?('HTTP') : Net.const_defined?('HTTP', false)) && Net::HTTP.is_a?(Class)\n"
            "  RPGMRCertifiedOfflineNetwork.block_net_http(Net::HTTP)\n"
            "end\n"
            "process_methods = ['system', 'exec', 'spawn', 'fork', 'syscall', '`'].map { |name| name.to_sym }\n"
            "RPGMRCertifiedOfflineNetwork.block_class(Kernel, process_methods, process_methods)\n"
            "RPGMRCertifiedOfflineNetwork.block_class(Process, [:spawn, :exec, :fork, :daemon], []) if defined?(Process)\n"
            "RPGMRCertifiedOfflineNetwork.block_class(IO, [:popen], []) if defined?(IO)\n"
            "RPGMRCertifiedOfflineNetwork.block_class(PTY, [:spawn, :getpty], []) if defined?(PTY)\n"
            "RPGMRCertifiedOfflineNetwork.block_class(Open3, [:popen3, :popen2, :popen2e, :capture3, :capture2, :capture2e, :pipeline, :pipeline_r, :pipeline_w, :pipeline_rw, :pipeline_start], []) if defined?(Open3)\n"
            "['BasicSocket', 'Socket', 'IPSocket', 'TCPSocket', 'TCPServer', 'UDPSocket', 'UNIXSocket', 'UNIXServer', 'Addrinfo'].each do |name|\n"
            "  next unless Object.const_defined?(name)\n"
            "  begin\n"
            "    klass = Object.const_get(name)\n"
            "  rescue NameError\n"
            "    next\n"
            "  end\n"
            "  RPGMRCertifiedOfflineNetwork.block_class(klass, [:new, :open, :for_fd, :pair, :socketpair, :tcp, :udp, :unix, :getaddrinfo, :gethostbyname, :gethostbyaddr, :getservbyname, :getservbyport, :ip_address_list], [:initialize, :connect, :connect_nonblock, :bind, :listen, :accept, :accept_nonblock, :send, :sendmsg, :sendmsg_nonblock, :recv, :recv_nonblock, :recvfrom, :recvfrom_nonblock, :recvmsg, :recvmsg_nonblock, :read, :readpartial, :sysread, :write, :syswrite, :reopen])\n"
            "end\n"
            "RPGMRCertifiedOfflineNetwork::BLOCKED_FEATURES.each { |feature| $LOADED_FEATURES << feature unless $LOADED_FEATURES.include?(feature) }\n"
        );
        Debug() << "Installed certified-offline Ruby network boundary";
        Debug() << "RPGMR_HELPER_CAPABILITY certified_offline_network_v2";
    } else if (mkxp_net::gameOnlineNetworkPolicyActive()) {
        /* The player may let this game reach the internet: HTTPLite, the HTTP
         * module and `require 'socket'` (http_compat.rb) work, and the first
         * connection asks the player. Subprocesses and native libraries stay
         * closed as in certified-offline sessions; iOS cannot run them. */
        rb_eval_string(
            "module RPGMRGameOnlineBoundary\n"
            "  BLOCKED_FEATURES = ['fiddle', 'fiddle.rb', 'dl', 'dl.rb', 'ffi', 'ffi.rb', 'open3', 'open3.rb', 'pty', 'pty.rb']\n"
            "  def self.deny!(operation)\n"
            "    raise IOError, 'Not available on this device (' + operation.to_s + ')'\n"
            "  end\n"
            "  def self.block_class(klass, class_methods, instance_methods)\n"
            "    singleton = class << klass; self; end\n"
            "    class_methods.each do |name|\n"
            "      singleton.send(:define_method, name) { |*args| RPGMRGameOnlineBoundary.deny!(klass.to_s + '.' + name.to_s) }\n"
            "    end\n"
            "    instance_methods.each do |name|\n"
            "      klass.send(:define_method, name) { |*args| RPGMRGameOnlineBoundary.deny!(self.class.to_s + '#' + name.to_s) }\n"
            "    end\n"
            "  end\n"
            "end\n"
            "module Kernel\n"
            "  unless private_method_defined?(:__rpgmr_network_policy_require)\n"
            "    original_require = instance_method(:require)\n"
            "    define_method(:require) do |feature|\n"
            "      normalized = feature.to_s.gsub('\\\\', '/').sub(/\\.(rb|so|bundle)$/, '')\n"
            "      next false if normalized =~ %r{(^|/)(fiddle|dl|ffi|open3|pty)$}\n"
            "      original_require.bind(self).call(feature)\n"
            "    end\n"
            "    alias_method :__rpgmr_network_policy_require, :require\n"
            "    private :require\n"
            "    private :__rpgmr_network_policy_require\n"
            "  end\n"
            "  unless private_method_defined?(:__rpgmr_network_policy_load)\n"
            "    original_load = instance_method(:load)\n"
            "    define_method(:load) do |path, *args|\n"
            "      normalized = path.to_s.gsub('\\\\', '/').sub(/\\.(rb|so|bundle)$/, '')\n"
            "      RPGMRGameOnlineBoundary.deny!('Kernel.load ' + path.to_s) if normalized =~ %r{(^|/)(fiddle|dl|ffi|open3|pty)$}\n"
            "      original_load.bind(self).call(path, *args)\n"
            "    end\n"
            "    alias_method :__rpgmr_network_policy_load, :load\n"
            "    private :load\n"
            "    private :__rpgmr_network_policy_load\n"
            "  end\n"
            "  unless private_method_defined?(:__rpgmr_network_policy_open)\n"
            "    original_open = instance_method(:open)\n"
            "    define_method(:open) do |path, *args, &block|\n"
            "      RPGMRGameOnlineBoundary.deny!('Kernel.open pipe') if path.to_s =~ /^\\s*\\|/\n"
            "      original_open.bind(self).call(path, *args, &block)\n"
            "    end\n"
            "    alias_method :__rpgmr_network_policy_open, :open\n"
            "    private :open\n"
            "    private :__rpgmr_network_policy_open\n"
            "  end\n"
            "end\n"
            "# Net::HTTP stays closed as in certified-offline sessions: the engine\n"
            "# has no TLS library for it, and the games that use it only self-update.\n"
            "module RPGMRGameOnlineBoundary\n"
            "  def self.block_net_http(http)\n"
            "    ['Get', 'Post', 'Head'].each do |name|\n"
            "      http.const_set(name, Class.new { def initialize(*args); end }) unless http.const_defined?(name)\n"
            "    end\n"
            "    block_class(http, [:start, :get, :get_response, :post_form], [:start, :connect, :request, :send_request, :get, :post, :head])\n"
            "    http\n"
            "  end\n"
            "end\n"
            "module Net\n"
            "  def self.const_missing(name)\n"
            "    return super unless name.to_s == 'HTTP'\n"
            "    RPGMRGameOnlineBoundary.block_net_http(const_set(:HTTP, Class.new))\n"
            "  end\n"
            "end\n"
            "process_methods = ['system', 'exec', 'spawn', 'fork', 'syscall', '`'].map { |name| name.to_sym }\n"
            "RPGMRGameOnlineBoundary.block_class(Kernel, process_methods, process_methods)\n"
            "RPGMRGameOnlineBoundary.block_class(Process, [:spawn, :exec, :fork, :daemon], []) if defined?(Process)\n"
            "RPGMRGameOnlineBoundary.block_class(IO, [:popen], []) if defined?(IO)\n"
            "RPGMRGameOnlineBoundary.block_class(PTY, [:spawn, :getpty], []) if defined?(PTY)\n"
            "RPGMRGameOnlineBoundary.block_class(Open3, [:popen3, :popen2, :popen2e, :capture3, :capture2, :capture2e, :pipeline, :pipeline_r, :pipeline_w, :pipeline_rw, :pipeline_start], []) if defined?(Open3)\n"
            "RPGMRGameOnlineBoundary::BLOCKED_FEATURES.each { |feature| $LOADED_FEATURES << feature unless $LOADED_FEATURES.include?(feature) }\n"
        );
        Debug() << "Installed game-online Ruby boundary";
        Debug() << "RPGMR_HELPER_CAPABILITY game_online_network_v1";
    }
#endif
    
    std::string &customScript = conf.customScript;
    if (!customScript.empty()) {
        mkxp::ScriptBootstrap::runConfigScript(customScript);
    } else {
        runRMXPScripts(btData);
    }
    
#if RAPI_FULL > 187
    VALUE exc = rb_errinfo();
#else
    VALUE exc = rb_gv_get("$!");
#endif
    if (!NIL_P(exc) && !rb_obj_is_kind_of(exc, rb_eSystemExit))
        showExc(exc, btData);

    /* Flag the session as a clean exit whenever control reaches
     * here without a pending exception, or with a SystemExit - both
     * mean Ruby scripts finished normally (including the game's
     * own "Exit to desktop" menu calling Kernel.exit). Only real
     * crashes short-circuit past this path, so the default clean=
     * false state from mkxp_setGamePath stays false in those cases
     * and the UI shows the recovery alert.
     *
     * Additional gate: at least one script section must have
     * executed without being skipped. If every script bailed via
     * the LoadError/SyntaxError/NoMethodError tolerance path
     * (e.g. a game whose Main does nothing but `require 'socket'`),
     * the user never got a running game and shouldn't see the
     * "game has ended or requested a restart" message - that text
     * only makes sense for sessions where the game actually ran. */
    if ((NIL_P(exc) || rb_obj_is_kind_of(exc, rb_eSystemExit)) &&
        s_scriptsExecutedThisSession > 0) {
        mkxp_setEngineExitedCleanly();
    }

    /* No ruby_cleanup: Ruby's VM has process-global state (signal
     * handlers, atexit, parser, symbol table) that doesn't unwind
     * cleanly. The whole process exits when the user closes the app
     * from the app switcher, which is what does the actual cleanup. */

}

static void mriBindingTerminate() { throw Exception(Exception::SystemExit, " "); }

static void mriBindingReset() { throw Exception(Exception::Reset, " "); }
